local ScreenManager = {}
function ScreenManager.openAll(entries: any, open: any)
	for _, e in entries do
		if e.order > 0 then
			open(e.id)
		end
	end
end
return ScreenManager
