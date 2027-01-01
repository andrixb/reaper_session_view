-- Editing MIDI clips in REAPER's MIDI editor. The clip goes into a temporary item after the end of
-- the project on its track; when the MIDI editor closes (or "Done" is pressed) the item is written
-- to a new MIDI file, the clip takes it, and the item is removed.
return function(A)
  local U = A.util

  A.midi_edit = nil -- { item, track, col, s, opened, new }

  local CMD_OPEN_EDITOR = 40153 -- Item: Open in built-in MIDI editor

  local function project_end()
    local last = 0
    for i = 0, reaper.CountMediaItems(0) - 1 do
      local it = reaper.GetMediaItem(0, i)
      local e = reaper.GetMediaItemInfo_Value(it, 'D_POSITION') + reaper.GetMediaItemInfo_Value(it, 'D_LENGTH')
      if e > last then last = e end
    end
    -- four bars after the last item, on a bar line
    local _, m = reaper.TimeMap2_timeToBeats(0, last)
    return reaper.TimeMap2_beatsToTime(0, 0, math.floor(m or 0) + 4)
  end

  -- writes the events of a MIDI file into a take
  local function fill_take(take, m, start_qn)
    local q0 = reaper.MIDI_GetPPQPosFromProjQN(take, start_qn)
    local ppq = reaper.MIDI_GetPPQPosFromProjQN(take, start_qn + 1) - q0
    local parts, last = {}, 0
    for _, e in ipairs(m.events) do
      local tick = math.floor(e[1] / m.ppq * ppq + 0.5)
      parts[#parts + 1] = string.pack('<i4Bs4', tick - last, 0, e[2])
      last = tick
    end
    local len = math.floor(m.len / m.ppq * ppq + 0.5)
    parts[#parts + 1] = string.pack('<i4Bs4', math.max(0, len - last), 0, '\xB0\x7B\x00')
    reaper.MIDI_SetAllEvts(take, table.concat(parts))
    reaper.MIDI_Sort(take)
  end

  local function open(tr, t0, t1)
    reaper.Undo_BeginBlock()
    local item = reaper.CreateNewMIDIItemInProj(tr, t0, t1, false)
    reaper.Undo_EndBlock('ReaSession: edit MIDI clip', -1)
    return item
  end

  local function show(item)
    reaper.SelectAllMediaItems(0, false)
    reaper.SetMediaItemSelected(item, true)
    reaper.UpdateArrange()
    reaper.Main_OnCommand(CMD_OPEN_EDITOR, 0)
  end

  function A.edit_midi_clip(ci, s)
    if A.midi_edit then A.finish_midi_edit() end
    local col = A.state.columns[ci]
    local clip = col and col.slots[s]
    local tr = col and A.column_track(col)
    if not clip or not clip.midi or not tr then return end
    local m = A.read_midi(clip.file)
    if not m then reaper.MB('Could not read the MIDI file.', A.name, 0) return end
    local t0 = project_end()
    local qn0 = reaper.TimeMap2_timeToQN(0, t0)
    local len_qn = math.max(m.len / m.ppq, 1)
    local item = open(tr, t0, reaper.TimeMap2_QNToTime(0, qn0 + len_qn))
    local take = reaper.GetActiveTake(item)
    fill_take(take, m, qn0)
    reaper.GetSetMediaItemTakeInfo_String(take, 'P_NAME', clip.name or '', true)
    reaper.SetMediaItemInfo_Value(item, 'I_CUSTOMCOLOR', U.native_from_rgba(clip.color or A.PALETTE[2]))
    A.midi_edit = { item = item, track = tr, col = col, s = s, opened = reaper.time_precise() }
    show(item)
  end

  -- an empty MIDI clip of `bars` bars in slot (ci, s), opened in the MIDI editor
  function A.new_midi_clip(ci, s, bars)
    if A.midi_edit then A.finish_midi_edit() end
    local col = A.state.columns[ci]
    local tr = col and A.column_track(col)
    if not tr then return end
    local t0 = project_end()
    local qn0 = reaper.TimeMap2_timeToQN(0, t0)
    local item = open(tr, t0, reaper.TimeMap2_QNToTime(0, qn0 + (bars or 1) * A.qn_per_bar(t0)))
    reaper.SetMediaItemInfo_Value(item, 'I_CUSTOMCOLOR', U.native_from_rgba(A.default_clip_colour(col, true)))
    A.midi_edit = { item = item, track = tr, col = col, s = s, opened = reaper.time_precise(), new = true }
    show(item)
  end

  -- writes the item into the clip (or a new clip) and removes it
  function A.finish_midi_edit(discard)
    local e = A.midi_edit
    A.midi_edit = nil
    if not e or not reaper.ValidatePtr2(0, e.item, 'MediaItem*') then return end
    local take = reaper.GetActiveTake(e.item)
    local ci
    for i, c in ipairs(A.state.columns) do if c == e.col then ci = i break end end
    if take and ci and not discard and reaper.CF_ExportMediaSource then
      local old = e.col.slots[e.s]
      local name = (old and old.name) or 'MIDI'
      local path = U.free_path(A.media_folder(), U.basename(name):gsub('[^%w%-_ ]', '') .. ' edit', 'mid')
      if reaper.CF_ExportMediaSource(reaper.GetMediaItemTake_Source(take), path) then
        if old and not e.new then
          old.file = path
          A.rebuild_clip_source(e.col, e.s, old)
          old.follow_bars = math.max(1, math.floor((old._len_qn or 4) / A.qn_per_bar() + 0.5))
          A.mark_dirty()
        elseif not old then
          local clip = A.new_clip(path, { name = 'MIDI', color = A.default_clip_colour(e.col, true) })
          A.set_clip(ci, e.s, clip)
        end
      end
    end
    reaper.Undo_BeginBlock()
    local editor = reaper.MIDIEditor_GetActive()
    if editor and reaper.MIDIEditor_GetTake(editor) == take then reaper.MIDIEditor_OnCommand(editor, 2) end -- close
    reaper.DeleteTrackMediaItem(reaper.GetMediaItem_Track(e.item), e.item)
    reaper.UpdateArrange()
    reaper.Undo_EndBlock('ReaSession: finish editing MIDI clip', -1)
  end

  -- once per frame: the MIDI editor was closed -> finish
  function A.tick_midi_edit()
    local e = A.midi_edit
    if not e then return end
    if not reaper.ValidatePtr2(0, e.item, 'MediaItem*') then A.midi_edit = nil return end
    if reaper.time_precise() - e.opened < 1 then return end
    local editor = reaper.MIDIEditor_GetActive()
    local take = reaper.GetActiveTake(e.item)
    if not editor or reaper.MIDIEditor_GetTake(editor) ~= take then
      e.gone = e.gone or reaper.time_precise()
      if reaper.time_precise() - e.gone > 0.5 then A.finish_midi_edit() end
    else
      e.gone = nil
    end
  end
end
