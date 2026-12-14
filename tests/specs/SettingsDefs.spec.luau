--!strict
local TestKit = require("../TestKit")
local Helpers = require("../Helpers")
local SettingsDefs = require("../../src/shared/Config/SettingsDefs")
local Settings = require("../../src/shared/Core/Systems/Settings")

return function(T: TestKit.T)
	local expect = T.expect

	T.describe("SettingsDefs", function()
		T.it("ships exactly the seven GAME_FRAME §12 settings in display order", function()
			local ids = {}
			for _, def in SettingsDefs.list do
				table.insert(ids, def.id)
			end
			expect(ids).toEqual({
				"musicVolume",
				"sfxVolume",
				"uiScale",
				"numberFormat",
				"notifications",
				"reducedMotion",
				"performanceMode",
			})
		end)

		T.it("indexes byId and has valid categories, kinds and player-facing strings", function()
			local cats = {}
			for _, c in SettingsDefs.categories do
				cats[c.id] = true
				expect(SettingsDefs.categoriesById[c.id]).toBe(c)
			end
			for _, def in SettingsDefs.list do
				expect(SettingsDefs.byId[def.id]).toBe(def)
				expect(cats[def.category]).toBe(true)
				expect(string.match(def.id, "^%a%w*$")).toBe(def.id)
				expect(#def.name).toBeGreaterThan(0)
				expect(#def.desc).toBeGreaterThan(0)
				expect(#def.icon).toBeGreaterThan(0)
				if def.kind == "slider" then
					expect(type(def.min)).toBe("number")
					expect(type(def.max)).toBe("number")
					expect(type(def.step)).toBe("number")
					expect(def.options).toBeNil()
				elseif def.kind == "choice" then
					local options = def.options :: any
					expect(#options).toBeGreaterThanOrEqual(2)
					expect(#options).toBeLessThanOrEqual(8)
					local seen = {}
					for _, o in options do
						expect(seen[o.id]).toBeNil()
						seen[o.id] = true
						expect(#o.id).toBeLessThanOrEqual(16)
						expect(#o.name).toBeGreaterThan(0)
						expect(#o.desc).toBeGreaterThan(0)
					end
				else
					expect(def.kind).toBe("toggle")
				end
			end
			expect(SettingsDefs.SAVE_DEBOUNCE).toBe(0.6)
		end)

		T.it("has defaults that are valid under the kernel's normalise rule", function()
			for _, def in SettingsDefs.list do
				local ok, stored = Settings.normalise(def, def.default)
				expect(ok).toBe(true)
				expect(stored).toBe(def.default)
			end
		end)

		T.it("rejects out-of-range and wrong-type values and snaps sliders to their step", function()
			local ui = SettingsDefs.byId.uiScale
			expect((Settings.normalise(ui, 2))).toBe(false)
			expect((Settings.normalise(ui, "big"))).toBe(false)
			expect((Settings.normalise(ui, 0 / 0))).toBe(false)
			local ok, stored = Settings.normalise(ui, 1.12)
			expect(ok).toBe(true)
			expect(stored).toBeCloseTo(1.1)
			expect((Settings.normalise(SettingsDefs.byId.numberFormat, "huge"))).toBe(false)
			expect((Settings.normalise(SettingsDefs.byId.reducedMotion, 1))).toBe(false)
		end)

		T.it("fills state.settings through the Settings system and round-trips Settings.Set", function()
			local game = Helpers.newGame({ systems = { Settings :: any }, config = { SettingsDefs = SettingsDefs } })
			for _, def in SettingsDefs.list do
				expect(game.state.settings[def.id]).toBe(def.default)
			end
			local ok, result = game:cmd("Settings.Set", { key = "performanceMode", value = "on" })
			expect(ok).toBe(true)
			expect(result).toEqual({ key = "performanceMode", value = "on" })
			expect(game.state.settings.performanceMode).toBe("on")
			local bad, code = game:cmd("Settings.Set", { key = "notifications", value = "loud" })
			expect(bad).toBe(false)
			expect(code).toBe("Invalid")
		end)
	end)
end
