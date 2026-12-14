local function inner(t)
	return t.field.missing
end
local function outer()
	return inner({})
end
outer()
