--!nonstrict
-- TextChatService (honest minimal): TextChannels folder with RBXGeneral / RBXSystem, SendAsync and
-- DisplaySystemMessage producing TextChatMessage objects and MessageReceived, plus permission checks that
-- always allow. Everything said is recorded:  world.chat = { messages = { {channel, text, userId?, system, realm, at} } }
return function(world, _Instance, _D, Enum)
	world._m3a = world._m3a or {}
	if world._m3a.TextChatService then
		return
	end
	world._m3a.TextChatService = true

	local lib = world.lib
	local sched = world.scheduler
	local chat = { messages = {}, seq = 0 }
	world.chat = chat

	local function svc()
		return world:_createService("TextChatService")
	end

	lib.registerInit("TextChatService", function(self)
		local folder = lib.create("Folder")
		lib.rec(folder).name = "TextChannels"
		folder.Parent = self
		for _, n in ipairs({ "RBXGeneral", "RBXSystem" }) do
			local ch = lib.create("TextChannel")
			lib.rec(ch).name = n
			ch.Parent = folder
		end
	end)

	local function message(channel, text, userId, system, metadata)
		chat.seq = chat.seq + 1
		local m = lib.create("TextChatMessage")
		lib.rawSet(m, "Text", text)
		lib.rawSet(m, "MessageId", tostring(chat.seq))
		lib.rawSet(m, "Metadata", metadata or "")
		lib.rawSet(m, "Status", Enum.TextChatMessageStatus.Success)
		lib.rawSet(m, "TextChannel", channel)
		lib.rawSet(m, "PrefixText", "")
		table.insert(chat.messages, { channel = channel.Name, text = text, userId = userId, system = system, realm = sched:currentRealm(), at = sched:now() })
		return m
	end

	lib.registerEvents("TextChannel", { "MessageReceived", "ShouldDeliverCallback" })
	lib.registerEvents("TextChatService", { "MessageReceived", "SendingMessage", "BubbleDisplayed" })
	lib.registerMethods("TextChannel", {
		SendAsync = function(self, text, metadata)
			local p = world:playerForRealm(sched:currentRealm())
			if p == nil then
				error("SendAsync can only be called from the client", 0)
			end
			local filtered = world.text and world.text.filter and world.text.filter(tostring(text)) or tostring(text)
			local m = message(self, filtered, p.UserId, false, metadata)
			lib.fire(svc(), "SendingMessage", m)
			lib.fire(self, "MessageReceived", m)
			lib.fire(svc(), "MessageReceived", m)
			return m
		end,
		DisplaySystemMessage = function(self, text, metadata)
			local m = message(self, tostring(text), nil, true, metadata)
			lib.fire(self, "MessageReceived", m)
			lib.fire(svc(), "MessageReceived", m)
			return m
		end,
		AddUserAsync = function(_self, _userId)
			return nil, true
		end,
	})
	lib.registerGetters("TextChatService", {
		ChatVersion = function()
			return Enum.ChatVersion.TextChatService
		end,
	})
	lib.registerMethods("TextChatService", {
		CanUserChatAsync = function(_self, _userId)
			if sched:isManaged() then
				sched:wait(0.05)
			end
			return true
		end,
		CanUsersChatAsync = function(_self, _a, _b)
			if sched:isManaged() then
				sched:wait(0.05)
			end
			return true
		end,
		CanUsersDirectChatAsync = function(_self, _a, ids)
			return table.clone(ids or {})
		end,
		DisplayBubble = function(_self, part, text)
			table.insert(chat.messages, { channel = "bubble", text = tostring(text), part = part, system = false, realm = sched:currentRealm(), at = sched:now() })
		end,
	})
end
