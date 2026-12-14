local parts = {}
for i = 0, 255 do parts[#parts + 1] = string.char(i) end
local all = table.concat(parts)
print(#all, all:byte(1), all:byte(256), all:byte(-1), all:sub(66, 68))
local s = ""
for i = 1, 1000 do s = s .. string.char(128 + i % 128) end
print(#s, s:byte(1), s:byte(1000))
local acc = {}
for i = 1, 10000 do acc[i] = i end
local big = table.concat(acc, ",")
print(#big, big:sub(1, 10), big:sub(-11))
print(string.rep("\255", 3) == "\255\255\255", #string.rep("ab", 5000))
local count = 0
for _ in string.gmatch(all, "[\128-\255]") do count += 1 end
print(count)
print(#(all .. all), (all .. "x"):byte(257))
