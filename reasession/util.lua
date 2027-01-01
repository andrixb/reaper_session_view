-- Small helpers shared by every module: maths, colours, paths, serialization.
return function(A)
  local U = {}
  A.util = U

  function U.clamp(v, lo, hi)
    if v < lo then return lo elseif v > hi then return hi end
    return v
  end

  function U.basename(path)
    local name = path:match('([^/\\]+)$') or path
    return (name:gsub('%.[^%.]+$', ''))
  end

  function U.extension(path) return (path:match('%.([^%.\\/]+)$') or ''):lower() end

  function U.dirname(path) return path:match('^(.*)[/\\][^/\\]*$') or '' end

  function U.sep() return package.config:sub(1, 1) end

  function U.file_exists(path)
    return path and path ~= '' and reaper.file_exists(path)
  end

  -- copies a file byte for byte; returns true on success
  function U.copy_file(from, to)
    local src = io.open(from, 'rb')
    if not src then return false end
    local dst = io.open(to, 'wb')
    if not dst then src:close() return false end
    while true do
      local block = src:read(1 << 20)
      if not block then break end
      dst:write(block)
    end
    src:close()
    dst:close()
    return true
  end

  -- a path in `folder` named like `name`, with " 2", " 3" ... added when taken
  function U.free_path(folder, name, ext)
    local sep = U.sep()
    local path = folder .. sep .. name .. '.' .. ext
    local n = 2
    while reaper.file_exists(path) do
      path = folder .. sep .. name .. ' ' .. n .. '.' .. ext
      n = n + 1
    end
    return path
  end

  -- colours are 0xRRGGBBAA, as ImGui wants them
  function U.rgba(r, g, b, a) return (r << 24) | (g << 16) | (b << 8) | (a or 255) end

  function U.rgba_from_native(native)
    local r, g, b = reaper.ColorFromNative(native & 0xFFFFFF)
    return U.rgba(r, g, b)
  end

  function U.native_from_rgba(c)
    return reaper.ColorToNative((c >> 24) & 0xFF, (c >> 16) & 0xFF, (c >> 8) & 0xFF) | 0x1000000
  end

  function U.luminance(col)
    local r, g, b = (col >> 24) & 0xFF, (col >> 16) & 0xFF, (col >> 8) & 0xFF
    return (0.299 * r + 0.587 * g + 0.114 * b) / 255
  end

  function U.shade(col, f)
    local clamp = U.clamp
    local r, g, b, a = (col >> 24) & 0xFF, (col >> 16) & 0xFF, (col >> 8) & 0xFF, col & 0xFF
    r, g, b = clamp(math.floor(r * f), 0, 255), clamp(math.floor(g * f), 0, 255), clamp(math.floor(b * f), 0, 255)
    return (r << 24) | (g << 16) | (b << 8) | a
  end

  -- mix two colours, t = 0 gives a, 1 gives b
  function U.mix(a, b, t)
    local function ch(c, s) return (c >> s) & 0xFF end
    local out = 0
    for _, s in ipairs({ 24, 16, 8, 0 }) do
      out = out | (math.floor(ch(a, s) + (ch(b, s) - ch(a, s)) * t + 0.5) << s)
    end
    return out
  end

  function U.alpha(col, a) return (col & 0xFFFFFF00) | math.floor(U.clamp(a, 0, 1) * 255 + 0.5) end

  -- text colour that reads on a background
  function U.ink(bg) return U.luminance(bg) > 0.58 and 0x161616FF or 0xFFFFFFFF end

  function U.blink(rate) return math.floor(reaper.time_precise() * (rate or 4)) % 2 == 0 end

  function U.db_to_lin(db) if db <= -60 then return 0 end return 10 ^ (db / 20) end
  function U.lin_to_db(v) if v <= 0.000001 then return -60 end return math.max(-60, 20 * math.log(v, 10)) end

  ------------------------------------------------------------------------------
  -- Serialization (runtime keys starting with "_" are never saved)
  ------------------------------------------------------------------------------
  local function serialize(v)
    local t = type(v)
    if t == 'number' then
      if v ~= v or v == math.huge or v == -math.huge then return '0' end
      if math.type(v) == 'integer' then return tostring(v) end
      return string.format('%.17g', v)
    elseif t == 'string' then return string.format('%q', v)
    elseif t == 'boolean' then return tostring(v)
    elseif t == 'table' then
      local parts = {}
      for k, val in pairs(v) do
        local vt = type(val)
        if vt == 'number' or vt == 'string' or vt == 'boolean' or vt == 'table' then
          if type(k) == 'number' then
            parts[#parts + 1] = '[' .. serialize(k) .. ']=' .. serialize(val)
          elseif type(k) == 'string' and k:sub(1, 1) ~= '_' then
            parts[#parts + 1] = '[' .. string.format('%q', k) .. ']=' .. serialize(val)
          end
        end
      end
      table.sort(parts) -- stable text, so equal states compare equal
      return '{' .. table.concat(parts, ',') .. '}'
    end
    return 'nil'
  end
  U.serialize = serialize

  function U.deserialize(s)
    if not s or s == '' then return nil end
    local f = load('return ' .. s, 'state', 't', {})
    if not f then return nil end
    local ok, res = pcall(f)
    if ok and type(res) == 'table' then return res end
  end

  function U.copy_clip(c)
    local n = {}
    for k, v in pairs(c) do
      if type(k) ~= 'string' or k:sub(1, 1) ~= '_' then n[k] = v end
    end
    return n
  end

  function U.key(ci, s) return ci .. ':' .. s end
  function U.unkey(k)
    local a, b = k:match('^(%d+):(%d+)$')
    return tonumber(a), tonumber(b)
  end
end
