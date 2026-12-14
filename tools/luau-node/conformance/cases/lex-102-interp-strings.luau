local name, n = "Bob", 3
print(`hi {name}, you have {n * 2} items`)
print(`nested {`inner {n}`}`)
print(`a {1 + 1} b {"s"} c {nil} d {true}`)
print(`{1.5}{-0.25}`)
print(`\{x}`)
local obj = setmetatable({}, {__tostring = function() return "T" end})
print(`obj: {obj}`)
print(`{n}{n}`, `` == "")
