--!strict
-- id differs from the module name (SCREEN-IDMISMATCH); unlock flag nobody grants (UNLOCK-UNGRANTED).
return {
	id = "Herd",
	title = "Herd",
	order = 1,
	unlock = "sys.herdScreen",
	build = function(app: any)
		return nil
	end,
}
