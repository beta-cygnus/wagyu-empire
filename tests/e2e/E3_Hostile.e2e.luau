--!nonstrict
-- E3 hostile clients: the game's remotes fired directly from a client realm with garbage, server-only and
-- unknown command names, another player's ids, floods past the rate limit, calls before Ready. The server
-- must answer with the documented codes (G8_Server §4.1), stay up, never mutate state, and one player's
-- flood must not slow another player's commands.
--   node tools/luau-node/run.mjs --co tests/e2e/run.luau E3_Hostile
local L = require("./E3_Lib")

-- The parts of a ranch a refused command must never touch.
local function fingerprint(g, p)
	local s = g:serverState(p)
	return {
		yen = math.floor(s.wallet.yen),
		cows = L.cowIdentity(s),
		offers = s.herd.offers,
		unlocks = s.unlocks,
		passes = s.monetization.passes,
		products = s.monetization.products,
		receipts = s.monetization.receipts,
		pendingSkip = s.monetization.pendingSkip,
		boosts = s.boosts,
		bought = s.stats["cows.bought"],
		sold = s.stats["cows.sold"],
	}
end

local function nested(depth)
	local t = { x = 1 }
	for _ = 1, depth do
		t = { inner = t }
	end
	return t
end

return function(t)
	t.test("garbage on the Command remote is refused with the documented codes and changes nothing", function(g)
		local p = g:join({ userId = 4701 })
		g:advance(1)
		local before = fingerprint(g, p)
		local big = {}
		for i = 1, 5000 do
			big[i] = i
		end
		local wide = {}
		for i = 1, 300 do
			wide["k" .. i] = i
		end
		local cases = {
			{ "non-string name", 12345, nil, "BadArgs" },
			{ "nil name", nil, nil, "BadArgs" },
			{ "table name", { "Herd.BuyCalf" }, nil, "BadArgs" },
			{ "malformed name", "Herd", nil, "BadArgs" },
			{ "name with spaces", "Herd. BuyCalf", nil, "BadArgs" },
			{ "very long name", "Herd." .. string.rep("A", 200), nil, "BadArgs" },
			{ "args not a table", "Herd.BuyCalf", "o1", "BadArgs" },
			{ "args a number", "Herd.BuyCalf", 7, "BadArgs" },
			{ "NaN inside args", "Herd.BuyCalf", { offerId = 0 / 0 }, "BadArgs" },
			{ "inf inside args", "Herd.SetFeed", { cowId = "c1", feedId = math.huge }, "BadArgs" },
			{ "huge array", "Herd.BuyCalf", big, "BadArgs" },
			{ "too many keys", "Herd.BuyCalf", wide, "BadArgs" },
			{ "too deep", "Herd.BuyCalf", nested(8), "BadArgs" },
			{ "long string", "Herd.BuyCalf", { offerId = string.rep("x", 5000) }, "BadArgs" },
			{ "long key", "Herd.BuyCalf", { [string.rep("k", 100)] = 1 }, "BadArgs" },
			{ "unknown sim command", "Herd.MintMoney", {}, "UnknownCommand" },
			{ "unknown system", "Bank.Withdraw", { amount = 1e9 }, "UnknownCommand" },
			{ "unknown Server command", "Server.GiveYen", { yen = 1e9 }, "UnknownCommand" },
			{ "server-only: GrantProduct", "Monetization.GrantProduct", { productId = "yen_xl", purchaseId = "fake-1", robux = 0 }, "Forbidden" },
			{ "server-only: GrantPass", "Monetization.GrantPass", { passId = "vip" }, "Forbidden" },
			{ "server-only: ConsumeSkip", "Monetization.ConsumeSkip", { seconds = 30 }, "Forbidden" },
			{ "server-only: SetPolicy", "Monetization.SetPolicy", { paidRandomRestricted = false }, "Forbidden" },
			{ "server-only: Boosts.Grant", "Boosts.Grant", { boostId = "sell", seconds = 7200 }, "Forbidden" },
			{ "server-only: PraiseReceived", "Monetization.PraiseReceived", { fromUserId = 1, fromName = "x" }, "Forbidden" },
			{ "wrong arg types", "Herd.BuyCalf", { offerId = true }, "BadArgs" },
			{ "missing args", "Market.SellCow", {}, "BadArgs" },
			{ "praise self", "Server.Praise", { userId = 4701 }, "Invalid" },
			{ "praise fractional id", "Server.Praise", { userId = 1.5 }, "BadArgs" },
			{ "visit string id", "Server.Visit", { userId = "4702" }, "BadArgs" },
			{ "prompt unknown product", "Server.PromptProduct", { productId = "free_money" }, "NotFound" },
			{ "prompt product wrong type", "Server.PromptProduct", { productId = 8002 }, "BadArgs" },
			{ "an Instance as an argument", "Server.Praise", { userId = p }, "BadArgs" },
			{ "VIP gift without the pass", "Monetization.ClaimVipDaily", {}, "Locked" },
			{ "store prompt before the store opens", "Server.PromptPass", { passId = "vip" }, "Locked" },
		}
		for _, c in ipairs(cases) do
			local r = L.rawInvoke(g, p, c[2], c[3])
			t.ok(r[1] == false, c[1] .. ": refused (got " .. tostring(r[1]) .. ", " .. tostring(r[2]) .. ")")
			t.eq(r[2], c[4], c[1] .. ": error code")
			g:advance(0.1)
		end
		t.eq(fingerprint(g, p), before, "the ranch is unchanged")
		t.ok(g.world.kicked[4701] == nil, "a garbage sender below the flood limit is not kicked")
		-- the client still works normally afterwards
		local ok = g:command(p, "Herd.BuyCalf", { offerId = L.firstOffer(g, p) })
		t.ok(ok, "a normal command still works")
		g:expectNoErrors()
	end)

	t.test("another player's ids are refused and neither ranch changes", function(g)
		local a = g:join({ userId = 4703 })
		local b = g:join({ userId = 4704 })
		local okB, resB = g:command(b, "Herd.BuyCalf", { offerId = L.firstOffer(g, b) })
		t.ok(okB, "B owns a calf")
		local bCow = resB.cowId
		-- give A a different calf id space: A has no cow with B's id
		g:advance(1)
		t.ok(g:serverState(a).herd.cows[bCow] == nil, "A does not own B's cow id")
		local fa, fb = fingerprint(g, a), fingerprint(g, b)
		local cases = {
			{ "Market.SellCow", { cowId = bCow } },
			{ "Herd.Care", { cowId = bCow, actionId = "brush" } },
			{ "Herd.SetFeed", { cowId = bCow, feedId = "pasture" } },
			{ "Herd.Release", { cowId = bCow } },
			{ "Herd.RerollName", { cowId = bCow } },
			{ "Herd.SetKeep", { cowId = bCow, keep = true } },
		}
		for _, c in ipairs(cases) do
			local r = L.rawInvoke(g, a, c[1], c[2])
			t.ok(r[1] == false, c[1] .. " on B's cow refused (got " .. tostring(r[2]) .. ")")
			t.ok(r[2] == "NotFound" or r[2] == "BadArgs", c[1] .. " code " .. tostring(r[2]))
			g:advance(0.1)
		end
		t.eq(fingerprint(g, a), fa, "A unchanged")
		local fb2 = fingerprint(g, b)
		t.eq(fb2.cows, fb.cows, "B's herd unchanged")
		t.ok(math.abs(fb2.yen - fb.yen) < 50, "B's wallet unchanged apart from feed costs (" .. fb.yen .. " -> " .. fb2.yen .. ")")
		g:expectNoErrors()
	end)

	t.test("commands before Ready are NotReady; garbage on the other remotes is ignored", function(g)
		local p = g:join({ userId = 4705, wait = false })
		local r = L.rawInvoke(g, p, "Herd.CareAll", {})
		t.eq(r[1], false, "refused before the session is ready")
		t.eq(r[2], "NotReady", "code NotReady")
		-- a client firing the server -> client remotes and Ready with junk
		g:inClient(p, function()
			local folder = g.game.ReplicatedStorage:WaitForChild("Remotes")
			folder:WaitForChild("State"):FireServer("full", { wallet = { yen = 1e12 } }, 0)
			folder:WaitForChild("Events"):FireServer({ { n = "Monetization.ProductGranted", p = {} } })
			folder:WaitForChild("Global"):FireServer("Shutdown", {})
			for _ = 1, 20 do
				folder:WaitForChild("Ready"):FireServer({ junk = true }, 0 / 0)
			end
		end)
		g:waitReady(p)
		local s = g:serverState(p)
		t.ok(s.wallet.yen < 1e9, "the State remote cannot write the wallet")
		t.ok(next(s.monetization.products) == nil, "nothing granted")
		t.ok(g.world.kicked[4705] == nil, "not kicked")
		g:advance(2)
		g:expectNoErrors()
	end)

	t.test("spamming Ready resyncs at most once per 5 s", function(g)
		local p = g:join({ userId = 4708 })
		local realm = g.world:realmOf(p)
		local fulls = 0
		g:inClient(p, function()
			local folder = g.game.ReplicatedStorage:WaitForChild("Remotes")
			folder:WaitForChild("State").OnClientEvent:Connect(function(kind)
				if kind == "full" then
					fulls += 1
				end
			end)
		end)
		g:advance(6)
		local ready = g.game.ReplicatedStorage:FindFirstChild("Remotes"):FindFirstChild("Ready")
		for _ = 1, 30 do
			g.world.scheduler:spawnRealm(realm, function()
				ready:FireServer()
			end)
			g:step()
		end
		g:advance(1)
		t.ok(fulls <= 1, "at most one resync for 30 Ready in 1 s (got " .. fulls .. ")")
		local afterSpam = fulls
		g:advance(6)
		g.world.scheduler:spawnRealm(realm, function()
			ready:FireServer()
		end)
		g:advance(1)
		t.eq(fulls, afterSpam + 1, "a single Ready after 5 s quiet does resync (the counter works)")
		t.ok(g:isReady(p), "the client is still fine")
		g:expectNoErrors()
	end)

	t.test("a flood past the rate limit is RateLimited, does not slow another player, and is kicked past 300", function(g)
		local task = g.world.envBase.task
		local a = g:join({ userId = 4706 })
		local b = g:join({ userId = 4707 })
		g:advance(3)
		local fa = fingerprint(g, a)
		-- 100 commands in one frame from A
		local codes = g:inClient(a, function()
			local remote = g.game.ReplicatedStorage:WaitForChild("Remotes"):WaitForChild("Command")
			local out = { ok = 0, limited = 0, other = 0, threw = 0, err = nil }
			local done = 0
			for _ = 1, 100 do
				task.spawn(function()
					local okCall, ok, code = pcall(function()
						return remote:InvokeServer("Herd.CareAll", {})
					end)
					if not okCall then
						out.threw += 1
						out.err = ok
					elseif code == "RateLimited" then
						out.limited += 1
					elseif ok then
						out.ok += 1
					else
						out.other += 1
					end
					done += 1
				end)
			end
			local waited = 0
			while done < 100 and waited < 20 do
				waited += task.wait()
			end
			out.done = done
			return out
		end)
		t.eq(codes.done, 100, "every flooded call got an answer (threw " .. codes.threw .. ": " .. tostring(codes.err) .. ")")
		t.ok(codes.limited >= 60, "most of the burst is RateLimited (" .. codes.limited .. ")")
		t.ok(codes.ok + codes.other <= 31, "at most the 30-token burst is served (" .. (codes.ok + codes.other) .. ")")
		-- B is not affected, in the same frames as A's next flood
		local cmd = g.game.ReplicatedStorage:FindFirstChild("Remotes"):FindFirstChild("Command")
		g:advance(3)
		for _ = 1, 60 do
			g.world.scheduler:spawnRealm(g.world:realmOf(a), function()
				cmd:InvokeServer("Herd.CareAll", {})
			end)
		end
		local bStart = g.world:now()
		local okB, resB = g:command(b, "Herd.BuyCalf", { offerId = L.firstOffer(g, b) })
		local bTook = g.world:now() - bStart
		t.ok(okB, "B's command succeeds while A floods: " .. tostring(resB))
		t.ok(bTook < 0.5, "B's reply is not delayed (" .. string.format("%.2f", bTook) .. " s)")
		-- after a short pause A is served again (token refill 12/s)
		g:advance(3)
		local r = L.rawInvoke(g, a, "Herd.CareAll", {})
		t.ok(r[2] ~= "RateLimited", "A is served again after the refill (" .. tostring(r[2]) .. ")")
		local fa2 = fingerprint(g, a)
		t.eq(fa2.cows, fa.cows, "the flood did not change A's herd")
		-- a sustained flood: more than 300 RateLimited in 10 s kicks
		-- (fired from a detached client thread: the kick ends the client realm and every thread in it)
		local remote = g.game.ReplicatedStorage:FindFirstChild("Remotes"):FindFirstChild("Command")
		for _ = 1, 400 do
			g.world.scheduler:spawnRealm(g.world:realmOf(a), function()
				remote:InvokeServer("Herd.CareAll", {})
			end)
		end
		g.world:flush()
		g:expectWait(function()
			return g.world.kicked[4706] ~= nil
		end, 5, "the flooder is kicked")
		t.ok(g.world.kicked[4707] == nil, "the other player is not kicked")
		local okB2 = g:command(b, "Herd.CareAll", {})
		t.ok(okB2 ~= nil, "the server still answers B")
		t.ok(g:serverState(b) ~= nil, "B's session is alive")
		g:expectNoErrors()
	end)
end
