--!nonstrict
-- MessagingService across worlds: every world installed with the same `storage` table is one server of the
-- experience. PublishAsync delivers { Data = <JSON copy>, Sent = <unix seconds> } to every subscription of the
-- topic in every such world (including the publisher) after `world.messaging.latency` virtual seconds of the
-- *receiving* world's clock (a world only delivers when it is stepped, like a real server).
--   world.messaging = { latency = 0.2, published = { {topic, data, realm, at} }, received = { {topic, data} },
--                       :failNext(n, message?) }
local Json = require("./Json")
local Signal = require("../Signal")

local MAX_TOPIC = 80
local MAX_MESSAGE = 1024

return function(world, _Instance, _D, _Enum)
	world._m3a = world._m3a or {}
	if world._m3a.MessagingService then
		return
	end
	world._m3a.MessagingService = true

	local lib = world.lib
	local sched = world.scheduler
	world.storage = world.storage or {}
	local backing = world.storage.Messaging
	if backing == nil then
		backing = { worlds = {} }
		world.storage.Messaging = backing
	end

	local msg = {
		latency = 0.2,
		published = {},
		received = {},
		failures = {},
		topics = {}, -- topic -> Signal
	}
	world.messaging = msg
	table.insert(backing.worlds, msg)
	msg.world = world

	local function pause(t)
		if t and t > 0 and sched:isManaged() then
			sched:wait(t)
		end
	end

	local function checkServer()
		if sched:currentRealm() ~= "server" then
			error("MessagingService can only be used by the server", 0)
		end
	end

	local function checkTopic(topic)
		if type(topic) ~= "string" then
			error("Argument 1 missing or nil", 0)
		end
		if #topic == 0 or #topic > MAX_TOPIC then
			error("Topic name must be between 1 and 80 characters", 0)
		end
	end

	local function checkFail()
		local f = msg.failures[1]
		if f then
			f.left = f.left - 1
			if f.left <= 0 then
				table.remove(msg.failures, 1)
			end
			pause(msg.latency)
			error(f.message, 0)
		end
	end

	function msg.failNext(_self, n, message)
		table.insert(msg.failures, { left = math.max(1, math.floor(tonumber(n) or 1)), message = message or "Request failed: HTTP 500 (Internal Server Error)" })
	end

	local function topicSignal(m, topic)
		local s = m.topics[topic]
		if s == nil then
			s = Signal.new(m.world.scheduler, "Messaging:" .. topic)
			m.topics[topic] = s
		end
		return s
	end

	lib.registerMethods("MessagingService", {
		PublishAsync = function(_self, topic, message)
			checkServer()
			checkTopic(topic)
			local json = Json.encode(message, {
				onLossy = function(path, problem)
					table.insert(world.report.marshal, { where = "MessagingService:PublishAsync " .. topic .. " " .. path, problem = problem })
				end,
			})
			if #json > MAX_MESSAGE then
				error("The message size exceeds the 1kB limit", 0)
			end
			checkFail()
			table.insert(msg.published, { topic = topic, data = Json.decode(json), realm = sched:currentRealm(), at = sched:now() })
			local sent = world:now()
			for _, m in ipairs(backing.worlds) do
				local s = m.topics[topic]
				if s ~= nil and Signal.count(s) > 0 then
					m.world.scheduler:delayRealm("server", m.latency, function()
						local payload = { Data = Json.decode(json), Sent = sent }
						table.insert(m.received, { topic = topic, data = payload.Data })
						Signal.fire(s, payload)
					end)
				end
			end
			pause(msg.latency / 2)
		end,
		SubscribeAsync = function(_self, topic, callback)
			checkServer()
			checkTopic(topic)
			if type(callback) ~= "function" then
				error("Argument 2 missing or nil", 0)
			end
			checkFail()
			pause(msg.latency / 2)
			return topicSignal(msg, topic):Connect(callback)
		end,
	})
end
