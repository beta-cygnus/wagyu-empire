--!strict
-- Ranch enamel pins. Coordinates are percentages of a square, drawn back to front.
local Pins = {}
local rgb = Color3.fromRGB
local ink, ivory, gold, red = rgb(56,34,43), rgb(255,249,224), rgb(255,187,44), rgb(225,64,63)
local pink, mint, sky, wood = rgb(255,152,152), rgb(53,198,147), rgb(65,176,246), rgb(169,86,47)
local colors: {[string]: Color3} = {
	Butcher = pink, Herd = mint, CalfShop = gold, Store = rgb(255,122,71), Market = rgb(255,115,143),
	Facilities = sky, Collection = rgb(183,135,255), Quests = rgb(129,222,95),
	Daily = pink, Achievements = gold, Staff = sky, Processing = mint, Breeding = pink,
	Contracts = gold, Research = sky, Retail = mint, Prestige = gold, Leaderboard = mint,
	Social = pink, Settings = rgb(146,182,212),
}
function Pins.color(id: string): Color3
	return colors[id] or gold
end
function Pins.draw(parent: GuiObject, id: string): boolean
	if not colors[id] and not table.find({"brush","kit","speed","gravity","auto_brush","auto_buy","auto_sell","Yen"},id) then return false end
	local art = Instance.new("Frame")
	art.Name = "Enamel"
	art.BackgroundTransparency = 1
	art.AnchorPoint = Vector2.new(0.5,0.5)
	art.Position = UDim2.fromScale(0.5,0.5)
	art.Size = UDim2.fromScale(1,1)
	local square = Instance.new("UIAspectRatioConstraint")
	square.Parent = art
	local function shape(x:number,y:number,w:number,h:number,c:Color3,r:number?,angle:number?)
		local f = Instance.new("Frame")
		f.AnchorPoint = art.AnchorPoint
		f.Position = UDim2.fromScale(x/100,y/100)
		f.Size = UDim2.fromScale(w/100,h/100)
		f.BackgroundColor3 = c
		f.BorderSizePixel = 0
		f.Rotation = angle or 0
		local curve = Instance.new("UICorner")
		curve.CornerRadius = UDim.new(r or 0.22,0)
		curve.Parent = f
		f.Parent = art
	end
	local function pin(x:number,y:number,w:number,h:number,c:Color3,r:number?,angle:number?)
		shape(x,y,w+8,h+8,ink,r,angle)
		shape(x,y,w,h,c,r,angle)
	end
	local function coin(x:number,y:number,d:number)
		pin(x,y,d,d,gold,0.5)
		shape(x,y,d*0.75,d*0.75,rgb(234,126,19),0.5)
		shape(x,y,d*0.45,d*0.45,ivory,0.12,45)
	end
	if id == "Herd" or id == "CalfShop" or id == "Breeding" then
		for _,s in {-1,1} do
			pin(50+34*s,37,21,16,wood,0.48,-s*28)
			pin(50+24*s,22,10,18,ivory,0.4,-s*24)
		end
		pin(50,52,63,64,if id=="CalfShop" then wood else ink,0.44)
		shape(48,43,13,42,ivory,0.48,12)
		for _,x in {32,68} do
			shape(x,47,12,15,ivory,0.5)
			shape(x,49,8,10,ink,0.5)
		end
		pin(50,70,56,28,pink,0.5)
		for _,x in {39,61} do shape(x,70,7,10,ink,0.5) end
		if id=="CalfShop" then coin(78,77,30) end
		if id=="Breeding" then pin(78,74,21,21,red,0.2,45) end
	elseif id=="Butcher" then
		pin(50,51,78,56,ivory,0.46,-36)
		shape(50,51,68,45,red,0.48,-36)
		shape(41,58,22,22,ivory,0.5)
		shape(41,58,12,12,pink,0.5)
		shape(64,41,6,28,ivory,0.48,-35)
	elseif id=="Market" or id=="auto_sell" then
		pin(51,57,13,75,wood,0.3,42)
		pin(63,36,55,27,gold,0.2,42)
		for _,s in {-1,1} do pin(63+s*19,36+s*17,11,36,red,0.22,42) end
		pin(26,85,34,7,gold,0.25)
	elseif id=="Store" or id=="Retail" or id=="auto_buy" then
		pin(50,58,67,60,ivory,0.14)
		shape(50,69,25,39,wood)
		for i=-2,2 do pin(50+i*16,34,15,32,if i%2==0 then red else ivory,0.4) end
		coin(73,73,31)
	elseif id=="Facilities" then
		pin(50,60,65,56,red,0.1)
		pin(50,69,32,38,wood,0.08)
		for _,s in {-1,1} do
			shape(50,69,5,42,ivory,0.1,40*s)
			pin(50+s*19,30,46,13,gold,0.25,34*s)
		end
	elseif id=="Quests" or id=="Contracts" or id=="Research" then
		pin(50,53,60,71,ivory,0.15)
		pin(50,18,29,12,gold)
		shape(41,61,13,27,mint,0.3,-45)
		shape(59,53,13,45,mint,0.3,36)
	elseif id=="Collection" then
		pin(50,50,68,74,rgb(126,83,200),0.14,-8)
		shape(28,54,6,69,ivory,0.18,-8)
		coin(58,48,35)
	elseif id=="Daily" or id=="kit" then
		pin(50,61,69,51,red)
		pin(50,36,78,18,red)
		shape(50,55,15,63,gold)
		for _,s in {-1,1} do pin(50+s*12,20,20,11,gold,0.5,-s*26) end
	elseif id=="brush" or id=="auto_brush" then
		pin(57,40,16,64,wood,0.4,36)
		pin(39,69,51,27,gold,0.2,36)
		pin(47,55,59,13,red,0.2,36)
	elseif id=="speed" or id=="gravity" then
		for i=1,4 do pin(50,10+16*i,65,10,if id=="speed" then red else sky,0.5,-14) end
	elseif id=="Settings" or id=="Processing" then
		for _,a in {0,45,90,135} do shape(50,50,19,88,ink,0.15,a) end
		pin(50,50,57,57,sky,0.5)
		shape(50,50,28,28,ink,0.5)
	elseif id=="Staff" or id=="Social" then
		pin(50,73,64,30,sky,0.45)
		pin(50,43,45,43,ivory,0.5)
		pin(50,24,42,19,gold,0.38)
		pin(50,33,71,7,gold)
		for _,x in {41,59} do shape(x,47,6,9,ink,0.5) end
	elseif id=="Yen" then coin(50,50,78)
	else
		pin(50,42,76,32,gold,0.5)
		pin(50,48,12,64,wood)
		pin(50,39,49,48,gold,0.4)
		shape(50,39,18,18,ivory,0.15,45)
		pin(50,82,47,10,gold)
	end
	art.Parent = parent
	return true
end
return Pins
