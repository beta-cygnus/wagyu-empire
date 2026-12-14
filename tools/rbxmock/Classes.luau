--!nonstrict
-- Class database (M2, HEADLESS_FRAME 4.2).
--   local Classes = require("./Classes")
--   local db = Classes.build(D, Enum)      -- D = DataTypes module, Enum = D.Enum (optional)
--   db.get(className) -> ClassDef?          members merged down the inheritance chain, cached
--   db.isA(className, ancestor) -> boolean
--   db.services : { [className]: true }
-- ClassDef = { name, super, creatable, service, props = { [n] = { type, default, readonly } },
--              events = { [n] = true }, methods = { [n] = true } }
-- Extras: db.raw(name) (own members only), db.names() (sorted), db.stats(), db.enums (Enums data),
--         db.problems (inconsistencies found while building; empty when the data is sound).
--
-- Property type names (what Instance.luau typeMatches understands):
--   "string" "number" "boolean" "function" (callbacks) "any"
--   "Instance" or "Instance:<ClassName>"
--   "Enum.<EnumName>"   (the core checks the "Enum." prefix; see ENUM_PREFIX)
--   datatype names exactly as typeof() reports them: "Vector3" "CFrame" "Color3" "UDim2" "UDim" "Vector2"
--   "Rect" "NumberRange" "NumberSequence" "ColorSequence" "BrickColor" "Font" "PhysicalProperties" "Ray" ...
-- Defaults that are datatypes are built with the D constructors here, at build time.
local ClassesGui = require("./ClassesGui")
local Classes3D = require("./Classes3D")
local ClassesMisc = require("./ClassesMisc")
local EnumsData = require("./Enums")

local Classes = {}

-- The core (Instance.luau typeMatches) recognises "Enum.<Name>"; change here if the core adopts another form.
local ENUM_PREFIX = "Enum."
Classes.ENUM_PREFIX = ENUM_PREFIX
Classes.enums = EnumsData

