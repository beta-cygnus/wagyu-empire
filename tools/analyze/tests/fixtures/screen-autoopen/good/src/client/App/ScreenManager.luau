local ScreenManager = {}
function ScreenManager.autoOpenPass(entries: any, open: any)
	for _, e in entries do
		if e.module.autoOpen == true then
			open(e.id)
		end
	end
end
return ScreenManager
