local t = os.time() + math.random()
task.wait(1)
return { t = t, part = Instance.new("Part") }
