--!strict
local Util = {}
Util.VERSION = 1
function Util.sum(a: number, b: number): number
	return a + b
end
function Util.pack(...: any): { any }
	return { ... }
end
function Util:describe(x: any): string
	return tostring(x)
end
return Util
