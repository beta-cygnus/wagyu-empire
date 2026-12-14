--!nonstrict
-- GroupService (honest minimal) plus group lookups on Player (IsInGroup / GetRankInGroup / GetRoleInGroup),
-- all answered from world.groups:
--   world.groups = { info = { [groupId] = { Name, Description, Owner = {Id, Name}, Roles } },
--                    memberships = { [userId] = { [groupId] = { Rank = n, Role = "Name" } } },
--                    :join(userId | player, groupId, rank?, role?), calls }
return function(world, _Instance, _D, _Enum)
	world._m3a = world._m3a or {}
	if world._m3a.GroupService then
		return
	end
	world._m3a.GroupService = true

	local lib = world.lib
	local sched = world.scheduler
	local groups = { info = {}, memberships = {}, calls = {} }
	world.groups = groups

	local function uid(u)
		return type(u) == "number" and u or u.UserId
	end
	local function pause()
		if sched:isManaged() then
			sched:wait(0.05)
		end
	end
	local function record(method, arg)
		table.insert(groups.calls, { method = method, arg = arg, realm = sched:currentRealm(), at = sched:now() })
	end
	function groups.join(_self, user, groupId, rank, role)
		local m = groups.memberships[uid(user)] or {}
		groups.memberships[uid(user)] = m
		m[groupId] = { Rank = rank or 1, Role = role or "Member" }
	end
	local function infoOf(groupId)
		local i = groups.info[groupId] or {}
		return {
			Name = i.Name or ("Group " .. tostring(groupId)),
			Id = groupId,
			Description = i.Description or "",
			EmblemUrl = i.EmblemUrl or "",
			Owner = i.Owner or { Id = 1, Name = "Owner" },
			Roles = i.Roles or { { Name = "Guest", Rank = 0 }, { Name = "Member", Rank = 1 }, { Name = "Owner", Rank = 255 } },
		}
	end

	local function emptyPages()
		local p = lib.create("StandardPages")
		lib.rec(p).internal.items = {}
		return p
	end
	lib.registerMethods("StandardPages", {
		GetCurrentPage = function(self)
			return table.clone(lib.rec(self).internal.items or {})
		end,
		AdvanceToNextPageAsync = function()
			error("No pages to advance to", 0)
		end,
	})
	lib.registerGetters("StandardPages", {
		IsFinished = function()
			return true
		end,
	})

	lib.registerMethods("GroupService", {
		GetGroupInfoAsync = function(_self, groupId)
			record("GetGroupInfoAsync", groupId)
			if type(groupId) ~= "number" then
				error("Argument 1 missing or nil", 0)
			end
			pause()
			return infoOf(groupId)
		end,
		GetGroupsAsync = function(_self, userId)
			record("GetGroupsAsync", userId)
			pause()
			local out = {}
			for gid, m in pairs(groups.memberships[userId] or {}) do
				local i = infoOf(gid)
				table.insert(out, { Name = i.Name, Id = gid, EmblemUrl = i.EmblemUrl, EmblemId = 0, Rank = m.Rank, Role = m.Role, IsPrimary = false, IsInClan = false })
			end
			table.sort(out, function(a, b)
				return a.Id < b.Id
			end)
			return out
		end,
		GetAlliesAsync = function(_self, groupId)
			record("GetAlliesAsync", groupId)
			pause()
			return emptyPages()
		end,
		GetEnemiesAsync = function(_self, groupId)
			record("GetEnemiesAsync", groupId)
			pause()
			return emptyPages()
		end,
		PromptJoinAsync = function(_self, groupId)
			record("PromptJoinAsync", groupId)
			pause()
			return world.Enum.GroupMembershipStatus.None
		end,
	})

	lib.registerMethods("Player", {
		IsInGroup = function(self, groupId)
			local m = groups.memberships[self.UserId]
			return m ~= nil and m[groupId] ~= nil
		end,
		GetRankInGroup = function(self, groupId)
			local m = groups.memberships[self.UserId]
			return m and m[groupId] and m[groupId].Rank or 0
		end,
		GetRoleInGroup = function(self, groupId)
			local m = groups.memberships[self.UserId]
			return m and m[groupId] and m[groupId].Role or "Guest"
		end,
	})
end
