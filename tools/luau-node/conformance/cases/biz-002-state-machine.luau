local transitions = {
  idle = {start = "running"},
  running = {pause = "paused", stop = "idle"},
  paused = {resume = "running", stop = "idle"},
}
local state = "idle"
local function fire(ev)
  local nxt = transitions[state][ev]
  if not nxt then return false end
  state = nxt
  return true
end
print(fire("start"), state)
print(fire("start"), state)
print(fire("pause"), state)
print(fire("resume"), fire("stop"), state)
