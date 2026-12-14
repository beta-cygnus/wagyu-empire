local nan = 0/0
print(nan == nan, nan ~= nan, nan < 1, nan > 1, nan <= nan, nan >= 1)
print((pcall(function() local t = {} t[nan] = 1 end)))
local t = {}
print(t[nan])
