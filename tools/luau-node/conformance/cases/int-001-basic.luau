local name = "W"
print(`hello {name}!`)
print(`{1 + 2}`)
print(`{"a"}{"b"}`)
print(`\{literal}`)
print(`a\nb`)
print(`tick\` end`)
print(`x{`y{1}`}`)
print(`{math.max(1, 2)}|{#{1, 2, 3}}|{1.5}|{true}|{nil}`)
local t = {a = "A", list = {7, 8}}
print(`{t.a} {t.list[2]} {#t.list}`)
print(`plain`, ``, #``)
