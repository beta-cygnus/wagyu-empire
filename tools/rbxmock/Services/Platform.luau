--!nonstrict
-- Player-data lookups: Players:GetUserThumbnailAsync / GetNameFromUserIdAsync / GetUserIdFromNameAsync /
-- GetFriendsAsync and UserService:GetUserInfosByUserIdsAsync.
--   world.platform = { users = { [userId] = { name, displayName } }, friends = { [userId] = { userId, ... } },
--                      online = { [userId] = true }, :addUser(userId, name, displayName?),
--                      :setFriends(userId, { ids }), calls = { {method, arg, realm, at} }, latency, :failNext(n, msg?) }
-- Known users: players in the world, world.platform.users, and every userId ever passed to world:addPlayer.
-- Any other positive userId resolves to "Player<id>" (the default name world:addPlayer gives).
local FRIEND_PAGE = 50

return function(world, _Instance, _D, _Enum)
	world._m3a = world._m3a or {}
	if world._m3a.Platform then
		return
	end
	world._m3a.Platform = true

	local lib = world.lib
	local sched = world.scheduler
	local platform = { users = {}, friends = {}, online = {}, calls = {}, failures = {}, latency = 0.05 }
	world.platform = platform

	function platform.addUser(_self, userId, name, displayName)
		platform.users[userId] = { name = name, displayName = displayName or name }
	end
	function platform.setFriends(_self, userId, ids)
		platform.friends[userId] = table.clone(ids)
		for _, id in ipairs(ids) do
			local back = platform.friends[id] or {}
			if not table.find(back, userId) then
				table.insert(back, userId)
			end
			platform.friends[id] = back
		end
	end
	function platform.failNext(_self, n, message)
		table.insert(platform.failures, { left = math.max(1, math.floor(tonumber(n) or 1)), message = message or "HTTP 500 (Internal Server Error)" })
	end

	local function begin(method, arg)
		table.insert(platform.calls, { method = method, arg = arg, realm = sched:currentRealm(), at = sched:now() })
		local f = platform.failures[1]
		if f then
			f.left = f.left - 1
			if f.left <= 0 then
				table.remove(platform.failures, 1)
			end
			error(method .. "() failed because " .. f.message, 0)
		end
		if platform.latency > 0 and sched:isManaged() then
			sched:wait(platform.latency)
		end
	end

	local function lookup(userId)
		for _, p in ipairs(world.players) do
			if p.UserId == userId then
				return p.Name, p.DisplayName
			end
		end
		local u = platform.users[userId]
		if u then
			return u.name, u.displayName or u.name
		end
		local o = world.playerOpts[userId]
		if o then
			local n = o.name or ("Player" .. tostring(userId))
			return n, o.displayName or n
		end
		if type(userId) == "number" and userId > 0 and userId == math.floor(userId) then
			local n = "Player" .. tostring(userId)
			return n, n
		end
		return nil
	end
	platform.lookup = lookup

	local function isOnline(userId)
		if platform.online[userId] then
			return true
		end
		for _, p in ipairs(world.players) do
			if p.UserId == userId then
				return true
			end
		end
		return false
	end

	local THUMB = { HeadShot = "AvatarHeadShot", AvatarBust = "AvatarBust", AvatarThumbnail = "Avatar" }

	-- pages object shared by GetFriendsAsync
	local function pagesOf(className, items, pageSize)
		local p = lib.create(className)
		local internal = lib.rec(p).internal
		internal.items = items
		internal.pageSize = pageSize
		internal.page = 1
		return p
	end
	local function pageCount(internal)
		return math.max(1, math.ceil(#internal.items / internal.pageSize))
	end
	lib.registerMethods("FriendPages", {
		GetCurrentPage = function(self)
			local internal = lib.rec(self).internal
			local out = {}
			local first = (internal.page - 1) * internal.pageSize + 1
			for i = first, math.min(#internal.items, first + internal.pageSize - 1) do
				table.insert(out, table.clone(internal.items[i]))
			end
			return out
		end,
		AdvanceToNextPageAsync = function(self)
			local internal = lib.rec(self).internal
			if internal.page >= pageCount(internal) then
				error("No pages to advance to", 0)
			end
			begin("FriendPages:AdvanceToNextPageAsync", nil)
			internal.page = internal.page + 1
		end,
	})
	lib.registerGetters("FriendPages", {
		IsFinished = function(self)
			local internal = lib.rec(self).internal
			return internal.page >= pageCount(internal)
		end,
	})

	lib.registerMethods("Players", {
		GetNameFromUserIdAsync = function(_self, userId)
			if type(userId) ~= "number" then
				error("Argument 1 missing or nil", 0)
			end
			begin("GetNameFromUserIdAsync", userId)
			local name = lookup(userId)
			if name == nil then
				error("Players:GetNameFromUserIdAsync() failed because HTTP 400 (Bad Request)", 0)
			end
			return name
		end,
		GetUserIdFromNameAsync = function(_self, name)
			if type(name) ~= "string" then
				error("Argument 1 missing or nil", 0)
			end
			begin("GetUserIdFromNameAsync", name)
			local lower = string.lower(name)
			for _, p in ipairs(world.players) do
				if string.lower(p.Name) == lower then
					return p.UserId
				end
			end
			for id, u in pairs(platform.users) do
				if string.lower(u.name) == lower then
					return id
				end
			end
			for id, o in pairs(world.playerOpts) do
				if string.lower(o.name or ("Player" .. tostring(id))) == lower then
					return id
				end
			end
			local n = string.match(lower, "^player(%d+)$")
			if n then
				return tonumber(n)
			end
			error("Players:GetUserIdFromNameAsync() failed: Unknown user", 0)
		end,
		GetUserThumbnailAsync = function(_self, userId, thumbnailType, thumbnailSize)
			if type(userId) ~= "number" then
				error("Argument 1 missing or nil", 0)
			end
			begin("GetUserThumbnailAsync", userId)
			local tname = thumbnailType and THUMB[thumbnailType.Name] or "AvatarHeadShot"
			local w, h = 420, 420
			if thumbnailSize ~= nil then
				local a, b = string.match(thumbnailSize.Name, "(%d+)x(%d+)")
				w, h = tonumber(a) or w, tonumber(b) or h
			end
			return string.format("rbxthumb://type=%s&id=%d&w=%d&h=%d", tname, userId, w, h), true
		end,
		GetFriendsAsync = function(_self, userId)
			if type(userId) ~= "number" then
				error("Argument 1 missing or nil", 0)
			end
			begin("GetFriendsAsync", userId)
			local items = {}
			for _, id in ipairs(platform.friends[userId] or {}) do
				local name, display = lookup(id)
				table.insert(items, { Id = id, Username = name, DisplayName = display, IsOnline = isOnline(id) })
			end
			return pagesOf("FriendPages", items, FRIEND_PAGE)
		end,
	})

	lib.registerMethods("UserService", {
		GetUserInfosByUserIdsAsync = function(_self, userIds)
			if type(userIds) ~= "table" then
				error("Argument 1 missing or nil", 0)
			end
			if #userIds > 200 then
				error("UserService:GetUserInfosByUserIdsAsync() supports at most 200 user ids", 0)
			end
			begin("GetUserInfosByUserIdsAsync", #userIds)
			local out = {}
			for _, id in ipairs(userIds) do
				local name, display = nil, nil
				if type(id) == "number" then
					name, display = lookup(id)
				end
				if name ~= nil then
					table.insert(out, { Id = id, Username = name, DisplayName = display, HasVerifiedBadge = false })
				end
			end
			return out
		end,
	})
end
