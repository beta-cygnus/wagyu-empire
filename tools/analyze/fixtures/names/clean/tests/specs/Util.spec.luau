local Util = require("../../src/shared/Core/Util")
local Probe = require("../../src/shared/Core/Mods")
return function(T: any)
	T.it("sums", function()
		T.expect(Util.sum(1, 2)).toBe(3)
		if type((Probe :: any).missing) == "function" then
			(Probe :: any).missing()
		end
		Util.extra = 5 -- monkeypatch: makes Util.extra known
		print(Util.extra)
	end)
end
