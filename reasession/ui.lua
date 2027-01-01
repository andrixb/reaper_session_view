-- The ImGui context, fonts, the theme from the look, and small drawing helpers used by all panels.
return function(A)
  local ImGui = A.ImGui
  local U = A.util

  A.ctx = nil
  A.fonts = {}

  function A.ensure_ctx()
    if A.ctx and ImGui.ValidatePtr(A.ctx, 'ImGui_Context*') then return A.ctx end
    local ctx = ImGui.CreateContext(A.name)
    A.fonts = {
      normal = ImGui.CreateFont('sans-serif', 13),
      small  = ImGui.CreateFont('sans-serif', 11),
      bold   = ImGui.CreateFont('sans-serif', 13, ImGui.FontFlags_Bold),
      lcd    = ImGui.CreateFont('sans-serif', 20),
    }
    for _, f in pairs(A.fonts) do ImGui.Attach(ctx, f) end
    A.ctx = ctx
    return ctx
  end

  local function theme_list()
    local C = A.C
    return {
      { ImGui.Col_WindowBg,         C.bg },
      { ImGui.Col_ChildBg,          0x00000000 },
      { ImGui.Col_PopupBg,          C.popup },
      { ImGui.Col_Border,           C.line },
      { ImGui.Col_FrameBg,          C.field },
      { ImGui.Col_FrameBgHovered,   U.shade(C.field, 1.6) },
      { ImGui.Col_FrameBgActive,    U.shade(C.field, 2.0) },
      { ImGui.Col_Button,           C.button },
      { ImGui.Col_ButtonHovered,    C.button_hov },
      { ImGui.Col_ButtonActive,     C.button_act },
      { ImGui.Col_Header,           C.select },
      { ImGui.Col_HeaderHovered,    U.shade(C.select, 1.25) },
      { ImGui.Col_HeaderActive,     U.shade(C.select, 1.45) },
      { ImGui.Col_SliderGrab,       C.accent },
      { ImGui.Col_SliderGrabActive, U.shade(C.accent, 1.2) },
      { ImGui.Col_CheckMark,        C.text },
      { ImGui.Col_Text,             C.text },
      { ImGui.Col_TextDisabled,     C.text_dim },
      { ImGui.Col_TitleBg,          C.head },
      { ImGui.Col_TitleBgActive,    C.head },
      { ImGui.Col_TitleBgCollapsed, C.head },
      { ImGui.Col_ScrollbarBg,      C.grid_bg },
      { ImGui.Col_ScrollbarGrab,    C.button },
      { ImGui.Col_ScrollbarGrabHovered, C.button_hov },
      { ImGui.Col_Separator,        C.line },
      { ImGui.Col_Tab,              C.button },
      { ImGui.Col_TabHovered,       C.button_hov },
      { ImGui.Col_DragDropTarget,   C.accent },
      { ImGui.Col_NavHighlight,     C.accent },
    }
  end

  local pushed_colours = 0
  function A.push_theme()
    local ctx = A.ctx
    local list = theme_list()
    for _, c in ipairs(list) do ImGui.PushStyleColor(ctx, c[1], c[2]) end
    pushed_colours = #list
    ImGui.PushStyleVar(ctx, ImGui.StyleVar_FrameRounding, 4)
    ImGui.PushStyleVar(ctx, ImGui.StyleVar_PopupRounding, 6)
    ImGui.PushStyleVar(ctx, ImGui.StyleVar_GrabRounding, 3)
    ImGui.PushStyleVar(ctx, ImGui.StyleVar_ItemSpacing, 6, 4)
    ImGui.PushStyleVar(ctx, ImGui.StyleVar_WindowBorderSize, 0)
    ImGui.PushStyleVar(ctx, ImGui.StyleVar_ScrollbarSize, 10)
    ImGui.PushFont(ctx, A.fonts.normal)
  end

  function A.pop_theme()
    local ctx = A.ctx
    ImGui.PopFont(ctx)
    ImGui.PopStyleVar(ctx, 6)
    ImGui.PopStyleColor(ctx, pushed_colours)
  end

  ------------------------------------------------------------------------------
  -- Widgets
  ------------------------------------------------------------------------------
  function A.tip(text)
    if ImGui.IsItemHovered(A.ctx, ImGui.HoveredFlags_DelayNormal) then ImGui.SetTooltip(A.ctx, text) end
  end

  -- a button that lights up in on_col when active
  function A.toggle_button(label, active, on_col, w, h)
    local ctx = A.ctx
    local n = 0
    if active then
      ImGui.PushStyleColor(ctx, ImGui.Col_Button, on_col)
      ImGui.PushStyleColor(ctx, ImGui.Col_ButtonHovered, U.shade(on_col, 1.12))
      ImGui.PushStyleColor(ctx, ImGui.Col_ButtonActive, U.shade(on_col, 1.25))
      ImGui.PushStyleColor(ctx, ImGui.Col_Text, U.ink(on_col))
      n = 4
    end
    local rv = ImGui.Button(ctx, label, w or 0, h or 0)
    if n > 0 then ImGui.PopStyleColor(ctx, n) end
    return rv
  end

  -- moves on to a new line when the next `w` pixels do not fit any more
  function A.flow(w, spacing)
    local ctx = A.ctx
    ImGui.SameLine(ctx, 0, spacing or 6)
    if ImGui.GetContentRegionAvail(ctx) < w then ImGui.NewLine(ctx) end
  end

  -- a combo box over a list of labels; returns the new index or nil
  function A.combo(id, labels, current, w)
    local ctx = A.ctx
    local picked
    ImGui.SetNextItemWidth(ctx, w or 90)
    if ImGui.BeginCombo(ctx, id, labels[current] or '?') then
      for i, label in ipairs(labels) do
        if ImGui.Selectable(ctx, label, i == current) then picked = i end
      end
      ImGui.EndCombo(ctx)
    end
    return picked
  end

  ------------------------------------------------------------------------------
  -- Drawing
  ------------------------------------------------------------------------------
  function A.draw_play(dl, cx, cy, size, col)
    local h = size / 2
    ImGui.DrawList_AddTriangleFilled(dl, cx - h * 0.75, cy - h, cx - h * 0.75, cy + h, cx + h, cy, col)
  end

  function A.draw_stop(dl, cx, cy, size, col)
    local h = size / 2
    ImGui.DrawList_AddRectFilled(dl, cx - h, cy - h, cx + h, cy + h, col, 1)
  end

  function A.draw_rec(dl, cx, cy, size, col)
    ImGui.DrawList_AddCircleFilled(dl, cx, cy, size / 2, col)
  end

  -- an arc from the top, clockwise, over `frac` of the circle
  function A.draw_progress(dl, cx, cy, r, frac, col, thick)
    if frac <= 0 then return end
    local a0 = -math.pi / 2
    ImGui.DrawList_PathArcTo(dl, cx, cy, r, a0, a0 + 2 * math.pi * math.min(frac, 1), 32)
    ImGui.DrawList_PathStroke(dl, col, ImGui.DrawFlags_None, thick or 2)
  end

  function A.text_clipped(dl, x1, y1, x2, y2, x, y, col, text, font)
    ImGui.DrawList_PushClipRect(dl, x1, y1, x2, y2, true)
    if font then
      ImGui.DrawList_AddTextEx(dl, font, font == A.fonts.small and 11 or 13, x, y, col, text)
    else
      ImGui.DrawList_AddText(dl, x, y, col, text)
    end
    ImGui.DrawList_PopClipRect(dl)
  end

  -- waveform of an audio clip (its section) or the notes of a MIDI clip, inside a box
  function A.draw_clip_picture(dl, clip, x1, y1, x2, y2, col)
    local w, h = x2 - x1, y2 - y1
    if w < 4 or h < 4 then return end
    if clip.midi then
      local notes = A.clip_notes(clip)
      if not notes or #notes.list == 0 or notes.len <= 0 then return end
      local lo, hi = notes.lo, math.max(notes.hi, notes.lo + 7)
      local span = hi - lo + 1
      local nh = math.max(1, math.min(4, h / span))
      for _, n in ipairs(notes.list) do
        local nx1 = x1 + n[1] / notes.len * w
        local nx2 = math.max(nx1 + 1, x1 + n[2] / notes.len * w)
        local ny = y2 - (n[3] - lo + 1) / span * h
        ImGui.DrawList_AddRectFilled(dl, nx1, ny, math.min(nx2, x2), ny + nh, col)
      end
      return
    end
    local peaks = A.clip_peaks(clip)
    if not peaks or peaks.n == 0 or peaks.flen <= 0 then return end
    local st = clip.start or 0
    local len = (clip.length or 0) > 0 and clip.length or (peaks.flen - st)
    if len <= 0 then return end
    local mid, half = (y1 + y2) / 2, h / 2
    local step = w > 240 and 1 or 2
    for px = 0, math.floor(w) - 1, step do
      local t = st + (px / w) * len
      if clip.reverse then t = st + len - (px / w) * len end
      local i = math.floor(t / peaks.flen * peaks.n) + 1
      local hi_, lo_ = peaks.max[i] or 0, peaks.min[i] or 0
      ImGui.DrawList_AddLine(dl, x1 + px, mid - hi_ * half, x1 + px, mid - lo_ * half + 1, col, step)
    end
  end

  -- a small level meter (two channels, vertical when h > w)
  function A.draw_meter(dl, x, y, w, h, tr)
    local C = A.C
    ImGui.DrawList_AddRectFilled(dl, x, y, x + w, y + h, C.well)
    local vertical = h > w
    for ch = 0, 1 do
      local db = U.lin_to_db(reaper.Track_GetPeakInfo(tr, ch))
      local frac = U.clamp((db + 60) / 66, 0, 1)
      local col = db > -0.5 and C.meter_hi or (db > -12 and C.meter_mid or C.meter_lo)
      if vertical then
        local cw = (w - 1) / 2
        local mx = x + ch * (cw + 1)
        ImGui.DrawList_AddRectFilled(dl, mx, y + h * (1 - frac), mx + cw, y + h, col)
      else
        local chh = (h - 1) / 2
        local my = y + ch * (chh + 1)
        ImGui.DrawList_AddRectFilled(dl, x, my, x + w * frac, my + chh, col)
      end
    end
  end

  -- a horizontal volume fader drawn over the meter; returns true while changing
  function A.volume_fader(id, tr, x, y, w, h)
    local ctx = A.ctx
    local C = A.C
    ImGui.SetCursorScreenPos(ctx, x, y)
    ImGui.InvisibleButton(ctx, id, w, h)
    local dl = ImGui.GetWindowDrawList(ctx)
    local vol = reaper.GetMediaTrackInfo_Value(tr, 'D_VOL')
    local db = U.lin_to_db(vol)
    local function frac_of(d) return U.clamp((d + 60) / 72, 0, 1) end
    A.draw_meter(dl, x, y + 1, w, h - 2, tr)
    local fx = x + frac_of(db) * w
    ImGui.DrawList_AddRectFilled(dl, fx - 2, y - 1, fx + 2, y + h + 1, C.text, 1)
    local changed = false
    if ImGui.IsItemActive(ctx) then
      local dx = ImGui.GetMouseDragDelta(ctx, 0, 0)
      if dx ~= 0 then
        ImGui.ResetMouseDragDelta(ctx, 0)
        local fine = (ImGui.GetKeyMods(ctx) & ImGui.Mod_Shift) ~= 0
        local nd = U.clamp(db + dx * (fine and 0.05 or 72 / w), -60, 12)
        reaper.SetMediaTrackInfo_Value(tr, 'D_VOL', U.db_to_lin(nd))
        changed = true
      end
    end
    if ImGui.IsItemHovered(ctx) then
      if ImGui.IsMouseDoubleClicked(ctx, 0) then reaper.SetMediaTrackInfo_Value(tr, 'D_VOL', 1) end
      ImGui.SetTooltip(ctx, string.format('%.1f dB  (drag; Shift fine; double-click 0 dB)', db))
    end
    return changed
  end

  ------------------------------------------------------------------------------
  -- Messages in the control bar
  ------------------------------------------------------------------------------
  function A.say(text, secs) A.message = { text = text, until_t = reaper.time_precise() + (secs or 5) } end
end
