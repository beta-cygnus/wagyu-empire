local counter = require("./counter")
return {
  bump = function() counter.inc() counter.inc() end,
  read = function() return counter.n end,
}
