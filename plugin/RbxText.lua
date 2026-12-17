-- RbxText Studio plugin.
-- Long-polls the local rbxtext bridge, runs get/set/create/clone/destroy requests
-- against the open place one at a time, and returns plain text for the CLI to print.

local HttpService = game:GetService("HttpService")
local RunService = game:GetService("RunService")
local Selection = game:GetService("Selection")
local CollectionService = game:GetService("CollectionService")
local ChangeHistoryService = game:GetService("ChangeHistoryService")

local VERSION = "0.5.0"
local HEARTBEAT_SECONDS = 2 -- the bridge drops the session after ~8s of silence
local DEFAULT_HOST = "127.0.0.1"
local DEFAULT_PORT = 7878
local LIST_LIMIT = 2000
local STRING_PREVIEW = 200

-- Only the edit session talks to the bridge, never play-test copies.
if not RunService:IsEdit() then
	return
end

local host = plugin:GetSetting("host") or DEFAULT_HOST
local port = tonumber(plugin:GetSetting("port")) or DEFAULT_PORT
local enabled = plugin:GetSetting("enabled")
if enabled == nil then
	enabled = true
end
local baseUrl = "http://" .. host .. ":" .. tostring(port)
local SESSION = HttpService:GenerateGUID(false)

local function fail(code, msg)
	error({ code = code, msg = msg }, 0)
end

------------------------------------------------------------------------------
-- Paths
------------------------------------------------------------------------------

local function quoteName(name)
	if name ~= "" and not string.find(name, '[%s%."%[%]<>\\]') then
		return name
	end
	local escaped = string.gsub(name, "\\", "\\\\")
	escaped = string.gsub(escaped, '"', '\\"')
	return '"' .. escaped .. '"'
end

-- Segment for `inst` under `parent`, with [n] only when siblings share its name.
local function segment(inst, parent)
	local name = inst.Name
	local seg = quoteName(name)
	if parent then
		local total, idx = 0, 0
		for _, c in parent:GetChildren() do
			if c.Name == name then
				total += 1
				if c == inst then
					idx = total
				end
			end
		end
		if total > 1 then
			seg ..= "[" .. idx .. "]"
		end
	end
	return seg
end

local function pathOf(inst)
	if inst == game then
		return "game"
	end
	local parts = {}
	local cur = inst
	while cur and cur ~= game do
		table.insert(parts, 1, segment(cur, cur.Parent))
		cur = cur.Parent
	end
	return (if cur == game then "game." else "nil.") .. table.concat(parts, ".")
end

