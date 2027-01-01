-- Keys, as in Logic Pro 13's Live Loops grid (and ReaPertino's Dark 13 keys). In ImGui, Mod_Ctrl is
-- Command on macOS and Ctrl elsewhere; Mod_Super is Control on macOS and the Windows key elsewhere.
-- That is how ReaPertino maps Logic's keys too.
return function(A)
  local ImGui = A.ImGui

  local function pressed(key, rep) return ImGui.IsKeyPressed(A.ctx, key, rep ~= false) end

  -- moves the focus by (dt tracks, ds scenes); extend: grow the selection
  local function move(dt, ds, extend)
    local st = A.state
    local sel = A.sel
    if sel.kind == 'scene' then
      if ds ~= 0 then A.sel_scene(math.max(1, math.min(#st.scenes, sel.s + ds))) end
      if dt ~= 0 then A.sel_cell(math.max(1, math.min(#st.columns, sel.c or 1)), sel.s) end
    elseif sel.kind == 'track' then
      if dt ~= 0 then A.sel_track(math.max(1, math.min(#st.columns, sel.c + dt))) end
      if ds ~= 0 then A.sel_cell(sel.c, math.max(1, math.min(#st.scenes, (sel.s or 1)))) end
    else
      local c = math.max(1, math.min(#st.columns, (sel.c or 1) + dt))
      local s = math.max(1, math.min(#st.scenes, (sel.s or 1) + ds))
      A.sel_cell(c, s, extend and 'extend' or nil)
    end
    A.scroll_to_sel = true
  end

  function A.handle_keys()
    local ctx = A.ctx
    if not ImGui.IsWindowFocused(ctx, ImGui.FocusedFlags_RootAndChildWindows) then return end
    if ImGui.IsAnyItemActive(ctx) or ImGui.IsPopupOpen(ctx, '', ImGui.PopupFlags_AnyPopupId) then return end
    local m = ImGui.GetKeyMods(ctx)
    local cmd = (m & ImGui.Mod_Ctrl) ~= 0
    local ctrl = (m & ImGui.Mod_Super) ~= 0 -- Logic's Control key
    local shift = (m & ImGui.Mod_Shift) ~= 0
    local alt = (m & ImGui.Mod_Alt) ~= 0
    local st, p = A.state, A.prefs
    local sel = A.sel
    local loops = p.layout == 'loops'

    -- undo, clipboard
    if cmd and pressed(ImGui.Key_Z) then
      if shift then A.redo() else A.undo() end
      return
    end
    if cmd and pressed(ImGui.Key_C) then A.copy_cells(A.sel_cells()) return end
    if cmd and pressed(ImGui.Key_X) then
      local list = A.sel_cells()
      if A.copy_cells(list) then A.delete_cells(list) end
      return
    end
    if cmd and pressed(ImGui.Key_V) then
      if sel.kind == 'cell' and st.columns[sel.c] then A.paste_cells(sel.c, sel.s) end
      return
    end
    if cmd and pressed(ImGui.Key_A) then
      A.sel = { kind = 'cell', c = 1, s = 1, ac = 1, as = 1, set = {} }
      for ci, col in ipairs(st.columns) do
        for s in pairs(col.slots) do A.sel.set[ci .. ':' .. s] = true end
      end
      return
    end

    -- Logic: Return triggers, Alt+Return queues, Alt+Cmd+Return plays the focused scene,
    -- Ctrl+Cmd+Return retriggers
    local enter = pressed(ImGui.Key_Enter, false) or pressed(ImGui.Key_KeypadEnter, false)
    if enter then
      if alt and cmd then
        A.launch_scene(sel.s or 1)
      elseif alt then
        if sel.kind == 'scene' then A.queue_scene(sel.s)
        else for _, cs in ipairs(A.sel_cells()) do A.toggle_queue(cs[1], cs[2]) end end
      elseif sel.kind == 'scene' then
        A.launch_scene(sel.s)
      elseif sel.kind == 'track' then
        A.stop_column(sel.c)
      else
        A.trigger_cells(A.sel_cells(), ctrl and cmd)
      end
      return
    end

    if pressed(ImGui.Key_Space, false) then
      if A.transport_playing() then reaper.OnStopButton() else A.start_transport_on_grid() end
    end

    -- scenes: Cmd+Page Down inserts an empty one, Cmd+Page Up copies the playing cells here
    if cmd and pressed(ImGui.Key_PageDown) then
      local at = (sel.s or #st.scenes) + 1
      A.insert_scene(at)
      A.sel_scene(at)
      return
    end
    if cmd and pressed(ImGui.Key_PageUp) then A.copy_playing_to_scene(sel.s or 1) return end
    -- Cmd+Home: Logic's "Copy to Live Loops Scene" for the selected items
    if cmd and pressed(ImGui.Key_Home) then
      local _, err = A.copy_selection_to_scene()
      if err then A.say(err) end
      return
    end

    -- Shift+P selects the playing cells
    if shift and not cmd and pressed(ImGui.Key_P) then
      local list = A.playing_cells()
      if #list > 0 then
        A.sel = { kind = 'cell', c = list[1][1], s = list[1][2], set = {} }
        for _, cs in ipairs(list) do A.sel.set[cs[1] .. ':' .. cs[2]] = true end
      end
      return
    end
    -- Ctrl+P: performance recording
    if ctrl and pressed(ImGui.Key_P) then A.set_arr_rec(not A.arr_rec) return end
    -- Ctrl+Alt+Z: wide cells
    if ctrl and alt and pressed(ImGui.Key_Z) then p.wide = not p.wide A.save_prefs() return end

    -- arrows follow the screen: in Live Loops tracks go up and down, scenes left and right.
    -- Alt+Left/Right selects the previous/next scene.
    local up, down = pressed(ImGui.Key_UpArrow), pressed(ImGui.Key_DownArrow)
    local left, right = pressed(ImGui.Key_LeftArrow), pressed(ImGui.Key_RightArrow)
    if alt and (left or right) then
      A.sel_scene(math.max(1, math.min(#st.scenes, (sel.s or 1) + (right and 1 or -1))))
      A.scroll_to_sel = true
      return
    end
    local v = (down and 1 or 0) - (up and 1 or 0)
    local h = (right and 1 or 0) - (left and 1 or 0)
    if v ~= 0 or h ~= 0 then
      if loops then move(v, h, shift) else move(h, v, shift) end
      return
    end

    if not cmd and not ctrl and not alt then
      if pressed(ImGui.Key_Delete) or pressed(ImGui.Key_Backspace) then
        if sel.kind == 'cell' then A.delete_cells(A.sel_cells()) end
        return
      end
      if pressed(ImGui.Key_Escape) then
        if next(A.queued) then A.queued = {} else A.sel_cell(sel.c or 1, sel.s or 1) end
        return
      end
      -- panels: I inspector, E editor, X mixer (session), L hides the grid (Logic: Tracks view)
      if pressed(ImGui.Key_I, false) then p.inspector = not p.inspector A.save_prefs() end
      if pressed(ImGui.Key_E, false) then
        local clip, _, ci, s = A.focus_clip()
        if clip and clip.midi then A.edit_midi_clip(ci, s)
        else p.footer = p.footer == 'editor' and 'none' or 'editor' A.save_prefs() end
      end
      if pressed(ImGui.Key_X, false) and not loops then
        p.footer = p.footer == 'mixer' and 'none' or 'mixer'
        A.save_prefs()
      end
      if pressed(ImGui.Key_L, false) then A.hide() end
    end
  end
end
