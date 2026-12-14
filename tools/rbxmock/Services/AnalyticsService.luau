--!nonstrict
-- AnalyticsService: every Log*/Fire* call is validated (arguments the way Roblox documents them) and recorded.
--   world.analytics = { events = { {method, userId, name?, value?, step?, path?, level?, flow?, currency?,
--                       amount?, balance?, transaction?, sku?, fields?, realm, at} }, problems = { string } }
-- Invalid calls error like an engine argument error (the game wraps them in pcall); dubious-but-accepted
-- values (unknown custom field keys, non-positive economy amounts) go to world.analytics.problems and
-- report.warnings.
local FIELD_KEYS = { CustomField01 = true, CustomField02 = true, CustomField03 = true }

return function(world, _Instance, _D, Enum)
	world._m3a = world._m3a or {}
	if world._m3a.AnalyticsService then
		return
	end
	world._m3a.AnalyticsService = true

	local lib = world.lib
	local sched = world.scheduler
	local an = { events = {}, problems = {} }
	world.analytics = an

	local function problem(msg)
		table.insert(an.problems, msg)
		world:_warn("AnalyticsService: " .. msg)
	end

	local function checkPlayer(method, player)
		if sched:currentRealm() ~= "server" then
			error(method .. " can only be called from the server", 0)
		end
		if not lib.is(player) or lib.rec(player).class ~= "Player" then
			error("Argument 1 missing or nil", 0)
		end
	end

	local function checkFields(method, fields)
		if fields == nil then
			return nil
		end
		if type(fields) ~= "table" then
			error("Unable to cast value to Dictionary", 0)
		end
		local out = {}
		local n = 0
		for k, v in pairs(fields) do
			n = n + 1
			if not FIELD_KEYS[k] then
				problem(method .. ": custom field key '" .. tostring(k) .. "' is not one of Enum.AnalyticsCustomFieldKeys")
			end
			if type(v) ~= "string" then
				problem(method .. ": custom field '" .. tostring(k) .. "' value must be a string, got " .. typeof(v))
			end
			out[k] = v
		end
		if n > 3 then
			problem(method .. ": at most 3 custom fields are recorded")
		end
		return out
	end

	local function checkString(v, argN, method)
		if type(v) ~= "string" or #v == 0 then
			error("Argument " .. tostring(argN) .. " missing or nil (" .. method .. ")", 0)
		end
	end

	local function rec(entry, player)
		entry.userId = player.UserId
		entry.realm = sched:currentRealm()
		entry.at = sched:now()
		table.insert(an.events, entry)
	end

	local function progression(method, status)
		return function(_self, player, path, level, levelName, fields)
			checkPlayer(method, player)
			checkString(path, 2, method)
			if type(level) ~= "number" then
				error("Argument 3 missing or nil (" .. method .. ")", 0)
			end
			rec({ method = method, status = status, path = path, level = level, levelName = levelName, fields = checkFields(method, fields) }, player)
		end
	end

	local function enumName(v, enumType, argN, method)
		if typeof(v) == "EnumItem" then
			if not v:IsA(enumType) then
				error("Argument " .. tostring(argN) .. " must be an Enum." .. enumType .. " (" .. method .. ")", 0)
			end
			return v.Name
		elseif type(v) == "string" then
			return v
		end
		error("Argument " .. tostring(argN) .. " missing or nil (" .. method .. ")", 0)
	end

	local legacy = function(name)
		return function(_self, ...)
			table.insert(an.events, { method = name, args = table.pack(...), realm = sched:currentRealm(), at = sched:now() })
		end
	end

	lib.registerMethods("AnalyticsService", {
		LogCustomEvent = function(_self, player, eventName, value, fields)
			checkPlayer("LogCustomEvent", player)
			checkString(eventName, 2, "LogCustomEvent")
			if value ~= nil and type(value) ~= "number" then
				error("Argument 3 must be a number (LogCustomEvent)", 0)
			end
			rec({ method = "LogCustomEvent", name = eventName, value = value or 1, fields = checkFields("LogCustomEvent", fields) }, player)
		end,
		LogOnboardingFunnelStepEvent = function(_self, player, step, stepName, fields)
			checkPlayer("LogOnboardingFunnelStepEvent", player)
			if type(step) ~= "number" or step < 1 or step ~= math.floor(step) then
				error("Argument 2 must be a positive integer step (LogOnboardingFunnelStepEvent)", 0)
			end
			rec({ method = "LogOnboardingFunnelStepEvent", step = step, name = stepName, fields = checkFields("LogOnboardingFunnelStepEvent", fields) }, player)
		end,
		LogFunnelStepEvent = function(_self, player, funnelName, sessionId, step, stepName, fields)
			checkPlayer("LogFunnelStepEvent", player)
			checkString(funnelName, 2, "LogFunnelStepEvent")
			if type(step) ~= "number" or step < 1 then
				error("Argument 4 must be a positive integer step (LogFunnelStepEvent)", 0)
			end
			rec({ method = "LogFunnelStepEvent", funnel = funnelName, session = sessionId, step = step, name = stepName, fields = checkFields("LogFunnelStepEvent", fields) }, player)
		end,
		LogProgressionEvent = function(_self, player, path, status, level, levelName, fields)
			checkPlayer("LogProgressionEvent", player)
			checkString(path, 2, "LogProgressionEvent")
			local st = enumName(status, "AnalyticsProgressionType", 3, "LogProgressionEvent")
			if type(level) ~= "number" then
				error("Argument 4 missing or nil (LogProgressionEvent)", 0)
			end
			rec({ method = "LogProgressionEvent", status = st, path = path, level = level, levelName = levelName, fields = checkFields("LogProgressionEvent", fields) }, player)
		end,
		LogProgressionStartEvent = progression("LogProgressionStartEvent", "Start"),
		LogProgressionCompleteEvent = progression("LogProgressionCompleteEvent", "Complete"),
		LogProgressionFailEvent = progression("LogProgressionFailEvent", "Fail"),
		LogEconomyEvent = function(_self, player, flowType, currencyType, amount, endingBalance, transactionType, itemSku, fields)
			local m = "LogEconomyEvent"
			checkPlayer(m, player)
			local flow = enumName(flowType, "AnalyticsEconomyFlowType", 2, m)
			checkString(currencyType, 3, m)
			if type(amount) ~= "number" then
				error("Argument 4 missing or nil (" .. m .. ")", 0)
			end
			if type(endingBalance) ~= "number" then
				error("Argument 5 missing or nil (" .. m .. ")", 0)
			end
			checkString(transactionType, 6, m)
			if amount <= 0 then
				problem(m .. ": amount should be positive (got " .. tostring(amount) .. ")")
			end
			if itemSku ~= nil and type(itemSku) ~= "string" then
				error("Argument 7 must be a string (" .. m .. ")", 0)
			end
			rec({ method = m, flow = flow, currency = currencyType, amount = amount, balance = endingBalance, transaction = transactionType, sku = itemSku, fields = checkFields(m, fields) }, player)
		end,
		FireEvent = legacy("FireEvent"),
		FireCustomEvent = legacy("FireCustomEvent"),
		FireInGameEconomyEvent = legacy("FireInGameEconomyEvent"),
		FireLogEvent = legacy("FireLogEvent"),
		FirePlayerProgressionEvent = legacy("FirePlayerProgressionEvent"),
	})
	local _ = Enum
end
