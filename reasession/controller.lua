-- MIDI controller: input through REAPER's MIDI history, LEDs with SendMIDIMessageToHardware.
return function(A)
  local U = A.util
  local clamp = U.clamp

  A.CTL_LAYOUTS = { 'Launchpad (Programmer mode)', 'Notes, top row first', 'Notes, bottom row first (APC mini)' }
  -- Launchpad models and the SysEx that puts each into Programmer mode (last byte 1) or back (0)
  A.LAUNCHPADS = {
    { name = 'Launchpad X',        id = 0x0C },
    { name = 'Launchpad Mini MK3', id = 0x0D },
    { name = 'Launchpad Pro MK3',  id = 0x0E },
    { name = 'Other (switch it by hand)' },
  }

  -- Launchpad palette index for each PALETTE entry (approximate)
  local LP_COLORS = { 45, 21, 5, 9, 13, 17, 29, 33, 37, 41, 49, 53, 57, 9, 1, 3 }
  local LP_PLAYING, LP_SCENE = 21, 1
  local ROWS, COLS = 8, 8

  A.ctl_bank_c, A.ctl_bank_s = 0, 0
  local last_seq
  local leds = {}      -- [key] = sent message
  local held = {}      -- [key] = {ci, s} for Gate release

  function A.on_state_loaded()
    A.ctl_bank_c, A.ctl_bank_s = 0, 0
  end

  -- tracks in rows (like the Live Loops grid) instead of columns
  local function rows_are_tracks() return A.state.ctl.rows_are_tracks == true end

  function A.ctl_clamp_bank()
    local st = A.state
    A.ctl_bank_c = clamp(A.ctl_bank_c, 0, math.max(0, #st.columns - 1))
    A.ctl_bank_s = clamp(A.ctl_bank_s, 0, math.max(0, #st.scenes - 1))
  end

  -- pad (row r from the top, column c from the left, both from 0) -> track, scene
  local function pad_cell(r, c)
    if rows_are_tracks() then return r + 1 + A.ctl_bank_c, c + 1 + A.ctl_bank_s end
    return c + 1 + A.ctl_bank_c, r + 1 + A.ctl_bank_s
  end

  -- Map an incoming message to a control. kind = 'note' | 'cc'
  local function ctl_map(kind, num)
    local ctl = A.state.ctl
    local rt = rows_are_tracks()
    if ctl.layout == 1 then
      -- Launchpad Programmer mode: pads 11..88 (row 1 = bottom), right column 19..89, top row CC 91..98
      if num >= 91 and num <= 98 then
        -- arrows move the view in the direction they point, whichever way the grid is turned
        local up, down, left, right = { 0, -1 }, { 0, 1 }, { -1, 0 }, { 1, 0 }
        local dirs = { [91] = up, [92] = down, [93] = left, [94] = right }
        local d = dirs[num]
        if d then
          if rt then return { what = 'nav', dc = d[2], ds = d[1] } end
          return { what = 'nav', dc = d[1], ds = d[2] }
        end
        if num == 98 then return { what = 'stopall' } end
        return nil
      end
      local row, colm = num // 10, num % 10
      if row < 1 or row > 8 then return nil end
      local r = 8 - row -- 0 = top row
      if colm == 9 then return rt and { what = 'trackstop', r = r } or { what = 'scene', r = r } end
      if colm >= 1 and colm <= 8 then return { what = 'clip', r = r, c = colm - 1 } end
      return nil
    end
    if kind ~= 'note' then return nil end
    local i = num - (ctl.base or 0)
    if i < 0 then return nil end
    local flip = ctl.layout == 3
    if i < ROWS * COLS then
      local row, c = i // COLS, i % COLS
      return { what = 'clip', r = flip and (ROWS - 1 - row) or row, c = c }
    elseif i < ROWS * COLS + ROWS then
      local row = i - ROWS * COLS
      local r = flip and (ROWS - 1 - row) or row
      return rt and { what = 'trackstop', r = r } or { what = 'scene', r = r }
    elseif i == ROWS * COLS + ROWS then
      return { what = 'stopall' }
    end
  end

  local function ctl_handle(status, d1, d2)
    local typ = status & 0xF0
    local kind, pressed
    if typ == 0x90 then kind, pressed = 'note', d2 > 0
    elseif typ == 0x80 then kind, pressed = 'note', false
    elseif typ == 0xB0 then kind, pressed = 'cc', d2 > 0
    else return end
    local key = kind .. d1
    local m = ctl_map(kind, d1)
    if not m then return end
    local st = A.state
    if m.what == 'clip' then
      local ci, s = pad_cell(m.r, m.c)
      if pressed then
        if st.columns[ci] and s <= #st.scenes then
          A.trigger_clip(ci, s)
          held[key] = { ci, s }
        end
      elseif held[key] then
        A.release_clip(held[key][1], held[key][2])
        held[key] = nil
      end
    elseif not pressed then
      return
    elseif m.what == 'scene' then
      local s = m.r + 1 + A.ctl_bank_s
      if s <= #st.scenes then A.launch_scene(s) end
    elseif m.what == 'trackstop' then
      local ci = m.r + 1 + A.ctl_bank_c
      if st.columns[ci] then A.stop_column(ci) end
    elseif m.what == 'nav' then
      A.ctl_bank_c, A.ctl_bank_s = A.ctl_bank_c + m.dc, A.ctl_bank_s + m.ds
      A.ctl_clamp_bank()
    elseif m.what == 'stopall' then
      A.stop_all_clips()
    end
  end

  function A.ctl_poll()
    local ctl = A.state.ctl
    if not ctl.enabled or not reaper.MIDI_GetRecentInputEvent then last_seq = nil return end
    local events, newest = {}, nil
    for idx = 0, 127 do
      local seq, buf, _, dev = reaper.MIDI_GetRecentInputEvent(idx)
      if not seq or seq == 0 or (last_seq and seq <= last_seq) then break end
      newest = newest or seq
      local dev_idx = (dev or 0) & 0xFFFF
      if ctl.in_dev < 0 or dev_idx == ctl.in_dev then events[#events + 1] = buf end
      if not last_seq then break end -- first poll: only latch, ignore old history
    end
    if newest then
      if last_seq then
        for i = #events, 1, -1 do
          local buf = events[i]
          if #buf >= 3 then ctl_handle(buf:byte(1), buf:byte(2), buf:byte(3)) end
        end
      end
      last_seq = newest
    end
  end

  local function nearest_palette_index(col)
    local r, g, b = (col >> 24) & 0xFF, (col >> 16) & 0xFF, (col >> 8) & 0xFF
    local best, bd = 1, math.huge
    for i, pc in ipairs(A.PALETTE) do
      local pr, pg, pb = (pc >> 24) & 0xFF, (pc >> 16) & 0xFF, (pc >> 8) & 0xFF
      local d = (r - pr) ^ 2 + (g - pg) ^ 2 + (b - pb) ^ 2
      if d < bd then best, bd = i, d end
    end
    return best
  end

  local function send(key, status, num, val)
    local e = leds[key]
    if e and e[1] == status and e[2] == num and e[3] == val then return end
    leds[key] = { status, num, val }
    reaper.SendMIDIMessageToHardware(A.state.ctl.out_dev, string.char(status, num, val))
  end

  -- returns value, channel (0 = static, 1 = flash, 2 = pulse; the Launchpad's convention)
  local function cell_led(ci, s)
    local st = A.state
    local col = st.columns[ci]
    if not col or s > #st.scenes then return 0, 0 end
    local clip = col.slots[s]
    local pend = col._pending
    local playing = col._play and col._play.slot == s
    local queued = pend and pend.action == 'launch' and pend.slot == s and not pend.follow
    local stopping = pend and pend.action == 'stop' and playing and not pend.follow
    local lp = st.ctl.layout == 1
    if not clip then return 0, 0 end
    if queued or stopping then return lp and LP_PLAYING or 2, lp and 1 or 0 end
    if playing then return lp and LP_PLAYING or 1, lp and 2 or 0 end
    if lp then return LP_COLORS[nearest_palette_index(clip.color or A.PALETTE[1])] or 3, 0 end
    return 5, 0
  end

  -- the light of a side button (row r): scene playing, or track playing
  local function side_led(r)
    local st = A.state
    local lp = st.ctl.layout == 1
    if rows_are_tracks() then
      local col = st.columns[r + 1 + A.ctl_bank_c]
      if not col then return 0 end
      return col._play and (lp and LP_PLAYING or 1) or (lp and LP_SCENE or 0)
    end
    local s = r + 1 + A.ctl_bank_s
    if s > #st.scenes then return 0 end
    for _, col in ipairs(st.columns) do
      if col._play and col._play.slot == s then return lp and LP_PLAYING or 1 end
    end
    return lp and LP_SCENE or 0
  end

  function A.ctl_update_leds()
    local ctl = A.state.ctl
    if not ctl.enabled or ctl.out_dev < 0 then return end
    A.ctl_clamp_bank()
    local lp = ctl.layout == 1
    for r = 0, ROWS - 1 do
      for c = 0, COLS - 1 do
        local val, ch = cell_led(pad_cell(r, c))
        local num
        if lp then num = (8 - r) * 10 + c + 1
        else
          local row = (ctl.layout == 3) and (ROWS - 1 - r) or r
          num = (ctl.base or 0) + row * COLS + c
        end
        if num <= 127 then send('p' .. num, 0x90 | ch, num, val) end
      end
      local side = side_led(r)
      if lp then
        send('s' .. r, 0xB0, (8 - r) * 10 + 9, side)
      else
        local row = (ctl.layout == 3) and (ROWS - 1 - r) or r
        local num = (ctl.base or 0) + ROWS * COLS + row
        if num <= 127 then send('s' .. r, 0x90, num, side) end
      end
    end
  end

  function A.ctl_clear_leds()
    local st = A.state
    if st and st.ctl and st.ctl.out_dev >= 0 then
      for _, e in pairs(leds) do
        local base_status = ((e[1] & 0xF0) == 0xB0) and 0xB0 or 0x90
        reaper.SendMIDIMessageToHardware(st.ctl.out_dev, string.char(base_status, e[2], 0))
      end
    end
    leds = {}
  end

  function A.ctl_refresh_leds() leds = {} end

  -- Programmer mode on (true) or off for the chosen Launchpad model
  function A.ctl_programmer_mode(on)
    local ctl = A.state.ctl
    local model = A.LAUNCHPADS[ctl.model or 1]
    if ctl.layout ~= 1 or ctl.out_dev < 0 or not model or not model.id then return end
    reaper.SendMIDIMessageToHardware(ctl.out_dev,
      string.char(0xF0, 0x00, 0x20, 0x29, 0x02, model.id, 0x0E, on and 1 or 0, 0xF7))
    leds = {}
  end

  -- the part of the grid the controller covers: first track, first scene, tracks, scenes
  function A.ctl_area()
    local st = A.state
    A.ctl_clamp_bank()
    local nt = rows_are_tracks() and ROWS or COLS
    local ns = rows_are_tracks() and COLS or ROWS
    local c1, s1 = A.ctl_bank_c + 1, A.ctl_bank_s + 1
    return c1, s1, math.min(#st.columns, A.ctl_bank_c + nt), math.min(#st.scenes, A.ctl_bank_s + ns)
  end
end
