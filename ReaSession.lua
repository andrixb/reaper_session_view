-- @description ReaSession - Session-view clip launcher for REAPER
-- @version 0.4.0
-- @about
--   A grid of clip slots (columns = REAPER tracks, rows = scenes) with
--   tempo-synced, quantized clip launching, in the style of a "session view".
--   Requires: ReaImGui (0.9+) and SWS (2.13+), both available via ReaPack.

local SCRIPT_NAME = 'ReaSession'
local EXT_SECTION = 'ReaSession'

------------------------------------------------------------------------------
-- Dependencies
------------------------------------------------------------------------------
if not reaper.ImGui_GetBuiltinPath then
  reaper.MB('ReaSession needs the ReaImGui extension (v0.9 or newer).\n\n' ..
    'Install it with ReaPack:\nExtensions > ReaPack > Browse packages > search "ReaImGui"',
    SCRIPT_NAME, 0)
  return
end
if not reaper.CF_CreatePreview or not reaper.BR_GetMediaTrackByGUID then
  reaper.MB('ReaSession needs the SWS extension (v2.13 or newer).\n\n' ..
    'Install it with ReaPack (Extensions > ReaPack > Browse packages > "SWS")\n' ..
    'or from https://www.sws-extension.org', SCRIPT_NAME, 0)
  return
end

package.path = reaper.ImGui_GetBuiltinPath() .. '/?.lua'
local ImGui = require 'imgui' '0.9'

------------------------------------------------------------------------------
-- Constants
------------------------------------------------------------------------------
local CELL_W, CELL_H, GAP = 124, 24, 2
local HEADER_H, FOOTER_H, SCENE_W = 26, 172, 150
local TRI_W = 20

local QUANT = {
  { label = 'None',   kind = 'none' },
  { label = '1/16',   kind = 'qn',  qn = 0.25 },
  { label = '1/8',    kind = 'qn',  qn = 0.5 },
  { label = '1/4',    kind = 'qn',  qn = 1 },
  { label = '1 Bar',  kind = 'bar', bars = 1 },
  { label = '2 Bars', kind = 'bar', bars = 2 },
  { label = '4 Bars', kind = 'bar', bars = 4 },
  { label = '8 Bars', kind = 'bar', bars = 8 },
}

local PALETTE = {
  0xE8615AFF, 0xF0924AFF, 0xE9C04CFF, 0xF4EC74FF, 0xB5DE5EFF, 0x6BCB5FFF,
  0x4DC9A0FF, 0x5ED6E0FF, 0x5AA9EEFF, 0x6E7FE8FF, 0x9B78E6FF, 0xD67BDCFF,
  0xEC7FAEFF, 0xC9A27EFF, 0xA8B2BBFF, 0xEDEDEDFF,
}

local LAUNCH_MODES = { 'Trigger', 'Toggle', 'Gate' }
local FOLLOW = { 'None', 'Stop', 'Again', 'Next', 'Previous', 'First', 'Last', 'Random', 'Other' }

-- Launchpad palette index for each PALETTE entry (approximate)
local LP_COLORS = { 5, 9, 13, 13, 17, 21, 29, 33, 37, 41, 49, 53, 57, 9, 1, 3 }
local LP_PLAYING, LP_EMPTY, LP_SCENE = 21, 0, 1

local REC_LENGTHS = {
  { label = 'Open',    bars = 0 },
  { label = '1 Bar',   bars = 1 },
  { label = '2 Bars',  bars = 2 },
  { label = '4 Bars',  bars = 4 },
  { label = '8 Bars',  bars = 8 },
  { label = '16 Bars', bars = 16 },
}

-- REAPER command IDs
local CMD_PLAY, CMD_RECORD = 1007, 1013
local CMD_RECMODE_NORMAL, CMD_RECMODE_ITEM, CMD_RECMODE_TIMESEL = 40252, 40253, 40076
local CMD_GLUE_IGNORE_TIMESEL = 40362

local CTL_LAYOUTS = { 'Launchpad (Programmer mode)', 'Notes, top row first', 'Notes, bottom row first (APC mini)' }

local C = {
  bg        = 0x1B1B1BFF,
  panel     = 0x242424FF,
  slot      = 0x353535FF,
  slot_hov  = 0x424242FF,
  slot_line = 0x2C2C2CFF,
  text      = 0xDDDDDDFF,
  text_dim  = 0x8A8A8AFF,
  text_dark = 0x151515FF,
  accent    = 0xFFA43AFF,
  play      = 0x5CE05CFF,
  queued    = 0x9CF09CFF,
  stop      = 0x9A9A9AFF,
  sel       = 0xFFFFFFFF,
  missing   = 0xE04848FF,
  rec       = 0xF03C3CFF,
  rec_bg    = 0x6E2626FF,
  meter_lo  = 0x4FD05AFF,
  meter_mid = 0xE0D040FF,
  meter_hi  = 0xE84040FF,
}

------------------------------------------------------------------------------
-- Small helpers
------------------------------------------------------------------------------
local function clamp(v, lo, hi) if v < lo then return lo elseif v > hi then return hi end return v end

local function basename(path)
  local name = path:match('([^/\\]+)$') or path
  return (name:gsub('%.[^%.]+$', ''))
end

local function rgba_from_native(native)
  local r, g, b = reaper.ColorFromNative(native & 0xFFFFFF)
  return (r << 24) | (g << 16) | (b << 8) | 0xFF
end

local function luminance(col)
  local r, g, b = (col >> 24) & 0xFF, (col >> 16) & 0xFF, (col >> 8) & 0xFF
  return (0.299 * r + 0.587 * g + 0.114 * b) / 255
end

local function shade(col, f)
  local r, g, b, a = (col >> 24) & 0xFF, (col >> 16) & 0xFF, (col >> 8) & 0xFF, col & 0xFF
  r, g, b = clamp(math.floor(r * f), 0, 255), clamp(math.floor(g * f), 0, 255), clamp(math.floor(b * f), 0, 255)
  return (r << 24) | (g << 16) | (b << 8) | a
end

local function blink(rate) return math.floor(reaper.time_precise() * (rate or 4)) % 2 == 0 end

local function db_to_lin(db) if db <= -60 then return 0 end return 10 ^ (db / 20) end
local function lin_to_db(v) if v <= 0.000001 then return -60 end return math.max(-60, 20 * math.log(v, 10)) end

