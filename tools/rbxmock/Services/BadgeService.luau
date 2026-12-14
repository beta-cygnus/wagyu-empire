--!nonstrict
-- BadgeService (honest minimal): awards persist in world.storage.Badges (shared like the platform).
--   world.badges = { :define(badgeId, { Name, Description, IconImageId, IsEnabled }), :has(userId, badgeId),
--                    calls = { {method, userId, badgeId, realm, at} }, latency }
-- Undefined badge ids behave as enabled badges named "Badge <id>".
return function(world, _Instance, _D, _Enum)
	world._m3a = world._m3a or {}
	if world._m3a.BadgeService then
		return
	end
	world._m3a.BadgeService = true

	local lib = world.lib
	local sched = world.scheduler
	world.storage = world.storage or {}
	local backing = world.storage.Badges
	if backing == nil then
		backing = {}
		world.storage.Badges = backing
	end
	local badges = { defined = {}, calls = {}, latency = 0.05 }
	world.badges = badges

	local function pause()
		if badges.latency > 0 and sched:isManaged() then
			sched:wait(badges.latency)
		end
	end
	local function record(method, userId, badgeId)
		table.insert(badges.calls, { method = method, userId = userId, badgeId = badgeId, realm = sched:currentRealm(), at = sched:now() })
	end
	local function infoOf(badgeId)
		local d = badges.defined[tostring(badgeId)] or {}
		return {
			Name = d.Name or ("Badge " .. tostring(badgeId)),
			Description = d.Description or "",
			IconImageId = d.IconImageId or 0,
			IsEnabled = d.IsEnabled ~= false,
		}
	end
	function badges.define(_self, badgeId, info)
		badges.defined[tostring(badgeId)] = info or {}
	end
	function badges.has(_self, userId, badgeId)
		local o = backing[tostring(userId)]
		return o ~= nil and o[tostring(badgeId)] == true
	end

	local function award(userId, badgeId)
		record("AwardBadge", userId, badgeId)
		if sched:currentRealm() ~= "server" then
			error("AwardBadge can only be called from the server", 0)
		end
		if type(userId) ~= "number" or type(badgeId) ~= "number" then
			error("Argument " .. (type(userId) ~= "number" and "1" or "2") .. " missing or nil", 0)
		end
		pause()
		if not infoOf(badgeId).IsEnabled then
			return false
		end
		local o = backing[tostring(userId)] or {}
		backing[tostring(userId)] = o
		o[tostring(badgeId)] = true
		return true
	end

	lib.registerMethods("BadgeService", {
		AwardBadge = function(_self, userId, badgeId)
			return award(userId, badgeId)
		end,
		AwardBadgeAsync = function(_self, userId, badgeId)
			return award(userId, badgeId)
		end,
		UserHasBadgeAsync = function(_self, userId, badgeId)
			record("UserHasBadgeAsync", userId, badgeId)
			pause()
			return badges:has(userId, badgeId)
		end,
		UserHasBadge = function(_self, userId, badgeId)
			record("UserHasBadge", userId, badgeId)
			pause()
			return badges:has(userId, badgeId)
		end,
		GetBadgeInfoAsync = function(_self, badgeId)
			record("GetBadgeInfoAsync", nil, badgeId)
			pause()
			return infoOf(badgeId)
		end,
		CheckUserBadgesAsync = function(_self, userId, badgeIds)
			record("CheckUserBadgesAsync", userId, badgeIds)
			pause()
			local out = {}
			for _, id in ipairs(badgeIds or {}) do
				if badges:has(userId, id) then
					table.insert(out, id)
				end
			end
			return out
		end,
	})
end
