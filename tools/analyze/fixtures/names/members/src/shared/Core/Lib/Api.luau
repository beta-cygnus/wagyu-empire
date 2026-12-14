local Api = {}
Api.LIMIT = 3
function Api.add(a: number, b: number): number return a + b end
function Api:scale(x: number): number return x end
function Api.log(fmt: string, ...: any) print(fmt, ...) end
local function helper(a, b, c) return a end
Api.helper = helper
return Api
