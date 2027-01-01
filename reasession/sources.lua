-- Clip sources: audio files (whole or a section), MIDI files, peaks for the waveforms, reading
-- MIDI files for the note pictures, and bringing files and timeline items into slots.
return function(A)
  local U = A.util
  local clamp = U.clamp

  function A.trash_source(clip)
    if not clip then return end
    for _, key in ipairs({ '_src', '_peak_src' }) do
      if clip[key] then
        A.src_trash[#A.src_trash + 1] = { src = clip[key], t = reaper.time_precise() }
        clip[key] = nil
      end
    end
    clip._peaks, clip._peak_state = nil, nil
  end

  function A.gc_sources()
    local now = reaper.time_precise()
    local trash = A.src_trash
    for i = #trash, 1, -1 do
      if now - trash[i].t > 2 then
        reaper.PCM_Source_Destroy(trash[i].src)
        table.remove(trash, i)
      end
    end
  end

  function A.qn_per_bar(t)
    local num, denom = reaper.TimeMap_GetTimeSigAtTime(0, t or reaper.GetCursorPosition())
    if not num or num <= 0 then num, denom = 4, 4 end
    return num * 4 / denom
  end

  local function source_length(src)
    local len, is_qn = reaper.GetMediaSourceLength(src)
    return len or 0, is_qn
  end

  local function is_midi_file(path)
    local ext = U.extension(path)
    return ext == 'mid' or ext == 'midi' or ext == 'smf'
  end
  A.is_midi_file = is_midi_file

  function A.clip_has_section(clip)
    return not clip.midi and ((clip.start or 0) > 0 or (clip.length or 0) > 0 or clip.reverse)
  end

  -- A fresh PCM source for the clip: the file, or a section of it (start / length / reverse).
  -- Returns source, length in seconds (or in quarter notes for MIDI), file length, is_qn.
  -- The caller owns the returned source (a section owns its inner file source).
  function A.make_source(clip)
    if not clip.file or not reaper.file_exists(clip.file) then return nil end
    local file_src = reaper.PCM_Source_CreateFromFile(clip.file)
    if not file_src then return nil end
    local flen, is_qn = source_length(file_src)
    if is_qn then return file_src, flen, flen, true end
    if A.clip_has_section(clip) and reaper.CF_PCM_Source_SetSectionInfo then
      local start = clamp(clip.start or 0, 0, math.max(0, flen - 0.01))
      local len = (clip.length or 0) > 0 and math.min(clip.length, flen - start) or (flen - start)
      local sec = reaper.PCM_Source_CreateFromType('SECTION')
      if sec and reaper.CF_PCM_Source_SetSectionInfo(sec, file_src, start, len, clip.reverse and true or false) then
        return sec, len, flen, false
      end
      if sec then reaper.PCM_Source_Destroy(sec) end
    end
    return file_src, flen, flen, false
  end

  function A.ensure_source(clip)
    if clip._src then return clip._src end
    if clip._missing then return nil end
    local src, len, flen, is_qn = A.make_source(clip)
    if not src then clip._missing = true return nil end
    clip._src = src
    if is_qn then
      clip.midi = true
      clip._len_qn, clip._len, clip._file_len = len, nil, nil
    else
      clip._len, clip._file_len = len, flen
    end
    return src
  end

  -- length of one pass in seconds at the current tempo
  function A.clip_len(clip)
    if not clip._src then A.ensure_source(clip) end
    if clip._len_qn then return clip._len_qn * 60 / reaper.Master_GetTempo() end
    return clip._len or 0
  end

  function A.clip_rate(clip)
    if clip.midi then return 1 end
    if clip.warp and clip.bpm and clip.bpm > 0 then return reaper.Master_GetTempo() / clip.bpm end
    return 1
  end

  -- seconds one pass takes on the timeline
  function A.clip_play_seconds(clip)
    local r = A.clip_rate(clip)
    local len = A.clip_len(clip)
    return r > 0 and len / r or len
  end

  function A.clip_bars(clip)
    return A.clip_play_seconds(clip) * reaper.Master_GetTempo() / 60 / A.qn_per_bar()
  end

  -- The clip's own tempo: from the file name ("... 124bpm ...") or by assuming it is a
  -- power-of-two number of bars close to the project tempo.
  function A.guess_bpm(len, name)
    local from_name = tonumber(name:match('(%d%d%d?%.?%d*)%s*[Bb][Pp][Mm]') or '')
    if from_name and from_name >= 40 and from_name <= 300 then return from_name, true end
    local proj_bpm = reaper.Master_GetTempo()
    if len <= 0 then return proj_bpm, false end
    local best, best_d
    for _, bars in ipairs({ 0.25, 0.5, 1, 2, 4, 8, 16, 32, 64 }) do
      local bpm = bars * A.qn_per_bar() * 60 / len
      local d = math.abs(math.log(bpm / proj_bpm))
      if not best_d or d < best_d then best, best_d = bpm, d end
    end
    return best, best_d < 0.2
  end

  -- fills in what clips saved by older versions do not have
  function A.normalize_clip(clip)
    clip.gain = clip.gain or 1
    clip.start, clip.length, clip.pitch = clip.start or 0, clip.length or 0, clip.pitch or 0
    clip.mode, clip.quant, clip.follow = clip.mode or 1, clip.quant or 0, clip.follow or 1
    clip.follow_bars = clip.follow_bars or 1
    clip.color = clip.color or A.PALETTE[1]
    if clip.midi == nil and clip.file then clip.midi = is_midi_file(clip.file) end
    return clip
  end

  -- opts: name, color, start, length (section in seconds of the file)
  function A.new_clip(file, opts)
    opts = opts or {}
    local clip = { file = file, name = opts.name or U.basename(file), gain = 1.0,
                   start = opts.start or 0, length = opts.length or 0, reverse = false, pitch = 0,
                   mode = 1, quant = 0, follow = 1 }
    clip.midi = is_midi_file(file)
    A.ensure_source(clip)
    clip.color = opts.color or (clip.midi and A.PALETTE[2] or A.PALETTE[1])
    if clip.midi then
      clip.loop, clip.warp = true, false
      clip.bpm = reaper.Master_GetTempo()
      clip.follow_bars = math.max(1, math.floor((clip._len_qn or 4) / A.qn_per_bar() + 0.5))
      return clip
    end
    local len = clip._len or 0
    local bpm, confident = A.guess_bpm(len, clip.name)
    local bar_secs = A.qn_per_bar() * 60 / reaper.Master_GetTempo()
    clip.bpm = math.floor(bpm * 100 + 0.5) / 100
    -- loops (about a bar or more, with a plausible tempo) loop and warp, short sounds are one-shots
    local looks_like_loop = confident and len >= bar_secs * 0.45
    if opts.loop ~= nil then looks_like_loop = opts.loop end
    clip.loop = looks_like_loop
    clip.warp = looks_like_loop
    local bars = clip.warp and (len * clip.bpm / 60 / A.qn_per_bar()) or (len / bar_secs)
    clip.follow_bars = math.max(1, math.floor(bars + 0.5))
    return clip
  end

  ------------------------------------------------------------------------------
  -- Peaks: one set per clip for the whole file, built in the background
  ------------------------------------------------------------------------------
  local PEAK_RES = 1024
  A.peak_budget = 0 -- new peak sources that may be opened in this frame

  function A.clip_peaks(clip)
    if clip._peaks then return clip._peaks end
    if clip.midi then return nil end
    if not clip._peak_src then
      if A.peak_budget <= 0 then return nil end
      if not clip.file or not reaper.file_exists(clip.file) then return nil end
      A.peak_budget = A.peak_budget - 1
      clip._peak_src = reaper.PCM_Source_CreateFromFile(clip.file)
      if not clip._peak_src then return nil end
      clip._peak_state = (reaper.PCM_Source_BuildPeaks(clip._peak_src, 0) ~= 0) and 'building' or 'ready'
    end
    local ps = clip._peak_src
    if clip._peak_state == 'building' then
      if reaper.PCM_Source_BuildPeaks(ps, 1) ~= 0 then return nil end
      reaper.PCM_Source_BuildPeaks(ps, 2)
      clip._peak_state = 'ready'
    end
    local flen = source_length(ps)
    if flen <= 0 then return nil end
    local nch = math.max(1, math.min(2, reaper.GetMediaSourceNumChannels(ps)))
    local n = PEAK_RES
    local buf = reaper.new_array(n * nch * 2)
    local rv = reaper.PCM_Source_GetPeaks(ps, n / flen, 0, nch, n, 0, buf)
    local cnt = math.floor(rv or 0) & 0xFFFFF
    local t = buf.table()
    local mx, mn = {}, {}
    for i = 0, cnt - 1 do
      local hi, lo = 0, 0
      for ch = 1, nch do
        local a = t[i * nch + ch] or 0
        local b = t[n * nch + i * nch + ch] or 0
        if a > hi then hi = a end
        if b < lo then lo = b end
      end
      mx[i + 1], mn[i + 1] = hi, lo
    end
    clip._peaks = { n = cnt, max = mx, min = mn, flen = flen }
    -- the source was only needed for the peaks
    A.src_trash[#A.src_trash + 1] = { src = ps, t = reaper.time_precise() }
    clip._peak_src = nil
    return clip._peaks
  end

  ------------------------------------------------------------------------------
  -- MIDI files: events for the MIDI editor, notes for the pictures in the cells
  ------------------------------------------------------------------------------
  -- Returns { ppq, len (ticks), events = { {tick, msg}, ... } } or nil.
  function A.read_midi(path)
    local f = io.open(path, 'rb')
    if not f then return nil end
    local data = f:read('a')
    f:close()
    if data:sub(1, 4) ~= 'MThd' then return nil end
    local pos = 9
    local _, ntrk, div = string.unpack('>I2I2I2', data, pos)
    if div & 0x8000 ~= 0 then return nil end -- SMPTE time, not used by REAPER exports
    pos = 9 + string.unpack('>I4', data, 5) -- tracks follow the header chunk
    local events, last = {}, 0
    local order = 0
    for _ = 1, ntrk do
      if data:sub(pos, pos + 3) ~= 'MTrk' then break end
      local tlen = string.unpack('>I4', data, pos + 4)
      local p, stop = pos + 8, pos + 8 + tlen
      local tick, running = 0, nil
      local function vlq()
        local v = 0
        repeat
          local b = data:byte(p) or 0
          p = p + 1
          v = (v << 7) | (b & 0x7F)
        until b < 0x80 or p > stop
        return v
      end
      while p < stop do
        tick = tick + vlq()
        local st = data:byte(p)
        if not st then break end
        if st >= 0x80 then p = p + 1 else st = running end
        if not st then break end
        if st == 0xFF then
          local typ = data:byte(p)
          p = p + 1
          local len = vlq()
          p = p + len
          if typ == 0x2F then break end
        elseif st == 0xF0 or st == 0xF7 then
          local len = vlq()
          order = order + 1
          events[#events + 1] = { tick, '\xF0' .. data:sub(p, p + len - 1), order }
          p = p + len
        else
          running = st
          local n = ((st & 0xF0) == 0xC0 or (st & 0xF0) == 0xD0) and 1 or 2
          order = order + 1
          events[#events + 1] = { tick, string.char(st) .. data:sub(p, p + n - 1), order }
          p = p + n
        end
      end
      if tick > last then last = tick end
      pos = stop
    end
    table.sort(events, function(a, b) if a[1] ~= b[1] then return a[1] < b[1] end return a[3] < b[3] end)
    return { ppq = div, len = last, events = events }
  end

  -- notes of a MIDI clip: { len = quarter notes, lo, hi, list = { {start, end, pitch}, ... } }
  function A.clip_notes(clip)
    if clip._notes ~= nil then return clip._notes or nil end
    local m = clip.file and A.read_midi(clip.file)
    if not m then clip._notes = false return nil end
    local open, list, lo, hi = {}, {}, 127, 0
    for _, e in ipairs(m.events) do
      local st, d1, d2 = e[2]:byte(1, 3)
      local typ = st & 0xF0
      local k = (st & 0x0F) * 128 + (d1 or 0)
      if typ == 0x90 and (d2 or 0) > 0 then
        open[k] = e[1]
      elseif (typ == 0x80 or typ == 0x90) and open[k] then
        list[#list + 1] = { open[k] / m.ppq, e[1] / m.ppq, d1 }
        if d1 < lo then lo = d1 end
        if d1 > hi then hi = d1 end
        open[k] = nil
      end
    end
    clip._notes = { len = math.max(m.len / m.ppq, clip._len_qn or 0), lo = lo, hi = hi, list = list }
    return clip._notes
  end

  ------------------------------------------------------------------------------
  -- Bringing media in
  ------------------------------------------------------------------------------
  function A.media_folder()
    local path = reaper.GetProjectPathEx(0)
    if path and path ~= '' then
      reaper.RecursiveCreateDirectory(path, 0)
      return path
    end
    return reaper.GetResourcePath()
  end

  -- With "Copy imported files into the project", a file from elsewhere is copied first.
  function A.import_path(file)
    if not A.prefs.copy_media then return file end
    local folder = A.media_folder()
    if file:sub(1, #folder) == folder then return file end
    local target = U.free_path(folder, U.basename(file), U.extension(file))
    if U.copy_file(file, target) then return target end
    return file
  end

  -- colour for a new clip in a column: the track's, or Logic's audio blue / MIDI green
  function A.default_clip_colour(col, midi)
    if A.prefs.track_colour then
      local tc = A.track_colour(A.column_track(col))
      if tc then return tc end
    end
    return midi and A.PALETTE[2] or A.PALETTE[1]
  end

  function A.load_files_into(ci, s, files)
    local col = A.state.columns[ci]
    for i, fn in ipairs(files) do
      local target = s + i - 1
      A.ensure_scenes(target)
      local path = A.import_path(fn)
      A.set_clip(ci, target, A.new_clip(path, { color = A.default_clip_colour(col, is_midi_file(path)) }))
    end
  end

  function A.browse_file_into(ci, s)
    local ok, fn = reaper.GetUserFileNameForRead('', 'Load clip', '')
    if ok and fn ~= '' then A.load_files_into(ci, s, { fn }) end
  end

  -- A clip made from a timeline item: audio keeps the item's part of the file (and its rate),
  -- MIDI is written to a file in the project's media folder.
  function A.clip_from_item(item, col)
    local take = reaper.GetActiveTake(item)
    if not take then return nil, 'The item has no take.' end
    local _, take_name = reaper.GetSetMediaItemTakeInfo_String(take, 'P_NAME', '', false)
    local name = take_name ~= '' and U.basename(take_name) or nil
    local item_col = reaper.GetDisplayedMediaItemColor(item)
    local colour = (item_col ~= 0 and U.rgba_from_native(item_col)) or nil
    if reaper.TakeIsMIDI(take) then
      if not reaper.CF_ExportMediaSource then return nil, 'Needs a newer SWS to take MIDI items.' end
      local path = U.free_path(A.media_folder(), name or 'MIDI clip', 'mid')
      local src = reaper.GetMediaItemTake_Source(take)
      if not reaper.CF_ExportMediaSource(src, path) then return nil, 'Could not write the MIDI file.' end
      local clip = A.new_clip(path, { name = name or 'MIDI', color = colour or A.default_clip_colour(col, true) })
      return clip
    end
    local src = reaper.GetMediaItemTake_Source(take)
    local nested = false -- a section or reversed source: take the whole file
    while reaper.GetMediaSourceParent(src) do
      nested = true
      src = reaper.GetMediaSourceParent(src)
    end
    local fn = reaper.GetMediaSourceFileName(src)
    if not fn or fn == '' then return nil, 'That item has no source file.' end
    local rate = reaper.GetMediaItemTakeInfo_Value(take, 'D_PLAYRATE')
    local offs = reaper.GetMediaItemTakeInfo_Value(take, 'D_STARTOFFS')
    local ilen = reaper.GetMediaItemInfo_Value(item, 'D_LENGTH')
    local flen = source_length(src)
    local start = nested and 0 or math.max(0, offs)
    local length = nested and flen or math.min(ilen * rate, math.max(0.01, flen - start))
    local whole = start < 0.001 and math.abs(length - flen) < 0.005
    local clip = A.new_clip(A.import_path(fn), {
      name = name, color = colour or A.default_clip_colour(col, false),
      start = whole and 0 or start, length = whole and 0 or length,
    })
    if rate ~= 1 then
      -- a stretched item tells the clip's tempo: it played in time at rate x
      clip.bpm = math.floor(reaper.Master_GetTempo() / rate * 100 + 0.5) / 100
      clip.loop, clip.warp = true, true
      clip.follow_bars = math.max(1, math.floor(A.clip_bars(clip) + 0.5))
    end
    return clip
  end

  function A.import_selected_item(ci, s)
    local item = reaper.GetSelectedMediaItem(0, 0)
    if not item then reaper.MB('Select an item in the arrangement first.', A.name, 0) return end
    local clip, err = A.clip_from_item(item, A.state.columns[ci])
    if not clip then reaper.MB(err, A.name, 0) return end
    A.set_clip(ci, s, clip)
  end
end