------------------------------------------------------------------------------
-- Serialization (runtime keys starting with "_" are never saved)
------------------------------------------------------------------------------
local function serialize(v)
  local t = type(v)
  if t == 'number' then
    if v ~= v or v == math.huge or v == -math.huge then return '0' end
    if math.type(v) == 'integer' then return tostring(v) end
    return string.format('%.17g', v)
  elseif t == 'string' then return string.format('%q', v)
  elseif t == 'boolean' then return tostring(v)
  elseif t == 'table' then
    local parts = {}
    for k, val in pairs(v) do
      local vt = type(val)
      if vt == 'number' or vt == 'string' or vt == 'boolean' or vt == 'table' then
        if type(k) == 'number' then
          parts[#parts + 1] = '[' .. serialize(k) .. ']=' .. serialize(val)
        elseif type(k) == 'string' and k:sub(1, 1) ~= '_' then
          parts[#parts + 1] = '[' .. string.format('%q', k) .. ']=' .. serialize(val)
        end
      end
    end
    return '{' .. table.concat(parts, ',') .. '}'
  end
  return 'nil'
end

local function deserialize(s)
  if not s or s == '' then return nil end
  local f = load('return ' .. s, 'state', 't', {})
  if not f then return nil end
  local ok, res = pcall(f)
  if ok and type(res) == 'table' then return res end
end

local function copy_clip(c)
  local n = {}
  for k, v in pairs(c) do
    if type(k) ~= 'string' or k:sub(1, 1) ~= '_' then n[k] = v end
  end
  return n
end

------------------------------------------------------------------------------
-- State
------------------------------------------------------------------------------
local state            -- persisted per project
local dirty = false
local cur_proj, cur_proj_fn
local sel = { kind = 'cell', c = 1, s = 1 }
local clipboard
local src_trash = {}   -- PCM sources waiting to be destroyed
local was_playing = false
local last_bpm
local grid_scroll_x, grid_scroll_y = 0, 0
local gate_mouse                     -- {c, s} while a Gate clip is held with the mouse
local rec                            -- active recording (only one at a time)
local footer_mode = 'mixer'          -- 'mixer' | 'clip'
local edit_drag                      -- 'start' | 'end' while dragging a marker in the clip editor

-- undo (ReaSession data only)
local undo_stack, redo_stack = {}, {}
local last_saved_str
local last_change_t = 0
local UNDO_MAX = 100

-- controller runtime
local ctl_bank_c, ctl_bank_s = 0, 0
local ctl_last_seq
local ctl_leds = {}                  -- [key] = sent value
local ctl_held = {}                  -- [key] = {c, s} for gate release

local function default_state()
  local st = { version = 1, quantize = 5, stop_with_transport = true, sample_sync = true,
               columns = {}, scenes = {} }
  for i = 1, 8 do st.scenes[i] = { name = tostring(i) } end
  return st
end

local function normalize_state(st)
  st.columns = st.columns or {}
  st.scenes = st.scenes or {}
  for _, col in ipairs(st.columns) do col.slots = col.slots or {} end
  if not QUANT[st.quantize or 0] then st.quantize = 5 end
  if st.sample_sync == nil then st.sample_sync = true end
  if not REC_LENGTHS[st.rec_len or 0] then st.rec_len = 1 end
  if st.rec_launch == nil then st.rec_launch = true end
  st.ctl = st.ctl or {}
  local ctl = st.ctl
  if ctl.enabled == nil then ctl.enabled = false end
  ctl.layout = ctl.layout or 1
  ctl.in_dev = ctl.in_dev or -1
  ctl.out_dev = ctl.out_dev or -1
  ctl.base = ctl.base or 0
  return st
end

local function mark_dirty() dirty = true end

local function write_ext(s)
  reaper.SetProjExtState(0, EXT_SECTION, 'state', s)
  last_saved_str = s
  dirty = false
end

local function save_state()
  local s = serialize(state)
  if s == last_saved_str then dirty = false return end
  local now = reaper.time_precise()
  -- coalesce rapid edits (e.g. dragging a slider) into one undo step
  if last_saved_str and now - last_change_t > 0.5 then
    undo_stack[#undo_stack + 1] = last_saved_str
    if #undo_stack > UNDO_MAX then table.remove(undo_stack, 1) end
  end
  redo_stack = {}
  last_change_t = now
  write_ext(s)
end

local function load_state()
  local rv, s = reaper.GetProjExtState(0, EXT_SECTION, 'state')
  state = normalize_state((rv == 1 and deserialize(s)) or default_state())
  last_saved_str = serialize(state)
  undo_stack, redo_stack = {}, {}
  ctl_bank_c, ctl_bank_s = 0, 0
  sel = { kind = 'cell', c = 1, s = 1 }
end

local function slot_clip(col, s) return col and col.slots[s] end

------------------------------------------------------------------------------
-- Tracks
------------------------------------------------------------------------------
local function column_track(col)
  if col._track and reaper.ValidatePtr2(0, col._track, 'MediaTrack*') then return col._track end
  col._track = nil
  if col.guid then
    local tr = reaper.BR_GetMediaTrackByGUID(0, col.guid)
    if tr then col._track = tr end
  end
  return col._track
end

local function column_name(col, ci)
  local tr = column_track(col)
  if tr then
    local _, name = reaper.GetTrackName(tr)
    return name
  end
  return (col.name or ('Column ' .. ci)) .. ' (no track)'
end

local function column_color(col)
  local tr = column_track(col)
  if tr then
    local native = reaper.GetTrackColor(tr)
    if native ~= 0 then return rgba_from_native(native) end
  end
  return 0x6A6A6AFF
end

local function add_column_for_track(tr)
  local col = { guid = reaper.GetTrackGUID(tr), slots = {} }
  state.columns[#state.columns + 1] = col
  mark_dirty()
  return col
end

local function add_column_new_track()
  reaper.Undo_BeginBlock()
  local idx = reaper.CountTracks(0)
  reaper.InsertTrackAtIndex(idx, true)
  local tr = reaper.GetTrack(0, idx)
  reaper.GetSetMediaTrackInfo_String(tr, 'P_NAME', 'Clips ' .. (#state.columns + 1), true)
  reaper.TrackList_AdjustWindows(false)
  reaper.Undo_EndBlock('ReaSession: add column', -1)
  add_column_for_track(tr)
end

local function add_columns_from_selected_tracks()
  local n = reaper.CountSelectedTracks(0)
  for i = 0, n - 1 do
    local tr = reaper.GetSelectedTrack(0, i)
    local guid = reaper.GetTrackGUID(tr)
    local exists = false
    for _, col in ipairs(state.columns) do if col.guid == guid then exists = true end end
    if not exists then add_column_for_track(tr) end
  end
  if n == 0 then reaper.MB('Select one or more tracks in REAPER first.', SCRIPT_NAME, 0) end
end

------------------------------------------------------------------------------
-- Clip sources
------------------------------------------------------------------------------
local function trash_source(clip)
  if not clip then return end
  for _, key in ipairs({ '_src', '_peak_src' }) do
    if clip[key] then
      src_trash[#src_trash + 1] = { src = clip[key], t = reaper.time_precise() }
      clip[key] = nil
    end
  end
  clip._peaks, clip._peak_state = nil, nil
end

local function gc_sources()
  local now = reaper.time_precise()
  for i = #src_trash, 1, -1 do
    if now - src_trash[i].t > 2 then
      reaper.PCM_Source_Destroy(src_trash[i].src)
      table.remove(src_trash, i)
    end
  end
end

local function source_seconds(src)
  local len, is_qn = reaper.GetMediaSourceLength(src)
  if is_qn then len = len * 60 / reaper.Master_GetTempo() end
  return len or 0
end

local function clip_has_section(clip)
  return (clip.start or 0) > 0 or (clip.length or 0) > 0 or clip.reverse
end

-- Builds a fresh PCM source for the clip: the file, or a section of it
-- (start / length / reverse) when SWS supports it. Returns source, length, file length.
-- The caller owns the returned source (the section owns its inner file source).
local function make_source(clip)
  if not clip.file or not reaper.file_exists(clip.file) then return nil end
  local file_src = reaper.PCM_Source_CreateFromFile(clip.file)
  if not file_src then return nil end
  local flen = source_seconds(file_src)
  if clip_has_section(clip) and reaper.CF_PCM_Source_SetSectionInfo then
    local start = clamp(clip.start or 0, 0, math.max(0, flen - 0.01))
    local len = (clip.length or 0) > 0 and math.min(clip.length, flen - start) or (flen - start)
    local sec = reaper.PCM_Source_CreateFromType('SECTION')
    if sec and reaper.CF_PCM_Source_SetSectionInfo(sec, file_src, start, len, clip.reverse and true or false) then
      return sec, len, flen
    end
    if sec then reaper.PCM_Source_Destroy(sec) end
  end
  return file_src, flen, flen
end

local function ensure_source(clip)
  if clip._src then return clip._src end
  if clip._missing then return nil end
  local src, len, flen = make_source(clip)
  if not src then clip._missing = true return nil end
  clip._src, clip._len, clip._file_len = src, len, flen
  return src
end

local function clip_len(clip)
  if not clip._len then ensure_source(clip) end
  return clip._len or 0
end

local function qn_per_bar()
  local num, denom = reaper.TimeMap_GetTimeSigAtTime(0, reaper.GetCursorPosition())
  if not num or num <= 0 then num, denom = 4, 4 end
  return num * 4 / denom
end

-- Guess the clip's native tempo: from the file name ("... 124bpm ...") or
-- by assuming it is a power-of-two number of bars close to the project tempo.
local function guess_bpm(len, name)
  local from_name = tonumber(name:match('(%d%d%d?%.?%d*)%s*[Bb][Pp][Mm]') or '')
  if from_name and from_name >= 40 and from_name <= 300 then return from_name, true end
  local proj_bpm = reaper.Master_GetTempo()
  if len <= 0 then return proj_bpm, false end
  local best, best_d
  for _, bars in ipairs({ 0.25, 0.5, 1, 2, 4, 8, 16, 32, 64 }) do
    local bpm = bars * qn_per_bar() * 60 / len
    local d = math.abs(math.log(bpm / proj_bpm))
    if not best_d or d < best_d then best, best_d = bpm, d end
  end
  return best, best_d < 0.2
end

local function new_clip(file, name)
  local clip = { file = file, name = name or basename(file), gain = 1.0,
                 color = PALETTE[math.random(#PALETTE)] }
  local src = ensure_source(clip)
  local len = clip._len or 0
  local is_midi = src and reaper.GetMediaSourceType(src):upper():find('MIDI') ~= nil
  local bpm, confident = guess_bpm(len, clip.name)
  local bar_secs = qn_per_bar() * 60 / reaper.Master_GetTempo()
  clip.bpm = math.floor(bpm * 100 + 0.5) / 100
  -- Loops (>= ~1 bar with a plausible tempo) loop + warp, short sounds are one-shots
  local looks_like_loop = confident and len >= bar_secs * 0.45
  clip.loop = looks_like_loop or is_midi
  clip.warp = looks_like_loop and not is_midi
  clip.start, clip.length, clip.reverse, clip.pitch = 0, 0, false, 0
  clip.mode = 1        -- LAUNCH_MODES index
  clip.quant = 0       -- 0 = global, else QUANT index
  clip.follow = 1      -- FOLLOW index
  local bars = clip.warp and (len * clip.bpm / 60 / qn_per_bar()) or (len / bar_secs)
  clip.follow_bars = math.max(1, math.floor(bars + 0.5))
  return clip
end

------------------------------------------------------------------------------
-- Playback engine (SWS CF_Preview)
------------------------------------------------------------------------------
local function transport_playing() return (reaper.GetPlayState() & 1) == 1 end

local function now_pos()
  if transport_playing() then return reaper.GetPlayPosition2Ex(0) end
  return reaper.GetCursorPosition()
end

local function clip_rate(clip)
  if clip.warp and clip.bpm and clip.bpm > 0 then return reaper.Master_GetTempo() / clip.bpm end
  return 1
end

local function preview_alive_pos(p)
  if not p then return nil end
  local ok, v = reaper.CF_Preview_GetValue(p, 'D_POSITION')
  if ok then return v end
end

local function stop_preview(p)
  if p then reaper.CF_Preview_Stop(p) end
end

local function start_preview(col, clip, offset, align)
  local src = ensure_source(clip)
  if not src then return nil end
  local p = reaper.CF_CreatePreview(src)
  if not p then return nil end
  local tr = column_track(col)
  if tr then reaper.CF_Preview_SetOutputTrack(p, 0, tr) end
  local rate = clip_rate(clip)
  reaper.CF_Preview_SetValue(p, 'B_LOOP', clip.loop and 1 or 0)
  reaper.CF_Preview_SetValue(p, 'B_PPITCH', 1)
  reaper.CF_Preview_SetValue(p, 'D_PLAYRATE', rate)
  reaper.CF_Preview_SetValue(p, 'D_VOLUME', clip.gain or 1)
  if (clip.pitch or 0) ~= 0 then reaper.CF_Preview_SetValue(p, 'D_PITCH', clip.pitch) end
  reaper.CF_Preview_SetValue(p, 'D_FADEINLEN', 0.002)
  reaper.CF_Preview_SetValue(p, 'D_FADEOUTLEN', 0.008)
  local len = clip._len or 0
  local pos = math.max(0, offset or 0) * rate
  if clip.loop and len > 0 then pos = pos % len end
  if pos > 0 then reaper.CF_Preview_SetValue(p, 'D_POSITION', pos) end
  if align then reaper.CF_Preview_SetValue(p, 'D_MEASUREALIGN', 1) end
  reaper.CF_Preview_Play(p)
  -- every preview started for a column is tracked, so a stop always reaches it
  col._previews = col._previews or {}
  col._previews[p] = true
  return p
end

------------------------------------------------------------------------------
-- Arrangement items (scene export + session-to-arrangement recording)
------------------------------------------------------------------------------
local arr_rec = false
local last_play_pos = 0

local function clip_play_seconds(clip)
  local r = clip_rate(clip)
  local len = clip_len(clip)
  return r > 0 and len / r or len
end

local function create_arr_item(tr, clip, t0, t1)
  if not tr or not reaper.ValidatePtr2(0, tr, 'MediaTrack*') or t1 <= t0 + 0.001 then return nil end
  local src = make_source(clip) -- owned by the take from here on
  if not src then return nil end
  local item = reaper.AddMediaItemToTrack(tr)
  reaper.SetMediaItemInfo_Value(item, 'D_POSITION', t0)
  reaper.SetMediaItemInfo_Value(item, 'D_LENGTH', t1 - t0)
  reaper.SetMediaItemInfo_Value(item, 'B_LOOPSRC', clip.loop and 1 or 0)
  local take = reaper.AddTakeToMediaItem(item)
  reaper.SetMediaItemTake_Source(take, src)
  reaper.SetMediaItemTakeInfo_Value(take, 'D_PLAYRATE', clip_rate(clip))
  reaper.SetMediaItemTakeInfo_Value(take, 'B_PPITCH', 1)
  reaper.SetMediaItemTakeInfo_Value(take, 'D_VOL', clip.gain or 1)
  reaper.SetMediaItemTakeInfo_Value(take, 'D_PITCH', clip.pitch or 0)
  reaper.GetSetMediaItemTakeInfo_String(take, 'P_NAME', clip.name or '', true)
  local c = clip.color or PALETTE[1]
  reaper.SetMediaItemInfo_Value(item, 'I_CUSTOMCOLOR',
    reaper.ColorToNative((c >> 24) & 0xFF, (c >> 16) & 0xFF, (c >> 8) & 0xFF) | 0x1000000)
  return item
end

local function arr_open(col, clip, t0)
  if arr_rec and clip then
    col._arrseg = { clip = copy_clip(clip), t0 = t0, secs = clip_play_seconds(clip) }
  end
end

local function arr_close(col, t1)
  local seg = col._arrseg
  col._arrseg = nil
  if not seg then return end
  t1 = t1 or (transport_playing() and now_pos() or last_play_pos)
  if not seg.clip.loop then t1 = math.min(t1, seg.t0 + seg.secs) end
  if create_arr_item(column_track(col), seg.clip, seg.t0, t1) then
    reaper.UpdateArrange()
    reaper.Undo_OnStateChange('ReaSession: record clip to arrangement')
  end
end

local function column_has_audio(col)
  return col._play ~= nil or (col._previews ~= nil and next(col._previews) ~= nil)
end

-- Stop everything sounding in the column (except a launch that is armed and waiting).
local function stop_play(col)
  arr_close(col)
  local armed = col._pending and col._pending.preview
  if col._previews then
    for p in pairs(col._previews) do
      if p ~= armed then
        stop_preview(p)
        col._previews[p] = nil
      end
    end
  end
  if col._play and col._play.preview ~= armed then stop_preview(col._play.preview) end
  col._play = nil
end

local function cancel_pending(col)
  local p = col._pending and col._pending.preview
  if p then
    stop_preview(p)
    if col._previews then col._previews[p] = nil end
  end
  col._pending = nil
end

local function stop_all_now()
  if not state then return end
  for _, col in ipairs(state.columns) do
    cancel_pending(col)
    stop_play(col)
  end
end

-- Next quantization point at/after `now`.
-- Returns: target time, start of the bar before it (for SWS bar alignment), align-able?
local function next_quant_time(now, qidx)
  local q = QUANT[qidx or state.quantize] or QUANT[state.quantize]
  if q.kind == 'none' then return now, now, false end
  if q.kind == 'qn' then
    local qn = reaper.TimeMap2_timeToQN(0, now)
    local target = math.ceil(qn / q.qn - 1e-6) * q.qn
    return reaper.TimeMap2_QNToTime(0, target), now, false
  end
  local _, measure = reaper.TimeMap2_timeToBeats(0, now)
  measure = math.floor(measure or 0)
  local mstart = reaper.TimeMap2_beatsToTime(0, 0, measure)
  local target = (now - mstart < 0.002) and measure or measure + 1
  target = math.ceil(target / q.bars) * q.bars
  local t = reaper.TimeMap2_beatsToTime(0, 0, target)
  local prev_bar = reaper.TimeMap2_beatsToTime(0, 0, target - 1)
  return t, prev_bar, state.sample_sync and (t - now) > 0.08
end

local function start_transport_on_grid()
  local cur = reaper.GetCursorPosition()
  if QUANT[state.quantize].kind ~= 'none' then
    local _, m = reaper.TimeMap2_timeToBeats(0, cur)
    cur = reaper.TimeMap2_beatsToTime(0, 0, math.floor(m or 0))
    reaper.SetEditCurPos(cur, false, false)
  end
  reaper.OnPlayButton()
  was_playing = true
  return cur
end

-- When should a launch/stop happen? Starts the transport if necessary.
local function launch_time(qidx)
  if not transport_playing() then
    local t = start_transport_on_grid()
    return { t = t, prev_bar = t, align = false, created = t }
  end
  local now = now_pos()
  local t, prev_bar, align = next_quant_time(now, qidx)
  return { t = t, prev_bar = prev_bar, align = align, created = now }
end

local function clip_quant(clip)
  if clip and clip.quant and clip.quant > 0 and QUANT[clip.quant] then return clip.quant end
  return state.quantize
end

local function launch_clip(ci, s, lt)
  local col = state.columns[ci]
  local clip = slot_clip(col, s)
  if not clip then return end
  if not ensure_source(clip) then return end
  lt = lt or launch_time(clip_quant(clip))
  cancel_pending(col)
  col._pending = { action = 'launch', slot = s, t = lt.t, prev_bar = lt.prev_bar,
                   align = lt.align, created = lt.created }
end

local function stop_column(ci, lt)
  local col = state.columns[ci]
  if not col then return end
  cancel_pending(col)
  if not column_has_audio(col) then return end
  if not transport_playing() then stop_play(col) return end
  lt = lt or launch_time(clip_quant(col._play and slot_clip(col, col._play.slot)))
  col._pending = { action = 'stop', t = lt.t, created = lt.created }
end

-- User "press" on a clip: honours the clip's launch mode.
local function trigger_clip(ci, s)
  local col = state.columns[ci]
  local clip = slot_clip(col, s)
  if not clip then stop_column(ci) return end
  local mode = LAUNCH_MODES[clip.mode or 1]
  local pend = col._pending
  local playing_this = col._play and col._play.slot == s
  local stopping = pend and pend.action == 'stop' and not pend.follow
  if mode == 'Toggle' and playing_this and not stopping then
    stop_column(ci)
  else
    launch_clip(ci, s)
  end
end

-- User "release" (mouse up / note off): only matters for Gate clips.
local function release_clip(ci, s)
  local col = state.columns[ci]
  local clip = slot_clip(col, s)
  if not clip or LAUNCH_MODES[clip.mode or 1] ~= 'Gate' then return end
  local pend = col._pending
  if (col._play and col._play.slot == s) or (pend and pend.action == 'launch' and pend.slot == s) then
    stop_column(ci)
  end
end

local function pick_follow_slot(col, s, action)
  local n = #state.scenes
  local filled = {}
  for i = 1, n do if col.slots[i] then filled[#filled + 1] = i end end
  if #filled == 0 then return nil end
  if action == 'Again' then return s
  elseif action == 'Next' then
    for k = 1, n do local i = (s - 1 + k) % n + 1 if col.slots[i] then return i end end
  elseif action == 'Previous' then
    for k = 1, n do local i = (s - 1 - k) % n + 1 if col.slots[i] then return i end end
  elseif action == 'First' then return filled[1]
  elseif action == 'Last' then return filled[#filled]
  elseif action == 'Random' then return filled[math.random(#filled)]
  elseif action == 'Other' then
    if #filled == 1 then return filled[1] end
    local others = {}
    for _, i in ipairs(filled) do if i ~= s then others[#others + 1] = i end end
    return others[math.random(#others)]
  end
end

-- Called when a clip actually starts at project time t_start.
local function schedule_follow(col, s, clip, t_start)
  local action = FOLLOW[clip.follow or 1]
  if not action or action == 'None' then return end
  local bars = clip.follow_bars or 1
  if bars <= 0 then return end
  local qn0 = reaper.TimeMap2_timeToQN(0, t_start)
  local t = reaper.TimeMap2_QNToTime(0, qn0 + bars * qn_per_bar())
  local _, m = reaper.TimeMap2_timeToBeats(0, t)
  m = math.floor(m or 0)
  local on_bar = false
  for _, mm in ipairs({ m, m + 1 }) do
    local ms = reaper.TimeMap2_beatsToTime(0, 0, mm)
    if math.abs(t - ms) < 0.002 then on_bar, t, m = true, ms, mm break end
  end
  local prev_bar = on_bar and reaper.TimeMap2_beatsToTime(0, 0, m - 1) or t
  if action == 'Stop' then
    col._pending = { action = 'stop', t = t, created = t_start, follow = true }
    return
  end
  local target = pick_follow_slot(col, s, action)
  if not target then return end
  col._pending = { action = 'launch', slot = target, t = t, prev_bar = prev_bar,
                   align = state.sample_sync and on_bar, created = t_start, follow = true }
end

local function launch_scene(s)
  -- a scene named e.g. "Chorus 128 BPM" sets the project tempo
  local name = state.scenes[s] and state.scenes[s].name or ''
  local bpm = tonumber(name:match('(%d+%.?%d*)%s*[Bb][Pp][Mm]') or '')
  if bpm and bpm >= 20 and bpm <= 400 then reaper.SetCurrentBPM(0, bpm, true) end
  local lt = launch_time()
  for ci, col in ipairs(state.columns) do
    if slot_clip(col, s) then launch_clip(ci, s, lt) else stop_column(ci, lt) end
  end
  sel = { kind = 'scene', s = s }
end

local function stop_all_clips()
  if not transport_playing() then stop_all_now() return end
  local lt = launch_time()
  for ci in ipairs(state.columns) do stop_column(ci, lt) end
end

local function check_project_switch()
  local proj, fn = reaper.EnumProjects(-1)
  if proj ~= cur_proj or fn ~= cur_proj_fn then
    if state then stop_all_now() end
    rec = nil
    cur_proj, cur_proj_fn = proj, fn
    load_state()
  end
end

local function tick_engine()
  check_project_switch()
  local playing = transport_playing()
  if was_playing and not playing then
    if state.stop_with_transport then stop_all_now()
    else for _, col in ipairs(state.columns) do cancel_pending(col) end end
  end
  was_playing = playing

  local now = now_pos()
  if playing then last_play_pos = now end
  local bpm = reaper.Master_GetTempo()
  local bpm_changed = last_bpm and bpm ~= last_bpm
  last_bpm = bpm

  for _, col in ipairs(state.columns) do
    -- playing clip still alive?
    if col._play then
      local pos = preview_alive_pos(col._play.preview)
      local clip = slot_clip(col, col._play.slot)
      if pos then
        col._play.pos = pos
        if bpm_changed and clip and clip.warp then
          reaper.CF_Preview_SetValue(col._play.preview, 'D_PLAYRATE', clip_rate(clip))
        end
      elseif not (clip and clip.loop) then
        -- a one-shot that reached its end
        arr_close(col)
        if col._previews then col._previews[col._play.preview] = nil end
        col._play = nil
      else
        -- position unavailable: estimate it from the project clock, keep the clip "playing"
        local len = clip._len or 0
        if len > 0 and col._play.t0 then col._play.pos = math.max(0, now - col._play.t0) * clip_rate(clip) % len end
      end
    end

    local pend = col._pending
    if pend and playing then
      -- transport jumped backwards (loop / seek): reschedule
      if now < pend.created - 0.05 then
        if pend.preview then stop_preview(pend.preview) pend.preview = nil end
        local t, prev_bar, align = next_quant_time(now, clip_quant(slot_clip(col, pend.slot)))
        pend.t, pend.prev_bar, pend.align, pend.created = t, prev_bar, align, now
      end
      if pend.action == 'launch' then
        local clip = slot_clip(col, pend.slot)
        if not clip then
          cancel_pending(col)
        else
          -- arm a sample-accurate, bar-aligned preview during the bar before the target
          if pend.align and not pend.preview and now >= pend.prev_bar + 0.01 and now < pend.t - 0.06 then
            pend.preview = start_preview(col, clip, 0, true)
            pend.align = pend.preview ~= nil
          end
          if now >= pend.t then
            local p = pend.preview -- armed bar-aligned preview (kept even if its position can't be read)
            arr_close(col, pend.t)
            stop_play(col)
            if not p then p = start_preview(col, clip, now - pend.t, false) end
            col._pending = nil
            if p then
              col._play = { slot = pend.slot, preview = p, pos = 0, t0 = pend.t }
              arr_open(col, clip, pend.t)
              schedule_follow(col, pend.slot, clip, pend.t)
            end
          end
        end
      elseif now >= pend.t then
        arr_close(col, pend.t)
        stop_play(col)
        col._pending = nil
      end
    end
  end
  gc_sources()
end

------------------------------------------------------------------------------
-- Editing operations
------------------------------------------------------------------------------
local function set_clip(ci, s, clip)
  local col = state.columns[ci]
  local old = col.slots[s]
  if old and old ~= clip then
    if col._play and col._play.slot == s then stop_play(col) end
    if col._pending and col._pending.slot == s then cancel_pending(col) end
    trash_source(old)
  end
  col.slots[s] = clip
  mark_dirty()
end

local function ensure_scenes(n)
  while #state.scenes < n do
    state.scenes[#state.scenes + 1] = { name = tostring(#state.scenes + 1) }
  end
end

local function load_files_into(ci, s, files)
  for i, fn in ipairs(files) do
    local target = s + i - 1
    ensure_scenes(target)
    set_clip(ci, target, new_clip(fn))
  end
end

local function import_selected_item(ci, s)
  local item = reaper.GetSelectedMediaItem(0, 0)
  if not item then reaper.MB('Select a media item in the arrangement first.', SCRIPT_NAME, 0) return end
  local take = reaper.GetActiveTake(item)
  if not take then return end
  local src = reaper.GetMediaItemTake_Source(take)
  while reaper.GetMediaSourceParent(src) do src = reaper.GetMediaSourceParent(src) end
  local fn = reaper.GetMediaSourceFileName(src)
  if not fn or fn == '' then
    reaper.MB('That item has no source file (e.g. in-project MIDI).\n' ..
      'Glue it to a file first, or use an audio item.', SCRIPT_NAME, 0)
    return
  end
  local _, take_name = reaper.GetSetMediaItemTakeInfo_String(take, 'P_NAME', '', false)
  set_clip(ci, s, new_clip(fn, take_name ~= '' and take_name or nil))
end

local function browse_file_into(ci, s)
  local ok, fn = reaper.GetUserFileNameForRead('', 'Load clip', '')
  if ok and fn ~= '' then load_files_into(ci, s, { fn }) end
end

local function move_clip(fc, fs, tc, ts, copy)
  if fc == tc and fs == ts then return end
  local from = state.columns[fc]
  local clip = slot_clip(from, fs)
  if not clip then return end
  if copy then
    set_clip(tc, ts, copy_clip(clip))
  else
    if from._play and from._play.slot == fs then stop_play(from) end
    if from._pending and from._pending.slot == fs then cancel_pending(from) end
    local dest = state.columns[tc].slots[ts]
    if dest and dest ~= clip then set_clip(tc, ts, nil) end
    from.slots[fs] = nil
    state.columns[tc].slots[ts] = clip
    mark_dirty()
  end
end

local function delete_clip(ci, s) set_clip(ci, s, nil) end

local function shift_runtime(col, s_from, delta)
  for _, key in ipairs({ '_play', '_pending' }) do
    local r = col[key]
    if r and r.slot and r.slot >= s_from then r.slot = r.slot + delta end
  end
end

local function insert_scene(at)
  local n = #state.scenes
  table.insert(state.scenes, at, { name = tostring(at) })
  for _, col in ipairs(state.columns) do
    for s = n, at, -1 do col.slots[s + 1] = col.slots[s] end
    col.slots[at] = nil
    shift_runtime(col, at, 1)
  end
  mark_dirty()
end

local function duplicate_scene(s)
  insert_scene(s + 1)
  state.scenes[s + 1].name = state.scenes[s].name .. ' copy'
  for _, col in ipairs(state.columns) do
    if col.slots[s] then col.slots[s + 1] = copy_clip(col.slots[s]) end
  end
end

local function delete_scene(at)
  local n = #state.scenes
  for _, col in ipairs(state.columns) do
    if col._play and col._play.slot == at then stop_play(col) end
    if col._pending and col._pending.slot == at then cancel_pending(col) end
    trash_source(col.slots[at])
    for s = at, n - 1 do col.slots[s] = col.slots[s + 1] end
    col.slots[n] = nil
    shift_runtime(col, at + 1, -1)
  end
  table.remove(state.scenes, at)
  mark_dirty()
end

local function remove_column(ci, delete_track)
  local col = state.columns[ci]
  cancel_pending(col)
  stop_play(col)
  for _, clip in pairs(col.slots) do trash_source(clip) end
  if delete_track then
    local tr = column_track(col)
    if tr then reaper.DeleteTrack(tr) end
  end
  table.remove(state.columns, ci)
  mark_dirty()
end

local function move_column(ci, delta)
  local to = ci + delta
  if to < 1 or to > #state.columns then return end
  state.columns[ci], state.columns[to] = state.columns[to], state.columns[ci]
  mark_dirty()
end

local function clip_to_arrangement(ci, s)
  local col = state.columns[ci]
  local clip = slot_clip(col, s)
  local tr = column_track(col)
  if not clip or not tr then return end
  reaper.Undo_BeginBlock()
  reaper.SetOnlyTrackSelected(tr)
  reaper.InsertMedia(clip.file, 0)
  reaper.Undo_EndBlock('ReaSession: insert clip into arrangement', -1)
end

------------------------------------------------------------------------------
-- Undo / redo (snapshots of the serialized state)
------------------------------------------------------------------------------
-- Swap in a snapshot while keeping playing clips running where they still exist.
local function restore_snapshot(str)
  local new = deserialize(str)
  if not new then return false end
  normalize_state(new)
  for ci, ncol in ipairs(new.columns) do
    local ocol = state.columns[ci]
    if ocol and ocol.guid == ncol.guid then
      ncol._track = ocol._track
      ncol._previews, ocol._previews = ocol._previews, nil
      for s, nclip in pairs(ncol.slots) do
        local oclip = ocol.slots[s]
        if oclip and oclip.file == nclip.file and (oclip.start or 0) == (nclip.start or 0)
            and (oclip.length or 0) == (nclip.length or 0) and (oclip.reverse or false) == (nclip.reverse or false) then
          nclip._src, nclip._len, nclip._missing = oclip._src, oclip._len, oclip._missing
          oclip._src = nil -- ownership moves to the restored clip
        end
      end
      local p = ocol._play
      if p then
        local nclip, oclip = ncol.slots[p.slot], ocol.slots[p.slot]
        if nclip and oclip and nclip.file == oclip.file then
          ncol._play, ocol._play = p, nil
          ncol._arrseg, ocol._arrseg = ocol._arrseg, nil
        end
      end
      local pend = ocol._pending
      if pend and (pend.action == 'stop' or ncol.slots[pend.slot]) then
        ncol._pending = pend ocol._pending = nil
      end
      if not ncol._play then stop_play(ncol) end
    end
  end
  -- Stop whatever could not be carried over. Sources of old clips are left alive on purpose:
  -- a stopping preview may still reference them (small leak, but never a dangling pointer).
  for _, ocol in ipairs(state.columns) do
    cancel_pending(ocol)
    stop_play(ocol)
  end
  state = new
  return true
end

local function undo()
  local prev = undo_stack[#undo_stack]
  if not prev then return end
  if dirty then save_state() prev = undo_stack[#undo_stack] end
  table.remove(undo_stack)
  redo_stack[#redo_stack + 1] = last_saved_str
  if restore_snapshot(prev) then write_ext(prev) end
  last_change_t = 0
end

local function redo()
  local nxt = table.remove(redo_stack)
  if not nxt then return end
  undo_stack[#undo_stack + 1] = last_saved_str
  if restore_snapshot(nxt) then write_ext(nxt) end
  last_change_t = 0
end

------------------------------------------------------------------------------
-- MIDI controller (input via REAPER's global MIDI history, LEDs via SendMIDIMessageToHardware)
------------------------------------------------------------------------------
local CTL_ROWS, CTL_COLS = 8, 8

local function ctl_clamp_bank()
  ctl_bank_c = clamp(ctl_bank_c, 0, math.max(0, #state.columns - 1))
  ctl_bank_s = clamp(ctl_bank_s, 0, math.max(0, #state.scenes - 1))
end

-- Map an incoming message to a control. kind = 'note' | 'cc'
local function ctl_map(kind, num)
  local layout = state.ctl.layout
  if layout == 1 then
    -- Launchpad Programmer mode: pads 11..88 (row 1 = bottom), right column 19..89, top row CC 91..98
    if num >= 91 and num <= 98 then
      if num == 91 then return { what = 'nav', dc = 0, ds = -1 }
      elseif num == 92 then return { what = 'nav', dc = 0, ds = 1 }
      elseif num == 93 then return { what = 'nav', dc = -1, ds = 0 }
      elseif num == 94 then return { what = 'nav', dc = 1, ds = 0 }
      elseif num == 98 then return { what = 'stopall' } end
      return nil
    end
    local row, colm = num // 10, num % 10
    if row < 1 or row > 8 then return nil end
    local r = 8 - row -- 0 = top row
    if colm == 9 then return { what = 'scene', r = r } end
    if colm >= 1 and colm <= 8 then return { what = 'clip', r = r, c = colm - 1 } end
    return nil
  end
  if kind ~= 'note' then return nil end
  local i = num - (state.ctl.base or 0)
  if i < 0 then return nil end
  if i < CTL_ROWS * CTL_COLS then
    local row, c = i // CTL_COLS, i % CTL_COLS
    local r = (layout == 3) and (CTL_ROWS - 1 - row) or row
    return { what = 'clip', r = r, c = c }
  elseif i < CTL_ROWS * CTL_COLS + CTL_ROWS then
    local row = i - CTL_ROWS * CTL_COLS
    local r = (layout == 3) and (CTL_ROWS - 1 - row) or row
    return { what = 'scene', r = r }
  elseif i == CTL_ROWS * CTL_COLS + CTL_ROWS then
    return { what = 'stopall' }
  end
end

local function ctl_handle(status, d1, d2)
  local typ = status & 0xF0
  local kind, pressed
  if typ == 0x90 then kind, pressed = 'note', d2 > 0
  elseif typ == 0x80 then kind, pressed = 'note', false
  elseif typ == 0xB0 then kind, pressed = 'cc', d2 > 0
  else return end
  local key = kind .. d1
  local m = ctl_map(kind, d1)
  if not m then return end
  if m.what == 'clip' then
    local ci, s = m.c + 1 + ctl_bank_c, m.r + 1 + ctl_bank_s
    if pressed then
      if state.columns[ci] and s <= #state.scenes then
        trigger_clip(ci, s)
        ctl_held[key] = { ci, s }
      end
    elseif ctl_held[key] then
      release_clip(ctl_held[key][1], ctl_held[key][2])
      ctl_held[key] = nil
    end
  elseif not pressed then
    return
  elseif m.what == 'scene' then
    local s = m.r + 1 + ctl_bank_s
    if s <= #state.scenes then launch_scene(s) end
  elseif m.what == 'nav' then
    ctl_bank_c, ctl_bank_s = ctl_bank_c + m.dc, ctl_bank_s + m.ds
    ctl_clamp_bank()
  elseif m.what == 'stopall' then
    stop_all_clips()
  end
end

local function ctl_poll()
  if not state.ctl.enabled or not reaper.MIDI_GetRecentInputEvent then ctl_last_seq = nil return end
  local events, newest = {}, nil
  for idx = 0, 127 do
    local seq, buf, _, dev = reaper.MIDI_GetRecentInputEvent(idx)
    if not seq or seq == 0 or (ctl_last_seq and seq <= ctl_last_seq) then break end
    newest = newest or seq
    local dev_idx = (dev or 0) & 0xFFFF
    if state.ctl.in_dev < 0 or dev_idx == state.ctl.in_dev then
      events[#events + 1] = buf
    end
    if not ctl_last_seq then break end -- first poll: only latch, ignore old history
  end
  if newest then
    if ctl_last_seq then
      for i = #events, 1, -1 do
        local buf = events[i]
        if #buf >= 3 then ctl_handle(buf:byte(1), buf:byte(2), buf:byte(3)) end
      end
    end
    ctl_last_seq = newest
  end
end

local function nearest_palette_index(col)
  local r, g, b = (col >> 24) & 0xFF, (col >> 16) & 0xFF, (col >> 8) & 0xFF
  local best, bd = 1, math.huge
  for i, pc in ipairs(PALETTE) do
    local pr, pg, pb = (pc >> 24) & 0xFF, (pc >> 16) & 0xFF, (pc >> 8) & 0xFF
    local d = (r - pr) ^ 2 + (g - pg) ^ 2 + (b - pb) ^ 2
    if d < bd then best, bd = i, d end
  end
  return best
end

local function ctl_send(key, status, num, val)
  local e = ctl_leds[key]
  if e and e[1] == status and e[2] == num and e[3] == val then return end
  ctl_leds[key] = { status, num, val }
  reaper.SendMIDIMessageToHardware(state.ctl.out_dev, string.char(status, num, val))
end

-- returns value, channel (0 = static, 1 = flash, 2 = pulse; Launchpad convention)
local function ctl_cell_led(ci, s)
  local col = state.columns[ci]
  if not col or s > #state.scenes then return 0, 0 end
  local clip = col.slots[s]
  local pend = col._pending
  local playing = col._play and col._play.slot == s
  local queued = pend and pend.action == 'launch' and pend.slot == s and not pend.follow
  local stopping = pend and pend.action == 'stop' and playing and not pend.follow
  local lp = state.ctl.layout == 1
  if not clip then return 0, 0 end
  if queued or stopping then return lp and LP_PLAYING or 2, lp and 1 or 0 end
  if playing then return lp and LP_PLAYING or 1, lp and 2 or 0 end
  if lp then return LP_COLORS[nearest_palette_index(clip.color or PALETTE[1])] or 3, 0 end
  return 5, 0
end

local function ctl_update_leds()
  if not state.ctl.enabled or state.ctl.out_dev < 0 then return end
  ctl_clamp_bank()
  local lp = state.ctl.layout == 1
  for r = 0, CTL_ROWS - 1 do
    local s = r + 1 + ctl_bank_s
    for c = 0, CTL_COLS - 1 do
      local val, ch = ctl_cell_led(c + 1 + ctl_bank_c, s)
      local num
      if lp then num = (8 - r) * 10 + c + 1
      else
        local row = (state.ctl.layout == 3) and (CTL_ROWS - 1 - r) or r
        num = (state.ctl.base or 0) + row * CTL_COLS + c
      end
      if num <= 127 then ctl_send('p' .. num, 0x90 | ch, num, val) end
    end
    -- scene button
    local scene_val = 0
    if s <= #state.scenes then
      scene_val = lp and LP_SCENE or 0
      for _, col in ipairs(state.columns) do
        if col._play and col._play.slot == s then scene_val = lp and LP_PLAYING or 1 break end
      end
    end
    if lp then
      ctl_send('s' .. r, 0xB0, (8 - r) * 10 + 9, scene_val)
    else
      local row = (state.ctl.layout == 3) and (CTL_ROWS - 1 - r) or r
      local num = (state.ctl.base or 0) + CTL_ROWS * CTL_COLS + row
      if num <= 127 then ctl_send('s' .. r, 0x90, num, scene_val) end
    end
  end
end

local function ctl_clear_leds()
  if state and state.ctl and state.ctl.out_dev >= 0 then
    for _, e in pairs(ctl_leds) do
      local base_status = ((e[1] & 0xF0) == 0xB0) and 0xB0 or 0x90
      reaper.SendMIDIMessageToHardware(state.ctl.out_dev, string.char(base_status, e[2], 0))
    end
  end
  ctl_leds = {}
end

------------------------------------------------------------------------------
-- Recording into slots
--   Uses REAPER's time-selection auto-punch on the column's track only, then
--   trims + glues the recorded item to a file, loads it into the slot and
--   removes the item from the arrangement.
------------------------------------------------------------------------------
local function is_recording() return (reaper.GetPlayState() & 4) == 4 end

local function item_guid(it)
  local _, g = reaper.GetSetMediaItemInfo_String(it, 'GUID', '', false)
  return g
end

local function track_item_guids(tr)
  local set = {}
  for i = 0, reaper.CountTrackMediaItems(tr) - 1 do set[item_guid(reaper.GetTrackMediaItem(tr, i))] = true end
  return set
end

local function new_track_items(tr, before)
  local list = {}
  if not reaper.ValidatePtr2(0, tr, 'MediaTrack*') then return list end
  for i = 0, reaper.CountTrackMediaItems(tr) - 1 do
    local it = reaper.GetTrackMediaItem(tr, i)
    if not before[item_guid(it)] then list[#list + 1] = it end
  end
  return list
end

local function current_rec_mode()
  for _, cmd in ipairs({ CMD_RECMODE_NORMAL, CMD_RECMODE_ITEM, CMD_RECMODE_TIMESEL }) do
    if reaper.GetToggleCommandState(cmd) == 1 then return cmd end
  end
  return CMD_RECMODE_NORMAL
end

local function track_armed(tr) return tr and reaper.GetMediaTrackInfo_Value(tr, 'I_RECARM') > 0 end

local function restore_rec_settings(r)
  local sv = r.saved
  reaper.GetSet_LoopTimeRange2(0, true, false, sv.ts1, sv.ts2, false)
  reaper.Main_OnCommand(sv.mode, 0)
  reaper.GetSetRepeat(sv.repeat_on)
  for _, o in ipairs(sv.arms) do
    if reaper.ValidatePtr2(0, o, 'MediaTrack*') then reaper.SetMediaTrackInfo_Value(o, 'I_RECARM', 1) end
  end
  if reaper.ValidatePtr2(0, r.track, 'MediaTrack*') then
    reaper.SetMediaTrackInfo_Value(r.track, 'I_RECARM', sv.own_arm)
  end
end

local function start_record(ci, s)
  if rec then return end
  local col = state.columns[ci]
  local tr = col and column_track(col)
  if not tr then reaper.MB('This column has no REAPER track.', SCRIPT_NAME, 0) return end
  if col.slots[s] then return end
  if is_recording() then reaper.MB('REAPER is already recording.', SCRIPT_NAME, 0) return end

  local saved = { mode = current_rec_mode(), arms = {}, repeat_on = reaper.GetSetRepeat(-1),
                  own_arm = reaper.GetMediaTrackInfo_Value(tr, 'I_RECARM') }
  saved.ts1, saved.ts2 = reaper.GetSet_LoopTimeRange2(0, false, false, 0, 0, false)

  local playing = transport_playing()
  local t, preroll_start
  if playing then
    t = next_quant_time(now_pos(), state.quantize)
  else
    -- one bar of pre-roll from the start of the current bar
    local _, m = reaper.TimeMap2_timeToBeats(0, reaper.GetCursorPosition())
    m = math.floor(m or 0)
    preroll_start = reaper.TimeMap2_beatsToTime(0, 0, m)
    t = reaper.TimeMap2_beatsToTime(0, 0, m + 1)
  end
  local bars = REC_LENGTHS[state.rec_len].bars
  local t_end
  if bars > 0 then
    t_end = reaper.TimeMap2_QNToTime(0, reaper.TimeMap2_timeToQN(0, t) + bars * qn_per_bar())
  end

  -- record only this track
  for i = 0, reaper.CountTracks(0) - 1 do
    local o = reaper.GetTrack(0, i)
    if o ~= tr and reaper.GetMediaTrackInfo_Value(o, 'I_RECARM') > 0 then
      saved.arms[#saved.arms + 1] = o
      reaper.SetMediaTrackInfo_Value(o, 'I_RECARM', 0)
    end
  end
  reaper.SetMediaTrackInfo_Value(tr, 'I_RECARM', 1)
  reaper.GetSetRepeat(0) -- the punch range must not loop playback
  reaper.GetSet_LoopTimeRange2(0, true, false, t, t_end or (t + 3600), false)
  reaper.Main_OnCommand(CMD_RECMODE_TIMESEL, 0)

  -- the column's current clip stops when recording starts
  if col._play then
    cancel_pending(col)
    col._pending = { action = 'stop', t = t, created = playing and now_pos() or t }
  end

  rec = { col = col, s = s, track = tr, t = t, t_end = t_end, saved = saved, phase = 'recording',
          before = track_item_guids(tr), bpm = reaper.Master_GetTempo(), started = reaper.time_precise() }

  if not playing then reaper.SetEditCurPos(preroll_start, false, false) end
  reaper.Main_OnCommand(CMD_RECORD, 0)
  was_playing = true
end

local function cancel_record()
  if not rec then return end
  if is_recording() then reaper.Main_OnCommand(CMD_PLAY, 0) end
  rec.phase = 'cancel'
  rec.deadline = reaper.time_precise() + 3
end

-- Click on the recording slot: end at the next quantize point (or cancel if not started yet).
local function rec_slot_click()
  if not rec or rec.phase ~= 'recording' then return end
  local now = now_pos()
  if now < rec.t then cancel_record() return end
  local t = next_quant_time(now, state.quantize)
  if t <= rec.t + 0.05 then
    t = reaper.TimeMap2_QNToTime(0, reaper.TimeMap2_timeToQN(0, rec.t) + qn_per_bar())
  end
  if not rec.t_end or t < rec.t_end then rec.t_end = t end
end

local function finish_record()
  local r = rec
  rec = nil
  local tr = r.track
  local t1, t2 = r.t, r.t_end
  local clip
  reaper.Undo_BeginBlock()
  reaper.PreventUIRefresh(1)

  if r.phase ~= 'cancel' and t2 and t2 > t1 + 0.05 then
    local best, best_ov
    for _, it in ipairs(new_track_items(tr, r.before)) do
      local p = reaper.GetMediaItemInfo_Value(it, 'D_POSITION')
      local l = reaper.GetMediaItemInfo_Value(it, 'D_LENGTH')
      local ov = math.min(p + l, t2) - math.max(p, t1)
      if ov > 0 and (not best_ov or ov > best_ov) then best, best_ov = it, ov end
    end
    local take = best and reaper.GetActiveTake(best)
    if take and not reaper.TakeIsMIDI(take) then
      -- trim the item to exactly [t1, t2]
      local p = reaper.GetMediaItemInfo_Value(best, 'D_POSITION')
      if p < t1 then
        local d = t1 - p
        reaper.SetMediaItemTakeInfo_Value(take, 'D_STARTOFFS', reaper.GetMediaItemTakeInfo_Value(take, 'D_STARTOFFS') + d)
        reaper.SetMediaItemInfo_Value(best, 'D_POSITION', t1)
        reaper.SetMediaItemInfo_Value(best, 'D_LENGTH', reaper.GetMediaItemInfo_Value(best, 'D_LENGTH') - d)
      end
      p = reaper.GetMediaItemInfo_Value(best, 'D_POSITION')
      if p + reaper.GetMediaItemInfo_Value(best, 'D_LENGTH') > t2 then
        reaper.SetMediaItemInfo_Value(best, 'D_LENGTH', t2 - p)
      end
      reaper.SetMediaItemInfo_Value(best, 'D_FADEINLEN', 0)
      reaper.SetMediaItemInfo_Value(best, 'D_FADEOUTLEN', 0)
      reaper.SetMediaItemInfo_Value(best, 'D_FADEINLEN_AUTO', 0)
      reaper.SetMediaItemInfo_Value(best, 'D_FADEOUTLEN_AUTO', 0)
      -- glue so the file matches the clip exactly
      reaper.SelectAllMediaItems(0, false)
      reaper.SetMediaItemSelected(best, true)
      reaper.Main_OnCommand(CMD_GLUE_IGNORE_TIMESEL, 0)
      local glued = reaper.GetSelectedMediaItem(0, 0) or best
      local gtake = reaper.GetActiveTake(glued)
      local fn = gtake and reaper.GetMediaSourceFileName(reaper.GetMediaItemTake_Source(gtake), '')
      if fn and fn ~= '' then
        clip = new_clip(fn, 'Rec ' .. os.date('%H:%M:%S'))
        clip.bpm = r.bpm
        clip.loop, clip.warp = true, true
        clip.follow_bars = math.max(1, math.floor((reaper.TimeMap2_timeToQN(0, t2) - reaper.TimeMap2_timeToQN(0, t1)) / qn_per_bar() + 0.5))
      end
    end
  end

  -- keep only the file: remove every item recorded on the track during this pass
  for _, it in ipairs(new_track_items(tr, r.before)) do reaper.DeleteTrackMediaItem(tr, it) end
  restore_rec_settings(r)
  reaper.PreventUIRefresh(-1)
  reaper.UpdateArrange()
  reaper.Undo_EndBlock('ReaSession: record clip', -1)

  if not clip then return end
  local ci
  for i, c in ipairs(state.columns) do if c == r.col then ci = i break end end
  if not ci then return end
  local s = r.s
  while r.col.slots[s] do s = s + 1 end -- slot got filled meanwhile: use the next free one
  ensure_scenes(s)
  set_clip(ci, s, clip)

  -- continue seamlessly: the new clip starts playing where the recording ended
  if state.rec_launch and transport_playing() then
    local col = r.col
    cancel_pending(col)
    stop_play(col)
    local p = start_preview(col, clip, now_pos() - t2, false)
    if p then
      col._play = { slot = s, preview = p, pos = 0, t0 = t2 }
      arr_open(col, clip, t2)
      schedule_follow(col, s, clip, t2)
    end
  end
end

local function tick_rec()
  if not rec then return end
  local now = now_pos()
  local wall = reaper.time_precise()
  if rec.phase == 'recording' then
    if is_recording() then
      rec.last_pos = now
      if rec.t_end and now >= rec.t_end + 0.03 then
        reaper.Main_OnCommand(CMD_PLAY, 0) -- leave record mode, keep playing
        rec.phase, rec.deadline = 'collect', wall + 3
      end
    elseif wall - rec.started > 1.0 then
      -- recording was ended from REAPER (stop/play pressed)
      local last = rec.last_pos or rec.t
      rec.t_end = rec.t_end and math.min(rec.t_end, last) or last
      rec.phase, rec.deadline = 'collect', wall + 3
    end
  end
  if rec.phase == 'collect' or rec.phase == 'cancel' then
    if not is_recording() then
      finish_record()
    elseif wall > rec.deadline then
      restore_rec_settings(rec)
      rec = nil
    end
  end
end

local function update_live_preview(col, s, clip)
  if col._play and col._play.slot == s then
    local p = col._play.preview
    reaper.CF_Preview_SetValue(p, 'D_VOLUME', clip.gain or 1)
    reaper.CF_Preview_SetValue(p, 'B_LOOP', clip.loop and 1 or 0)
    reaper.CF_Preview_SetValue(p, 'D_PLAYRATE', clip_rate(clip))
    reaper.CF_Preview_SetValue(p, 'D_PITCH', clip.pitch or 0)
  end
end

------------------------------------------------------------------------------
-- UI
------------------------------------------------------------------------------
------------------------------------------------------------------------------
-- Clip editing support
------------------------------------------------------------------------------
-- Rebuild a clip's source after its section (start/length/reverse) changed.
-- A playing clip is restarted in phase on the new source.
local function rebuild_clip_source(col, s, clip)
  local old = clip._src
  clip._src, clip._len, clip._missing = nil, nil, nil
  ensure_source(clip)
  if col and clip._src then
    local pend = col._pending
    if pend and pend.slot == s and pend.preview then
      stop_preview(pend.preview)
      if col._previews then col._previews[pend.preview] = nil end
      pend.preview = nil
    end
    if col._play and col._play.slot == s then
      local t0 = col._play.t0
      local seg = col._arrseg
      col._arrseg = nil -- keep the arrangement segment running across the restart
      stop_play(col)
      col._arrseg = seg
      local offset = (transport_playing() and t0) and (now_pos() - t0) or 0
      local p = start_preview(col, clip, offset, false)
      if p then col._play = { slot = s, preview = p, pos = 0, t0 = t0 or now_pos() } end
    end
  end
  if old then src_trash[#src_trash + 1] = { src = old, t = reaper.time_precise() } end
end

local PEAK_RES = 1024

-- Waveform peaks for the whole file (built incrementally, cached on the clip).
local function clip_peaks(clip)
  if clip._peaks then return clip._peaks end
  if not clip._peak_src then
    if not clip.file or not reaper.file_exists(clip.file) then return nil end
    clip._peak_src = reaper.PCM_Source_CreateFromFile(clip.file)
    if not clip._peak_src then return nil end
    clip._peak_state = (reaper.PCM_Source_BuildPeaks(clip._peak_src, 0) ~= 0) and 'building' or 'ready'
  end
  local ps = clip._peak_src
  if clip._peak_state == 'building' then
    if reaper.PCM_Source_BuildPeaks(ps, 1) ~= 0 then return nil end
    reaper.PCM_Source_BuildPeaks(ps, 2)
    clip._peak_state = 'ready'
  end
  local flen = source_seconds(ps)
  if flen <= 0 then return nil end
  local nch = math.max(1, math.min(2, reaper.GetMediaSourceNumChannels(ps)))
  local n = PEAK_RES
  local buf = reaper.new_array(n * nch * 2)
  local rv = reaper.PCM_Source_GetPeaks(ps, n / flen, 0, nch, n, 0, buf)
  local cnt = math.floor(rv or 0) & 0xFFFFF
  local t = buf.table()
  local mx, mn = {}, {}
  for i = 0, cnt - 1 do
    local hi, lo = 0, 0
    for ch = 1, nch do
      local a = t[i * nch + ch] or 0
      local b = t[n * nch + i * nch + ch] or 0
      if a > hi then hi = a end
      if b < lo then lo = b end
    end
    mx[i + 1], mn[i + 1] = hi, lo
  end
  clip._peaks = { n = cnt, max = mx, min = mn, flen = flen }
  return clip._peaks
end

------------------------------------------------------------------------------
-- Scenes -> arrangement
------------------------------------------------------------------------------
local function scene_length_qn(s)
  local qpb, bpm = qn_per_bar(), reaper.Master_GetTempo()
  local bars = 0
  for _, col in ipairs(state.columns) do
    local clip = col.slots[s]
    if clip and ensure_source(clip) then
      bars = math.max(bars, math.ceil(clip_play_seconds(clip) * bpm / 60 / qpb - 0.02))
    end
  end
  return bars * qpb
end

local function export_scene(s, t)
  local qn = scene_length_qn(s)
  if qn <= 0 then return t end
  local t_end = reaper.TimeMap2_QNToTime(0, reaper.TimeMap2_timeToQN(0, t) + qn)
  for _, col in ipairs(state.columns) do
    local clip = col.slots[s]
    if clip then
      local e = clip.loop and t_end or math.min(t_end, t + clip_play_seconds(clip))
      create_arr_item(column_track(col), clip, t, e)
    end
  end
  return t_end
end

-- Lay the given scenes out one after another, starting at the bar of the edit cursor.
local function export_scenes(list)
  local _, m = reaper.TimeMap2_timeToBeats(0, reaper.GetCursorPosition())
  local t = reaper.TimeMap2_beatsToTime(0, 0, math.floor(m or 0))
  reaper.Undo_BeginBlock()
  reaper.PreventUIRefresh(1)
  for _, s in ipairs(list) do t = export_scene(s, t) end
  reaper.PreventUIRefresh(-1)
  reaper.UpdateArrange()
  reaper.Undo_EndBlock('ReaSession: export scenes to arrangement', -1)
end

local function export_all_scenes()
  local list = {}
  for s = 1, #state.scenes do list[#list + 1] = s end
  export_scenes(list)
end

local function set_arr_rec(on)
  if not on then
    for _, col in ipairs(state.columns) do arr_close(col) end
  end
  arr_rec = on
end

local ctx = ImGui.CreateContext(SCRIPT_NAME)

local THEME = {
  { ImGui.Col_WindowBg,         C.bg },
  { ImGui.Col_ChildBg,          C.panel },
  { ImGui.Col_PopupBg,          0x2A2A2AF8 },
  { ImGui.Col_Border,           0x111111FF },
  { ImGui.Col_FrameBg,          0x3A3A3AFF },
  { ImGui.Col_FrameBgHovered,   0x464646FF },
  { ImGui.Col_FrameBgActive,    0x505050FF },
  { ImGui.Col_Button,           0x3C3C3CFF },
  { ImGui.Col_ButtonHovered,    0x4C4C4CFF },
  { ImGui.Col_ButtonActive,     0x5A5A5AFF },
  { ImGui.Col_Header,           0x4A4A4AFF },
  { ImGui.Col_HeaderHovered,    0x5A5A5AFF },
  { ImGui.Col_HeaderActive,     0x666666FF },
  { ImGui.Col_SliderGrab,       C.accent },
  { ImGui.Col_SliderGrabActive, 0xFFC27AFF },
  { ImGui.Col_CheckMark,        C.accent },
  { ImGui.Col_Text,             C.text },
  { ImGui.Col_TextDisabled,     C.text_dim },
  { ImGui.Col_TitleBg,          0x161616FF },
  { ImGui.Col_TitleBgActive,    0x202020FF },
  { ImGui.Col_ScrollbarBg,      0x1E1E1EFF },
}

local function push_theme()
  for _, c in ipairs(THEME) do ImGui.PushStyleColor(ctx, c[1], c[2]) end
  ImGui.PushStyleVar(ctx, ImGui.StyleVar_FrameRounding, 2)
  ImGui.PushStyleVar(ctx, ImGui.StyleVar_ItemSpacing, 6, 4)
end

local function pop_theme()
  ImGui.PopStyleVar(ctx, 2)
  ImGui.PopStyleColor(ctx, #THEME)
end

local function colored_button(label, active, on_col, w, h)
  local n = 0
  if active then
    ImGui.PushStyleColor(ctx, ImGui.Col_Button, on_col)
    ImGui.PushStyleColor(ctx, ImGui.Col_ButtonHovered, shade(on_col, 1.1))
    ImGui.PushStyleColor(ctx, ImGui.Col_Text, C.text_dark)
    n = 3
  end
  local rv = ImGui.Button(ctx, label, w or 0, h or 0)
  if n > 0 then ImGui.PopStyleColor(ctx, n) end
  return rv
end

local function draw_play_triangle(dl, x, y, size, col)
  ImGui.DrawList_AddTriangleFilled(dl, x, y, x, y + size, x + size * 0.85, y + size / 2, col)
end

local function draw_stop_square(dl, x, y, size, col)
  ImGui.DrawList_AddRectFilled(dl, x, y, x + size, y + size, col)
end

local function draw_meter(dl, x, y, w, h, tr)
  ImGui.DrawList_AddRectFilled(dl, x, y, x + w, y + h, 0x111111FF)
  local cw = (w - 1) / 2
  for ch = 0, 1 do
    local db = lin_to_db(reaper.Track_GetPeakInfo(tr, ch))
    local frac = clamp((db + 60) / 66, 0, 1)
    local col = db > -0.5 and C.meter_hi or (db > -12 and C.meter_mid or C.meter_lo)
    local mx = x + ch * (cw + 1)
    ImGui.DrawList_AddRectFilled(dl, mx, y + h * (1 - frac), mx + cw, y + h, col)
  end
end

-- toolbar -------------------------------------------------------------------
local function draw_toolbar()
  local playing = transport_playing()
  if colored_button(' > ##play', playing, C.play, 30) then
    if playing then reaper.OnPlayButton() else start_transport_on_grid() end
  end
  if ImGui.IsItemHovered(ctx) then ImGui.SetTooltip(ctx, 'Play (Space)') end
  ImGui.SameLine(ctx)
  if ImGui.Button(ctx, ' [] ##stop', 30) then reaper.OnStopButton() end
  if ImGui.IsItemHovered(ctx) then ImGui.SetTooltip(ctx, 'Stop transport') end

  ImGui.SameLine(ctx, 0, 14)
  ImGui.SetNextItemWidth(ctx, 80)
  local bpm = reaper.Master_GetTempo()
  local rv, nb = ImGui.DragDouble(ctx, '##bpm', bpm, 0.1, 20, 400, '%.2f BPM')
  if rv then reaper.SetCurrentBPM(0, nb, true) end

  ImGui.SameLine(ctx, 0, 14)
  local pos = now_pos()
  local _, measure, _, _, _ = reaper.TimeMap2_timeToBeats(0, pos)
  local beat_in_bar = reaper.TimeMap2_timeToBeats(0, pos)
  ImGui.AlignTextToFramePadding(ctx)
  ImGui.Text(ctx, string.format('%3d.%d', math.floor(measure or 0) + 1, math.floor(beat_in_bar or 0) + 1))

  ImGui.SameLine(ctx, 0, 14)
  ImGui.Text(ctx, 'Quantize')
  ImGui.SameLine(ctx)
  ImGui.SetNextItemWidth(ctx, 80)
  if ImGui.BeginCombo(ctx, '##quant', QUANT[state.quantize].label) then
    for i, q in ipairs(QUANT) do
      if ImGui.Selectable(ctx, q.label, i == state.quantize) then state.quantize = i mark_dirty() end
    end
    ImGui.EndCombo(ctx)
  end

  ImGui.SameLine(ctx, 0, 14)
  ImGui.Text(ctx, 'Rec')
  ImGui.SameLine(ctx)
  ImGui.SetNextItemWidth(ctx, 80)
  if ImGui.BeginCombo(ctx, '##reclen', REC_LENGTHS[state.rec_len].label) then
    for i, r in ipairs(REC_LENGTHS) do
      if ImGui.Selectable(ctx, r.label, i == state.rec_len) then state.rec_len = i mark_dirty() end
    end
    ImGui.EndCombo(ctx)
  end
  if ImGui.IsItemHovered(ctx) then
    ImGui.SetTooltip(ctx, 'Recording length. "Open" records until you click the slot again.')
  end

  ImGui.SameLine(ctx, 0, 14)
  if ImGui.Button(ctx, '+ Track') then add_column_new_track() end
  if ImGui.IsItemHovered(ctx) then ImGui.SetTooltip(ctx, 'Add a column with a new REAPER track') end
  ImGui.SameLine(ctx)
  if ImGui.Button(ctx, '+ From selected') then add_columns_from_selected_tracks() end
  if ImGui.IsItemHovered(ctx) then ImGui.SetTooltip(ctx, 'Add a column for each selected REAPER track') end
  ImGui.SameLine(ctx)
  if ImGui.Button(ctx, '+ Scene') then insert_scene(#state.scenes + 1) end

  ImGui.SameLine(ctx, 0, 14)
  ImGui.BeginDisabled(ctx, #undo_stack == 0)
  if ImGui.Button(ctx, 'Undo') then undo() end
  ImGui.EndDisabled(ctx)
  ImGui.SameLine(ctx)
  ImGui.BeginDisabled(ctx, #redo_stack == 0)
  if ImGui.Button(ctx, 'Redo') then redo() end
  ImGui.EndDisabled(ctx)

  ImGui.SameLine(ctx, 0, 14)
  if colored_button('Controller', state.ctl.enabled, C.accent) then ImGui.OpenPopup(ctx, 'controller') end
  if ImGui.BeginPopup(ctx, 'controller') then
    local ctl = state.ctl
    if not reaper.MIDI_GetRecentInputEvent then
      ImGui.TextColored(ctx, C.missing, 'Needs REAPER 6.x+ with MIDI_GetRecentInputEvent.')
    end
    local re, en = ImGui.Checkbox(ctx, 'Enable MIDI controller', ctl.enabled)
    if re then
      if not en then ctl_clear_leds() end
      ctl.enabled = en mark_dirty()
    end
    ImGui.SetNextItemWidth(ctx, 240)
    if ImGui.BeginCombo(ctx, 'Layout', CTL_LAYOUTS[ctl.layout] or '?') then
      for i, name in ipairs(CTL_LAYOUTS) do
        if ImGui.Selectable(ctx, name, i == ctl.layout) then ctl_clear_leds() ctl.layout = i mark_dirty() end
      end
      ImGui.EndCombo(ctx)
    end
    -- input device
    local in_label = 'Any enabled input'
    if ctl.in_dev >= 0 then
      local ok, nm = reaper.GetMIDIInputName(ctl.in_dev, '')
      in_label = ok and nm or ('Device ' .. ctl.in_dev)
    end
    ImGui.SetNextItemWidth(ctx, 240)
    if ImGui.BeginCombo(ctx, 'Input', in_label) then
      if ImGui.Selectable(ctx, 'Any enabled input', ctl.in_dev < 0) then ctl.in_dev = -1 mark_dirty() end
      for i = 0, reaper.GetNumMIDIInputs() - 1 do
        local ok, nm = reaper.GetMIDIInputName(i, '')
        if ok then
          if ImGui.Selectable(ctx, nm .. '##in' .. i, ctl.in_dev == i) then ctl.in_dev = i mark_dirty() end
        end
      end
      ImGui.EndCombo(ctx)
    end
    -- output device
    local out_label = 'None (no LEDs)'
    if ctl.out_dev >= 0 then
      local ok, nm = reaper.GetMIDIOutputName(ctl.out_dev, '')
      out_label = ok and nm or ('Device ' .. ctl.out_dev)
    end
    ImGui.SetNextItemWidth(ctx, 240)
    if ImGui.BeginCombo(ctx, 'Output (LEDs)', out_label) then
      if ImGui.Selectable(ctx, 'None (no LEDs)', ctl.out_dev < 0) then ctl_clear_leds() ctl.out_dev = -1 mark_dirty() end
      for i = 0, reaper.GetNumMIDIOutputs() - 1 do
        local ok, nm = reaper.GetMIDIOutputName(i, '')
        if ok then
          if ImGui.Selectable(ctx, nm .. '##out' .. i, ctl.out_dev == i) then
            ctl_clear_leds() ctl.out_dev = i mark_dirty()
          end
        end
      end
      ImGui.EndCombo(ctx)
    end
    if ctl.layout ~= 1 then
      ImGui.SetNextItemWidth(ctx, 100)
      local rb, nb2 = ImGui.InputInt(ctx, 'First note', ctl.base or 0)
      if rb then ctl_clear_leds() ctl.base = clamp(nb2, 0, 127) mark_dirty() end
      ImGui.TextDisabled(ctx, 'Pads: 64 notes from First note, then 8 scene notes, then Stop All.')
    else
      ImGui.TextDisabled(ctx, 'Put the Launchpad in Programmer mode. Arrows move the view,')
      ImGui.TextDisabled(ctx, 'right column launches scenes, top-right button stops all clips.')
    end
    ImGui.Separator(ctx)
    ImGui.Text(ctx, string.format('View: columns %d-%d, scenes %d-%d',
      ctl_bank_c + 1, ctl_bank_c + CTL_COLS, ctl_bank_s + 1, ctl_bank_s + CTL_ROWS))
    if ImGui.ArrowButton(ctx, '##bl', ImGui.Dir_Left) then ctl_bank_c = ctl_bank_c - 1 ctl_clamp_bank() end
    ImGui.SameLine(ctx)
    if ImGui.ArrowButton(ctx, '##br', ImGui.Dir_Right) then ctl_bank_c = ctl_bank_c + 1 ctl_clamp_bank() end
    ImGui.SameLine(ctx)
    if ImGui.ArrowButton(ctx, '##bu', ImGui.Dir_Up) then ctl_bank_s = ctl_bank_s - 1 ctl_clamp_bank() end
    ImGui.SameLine(ctx)
    if ImGui.ArrowButton(ctx, '##bd', ImGui.Dir_Down) then ctl_bank_s = ctl_bank_s + 1 ctl_clamp_bank() end
    ImGui.SameLine(ctx)
    if ImGui.Button(ctx, 'Refresh LEDs') then ctl_leds = {} end
    ImGui.TextDisabled(ctx, 'Tip: in REAPER Preferences > MIDI Devices, enable the input')
    ImGui.TextDisabled(ctx, '"for control messages" so pads do not play armed tracks.')
    ImGui.EndPopup(ctx)
  end

  ImGui.SameLine(ctx, 0, 14)
  if ImGui.Button(ctx, 'Options') then ImGui.OpenPopup(ctx, 'options') end
  if ImGui.BeginPopup(ctx, 'options') then
    local r1, v1 = ImGui.Checkbox(ctx, 'Stop clips when transport stops', state.stop_with_transport)
    if r1 then state.stop_with_transport = v1 mark_dirty() end
    local r2, v2 = ImGui.Checkbox(ctx, 'Sample-accurate bar sync (SWS)', state.sample_sync)
    if r2 then state.sample_sync = v2 mark_dirty() end
    local r3, v3 = ImGui.Checkbox(ctx, 'Play clip right after recording', state.rec_launch)
    if r3 then state.rec_launch = v3 mark_dirty() end
    ImGui.Separator(ctx)
    ImGui.TextDisabled(ctx, 'Keys: Space play/stop, Enter launch,')
    ImGui.TextDisabled(ctx, 'arrows select, Del delete, Ctrl+C/V copy/paste')
    ImGui.EndPopup(ctx)
  end
end

-- column header ---------------------------------------------------------------
local function draw_headers()
  local dl = ImGui.GetWindowDrawList(ctx)
  for ci, col in ipairs(state.columns) do
    local x = (ci - 1) * (CELL_W + GAP)
    ImGui.SetCursorPos(ctx, x, 2)
    ImGui.InvisibleButton(ctx, '##hdr' .. ci, CELL_W, HEADER_H - 4)
    local x1, y1 = ImGui.GetItemRectMin(ctx)
    local x2, y2 = ImGui.GetItemRectMax(ctx)
    local tcol = column_color(col)
    local hov = ImGui.IsItemHovered(ctx)
    ImGui.DrawList_AddRectFilled(dl, x1, y1, x2, y2, hov and 0x3A3A3AFF or 0x303030FF, 2)
    ImGui.DrawList_AddRectFilled(dl, x1, y1, x1 + 4, y2, tcol, 2)
    ImGui.DrawList_PushClipRect(dl, x1 + 8, y1, x2 - 4, y2, true)
    ImGui.DrawList_AddText(dl, x1 + 9, y1 + 4, column_track(col) and C.text or C.missing, column_name(col, ci))
    ImGui.DrawList_PopClipRect(dl)

    local tr = column_track(col)
    if ImGui.IsItemClicked(ctx, 0) and tr then reaper.SetOnlyTrackSelected(tr) end
    if ImGui.IsItemHovered(ctx) and ImGui.IsMouseDoubleClicked(ctx, 0) and tr then
      reaper.TrackFX_Show(tr, 0, 1)
    end
    if ImGui.BeginPopupContextItem(ctx, '##hdrctx' .. ci) then
      if tr then
        local _, name = reaper.GetTrackName(tr)
        ImGui.SetNextItemWidth(ctx, 160)
        local rv, nn = ImGui.InputText(ctx, 'Name', name)
        if rv then reaper.GetSetMediaTrackInfo_String(tr, 'P_NAME', nn, true) end
        if ImGui.MenuItem(ctx, 'Show FX chain') then reaper.TrackFX_Show(tr, 0, 1) end
        if ImGui.BeginMenu(ctx, 'Record input') then
          local cur = math.floor(reaper.GetMediaTrackInfo_Value(tr, 'I_RECINPUT'))
          local n = reaper.GetNumAudioInputs()
          for i = 0, n - 1 do
            local nm = reaper.GetInputChannelName(i)
            if ImGui.MenuItem(ctx, 'Mono: ' .. nm .. '##mi' .. i, nil, cur == i) then
              reaper.SetMediaTrackInfo_Value(tr, 'I_RECINPUT', i)
            end
          end
          ImGui.Separator(ctx)
          for i = 0, n - 2, 2 do
            local nm = reaper.GetInputChannelName(i) .. ' / ' .. reaper.GetInputChannelName(i + 1)
            if ImGui.MenuItem(ctx, 'Stereo: ' .. nm .. '##si' .. i, nil, cur == 1024 + i) then
              reaper.SetMediaTrackInfo_Value(tr, 'I_RECINPUT', 1024 + i)
            end
          end
          ImGui.EndMenu(ctx)
        end
      end
      if ImGui.MenuItem(ctx, 'Map to selected track') then
        local st = reaper.GetSelectedTrack(0, 0)
        if st then
          stop_play(col) cancel_pending(col)
          col.guid, col._track = reaper.GetTrackGUID(st), nil
          mark_dirty()
        end
      end
      ImGui.Separator(ctx)
      if ImGui.MenuItem(ctx, 'Move left', nil, false, ci > 1) then move_column(ci, -1) end
      if ImGui.MenuItem(ctx, 'Move right', nil, false, ci < #state.columns) then move_column(ci, 1) end
      ImGui.Separator(ctx)
      if ImGui.MenuItem(ctx, 'Remove column (keep track)') then remove_column(ci, false) end
      if ImGui.MenuItem(ctx, 'Remove column and delete track') then remove_column(ci, true) end
      ImGui.EndPopup(ctx)
      if not state.columns[ci] then return end
    end
  end
  ImGui.SetCursorPos(ctx, #state.columns * (CELL_W + GAP), 0)
  ImGui.Dummy(ctx, 1, 1)
end

-- clip properties popup -----------------------------------------------------
local function clip_menu(ci, s, clip)
  local col = state.columns[ci]
  if ImGui.MenuItem(ctx, 'Launch', 'Enter') then launch_clip(ci, s) end
  if ImGui.MenuItem(ctx, 'Stop column') then stop_column(ci) end
  if ImGui.MenuItem(ctx, 'Edit clip (start, end, transpose)...') then footer_mode = 'clip' end
  ImGui.Separator(ctx)
  ImGui.SetNextItemWidth(ctx, 180)
  local rv, nn = ImGui.InputText(ctx, 'Name', clip.name)
  if rv then clip.name = nn mark_dirty() end

  if ImGui.BeginMenu(ctx, 'Color') then
    for i, pc in ipairs(PALETTE) do
      if ImGui.ColorButton(ctx, '##pal' .. i, pc, ImGui.ColorEditFlags_NoTooltip, 20, 20) then
        clip.color = pc mark_dirty()
      end
      if i % 8 ~= 0 then ImGui.SameLine(ctx, 0, 3) end
    end
    ImGui.EndMenu(ctx)
  end

  local r1, loop = ImGui.Checkbox(ctx, 'Loop', clip.loop)
  if r1 then clip.loop = loop mark_dirty() update_live_preview(col, s, clip) end
  local r2, warp = ImGui.Checkbox(ctx, 'Warp to project tempo', clip.warp)
  if r2 then clip.warp = warp mark_dirty() update_live_preview(col, s, clip) end

  ImGui.SetNextItemWidth(ctx, 120)
  local r3, bpm = ImGui.DragDouble(ctx, 'Clip tempo (BPM)', clip.bpm or 120, 0.05, 20, 400, '%.2f')
  if r3 then clip.bpm = bpm mark_dirty() update_live_preview(col, s, clip) end
  local len = clip_len(clip)
  if len > 0 and clip.bpm then
    local qn = len * clip.bpm / 60
    ImGui.TextDisabled(ctx, string.format('Length: %.2fs = %.2f beats (%.2f bars)', len, qn, qn / qn_per_bar()))
    ImGui.SameLine(ctx)
    if ImGui.SmallButton(ctx, 'x2') then clip.bpm = clip.bpm * 2 mark_dirty() update_live_preview(col, s, clip) end
    ImGui.SameLine(ctx)
    if ImGui.SmallButton(ctx, '/2') then clip.bpm = clip.bpm / 2 mark_dirty() update_live_preview(col, s, clip) end
  end

  ImGui.Separator(ctx)
  ImGui.SetNextItemWidth(ctx, 120)
  if ImGui.BeginCombo(ctx, 'Launch mode', LAUNCH_MODES[clip.mode or 1]) then
    for i, name in ipairs(LAUNCH_MODES) do
      if ImGui.Selectable(ctx, name, i == (clip.mode or 1)) then clip.mode = i mark_dirty() end
    end
    ImGui.EndCombo(ctx)
  end
  ImGui.SetNextItemWidth(ctx, 120)
  local qlabel = (clip.quant or 0) > 0 and QUANT[clip.quant].label or 'Global'
  if ImGui.BeginCombo(ctx, 'Quantize', qlabel) then
    if ImGui.Selectable(ctx, 'Global', (clip.quant or 0) == 0) then clip.quant = 0 mark_dirty() end
    for i, q in ipairs(QUANT) do
      if ImGui.Selectable(ctx, q.label, i == clip.quant) then clip.quant = i mark_dirty() end
    end
    ImGui.EndCombo(ctx)
  end
  ImGui.SetNextItemWidth(ctx, 120)
  if ImGui.BeginCombo(ctx, 'Follow action', FOLLOW[clip.follow or 1]) then
    for i, name in ipairs(FOLLOW) do
      if ImGui.Selectable(ctx, name, i == (clip.follow or 1)) then clip.follow = i mark_dirty() end
    end
    ImGui.EndCombo(ctx)
  end
  if (clip.follow or 1) > 1 then
    ImGui.SetNextItemWidth(ctx, 120)
    local rf, fb = ImGui.DragDouble(ctx, 'after (bars)', clip.follow_bars or 1, 0.05, 0.25, 256, '%.2f')
    if rf then clip.follow_bars = fb mark_dirty() end
  end

  ImGui.Separator(ctx)
  ImGui.SetNextItemWidth(ctx, 120)
  local db = lin_to_db(clip.gain or 1)
  local r4, ndb = ImGui.SliderDouble(ctx, 'Gain (dB)', db, -60, 12, '%.1f')
  if r4 then clip.gain = db_to_lin(ndb) mark_dirty() update_live_preview(col, s, clip) end

  ImGui.Separator(ctx)
  if ImGui.MenuItem(ctx, 'Replace with file...') then browse_file_into(ci, s) end
  if ImGui.MenuItem(ctx, 'Replace with selected item') then import_selected_item(ci, s) end
  if ImGui.MenuItem(ctx, 'Insert into arrangement at edit cursor') then clip_to_arrangement(ci, s) end
  if ImGui.MenuItem(ctx, 'Show in Media Explorer') then reaper.OpenMediaExplorer(clip.file, false) end
  ImGui.Separator(ctx)
  if ImGui.MenuItem(ctx, 'Copy', 'Ctrl+C') then clipboard = copy_clip(clip) end
  if ImGui.MenuItem(ctx, 'Delete', 'Del') then delete_clip(ci, s) end
  ImGui.TextDisabled(ctx, clip.file)
end

local function empty_menu(ci, s)
  local col = state.columns[ci]
  if rec and rec.col == col and rec.s == s then
    if ImGui.MenuItem(ctx, 'End recording at next quantize') then rec_slot_click() end
    if ImGui.MenuItem(ctx, 'Cancel recording') then cancel_record() end
    return
  end
  if ImGui.MenuItem(ctx, 'Record into this slot (' .. REC_LENGTHS[state.rec_len].label .. ')', nil, false,
      rec == nil and column_track(col) ~= nil) then
    start_record(ci, s)
  end
  ImGui.Separator(ctx)
  if ImGui.MenuItem(ctx, 'Load file...') then browse_file_into(ci, s) end
  if ImGui.MenuItem(ctx, 'Import selected item') then import_selected_item(ci, s) end
  if ImGui.MenuItem(ctx, 'Paste', 'Ctrl+V', false, clipboard ~= nil) then set_clip(ci, s, copy_clip(clipboard)) end
  ImGui.Separator(ctx)
  if ImGui.MenuItem(ctx, 'Stop column') then stop_column(ci) end
end

-- grid ----------------------------------------------------------------------
local function draw_cell(dl, ci, s, col)
  local clip = col.slots[s]
  local x, y = (ci - 1) * (CELL_W + GAP), (s - 1) * (CELL_H + GAP)
  ImGui.SetCursorPos(ctx, x, y)
  ImGui.InvisibleButton(ctx, '##cell' .. ci .. '_' .. s, CELL_W, CELL_H)
  local x1, y1 = ImGui.GetItemRectMin(ctx)
  local x2, y2 = ImGui.GetItemRectMax(ctx)
  local hovered = ImGui.IsItemHovered(ctx)
  local mx = ImGui.GetMousePos(ctx)
  local on_button = (mx - x1) < TRI_W

  local is_playing = col._play and col._play.slot == s
  local pend = col._pending
  local queued_launch = pend and pend.action == 'launch' and pend.slot == s and not pend.follow
  local queued_stop = pend and pend.action == 'stop' and is_playing and not pend.follow
  local follow_next = pend and pend.follow and pend.action == 'launch' and pend.slot == s and not is_playing
  local is_rec = rec and rec.col == col and rec.s == s and not clip
  local armed = not clip and track_armed(column_track(col))

  if clip then
    local base = clip.color or PALETTE[1]
    if clip._missing then base = 0x553333FF end
    local bg = is_playing and base or shade(base, hovered and 0.9 or 0.78)
    ImGui.DrawList_AddRectFilled(dl, x1, y1, x2, y2, bg, 2)
    -- launch button area
    ImGui.DrawList_AddRectFilled(dl, x1, y1, x1 + TRI_W, y2, shade(bg, 0.75), 2)
    local tri_col = luminance(bg) > 0.55 and 0x202020FF or 0xE8E8E8FF
    if is_playing and not queued_stop then
      tri_col = C.play
    elseif queued_launch then
      tri_col = blink(6) and C.queued or tri_col
    end
    if queued_stop then
      if blink(6) then draw_stop_square(dl, x1 + 6, y1 + 7, 9, C.text_dark) else draw_play_triangle(dl, x1 + 6, y1 + 6, 11, C.play) end
    else
      draw_play_triangle(dl, x1 + 6, y1 + 6, 11, tri_col)
    end
    -- name
    ImGui.DrawList_PushClipRect(dl, x1 + TRI_W + 4, y1, x2 - 3, y2, true)
    local tcol = luminance(bg) > 0.55 and C.text_dark or 0xFFFFFFFF
    ImGui.DrawList_AddText(dl, x1 + TRI_W + 5, y1 + 5, tcol, clip._missing and ('? ' .. clip.name) or clip.name)
    ImGui.DrawList_PopClipRect(dl)
    -- loop marker / mode markers
    if clip.loop then ImGui.DrawList_AddCircleFilled(dl, x2 - 5, y1 + 5, 2, shade(tcol, 0.8)) end
    if (clip.follow or 1) > 1 then
      ImGui.DrawList_AddTriangleFilled(dl, x2 - 9, y2 - 9, x2 - 9, y2 - 3, x2 - 4, y2 - 6, shade(tcol, 0.8))
    end
    if (clip.mode or 1) > 1 then
      ImGui.DrawList_AddRect(dl, x1 + TRI_W - 1, y1 + 1, x1 + TRI_W + 1, y2 - 1, shade(tcol, 0.8))
    end
    if follow_next then
      ImGui.DrawList_AddRect(dl, x1 + 1, y1 + 1, x2 - 1, y2 - 1, C.queued, 2, 0, 1)
    end
    -- progress
    if is_playing then
      local len = clip._len or 0
      if len > 0 then
        local frac = ((col._play.pos or 0) % len) / len
        ImGui.DrawList_AddRectFilled(dl, x1 + TRI_W, y2 - 3, x1 + TRI_W + (x2 - x1 - TRI_W) * frac, y2, 0xFFFFFFCC)
      end
    end
  elseif is_rec then
    local now = now_pos()
    local started = rec.phase == 'recording' and now >= rec.t
    ImGui.DrawList_AddRectFilled(dl, x1, y1, x2, y2, C.rec_bg, 2)
    if started or blink(6) then ImGui.DrawList_AddCircleFilled(dl, x1 + 11, y1 + CELL_H / 2, 5, C.rec) end
    local label = rec.phase ~= 'recording' and 'Saving...' or (started and 'Recording' or 'Rec queued')
    if started and not rec.t_end then label = 'Recording (click to end)' end
    ImGui.DrawList_PushClipRect(dl, x1 + TRI_W + 4, y1, x2 - 3, y2, true)
    ImGui.DrawList_AddText(dl, x1 + TRI_W + 5, y1 + 5, 0xFFFFFFFF, label)
    ImGui.DrawList_PopClipRect(dl)
    if started and rec.t_end and rec.t_end > rec.t then
      local frac = clamp((now - rec.t) / (rec.t_end - rec.t), 0, 1)
      ImGui.DrawList_AddRectFilled(dl, x1 + TRI_W, y2 - 3, x1 + TRI_W + (x2 - x1 - TRI_W) * frac, y2, C.rec)
    end
  else
    ImGui.DrawList_AddRectFilled(dl, x1, y1, x2, y2, hovered and C.slot_hov or C.slot, 2)
    local has_clips = next(col.slots) ~= nil
    if armed then
      local rc = (hovered and on_button) and C.rec or 0xA04040FF
      ImGui.DrawList_AddCircleFilled(dl, x1 + 11, y1 + CELL_H / 2, 5, rc)
    elseif has_clips then
      local sq = (hovered and on_button) and C.text or 0x5A5A5AFF
      draw_stop_square(dl, x1 + 7, y1 + 8, 8, sq)
    end
  end

  if sel.kind == 'cell' and sel.c == ci and sel.s == s then
    ImGui.DrawList_AddRect(dl, x1, y1, x2, y2, C.sel, 2, 0, 1.5)
  end

  -- interaction
  if ImGui.IsItemClicked(ctx, 0) then
    sel = { kind = 'cell', c = ci, s = s }
    if on_button then
      if clip then
        trigger_clip(ci, s)
        gate_mouse = { ci, s }
      elseif is_rec then
        rec_slot_click()
      elseif armed and not rec then
        start_record(ci, s)
      else
        stop_column(ci)
      end
    end
  end
  if hovered and ImGui.IsMouseDoubleClicked(ctx, 0) and not on_button then
    if clip then trigger_clip(ci, s) else browse_file_into(ci, s) end
  end
  if hovered and clip then
    ImGui.SetTooltip(ctx, clip.name .. (clip._missing and '\n(file missing)' or '') ..
      '\nClick triangle or double-click to launch. Right-click for options.')
  end

  if clip and ImGui.BeginDragDropSource(ctx, ImGui.DragDropFlags_None) then
    ImGui.SetDragDropPayload(ctx, 'RS_CLIP', ci .. ',' .. s)
    ImGui.Text(ctx, clip.name)
    ImGui.TextDisabled(ctx, 'Hold Alt/Ctrl to copy')
    ImGui.EndDragDropSource(ctx)
  end
  if ImGui.BeginDragDropTarget(ctx) then
    local ok, payload = ImGui.AcceptDragDropPayload(ctx, 'RS_CLIP')
    if ok then
      local fc, fs = payload:match('(%d+),(%d+)')
      local mods = ImGui.GetKeyMods(ctx)
      local copy = (mods & (ImGui.Mod_Alt | ImGui.Mod_Ctrl)) ~= 0
      move_clip(tonumber(fc), tonumber(fs), ci, s, copy)
    end
    local okf, count = ImGui.AcceptDragDropPayloadFiles(ctx)
    if okf then
      local files = {}
      for i = 0, count - 1 do
        local _, fn = ImGui.GetDragDropPayloadFile(ctx, i)
        files[#files + 1] = fn
      end
      load_files_into(ci, s, files)
    end
    ImGui.EndDragDropTarget(ctx)
  end

  if ImGui.BeginPopupContextItem(ctx, '##ctx' .. ci .. '_' .. s) then
    sel = { kind = 'cell', c = ci, s = s }
    if col.slots[s] then clip_menu(ci, s, col.slots[s]) else empty_menu(ci, s) end
    ImGui.EndPopup(ctx)
  end
end

local function draw_grid()
  local dl = ImGui.GetWindowDrawList(ctx)
  if #state.columns == 0 then
    ImGui.SetCursorPos(ctx, 16, 16)
    ImGui.TextDisabled(ctx, 'No columns yet. Use "+ Track" or "+ From selected" in the toolbar.')
    ImGui.SetCursorPos(ctx, 16, 36)
    ImGui.TextDisabled(ctx, 'Then drag audio files from Finder onto the slots.')
    return
  end
  for s = 1, #state.scenes do
    for ci = 1, #state.columns do
      local col = state.columns[ci]
      if not col then break end
      draw_cell(dl, ci, s, col)
    end
  end
  -- controller view box
  if state.ctl.enabled then
    ctl_clamp_bank()
    local wx, wy = ImGui.GetWindowPos(ctx)
    local sx, sy = ImGui.GetScrollX(ctx), ImGui.GetScrollY(ctx)
    local c2 = math.min(#state.columns, ctl_bank_c + CTL_COLS)
    local s2 = math.min(#state.scenes, ctl_bank_s + CTL_ROWS)
    local bx1 = wx - sx + ctl_bank_c * (CELL_W + GAP) - 1
    local by1 = wy - sy + ctl_bank_s * (CELL_H + GAP) - 1
    local bx2 = wx - sx + c2 * (CELL_W + GAP) - GAP + 1
    local by2 = wy - sy + s2 * (CELL_H + GAP) - GAP + 1
    ImGui.DrawList_AddRect(dl, bx1, by1, bx2, by2, C.accent, 3, 0, 2)
  end
  ImGui.SetCursorPos(ctx, #state.columns * (CELL_W + GAP), #state.scenes * (CELL_H + GAP))
  ImGui.Dummy(ctx, 1, 1)
end

local function draw_scenes()
  local dl = ImGui.GetWindowDrawList(ctx)
  for s, scene in ipairs(state.scenes) do
    ImGui.SetCursorPos(ctx, 4, (s - 1) * (CELL_H + GAP))
    ImGui.InvisibleButton(ctx, '##scene' .. s, SCENE_W - 8, CELL_H)
    local x1, y1 = ImGui.GetItemRectMin(ctx)
    local x2, y2 = ImGui.GetItemRectMax(ctx)
    local hov = ImGui.IsItemHovered(ctx)
    local active = false
    for _, col in ipairs(state.columns) do
      if col._play and col._play.slot == s then active = true break end
    end
    ImGui.DrawList_AddRectFilled(dl, x1, y1, x2, y2, hov and 0x4A4A4AFF or 0x3A3A3AFF, 2)
    draw_play_triangle(dl, x1 + 6, y1 + 6, 11, active and C.play or 0xBBBBBBFF)
    ImGui.DrawList_PushClipRect(dl, x1 + TRI_W + 4, y1, x2 - 3, y2, true)
    ImGui.DrawList_AddText(dl, x1 + TRI_W + 5, y1 + 5, C.text, scene.name or tostring(s))
    ImGui.DrawList_PopClipRect(dl)
    if sel.kind == 'scene' and sel.s == s then
      ImGui.DrawList_AddRect(dl, x1, y1, x2, y2, C.sel, 2, 0, 1.5)
    end
    if ImGui.IsItemClicked(ctx, 0) then launch_scene(s) end
    if ImGui.BeginPopupContextItem(ctx, '##scenectx' .. s) then
      ImGui.SetNextItemWidth(ctx, 160)
      local rv, nn = ImGui.InputText(ctx, 'Name', scene.name or '')
      if rv then scene.name = nn mark_dirty() end
      if ImGui.MenuItem(ctx, 'Launch scene') then launch_scene(s) end
      ImGui.Separator(ctx)
      if ImGui.MenuItem(ctx, 'Insert scene above') then insert_scene(s) end
      if ImGui.MenuItem(ctx, 'Insert scene below') then insert_scene(s + 1) end
      if ImGui.MenuItem(ctx, 'Duplicate scene') then duplicate_scene(s) end
      if ImGui.MenuItem(ctx, 'Export scene to arrangement') then export_scenes({ s }) end
      ImGui.TextDisabled(ctx, 'Tip: a name with "128 BPM" sets the tempo on launch')
      if ImGui.MenuItem(ctx, 'Delete scene', nil, false, #state.scenes > 1) then delete_scene(s) end
      ImGui.EndPopup(ctx)
      if not state.scenes[s] then break end
    end
  end
  ImGui.SetCursorPos(ctx, 0, #state.scenes * (CELL_H + GAP) + 40)
  ImGui.Dummy(ctx, 1, 1)
end

-- mixer footer ----------------------------------------------------------------
local function draw_strip(id, tr, x, w, stop_cb, stop_label)
  local dl = ImGui.GetWindowDrawList(ctx)
  ImGui.SetCursorPos(ctx, x, 6)
  if ImGui.Button(ctx, stop_label .. '##stop' .. id, w, 22) then stop_cb() end
  if not tr then return end

  local fader_h = FOOTER_H - 62
  ImGui.SetCursorPos(ctx, x + 4, 34)
  local vol = reaper.GetMediaTrackInfo_Value(tr, 'D_VOL')
  local db = lin_to_db(vol)
  local rv, ndb = ImGui.VSliderDouble(ctx, '##vol' .. id, 22, fader_h, db, -60, 12, '')
  if rv then reaper.SetMediaTrackInfo_Value(tr, 'D_VOL', db_to_lin(ndb)) end
  if ImGui.IsItemHovered(ctx) then
    ImGui.SetTooltip(ctx, string.format('%.1f dB (double-click: 0 dB)', db))
    if ImGui.IsMouseDoubleClicked(ctx, 0) then reaper.SetMediaTrackInfo_Value(tr, 'D_VOL', 1) end
  end
  local fx1, fy1 = ImGui.GetItemRectMin(ctx)
  draw_meter(dl, fx1 + 26, fy1, 10, fader_h, tr)

  local bx = x + 46
  local mute = reaper.GetMediaTrackInfo_Value(tr, 'B_MUTE') > 0
  ImGui.SetCursorPos(ctx, bx, 34)
  if colored_button('M##m' .. id, mute, 0xF0A030FF, 26, 20) then
    reaper.SetMediaTrackInfo_Value(tr, 'B_MUTE', mute and 0 or 1)
  end
  if id ~= 'master' then
    local solo = reaper.GetMediaTrackInfo_Value(tr, 'I_SOLO') > 0
    ImGui.SetCursorPos(ctx, bx, 58)
    if colored_button('S##s' .. id, solo, 0x4FA0F0FF, 26, 20) then
      reaper.SetMediaTrackInfo_Value(tr, 'I_SOLO', solo and 0 or 2)
    end
    local armed = track_armed(tr)
    ImGui.SetCursorPos(ctx, bx + 30, 34)
    if colored_button('R##r' .. id, armed, C.rec, 26, 20) then
      reaper.SetMediaTrackInfo_Value(tr, 'I_RECARM', armed and 0 or 1)
    end
    if ImGui.IsItemHovered(ctx) then ImGui.SetTooltip(ctx, 'Arm: empty slots become record buttons') end
    local mon = reaper.GetMediaTrackInfo_Value(tr, 'I_RECMON') > 0
    ImGui.SetCursorPos(ctx, bx + 30, 58)
    if colored_button('I##i' .. id, mon, 0x60C0A0FF, 26, 20) then
      reaper.SetMediaTrackInfo_Value(tr, 'I_RECMON', mon and 0 or 1)
    end
    if ImGui.IsItemHovered(ctx) then ImGui.SetTooltip(ctx, 'Input monitoring') end
  end
  ImGui.SetCursorPos(ctx, bx, 82)
  ImGui.SetNextItemWidth(ctx, w - 50)
  local pan = reaper.GetMediaTrackInfo_Value(tr, 'D_PAN')
  local rp, np = ImGui.SliderDouble(ctx, '##pan' .. id, pan, -1, 1, '')
  if rp then reaper.SetMediaTrackInfo_Value(tr, 'D_PAN', np) end
  if ImGui.IsItemHovered(ctx) then
    ImGui.SetTooltip(ctx, string.format('Pan %d%% (double-click: center)', math.floor(pan * 100 + 0.5)))
    if ImGui.IsMouseDoubleClicked(ctx, 0) then reaper.SetMediaTrackInfo_Value(tr, 'D_PAN', 0) end
  end
  ImGui.SetCursorPos(ctx, bx, 106)
  ImGui.TextDisabled(ctx, string.format('%.1f dB', db))
end

local function draw_footer()
  for ci, col in ipairs(state.columns) do
    local x = (ci - 1) * (CELL_W + GAP)
    draw_strip('c' .. ci, column_track(col), x, CELL_W, function() stop_column(ci) end,
      column_has_audio(col) and 'Stop' or ' ')
  end
  ImGui.SetCursorPos(ctx, #state.columns * (CELL_W + GAP), 0)
  ImGui.Dummy(ctx, 1, 1)
end

-- clip editor -------------------------------------------------------------------
local function draw_clip_editor(w, h)
  local col = sel.kind == 'cell' and state.columns[sel.c]
  local s = sel.s
  local clip = col and col.slots[s]
  if not clip then
    ImGui.SetCursorPos(ctx, 12, 12)
    ImGui.TextDisabled(ctx, 'Select a clip to edit it.')
    return
  end
  ensure_source(clip)
  local flen = clip._file_len or clip._len or 0
  local st = clip.start or 0
  local cur_len = (clip.length or 0) > 0 and clip.length or math.max(0, flen - st)
  local changed_section = false

  -- properties ------------------------------------------------------------
  ImGui.SetCursorPos(ctx, 10, 6)
  ImGui.BeginGroup(ctx)
  ImGui.TextColored(ctx, clip.color or C.text, clip.name)
  ImGui.PushItemWidth(ctx, 110)
  local rv, v = ImGui.DragDouble(ctx, 'Start (s)', st, 0.005, 0, math.max(0, flen - 0.01), '%.3f')
  if rv then
    local e = st + cur_len
    clip.start = clamp(v, 0, e - 0.01)
    clip.length = e - clip.start
    mark_dirty()
  end
  if ImGui.IsItemDeactivatedAfterEdit(ctx) then changed_section = true end
  rv, v = ImGui.DragDouble(ctx, 'Length (s)', cur_len, 0.005, 0.01, math.max(0.01, flen - st), '%.3f')
  if rv then clip.length = clamp(v, 0.01, math.max(0.01, flen - st)) mark_dirty() end
  if ImGui.IsItemDeactivatedAfterEdit(ctx) then changed_section = true end
  rv, v = ImGui.DragDouble(ctx, 'Transpose', clip.pitch or 0, 0.05, -24, 24, '%.2f st')
  if rv then clip.pitch = v mark_dirty() update_live_preview(col, s, clip) end
  if ImGui.IsItemHovered(ctx) and ImGui.IsMouseDoubleClicked(ctx, 0) then
    clip.pitch = 0 mark_dirty() update_live_preview(col, s, clip)
  end
  ImGui.PopItemWidth(ctx)
  local rr, rev = ImGui.Checkbox(ctx, 'Reverse', clip.reverse or false)
  if rr then clip.reverse = rev mark_dirty() changed_section = true end
  ImGui.SameLine(ctx)
  local rl, lp = ImGui.Checkbox(ctx, 'Loop', clip.loop or false)
  if rl then clip.loop = lp mark_dirty() update_live_preview(col, s, clip) end
  ImGui.SameLine(ctx)
  local rw, wp = ImGui.Checkbox(ctx, 'Warp', clip.warp or false)
  if rw then clip.warp = wp mark_dirty() update_live_preview(col, s, clip) end

  local bpm = clip.bpm or reaper.Master_GetTempo()
  local beats = cur_len * bpm / 60
  ImGui.TextDisabled(ctx, string.format('%.2f beats (%.2f bars) @ %.2f BPM', beats, beats / qn_per_bar(), bpm))
  if ImGui.SmallButton(ctx, 'Fit tempo') then
    -- choose the clip tempo so the section is a whole number of bars
    local bars = math.max(1, math.floor(beats / qn_per_bar() + 0.5))
    clip.bpm = bars * qn_per_bar() * 60 / cur_len
    mark_dirty() update_live_preview(col, s, clip)
  end
  if ImGui.IsItemHovered(ctx) then ImGui.SetTooltip(ctx, 'Set the clip tempo so the section is a whole number of bars') end
  ImGui.SameLine(ctx)
  if ImGui.SmallButton(ctx, 'Snap to bars') then
    local bar_secs = qn_per_bar() * 60 / bpm
    local bars = math.max(1, math.floor(cur_len / bar_secs + 0.5))
    clip.length = math.min(math.max(0.01, flen - st), bars * bar_secs)
    mark_dirty() changed_section = true
  end
  if ImGui.IsItemHovered(ctx) then ImGui.SetTooltip(ctx, 'Round the section length to whole bars at the clip tempo') end
  ImGui.SameLine(ctx)
  if ImGui.SmallButton(ctx, 'Reset') then
    clip.start, clip.length, clip.reverse = 0, 0, false
    mark_dirty() changed_section = true
  end
  ImGui.EndGroup(ctx)

  -- waveform ----------------------------------------------------------------
  local wx0 = 300
  local ww, wh = math.max(60, w - wx0 - 10), math.max(30, h - 14)
  ImGui.SetCursorPos(ctx, wx0, 6)
  ImGui.InvisibleButton(ctx, '##wave', ww, wh)
  local x1, y1 = ImGui.GetItemRectMin(ctx)
  local x2, y2 = ImGui.GetItemRectMax(ctx)
  local dl = ImGui.GetWindowDrawList(ctx)
  ImGui.DrawList_AddRectFilled(dl, x1, y1, x2, y2, 0x161616FF, 3)

  local peaks = clip_peaks(clip)
  local mid, half = (y1 + y2) / 2, (y2 - y1) / 2 - 3
  if peaks and peaks.n > 0 then
    local wcol = clip.color or C.text
    for px = 0, math.floor(ww) - 1 do
      local i = math.floor(px / ww * peaks.n) + 1
      local hi, lo = peaks.max[i] or 0, peaks.min[i] or 0
      ImGui.DrawList_AddLine(dl, x1 + px, mid - hi * half, x1 + px, mid - lo * half + 1, wcol)
    end
  else
    ImGui.DrawList_AddText(dl, x1 + 8, y1 + 8, C.text_dim, clip._missing and 'File missing' or 'Building peaks...')
  end

  if flen > 0 then
    local function tx(t) return x1 + clamp(t / flen, 0, 1) * ww end
    local sx, ex = tx(st), tx(st + cur_len)
    ImGui.DrawList_AddRectFilled(dl, x1, y1, sx, y2, 0x000000B0)
    ImGui.DrawList_AddRectFilled(dl, ex, y1, x2, y2, 0x000000B0)
    -- beat grid inside the section
    if bpm > 0 then
      local beat = 60 / bpm
      local k = 0
      while beat > 0 and k < 512 do
        local t = st + k * beat
        if t > st + cur_len then break end
        local bar_line = (k % math.floor(qn_per_bar() + 0.5)) == 0
        ImGui.DrawList_AddLine(dl, tx(t), y1, tx(t), bar_line and y2 or y1 + 6, bar_line and 0xFFFFFF30 or 0xFFFFFF50)
        k = k + 1
      end
    end
    ImGui.DrawList_AddLine(dl, sx, y1, sx, y2, C.play, 2)
    ImGui.DrawList_AddTriangleFilled(dl, sx, y1, sx + 8, y1, sx, y1 + 8, C.play)
    ImGui.DrawList_AddLine(dl, ex, y1, ex, y2, C.rec, 2)
    ImGui.DrawList_AddTriangleFilled(dl, ex, y1, ex - 8, y1, ex, y1 + 8, C.rec)
    -- playhead
    if col._play and col._play.slot == s and cur_len > 0 then
      local pos = (col._play.pos or 0) % cur_len
      local t = clip.reverse and (st + cur_len - pos) or (st + pos)
      ImGui.DrawList_AddLine(dl, tx(t), y1, tx(t), y2, 0xFFFFFFDD, 1)
    end

    -- marker dragging (snaps to beats; hold Shift for free positioning)
    if ImGui.IsItemActivated(ctx) then
      local mx = ImGui.GetMousePos(ctx)
      if math.abs(mx - sx) <= math.abs(mx - ex) then edit_drag = 'start' else edit_drag = 'end' end
    end
    if ImGui.IsItemActive(ctx) and edit_drag then
      local mx = ImGui.GetMousePos(ctx)
      local t = clamp((mx - x1) / ww, 0, 1) * flen
      if (ImGui.GetKeyMods(ctx) & ImGui.Mod_Shift) == 0 and bpm > 0 then
        local beat = 60 / bpm
        t = clamp(math.floor(t / beat + 0.5) * beat, 0, flen)
      end
      local e = st + cur_len
      if edit_drag == 'start' then
        t = math.min(t, e - 0.01)
        clip.start, clip.length = t, e - t
      else
        clip.length = math.max(0.01, t - st)
      end
      mark_dirty()
    end
    if ImGui.IsItemDeactivated(ctx) and edit_drag then
      edit_drag = nil
      changed_section = true
    end
    if ImGui.IsItemHovered(ctx) and not edit_drag then
      ImGui.SetTooltip(ctx, 'Drag to move the start (green) or end (red) marker.\nSnaps to beats; hold Shift for free positioning.')
    end
  end

  if changed_section then rebuild_clip_source(col, s, clip) end
end

-- keyboard --------------------------------------------------------------------
local function handle_keys()
  if not ImGui.IsWindowFocused(ctx, ImGui.FocusedFlags_RootAndChildWindows) then return end
  if ImGui.IsAnyItemActive(ctx) or ImGui.IsPopupOpen(ctx, '', ImGui.PopupFlags_AnyPopupId) then return end
  local mods = ImGui.GetKeyMods(ctx)
  local ctrl = (mods & (ImGui.Mod_Ctrl | ImGui.Mod_Super)) ~= 0

  if ctrl and ImGui.IsKeyPressed(ctx, ImGui.Key_Z) then
    if (mods & ImGui.Mod_Shift) ~= 0 then redo() else undo() end
    return
  end
  if ctrl and ImGui.IsKeyPressed(ctx, ImGui.Key_Y) then redo() return end
  if ImGui.IsKeyPressed(ctx, ImGui.Key_Space, false) then
    if transport_playing() then reaper.OnStopButton() else start_transport_on_grid() end
  end
  local ncols, nsc = #state.columns, #state.scenes
  if ImGui.IsKeyPressed(ctx, ImGui.Key_UpArrow) then sel.s = math.max(1, (sel.s or 1) - 1) end
  if ImGui.IsKeyPressed(ctx, ImGui.Key_DownArrow) then sel.s = math.min(nsc, (sel.s or 1) + 1) end
  if ImGui.IsKeyPressed(ctx, ImGui.Key_LeftArrow) then
    if sel.kind == 'scene' then sel = { kind = 'cell', c = ncols, s = sel.s }
    else sel.c = math.max(1, (sel.c or 1) - 1) end
  end
  if ImGui.IsKeyPressed(ctx, ImGui.Key_RightArrow) then
    if sel.kind == 'cell' and (sel.c or 1) >= ncols then sel = { kind = 'scene', s = sel.s }
    elseif sel.kind == 'cell' then sel.c = (sel.c or 1) + 1 end
  end
  if ImGui.IsKeyPressed(ctx, ImGui.Key_Enter, false) or ImGui.IsKeyPressed(ctx, ImGui.Key_KeypadEnter, false) then
    if sel.kind == 'scene' then launch_scene(sel.s)
    elseif state.columns[sel.c] then
      trigger_clip(sel.c, sel.s)
    end
  end
  if sel.kind == 'cell' and state.columns[sel.c] then
    local clip = state.columns[sel.c].slots[sel.s]
    if (ImGui.IsKeyPressed(ctx, ImGui.Key_Delete) or ImGui.IsKeyPressed(ctx, ImGui.Key_Backspace)) and clip then
      delete_clip(sel.c, sel.s)
    end
    if ctrl and ImGui.IsKeyPressed(ctx, ImGui.Key_C) and clip then clipboard = copy_clip(clip) end
    if ctrl and ImGui.IsKeyPressed(ctx, ImGui.Key_V) and clipboard then
      set_clip(sel.c, sel.s, copy_clip(clipboard))
    end
  end
end

-- main window -------------------------------------------------------------------
local function draw_toolbar2()
  if colored_button('Mixer', footer_mode == 'mixer', C.accent, 60) then footer_mode = 'mixer' end
  ImGui.SameLine(ctx, 0, 2)
  if colored_button('Clip', footer_mode == 'clip', C.accent, 60) then footer_mode = 'clip' end
  if ImGui.IsItemHovered(ctx) then ImGui.SetTooltip(ctx, 'Clip editor for the selected clip') end

  ImGui.SameLine(ctx, 0, 14)
  if colored_button('Arrangement Rec##arr', arr_rec and blink(2), C.rec) then
    set_arr_rec(not arr_rec)
  end
  if ImGui.IsItemHovered(ctx) then
    ImGui.SetTooltip(ctx, 'While on, every clip you launch is also written to the REAPER timeline')
  end
  ImGui.SameLine(ctx)
  if ImGui.Button(ctx, 'Export scenes...') then ImGui.OpenPopup(ctx, 'export') end
  if ImGui.BeginPopup(ctx, 'export') then
    ImGui.TextDisabled(ctx, 'Places scenes on the timeline, starting at the edit cursor bar')
    if ImGui.MenuItem(ctx, 'All scenes, in order') then export_all_scenes() end
    if sel.kind == 'scene' and state.scenes[sel.s] then
      if ImGui.MenuItem(ctx, 'Selected scene only') then export_scenes({ sel.s }) end
    end
    ImGui.EndPopup(ctx)
  end
  if rec then
    ImGui.SameLine(ctx, 0, 14)
    ImGui.TextColored(ctx, C.rec, '● Recording clip')
  end
end

local function draw_ui()
  draw_toolbar()
  draw_toolbar2()
  ImGui.Spacing(ctx)

  local avail_w, avail_h = ImGui.GetContentRegionAvail(ctx)
  local grid_w = math.max(100, avail_w - SCENE_W - 6)
  local mid_h = math.max(60, avail_h - HEADER_H - FOOTER_H - 8)
  local no_scroll = ImGui.WindowFlags_NoScrollbar | ImGui.WindowFlags_NoScrollWithMouse

  ImGui.PushStyleVar(ctx, ImGui.StyleVar_WindowPadding, 0, 0)
  ImGui.PushStyleVar(ctx, ImGui.StyleVar_ItemSpacing, 6, 2)

  -- row 1: headers
  if ImGui.BeginChild(ctx, 'hdr', grid_w, HEADER_H, ImGui.ChildFlags_None, no_scroll) then
    ImGui.SetScrollX(ctx, grid_scroll_x)
    draw_headers()
    ImGui.EndChild(ctx)
  end
  ImGui.SameLine(ctx)
  if ImGui.BeginChild(ctx, 'hdr_master', SCENE_W, HEADER_H, ImGui.ChildFlags_None, no_scroll) then
    ImGui.SetCursorPos(ctx, 8, 6)
    ImGui.Text(ctx, 'Scenes')
    ImGui.EndChild(ctx)
  end

  -- row 2: grid + scenes
  if ImGui.BeginChild(ctx, 'grid', grid_w, mid_h, ImGui.ChildFlags_None, ImGui.WindowFlags_HorizontalScrollbar) then
    draw_grid()
    grid_scroll_x, grid_scroll_y = ImGui.GetScrollX(ctx), ImGui.GetScrollY(ctx)
    ImGui.EndChild(ctx)
  end
  ImGui.SameLine(ctx)
  if ImGui.BeginChild(ctx, 'scenes', SCENE_W, mid_h, ImGui.ChildFlags_None, no_scroll) then
    ImGui.SetScrollY(ctx, grid_scroll_y)
    draw_scenes()
    ImGui.EndChild(ctx)
  end

  -- row 3: mixer or clip editor
  if footer_mode == 'clip' then
    if ImGui.BeginChild(ctx, 'editor', avail_w, FOOTER_H, ImGui.ChildFlags_None, no_scroll) then
      draw_clip_editor(avail_w, FOOTER_H)
      ImGui.EndChild(ctx)
    end
  else
    if ImGui.BeginChild(ctx, 'footer', grid_w, FOOTER_H, ImGui.ChildFlags_None, no_scroll) then
      ImGui.SetScrollX(ctx, grid_scroll_x)
      draw_footer()
      ImGui.EndChild(ctx)
    end
    ImGui.SameLine(ctx)
    if ImGui.BeginChild(ctx, 'footer_master', SCENE_W, FOOTER_H, ImGui.ChildFlags_None, no_scroll) then
      draw_strip('master', reaper.GetMasterTrack(0), 4, SCENE_W - 8, stop_all_clips, 'Stop All Clips')
      ImGui.EndChild(ctx)
    end
  end

  ImGui.PopStyleVar(ctx, 2)
  handle_keys()
end

------------------------------------------------------------------------------
-- Main loop
------------------------------------------------------------------------------
local function loop()
  tick_engine()
  tick_rec()
  ctl_poll()
  if gate_mouse and not ImGui.IsMouseDown(ctx, 0) then
    release_clip(gate_mouse[1], gate_mouse[2])
    gate_mouse = nil
  end

  push_theme()
  ImGui.SetNextWindowSize(ctx, 1100, 620, ImGui.Cond_FirstUseEver)
  local flags = ImGui.WindowFlags_NoScrollbar | ImGui.WindowFlags_NoScrollWithMouse
  local visible, open = ImGui.Begin(ctx, SCRIPT_NAME, true, flags)
  if visible then
    draw_ui()
    ImGui.End(ctx)
  end
  pop_theme()

  ctl_update_leds()
  if dirty then save_state() end
  if open then reaper.defer(loop) end
end

reaper.atexit(function()
  if rec then restore_rec_settings(rec) rec = nil end
  ctl_clear_leds()
  stop_all_now()
  if dirty then save_state() end
end)

math.randomseed(math.floor(reaper.time_precise() * 1000))
check_project_switch()
reaper.defer(loop)
