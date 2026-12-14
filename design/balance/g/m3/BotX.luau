--!nonstrict
-- M3 (round H measurement): the one player skill the pre-round-G bots lack.
-- Round G lesson steps (QuestDefs tut.* with ack = true) are shown with derived entry ack = true and
-- ready = false; a player acknowledges them with Quests.Claim ("Got it"). Bot.claimRewards only claims ready
-- entries, so an unpatched bot waits for the online fallback timer instead of reading the hint.
local X = {}

function X.ackLessons(P)
	local q = P.v.derived.quests
	if q == nil then
		return
	end
	local t = q.tutorial
	if t and t.ack == true and not t.ready and not t.held then
		P.mem.acked = P.mem.acked or {}
		if not P.mem.acked[t.questId] then
			P.mem.acked[t.questId] = true -- one tap per lesson; the claim is idempotent but don't spam it
			P:add("Quests.Claim", { questId = t.questId })
		end
	end
end

return X
