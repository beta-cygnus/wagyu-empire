--!strict
-- Net/Remotes (G8): remote names + accessors. Folder ReplicatedStorage.Remotes, created by the server.
--
-- | Remote  | Type           | Direction       | Payload                                                       |
-- | Command | RemoteFunction | client -> server| (name: string, args: table?) -> (ok: boolean, result: any, detail: any?) |
-- | State   | RemoteEvent    | server -> client| ("full", state, serverNow) | ("patch", ops, serverNow)          |
-- | Events  | RemoteEvent    | server -> client| ({ {n = name, p = payload} })                                 |
-- | Ready   | RemoteEvent    | client -> server| () once the client listeners are connected                    |
-- | Global  | RemoteEvent    | server -> all   | (kind: string, payload: table)                                |

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

export type RemoteName = "Command" | "State" | "Events" | "Ready" | "Global"
export type PatchOp = { p: string, v: any? }
export type WireEvent = { n: string, p: any? }

local Remotes = {}

Remotes.FOLDER_NAME = "Remotes"
Remotes.Names = {
	Command = "Command",
	State = "State",
	Events = "Events",
	Ready = "Ready",
	Global = "Global",
}

local CLASS: { [string]: string } = {
	Command = "RemoteFunction",
	State = "RemoteEvent",
	Events = "RemoteEvent",
	Ready = "RemoteEvent",
	Global = "RemoteEvent",
}
local ORDER = { "Command", "State", "Events", "Ready", "Global" }

local cachedFolder: Folder? = nil
local cached: { [string]: Instance } = {}

-- SERVER ONLY. Creates the folder and the five remotes; idempotent. Returns the folder.
function Remotes.setup(): Folder
	assert(RunService:IsServer(), "Remotes.setup is server-only")
	local existing = ReplicatedStorage:FindFirstChild(Remotes.FOLDER_NAME)
	local folder: Folder
	if existing and existing:IsA("Folder") then
		folder = existing :: Folder
	else
		local created = Instance.new("Folder")
		created.Name = Remotes.FOLDER_NAME
		folder = created
	end
	for _, name in ORDER do
		local remote = folder:FindFirstChild(name)
		if remote == nil or remote.ClassName ~= CLASS[name] then
			if remote then
				remote:Destroy()
			end
			local made = Instance.new(CLASS[name])
			made.Name = name
			made.Parent = folder
			remote = made
		end
		cached[name] = remote :: Instance
	end
	if folder.Parent ~= ReplicatedStorage then
		folder.Parent = ReplicatedStorage
	end
	cachedFolder = folder
	return folder
end

-- Yields until the folder exists (client); returns immediately on the server after setup.
function Remotes.folder(): Folder
	local f = cachedFolder
	if f and f.Parent then
		return f
	end
	local found = ReplicatedStorage:WaitForChild(Remotes.FOLDER_NAME) :: Folder
	cachedFolder = found
	return found
end

-- Yields until the remote exists; errors on an unknown name.
function Remotes.get(name: RemoteName): Instance
	local class = CLASS[name]
	if class == nil then
		error(`Remotes.get: unknown remote "{tostring(name)}"`, 2)
	end
	local hit = cached[name]
	if hit and hit.Parent then
		return hit
	end
	local remote = Remotes.folder():WaitForChild(name)
	cached[name] = remote
	return remote
end

function Remotes.command(): RemoteFunction
	return Remotes.get("Command") :: RemoteFunction
end

function Remotes.state(): RemoteEvent
	return Remotes.get("State") :: RemoteEvent
end

function Remotes.events(): RemoteEvent
	return Remotes.get("Events") :: RemoteEvent
end

function Remotes.ready(): RemoteEvent
	return Remotes.get("Ready") :: RemoteEvent
end

function Remotes.global(): RemoteEvent
	return Remotes.get("Global") :: RemoteEvent
end

return Remotes
