--!nonstrict
-- SocialService (honest minimal): invite / phone-book prompts are recorded and stay open until a test answers.
--   world.social = { canInvite = true, canCall = false, prompts = { {kind, userId, realm, at, open} },
--                    :closeInvite(player, recipientIds?) }
return function(world, _Instance, _D, _Enum)
	world._m3a = world._m3a or {}
	if world._m3a.SocialService then
		return
	end
	world._m3a.SocialService = true

	local lib = world.lib
	local sched = world.scheduler
	local social = { canInvite = true, canCall = false, prompts = {} }
	world.social = social

	local function svc()
		return world:_createService("SocialService")
	end
	local function checkPlayer(p)
		if not lib.is(p) or lib.rec(p).class ~= "Player" then
			error("Argument 1 missing or nil", 0)
		end
	end
	local function pause()
		if sched:isManaged() then
			sched:wait(0.05)
		end
	end

	function social.closeInvite(_self, player, recipientIds)
		for _, p in ipairs(social.prompts) do
			if p.open and p.userId == player.UserId and p.kind == "invite" then
				p.open = false
				lib.fire(svc(), "GameInvitePromptClosed", player, recipientIds or {})
				if not sched:isManaged() then
					world:flush()
				end
				return true
			end
		end
		return false
	end

	lib.registerEvents("SocialService", { "GameInvitePromptClosed", "PhoneBookPromptClosed", "CallInviteStateChanged" })
	lib.registerMethods("SocialService", {
		PromptGameInvite = function(_self, player, options)
			checkPlayer(player)
			table.insert(social.prompts, { kind = "invite", userId = player.UserId, options = options, realm = sched:currentRealm(), at = sched:now(), open = true })
		end,
		CanSendGameInviteAsync = function(_self, player, _recipientId)
			checkPlayer(player)
			pause()
			return social.canInvite
		end,
		PromptPhoneBook = function(_self, player, tag)
			checkPlayer(player)
			table.insert(social.prompts, { kind = "phonebook", userId = player.UserId, tag = tag, realm = sched:currentRealm(), at = sched:now(), open = true })
		end,
		CanSendCallInviteAsync = function(_self, player)
			checkPlayer(player)
			pause()
			return social.canCall
		end,
		GetPlayersByPartyId = function()
			return {}
		end,
	})
end
