-- @noindex
-- ReaSession: show or hide the grid (Logic's "L"). Starts ReaSession when it is not running. Hiding
-- keeps playing cells going. Bind it to a key or put it on a toolbar: its button shows the state.
local EXT = 'ReaSession'
local _, _, _, command_id = reaper.get_action_context()
reaper.SetExtState(EXT, 'toggle_cmd', tostring(command_id), false)
local alive = tonumber(reaper.GetExtState(EXT, 'alive') or '')
if alive and reaper.time_precise() - alive < 1.0 then
  reaper.SetExtState(EXT, 'request', 'toggle', false)
else
  local here = debug.getinfo(1, 'S').source:match('^@(.*[/\\])')
  local id = reaper.AddRemoveReaScript(true, 0, here .. 'ReaSession.lua', true)
  if id and id ~= 0 then reaper.Main_OnCommand(id, 0) end
end
