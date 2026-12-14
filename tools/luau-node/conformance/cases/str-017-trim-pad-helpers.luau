local function trim(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
local function padLeft(s, n, c) return (c or " "):rep(math.max(0, n - #s)) .. s end
local function padRight(s, n) return s .. (" "):rep(math.max(0, n - #s)) end
print("[" .. trim("  hi there \t\n") .. "]")
print(padLeft("7", 3, "0"), padLeft("1234", 3, "0"), "[" .. padRight("ab", 4) .. "]")
print(("title case words"):gsub("(%a)(%w*)", function(a, b) return a:upper() .. b end))
