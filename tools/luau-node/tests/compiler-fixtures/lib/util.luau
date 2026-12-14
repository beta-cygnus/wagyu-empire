local M = {}
local helper = require("./helper")
function M.greet(name: string): string
	return `hello {name}` .. helper.suffix
end
return M
