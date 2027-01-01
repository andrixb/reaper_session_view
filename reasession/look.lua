-- Colours. When ReaPertino is installed, they come from its panels (Scripts/ReaPertino/panels/look.lua),
-- so the grid looks like the rest of REAPER in either of its looks, Dark 13 or Classic. Without
-- ReaPertino the same Dark 13 values below are used.
return function(A)
  local U = A.util
  local rgba = U.rgba

  -- ReaPertino Dark 13 values, used when its look file cannot be read
  local FALLBACK = {
    panel = { 38, 38, 38 }, head = { 38, 38, 38 }, card = { 26, 27, 28 }, line = { 18, 18, 18 },
    row = { 39, 40, 42 }, off = { 41, 41, 42 }, b_card = { 48, 48, 49 }, group = { 52, 52, 52 },
    field = { 15, 15, 16 }, well = { 22, 22, 22 }, button = { 55, 55, 55 }, stripe = { 77, 77, 77 },
    dash = { 92, 92, 92 }, text = { 240, 240, 240 }, dim = { 160, 160, 162 }, faint = { 138, 138, 140 },
    empty_text = { 112, 112, 112 }, accent = { 61, 139, 232 }, select = { 0, 88, 160 },
    green = { 0, 213, 68 }, meter = { 0, 205, 66 }, hot = { 247, 204, 38 }, clip = { 255, 74, 66 },
    rec = { 224, 48, 44 }, mute = { 28, 140, 214 }, solo = { 214, 190, 30 }, input = { 230, 130, 30 },
    top = { 255, 140, 0 }, yellow = { 254, 212, 0 }, lo_audio = { 48, 108, 190 }, lo_midi = { 77, 160, 66 },
    edge = { 0, 0, 0 }, title = { 224, 224, 224 }, sub = { 157, 157, 157 },
  }

  -- clip colours: Logic's region hues, the first two are its audio blue and MIDI green
  A.PALETTE = {
    0x306CBEFF, 0x4DA042FF, 0xE8615AFF, 0xF0924AFF, 0xE9C04CFF, 0xB5DE5EFF, 0x4DC9A0FF, 0x5ED6E0FF,
    0x5AA9EEFF, 0x6E7FE8FF, 0x9B78E6FF, 0xD67BDCFF, 0xEC7FAEFF, 0xC9A27EFF, 0xA8B2BBFF, 0xEDEDEDFF,
  }

  function A.load_look()
    local path = reaper.GetResourcePath() .. '/Scripts/ReaPertino/panels/look.lua'
    local look
    if reaper.file_exists(path) then
      local ok, res = pcall(dofile, path)
      if ok and type(res) == 'table' and type(res.colour) == 'table' then look = res end
    end
    A.look_name = look and ('ReaPertino ' .. (look.variant == 'dark13' and 'Dark 13' or 'Classic')) or 'Built-in'
    local src = look and look.colour or {}
    local function g(name, a)
      local v = src[name] or FALLBACK[name] or { 255, 0, 255 }
      return rgba(v[1], v[2], v[3], a)
    end

    local C = {
      bg        = g('panel'),
      grid_bg   = g('card'),
      head      = g('head'),
      head_hov  = g('group'),
      line      = g('line'),
      slot      = g('off'),
      slot_hov  = g('b_card'),
      field     = g('field'),
      well      = g('well'),
      button    = g('button'),
      button_hov = g('stripe'),
      button_act = g('dash'),
      text      = g('text'),
      text_dim  = g('dim'),
      text_faint = g('empty_text'),
      text_dark = 0x161616FF,
      title     = g('title'),
      accent    = g('accent'),
      select    = g('select'),
      sel       = g('text'),
      play      = g('green'),
      queued    = g('yellow'),
      stop      = g('dim'),
      rec       = g('rec'),
      missing   = g('clip'),
      mute      = g('mute'),
      solo      = g('solo'),
      input     = g('input'),
      ctl_box   = g('top'),
      audio     = g('lo_audio'),
      midi      = g('lo_midi'),
      meter_lo  = g('meter'),
      meter_mid = g('hot'),
      meter_hi  = g('clip'),
    }
    C.rec_bg = U.shade(C.rec, 0.42)
    C.popup = U.alpha(U.shade(C.bg, 1.12), 0.98)
    A.C = C
    A.PALETTE[1], A.PALETTE[2] = C.audio, C.midi
    return C
  end
end
