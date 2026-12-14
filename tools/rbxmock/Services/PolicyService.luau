--!nonstrict
-- PolicyService: GetPolicyInfoForPlayerAsync with answers configurable per player.
--   world.policy:set(userId | player, { ArePaidRandomItemsRestricted = true, ... })   merge over the default
--   world.policy:restrict(userId | player)   a typical restricted region (no paid random items, no links, no trading)
--   world.policy.default (table)   world.policy.calls   world.policy:failNext(n, message?)
local DEFAULT_LINKS = { "Discord", "Facebook", "Twitch", "YouTube", "X", "GitHub", "Guilded" }

return function(world, _Instance, _D, _Enum)
	world._m3a = world._m3a or {}
	if world._m3a.PolicyService then
		return
	end
	world._m3a.PolicyService = true

	local lib = world.lib
	local sched = world.scheduler

	local policy = {
		default = {
			ArePaidRandomItemsRestricted = false,
			AllowedExternalLinkReferences = table.clone(DEFAULT_LINKS),
			IsPaidItemTradingAllowed = true,
			IsSubjectToChinaPolicies = false,
			IsContentSharingAllowed = true,
			AreAdsAllowed = true,
			IsEligibleToPurchaseSubscription = true,
		},
		players = {},
		calls = {},
		failures = {},
		latency = 0.05,
	}
	world.policy = policy

	local function uidOf(p)
		if type(p) == "number" then
			return p
		end
		return p.UserId
	end

	local function deepClone(t)
		local out = {}
		for k, v in pairs(t) do
			out[k] = type(v) == "table" and deepClone(v) or v
		end
		return out
	end

	function policy.set(_self, user, fields)
		local uid = uidOf(user)
		local cur = policy.players[uid] or {}
		for k, v in pairs(fields) do
			cur[k] = type(v) == "table" and deepClone(v) or v
		end
		policy.players[uid] = cur
	end
	function policy.restrict(self, user)
		self:set(user, {
			ArePaidRandomItemsRestricted = true,
			AllowedExternalLinkReferences = {},
			IsPaidItemTradingAllowed = false,
			IsContentSharingAllowed = false,
			AreAdsAllowed = false,
		})
	end
	function policy.failNext(_self, n, message)
		table.insert(policy.failures, { left = math.max(1, math.floor(tonumber(n) or 1)), message = message or "HTTP 500 (Internal Server Error)" })
	end
	function policy.infoFor(_self, user)
		local out = deepClone(policy.default)
		local over = policy.players[uidOf(user)]
		if over then
			for k, v in pairs(over) do
				out[k] = type(v) == "table" and deepClone(v) or v
			end
		end
		return out
	end

	lib.registerMethods("PolicyService", {
		GetPolicyInfoForPlayerAsync = function(_self, player)
			if not lib.is(player) or lib.rec(player).class ~= "Player" then
				error("Argument 1 missing or nil", 0)
			end
			local realm = sched:currentRealm()
			table.insert(policy.calls, { method = "GetPolicyInfoForPlayerAsync", userId = player.UserId, realm = realm, at = sched:now() })
			if realm ~= "server" and realm ~= "client:" .. tostring(player.UserId) then
				error("GetPolicyInfoForPlayerAsync can only be called for the LocalPlayer on the client", 0)
			end
			local f = policy.failures[1]
			if f then
				f.left = f.left - 1
				if f.left <= 0 then
					table.remove(policy.failures, 1)
				end
				error(f.message, 0)
			end
			if policy.latency > 0 and sched:isManaged() then
				sched:wait(policy.latency)
			end
			return policy:infoFor(player)
		end,
	})
end
