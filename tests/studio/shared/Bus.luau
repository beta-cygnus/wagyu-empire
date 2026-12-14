--!nonstrict
-- Bus (SR): the one RemoteEvent the Studio test scripts talk through (client <-> server).
-- It exists ONLY during a Studio test: the server StudioTest script creates it after GetTestArgs() returned a
-- table, so in a normal play session there is no bus and the client StudioTest script does nothing.
--
-- Messages are (topic: string, payload: any). Topics starting with "sys." belong to the framework
-- (sys.hello, sys.ready, sys.log, sys.result, sys.flush, sys.flushed); suites use "<suite>.<what>".
--
-- Server:  local bus = Bus.server(testArgs)
--   bus.send(player, topic, payload)    bus.broadcast(topic, payload)
--   bus.on(topic, fn(player, payload)) -> disconnect
--   bus.wait(topic, timeout?, player?) -> (player, payload) | nil      (each message is returned once per waiter
--                                                                        cursor, including messages that arrived
--                                                                        before the call)
-- Client:  local bus = Bus.client(timeout?)   -- nil when there is no bus (normal play session)
--   bus.send(topic, payload)   bus.on(topic, fn(payload)) -> disconnect   bus.wait(topic, timeout?) -> payload | nil
--   bus.args() -> the test args table (from the bus attribute "Args")

local HttpService = game:GetService("HttpService")

local Bus = {}
Bus.NAME = "StudioTestBus"

local folder = script.Parent

local function makeQueue()
	-- history[topic] = { {player, payload}, ... }; cursor[topic] = index of the last message handed to wait()
	local history: { [string]: { any } } = {}
	local cursor: { [string]: number } = {}
	local handlers: { [string]: { any } } = {}
	local q = {}
	function q.push(topic: string, player: any, payload: any)
		local list = history[topic]
		if list == nil then
			list = {}
			history[topic] = list
		end
		table.insert(list, { player = player, payload = payload })
		for _, fn in (handlers[topic] or {}) do
			task.spawn(fn, player, payload)
		end
	end
	function q.on(topic: string, fn)
		local list = handlers[topic]
		if list == nil then
			list = {}
			handlers[topic] = list
		end
		table.insert(list, fn)
		return function()
			local i = table.find(list, fn)
			if i then
				table.remove(list, i)
			end
		end
	end
	function q.wait(topic: string, timeout: number?, player: any?)
		local deadline = os.clock() + (timeout or 30)
		-- one cursor per topic and per player filter, so every waiter sees each message once
		local key = topic .. "\0" .. (if player ~= nil then tostring(player) .. tostring(player.UserId) else "*")
		repeat
			local list = history[topic]
			if list then
				local from = (cursor[key] or 0) + 1
				for i = from, #list do
					local m = list[i]
					cursor[key] = i
					if player == nil or m.player == player then
						return m.player, m.payload, true
					end
				end
			end
			task.wait(0.05)
		until os.clock() > deadline
		return nil, nil, false
	end
	function q.all(topic: string)
		return history[topic] or {}
	end
	return q
end

function Bus.server(testArgs: any)
	local ev = folder:FindFirstChild(Bus.NAME)
	if ev == nil then
		ev = Instance.new("RemoteEvent")
		ev.Name = Bus.NAME
	end
	local okJson, json = pcall(function()
		return HttpService:JSONEncode(testArgs)
	end)
	ev:SetAttribute("Args", if okJson then json else "{}")
	ev.Parent = folder
	local q = makeQueue()
	ev.OnServerEvent:Connect(function(player, topic, payload)
		if type(topic) == "string" then
			q.push(topic, player, payload)
		end
	end)
	local bus = { remote = ev }
	function bus.send(player: Player, topic: string, payload: any)
		ev:FireClient(player, topic, payload)
	end
	function bus.broadcast(topic: string, payload: any)
		ev:FireAllClients(topic, payload)
	end
	function bus.on(topic: string, fn)
		return q.on(topic, fn)
	end
	function bus.wait(topic: string, timeout: number?, player: Player?)
		local p, payload, ok = q.wait(topic, timeout, player)
		if not ok then
			return nil, nil
		end
		return p, payload
	end
	function bus.all(topic: string)
		return q.all(topic)
	end
	return bus
end

function Bus.client(timeoutOrRemote: any)
	local ev = if typeof(timeoutOrRemote) == "Instance" then timeoutOrRemote else folder:FindFirstChild(Bus.NAME)
	if ev == nil and type(timeoutOrRemote) == "number" and timeoutOrRemote > 0 then
		ev = folder:WaitForChild(Bus.NAME, timeoutOrRemote)
	end
	if ev == nil then
		return nil
	end
	local q = makeQueue()
	ev.OnClientEvent:Connect(function(topic, payload)
		if type(topic) == "string" then
			q.push(topic, nil, payload)
		end
	end)
	local bus = { remote = ev }
	function bus.send(topic: string, payload: any)
		ev:FireServer(topic, payload)
	end
	function bus.on(topic: string, fn)
		return q.on(topic, function(_, payload)
			fn(payload)
		end)
	end
	function bus.wait(topic: string, timeout: number?)
		local _, payload, ok = q.wait(topic, timeout)
		if not ok then
			return nil
		end
		return payload
	end
	function bus.args()
		local raw = ev:GetAttribute("Args")
		local ok, t = pcall(function()
			return HttpService:JSONDecode(raw)
		end)
		return if ok and type(t) == "table" then t else {}
	end
	return bus
end

return Bus
