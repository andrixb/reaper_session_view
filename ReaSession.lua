-- @description ReaSession: Live Loops grid and session view for REAPER
-- @version 0.5.0
-- @author andrixb
-- @links
--   Repository https://github.com/andrixb/reaper_session_view
-- @about
--   # ReaSession
--   A grid of cells for REAPER, in the style of Logic Pro's Live Loops (tracks in rows, scenes in
--   columns) or of a session view (tracks in columns). Cells play audio or MIDI in time with the
--   project, through their track. Takes the colours of ReaPertino when it is installed.
--
--   Requires ReaImGui (0.9 or newer) and SWS (2.13 or newer), both from ReaPack.
-- @provides
--   [nomain] reasession/*.lua
--   [main] ReaSession - Show or hide the grid.lua
--   [main] ReaSession - Copy selected items to a new scene.lua
-- @changelog
--   Live Loops layout (tracks in rows, scenes in columns), inspector, Logic 13 keys
--   Colours from ReaPertino (Dark 13 or Classic) when it is installed
--   MIDI clips: play through the track's instrument, edit in the MIDI editor, record
--   Waveforms and notes in the cells; queued cells; selecting several cells
--   Scene follow actions, tempo and time signature per scene
--   Copy selected items to a new scene; copy playing cells to a scene
--   Fades, clipboard between projects, copy imported files into the project
--   Launchpad Programmer mode by SysEx; the controller can follow the Live Loops layout

local NAME = 'ReaSession'
local HERE = debug.getinfo(1, 'S').source:match('^@(.*[/\\])')

------------------------------------------------------------------------------
-- Dependencies
------------------------------------------------------------------------------
if not reaper.ImGui_GetBuiltinPath then
  reaper.MB('ReaSession needs the ReaImGui extension (0.9 or newer).\n\n' ..
    'Install it with ReaPack:\nExtensions > ReaPack > Browse packages > search "ReaImGui"', NAME, 0)
  return
end
if not reaper.CF_CreatePreview or not reaper.BR_GetMediaTrackByGUID then
  reaper.MB('ReaSession needs the SWS extension (2.13 or newer).\n\n' ..
    'Install it with ReaPack (Extensions > ReaPack > Browse packages > "SWS")\n' ..
    'or from https://www.sws-extension.org', NAME, 0)
  return
end

------------------------------------------------------------------------------
-- One grid at a time. Running this action again quits ReaSession (REAPER 6.75+ does this without
-- asking); "ReaSession - Show or hide the grid" hides it and keeps the cells playing. On older
-- REAPERs a second instance, if REAPER is told to start one, shows or hides the running one.
------------------------------------------------------------------------------
if reaper.set_action_options then reaper.set_action_options(1 | 2) end
local EXT = 'ReaSession'
local function other_instance_alive()
  local t = tonumber(reaper.GetExtState(EXT, 'alive') or '')
  return t and reaper.time_precise() - t < 1.0
end
if other_instance_alive() then
  reaper.SetExtState(EXT, 'request', 'toggle', false)
  return
end

package.path = reaper.ImGui_GetBuiltinPath() .. '/?.lua'
local ImGui = require 'imgui' '0.9'

local A = { name = NAME, here = HERE, ImGui = ImGui, hidden = false }
for _, module in ipairs({ 'util', 'look', 'state', 'tracks', 'sources', 'engine', 'arrange', 'record',
                          'controller', 'midiedit', 'ui', 'ui_grid', 'ui_menus', 'ui_panels', 'ui_keys' }) do
  dofile(HERE .. 'reasession/' .. module .. '.lua')(A)
end

local _, _, section_id, command_id = reaper.get_action_context()
local function set_toggle(on)
  if command_id and command_id ~= 0 then
    reaper.SetToggleCommandState(section_id, command_id, on and 1 or 0)
    reaper.RefreshToolbar2(section_id, command_id)
  end
  -- the "Show or hide" action tells us its command, so its button lights up too
  local other = tonumber(reaper.GetExtState(EXT, 'toggle_cmd') or '')
  if other and other ~= 0 then
    reaper.SetToggleCommandState(0, other, on and 1 or 0)
    reaper.RefreshToolbar2(0, other)
  end
end

-- Hiding keeps the engine running: playing cells go on, as in Logic when the grid is hidden.
-- It needs the "Show or hide" action to come back, so without it the key only explains.
function A.hide()
  if reaper.GetExtState(EXT, 'toggle_cmd') == '' then
    A.say('L hides the grid when it was opened with "ReaSession - Show or hide the grid" (bind that to L).', 8)
    return
  end
  A.hidden = true
  set_toggle(false)
end

function A.show()
  A.hidden = false
  A.focus_next = true
  set_toggle(true)
end

local function handle_requests()
  local req = reaper.GetExtState(EXT, 'request')
  if req == '' then return end
  reaper.DeleteExtState(EXT, 'request', false)
  if req == 'toggle' then
    if A.hidden then A.show() else A.hide() end
  elseif req == 'show' then
    A.show()
  elseif req == 'copy_selection' then
    A.show()
    local _, err = A.copy_selection_to_scene()
    if err then A.say(err) end
  end
end

------------------------------------------------------------------------------
-- The window
------------------------------------------------------------------------------
local INSPECTOR_W, EDITOR_H = 250, 170

local function draw_window()
  local ctx = A.ctx
  A.geometry()
  A.draw_control_bar()
  ImGui.Spacing(ctx)
  local avail_w, avail_h = ImGui.GetContentRegionAvail(ctx)
  local p = A.prefs
  if p.inspector then
    A.draw_inspector(INSPECTOR_W, avail_h)
    ImGui.SameLine(ctx, 0, 6)
    avail_w = avail_w - INSPECTOR_W - 6
  end
  ImGui.BeginGroup(ctx)
  local editor = p.footer == 'editor'
  local grid_h = avail_h - (editor and (EDITOR_H + 6) or 0)
  if p.layout == 'loops' then
    A.draw_loops(avail_w, grid_h)
  else
    A.draw_session(avail_w, grid_h, p.footer == 'mixer' and A.MIXER_H or 0)
  end
  if editor then
    ImGui.Dummy(ctx, 1, 2)
    A.draw_editor(avail_w, EDITOR_H)
  end
  ImGui.EndGroup(ctx)
  A.handle_keys()
end

local function frame()
  if A.quit then return false end
  A.peak_budget = 2
  A.tick_engine() -- notices a switch of project tabs first
  A.tick_rec()
  A.tick_midi_edit()
  A.ctl_poll()
  handle_requests()
  reaper.SetExtState(EXT, 'alive', tostring(reaper.time_precise()), false)

  if A.hidden then
    A.ctl_update_leds()
    if A.dirty then A.save_state() end
    return true
  end

  local ctx = A.ensure_ctx()
  if A.gate_mouse and not ImGui.IsMouseDown(ctx, 0) then
    A.release_clip(A.gate_mouse[1], A.gate_mouse[2])
    A.gate_mouse = nil
  end
  A.push_theme()
  ImGui.SetNextWindowSize(ctx, 1180, 680, ImGui.Cond_FirstUseEver)
  if A.focus_next then ImGui.SetNextWindowFocus(ctx) A.focus_next = false end
  if A.debug_force_window then -- used by tests: undocked, open, on screen
    ImGui.SetNextWindowDockID(ctx, 0)
    ImGui.SetNextWindowCollapsed(ctx, false)
    ImGui.SetNextWindowPos(ctx, 80, 80)
    A.debug_force_window = nil
  end
  local flags = ImGui.WindowFlags_NoScrollbar | ImGui.WindowFlags_NoScrollWithMouse
  local visible, open = ImGui.Begin(ctx, NAME, true, flags)
  A.last_visible = visible
  if visible then
    A.frames_drawn = (A.frames_drawn or 0) + 1
    draw_window()
    ImGui.End(ctx)
  end
  A.pop_theme()

  A.ctl_update_leds()
  if A.dirty then A.save_state() end
  return open
end

------------------------------------------------------------------------------
-- Test hook: with REASESSION_DEBUG set to a folder, Lua code written to <folder>/rs_cmd.lua runs
-- inside the script (with `A`), the answer goes to rs_res.txt, and errors to rs_err.txt.
------------------------------------------------------------------------------
local DEBUG = os.getenv('REASESSION_DEBUG')
local function debug_hook()
  local f = io.open(DEBUG .. '/rs_cmd.lua')
  if not f then return end
  local code = f:read('a')
  f:close()
  os.remove(DEBUG .. '/rs_cmd.lua')
  local fn, err = load(code, 'rs_cmd', 't', setmetatable({ A = A }, { __index = _G }))
  local ok, res
  if fn then ok, res = xpcall(fn, debug.traceback) else ok, res = false, err end
  local out = io.open(DEBUG .. '/rs_res.tmp', 'w')
  out:write(ok and 'OK\n' or 'ERR\n', tostring(res))
  out:close()
  os.rename(DEBUG .. '/rs_res.tmp', DEBUG .. '/rs_res.txt')
end

local function loop()
  if DEBUG then debug_hook() end
  local ok, open = xpcall(frame, debug.traceback)
  if not ok then
    if DEBUG then
      local out = io.open(DEBUG .. '/rs_err.txt', 'a')
      out:write(open, '\n')
      out:close()
    end
    error(open, 0)
  end
  if open then reaper.defer(loop) end
end

reaper.atexit(function()
  reaper.DeleteExtState(EXT, 'alive', false)
  set_toggle(false)
  if A.midi_edit then pcall(A.finish_midi_edit) end
  if A.rec then A.restore_rec_settings(A.rec) A.rec = nil end
  if A.state then
    if A.state.ctl.enabled then
      A.ctl_clear_leds()
      A.ctl_programmer_mode(false)
    end
    A.stop_all_now()
    if A.dirty then A.save_state() end
  end
end)

math.randomseed(math.floor(reaper.time_precise() * 1000))
A.load_look()
A.load_prefs()
A.check_project_switch()
if A.state.ctl.enabled then A.ctl_programmer_mode(true) end
set_toggle(true)
reaper.defer(loop)
