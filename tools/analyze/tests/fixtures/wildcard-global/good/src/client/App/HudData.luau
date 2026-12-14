local HudData = {}
function HudData.globalLine(kind: string, payload: any): string?
	if kind == "A5Landed" then
		return "A5!"
	elseif kind == "Milestone" then
		return "Milestone!"
	end
	return nil
end
return HudData
