--!strict
-- Kernel balance constants (TECH_FRAME §3.7). Everyone may rely on these names.
-- Read at runtime through ctx.config.Balance (tests may inject variants).
local Balance = {
	-- economy anchors
	START_YEN = 3000, -- wallet at a new game and after every Legacy reset (plus Mods "prestige.startYen")
	BASE_PEN_CAPACITY = 2, -- base of Mods "herd.capacity" (consumed by G1)
	REWARD_MIN_INCOME_PER_MIN = 600, -- floor for "minutes of income" rewards (G6a Rewards, G8 packs)

	-- offline progress (kernel sim:catchUp)
	OFFLINE_CAP_BASE = 7200, -- base of Mods "offline.capSeconds" (seconds)
	OFFLINE_EFFICIENCY_BASE = 0.5, -- base of Mods "offline.efficiency" (0..1)
	OFFLINE_MIN_AWAY = 60, -- Offline.Summary is emitted only when away at least this long
	OFFLINE_MAX_EFFICIENCY = 1, -- efficiency is clamped to [0, this]
	-- a saved clock mark (meta.seenMax / meta.lastSeen) more than this far ahead of the server clock is treated as
	-- corrupt and falls back to the server clock (round F); anything closer is honoured as real server clock skew
	MAX_CLOCK_AHEAD = 400 * 86400,

	-- stepping
	ONLINE_MAX_STEP = 1, -- longest online sub-step (seconds)
	OFFLINE_MAX_STEP = 5, -- longest offline / fast-forward sub-step (seconds)
	MAX_STEP_CALL = 600, -- longest dt one sim:step call simulates; any excess is dropped
	MAX_FAST_FORWARD = 86400, -- longest single sim:fastForward call (seconds)

	-- wallet
	INCOME_EMA_HALFLIFE = 120, -- half-life (s) of the income moving average behind Wallet.incomePerMin
	INCOME_SPREAD_HALFLIFE = 900, -- half-life (s) at which earned yen flows from the pending pool into that average
	INCOME_AVG_HALFLIFE = 1800, -- half-life (s) of the slow companion average behind Wallet.incomeAvgPerMin (BH, round D)
	YEN_MAX = 1e15, -- hard ceiling of the wallet (keeps yen an exact integer in doubles)

	-- events
	MAX_EVENT_ROUNDS = 8, -- onEvent cascades dispatched per operation
	MAX_QUEUED_EVENTS = 512, -- cap of the pending queue and of the undrained outbox

	-- diagnostics
	MAX_ERRORS_KEPT = 50, -- isolated system errors kept per state for sim:takeErrors

	-- uniform config-module shape (Balance has no entries)
	list = {} :: { any },
	byId = {} :: { [string]: any },
}

export type Balance = typeof(Balance)

return Balance
