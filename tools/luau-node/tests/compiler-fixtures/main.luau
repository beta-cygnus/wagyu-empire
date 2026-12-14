--!strict
local process = require("@lune/process")
local util = require("./lib/util")
local shapes = require("./lib/shapes")
local again = require("./lib/util")
print("same module:", util == again)
print(util.greet("cow"), shapes.area(3, 4))
print("args:", #process.args, process.args[1])
print("done")
