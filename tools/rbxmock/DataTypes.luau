--!nonstrict
-- Roblox datatypes in pure Luau. Values are frozen tables whose metatable carries __type (read by the
-- env's typeof). Static module: shared by every world.
local D = {}

local sqrt, abs, floor, ceil, sin, cos, acos, asin, atan2 = math.sqrt, math.abs, math.floor, math.ceil, math.sin, math.cos, math.acos, math.asin, math.atan2
local fmt = string.format

local function num(v, default)
	if v == nil then
		return default or 0
	end
	local n = tonumber(v)
	if n == nil then
		error("number expected, got " .. typeof(v), 3)
	end
	return n
end

local function sign(x)
	if x > 0 then
		return 1
	elseif x < 0 then
		return -1
	end
	return 0
end

local function memberError(typeName, k)
	error(tostring(k) .. " is not a valid member of " .. typeName, 3)
end

local function arithError(op, a, b)
	error(fmt("attempt to perform arithmetic (%s) on %s and %s", op, D.typeof(a), D.typeof(b)), 3)
end

function D.typeof(v): string
	local t = type(v)
	if t == "table" or t == "userdata" then
		local mt = getmetatable(v)
		if type(mt) == "table" then
			local n = rawget(mt, "__type")
			if type(n) == "string" then
				return n
			end
		end
	end
	return typeof(v)
end

local function isType(v, mt)
	return type(v) == "table" and getmetatable(v) == mt
end

---------------------------------------------------------------- Vector3
local V3 = { __type = "Vector3" }
local V3m = {}
local function v3(x, y, z)
	return table.freeze(setmetatable({ X = x, Y = y, Z = z }, V3))
end
V3.__index = function(v, k)
	local m = V3m[k]
	if m then
		return m
	end
	if k == "Magnitude" then
		return sqrt(v.X * v.X + v.Y * v.Y + v.Z * v.Z)
	elseif k == "Unit" then
		local m2 = sqrt(v.X * v.X + v.Y * v.Y + v.Z * v.Z)
		if m2 == 0 then
			return v3(0 / 0, 0 / 0, 0 / 0)
		end
		return v3(v.X / m2, v.Y / m2, v.Z / m2)
	end
	memberError("Vector3", k)
end
V3.__add = function(a, b)
	if isType(a, V3) and isType(b, V3) then
		return v3(a.X + b.X, a.Y + b.Y, a.Z + b.Z)
	end
	arithError("add", a, b)
end
V3.__sub = function(a, b)
	if isType(a, V3) and isType(b, V3) then
		return v3(a.X - b.X, a.Y - b.Y, a.Z - b.Z)
	end
	arithError("sub", a, b)
end
V3.__mul = function(a, b)
	if type(a) == "number" and isType(b, V3) then
		return v3(a * b.X, a * b.Y, a * b.Z)
	elseif isType(a, V3) then
		if type(b) == "number" then
			return v3(a.X * b, a.Y * b, a.Z * b)
		elseif isType(b, V3) then
			return v3(a.X * b.X, a.Y * b.Y, a.Z * b.Z)
		end
	end
	arithError("mul", a, b)
end
V3.__div = function(a, b)
	if type(a) == "number" and isType(b, V3) then
		return v3(a / b.X, a / b.Y, a / b.Z)
	elseif isType(a, V3) then
		if type(b) == "number" then
			return v3(a.X / b, a.Y / b, a.Z / b)
		elseif isType(b, V3) then
			return v3(a.X / b.X, a.Y / b.Y, a.Z / b.Z)
		end
	end
	arithError("div", a, b)
end
V3.__idiv = function(a, b)
	local q = V3.__div(a, b)
	return v3(floor(q.X), floor(q.Y), floor(q.Z))
end
V3.__unm = function(a)
	return v3(-a.X, -a.Y, -a.Z)
end
V3.__eq = function(a, b)
	return a.X == b.X and a.Y == b.Y and a.Z == b.Z
end
V3.__tostring = function(a)
	return tostring(a.X) .. ", " .. tostring(a.Y) .. ", " .. tostring(a.Z)
end
function V3m.Lerp(a, b, t)
	return v3(a.X + (b.X - a.X) * t, a.Y + (b.Y - a.Y) * t, a.Z + (b.Z - a.Z) * t)
end
function V3m.Dot(a, b)
	return a.X * b.X + a.Y * b.Y + a.Z * b.Z
end
function V3m.Cross(a, b)
	return v3(a.Y * b.Z - a.Z * b.Y, a.Z * b.X - a.X * b.Z, a.X * b.Y - a.Y * b.X)
end
function V3m.FuzzyEq(a, b, eps)
	eps = eps or 1e-5
	return abs(a.X - b.X) <= eps and abs(a.Y - b.Y) <= eps and abs(a.Z - b.Z) <= eps
end
function V3m.Angle(a, b, axis)
	local c = V3m.Cross(a, b)
	local ang = atan2(c.Magnitude, V3m.Dot(a, b))
	if axis and V3m.Dot(c, axis) < 0 then
		ang = -ang
	end
	return ang
end
function V3m.Min(a, ...)
	local x, y, z = a.X, a.Y, a.Z
	for _, o in ipairs({ ... }) do
		x, y, z = math.min(x, o.X), math.min(y, o.Y), math.min(z, o.Z)
	end
	return v3(x, y, z)
end
function V3m.Max(a, ...)
	local x, y, z = a.X, a.Y, a.Z
	for _, o in ipairs({ ... }) do
		x, y, z = math.max(x, o.X), math.max(y, o.Y), math.max(z, o.Z)
	end
	return v3(x, y, z)
end
function V3m.Abs(a)
	return v3(abs(a.X), abs(a.Y), abs(a.Z))
end
function V3m.Floor(a)
	return v3(floor(a.X), floor(a.Y), floor(a.Z))
end
function V3m.Ceil(a)
	return v3(ceil(a.X), ceil(a.Y), ceil(a.Z))
end
function V3m.Sign(a)
	return v3(sign(a.X), sign(a.Y), sign(a.Z))
end

local NORMALS = {
	Right = { 1, 0, 0 },
	Top = { 0, 1, 0 },
	Back = { 0, 0, 1 },
	Left = { -1, 0, 0 },
	Bottom = { 0, -1, 0 },
	Front = { 0, 0, -1 },
}
D.Vector3 = table.freeze({
	new = function(x, y, z)
		return v3(num(x), num(y), num(z))
	end,
	zero = v3(0, 0, 0),
	one = v3(1, 1, 1),
	xAxis = v3(1, 0, 0),
	yAxis = v3(0, 1, 0),
	zAxis = v3(0, 0, 1),
	FromNormalId = function(n)
		local c = NORMALS[n and n.Name or ""] or { 0, 0, 0 }
		return v3(c[1], c[2], c[3])
	end,
	FromAxis = function(a)
		local name = a and a.Name
		return v3(name == "X" and 1 or 0, name == "Y" and 1 or 0, name == "Z" and 1 or 0)
	end,
})

---------------------------------------------------------------- Vector2
local V2 = { __type = "Vector2" }
local V2m = {}
local function v2(x, y)
	return table.freeze(setmetatable({ X = x, Y = y }, V2))
end
V2.__index = function(v, k)
	local m = V2m[k]
	if m then
		return m
	end
	if k == "Magnitude" then
		return sqrt(v.X * v.X + v.Y * v.Y)
	elseif k == "Unit" then
		local m2 = sqrt(v.X * v.X + v.Y * v.Y)
		if m2 == 0 then
			return v2(0 / 0, 0 / 0)
		end
		return v2(v.X / m2, v.Y / m2)
	end
	memberError("Vector2", k)
end
V2.__add = function(a, b)
	if isType(a, V2) and isType(b, V2) then
		return v2(a.X + b.X, a.Y + b.Y)
	end
	arithError("add", a, b)
end
V2.__sub = function(a, b)
	if isType(a, V2) and isType(b, V2) then
		return v2(a.X - b.X, a.Y - b.Y)
	end
	arithError("sub", a, b)
end
V2.__mul = function(a, b)
	if type(a) == "number" and isType(b, V2) then
		return v2(a * b.X, a * b.Y)
	elseif isType(a, V2) then
		if type(b) == "number" then
			return v2(a.X * b, a.Y * b)
		elseif isType(b, V2) then
			return v2(a.X * b.X, a.Y * b.Y)
		end
	end
	arithError("mul", a, b)
end
V2.__div = function(a, b)
	if type(a) == "number" and isType(b, V2) then
		return v2(a / b.X, a / b.Y)
	elseif isType(a, V2) then
		if type(b) == "number" then
			return v2(a.X / b, a.Y / b)
		elseif isType(b, V2) then
			return v2(a.X / b.X, a.Y / b.Y)
		end
	end
	arithError("div", a, b)
end
V2.__idiv = function(a, b)
	local q = V2.__div(a, b)
	return v2(floor(q.X), floor(q.Y))
end
V2.__unm = function(a)
	return v2(-a.X, -a.Y)
end
V2.__eq = function(a, b)
	return a.X == b.X and a.Y == b.Y
end
V2.__tostring = function(a)
	return tostring(a.X) .. ", " .. tostring(a.Y)
end
function V2m.Lerp(a, b, t)
	return v2(a.X + (b.X - a.X) * t, a.Y + (b.Y - a.Y) * t)
end
function V2m.Dot(a, b)
	return a.X * b.X + a.Y * b.Y
end
function V2m.Cross(a, b)
	return a.X * b.Y - a.Y * b.X
end
function V2m.FuzzyEq(a, b, eps)
	eps = eps or 1e-5
	return abs(a.X - b.X) <= eps and abs(a.Y - b.Y) <= eps
end
function V2m.Angle(a, b, isSigned)
	local ang = atan2(V2m.Cross(a, b), V2m.Dot(a, b))
	if not isSigned then
		ang = abs(ang)
	end
	return ang
end
function V2m.Min(a, ...)
	local x, y = a.X, a.Y
	for _, o in ipairs({ ... }) do
		x, y = math.min(x, o.X), math.min(y, o.Y)
	end
	return v2(x, y)
end
function V2m.Max(a, ...)
	local x, y = a.X, a.Y
	for _, o in ipairs({ ... }) do
		x, y = math.max(x, o.X), math.max(y, o.Y)
	end
	return v2(x, y)
end
function V2m.Abs(a)
	return v2(abs(a.X), abs(a.Y))
end
function V2m.Floor(a)
	return v2(floor(a.X), floor(a.Y))
end
function V2m.Ceil(a)
	return v2(ceil(a.X), ceil(a.Y))
end
function V2m.Sign(a)
	return v2(sign(a.X), sign(a.Y))
end
D.Vector2 = table.freeze({
	new = function(x, y)
		return v2(num(x), num(y))
	end,
	zero = v2(0, 0),
	one = v2(1, 1),
	xAxis = v2(1, 0),
	yAxis = v2(0, 1),
})

---------------------------------------------------------------- CFrame
-- Raw fields: X Y Z and rotation r00..r22 at array indices 1..9 (row major).
local CF = { __type = "CFrame" }
local CFm = {}
local function cf(x, y, z, r)
	local t = { X = x, Y = y, Z = z, r[1], r[2], r[3], r[4], r[5], r[6], r[7], r[8], r[9] }
	return table.freeze(setmetatable(t, CF))
end
local IDR = { 1, 0, 0, 0, 1, 0, 0, 0, 1 }
local function rot(c)
	return { c[1], c[2], c[3], c[4], c[5], c[6], c[7], c[8], c[9] }
end
local function mul3(a, b)
	return {
		a[1] * b[1] + a[2] * b[4] + a[3] * b[7],
		a[1] * b[2] + a[2] * b[5] + a[3] * b[8],
		a[1] * b[3] + a[2] * b[6] + a[3] * b[9],
		a[4] * b[1] + a[5] * b[4] + a[6] * b[7],
		a[4] * b[2] + a[5] * b[5] + a[6] * b[8],
		a[4] * b[3] + a[5] * b[6] + a[6] * b[9],
		a[7] * b[1] + a[8] * b[4] + a[9] * b[7],
		a[7] * b[2] + a[8] * b[5] + a[9] * b[8],
		a[7] * b[3] + a[8] * b[6] + a[9] * b[9],
	}
end
local function rx(a)
	local c, s = cos(a), sin(a)
	return { 1, 0, 0, 0, c, -s, 0, s, c }
end
local function ry(a)
	local c, s = cos(a), sin(a)
	return { c, 0, s, 0, 1, 0, -s, 0, c }
end
local function rz(a)
	local c, s = cos(a), sin(a)
	return { c, -s, 0, s, c, 0, 0, 0, 1 }
end
local function toQuat(r)
	local tr = r[1] + r[5] + r[9]
	local w, x, y, z
	if tr > 0 then
		local s = sqrt(tr + 1) * 2
		w, x, y, z = 0.25 * s, (r[8] - r[6]) / s, (r[3] - r[7]) / s, (r[4] - r[2]) / s
	elseif r[1] > r[5] and r[1] > r[9] then
		local s = sqrt(1 + r[1] - r[5] - r[9]) * 2
		w, x, y, z = (r[8] - r[6]) / s, 0.25 * s, (r[2] + r[4]) / s, (r[3] + r[7]) / s
	elseif r[5] > r[9] then
		local s = sqrt(1 + r[5] - r[1] - r[9]) * 2
		w, x, y, z = (r[3] - r[7]) / s, (r[2] + r[4]) / s, 0.25 * s, (r[6] + r[8]) / s
	else
		local s = sqrt(1 + r[9] - r[1] - r[5]) * 2
		w, x, y, z = (r[4] - r[2]) / s, (r[3] + r[7]) / s, (r[6] + r[8]) / s, 0.25 * s
	end
	return w, x, y, z
end
local function fromQuat(w, x, y, z)
	local n = sqrt(w * w + x * x + y * y + z * z)
	if n == 0 then
		return rot(IDR)
	end
	w, x, y, z = w / n, x / n, y / n, z / n
	return {
		1 - 2 * (y * y + z * z),
		2 * (x * y - z * w),
		2 * (x * z + y * w),
		2 * (x * y + z * w),
		1 - 2 * (x * x + z * z),
		2 * (y * z - x * w),
		2 * (x * z - y * w),
		2 * (y * z + x * w),
		1 - 2 * (x * x + y * y),
	}
end
local function lookAtR(eye, target, up)
	up = up or D.Vector3.yAxis
	local look = target - eye
	if look.Magnitude < 1e-9 then
		return rot(IDR)
	end
	look = look.Unit
	local right = look:Cross(up)
	if right.Magnitude < 1e-9 then
		right = look:Cross(v3(0, 0, 1))
		if right.Magnitude < 1e-9 then
			right = look:Cross(v3(1, 0, 0))
		end
	end
	right = right.Unit
	local up2 = right:Cross(look).Unit
	return { right.X, up2.X, -look.X, right.Y, up2.Y, -look.Y, right.Z, up2.Z, -look.Z }
end
local function cfMulV(c, v)
	return v3(
		c[1] * v.X + c[2] * v.Y + c[3] * v.Z + c.X,
		c[4] * v.X + c[5] * v.Y + c[6] * v.Z + c.Y,
		c[7] * v.X + c[8] * v.Y + c[9] * v.Z + c.Z
	)
end
local function inverse(c)
	local r = { c[1], c[4], c[7], c[2], c[5], c[8], c[3], c[6], c[9] }
	local x, y, z = c.X, c.Y, c.Z
	return cf(
		-(r[1] * x + r[2] * y + r[3] * z),
		-(r[4] * x + r[5] * y + r[6] * z),
		-(r[7] * x + r[8] * y + r[9] * z),
		r
	)
end
local function cfMul(a, b)
	local p = cfMulV(a, v3(b.X, b.Y, b.Z))
	return cf(p.X, p.Y, p.Z, mul3(a, b))
end
CF.__index = function(c, k)
	local m = CFm[k]
	if m then
		return m
	end
	if k == "Position" or k == "p" then
		return v3(c.X, c.Y, c.Z)
	elseif k == "LookVector" or k == "lookVector" then
		return v3(-c[3], -c[6], -c[9])
	elseif k == "RightVector" or k == "XVector" then
		return v3(c[1], c[4], c[7])
	elseif k == "UpVector" or k == "YVector" then
		return v3(c[2], c[5], c[8])
	elseif k == "ZVector" then
		return v3(c[3], c[6], c[9])
	elseif k == "Rotation" then
		return cf(0, 0, 0, rot(c))
	end
	memberError("CFrame", k)
end
CF.__mul = function(a, b)
	if isType(a, CF) then
		if isType(b, CF) then
			return cfMul(a, b)
		elseif isType(b, V3) then
			return cfMulV(a, b)
		end
	end
	arithError("mul", a, b)
end
CF.__add = function(a, b)
	if isType(a, CF) and isType(b, V3) then
		return cf(a.X + b.X, a.Y + b.Y, a.Z + b.Z, rot(a))
	end
	arithError("add", a, b)
end
CF.__sub = function(a, b)
	if isType(a, CF) and isType(b, V3) then
		return cf(a.X - b.X, a.Y - b.Y, a.Z - b.Z, rot(a))
	end
	arithError("sub", a, b)
end
CF.__eq = function(a, b)
	if a.X ~= b.X or a.Y ~= b.Y or a.Z ~= b.Z then
		return false
	end
	for i = 1, 9 do
		if a[i] ~= b[i] then
			return false
		end
	end
	return true
end
CF.__tostring = function(c)
	local parts = { tostring(c.X), tostring(c.Y), tostring(c.Z) }
	for i = 1, 9 do
		table.insert(parts, tostring(c[i]))
	end
	return table.concat(parts, ", ")
end
function CFm.Inverse(c)
	return inverse(c)
end
function CFm.ToWorldSpace(c, ...)
	local out = {}
	for i, o in ipairs({ ... }) do
		out[i] = cfMul(c, o)
	end
	return table.unpack(out)
end
function CFm.ToObjectSpace(c, ...)
	local inv = inverse(c)
	local out = {}
	for i, o in ipairs({ ... }) do
		out[i] = cfMul(inv, o)
	end
	return table.unpack(out)
end
function CFm.PointToWorldSpace(c, ...)
	local out = {}
	for i, v in ipairs({ ... }) do
		out[i] = cfMulV(c, v)
	end
	return table.unpack(out)
end
function CFm.PointToObjectSpace(c, ...)
	local inv = inverse(c)
	local out = {}
	for i, v in ipairs({ ... }) do
		out[i] = cfMulV(inv, v)
	end
	return table.unpack(out)
end
function CFm.VectorToWorldSpace(c, ...)
	local out = {}
	for i, v in ipairs({ ... }) do
		out[i] = v3(c[1] * v.X + c[2] * v.Y + c[3] * v.Z, c[4] * v.X + c[5] * v.Y + c[6] * v.Z, c[7] * v.X + c[8] * v.Y + c[9] * v.Z)
	end
	return table.unpack(out)
end
function CFm.VectorToObjectSpace(c, ...)
	local out = {}
	for i, v in ipairs({ ... }) do
		out[i] = v3(c[1] * v.X + c[4] * v.Y + c[7] * v.Z, c[2] * v.X + c[5] * v.Y + c[8] * v.Z, c[3] * v.X + c[6] * v.Y + c[9] * v.Z)
	end
	return table.unpack(out)
end
function CFm.GetComponents(c)
	return c.X, c.Y, c.Z, c[1], c[2], c[3], c[4], c[5], c[6], c[7], c[8], c[9]
end
CFm.components = CFm.GetComponents
function CFm.ToEulerAnglesXYZ(c)
	local b = asin(math.clamp(c[3], -1, 1))
	local a = atan2(-c[6], c[9])
	local g = atan2(-c[2], c[1])
	return a, b, g
end
function CFm.ToEulerAnglesYXZ(c)
	local a = asin(math.clamp(-c[6], -1, 1))
	local b = atan2(c[3], c[9])
	local g = atan2(c[4], c[5])
	return a, b, g
end
CFm.ToOrientation = CFm.ToEulerAnglesYXZ
function CFm.ToAxisAngle(c)
	local w, x, y, z = toQuat(c)
	if w < 0 then
		w, x, y, z = -w, -x, -y, -z
	end
	local angle = 2 * acos(math.clamp(w, -1, 1))
	local s = sqrt(math.max(0, 1 - w * w))
	if s < 1e-9 then
		return v3(1, 0, 0), 0
	end
	return v3(x / s, y / s, z / s), angle
end
function CFm.Lerp(a, b, t)
	local w1, x1, y1, z1 = toQuat(a)
	local w2, x2, y2, z2 = toQuat(b)
	local d = w1 * w2 + x1 * x2 + y1 * y2 + z1 * z2
	if d < 0 then
		w2, x2, y2, z2, d = -w2, -x2, -y2, -z2, -d
	end
	local k1, k2
	if d > 0.9995 then
		k1, k2 = 1 - t, t
	else
		local th = acos(math.clamp(d, -1, 1))
		local s = sin(th)
		k1, k2 = sin((1 - t) * th) / s, sin(t * th) / s
	end
	local r = fromQuat(w1 * k1 + w2 * k2, x1 * k1 + x2 * k2, y1 * k1 + y2 * k2, z1 * k1 + z2 * k2)
	return cf(a.X + (b.X - a.X) * t, a.Y + (b.Y - a.Y) * t, a.Z + (b.Z - a.Z) * t, r)
end
function CFm.Orthonormalize(c)
	local xv = v3(c[1], c[4], c[7]).Unit
	local yv = v3(c[2], c[5], c[8])
	yv = (yv - xv * xv:Dot(yv)).Unit
	local zv = xv:Cross(yv)
	return cf(c.X, c.Y, c.Z, { xv.X, yv.X, zv.X, xv.Y, yv.Y, zv.Y, xv.Z, yv.Z, zv.Z })
end
function CFm.FuzzyEq(a, b, eps)
	eps = eps or 1e-5
	if abs(a.X - b.X) > eps or abs(a.Y - b.Y) > eps or abs(a.Z - b.Z) > eps then
		return false
	end
	for i = 1, 9 do
		if abs(a[i] - b[i]) > eps then
			return false
		end
	end
	return true
end

local function anglesXYZ(a, b, g)
	return cf(0, 0, 0, mul3(mul3(rx(num(a)), ry(num(b))), rz(num(g))))
end
local function anglesYXZ(a, b, g)
	return cf(0, 0, 0, mul3(mul3(ry(num(b)), rx(num(a))), rz(num(g))))
end
D.CFrame = table.freeze({
	new = function(...)
		local n = select("#", ...)
		local a, b, c = ...
		if n == 0 then
			return cf(0, 0, 0, IDR)
		elseif n == 1 then
			return cf(a.X, a.Y, a.Z, IDR)
		elseif n == 2 then
			return cf(a.X, a.Y, a.Z, lookAtR(a, b))
		elseif n == 3 then
			return cf(num(a), num(b), num(c), IDR)
		elseif n == 7 then
			local _, _, _, qx, qy, qz, qw = ...
			return cf(num(a), num(b), num(c), fromQuat(qw, qx, qy, qz))
		elseif n == 12 then
			local args = { ... }
			return cf(num(a), num(b), num(c), { args[4], args[5], args[6], args[7], args[8], args[9], args[10], args[11], args[12] })
		end
		error("Invalid number of arguments: " .. n, 2)
	end,
	lookAt = function(at, target, up)
		return cf(at.X, at.Y, at.Z, lookAtR(at, target, up))
	end,
	Angles = anglesXYZ,
	fromEulerAnglesXYZ = anglesXYZ,
	fromEulerAnglesYXZ = anglesYXZ,
	fromOrientation = anglesYXZ,
	fromEulerAngles = function(a, b, g, order)
		return anglesXYZ(a, b, g)
	end,
	fromAxisAngle = function(axis, angle)
		local u = axis.Unit
		local h = num(angle) / 2
		local s = sin(h)
		return cf(0, 0, 0, fromQuat(cos(h), u.X * s, u.Y * s, u.Z * s))
	end,
	fromMatrix = function(pos, vx, vy, vz)
		vz = vz or vx:Cross(vy)
		return cf(pos.X, pos.Y, pos.Z, { vx.X, vy.X, vz.X, vx.Y, vy.Y, vz.Y, vx.Z, vy.Z, vz.Z })
	end,
	identity = cf(0, 0, 0, IDR),
})

---------------------------------------------------------------- Color3
local C3 = { __type = "Color3" }
local C3m = {}
local function c3(r, g, b)
	return table.freeze(setmetatable({ R = r, G = g, B = b }, C3))
end
C3.__index = function(_, k)
	local m = C3m[k]
	if m then
		return m
	end
	if k == "r" or k == "g" or k == "b" then
		return nil
	end
	memberError("Color3", k)
end
C3.__eq = function(a, b)
	return a.R == b.R and a.G == b.G and a.B == b.B
end
C3.__tostring = function(c)
	return tostring(c.R) .. ", " .. tostring(c.G) .. ", " .. tostring(c.B)
end
function C3m.Lerp(a, b, t)
	return c3(a.R + (b.R - a.R) * t, a.G + (b.G - a.G) * t, a.B + (b.B - a.B) * t)
end
function C3m.ToHSV(c)
	local r, g, b = c.R, c.G, c.B
	local mx, mn = math.max(r, g, b), math.min(r, g, b)
	local d = mx - mn
	local h = 0
	if d > 0 then
		if mx == r then
			h = ((g - b) / d) % 6
		elseif mx == g then
			h = (b - r) / d + 2
		else
			h = (r - g) / d + 4
		end
		h = h / 6
	end
	local s = mx == 0 and 0 or d / mx
	return h, s, mx
end
function C3m.ToHex(c)
	local function byte(v)
		return math.clamp(floor(v * 255 + 0.5), 0, 255)
	end
	return fmt("%02X%02X%02X", byte(c.R), byte(c.G), byte(c.B))
end
local function fromHSV(h, s, v)
	h = (num(h) % 1) * 6
	s, v = num(s), num(v)
	local i = floor(h)
	local f = h - i
	local p, q, t = v * (1 - s), v * (1 - s * f), v * (1 - s * (1 - f))
	if i == 0 then
		return c3(v, t, p)
	elseif i == 1 then
		return c3(q, v, p)
	elseif i == 2 then
		return c3(p, v, t)
	elseif i == 3 then
		return c3(p, q, v)
	elseif i == 4 then
		return c3(t, p, v)
	end
	return c3(v, p, q)
end
D.Color3 = table.freeze({
	new = function(r, g, b)
		return c3(num(r), num(g), num(b))
	end,
	fromRGB = function(r, g, b)
		return c3(num(r) / 255, num(g) / 255, num(b) / 255)
	end,
	fromHSV = fromHSV,
	fromHex = function(hex)
		local h = string.gsub(tostring(hex), "^#", "")
		if #h == 3 then
			h = string.rep(string.sub(h, 1, 1), 2) .. string.rep(string.sub(h, 2, 2), 2) .. string.rep(string.sub(h, 3, 3), 2)
		end
		if #h ~= 6 or not string.match(h, "^%x+$") then
			error("Unable to convert characters to hex value", 2)
		end
		return c3(tonumber(string.sub(h, 1, 2), 16) / 255, tonumber(string.sub(h, 3, 4), 16) / 255, tonumber(string.sub(h, 5, 6), 16) / 255)
	end,
	toHSV = function(c)
		return C3m.ToHSV(c)
	end,
})

---------------------------------------------------------------- UDim / UDim2
local UD = { __type = "UDim" }
local function udim(s, o)
	return table.freeze(setmetatable({ Scale = s, Offset = o }, UD))
end
UD.__index = function(_, k)
	memberError("UDim", k)
end
UD.__add = function(a, b)
	return udim(a.Scale + b.Scale, a.Offset + b.Offset)
end
UD.__sub = function(a, b)
	return udim(a.Scale - b.Scale, a.Offset - b.Offset)
end
UD.__unm = function(a)
	return udim(-a.Scale, -a.Offset)
end
UD.__eq = function(a, b)
	return a.Scale == b.Scale and a.Offset == b.Offset
end
UD.__tostring = function(a)
	return tostring(a.Scale) .. ", " .. tostring(a.Offset)
end
D.UDim = table.freeze({
	new = function(s, o)
		return udim(num(s), num(o))
	end,
})

local UD2 = { __type = "UDim2" }
local UD2m = {}
local function udim2(xs, xo, ys, yo)
	return table.freeze(setmetatable({ X = udim(xs, xo), Y = udim(ys, yo) }, UD2))
end
UD2.__index = function(u, k)
	local m = UD2m[k]
	if m then
		return m
	end
	if k == "Width" then
		return u.X
	elseif k == "Height" then
		return u.Y
	end
	memberError("UDim2", k)
end
UD2.__add = function(a, b)
	return udim2(a.X.Scale + b.X.Scale, a.X.Offset + b.X.Offset, a.Y.Scale + b.Y.Scale, a.Y.Offset + b.Y.Offset)
end
UD2.__sub = function(a, b)
	return udim2(a.X.Scale - b.X.Scale, a.X.Offset - b.X.Offset, a.Y.Scale - b.Y.Scale, a.Y.Offset - b.Y.Offset)
end
UD2.__unm = function(a)
	return udim2(-a.X.Scale, -a.X.Offset, -a.Y.Scale, -a.Y.Offset)
end
UD2.__eq = function(a, b)
	return a.X == b.X and a.Y == b.Y
end
UD2.__tostring = function(a)
	return "{" .. tostring(a.X) .. "}, {" .. tostring(a.Y) .. "}"
end
function UD2m.Lerp(a, b, t)
	return udim2(
		a.X.Scale + (b.X.Scale - a.X.Scale) * t,
		a.X.Offset + (b.X.Offset - a.X.Offset) * t,
		a.Y.Scale + (b.Y.Scale - a.Y.Scale) * t,
		a.Y.Offset + (b.Y.Offset - a.Y.Offset) * t
	)
end
D.UDim2 = table.freeze({
	new = function(a, b, c, d)
		if isType(a, UD) then
			return udim2(a.Scale, a.Offset, b.Scale, b.Offset)
		end
		return udim2(num(a), num(b), num(c), num(d))
	end,
	fromScale = function(x, y)
		return udim2(num(x), 0, num(y), 0)
	end,
	fromOffset = function(x, y)
		return udim2(0, num(x), 0, num(y))
	end,
})

---------------------------------------------------------------- Rect, NumberRange, sequences
local RECT = { __type = "Rect" }
RECT.__index = function(_, k)
	memberError("Rect", k)
end
RECT.__eq = function(a, b)
	return a.Min == b.Min and a.Max == b.Max
end
RECT.__tostring = function(r)
	return tostring(r.Min) .. ", " .. tostring(r.Max)
end
D.Rect = table.freeze({
	new = function(a, b, c, d)
		local mn, mx
		if isType(a, V2) then
			mn, mx = a, b
		else
			mn, mx = v2(num(a), num(b)), v2(num(c), num(d))
		end
		return table.freeze(setmetatable({ Min = mn, Max = mx, Width = mx.X - mn.X, Height = mx.Y - mn.Y }, RECT))
	end,
})

local NR = { __type = "NumberRange" }
NR.__index = function(_, k)
	memberError("NumberRange", k)
end
NR.__eq = function(a, b)
	return a.Min == b.Min and a.Max == b.Max
end
NR.__tostring = function(r)
	return tostring(r.Min) .. " " .. tostring(r.Max) .. " "
end
D.NumberRange = table.freeze({
	new = function(mn, mx)
		mn = num(mn)
		mx = num(mx, mn)
		if mx < mn then
			error("NumberRange: invalid range", 2)
		end
		return table.freeze(setmetatable({ Min = mn, Max = mx }, NR))
	end,
})

local NSK = { __type = "NumberSequenceKeypoint" }
NSK.__index = function(_, k)
	memberError("NumberSequenceKeypoint", k)
end
NSK.__eq = function(a, b)
	return a.Time == b.Time and a.Value == b.Value and a.Envelope == b.Envelope
end
local function nsk(t, v, e)
	return table.freeze(setmetatable({ Time = num(t), Value = num(v), Envelope = num(e) }, NSK))
end
D.NumberSequenceKeypoint = table.freeze({ new = nsk })

local CSK = { __type = "ColorSequenceKeypoint" }
CSK.__index = function(_, k)
	memberError("ColorSequenceKeypoint", k)
end
CSK.__eq = function(a, b)
	return a.Time == b.Time and a.Value == b.Value
end
local function csk(t, c)
	return table.freeze(setmetatable({ Time = num(t), Value = c }, CSK))
end
D.ColorSequenceKeypoint = table.freeze({ new = csk })

local function seqCheck(kps, what)
	if #kps < 2 then
		error(what .. ": requires at least 2 keypoints", 3)
	end
	if kps[1].Time ~= 0 or kps[#kps].Time ~= 1 then
		error(what .. ": must start at time 0 and end at time 1", 3)
	end
	for i = 2, #kps do
		if kps[i].Time < kps[i - 1].Time then
			error(what .. ": keypoints must be ordered by time", 3)
		end
	end
end

local NS = { __type = "NumberSequence" }
NS.__index = function(_, k)
	memberError("NumberSequence", k)
end
NS.__eq = function(a, b)
	if #a.Keypoints ~= #b.Keypoints then
		return false
	end
	for i, k in ipairs(a.Keypoints) do
		if k ~= b.Keypoints[i] then
			return false
		end
	end
	return true
end
D.NumberSequence = table.freeze({
	new = function(a, b)
		local kps
		if type(a) == "table" and not isType(a, NSK) then
			kps = table.clone(a)
			seqCheck(kps, "NumberSequence")
		else
			local v0 = num(a)
			local v1 = num(b, v0)
			kps = { nsk(0, v0, 0), nsk(1, v1, 0) }
		end
		return table.freeze(setmetatable({ Keypoints = table.freeze(kps) }, NS))
	end,
})

local CS = { __type = "ColorSequence" }
CS.__index = function(_, k)
	memberError("ColorSequence", k)
end
CS.__eq = function(a, b)
	if #a.Keypoints ~= #b.Keypoints then
		return false
	end
	for i, k in ipairs(a.Keypoints) do
		if k ~= b.Keypoints[i] then
			return false
		end
	end
	return true
end
D.ColorSequence = table.freeze({
	new = function(a, b)
		local kps
		if isType(a, C3) then
			kps = { csk(0, a), csk(1, b or a) }
		else
			kps = table.clone(a)
			seqCheck(kps, "ColorSequence")
		end
		return table.freeze(setmetatable({ Keypoints = table.freeze(kps) }, CS))
	end,
})

---------------------------------------------------------------- Enum (static; data from M2 via D.setEnums)
local EnumItemMT = { __type = "EnumItem" }
local EnumMT = { __type = "Enum" }
local EnumsMT = { __type = "Enums" }
local enumObjects = {}
local enumsLoaded = false
D.onUnknownEnum = nil -- function(enumName, itemName?) set by the current world

local SEED = {
	EasingStyle = { Linear = 0, Sine = 1, Back = 2, Quad = 3, Quart = 4, Quint = 5, Bounce = 6, Elastic = 7, Exponential = 8, Circular = 9, Cubic = 10 },
	EasingDirection = { In = 0, Out = 1, InOut = 2 },
	MembershipType = { None = 0, BuildersClub = 1, TurboBuildersClub = 2, OutrageousBuildersClub = 3, Premium = 4 },
	UserInputState = { Begin = 0, Change = 1, End = 2, Cancel = 3, None = 4 },
	UserInputType = { MouseButton1 = 0, MouseButton2 = 1, MouseButton3 = 2, MouseWheel = 3, MouseMovement = 4, Touch = 7, Keyboard = 8, Focus = 9, Accelerometer = 10, Gyro = 11, Gamepad1 = 12, TextInput = 20, None = 22 },
	FontWeight = { Thin = 100, ExtraLight = 200, Light = 300, Regular = 400, Medium = 500, SemiBold = 600, Bold = 700, ExtraBold = 800, Heavy = 900 },
	FontStyle = { Normal = 0, Italic = 1 },
	RaycastFilterType = { Exclude = 0, Include = 1 },
	PlaybackState = { Begin = 0, Delayed = 1, Playing = 2, Paused = 3, Completed = 4, Cancelled = 5 },
	NormalId = { Right = 0, Top = 1, Back = 2, Left = 3, Bottom = 4, Front = 5 },
	Axis = { X = 0, Y = 1, Z = 2 },
	ProductPurchaseDecision = { NotProcessedYet = 0, PurchaseGranted = 1 },
	HumanoidStateType = { FallingDown = 0, Running = 8, Jumping = 3, Dead = 15, None = 18, Physics = 16, Freefall = 5, Landed = 7, Seated = 13 },
	HumanoidRigType = { R6 = 0, R15 = 1 },
}

local function newEnumItem(enum, name, value)
	local item = setmetatable({ Name = name, Value = value, EnumType = enum }, EnumItemMT)
	enum._items[name] = item
	table.insert(enum._list, item)
	if value > enum._max then
		enum._max = value
	end
	return table.freeze(item)
end

local function newEnum(name, items)
	local e = setmetatable({ _name = name, _items = {}, _list = {}, _max = -1 }, EnumMT)
	enumObjects[name] = e
	if items then
		local names = {}
		for n in pairs(items) do
			table.insert(names, n)
		end
		table.sort(names, function(a, b)
			if items[a] == items[b] then
				return a < b
			end
			return items[a] < items[b]
		end)
		for _, n in ipairs(names) do
			newEnumItem(e, n, items[n])
		end
	end
	return e
end

EnumItemMT.__index = function(item, k)
	if k == "IsA" then
		return function(self, enumName)
			return rawget(self, "EnumType")._name == enumName
		end
	end
	error(tostring(k) .. " is not a valid member of \"" .. tostring(item) .. "\"", 2)
end
EnumItemMT.__tostring = function(item)
	return "Enum." .. rawget(item, "EnumType")._name .. "." .. rawget(item, "Name")
end

local EnumMethods = {}
function EnumMethods.GetEnumItems(self)
	return table.clone(rawget(self, "_list"))
end
function EnumMethods.FromName(self, name)
	return rawget(self, "_items")[name]
end
function EnumMethods.FromValue(self, value)
	for _, it in ipairs(rawget(self, "_list")) do
		if it.Value == value then
			return it
		end
	end
	return nil
end
EnumMT.__index = function(self, k)
	local m = EnumMethods[k]
	if m then
		return m
	end
	local items = rawget(self, "_items")
	local it = items[k]
	if it then
		return it
	end
	if type(k) ~= "string" then
		error(tostring(k) .. " is not a valid member of \"Enum." .. rawget(self, "_name") .. "\"", 2)
	end
	if enumsLoaded and D.onUnknownEnum then
		D.onUnknownEnum(rawget(self, "_name"), k)
	end
	return newEnumItem(self, k, rawget(self, "_max") + 1)
end
EnumMT.__tostring = function(self)
	return rawget(self, "_name")
end

local EnumRoot = setmetatable({}, EnumsMT)
EnumsMT.__index = function(_, k)
	if k == "GetEnums" then
		return function()
			local out = {}
			for _, e in pairs(enumObjects) do
				table.insert(out, e)
			end
			table.sort(out, function(a, b)
				return rawget(a, "_name") < rawget(b, "_name")
			end)
			return out
		end
	end
	local e = enumObjects[k]
	if e then
		return e
	end
	if type(k) ~= "string" then
		error(tostring(k) .. " is not a valid member of Enum", 2)
	end
	if enumsLoaded and D.onUnknownEnum then
		D.onUnknownEnum(k, nil)
	end
	return newEnum(k, nil)
end
EnumsMT.__newindex = function()
	error("Enum is read only", 2)
end
EnumsMT.__tostring = function()
	return "Enums"
end

local function loadEnumData(data)
	for name, items in pairs(data) do
		local e = enumObjects[name]
		if e == nil then
			newEnum(name, items)
		else
			local names = {}
			for n in pairs(items) do
				table.insert(names, n)
			end
			table.sort(names)
			for _, n in ipairs(names) do
				if rawget(e, "_items")[n] == nil then
					newEnumItem(e, n, items[n])
				end
			end
		end
	end
end
loadEnumData(SEED)

D.Enum = EnumRoot
-- Install the class database's enum table ({ [enumName] = { [itemName] = value } }); afterwards unknown
-- enums / items are reported through D.onUnknownEnum (still created on demand so code keeps running).
function D.setEnums(data)
	if type(data) == "table" then
		loadEnumData(data)
		enumsLoaded = true
	end
end

---------------------------------------------------------------- TweenInfo
local TI = { __type = "TweenInfo" }
TI.__index = function(_, k)
	memberError("TweenInfo", k)
end
TI.__eq = function(a, b)
	return a.Time == b.Time and a.EasingStyle == b.EasingStyle and a.EasingDirection == b.EasingDirection and a.RepeatCount == b.RepeatCount and a.Reverses == b.Reverses and a.DelayTime == b.DelayTime
end
TI.__tostring = function(t)
	return fmt("Time:%s DelayTime:%s RepeatCount:%s Reverses:%s EasingDirection:%s EasingStyle:%s", tostring(t.Time), tostring(t.DelayTime), tostring(t.RepeatCount), t.Reverses and "True" or "False", t.EasingDirection.Name, t.EasingStyle.Name)
end
D.TweenInfo = table.freeze({
	new = function(time, style, dir, repeatCount, reverses, delayTime)
		return table.freeze(setmetatable({
			Time = num(time, 1),
			EasingStyle = style or EnumRoot.EasingStyle.Quad,
			EasingDirection = dir or EnumRoot.EasingDirection.Out,
			RepeatCount = num(repeatCount, 0),
			Reverses = reverses == true,
			DelayTime = num(delayTime, 0),
		}, TI))
	end,
})

---------------------------------------------------------------- BrickColor
local PALETTE = {
	{ 1, "White", 242, 243, 243 },
	{ 5, "Brick yellow", 215, 197, 154 },
	{ 18, "Nougat", 204, 142, 105 },
	{ 21, "Bright red", 196, 40, 28 },
	{ 23, "Bright blue", 13, 105, 172 },
	{ 24, "Bright yellow", 245, 205, 48 },
	{ 26, "Black", 27, 42, 53 },
	{ 28, "Dark green", 40, 127, 71 },
	{ 37, "Bright green", 75, 151, 75 },
	{ 38, "Dark orange", 160, 95, 53 },
	{ 102, "Medium blue", 110, 153, 202 },
	{ 106, "Bright orange", 218, 133, 65 },
	{ 119, "Br. yellowish green", 164, 189, 71 },
	{ 141, "Earth green", 39, 70, 45 },
	{ 153, "Sand red", 149, 121, 119 },
	{ 192, "Reddish brown", 105, 64, 40 },
	{ 194, "Medium stone grey", 163, 162, 165 },
	{ 199, "Dark stone grey", 99, 95, 98 },
	{ 217, "Brown", 124, 92, 70 },
	{ 1001, "Institutional white", 248, 248, 248 },
	{ 1002, "Mid gray", 205, 205, 205 },
	{ 1003, "Really black", 17, 17, 17 },
	{ 1004, "Really red", 255, 0, 0 },
	{ 1005, "Deep orange", 255, 176, 0 },
	{ 1007, "Dusty Rose", 163, 75, 75 },
	{ 1009, "New Yeller", 255, 255, 0 },
	{ 1010, "Really blue", 0, 0, 255 },
	{ 1016, "Pink", 255, 102, 204 },
	{ 1018, "Teal", 18, 238, 212 },
	{ 1019, "Toothpaste", 0, 255, 255 },
	{ 1020, "Lime green", 0, 255, 0 },
	{ 1031, "Royal purple", 98, 37, 209 },
	{ 1032, "Hot pink", 255, 0, 191 },
}
local BC = { __type = "BrickColor" }
BC.__index = function(_, k)
	memberError("BrickColor", k)
end
BC.__eq = function(a, b)
	return a.Number == b.Number
end
BC.__tostring = function(b)
	return b.Name
end
local bcCache = {}
local function bc(entry)
	local cached = bcCache[entry[1]]
	if cached then
		return cached
	end
	local col = c3(entry[3] / 255, entry[4] / 255, entry[5] / 255)
	local v = table.freeze(setmetatable({ Number = entry[1], Name = entry[2], Color = col, r = col.R, g = col.G, b = col.B }, BC))
	bcCache[entry[1]] = v
	return v
end
local function bcNearest(r, g, b)
	local best, bestD = PALETTE[17], math.huge
	for _, e in ipairs(PALETTE) do
		local d = (e[3] / 255 - r) ^ 2 + (e[4] / 255 - g) ^ 2 + (e[5] / 255 - b) ^ 2
		if d < bestD then
			best, bestD = e, d
		end
	end
	return bc(best)
end
local function bcBy(key, idx)
	for _, e in ipairs(PALETTE) do
		if e[idx] == key then
			return bc(e)
		end
	end
	return bc(PALETTE[17])
end
local brickRandom = 0
D.BrickColor = table.freeze({
	new = function(a, b, c)
		if type(a) == "string" then
			return bcBy(a, 2)
		elseif isType(a, C3) then
			return bcNearest(a.R, a.G, a.B)
		elseif b ~= nil then
			return bcNearest(num(a), num(b), num(c))
		end
		return bcBy(num(a), 1)
	end,
	palette = function(i)
		return bc(PALETTE[(num(i) % #PALETTE) + 1])
	end,
	random = function()
		brickRandom = brickRandom + 1
		return bc(PALETTE[(brickRandom * 7) % #PALETTE + 1])
	end,
	White = function()
		return bcBy(1, 1)
	end,
	Gray = function()
		return bcBy(194, 1)
	end,
	DarkGray = function()
		return bcBy(199, 1)
	end,
	Black = function()
		return bcBy(26, 1)
	end,
	Red = function()
		return bcBy(21, 1)
	end,
	Yellow = function()
		return bcBy(24, 1)
	end,
	Green = function()
		return bcBy(28, 1)
	end,
	Blue = function()
		return bcBy(23, 1)
	end,
})

---------------------------------------------------------------- Font (mutable, like Roblox)
local FONT = { __type = "Font" }
FONT.__index = function(f, k)
	if k == "Bold" then
		return rawget(f, "Weight").Value >= 600
	end
	memberError("Font", k)
end
FONT.__newindex = function(f, k, v)
	if k == "Bold" then
		rawset(f, "Weight", v and EnumRoot.FontWeight.Bold or EnumRoot.FontWeight.Regular)
		return
	end
	memberError("Font", k)
end
FONT.__eq = function(a, b)
	return a.Family == b.Family and a.Weight == b.Weight and a.Style == b.Style
end
FONT.__tostring = function(f)
	return "Font { Family = " .. f.Family .. ", Weight = " .. f.Weight.Name .. ", Style = " .. f.Style.Name .. " }"
end
local function font(family, weight, style)
	return setmetatable({ Family = tostring(family), Weight = weight or EnumRoot.FontWeight.Regular, Style = style or EnumRoot.FontStyle.Normal }, FONT)
end
D.Font = table.freeze({
	new = font,
	fromEnum = function(e)
		local name = e and e.Name or "SourceSans"
		local weight = nil
		if string.find(name, "Bold") then
			weight = EnumRoot.FontWeight.Bold
		end
		return font("rbxasset://fonts/families/" .. name .. ".json", weight, nil)
	end,
	fromName = function(name, weight, style)
		return font("rbxasset://fonts/families/" .. tostring(name) .. ".json", weight, style)
	end,
	fromId = function(id, weight, style)
		return font("rbxassetid://" .. tostring(id), weight, style)
	end,
})

---------------------------------------------------------------- Random (deterministic xorshift32 x2)
local RND = { __type = "Random" }
local RNDm = {}
RND.__index = function(_, k)
	local m = RNDm[k]
	if m then
		return m
	end
	memberError("Random", k)
end
RND.__tostring = function()
	return "Random"
end
local function xs(self)
	local x = self._s
	x = bit32.bxor(x, bit32.lshift(x, 13))
	x = bit32.bxor(x, bit32.rshift(x, 17))
	x = bit32.bxor(x, bit32.lshift(x, 5))
	self._s = x
	return x
end
local function unit(self)
	local hi = bit32.rshift(xs(self), 5)
	local lo = bit32.rshift(xs(self), 6)
	return (hi * 67108864 + lo) / 9007199254740992
end
function RNDm.NextNumber(self, mn, mx)
	mn = num(mn, 0)
	mx = num(mx, 1)
	return mn + (mx - mn) * unit(self)
end
function RNDm.NextInteger(self, mn, mx)
	mn, mx = floor(num(mn)), floor(num(mx))
	if mx < mn then
		error("invalid argument #2 to 'NextInteger' (interval is empty)", 2)
	end
	return mn + floor(unit(self) * (mx - mn + 1))
end
function RNDm.NextUnitVector(self)
	local z = 2 * unit(self) - 1
	local t = 2 * math.pi * unit(self)
	local r = sqrt(1 - z * z)
	return v3(r * cos(t), r * sin(t), z)
end
function RNDm.Shuffle(self, t)
	for i = #t, 2, -1 do
		local j = RNDm.NextInteger(self, 1, i)
		t[i], t[j] = t[j], t[i]
	end
end
function RNDm.Clone(self)
	return setmetatable({ _s = self._s }, RND)
end
local randomCounter = 0
local function seedState(seed)
	local s = floor(abs(seed)) % 4294967296
	s = bit32.bxor(s, 0x9E3779B9)
	if s == 0 then
		s = 0x12345678
	end
	return s
end
D.Random = table.freeze({
	new = function(seed)
		if seed == nil then
			randomCounter = randomCounter + 1
			seed = randomCounter * 7919
		end
		local r = setmetatable({ _s = seedState(num(seed)) }, RND)
		for _ = 1, 4 do
			xs(r)
		end
		return r
	end,
})

---------------------------------------------------------------- DateTime
local function daysFromCivil(y, m, d)
	if m <= 2 then
		y = y - 1
	end
	local era = floor(y / 400)
	local yoe = y - era * 400
	local mp = (m + 9) % 12
	local doy = floor((153 * mp + 2) / 5) + d - 1
	local doe = yoe * 365 + floor(yoe / 4) - floor(yoe / 100) + doy
	return era * 146097 + doe - 719468
end
local function civilFromDays(z)
	z = z + 719468
	local era = floor(z / 146097)
	local doe = z - era * 146097
	local yoe = floor((doe - floor(doe / 1460) + floor(doe / 36524) - floor(doe / 146096)) / 365)
	local y = yoe + era * 400
	local doy = doe - (365 * yoe + floor(yoe / 4) - floor(yoe / 100))
	local mp = floor((5 * doy + 2) / 153)
	local d = doy - floor((153 * mp + 2) / 5) + 1
	local m = mp < 10 and mp + 3 or mp - 9
	if m <= 2 then
		y = y + 1
	end
	return y, m, d
end
D._daysFromCivil = daysFromCivil
D._civilFromDays = civilFromDays

local DT = { __type = "DateTime" }
local DTm = {}
DT.__index = function(_, k)
	local m = DTm[k]
	if m then
		return m
	end
	memberError("DateTime", k)
end
DT.__eq = function(a, b)
	return a.UnixTimestampMillis == b.UnixTimestampMillis
end
DT.__lt = function(a, b)
	return a.UnixTimestampMillis < b.UnixTimestampMillis
end
DT.__le = function(a, b)
	return a.UnixTimestampMillis <= b.UnixTimestampMillis
end
DT.__tostring = function(d)
	return tostring(d.UnixTimestampMillis)
end
local function dtMillis(ms)
	ms = floor(ms)
	return table.freeze(setmetatable({ UnixTimestampMillis = ms, UnixTimestamp = floor(ms / 1000) }, DT))
end
function DTm.ToUniversalTime(d)
	local ms = d.UnixTimestampMillis
	local days = floor(ms / 86400000)
	local rem = ms - days * 86400000
	local y, m, dd = civilFromDays(days)
	return {
		Year = y,
		Month = m,
		Day = dd,
		Hour = floor(rem / 3600000),
		Minute = floor(rem / 60000) % 60,
		Second = floor(rem / 1000) % 60,
		Millisecond = rem % 1000,
	}
end
DTm.ToLocalTime = DTm.ToUniversalTime
function DTm.ToIsoDate(d)
	local t = DTm.ToUniversalTime(d)
	return fmt("%04d-%02d-%02dT%02d:%02d:%02dZ", t.Year, t.Month, t.Day, t.Hour, t.Minute, t.Second)
end
local MONTHS = { "January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December" }
local DAYS = { "Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday" }
function DTm.FormatUniversalTime(d, format, _locale)
	local t = DTm.ToUniversalTime(d)
	local wd = (floor(d.UnixTimestampMillis / 86400000) + 4) % 7 + 1
	local h12 = t.Hour % 12
	if h12 == 0 then
		h12 = 12
	end
	local tokens = {
		YYYY = fmt("%04d", t.Year),
		YY = fmt("%02d", t.Year % 100),
		MMMM = MONTHS[t.Month],
		MMM = string.sub(MONTHS[t.Month], 1, 3),
		MM = fmt("%02d", t.Month),
		M = tostring(t.Month),
		DD = fmt("%02d", t.Day),
		D = tostring(t.Day),
		dddd = DAYS[wd],
		ddd = string.sub(DAYS[wd], 1, 3),
		HH = fmt("%02d", t.Hour),
		H = tostring(t.Hour),
		hh = fmt("%02d", h12),
		h = tostring(h12),
		mm = fmt("%02d", t.Minute),
		m = tostring(t.Minute),
		ss = fmt("%02d", t.Second),
		s = tostring(t.Second),
		SSS = fmt("%03d", t.Millisecond),
		A = t.Hour < 12 and "AM" or "PM",
		a = t.Hour < 12 and "am" or "pm",
	}
	local order = { "YYYY", "YY", "MMMM", "MMM", "MM", "M", "DD", "D", "dddd", "ddd", "HH", "H", "hh", "h", "mm", "m", "ss", "s", "SSS", "A", "a" }
	local out = {}
	local i = 1
	local n = #format
	while i <= n do
		local matched = false
		for _, tok in ipairs(order) do
			if string.sub(format, i, i + #tok - 1) == tok then
				table.insert(out, tokens[tok])
				i = i + #tok
				matched = true
				break
			end
		end
		if not matched then
			table.insert(out, string.sub(format, i, i))
			i = i + 1
		end
	end
	return table.concat(out)
end
DTm.FormatLocalTime = DTm.FormatUniversalTime
local function fromUniversal(y, mo, d, h, mi, s, ms)
	local days = daysFromCivil(num(y), num(mo, 1), num(d, 1))
	return dtMillis(days * 86400000 + num(h) * 3600000 + num(mi) * 60000 + num(s) * 1000 + num(ms))
end
D.DateTime = table.freeze({
	now = function()
		return dtMillis(os.time() * 1000)
	end,
	fromUnixTimestamp = function(s)
		return dtMillis(num(s) * 1000)
	end,
	fromUnixTimestampMillis = function(ms)
		return dtMillis(num(ms))
	end,
	fromUniversalTime = fromUniversal,
	fromLocalTime = fromUniversal,
	fromIsoDate = function(s)
		local y, mo, d, h, mi, sec = string.match(tostring(s), "^(%d+)-(%d+)-(%d+)T(%d+):(%d+):(%d+)")
		if not y then
			return nil
		end
		local ms = string.match(tostring(s), "^%d+-%d+-%d+T%d+:%d+:%d+%.(%d+)")
		local msn = 0
		if ms then
			msn = floor(tonumber("0." .. ms) * 1000 + 0.5)
		end
		return fromUniversal(tonumber(y), tonumber(mo), tonumber(d), tonumber(h), tonumber(mi), tonumber(sec), msn)
	end,
})
D._dtMillis = dtMillis

---------------------------------------------------------------- Ray, Region3
local RAY = { __type = "Ray" }
local RAYm = {}
RAY.__index = function(r, k)
	local m = RAYm[k]
	if m then
		return m
	end
	if k == "Unit" then
		return table.freeze(setmetatable({ Origin = r.Origin, Direction = r.Direction.Unit }, RAY))
	end
	memberError("Ray", k)
end
RAY.__tostring = function(r)
	return "{" .. tostring(r.Origin) .. "}, {" .. tostring(r.Direction) .. "}"
end
function RAYm.ClosestPoint(r, p)
	local u = r.Direction.Unit
	local t = math.max(0, (p - r.Origin):Dot(u))
	return r.Origin + u * t
end
function RAYm.Distance(r, p)
	return (p - RAYm.ClosestPoint(r, p)).Magnitude
end
D.Ray = table.freeze({
	new = function(o, d)
		return table.freeze(setmetatable({ Origin = o or v3(0, 0, 0), Direction = d or v3(0, 0, 0) }, RAY))
	end,
})

local R3 = { __type = "Region3" }
R3.__index = function(r, k)
	if k == "ExpandToGrid" then
		return function(self)
			return self
		end
	end
	memberError("Region3", k)
end
D.Region3 = table.freeze({
	new = function(mn, mx)
		mn = mn or v3(0, 0, 0)
		mx = mx or v3(0, 0, 0)
		local c = (mn + mx) / 2
		return table.freeze(setmetatable({ CFrame = cf(c.X, c.Y, c.Z, IDR), Size = mx - mn }, R3))
	end,
})

---------------------------------------------------------------- RaycastParams, OverlapParams, PhysicalProperties
local RP = { __type = "RaycastParams" }
RP.__index = function(_, k)
	if k == "AddToFilter" then
		return function(self, v)
			local list = rawget(self, "FilterDescendantsInstances")
			if type(v) == "table" then
				for _, x in ipairs(v) do
					table.insert(list, x)
				end
			else
				table.insert(list, v)
			end
		end
	end
	memberError("RaycastParams", k)
end
D.RaycastParams = table.freeze({
	new = function()
		return setmetatable({
			FilterDescendantsInstances = {},
			FilterType = EnumRoot.RaycastFilterType.Exclude,
			IgnoreWater = false,
			CollisionGroup = "Default",
			RespectCanCollide = false,
			BruteForceAllSlow = false,
		}, RP)
	end,
})
local OP = { __type = "OverlapParams" }
OP.__index = function(_, k)
	if k == "AddToFilter" then
		return RP.__index(nil, "AddToFilter")
	end
	memberError("OverlapParams", k)
end
D.OverlapParams = table.freeze({
	new = function()
		return setmetatable({
			FilterDescendantsInstances = {},
			FilterType = EnumRoot.RaycastFilterType.Exclude,
			MaxParts = 0,
			CollisionGroup = "Default",
			RespectCanCollide = false,
			BruteForceAllSlow = false,
		}, OP)
	end,
})
local PP = { __type = "PhysicalProperties" }
PP.__index = function(_, k)
	memberError("PhysicalProperties", k)
end
D.PhysicalProperties = table.freeze({
	new = function(a, f, e, fw, ew)
		if type(a) ~= "number" then
			return table.freeze(setmetatable({ Density = 0.7, Friction = 0.3, Elasticity = 0.5, FrictionWeight = 1, ElasticityWeight = 1 }, PP))
		end
		return table.freeze(setmetatable({ Density = a, Friction = num(f, 0.3), Elasticity = num(e, 0.5), FrictionWeight = num(fw, 1), ElasticityWeight = num(ew, 1) }, PP))
	end,
})

-- True for any value made by this module (immutable datatypes and EnumItems): remotes pass them through.
local DATATYPE_MTS = { V3, V2, CF, C3, UD, UD2, RECT, NR, NSK, CSK, NS, CS, TI, BC, FONT, RND, DT, RAY, R3, RP, OP, PP, EnumItemMT, EnumMT }
local isDT = {}
for _, mt in ipairs(DATATYPE_MTS) do
	isDT[mt] = true
end
function D.isDataType(v): boolean
	return type(v) == "table" and isDT[getmetatable(v)] == true
end

return D
