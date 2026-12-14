export type Config = {name: string, level: number}
local Module = {}
local defaults: Config = {name = "default", level = 1}
function Module.make(overrides: {name: string?, level: number?}?): Config
  local cfg: Config = {name = defaults.name, level = defaults.level}
  if overrides then
    if overrides.name then cfg.name = overrides.name end
    if overrides.level then cfg.level = overrides.level end
  end
  return cfg
end
local a, b = Module.make(), Module.make({level = 5})
print(a.name, a.level, b.name, b.level)