function Classes.build(D, Enum)
	assert(type(D) == "table", "Classes.build(D, Enum): DataTypes module expected")
	-- Enum items used as defaults must carry the real values: install the enum data first.
	if type(D.setEnums) == "function" then
		D.setEnums(EnumsData)
	end
	Enum = Enum or D.Enum

	local raw = {}
	local order = {}
	local problems = {}

	local function problem(msg)
		table.insert(problems, msg)
	end

	local C = {}
	C.D = D
	C.Enum = Enum

	-- C.T("Font") -> "Enum.Font" (type name for an enum property)
	function C.T(enumName)
		if EnumsData[enumName] == nil then
			problem("type refers to unknown enum " .. tostring(enumName))
		end
		return ENUM_PREFIX .. enumName
	end

	-- C.E("Font", "Legacy") -> the EnumItem (only items present in Enums.luau)
	function C.E(enumName, itemName)
		local data = EnumsData[enumName]
		if data == nil or data[itemName] == nil then
			problem("default refers to unknown enum item " .. tostring(enumName) .. "." .. tostring(itemName))
			return nil
		end
		if Enum then
			return Enum[enumName][itemName]
		end
		return nil
	end

	-- C.En("Font", "Legacy") -> { "Enum.Font", <EnumItem> } ; C.En("Font") -> { "Enum.Font" } (no default)
	function C.En(enumName, itemName, readonly)
		local t = C.T(enumName)
		if itemName ~= nil then
			return { t, C.E(enumName, itemName), readonly }
		end
		return { t, nil, readonly }
	end

	-- shorthands for datatype defaults
	function C.V2(x, y)
		return D.Vector2.new(x or 0, y or 0)
	end
	function C.V3(x, y, z)
		return D.Vector3.new(x or 0, y or 0, z or 0)
	end
	function C.U2(a, b, c, d)
		return D.UDim2.new(a or 0, b or 0, c or 0, d or 0)
	end
	function C.U(s, o)
		return D.UDim.new(s or 0, o or 0)
	end
	function C.RGB(r, g, b)
		return D.Color3.fromRGB(r, g, b)
	end
	function C.CF()
		return D.CFrame.new()
	end

	-- C.merge(a, b, ...) -> new table with every key of the given tables (later wins)
	function C.merge(...)
		local out = {}
		for i = 1, select("#", ...) do
			local t = select(i, ...)
			if t then
				for k, v in pairs(t) do
					out[k] = v
				end
			end
		end
		return out
	end

	local function toSet(list, what, className)
		local s = {}
		if list then
			for _, n in ipairs(list) do
				if s[n] then
					problem("duplicate " .. what .. " " .. className .. "." .. n)
				end
				s[n] = true
			end
		end
		return s
	end

	-- C.class(name, super, flags, props, methods, events)
	--   flags: nil | { abstract = true } | { service = true } | { notCreatable = true }
	--   props: { [Name] = { type, default?, readonly? } }
	function C.class(name, super, flags, props, methods, events)
		if raw[name] then
			problem("duplicate class " .. name)
		end
		flags = flags or {}
		local p = {}
		for k, spec in pairs(props or {}) do
			if type(spec) ~= "table" or type(spec[1]) ~= "string" then
				problem("bad property spec " .. name .. "." .. tostring(k))
			else
				local ro = spec[3]
				p[k] = { type = spec[1], default = spec[2], readonly = ro and true or nil }
			end
		end
		local def = {
			name = name,
			super = super,
			creatable = not (flags.abstract or flags.service or flags.notCreatable),
			service = flags.service and true or nil,
			abstract = flags.abstract and true or nil,
			props = p,
			methods = toSet(methods, "method", name),
			events = toSet(events, "event", name),
		}
		raw[name] = def
		table.insert(order, name)
		return def
	end

	ClassesMisc(C, D, Enum)
	ClassesGui(C, D, Enum)
	Classes3D(C, D, Enum)

	-- consistency checks
	local services = {}
	for _, name in ipairs(order) do
		local def = raw[name]
		if name ~= "Instance" then
			if def.super == nil then
				problem("class " .. name .. " has no superclass")
			elseif raw[def.super] == nil then
				problem("class " .. name .. " extends unknown class " .. tostring(def.super))
			end
		end
		if def.service then
			services[name] = true
		end
		for pn, pd in pairs(def.props) do
			if string.sub(pd.type, 1, #ENUM_PREFIX) == ENUM_PREFIX and pd.default ~= nil then
				local en = string.sub(pd.type, #ENUM_PREFIX + 1)
				if D.typeof(pd.default) ~= "EnumItem" or tostring(pd.default.EnumType) ~= en then
					problem("default of " .. name .. "." .. pn .. " is not an Enum." .. en .. " item")
				end
			elseif pd.default ~= nil and pd.type ~= "any" and string.sub(pd.type, 1, 8) ~= "Instance" then
				local tv = D.typeof(pd.default)
				if tv ~= pd.type then
					problem("default of " .. name .. "." .. pn .. " is a " .. tv .. ", declared " .. pd.type)
				end
			end
		end
	end
	-- cycle guard
	for _, name in ipairs(order) do
		local c, n = name, 0
		while c and n < 64 do
			c = raw[c] and raw[c].super
			n = n + 1
		end
		if n >= 64 then
			problem("inheritance cycle at " .. name)
		end
	end

	local cache = {}
	local DB = {}
	DB.services = services
	DB.enums = EnumsData
	DB.problems = problems
	DB.ENUM_PREFIX = ENUM_PREFIX

	function DB.raw(className)
		return raw[className]
	end

	function DB.get(className)
		if type(className) ~= "string" then
			return nil
		end
		local hit = cache[className]
		if hit then
			return hit
		end
		local own = raw[className]
		if own == nil then
			return nil
		end
		local chain = {}
		local c = className
		local guard = 0
		while c and raw[c] and guard < 64 do
			table.insert(chain, 1, raw[c])
			c = raw[c].super
			guard = guard + 1
		end
		local merged = {
			name = own.name,
			super = own.super,
			creatable = own.creatable,
			service = own.service,
			abstract = own.abstract,
			props = {},
			methods = {},
			events = {},
		}
		for _, d in ipairs(chain) do
			for k, v in pairs(d.props) do
				merged.props[k] = v
			end
			for k in pairs(d.methods) do
				merged.methods[k] = true
			end
			for k in pairs(d.events) do
				merged.events[k] = true
			end
		end
		cache[className] = merged
		return merged
	end

	function DB.isA(className, ancestor)
		if ancestor == "Instance" then
			return raw[className] ~= nil
		end
		local c = className
		local guard = 0
		while c and guard < 64 do
			if c == ancestor then
				return true
			end
			local d = raw[c]
			c = d and d.super
			guard = guard + 1
		end
		return false
	end

	function DB.names()
		local out = table.clone(order)
		table.sort(out)
		return out
	end

	function DB.stats()
		local s = { classes = 0, props = 0, methods = 0, events = 0, enums = 0, enumItems = 0, services = 0 }
		for _, name in ipairs(order) do
			local d = raw[name]
			s.classes += 1
			for _ in pairs(d.props) do
				s.props += 1
			end
			for _ in pairs(d.methods) do
				s.methods += 1
			end
			for _ in pairs(d.events) do
				s.events += 1
			end
			if d.service then
				s.services += 1
			end
		end
		for _, items in pairs(EnumsData) do
			s.enums += 1
			for _ in pairs(items) do
				s.enumItems += 1
			end
		end
		return s
	end

	return DB
end

return Classes
