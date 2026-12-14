--!strict
local TestKit = require("../TestKit")
local Helpers = require("../Helpers")
local Settings = require("../../src/shared/Core/Systems/Settings")
local Util = require("../../src/shared/Core/Util")

return function(T: TestKit.T)
	local expect = T.expect

	local function defs(): any
		local list = {
			{ id = "musicVolume", kind = "slider", default = 0.5, min = 0, max = 1, step = 0.05 },
			{ id = "uiScale", kind = "slider", default = 1, min = 0.8, max = 1.3, step = 0.05 },
			{ id = "numberFormat", kind = "choice", default = "compact", options = { { id = "compact" }, { id = "full" } } },
			{ id = "reducedMotion", kind = "toggle", default = false },
			{ id = "legacyBool", kind = "bool", default = true },
			{ id = "legacyEnum", kind = "enum", default = "a", options = { "a", "b" } },
			{ id = "legacyNumber", kind = "number", default = 3, min = 1, max = 5 },
		}
		local byId = {}
		for _, d in list do
			byId[d.id] = d
		end
		return { list = list, byId = byId }
	end

	local DEFAULTS = {
		musicVolume = 0.5,
		uiScale = 1,
		numberFormat = "compact",
		reducedMotion = false,
		legacyBool = true,
		legacyEnum = "a",
		legacyNumber = 3,
	}

	local function newGame(): any
		return Helpers.newGame({ systems = { Settings :: any }, config = { SettingsDefs = defs() } })
	end

	T.describe("Settings init", function()
		T.it("fills every default on a new state", function()
			local game = newGame()
			expect(game.state.settings).toEqual(DEFAULTS)
		end)

		T.it("repairs invalid values, removes unknown keys and keeps valid ones", function()
			local game = newGame()
			game.state.settings = { musicVolume = 7, uiScale = 1.1, junk = 1, numberFormat = "weird", reducedMotion = "yes" }
			game.sim:prepare(game.state, game.now)
			local s = game.state.settings
			expect(s.musicVolume).toBe(0.5)
			expect(s.uiScale).toBeCloseTo(1.1, 1e-9)
			expect(s.numberFormat).toBe("compact")
			expect(s.reducedMotion).toBe(false)
			expect(s.junk).toBeNil()
		end)

		T.it("is idempotent", function()
			local game = newGame()
			game:cmd("Settings.Set", { key = "uiScale", value = 1.2 })
			local before = Util.deepCopy(game.state.settings)
			game.sim:prepare(game.state, game.now)
			game.sim:prepare(game.state, game.now)
			expect(game.state.settings).toEqual(before)
		end)

		T.it("without SettingsDefs only ensures the slice", function()
			local game = Helpers.newGame({ systems = { Settings :: any }, config = {} })
			expect(game.state.settings).toEqual({})
			local ok, code = game:cmd("Settings.Set", { key = "uiScale", value = 1 })
			expect(ok).toBe(false)
			expect(code).toBe("NotFound")
		end)
	end)

	T.describe("Settings.Set", function()
		T.it("snaps sliders to the step grid and returns the stored value", function()
			local game = newGame()
			local ok, result = game:cmd("Settings.Set", { key = "musicVolume", value = 0.73 })
			expect(ok).toBe(true)
			expect(result.key).toBe("musicVolume")
			expect(result.value).toBeCloseTo(0.75, 1e-9)
			expect(game.state.settings.musicVolume).toBeCloseTo(0.75, 1e-9)
			local ok2, r2 = game:cmd("Settings.Set", { key = "uiScale", value = 1.12 })
			expect(ok2).toBe(true)
			expect(r2.value).toBeCloseTo(1.1, 1e-9)
			local ok3, r3 = game:cmd("Settings.Set", { key = "uiScale", value = 1.3 })
			expect(ok3).toBe(true)
			expect(r3.value).toBeCloseTo(1.3, 1e-9)
		end)

		T.it("accepts toggles, choices and the bool / enum / number aliases", function()
			local game = newGame()
			expect((game:cmd("Settings.Set", { key = "reducedMotion", value = true }))).toBe(true)
			expect((game:cmd("Settings.Set", { key = "numberFormat", value = "full" }))).toBe(true)
			expect((game:cmd("Settings.Set", { key = "legacyBool", value = false }))).toBe(true)
			expect((game:cmd("Settings.Set", { key = "legacyEnum", value = "b" }))).toBe(true)
			expect((game:cmd("Settings.Set", { key = "legacyNumber", value = 4.5 }))).toBe(true)
			local s = game.state.settings
			expect(s.reducedMotion).toBe(true)
			expect(s.numberFormat).toBe("full")
			expect(s.legacyBool).toBe(false)
			expect(s.legacyEnum).toBe("b")
			expect(s.legacyNumber).toBe(4.5)
		end)

		T.it("rejects malformed args with BadArgs", function()
			local game = newGame()
			local bad: { any } = { nil, "x", 5, {}, { key = 5 }, { key = "" }, { key = string.rep("k", 65) } }
			for i = 1, 7 do
				local ok, code = game:cmd("Settings.Set", bad[i])
				expect(ok).toBe(false)
				expect(code).toBe("BadArgs")
			end
		end)

		T.it("rejects unknown keys with NotFound", function()
			local game = newGame()
			local ok, code = game:cmd("Settings.Set", { key = "nope", value = 1 })
			expect(ok).toBe(false)
			expect(code).toBe("NotFound")
		end)

		T.it("rejects invalid values with Invalid and changes nothing", function()
			local game = newGame()
			local before = Util.deepCopy(game.state)
			local cases: { any } = {
				{ key = "musicVolume", value = 0 / 0 },
				{ key = "musicVolume", value = 1.5 },
				{ key = "musicVolume", value = -0.1 },
				{ key = "musicVolume", value = math.huge },
				{ key = "musicVolume", value = "0.5" },
				{ key = "musicVolume" },
				{ key = "reducedMotion", value = 1 },
				{ key = "numberFormat", value = "weird" },
				{ key = "numberFormat", value = true },
				{ key = "legacyEnum", value = "c" },
				{ key = "legacyNumber", value = 9 },
			}
			for _, args in cases do
				local ok, code = game:cmd("Settings.Set", args)
				expect(ok).toBe(false)
				expect(code).toBe("Invalid")
			end
			expect(game.state).toEqual(before)
		end)

		T.it("is a client command (no server flag needed)", function()
			local game = newGame()
			local ok = game.sim:command(game.state, "Settings.Set", { key = "reducedMotion", value = true }, game.now, { server = false })
			expect(ok).toBe(true)
		end)

		T.it("survives a Legacy reset", function()
			local game = newGame()
			game:cmd("Settings.Set", { key = "numberFormat", value = "full" })
			expect(game:prestige()).toBe(true)
			expect(game.state.settings.numberFormat).toBe("full")
		end)
	end)

	T.describe("Settings helpers", function()
		T.it("normalise rejects missing defs and unknown kinds", function()
			expect((Settings.normalise(nil, 1))).toBe(false)
			expect((Settings.normalise({ kind = "color" }, "red"))).toBe(false)
		end)

		T.it("get falls back to the default", function()
			local cfg = { SettingsDefs = defs() }
			expect(Settings.get({} :: any, "uiScale", cfg)).toBe(1)
			expect(Settings.get({ settings = { uiScale = 1.2 } } :: any, "uiScale", cfg)).toBe(1.2)
			expect(Settings.get({} :: any, "nope", cfg)).toBeNil()
		end)
	end)
end
