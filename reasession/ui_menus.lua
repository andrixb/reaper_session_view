-- Right-click menus of cells, empty cells, tracks and scenes, and the colour palette.
return function(A)
  local ImGui = A.ImGui
  local U = A.util

  -- a palette of colour buttons; returns the chosen colour or nil
  function A.palette_picker(id)
    local ctx = A.ctx
    local picked
    for i, pc in ipairs(A.PALETTE) do
      if ImGui.ColorButton(ctx, '##' .. id .. i, pc, ImGui.ColorEditFlags_NoTooltip, 18, 18) then picked = pc end
      if i % 8 ~= 0 then ImGui.SameLine(ctx, 0, 3) end
    end
    return picked
  end

  -- a name field that has the keyboard when its menu opens
  local function name_field(label, value, width)
    local ctx = A.ctx
    if ImGui.IsWindowAppearing(ctx) then ImGui.SetKeyboardFocusHere(ctx) end
    ImGui.SetNextItemWidth(ctx, width or 180)
    local rv, v = ImGui.InputText(ctx, label, value or '')
    return rv, v
  end

  function A.cell_menu(ci, s, clip)
    local ctx = A.ctx
    local col = A.state.columns[ci]
    local list = A.sel_cells()
    local many = #list > 1
    if ImGui.MenuItem(ctx, many and 'Play selected cells' or 'Play', 'Return') then A.trigger_cells(list) end
    if ImGui.MenuItem(ctx, 'Queue', 'Alt-click', A.queued[U.key(ci, s)] == true) then A.toggle_queue(ci, s) end
    if ImGui.MenuItem(ctx, 'Stop track') then A.stop_column(ci) end
    ImGui.Separator(ctx)
    if clip.midi then
      if ImGui.MenuItem(ctx, 'Edit in MIDI editor', 'E') then A.edit_midi_clip(ci, s) end
    else
      if ImGui.MenuItem(ctx, 'Edit (start, end, transpose)', 'E') then A.open_editor(ci, s) end
    end
    local rv, nn = name_field('Name', clip.name)
    if rv then clip.name = nn A.mark_dirty() end
    if ImGui.BeginMenu(ctx, 'Colour') then
      local c = A.palette_picker('cellpal')
      if c then
        for _, cs in ipairs(list) do
          local cl = A.state.columns[cs[1]].slots[cs[2]]
          if cl then cl.color = c end
        end
        A.mark_dirty()
      end
      if ImGui.MenuItem(ctx, 'Colour of the track') then
        for _, cs in ipairs(list) do
          local cl = A.state.columns[cs[1]].slots[cs[2]]
          local tc = A.track_colour(A.column_track(A.state.columns[cs[1]]))
          if cl and tc then cl.color = tc end
        end
        A.mark_dirty()
      end
      ImGui.EndMenu(ctx)
    end
    local r1, loop = ImGui.Checkbox(ctx, 'Loop', clip.loop or false)
    if r1 then clip.loop = loop A.mark_dirty() A.update_live_preview(col, s, clip) end
    if not clip.midi then
      ImGui.SameLine(ctx)
      local r2, warp = ImGui.Checkbox(ctx, 'Follow tempo', clip.warp or false)
      if r2 then clip.warp = warp A.mark_dirty() A.update_live_preview(col, s, clip) end
    end
    if ImGui.MenuItem(ctx, 'Show in inspector', 'I') then A.prefs.inspector = true A.save_prefs() end
    ImGui.Separator(ctx)
    if ImGui.MenuItem(ctx, 'Replace with file...') then A.browse_file_into(ci, s) end
    if ImGui.MenuItem(ctx, 'Replace with selected item') then A.import_selected_item(ci, s) end
    if ImGui.MenuItem(ctx, 'Insert into arrangement at edit cursor') then A.clip_to_arrangement(ci, s) end
    if clip.file and ImGui.MenuItem(ctx, 'Show in Media Explorer') then reaper.OpenMediaExplorer(clip.file, false) end
    ImGui.Separator(ctx)
    if ImGui.MenuItem(ctx, 'Copy', 'Cmd+C') then A.copy_cells(list) end
    if ImGui.MenuItem(ctx, 'Cut', 'Cmd+X') then
      if A.copy_cells(list) then A.delete_cells(list) end
    end
    if ImGui.MenuItem(ctx, 'Delete', 'Delete') then A.delete_cells(list) end
    ImGui.TextDisabled(ctx, clip.file or '')
  end

  function A.empty_menu(ci, s)
    local ctx = A.ctx
    local col = A.state.columns[ci]
    local rec = A.rec
    if rec and rec.col == col and rec.s == s then
      if ImGui.MenuItem(ctx, 'End recording at the next quantize point') then A.rec_slot_click() end
      if ImGui.MenuItem(ctx, 'Cancel recording') then A.cancel_record() end
      return
    end
    local has_track = A.column_track(col) ~= nil
    if ImGui.MenuItem(ctx, 'Record into this cell (' .. A.REC_LENGTHS[A.state.rec_len].label .. ')', nil, false,
        rec == nil and has_track) then
      A.start_record(ci, s)
    end
    ImGui.Separator(ctx)
    if ImGui.MenuItem(ctx, 'Load file...') then A.browse_file_into(ci, s) end
    if ImGui.MenuItem(ctx, 'Take selected item') then A.import_selected_item(ci, s) end
    if ImGui.BeginMenu(ctx, 'New MIDI clip', has_track and reaper.CF_ExportMediaSource ~= nil) then
      for _, bars in ipairs({ 1, 2, 4, 8 }) do
        if ImGui.MenuItem(ctx, bars .. (bars == 1 and ' bar' or ' bars')) then A.new_midi_clip(ci, s, bars) end
      end
      ImGui.EndMenu(ctx)
    end
    if ImGui.MenuItem(ctx, 'Paste', 'Cmd+V', false, A.clipboard() ~= nil) then A.paste_cells(ci, s) end
    ImGui.Separator(ctx)
    if ImGui.MenuItem(ctx, 'Stop track') then A.stop_column(ci) end
  end

  local function input_menu(tr)
    local ctx = A.ctx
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
    ImGui.Separator(ctx)
    -- MIDI: 4096 + device * 32 + channel (device 63 = all inputs, channel 0 = all channels)
    local all = 4096 + 63 * 32
    if ImGui.MenuItem(ctx, 'MIDI: all inputs, all channels', nil, cur == all) then
      reaper.SetMediaTrackInfo_Value(tr, 'I_RECINPUT', all)
      reaper.SetMediaTrackInfo_Value(tr, 'I_RECMODE', 0)
    end
    for d = 0, reaper.GetNumMIDIInputs() - 1 do
      local ok, nm = reaper.GetMIDIInputName(d, '')
      if ok then
        local v = 4096 + d * 32
        if ImGui.MenuItem(ctx, 'MIDI: ' .. nm .. '##md' .. d, nil, cur == v) then
          reaper.SetMediaTrackInfo_Value(tr, 'I_RECINPUT', v)
          reaper.SetMediaTrackInfo_Value(tr, 'I_RECMODE', 0)
        end
      end
    end
  end

  function A.track_menu(ci, col)
    local ctx = A.ctx
    local tr = A.column_track(col)
    local loops = A.prefs.layout == 'loops'
    if tr then
      local _, name = reaper.GetTrackName(tr)
      local rv, nn = name_field('Name', name, 160)
      if rv then reaper.GetSetMediaTrackInfo_String(tr, 'P_NAME', nn, true) end
      if ImGui.BeginMenu(ctx, 'Colour') then
        local c = A.palette_picker('trkpal')
        if c then reaper.SetTrackColor(tr, U.native_from_rgba(c) & 0xFFFFFF) end
        ImGui.EndMenu(ctx)
      end
      if ImGui.MenuItem(ctx, 'Show effects') then reaper.TrackFX_Show(tr, 0, 1) end
      if ImGui.BeginMenu(ctx, 'Record input') then
        input_menu(tr)
        ImGui.EndMenu(ctx)
      end
    end
    if ImGui.MenuItem(ctx, 'Use the selected track instead') then
      local st = reaper.GetSelectedTrack(0, 0)
      if st then
        A.stop_play(col)
        A.cancel_pending(col)
        col.guid, col._track = reaper.GetTrackGUID(st), nil
        A.mark_dirty()
      end
    end
    ImGui.Separator(ctx)
    if ImGui.MenuItem(ctx, loops and 'Move up' or 'Move left', nil, false, ci > 1) then A.move_column(ci, -1) end
    if ImGui.MenuItem(ctx, loops and 'Move down' or 'Move right', nil, false, ci < #A.state.columns) then A.move_column(ci, 1) end
    ImGui.Separator(ctx)
    if ImGui.MenuItem(ctx, 'Remove from the grid (keep the track)') then A.remove_column(ci, false) end
    if ImGui.MenuItem(ctx, 'Remove and delete the track') then A.remove_column(ci, true) end
  end

  function A.scene_menu(s)
    local ctx = A.ctx
    local scene = A.state.scenes[s]
    local loops = A.prefs.layout == 'loops'
    local rv, nn = name_field('Name', A.scene_label(s), 160)
    if rv then scene.name = nn A.mark_dirty() end
    if ImGui.MenuItem(ctx, 'Play scene') then A.launch_scene(s) end
    if ImGui.MenuItem(ctx, 'Queue scene', 'Alt-click') then A.queue_scene(s) end
    if ImGui.MenuItem(ctx, 'Settings in inspector', 'I') then
      A.sel_scene(s)
      A.prefs.inspector = true
      A.save_prefs()
    end
    ImGui.Separator(ctx)
    if ImGui.MenuItem(ctx, 'Copy playing cells here', 'Cmd+Page Up') then A.copy_playing_to_scene(s) end
    if ImGui.MenuItem(ctx, 'Copy selected items here (new scene)') then
      local _, err = A.copy_selection_to_scene(s + 1)
      if err then A.say(err) end
    end
    if ImGui.MenuItem(ctx, 'Export scene to arrangement') then A.export_scenes({ s }) end
    ImGui.Separator(ctx)
    if ImGui.MenuItem(ctx, loops and 'Insert scene before' or 'Insert scene above') then A.insert_scene(s) end
    if ImGui.MenuItem(ctx, loops and 'Insert scene after' or 'Insert scene below', 'Cmd+Page Down') then A.insert_scene(s + 1) end
    if ImGui.MenuItem(ctx, 'Duplicate scene') then A.duplicate_scene(s) end
    if ImGui.MenuItem(ctx, loops and 'Move left' or 'Move up', nil, false, s > 1) then A.move_scene(s, -1) end
    if ImGui.MenuItem(ctx, loops and 'Move right' or 'Move down', nil, false, s < #A.state.scenes) then A.move_scene(s, 1) end
    ImGui.Separator(ctx)
    if ImGui.MenuItem(ctx, 'Delete scene', nil, false, #A.state.scenes > 1) then A.delete_scene(s) end
  end
end
