-- The control bar, the inspector (left), the editor (bottom), the mixer of the session layout,
-- and the windows for the controller and the options.
return function(A)
  local ImGui = A.ImGui
  local U = A.util
  local clamp = U.clamp

  local edit_drag -- 'start' | 'end' while a marker is dragged in the editor

  function A.open_editor(ci, s)
    A.sel_cell(ci, s)
    local clip = A.state.columns[ci] and A.state.columns[ci].slots[s]
    if clip and clip.midi then A.edit_midi_clip(ci, s) return end
    A.prefs.footer = 'editor'
    A.save_prefs()
  end

  -- runs fn(clip, col, s) for every selected clip (the inspector edits them all at once)
  local function each_selected(fn)
    for _, cs in ipairs(A.sel_cells()) do
      local col = A.state.columns[cs[1]]
      local clip = col and col.slots[cs[2]]
      if clip then fn(clip, col, cs[2]) end
    end
    A.mark_dirty()
  end

  ------------------------------------------------------------------------------
  -- Control bar
  ------------------------------------------------------------------------------
  local function lcd()
    local ctx = A.ctx
    local C = A.C
    local pos = A.now_pos()
    local beat, measure = reaper.TimeMap2_timeToBeats(0, pos)
    local num, denom, bpm = reaper.TimeMap_GetTimeSigAtTime(0, pos)
    local x, y = ImGui.GetCursorScreenPos(ctx)
    local w, h = 250, 30
    ImGui.InvisibleButton(ctx, '##lcd', w, h)
    local dl = ImGui.GetWindowDrawList(ctx)
    ImGui.DrawList_AddRectFilled(dl, x, y, x + w, y + h, C.well, 5)
    local bar = string.format('%d  %d', math.floor(measure or 0) + 1, math.floor(beat or 0) + 1)
    ImGui.DrawList_AddTextEx(dl, A.fonts.lcd, 20, x + 10, y + 4, C.text, bar)
    ImGui.DrawList_AddTextEx(dl, A.fonts.lcd, 20, x + 96, y + 4, C.text, string.format('%.1f', bpm))
    ImGui.DrawList_AddTextEx(dl, A.fonts.small, 11, x + 156, y + 3, C.text_dim, string.format('%d/%d', num, denom))
    local scene = A.scene_playing and A.state.scenes[A.scene_playing] and A.scene_playing
    local label = scene and ('Scene ' .. scene) or ''
    if scene and A.scene_label(scene) ~= '' then label = A.scene_label(scene) end
    A.text_clipped(dl, x + 156, y, x + w - 4, y + h, x + 156, y + 15, C.text_dim, label, A.fonts.small)
    -- drag on the tempo to change it, double-click to type it
    if ImGui.IsItemHovered(ctx) then
      local mx = ImGui.GetMousePos(ctx)
      if mx > x + 90 and mx < x + 150 then
        A.tip('Drag up or down to change the tempo')
      end
    end
    if ImGui.IsItemActive(ctx) then
      local _, dy = ImGui.GetMouseDragDelta(ctx, 0, 0)
      if dy ~= 0 then
        ImGui.ResetMouseDragDelta(ctx, 0)
        local fine = (ImGui.GetKeyMods(ctx) & ImGui.Mod_Shift) ~= 0
        reaper.SetCurrentBPM(0, clamp(bpm - dy * (fine and 0.05 or 0.5), 20, 400), true)
      end
    end
  end

  local function view_menu()
    local ctx = A.ctx
    local p = A.prefs
    for key, label in pairs(A.LAYOUTS) do
      if ImGui.MenuItem(ctx, label, nil, p.layout == key) then p.layout = key A.save_prefs() end
    end
    ImGui.Separator(ctx)
    if ImGui.MenuItem(ctx, 'Inspector', 'I', p.inspector) then p.inspector = not p.inspector A.save_prefs() end
    if ImGui.MenuItem(ctx, 'Editor', 'E', p.footer == 'editor') then
      p.footer = p.footer == 'editor' and 'none' or 'editor'
      A.save_prefs()
    end
    if p.layout == 'session' and ImGui.MenuItem(ctx, 'Mixer', 'X', p.footer == 'mixer') then
      p.footer = p.footer == 'mixer' and 'none' or 'mixer'
      A.save_prefs()
    end
    ImGui.Separator(ctx)
    if ImGui.MenuItem(ctx, 'Zoom in', 'Cmd+wheel', false, p.zoom < #A.ZOOMS) then p.zoom = p.zoom + 1 A.save_prefs() end
    if ImGui.MenuItem(ctx, 'Zoom out', 'Cmd+wheel', false, p.zoom > 1) then p.zoom = p.zoom - 1 A.save_prefs() end
    if ImGui.MenuItem(ctx, 'Wide cells', 'Ctrl+Alt+Z', p.wide) then p.wide = not p.wide A.save_prefs() end
    ImGui.Separator(ctx)
    ImGui.TextDisabled(ctx, 'Colours: ' .. A.look_name)
  end

  local function options_popup()
    local ctx = A.ctx
    local st, p = A.state, A.prefs
    ImGui.TextDisabled(ctx, 'This project')
    local r1, v1 = ImGui.Checkbox(ctx, 'Stop clips when the transport stops', st.stop_with_transport)
    if r1 then st.stop_with_transport = v1 A.mark_dirty() end
    local r2, v2 = ImGui.Checkbox(ctx, 'Sample-accurate starts on bar lines (SWS)', st.sample_sync)
    if r2 then st.sample_sync = v2 A.mark_dirty() end
    local r3, v3 = ImGui.Checkbox(ctx, 'Play a clip right after recording it', st.rec_launch)
    if r3 then st.rec_launch = v3 A.mark_dirty() end
    if A.stops_at_project_end() then
      ImGui.Separator(ctx)
      ImGui.TextColored(ctx, A.C.queued, 'REAPER stops playback at the end of the project,')
      ImGui.TextColored(ctx, A.C.queued, 'so cells stop in an empty or short project.')
      if ImGui.Button(ctx, 'Turn off "Stop playback at end of project"') then
        reaper.SNM_SetIntConfigVar('stopprojlen', reaper.SNM_GetIntConfigVar('stopprojlen', 0) & ~1)
      end
      A.tip('The same as Preferences > Audio > Playback > "Stop playback at end of project"')
    end
    ImGui.Separator(ctx)
    ImGui.TextDisabled(ctx, 'All projects')
    local r4, v4 = ImGui.Checkbox(ctx, 'Copy imported files into the project folder', p.copy_media)
    if r4 then p.copy_media = v4 A.save_prefs() end
    local r5, v5 = ImGui.Checkbox(ctx, 'New clips take the colour of their track', p.track_colour)
    if r5 then p.track_colour = v5 A.save_prefs() end
    ImGui.Separator(ctx)
    if ImGui.MenuItem(ctx, 'Export all scenes to the arrangement') then A.export_all_scenes() end
    if ImGui.MenuItem(ctx, 'Copy selected items to a new scene', 'Cmd+Home') then
      local _, err = A.copy_selection_to_scene()
      if err then A.say(err) end
    end
    if ImGui.MenuItem(ctx, 'Add all tracks of the project') then A.add_all_tracks() end
    ImGui.Separator(ctx)
    ImGui.TextDisabled(ctx, 'Keys: see the README, or hover over the buttons.')
  end

  local function controller_popup()
    local ctx = A.ctx
    local C = A.C
    local ctl = A.state.ctl
    if not reaper.MIDI_GetRecentInputEvent then
      ImGui.TextColored(ctx, C.missing, 'Needs a REAPER with MIDI_GetRecentInputEvent (6.x or newer).')
    end
    local re, en = ImGui.Checkbox(ctx, 'Use a MIDI controller', ctl.enabled)
    if re then
      if not en then A.ctl_clear_leds() A.ctl_programmer_mode(false) end
      ctl.enabled = en
      A.mark_dirty()
      if en then A.ctl_programmer_mode(true) end
    end
    local pick = A.combo('Layout', A.CTL_LAYOUTS, ctl.layout, 250)
    if pick then A.ctl_clear_leds() ctl.layout = pick A.mark_dirty() end
    if ctl.layout == 1 then
      local names = {}
      for i, m in ipairs(A.LAUNCHPADS) do names[i] = m.name end
      local m = A.combo('Model', names, ctl.model or 1, 250)
      if m then ctl.model = m A.mark_dirty() A.ctl_programmer_mode(true) end
    end
    local in_label = 'Any enabled input'
    if ctl.in_dev >= 0 then
      local ok, nm = reaper.GetMIDIInputName(ctl.in_dev, '')
      in_label = ok and nm or ('Device ' .. ctl.in_dev)
    end
    ImGui.SetNextItemWidth(ctx, 250)
    if ImGui.BeginCombo(ctx, 'Input', in_label) then
      if ImGui.Selectable(ctx, 'Any enabled input', ctl.in_dev < 0) then ctl.in_dev = -1 A.mark_dirty() end
      for i = 0, reaper.GetNumMIDIInputs() - 1 do
        local ok, nm = reaper.GetMIDIInputName(i, '')
        if ok and ImGui.Selectable(ctx, nm .. '##in' .. i, ctl.in_dev == i) then ctl.in_dev = i A.mark_dirty() end
      end
      ImGui.EndCombo(ctx)
    end
    local out_label = 'None (no lights)'
    if ctl.out_dev >= 0 then
      local ok, nm = reaper.GetMIDIOutputName(ctl.out_dev, '')
      out_label = ok and nm or ('Device ' .. ctl.out_dev)
    end
    ImGui.SetNextItemWidth(ctx, 250)
    if ImGui.BeginCombo(ctx, 'Output (lights)', out_label) then
      if ImGui.Selectable(ctx, 'None (no lights)', ctl.out_dev < 0) then A.ctl_clear_leds() ctl.out_dev = -1 A.mark_dirty() end
      for i = 0, reaper.GetNumMIDIOutputs() - 1 do
        local ok, nm = reaper.GetMIDIOutputName(i, '')
        if ok and ImGui.Selectable(ctx, nm .. '##out' .. i, ctl.out_dev == i) then
          A.ctl_clear_leds()
          ctl.out_dev = i
          A.mark_dirty()
          A.ctl_programmer_mode(true)
        end
      end
      ImGui.EndCombo(ctx)
    end
    local rr, rt = ImGui.Checkbox(ctx, 'Tracks in rows, like the Live Loops grid', ctl.rows_are_tracks == true)
    if rr then A.ctl_clear_leds() ctl.rows_are_tracks = rt A.mark_dirty() end
    if ctl.layout ~= 1 then
      ImGui.SetNextItemWidth(ctx, 100)
      local rb, nb = ImGui.InputInt(ctx, 'First note', ctl.base or 0)
      if rb then A.ctl_clear_leds() ctl.base = clamp(nb, 0, 127) A.mark_dirty() end
      ImGui.TextDisabled(ctx, 'Pads: 64 notes from the first note, then 8 side notes, then Stop All.')
    else
      ImGui.TextDisabled(ctx, 'Arrows move the view. The right column plays scenes (or stops')
      ImGui.TextDisabled(ctx, 'tracks, when tracks are in rows). The top right button stops all.')
      if ImGui.Button(ctx, 'Switch to Programmer mode') then A.ctl_programmer_mode(true) end
    end
    ImGui.Separator(ctx)
    local c1, s1, c2, s2 = A.ctl_area()
    ImGui.Text(ctx, string.format('View: tracks %d-%d, scenes %d-%d', c1, c2, s1, s2))
    if ImGui.ArrowButton(ctx, '##bl', ImGui.Dir_Left) then A.ctl_bank_c = A.ctl_bank_c - 1 A.ctl_clamp_bank() end
    ImGui.SameLine(ctx)
    if ImGui.ArrowButton(ctx, '##br', ImGui.Dir_Right) then A.ctl_bank_c = A.ctl_bank_c + 1 A.ctl_clamp_bank() end
    ImGui.SameLine(ctx)
    if ImGui.ArrowButton(ctx, '##bu', ImGui.Dir_Up) then A.ctl_bank_s = A.ctl_bank_s - 1 A.ctl_clamp_bank() end
    ImGui.SameLine(ctx)
    if ImGui.ArrowButton(ctx, '##bd', ImGui.Dir_Down) then A.ctl_bank_s = A.ctl_bank_s + 1 A.ctl_clamp_bank() end
    ImGui.SameLine(ctx)
    if ImGui.Button(ctx, 'Refresh lights') then A.ctl_refresh_leds() end
    ImGui.TextDisabled(ctx, 'In REAPER: Preferences > MIDI Devices, enable the input "for control')
    ImGui.TextDisabled(ctx, 'messages", so the pads do not also play armed tracks.')
  end

  function A.draw_control_bar()
    local ctx = A.ctx
    local C = A.C
    local p = A.prefs
    local st = A.state

    -- left: inspector, editor, layout
    if A.toggle_button('I##insp', p.inspector, C.accent, 26) then p.inspector = not p.inspector A.save_prefs() end
    A.tip('Inspector (I)')
    ImGui.SameLine(ctx, 0, 2)
    if A.toggle_button('E##edit', p.footer == 'editor', C.accent, 26) then
      p.footer = p.footer == 'editor' and 'none' or 'editor'
      A.save_prefs()
    end
    A.tip('Editor (E)')
    if p.layout == 'session' then
      ImGui.SameLine(ctx, 0, 2)
      if A.toggle_button('X##mix', p.footer == 'mixer', C.accent, 26) then
        p.footer = p.footer == 'mixer' and 'none' or 'mixer'
        A.save_prefs()
      end
      A.tip('Mixer (X)')
    end
    ImGui.SameLine(ctx, 0, 8)
    if ImGui.Button(ctx, 'View') then ImGui.OpenPopup(ctx, 'view') end
    if ImGui.BeginPopup(ctx, 'view') then view_menu() ImGui.EndPopup(ctx) end

    -- transport and display
    A.flow(300, 16)
    local playing = A.transport_playing()
    if A.toggle_button('##play', playing, C.play, 30, 30) then
      if playing then reaper.OnPlayButton() else A.start_transport_on_grid() end
    end
    do
      local x1, y1 = ImGui.GetItemRectMin(ctx)
      local x2, y2 = ImGui.GetItemRectMax(ctx)
      A.draw_play(ImGui.GetWindowDrawList(ctx), (x1 + x2) / 2, (y1 + y2) / 2, 12, playing and C.text_dark or C.text)
    end
    A.tip('Play (Space)')
    ImGui.SameLine(ctx, 0, 2)
    if ImGui.Button(ctx, '##stopt', 30, 30) then reaper.OnStopButton() end
    do
      local x1, y1 = ImGui.GetItemRectMin(ctx)
      local x2, y2 = ImGui.GetItemRectMax(ctx)
      A.draw_stop(ImGui.GetWindowDrawList(ctx), (x1 + x2) / 2, (y1 + y2) / 2, 10, C.text)
    end
    A.tip('Stop')
    ImGui.SameLine(ctx, 0, 2)
    if A.toggle_button('##perf', A.arr_rec, C.rec, 30, 30) then A.set_arr_rec(not A.arr_rec) end
    do
      local x1, y1 = ImGui.GetItemRectMin(ctx)
      local x2, y2 = ImGui.GetItemRectMax(ctx)
      local on = A.arr_rec and U.blink(2)
      A.draw_rec(ImGui.GetWindowDrawList(ctx), (x1 + x2) / 2, (y1 + y2) / 2, 12, on and C.text or C.rec)
    end
    A.tip('Performance recording (Ctrl+P): what you play is written to the arrangement')
    ImGui.SameLine(ctx, 0, 8)
    lcd()

    -- quantize and recording length
    A.flow(270, 16)
    ImGui.AlignTextToFramePadding(ctx)
    ImGui.TextDisabled(ctx, 'Quantize')
    ImGui.SameLine(ctx)
    local labels = {}
    for i, q in ipairs(A.QUANT) do labels[i] = q.label end
    local q = A.combo('##quant', labels, st.quantize, 76)
    if q then st.quantize = q A.mark_dirty() end
    A.tip('When launched cells start')
    ImGui.SameLine(ctx, 0, 10)
    ImGui.TextDisabled(ctx, 'Rec')
    ImGui.SameLine(ctx)
    local rl = {}
    for i, r in ipairs(A.REC_LENGTHS) do rl[i] = r.label end
    local r = A.combo('##reclen', rl, st.rec_len, 76)
    if r then st.rec_len = r A.mark_dirty() end
    A.tip('Length of a recording. "Open" records until you click the cell again.')

    -- add, undo, controller, options
    A.flow(330, 16)
    if ImGui.Button(ctx, '+ Track') then ImGui.OpenPopup(ctx, 'addtrack') end
    if ImGui.BeginPopup(ctx, 'addtrack') then
      if ImGui.MenuItem(ctx, 'New track') then A.add_column_new_track() end
      if ImGui.MenuItem(ctx, 'Selected tracks') then A.add_columns_from_selected_tracks() end
      if ImGui.MenuItem(ctx, 'All tracks of the project') then A.add_all_tracks() end
      ImGui.EndPopup(ctx)
    end
    ImGui.SameLine(ctx, 0, 2)
    if ImGui.Button(ctx, '+ Scene') then
      local at = (A.sel.kind == 'scene' and A.sel.s or #st.scenes) + 1
      A.insert_scene(at)
      A.sel_scene(at)
    end
    A.tip('Insert an empty scene (Cmd+Page Down)')
    ImGui.SameLine(ctx, 0, 10)
    ImGui.BeginDisabled(ctx, not A.can_undo())
    if ImGui.Button(ctx, 'Undo') then A.undo() end
    ImGui.EndDisabled(ctx)
    ImGui.SameLine(ctx, 0, 2)
    ImGui.BeginDisabled(ctx, not A.can_redo())
    if ImGui.Button(ctx, 'Redo') then A.redo() end
    ImGui.EndDisabled(ctx)
    ImGui.SameLine(ctx, 0, 10)
    if A.toggle_button('Controller', st.ctl.enabled, C.ctl_box) then ImGui.OpenPopup(ctx, 'controller') end
    if ImGui.BeginPopup(ctx, 'controller') then controller_popup() ImGui.EndPopup(ctx) end
    ImGui.SameLine(ctx, 0, 2)
    if ImGui.Button(ctx, 'Options') then ImGui.OpenPopup(ctx, 'options') end
    if ImGui.BeginPopup(ctx, 'options') then options_popup() ImGui.EndPopup(ctx) end

    -- messages
    local msg = A.message
    if A.rec then
      A.flow(140, 16)
      ImGui.AlignTextToFramePadding(ctx)
      ImGui.TextColored(ctx, C.rec, 'Recording a cell')
    elseif A.midi_edit then
      A.flow(220, 16)
      if ImGui.Button(ctx, 'Done editing MIDI') then A.finish_midi_edit() end
      ImGui.SameLine(ctx)
      if ImGui.Button(ctx, 'Discard') then A.finish_midi_edit(true) end
    elseif msg and reaper.time_precise() < msg.until_t then
      A.flow(200, 16)
      ImGui.AlignTextToFramePadding(ctx)
      ImGui.TextColored(ctx, C.queued, msg.text)
    end
  end

  ------------------------------------------------------------------------------
  -- Inspector
  ------------------------------------------------------------------------------
  local function section(title)
    local ctx = A.ctx
    ImGui.Spacing(ctx)
    ImGui.PushFont(ctx, A.fonts.bold)
    ImGui.Text(ctx, title)
    ImGui.PopFont(ctx)
    ImGui.Separator(ctx)
  end

  local function row(label)
    local ctx = A.ctx
    ImGui.AlignTextToFramePadding(ctx)
    ImGui.TextDisabled(ctx, label)
    ImGui.SameLine(ctx, 96)
    ImGui.SetNextItemWidth(ctx, -1)
  end

  local function inspect_cell(clip, col, s)
    local ctx = A.ctx
    local C = A.C
    local n = #A.sel_cells()
    section(n > 1 and (n .. ' cells') or 'Cell')
    row('Name')
    local rv, nn = ImGui.InputText(ctx, '##name', clip.name)
    if rv then clip.name = nn A.mark_dirty() end
    row('Colour')
    ImGui.ColorButton(ctx, '##curcol', clip.color or A.PALETTE[1], ImGui.ColorEditFlags_NoTooltip, 18, 18)
    if ImGui.IsItemClicked(ctx, 0) then ImGui.OpenPopup(ctx, 'inspal') end
    if ImGui.BeginPopup(ctx, 'inspal') then
      local c = A.palette_picker('inspal')
      if c then each_selected(function(cl) cl.color = c end) ImGui.CloseCurrentPopup(ctx) end
      ImGui.EndPopup(ctx)
    end
    ImGui.SameLine(ctx)
    ImGui.TextDisabled(ctx, clip.midi and 'MIDI' or 'Audio')

    row('Play mode')
    local m = A.combo('##mode', A.LAUNCH_MODES, clip.mode or 1, -1)
    if m then each_selected(function(cl) cl.mode = m end) end
    A.tip('Trigger: a click starts it (again). Toggle: a click on a playing cell stops it.\nGate: plays while the button or pad is held.')
    row('Quantize')
    local ql = { 'Project' }
    for i, q in ipairs(A.QUANT) do ql[i + 1] = q.label end
    local qi = A.combo('##cq', ql, (clip.quant or 0) + 1, -1)
    if qi then each_selected(function(cl) cl.quant = qi - 1 end) end

    local r1, loop = ImGui.Checkbox(ctx, 'Loop', clip.loop or false)
    if r1 then each_selected(function(cl, c2, s2) cl.loop = loop A.update_live_preview(c2, s2, cl) end) end
    if not clip.midi then
      ImGui.SameLine(ctx)
      local r2, warp = ImGui.Checkbox(ctx, 'Follow tempo', clip.warp or false)
      if r2 then each_selected(function(cl, c2, s2) cl.warp = warp A.update_live_preview(c2, s2, cl) end) end
      A.tip('Stretch the clip to the project tempo, keeping its pitch')
      row('Clip tempo')
      local r3, bpm = ImGui.DragDouble(ctx, '##bpm', clip.bpm or 120, 0.05, 20, 400, '%.2f BPM')
      if r3 then clip.bpm = bpm A.mark_dirty() A.update_live_preview(col, s, clip) end
      if ImGui.SmallButton(ctx, 'x2') then clip.bpm = clip.bpm * 2 A.mark_dirty() A.update_live_preview(col, s, clip) end
      ImGui.SameLine(ctx)
      if ImGui.SmallButton(ctx, '/2') then clip.bpm = clip.bpm / 2 A.mark_dirty() A.update_live_preview(col, s, clip) end
      ImGui.SameLine(ctx)
      ImGui.TextDisabled(ctx, string.format('%.2f bars', A.clip_bars(clip)))
      row('Transpose')
      local rp, pitch = ImGui.DragDouble(ctx, '##pitch', clip.pitch or 0, 0.05, -24, 24, '%.2f st')
      if rp then clip.pitch = pitch A.mark_dirty() A.update_live_preview(col, s, clip) end
    else
      ImGui.TextDisabled(ctx, string.format('%.2f bars', A.clip_bars(clip)))
    end

    row('Gain')
    local db = U.lin_to_db(clip.gain or 1)
    local r4, ndb = ImGui.SliderDouble(ctx, '##gain', db, -60, 12, '%.1f dB')
    if r4 then each_selected(function(cl, c2, s2) cl.gain = U.db_to_lin(ndb) A.update_live_preview(c2, s2, cl) end) end
    if ImGui.IsItemHovered(ctx) and ImGui.IsMouseDoubleClicked(ctx, 0) then
      each_selected(function(cl, c2, s2) cl.gain = 1 A.update_live_preview(c2, s2, cl) end)
    end
    row('Fade in')
    local rf, fi = ImGui.DragDouble(ctx, '##fadein', (clip.fade_in or 0) * 1000, 1, 0, 2000, '%.0f ms')
    if rf then each_selected(function(cl) cl.fade_in = fi / 1000 end) end
    A.tip('When the cell starts')
    row('Fade out')
    local rg, fo = ImGui.DragDouble(ctx, '##fadeout', (clip.fade_out or 0) * 1000, 1, 0, 2000, '%.0f ms')
    if rg then each_selected(function(cl) cl.fade_out = fo / 1000 end) end
    A.tip('When the cell stops')

    row('Then')
    local f = A.combo('##follow', A.FOLLOW, clip.follow or 1, -1)
    if f then each_selected(function(cl) cl.follow = f end) end
    A.tip('Follow action: what happens after the number of bars below')
    if (clip.follow or 1) > 1 then
      row('after')
      local rb, fb = ImGui.DragDouble(ctx, '##fbars', clip.follow_bars or 1, 0.05, 0.25, 256, '%.2f bars')
      if rb then each_selected(function(cl) cl.follow_bars = fb end) end
    end
    ImGui.Spacing(ctx)
    ImGui.PushTextWrapPos(ctx, 0)
    ImGui.TextDisabled(ctx, clip.file or '')
    if clip._missing then ImGui.TextColored(ctx, C.missing, 'The file is missing.') end
    ImGui.PopTextWrapPos(ctx)
  end

  local function inspect_scene(s)
    local ctx = A.ctx
    local scene = A.state.scenes[s]
    section('Scene ' .. s)
    row('Name')
    local rv, nn = ImGui.InputText(ctx, '##sname', A.scene_label(s))
    if rv then scene.name = nn A.mark_dirty() end
    row('Tempo')
    local has_bpm = scene.bpm ~= nil and scene.bpm > 0
    local rb, on = ImGui.Checkbox(ctx, '##hasbpm', has_bpm)
    if rb then scene.bpm = on and reaper.Master_GetTempo() or nil A.mark_dirty() end
    if has_bpm then
      ImGui.SameLine(ctx)
      ImGui.SetNextItemWidth(ctx, -1)
      local r2, bpm = ImGui.DragDouble(ctx, '##sbpm', scene.bpm, 0.1, 20, 400, '%.2f BPM')
      if r2 then scene.bpm = bpm A.mark_dirty() end
    end
    row('Time sig.')
    local has_sig = (scene.sig_num or 0) > 0
    local rs, on2 = ImGui.Checkbox(ctx, '##hassig', has_sig)
    if rs then
      if on2 then
        local num, denom = reaper.TimeMap_GetTimeSigAtTime(0, reaper.GetCursorPosition())
        scene.sig_num, scene.sig_denom = num, denom
      else
        scene.sig_num, scene.sig_denom = nil, nil
      end
      A.mark_dirty()
    end
    if has_sig then
      ImGui.SameLine(ctx)
      ImGui.SetNextItemWidth(ctx, 60)
      local rn, num = ImGui.InputInt(ctx, '##signum', scene.sig_num, 0)
      if rn then scene.sig_num = clamp(num, 1, 32) A.mark_dirty() end
      ImGui.SameLine(ctx)
      ImGui.Text(ctx, '/')
      ImGui.SameLine(ctx)
      local denoms = { '2', '4', '8', '16' }
      local idx = ({ [2] = 1, [4] = 2, [8] = 3, [16] = 4 })[scene.sig_denom] or 2
      local d = A.combo('##sigden', denoms, idx, 56)
      if d then scene.sig_denom = tonumber(denoms[d]) A.mark_dirty() end
    end
    ImGui.PushTextWrapPos(ctx, 0)
    ImGui.TextDisabled(ctx, 'Set when the scene starts. A name such as "Drop 140 BPM 7/8" works too.')
    ImGui.PopTextWrapPos(ctx)
    row('Then')
    local f = A.combo('##sfollow', A.SCENE_FOLLOW, scene.follow or 1, -1)
    if f then scene.follow = f A.mark_dirty() end
    A.tip('Scene follow action: which scene plays next, after the bars below')
    if (scene.follow or 1) > 1 then
      row('after')
      local rf, fb = ImGui.DragDouble(ctx, '##sfbars', scene.follow_bars or 4, 0.05, 0.25, 256, '%.2f bars')
      if rf then scene.follow_bars = fb A.mark_dirty() end
    end
    ImGui.Spacing(ctx)
    if ImGui.Button(ctx, 'Play scene') then A.launch_scene(s) end
    ImGui.SameLine(ctx)
    if ImGui.Button(ctx, 'To arrangement') then A.export_scenes({ s }) end
  end

  local function inspect_track(ci)
    local ctx = A.ctx
    local col = A.state.columns[ci]
    local tr = col and A.column_track(col)
    section('Track')
    if not tr then ImGui.TextDisabled(ctx, 'The track is missing.') return end
    local _, name = reaper.GetTrackName(tr)
    row('Name')
    local rv, nn = ImGui.InputText(ctx, '##tname', name)
    if rv then reaper.GetSetMediaTrackInfo_String(tr, 'P_NAME', nn, true) end
    local n = 0
    for _ in pairs(col.slots) do n = n + 1 end
    ImGui.TextDisabled(ctx, n .. (n == 1 and ' cell' or ' cells'))
    if ImGui.Button(ctx, 'Effects') then reaper.TrackFX_Show(tr, 0, 1) end
    ImGui.SameLine(ctx)
    if ImGui.Button(ctx, 'Stop track') then A.stop_column(ci) end
  end

  function A.draw_inspector(w, h)
    local ctx = A.ctx
    local C = A.C
    ImGui.PushStyleColor(ctx, ImGui.Col_ChildBg, C.head)
    local visible = ImGui.BeginChild(ctx, 'inspector', w, h, ImGui.ChildFlags_None, ImGui.WindowFlags_None)
    ImGui.PopStyleColor(ctx)
    if not visible then return end
    ImGui.PushStyleVar(ctx, ImGui.StyleVar_ItemSpacing, 6, 4)
    ImGui.SetCursorPos(ctx, 8, 6)
    ImGui.BeginGroup(ctx)
    ImGui.PushItemWidth(ctx, w - 20)
    local sel = A.sel
    if sel.kind == 'scene' and A.state.scenes[sel.s] then
      inspect_scene(sel.s)
    elseif sel.kind == 'track' and A.state.columns[sel.c] then
      inspect_track(sel.c)
    else
      local clip, col, ci, s = A.focus_clip()
      if clip then
        inspect_cell(clip, col, s)
      else
        section('Cell')
        ImGui.TextDisabled(ctx, 'Select a cell.')
      end
      if ci and A.state.columns[ci] then
        ImGui.Spacing(ctx)
        inspect_track(ci)
      end
      if A.state.scenes[sel.s or 0] then
        ImGui.Spacing(ctx)
        inspect_scene(sel.s)
      end
    end
    ImGui.PopItemWidth(ctx)
    ImGui.EndGroup(ctx)
    ImGui.PopStyleVar(ctx)
    ImGui.EndChild(ctx)
  end

  ------------------------------------------------------------------------------
  -- Editor (audio: section, transpose; MIDI: notes and the MIDI editor)
  ------------------------------------------------------------------------------
  local function editor_midi(clip, ci, s, w, h)
    local ctx = A.ctx
    local C = A.C
    ImGui.SetCursorPos(ctx, 10, 8)
    ImGui.BeginGroup(ctx)
    ImGui.TextColored(ctx, clip.color or C.text, clip.name)
    ImGui.TextDisabled(ctx, string.format('MIDI, %.2f bars', A.clip_bars(clip)))
    if A.midi_edit and A.midi_edit.col == A.state.columns[ci] and A.midi_edit.s == s then
      if ImGui.Button(ctx, 'Done') then A.finish_midi_edit() end
      ImGui.SameLine(ctx)
      if ImGui.Button(ctx, 'Discard') then A.finish_midi_edit(true) end
    elseif ImGui.Button(ctx, 'Open in MIDI editor') then
      A.edit_midi_clip(ci, s)
    end
    ImGui.EndGroup(ctx)
    local x0 = 220
    ImGui.SetCursorPos(ctx, x0, 6)
    local ww, wh = math.max(60, w - x0 - 10), math.max(30, h - 14)
    ImGui.InvisibleButton(ctx, '##notes', ww, wh)
    local x1, y1 = ImGui.GetItemRectMin(ctx)
    local x2, y2 = ImGui.GetItemRectMax(ctx)
    local dl = ImGui.GetWindowDrawList(ctx)
    ImGui.DrawList_AddRectFilled(dl, x1, y1, x2, y2, C.well, 4)
    A.draw_clip_picture(dl, clip, x1 + 4, y1 + 4, x2 - 4, y2 - 4, clip.color or C.midi)
    if ImGui.IsItemHovered(ctx) and ImGui.IsMouseDoubleClicked(ctx, 0) then A.edit_midi_clip(ci, s) end
  end

  local function editor_audio(clip, col, s, w, h)
    local ctx = A.ctx
    local C = A.C
    A.ensure_source(clip)
    local flen = clip._file_len or clip._len or 0
    local st = clip.start or 0
    local cur_len = (clip.length or 0) > 0 and clip.length or math.max(0, flen - st)
    local changed_section = false
    local qpb = A.qn_per_bar()

    ImGui.SetCursorPos(ctx, 10, 6)
    ImGui.BeginGroup(ctx)
    ImGui.TextColored(ctx, clip.color or C.text, clip.name)
    ImGui.PushItemWidth(ctx, 110)
    local rv, v = ImGui.DragDouble(ctx, 'Start', st, 0.005, 0, math.max(0, flen - 0.01), '%.3f s')
    if rv then
      local e = st + cur_len
      clip.start = clamp(v, 0, e - 0.01)
      clip.length = e - clip.start
      A.mark_dirty()
    end
    if ImGui.IsItemDeactivatedAfterEdit(ctx) then changed_section = true end
    rv, v = ImGui.DragDouble(ctx, 'Length', cur_len, 0.005, 0.01, math.max(0.01, flen - st), '%.3f s')
    if rv then clip.length = clamp(v, 0.01, math.max(0.01, flen - st)) A.mark_dirty() end
    if ImGui.IsItemDeactivatedAfterEdit(ctx) then changed_section = true end
    rv, v = ImGui.DragDouble(ctx, 'Transpose', clip.pitch or 0, 0.05, -24, 24, '%.2f st')
    if rv then clip.pitch = v A.mark_dirty() A.update_live_preview(col, s, clip) end
    if ImGui.IsItemHovered(ctx) and ImGui.IsMouseDoubleClicked(ctx, 0) then
      clip.pitch = 0 A.mark_dirty() A.update_live_preview(col, s, clip)
    end
    ImGui.PopItemWidth(ctx)
    local rr, rev = ImGui.Checkbox(ctx, 'Reverse', clip.reverse or false)
    if rr then clip.reverse = rev A.mark_dirty() changed_section = true end
    ImGui.SameLine(ctx)
    local rl, lp = ImGui.Checkbox(ctx, 'Loop', clip.loop or false)
    if rl then clip.loop = lp A.mark_dirty() A.update_live_preview(col, s, clip) end
    ImGui.SameLine(ctx)
    local rw, wp = ImGui.Checkbox(ctx, 'Follow tempo', clip.warp or false)
    if rw then clip.warp = wp A.mark_dirty() A.update_live_preview(col, s, clip) end

    local bpm = clip.bpm or reaper.Master_GetTempo()
    local beats = cur_len * bpm / 60
    ImGui.TextDisabled(ctx, string.format('%.2f beats (%.2f bars) at %.2f BPM', beats, beats / qpb, bpm))
    if ImGui.SmallButton(ctx, 'Fit tempo') then
      local bars = math.max(1, math.floor(beats / qpb + 0.5))
      clip.bpm = bars * qpb * 60 / cur_len
      A.mark_dirty() A.update_live_preview(col, s, clip)
    end
    A.tip('Set the clip tempo so the section is a whole number of bars')
    ImGui.SameLine(ctx)
    if ImGui.SmallButton(ctx, 'Snap to bars') then
      local bar_secs = qpb * 60 / bpm
      local bars = math.max(1, math.floor(cur_len / bar_secs + 0.5))
      clip.length = math.min(math.max(0.01, flen - st), bars * bar_secs)
      A.mark_dirty() changed_section = true
    end
    A.tip('Round the section length to whole bars at the clip tempo')
    ImGui.SameLine(ctx)
    if ImGui.SmallButton(ctx, 'Reset') then
      clip.start, clip.length, clip.reverse = 0, 0, false
      A.mark_dirty() changed_section = true
    end
    ImGui.EndGroup(ctx)

    -- waveform
    local wx0 = 330
    local ww, wh = math.max(60, w - wx0 - 10), math.max(30, h - 14)
    ImGui.SetCursorPos(ctx, wx0, 6)
    ImGui.InvisibleButton(ctx, '##wave', ww, wh)
    local x1, y1 = ImGui.GetItemRectMin(ctx)
    local x2, y2 = ImGui.GetItemRectMax(ctx)
    local dl = ImGui.GetWindowDrawList(ctx)
    ImGui.DrawList_AddRectFilled(dl, x1, y1, x2, y2, C.well, 4)
    local peaks = A.clip_peaks(clip)
    if peaks and peaks.n > 0 then
      -- the whole file, the section is the bright part
      local whole = U.copy_clip(clip)
      whole._peaks, whole.start, whole.length, whole.reverse = peaks, 0, 0, false
      A.draw_clip_picture(dl, whole, x1, y1 + 3, x2, y2 - 3, clip.color or C.text)
    else
      ImGui.DrawList_AddText(dl, x1 + 8, y1 + 8, C.text_dim, clip._missing and 'The file is missing' or 'Reading the waveform...')
    end
    if flen > 0 then
      local function tx(t) return x1 + clamp(t / flen, 0, 1) * ww end
      local sx, ex = tx(st), tx(st + cur_len)
      ImGui.DrawList_AddRectFilled(dl, x1, y1, sx, y2, 0x000000B0)
      ImGui.DrawList_AddRectFilled(dl, ex, y1, x2, y2, 0x000000B0)
      if bpm > 0 then
        local beat = 60 / bpm
        local k = 0
        local per_bar = math.max(1, math.floor(qpb + 0.5))
        while k < 512 do
          local t = st + k * beat
          if t > st + cur_len then break end
          local bar_line = (k % per_bar) == 0
          ImGui.DrawList_AddLine(dl, tx(t), y1, tx(t), bar_line and y2 or y1 + 6, bar_line and 0xFFFFFF30 or 0xFFFFFF50)
          k = k + 1
        end
      end
      ImGui.DrawList_AddLine(dl, sx, y1, sx, y2, C.play, 2)
      ImGui.DrawList_AddTriangleFilled(dl, sx, y1, sx + 8, y1, sx, y1 + 8, C.play)
      ImGui.DrawList_AddLine(dl, ex, y1, ex, y2, C.rec, 2)
      ImGui.DrawList_AddTriangleFilled(dl, ex, y1, ex - 8, y1, ex, y1 + 8, C.rec)
      if col._play and col._play.slot == s and cur_len > 0 then
        local pos = (col._play.pos or 0) % cur_len
        local t = clip.reverse and (st + cur_len - pos) or (st + pos)
        ImGui.DrawList_AddLine(dl, tx(t), y1, tx(t), y2, 0xFFFFFFDD, 1)
      end
      -- markers snap to beats; Shift for free positioning
      if ImGui.IsItemActivated(ctx) then
        local mx = ImGui.GetMousePos(ctx)
        edit_drag = math.abs(mx - sx) <= math.abs(mx - ex) and 'start' or 'end'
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
        A.mark_dirty()
      end
      if ImGui.IsItemDeactivated(ctx) and edit_drag then
        edit_drag = nil
        changed_section = true
      end
      if ImGui.IsItemHovered(ctx) and not edit_drag then
        A.tip('Drag the start (green) or end (red) marker.\nThey snap to beats; hold Shift to place them freely.')
      end
    end
    if changed_section then A.rebuild_clip_source(col, s, clip) end
  end

  function A.draw_editor(w, h)
    local ctx = A.ctx
    local C = A.C
    ImGui.PushStyleColor(ctx, ImGui.Col_ChildBg, C.head)
    local visible = ImGui.BeginChild(ctx, 'editor', w, h, ImGui.ChildFlags_None,
      ImGui.WindowFlags_NoScrollbar | ImGui.WindowFlags_NoScrollWithMouse)
    ImGui.PopStyleColor(ctx)
    if not visible then return end
    ImGui.PushStyleVar(ctx, ImGui.StyleVar_ItemSpacing, 6, 4)
    local clip, col, ci, s = A.focus_clip()
    if not clip then
      ImGui.SetCursorPos(ctx, 12, 12)
      ImGui.TextDisabled(ctx, 'Select a cell to edit it.')
    elseif clip.midi then
      editor_midi(clip, ci, s, w, h)
    else
      editor_audio(clip, col, s, w, h)
    end
    ImGui.PopStyleVar(ctx)
    ImGui.EndChild(ctx)
  end

  ------------------------------------------------------------------------------
  -- Mixer (session layout)
  ------------------------------------------------------------------------------
  function A.draw_strip(id, tr, x, w, h, stop_cb, stop_label)
    local ctx = A.ctx
    local C = A.C
    local dl = ImGui.GetWindowDrawList(ctx)
    ImGui.SetCursorPos(ctx, x, 6)
    if ImGui.Button(ctx, stop_label .. '##stop' .. id, w, 22) then stop_cb() end
    if not tr then return end
    local fader_h = h - 62
    ImGui.SetCursorPos(ctx, x + 4, 34)
    local vol = reaper.GetMediaTrackInfo_Value(tr, 'D_VOL')
    local db = U.lin_to_db(vol)
    local rv, ndb = ImGui.VSliderDouble(ctx, '##vol' .. id, 22, fader_h, db, -60, 12, '')
    if rv then reaper.SetMediaTrackInfo_Value(tr, 'D_VOL', U.db_to_lin(ndb)) end
    if ImGui.IsItemHovered(ctx) then
      ImGui.SetTooltip(ctx, string.format('%.1f dB (double-click: 0 dB)', db))
      if ImGui.IsMouseDoubleClicked(ctx, 0) then reaper.SetMediaTrackInfo_Value(tr, 'D_VOL', 1) end
    end
    local fx1, fy1 = ImGui.GetItemRectMin(ctx)
    A.draw_meter(dl, fx1 + 26, fy1, 10, fader_h, tr)
    local bx = x + 46
    local mute = reaper.GetMediaTrackInfo_Value(tr, 'B_MUTE') > 0
    ImGui.SetCursorPos(ctx, bx, 34)
    if A.toggle_button('M##m' .. id, mute, C.mute, 26, 20) then
      reaper.SetMediaTrackInfo_Value(tr, 'B_MUTE', mute and 0 or 1)
    end
    if id ~= 'master' then
      local solo = reaper.GetMediaTrackInfo_Value(tr, 'I_SOLO') > 0
      ImGui.SetCursorPos(ctx, bx, 58)
      if A.toggle_button('S##s' .. id, solo, C.solo, 26, 20) then
        reaper.SetMediaTrackInfo_Value(tr, 'I_SOLO', solo and 0 or 2)
      end
      local armed = A.track_armed(tr)
      ImGui.SetCursorPos(ctx, bx + 30, 34)
      if A.toggle_button('R##r' .. id, armed, C.rec, 26, 20) then
        reaper.SetMediaTrackInfo_Value(tr, 'I_RECARM', armed and 0 or 1)
      end
      A.tip('Arm: empty cells become record buttons')
      local mon = reaper.GetMediaTrackInfo_Value(tr, 'I_RECMON') > 0
      ImGui.SetCursorPos(ctx, bx + 30, 58)
      if A.toggle_button('I##i' .. id, mon, C.input, 26, 20) then
        reaper.SetMediaTrackInfo_Value(tr, 'I_RECMON', mon and 0 or 1)
      end
      A.tip('Input monitoring')
    end
    ImGui.SetCursorPos(ctx, bx, 82)
    ImGui.SetNextItemWidth(ctx, w - 50)
    local pan = reaper.GetMediaTrackInfo_Value(tr, 'D_PAN')
    local rp, np = ImGui.SliderDouble(ctx, '##pan' .. id, pan, -1, 1, '')
    if rp then reaper.SetMediaTrackInfo_Value(tr, 'D_PAN', np) end
    if ImGui.IsItemHovered(ctx) then
      ImGui.SetTooltip(ctx, string.format('Pan %d%% (double-click: centre)', math.floor(pan * 100 + 0.5)))
      if ImGui.IsMouseDoubleClicked(ctx, 0) then reaper.SetMediaTrackInfo_Value(tr, 'D_PAN', 0) end
    end
    ImGui.SetCursorPos(ctx, bx, 106)
    ImGui.TextDisabled(ctx, string.format('%.1f dB', db))
  end

  A.MIXER_H = 172

  function A.draw_mixer()
    local ctx = A.ctx
    local G = A.G
    for ci, col in ipairs(A.state.columns) do
      local x = (ci - 1) * (G.cw + G.gap)
      A.draw_strip('c' .. ci, A.column_track(col), x, G.cw, A.MIXER_H, function() A.stop_column(ci) end,
        A.column_has_audio(col) and 'Stop' or ' ')
    end
    ImGui.SetCursorPos(ctx, #A.state.columns * (G.cw + G.gap) + 40, 0)
    ImGui.Dummy(ctx, 1, 1)
  end
end
