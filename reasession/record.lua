-- Recording into slots. Uses REAPER's time-selection auto-punch on the column's track only, then
-- trims and glues the recorded item, keeps its file (audio) or writes a MIDI file, loads it into
-- the slot and removes the item from the arrangement.
return function(A)
  local CMD_PLAY, CMD_RECORD = 1007, 1013
  local CMD_RECMODE_NORMAL, CMD_RECMODE_ITEM, CMD_RECMODE_TIMESEL = 40252, 40253, 40076
  local CMD_GLUE_IGNORE_TIMESEL = 40362

  A.rec = nil -- the recording (only one at a time)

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

  function A.restore_rec_settings(r)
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

  function A.start_record(ci, s)
    if A.rec then return end
    local state = A.state
    local col = state.columns[ci]
    local tr = col and A.column_track(col)
    if not tr then reaper.MB('This track is missing in the project.', A.name, 0) return end
    if col.slots[s] then return end
    if is_recording() then reaper.MB('REAPER is already recording.', A.name, 0) return end

    local saved = { mode = current_rec_mode(), arms = {}, repeat_on = reaper.GetSetRepeat(-1),
                    own_arm = reaper.GetMediaTrackInfo_Value(tr, 'I_RECARM') }
    saved.ts1, saved.ts2 = reaper.GetSet_LoopTimeRange2(0, false, false, 0, 0, false)

    local playing = A.transport_playing()
    local t, preroll_start
    if playing then
      t = A.next_quant_time(A.now_pos(), state.quantize)
    else
      -- one bar of pre-roll from the start of the current bar
      local _, m = reaper.TimeMap2_timeToBeats(0, reaper.GetCursorPosition())
      m = math.floor(m or 0)
      preroll_start = reaper.TimeMap2_beatsToTime(0, 0, m)
      t = reaper.TimeMap2_beatsToTime(0, 0, m + 1)
    end
    local bars = A.REC_LENGTHS[state.rec_len].bars
    local t_end
    if bars > 0 then
      t_end = reaper.TimeMap2_QNToTime(0, reaper.TimeMap2_timeToQN(0, t) + bars * A.qn_per_bar(t))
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

    -- the track's clip stops when recording starts
    if col._play then
      A.cancel_pending(col)
      col._pending = { action = 'stop', t = t, created = playing and A.now_pos() or t }
    end

    A.rec = { col = col, s = s, track = tr, t = t, t_end = t_end, saved = saved, phase = 'recording',
              before = track_item_guids(tr), bpm = reaper.Master_GetTempo(), started = reaper.time_precise() }

    if not playing then reaper.SetEditCurPos(preroll_start, false, false) end
    reaper.Main_OnCommand(CMD_RECORD, 0)
    A.was_playing = true
  end

  function A.cancel_record()
    local rec = A.rec
    if not rec then return end
    if is_recording() then reaper.Main_OnCommand(CMD_PLAY, 0) end
    rec.phase = 'cancel'
    rec.deadline = reaper.time_precise() + 3
  end

  -- A click on the recording slot: end at the next quantize point (or cancel if not started yet).
  function A.rec_slot_click()
    local rec = A.rec
    if not rec or rec.phase ~= 'recording' then return end
    local now = A.now_pos()
    if now < rec.t then A.cancel_record() return end
    local t = A.next_quant_time(now, A.state.quantize)
    if t <= rec.t + 0.05 then
      t = reaper.TimeMap2_QNToTime(0, reaper.TimeMap2_timeToQN(0, rec.t) + A.qn_per_bar(rec.t))
    end
    if not rec.t_end or t < rec.t_end then rec.t_end = t end
  end

  local function trim_item(item, take, t1, t2)
    local p = reaper.GetMediaItemInfo_Value(item, 'D_POSITION')
    if p < t1 then
      local d = t1 - p
      reaper.SetMediaItemTakeInfo_Value(take, 'D_STARTOFFS', reaper.GetMediaItemTakeInfo_Value(take, 'D_STARTOFFS') + d)
      reaper.SetMediaItemInfo_Value(item, 'D_POSITION', t1)
      reaper.SetMediaItemInfo_Value(item, 'D_LENGTH', reaper.GetMediaItemInfo_Value(item, 'D_LENGTH') - d)
    end
    p = reaper.GetMediaItemInfo_Value(item, 'D_POSITION')
    if p + reaper.GetMediaItemInfo_Value(item, 'D_LENGTH') > t2 then
      reaper.SetMediaItemInfo_Value(item, 'D_LENGTH', t2 - p)
    end
    for _, k in ipairs({ 'D_FADEINLEN', 'D_FADEOUTLEN', 'D_FADEINLEN_AUTO', 'D_FADEOUTLEN_AUTO' }) do
      reaper.SetMediaItemInfo_Value(item, k, 0)
    end
  end

  local function finish_record()
    local r = A.rec
    A.rec = nil
    local state = A.state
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
      if take then
        local midi = reaper.TakeIsMIDI(take)
        trim_item(best, take, t1, t2)
        -- REAPER's "Recording: add recorded media to project" settings can leave the item unselected;
        -- glue needs it selected
        -- glue, so the file holds exactly the recorded bars
        reaper.SelectAllMediaItems(0, false)
        reaper.SetMediaItemSelected(best, true)
        reaper.Main_OnCommand(CMD_GLUE_IGNORE_TIMESEL, 0)
        local glued = reaper.GetSelectedMediaItem(0, 0) or best
        local gtake = reaper.GetActiveTake(glued)
        local src = gtake and reaper.GetMediaItemTake_Source(gtake)
        local name = 'Rec ' .. os.date('%H:%M:%S')
        local colour = A.default_clip_colour(r.col, midi)
        if midi and src and reaper.CF_ExportMediaSource then
          local path = A.util.free_path(A.media_folder(), 'ReaSession MIDI ' .. os.date('%Y%m%d-%H%M%S'), 'mid')
          if reaper.CF_ExportMediaSource(src, path) then
            clip = A.new_clip(path, { name = name, color = colour })
          end
        elseif src then
          local fn = reaper.GetMediaSourceFileName(src, '')
          if fn and fn ~= '' then
            clip = A.new_clip(fn, { name = name, color = colour })
            clip.bpm = r.bpm
            clip.loop, clip.warp = true, true
          end
        end
        if clip then
          local qn = reaper.TimeMap2_timeToQN(0, t2) - reaper.TimeMap2_timeToQN(0, t1)
          clip.follow_bars = math.max(1, math.floor(qn / A.qn_per_bar(t1) + 0.5))
        end
      end
    end

    -- keep only the file: remove every item recorded on the track during this pass
    for _, it in ipairs(new_track_items(tr, r.before)) do reaper.DeleteTrackMediaItem(tr, it) end
    A.restore_rec_settings(r)
    reaper.PreventUIRefresh(-1)
    reaper.UpdateArrange()
    reaper.Undo_EndBlock('ReaSession: record clip', -1)

    if not clip then return end
    local ci
    for i, c in ipairs(state.columns) do if c == r.col then ci = i break end end
    if not ci then return end
    local s = r.s
    while r.col.slots[s] do s = s + 1 end -- the slot got filled meanwhile: use the next free one
    A.ensure_scenes(s)
    A.set_clip(ci, s, clip)

    -- go on seamlessly: the new clip starts playing where the recording ended
    if state.rec_launch and A.transport_playing() then
      local col = r.col
      A.cancel_pending(col)
      A.stop_play(col)
      local p = A.start_preview(col, clip, A.now_pos() - t2, false)
      if p then
        col._play = { slot = s, preview = p, pos = 0, t0 = t2 }
        A.arr_open(col, clip, t2)
        A.schedule_follow(col, s, clip, t2)
      end
    end
  end

  function A.tick_rec()
    local rec = A.rec
    if not rec then return end
    local now = A.now_pos()
    local wall = reaper.time_precise()
    if rec.phase == 'recording' then
      if is_recording() then
        rec.last_pos = now
        if rec.t_end and now >= rec.t_end + 0.03 then
          reaper.Main_OnCommand(CMD_PLAY, 0) -- leave record mode, keep playing
          rec.phase, rec.deadline = 'collect', wall + 3
        end
      elseif wall - rec.started > 1.0 then
        -- recording was ended from REAPER (stop or play pressed)
        local last = rec.last_pos or rec.t
        rec.t_end = rec.t_end and math.min(rec.t_end, last) or last
        rec.phase, rec.deadline = 'collect', wall + 3
      end
    end
    if rec.phase == 'collect' or rec.phase == 'cancel' then
      if not is_recording() then
        finish_record()
      elseif wall > rec.deadline then
        A.restore_rec_settings(rec)
        A.rec = nil
      end
    end
  end
end
