-- Constants, the project state (saved in the .rpp), undo/redo, user preferences, selection, clipboard.
return function(A)
  local U = A.util
  local EXT = 'ReaSession'
  A.EXT = EXT

  A.QUANT = {
    { label = 'None',   kind = 'none' },
    { label = '1/16',   kind = 'qn',  qn = 0.25 },
    { label = '1/8',    kind = 'qn',  qn = 0.5 },
    { label = '1/4',    kind = 'qn',  qn = 1 },
    { label = '1 Bar',  kind = 'bar', bars = 1 },
    { label = '2 Bars', kind = 'bar', bars = 2 },
    { label = '4 Bars', kind = 'bar', bars = 4 },
    { label = '8 Bars', kind = 'bar', bars = 8 },
  }
  A.LAUNCH_MODES = { 'Trigger', 'Toggle', 'Gate' }
  A.FOLLOW = { 'None', 'Stop', 'Again', 'Next', 'Previous', 'First', 'Last', 'Random', 'Other' }
  A.SCENE_FOLLOW = { 'None', 'Next', 'Previous', 'First', 'Last', 'Random', 'Again' }
  A.REC_LENGTHS = {
    { label = 'Open',    bars = 0 },
    { label = '1 Bar',   bars = 1 },
    { label = '2 Bars',  bars = 2 },
    { label = '4 Bars',  bars = 4 },
    { label = '8 Bars',  bars = 8 },
    { label = '16 Bars', bars = 16 },
  }
  A.LAYOUTS = { loops = 'Live Loops (tracks in rows)', session = 'Session (tracks in columns)' }
  A.ZOOMS = { 0.75, 1, 1.25, 1.5, 2 }

  A.state = nil          -- saved per project
  A.dirty = false
  A.sel = { kind = 'cell', c = 1, s = 1, set = { ['1:1'] = true } }
  A.queued = {}          -- Logic's queued cells: [key] = true, they start with the next trigger
  A.src_trash = {}       -- PCM sources waiting to be destroyed

  local undo_stack, redo_stack = {}, {}
  local last_saved_str
  local last_change_t = 0
  local UNDO_MAX = 100

  ------------------------------------------------------------------------------
  -- Project state
  ------------------------------------------------------------------------------
  local function default_state()
    local st = { version = 2, quantize = 5, stop_with_transport = true, sample_sync = true,
                 columns = {}, scenes = {} }
    for i = 1, 8 do st.scenes[i] = { name = '' } end
    return st
  end

  function A.normalize_state(st)
    st.columns = st.columns or {}
    st.scenes = st.scenes or {}
    if #st.scenes == 0 then st.scenes[1] = { name = '' } end
    for _, col in ipairs(st.columns) do col.slots = col.slots or {} end
    if not A.QUANT[st.quantize or 0] then st.quantize = 5 end
    if st.sample_sync == nil then st.sample_sync = true end
    if st.stop_with_transport == nil then st.stop_with_transport = true end
    if not A.REC_LENGTHS[st.rec_len or 0] then st.rec_len = 1 end
    if st.rec_launch == nil then st.rec_launch = true end
    st.ctl = st.ctl or {}
    local ctl = st.ctl
    if ctl.enabled == nil then ctl.enabled = false end
    ctl.layout = ctl.layout or 1
    ctl.in_dev = ctl.in_dev or -1
    ctl.out_dev = ctl.out_dev or -1
    ctl.base = ctl.base or 0
    ctl.model = ctl.model or 1
    return st
  end

  function A.mark_dirty() A.dirty = true end

  local function write_ext(s)
    reaper.SetProjExtState(0, EXT, 'state', s)
    last_saved_str = s
    A.dirty = false
  end

  function A.save_state()
    local s = U.serialize(A.state)
    if s == last_saved_str then A.dirty = false return end
    local now = reaper.time_precise()
    -- rapid edits (dragging a slider) become one undo step
    if last_saved_str and now - last_change_t > 0.5 then
      undo_stack[#undo_stack + 1] = last_saved_str
      if #undo_stack > UNDO_MAX then table.remove(undo_stack, 1) end
    end
    redo_stack = {}
    last_change_t = now
    write_ext(s)
  end

  function A.load_state()
    local rv, s = reaper.GetProjExtState(0, EXT, 'state')
    A.state = A.normalize_state((rv == 1 and U.deserialize(s)) or default_state())
    last_saved_str = U.serialize(A.state)
    undo_stack, redo_stack = {}, {}
    A.queued = {}
    A.sel = { kind = 'cell', c = 1, s = 1, set = { ['1:1'] = true } }
    if A.on_state_loaded then A.on_state_loaded() end
  end

  function A.can_undo() return #undo_stack > 0 or (A.dirty and last_saved_str ~= nil) end
  function A.can_redo() return #redo_stack > 0 end

  -- Swap in a snapshot while keeping playing clips running where they still exist.
  local function restore_snapshot(str)
    local new = U.deserialize(str)
    if not new then return false end
    A.normalize_state(new)
    local state = A.state
    for ci, ncol in ipairs(new.columns) do
      local ocol = state.columns[ci]
      if ocol and ocol.guid == ncol.guid then
        ncol._track = ocol._track
        ncol._previews, ocol._previews = ocol._previews, nil
        for s, nclip in pairs(ncol.slots) do
          local oclip = ocol.slots[s]
          if oclip and oclip.file == nclip.file and (oclip.start or 0) == (nclip.start or 0)
              and (oclip.length or 0) == (nclip.length or 0) and (oclip.reverse or false) == (nclip.reverse or false) then
            for _, k in ipairs({ '_src', '_len', '_len_qn', '_file_len', '_missing', '_peaks', '_peak_src', '_peak_state', '_notes' }) do
              nclip[k] = oclip[k]
            end
            oclip._src, oclip._peak_src = nil, nil -- ownership moves to the restored clip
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
          ncol._pending, ocol._pending = pend, nil
        end
        if not ncol._play then A.stop_play(ncol) end
      end
    end
    -- Stop whatever could not be carried over. Sources of old clips are left alive on purpose:
    -- a stopping preview may still reference them (small leak, never a dangling pointer).
    for _, ocol in ipairs(state.columns) do
      A.cancel_pending(ocol)
      A.stop_play(ocol)
    end
    A.state = new
    A.sel_clamp()
    return true
  end

  function A.undo()
    if A.dirty then A.save_state() end
    local prev = undo_stack[#undo_stack]
    if not prev then return end
    table.remove(undo_stack)
    redo_stack[#redo_stack + 1] = last_saved_str
    if restore_snapshot(prev) then write_ext(prev) end
    last_change_t = 0
  end

  function A.redo()
    local nxt = table.remove(redo_stack)
    if not nxt then return end
    undo_stack[#undo_stack + 1] = last_saved_str
    if restore_snapshot(nxt) then write_ext(nxt) end
    last_change_t = 0
  end

  function A.check_project_switch()
    local proj, fn = reaper.EnumProjects(-1)
    if proj ~= A.cur_proj or fn ~= A.cur_proj_fn then
      if A.state then A.stop_all_now() end
      A.rec = nil
      A.cur_proj, A.cur_proj_fn = proj, fn
      A.load_state()
    end
  end

  function A.slot_clip(col, s) return col and col.slots[s] end

  ------------------------------------------------------------------------------
  -- User preferences (the same in every project)
  ------------------------------------------------------------------------------
  local PREF_DEFAULTS = { layout = 'loops', zoom = 2, wide = false, inspector = true, footer = 'none',
                          copy_media = false, track_colour = true }

  function A.load_prefs()
    local p = U.deserialize(reaper.GetExtState(EXT, 'prefs')) or {}
    for k, v in pairs(PREF_DEFAULTS) do if p[k] == nil then p[k] = v end end
    if not A.LAYOUTS[p.layout] then p.layout = 'loops' end
    if not A.ZOOMS[p.zoom] then p.zoom = 2 end
    A.prefs = p
  end

  function A.save_prefs() reaper.SetExtState(EXT, 'prefs', U.serialize(A.prefs), true) end

  ------------------------------------------------------------------------------
  -- Selection: cells (one focused cell, any number selected), a scene or a track
  ------------------------------------------------------------------------------
  function A.sel_cell(ci, s, mode)
    local sel = A.sel
    if mode == 'toggle' and sel.kind == 'cell' then
      local k = U.key(ci, s)
      sel.set[k] = not sel.set[k] or nil
      sel.c, sel.s = ci, s
      return
    end
    if mode == 'extend' and sel.kind == 'cell' then
      local ac, as = sel.ac or sel.c, sel.as or sel.s
      sel.set = {}
      for c = math.min(ac, ci), math.max(ac, ci) do
        for r = math.min(as, s), math.max(as, s) do sel.set[U.key(c, r)] = true end
      end
      sel.c, sel.s, sel.ac, sel.as = ci, s, ac, as
      return
    end
    A.sel = { kind = 'cell', c = ci, s = s, ac = ci, as = s, set = { [U.key(ci, s)] = true } }
  end

  function A.sel_scene(s) A.sel = { kind = 'scene', s = s, c = A.sel.c or 1, set = {} } end
  function A.sel_track(ci) A.sel = { kind = 'track', c = ci, s = A.sel.s or 1, set = {} } end

  function A.is_sel(ci, s) return A.sel.kind == 'cell' and A.sel.set[U.key(ci, s)] == true end

  -- selected cells as a sorted list of {ci, s}
  function A.sel_cells()
    local list = {}
    if A.sel.kind ~= 'cell' then return list end
    for k in pairs(A.sel.set) do
      local ci, s = U.unkey(k)
      if ci then list[#list + 1] = { ci, s } end
    end
    table.sort(list, function(a, b) if a[1] ~= b[1] then return a[1] < b[1] end return a[2] < b[2] end)
    return list
  end

  function A.sel_clamp()
    local st = A.state
    local nc, ns = math.max(1, #st.columns), math.max(1, #st.scenes)
    local sel = A.sel
    sel.c = U.clamp(sel.c or 1, 1, nc)
    sel.s = U.clamp(sel.s or 1, 1, ns)
    if sel.set then
      for k in pairs(sel.set) do
        local ci, s = U.unkey(k)
        if not ci or ci > #st.columns or s > #st.scenes then sel.set[k] = nil end
      end
    end
    for k in pairs(A.queued) do
      local ci, s = U.unkey(k)
      if not ci or not st.columns[ci] or not st.columns[ci].slots[s] then A.queued[k] = nil end
    end
  end

  -- the focused cell's column and clip
  function A.focus_clip()
    local sel = A.sel
    if sel.kind ~= 'cell' then return nil end
    local col = A.state.columns[sel.c]
    return col and col.slots[sel.s], col, sel.c, sel.s
  end

  ------------------------------------------------------------------------------
  -- Clipboard: kept in REAPER's ExtState, so clips can be pasted into another project
  ------------------------------------------------------------------------------
  function A.copy_cells(list)
    local items = {}
    local c0, s0
    for _, cs in ipairs(list) do
      local clip = A.state.columns[cs[1]] and A.state.columns[cs[1]].slots[cs[2]]
      if clip then
        c0 = c0 and math.min(c0, cs[1]) or cs[1]
        s0 = s0 and math.min(s0, cs[2]) or cs[2]
      end
    end
    if not c0 then return false end
    for _, cs in ipairs(list) do
      local clip = A.state.columns[cs[1]].slots[cs[2]]
      if clip then items[#items + 1] = { dc = cs[1] - c0, ds = cs[2] - s0, clip = U.copy_clip(clip) } end
    end
    reaper.SetExtState(EXT, 'clipboard', U.serialize({ items = items }), false)
    return true
  end

  function A.clipboard()
    local cb = U.deserialize(reaper.GetExtState(EXT, 'clipboard'))
    if cb and type(cb.items) == 'table' and #cb.items > 0 then return cb end
  end

  function A.paste_cells(ci, s)
    local cb = A.clipboard()
    if not cb then return end
    local st = A.state
    A.sel = { kind = 'cell', c = ci, s = s, ac = ci, as = s, set = {} }
    for _, it in ipairs(cb.items) do
      local tc, ts = ci + it.dc, s + it.ds
      if st.columns[tc] then
        A.ensure_scenes(ts)
        A.set_clip(tc, ts, A.normalize_clip(U.copy_clip(it.clip)))
        A.sel.set[U.key(tc, ts)] = true
      end
    end
  end
end
