-- Columns are REAPER tracks, found again by GUID.
return function(A)
  local U = A.util

  function A.column_track(col)
    if col._track and reaper.ValidatePtr2(0, col._track, 'MediaTrack*') then return col._track end
    col._track = nil
    if col.guid then
      local tr = reaper.BR_GetMediaTrackByGUID(0, col.guid)
      if tr then col._track = tr end
    end
    return col._track
  end

  function A.column_name(col, ci)
    local tr = A.column_track(col)
    if tr then
      local _, name = reaper.GetTrackName(tr)
      return name
    end
    return (col.name or ('Track ' .. ci)) .. ' (missing)'
  end

  function A.track_colour(tr)
    if tr then
      local native = reaper.GetTrackColor(tr)
      if native ~= 0 then return U.rgba_from_native(native) end
    end
  end

  function A.column_color(col)
    return A.track_colour(A.column_track(col)) or 0x6A6A6AFF
  end

  function A.column_of_track(tr)
    local guid = reaper.GetTrackGUID(tr)
    for ci, col in ipairs(A.state.columns) do
      if col.guid == guid then return ci, col end
    end
  end

  function A.add_column_for_track(tr)
    local col = { guid = reaper.GetTrackGUID(tr), slots = {} }
    A.state.columns[#A.state.columns + 1] = col
    A.mark_dirty()
    return #A.state.columns, col
  end

  function A.add_column_new_track()
    reaper.Undo_BeginBlock()
    local idx = reaper.CountTracks(0)
    reaper.InsertTrackAtIndex(idx, true)
    local tr = reaper.GetTrack(0, idx)
    reaper.GetSetMediaTrackInfo_String(tr, 'P_NAME', 'Loops ' .. (#A.state.columns + 1), true)
    reaper.TrackList_AdjustWindows(false)
    reaper.Undo_EndBlock('ReaSession: add track', -1)
    return A.add_column_for_track(tr)
  end

  function A.add_columns_from_selected_tracks()
    local n = reaper.CountSelectedTracks(0)
    for i = 0, n - 1 do
      local tr = reaper.GetSelectedTrack(0, i)
      if not A.column_of_track(tr) then A.add_column_for_track(tr) end
    end
    if n == 0 then reaper.MB('Select one or more tracks in REAPER first.', A.name, 0) end
  end

  -- every track of the project, in project order, that has no column yet
  function A.add_all_tracks()
    for i = 0, reaper.CountTracks(0) - 1 do
      local tr = reaper.GetTrack(0, i)
      if not A.column_of_track(tr) then A.add_column_for_track(tr) end
    end
  end

  function A.track_armed(tr) return tr and reaper.GetMediaTrackInfo_Value(tr, 'I_RECARM') > 0 end

  function A.remove_column(ci, delete_track)
    local col = A.state.columns[ci]
    A.cancel_pending(col)
    A.stop_play(col)
    for _, clip in pairs(col.slots) do A.trash_source(clip) end
    if delete_track then
      local tr = A.column_track(col)
      if tr then
        reaper.Undo_BeginBlock()
        reaper.DeleteTrack(tr)
        reaper.Undo_EndBlock('ReaSession: delete track', -1)
      end
    end
    table.remove(A.state.columns, ci)
    A.mark_dirty()
    A.sel_clamp()
  end

  function A.move_column(ci, delta)
    local to = ci + delta
    local cols = A.state.columns
    if to < 1 or to > #cols then return end
    cols[ci], cols[to] = cols[to], cols[ci]
    A.mark_dirty()
  end
end
