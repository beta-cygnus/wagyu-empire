--!strict
-- Shared command error codes (TECH_FRAME §3.6). Return these exact strings from command handlers:
--   return false, Errors.NotFound
local Errors = {
	BadArgs = "BadArgs", -- args missing / wrong type / non-finite / out of range
	NotFound = "NotFound", -- referenced id does not exist (or is not owned)
	InsufficientFunds = "InsufficientFunds",
	Locked = "Locked", -- unlock flag / gate not met
	Full = "Full", -- capacity reached
	Busy = "Busy", -- entity is locked by another activity
	Cooldown = "Cooldown",
	NotReady = "NotReady",
	Requirements = "Requirements", -- a Requirement table is not met
	Invalid = "Invalid", -- well-formed args that are not allowed in the current state
	Forbidden = "Forbidden", -- server-only command invoked by a client
	UnknownCommand = "UnknownCommand",
	Internal = "Internal", -- handler threw; state was rolled back
	RateLimited = "RateLimited",
	Limit = "Limit", -- a hard cap (count / daily limit) reached
}

local list = {
	"BadArgs",
	"NotFound",
	"InsufficientFunds",
	"Locked",
	"Full",
	"Busy",
	"Cooldown",
	"NotReady",
	"Requirements",
	"Invalid",
	"Forbidden",
	"UnknownCommand",
	"Internal",
	"RateLimited",
	"Limit",
}

local byCode: { [string]: boolean } = {}
for _, code in list do
	byCode[code] = true
end

-- True when `code` is one of the shared error codes.
local function isCode(code: any): boolean
	return type(code) == "string" and byCode[code] == true
end

return table.freeze({
	BadArgs = Errors.BadArgs,
	NotFound = Errors.NotFound,
	InsufficientFunds = Errors.InsufficientFunds,
	Locked = Errors.Locked,
	Full = Errors.Full,
	Busy = Errors.Busy,
	Cooldown = Errors.Cooldown,
	NotReady = Errors.NotReady,
	Requirements = Errors.Requirements,
	Invalid = Errors.Invalid,
	Forbidden = Errors.Forbidden,
	UnknownCommand = Errors.UnknownCommand,
	Internal = Errors.Internal,
	RateLimited = Errors.RateLimited,
	Limit = Errors.Limit,
	list = table.freeze(list),
	isCode = isCode,
})