-- Children of `parent` with their path segments, computed in one pass.
local function childSegments(parent)
	local kids = parent:GetChildren()
	local counts = {}
	for _, c in kids do
		counts[c.Name] = (counts[c.Name] or 0) + 1
	end
	local seen = {}
	local out = table.create(#kids)
	for i, c in kids do
		local seg = quoteName(c.Name)
		if counts[c.Name] > 1 then
			seen[c.Name] = (seen[c.Name] or 0) + 1
			seg ..= "[" .. seen[c.Name] .. "]"
		end
		out[i] = { c, seg }
	end
	return out
end

local function parsePath(path)
	local segs = {}
	local i, n = 1, #path
	if n == 0 then
		fail("usage", "empty path")
	end
	while i <= n do
		local name, index, quoted, all
		if string.sub(path, i, i) == '"' then
			quoted = true
			local buf = {}
			i += 1
			while true do
				if i > n then
					fail("usage", "unterminated quote in path: " .. path)
				end
				local ch = string.sub(path, i, i)
				if ch == "\\" then
					table.insert(buf, string.sub(path, i + 1, i + 1))
					i += 2
				elseif ch == '"' then
					i += 1
					break
				else
					table.insert(buf, ch)
					i += 1
				end
			end
			name = table.concat(buf)
		else
			local s = i
			while i <= n do
				local ch = string.sub(path, i, i)
				if ch == "." or ch == "[" then
					break
				end
				i += 1
			end
			name = string.sub(path, s, i - 1)
			if name == "" then
				fail("usage", "empty name in path: " .. path)
			end
		end
		local deep = not quoted and name == "**"
		local any = not quoted and name == "*"
		if string.sub(path, i, i) == "[" then
			local close = string.find(path, "]", i, true)
			local inner = close and string.sub(path, i + 1, close - 1)
			if inner == "*" then
				all = true
			else
				index = inner and tonumber(inner)
				if not index or index < 1 then
					fail("usage", "bad [index] in path: " .. path)
				end
			end
			if deep or any then
				fail("usage", "* and ** take no [index]: " .. path)
			end
			i = close + 1
		end
		table.insert(segs, { name = name, index = index, all = all, deep = deep, any = any })
		if i <= n then
			if string.sub(path, i, i) ~= "." then
				fail("usage", "expected '.' at position " .. i .. " in path: " .. path)
			end
			i += 1
			if i > n then
				fail("usage", "path ends with '.': " .. path)
			end
		end
	end
	return segs
end

local function isWild(seg)
	return seg.all or seg.deep or seg.any
end

local function hasWildcard(segs, count)
	for k = 1, count or #segs do
		if isWild(segs[k]) then
			return true
		end
	end
	return false
end

local WILDCARD_HINT = "wildcards (*, **, Name[*]) work with get property/attribute/allprops/class/tags/bounds/pivot/project/children/descendants/summary, set, move, resize and destroy"

local function resolveSegs(segs, count)
	if hasWildcard(segs, count) then
		fail("usage", "this command takes one instance; " .. WILDCARD_HINT)
	end
	local cur = game
	local start = 1
	if segs[1] and segs[1].name == "game" and not segs[1].index then
		start = 2
	end
	for k = start, count do
		local seg = segs[k]
		local found, total = nil, 0
		for _, c in cur:GetChildren() do
			if c.Name == seg.name then
				total += 1
				if (seg.index == nil and total == 1) or total == seg.index then
					found = c
				end
			end
		end
		if total == 0 and cur == game and not seg.index then
			local ok, svc = pcall(game.GetService, game, seg.name)
			if ok and svc then
				found, total = svc, 1
			end
		end
		local here = pathOf(cur)
		if total == 0 then
			fail("not_found", string.format("%s has no child %s", here, quoteName(seg.name)))
		elseif seg.index == nil and total > 1 then
			local q = quoteName(seg.name)
			fail("ambiguous", string.format("%s has %d children named %s; use %s[1] .. %s[%d]", here, total, q, q, q, total))
		elseif found == nil then
			fail("not_found", string.format("%s has only %d children named %s", here, total, quoteName(seg.name)))
		end
		cur = found
	end
	return cur
end

local function resolve(path)
	local segs = parsePath(path)
	return resolveSegs(segs, #segs)
end

-- Every instance a wildcard path matches. In a wildcard path a plain Name matches
-- every child called Name (no ambiguity error); `*` is every child; `**` is zero
-- or more levels (as the last segment: every descendant).
local function resolveAll(segs, count, pathText)
	local start = 1
	if segs[1] and segs[1].name == "game" and not segs[1].index and not isWild(segs[1]) then
		start = 2
	end
	local current = { game }
	for k = start, count do
		local seg = segs[k]
		local nextList, seen = {}, {}
		local function add(x)
			if not seen[x] then
				seen[x] = true
				table.insert(nextList, x)
			end
		end
		for _, inst in current do
			if seg.deep then
				if k < count then
					add(inst)
				end
				for _, d in inst:GetDescendants() do
					add(d)
				end
			elseif seg.any then
				for _, c in inst:GetChildren() do
					add(c)
				end
			else
				local total = 0
				for _, c in inst:GetChildren() do
					if c.Name == seg.name then
						total += 1
						if seg.index == nil or total == seg.index then
							add(c)
						end
					end
				end
				if total == 0 and inst == game and not seg.index then
					local ok, svc = pcall(game.GetService, game, seg.name)
					if ok and svc then
						add(svc)
					end
				end
			end
		end
		current = nextList
		if #current == 0 then
			fail("not_found", "no instances match " .. pathText)
		end
	end
	return current
end

-- --class (IsA) and --name (case-insensitive substring) filters.
local function filterInstances(list, opts)
	local class = opts.class
	local needle = opts.name and string.lower(opts.name)
	if not class and not needle then
		return list
	end
	local out = {}
	for _, inst in list do
		if (class == nil or inst:IsA(class)) and (needle == nil or string.find(string.lower(inst.Name), needle, 1, true)) then
			table.insert(out, inst)
		end
	end
	return out
end

-- For <path>.<Name> forms: returns the instance and the trailing name.
local function resolveLeaf(path, what)
	local segs = parsePath(path)
	local last = segs[#segs]
	if #segs < 2 or last.index or isWild(last) then
		fail("usage", string.format("expected <path>.<%s>, got %s", what, path))
	end
	return resolveSegs(segs, #segs - 1), last.name
end

local function label(inst)
	return pathOf(inst) .. "<" .. inst.ClassName .. ">"
end

------------------------------------------------------------------------------
-- Value <-> text (the same text form is used by get and set)
------------------------------------------------------------------------------

local function num(x)
	if x ~= x then
		return "nan"
	elseif x == math.huge then
		return "inf"
	elseif x == -math.huge then
		return "-inf"
	end
	if x == math.floor(x) and math.abs(x) < 1e15 then
		return string.format("%d", x)
	end
	local s = string.format("%.3f", x)
	s = (string.gsub(s, "0+$", ""))
	s = (string.gsub(s, "%.$", ""))
	if s == "-0" then
		s = "0"
	end
	return s
end

-- Degrees normalised to (-180, 180], so 180 and -180 print the same.
local function deg(r)
	local d = math.deg(r) % 360
	if d > 180 then
		d -= 360
	end
	local s = num(d)
	if s == "-180" then
		s = "180"
	end
	return s
end

local function rotText(cf)
	local rx, ry, rz = cf:ToOrientation()
	return deg(rx) .. "," .. deg(ry) .. "," .. deg(rz)
end

local function hex(c)
	local function b(v)
		return math.clamp(math.round(v * 255), 0, 255)
	end
	return string.format("#%02x%02x%02x", b(c.R), b(c.G), b(c.B))
end

local function escapeString(s)
	s = string.gsub(s, "\\", "\\\\")
	s = string.gsub(s, '"', '\\"')
	s = string.gsub(s, "\n", "\\n")
	s = string.gsub(s, "\r", "\\r")
	s = string.gsub(s, "\t", "\\t")
	return '"' .. s .. '"'
end

-- quoteStrings: true in key=value listings (one line per value), false for a single value.
local function fmt(v, quoteStrings)
	local t = typeof(v)
	if v == nil then
		return "nil"
	elseif t == "string" then
		if not quoteStrings then
			return v
		end
		if #v > STRING_PREVIEW then
			return escapeString(string.sub(v, 1, STRING_PREVIEW)) .. "...(" .. #v .. " chars)"
		end
		return escapeString(v)
	elseif t == "boolean" then
		return tostring(v)
	elseif t == "number" then
		return num(v)
	elseif t == "Vector3" or t == "Vector3int16" then
		return num(v.X) .. "," .. num(v.Y) .. "," .. num(v.Z)
	elseif t == "Vector2" or t == "Vector2int16" then
		return num(v.X) .. "," .. num(v.Y)
	elseif t == "CFrame" then
		local s = num(v.X) .. "," .. num(v.Y) .. "," .. num(v.Z)
		local r = rotText(v)
		if r ~= "0,0,0" then
			s ..= "," .. r
		end
		return s
	elseif t == "Color3" then
		return hex(v)
	elseif t == "BrickColor" then
		return v.Name
	elseif t == "UDim" then
		return num(v.Scale) .. "," .. num(v.Offset)
	elseif t == "UDim2" then
		return num(v.X.Scale) .. "," .. num(v.X.Offset) .. "," .. num(v.Y.Scale) .. "," .. num(v.Y.Offset)
	elseif t == "EnumItem" then
		return v.Name
	elseif t == "Instance" then
		return pathOf(v)
	elseif t == "NumberRange" then
		return num(v.Min) .. "," .. num(v.Max)
	elseif t == "Rect" then
		return num(v.Min.X) .. "," .. num(v.Min.Y) .. "," .. num(v.Max.X) .. "," .. num(v.Max.Y)
	elseif t == "NumberSequence" then
		local parts = {}
		for _, k in v.Keypoints do
			local s = num(k.Time) .. ":" .. num(k.Value)
			if k.Envelope ~= 0 then
				s ..= ":" .. num(k.Envelope)
			end
			table.insert(parts, s)
		end
		return table.concat(parts, " ")
	elseif t == "ColorSequence" then
		local parts = {}
		for _, k in v.Keypoints do
			table.insert(parts, num(k.Time) .. ":" .. hex(k.Value))
		end
		return table.concat(parts, " ")
	elseif t == "Font" then
		local family = string.match(v.Family, "^rbxasset://fonts/families/([%w_]+)%.json$") or v.Family
		return family .. "," .. v.Weight.Name .. "," .. v.Style.Name
	elseif t == "PhysicalProperties" then
		return num(v.Density) .. "," .. num(v.Friction) .. "," .. num(v.Elasticity) .. ","
			.. num(v.FrictionWeight) .. "," .. num(v.ElasticityWeight)
	elseif t == "Faces" then
		local out = {}
		for _, f in { "Top", "Bottom", "Left", "Right", "Front", "Back" } do
			if v[f] then
				table.insert(out, f)
			end
		end
		return table.concat(out, ",")
	elseif t == "Content" then
		local ok, uri = pcall(function()
			return v.Uri
		end)
		return if ok and uri then uri else "nil"
	elseif t == "Axes" then
		local out = {}
		for _, a in { "X", "Y", "Z" } do
			if v[a] then
				table.insert(out, a)
			end
		end
		return table.concat(out, ",")
	end
	return tostring(v)
end

local function numbers(text, counts, typeName)
	local out = {}
	for part in string.gmatch(text, "[^,%s]+") do
		local x = tonumber(part)
		if x == nil then
			fail("bad_value", string.format("%s: '%s' is not a number", typeName, part))
		end
		table.insert(out, x)
	end
	for _, c in counts do
		if #out == c then
			return out
		end
	end
	fail("bad_value", string.format("%s needs %s numbers, got %d", typeName, table.concat(counts, " or "), #out))
	return out
end

local function parseColor(text)
	local h = string.match(text, "^#?(%x%x%x%x%x%x)$")
	if h then
		return Color3.fromHex(h)
	end
	local n = numbers(text, { 3 }, "Color3")
	return Color3.fromRGB(n[1], n[2], n[3])
end

local function enumItem(enumName, text)
	local ok, enum = pcall(function()
		return (Enum :: any)[enumName]
	end)
	if not ok or not enum then
		fail("bad_value", "unknown enum " .. tostring(enumName))
	end
	local name = string.match(text, "([^%.]+)$") or text
	local asNum = tonumber(name)
	local names = {}
	for _, item in enum:GetEnumItems() do
		if string.lower(item.Name) == string.lower(name) or item.Value == asNum then
			return item
		end
		table.insert(names, item.Name)
	end
	fail("bad_value", string.format("'%s' is not a %s (one of: %s)", text, enumName, table.concat(names, ", ")))
	return nil
end

-- typeName/category come from the API dump; for attributes and the fallback path they
-- are derived from the current value's typeof.
local function parseValue(text, typeName, category)
	if text == "nil" and (category == "Class" or typeName == "PhysicalProperties") then
		return nil
	end
	if category == "Enum" then
		return enumItem(typeName, text)
	elseif category == "Class" then
		return resolve(text)
	end
	if typeName == "bool" or typeName == "boolean" then
		local l = string.lower(text)
		if l == "true" or l == "1" or l == "yes" then
			return true
		elseif l == "false" or l == "0" or l == "no" then
			return false
		end
		fail("bad_value", "expected true or false, got '" .. text .. "'")
	elseif typeName == "int" or typeName == "int64" then
		local x = tonumber(text)
		if x == nil or x ~= math.floor(x) then
			fail("bad_value", "expected an integer, got '" .. text .. "'")
		end
		return x
	elseif typeName == "float" or typeName == "double" or typeName == "number" then
		local x = tonumber(text)
		if x == nil then
			fail("bad_value", "expected a number, got '" .. text .. "'")
		end
		return x
	elseif typeName == "string" or typeName == "Content" or typeName == "ContentId" or typeName == "" then
		return text
	elseif typeName == "Vector3" then
		local n = numbers(text, { 3 }, typeName)
		return Vector3.new(n[1], n[2], n[3])
	elseif typeName == "Vector3int16" then
		local n = numbers(text, { 3 }, typeName)
		return Vector3int16.new(n[1], n[2], n[3])
	elseif typeName == "Vector2" then
		local n = numbers(text, { 2 }, typeName)
		return Vector2.new(n[1], n[2])
	elseif typeName == "Vector2int16" then
		local n = numbers(text, { 2 }, typeName)
		return Vector2int16.new(n[1], n[2])
	elseif typeName == "CFrame" then
		local n = numbers(text, { 3, 6, 12 }, typeName)
		if #n == 3 then
			return CFrame.new(n[1], n[2], n[3])
		elseif #n == 6 then
			return CFrame.new(n[1], n[2], n[3]) * CFrame.fromOrientation(math.rad(n[4]), math.rad(n[5]), math.rad(n[6]))
		end
		return CFrame.new(table.unpack(n))
	elseif typeName == "Color3" then
		return parseColor(text)
	elseif typeName == "BrickColor" then
		local asNum = tonumber(text)
		local bc = if asNum then BrickColor.new(asNum) else BrickColor.new(text)
		if not asNum and string.lower(bc.Name) ~= string.lower(text) then
			fail("bad_value", "unknown BrickColor '" .. text .. "'")
		end
		return bc
	elseif typeName == "UDim" then
		local n = numbers(text, { 2 }, typeName)
		return UDim.new(n[1], n[2])
	elseif typeName == "UDim2" then
		local n = numbers(text, { 4 }, typeName)
		return UDim2.new(n[1], n[2], n[3], n[4])
	elseif typeName == "NumberRange" then
		local n = numbers(text, { 1, 2 }, typeName)
		return NumberRange.new(n[1], n[2] or n[1])
	elseif typeName == "Rect" then
		local n = numbers(text, { 4 }, typeName)
		return Rect.new(n[1], n[2], n[3], n[4])
	elseif typeName == "NumberSequence" then
		if tonumber(text) then
			return NumberSequence.new(tonumber(text))
		end
		local kps = {}
		for part in string.gmatch(text, "%S+") do
			local n = numbers((string.gsub(part, ":", ",")), { 2, 3 }, "NumberSequence keypoint")
			table.insert(kps, NumberSequenceKeypoint.new(n[1], n[2], n[3] or 0))
		end
		return NumberSequence.new(kps)
	elseif typeName == "ColorSequence" then
		if not string.find(text, ":") then
			return ColorSequence.new(parseColor(text))
		end
		local kps = {}
		for part in string.gmatch(text, "%S+") do
			local t, c = string.match(part, "^([^:]+):(.+)$")
			if not t or not tonumber(t) then
				fail("bad_value", "ColorSequence keypoints look like 0:#ff0000 1:#0000ff")
			end
			table.insert(kps, ColorSequenceKeypoint.new(tonumber(t), parseColor(c)))
		end
		return ColorSequence.new(kps)
	elseif typeName == "PhysicalProperties" then
		local n = numbers(text, { 3, 5 }, typeName)
		return PhysicalProperties.new(table.unpack(n))
	elseif typeName == "Font" then
		local family, weight, style = string.match(text, "^([^,]+),?([^,]*),?([^,]*)$")
		local w = if weight and weight ~= "" then enumItem("FontWeight", weight) else Enum.FontWeight.Regular
		local s = if style and style ~= "" then enumItem("FontStyle", style) else Enum.FontStyle.Normal
		if string.find(family, "://") then
			return Font.new(family, w, s)
		end
		return Font.fromName(family, w, s)
	elseif typeName == "Faces" then
		local ids = {}
		for f in string.gmatch(text, "[^,%s]+") do
			table.insert(ids, enumItem("NormalId", f))
		end
		return Faces.new(table.unpack(ids))
	elseif typeName == "Axes" then
		local ids = {}
		for a in string.gmatch(text, "[^,%s]+") do
			table.insert(ids, enumItem("Axis", a))
		end
		return Axes.new(table.unpack(ids))
	end
	fail("bad_value", "setting values of type " .. typeName .. " is not supported")
	return nil
end

-- typeName/category for a value we already hold (fallback when there is no API dump).
local function typeOfValue(v)
	local t = typeof(v)
	if t == "EnumItem" then
		return tostring(v.EnumType), "Enum"
	elseif t == "Instance" then
		return "Instance", "Class"
	elseif t == "number" then
		return "double", ""
	end
	return t, ""
end

------------------------------------------------------------------------------
-- Property metadata (API dump via the bridge, then ReflectionService, then a list)
------------------------------------------------------------------------------

local FALLBACK_PROPS = {
	"Name", "Archivable", "Position", "Orientation", "Size", "Anchored", "CanCollide", "CanTouch", "CanQuery",
	"Transparency", "Color", "Material", "Reflectance", "Locked", "Massless", "Shape", "CastShadow",
	"PrimaryPart", "WorldPivot", "Enabled", "Disabled", "RunContext", "Visible", "Text", "TextColor3",
	"BackgroundColor3", "BackgroundTransparency", "AnchorPoint", "ZIndex", "LayoutOrder", "Image",
	"Value", "Brightness", "Range", "Angle", "Face", "Texture", "MeshId", "TextureID", "SoundId", "Volume",
	"Looped", "Playing", "Health", "MaxHealth", "WalkSpeed", "JumpPower", "Part0", "Part1", "Attachment0",
	"Attachment1", "C0", "C1",
}

local metaCache = {} -- className -> { list = {...}, byName = {...} } (API dump results only)

local function classMeta(className)
	if metaCache[className] then
		return metaCache[className]
	end
	local list
	local fromDump = false
	local ok, res = pcall(HttpService.RequestAsync, HttpService, {
		Url = baseUrl .. "/reflect?class=" .. HttpService:UrlEncode(className),
		Method = "GET",
	})
	if ok and res.StatusCode == 200 then
		local dok, body = pcall(HttpService.JSONDecode, HttpService, res.Body)
		if dok and body.props then
			list = body.props
			fromDump = true
		end
	end
	if not list then
		pcall(function()
			local found = {}
			for _, p in (game:GetService("ReflectionService") :: any):GetPropertiesOfClass(className) do
				local name = if type(p) == "string" then p else p.Name
				if type(name) == "string" then
					table.insert(found, { n = name, t = "", c = "", ro = false })
				end
			end
			if #found > 0 then
				list = found
			end
		end)
	end
	if not list then
		list = {}
		for _, n in FALLBACK_PROPS do
			table.insert(list, { n = n, t = "", c = "", ro = false })
		end
	end
	local meta = { list = list, byName = {} }
	for _, p in list do
		meta.byName[p.n] = p
	end
	if fromDump then
		metaCache[className] = meta
	end
	return meta
end

local function readProp(inst, name)
	local ok, v = pcall(function()
		return (inst :: any)[name]
	end)
	if not ok then
		return false, v
	end
	local t = typeof(v)
	if t == "function" or t == "RBXScriptSignal" then
		return false, "not a property"
	end
	return true, v
end

local defaultsCache = {}

-- Property values of a freshly created instance, as text; false if not creatable.
local function defaultsFor(className, meta)
	if defaultsCache[className] ~= nil then
		return defaultsCache[className]
	end
	local ok, fresh = pcall(Instance.new, className)
	local result = false
	if ok and fresh then
		result = {}
		for _, p in meta.list do
			local rok, v = readProp(fresh, p.n)
			if rok then
				result[p.n] = fmt(v, true)
			end
		end
		fresh:Destroy()
	end
	defaultsCache[className] = result
	return result
end

local function scriptSource(inst)
	if not inst:IsA("LuaSourceContainer") then
		fail("bad_value", label(inst) .. " is not a script")
	end
	local ok, src = pcall(function()
		return game:GetService("ScriptEditorService"):GetEditorSource(inst)
	end)
	if ok and type(src) == "string" then
		return src
	end
	return (inst :: any).Source
end

local function setScriptSource(inst, text)
	local ok = pcall(function()
		game:GetService("ScriptEditorService"):UpdateSourceAsync(inst, function()
			return text
		end)
	end)
	if not ok then
		(inst :: any).Source = text
	end
end

------------------------------------------------------------------------------
-- get
------------------------------------------------------------------------------

local GET = {}
local ALWAYS_HIDDEN = { Parent = true, ClassName = true, Source = true }
-- Position/Orientation are Hidden in the API dump; CFrame (x,y,z,rx,ry,rz) carries both.
local BASEPART_REDUNDANT = { BrickColor = true, Rotation = true }

GET.property = function(req)
	local inst, prop = resolveLeaf(req.path, "Property")
	if prop == "Source" and inst:IsA("LuaSourceContainer") then
		return scriptSource(inst)
	end
	local ok, v = readProp(inst, prop)
	if not ok then
		fail("not_found", string.format("%s has no readable property %s", label(inst), prop))
	end
	return fmt(v, false)
end

local function attributeLines(inst, prefix, out)
	local attrs = inst:GetAttributes()
	local keys = {}
	for k in attrs do
		table.insert(keys, k)
	end
	table.sort(keys)
	for _, k in keys do
		table.insert(out, prefix .. k .. "=" .. fmt(attrs[k], true))
	end
end

GET.allprops = function(req)
	local inst = resolve(req.path)
	local all = req.opts.all
	local meta = classMeta(inst.ClassName)
	local defaults = if all then false else defaultsFor(inst.ClassName, meta)
	local isPart = inst:IsA("BasePart")
	local names = {}
	for _, p in meta.list do
		table.insert(names, p.n)
	end
	table.sort(names)
	local out = {}
	for _, name in names do
		local p = meta.byName[name]
		if ALWAYS_HIDDEN[name] then
			continue
		end
		if not all and (p.ro or name == "Name" or (isPart and BASEPART_REDUNDANT[name])) then
			continue
		end
		local ok, v = readProp(inst, name)
		if not ok then
			continue
		end
		local s = fmt(v, true)
		if defaults and defaults[name] == s then
			continue
		end
		table.insert(out, name .. (if all and p.ro then "(ro)" else "") .. "=" .. s)
	end
	if inst:IsA("LuaSourceContainer") then
		local src = scriptSource(inst)
		local _, lines = string.gsub(src, "\n", "")
		table.insert(out, "Source=(" .. (lines + 1) .. " lines; get source)")
	end
	attributeLines(inst, "@", out)
	local tags = CollectionService:GetTags(inst)
	if #tags > 0 then
		table.insert(out, "#Tags=" .. table.concat(tags, ","))
	end
	return if #out == 0 then "(all defaults)" else table.concat(out, "\n")
end

local hintFor -- defined after the bounds helpers

local function childLine(path, inst)
	local n = #inst:GetChildren()
	local hint = hintFor(inst)
	return path .. "<" .. inst.ClassName .. ">" .. (if n > 0 then " +" .. n else "") .. (if hint then " (" .. hint .. ")" else "")
end

-- Collapsed listings: same-named siblings become one line `Name[*]<Class> xN`, and
-- their children are listed once, merged (`Name[*].Child<Class> xN`). Every path
-- printed is a valid (wildcard) path. --expand lists each instance instead.

-- Children of all `members`, grouped by name in first-seen order.
local function childGroups(members, basePath)
	local order, byName, dup = {}, {}, {}
	for _, m in members do
		local per = {}
		for _, c in m:GetChildren() do
			local n = c.Name
			per[n] = (per[n] or 0) + 1
			if per[n] > 1 then
				dup[n] = true
			end
			local g = byName[n]
			if not g then
				g = { name = n, insts = {} }
				byName[n] = g
				table.insert(order, g)
			end
			table.insert(g.insts, c)
		end
	end
	for _, g in order do
		g.path = basePath .. "." .. quoteName(g.name) .. (if dup[g.name] then "[*]" else "")
	end
	return order
end

local function groupLine(path, insts, withChildren)
	local classes, seen = {}, {}
	local kids = 0
	for _, i in insts do
		if not seen[i.ClassName] then
			seen[i.ClassName] = true
			table.insert(classes, i.ClassName)
		end
		kids += #i:GetChildren()
	end
	local s = path .. "<" .. table.concat(classes, "|") .. ">"
	if #insts > 1 then
		s ..= " x" .. #insts
	end
	if withChildren and kids > 0 then
		s ..= " +" .. kids
	end
	-- Default-named containers (Model, Folder...) say what they are, numbered like [n]
	-- when the group is one parent's children.
	local sameParent = true
	for _, i in insts do
		if i.Parent ~= insts[1].Parent then
			sameParent = false
			break
		end
	end
	if #insts == 1 then
		local hint = hintFor(insts[1])
		if hint then
			s ..= " (" .. hint .. ")"
		end
	elseif sameParent and #insts <= 6 then
		local hints = {}
		for n, i in insts do
			local hint = hintFor(i)
			if not hint then
				hints = nil
				break
			end
			table.insert(hints, n .. ": " .. hint)
		end
		if hints then
			s ..= " (" .. table.concat(hints, "; ") .. ")"
		end
	end
	return s
end

GET.children = function(req)
	local inst = resolve(req.path)
	local base = pathOf(inst)
	local out = {}
	if req.opts.expand then
		for _, pair in childSegments(inst) do
			table.insert(out, childLine(base .. "." .. pair[2], pair[1]))
		end
	else
		for _, g in childGroups({ inst }, base) do
			table.insert(out, groupLine(g.path, g.insts, true))
		end
	end
	return if #out == 0 then "(none)" else table.concat(out, "\n")
end

GET.descendants = function(req)
	local root = resolve(req.path)
	local o = req.opts
	local maxDepth = tonumber(o.depth) or math.huge
	local limit = tonumber(o.limit) or LIST_LIMIT
	local class = o.class
	local needle = o.name and string.lower(o.name)
	local out = {}
	local extra = 0

	local function emit(line)
		if #out < limit then
			table.insert(out, line)
		else
			extra += 1
		end
	end

	local function walk(inst, path, depth)
		for _, pair in childSegments(inst) do
			local c, p = pair[1], path .. "." .. pair[2]
			local match = (class == nil or c:IsA(class))
				and (needle == nil or string.find(string.lower(c.Name), needle, 1, true) ~= nil)
			if match then
				emit(if depth >= maxDepth then childLine(p, c) else p .. "<" .. c.ClassName .. ">")
			end
			if depth < maxDepth then
				walk(c, p, depth + 1)
			end
		end
	end

	local function walkGroups(members, path, depth)
		for _, g in childGroups(members, path) do
			local matching = filterInstances(g.insts, o)
			if #matching > 0 then
				emit(groupLine(g.path, matching, depth >= maxDepth))
			end
			if depth < maxDepth then
				walkGroups(g.insts, g.path, depth + 1)
			end
		end
	end

	if o.expand then
		walk(root, pathOf(root), 1)
	else
		walkGroups({ root }, pathOf(root), 1)
	end
	if extra > 0 then
		table.insert(out, string.format("... %d more (raise --limit or narrow with --depth/--class/--name)", extra))
	end
	return if #out == 0 then "(none)" else table.concat(out, "\n")
end

GET.parent = function(req)
	local inst = resolve(req.path)
	return if inst.Parent then label(inst.Parent) else "nil"
end

GET.class = function(req)
	return resolve(req.path).ClassName
end

GET.attribute = function(req)
	local inst, name = resolveLeaf(req.path, "Attribute")
	local v = inst:GetAttribute(name)
	if v == nil then
		fail("not_found", string.format("%s has no attribute %s", label(inst), name))
	end
	return fmt(v, false)
end

GET.attributes = function(req)
	local out = {}
	attributeLines(resolve(req.path), "", out)
	return if #out == 0 then "(none)" else table.concat(out, "\n")
end

GET.tags = function(req)
	local tags = CollectionService:GetTags(resolve(req.path))
	return if #tags == 0 then "(none)" else table.concat(tags, ",")
end

GET.source = function(req)
	local src = scriptSource(resolve(req.path))
	local lines = string.split(src, "\n")
	local from, to = 1, #lines
	if req.opts.lines then
		local a, b = string.match(req.opts.lines, "^(%d*)%-?(%d*)$")
		if a == nil then
			fail("usage", "--lines looks like 10-40, 10- or 10")
		end
		from = tonumber(a) or 1
		to = if string.find(req.opts.lines, "-", 1, true) then (tonumber(b) or #lines) else from
	end
	local out = {}
	for i = math.max(from, 1), math.min(to, #lines) do
		table.insert(out, i .. "\t" .. lines[i])
	end
	return if #out == 0 then "(empty)" else table.concat(out, "\n")
end

local function vec(v)
	return num(v.X) .. "," .. num(v.Y) .. "," .. num(v.Z)
end

local function boxText(cf, size)
	local s = "pos=" .. vec(cf.Position) .. " size=" .. vec(size)
	local r = rotText(cf)
	if r ~= "0,0,0" then
		s ..= " rot=" .. r
	end
	return s
end

-- World-aligned box of an oriented box.
local function aabb(cf, size)
	local sz = size / 2
	local _, _, _, r00, r01, r02, r10, r11, r12, r20, r21, r22 = cf:GetComponents()
	local half = Vector3.new(
		math.abs(r00) * sz.X + math.abs(r01) * sz.Y + math.abs(r02) * sz.Z,
		math.abs(r10) * sz.X + math.abs(r11) * sz.Y + math.abs(r12) * sz.Z,
		math.abs(r20) * sz.X + math.abs(r21) * sz.Y + math.abs(r22) * sz.Z
	)
	return cf.Position - half, cf.Position + half
end

-- World-aligned box around every BasePart under `inst`; returns min, max, count.
local function partsAabb(inst)
	local minV, maxV, count = nil, nil, 0
	for _, d in inst:GetDescendants() do
		if d:IsA("BasePart") and not d:IsA("Terrain") then
			count += 1
			local lo, hi = aabb(d.CFrame, d.Size)
			minV = if minV then minV:Min(lo) else lo
			maxV = if maxV then maxV:Max(hi) else hi
		end
	end
	return minV, maxV, count
end

-- World-aligned box of any instance (part, model, attachment or container); nil if it has no extent.
local function instanceAabb(inst)
	if inst:IsA("BasePart") then
		return aabb(inst.CFrame, inst.Size)
	elseif inst:IsA("Model") then
		local ok, cf, size = pcall(inst.GetBoundingBox, inst)
		if ok then
			return aabb(cf, size)
		end
		return nil
	elseif inst:IsA("Attachment") then
		return inst.WorldPosition, inst.WorldPosition
	end
	local lo, hi, count = partsAabb(inst)
	if count == 0 then
		return nil
	end
	return lo, hi
end

local function dims(v)
	return num(v.X) .. "x" .. num(v.Y) .. "x" .. num(v.Z)
end

-- A short description of a container still called by its class name ("Model").
hintFor = function(inst)
	if inst.Name ~= inst.ClassName or not (inst:IsA("Model") or inst:IsA("Folder")) or inst.Parent == game then
		return nil
	end
	local desc = inst:GetDescendants()
	if #desc == 0 then
		return "empty"
	end
	local s
	if inst:FindFirstChildOfClass("Humanoid") then
		s = "Humanoid rig, " .. #desc .. " desc"
	else
		local counts, top, topN = {}, nil, 0
		for _, d in desc do
			local c = d.ClassName
			counts[c] = (counts[c] or 0) + 1
			if counts[c] > topN then
				top, topN = c, counts[c]
			end
		end
		s = topN .. " " .. top .. (if #desc > topN then ", " .. #desc .. " desc" else "")
	end
	local lo, hi = instanceAabb(inst)
	if lo and (hi - lo).Magnitude > 1e-6 then
		s ..= ", " .. dims(hi - lo)
	end
	return s
end

GET.bounds = function(req)
	local inst = resolve(req.path)
	if inst:IsA("BasePart") then
		return boxText(inst.CFrame, inst.Size)
	elseif inst:IsA("Model") then
		local ok, cf, size = pcall(inst.GetBoundingBox, inst)
		if not ok then
			return "(no parts)"
		end
		return boxText(cf, size)
	elseif inst:IsA("Attachment") then
		return "pos=" .. vec(inst.WorldPosition)
	elseif inst:IsA("Camera") then
		return "pos=" .. vec(inst.CFrame.Position) .. " look=" .. vec(inst.CFrame.LookVector)
	end
	-- Anything else: world-aligned box around all BasePart descendants.
	local minV, maxV, count = partsAabb(inst)
	if count == 0 then
		return "(no parts)"
	end
	return "pos=" .. vec((minV + maxV) / 2) .. " size=" .. vec(maxV - minV) .. " parts=" .. count
end

GET.pivot = function(req)
	local inst = resolve(req.path)
	if not inst:IsA("PVInstance") then
		fail("bad_value", label(inst) .. " has no pivot (only models and parts do)")
	end
	return fmt(inst:GetPivot(), false)
end

local function boxGap(alo, ahi, blo, bhi)
	local dx = math.max(0, blo.X - ahi.X, alo.X - bhi.X)
	local dy = math.max(0, blo.Y - ahi.Y, alo.Y - bhi.Y)
	local dz = math.max(0, blo.Z - ahi.Z, alo.Z - bhi.Z)
	return math.sqrt(dx * dx + dy * dy + dz * dz)
end

-- How deep two boxes interpenetrate (smallest overlap along any axis); 0 if they only touch.
local function boxPenetration(alo, ahi, blo, bhi)
	local ox = math.min(ahi.X, bhi.X) - math.max(alo.X, blo.X)
	local oy = math.min(ahi.Y, bhi.Y) - math.max(alo.Y, blo.Y)
	local oz = math.min(ahi.Z, bhi.Z) - math.max(alo.Z, blo.Z)
	if ox <= 0 or oy <= 0 or oz <= 0 then
		return 0
	end
	return math.min(ox, oy, oz)
end

-- The item a part belongs to: its outermost Model ancestor that doesn't contain
-- the queried instance, or the part itself.
local function itemOf(part, target)
	local best = part
	local cur = part.Parent
	while cur and cur ~= workspace and cur ~= game do
		if cur:IsA("Model") and not (target and (cur == target or target:IsDescendantOf(cur))) then
			best = cur
		end
		cur = cur.Parent
	end
	return best
end

-- Separating-axis test for two oriented boxes. Returns the overlap depth (> 0 when
-- they interpenetrate), or minus the largest separation found (<= 0 when apart).
local function obbOverlap(cfA, sizeA, cfB, sizeB)
	local A = { cfA.RightVector, cfA.UpVector, cfA.LookVector }
	local B = { cfB.RightVector, cfB.UpVector, cfB.LookVector }
	local ha, hb = sizeA / 2, sizeB / 2
	local d = cfB.Position - cfA.Position
	local best = math.huge
	local function test(L)
		local m = L.Magnitude
		if m < 1e-6 then
			return
		end
		L = L / m
		local ra = ha.X * math.abs(A[1]:Dot(L)) + ha.Y * math.abs(A[2]:Dot(L)) + ha.Z * math.abs(A[3]:Dot(L))
		local rb = hb.X * math.abs(B[1]:Dot(L)) + hb.Y * math.abs(B[2]:Dot(L)) + hb.Z * math.abs(B[3]:Dot(L))
		local sep = ra + rb - math.abs(d:Dot(L))
		if sep < best then
			best = sep
		end
	end
	for i = 1, 3 do
		test(A[i])
		test(B[i])
	end
	for i = 1, 3 do
		for j = 1, 3 do
			test(A[i]:Cross(B[j]))
		end
	end
	return best
end

local function isPointText(text)
	return string.match(text, "^%s*%-?[%d%.]+%s*,") ~= nil
end

-- The box `get near` tests: a point (+ --size, --rot) or an instance's own box.
local function queryBox(req)
	local o = req.opts
	if isPointText(req.path) then
		local n = numbers(req.path, { 3 }, "point")
		local size = Vector3.zero
		if o.size then
			local sz = numbers(o.size, { 3 }, "--size")
			size = Vector3.new(sz[1], sz[2], sz[3])
		end
		local cf = CFrame.new(n[1], n[2], n[3])
		if o.rot then
			local r = numbers(o.rot, { 3 }, "--rot")
			cf *= CFrame.fromOrientation(math.rad(r[1]), math.rad(r[2]), math.rad(r[3]))
		end
		return cf, size, nil
	end
	if o.rot or o.size then
		fail("usage", "--size and --rot describe a box around a point: get near x,y,z --size w,h,d --rot rx,ry,rz")
	end
	local target = resolve(req.path)
	if target:IsA("BasePart") then
		return target.CFrame, target.Size, target
	elseif target:IsA("Model") then
		local ok, cf, size = pcall(target.GetBoundingBox, target)
		if ok then
			return cf, size, target
		end
	end
	local lo, hi = instanceAabb(target)
	if not lo then
		fail("bad_value", label(target) .. " has no parts to search around")
	end
	return CFrame.new((lo + hi) / 2), hi - lo, target
end

GET.near = function(req)
	local o = req.opts
	local cf, size, target = queryBox(req)
	local exact, perPart = o.exact == true, o.parts == true
	local lo, hi = aabb(cf, size)
	local radius = tonumber(o.radius) or 5
	local limit = tonumber(o.limit) or 30
	local qlo, qhi = lo - Vector3.one * radius, hi + Vector3.one * radius

	local params = OverlapParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = if target then { workspace.Terrain, target } else { workspace.Terrain }
	local hits = workspace:GetPartBoundsInBox(CFrame.new((qlo + qhi) / 2), qhi - qlo, params)

	local items, order = {}, {}
	local rotatedOverlap = false
	for _, part in hits do
		local gap, pen
		if exact then
			local sep = obbOverlap(cf, size, part.CFrame, part.Size)
			if sep > 0 then
				gap, pen = 0, sep
			else
				gap, pen = -sep, 0
			end
		else
			local plo, phi = aabb(part.CFrame, part.Size)
			gap = boxGap(lo, hi, plo, phi)
			pen = boxPenetration(lo, hi, plo, phi)
			if pen > 0.05 and rotText(part.CFrame) ~= "0,0,0" then
				rotatedOverlap = true
			end
		end
		if gap <= radius then
			local item = if perPart then part else itemOf(part, target)
			local e = items[item]
			if not e then
				e = { inst = item, gap = math.huge, pen = 0, parts = 0 }
				items[item] = e
				table.insert(order, e)
			end
			e.parts += 1
			e.gap = math.min(e.gap, gap)
			e.pen = math.max(e.pen, pen)
		end
	end
	table.sort(order, function(a, b)
		if a.pen ~= b.pen then
			return a.pen > b.pen
		end
		return a.gap < b.gap
	end)

	local overlapping = 0
	for _, e in order do
		if e.pen > 0.05 then
			overlapping += 1
		end
	end
	local zeroBox = size.Magnitude < 1e-6
	local rot = rotText(cf)
	local verdict = if overlapping == 0
		then "clear"
		else string.format("%d overlap%s", overlapping, if overlapping == 1 then "" else "s")
	local out = {
		string.format(
			"box pos=%s size=%s%s radius=%s (%s): %s, %d nearby",
			vec(cf.Position),
			vec(size),
			if rot ~= "0,0,0" then " rot=" .. rot else "",
			num(radius),
			if exact then "exact" else "world-aligned",
			verdict,
			#order - overlapping
		),
	}
	for i, e in order do
		if i > limit then
			table.insert(out, string.format("... %d more (lower --radius or raise --limit)", #order - limit))
			break
		end
		local rel
		if e.pen > 0.05 then
			rel = "overlaps by " .. num(e.pen)
		elseif e.gap <= 0.05 then
			rel = if zeroBox then "contains point" else "touches"
		else
			rel = "gap " .. num(e.gap)
		end
		local extent
		if e.inst:IsA("BasePart") then
			extent = " " .. boxText(e.inst.CFrame, e.inst.Size)
		else
			local ilo, ihi = instanceAabb(e.inst)
			extent = if ilo then " size=" .. vec(ihi - ilo) else ""
		end
		table.insert(out, label(e.inst) .. " " .. rel .. extent .. (if e.parts > 1 then " parts=" .. e.parts else ""))
	end
	if rotatedOverlap then
		table.insert(out, "(rotated parts were tested by their world-aligned boxes; --exact tests their real boxes, --parts lists each part)")
	end
	return table.concat(out, "\n")
end

-- Map screen axes to world axes: "+X", "-Z", ...
local function axisName(v)
	local name, best = "X", v.X
	if math.abs(v.Y) > math.abs(best) then
		name, best = "Y", v.Y
	end
	if math.abs(v.Z) > math.abs(best) then
		name, best = "Z", v.Z
	end
	return (if best >= 0 then "+" else "-") .. name
end

local function viewCamera()
	local cam = workspace.CurrentCamera
	if not cam then
		fail("not_found", "no current camera")
	end
	return cam
end

-- Where the centre of the view meets the world (or the Y=0 plane).
local function groundPoint(cam)
	local cf = cam.CFrame
	local hit = workspace:Raycast(cf.Position, cf.LookVector * 20000)
	if hit then
		return hit.Position
	end
	if math.abs(cf.LookVector.Y) > 1e-4 then
		local t = -cf.Position.Y / cf.LookVector.Y
		if t > 0 then
			return cf.Position + cf.LookVector * t
		end
	end
	return nil
end

GET.view = function()
	local cam = viewCamera()
	local cf, vp = cam.CFrame, cam.ViewportSize
	local look = cf.LookVector
	local pitch = math.deg(math.asin(math.clamp(-look.Y, -1, 1))) -- 90 = looking straight down
	local out = {
		string.format(
			"camera pos=%s look=%s pitch=%s fov=%s viewport=%dx%d",
			vec(cf.Position),
			vec(look),
			num(pitch),
			num(cam.FieldOfView),
			math.round(vp.X),
			math.round(vp.Y)
		),
		string.format("screen-right=%s (%s) screen-up=%s (%s)", axisName(cf.RightVector), vec(cf.RightVector), axisName(cf.UpVector), vec(cf.UpVector)),
	}
	-- Looking down, a screenshot's top is the horizontal part of the camera's up vector.
	local flatUp = Vector3.new(cf.UpVector.X, 0, cf.UpVector.Z)
	local flatRight = Vector3.new(cf.RightVector.X, 0, cf.RightVector.Z)
	if pitch > 30 and flatUp.Magnitude > 0.05 and flatRight.Magnitude > 0.05 then
		table.insert(out, string.format("on the ground: image-top=%s image-right=%s", axisName(flatUp.Unit), axisName(flatRight.Unit)))
	end
	local g = groundPoint(cam)
	if g then
		local dist = (g - cf.Position).Magnitude
		local pxPerStud = vp.Y / (2 * dist * math.tan(math.rad(cam.FieldOfView) / 2))
		table.insert(
			out,
			string.format("ground-center=%s distance=%s scale=%spx/stud (%s at 1080p)", vec(g), num(dist), num(pxPerStud), num(pxPerStud * 1080 / vp.Y))
		)
	end
	table.insert(out, "get project <path|x,y,z> gives where things are on screen (u,v 0..1 from the top-left)")
	return table.concat(out, "\n")
end

local function projectPoint(cam, p)
	local v, onScreen = cam:WorldToViewportPoint(p)
	local vp = cam.ViewportSize
	local s = string.format("u,v=%s,%s px=%d,%d", num(v.X / vp.X), num(v.Y / vp.Y), math.round(v.X), math.round(v.Y))
	if v.Z < 0 then
		s ..= " behind-camera"
	elseif not onScreen then
		s ..= " offscreen"
	end
	return s
end

GET.project = function(req)
	local cam = viewCamera()
	if isPointText(req.path) then
		local n = numbers(req.path, { 3 }, "point")
		return projectPoint(cam, Vector3.new(n[1], n[2], n[3]))
	end
	local inst = resolve(req.path)
	local lo, hi = instanceAabb(inst)
	if not lo then
		fail("bad_value", label(inst) .. " has no position")
	end
	local center = (lo + hi) / 2
	local s = projectPoint(cam, center) .. " center=" .. vec(center)
	-- Screen extent of the world box: helps match a blob's footprint.
	local vp = cam.ViewportSize
	local umin, umax, vmin, vmax = math.huge, -math.huge, math.huge, -math.huge
	for _, x in { lo.X, hi.X } do
		for _, y in { lo.Y, hi.Y } do
			for _, z in { lo.Z, hi.Z } do
				local v = cam:WorldToViewportPoint(Vector3.new(x, y, z))
				umin, umax = math.min(umin, v.X / vp.X), math.max(umax, v.X / vp.X)
				vmin, vmax = math.min(vmin, v.Y / vp.Y), math.max(vmax, v.Y / vp.Y)
			end
		end
	end
	if (hi - lo).Magnitude > 1e-6 then
		s ..= string.format(" spans u=%s..%s v=%s..%s", num(umin), num(umax), num(vmin), num(vmax))
	end
	return s
end

GET.summary = function(req)
	local root = resolve(req.path)
	local counts, total, maxDepth = {}, 0, 0
	local function walk(inst, depth)
		for _, c in inst:GetChildren() do
			total += 1
			counts[c.ClassName] = (counts[c.ClassName] or 0) + 1
			if depth > maxDepth then
				maxDepth = depth
			end
			walk(c, depth + 1)
		end
	end
	walk(root, 1)
	local classes = {}
	for k in counts do
		table.insert(classes, k)
	end
	table.sort(classes, function(a, b)
		if counts[a] ~= counts[b] then
			return counts[a] > counts[b]
		end
		return a < b
	end)
	local out = { string.format("%d descendants, %d children, depth %d", total, #root:GetChildren(), maxDepth) }
	for _, k in classes do
		table.insert(out, k .. " " .. counts[k])
	end
	return table.concat(out, "\n")
end

GET.selection = function()
	local out = {}
	for _, inst in Selection:Get() do
		table.insert(out, label(inst))
	end
	return if #out == 0 then "(none)" else table.concat(out, "\n")
end

------------------------------------------------------------------------------
-- set / create / clone / destroy
------------------------------------------------------------------------------

local function assign(inst, prop, value)
	local ok, err = pcall(function()
		(inst :: any)[prop] = value
	end)
	if not ok then
		local msg = tostring(err)
		local l = string.lower(msg)
		if string.find(l, "read only") or string.find(l, "read%-only") or string.find(l, "lacking capability") then
			fail("read_only", string.format("%s.%s is read-only", label(inst), prop))
		end
		fail("bad_value", msg)
	end
end

local SET = {}

-- Parse `text` by the property's type, assign it, and return the new value as text.
local function setProp(inst, prop, text)
	if prop == "Source" and inst:IsA("LuaSourceContainer") then
		setScriptSource(inst, text)
		local _, n = string.gsub(text, "\n", "")
		return "(" .. (n + 1) .. " lines)"
	end
	local ok, current = readProp(inst, prop)
	if not ok then
		fail("not_found", string.format("%s has no property %s", label(inst), prop))
	end
	local p = classMeta(inst.ClassName).byName[prop]
	if p and p.ro then
		fail("read_only", string.format("%s.%s is read-only", label(inst), prop))
	end
	local typeName, category
	if p and p.t ~= "" then
		typeName, category = p.t, p.c
	else
		typeName, category = typeOfValue(current)
	end
	local value = parseValue(text, typeName, category)
	if typeName == "Content" and type(value) == "string" then
		-- Older Content properties take a string; newer ones need a Content object.
		local ok = pcall(function()
			(inst :: any)[prop] = value
		end)
		if not ok then
			value = Content.fromUri(value)
		end
	end
	assign(inst, prop, value)
	local _, now = readProp(inst, prop)
	return fmt(now, false)
end

SET.property = function(req)
	local inst, prop = resolveLeaf(req.path, "Property")
	return setProp(inst, prop, req.value)
end

SET.parent = function(req)
	local inst = resolve(req.path)
	local target = if req.value == "nil" then nil else resolve(req.value)
	assign(inst, "Parent", target)
	return if target then label(inst) else "nil"
end

local ATTR_TYPES = {
	string = "string", boolean = "bool", number = "double", bool = "bool",
	Vector3 = "Vector3", Vector2 = "Vector2", Color3 = "Color3", BrickColor = "BrickColor",
	UDim = "UDim", UDim2 = "UDim2", CFrame = "CFrame", NumberRange = "NumberRange", Rect = "Rect",
	NumberSequence = "NumberSequence", ColorSequence = "ColorSequence", Font = "Font",
}

SET.attribute = function(req)
	local inst, name = resolveLeaf(req.path, "Attribute")
	local text = req.value
	if text == "nil" then
		inst:SetAttribute(name, nil)
		return "nil"
	end
	local typeName
	if req.opts.type then
		typeName = ATTR_TYPES[req.opts.type]
		if not typeName then
			fail("usage", "--type must be one of: string, number, boolean, Vector3, Vector2, Color3, BrickColor, UDim, UDim2, CFrame, NumberRange, Rect, NumberSequence, ColorSequence, Font")
		end
	else
		local existing = inst:GetAttribute(name)
		if existing ~= nil then
			typeName = ATTR_TYPES[typeof(existing)] or "string"
		elseif string.lower(text) == "true" or string.lower(text) == "false" then
			typeName = "bool"
		elseif tonumber(text) then
			typeName = "double"
		elseif string.match(text, "^#%x%x%x%x%x%x$") then
			typeName = "Color3"
		else
			typeName = "string"
		end
	end
	local value = parseValue(text, typeName, "")
	local ok, err = pcall(inst.SetAttribute, inst, name, value)
	if not ok then
		fail("bad_value", tostring(err))
	end
	return fmt(inst:GetAttribute(name), false)
end

SET.tags = function(req)
	local inst = resolve(req.path)
	local want = {}
	for t in string.gmatch(req.value, "[^,]+") do
		t = string.match(t, "^%s*(.-)%s*$")
		if t ~= "" then
			want[t] = true
		end
	end
	for _, t in CollectionService:GetTags(inst) do
		if not want[t] then
			CollectionService:RemoveTag(inst, t)
		end
	end
	for t in want do
		CollectionService:AddTag(inst, t)
	end
	local tags = CollectionService:GetTags(inst)
	return if #tags == 0 then "(none)" else table.concat(tags, ",")
end

-- What `create --like` does not copy: identity, placement and references.
local LIKE_SKIP = {
	Name = true, Parent = true, Archivable = true, CFrame = true, Position = true, Orientation = true,
	Rotation = true, Size = true, PivotOffset = true, WorldPivot = true, Source = true,
}

-- Copy look and behaviour (writable properties, attributes, tags) from `src`.
local function copyLook(dst, src)
	for _, p in classMeta(src.ClassName).list do
		if not p.ro and not LIKE_SKIP[p.n] and p.c ~= "Class" then
			local ok, v = readProp(src, p.n)
			if ok then
				pcall(function()
					(dst :: any)[p.n] = v
				end)
			end
		end
	end
	for k, v in src:GetAttributes() do
		dst:SetAttribute(k, v)
	end
	for _, t in CollectionService:GetTags(src) do
		CollectionService:AddTag(dst, t)
	end
end

local function create(req)
	local segs = parsePath(req.path)
	local last = segs[#segs]
	if #segs < 2 or last.index or isWild(last) then
		fail("usage", "create needs <ClassName> <parentPath>.<NewName>")
	end
	local parent = resolveSegs(segs, #segs - 1)
	local like = if req.opts.like then resolve(req.opts.like) else nil
	local ok, inst = pcall(Instance.new, req.className)
	if not ok then
		fail("bad_value", "cannot create class " .. req.className)
	end
	inst.Name = last.name
	if like then
		copyLook(inst, like)
	end
	assign(inst, "Parent", parent)
	-- Name=Value pairs after the path, applied in order (after --like, so they win).
	for _, kv in req.props or {} do
		setProp(inst, kv.name, kv.value)
	end
	if inst:IsA("BasePart") then
		return label(inst) .. " " .. boxText(inst.CFrame, inst.Size)
	end
	return label(inst)
end

------------------------------------------------------------------------------
-- resize / split (BaseParts, along the part's own axes)
------------------------------------------------------------------------------

local LOCAL_AXES = { x = Vector3.xAxis, y = Vector3.yAxis, z = Vector3.zAxis }

local function axisLength(size, a)
	return if a == "x" then size.X elseif a == "y" then size.Y else size.Z
end

local function withAxisLength(size, a, len)
	return Vector3.new(if a == "x" then len else size.X, if a == "y" then len else size.Y, if a == "z" then len else size.Z)
end

local function resizablePart(path)
	local part = resolve(path)
	if not part:IsA("BasePart") or part:IsA("Terrain") then
		fail("bad_value", label(part) .. " is not a part")
	elseif part:IsA("MeshPart") or part:IsA("PartOperation") then
		fail("bad_value", label(part) .. " is a mesh or union; resizing would stretch it")
	end
	return part
end

-- Grow (or shrink, with a negative --by) one face; the opposite face stays put.
local function resize(req)
	local part = resizablePart(req.path)
	local sign, a = string.match(string.lower(req.opts.face or ""), "^([%+%-])([xyz])$")
	if not a then
		fail("usage", "--face is +X, -X, +Y, -Y, +Z or -Z (the part's own axes; get bounds shows its rot)")
	end
	local by = tonumber(req.opts.by)
	if not by then
		fail("usage", "resize needs --by N (studs; negative shrinks)")
	end
	local cf, size = part.CFrame, part.Size
	local len = axisLength(size, a) + by
	if len < 0.001 then
		fail("bad_value", "that would make the part " .. num(len) .. " studs long")
	end
	local s = if sign == "+" then 1 else -1
	part.Size = withAxisLength(size, a, len)
	part.CFrame = cf * CFrame.new(LOCAL_AXES[a] * (s * by / 2))
	return boxText(part.CFrame, part.Size)
end

-- Cut a gap out of a part along one of its axes, leaving up to two parts.
local function split(req)
	local part = resizablePart(req.path)
	local o = req.opts
	local cf, size = part.CFrame, part.Size
	local a = o.axis and string.lower(o.axis)
	if a and not LOCAL_AXES[a] then
		fail("usage", "--axis is x, y or z (the part's own axes)")
	end
	local g1, g2
	if o.at then
		local w = tonumber(o.width)
		if not w or w <= 0 then
			fail("usage", "--at needs --width W (studs)")
		end
		if not a then -- default: the part's longest axis
			a = "x"
			if size.Y > axisLength(size, a) then
				a = "y"
			end
			if size.Z > axisLength(size, a) then
				a = "z"
			end
		end
		local n = numbers(o.at, { 3 }, "--at")
		local t = (Vector3.new(n[1], n[2], n[3]) - cf.Position):Dot(cf:VectorToWorldSpace(LOCAL_AXES[a]))
		g1, g2 = t - w / 2, t + w / 2
	elseif o.gap then
		if not a then
			fail("usage", "--gap needs --axis x|y|z")
		end
		local n = numbers(o.gap, { 2 }, "--gap")
		g1, g2 = math.min(n[1], n[2]), math.max(n[1], n[2])
	else
		fail("usage", "split needs --at x,y,z --width W, or --axis x|y|z --gap from,to (studs from the part's centre)")
	end
	local half = axisLength(size, a) / 2
	g1, g2 = math.max(g1, -half), math.min(g2, half)
	if g2 <= g1 then
		fail("bad_value", string.format("the gap misses the part (its %s runs %s..%s from its centre)", a, num(-half), num(half)))
	end
	local pieces = {}
	if g1 + half > 0.001 then
		table.insert(pieces, { -half, g1 })
	end
	if half - g2 > 0.001 then
		table.insert(pieces, { g2, half })
	end
	if #pieces == 0 then
		fail("bad_value", "the gap covers the whole part; use destroy")
	end
	local parts = { part }
	if #pieces == 2 then
		local ok, copy = pcall(part.Clone, part)
		if not ok or not copy then
			fail("bad_value", label(part) .. " cannot be cloned (Archivable is false?)")
		end
		copy.Parent = part.Parent
		parts[2] = copy
	end
	for i, piece in pieces do
		local p = parts[i]
		p.Size = withAxisLength(size, a, piece[2] - piece[1])
		p.CFrame = cf * CFrame.new(LOCAL_AXES[a] * ((piece[1] + piece[2]) / 2))
	end
	local out = {}
	for _, p in parts do
		table.insert(out, label(p) .. " " .. boxText(p.CFrame, p.Size))
	end
	return table.concat(out, "\n")
end

local function checkMovable(inst)
	if inst == game or inst.Parent == game or inst:IsA("Terrain") then
		fail("bad_value", "refusing to move " .. label(inst))
	end
end

-- Shift by an offset. Models and parts move by pivot; other containers move
-- every model/part inside them. Returns how many pivots were moved.
local function moveBy(inst, offset)
	if inst:IsA("Terrain") then
		return 0
	elseif inst:IsA("PVInstance") then
		inst:PivotTo(inst:GetPivot() + offset)
		return 1
	end
	local n = 0
	for _, c in inst:GetChildren() do
		n += moveBy(c, offset)
	end
	return n
end

-- --to x,y,z keeps the current rotation; x,y,z,rx,ry,rz sets it too.
local function moveTo(inst, text)
	if not inst:IsA("PVInstance") then
		fail("bad_value", label(inst) .. " has no pivot; use --by to shift a folder's contents")
	end
	local n = numbers(text, { 3, 6 }, "--to")
	local cf
	if #n == 3 then
		cf = CFrame.new(n[1], n[2], n[3]) * inst:GetPivot().Rotation
	else
		cf = CFrame.new(n[1], n[2], n[3]) * CFrame.fromOrientation(math.rad(n[4]), math.rad(n[5]), math.rad(n[6]))
	end
	inst:PivotTo(cf)
end

-- Apply --by / --to; returns the text to print.
local function applyMove(inst, opts)
	if opts.by and opts.to then
		fail("usage", "give --by or --to, not both")
	end
	if opts.to then
		moveTo(inst, opts.to)
	elseif opts.by then
		local n = numbers(opts.by, { 3 }, "--by")
		local moved = moveBy(inst, Vector3.new(n[1], n[2], n[3]))
		if not inst:IsA("PVInstance") then
			return "moved " .. moved .. " item" .. (if moved == 1 then "" else "s")
		end
	else
		fail("usage", "move needs --by dx,dy,dz or --to x,y,z[,rx,ry,rz]")
	end
	return "pivot=" .. fmt(inst:GetPivot(), false)
end

local function move(req)
	local inst = resolve(req.path)
	checkMovable(inst)
	return applyMove(inst, req.opts)
end

local function clone(req)
	local src = resolve(req.path)
	local parent = if req.parent then resolve(req.parent) else src.Parent
	local ok, copy = pcall(src.Clone, src)
	if not ok or copy == nil then
		fail("bad_value", label(src) .. " cannot be cloned (Archivable is false?)")
	end
	if req.opts.name then
		copy.Name = req.opts.name
	end
	assign(copy, "Parent", parent)
	if req.opts.by or req.opts.to then
		return label(copy) .. " " .. applyMove(copy, req.opts)
	end
	return label(copy)
end

local function destroy(req)
	local inst = resolve(req.path)
	if inst == game or inst.Parent == game then
		fail("bad_value", "refusing to destroy " .. label(inst))
	end
	-- Parent = nil rather than :Destroy() so Studio's undo can bring it back.
	assign(inst, "Parent", nil)
	return "ok"
end

local function withUndo(name, fn)
	local okBegin, id = pcall(ChangeHistoryService.TryBeginRecording, ChangeHistoryService, name)
	local recording = if okBegin then id else nil
	local ok, res = pcall(fn)
	if recording then
		ChangeHistoryService:FinishRecording(
			recording,
			if ok then Enum.FinishRecordingOperation.Commit else Enum.FinishRecordingOperation.Cancel
		)
	elseif ok then
		ChangeHistoryService:SetWaypoint(name)
	end
	if not ok then
		error(res, 0)
	end
	return res
end

-- Commands that accept wildcard paths, and whether their path ends in .<Prop>/.<Attr>.
local EXPANDS = {
	["get property"] = "leaf", ["get attribute"] = "leaf", ["set property"] = "leaf", ["set attribute"] = "leaf",
	["get allprops"] = "whole", ["get class"] = "whole", ["get tags"] = "whole", ["get bounds"] = "whole",
	["get pivot"] = "whole", ["set parent"] = "whole", ["set tags"] = "whole",
	["get children"] = "whole", ["get descendants"] = "whole", ["get summary"] = "whole",
	["get project"] = "whole", ["resize"] = "whole",
	["move"] = "outer", ["destroy"] = "outer", -- outer: skip matches inside other matches
}

-- Run `fn` once per instance a wildcard path matches.
local function expand(req, segs, fn, kind, isWrite)
	local leaf = kind == "leaf"
	local count = if leaf then #segs - 1 else #segs
	if leaf and (#segs < 2 or segs[#segs].index or isWild(segs[#segs])) then
		fail("usage", "expected <path>.<Name>, got " .. req.path)
	end
	local targets = filterInstances(resolveAll(segs, count, req.path), req.opts)
	if kind == "outer" then
		local set = {}
		for _, t in targets do
			set[t] = true
		end
		local outer = {}
		for _, t in targets do
			local a, inside = t.Parent, false
			while a do
				if set[a] then
					inside = true
					break
				end
				a = a.Parent
			end
			if not inside then
				table.insert(outer, t)
			end
		end
		targets = outer
	end
	if #targets == 0 then
		fail("not_found", "no instances match " .. req.path .. " with the given --class/--name")
	end
	local suffix = if leaf then "." .. quoteName(segs[#segs].name) else ""
	local paths = {}
	for i, t in targets do
		paths[i] = pathOf(t) .. suffix -- all paths first: a write may change siblings' [n]
	end
	local results = {}
	for i, p in paths do
		local sub = table.clone(req)
		sub.path = p
		local ok, res = pcall(fn, sub)
		if not ok then
			local code = if type(res) == "table" then res.code else "error"
			local msg = if type(res) == "table" then res.msg else tostring(res)
			fail(code, string.format("%s: %s (%d of %d matches%s)", p, msg, i, #paths, if isWrite then "; nothing was changed" else ""))
		end
		results[i] = res or ""
	end
	if isWrite and #results > 1 then
		local same = true
		for _, r in results do
			if r ~= results[1] then
				same = false
				break
			end
		end
		if same then
			return string.format("%d instances: %s", #results, results[1])
		end
	end
	local out = {}
	for i, p in paths do
		local r = results[i]
		if string.find(r, "\n", 1, true) then
			table.insert(out, p .. ":\n  " .. string.gsub(r, "\n", "\n  "))
		else
			table.insert(out, p .. ": " .. r)
		end
	end
	return table.concat(out, "\n")
end

local function runOne(req)
	req.opts = req.opts or {}
	local ok, res = pcall(function()
		local fn, undoName
		if req.verb == "get" then
			fn = GET[req.mode]
			if not fn then
				fail("usage", "unknown get mode " .. tostring(req.mode))
			end
		elseif req.verb == "set" then
			fn = SET[req.mode]
			if not fn then
				fail("usage", "unknown set mode " .. tostring(req.mode))
			end
			undoName = "rbxtext set " .. req.mode
		elseif req.verb == "create" then
			fn, undoName = create, "rbxtext create"
		elseif req.verb == "clone" then
			fn, undoName = clone, "rbxtext clone"
		elseif req.verb == "move" then
			fn, undoName = move, "rbxtext move"
		elseif req.verb == "resize" then
			fn, undoName = resize, "rbxtext resize"
		elseif req.verb == "split" then
			fn, undoName = split, "rbxtext split"
		elseif req.verb == "destroy" then
			fn, undoName = destroy, "rbxtext destroy"
		else
			fail("usage", "unknown command " .. tostring(req.verb))
		end
		local key = req.verb .. (if req.mode then " " .. req.mode else "")
		local body = function()
			local kind = EXPANDS[key]
			if kind and type(req.path) == "string" then
				local segs = parsePath(req.path)
				if hasWildcard(segs) then
					return expand(req, segs, fn, kind, undoName ~= nil)
				end
			end
			return fn(req)
		end
		if undoName then
			return withUndo(undoName, body)
		end
		return body()
	end)
	if ok then
		return { ok = true, text = res }
	elseif type(res) == "table" then
		return { ok = false, code = res.code, error = res.msg }
	end
	return { ok = false, code = "error", error = tostring(res) }
end

------------------------------------------------------------------------------
-- Bridge loop
------------------------------------------------------------------------------

local function post(body)
	local okEnc, encoded = pcall(HttpService.JSONEncode, HttpService, body)
	if not okEnc then
		encoded = HttpService:JSONEncode({ id = body.id, ok = false, error = "could not encode result: " .. tostring(encoded) })
	end
	pcall(HttpService.RequestAsync, HttpService, {
		Url = baseUrl .. "/result",
		Method = "POST",
		Headers = { ["Content-Type"] = "application/json" },
		Body = encoded,
	})
end

local onTraffic = nil -- set by the traffic widget: called per request, returns a callback for its result

local function handle(cmd)
	local results = {}
	for i, req in cmd.requests or {} do
		local done = onTraffic and onTraffic(req)
		results[i] = runOne(req)
		if done then
			pcall(done, results[i]) -- the log must never break a command
		end
	end
	post({ id = cmd.id, ok = true, results = results })
end

local generation = 0
local state = "starting"
local onStateChanged = function() end -- set once the connection widget exists

local function setState(new, msg)
	if state ~= new then
		state = new
		print("[RbxText] " .. msg)
		onStateChanged(new, msg)
	end
end

local function sessionQuery()
	return "?session=" .. SESSION .. "&place=" .. HttpService:UrlEncode(game.Name) .. "&pid=" .. tostring(game.PlaceId) .. "&v=" .. VERSION
end

-- Runs in its own thread so the bridge keeps hearing from us while a poll is held
-- open or a command is running. Closing Studio stops it, and the bridge frees the slot.
local function heartbeatLoop(myGen)
	while enabled and generation == myGen do
		local ok, res = pcall(HttpService.RequestAsync, HttpService, {
			Url = baseUrl .. "/heartbeat" .. sessionQuery(),
			Method = "GET",
		})
		if generation ~= myGen then
			break
		end
		if ok and res.StatusCode == 409 then
			setState("conflict", "another Studio window is using the bridge at " .. baseUrl .. "; waiting")
		end
		task.wait(HEARTBEAT_SECONDS)
	end
end

local function sendDisconnect()
	task.spawn(pcall, HttpService.RequestAsync, HttpService, {
		Url = baseUrl .. "/disconnect?session=" .. SESSION,
		Method = "GET",
	})
end

local function runLoop(myGen)
	while enabled and generation == myGen do
		local ok, res = pcall(HttpService.RequestAsync, HttpService, {
			Url = baseUrl .. "/poll" .. sessionQuery(),
			Method = "GET",
		})
		if generation ~= myGen then
			break
		end
		if not ok then
			setState("offline", "bridge not reachable at " .. baseUrl .. "; it starts with any rbxtext command")
			task.wait(1)
		elseif res.StatusCode == 200 then
			setState("connected", "connected to " .. baseUrl)
			local decoded, cmd = pcall(HttpService.JSONDecode, HttpService, res.Body)
			if decoded then
				handle(cmd) -- one at a time, in order
			end
		elseif res.StatusCode == 204 then
			setState("connected", "connected to " .. baseUrl)
		elseif res.StatusCode == 409 then
			setState("conflict", "another Studio window is using the bridge at " .. baseUrl .. "; waiting")
			task.wait(HEARTBEAT_SECONDS)
		else
			task.wait(1)
		end
	end
end

local function start()
	generation += 1
	state = "starting"
	setState("connecting", "connecting to " .. baseUrl)
	task.spawn(heartbeatLoop, generation)
	task.spawn(runLoop, generation)
end

local function stop()
	if enabled then
		generation += 1
		sendDisconnect()
	end
	enabled = false
	plugin:SetSetting("enabled", false)
	setState("disconnected", "disconnected")
end

-- Points the plugin at a new bridge address and (re)connects to it.
local function connectTo(newHost, newPort)
	if enabled then
		generation += 1
		sendDisconnect() -- frees our slot on the old address before baseUrl changes
	end
	host, port = newHost, newPort
	baseUrl = "http://" .. host .. ":" .. tostring(port)
	plugin:SetSetting("host", host)
	plugin:SetSetting("port", port)
	enabled = true
	plugin:SetSetting("enabled", true)
	start()
end

-- UI helpers ---------------------------------------------------------------------
-- Layout is in scale so the panels stretch with their widgets; text scales with
-- them up to a cap. Sizes are 1.5x Studio's usual (15px text -> 23px cap).

local studioTheme = settings().Studio.Theme
local C = Enum.StudioStyleGuideColor
local M = Enum.StudioStyleGuideModifier
local TEXT_MAX = 23
local SMALL_TEXT_MAX = 21

local themed = {} -- { instance, property, StudioStyleGuideColor, modifier? }
local themeHooks = {}

local function theme(inst, prop, color, modifier)
	table.insert(themed, { inst, prop, color, modifier })
	inst[prop] = studioTheme:GetColor(color, modifier)
end

settings().Studio.ThemeChanged:Connect(function()
	studioTheme = settings().Studio.Theme
	for _, t in themed do
		t[1][t[2]] = studioTheme:GetColor(t[3], t[4])
	end
	for _, hook in themeHooks do
		hook()
	end
end)

local function scaledText(inst, maxSize)
	inst.TextScaled = true
	local limit = Instance.new("UITextSizeConstraint")
	limit.MaxTextSize = maxSize or TEXT_MAX
	limit.MinTextSize = 8
	limit.Parent = inst
end

local function pad(parent, x, y)
	local p = Instance.new("UIPadding")
	p.PaddingLeft = UDim.new(x, 0)
	p.PaddingRight = UDim.new(x, 0)
	p.PaddingTop = UDim.new(y, 0)
	p.PaddingBottom = UDim.new(y, 0)
	p.Parent = parent
	return p
end

local function makeRoot(parent)
	local root = Instance.new("Frame")
	root.Size = UDim2.fromScale(1, 1)
	root.BorderSizePixel = 0
	root.Parent = parent
	theme(root, "BackgroundColor3", C.MainBackground)
	pad(root, 0.03, 0.04)
	return root
end

-- style: "primary", "secondary" or "disabled"
local function paintButton(b, style)
	b.AutoButtonColor = style ~= "disabled"
	b.Active = style ~= "disabled"
	if style == "primary" then
		b.BackgroundColor3 = studioTheme:GetColor(C.DialogMainButton)
		b.TextColor3 = studioTheme:GetColor(C.DialogMainButtonText)
	elseif style == "disabled" then
		b.BackgroundColor3 = studioTheme:GetColor(C.DialogButton, M.Disabled)
		b.TextColor3 = studioTheme:GetColor(C.DimmedText)
	else
		b.BackgroundColor3 = studioTheme:GetColor(C.DialogButton)
		b.TextColor3 = studioTheme:GetColor(C.DialogButtonText)
	end
	b.BorderColor3 = studioTheme:GetColor(C.DialogButtonBorder)
	b:SetAttribute("style", style)
end

local function makeButton(parent, text, position, size, style)
	local b = Instance.new("TextButton")
	b.Position = position
	b.Size = size
	b.Font = Enum.Font.SourceSansSemibold
	b.Text = text
	b.Parent = parent
	scaledText(b)
	pad(b, 0.04, 0.12)
	paintButton(b, style)
	table.insert(themeHooks, function()
		paintButton(b, b:GetAttribute("style"))
	end)
	return b
end

-- Connection widget ------------------------------------------------------------

-- The content keeps this shape and never grows past it (text reaches its cap at
-- this size); it sits centred in the widget, which can be any size.
local CONTENT_SIZE = Vector2.new(390, 225)

local widget = plugin:CreateDockWidgetPluginGui(
	"RbxTextConnection",
	DockWidgetPluginGuiInfo.new(Enum.InitialDockState.Float, false, false, CONTENT_SIZE.X, CONTENT_SIZE.Y, 260, 150)
)
widget.Name = "RbxTextConnection"
widget.Title = "RbxText"

local background = Instance.new("Frame")
background.Size = UDim2.fromScale(1, 1)
background.BorderSizePixel = 0
background.Parent = widget
theme(background, "BackgroundColor3", C.MainBackground)

local root = Instance.new("Frame")
root.Name = "Content"
root.AnchorPoint = Vector2.new(0.5, 0.5)
root.Position = UDim2.fromScale(0.5, 0.5)
root.Size = UDim2.fromScale(1, 1)
root.BackgroundTransparency = 1
root.Parent = background
pad(root, 0.03, 0.04)

local aspect = Instance.new("UIAspectRatioConstraint")
aspect.AspectRatio = CONTENT_SIZE.X / CONTENT_SIZE.Y
aspect.Parent = root

local maxSize = Instance.new("UISizeConstraint")
maxSize.MaxSize = CONTENT_SIZE
maxSize.Parent = root

local layout = Instance.new("UIListLayout")
layout.SortOrder = Enum.SortOrder.LayoutOrder
layout.Padding = UDim.new(0.04, 0)
layout.Parent = root

local ROW = 0.2 -- four rows + three gaps fill the padded panel

local function field(order, labelText, value, placeholder)
	local row = Instance.new("Frame")
	row.LayoutOrder = order
	row.Size = UDim2.fromScale(1, ROW)
	row.BackgroundTransparency = 1
	row.Parent = root

	local lbl = Instance.new("TextLabel")
	lbl.Size = UDim2.fromScale(0.3, 1)
	lbl.BackgroundTransparency = 1
	lbl.Font = Enum.Font.SourceSans
	lbl.TextXAlignment = Enum.TextXAlignment.Left
	lbl.Text = labelText
	lbl.Parent = row
	scaledText(lbl)
	pad(lbl, 0, 0.12)
	theme(lbl, "TextColor3", C.MainText)

	local box = Instance.new("TextBox")
	box.Position = UDim2.fromScale(0.32, 0)
	box.Size = UDim2.fromScale(0.68, 1)
	box.Font = Enum.Font.SourceSans
	box.TextXAlignment = Enum.TextXAlignment.Left
	box.ClearTextOnFocus = false
	box.Text = value
	box.PlaceholderText = placeholder
	box.Parent = row
	scaledText(box)
	pad(box, 0.03, 0.12)
	theme(box, "BackgroundColor3", C.InputFieldBackground)
	theme(box, "BorderColor3", C.InputFieldBorder)
	theme(box, "TextColor3", C.MainText)
	theme(box, "PlaceholderColor3", C.DimmedText)
	return box
end

local hostBox = field(1, "IP address", host, DEFAULT_HOST)
local portBox = field(2, "Port", tostring(port), tostring(DEFAULT_PORT))

local buttonRow = Instance.new("Frame")
buttonRow.LayoutOrder = 3
buttonRow.Size = UDim2.fromScale(1, ROW)
buttonRow.BackgroundTransparency = 1
buttonRow.Parent = root

-- One button: Connect -> greyed "Connecting..." until the bridge answers -> Disconnect.
local actionButton = makeButton(buttonRow, "Connect", UDim2.fromScale(0, 0), UDim2.fromScale(0.6, 1), "primary")
-- Opens and closes the traffic widget (wired up once that widget exists).
local trafficButton = makeButton(buttonRow, "Show traffic", UDim2.fromScale(0.63, 0), UDim2.fromScale(0.37, 1), "secondary")

local statusLabel = Instance.new("TextLabel")
statusLabel.LayoutOrder = 4
statusLabel.Size = UDim2.fromScale(1, ROW)
statusLabel.BackgroundTransparency = 1
statusLabel.Font = Enum.Font.SourceSans
statusLabel.TextWrapped = true
statusLabel.TextXAlignment = Enum.TextXAlignment.Left
statusLabel.Parent = root
scaledText(statusLabel, SMALL_TEXT_MAX)

local STATUS_COLORS = {
	connected = Color3.fromRGB(64, 180, 90),
	connecting = Color3.fromRGB(220, 170, 50),
	conflict = Color3.fromRGB(220, 170, 50),
	offline = Color3.fromRGB(220, 80, 70),
	error = Color3.fromRGB(220, 80, 70),
}

local statusKind, statusMsg = "disconnected", "not connected"

local function showStatus(kind, msg)
	statusKind, statusMsg = kind, msg
	statusLabel.Text = msg:sub(1, 1):upper() .. msg:sub(2)
	statusLabel.TextColor3 = STATUS_COLORS[kind] or studioTheme:GetColor(C.DimmedText)
	if state == "connected" then
		actionButton.Text = "Disconnect"
		paintButton(actionButton, "secondary")
	elseif enabled then
		actionButton.Text = "Connecting..."
		paintButton(actionButton, "disabled")
	else
		actionButton.Text = "Connect"
		paintButton(actionButton, "primary")
	end
end

onStateChanged = showStatus
table.insert(themeHooks, function()
	showStatus(statusKind, statusMsg)
end)

-- Accepts "host", "host:port" or a pasted "http://host:port/" in the IP field.
local function readAddress()
	local h = hostBox.Text:gsub("^%s+", ""):gsub("%s+$", "")
	h = h:gsub("^%a+://", ""):gsub("/.*$", "")
	local p = portBox.Text:gsub("%s", "")
	local inlineHost, inlinePort = h:match("^([^:]+):(%d+)$")
	if inlineHost then
		h, p = inlineHost, inlinePort
	end
	if h == "" then
		h = DEFAULT_HOST
	end
	if h:find("[^%w%.%-]") then
		return nil, "IP address can only contain letters, digits, dots and dashes"
	end
	if p == "" then
		p = tostring(DEFAULT_PORT)
	end
	local n = tonumber(p)
	if not n or n % 1 ~= 0 or n < 1 or n > 65535 then
		return nil, "port must be a whole number from 1 to 65535"
	end
	return h, n
end

local function onConnect()
	local h, p = readAddress()
	if not h then
		showStatus("error", p)
		return
	end
	hostBox.Text = h
	portBox.Text = tostring(p)
	connectTo(h, p)
end

actionButton.Activated:Connect(function()
	if state == "connected" then
		stop()
	elseif not enabled then
		onConnect()
	end -- greyed while connecting
end)

-- Enter in a field connects, or retargets an attempt that is still connecting.
local function onFieldEnter(enterPressed)
	if enterPressed and state ~= "connected" then
		onConnect()
	end
end
hostBox.FocusLost:Connect(onFieldEnter)
portBox.FocusLost:Connect(onFieldEnter)

-- Traffic widget -----------------------------------------------------------------

local TRAFFIC_MAX_ENTRIES = 200
local OUTPUT_PREVIEW = 100

local trafficWidget = plugin:CreateDockWidgetPluginGui(
	"RbxTextTraffic",
	DockWidgetPluginGuiInfo.new(Enum.InitialDockState.Float, false, false, 600, 450, 360, 240)
)
trafficWidget.Name = "RbxTextTraffic"
trafficWidget.Title = "RbxText Traffic"

local trafficRoot = makeRoot(trafficWidget)

local trafficHeader = Instance.new("Frame")
trafficHeader.Size = UDim2.fromScale(1, 0.1)
trafficHeader.BackgroundTransparency = 1
trafficHeader.Parent = trafficRoot

local trafficCount = Instance.new("TextLabel")
trafficCount.Size = UDim2.fromScale(0.75, 1)
trafficCount.BackgroundTransparency = 1
trafficCount.Font = Enum.Font.SourceSans
trafficCount.TextXAlignment = Enum.TextXAlignment.Left
trafficCount.Text = "No commands yet"
trafficCount.Parent = trafficHeader
scaledText(trafficCount)
theme(trafficCount, "TextColor3", C.DimmedText)

local clearButton = makeButton(trafficHeader, "Clear", UDim2.fromScale(0.8, 0), UDim2.fromScale(0.2, 1), "secondary")

local list = Instance.new("ScrollingFrame")
list.Position = UDim2.fromScale(0, 0.13)
list.Size = UDim2.fromScale(1, 0.87)
list.CanvasSize = UDim2.fromScale(0, 0)
list.AutomaticCanvasSize = Enum.AutomaticSize.Y
list.ScrollingDirection = Enum.ScrollingDirection.Y
list.ScrollBarThickness = 9
list.Parent = trafficRoot
theme(list, "BackgroundColor3", C.InputFieldBackground)
theme(list, "BorderColor3", C.InputFieldBorder)
theme(list, "ScrollBarImageColor3", C.ScrollBar)

local listLayout = Instance.new("UIListLayout")
listLayout.SortOrder = Enum.SortOrder.LayoutOrder
listLayout.Padding = UDim.new(0, 6)
listLayout.Parent = list
pad(list, 0.015, 0.01)

local entryCount = 0
local seq = 0

local function preview(text)
	text = tostring(text or ""):gsub("%s+$", "")
	if #text > OUTPUT_PREVIEW then
		return text:sub(1, OUTPUT_PREVIEW) .. "..."
	end
	return text
end

-- Entry text inside the scrolling list keeps a fixed size: AutomaticCanvasSize
-- measures in pixels, so scaled heights there would size against themselves.
local function entryLabel(parent, order, font)
	local lbl = Instance.new("TextLabel")
	lbl.LayoutOrder = order
	lbl.Size = UDim2.fromScale(1, 0)
	lbl.AutomaticSize = Enum.AutomaticSize.Y
	lbl.BackgroundTransparency = 1
	lbl.Font = font
	lbl.TextSize = SMALL_TEXT_MAX
	lbl.TextWrapped = true
	lbl.TextXAlignment = Enum.TextXAlignment.Left
	lbl.TextYAlignment = Enum.TextYAlignment.Top
	lbl.Parent = parent
	return lbl
end

local function addTraffic(req)
	local atBottom = list.CanvasPosition.Y >= list.AbsoluteCanvasSize.Y - list.AbsoluteWindowSize.Y - 4

	seq += 1
	entryCount += 1
	trafficCount.Text = entryCount .. (entryCount == 1 and " command" or " commands")

	local entry = Instance.new("Frame")
	entry.LayoutOrder = seq
	entry.Size = UDim2.fromScale(1, 0)
	entry.AutomaticSize = Enum.AutomaticSize.Y
	entry.BackgroundTransparency = 1
	entry.Parent = list
	local entryLayout = Instance.new("UIListLayout")
	entryLayout.SortOrder = Enum.SortOrder.LayoutOrder
	entryLayout.Parent = entry

	local cmdLabel = entryLabel(entry, 1, Enum.Font.Code)
	cmdLabel.Text = os.date("%H:%M:%S") .. "  > " .. tostring(req.line or req.verb or "?")
	cmdLabel.TextColor3 = studioTheme:GetColor(C.MainText)

	local outLabel = entryLabel(entry, 2, Enum.Font.Code)
	outLabel.Text = "  running..."
	outLabel.TextColor3 = studioTheme:GetColor(C.DimmedText)

	local children = list:GetChildren()
	if entryCount > TRAFFIC_MAX_ENTRIES then
		local oldest
		for _, c in children do
			if c:IsA("Frame") and (not oldest or c.LayoutOrder < oldest.LayoutOrder) then
				oldest = c
			end
		end
		if oldest then
			oldest:Destroy()
			entryCount -= 1
		end
	end

	if atBottom then
		task.defer(function()
			list.CanvasPosition = Vector2.new(0, math.max(0, list.AbsoluteCanvasSize.Y - list.AbsoluteWindowSize.Y))
		end)
	end

	return function(result)
		if result.ok then
			local text = preview(result.text)
			outLabel.Text = "  " .. (text == "" and "(no output)" or text)
			outLabel.TextColor3 = studioTheme:GetColor(C.DimmedText)
		else
			outLabel.Text = "  ! " .. preview(result.error)
			outLabel.TextColor3 = STATUS_COLORS.error
		end
	end
end

onTraffic = function(req)
	local ok, done = pcall(addTraffic, req)
	return ok and done or nil
end

local function syncTrafficButton()
	trafficButton.Text = trafficWidget.Enabled and "Hide traffic" or "Show traffic"
end
syncTrafficButton()
trafficButton.Activated:Connect(function()
	trafficWidget.Enabled = not trafficWidget.Enabled
end)
trafficWidget:GetPropertyChangedSignal("Enabled"):Connect(syncTrafficButton)

clearButton.Activated:Connect(function()
	for _, c in list:GetChildren() do
		if c:IsA("Frame") then
			c:Destroy()
		end
	end
	entryCount = 0
	trafficCount.Text = "No commands yet"
end)

-- Toolbar button toggles the connection widget ------------------------------

local toolbar = plugin:CreateToolbar("RbxText")
local button = toolbar:CreateButton("RbxText", "Show the rbxtext connection settings", "rbxassetid://139070735265955")
button.ClickableWhenViewportHidden = true
button:SetActive(widget.Enabled)
button.Click:Connect(function()
	widget.Enabled = not widget.Enabled
end)
widget:GetPropertyChangedSignal("Enabled"):Connect(function()
	button:SetActive(widget.Enabled)
end)

-- Best effort: Studio may exit before this request is sent; the heartbeat timeout covers that.
plugin.Unloading:Connect(function()
	generation += 1
	if enabled then
		sendDisconnect()
	end
end)

if enabled then
	start()
else
	state = "disconnected"
	showStatus("disconnected", "not connected")
end
