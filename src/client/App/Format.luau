--!strict
-- Format (G9b): app.Format — Core/Lib/Format honouring the numberFormat setting (design/specs/G9b_App.md §8.4).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local LibFormat = require(Shared:WaitForChild("Core"):WaitForChild("Lib"):WaitForChild("Format"))

local AppLogic = require(script.Parent.AppLogic)

local Format = {}

-- `isFull` returns true when the player chose the full number format.
function Format.new(isFull: () -> boolean): any
	local api = {}

	function api.yen(n: number): string
		if isFull() then
			return LibFormat.yenFull(n)
		end
		return LibFormat.yen(n)
	end

	function api.compact(n: number): string
		if isFull() then
			return AppLogic.fullNumber(n)
		end
		return LibFormat.compact(n)
	end

	function api.signed(n: number): string
		if isFull() then
			return AppLogic.fullSigned(n)
		end
		return LibFormat.signed(n)
	end

	function api.number(n: number): string
		return LibFormat.number(n)
	end

	function api.duration(seconds: number): string
		return LibFormat.duration(seconds)
	end

	function api.percent(x: number, decimals: number?): string
		return LibFormat.percent(x, decimals)
	end

	function api.kg(n: number): string
		return LibFormat.kg(n)
	end

	-- Text safe to show on the real engine (no missing-glyph boxes): AppLogic.safeText (§8.4).
	function api.safeText(text: string): string
		return AppLogic.safeText(text)
	end

	return api
end

return Format
