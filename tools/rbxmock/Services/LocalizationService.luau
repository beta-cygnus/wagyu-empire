--!nonstrict
-- LocalizationService (honest minimal): locales come from the players (world:addPlayer{ locale = ... });
-- translators return the source text (no localization tables in this game). Country codes come from
-- world:addPlayer{ country = "DE" } (default "US").
--   world.localization = { calls, entries = { [key] = { [locale] = text } } }  (FormatByKey looks here)
return function(world, _Instance, _D, _Enum)
	world._m3a = world._m3a or {}
	if world._m3a.LocalizationService then
		return
	end
	world._m3a.LocalizationService = true

	local lib = world.lib
	local sched = world.scheduler
	local loc = { calls = {}, entries = {} }
	world.localization = loc

	local function record(method, arg)
		table.insert(loc.calls, { method = method, arg = arg, realm = sched:currentRealm(), at = sched:now() })
	end
	local function pause()
		if sched:isManaged() then
			sched:wait(0.05)
		end
	end
	local function localeOf(player)
		if player and lib.is(player) then
			return player.LocaleId or "en-us"
		end
		return "en-us"
	end
	local function translator(locale)
		local t = lib.create("Translator")
		lib.rawSet(t, "LocaleId", locale)
		return t
	end

	lib.registerMethods("Translator", {
		Translate = function(_self, _context, s)
			return s
		end,
		FormatByKey = function(self, key, args)
			local e = loc.entries[key]
			local s = e and (e[lib.rawGet(self, "LocaleId")] or e["en-us"] or e.Source)
			if s == nil then
				error("Translation not found for key: " .. tostring(key), 0)
			end
			if type(args) == "table" then
				s = string.gsub(s, "{([%w_]+)}", function(k)
					local v = args[k] or args[tonumber(k) or -1]
					return v ~= nil and tostring(v) or nil
				end)
			end
			return s
		end,
	})

	lib.registerGetters("LocalizationService", {
		RobloxLocaleId = function()
			return localeOf(world:playerForRealm(sched:currentRealm()))
		end,
		SystemLocaleId = function()
			return localeOf(world:playerForRealm(sched:currentRealm()))
		end,
	})
	lib.registerMethods("LocalizationService", {
		GetTranslatorForPlayerAsync = function(_self, player)
			record("GetTranslatorForPlayerAsync", player and player.UserId)
			pause()
			return translator(localeOf(player))
		end,
		GetTranslatorForPlayer = function(_self, player)
			record("GetTranslatorForPlayer", player and player.UserId)
			return translator(localeOf(player))
		end,
		GetTranslatorForLocaleAsync = function(_self, locale)
			record("GetTranslatorForLocaleAsync", locale)
			pause()
			return translator(tostring(locale))
		end,
		GetCountryRegionForPlayerAsync = function(_self, player)
			record("GetCountryRegionForPlayerAsync", player and player.UserId)
			if not lib.is(player) then
				error("Argument 1 missing or nil", 0)
			end
			pause()
			local o = world.playerOpts[player.UserId]
			return o and o.country or "US"
		end,
	})
end
