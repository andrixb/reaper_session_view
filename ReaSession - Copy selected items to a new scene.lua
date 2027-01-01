-- @noindex
-- ReaSession: the selected items of the arrangement become a new scene, one cell per track (Logic's
-- "Copy to Live Loops Scene", Cmd+Home). Tracks without a row in the grid get one. Starts
-- ReaSession when it is not running.
local EXT = 'ReaSession'
if reaper.CountSelectedMediaItems(0) == 0 then
  reaper.MB('Select items in the arrangement first.', 'ReaSession', 0)
  return
end
reaper.SetExtState(EXT, 'request', 'copy_selection', false)
local alive = tonumber(reaper.GetExtState(EXT, 'alive') or '')
if not (alive and reaper.time_precise() - alive < 1.0) then
  local here = debug.getinfo(1, 'S').source:match('^@(.*[/\\])')
  local id = reaper.AddRemoveReaScript(true, 0, here .. 'ReaSession.lua', true)
  if id and id ~= 0 then reaper.Main_OnCommand(id, 0) end
end
