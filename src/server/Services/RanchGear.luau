--!strict
-- One server-authored accessory per character. Restore the character's own movement settings on removal.
local Gear = {}
local function mount(character: Model, humanoid: Humanoid, id: string?)
	local old = character:FindFirstChild("RanchGear")
	if old then
		local speed, height, power = old:GetAttribute("Speed"), old:GetAttribute("Height"), old:GetAttribute("Power")
		if speed then humanoid.WalkSpeed = speed end
		if height then humanoid.JumpHeight = height end
		if power then humanoid.JumpPower = power end
		old:Destroy()
	end
	if not id then return end
	local bag = id == "kit"
	local anchor = if bag then character:FindFirstChild("UpperTorso") or character:FindFirstChild("Torso")
		else character:FindFirstChild("RightHand") or character:FindFirstChild("Right Arm")
	if not anchor or not anchor:IsA("BasePart") then return end
	local model = Instance.new("Model")
	model.Name = "RanchGear"
	model:SetAttribute("Item", id)
	local function part(size: Vector3, at: CFrame, color: Color3, glow: boolean?)
		local p = Instance.new("Part")
		p.Size, p.Color = size, color
		p.Material = if glow then Enum.Material.Neon else Enum.Material.SmoothPlastic
		p.CanCollide, p.CanTouch, p.CanQuery, p.Massless = false, false, false, true
		p.CFrame = (anchor :: BasePart).CFrame * at
		local weld = Instance.new("WeldConstraint")
		weld.Part0, weld.Part1, weld.Parent = anchor :: BasePart, p, p
		p.Parent = model
	end
	local gold, leather = Color3.fromRGB(255,190,66), Color3.fromRGB(117,55,29)
	if bag then
		part(Vector3.new(1.5,1.3,0.6), CFrame.new(0,0,0.75), leather)
		part(Vector3.new(1.55,0.45,0.68), CFrame.new(0,0.35,0.75), Color3.fromRGB(45,135,95))
		part(Vector3.new(0.3,0.32,0.08), CFrame.new(0,0.12,1.12), gold)
	elseif id == "brush" then
		part(Vector3.new(0.2,0.2,1.5), CFrame.new(0,0,-0.45), leather)
		part(Vector3.new(0.75,0.2,0.82), CFrame.new(0,0,-1.1), gold)
		for i = -2, 2 do
			part(Vector3.new(0.68,0.28,0.09), CFrame.new(0,-0.21,-1.1+i*0.15), Color3.fromRGB(255,244,195))
		end
	else
		local fast = id == "speed"
		if fast then
			model:SetAttribute("Speed", humanoid.WalkSpeed)
			humanoid.WalkSpeed *= 1.4
		else
			model:SetAttribute("Height", humanoid.JumpHeight)
			model:SetAttribute("Power", humanoid.JumpPower)
			humanoid.JumpHeight *= 2
			humanoid.JumpPower *= math.sqrt(2)
		end
		local color = if fast then Color3.fromRGB(255,85,38) else Color3.fromRGB(66,206,255)
		for i = 0, 23 do
			part(Vector3.new(0.15,0.15,0.53), CFrame.Angles(0,i*math.pi/4,0)*CFrame.new(0.61,i*0.055-0.28,0), color, true)
		end
	end
	model.Parent = character
end

function Gear.start(service: any)
	task.spawn(function()
		while task.wait(0.4) do
			for _, player in service.loadedPlayers() do
				local character = player.Character
				local hum = character and character:FindFirstChildOfClass("Humanoid")
				local state = service.getState(player)
				local ranch = state and state.monetization and state.monetization.ranch
				if ranch and hum then
					local old = character:FindFirstChild("RanchGear")
					if (old and old:GetAttribute("Item")) ~= ranch.equipped then mount(character, hum, ranch.equipped) end
				end
			end
		end
	end)
end
return Gear
