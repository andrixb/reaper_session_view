-- Playback (SWS CF_Preview), quantized launching, follow actions, scenes, and the edits of the grid.
return function(A)
  local U = A.util
  local clamp = U.clamp

  A.was_playing = false
  A.last_bpm = nil
  A.last_play_pos = 0
  A.scene_next = nil -- a scene follow action that is waiting: { s, t }

  function A.transport_playing() return (reaper.GetPlayState() & 1) == 1 end

  function A.now_pos()
    if A.transport_playing() then return reaper.GetPlayPosition2Ex(0) end
    return reaper.GetCursorPosition()
  end

  local function preview_alive_pos(p)
    if not p then return nil end
    local ok, v = reaper.CF_Preview_GetValue(p, 'D_POSITION')
    if ok then return v end
  end

  local function stop_preview(p)
    if p then reaper.CF_Preview_Stop(p) end
  end
  A.stop_preview = stop_preview

  function A.start_preview(col, clip, offset, align)
    local src = A.ensure_source(clip)
    if not src then return nil end
    local p = reaper.CF_CreatePreview(src)
    if not p then return nil end
    local tr = A.column_track(col)
    if tr then reaper.CF_Preview_SetOutputTrack(p, 0, tr) end
    local rate = A.clip_rate(clip)
    reaper.CF_Preview_SetValue(p, 'B_LOOP', clip.loop and 1 or 0)
    reaper.CF_Preview_SetValue(p, 'B_PPITCH', 1)
    reaper.CF_Preview_SetValue(p, 'D_PLAYRATE', rate)
    reaper.CF_Preview_SetValue(p, 'D_VOLUME', clip.gain or 1)
    if (clip.pitch or 0) ~= 0 then reaper.CF_Preview_SetValue(p, 'D_PITCH', clip.pitch) end
    reaper.CF_Preview_SetValue(p, 'D_FADEINLEN', math.max(0.002, clip.fade_in or 0))
    reaper.CF_Preview_SetValue(p, 'D_FADEOUTLEN', math.max(0.008, clip.fade_out or 0))
    local len = A.clip_len(clip)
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

  function A.column_has_audio(col)
    return col._play ~= nil or (col._previews ~= nil and next(col._previews) ~= nil)
  end

  -- Stop everything sounding in the column (except a launch that is armed and waiting).
  function A.stop_play(col)
    A.arr_close(col)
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

  function A.cancel_pending(col)
    local p = col._pending and col._pending.preview
    if p then
      stop_preview(p)
      if col._previews then col._previews[p] = nil end
    end
    col._pending = nil
  end

  function A.stop_all_now()
    if not A.state then return end
    for _, col in ipairs(A.state.columns) do
      A.cancel_pending(col)
      A.stop_play(col)
    end
    A.scene_next = nil
  end

  ------------------------------------------------------------------------------
  -- Timing
  ------------------------------------------------------------------------------
  -- Next quantization point at/after `now`.
  -- Returns: target time, start of the bar before it (for SWS bar alignment), alignable?
  function A.next_quant_time(now, qidx)
    local QUANT = A.QUANT
    local q = QUANT[qidx or A.state.quantize] or QUANT[A.state.quantize]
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
    return t, prev_bar, A.state.sample_sync and (t - now) > 0.08
  end

  -- a launch time for an exact moment `t` (which should be a bar line)
  function A.launch_time_at(t)
    local _, m = reaper.TimeMap2_timeToBeats(0, t)
    m = math.floor((m or 0) + 0.5)
    local bar = reaper.TimeMap2_beatsToTime(0, 0, m)
    local on_bar = math.abs(bar - t) < 0.002
    local prev_bar = on_bar and reaper.TimeMap2_beatsToTime(0, 0, m - 1) or t
    local now = A.now_pos()
    return { t = t, prev_bar = prev_bar, align = A.state.sample_sync and on_bar and (t - now) > 0.08, created = now }
  end

  function A.start_transport_on_grid()
    local cur = reaper.GetCursorPosition()
    if A.QUANT[A.state.quantize].kind ~= 'none' then
      local _, m = reaper.TimeMap2_timeToBeats(0, cur)
      cur = reaper.TimeMap2_beatsToTime(0, 0, math.floor(m or 0))
      reaper.SetEditCurPos(cur, false, false)
    end
    if A.stops_at_project_end() and cur >= reaper.GetProjectLength(0) - 0.05 then
      A.say('REAPER stops at the end of the project, so cells cannot play here. Options has a switch for it.', 12)
    end
    reaper.OnPlayButton()
    A.was_playing = true
    return cur
  end

  -- REAPER's "Stop playback at end of project" (on by default) ends playback in an empty project
  function A.stops_at_project_end()
    return reaper.SNM_GetIntConfigVar and (reaper.SNM_GetIntConfigVar('stopprojlen', 0) & 1) ~= 0
  end

  -- When should a launch or stop happen? Starts the transport if necessary.
  function A.launch_time(qidx)
    if not A.transport_playing() then
      local t = A.start_transport_on_grid()
      return { t = t, prev_bar = t, align = false, created = t }
    end
    local now = A.now_pos()
    local t, prev_bar, align = A.next_quant_time(now, qidx)
    return { t = t, prev_bar = prev_bar, align = align, created = now }
  end

  function A.clip_quant(clip)
    if clip and clip.quant and clip.quant > 0 and A.QUANT[clip.quant] then return clip.quant end
    return A.state.quantize
  end

  ------------------------------------------------------------------------------
  -- Launching
  ------------------------------------------------------------------------------
  function A.launch_clip(ci, s, lt)
    local col = A.state.columns[ci]
    local clip = A.slot_clip(col, s)
    if not clip then return end
    if not A.ensure_source(clip) then return end
    lt = lt or A.launch_time(A.clip_quant(clip))
    A.cancel_pending(col)
    col._pending = { action = 'launch', slot = s, t = lt.t, prev_bar = lt.prev_bar,
                     align = lt.align, created = lt.created }
    A.queued[U.key(ci, s)] = nil
  end

  function A.stop_column(ci, lt)
    local col = A.state.columns[ci]
    if not col then return end
    A.cancel_pending(col)
    if not A.column_has_audio(col) then return end
    if not A.transport_playing() then A.stop_play(col) return end
    lt = lt or A.launch_time(A.clip_quant(col._play and A.slot_clip(col, col._play.slot)))
    col._pending = { action = 'stop', t = lt.t, created = lt.created }
  end

  -- Logic's queued cells start together with whatever is triggered next.
  local function launch_queued(lt, except_col)
    for k in pairs(A.queued) do
      local ci, s = U.unkey(k)
      if ci ~= except_col and A.state.columns[ci] and A.state.columns[ci].slots[s] then
        A.launch_clip(ci, s, lt)
      end
    end
    A.queued = {}
  end

  function A.toggle_queue(ci, s)
    local col = A.state.columns[ci]
    if not (col and col.slots[s]) then return end
    local k = U.key(ci, s)
    -- one queued cell per track, as only one can play
    for q in pairs(A.queued) do
      local qc = U.unkey(q)
      if qc == ci and q ~= k then A.queued[q] = nil end
    end
    A.queued[k] = not A.queued[k] or nil
  end

  -- A press on a clip, honouring its launch mode. retrigger: always start again.
  function A.trigger_clip(ci, s, retrigger)
    local col = A.state.columns[ci]
    local clip = A.slot_clip(col, s)
    if not clip then
      if next(A.queued) then launch_queued(A.launch_time()) end
      A.stop_column(ci)
      return
    end
    local mode = A.LAUNCH_MODES[clip.mode or 1]
    local pend = col._pending
    local playing_this = col._play and col._play.slot == s
    local stopping = pend and pend.action == 'stop' and not pend.follow
    if mode == 'Toggle' and playing_this and not stopping and not retrigger then
      A.stop_column(ci)
    else
      local lt = A.launch_time(A.clip_quant(clip))
      A.launch_clip(ci, s, lt)
      if next(A.queued) then launch_queued(lt, ci) end
    end
  end

  -- several cells at once (Return on a selection): one launch time for all
  function A.trigger_cells(list, retrigger)
    if #list == 0 then return end
    if #list == 1 then A.trigger_clip(list[1][1], list[1][2], retrigger) return end
    local lt = A.launch_time()
    local done = {}
    for _, cs in ipairs(list) do
      local ci, s = cs[1], cs[2]
      if not done[ci] then
        local clip = A.slot_clip(A.state.columns[ci], s)
        if clip then A.launch_clip(ci, s, lt) done[ci] = true end
      end
    end
    if next(A.queued) then launch_queued(lt) end
  end

  -- A release (mouse up / note off): only matters for Gate clips.
  function A.release_clip(ci, s)
    local col = A.state.columns[ci]
    local clip = A.slot_clip(col, s)
    if not clip or A.LAUNCH_MODES[clip.mode or 1] ~= 'Gate' then return end
    local pend = col._pending
    if (col._play and col._play.slot == s) or (pend and pend.action == 'launch' and pend.slot == s) then
      A.stop_column(ci)
    end
  end

  local function pick_follow_slot(col, s, action)
    local n = #A.state.scenes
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

  -- time `bars` bars after t_start, snapped onto a bar line when it is one
  local function after_bars(t_start, bars)
    local qn0 = reaper.TimeMap2_timeToQN(0, t_start)
    local t = reaper.TimeMap2_QNToTime(0, qn0 + bars * A.qn_per_bar(t_start))
    local _, m = reaper.TimeMap2_timeToBeats(0, t)
    m = math.floor(m or 0)
    for _, mm in ipairs({ m, m + 1 }) do
      local ms = reaper.TimeMap2_beatsToTime(0, 0, mm)
      if math.abs(t - ms) < 0.002 then
        return ms, reaper.TimeMap2_beatsToTime(0, 0, mm - 1), true
      end
    end
    return t, t, false
  end

  -- Called when a clip actually starts at project time t_start.
  function A.schedule_follow(col, s, clip, t_start)
    local action = A.FOLLOW[clip.follow or 1]
    if not action or action == 'None' then return end
    local bars = clip.follow_bars or 1
    if bars <= 0 then return end
    local t, prev_bar, on_bar = after_bars(t_start, bars)
    if action == 'Stop' then
      col._pending = { action = 'stop', t = t, created = t_start, follow = true }
      return
    end
    local target = pick_follow_slot(col, s, action)
    if not target then return end
    col._pending = { action = 'launch', slot = target, t = t, prev_bar = prev_bar,
                     align = A.state.sample_sync and on_bar, created = t_start, follow = true }
  end

  ------------------------------------------------------------------------------
  -- Scenes
  ------------------------------------------------------------------------------
  -- tempo and time signature of a scene: its own settings, or read from its name ("Drop 140 BPM 7/8")
  function A.scene_tempo(scene)
    if scene.bpm and scene.bpm > 0 then return scene.bpm end
    local bpm = tonumber((scene.name or ''):match('(%d+%.?%d*)%s*[Bb][Pp][Mm]') or '')
    if bpm and bpm >= 20 and bpm <= 400 then return bpm end
  end

  function A.scene_sig(scene)
    if scene.sig_num and scene.sig_num > 0 and scene.sig_denom and scene.sig_denom > 0 then
      return scene.sig_num, scene.sig_denom
    end
    local n, d = (scene.name or ''):match('(%d+)%s*/%s*(%d+)')
    n, d = tonumber(n), tonumber(d)
    if n and d and n >= 1 and n <= 32 and (d == 2 or d == 4 or d == 8 or d == 16) then return n, d end
  end

  -- the name a scene shows next to its number ('' when it has none; older versions named them "1", "2" ...)
  function A.scene_label(s)
    local scene = A.state.scenes[s]
    local name = scene and scene.name or ''
    if name:match('^%s*%d*%s*$') then return '' end
    return name
  end

  -- puts a tempo / time signature change at time t (changing the one there, if any)
  local function set_tempo_sig_at(t, bpm, num, denom)
    local cur_num, cur_denom, cur_bpm = reaper.TimeMap_GetTimeSigAtTime(0, t)
    bpm = bpm or cur_bpm
    if math.abs(bpm - cur_bpm) < 0.001 and (not num or (num == cur_num and denom == cur_denom)) then return end
    reaper.Undo_BeginBlock()
    local idx = reaper.FindTempoTimeSigMarker(0, t)
    local found = false
    if idx >= 0 then
      local _, pos = reaper.GetTempoTimeSigMarker(0, idx)
      if math.abs(pos - t) < 0.002 then
        reaper.SetTempoTimeSigMarker(0, idx, t, -1, -1, bpm, num or 0, denom or 0, false)
        found = true
      end
    end
    if not found then
      if not num and reaper.CountTempoTimeSigMarkers(0) == 0 then
        reaper.SetCurrentBPM(0, bpm, false)
      else
        reaper.SetTempoTimeSigMarker(0, -1, t, -1, -1, bpm, num or 0, denom or 0, false)
      end
    end
    reaper.UpdateTimeline()
    reaper.Undo_EndBlock('ReaSession: scene tempo / time signature', -1)
  end

  local function scene_follow_target(s)
    local scenes = A.state.scenes
    local n = #scenes
    local action = A.SCENE_FOLLOW[scenes[s].follow or 1]
    if action == 'Next' then return s % n + 1
    elseif action == 'Previous' then return (s - 2) % n + 1
    elseif action == 'First' then return 1
    elseif action == 'Last' then return n
    elseif action == 'Again' then return s
    elseif action == 'Random' then
      if n == 1 then return 1 end
      local r = math.random(n - 1)
      return r >= s and r + 1 or r
    end
  end

  function A.launch_scene(s, lt)
    local scene = A.state.scenes[s]
    if not scene then return end
    lt = lt or A.launch_time()
    local bpm = A.scene_tempo(scene)
    local num, denom = A.scene_sig(scene)
    if bpm or num then set_tempo_sig_at(lt.t, bpm, num, denom) end
    for ci, col in ipairs(A.state.columns) do
      if A.slot_clip(col, s) then A.launch_clip(ci, s, lt) else A.stop_column(ci, lt) end
    end
    A.queued = {}
    A.scene_next = nil
    local target = scene_follow_target(s)
    if target then
      local t = after_bars(lt.t, math.max(0.25, scene.follow_bars or 4))
      A.scene_next = { s = target, t = t }
    end
    A.scene_playing = s
  end

  function A.stop_all_clips()
    A.scene_next = nil
    A.queued = {}
    if not A.transport_playing() then A.stop_all_now() return end
    local lt = A.launch_time()
    for ci in ipairs(A.state.columns) do A.stop_column(ci, lt) end
  end

  ------------------------------------------------------------------------------
  -- The engine, run once per frame
  ------------------------------------------------------------------------------
  function A.tick_engine()
    A.check_project_switch()
    local state = A.state
    local playing = A.transport_playing()
    if A.was_playing and not playing then
      if state.stop_with_transport then A.stop_all_now()
      else for _, col in ipairs(state.columns) do A.cancel_pending(col) end end
      A.scene_next = nil
    end
    A.was_playing = playing

    local now = A.now_pos()
    if playing then A.last_play_pos = now end
    local bpm = reaper.Master_GetTempo()
    local bpm_changed = A.last_bpm and bpm ~= A.last_bpm
    A.last_bpm = bpm


    for _, col in ipairs(state.columns) do
      -- playing clip still alive?
      if col._play then
        local pos = preview_alive_pos(col._play.preview)
        local clip = A.slot_clip(col, col._play.slot)
        if pos then
          col._play.pos = pos
          if bpm_changed and clip and clip.warp then
            reaper.CF_Preview_SetValue(col._play.preview, 'D_PLAYRATE', A.clip_rate(clip))
          end
        elseif not (clip and clip.loop) then
          -- a one-shot that reached its end
          A.arr_close(col)
          if col._previews then col._previews[col._play.preview] = nil end
          col._play = nil
        else
          -- position unavailable: estimate it from the project clock, keep the clip "playing"
          local len = A.clip_len(clip)
          if len > 0 and col._play.t0 then col._play.pos = math.max(0, now - col._play.t0) * A.clip_rate(clip) % len end
        end
      end

      local pend = col._pending
      if pend and playing then
        -- transport jumped backwards (loop / seek): reschedule
        if now < pend.created - 0.05 then
          if pend.preview then stop_preview(pend.preview) pend.preview = nil end
          local t, prev_bar, align = A.next_quant_time(now, A.clip_quant(A.slot_clip(col, pend.slot)))
          pend.t, pend.prev_bar, pend.align, pend.created = t, prev_bar, align, now
        end
        if pend.action == 'launch' then
          local clip = A.slot_clip(col, pend.slot)
          if not clip then
            A.cancel_pending(col)
          else
            -- arm a sample-accurate, bar-aligned preview during the bar before the target
            if pend.align and not pend.preview and now >= pend.prev_bar + 0.01 and now < pend.t - 0.06 then
              pend.preview = A.start_preview(col, clip, 0, true)
              pend.align = pend.preview ~= nil
            end
            if now >= pend.t then
              local p = pend.preview -- armed bar-aligned preview (kept even if its position can't be read)
              A.arr_close(col, pend.t)
              A.stop_play(col)
              if not p then p = A.start_preview(col, clip, now - pend.t, false) end
              col._pending = nil
              if p then
                col._play = { slot = pend.slot, preview = p, pos = 0, t0 = pend.t }
                A.arr_open(col, clip, pend.t)
                A.schedule_follow(col, pend.slot, clip, pend.t)
              end
            end
          end
        elseif now >= pend.t then
          A.arr_close(col, pend.t)
          A.stop_play(col)
          col._pending = nil
        end
      end
    end

    -- a scene follow action: launch in the bar before, so bar-aligned starts can be armed.
    -- After the columns: with a follow of 1 bar that bar is the one the scene itself starts on,
    -- and its launches must happen before the next scene replaces them.
    local sn = A.scene_next
    if sn and playing then
      local lt = A.launch_time_at(sn.t)
      if now >= lt.prev_bar + 0.01 or now >= sn.t - 0.06 then
        A.scene_next = nil
        A.launch_scene(sn.s, lt)
      end
    end
    A.gc_sources()
  end

  function A.update_live_preview(col, s, clip)
    if col and col._play and col._play.slot == s then
      local p = col._play.preview
      reaper.CF_Preview_SetValue(p, 'D_VOLUME', clip.gain or 1)
      reaper.CF_Preview_SetValue(p, 'B_LOOP', clip.loop and 1 or 0)
      reaper.CF_Preview_SetValue(p, 'D_PLAYRATE', A.clip_rate(clip))
      reaper.CF_Preview_SetValue(p, 'D_PITCH', clip.pitch or 0)
    end
  end

  -- Rebuild a clip's source after its section (start/length/reverse) or file changed.
  -- A playing clip is restarted in phase on the new source.
  function A.rebuild_clip_source(col, s, clip)
    local old = clip._src
    clip._src, clip._len, clip._len_qn, clip._missing, clip._notes = nil, nil, nil, nil, nil
    A.ensure_source(clip)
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
        A.stop_play(col)
        col._arrseg = seg
        local offset = (A.transport_playing() and t0) and (A.now_pos() - t0) or 0
        local p = A.start_preview(col, clip, offset, false)
        if p then col._play = { slot = s, preview = p, pos = 0, t0 = t0 or A.now_pos() } end
      end
    end
    if old then A.src_trash[#A.src_trash + 1] = { src = old, t = reaper.time_precise() } end
  end

  ------------------------------------------------------------------------------
  -- Editing the grid
  ------------------------------------------------------------------------------
  function A.set_clip(ci, s, clip)
    local col = A.state.columns[ci]
    if not col then return end
    local old = col.slots[s]
    if old and old ~= clip then
      if col._play and col._play.slot == s then A.stop_play(col) end
      if col._pending and col._pending.slot == s then A.cancel_pending(col) end
      A.trash_source(old)
    end
    col.slots[s] = clip
    if not clip then A.queued[U.key(ci, s)] = nil end
    A.mark_dirty()
  end

  function A.ensure_scenes(n)
    local scenes = A.state.scenes
    while #scenes < n do scenes[#scenes + 1] = { name = '' } end
  end

  -- moves (or copies) a set of cells by (dc, ds); cells that would leave the grid stay
  function A.move_cells(list, dc, ds, copy)
    if dc == 0 and ds == 0 then return end
    local st = A.state
    local picked = {}
    for _, cs in ipairs(list) do
      local ci, s = cs[1], cs[2]
      local col = st.columns[ci]
      local clip = col and col.slots[s]
      local tc, ts = ci + dc, s + ds
      if clip and st.columns[tc] and ts >= 1 then picked[#picked + 1] = { ci, s, tc, ts, clip } end
    end
    if #picked == 0 then return end
    -- take them out first, so cells can move onto each other's places
    for _, p in ipairs(picked) do
      local col = st.columns[p[1]]
      if not copy then
        if col._play and col._play.slot == p[2] then A.stop_play(col) end
        if col._pending and col._pending.slot == p[2] then A.cancel_pending(col) end
        col.slots[p[2]] = nil
      end
    end
    local sel = { kind = 'cell', set = {} }
    for _, p in ipairs(picked) do
      A.ensure_scenes(p[4])
      local clip = copy and U.copy_clip(p[5]) or p[5]
      local dest = st.columns[p[3]].slots[p[4]]
      if dest and dest ~= clip then A.set_clip(p[3], p[4], nil) end
      st.columns[p[3]].slots[p[4]] = clip
      sel.set[U.key(p[3], p[4])] = true
      sel.c, sel.s = p[3], p[4]
    end
    sel.ac, sel.as = sel.c, sel.s
    A.sel = sel
    A.mark_dirty()
  end

  function A.delete_cells(list)
    for _, cs in ipairs(list) do A.set_clip(cs[1], cs[2], nil) end
  end

  local function shift_runtime(col, s_from, delta)
    for _, key in ipairs({ '_play', '_pending' }) do
      local r = col[key]
      if r and r.slot and r.slot >= s_from then r.slot = r.slot + delta end
    end
  end

  function A.insert_scene(at)
    local st = A.state
    local n = #st.scenes
    at = clamp(at, 1, n + 1)
    table.insert(st.scenes, at, { name = '' })
    for _, col in ipairs(st.columns) do
      for s = n, at, -1 do col.slots[s + 1] = col.slots[s] end
      col.slots[at] = nil
      shift_runtime(col, at, 1)
    end
    A.queued = {}
    A.mark_dirty()
  end

  function A.duplicate_scene(s)
    local st = A.state
    A.insert_scene(s + 1)
    local src = st.scenes[s]
    local dup = U.copy_clip(src)
    dup.name = A.scene_label(s) ~= '' and (A.scene_label(s) .. ' copy') or ''
    st.scenes[s + 1] = dup
    for _, col in ipairs(st.columns) do
      if col.slots[s] then col.slots[s + 1] = U.copy_clip(col.slots[s]) end
    end
  end

  function A.delete_scene(at)
    local st = A.state
    local n = #st.scenes
    if n <= 1 then return end
    for _, col in ipairs(st.columns) do
      if col._play and col._play.slot == at then A.stop_play(col) end
      if col._pending and col._pending.slot == at then A.cancel_pending(col) end
      A.trash_source(col.slots[at])
      for s = at, n - 1 do col.slots[s] = col.slots[s + 1] end
      col.slots[n] = nil
      shift_runtime(col, at + 1, -1)
    end
    table.remove(st.scenes, at)
    A.queued = {}
    A.mark_dirty()
    A.sel_clamp()
  end

  function A.move_scene(s, delta)
    local st = A.state
    local to = s + delta
    if to < 1 or to > #st.scenes then return end
    st.scenes[s], st.scenes[to] = st.scenes[to], st.scenes[s]
    for _, col in ipairs(st.columns) do
      col.slots[s], col.slots[to] = col.slots[to], col.slots[s]
      for _, key in ipairs({ '_play', '_pending' }) do
        local r = col[key]
        if r and r.slot == s then r.slot = to elseif r and r.slot == to then r.slot = s end
      end
    end
    A.queued = {}
    A.mark_dirty()
  end

  -- Logic's "Copy Playing Cells Here": what plays now becomes scene s
  function A.copy_playing_to_scene(s)
    local st = A.state
    local any = false
    for _, col in ipairs(st.columns) do
      if col._play and col._play.slot ~= s and col.slots[col._play.slot] then any = true end
    end
    if not any then return end
    A.ensure_scenes(s)
    for ci, col in ipairs(st.columns) do
      if col._play and col._play.slot ~= s then
        local clip = col.slots[col._play.slot]
        if clip then A.set_clip(ci, s, U.copy_clip(clip)) end
      end
    end
  end

  function A.playing_cells()
    local list = {}
    for ci, col in ipairs(A.state.columns) do
      if col._play then list[#list + 1] = { ci, col._play.slot } end
    end
    return list
  end
end
