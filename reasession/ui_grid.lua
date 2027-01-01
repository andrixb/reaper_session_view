-- The grid, in two layouts:
--   loops    Logic's Live Loops: tracks are rows with their headers on the left, scenes are columns
--            with their numbers on top and their trigger buttons at the bottom, track stop buttons
--            on the right
--   session  tracks are columns with their names on top, scenes are rows with their buttons on the
--            right, a mixer below
-- The engine does not care: a "column" in the data is always a track.
return function(A)
  local ImGui = A.ImGui
  local U = A.util

  local G = {}
  A.G = G
  A.grid_scroll_x, A.grid_scroll_y = 0, 0
  A.gate_mouse = nil
  A.scroll_to_sel = false
  local TRI_W = 20 -- launch button of a cell in the session layout

  function A.geometry()
    local z = A.ZOOMS[A.prefs.zoom] or 1
    local wide = A.prefs.wide
    G.loops = A.prefs.layout == 'loops'
    if G.loops then
      G.cw = math.floor(64 * z * (wide and 1.75 or 1) + 0.5)
      G.ch = math.floor(64 * z + 0.5)
      G.gap = 3
      G.hdr_w, G.scn_h, G.trig_h, G.stop_w = 200, 20, 28, 26
    else
      G.cw = math.floor(124 * z * (wide and 1.5 or 1) + 0.5)
      G.ch = math.max(22, math.floor(24 * z + 0.5))
      G.gap = 2
      G.hdr_h, G.scene_w = 26, 160
    end
    G.tile = G.ch >= 40
    return G
  end

  -- top-left of a cell inside the grid's scrolled content
  local function cell_xy(ci, s)
    if G.loops then return (s - 1) * (G.cw + G.gap), (ci - 1) * (G.ch + G.gap) end
    return (ci - 1) * (G.cw + G.gap), (s - 1) * (G.ch + G.gap)
  end
  A.cell_xy = cell_xy

  local function grid_size()
    local nt, ns = #A.state.columns, #A.state.scenes
    if G.loops then return ns * (G.cw + G.gap), nt * (G.ch + G.gap) end
    return nt * (G.cw + G.gap), ns * (G.ch + G.gap)
  end

  local function mods()
    local m = ImGui.GetKeyMods(A.ctx)
    return (m & ImGui.Mod_Shift) ~= 0, (m & ImGui.Mod_Ctrl) ~= 0, (m & ImGui.Mod_Alt) ~= 0
  end

  local function scene_active(s)
    local any = false
    for _, col in ipairs(A.state.columns) do
      if col._play then
        if col._play.slot ~= s then return false end
        any = true
      end
    end
    return any
  end

  local function scene_pending(s)
    for _, col in ipairs(A.state.columns) do
      local p = col._pending
      if p and p.action == 'launch' and p.slot == s and not p.follow then return true end
    end
    return A.scene_next and A.scene_next.s == s
  end

  ------------------------------------------------------------------------------
  -- Cells
  ------------------------------------------------------------------------------
  local function cell_state(ci, s, col)
    local clip = col.slots[s]
    local pend = col._pending
    local playing = col._play ~= nil and col._play.slot == s
    return {
      clip = clip,
      playing = playing,
      queued_launch = pend and pend.action == 'launch' and pend.slot == s and not pend.follow,
      queued_stop = pend and pend.action == 'stop' and playing and not pend.follow,
      follow_next = pend and pend.follow and pend.action == 'launch' and pend.slot == s and not playing,
      rec = A.rec and A.rec.col == col and A.rec.s == s and not clip,
      armed = not clip and A.track_armed(A.column_track(col)),
      queued = A.queued[U.key(ci, s)],
      editing = A.midi_edit and A.midi_edit.col == col and A.midi_edit.s == s,
    }
  end

  local function progress(col, clip)
    local len = A.clip_len(clip)
    if len <= 0 then return 0 end
    return ((col._play.pos or 0) % len) / len
  end

  local function draw_rec_cell(dl, x1, y1, x2, y2, round)
    local C = A.C
    local rec = A.rec
    local now = A.now_pos()
    local started = rec.phase == 'recording' and now >= rec.t
    ImGui.DrawList_AddRectFilled(dl, x1, y1, x2, y2, C.rec_bg, round)
    local frac = (started and rec.t_end and rec.t_end > rec.t) and U.clamp((now - rec.t) / (rec.t_end - rec.t), 0, 1)
    return started, frac
  end

  -- a square-ish cell, as in Live Loops
  local function draw_tile(dl, x1, y1, x2, y2, cs, col, hovered, on_button, btn)
    local C = A.C
    local clip = cs.clip
    local cx, cy, r = btn.cx, btn.cy, btn.r
    if clip then
      local base = clip._missing and 0x603838FF or (clip.color or A.PALETTE[1])
      local bg = cs.playing and base or U.shade(base, hovered and 0.62 or 0.5)
      local ink = U.ink(bg)
      ImGui.DrawList_AddRectFilled(dl, x1, y1, x2, y2, bg, 4)
      local pic = cs.playing and U.alpha(ink, 0.45) or U.alpha(U.shade(base, 1.5), 0.85)
      A.draw_clip_picture(dl, clip, x1 + 3, y1 + 16, x2 - 3, y2 - 4, pic)
      A.text_clipped(dl, x1 + 4, y1, x2 - 4, y2, x1 + 5, y1 + 2, ink,
        clip._missing and ('? ' .. clip.name) or clip.name, A.fonts.small)
      if cs.playing then
        local frac = progress(col, clip)
        local px = x1 + 3 + (x2 - x1 - 6) * frac
        ImGui.DrawList_AddLine(dl, px, y1 + 16, px, y2 - 4, U.alpha(ink, 0.7), 1)
      end
      -- the trigger button: on hover, and while playing or waiting
      if hovered or cs.playing or cs.queued_launch or cs.queued_stop then
        ImGui.DrawList_AddCircleFilled(dl, cx, cy, r, (hovered and on_button) and 0x000000A0 or 0x00000070, 32)
        if cs.playing then
          ImGui.DrawList_AddCircle(dl, cx, cy, r, 0xFFFFFF38, 32, 2)
          A.draw_progress(dl, cx, cy, r, progress(col, clip), 0xFFFFFFFF, 2)
        end
        local toggle_stop = cs.playing and hovered and on_button and A.LAUNCH_MODES[clip.mode or 1] == 'Toggle'
        if cs.queued_stop then
          if U.blink(6) then A.draw_stop(dl, cx, cy, r * 0.75, C.text) else A.draw_play(dl, cx, cy, r, C.play) end
        elseif toggle_stop then
          A.draw_stop(dl, cx, cy, r * 0.75, C.text)
        elseif cs.queued_launch then
          A.draw_play(dl, cx, cy, r, U.blink(6) and C.play or C.text)
        else
          A.draw_play(dl, cx, cy, r, cs.playing and C.play or C.text)
        end
      end
      -- small signs at the bottom: loop, follow action, launch mode
      local sy = y2 - 7
      local sc = U.alpha(ink, 0.75)
      if clip.loop then ImGui.DrawList_AddCircle(dl, x1 + 7, sy, 3, sc, 12, 1.2) end
      if (clip.follow or 1) > 1 then
        ImGui.DrawList_AddTriangleFilled(dl, x2 - 11, sy - 3, x2 - 11, sy + 3, x2 - 5, sy, sc)
      end
      if (clip.mode or 1) > 1 then
        ImGui.DrawList_AddTextEx(dl, A.fonts.small, 11, x1 + 13, sy - 6, sc, (clip.mode == 2) and 'T' or 'G')
      end
    elseif cs.rec then
      local started, frac = draw_rec_cell(dl, x1, y1, x2, y2, 4)
      if started or U.blink(6) then A.draw_rec(dl, cx, cy, r * 1.1, C.rec) end
      if frac then A.draw_progress(dl, cx, cy, r + 3, frac, C.rec, 2) end
      local label = A.rec.phase ~= 'recording' and 'Saving' or (started and 'Rec' or 'Waiting')
      A.text_clipped(dl, x1 + 4, y1, x2 - 4, y2, x1 + 5, y1 + 2, 0xFFFFFFFF, label, A.fonts.small)
    else
      ImGui.DrawList_AddRectFilled(dl, x1, y1, x2, y2, hovered and C.slot_hov or C.slot, 4)
      if cs.armed then
        A.draw_rec(dl, cx, cy, r, (hovered and on_button) and C.rec or U.shade(C.rec, 0.6))
      elseif hovered and A.column_has_audio(col) then
        A.draw_stop(dl, cx, cy, r * 0.7, on_button and C.text or C.text_faint)
      end
    end
    if cs.queued then
      ImGui.DrawList_AddRect(dl, x1 + 1, y1 + 1, x2 - 1, y2 - 1, C.queued, 4, ImGui.DrawFlags_None, 2)
    elseif cs.follow_next then
      ImGui.DrawList_AddRect(dl, x1 + 1, y1 + 1, x2 - 1, y2 - 1, C.play, 4, ImGui.DrawFlags_None, 1)
    end
    if cs.editing then
      ImGui.DrawList_AddRect(dl, x1 + 2, y1 + 2, x2 - 2, y2 - 2, C.accent, 4, ImGui.DrawFlags_None, 2)
    end
  end

  -- a wide, low cell with its button on the left, as in the session layout
  local function draw_bar(dl, x1, y1, x2, y2, cs, col, hovered, on_button)
    local C = A.C
    local clip = cs.clip
    local mid = (y1 + y2) / 2
    local tri = math.min(11, (y2 - y1) - 10)
    if clip then
      local base = clip._missing and 0x603838FF or (clip.color or A.PALETTE[1])
      local bg = cs.playing and base or U.shade(base, hovered and 0.9 or 0.78)
      local ink = U.ink(bg)
      ImGui.DrawList_AddRectFilled(dl, x1, y1, x2, y2, bg, 3)
      A.draw_clip_picture(dl, clip, x1 + TRI_W + 2, y1 + 2, x2 - 2, y2 - 2, U.alpha(ink, 0.18))
      ImGui.DrawList_AddRectFilled(dl, x1, y1, x1 + TRI_W, y2, U.shade(bg, 0.75), 3)
      local tri_col = ink
      if cs.playing and not cs.queued_stop then tri_col = C.play
      elseif cs.queued_launch then tri_col = U.blink(6) and C.queued or ink end
      if cs.queued_stop then
        if U.blink(6) then A.draw_stop(dl, x1 + TRI_W / 2, mid, tri * 0.8, ink) else A.draw_play(dl, x1 + TRI_W / 2, mid, tri, C.play) end
      else
        A.draw_play(dl, x1 + TRI_W / 2, mid, tri, tri_col)
      end
      A.text_clipped(dl, x1 + TRI_W + 4, y1, x2 - 3, y2, x1 + TRI_W + 5, mid - 7, ink,
        clip._missing and ('? ' .. clip.name) or clip.name)
      if clip.loop then ImGui.DrawList_AddCircleFilled(dl, x2 - 5, y1 + 5, 2, U.alpha(ink, 0.8)) end
      if (clip.follow or 1) > 1 then
        ImGui.DrawList_AddTriangleFilled(dl, x2 - 9, y2 - 9, x2 - 9, y2 - 3, x2 - 4, y2 - 6, U.alpha(ink, 0.8))
      end
      if cs.playing then
        local frac = progress(col, clip)
        ImGui.DrawList_AddRectFilled(dl, x1 + TRI_W, y2 - 3, x1 + TRI_W + (x2 - x1 - TRI_W) * frac, y2, 0xFFFFFFCC)
      end
    elseif cs.rec then
      local started, frac = draw_rec_cell(dl, x1, y1, x2, y2, 3)
      if started or U.blink(6) then A.draw_rec(dl, x1 + TRI_W / 2, mid, 10, C.rec) end
      local label = A.rec.phase ~= 'recording' and 'Saving...' or (started and 'Recording' or 'Rec queued')
      if started and not A.rec.t_end then label = 'Recording (click to end)' end
      A.text_clipped(dl, x1 + TRI_W + 4, y1, x2 - 3, y2, x1 + TRI_W + 5, mid - 7, 0xFFFFFFFF, label)
      if frac then
        ImGui.DrawList_AddRectFilled(dl, x1 + TRI_W, y2 - 3, x1 + TRI_W + (x2 - x1 - TRI_W) * frac, y2, C.rec)
      end
    else
      ImGui.DrawList_AddRectFilled(dl, x1, y1, x2, y2, hovered and C.slot_hov or C.slot, 3)
      if cs.armed then
        A.draw_rec(dl, x1 + TRI_W / 2, mid, 10, (hovered and on_button) and C.rec or U.shade(C.rec, 0.6))
      elseif next(col.slots) ~= nil then
        A.draw_stop(dl, x1 + TRI_W / 2, mid, 8, (hovered and on_button) and C.text or C.text_faint)
      end
    end
    if cs.queued then
      ImGui.DrawList_AddRect(dl, x1 + 1, y1 + 1, x2 - 1, y2 - 1, C.queued, 3, ImGui.DrawFlags_None, 2)
    elseif cs.follow_next then
      ImGui.DrawList_AddRect(dl, x1 + 1, y1 + 1, x2 - 1, y2 - 1, C.play, 3, ImGui.DrawFlags_None, 1)
    end
    if cs.editing then
      ImGui.DrawList_AddRect(dl, x1 + 1, y1 + 1, x2 - 1, y2 - 1, C.accent, 3, ImGui.DrawFlags_None, 2)
    end
  end

  local function cell_tooltip(clip)
    local lines = { clip.name }
    if clip._missing then lines[#lines + 1] = 'File missing: ' .. (clip.file or '') end
    local bars = A.clip_bars(clip)
    lines[#lines + 1] = string.format('%s, %.2f bars%s', clip.midi and 'MIDI' or 'Audio', bars,
      clip.loop and ', loops' or '')
    lines[#lines + 1] = 'Click the button to play. Double-click to edit. Right-click for more.'
    return table.concat(lines, '\n')
  end

  local function draw_cell(dl, ci, s, col)
    local ctx = A.ctx
    local x, y = cell_xy(ci, s)
    ImGui.SetCursorPos(ctx, x, y)
    ImGui.InvisibleButton(ctx, '##c' .. ci .. '_' .. s, G.cw, G.ch)
    local x1, y1 = ImGui.GetItemRectMin(ctx)
    local x2, y2 = ImGui.GetItemRectMax(ctx)
    local hovered = ImGui.IsItemHovered(ctx)
    local mx, my = ImGui.GetMousePos(ctx)
    local cs = cell_state(ci, s, col)
    local clip = cs.clip

    local btn = {}
    local on_button
    if G.tile then
      btn.r = math.max(8, math.min(x2 - x1, y2 - y1) * 0.2)
      btn.cx, btn.cy = (x1 + x2) / 2, (y1 + y2) / 2 + 5
      on_button = (mx - btn.cx) ^ 2 + (my - btn.cy) ^ 2 <= (btn.r * 1.3) ^ 2
      draw_tile(dl, x1, y1, x2, y2, cs, col, hovered, on_button, btn)
    else
      on_button = (mx - x1) < TRI_W
      draw_bar(dl, x1, y1, x2, y2, cs, col, hovered, on_button)
    end
    if A.is_sel(ci, s) then
      ImGui.DrawList_AddRect(dl, x1 - 1, y1 - 1, x2 + 1, y2 + 1, A.C.sel, G.tile and 5 or 3, ImGui.DrawFlags_None, 2)
    end

    if ImGui.IsItemClicked(ctx, 0) then
      local shift, ctrl, alt = mods()
      if alt and clip then
        A.toggle_queue(ci, s)
      elseif on_button and not shift and not ctrl then
        if not A.is_sel(ci, s) then A.sel_cell(ci, s) end
        if clip then
          A.trigger_clip(ci, s)
          A.gate_mouse = { ci, s }
        elseif cs.rec then
          A.rec_slot_click()
        elseif cs.armed and not A.rec then
          A.start_record(ci, s)
        else
          A.stop_column(ci)
        end
      else
        A.sel_cell(ci, s, shift and 'extend' or (ctrl and 'toggle') or nil)
      end
    end
    if hovered and ImGui.IsMouseDoubleClicked(ctx, 0) and not on_button then
      if clip then
        A.open_editor(ci, s)
      else
        A.browse_file_into(ci, s)
      end
    end
    if hovered and clip and not ImGui.IsMouseDown(ctx, 0) then A.tip(cell_tooltip(clip)) end

    if clip and ImGui.BeginDragDropSource(ctx, ImGui.DragDropFlags_None) then
      if not A.is_sel(ci, s) then A.sel_cell(ci, s) end
      ImGui.SetDragDropPayload(ctx, 'RS_CLIP', ci .. ',' .. s)
      local n = #A.sel_cells()
      ImGui.Text(ctx, n > 1 and (n .. ' cells') or clip.name)
      ImGui.TextDisabled(ctx, 'Hold Alt to copy')
      ImGui.EndDragDropSource(ctx)
    end
    if ImGui.BeginDragDropTarget(ctx) then
      local ok, payload = ImGui.AcceptDragDropPayload(ctx, 'RS_CLIP')
      if ok then
        local fc, fs = payload:match('(%d+),(%d+)')
        fc, fs = tonumber(fc), tonumber(fs)
        local _, ctrl, alt = mods()
        local list = A.is_sel(fc, fs) and A.sel_cells() or { { fc, fs } }
        A.move_cells(list, ci - fc, s - fs, alt or ctrl)
      end
      local okf, count = ImGui.AcceptDragDropPayloadFiles(ctx)
      if okf then
        local files = {}
        for i = 0, count - 1 do
          local _, fn = ImGui.GetDragDropPayloadFile(ctx, i)
          files[#files + 1] = fn
        end
        A.load_files_into(ci, s, files)
        A.sel_cell(ci, s)
      end
      ImGui.EndDragDropTarget(ctx)
    end

    if ImGui.BeginPopupContextItem(ctx, '##ctx' .. ci .. '_' .. s) then
      if not A.is_sel(ci, s) then A.sel_cell(ci, s) end
      if col.slots[s] then A.cell_menu(ci, s, col.slots[s]) else A.empty_menu(ci, s) end
      ImGui.EndPopup(ctx)
    end
  end

  local function draw_cells()
    local ctx = A.ctx
    local dl = ImGui.GetWindowDrawList(ctx)
    local st = A.state
    -- only the cells in view are drawn
    local sx, sy = ImGui.GetScrollX(ctx), ImGui.GetScrollY(ctx)
    local vw, vh = ImGui.GetWindowSize(ctx)
    for ci, col in ipairs(st.columns) do
      for s = 1, #st.scenes do
        local x, y = cell_xy(ci, s)
        if x + G.cw >= sx and x <= sx + vw and y + G.ch >= sy and y <= sy + vh then
          draw_cell(dl, ci, s, col)
          if not st.columns[ci] then return end -- removed from a menu
        end
      end
    end
    -- the part of the grid the controller covers
    if st.ctl.enabled then
      local c1, s1, c2, s2 = A.ctl_area()
      if c2 >= c1 and s2 >= s1 then
        local wx, wy = ImGui.GetWindowPos(ctx)
        local ax, ay = cell_xy(c1, s1)
        local bx, by = cell_xy(c2, s2)
        ImGui.DrawList_AddRect(dl, wx - sx + ax - 2, wy - sy + ay - 2, wx - sx + bx + G.cw + 2, wy - sy + by + G.ch + 2,
          A.C.ctl_box, 4, ImGui.DrawFlags_None, 2)
      end
    end
    -- keep the focused cell in view after moving with the keys
    if A.scroll_to_sel then
      A.scroll_to_sel = false
      local cx, cy = cell_xy(A.sel.c or 1, A.sel.s or 1)
      if A.sel.kind == 'scene' then cx, cy = cell_xy(1, A.sel.s) end
      if cx < sx then ImGui.SetScrollX(ctx, cx) elseif cx + G.cw > sx + vw - 12 then ImGui.SetScrollX(ctx, cx + G.cw - vw + 16) end
      if cy < sy then ImGui.SetScrollY(ctx, cy) elseif cy + G.ch > sy + vh - 12 then ImGui.SetScrollY(ctx, cy + G.ch - vh + 16) end
    end
    local gw, gh = grid_size()
    ImGui.SetCursorPos(ctx, gw, gh)
    ImGui.Dummy(ctx, 1, 1)
  end

  local function draw_empty_hint()
    local ctx = A.ctx
    ImGui.SetCursorPos(ctx, 16, 16)
    ImGui.TextDisabled(ctx, 'No tracks in the grid yet.')
    ImGui.SetCursorPos(ctx, 16, 40)
    if ImGui.Button(ctx, 'Add all tracks') then A.add_all_tracks() end
    ImGui.SameLine(ctx)
    if ImGui.Button(ctx, 'Add selected tracks') then A.add_columns_from_selected_tracks() end
    ImGui.SameLine(ctx)
    if ImGui.Button(ctx, 'New track') then A.add_column_new_track() end
    ImGui.SetCursorPos(ctx, 16, 72)
    ImGui.TextDisabled(ctx, 'Then drag audio or MIDI files from the Finder onto the cells,')
    ImGui.SetCursorPos(ctx, 16, 90)
    ImGui.TextDisabled(ctx, 'or select items in the arrangement and use "Copy selection to scene".')
  end

  ------------------------------------------------------------------------------
  -- The grid child, shared by both layouts
  ------------------------------------------------------------------------------
  local function grid_child(w, h)
    local ctx = A.ctx
    local _, ctrl = mods()
    local flags = ImGui.WindowFlags_HorizontalScrollbar
    if ctrl then flags = flags | ImGui.WindowFlags_NoScrollWithMouse end
    ImGui.PushStyleColor(ctx, ImGui.Col_ChildBg, A.C.grid_bg)
    local visible = ImGui.BeginChild(ctx, 'grid', w, h, ImGui.ChildFlags_None, flags)
    ImGui.PopStyleColor(ctx)
    if visible then
      ImGui.PushStyleVar(ctx, ImGui.StyleVar_ItemSpacing, 6, 4)
      if #A.state.columns == 0 then draw_empty_hint() else draw_cells() end
      -- Cmd/Ctrl + wheel zooms
      if ctrl and ImGui.IsWindowHovered(ctx) then
        local wheel = ImGui.GetMouseWheel(ctx)
        if wheel ~= 0 then
          A.prefs.zoom = U.clamp(A.prefs.zoom + (wheel > 0 and 1 or -1), 1, #A.ZOOMS)
          A.save_prefs()
        end
      end
      A.grid_scroll_x, A.grid_scroll_y = ImGui.GetScrollX(ctx), ImGui.GetScrollY(ctx)
      ImGui.PopStyleVar(ctx)
      ImGui.EndChild(ctx)
    end
  end

  -- a child that scrolls along with the grid (x, y or both)
  local function synced_child(id, w, h, sx, sy, bg, draw)
    local ctx = A.ctx
    local flags = ImGui.WindowFlags_NoScrollbar | ImGui.WindowFlags_NoScrollWithMouse
    if bg then ImGui.PushStyleColor(ctx, ImGui.Col_ChildBg, bg) end
    local visible = ImGui.BeginChild(ctx, id, w, h, ImGui.ChildFlags_None, flags)
    if bg then ImGui.PopStyleColor(ctx) end
    if visible then
      ImGui.PushStyleVar(ctx, ImGui.StyleVar_ItemSpacing, 6, 4)
      if sx then ImGui.SetScrollX(ctx, A.grid_scroll_x) end
      if sy then ImGui.SetScrollY(ctx, A.grid_scroll_y) end
      draw()
      ImGui.PopStyleVar(ctx)
      ImGui.EndChild(ctx)
    end
  end

  ------------------------------------------------------------------------------
  -- Live Loops layout
  ------------------------------------------------------------------------------
  local function small_toggle(label, on, colour, w, h)
    local ctx = A.ctx
    ImGui.PushStyleVar(ctx, ImGui.StyleVar_FramePadding, 0, 0)
    ImGui.PushFont(ctx, A.fonts.small)
    local rv = A.toggle_button(label, on, colour, w, h)
    ImGui.PopFont(ctx)
    ImGui.PopStyleVar(ctx)
    return rv
  end

  local function draw_track_headers()
    local ctx = A.ctx
    local C = A.C
    local dl = ImGui.GetWindowDrawList(ctx)
    local cols = A.state.columns
    for ci, col in ipairs(cols) do
      local y = (ci - 1) * (G.ch + G.gap)
      local w = G.hdr_w - 4
      local strip = 22
      ImGui.SetCursorPos(ctx, 2, y)
      ImGui.InvisibleButton(ctx, '##th' .. ci, w, G.ch - strip)
      local x1, y1 = ImGui.GetItemRectMin(ctx)
      local hov = ImGui.IsItemHovered(ctx)
      local x2, y2 = x1 + w, y1 + G.ch
      local tr = A.column_track(col)
      local selected = A.sel.kind == 'track' and A.sel.c == ci
      local bg = selected and U.shade(C.select, 0.85) or (hov and C.head_hov or C.head)
      ImGui.DrawList_AddRectFilled(dl, x1, y1, x2, y2, bg, 4)
      ImGui.DrawList_AddRectFilled(dl, x1, y1, x1 + 4, y2, A.column_color(col), 4, ImGui.DrawFlags_RoundCornersLeft)
      local name = A.column_name(col, ci)
      ImGui.DrawList_PushClipRect(dl, x1 + 10, y1, x2 - 22, y2, true)
      ImGui.DrawList_AddTextEx(dl, A.fonts.bold, 13, x1 + 11, y1 + 5, tr and C.text or C.missing, name)
      ImGui.DrawList_PopClipRect(dl)
      if col._play then A.draw_play(dl, x2 - 12, y1 + 12, 9, C.play) end
      if ImGui.IsItemClicked(ctx, 0) then
        A.sel_track(ci)
        if tr then reaper.SetOnlyTrackSelected(tr) end
      end
      if hov and ImGui.IsMouseDoubleClicked(ctx, 0) and tr then reaper.TrackFX_Show(tr, 0, 1) end
      A.tip(name .. '\nClick: select the track. Double-click: its effects. Right-click: more.')
      if ImGui.BeginPopupContextItem(ctx, '##thctx' .. ci) then
        A.track_menu(ci, col)
        ImGui.EndPopup(ctx)
        if not cols[ci] then return end
      end
      -- mute, solo, arm, monitor, and the volume over the meter
      if tr then
        local by = y + G.ch - strip + 2
        local bx = 12
        local function btn(label, on, colour, tip, fn)
          ImGui.SetCursorPos(ctx, bx, by)
          if small_toggle(label .. '##' .. label .. ci, on, colour, 20, 16) then fn() end
          A.tip(tip)
          bx = bx + 22
        end
        local mute = reaper.GetMediaTrackInfo_Value(tr, 'B_MUTE') > 0
        local solo = reaper.GetMediaTrackInfo_Value(tr, 'I_SOLO') > 0
        local armed = A.track_armed(tr)
        local mon = reaper.GetMediaTrackInfo_Value(tr, 'I_RECMON') > 0
        btn('M', mute, C.mute, 'Mute', function() reaper.SetMediaTrackInfo_Value(tr, 'B_MUTE', mute and 0 or 1) end)
        btn('S', solo, C.solo, 'Solo', function() reaper.SetMediaTrackInfo_Value(tr, 'I_SOLO', solo and 0 or 2) end)
        btn('R', armed, C.rec, 'Arm: empty cells become record buttons',
          function() reaper.SetMediaTrackInfo_Value(tr, 'I_RECARM', armed and 0 or 1) end)
        btn('I', mon, C.input, 'Input monitoring',
          function() reaper.SetMediaTrackInfo_Value(tr, 'I_RECMON', mon and 0 or 1) end)
        local fx1 = x1 + bx + 4
        local fw = x2 - 8 - fx1
        if fw > 20 then A.volume_fader('##vol' .. ci, tr, fx1, y1 + G.ch - strip + 5, fw, 10) end
      end
    end
    ImGui.SetCursorPos(ctx, 0, #cols * (G.ch + G.gap) + 40)
    ImGui.Dummy(ctx, 1, 1)
  end

  local function draw_track_stops()
    local ctx = A.ctx
    local C = A.C
    local dl = ImGui.GetWindowDrawList(ctx)
    for ci, col in ipairs(A.state.columns) do
      ImGui.SetCursorPos(ctx, 2, (ci - 1) * (G.ch + G.gap))
      ImGui.InvisibleButton(ctx, '##ts' .. ci, G.stop_w - 4, G.ch)
      local x1, y1 = ImGui.GetItemRectMin(ctx)
      local x2, y2 = ImGui.GetItemRectMax(ctx)
      local hov = ImGui.IsItemHovered(ctx)
      local sounding = A.column_has_audio(col)
      local stopping = col._pending and col._pending.action == 'stop' and not col._pending.follow
      local c = (stopping and U.blink(6)) and C.queued or (sounding and C.text or C.text_faint)
      if hov then
        ImGui.DrawList_AddRectFilled(dl, x1, y1 + 2, x2, y2 - 2, C.head_hov, 3)
        c = C.text
      end
      A.draw_stop(dl, (x1 + x2) / 2, (y1 + y2) / 2, 9, c)
      if ImGui.IsItemClicked(ctx, 0) then A.stop_column(ci) end
      A.tip('Stop this track')
    end
    ImGui.SetCursorPos(ctx, 0, #A.state.columns * (G.ch + G.gap) + 40)
    ImGui.Dummy(ctx, 1, 1)
  end

  local function draw_scene_numbers()
    local ctx = A.ctx
    local C = A.C
    local dl = ImGui.GetWindowDrawList(ctx)
    for s = 1, #A.state.scenes do
      ImGui.SetCursorPos(ctx, (s - 1) * (G.cw + G.gap), 1)
      ImGui.InvisibleButton(ctx, '##sn' .. s, G.cw, G.scn_h - 2)
      local x1, y1 = ImGui.GetItemRectMin(ctx)
      local x2, y2 = ImGui.GetItemRectMax(ctx)
      local hov = ImGui.IsItemHovered(ctx)
      local selected = A.sel.kind == 'scene' and A.sel.s == s
      if selected or hov then
        ImGui.DrawList_AddRectFilled(dl, x1, y1, x2, y2, selected and C.select or C.head_hov, 3)
      end
      local label = A.scene_label(s)
      local text = label ~= '' and (s .. '  ' .. label) or tostring(s)
      local tc = scene_active(s) and C.play or (selected and C.text or C.text_dim)
      A.text_clipped(dl, x1 + 3, y1, x2 - 3, y2, x1 + 5, y1 + 2, tc, text)
      if ImGui.IsItemClicked(ctx, 0) then A.sel_scene(s) end
      if hov and ImGui.IsMouseDoubleClicked(ctx, 0) then ImGui.OpenPopup(ctx, '##snctx' .. s) end
      A.tip('Scene ' .. s .. (label ~= '' and (': ' .. label) or '') .. '\nClick: select. Right-click or double-click: name and settings.')
      if ImGui.BeginPopupContextItem(ctx, '##snctx' .. s) then
        A.scene_menu(s)
        ImGui.EndPopup(ctx)
        if not A.state.scenes[s] then break end
      end
    end
    local gw = grid_size()
    ImGui.SetCursorPos(ctx, gw + 40, 0)
    ImGui.Dummy(ctx, 1, 1)
  end

  local function draw_scene_triggers()
    local ctx = A.ctx
    local C = A.C
    local dl = ImGui.GetWindowDrawList(ctx)
    for s = 1, #A.state.scenes do
      ImGui.SetCursorPos(ctx, (s - 1) * (G.cw + G.gap), 3)
      ImGui.InvisibleButton(ctx, '##st' .. s, G.cw, G.trig_h - 6)
      local x1, y1 = ImGui.GetItemRectMin(ctx)
      local x2, y2 = ImGui.GetItemRectMax(ctx)
      local hov = ImGui.IsItemHovered(ctx)
      local active = scene_active(s)
      local pending = scene_pending(s)
      local bg = hov and C.button_hov or C.button
      if active then bg = U.shade(C.play, 0.45) end
      ImGui.DrawList_AddRectFilled(dl, x1, y1, x2, y2, bg, 4)
      local tc = active and C.play or C.text
      if pending and U.blink(6) then tc = C.play end
      A.draw_play(dl, (x1 + x2) / 2, (y1 + y2) / 2, 11, tc)
      if ImGui.IsItemClicked(ctx, 0) then
        local _, _, alt = mods()
        if alt then A.queue_scene(s) else A.launch_scene(s) end
      end
      A.tip('Play scene ' .. s .. '   (Alt-click: queue it)')
      if ImGui.BeginPopupContextItem(ctx, '##stctx' .. s) then
        A.scene_menu(s)
        ImGui.EndPopup(ctx)
        if not A.state.scenes[s] then break end
      end
    end
    local gw = grid_size()
    ImGui.SetCursorPos(ctx, gw + 40, 0)
    ImGui.Dummy(ctx, 1, 1)
  end

  local function draw_grid_stop(w, h)
    local ctx = A.ctx
    local C = A.C
    ImGui.SetCursorPos(ctx, 6, 3)
    ImGui.InvisibleButton(ctx, '##gridstop', 30, h - 6)
    local x1, y1 = ImGui.GetItemRectMin(ctx)
    local x2, y2 = ImGui.GetItemRectMax(ctx)
    local dl = ImGui.GetWindowDrawList(ctx)
    ImGui.DrawList_AddRectFilled(dl, x1, y1, x2, y2, ImGui.IsItemHovered(ctx) and C.button_hov or C.button, 4)
    A.draw_stop(dl, (x1 + x2) / 2, (y1 + y2) / 2, 9, C.text)
    if ImGui.IsItemClicked(ctx, 0) then A.stop_all_clips() end
    A.tip('Stop all tracks')
    local nq = 0
    for _ in pairs(A.queued) do nq = nq + 1 end
    if nq > 0 then
      ImGui.SetCursorPos(ctx, 44, (h - 14) / 2)
      ImGui.TextColored(ctx, C.queued, nq .. ' queued')
    elseif A.scene_next then
      ImGui.SetCursorPos(ctx, 44, (h - 14) / 2)
      ImGui.TextColored(ctx, C.text_dim, 'Next: scene ' .. A.scene_next.s)
    end
  end

  function A.draw_loops(w, h)
    local ctx = A.ctx
    local C = A.C
    local grid_w = math.max(80, w - G.hdr_w - G.stop_w)
    local grid_h = math.max(G.ch + 12, h - G.scn_h - G.trig_h)
    ImGui.PushStyleVar(ctx, ImGui.StyleVar_ItemSpacing, 0, 0)
    ImGui.PushStyleVar(ctx, ImGui.StyleVar_WindowPadding, 0, 0)
    -- row 1: scene numbers
    synced_child('corner1', G.hdr_w, G.scn_h, false, false, C.bg, function()
      ImGui.SetCursorPos(ctx, 12, 3)
      ImGui.TextDisabled(ctx, #A.state.columns .. ' tracks')
    end)
    ImGui.SameLine(ctx)
    synced_child('scn', grid_w, G.scn_h, true, false, C.bg, draw_scene_numbers)
    -- row 2: track headers, cells, track stops
    synced_child('trk', G.hdr_w, grid_h, false, true, C.bg, draw_track_headers)
    ImGui.SameLine(ctx)
    grid_child(grid_w, grid_h)
    ImGui.SameLine(ctx)
    synced_child('tstop', G.stop_w, grid_h, false, true, C.bg, draw_track_stops)
    -- row 3: grid stop, scene triggers
    synced_child('gstop', G.hdr_w, G.trig_h, false, false, C.bg, function() draw_grid_stop(G.hdr_w, G.trig_h) end)
    ImGui.SameLine(ctx)
    synced_child('trig', grid_w, G.trig_h, true, false, C.bg, draw_scene_triggers)
    ImGui.PopStyleVar(ctx, 2)
  end

  ------------------------------------------------------------------------------
  -- Session layout
  ------------------------------------------------------------------------------
  local function draw_column_headers()
    local ctx = A.ctx
    local C = A.C
    local dl = ImGui.GetWindowDrawList(ctx)
    local cols = A.state.columns
    for ci, col in ipairs(cols) do
      ImGui.SetCursorPos(ctx, (ci - 1) * (G.cw + G.gap), 2)
      ImGui.InvisibleButton(ctx, '##hdr' .. ci, G.cw, G.hdr_h - 4)
      local x1, y1 = ImGui.GetItemRectMin(ctx)
      local x2, y2 = ImGui.GetItemRectMax(ctx)
      local hov = ImGui.IsItemHovered(ctx)
      local tr = A.column_track(col)
      local selected = A.sel.kind == 'track' and A.sel.c == ci
      ImGui.DrawList_AddRectFilled(dl, x1, y1, x2, y2, selected and C.select or (hov and C.head_hov or C.head), 3)
      ImGui.DrawList_AddRectFilled(dl, x1, y1, x1 + 4, y2, A.column_color(col), 3, ImGui.DrawFlags_RoundCornersLeft)
      A.text_clipped(dl, x1 + 8, y1, x2 - 4, y2, x1 + 9, y1 + 4, tr and C.text or C.missing, A.column_name(col, ci))
      if ImGui.IsItemClicked(ctx, 0) then
        A.sel_track(ci)
        if tr then reaper.SetOnlyTrackSelected(tr) end
      end
      if hov and ImGui.IsMouseDoubleClicked(ctx, 0) and tr then reaper.TrackFX_Show(tr, 0, 1) end
      if ImGui.BeginPopupContextItem(ctx, '##hdrctx' .. ci) then
        A.track_menu(ci, col)
        ImGui.EndPopup(ctx)
        if not cols[ci] then return end
      end
    end
    ImGui.SetCursorPos(ctx, #cols * (G.cw + G.gap) + 40, 0)
    ImGui.Dummy(ctx, 1, 1)
  end

  local function draw_scene_column()
    local ctx = A.ctx
    local C = A.C
    local dl = ImGui.GetWindowDrawList(ctx)
    for s = 1, #A.state.scenes do
      ImGui.SetCursorPos(ctx, 4, (s - 1) * (G.ch + G.gap))
      ImGui.InvisibleButton(ctx, '##scene' .. s, G.scene_w - 8, G.ch)
      local x1, y1 = ImGui.GetItemRectMin(ctx)
      local x2, y2 = ImGui.GetItemRectMax(ctx)
      local hov = ImGui.IsItemHovered(ctx)
      local mx = ImGui.GetMousePos(ctx)
      local on_button = mx - x1 < TRI_W + 4
      local selected = A.sel.kind == 'scene' and A.sel.s == s
      local active = scene_active(s)
      local bg = selected and C.select or (hov and C.button_hov or C.button)
      ImGui.DrawList_AddRectFilled(dl, x1, y1, x2, y2, bg, 3)
      local tc = active and C.play or C.text
      if scene_pending(s) and U.blink(6) then tc = C.play end
      A.draw_play(dl, x1 + TRI_W / 2 + 2, (y1 + y2) / 2, math.min(11, G.ch - 10), tc)
      local label = A.scene_label(s)
      A.text_clipped(dl, x1 + TRI_W + 4, y1, x2 - 3, y2, x1 + TRI_W + 6, (y1 + y2) / 2 - 7, C.text,
        label ~= '' and (s .. '  ' .. label) or tostring(s))
      if ImGui.IsItemClicked(ctx, 0) then
        local _, _, alt = mods()
        if alt then A.queue_scene(s)
        elseif on_button then A.launch_scene(s)
        else A.sel_scene(s) end
      end
      if hov and ImGui.IsMouseDoubleClicked(ctx, 0) and not on_button then ImGui.OpenPopup(ctx, '##scenectx' .. s) end
      A.tip('Click the triangle to play the scene, elsewhere to select it. Alt-click queues it.')
      if ImGui.BeginPopupContextItem(ctx, '##scenectx' .. s) then
        A.scene_menu(s)
        ImGui.EndPopup(ctx)
        if not A.state.scenes[s] then break end
      end
    end
    ImGui.SetCursorPos(ctx, 0, #A.state.scenes * (G.ch + G.gap) + 40)
    ImGui.Dummy(ctx, 1, 1)
  end

  function A.draw_session(w, h, footer_h)
    local ctx = A.ctx
    local C = A.C
    local grid_w = math.max(80, w - G.scene_w)
    local grid_h = math.max(G.ch + 12, h - G.hdr_h - footer_h)
    ImGui.PushStyleVar(ctx, ImGui.StyleVar_ItemSpacing, 0, 0)
    ImGui.PushStyleVar(ctx, ImGui.StyleVar_WindowPadding, 0, 0)
    synced_child('hdr', grid_w, G.hdr_h, true, false, C.bg, draw_column_headers)
    ImGui.SameLine(ctx)
    synced_child('hdr_scenes', G.scene_w, G.hdr_h, false, false, C.bg, function()
      ImGui.SetCursorPos(ctx, 10, 6)
      ImGui.TextDisabled(ctx, 'Scenes')
    end)
    grid_child(grid_w, grid_h)
    ImGui.SameLine(ctx)
    synced_child('scenes', G.scene_w, grid_h, false, true, C.bg, draw_scene_column)
    if footer_h > 0 and A.prefs.footer == 'mixer' then
      synced_child('footer', grid_w, footer_h, true, false, C.bg, A.draw_mixer)
      ImGui.SameLine(ctx)
      synced_child('footer_master', G.scene_w, footer_h, false, false, C.bg, function()
        A.draw_strip('master', reaper.GetMasterTrack(0), 4, G.scene_w - 8, footer_h, A.stop_all_clips, 'Stop All')
      end)
    end
    ImGui.PopStyleVar(ctx, 2)
  end

  -- Alt-click on a scene: queue every cell of it
  function A.queue_scene(s)
    for ci, col in ipairs(A.state.columns) do
      if col.slots[s] and not A.queued[U.key(ci, s)] then A.toggle_queue(ci, s) end
    end
  end
end
