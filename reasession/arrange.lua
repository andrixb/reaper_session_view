-- The arrangement: performance recording (launched clips become items), exporting scenes to the
-- timeline, and Logic's "Copy to Live Loops Scene" (timeline items become a scene).
return function(A)
  local U = A.util

  A.arr_rec = false

  function A.create_arr_item(tr, clip, t0, t1)
    if not tr or not reaper.ValidatePtr2(0, tr, 'MediaTrack*') or t1 <= t0 + 0.001 then return nil end
    local src = A.make_source(clip) -- owned by the take from here on
    if not src then return nil end
    local item = reaper.AddMediaItemToTrack(tr)
    reaper.SetMediaItemInfo_Value(item, 'D_POSITION', t0)
    reaper.SetMediaItemInfo_Value(item, 'D_LENGTH', t1 - t0)
    reaper.SetMediaItemInfo_Value(item, 'B_LOOPSRC', clip.loop and 1 or 0)
    local take = reaper.AddTakeToMediaItem(item)
    reaper.SetMediaItemTake_Source(take, src)
    if not clip.midi then
      reaper.SetMediaItemTakeInfo_Value(take, 'D_PLAYRATE', A.clip_rate(clip))
      reaper.SetMediaItemTakeInfo_Value(take, 'B_PPITCH', 1)
      reaper.SetMediaItemTakeInfo_Value(take, 'D_PITCH', clip.pitch or 0)
    end
    reaper.SetMediaItemTakeInfo_Value(take, 'D_VOL', clip.gain or 1)
    if (clip.fade_in or 0) > 0 then reaper.SetMediaItemInfo_Value(item, 'D_FADEINLEN', clip.fade_in) end
    if (clip.fade_out or 0) > 0 then reaper.SetMediaItemInfo_Value(item, 'D_FADEOUTLEN', clip.fade_out) end
    reaper.GetSetMediaItemTakeInfo_String(take, 'P_NAME', clip.name or '', true)
    reaper.SetMediaItemInfo_Value(item, 'I_CUSTOMCOLOR', U.native_from_rgba(clip.color or A.PALETTE[1]))
    return item
  end

  function A.arr_open(col, clip, t0)
    if A.arr_rec and clip then
      col._arrseg = { clip = U.copy_clip(clip), t0 = t0, secs = A.clip_play_seconds(clip) }
    end
  end

  function A.arr_close(col, t1)
    local seg = col._arrseg
    col._arrseg = nil
    if not seg then return end
    t1 = t1 or (A.transport_playing() and A.now_pos() or A.last_play_pos)
    if not seg.clip.loop then t1 = math.min(t1, seg.t0 + seg.secs) end
    if A.create_arr_item(A.column_track(col), seg.clip, seg.t0, t1) then
      reaper.UpdateArrange()
      reaper.Undo_OnStateChange('ReaSession: record clip to arrangement')
    end
  end

  function A.set_arr_rec(on)
    if not on then
      for _, col in ipairs(A.state.columns) do A.arr_close(col) end
    else
      -- clips already playing are recorded from now on
      local now = A.now_pos()
      for _, col in ipairs(A.state.columns) do
        if col._play and A.transport_playing() then
          local clip = col.slots[col._play.slot]
          if clip then
            A.arr_rec = true
            A.arr_open(col, clip, now)
          end
        end
      end
    end
    A.arr_rec = on
  end

  -- one pass of the clip into the arrangement at the edit cursor
  function A.clip_to_arrangement(ci, s)
    local col = A.state.columns[ci]
    local clip = A.slot_clip(col, s)
    local tr = A.column_track(col)
    if not clip or not tr then return end
    local t = reaper.GetCursorPosition()
    reaper.Undo_BeginBlock()
    local item = A.create_arr_item(tr, clip, t, t + A.clip_play_seconds(clip))
    reaper.UpdateArrange()
    reaper.Undo_EndBlock('ReaSession: insert clip into arrangement', -1)
    return item
  end

  local function scene_length_qn(s)
    local qpb, bpm = A.qn_per_bar(), reaper.Master_GetTempo()
    local bars = 0
    for _, col in ipairs(A.state.columns) do
      local clip = col.slots[s]
      if clip and A.ensure_source(clip) then
        bars = math.max(bars, math.ceil(A.clip_play_seconds(clip) * bpm / 60 / qpb - 0.02))
      end
    end
    return bars * qpb
  end

  local function export_scene(s, t)
    local qn = scene_length_qn(s)
    if qn <= 0 then return t end
    local t_end = reaper.TimeMap2_QNToTime(0, reaper.TimeMap2_timeToQN(0, t) + qn)
    for _, col in ipairs(A.state.columns) do
      local clip = col.slots[s]
      if clip then
        local e = clip.loop and t_end or math.min(t_end, t + A.clip_play_seconds(clip))
        A.create_arr_item(A.column_track(col), clip, t, e)
      end
    end
    return t_end
  end

  -- Lays the given scenes out one after another, starting at the bar of the edit cursor.
  function A.export_scenes(list)
    local _, m = reaper.TimeMap2_timeToBeats(0, reaper.GetCursorPosition())
    local t = reaper.TimeMap2_beatsToTime(0, 0, math.floor(m or 0))
    reaper.Undo_BeginBlock()
    reaper.PreventUIRefresh(1)
    for _, s in ipairs(list) do t = export_scene(s, t) end
    reaper.PreventUIRefresh(-1)
    reaper.UpdateArrange()
    reaper.Undo_EndBlock('ReaSession: export scenes to arrangement', -1)
  end

  function A.export_all_scenes()
    local list = {}
    for s = 1, #A.state.scenes do list[#list + 1] = s end
    A.export_scenes(list)
  end

  -- the name of the region (or else the marker) at time t
  local function region_name_at(t)
    local _, regidx = reaper.GetLastMarkerAndCurRegion(0, t)
    if regidx and regidx >= 0 then
      local _, _, _, _, name = reaper.EnumProjectMarkers(regidx)
      if name and name ~= '' then return name end
    end
  end

  -- Logic's "Copy to Live Loops Scene": the selected items become a new scene. Tracks that have no
  -- column yet get one. Returns the new scene's index, or nil and a message.
  function A.copy_selection_to_scene(at)
    local n = reaper.CountSelectedMediaItems(0)
    if n == 0 then return nil, 'Select items in the arrangement first.' end
    local st = A.state
    -- the leftmost selected item of each track
    local per_track, order, first_pos = {}, {}, nil
    for i = 0, n - 1 do
      local item = reaper.GetSelectedMediaItem(0, i)
      local tr = reaper.GetMediaItem_Track(item)
      local pos = reaper.GetMediaItemInfo_Value(item, 'D_POSITION')
      first_pos = first_pos and math.min(first_pos, pos) or pos
      local cur = per_track[tr]
      if not cur then order[#order + 1] = tr end
      if not cur or pos < reaper.GetMediaItemInfo_Value(cur, 'D_POSITION') then per_track[tr] = item end
    end
    table.sort(order, function(a, b)
      return reaper.GetMediaTrackInfo_Value(a, 'IP_TRACKNUMBER') < reaper.GetMediaTrackInfo_Value(b, 'IP_TRACKNUMBER')
    end)
    -- a new scene after `at`, or after the last scene that has anything in it
    if not at then
      at = 0
      for _, col in ipairs(st.columns) do
        for s in pairs(col.slots) do if s > at then at = s end end
      end
      at = at + 1
    end
    A.insert_scene(at)
    st.scenes[at].name = region_name_at(first_pos) or ''
    local errors = {}
    for _, tr in ipairs(order) do
      local ci = A.column_of_track(tr)
      if not ci then ci = A.add_column_for_track(tr) end
      local clip, err = A.clip_from_item(per_track[tr], st.columns[ci])
      if clip then A.set_clip(ci, at, clip) else errors[#errors + 1] = err end
    end
    A.sel_scene(at)
    if #errors > 0 then return at, table.concat(errors, '\n') end
    return at
  end
end
