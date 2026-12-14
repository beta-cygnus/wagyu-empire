--!nonstrict
-- Roblox remote / bindable argument rules. Every lossy conversion is recorded in report.marshal.
--   * deep copy; metatables dropped (datatypes and EnumItems pass unchanged)
--   * functions / threads -> nil
--   * a table with an array part keeps ONLY the array part (1..n); other keys are dropped
--   * dictionary keys that are not strings are stringified (tostring)
--   * cyclic tables -> error ("tables cannot be cyclic")
--   * instances pass by reference (an instance outside the DataModel arrives as nil over the network)
local DataTypes = require("./DataTypes")

local Marshal = {}

-- ctx = { report = world.report, where = "RemoteEvent ReplicatedStorage.Remotes.State:FireClient",
--         network = true, isInstance = function(v) -> boolean, inGame = function(inst) -> boolean }
local function note(ctx, problem)
	if ctx and ctx.report and ctx.report.marshal then
		table.insert(ctx.report.marshal, { where = ctx.where or "?", problem = problem })
	end
end

local function copyValue(v, ctx, path, onStack)
	local t = type(v)
	if t == "nil" or t == "boolean" or t == "number" or t == "string" then
		return v
	elseif t == "function" or t == "thread" then
		note(ctx, path .. ": " .. t .. " cannot be sent (became nil)")
		return nil
	elseif t == "userdata" then
		if ctx and ctx.isInstance and ctx.isInstance(v) then
			if ctx.network and ctx.inGame and not ctx.inGame(v) then
				note(ctx, path .. ": instance " .. tostring(v) .. " is not in the DataModel (arrives as nil)")
				return nil
			end
			return v
		end
		note(ctx, path .. ": userdata cannot be sent (became nil)")
		return nil
	elseif t == "table" then
		if DataTypes.isDataType(v) then
			return v
		end
		if onStack[v] then
			error("tables cannot be cyclic (" .. path .. ")", 0)
		end
		if getmetatable(v) ~= nil then
			note(ctx, path .. ": metatable dropped")
		end
		onStack[v] = true
		local out = {}
		local n = 0
		while rawget(v, n + 1) ~= nil do
			n = n + 1
		end
		local hasOther = false
		for k in next, v do
			if not (type(k) == "number" and k >= 1 and k <= n and k % 1 == 0) then
				hasOther = true
				break
			end
		end
		if n > 0 then
			if hasOther then
				note(ctx, path .. ": mixed table (array part of " .. n .. " kept, other keys dropped)")
			end
			for i = 1, n do
				local cv = copyValue(rawget(v, i), ctx, path .. "[" .. i .. "]", onStack)
				if cv == nil then
					note(ctx, path .. "[" .. i .. "]: nil inside array (array truncated)")
					break
				end
				out[i] = cv
			end
		else
			local keys = {}
			for k in next, v do
				table.insert(keys, k)
			end
			table.sort(keys, function(a, b)
				return tostring(a) < tostring(b)
			end)
			for _, k in ipairs(keys) do
				local key = k
				if type(k) ~= "string" then
					key = tostring(k)
					note(ctx, path .. ": non-string key " .. key .. " (" .. type(k) .. ") stringified")
				end
				local cv = copyValue(rawget(v, k), ctx, path .. "." .. key, onStack)
				if cv ~= nil then
					out[key] = cv
				end
			end
		end
		onStack[v] = nil
		return out
	end
	note(ctx, path .. ": " .. t .. " cannot be sent")
	return nil
end

function Marshal.value(v, ctx)
	return copyValue(v, ctx, "arg", {})
end

-- Copies an argument list; returns a table.pack'ed result (with .n preserved so trailing nils survive).
function Marshal.args(ctx, ...)
	local n = select("#", ...)
	local args = { ... }
	local out = { n = n }
	for i = 1, n do
		out[i] = copyValue(args[i], ctx, "arg" .. i, {})
	end
	return out
end

-- Convenience: copy then unpack.
function Marshal.copy(ctx, ...)
	local packed = Marshal.args(ctx, ...)
	return table.unpack(packed, 1, packed.n)
end

return Marshal
