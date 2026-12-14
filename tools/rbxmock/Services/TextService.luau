--!nonstrict
-- TextService: text filtering (TextFilterResult objects) and text size estimates.
--   world.text = { blocked = { "badword", ... }, :block(word), filtered = { {text, from, result} }, calls,
--                  charWidth = 0.5 (x font size), boldWidth = 0.56, lineHeight = 1 (x font size),
--                  measure(text, size, font?, maxWidth?) -> (width, height) }   (Gui.luau may reuse measure)
-- Filtering replaces every case-insensitive occurrence of a blocked word with '#' (one per byte), like
-- Roblox's hash-out. Estimates assume an average glyph advance of charWidth * size per UTF-8 character.
return function(world, _Instance, D, _Enum)
	world._m3a = world._m3a or {}
	if world._m3a.TextService then
		return
	end
	world._m3a.TextService = true

	local lib = world.lib
	local sched = world.scheduler

	local text = {
		blocked = { "badword", "damn" },
		filtered = {},
		calls = {},
		charWidth = 0.5,
		boldWidth = 0.56,
		lineHeight = 1,
		latency = 0.05,
	}
	world.text = text

	local function pause()
		if text.latency > 0 and sched:isManaged() then
			sched:wait(text.latency)
		end
	end

	function text.block(_self, word)
		table.insert(text.blocked, string.lower(word))
	end

	local function filter(s: string): string
		local lower = string.lower(s)
		local out = s
		for _, w in ipairs(text.blocked) do
			local start = 1
			while true do
				local i, j = string.find(lower, string.lower(w), start, true)
				if not i then
					break
				end
				out = string.sub(out, 1, i - 1) .. string.rep("#", j - i + 1) .. string.sub(out, j + 1)
				start = j + 1
			end
		end
		return out
	end
	text.filter = filter

	local function charCount(s: string): number
		return utf8.len(s) or #s
	end

	local function isBold(font)
		if font == nil then
			return false
		end
		local s = tostring(font)
		if string.find(s, "Bold", 1, true) or string.find(s, "Heavy", 1, true) or string.find(s, "Black", 1, true) then
			return true
		end
		local ok, w = pcall(function()
			return font.Weight
		end)
		return ok and w ~= nil and tostring(w) and (string.find(tostring(w), "Bold", 1, true) ~= nil or string.find(tostring(w), "Heavy", 1, true) ~= nil)
	end

	-- (width, height) of `s` at `size` px, wrapped at maxWidth when given.
	function text.measure(s, size, font, maxWidth)
		s = tostring(s or "")
		size = tonumber(size) or 14
		local adv = size * (isBold(font) and text.boldWidth or text.charWidth)
		local lineH = size * text.lineHeight
		local wrap = tonumber(maxWidth)
		if wrap ~= nil and (wrap <= 0 or wrap == math.huge or wrap ~= wrap) then
			wrap = nil
		end
		local widest, lines = 0, 0
		for line in string.gmatch(s .. "\n", "(.-)\n") do
			if wrap == nil then
				lines = lines + 1
				widest = math.max(widest, charCount(line) * adv)
			else
				local cur = 0
				lines = lines + 1
				for word, space in string.gmatch(line, "(%S*)(%s*)") do
					if word == "" and space == "" then
						break
					end
					local ww = charCount(word) * adv
					local sw = charCount(space) * adv
					if cur > 0 and cur + ww > wrap then
						widest = math.max(widest, cur)
						lines = lines + 1
						cur = 0
					end
					while ww > wrap do -- a word longer than the line breaks anywhere
						widest = math.max(widest, wrap)
						lines = lines + 1
						ww = ww - wrap
					end
					cur = cur + ww + sw
				end
				widest = math.max(widest, math.min(cur, wrap))
			end
		end
		return math.ceil(widest), math.ceil(lines * lineH)
	end

	local function stripRich(s)
		s = string.gsub(s, "<[^>]*>", "")
		s = string.gsub(s, "&lt;", "<")
		s = string.gsub(s, "&gt;", ">")
		s = string.gsub(s, "&quot;", '"')
		s = string.gsub(s, "&apos;", "'")
		s = string.gsub(s, "&amp;", "&")
		return s
	end

	---------------------------------------------------------------- filter results
	local function resultMethod(name, forUser)
		return function(self, toUserId)
			local internal = lib.rec(self).internal
			table.insert(text.calls, { method = name, from = internal.from, to = forUser and toUserId or nil, realm = sched:currentRealm(), at = sched:now() })
			if forUser and type(toUserId) ~= "number" then
				error("Argument 1 missing or nil", 0)
			end
			pause()
			return internal.filtered
		end
	end
	lib.registerMethods("TextFilterResult", {
		GetNonChatStringForBroadcastAsync = resultMethod("GetNonChatStringForBroadcastAsync", false),
		GetNonChatStringForUserAsync = resultMethod("GetNonChatStringForUserAsync", true),
		GetChatForUserAsync = resultMethod("GetChatForUserAsync", true),
	})

	lib.registerMethods("TextService", {
		FilterStringAsync = function(_self, s, fromUserId, _context)
			table.insert(text.calls, { method = "FilterStringAsync", from = fromUserId, realm = sched:currentRealm(), at = sched:now() })
			if sched:currentRealm() ~= "server" then
				error("FilterStringAsync can only be called from the server", 0)
			end
			if type(s) ~= "string" then
				error("Argument 1 missing or nil", 0)
			end
			if type(fromUserId) ~= "number" then
				error("Argument 2 missing or nil", 0)
			end
			pause()
			local r = lib.create("TextFilterResult")
			local internal = lib.rec(r).internal
			internal.from = fromUserId
			internal.original = s
			internal.filtered = filter(s)
			table.insert(text.filtered, { text = s, from = fromUserId, result = internal.filtered })
			return r
		end,
		GetTextSize = function(_self, s, fontSize, font, frameSize)
			if type(s) ~= "string" then
				error("Argument 1 missing or nil", 0)
			end
			local maxW = nil
			if frameSize ~= nil then
				maxW = frameSize.X
			end
			local w, h = text.measure(s, fontSize, font, maxW)
			if frameSize ~= nil and frameSize.Y > 0 and frameSize.Y < math.huge then
				h = math.min(h, frameSize.Y)
			end
			return D.Vector2.new(w, h)
		end,
		GetTextBoundsAsync = function(_self, params)
			if not lib.is(params) then
				error("Argument 1 missing or nil", 0)
			end
			pause()
			local s = lib.rawGet(params, "Text") or ""
			if lib.rawGet(params, "RichText") == true then
				s = stripRich(s)
			end
			local w, h = text.measure(s, lib.rawGet(params, "Size") or 14, lib.rawGet(params, "Font"), lib.rawGet(params, "Width"))
			return D.Vector2.new(w, h)
		end,
		GetFamilyInfoAsync = function(_self, assetId)
			pause()
			return { Name = "Font " .. tostring(assetId), Faces = { { Name = "Regular", Weight = nil, Style = nil, AssetId = assetId } } }
		end,
		FilterAndTranslateStringAsync = function(_self, s, fromUserId, _locales, _context)
			if sched:currentRealm() ~= "server" then
				error("FilterAndTranslateStringAsync can only be called from the server", 0)
			end
			pause()
			local r = lib.create("TextFilterResult")
			local internal = lib.rec(r).internal
			internal.from = fromUserId
			internal.filtered = filter(tostring(s))
			return r
		end,
	})
end
