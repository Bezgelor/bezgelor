-----------------------------------------------------------------------------------------------
-- Headless tests of the Bezgelor Field Kit addon, with stand-ins for the client's Lua API.
--
--   lua5.1 addons/test/field_kit_test.lua [addon folder]
--
-- The client is not here, so its API is faked just enough to run the addon's own logic: the
-- JSON code, the channel (join, hello, requests, replies, pushes, timeouts, offline), the tester
-- page's quest setup and quick actions, the bug wizard from area to report number, and the
-- fallback to GameLib.ReportBug; the Quests page (why, step by step, Report a problem preloaded,
-- Take me there, Teleport there only when the server offers it), the entries in the stock
-- quest tracker's and target's menus (against stand-ins of those addons) and its section of
-- known issues, the retest queue in My reports, and the title logo. Windows are stubs that
-- remember what was set on them. What this
-- cannot show is how the window looks or whether the client calls back as assumed; that is the
-- owner's in-game checklist (docs/design/field-kit.md).
-----------------------------------------------------------------------------------------------

local root = arg and arg[1] or "addons/BezgelorFieldKit"
local failures, passed = 0, 0

local function check(cond, what)
	if cond then
		passed = passed + 1
	else
		failures = failures + 1
		io.stderr:write("FAIL: " .. what .. "\n" .. debug.traceback() .. "\n")
	end
end

-----------------------------------------------------------------------------------------------
-- Stand-ins for the client
-----------------------------------------------------------------------------------------------

local env -- per test: what the fakes recorded
-- Per test, across its loads: errors that reached the client (its dialog), errors the addon
-- caught and printed (Errors.lua), and whether the test means to cause some.
local clientErrors, caughtErrors, expectErrors = {}, {}, false
local clientCalls -- the client running one of the addon's functions (below)

local Wnd = {}
Wnd.__index = Wnd

local function newWnd(name, parent)
	return setmetatable({ name = name, parent = parent, children = {}, kids = {}, text = "", shown = true,
		checked = false, enabled = true }, Wnd)
end

-- As in the client, FindChild finds a window of that name among the window's descendants, or
-- returns nil. A window loaded from one of our forms has the children FieldKit.xml gives it, and
-- nothing else. A stock window (another addon's form, not in our file) stays lenient: any name is
-- there, made on first use.
local function findIn(wnd, name)
	for _, kid in pairs(wnd.kids) do
		if kid.name == name then return kid end
	end
	for _, child in ipairs(wnd.children) do
		if child.name == name then return child end
	end
	for _, kid in pairs(wnd.kids) do
		local found = findIn(kid, name)
		if found then return found end
	end
	for _, child in ipairs(wnd.children) do
		local found = findIn(child, name)
		if found then return found end
	end
end

function Wnd:FindChild(name)
	local found = findIn(self, name)
	if found or self.strict then
		return found
	end
	self.kids[name] = newWnd(name, self)
	return self.kids[name]
end
function Wnd:SetText(t) self.text = t end
function Wnd:GetText() return self.text end
function Wnd:SetAML(t)
	-- Only an MLWindow has SetAML in the client; a plain Window's call is "attempt to call method 'SetAML' (a nil value)".
	if self.class and self.class ~= "MLWindow" then
		error("attempt to call method 'SetAML' (a nil value): " .. tostring(self.name) .. " is a " .. tostring(self.class))
	end
	self.text = t
end
function Wnd:Show(b) self.shown = b and true or false end
function Wnd:IsShown() return self.shown end
function Wnd:Invoke() self.shown = true end
function Wnd:Close() self.shown = false end
function Wnd:ToFront() end
function Wnd:SetCheck(b) self.checked = b and true or false end
function Wnd:IsChecked() return self.checked end
function Wnd:Enable(b) self.enabled = b and true or false end
function Wnd:IsEnabled() return self.enabled end
function Wnd:SetData(d) self.data = d end
function Wnd:GetData() return self.data end
function Wnd:GetParent() return self.parent end
function Wnd:GetChildren() local t = {} for i, c in ipairs(self.children) do t[i] = c end return t end
function Wnd:DestroyChildren() self.children = {} end
function Wnd:Destroy()
	if self.parent then
		for i, c in ipairs(self.parent.children) do
			if c == self then table.remove(self.parent.children, i) break end
		end
	end
end
function Wnd:ArrangeChildrenVert() end
-- The client sizes a text window to its text: a line of CRB_InterfaceSmall is 18 px, a paragraph
-- (one <P>) takes as many lines as its length at 6 px a character needs for the window's width
-- (600 px when the stub has no width). The window's bottom moves to its new height, and the call
-- returns the width and height, as the stock addons read them (AbilityAMPs).
function Wnd:SetHeightToContentHeight()
	local nWidth = (self.width and self.width > 0) and self.width or 600
	local nLines = 0
	for strPara in string.gmatch(self.text or "", "<P[^>]*>(.-)</P>") do
		local nChars = #(strPara:gsub("&%a+;", "x"))
		nLines = nLines + math.max(1, math.ceil(nChars * 6 / nWidth))
	end
	if nLines == 0 then nLines = 1 end
	local nHeight = nLines * 18
	local nLeft, nTop, nRight = self:GetAnchorOffsets()
	self:SetAnchorOffsets(nLeft, nTop, nRight, nTop + nHeight)
	return nWidth, nHeight
end
function Wnd:SetVScrollPos() end
function Wnd:GetVScrollRange() return 0 end
function Wnd:SetTextColor(c) self.color = c end
function Wnd:SetMaxTextLength(n) self.maxLength = n end
function Wnd:SetFocus() end
function Wnd:MoveToLocation(l) self.location = l end
function Wnd:GetLocation() return { ToTable = function() return { x = 1 } end } end
function Wnd:SetOpacity(f, rate) self.opacity, self.opacityRate = f, rate end
function Wnd:GetAnchorOffsets()
	local o = self.offsets or { 0, 0, 100, 100 }
	return o[1], o[2], o[3], o[4]
end
function Wnd:SetAnchorOffsets(l, t, r, b) self.offsets = { l, t, r, b } end
function Wnd:SetAnchorPoints(l, t, r, b) self.points = { l, t, r, b } end
function Wnd:GetMouse() return env.mouse end
function Wnd:SetSprite(s) self.sprite = s end
function Wnd:SetTooltip(s) self.tooltip = s end
function Wnd:ChangeArt(s) self.art = s end
function Wnd:GetWidth() return self.width or 0 end
function Wnd:IsValid() return true end

-- Our forms as FieldKit.xml defines them: each Form and its Controls, nested, with their attributes.
local tForms
local function forms()
	if not tForms then
		tForms = {}
		local text = assert(io.open(root .. "/FieldKit.xml")):read("*a")
		local stack = {}
		for strClose, strTag, strAttrs, strSelf in text:gmatch("<(/?)(%a+)([^>]*)>") do
			if strTag == "Form" or strTag == "Control" then
				if strClose == "/" then
					table.remove(stack)
				else
					strSelf = strAttrs:sub(-1) == "/" and "/" or ""
					local a = {}
					for k, v in strAttrs:gmatch('([%w_]+)="([^"]*)"') do a[k] = v end
					local def = { attrs = a, kids = {} }
					if strTag == "Form" then
						tForms[a.Name] = def
					elseif stack[#stack] then
						table.insert(stack[#stack].kids, def)
					end
					if strSelf ~= "/" then
						table.insert(stack, def)
					end
				end
			end
		end
	end
	return tForms
end

-- A window and its children from a form definition, as the client builds it: shown unless the
-- form says Visible="0"; a form placed by offsets alone (all anchor points 0) starts that size.
local function build(def, parent)
	local a = def.attrs
	local w = newWnd(a.Name, parent)
	w.strict = true
	w.class = a.Class
	w.shown = a.Visible ~= "0"
	w.text = a.Text or ""
	w.tooltip = a.Tooltip
	w.radioGroup = a.RadioGroup
	-- The offsets as the form gives them, whatever the anchors (GetAnchorOffsets reads them back).
	w.offsets = { tonumber(a.LAnchorOffset) or 0, tonumber(a.TAnchorOffset) or 0, tonumber(a.RAnchorOffset) or 0, tonumber(a.BAnchorOffset) or 0 }
	w.anchorPoints = { tonumber(a.LAnchorPoint) or 0, tonumber(a.TAnchorPoint) or 0, tonumber(a.RAnchorPoint) or 0, tonumber(a.BAnchorPoint) or 0 }
	for _, kid in ipairs(def.kids) do
		w.kids[kid.attrs.Name] = build(kid, w)
	end
	return w
end

-- The client's text rule 27 for ICComm messages (0x1403e1170 with the flags 0x40): at least one
-- character and at most 50000 (GameFormula 1213); line breaks pass, other control characters
-- (tabs, NUL, DEL) do not.
local function passesRule27(text)
	return type(text) == "string" and #text >= 1 and #text <= 50000 and not text:find("[%z\1-\9\11\12\14-\31\127]")
end

-- The client's upload bucket for the Global channel type and the queue in front of it (addendum 4
-- of docs/research/2026-10-22-addon-channel.md; flush 0x140630580, refill 0x1407a00f0): capacity
-- 100, starting full, 100 more per second, refilled whole bytes at a time. A queued message is
-- released, in order, only while the balance is above 0 (not "at least its length"); it costs its
-- length, and the cost is charged twice when the balance goes negative. A message that is not
-- released blocks all behind it. env.sent gets the text when it leaves the queue; env.sentAt the time.
local function refill()
	local b = env.bucket
	local dt = env.now - b.last
	if dt > 0 then
		local add = math.floor(b.capacity * dt / 1000)
		if b.tokens + add >= b.capacity then
			b.tokens = math.max(b.tokens, b.capacity)
			b.last = env.now
		elseif add > 0 then
			b.tokens = b.tokens + add
			b.last = b.last + add * 1000 / b.capacity
		end
	end
	return b.tokens
end

-- The once-per-world-update flush.
local function flush()
	while #env.queue > 0 do
		local b = env.bucket
		refill()
		if b.tokens <= 0 then break end
		local text = table.remove(env.queue, 1)
		b.tokens = b.tokens - #text
		if b.tokens < 0 then b.tokens = b.tokens - #text end
		table.insert(env.sent, text)
		table.insert(env.sentAt, env.now)
	end
end

-- A channel as the client keeps it, and the userdata the addon holds. SendMessage (0x1406a47d0)
-- returns 0 when the text fails rule 27 or the channel is not ready yet, else the message id.
local function newChannel(name, eType)
	local channel = { name = name, type = eType, nextId = 0, ready = false }
	local methods = {}
	function methods:SetJoinResultFunction(fn, obj) channel.joinFn, channel.obj = fn, obj end
	function methods:SetReceivedMessageFunction(fn, obj) channel.recvFn, channel.recvObj = fn, obj end
	function methods:IsReady() return channel.ready end
	function methods:SendMessage(text)
		if env.refuseSend or not passesRule27(text) or not channel.ready then
			channel.refused = (channel.refused or 0) + 1
			return 0
		end
		channel.nextId = channel.nextId + 1
		table.insert(env.queue, text)
		-- The flush runs once per world update; unless a test steps the frames itself, one comes
		-- right after the call.
		if not env.frameFlush then flush() end
		return channel.nextId
	end
	-- As the client does (0x140764050): each JoinChannel call gives a new Lua object, and they all
	-- reach the same channel. A proxy's __index can be cleared (invalidate): from then on indexing
	-- it raises the error the owner saw, "attempt to index ... (a userdata value)".
	channel.proxies = {}
	function channel:NewProxy()
		local proxy = newproxy(true)
		local mt = getmetatable(proxy)
		-- The client (0x140764050, 0x14005e8e0): the userdata takes registry["Game.ICComm"], which only
		-- the ICComm module's opener makes (package.preload["ICComm"], 0x14050a3c0). No require, no
		-- __index: the owner's "attempt to index ... (a userdata value)" on the first call.
		local function index(_, key)
			local fn = methods[key]
			if not fn then return nil end
			return function(selfArg, ...)
				assert(channel.proxies[selfArg], "Game.ICComm expected (call it with a colon): " .. key)
				return fn(selfArg, ...)
			end
		end
		if env.required.ICComm then mt.__index = index end
		mt.__newindex = function() error("attempt to index a userdata value") end
		self.proxies[proxy] = true
		return proxy
	end
	channel.proxy = channel:NewProxy()
	return channel
end

local function install()
	env = { sent = {}, sentAt = {}, queue = {}, bucket = { capacity = 100, tokens = 100, last = 1000 }, events = {}, reports = {}, now = 1000, timers = {}, handlers = {}, slash = {}, stock = {}, sprites = {},
		clientChannels = {}, joinPackets = 0, characterLoaded = true, playerUnit = true, owned = {}, lostCallbacks = 0,
		luaErrors = {}, printed = {}, required = {} }

	_G.FieldKitCore = nil
	_G.require = function(name)
		if env.requireFails and name == "ICComm" then error("module '" .. name .. "' not found") end
		env.required[name] = true
	end
	_G.os.time = function() return math.floor(env.now / 1000) end

	_G.Apollo = {
		GetTickCount = function() return env.now end,
		-- The tables whose callbacks the client runs: the addon's own (RegisterAddon) and the ones linked
		-- to it (LinkAddon, 0x14013b810, which adds the table to the addon's list, 0x137c20).
		RegisterAddon = function(addon) env.addon = addon env.owned[addon] = true end,
		LinkAddon = function(owner, t)
			if env.owned[owner] and type(t) == "table" then env.owned[t] = true end
		end,
		RegisterSlashCommand = function(cmd, fn, obj) env.slash[cmd] = fn end,
		RegisterEventHandler = function(ev, fn, obj) env.handlers[ev] = fn end,
		LoadForm = function(doc, name, parent, handler)
			local def = forms()[name]
			local w = def and build(def, parent) or newWnd(name, parent)
			if parent then table.insert(parent.children, w) end
			return w
		end,
		IsControlKeyDown = function() return env.ctrl end,
		IsShiftKeyDown = function() return env.shift end,
		StringLength = function(s) return #s end,
		-- The client measures text in a font; here every character of every font is 6 px wide.
		GetTextWidth = function(font, text) return #text * 6 end,
		GetMouse = function() return { x = 400, y = 300 } end,
		-- As in the client (0x14011c3f0): the size in the unit of the pointer and of a menu's offsets, the
		-- window's pixels (nRawWidth, nRawHeight) divided by the interface scale.
		GetDisplaySize = function() return env.display or { nWidth = 1920, nHeight = 1080, nRawWidth = 1920, nRawHeight = 1080, fScale = 1 } end,
		-- The stock addons the Field Kit hooks into (Tracker.lua), when a test puts them there.
		GetAddon = function(name) return env.stock[name] end,
		-- As in the client: a sprite file the client cannot find is skipped without an error; only
		-- the path in env.spritesAt (default the bare name) is found. DoesSpriteExist says whether
		-- the file was read (0x14011b020); IsSpriteLoaded whether the texture has finished loading
		-- in the background (0x14011aeb0), which it has not while the form loads.
		LoadSprites = function(file)
			env.sprites[#env.sprites + 1] = file
			if not env.noSprites and file == (env.spritesAt or "FieldKitSprites.xml") then
				env.spritesRead = true
			end
		end,
		DoesSpriteExist = function(name) return env.spritesRead == true and name == "BezgelorFieldKit_Logo" end,
		IsSpriteLoaded = function(name) return false end,
	}
	_G.XmlDoc = {
		CreateFromFile = function(file)
			return {
				RegisterCallback = function(self, fn, obj) env.docLoaded = function() clientCalls(obj, fn) end end,
				IsLoaded = function() return true end,
			}
		end,
	}
	_G.ApolloTimer = {
		Create = function(sec, rep, fn, obj)
			local t = { fn = fn, obj = obj, sec = sec, rep = rep }
			function t:Stop() self.stopped = true end
			table.insert(env.timers, t)
			return t
		end,
	}
	_G.WindowLocation = { new = function(t) return t end }
	_G.Event_FireGenericEvent = function(name, ...) table.insert(env.events, { name = name, args = { ... } }) end
	-- Print writes to the Debug chat channel.
	_G.Print = function(text)
		table.insert(env.printed, text)
		if text:find("Field Kit error") then table.insert(caughtErrors, text) end
	end
	_G.GameLib = {
		CodeEnumAddonSaveLevel = { Character = 3, Account = 2 },
		CodeEnumInputMouse = { Left = 0, Right = 1 },
		IsCharacterLoaded = function() return env.characterLoaded end,
		GetPlayerUnit = function() return env.playerUnit and { IsValid = function() return true end } or nil end,
		GetTargetUnit = function() return env.target end,
		ReportBug = function(sub, unit, quest, text)
			table.insert(env.reports, { sub = sub, unit = unit, quest = quest, text = text })
		end,
		SetNavPoint = function(pos, mapZone) env.navpoint = { pos = pos, mapZone = mapZone } end,
		ShowNavPointHintArrow = function() env.arrow = true end,
	}
	_G.Quest = { QuestState_Unknown = 0 }
	_G.QuestLib = {
		GetAllEpisodes = function()
			local quests = env.log or {}
			return { { GetVisibleQuests = function() return quests end } }
		end,
	}

	-- The ICComm channel: records what the addon sends; the test answers as the server. As in the
	-- client (0x140764050, 0x140631010): a name of 4 characters or fewer gets nothing; the join is
	-- sent (joinPackets) only the first time a name and type are joined in the session, later calls
	-- return the same channel; IsReady is the flag the server's ServerICCommChannelJoin sets.
	-- The addon gets a userdata (Game.ICComm) whose methods check it is one (luaL_checkudata);
	-- env.channel is the test's view of it. The enums are the client's (0x140c334c0, 0x140c33c80).
	_G.ICCommLib = {
		CodeEnumICCommChannelType = { Global = 1, Group = 2, Guild = 3 },
		CodeEnumICCommJoinResult = { TooManyChannels = 1, NoGuild = 2, NoGroup = 3, BadName = 4, Join = 5, Left = 6,
			MissingEntitlement = 7 },
		GetUploadCapacityByType = function(eType)
			env.capacityCalls = (env.capacityCalls or 0) + 1
			return refill()
		end,
		JoinChannel = function(name, eType)
			env.joins = (env.joins or 0) + 1
			if #name <= 4 then return nil end
			local key = name .. "/" .. tostring(eType)
			local channel = env.clientChannels[key]
			if not channel then
				channel = newChannel(name, eType)
				env.clientChannels[key] = channel
				env.joinPackets = env.joinPackets + 1
			end
			env.channel = channel
			return channel:NewProxy()
		end,
	}
end

-- The client runs a stored callback (an ICComm function, a timer) only for a handler table that
-- belongs to a loaded addon: the setters (0x1406a4280) and ApolloTimer.Create (0x1401335b0) find
-- the addon by the table (0x14013a580, a raw comparison with each table the addon registered or
-- linked); for any other table there is no addon, and the callback helper (0x1406a4360) skips it.
-- Returns whether it ran.
-- The call itself goes through the client's helper (0x1400f3040): the function is looked up by
-- name on the table, skipped when it is not a function, and called with the table first; an error
-- in it is caught by the client's handler (0x1400f3ff0) and becomes the LuaError event, the dialog
-- "An error has occurred in Addon": env.luaErrors, which every test expects to stay empty.
function clientCalls(obj, fn, ...)
	if not env.owned[obj] then
		env.lostCallbacks = env.lostCallbacks + 1
		return false
	end
	if type(obj[fn]) ~= "function" then
		env.lostCallbacks = env.lostCallbacks + 1
		return false
	end
	local ok, err = pcall(obj[fn], obj, ...)
	if not ok then
		table.insert(env.luaErrors, tostring(err))
		table.insert(clientErrors, tostring(err))
	end
	return true
end

-- The server's answer to the join arrives: ServerICCommChannelJoin (result 5, Join) marks the
-- channel ready (0x140630b07) and calls the join-result functions; ServerICCommChannelJoinResult
-- only calls them with its result.
-- The client's object for a join goes dead: indexing it raises, as the owner's report shows.
local function invalidate(proxy)
	getmetatable(proxy).__index = nil
end

local function serverJoins(result)
	local ch = env.channel
	result = result or 5
	if result == 5 then
		ch.ready = true
	end
	return clientCalls(ch.obj, ch.joinFn, ch.proxy, result)
end

local function quest(id, title, tracked, objectives)
	return {
		GetId = function() return id end,
		GetTitle = function() return title end,
		GetConLevel = function() return 3 end,
		IsTracked = function() return tracked end,
		GetState = function() return 1 end,
		GetVisibleObjectiveData = function() return objectives or {} end,
	}
end

local function unit(id, name, player)
	return { GetId = function() return id end, GetName = function() return name end, IsValid = function() return true end,
		IsACharacter = function() return player == true end }
end

-- Load the addon as the client does; `setup` runs after the stand-ins are installed (the stock
-- addons present, our sprites missing).
-- `between` runs after OnLoad and before the form has loaded (OnDocLoaded).
local function load(setup, between)
	install()
	if setup then setup() end
	local toc = assert(io.open(root .. "/toc.xml")):read("*a")
	for script in toc:gmatch('<Script Name="([^"]+)"') do
		local chunk = assert(loadfile(root .. "/" .. script))
		chunk()
	end
	local addon = env.addon
	clientCalls(addon, "OnLoad")
	if between then between(addon) end
	env.docLoaded()
	return addon
end

-- The client fires an event: the handler the addon registered for it, if any.
local function fire(addon, event, ...)
	local fn = env.handlers[event]
	if fn then clientCalls(addon, fn, ...) end
end

local Json -- set after the first load

local settle -- below: lets time pass until the addon's outbox and the client's queue are empty

-- The last request the addon sent, decoded.
local function lastRequest()
	settle()
	return Json.Decode(env.sent[#env.sent])
end

-- Answer as the server: the reply to the last request, or a push.
local function serverSays(message)
	local ch = env.channel
	clientCalls(ch.recvObj, ch.recvFn, ch.proxy, Json.Encode(message), "Bezgelor")
end

local function reply(data, lines)
	serverSays({ v = 1, re = lastRequest().id, ok = true, data = data or {}, lines = lines or {} })
end

local function tick(ms)
	env.now = env.now + (ms or 1000)
	flush()
	for _, t in ipairs(env.timers) do
		if not t.stopped then
			clientCalls(t.obj, t.fn)
		end
	end
end

-- The tests below mostly do not care about the send budget: asking what was sent first lets the
-- seconds pass that the game's bucket needs (the tests of the budget itself do not call this).
function settle()
	local link = env.addon and env.addon.link
	for _ = 1, 200 do
		if env.noSettle or not link or (#link.outbox == 0 and #env.queue == 0) then return end
		tick(1000)
	end
end

local function connect(addon, gm, extra)
	serverJoins(5)
	local hello = lastRequest()
	check(hello.op == "hello" and hello.v == 1, "hello is the first request")
	local data = { gm = gm, protocol = 1, character = "Tester",
		ops = { ["quest.setup"] = gm, ["quest.info"] = gm, why = true, ["bug.submit"] = true, ["bug.context"] = true,
			["bug.status"] = true, ["tp.next"] = gm, ["tp.quest"] = gm, ["tp.npc"] = gm, ["target.kill"] = false,
			["death.revive"] = gm, ["character.level"] = gm, ["why.quest"] = true, ["why.target"] = true,
			["known.quests"] = true, ["quest.where"] = true, ["bug.retest"] = true, ["bug.confirm"] = true,
			["bug.reopen"] = true, ["bug.withdraw"] = true, ["client.error"] = true },
		bug = { areas = { { id = "quest", label = "Quest" }, { id = "npc", label = "NPC" },
			{ id = "challenge", label = "Challenges" }, { id = "other", label = "Other" } },
			issues = { { id = "didnt_count", label = "An objective didn't count" } }, max_description = 500 } }
	for k, v in pairs(extra or {}) do data[k] = v end
	reply(data)
end

-- Every request the addon sent, decoded, oldest first.
local function requests()
	settle()
	local t = {}
	for i, text in ipairs(env.sent) do t[i] = Json.Decode(text) end
	return t
end

-- The last request of an op, or nil.
local function lastOf(op)
	local all = requests()
	for i = #all, 1, -1 do
		if all[i].op == op then return all[i] end
	end
end

-- Answer the request `req` (not necessarily the last) as the server.
local function answer(req, data, lines)
	serverSays({ v = 1, re = req.id, ok = true, data = data or {}, lines = lines or {} })
end

-- The text of every child of a list (lines and button rows), top to bottom.
local function texts(wndList)
	local t = {}
	for _, w in ipairs(wndList.children) do t[#t + 1] = w.text end
	return table.concat(t, "\n")
end

-- The children of a list loaded from a form.
local function rows(wndList, form)
	local t = {}
	for _, w in ipairs(wndList.children) do
		if w.name == form then t[#t + 1] = w end
	end
	return t
end

-- The lines a row's text window shows: its paragraphs, unescaped.
local function paragraphs(wnd)
	local t = {}
	for strPara in string.gmatch(wnd.text or "", "<P[^>]*>(.-)</P>") do
		t[#t + 1] = (strPara:gsub("&lt;", "<"):gsub("&gt;", ">"):gsub("&quot;", '"'):gsub("&amp;", "&"))
	end
	return t
end

-- A report row's words, one line per paragraph, joined with "\n".
local function rowLines(row)
	local wnd = row.kids.RetestHead
	return table.concat(paragraphs(wnd), "\n")
end

local function results(addon)
	local t = {}
	for _, w in ipairs(addon.wndMain:FindChild("Results").children) do t[#t + 1] = w.text end
	return table.concat(t, "\n")
end

-----------------------------------------------------------------------------------------------
-- Tests
-----------------------------------------------------------------------------------------------

local tests = {}

tests["json: round trip, escapes, unicode, numbers"] = function()
	local value = { a = 1, b = { 1, 2, 3 }, s = 'q"uo\\te\n\tline', u = "Größe – ok", f = 1.5, t = true, n = -42 }
	local text = Json.Encode(value)
	local back = Json.Decode(text)
	check(back.a == 1 and back.b[3] == 3 and back.s == value.s and back.u == value.u, "round trip")
	check(back.f == 1.5 and back.t == true and back.n == -42, "numbers and booleans")
	check(Json.Decode('"\\u00e9\\ud83d\\ude00"') == "é😀", "\\u escapes and surrogate pairs")
	local ascii = Json.Encode({ s = "Größe – ok 😀" })
	check(not ascii:find("[\128-\255]"), "what the addon sends is plain ASCII")
	check(Json.Decode(ascii).s == "Größe – ok 😀", "and decodes to the same text")
	check(Json.Decode(Json.Encode("a\255b")) == "a\239\191\189b", "a byte that is not UTF-8 becomes U+FFFD")
	check(Json.Decode('{"re":null,"x":[]}').re == nil, "null is nil")
	check(Json.Encode({}) == "{}" and Json.Encode({ 1, 2 }) == "[1,2]", "empty table and arrays")
	local bad, err = Json.Decode("{oops")
	check(bad == nil and err ~= nil, "malformed text is an error, not a crash")
	check(Json.Decode("[1] x") == nil, "trailing text is refused")
end

-- The Tester tab, its stand-in behind it, Details and My reports, as the window shows them.
local function testerState(addon)
	local w = addon.wndMain
	return {
		shown = w:FindChild("TabTester").shown,
		enabled = w:FindChild("TabTester").enabled,
		tip = w:FindChild("TabTester").tooltip or "",
		waiting = w:FindChild("TabTesterWaiting").shown,
		details = addon.wndQuests:FindChild("DetailsBtn").shown,
		detailsWaiting = addon.wndQuests:FindChild("DetailsWaiting").shown,
	}
end

tests["tabs: Tester unknown until the server answers: shown, disabled, saying it waits"] = function()
	local addon = load()
	local t = testerState(addon)
	check(t.shown and not t.enabled, "the Tester tab shows, disabled")
	check(t.tip:find("^Waiting for the server: testers' quest setup appears here once connected"), "and says why: " .. t.tip)
	check(t.waiting, "the window behind it carries the same note")
	check(not t.details and t.detailsWaiting, "Details is replaced by a waiting note")
	check(addon.wndMain:FindChild("TabQuests").shown ~= false and addon.wndMain:FindChild("TabBug").shown ~= false,
		"Quests and Report a bug show")
	addon:Open("tester")
	check(addon.strPage ~= "tester", "the Tester page does not open yet")
	local wndMine = addon.wndBug:FindChild("MyReportsBtn")
	check(not wndMine.enabled and wndMine.tooltip:find("^Waiting for the server"), "My reports waits, saying so")
	-- Never connected: still unknown, not hidden.
	for _ = 1, 30 do tick(1000) end
	check(addon.link.state == "offline", "offline")
	t = testerState(addon)
	check(t.shown and not t.enabled and t.waiting, "offline before any answer: the tab still shows, disabled")
end

tests["tabs: Tester allowed: the tab and Details are there once the hello is answered"] = function()
	local addon = load()
	connect(addon, true)
	local t = testerState(addon)
	check(t.shown and t.enabled and not t.waiting, "the Tester tab is enabled")
	check(not t.tip:find("Waiting"), "its tooltip says what it is: " .. t.tip)
	check(t.details and not t.detailsWaiting, "Details shows in place of its note")
	local wndMine = addon.wndBug:FindChild("MyReportsBtn")
	check(wndMine.enabled and wndMine.tooltip == "Typed: /c bug status", "My reports is enabled")
	addon:Open("tester")
	check(addon.strPage == "tester", "the Tester page opens")
end

tests["tabs: Tester not allowed: the tab goes once the server says so"] = function()
	local addon = load()
	connect(addon, false)
	local t = testerState(addon)
	check(t.shown == false and not t.waiting, "the Tester tab is hidden")
	check(not t.details and not t.detailsWaiting, "no Details and no note for a player")
	local wndQuests = addon.wndMain:FindChild("TabQuests")
	check(wndQuests.points[1] == 0.25 and wndQuests.offsets[1] == 0, "Quests is the second of four tabs")
	check(addon.wndMain:FindChild("TabNews").points[1] == 0 and addon.wndMain:FindChild("TabNews").offsets[1] == 24,
		"News is the first")
end

-- The padding of the tabs and pages (FieldKit.xml): each tab has a text margin, the pages start
-- below the tabs with room, and a gutter at each side, and Settings rows have space between them.
tests["layout: tabs have a text margin; the pages sit below them with a gutter; rows have space"] = function()
	local main = forms().FieldKitForm
	local tabBottom, tabs, pages = nil, 0, 0
	local tTabNames = { TabQuests = true, TabTester = true, TabTesting = true, TabBug = true, TabNews = true, TabSettings = true }
	for _, kid in ipairs(main.kids) do
		local a = kid.attrs
		if tTabNames[a.Name] then
			tabs = tabs + 1
			check(tonumber(a.ButtonTextXMargin) and tonumber(a.ButtonTextXMargin) >= 8, a.Name .. " has a text margin")
			tabBottom = tonumber(a.BAnchorOffset)
		end
	end
	check(tabs == 6 and tabBottom == 146, "six tabs, 46 px tall: " .. tostring(tabBottom))
	for _, kid in ipairs(main.kids) do
		local a = kid.attrs
		if a.Name and a.Name:match("Page$") then
			pages = pages + 1
			check(tonumber(a.TAnchorOffset) - tabBottom >= 12, a.Name .. " starts 12 px or more below the tabs")
			check(tonumber(a.LAnchorOffset) >= 30 and -tonumber(a.RAnchorOffset) >= 30, a.Name .. " has a 30 px gutter at each side")
		end
	end
	check(pages == 6, "six pages: " .. pages)
	check(forms().SettingRow.attrs.BAnchorOffset == "148", "a settings row is 148 px, with space under its 142 px content (three 28 px choices)")
end

tests["tooltips: every window shows its tooltip at the cursor, also one set from Lua"] = function()
	local forms = assert(io.open(root .. "/FieldKit.xml")):read("*a")
	local nWindows = 0
	for tag in forms:gmatch("<[CF][oo][nr][^>]*>") do
		if tag:match("^<Control ") or tag:match("^<Form ") then
			nWindows = nWindows + 1
			local strName = tag:match(' Name="([^"]+)"') or "?"
			check(tag:find('TooltipType="OnCursor"') ~= nil, strName .. " shows its tooltip at the cursor")
		end
	end
	check(nWindows > 100, "every window checked: " .. nWindows)
end

tests["buttons: a check or radio button listens for ButtonCheck, never ButtonSignal (the client sends it only for push buttons)"] = function()
	local forms = assert(io.open(root .. "/FieldKit.xml")):read("*a")
	local nChecked = 0
	-- A control's own events are the ones before its first child control or its end tag; a
	-- self-closing control has none.
	local nPos = 1
	while true do
		local nStart, nEnd, tag = forms:find("(<Control [^>]*>)", nPos)
		if not nStart then break end
		nPos = nEnd + 1
		if tag:find('ButtonType="Check"', 1, true) and tag:sub(-2) ~= "/>" then
			local strName = tag:match(' Name="([^"]+)"') or "?"
			local nStop = math.min(forms:find("<Control ", nPos, true) or #forms, forms:find("</Control>", nPos, true) or #forms)
			for strEvent in forms:sub(nPos, nStop):gmatch('<Event Name="(%w+)"') do
				nChecked = nChecked + 1
				check(strEvent ~= "ButtonSignal", strName .. " listens for " .. strEvent)
			end
		end
	end
	check(nChecked >= 3, "the Welcome choices are among them: " .. nChecked)
end

tests["quests: the log already has quests when the form loads: the Quests page draws, no error"] = function()
	local addon = load(function()
		env.log = { quest(3480, "Reporting for Duty", true), quest(12, "Other Quest", false) }
	end)
	check(addon:TrackerKnownCount(3480) == 0, "no known issues yet")
	addon:Open("quests")
	check(#addon.wndQuests:FindChild("QuestList").children >= 2, "both quests listed")
end

tests["tabs: every tab button has a tooltip at the cursor"] = function()
	local forms = assert(io.open(root .. "/FieldKit.xml")):read("*a")
	local nTabs = 0
	for tag in forms:gmatch("<Control [^>]*>") do
		if tag:find('RadioGroup="FieldKitTabs"') then
			nTabs = nTabs + 1
			local strName = tag:match(' Name="([^"]+)"') or "?"
			local strTip = tag:match(' Tooltip="([^"]*)"') or ""
			check(#strTip > 0, strName .. " has a tooltip")
			check(tag:find('TooltipType="OnCursor"') ~= nil, strName .. " shows it at the cursor")
		end
	end
	check(nTabs == 6, "six tabs: " .. nTabs)
end

tests["link: joins the channel, says hello, goes online; a player sees only the bug page"] = function()
	local addon = load()
	check(env.channel.name == "BezgelorFieldKit" and env.channel.type == 1, "joins BezgelorFieldKit as a Global channel")
	check(addon.link.state == "connecting", "connecting until the server answers")
	connect(addon, false)
	check(addon.link:IsOnline(), "online after the hello")
	check(not addon:IsTester(), "a player is not a tester")
	check(addon.wndMain:FindChild("TabTester").shown == false, "the tester tab is hidden for a player")
	addon:Open("tester")
	check(addon.strPage == "bug", "a player cannot open the tester page")
	check(addon.wndMain:FindChild("Footer"):FindChild("StatusText").text:find("Connected as Tester"), "the footer says connected")
end

tests["link: the ICComm module is required before the first join; without it the game's object has no methods"] = function()
	local addon = load()
	check(env.required.ICComm, "Link.lua requires ICComm")
	check(addon.link.channel and not addon.link.channelDead, "the channel object works: " .. tostring(addon.link.channelDead))
	check(serverJoins(5) and lastRequest() and lastRequest().op == "hello", "and the hello goes out")
end

tests["link: when the ICComm module will not load, the details say so"] = function()
	local addon = load(function() env.requireFails = true end)
	local text = addon.wndMain:FindChild("Footer"):FindChild("StatusText").tooltip
	check(text:find("ICComm module did not load"), "the module error is in the details: " .. tostring(text))
	check(addon.link.channelDead and addon.link.channelDead:find("attempt to index"), "the dead object is what the notes report")
end

tests["link: a request with no answer times out; the server never answering is offline"] = function()
	local addon = load()
	connect(addon, true)
	local got
	env.now = env.now + 3000 -- the bucket is full again, so the request goes at once
	addon.link:Request("why", { about = "x" }, function(r) got = r end)
	tick(5000)
	check(got == nil, "still waiting after 5 s")
	tick(10000)
	check(got and got.ok == false and got.error.code == "timeout", "times out")

	local addon2 = load()
	for _ = 1, 30 do tick(1000) end
	check(env.joins == 3, "tries to join three times")
	check(addon2.link.state == "offline", "then gives up: offline")
	check(addon2.wndMain:FindChild("Footer"):FindChild("RetryBtn").shown, "and offers Retry")
	local refused
	addon2.link:Request("quest.info", {}, function(r) refused = r end)
	check(refused.error.code == "offline", "requests are refused at once while offline")
end

tests["link: an older server (another protocol) is outdated"] = function()
	local addon = load()
	serverJoins(5)
	serverSays({ v = 1, re = lastRequest().id, ok = false, error = { code = "unsupported_version", supported = { 2 } } })
	check(addon.link.state == "outdated", "outdated")
end

tests["link: a server without the channel answers BadName: offline at once"] = function()
	local addon = load()
	serverJoins(4)
	check(addon.link.state == "offline", "offline on BadName")
end

tests["link: its timer and channel callbacks reach the addon (its own table), so attempts move on"] = function()
	-- The owner's second test: the server opened the channel, but the footer sat at "attempt 1 of
	-- 3": the link's table was not the addon's, so the client ran none of its callbacks. Linked
	-- with Apollo.LinkAddon, the third test still brought no hello; they are the addon's own now.
	local addon = load()
	local timer
	for _, t in ipairs(env.timers) do
		if t.fn == "OnLinkTick" then timer = t end
	end
	check(timer and timer.obj == addon and timer.rep == true, "the link's timer calls the addon's OnLinkTick every second")
	check(env.channel.obj == addon and env.channel.joinFn == "OnLinkJoinResult", "the join result goes to the addon")
	check(env.channel.recvObj == addon and env.channel.recvFn == "OnLinkMessage", "and the server's messages")
	tick(1000)
	check(env.lostCallbacks == 0, "no callback is dropped")
	for _ = 1, 8 do tick(1000) end
	local wndStatus = addon.wndMain:FindChild("Footer"):FindChild("StatusText")
	local tip = wndStatus.tooltip or ""
	check(addon.link.attempts == 2 and tip:find("attempt 2 of 3"), "the timer ticks: a second attempt after 8 s: " .. tip)
	check(wndStatus.text == "Connecting to the server... (attempt 2 of 3)", "on the one status line too: " .. wndStatus.text)
	check(serverJoins(5), "the join result reaches the link")
	check(lastRequest().op == "hello", "and the hello goes")
	reply({ gm = true, character = "Tester", ops = {} })
	check(addon.link:IsOnline() and env.lostCallbacks == 0, "the answer reaches it too: online")
end

tests["link: the join answered while the world loads, its result not delivered: ready, hello"] = function()
	-- The client answers the join before ClientEnteredWorld; should the join-result call not reach
	-- us, IsReady (the flag the answer sets) is enough: the one-second check says hello.
	local addon = load()
	env.channel.ready = true
	tick(1000)
	check(lastRequest() and lastRequest().op == "hello", "hello once the channel is ready")
	reply({ gm = false, character = "Tester", ops = {} })
	check(addon.link:IsOnline(), "online")
	serverJoins(5)
	local hellos = 0
	for _, r in ipairs(requests()) do
		if r.op == "hello" then hellos = hellos + 1 end
	end
	check(hellos == 1, "a late join result does not say hello again")
end

tests["link: started when CharacterCreated came before the form loaded and loading is not done"] = function()
	-- The owner's first test: ServerPlayerCreate (CharacterCreated) arrived while our form was
	-- still loading, and IsCharacterLoaded() stays false until the loading screen is gone.
	local addon = load(function()
		env.characterLoaded = false
		env.playerUnit = false
	end, function(a)
		fire(a, "CharacterCreated")
	end)
	check(env.joinPackets == 1, "the join is sent")
	check(addon.link.state == "connecting", "connecting")
	local wndDetail = addon.wndMain:FindChild("Footer"):FindChild("StatusText")
	check((wndDetail.tooltip or ""):find("Join sent"), "the status line's tooltip says the join went")
	connect(addon, false)
	check(addon.link:IsOnline(), "and online after the hello")
	local tip = wndDetail.tooltip or ""
	check(tip:find("Joining channel BezgelorFieldKit") and tip:find("Join result 5 %(Join%)") and tip:find("Hello sent"),
		"its tooltip lists the steps: " .. tip)
end

tests["link: a CharacterCreated missed entirely: the link starts once the character is in"] = function()
	local addon = load(function()
		env.characterLoaded = false
		env.playerUnit = false
	end)
	check(env.joinPackets == 0, "nothing joined while loading")
	check(addon.wndMain:FindChild("Footer"):FindChild("StatusText").tooltip:find("Waiting for the character"), "the details say why")
	tick(1000)
	check(env.joinPackets == 0, "still loading")
	env.characterLoaded = true
	tick(1000)
	check(env.joinPackets == 1, "joined on the next check after loading")
	connect(addon, false)
	check(addon.link:IsOnline(), "online")
	tick(1000)
	check(env.joinPackets == 1 and env.joins == 1, "and joined once")
end

tests["link: after a /reloadui the channel is already open: hello at once, no second join"] = function()
	local addon = load()
	connect(addon, false)
	local channels = env.clientChannels
	-- The UI reloads; the client keeps its channels.
	local addon2 = load(function()
		env.clientChannels = channels
	end)
	check(env.joinPackets == 0, "the client sends no second join")
	check(lastRequest() and lastRequest().op == "hello", "the hello goes at once on the open channel")
	reply({ gm = false, protocol = 1, character = "Tester", ops = {} })
	check(addon2.link:IsOnline(), "online")
end

tests["link: the channel opened but no join result came: the hello goes on the next tick"] = function()
	load()
	env.channel.ready = true
	tick(1000)
	check(lastRequest() and lastRequest().op == "hello", "hello sent")
end

tests["link: the channel object dies after the join was sent: no error, dropped, joined again, the hello on the new object"] = function()
	-- The owner's timeline: the join went out, the object lost its methods, and the next tick read
	-- IsReady from it (Link.lua:158). Now: no error; the next tick joins again (JoinChannel hands
	-- back the same channel with a new object, sending no second join), and the server's answer
	-- to that join says hello on the new object.
	local addon = load()
	local first = addon.link.channel
	invalidate(first)
	tick(1000)
	check(addon.link.channel == nil and addon.link.channelDead, "the dead object is dropped: " .. tostring(addon.link.channelDead))
	tick(1000)
	check(addon.link.attempts == 2 and addon.link.channel and addon.link.channel ~= first, "joined again, on a new object")
	check(env.joins == 2 and env.joinPackets == 1, "JoinChannel twice, one join on the wire")
	check(serverJoins(5), "the server's answer reaches the link")
	check(lastRequest() and lastRequest().op == "hello", "and the hello goes on the new object")
	reply({ gm = false, protocol = 1, character = "Tester", ops = {} })
	check(addon.link:IsOnline(), "online")
end

tests["link: a channel object dead from the start: three joins, then offline; nothing raised"] = function()
	local addon = load(function()
		local join = ICCommLib.JoinChannel
		ICCommLib.JoinChannel = function(name, eType)
			local proxy = join(name, eType)
			if proxy then invalidate(proxy) end
			return proxy
		end
	end)
	for _ = 1, 6 do tick(1000) end
	check(addon.link.state == "offline", "offline after the attempts: " .. tostring(addon.link.state))
	check(addon.link.attempts == 3 and env.joins == 3, "three joins and no more: " .. tostring(env.joins))
	check(addon.link.channel == nil, "no object kept")
end

tests["link: a request on an object that died online: not sent, then joined again and the hello goes"] = function()
	local addon = load()
	connect(addon, false)
	local first = addon.link.channel
	invalidate(first)
	local got
	env.now = env.now + 3000
	addon.link:Request("why", { quest = 1 }, function(reply) got = reply end)
	check(got and got.error and got.error.code == "not_sent", "the request says it was not sent")
	check(addon.link.channel == nil and addon.link.channelDead, "the object is dropped")
	tick(1000)
	check(addon.link.channel and addon.link.channel ~= first, "joined again, on a new object")
	check(lastRequest() and lastRequest().op == "hello", "the hello goes at once: the channel was already open")
	reply({ gm = false, protocol = 1, character = "Tester", ops = {} })
	check(addon.link:IsOnline(), "online again")
end

-- The link's live timers: the one-second tick, the ones not stopped.
local function liveLinkTimers()
	local n = 0
	for _, t in ipairs(env.timers) do
		if t.fn == "OnLinkTick" and not t.stopped then n = n + 1 end
	end
	return n
end

tests["link: CharacterCreated while connecting or online: no second join, no second timer"] = function()
	local addon = load()
	check(env.joins == 1 and liveLinkTimers() == 1, "one join and one timer when the link starts")
	fire(addon, "CharacterCreated")
	check(addon.link.state == "connecting" and env.joins == 1, "while connecting, CharacterCreated joins nothing")
	check(liveLinkTimers() == 1, "and makes no second timer")
	connect(addon, false)
	fire(addon, "CharacterCreated")
	check(addon.link:IsOnline() and env.joins == 1, "online, CharacterCreated joins nothing")
	check(liveLinkTimers() == 1, "and makes no second timer")
end

tests["link: offline, CharacterCreated joins again, once; a replaced timer is stopped"] = function()
	local real
	local addon = load(function()
		real = ICCommLib.JoinChannel
		ICCommLib.JoinChannel = nil -- the game refuses at once: offline
	end)
	check(addon.link.state == "offline" and not env.joins, "offline at once, nothing joined")
	ICCommLib.JoinChannel = real
	fire(addon, "CharacterCreated")
	check(addon.link.state == "connecting" and env.joins == 1, "offline: CharacterCreated joins again, once")
	check(liveLinkTimers() == 1, "and still one timer")

	-- A replaced timer: Stop stops it; a later Start makes one new timer, and the old one stays stopped.
	local old = addon.link.timer
	addon.link:Stop()
	check(old.stopped and addon.link.timer == nil, "Stop stops the timer and forgets it")
	check(liveLinkTimers() == 0, "no timer runs after Stop")
	fire(addon, "CharacterCreated")
	check(liveLinkTimers() == 1 and old.stopped, "the next Start leaves one live timer; the old one is stopped")
	check(env.joins == 1, "and no join for it while connecting")
end

tests["link: JoinChannel failing or missing says so in the details"] = function()
	local addon = load(function()
		ICCommLib.JoinChannel = function() error("bad argument") end
	end)
	check(addon.link.state == "offline", "offline")
	check(addon.wndMain:FindChild("Footer"):FindChild("StatusText").tooltip:find("JoinChannel failed: .*bad argument"), "the error is shown")
	local addon2 = load(function()
		ICCommLib.JoinChannel = nil
	end)
	check(addon2.link.state == "offline", "offline without ICCommLib.JoinChannel")
	check(addon2.wndMain:FindChild("Footer"):FindChild("StatusText").tooltip:find("no ICCommLib.JoinChannel"), "and says so")
end

tests["tester: quest setup sends the plan, shows each step and remembers it"] = function()
	local addon = load()
	connect(addon, true)
	check(addon:IsTester(), "a GM is a tester")
	addon:Open()
	check(addon.strPage == "news", "the window opens on News, for a tester too")
	addon:ShowPage("tester")

	local page = addon.wndTester
	page:FindChild("QuestId"):SetText("3480")
	addon:OnLookupQuest()
	local info = lastRequest()
	check(info.op == "quest.info" and info.args.quest_id == 3480, "look up asks quest.info")
	reply({ id = 3480, title = "Reporting for Duty", level = 3, min_level = 2, zone = "Northern Wilds", givers = { "Durek" }, state = "not in the quest log" })
	check(page:FindChild("QuestCardText").text:find("Reporting for Duty"), "the card shows the title")
	check(page:FindChild("LevelValue").text == "2", "the level box gets the quest's minimum")

	page:FindChild("StepReset"):SetCheck(true)
	page:FindChild("StepLevel"):SetCheck(true)
	page:FindChild("LevelValue"):SetText("")
	page:FindChild("StepAdd"):SetCheck(true)
	page:FindChild("TravelNone"):SetCheck(false)
	page:FindChild("TravelGiver"):SetCheck(true)
	addon:OnRunSetup()
	local req = lastRequest()
	check(req.op == "quest.setup", "runs quest.setup")
	check(req.args.quest_id == 3480 and req.args.reset == true and req.args.add == true and req.args.prep == false, "the steps")
	check(req.args.level == "min" and req.args.travel == "giver", "level min, travel to the giver")
	check(not page:FindChild("RunBtn").enabled, "Set it up waits for the answer")

	serverSays({ v = 1, push = "setup.step", data = { step = "reset", label = "Reset", status = "done", lines = { "Took it out." } } })
	serverSays({ v = 1, push = "setup.step", data = { step = "add", label = "Add", status = "done", lines = { "Gave you it." } } })
	reply({ quest_id = 3480, steps = {} }, { "Took it out.", "Gave you it." })
	local text = results(addon)
	check(text:find("Reset: Took it out.") and text:find("Add: Gave you it.") and text:find("Ready: quest 3480"), "results show each step and the end")
	check(text:find("/c quest setup 3480 reset level add go", 1, true), "results show the typed equivalent")
	check(page:FindChild("RunBtn").enabled, "Set it up is back")

	local saved = addon:OnSave(GameLib.CodeEnumAddonSaveLevel.Character)
	check(#saved.tRecent == 1 and saved.tRecent[1].quest_id == 3480 and saved.tRecent[1].title == "Reporting for Duty", "the setup is remembered in the client")
	check(#page:FindChild("RecentList").children == 1, "and listed")
end

tests["tester: nothing ticked, or no quest, is caught before sending"] = function()
	local addon = load()
	connect(addon, true)
	local before = #env.sent
	addon:OnRunSetup()
	addon.wndTester:FindChild("QuestId"):SetText("12")
	addon:OnRunSetup()
	check(#env.sent == before, "nothing sent")
	check(results(addon):find("Type a quest id first") and results(addon):find("Tick at least one step"), "says why")
end

tests["tester: quick actions send their requests; refusals show in red"] = function()
	local addon = load()
	connect(addon, true)
	env.target = unit(77, "Moodie Yeti")
	addon:OnQuickWhy()
	check(lastRequest().op == "why" and lastRequest().args.about == "Moodie Yeti", "why about the target")
	serverSays({ v = 1, re = lastRequest().id, ok = false, error = { code = "forbidden", message = "You don't have permission", permission = "x" } })
	check(results(addon):find("You don't have permission"), "a refusal is shown")
	addon.wndTester:FindChild("NpcId"):SetText("1234")
	addon:OnQuickNpc()
	check(lastRequest().op == "tp.npc" and lastRequest().args.creature_id == 1234, "go to npc")
	addon.wndTester:FindChild("QuickLevel"):SetText("12")
	addon:OnQuickLevel()
	check(lastRequest().op == "character.level" and lastRequest().args.level == 12, "set level")
	addon:OnQuickRevive()
	check(lastRequest().op == "death.revive", "revive")
	check(not addon.wndTester:FindChild("KillBtn").enabled, "kill target is off when the server says so")
end

tests["wizard: a quest report from area to report number"] = function()
	local addon = load()
	env.log = { quest(3480, "Reporting for Duty", true), quest(12, "Other Quest", false) }
	connect(addon, false)
	addon:Open("bug")
	local page = addon.wndBug
	check(page:FindChild("AreaStep").shown and not page:FindChild("NextBtn").enabled, "starts at the area, Next off")

	local area = page:FindChild("AreaList").children[1]
	addon:OnListItem(area, area)
	check(addon.tBug.area == "quest" and page:FindChild("NextBtn").enabled, "picking an area enables Next")
	addon:OnWizardNext()
	check(page:FindChild("DetailStep").shown, "quest: the details step")
	check(addon.tBug.quest and addon.tBug.quest.id == 3480, "the tracked quest is picked for you")
	check(lastRequest().op == "bug.context", "asks the server what /c bug would offer")
	reply({ quests = { { id = 999, title = "Server Quest" } }, abilities = {} })

	local issue
	for _, w in ipairs(page:FindChild("DetailList").children) do
		local d = w:GetData()
		if d and d.kind == "issue" then issue = w end
	end
	addon:OnListItem(issue, issue)
	check(addon.tBug.issue == "didnt_count", "the problem")
	addon:OnWizardNext()
	check(page:FindChild("DescribeStep").shown, "describe")
	page:FindChild("Description"):SetText("The crates did not count.")
	addon:OnDescriptionChanged()
	check(page:FindChild("CharCount").text == "25 / 500", "the counter")
	addon:OnWizardNext()
	check(page:FindChild("ReviewStep").shown and page:FindChild("ReviewText").text:find("Reporting for Duty"), "review shows the quest")
	check(page:FindChild("NextBtn").text == "Send", "the last button sends")
	addon:OnWizardNext()

	local req = lastRequest()
	check(req.op == "bug.submit", "sends bug.submit")
	check(req.args.area == "quest" and req.args.issue == "didnt_count" and req.args.quest_id == 3480, "with the details")
	check(req.args.description == "The crates did not count." and req.args.unit_id == nil, "and the words, no creature")
	reply({ report_id = 41, status = "received" })
	check(page:FindChild("DoneStep").shown and page:FindChild("DoneText").text:find("was sent. Its number is 41"), "the sent confirmation with the report number")

	serverSays({ v = 1, push = "bug.status", data = { report_id = 41, status = "fixed", status_text = "fixed" } })
	check(#page:FindChild("ReportList").children == 1, "a status push shows on the done page")
end

local function chooseWizardItem(addon, list, kind, id)
	for _, w in ipairs(addon.wndBug:FindChild(list).children) do
		local data = w:GetData()
		if data and data.kind == kind and data.id == id then
			addon:OnListItem(w, w)
			return w
		end
	end
	error("Missing " .. kind .. " " .. tostring(id) .. " in " .. list)
end

tests["wizard: challenge selection survives expiry and sends its own id"] = function()
	local addon = load()
	connect(addon, false)
	env.target = unit(5001, "Grumpy Boulderback")
	addon:WizardFromQuest(3480, "Reporting for Duty")
	local why = lastOf("why.quest")
	addon:OnWizardBack()
	local page = addon.wndBug
	local list = page:FindChild("DetailList")
	local area = chooseWizardItem(addon, "AreaList", "area", "challenge")
	check(area:FindChild("Label").text == "Challenges", "Challenges in the server's list")
	addon:OnWizardNext()
	check(lastRequest().op == "bug.context" and lastRequest().args.area == "challenge", "asks only for challenges")
	reply({ challenges = { { id = 415, title = "Canopy", active = true }, { id = 52, title = "Climb", active = false } } })
	answer(why, {}, { "Old quest details" })
	check(not addon.tBug.why and not addon.tBug.origin, "the previous quest's answer stays out of the report")
	local items = rows(list, "ListItem")
	check(items[1]:FindChild("Label").text:find("Canopy") and items[1]:FindChild("Label").text:find("active")
		and items[2]:GetData().id == 52, "active and inactive challenges in server order")
	check(items[3].checked and not addon.tBug.challenge and not page:FindChild("TargetRow").shown, "no automatic choice or target")
	chooseWizardItem(addon, "DetailList", "challenge", 415)
	addon:OnWizardNext()
	addon:OnWizardBack()
	reply({ challenges = {} })
	check(rows(list, "ListItem")[1].checked and addon.tBug.challenge.id == 415, "an expired selection stays visible")
	addon:OnWizardNext()
	page:FindChild("Description"):SetText("The timer stopped.")
	addon:OnWizardNext()
	check(page:FindChild("ReviewText").text:find("Canopy") and page:FindChild("ReviewText").text:find("#415"), "review shows the challenge")
	addon:OnWizardNext()
	local req = lastRequest()
	check(req.op == "bug.submit" and req.args.area == "challenge" and req.args.challenge_id == 415, "the selected challenge")
	check(req.args.quest_id == nil and req.args.unit_id == nil and req.args.issue == nil and req.args.description == "The timer stopped.", "only challenge details")
end

tests["wizard: a missing challenge can be described without an id"] = function()
	local addon = load()
	connect(addon, false)
	chooseWizardItem(addon, "AreaList", "area", "challenge")
	addon:OnWizardNext()
	reply({})
	check(addon.wndBug:FindChild("NextBtn").enabled, "details are optional even without a list")
	check(addon.wndBug:FindChild("StepHint").text:find("press Next"), "explains how to skip the picker")
	addon:OnWizardNext()
	check(addon.wndBug:FindChild("StepHint").text:find("name and zone"), "asks for identifying details when skipped")
	check(not addon.wndBug:FindChild("NextBtn").enabled, "a missing challenge needs a description")
	addon.wndBug:FindChild("Description"):SetText("It never started.")
	addon:OnWizardNext()
	addon:OnWizardNext()
	local args = lastRequest().args
	check(args.area == "challenge" and args.challenge_id == nil and args.description == "It never started.", "description only")
end

tests["wizard: switching areas clears the challenge and ignores its late list"] = function()
	local addon = load()
	connect(addon, false)
	chooseWizardItem(addon, "AreaList", "area", "challenge")
	addon:OnWizardNext()
	reply({ challenges = { { id = 415, title = "Canopy" } } })
	chooseWizardItem(addon, "DetailList", "challenge", 415)
	chooseWizardItem(addon, "DetailList", "challenge", nil)
	check(not addon.tBug.challenge, "can remove the selection")
	chooseWizardItem(addon, "DetailList", "challenge", 415)
	addon:OnWizardNext()
	addon:OnWizardBack()
	local pending = lastRequest()
	addon:OnWizardBack()
	chooseWizardItem(addon, "AreaList", "area", "quest")
	addon:OnWizardNext()
	check(not addon.tBug.challenge and lastRequest().args.area == nil, "no challenge carried into a quest")
	reply({ quests = { { id = 99, title = "A quest" } } })
	answer(pending, { challenges = { { id = 415, title = "Canopy" } } })
	chooseWizardItem(addon, "DetailList", "quest", 99)
	check(addon.tBug.quest.id == 99, "the quest list survived a late challenge reply")
end

tests["wizard: native challenge fallback keeps the id and whole UTF-8 characters"] = function()
	local addon = load()
	connect(addon, false)
	env.target = unit(5001, "Grumpy Boulderback")
	chooseWizardItem(addon, "AreaList", "area", "npc")
	addon:OnWizardNext()
	reply({})
	addon:OnWizardBack()
	chooseWizardItem(addon, "AreaList", "area", "challenge")
	addon:OnWizardNext()
	reply({ challenges = { { id = 415, title = "Canopy" } } })
	chooseWizardItem(addon, "DetailList", "challenge", 415)
	addon:OnWizardNext()
	addon.wndBug:FindChild("Description"):SetText(string.rep("é", 500))
	addon:OnWizardNext()
	addon.link:SetState("offline")
	addon:OnWizardNext()
	local r = env.reports[1]
	local prefix = "[Challenge #415] "
	check(r.sub == 37 and r.quest == 0 and r.unit == nil, "native Other, no quest or previous target")
	check(r.text == prefix .. string.rep("é", 500 - #prefix), "prefix included within the character budget")
end

tests["wizard: an older server answering mid-report gets a native report"] = function()
	local addon = load()
	local areas = rows(addon.wndBug:FindChild("AreaList"), "ListItem")
	check(areas[#areas - 1]:GetData().id == "challenge" and areas[#areas]:GetData().id == "other", "default Challenges above Something else")
	chooseWizardItem(addon, "AreaList", "area", "challenge")
	addon:OnWizardNext()
	connect(addon, false, { bug = { areas = { { id = "other", label = "Other" } } } })
	addon:OnWizardNext()
	addon.wndBug:FindChild("Description"):SetText("No credit.")
	addon:OnWizardNext()
	addon:OnWizardNext()
	check(not lastOf("bug.context") and not lastOf("bug.submit"), "no unsupported challenge requests")
	check(env.reports[1].text == "[Challenge] No credit.", "native report identifies the area without an id")
end

tests["wizard: a creature report takes the target, or the next unit clicked"] = function()
	local addon = load()
	connect(addon, false)
	env.target = unit(5001, "Grumpy Boulderback")
	addon.tBug.area = "npc"
	addon:OnWizardNext()
	check(addon.tBug.unit.id == 5001, "the target is taken")
	addon:OnPickInWorld()
	check(addon.bPicking, "picking")
	addon:OnGameClickUnit(unit(6002, "Clicked One"))
	check(addon.tBug.unit.id == 6002 and not addon.bPicking, "the clicked unit")
	addon:OnGameClickUnit(unit(7003, "Later Click"))
	check(addon.tBug.unit.id == 6002, "later clicks are ignored")
	addon:OnWizardNext()
	addon.wndBug:FindChild("Description"):SetText("It walks through walls.")
	addon:OnWizardNext()
	addon:OnWizardNext()
	check(lastRequest().args.unit_id == 6002, "unit_id sent")
end

tests["wizard: rate limited keeps the report on the review page"] = function()
	local addon = load()
	connect(addon, false)
	addon.tBug.area = "other"
	addon:OnWizardNext()
	addon.wndBug:FindChild("Description"):SetText("x")
	addon:OnWizardNext()
	addon:OnWizardNext()
	serverSays({ v = 1, re = lastRequest().id, ok = false, error = { code = "rate_limited", message = "Please wait a little.", retry_after = 7 } })
	check(addon.wndBug:FindChild("ReviewStep").shown, "still on review")
	check(addon.wndBug:FindChild("ReviewText").text:find("in 7 seconds"), "says when")
end

tests["wizard: offline, the report goes through GameLib.ReportBug"] = function()
	local addon = load()
	for _ = 1, 30 do tick(1000) end
	check(addon.link.state == "offline", "offline")
	check(addon.wndBug:FindChild("OfflineNote").shown, "the wizard says so")
	env.log = { quest(3480, "Reporting for Duty", true) }
	addon.tBug.area = "quest"
	addon:OnWizardNext()
	addon.tBug.issue = "didnt_count"
	addon:OnWizardNext()
	addon.wndBug:FindChild("Description"):SetText("Broken.")
	addon:OnWizardNext()
	addon:OnWizardNext()
	local r = env.reports[1]
	check(r and r.sub == 23 and r.quest == 3480, "the client's report, quest subcategory and the quest")
	check(r.text:find("^Broken%.") and r.text:find("objective"), "the words, with the problem")
	check(addon.wndBug:FindChild("DoneStep").shown, "done")
end

tests["opening: slash commands, the hotkey and the Interface Menu"] = function()
	local addon = load()
	check(env.slash.fk == "OnSlashCommand" and env.slash.fieldkit == "OnSlashCommand", "/fk and /fieldkit")
	local menu
	for _, e in ipairs(env.events) do if e.name == "InterfaceMenuList_NewAddOn" then menu = e end end
	check(menu and menu.args[1] == "Bezgelor Field Kit" and menu.args[2][1] == "FieldKit_ToggleWindow", "an Interface Menu entry")
	addon:OnSlashCommand("fk", "")
	check(addon.wndMain.shown, "/fk opens")
	addon:OnSlashCommand("fk", "")
	check(not addon.wndMain.shown, "/fk again closes")
	addon:OnSlashCommand("fk", "key g")
	check(addon.strHotkey == "G", "/fk key g")
	addon.wndMain:Close()
	env.ctrl, env.shift = true, true
	addon:OnSystemKeyDown(string.byte("G"))
	check(addon.wndMain.shown, "Ctrl+Shift+G opens")
	env.ctrl = false
	addon:OnSystemKeyDown(string.byte("G"))
	check(addon.wndMain.shown, "G alone does nothing")
	local saved = addon:OnSave(GameLib.CodeEnumAddonSaveLevel.Account)
	check(saved.strHotkey == "G", "the hotkey is saved")
end

-- A why.quest answer for quest 3480, step 2 waiting on a creature nobody can find.
local function whyAnswer(req)
	answer(req, {
		quest_id = 3480, title = "'Reporting for Duty'", state = "in_progress", quest_lines = {},
		objectives = {
			{ index = 0, text = "Talk to Durek", done = true, counts = "It counts when you talk to: Durek.", waiting = { "This step is done." }, units = {} },
			{ index = 1, text = "Kill 3 Yetis", done = false, counts = "It counts when you defeat: Yeti.",
				waiting = { "Still to do: 3 more (0 of 3 so far)." }, blocked = true,
				units = { { creature_id = 9, name = "Yeti", status = "no_spawn", text = "Yeti: we do not know of one in the world." } } },
		},
		known = { { quest_id = 3480, objectives = { 1 }, summary = "The yetis may not count.", workaround = "Leave the cave and come back." } },
		where = { kind = "objective", index = 1, label = "the yeti cave", position = { x = 1, y = 2, z = 3 }, map_zone_id = 7 },
	}, { "About 'Reporting for Duty':", "2. Kill 3 Yetis", "   Still to do: 3 more (0 of 3 so far)." })
end

tests["quests: the page lists your quests, explains one step by step, with a row of buttons per step"] = function()
	local addon = load()
	env.log = { quest(3480, "Reporting for Duty", true), quest(12, "Other Quest", false) }
	connect(addon, false)
	addon:Open("quests")
	check(addon.strPage == "quests" and addon.wndQuests.shown, "the Quests page opens")
	local list = addon.wndQuests:FindChild("QuestList")
	check(#list.children == 2 and list.children[1].kids.Label.text:find("^%* Reporting for Duty"), "the log, tracked first")

	addon:OnListItem(list.children[1], list.children[1])
	local req = lastOf("why.quest")
	check(req and req.args.quest_id == 3480 and req.args.objective == nil, "asks why.quest for the whole quest")
	whyAnswer(req)

	local answerList = addon.wndQuests:FindChild("AnswerList")
	local text = texts(answerList)
	check(text:find("2. Kill 3 Yetis") and text:find("we do not know of one"), "each step, with where its creatures are")
	check(text:find("Known issue %(step 2%): The yetis may not count.") and text:find("Leave the cave"), "the known issue and its workaround")
	check(text:find("Where to go: the yeti cave"), "where to go")
	local actions = rows(answerList, "StepActions")
	check(#actions == 2, "a row of buttons under each step")
	check(actions[2].kids.TakeStepBtn.shown and not actions[1].kids.TakeStepBtn.shown, "Take me there only for a step not done")
	check(not actions[2].kids.TeleportStepBtn.shown, "no teleport for a player")
	check(not addon.wndQuests:FindChild("DetailsBtn").shown, "no details box for a player")
end

tests["quests: Report a problem from a step opens the wizard with everything but your words"] = function()
	local addon = load()
	env.log = { quest(3480, "Reporting for Duty", true) }
	connect(addon, false)
	env.target = unit(77, "Grumpy Yeti")
	addon:QuestsAsk(3480, "Reporting for Duty", 1)
	check(lastOf("why.quest").args.objective == 1, "asks about step 2 (index 1)")
	whyAnswer(lastOf("why.quest"))

	local step = rows(addon.wndQuests:FindChild("AnswerList"), "StepActions")[2]
	addon:OnStepReport(step.kids.ReportStepBtn, step.kids.ReportStepBtn)
	check(addon.strPage == "bug" and addon.wndBug:FindChild("DescribeStep").shown, "straight to your words")
	addon.wndBug:FindChild("Description"):SetText("Killed three, still 0.")
	addon:OnWizardNext()
	local review = addon.wndBug:FindChild("ReviewText").text
	check(review:find("Quest: Reporting for Duty") and review:find("Step: 2") and review:find("Your target: Grumpy Yeti"), "the review shows quest, step and target")
	check(review:find("What the server says") and review:find("Kill 3 Yetis"), "and the server's answer")
	addon:OnWizardNext()
	local sent = lastOf("bug.submit").args
	check(sent.area == "quest" and sent.quest_id == 3480 and sent.issue == "didnt_count", "a quest report about that quest")
	check(sent.objective == 1 and sent.origin == "tracker" and sent.unit_id == 77, "with the step, where it came from and the target")
	check(sent.description == "Killed three, still 0.", "and your words")
end

tests["quests: Take me there pins the place and points the arrow; Teleport there only when the server offers it"] = function()
	local addon = load()
	connect(addon, false)
	addon:TakeMeThere(3480, 1)
	local req = lastOf("quest.where")
	check(req.args.quest_id == 3480 and req.args.objective == 1, "asks where")
	answer(req, { kind = "objective", label = "the yeti cave", position = { x = 10.5, y = -2, z = 30 }, map_zone_id = 7, here = true, teleport = false })
	check(env.navpoint and env.navpoint.pos.x == 10.5 and env.navpoint.pos.z == 30 and env.navpoint.mapZone == 7, "the client's map pin")
	check(env.arrow, "and its arrow")
	local opened
	for _, e in ipairs(env.events) do if e.name == "ContentFinder_OpenMapToNavPoint" then opened = e.args[1] end end
	check(opened == 7, "the map opens at the pin")

	-- A player: the server says no teleport, so none is asked for.
	local before = #env.sent
	addon:TeleportThere(3480, nil)
	answer(lastOf("quest.where"), { kind = "giver", label = "Durek", position = { x = 1, y = 1, z = 1 }, teleport = false, teleport_op = "tp.quest" })
	check(#env.sent == before + 1 and lastRequest().op == "quest.where", "no teleport request for a player")

	-- A Game Master: the teleport the server named.
	local gm = load()
	connect(gm, true)
	gm:TeleportThere(3480, 1)
	answer(lastOf("quest.where"), { kind = "objective", label = "cave", position = { x = 1, y = 1, z = 1 }, teleport = true, teleport_op = "tp.next" })
	check(lastRequest().op == "tp.next" and lastRequest().args.quest_id == 3480, "tp.next for a step of a quest in the log")
end

tests["tracker: our entries in the quest tracker's menu; a step's entry asks about that step"] = function()
	local closed = false
	local tracker = { xmlDoc = {} }
	function tracker:ShowQuestRightClick(queQuest)
		self.wndQuestRightClick = Apollo.LoadForm(self.xmlDoc, "QuestTrackerRightClick", nil, self)
		self.wndQuestRightClick.offsets = { 0, 0, 200, 222 } -- QuestTrackerRightClick, after its Move
		self.shownFor = queQuest
	end
	function tracker:OnQuestTrackerRightClickClose() closed = true end
	-- The stock tracker is there before the Field Kit loads.
	local addon = load(function() env.stock.QuestTracker = tracker end)
	check(addon.bQuestMenuHooked, "the menu is hooked")
	connect(addon, false)

	local q = quest(3480, "Reporting for Duty", true, {
		{ nIndex = 0, strDescription = "Talk to Durek", nCompleted = 1, nNeeded = 1 },
		{ nIndex = 1, strDescription = "Kill <T>3</T> Yetis", nCompleted = 0, nNeeded = 3 },
	})
	tracker:ShowQuestRightClick(q)
	check(tracker.shownFor == q, "the tracker's own menu still opens")
	local menu = tracker.wndQuestRightClick
	local extra = rows(menu, "TrackerMenuExtra")[1]
	local items = extra.kids.ExtraList.children
	check(#items == 3, "why, report, and one entry for the step not done")
	check(items[1].text == "Why? (this quest)" and items[2].text == "Report a problem", "the two quest entries, short enough: "
		.. items[1].text)
	check(items[1].tooltip:find("^Why isn't this working%?"), "the whole text in the tooltip")
	check(items[3].text:find("^Why%? Kill 3 Yetis"), "the step's entry, without markup")

	addon:OnTrackerMenuItem(items[3], items[3])
	check(closed, "the tracker's menu closes")
	local req = lastOf("why.quest")
	check(req.args.quest_id == 3480 and req.args.objective == 1 and addon.strPage == "quests", "asks about that step, on the Quests page")

	tracker:ShowQuestRightClick(q)
	local items2 = rows(tracker.wndQuestRightClick, "TrackerMenuExtra")[1].kids.ExtraList.children
	addon:OnTrackerMenuItem(items2[2], items2[2])
	check(addon.strPage == "bug" and addon.tBug.quest.id == 3480 and addon.tBug.origin == "tracker", "Report a problem opens the wizard on the quest")
end

-- The stock menu rows (QuestTracker.xml, QuestTrackerRightClick, RightClickOpenLogBtn and the rest).
local ktStockRow = { height = 25, base = "BK3:btnHolo_ListView_Mid", font = "CRB_InterfaceSmall", margin = "8" }


local function formAttrs(strForm)
	local forms = assert(io.open(root .. "/FieldKit.xml")):read("*a")
	local tag = forms:match('<Form [^>]*Name="' .. strForm .. '"[^>]*>')
	local t = {}
	for k, v in (tag or ""):gmatch('([%w_]+)="([^"]*)"') do t[k] = v end
	return t
end

-- bez-5c1r (Discord): "Abandon" in the tracker's menu opened the Field Kit and the quest stayed. The stock
-- layout (QuestTracker.xml, QuestTrackerRightClick, 200 x 222): RightClickList inset 30 px on every side;
-- in it RightClickAbandonBtn at 137-162, whose child AbandonConfirmWindow (the Yes / No popout, NoClip)
-- opens 25-115 px below the button's top, so over whatever lies below the stock rows.
tests["tracker: our rows are not under the Abandon confirmation of the stock menu (bez-5c1r)"] = function()
	local tracker = { xmlDoc = {} }
	function tracker:ShowQuestRightClick(queQuest)
		self.wndQuestRightClick = Apollo.LoadForm(self.xmlDoc, "QuestTrackerRightClick", nil, self)
		self.wndQuestRightClick.offsets = { 500, 300, 700, 522 }
		self.wndQuestRightClick:FindChild("RightClickList").offsets = { 30, 30, -30, -30 }
		self.wndQuestRightClick:FindChild("RightClickList").points = { 0, 0, 1, 1 }
	end
	local addon = load(function() env.stock.QuestTracker = tracker end)
	connect(addon, false)
	local q = quest(3480, "Reporting for Duty", true, {
		{ nIndex = 0, strDescription = "Kill the Frost Yetis", nCompleted = 0, nNeeded = 3 },
		{ nIndex = 1, strDescription = "Talk to Durek", nCompleted = 0, nNeeded = 1 },
	})
	tracker:ShowQuestRightClick(q)
	local menu = tracker.wndQuestRightClick
	local nHeight = menu.offsets[4] - menu.offsets[2]

	-- A window's top and bottom in the menu, from its anchor points (the form's, until set) and offsets.
	local function span(wnd, attrs)
		local p = wnd.points or { 0, tonumber(attrs.TAnchorPoint), 1, tonumber(attrs.BAnchorPoint) }
		return p[2] * nHeight + wnd.offsets[2], p[4] * nHeight + wnd.offsets[4]
	end
	local nExtraTop, nExtraBottom = span(rows(menu, "TrackerMenuExtra")[1], formAttrs("TrackerMenuExtra"))
	local nListTop, nListBottom = span(menu:FindChild("RightClickList"), {})
	local nConfirmTop, nConfirmBottom = nListTop + 137 + 25, nListTop + 137 + 115

	check(nExtraBottom <= nConfirmTop or nExtraTop >= nConfirmBottom, string.format(
		"our rows (%d-%d) are not under the Abandon confirmation (%d-%d)", nExtraTop, nExtraBottom, nConfirmTop, nConfirmBottom))
	check(nExtraBottom <= nListTop or nExtraTop >= nListBottom, string.format(
		"nor over the stock rows (%d-%d, ours %d-%d)", nListTop, nListBottom, nExtraTop, nExtraBottom))
	check(nListBottom - nListTop == 222 - 60, "the stock rows keep their room")
	check(nExtraBottom - nExtraTop == 4 * ktStockRow.height and nHeight == 222 + 4 * ktStockRow.height,
		"the menu grows by exactly our rows")
end

-- #4980: low on the screen the Yes of Abandon lay below the edge, since our rows move it down. The stock menu as
-- QuestTracker.lua places it: its right end 10 px right of the pointer, its top 25 px above it (ShowQuestRightClick);
-- Yes and No are 53 px high and end 9 px above the popout's lower end (RightClickAbandonConfirmBtn).
tests["tracker: Abandon and its Yes are on the screen wherever the quest's menu opens (#4980)"] = function()
	local pointer
	local tracker = { xmlDoc = {} }
	function tracker:ShowQuestRightClick(queQuest)
		self.wndQuestRightClick = Apollo.LoadForm(self.xmlDoc, "QuestTrackerRightClick", nil, self)
		self.wndQuestRightClick.offsets = { pointer.x - 190, pointer.y - 25, pointer.x + 10, pointer.y - 25 + 222 }
		local list = self.wndQuestRightClick:FindChild("RightClickList")
		list.offsets = { 30, 30, -30, -30 }
		local abandon = list:FindChild("RightClickAbandonBtn")
		abandon.offsets = { 0, 137, 0, 162 }
		abandon:FindChild("AbandonConfirmWindow").offsets = { -96, 25, 95, 115 }
	end
	local addon = load(function() env.stock.QuestTracker = tracker end)
	connect(addon, false)

	-- The menu opened at a place, for a quest with so many unfinished steps: where it is and where Yes is.
	local function open(x, y, nSteps, display)
		pointer, env.display = { x = x, y = y }, display
		local steps = {}
		for i = 1, nSteps do
			steps[i] = { nIndex = i - 1, strDescription = "Use the transport ship", nCompleted = 0, nNeeded = 1 }
		end
		tracker:ShowQuestRightClick(quest(9874, "Expedition: Lost in the Ring", true, steps))
		local menu = tracker.wndQuestRightClick
		local list = menu:FindChild("RightClickList")
		local abandon = list:FindChild("RightClickAbandonBtn")
		local confirm = abandon:FindChild("AbandonConfirmWindow")
		local nRow = menu.offsets[2] + list.offsets[2] + abandon.offsets[2]
		local nYes = nRow + confirm.offsets[4] - 62
		return { left = menu.offsets[1], top = menu.offsets[2], right = menu.offsets[3], bottom = menu.offsets[4],
			row = nRow, yes = nYes, yesEnd = nYes + 53, nRows = nSteps + 2,
			inList = list.offsets[2] == 30 + (nSteps + 2) * 25 and abandon.offsets[2] == 137 and confirm.offsets[2] == 25 }
	end

	-- The screen's sizes at some interface scales; the tracker is at the right, 208 px from the top to 155 px
	-- from the bottom (ObjectiveTracker.xml), and a player can move it anywhere.
	for _, display in ipairs({ { nWidth = 1920, nHeight = 1080 }, { nWidth = 1536, nHeight = 864 }, { nWidth = 1280, nHeight = 720 } }) do
		for _, nSteps in ipairs({ 0, 1, 6 }) do
			for _, y in ipairs({ 0, 230, display.nHeight - 400, display.nHeight - 300, display.nHeight - 155, display.nHeight }) do
				for _, x in ipairs({ 0, 100, display.nWidth - 160, display.nWidth }) do
					local m = open(x, y, nSteps, display)
					local strWhere = string.format("pointer %d, %d of %d x %d, %d rows: menu %d to %d, Yes %d to %d", x, y,
						display.nWidth, display.nHeight, m.nRows, m.top, m.bottom, m.yes, m.yesEnd)
					check(m.yesEnd <= display.nHeight and m.row >= 0, "Abandon and Yes are on the screen: " .. strWhere)
					check(m.top >= 0 and m.bottom <= display.nHeight and m.left >= 0 and m.right <= display.nWidth, "and the whole menu: " .. strWhere)
					check(m.right - m.left == 200 and m.bottom - m.top == 222 + m.nRows * 25 and m.inList,
						"which keeps its size, and the stock rows their places in it: " .. strWhere)
				end
			end
		end
	end

	-- Where it fits, the menu opens where the game puts it.
	local m = open(1760, 400, 1, { nWidth = 1920, nHeight = 1080 })
	check(m.left == 1570 and m.top == 375, "not moved without need: " .. m.left .. ", " .. m.top)
	-- A screen too low for all of it: our rows give way, not Yes.
	m = open(500, 200, 6, { nWidth = 800, nHeight = 400 })
	check(m.yesEnd <= 400 and m.top < 0, "Yes first on a very low screen")
	-- A client that does not say its size leaves the menu where it was.
	m = open(1760, 1000, 1, {})
	check(m.top == 975, "no size, no move")
end

tests["tracker: our rows are the stock menu rows, the menu grows by their height, the text fits"] = function()
	local row = formAttrs("TrackerMenuItem")
	check(tonumber(row.BAnchorOffset) - tonumber(row.TAnchorOffset) == ktStockRow.height and row.TAnchorPoint == row.BAnchorPoint,
		"a row is 25 px high, as the stock rows")
	check(row.Base == ktStockRow.base and row.Font == ktStockRow.font and row.ButtonTextXMargin == ktStockRow.margin,
		"the stock row's art, font and text margin")
	check(row.DT_VCENTER == "1" and row.TooltipType == "OnCursor", "text centred vertically; tooltip at the cursor")

	local tracker = { xmlDoc = {} }
	function tracker:ShowQuestRightClick(queQuest)
		self.wndQuestRightClick = Apollo.LoadForm(self.xmlDoc, "QuestTrackerRightClick", nil, self)
		self.wndQuestRightClick.offsets = { 500, 300, 700, 522 }
	end
	local addon = load(function() env.stock.QuestTracker = tracker end)
	connect(addon, false)
	local q = quest(3480, "Reporting for Duty", true, {
		{ nIndex = 0, strDescription = "Kill the Frost Yetis and the Snow Stalkers near the outpost", nCompleted = 0, nNeeded = 3 },
		{ nIndex = 1, strDescription = "Talk to Durek", nCompleted = 0, nNeeded = 1 },
	})
	tracker:ShowQuestRightClick(q)
	local menu = tracker.wndQuestRightClick
	local extra = rows(menu, "TrackerMenuExtra")[1]
	local items = extra.kids.ExtraList.children
	check(#items == 4, "four rows")
	check(menu.offsets[1] == 500 and menu.offsets[3] == 700 and menu.offsets[2] == 300, "the menu keeps its place and width")
	check(menu.offsets[4] - 522 == #items * ktStockRow.height, "it grows by exactly the rows' height: " .. (menu.offsets[4] - 522))
	local l, t, r, b = unpack(extra.offsets)
	-- Above the stock rows (bez-5c1r): anchored to the menu's top where the stock list began.
	check(l == 30 and r == -30 and extra.points and extra.points[2] == 0 and extra.points[4] == 0
		and b - t == #items * ktStockRow.height,
		"our part is in the stock list's column (inset 30 px), above its rows, and as tall as its rows")
	local nTextWidth = 200 - 2 * 30 - 2 * 8
	for _, w in ipairs(items) do
		check(Apollo.GetTextWidth("CRB_InterfaceSmall", w.text) <= nTextWidth, "the label fits the row: " .. w.text)
		check(#(w.tooltip or "") >= #w.text, "and the whole text is its tooltip: " .. tostring(w.tooltip))
	end
	check(items[3].text:find("%.%.%.$"), "a long step is cut: " .. items[3].text)
end

tests["quests page: a right-click on a quest opens the tracker's entries; a click asks why"] = function()
	local addon = load()
	env.log = { quest(3480, "Reporting for Duty", true, {
		{ nIndex = 0, strDescription = "Talk to Durek", nCompleted = 1, nNeeded = 1 },
		{ nIndex = 1, strDescription = "Kill 3 Yetis", nCompleted = 0, nNeeded = 3 },
	}) }
	addon:Open("quests")
	local forms = assert(io.open(root .. "/FieldKit.xml")):read("*a")
	check(forms:find("Click a quest to ask the server why it isn't working; right%-click it for more"), "the hint says what a click and a right-click do")
	local item = rows(addon.wndQuests:FindChild("QuestList"), "QuestListItem")[1]
	check(item ~= nil, "the quests are QuestListItem rows")
	check(formAttrs("QuestListItem").ProcessRightClick == "1", "which take right-clicks")

	-- Not connected yet: a right-click still opens the menu (the entries ask once connected).
	local nSent = #env.sent
	item:SetCheck(true)
	addon:OnListItem(item, item, GameLib.CodeEnumInputMouse.Right)
	local menu = addon.wndQuestMenu
	check(menu ~= nil and menu.name == "QuestMenu", "a right-click opens the quest's menu")
	check(not item.checked, "and does not leave the row picked")
	check(#env.sent == nSent, "nothing is asked")
	local entries = rows(menu, "TrackerMenuExtra")[1].kids.ExtraList.children
	check(#entries == 3 and entries[1].text == "Why? (this quest)" and entries[2].text == "Report a problem"
		and entries[3].text == "Why? Kill 3 Yetis", "the tracker menu's entries: why, report, why per unfinished step")
	check(menu.offsets[4] - menu.offsets[2] == 60 + 3 * ktStockRow.height and menu.offsets[1] == 380,
		"framed like the tracker's menu, at the pointer, as tall as its rows")

	connect(addon, false)
	addon:OnTrackerMenuItem(entries[3], entries[3])
	check(addon.wndQuestMenu == nil, "an entry closes the menu")
	local req = lastOf("why.quest")
	check(req and req.args.quest_id == 3480 and req.args.objective == 1, "and asks about that step")

	addon:OnListItem(item, item, GameLib.CodeEnumInputMouse.Left)
	req = lastRequest()
	check(req.op == "why.quest" and req.args.objective == nil, "a click asks about the whole quest")

	addon:QuestsMenu(3480, "Reporting for Duty")
	entries = rows(addon.wndQuestMenu, "TrackerMenuExtra")[1].kids.ExtraList.children
	addon:OnTrackerMenuItem(entries[2], entries[2])
	check(addon.strPage == "bug" and addon.tBug.quest.id == 3480, "Report a problem opens the wizard on the quest")
end

tests["tracker: without the stock tracker or menu nothing is hooked and nothing breaks"] = function()
	local addon = load()
	connect(addon, false)
	check(not addon.bQuestMenuHooked and not addon.bTargetMenuHooked, "nothing hooked")
	env.stock.QuestTracker = { ShowQuestRightClick = "not a function" }
	addon:TrackerHook()
	check(not addon.bQuestMenuHooked, "an unexpected tracker is left alone")
	addon:OnSlashCommand("fk", "why")
	check(addon.strPage == "quests", "/fk why still asks about the target, from the Quests page")
end

tests["tracker: the target's right-click menu gets Why for a creature, not for a player"] = function()
	local addon = load()
	local built = {}
	local menu = { wndMain = Apollo.LoadForm(nil, "ContextMenuPlayerForm", nil, nil) }
	-- As the stock menu: RedrawAll builds its rows and sizes the menu, which ResizeAndRedraw does
	-- only while bSortedAndSized is false (ContextMenuPlayer.lua 589-602).
	function menu:RedrawAll()
		self.redrawn = true
		self.bSortedAndSized = false
		self.rows = 3
		self:ResizeAndRedraw()
	end
	function menu:HelperBuildRegularButton(list, key, text)
		local w = Apollo.LoadForm(nil, "BtnRegularContainer", list, self)
		built[#built + 1] = { list = list, key = key, text = text, wnd = w }
		self.rows = self.rows + 1
		return w
	end
	function menu:ResizeAndRedraw()
		self.resized = true
		if not self.bSortedAndSized then
			self.bSortedAndSized = true
			self.sizedFor = self.rows
		end
	end
	function menu:ProcessContextClick(key) self.clicked = key end
	env.stock.ContextMenuPlayer = menu
	addon:TrackerHook()
	connect(addon, false)
	check(addon.bTargetMenuHooked, "hooked")

	menu.unitTarget = unit(5, "Moodie", false)
	menu:RedrawAll()
	check(menu.redrawn and #built == 1 and built[1].key == "BezgelorFieldKitWhy" and menu.resized, "one entry for a creature")
	check(menu.sizedFor == 4, "the menu is sized again with our row in it (the stock one sizes once)")
	check(Apollo.GetTextWidth("CRB_InterfaceSmall", built[1].text) <= 200 - 60 - 16, "the label fits: " .. built[1].text)
	check((built[1].wnd.tooltip or ""):find("^Why isn't this working%?"), "the whole text in its tooltip")
	menu.unitTarget = unit(6, "Another Player", true)
	menu:RedrawAll()
	check(#built == 1, "none for another player")

	env.target = unit(5, "Moodie", false)
	menu:ProcessContextClick("BezgelorFieldKitWhy")
	check(lastRequest().op == "why.target" and menu.clicked == nil, "ours asks why.target")
	menu:ProcessContextClick("Whisper")
	check(menu.clicked == "Whisper", "the menu's own entries still work")
end

tests["known issues: asked for the log on connect; shown in the list, the menu and the tracker section"] = function()
	local addon = load()
	env.log = { quest(3480, "Reporting for Duty", true), quest(12, "Other Quest", false) }
	connect(addon, false)
	local req = lastOf("known.quests")
	check(req and #req.args.quest_ids == 2, "the quests of the log")

	addon:OnObjectiveTrackerLoaded(Apollo.LoadForm(nil, "ObjectiveTrackerForm", nil, nil))
	local registered
	for _, e in ipairs(env.events) do if e.name == "ObjectiveTracker_NewAddOn" then registered = e.args[1] end end
	check(registered and registered.strAddon == "Bezgelor Field Kit" and registered.strDefaultSort and registered.bNoBtn, "a section of the objective tracker")
	check(not addon.wndSection.shown, "hidden while nothing is known")

	answer(req, { issues = { { quest_id = 3480, objectives = {}, summary = "The commander may not offer it.", workaround = "Relog." } } })
	check(addon:TrackerKnownCount(3480) == 1 and addon:TrackerKnownCount(12) == 0, "remembered per quest")
	check(addon.wndSection.shown and texts(addon.wndSection:FindChild("SectionLines")):find("Reporting for Duty: The commander may not offer it. Relog."), "the section shows it")

	addon:Open("quests")
	check(addon.wndQuests:FindChild("QuestList").children[1].kids.Label.text:find("known issue"), "the Quests list marks the quest")
	local entries = addon:TrackerMenuEntries(quest(3480, "Reporting for Duty", true))
	check(entries[#entries].text:find("^Known issue: The commander"), "and the tracker's menu says it")
end

tests["retest: a fixed report to check, Take me there, Works now, Still broken with your words"] = function()
	local addon = load()
	connect(addon, false, { retest_waiting = 1 })
	check(addon.wndBug:FindChild("RetestBanner").shown and addon.wndBug:FindChild("RetestBanner").text:find("is fixed"), "a banner says a fix waits")
	local alerted
	for _, e in ipairs(env.events) do if e.name == "InterfaceMenuList_AlertAddOn" then alerted = true end end
	check(alerted, "and the Interface Menu entry lights up")

	addon:OnMyReports()
	answer(lastOf("bug.status"), { reports = { { id = 41, summary = "Quest Reporting for Duty", status = "fixed", status_text = "fixed, please check it", retest = "check" } } })
	local retest = lastOf("bug.retest")
	check(retest ~= nil, "My reports asks for the queue")
	answer(retest, { tester = false, teleport = false, entries = {
		{ kind = "report", report_id = 41, quest_id = 3480, about = "'Reporting for Duty'", state = "check", status_text = "fixed, please check it" } } })
	local list = addon.wndBug:FindChild("ReportList")
	local row = rows(list, "RetestActions")[1]
	check(rowLines(row) == "Quest Reporting for Duty\nYou wrote: (no description)\nFixed, please check it", "the words: the name, what was written, then the status: " .. rowLines(row))
	check(row.tooltip == "Report 41", "the number is in the row's tooltip: " .. tostring(row.tooltip))
	check(row.kids.TakeBtn.shown and row.kids.WorksBtn.shown and row.kids.BrokenBtn.shown, "the three buttons")
	check(not row.kids.SetupBtn.shown and not row.kids.TeleportBtn.shown, "no setup or teleport for a player")

	addon:OnRetestTake(row.kids.TakeBtn, row.kids.TakeBtn)
	check(lastRequest().op == "quest.where" and lastRequest().args.quest_id == 3480, "Take me there asks where")
	answer(lastRequest(), { kind = "giver", label = "Durek", position = { x = 1, y = 2, z = 3 }, map_zone_id = 7, here = true })
	check(env.navpoint and env.arrow, "the pin and the arrow")

	addon:OnRetestWorks(row.kids.WorksBtn, row.kids.WorksBtn)
	check(lastRequest().op == "bug.confirm" and lastRequest().args.report_id == 41, "Works now: bug.confirm")
	reply({ report_id = 41, retest = "works" }, { "Thank you for checking!" })
	check(texts(list):find("Thank you for checking!") and not addon.wndBug:FindChild("RetestBanner").shown, "thanks, and nothing waits any more")

	local before = #env.sent
	addon:OnRetestBroken(row.kids.BrokenBtn, row.kids.BrokenBtn)
	check(row.kids.NoteBox.shown and #env.sent == before, "Still broken first asks for your words")
	addon:OnRetestBroken(row.kids.BrokenBtn, row.kids.BrokenBtn)
	check(#env.sent == before, "nothing sent without words")
	row.kids.NoteBox:SetText("Still 0 of 3.")
	addon:OnRetestBroken(row.kids.BrokenBtn, row.kids.BrokenBtn)
	check(lastRequest().op == "bug.reopen" and lastRequest().args.note == "Still 0 of 3.", "then bug.reopen with them")
end

-- My reports with an open report (41) and a fixed one (42), for an add-on whose server may know bug.withdraw.
local function openAndFixed(bKnown)
	local addon = load()
	connect(addon, false)
	addon.link.hello.ops["bug.withdraw"] = bKnown
	addon:OnMyReports()
	answer(lastOf("bug.status"), { reports = {
		{ id = 41, summary = "Quest Reporting for Duty", quest_id = 3480, status = "filed", status_text = "with the developers", withdrawable = true },
		{ id = 42, summary = "Housing", status = "fixed", status_text = "fixed, you confirmed it works", retest = "works", withdrawable = false } } })
	answer(lastOf("bug.retest"), { tester = false, teleport = false, entries = {} })
	local list = addon.wndBug:FindChild("ReportList")
	return addon, list, rows(list, "RetestActions")
end

tests["delete: an open report's first press asks, Keep it closes the question, the second press withdraws it"] = function()
	local addon, list, reports = openAndFixed(true)
	local open, fixed = reports[1].kids, reports[2].kids
	check(open.DeleteBtn.shown and not open.DeleteAsk.shown and not open.KeepBtn.shown, "Delete on the open report, no question yet")
	check(not fixed.DeleteBtn.shown, "none on the fixed one")

	local nSent, nHeight = #env.sent, reports[1].offsets[4]
	addon:OnRetestDelete(open.DeleteBtn, open.DeleteBtn)
	check(#env.sent == nSent, "the first press sends nothing")
	check(open.DeleteAsk.shown and open.KeepBtn.shown and open.DeleteBtn.text == "Yes, delete", "it asks")
	check(reports[1].offsets[4] > nHeight and open.DeleteAsk.offsets[4] < open.DeleteBtn.offsets[2], "the row grows for the question, above the buttons")
	addon:OnRetestKeep(open.KeepBtn, open.KeepBtn)
	check(not open.DeleteAsk.shown and open.DeleteBtn.text == "Delete" and reports[1].offsets[4] == nHeight, "Keep it closes the question")

	addon:OnRetestDelete(open.DeleteBtn, open.DeleteBtn)
	addon:OnRetestDelete(open.DeleteBtn, open.DeleteBtn)
	check(lastRequest().op == "bug.withdraw" and lastRequest().args.report_id == 41, "the second press sends bug.withdraw")
	check(open.DeleteBtn.enabled == false, "and the button waits for the answer")
	reply({ report_id = 41, status = "withdrawn" }, { "Report 41 is removed from your list.", "To bring it back: /c bug restore 41" })
	check(#rows(list, "RetestActions") == 1 and rows(list, "RetestActions")[1] == reports[2], "its row goes, the other stays")
	check(texts(list):find("Report 41 is removed from your list.", 1, true), "and the server's words are shown")
	check(rows(list, "ResultLine")[2].text:find("To bring it back: /c bug restore 41", 1, true), "the command on a line of its own")
end

tests["delete: a refusal is shown and the report stays; an older server gets no button"] = function()
	local addon, list, reports = openAndFixed(true)
	local open = reports[1].kids
	addon:OnRetestDelete(open.DeleteBtn, open.DeleteBtn)
	addon:OnRetestDelete(open.DeleteBtn, open.DeleteBtn)
	serverSays({ v = 1, re = lastRequest().id, ok = false, error = { code = "failed", message = "That report is already fixed or closed, so it stays as it is." } })
	check(#rows(list, "RetestActions") == 2 and open.DeleteBtn.enabled and not open.DeleteAsk.shown, "the report stays, the button works again")
	check(texts(list):find("already fixed or closed", 1, true), "with the reason")

	-- My reports read again while the answer is on its way: the new list keeps its row.
	addon:OnRetestDelete(open.DeleteBtn, open.DeleteBtn)
	addon:OnRetestDelete(open.DeleteBtn, open.DeleteBtn)
	local pending = lastOf("bug.withdraw")
	addon:OnMyReports()
	answer(lastOf("bug.status"), { reports = { { id = 41, summary = "Housing", status = "filed", withdrawable = true } } })
	answer(pending, { report_id = 41, status = "withdrawn" })
	check(#rows(list, "RetestActions") == 1, "a late answer touches only the row it was for")

	local _, _, older = openAndFixed(nil)
	check(not older[1].kids.DeleteBtn.shown, "no Delete when the server does not offer bug.withdraw")
end

tests["retest: a tester gets Set it up (the server's plan) and Teleport there when the server allows it"] = function()
	local addon = load()
	connect(addon, true)
	addon:OnMyReports()
	answer(lastOf("bug.status"), { reports = {} })
	local plan = { quest_id = 5960, reset = true, level = "min", add = true, prep = false, travel = "giver" }
	answer(lastOf("bug.retest"), { tester = true, teleport = true, entries = {
		{ kind = "bead", bead_id = "bz-1", quest_id = 5960, about = "Bead bz-1: 'Skeech'", state = "check", status_text = "fixed, please retest", note = "Kill three.", setup_plan = plan } } })
	local list = addon.wndBug:FindChild("ReportList")
	local row = rows(list, "RetestActions")[1]
	check(rowLines(row):find("Note: Kill three.", 1, true), "the retest note, labelled: " .. rowLines(row))
	check(row.kids.SetupBtn.shown and row.kids.TeleportBtn.shown, "Set it up and Teleport there")
	check(not row.kids.WorksBtn.shown, "a bead has no Works now: that is the player's")
	addon:OnRetestSetup(row.kids.SetupBtn, row.kids.SetupBtn)
	local setup = lastRequest()
	check(setup.op == "quest.setup" and setup.args.quest_id == 5960 and setup.args.reset == true and setup.args.travel == "giver", "the server's plan, as quest.setup")
	addon:OnRetestTeleport(row.kids.TeleportBtn, row.kids.TeleportBtn)
	check(lastRequest().op == "tp.quest" and lastRequest().args.quest_id == 5960, "tp.quest")
end

tests["title: the logo in place of the words once the sprite file is read, though its texture is still loading"] = function()
	local addon = load()
	check(env.sprites[1] == "FieldKitSprites.xml" and #env.sprites == 1, "the sprite file is loaded, by its name, before the form")
	check(addon.wndMain:FindChild("Logo").shown, "the logo shows (IsSpriteLoaded is still false)")
	check(not addon.wndMain:FindChild("Title").shown, "in place of the words")
	addon:Open()
	check(addon.wndMain.shown and addon.wndMain:FindChild("Logo").shown, "and on opening")

	local fromAddons = load(function() env.spritesAt = "BezgelorFieldKit\\FieldKitSprites.xml" end)
	check(#env.sprites == 2 and env.sprites[2] == "BezgelorFieldKit\\FieldKitSprites.xml", "not found by its name: from the Addons folder")
	check(fromAddons.wndMain:FindChild("Logo").shown, "and the logo shows")

	local without = load(function() env.noSprites = true end)
	check(not without.wndMain:FindChild("Logo").shown, "without our sprite there is no logo")
	local title = without.wndMain:FindChild("Title")
	check(title.shown and title.text == "Bezgelor Field Kit", "the title is the words")
	without:Open()
	check(without.wndMain.shown, "and the window opens all the same")
end

tests["tabs: a player has Quests and Report a bug; a tester also Tester"] = function()
	local addon = load()
	connect(addon, false)
	local news, quests, bug = addon.wndMain:FindChild("TabNews"), addon.wndMain:FindChild("TabQuests"), addon.wndMain:FindChild("TabBug")
	check(news.points[1] == 0 and news.points[3] == 0.25, "four tabs side by side: News first")
	check(quests.points[1] == 0.25 and quests.points[3] == 0.5 and bug.points[1] == 0.5, "then Quests and Report a bug")
	local gm = load()
	connect(gm, true)
	local tester = gm.wndMain:FindChild("TabTester")
	check(tester.shown and tester.points[1] == 0.2 and tester.points[3] == 0.4, "five tabs for a tester: News, then Tester")
end

-- A quest object the client could hand us that lacks a method: our code fails on it, in a file of
-- the addon, as a real fault would.
local function brokenQuest()
	return { GetId = function() return 5 end }
end

local function statusLine(addon)
	return addon.wndMain:FindChild("Footer"):FindChild("StatusText")
end

tests["errors: an error in a client callback is caught, shown on the status line and sent as client.error"] = function()
	expectErrors = true
	local addon = load()
	connect(addon, false)
	env.log = { brokenQuest() }
	fire(addon, "QuestStateChanged")
	check(#clientErrors == 0, "nothing reaches the client's error dialog")
	local wnd = statusLine(addon)
	check(wnd.text:find("^Field Kit error: attempt to call method 'GetState' %(a nil value%) at Tester%.lua:%d+$"),
		"the status line says what and where: " .. wnd.text)
	check(wnd.color == "ffff6a6a", "in red")
	check(wnd.tooltip:find("While: OnQuestLogChanged") and wnd.tooltip:find("stack traceback"), "the tooltip has the step and the stack")
	check(wnd.tooltip:find("Connection: Connected as Tester") and wnd.tooltip:find("What the link did:"), "and the connection and the link's steps")
	check(#caughtErrors == 1 and caughtErrors[1]:find("Tester%.lua:%d+"), "it is printed to the Debug channel")
	local req = lastOf("client.error")
	check(req ~= nil, "it is sent to the server")
	check(req.args.version == FieldKitCore.Config.Version and req.args.message == "attempt to call method 'GetState' (a nil value)", "with the version and message")
	check(req.args.where:find("^Tester%.lua:%d+$") and req.args.step == "OnQuestLogChanged", "where, and the step")
	check(req.args.stack == nil and req.args.debug == true and req.args.trimmed == true,
		"a trimmed record: no stack (it stays in the tooltip), marked trimmed")
	check(#env.sent[#env.sent] <= 240, "the whole message is at most 240 bytes: " .. #env.sent[#env.sent])
	answer(req, { report_id = 77 })
	check(wnd.tooltip:find("Sent to the server as report 77"), "the tooltip says it was filed")
	local saved = addon:OnSave(GameLib.CodeEnumAddonSaveLevel.Account)
	check(#saved.tErrors == 0, "a filed error is not kept")
	addon:OnRetry()
	check(not statusLine(addon).text:find("error"), "Retry clears the line")
end

tests["errors: the same error every second counts up and is sent once"] = function()
	expectErrors = true
	local addon = load()
	connect(addon, false)
	env.log = { brokenQuest() }
	for _ = 1, 5 do
		fire(addon, "QuestStateChanged")
		env.now = env.now + 3001 -- past its own throttle
	end
	local n = 0
	for _, r in ipairs(requests()) do
		if r.op == "client.error" then n = n + 1 end
	end
	check(n == 1, "one report: " .. n)
	check(statusLine(addon).tooltip:find("%(5 times%)"), "the tooltip counts them")
	check(#caughtErrors == 1, "printed once")
end

tests["errors: offline they are kept (the last five) in the saved settings and sent after the next hello"] = function()
	expectErrors = true
	local addon = load()
	for i = 1, 7 do
		FieldKitCore.Errors.Call("test step " .. i, function() error("broken " .. i) end)
	end
	local saved = addon:OnSave(GameLib.CodeEnumAddonSaveLevel.Account)
	check(#saved.tErrors == 5 and saved.tErrors[1].message == "broken 3" and saved.tErrors[5].message == "broken 7",
		"the last five are kept")
	check(saved.tErrors[5].where:find("field_kit_test%.lua:%d+") and saved.tErrors[5].step == "test step 7", "with where and the step")
	check(statusLine(addon).tooltip:find("Kept; it goes to the server once connected"), "the tooltip says it is kept")

	-- The UI reloads (or the game restarts): the saved errors come back and go after the hello,
	-- also one that was saved while its request was out.
	saved.tErrors[1].sending = true
	local addon2 = load()
	addon2:OnRestore(GameLib.CodeEnumAddonSaveLevel.Account, saved)
	connect(addon2, false)
	-- Each error is a background message: it goes when the game's bucket is nearly full, so they leave
	-- a few seconds apart, and the server answers each as it comes.
	local sent, answered = {}, {}
	env.noSettle = true
	for _ = 1, 40 do
		tick(1000)
		for i, r in ipairs(requests()) do
			if r.op == "client.error" and not answered[r.id] then
				answered[r.id] = true
				sent[#sent + 1] = r
				answer(r, { report_id = 100 + #sent })
			end
		end
	end
	env.noSettle = nil
	check(#sent == 5 and sent[1].args.message == "broken 3" and sent[1].args.restored == true, "all five are sent after the hello")
	check(#addon2:OnSave(GameLib.CodeEnumAddonSaveLevel.Account).tErrors == 0, "and kept no longer once filed")
end

tests["errors: a server without client.error keeps them"] = function()
	expectErrors = true
	local addon = load()
	serverJoins(5)
	reply({ gm = false, character = "Tester", ops = { why = true } })
	check(addon.link:IsOnline(), "online")
	FieldKitCore.Errors.Call("a step", function() error("boom") end)
	check(lastOf("client.error") == nil, "not sent to a server that does not take it")
	check(#addon:OnSave(GameLib.CodeEnumAddonSaveLevel.Account).tErrors == 1, "kept")
end

tests["errors: without the debug library the report says so, and nothing breaks"] = function()
	expectErrors = true
	local savedDebug = debug
	local addon = load()
	connect(addon, false)
	_G.debug = nil
	local ok = pcall(FieldKitCore.Errors.Call, "no debug", function() error("no stack here") end)
	_G.debug = savedDebug
	check(ok, "the guard works without it")
	local req = lastOf("client.error")
	check(req and req.args.stack == nil and req.args.debug == false and req.args.message == "no stack here", "sent without a stack")
	check(statusLine(addon).tooltip:find("no debug.traceback"), "the tooltip says why")
end

tests["errors: a value that is not a string is reported too"] = function()
	expectErrors = true
	local addon = load()
	FieldKitCore.Errors.Call("table error", function() error({ code = 1 }) end)
	check(statusLine(addon).text:find("^Field Kit error: a table was raised"), "said plainly: " .. statusLine(addon).text)
end

tests["errors: a part of loading that fails is reported, and the link still starts"] = function()
	expectErrors = true
	local addon = load(function()
		env.log = { brokenQuest() }
	end)
	check(env.joinPackets == 1, "the channel is joined all the same")
	check(statusLine(addon).text:find("^Field Kit error: .* at Tester%.lua:%d+"), "the error is on the status line")
	check(statusLine(addon).tooltip:find("While: OnDocLoaded: QuestsInit"), "with the part that failed")
	env.log = {}
	connect(addon, false)
	check(addon.link:IsOnline(), "and goes online")
	check(lastOf("client.error") ~= nil, "where the kept error is sent")
end

tests["errors: our part of the stock tracker's menu is guarded: reported, not swallowed, the menu still opens"] = function()
	expectErrors = true
	local tracker = { xmlDoc = {} }
	function tracker:ShowQuestRightClick(queQuest)
		self.wndQuestRightClick = Apollo.LoadForm(self.xmlDoc, "QuestTrackerRightClick", nil, self)
		self.shownFor = queQuest
		return "shown"
	end
	local addon = load(function() env.stock.QuestTracker = tracker end)
	connect(addon, false)
	local q = brokenQuest()
	check(tracker:ShowQuestRightClick(q) == "shown" and tracker.shownFor == q, "the tracker's own menu opens")
	check(statusLine(addon).text:find("^Field Kit error: attempt to call method 'GetTitle'"), "our error is shown: " .. statusLine(addon).text)
	check(lastOf("client.error").args.step == "the quest tracker's menu", "and reported with where it happened")
end

tests["link: requests that time out together, one of them sending another, all get their answer"] = function()
	local addon = load()
	connect(addon, false)
	local got = {}
	env.now = env.now + 3000
	addon.link:Request("why", {}, function(r)
		got[#got + 1] = "first " .. r.error.code
		addon.link:Request("why", {}, function(r2) got[#got + 1] = "third " .. r2.error.code end)
	end)
	addon.link:Request("why", {}, function(r) got[#got + 1] = "second " .. r.error.code end)
	tick(13000)
	check(got[1] == "first timeout" and got[2] == "second timeout", "both time out: " .. table.concat(got, ", "))
	tick(13000)
	check(got[3] == "third timeout", "the one sent from a callback too")
end

tests["link: a channel not ready yet sends nothing (SendMessage gives 0): the request says not sent"] = function()
	local addon = load()
	check(not env.channel.ready, "the join is not answered yet")
	local got
	local id = addon.link:Request("hello", {}, function(r) got = r end, nil, true)
	check(id == nil and got and got.error.code == "not_sent", "not sent")
	check(#env.sent == 0 and env.channel.refused == 1, "the client refused it")
end

tests["stand-ins: FindChild finds what our form has, and nothing else"] = function()
	local addon = load()
	check(addon.wndMain:FindChild("StatusText") ~= nil, "a window deep in the form")
	check(addon.wndMain:FindChild("NoSuchWindow") == nil, "a name the form does not have is nil")
	check(addon.wndQuests:FindChild("StatusText") == nil, "nor one outside the window searched")
end

-----------------------------------------------------------------------------------------------
-- Settings, the Welcome window, the News tab and the five tabs (Settings.lua, News.lua)
-----------------------------------------------------------------------------------------------

tests["settings: the Welcome window is daily by default, saved for the account, and a bad value is ignored"] = function()
	local addon = load()
	check(addon:SettingGet("welcome") == "daily", "the default is only when a daily reward is waiting")
	check(addon:SettingSet("welcome", "never") and addon:SettingGet("welcome") == "never", "a choice is kept")
	check(not addon:SettingSet("welcome", "sometimes") and addon:SettingGet("welcome") == "never", "a value that is not a choice is refused")
	check(not addon:SettingSet("no_such_setting", "x"), "an unknown setting is refused")
	local saved = addon:OnSave(GameLib.CodeEnumAddonSaveLevel.Account)
	check(saved.tSettings and saved.tSettings.welcome == "never", "saved at the account level")
	check(addon:OnSave(GameLib.CodeEnumAddonSaveLevel.Character).tSettings == nil, "not saved per character")

	local addon2 = load()
	addon2:OnRestore(GameLib.CodeEnumAddonSaveLevel.Account, saved)
	check(addon2:SettingGet("welcome") == "never", "restored")
	addon2:OnRestore(GameLib.CodeEnumAddonSaveLevel.Account, { tSettings = { welcome = "bogus" } })
	check(addon2:SettingGet("welcome") == "never", "a bad saved value keeps the one there")
	local addon3 = load()
	addon3:OnRestore(GameLib.CodeEnumAddonSaveLevel.Account, { tSettings = { welcome = "bogus" } })
	check(addon3:SettingGet("welcome") == "daily", "a bad saved value on a fresh load gives the default")
end

-- A stand-in for WelcomeWindow: its CharacterCreated handler opens its window (wndMain).
local function stockWelcome()
	local welcome = { wndMain = newWnd("WelcomeWindow", nil), opened = 0 }
	welcome.wndMain:Show(false)
	function welcome:OnCharacterCreated()
		self.opened = self.opened + 1
		self.wndMain:Show(true)
	end
	return welcome
end

tests["welcome window: no WelcomeWindow add-on, nothing is hooked and nothing fails"] = function()
	local addon = load()
	check(addon:WelcomeHook() == false, "no hook")
	fire(addon, "CharacterCreated")
	check(addon.tWelcomeWrapper == nil, "still nothing hooked")
end

tests["welcome window: the setting decides whether it opens when a character is created"] = function()
	local welcome, rewards = stockWelcome(), 0
	AccountItemLib = { GetDailyLoginRewardsAvailable = function() return rewards end }
	local addon = load(function() env.stock.WelcomeWindow = welcome end)
	fire(addon, "CharacterCreated")
	check(addon.tWelcomeWrapper ~= nil and welcome.OnCharacterCreated == addon.tWelcomeWrapper, "hooked on the instance")

	-- daily (the default): no reward, no window
	welcome.OnCharacterCreated(welcome)
	check(welcome.opened == 0, "daily, no reward: not opened")
	rewards = 2
	welcome.OnCharacterCreated(welcome)
	check(welcome.opened == 1, "daily, a reward waiting: opened")

	addon:SettingSet("welcome", "never")
	welcome.OnCharacterCreated(welcome)
	check(welcome.opened == 1, "never: not opened")

	addon:SettingSet("welcome", "always")
	rewards = 0
	welcome.OnCharacterCreated(welcome)
	check(welcome.opened == 2, "always: opened with no reward too")
end

tests["welcome window: already open when the setting says no, it is closed; a replaced hook is left alone"] = function()
	local welcome = stockWelcome()
	AccountItemLib = { GetDailyLoginRewardsAvailable = function() return 0 end }
	welcome.wndMain:Show(true) -- opened before this add-on loaded (CharacterCreated came first)
	local addon = load(function() env.stock.WelcomeWindow = welcome end)
	addon:SettingSet("welcome", "never")
	check(addon:WelcomeHook() == true, "hooked")
	addon:WelcomeApply()
	check(welcome.wndMain:IsShown() == false, "closed")

	local other = 0
	welcome.OnCharacterCreated = function() other = other + 1 end
	check(addon:WelcomeHook() == false, "another add-on replaced the handler: not ours to hook again")
	welcome.OnCharacterCreated(welcome)
	check(other == 1, "their handler runs")
end

tests["welcome window: daily fails open: anything but a definite 0 leaves Carbine's behaviour alone"] = function()
	local welcome = stockWelcome()
	local answer
	AccountItemLib = { GetDailyLoginRewardsAvailable = function()
		if answer == "error" then error("not loaded") end
		return answer
	end }
	load(function() env.stock.WelcomeWindow = welcome end)
	local cases = { { "nil", nil }, { "error", "error" }, { "not a number", "two" } }
	for _, c in ipairs(cases) do
		welcome.opened = 0
		answer = c[2]
		welcome.OnCharacterCreated(welcome)
		check(welcome.opened == 1, "daily, " .. c[1] .. ": opened (fails open)")
	end
	welcome.opened = 0
	local saved = AccountItemLib.GetDailyLoginRewardsAvailable
	AccountItemLib.GetDailyLoginRewardsAvailable = nil
	welcome.OnCharacterCreated(welcome)
	check(welcome.opened == 1, "daily, call missing: opened (fails open)")
	AccountItemLib.GetDailyLoginRewardsAvailable = saved
	welcome.opened = 0
	answer = 0
	welcome.OnCharacterCreated(welcome)
	check(welcome.opened == 0, "daily, a definite 0: not opened")
	answer = 3
	welcome.OnCharacterCreated(welcome)
	check(welcome.opened == 1, "daily, a reward waiting: opened")
end

tests["welcome window: the reward data arriving closes a window still open only on a definite 0"] = function()
	local welcome = stockWelcome()
	local rewards = nil
	AccountItemLib = { GetDailyLoginRewardsAvailable = function() return rewards end }
	local addon = load(function() env.stock.WelcomeWindow = welcome end)
	addon:WelcomeHook()
	welcome.wndMain:Show(true)
	check(env.handlers.DailyLoginUpdate == "OnDailyLoginUpdate", "listens for DailyLoginUpdate")
	fire(addon, "DailyLoginUpdate", {})
	check(welcome.wndMain:IsShown(), "data not loaded (nil): still open")
	rewards = 1
	fire(addon, "DailyLoginUpdate", {})
	check(welcome.wndMain:IsShown(), "a reward waiting: still open")
	rewards = 0
	fire(addon, "DailyLoginUpdate", {})
	check(not welcome.wndMain:IsShown(), "a definite 0: closed")
	addon:SettingSet("welcome", "always")
	welcome.wndMain:Show(true)
	fire(addon, "DailyLoginUpdate", {})
	check(welcome.wndMain:IsShown(), "always: never closed by the data")
end

tests["news: the tab asks for the news and shows the release notes, with no fixes to check"] = function()
	local addon = load()
	connect(addon, false)
	addon:OnTabNews()
	local req = lastOf("news")
	check(req and req.op == "news", "the news request was sent")
	answer(req, {
		fixes = {
			{ report_id = 7, about = "'Reporting for Duty'", quest_id = 3480, state = "check", status_text = "fixed, please check it" },
		},
		notes = { { id = 1, title = "Patch 1.1", body = "Shiny things.", date = "2026-10-20" } },
	})
	local list = addon.wndNews:FindChild("NewsList")
	local rows = list.children
	for _, row in ipairs(rows) do
		check(row.name ~= "NewsFixRow" and not (row.kids and row.kids.NewsFixHead), "no row for a fix")
		check(row.text ~= "Fixes you helped with", "no heading for the fixes")
	end
	local noteText = table.concat((function()
		local t = {}
		for _, row in ipairs(rows) do
			if row.kids and row.kids.NoteBody then t[#t + 1] = table.concat(paragraphs(row:FindChild("NoteBody")), "\n") end
		end
		return t
	end)(), "|")
	check(noteText == "Shiny things.", "the release note's body: " .. noteText)
	check(not addon.wndNews:FindChild("NewsList"):FindChild("WorksBtn"), "no answer buttons on the page")
end

tests["news: a refused answer is shown on the page"] = function()
	local addon = load()
	connect(addon, false)
	addon:OnTabNews()
	local req = lastOf("news")
	serverSays({ v = 1, re = req.id, ok = false, error = { code = "failed", message = "The news is closed." } })
	check(string.find(addon.wndNews:FindChild("NewsHint").text, "The news is closed.", 1, true), "the message is on the page")
end

tests["tabs: a tester sees five tabs, a player four; the Settings page shows the choice of the setting"] = function()
	local addon = load()
	connect(addon, true)
	check(addon.wndMain:FindChild("TabTester"):IsShown(), "a tester sees the Tester tab")
	check(addon.wndMain:FindChild("TabSettings").points[1] == 0.8 and addon.wndMain:FindChild("TabSettings").points[3] == 1,
		"the fifth tab at the end")
	check(addon.wndMain:FindChild("TabNews").points[1] == 0, "the News tab first, before the Tester tab")

	local player = load()
	connect(player, false)
	check(not player.wndMain:FindChild("TabTester"):IsShown(), "a player has no Tester tab")
	check(player.wndMain:FindChild("TabSettings").points[1] == 0.75, "four tabs: Settings is the fourth")
	player:ShowPage("settings")
	check(player.wndSettings:IsShown() and not player.wndBug:IsShown(), "the Settings page shows")
	local choices = {}
	for _, row in ipairs(player.wndSettings:FindChild("SettingsList").children) do
		for i = 1, 3 do
			local c = row:FindChild("Choice" .. i)
			if c:IsShown() then choices[#choices + 1] = c end
		end
	end
	check(#choices == 3, "three choices")
	local checked
	for _, c in ipairs(choices) do
		if c:IsChecked() then checked = c:GetData().value end
	end
	check(checked == "daily", "the default is checked: " .. tostring(checked))
	player:OnSettingChoice(nil, choices[3])
	check(player:SettingGet("welcome") == "never", "picked")
	-- the page is drawn again: the new buttons show the new choice
	local now = {}
	for _, row in ipairs(player.wndSettings:FindChild("SettingsList").children) do
		for i = 1, 3 do
			local c = row:FindChild("Choice" .. i)
			if c:IsShown() then now[#now + 1] = c end
		end
	end
	check(now[3]:IsChecked() and not now[1]:IsChecked() and not now[2]:IsChecked(), "picking one unchecks the rest")
end

-- The Welcome choices of the Settings page, as drawn now (a redraw makes new buttons).
local function settingChoices(addon)
	local out = {}
	for _, row in ipairs(addon.wndSettings:FindChild("SettingsList").children) do
		for i = 1, 3 do
			local c = row:FindChild("Choice" .. i)
			if c:IsShown() then out[#out + 1] = c end
		end
	end
	return out
end

local function checkedValues(addon)
	local out = {}
	for _, c in ipairs(settingChoices(addon)) do
		if c:IsChecked() then out[#out + 1] = c:GetData().value end
	end
	return table.concat(out, ",")
end

-- The client's native radio group: a click checks the button and unchecks its siblings that
-- share its RadioGroup (FieldKit.xml), then the button's own action runs.
local function nativeClick(addon, wndChoice)
	for _, sibling in pairs(wndChoice.parent.kids) do
		if sibling.radioGroup and sibling.radioGroup == wndChoice.radioGroup then sibling:SetCheck(false) end
	end
	for _, sibling in ipairs(wndChoice.parent.children) do
		if sibling.radioGroup and sibling.radioGroup == wndChoice.radioGroup then sibling:SetCheck(false) end
	end
	wndChoice:SetCheck(true)
	addon:OnSettingChoice(nil, wndChoice)
end

tests["settings: the Welcome choices are one radio group; a click, a refused value or a restore leaves exactly one checked"] = function()
	for _, kid in pairs(forms().SettingRow.kids) do
		if kid.attrs.Name and kid.attrs.Name:match("^Choice%d$") then
			check(kid.attrs.RadioGroup == "FieldKitSetting", kid.attrs.Name .. " is in the radio group")
		end
	end

	local addon = load()
	connect(addon, false)
	addon:ShowPage("settings")
	check(#settingChoices(addon) == 3 and checkedValues(addon) == "daily", "the default, daily, is the one checked")

	nativeClick(addon, settingChoices(addon)[3])
	check(addon:SettingGet("welcome") == "never", "Never is kept")
	check(checkedValues(addon) == "never", "a click leaves only Never checked: " .. checkedValues(addon))

	-- a refused value: the click's own check must not stay, and the kept one is the only one checked
	local refused = settingChoices(addon)[1]
	refused:SetData({ name = "welcome", value = "sometimes" })
	nativeClick(addon, refused)
	check(addon:SettingGet("welcome") == "never", "a value that is not a choice is refused")
	check(checkedValues(addon) == "never", "a refused click leaves only the kept one: " .. checkedValues(addon))

	-- a stale state with two checked (what the owner saw) is drawn again by a restore
	settingChoices(addon)[1]:SetCheck(true)
	addon:OnRestore(GameLib.CodeEnumAddonSaveLevel.Account, { tSettings = { welcome = "always" } })
	check(checkedValues(addon) == "always", "a restore checks exactly the saved one: " .. checkedValues(addon))
	addon:OnRestore(GameLib.CodeEnumAddonSaveLevel.Account, { tSettings = { welcome = "bogus" } })
	check(checkedValues(addon) == "always", "a bad saved value leaves the one that is kept: " .. checkedValues(addon))
end

tests["slash: /fk news and /fk settings open their pages"] = function()
	local addon = load()
	connect(addon, false)
	clientCalls(addon, "OnSlashCommand", "fk", "news")
	check(addon.strPage == "news" and addon.wndNews:IsShown(), "news")
	clientCalls(addon, "OnSlashCommand", "fk", "settings")
	check(addon.strPage == "settings" and addon.wndSettings:IsShown(), "settings")
end

tests["news: ClipText keeps what fits, and a cut is marked with ..."] = function()
	load()
	local width = function(s) return #s * 6 end
	local text, cut = FieldKitCore.ClipText("short words", 1000, 3, width)
	check(text == "short words" and not cut, "a short text is whole")
	local text2, cut2 = FieldKitCore.ClipText("aaaa bbbb cccc dddd eeee", 60, 2, width)
	check(cut2 and text2 == "aaaa bbbb\ncccc dd...", "cut after the last line that fits: " .. text2)
	local text3 = FieldKitCore.ClipText("", 60, 2, width)
	check(text3 == "", "an empty note is empty")
end

tests["news: a long release note is cut to three lines with ..., its whole text is the tooltip"] = function()
	local addon = load()
	connect(addon, false)
	addon:OnTabNews()
	local long = string.rep("the quick brown fox jumps over the lazy dog ", 12)
	answer(lastOf("news"), { fixes = {}, notes = {
		{ id = 1, title = "Patch", body = long },
		{ id = 2, title = "Short", body = "Short body." },
	} })
	local bodies = {}
	for _, row in ipairs(addon.wndNews:FindChild("NewsList").children) do
		if row.kids and row.kids.NoteBody then bodies[#bodies + 1] = row:FindChild("NoteBody") end
	end
	check(#bodies == 2, "a row per note")
	local cutBody = bodies[1]
	local lines = paragraphs(cutBody)
	for _, line in ipairs(lines) do
		check(#line * 6 <= 420 - 24, "each line fits the row: " .. line)
	end
	check(#lines == 3, "three lines at most: " .. #lines)
	check(lines[3]:sub(-3) == "...", "a cut is marked with ...")
	check(cutBody.tooltip == long, "the whole text is the tooltip")
	check(table.concat(paragraphs(bodies[2]), "\n") == "Short body." and bodies[2].tooltip == "", "a short note is whole, no tooltip")
end

-----------------------------------------------------------------------------------------------
-- Release note cards (News.lua, FK.SetNoteBody): a shipped entry's parts as sub-headings with their
-- items, the body text of an older note as before, every card sized to its content, newest first.
local function noteRows(addon)
	local t = {}
	for _, row in ipairs(addon.wndNews:FindChild("NewsList").children) do
		if row.kids and row.kids.NoteBody then t[#t + 1] = row end
	end
	return t
end

tests["news cards: a shipped entry shows its Server and Field Kit parts, each heading over its items"] = function()
	local addon = load()
	connect(addon, false)
	addon:OnTabNews()
	answer(lastOf("news"), { fixes = {}, notes = {
		{ id = "release-2026-10-23", date = "2026-10-23", title = "Field Kit connects", body = "Server:\n- A & B.\nField Kit 1.1.9:\n- One.\n- Two.",
			server = { "A & B." }, field_kit = { "One.", "Two." }, field_kit_version = "1.1.9" },
		{ id = "release-2026-10-22", date = "2026-10-22", title = "Field Kit only", body = "Field Kit:\n- Three.",
			server = {}, field_kit = { "Three." } },
	} })
	local cards = noteRows(addon)
	check(#cards == 2, "a card per entry: " .. #cards)
	check(cards[1]:FindChild("NoteHead").text == "2026-10-23  Field Kit connects", "the heading is date and title: " .. cards[1]:FindChild("NoteHead").text)
	local lines = paragraphs(cards[1]:FindChild("NoteBody"))
	check(table.concat(lines, "|") == "Server|- A & B.|Field Kit 1.1.9|- One.|- Two.", "the parts and their items: " .. table.concat(lines, "|"))
	local only = paragraphs(cards[2]:FindChild("NoteBody"))
	check(table.concat(only, "|") == "Field Kit|- Three.", "a part with no server items has no Server heading: " .. table.concat(only, "|"))
	check(cards[1]:FindChild("NoteBody").tooltip == "" and cards[2]:FindChild("NoteBody").tooltip == "", "a card has no clipping tooltip")
end

tests["news cards: the height grows with the card's content, the gap under the last line is 6 px"] = function()
	local addon = load()
	connect(addon, false)
	addon:OnTabNews()
	local many = {}
	for i = 1, 10 do many[i] = "A change number " .. i .. " that says what the player will notice." end
	answer(lastOf("news"), { fixes = {}, notes = {
		{ id = "release-2026-10-23", date = "2026-10-23", title = "Long", server = many, field_kit = {}, body = "" },
		{ id = "release-2026-10-22", date = "2026-10-22", title = "Short", server = { "One change." }, field_kit = {}, body = "" },
		{ id = 9, date = "2026-10-01", title = "Legacy", body = "Only the body text." },
	} })
	local cards = noteRows(addon)
	check(#cards == 3, "three cards: " .. #cards)
	local function height(row)
		local _, top, _, bottom = row:GetAnchorOffsets()
		return bottom - top
	end
	check(height(cards[1]) > height(cards[2]), "the ten-item card is taller than the one-item card: " .. height(cards[1]) .. " > " .. height(cards[2]))
	check(height(cards[3]) > 0 and height(cards[3]) < height(cards[2]), "a legacy card is sized to its one line too")
	for _, row in ipairs(cards) do
		local _, bodyTop, _, bodyBottom = row:FindChild("NoteBody"):GetAnchorOffsets()
		check(bodyTop == 32 and height(row) == bodyBottom + FieldKitCore.RowGap, "the row ends a gap under its body: " .. height(row) .. " vs " .. bodyBottom)
	end
	-- the order is the server's: newest first, as sent
	check(cards[1]:FindChild("NoteHead").text == "2026-10-23  Long" and cards[2]:FindChild("NoteHead").text == "2026-10-22  Short", "newest first, as the server sent them")
end

-----------------------------------------------------------------------------------------------
-- Sending: the game's upload budget (Link.lua; docs/research/2026-10-22-addon-channel.md, addendum 4)
-----------------------------------------------------------------------------------------------

-- Frames of 50 ms with the client's flush in each, and the one-second timers between. After each
-- second `each` runs (the server answering what arrived). The tests below do not settle: they
-- watch the real pacing.
local function advance(seconds, each)
	for _ = 1, seconds do
		for _ = 1, 20 do
			env.now = env.now + 50
			flush()
		end
		tick(0)
		if each then each() end
	end
end

-- A paced scenario: a connected link whose client queue is flushed by frames only.
local function paced(setup)
	local addon = load(setup)
	connect(addon, false)
	env.frameFlush = true
	env.noSettle = true
	return addon
end

-- Answer every request that arrived and was not answered yet (the server is quick); `order` gets
-- the ops in the order they arrived.
local function serverAnswersAll(answered, order)
	for _, text in ipairs(env.sent) do
		local req = Json.Decode(text)
		if not answered[req.id] then
			answered[req.id] = env.now
			if order then order[#order + 1] = req.op end
			if req.op ~= "hello" then answer(req, {}) end
		end
	end
end

tests["pacing: ten requests at once all arrive, in order, and none times out"] = function()
	local addon = paced()
	local replies = {}
	for i = 1, 10 do
		addon.link:Request("why", { quest = i }, function(r) replies[i] = r end)
	end
	local answered = {}
	advance(60, function() serverAnswersAll(answered) end)
	local quests = {}
	for _, text in ipairs(env.sent) do
		local req = Json.Decode(text)
		if req.op == "why" then quests[#quests + 1] = req.args.quest end
	end
	check(#quests == 10, "all ten reached the server: " .. #quests)
	local inOrder = true
	for i = 1, #quests do if quests[i] ~= i then inOrder = false end end
	check(inOrder, "in the order they were asked")
	for i = 1, 10 do
		check(replies[i] and replies[i].ok == true, "request " .. i .. " was answered, not timed out")
	end
	check((env.capacityCalls or 0) < 200, "the balance is not read per frame: " .. tostring(env.capacityCalls))
end

tests["pacing: a game without GetUploadCapacityByType gets the local model of the bucket"] = function()
	local addon = paced(function() ICCommLib.GetUploadCapacityByType = nil end)
	local replies = {}
	for i = 1, 6 do
		addon.link:Request("why", { quest = i }, function(r) replies[i] = r end)
	end
	local answered = {}
	advance(40, function() serverAnswersAll(answered) end)
	for i = 1, 6 do
		check(replies[i] and replies[i].ok == true, "request " .. i .. " answered with the model pacing")
	end
	check(addon.link.pace.source == "model", "and the pace says it is the model")
	check(env.bucket.tokens > 0, "the client's own bucket never went into debt")
end

tests["pacing: an 800 byte message does not time out an ordinary request behind it"] = function()
	local addon = paced()
	addon.link:Request("bug.submit", { description = string.rep("d", 760) }, function() end)
	local news = {}
	addon.link:Request("news", {}, function(r) news.reply = r news.at = env.now end)
	news.askedAt = env.now
	local order, answered = {}, {}
	advance(50, function() serverAnswersAll(answered, order) end)
	local bigLength = 0
	for _, text in ipairs(env.sent) do
		bigLength = math.max(bigLength, #text)
	end
	check(bigLength >= 780, "the big message went out whole: " .. bigLength)
	check(news.reply and news.reply.ok == true, "the request behind it was answered, not timed out: "
		.. tostring(news.reply and news.reply.error and news.reply.error.code))
	check(news.at and news.at - news.askedAt < 45000, "within the queue limit: " .. tostring(news.at and news.at - news.askedAt))
	check(order[2] == "bug.submit" and order[3] == "news", "in order: " .. table.concat(order, ","))
	check(news.at - news.askedAt > 10000, "it did wait for the debt to be repaid")
end

tests["pacing: a client.error goes after a waiting click, and only once the bucket is nearly full"] = function()
	expectErrors = true
	local addon = paced()
	addon.link:Request("bug.submit", { description = string.rep("d", 400) }, function() end)
	local click = {}
	addon.link:Request("why", { quest = 3 }, function(r) click.reply = r end)
	FieldKitCore.Errors.Call("the test", function() error("a fault in the addon") end)
	local order, answered = {}, {}
	advance(60, function() serverAnswersAll(answered, order) end)
	local iClick, iError
	for i, op in ipairs(order) do
		if op == "why" then iClick = i end
		if op == "client.error" then iError = i end
	end
	check(iClick and iError and iClick < iError, "the error did not pass the click: " .. table.concat(order, ","))
	check(click.reply and click.reply.ok, "the click was answered")
	local errorAt, clickAt
	for i, text in ipairs(env.sent) do
		local op = Json.Decode(text).op
		if op == "client.error" then errorAt = env.sentAt[i] end
		if op == "why" then clickAt = env.sentAt[i] end
	end
	check(errorAt and clickAt and errorAt - clickAt >= 500,
		"it left only when the bucket had refilled to 90: " .. tostring(errorAt and clickAt and errorAt - clickAt))
end

tests["pacing: the 1.1.3 sequence (hello, an 812 byte error, news) delivers the news within the queue limit"] = function()
	local addon = paced()
	local errReply, news = {}, {}
	addon.link:Request("client.error", { message = string.rep("m", 500), stack = string.rep("s", 270), version = "1.1.3" },
		function(r) errReply.r = r end)
	addon.link:Request("news", {}, function(r) news.r = r news.at = env.now end)
	local askedAt = env.now
	local answered = {}
	advance(50, function() serverAnswersAll(answered) end)
	check(errReply.r and errReply.r.ok, "the long error was answered")
	check(news.r and news.r.ok, "the news was answered: " .. tostring(news.r and news.r.error and news.r.error.code))
	check(news.at - askedAt < 45000, "within the queue limit: " .. tostring(news.at - askedAt))
end

tests["pacing: a request still waiting after the queue limit fails with the timeout error"] = function()
	-- A game whose balance never recovers.
	local addon = paced()
	ICCommLib.GetUploadCapacityByType = function() return -500 end
	addon.link.pace.readAt = nil
	local got
	addon.link:Request("news", {}, function(r) got = r end)
	advance(40)
	check(got == nil, "still queued at 40 s")
	check(#env.sent == 1, "nothing but the hello was handed over")
	advance(10)
	check(got and got.error and got.error.code == "timeout", "past 45 s it fails with the timeout error")
	check(#addon.link.outbox == 0, "and leaves the outbox")
end

tests["pacing: the hello is at most 96 bytes of text"] = function()
	local addon = load()
	serverJoins(5)
	check(#env.sent[1] <= 96, "hello text length " .. #env.sent[1] .. ": " .. env.sent[1])
	check(Json.Decode(env.sent[1]).args.version == FieldKitCore.Config.Version, "and still names the version")
end

tests["pacing: a long error is trimmed to a small background message"] = function()
	expectErrors = true
	local addon = load()
	connect(addon, false)
	FieldKitCore.Errors.Call("a step with a long name that goes on and on", function() error(string.rep("long message ", 40)) end)
	local req = lastOf("client.error")
	check(req ~= nil, "it is sent")
	check(#req.args.message <= 100 and #(req.args.where or "") <= 40 and #(req.args.step or "") <= 30, "fields are cut")
	check(req.args.stack == nil and req.args.trimmed == true, "no stack, marked trimmed")
	check(#env.sent[#env.sent] <= 240, "at most 240 bytes: " .. #env.sent[#env.sent])
end

tests["pacing: the pace line and the note about a long wait appear"] = function()
	local addon = paced()
	addon.link:Request("bug.submit", { description = string.rep("d", 760) }, function() end)
	addon.link:Request("news", {}, function() end)
	local answered = {}
	advance(2, function() serverAnswersAll(answered) end)
	check(addon.link.pace.waiting == 1, "one message waits behind the debt: " .. tostring(addon.link.pace.waiting))
	advance(5, function() serverAnswersAll(answered) end)
	local tip = statusLine(addon).tooltip
	check(tip:find("Send budget: %-?%d+ bytes, 1 waiting"), "the tooltip has the pace line: " .. tip)
	check(tip:find("Budget each second: [%-%d, ]+"), "and the balance each second")
	local noted = 0
	for _, note in ipairs(addon.link:Notes()) do
		if note:find("Waiting %d+ s to send news %(%d+ bytes%): the budget is %-?%d+ bytes") then noted = noted + 1 end
	end
	check(noted == 1, "one note about the wait, with the balance and the length: " .. table.concat(addon.link:Notes(), " | "))
	check(#addon.link.pace.history <= 10, "the history keeps ten values")
end

-----------------------------------------------------------------------------------------------
tests["news: no intro line; the page starts with the release notes and a message line appears only with a message"] = function()
	local addon = load()
	connect(addon, false)
	addon:OnTabNews()
	local hint = addon.wndNews:FindChild("NewsHint")
	check(not hint.shown and hint.text == "", "no intro line above the news")
	local _, loadTop = addon.wndNews:FindChild("NewsLoading"):GetAnchorOffsets()
	local _, listTop = addon.wndNews:FindChild("NewsList"):GetAnchorOffsets()
	check(loadTop == 4 and listTop == 30, "the loading line and the list start at the top: " .. tostring(loadTop) .. ", " .. tostring(listTop))
	serverSays({ v = 1, re = lastOf("news").id, ok = false, error = { code = "failed", message = "The news is closed." } })
	_, loadTop = addon.wndNews:FindChild("NewsLoading"):GetAnchorOffsets()
	_, listTop = addon.wndNews:FindChild("NewsList"):GetAnchorOffsets()
	check(hint.shown and hint.text:find("The news is closed.", 1, true), "a message shows on its own line")
	check(loadTop == 34 and listTop == 60, "and the page makes room for it")
end

tests["loading lines are hidden until a request waits: not at load, not on any tab"] = function()
	local addon = load()
	local function lines()
		return {
			{ "news", addon.wndNews:FindChild("NewsLoading") },
			{ "quests", addon.wndQuests:FindChild("AnswerLoading") },
			{ "tester", addon.wndTester:FindChild("ResultsLoading") },
			{ "bug report list", addon.wndBug:FindChild("ReportLoading") },
			{ "bug send", addon.wndBug:FindChild("SendLine") },
		}
	end
	for _, entry in ipairs(lines()) do
		check(entry[2] and not entry[2].shown, "the " .. entry[1] .. " loading line is hidden at load")
	end
	for _, strPage in ipairs({ "news", "quests", "tester", "bug", "settings" }) do
		addon:ShowPage(strPage)
		for _, entry in ipairs(lines()) do
			check(not entry[2].shown or addon.tLoads and #addon.tLoads > 0, "no spinner on " .. strPage .. " with nothing pending: " .. entry[1])
		end
	end
end

-- Loading lines (FieldKit.lua, RequestLoading), the news order, the report numbers, the row sizes
-----------------------------------------------------------------------------------------------

-- The text of a loading line (its child LoadText; the line itself is shown or hidden).
local function loadText(wnd)
	return wnd:FindChild("LoadText").text
end

tests["loading: the news line shows from the request to the reply, its dots move each second"] = function()
	local addon = load()
	connect(addon, false)
	addon:OnTabNews()
	local line = addon.wndNews:FindChild("NewsLoading")
	check(line.shown and loadText(line) == "Loading.", "shown with one dot at first: " .. tostring(loadText(line)))
	tick(1000)
	check(loadText(line) == "Loading..", "a second later, two dots: " .. loadText(line))
	tick(1000)
	check(loadText(line) == "Loading...", "three dots")
	tick(1000)
	check(loadText(line) == "Loading.", "and back to one")
	answer(lastOf("news"), { fixes = {}, notes = {} })
	check(not line.shown and loadText(line) == "", "cleared by the reply")
end

tests["loading: an error reply and a timeout both clear the line, and the page says why"] = function()
	local addon = load()
	connect(addon, false)
	addon:OnTabNews()
	local line = addon.wndNews:FindChild("NewsLoading")
	serverSays({ v = 1, re = lastOf("news").id, ok = false, error = { code = "failed", message = "The news is closed." } })
	check(not line.shown and loadText(line) == "", "an error reply clears it")
	check(addon.wndNews:FindChild("NewsHint").text:find("The news is closed.", 1, true), "and the page says why")
	addon:OnTabNews()
	check(line.shown, "asked again: shown")
	for _ = 1, 14 do tick(1000) end
	check(not line.shown and loadText(line) == "", "the timeout clears it too")
	check(addon.wndNews:FindChild("NewsHint").text:find("did not answer in time", 1, true), "and the page says the server did not answer")
end

tests["loading: a request queued behind an 800 byte message shows the line; after 2 s the waiting wording, from the debt"] = function()
	local addon = paced()
	addon.link:Request("bug.submit", { description = string.rep("d", 760) }, function() end)
	local line = addon.wndNews:FindChild("NewsLoading")
	local news = {}
	addon:RequestLoading(line, nil, "news", {}, function(r) news.reply = r end)
	check(line.shown and loadText(line):find("^Loading%.+$"), "shown at once, while queued: " .. tostring(loadText(line)))
	local answered = {}
	advance(1, function() serverAnswersAll(answered) end)
	check(line.shown and loadText(line):find("^Loading%.+$"), "still loading after 1 s: " .. tostring(loadText(line)))
	advance(2, function() serverAnswersAll(answered) end)
	local nSeconds = math.ceil(addon.link.pace.debt / 100)
	check(addon.link.pace.debt > 1000 and nSeconds >= 10, "the pacer owes the bucket: " .. tostring(addon.link.pace.debt))
	check(loadText(line) == string.format("Waiting for the game to send (about %d s)...", nSeconds),
		"after 2 s the waiting wording with the seconds: " .. loadText(line))
	advance(30, function() serverAnswersAll(answered) end)
	check(news.reply and news.reply.ok == true, "the request was answered")
	check(not line.shown and loadText(line) == "", "cleared by the reply")
end

tests["loading: every loading line has the stock spinner, 20 px square, beside its text"] = function()
	local nLines = 0
	local function walk(def)
		if def.attrs.Name and def.attrs.Name:match("Loading$") or def.attrs.Name == "SendLine" then
			nLines = nLines + 1
			local spin, text
			for _, kid in ipairs(def.kids) do
				if kid.attrs.Name == "LoadSpin" then spin = kid.attrs end
				if kid.attrs.Name == "LoadText" then text = kid.attrs end
			end
			check(spin and spin.Sprite == "CRB_Anim_Spinner:sprAnim_SpinnerSmall" and spin.Picture == "1",
				def.attrs.Name .. " has the stock spinner")
			check(spin and tonumber(spin.RAnchorOffset) - tonumber(spin.LAnchorOffset) == 20
				and tonumber(spin.BAnchorOffset) - tonumber(spin.TAnchorOffset) == 20, def.attrs.Name .. " spinner is 20 px")
			check(text and tonumber(text.LAnchorOffset) >= tonumber(spin.RAnchorOffset), def.attrs.Name .. " text starts after the spinner")
			check(text and text.Font == "CRB_InterfaceSmall", def.attrs.Name .. " text uses the stock font")
		end
		for _, kid in ipairs(def.kids) do walk(kid) end
	end
	for _, def in pairs(forms()) do walk(def) end
	check(nLines == 6, "six loading lines: " .. nLines)
end

tests["loading: a waiting request that runs out of its queue time clears the line"] = function()
	local addon = paced()
	addon.link:Request("bug.submit", { description = string.rep("d", 760) }, function() end)
	local line = addon.wndNews:FindChild("NewsLoading")
	local news = {}
	addon:RequestLoading(line, nil, "news", {}, function(r) news.reply = r end)
	-- the server never sends the news (nothing answers), and the queue limit passes
	for _ = 1, 60 do tick(1000) end
	check(news.reply and news.reply.error and news.reply.error.code == "timeout", "the queued request timed out")
	check(not line.shown and loadText(line) == "", "and the line is cleared")
end

tests["report: the send shows Sending your report until the reply; the confirmation says it was sent"] = function()
	local addon = load()
	connect(addon, false)
	addon.tBug = { area = "other", description = "The door sticks.", step = "ReviewStep" }
	addon:WizardSend()
	local line = addon.wndBug:FindChild("SendLine")
	check(line.shown and loadText(line) == "Sending your report.", "shown from the click: " .. tostring(loadText(line)))
	answer(lastOf("bug.submit"), { report_id = 5 })
	check(not line.shown and loadText(line) == "", "cleared by the reply")
	check(addon.wndBug:FindChild("DoneText").text:find("was sent. Its number is 5", 1, true), "the confirmation says it was sent")
end

tests["news: the page starts with the Release notes heading"] = function()
	local addon = load()
	connect(addon, false)
	addon:OnTabNews()
	answer(lastOf("news"), {
		fixes = { { report_id = 7, about = "a door", state = "check", status_text = "fixed, please check it" } },
		notes = { { id = 1, title = "Patch 1.1", body = "Shiny things.", date = "2026-10-20" } },
	})
	local list = addon.wndNews:FindChild("NewsList")
	check(list.children[1].text == "Release notes", "the first line is the Release notes heading: " .. tostring(list.children[1].text))
end

tests["report: a fixed report in My reports is as tall as its buttons and gap, and grows only for its open box"] = function()
	local addon = load()
	connect(addon, false, { retest_waiting = 1 })
	addon:OnMyReports()
	answer(lastOf("bug.status"), { reports = {} })
	answer(lastOf("bug.retest"), { tester = false, teleport = false, entries = {
		{ kind = "report", report_id = 41, quest_id = 3480, about = "'Reporting for Duty'", state = "check", status_text = "fixed, please check it" } } })
	local row = rows(addon.wndBug:FindChild("ReportList"), "RetestActions")[1]
	-- closed: pad 2, the three lines of words (3 x 18), the gap, the buttons (50), the gap
	check(row.offsets[4] == 2 + 54 + 6 + 50 + 6, "closed: the words, the buttons and one gap each: " .. row.offsets[4])
	addon:OnRetestBroken(nil, row.kids.BrokenBtn)
	check(row.kids.NoteBox.shown and row.offsets[4] == 2 + 54 + 6 + 50 + 6 + 32 + 6, "the note box open adds its own height and a gap: " .. row.offsets[4])
end

tests["report rows: the words are labelled paragraphs (heading, wrote, filed, status, reply), whole, and the tooltip has the report number"] = function()
	local tLong = string.rep("the Darkspur Smuggler did not count ", 12)
	local tEntry = { report_id = 12, target = "Darkspur Smuggler", category = "A character in the world (NPC or creature)",
		description = tLong, filed = "2026-10-20", status_text = "fixed, please check it", note = "We are looking at it." }
	local tLines, strTip = FieldKitCore.ReportRowText(tEntry)
	-- heading, what was written, filed, status, the reply: one paragraph each, none broken by the addon
	check(#tLines == 5, "five paragraphs: " .. #tLines .. " " .. table.concat(tLines, "|"))
	check(tLines[1] == "Darkspur Smuggler", "the heading is the target: " .. tostring(tLines[1]))
	check(tLines[2] == 'You wrote: "' .. tLong .. '"', "what was written is whole, with no line break of ours: " .. tLines[2])
	check(not table.concat(tLines):find("\n", 1, true), "no paragraph has a line break")
	check(tLines[3] == "Filed 2026-10-20" and tLines[4] == "Fixed, please check it", "the date, then the status: " .. tLines[3] .. " / " .. tLines[4])
	check(tLines[5] == "We said: We are looking at it.", "the staff reply: " .. tostring(tLines[5]))
	check(strTip:find("^Report 12\n") ~= nil and strTip:find(tLong, 1, true) ~= nil, "the tooltip has the report number and the whole text")
	check(strTip:find("We said: We are looking at it.", 1, true) ~= nil, "and the whole reply")

	-- No description: said, not left blank; a category stands in for a target that is missing.
	local tNone, strNoneTip = FieldKitCore.ReportRowText({ report_id = 13, category = "Quest", status_text = "with the developers" })
	check(tNone[1] == "Quest" and tNone[2] == "You wrote: (no description)", "a report with no words says so: " .. table.concat(tNone, "|"))
	check(strNoneTip == "Report 13", "the tooltip is only the number: " .. strNoneTip)

	-- A bead: its name, its status and its note, labelled.
	local tBead = FieldKitCore.ReportRowText({ kind = "bead", about = "Bead bz-1: 'Skeech'", status_text = "fixed, please retest", note = "Kill three." }, 408)
	check(table.concat(tBead, "|") == "Bead bz-1: 'Skeech'|Fixed, please retest|Note: Kill three.", "a bead's lines: " .. table.concat(tBead, "|"))
end

-- The report number a row's tooltip names ("Report 21", then its words).
local function rowReport(row)
	return tonumber((row.tooltip or ""):match("^Report (%d+)"))
end

-- A row's height, from its window's offsets.
local function heightOf(wnd)
	return wnd.offsets[4] - wnd.offsets[2]
end

tests["report rows: a report that names an ability, a creature or a quest reads as that target, in the category it was filed under"] = function()
	local addon = load()
	connect(addon, false)
	addon:OnMyReports()
	answer(lastOf("bug.status"), { reports = {
		{ id = 21, summary = "Combat or an ability", status = "filed", status_text = "with the developers", retest = nil,
			target = "Martin Fury", category = "Combat or an ability", description = "Martin Fury hits twice", filed = "2026-10-22" },
		{ id = 22, summary = "A character in the world (NPC or creature)", status = "confirmed", status_text = "confirmed, we are on it", retest = nil,
			target = "Darkspur Smuggler", category = "A character in the world (NPC or creature)", description = "It stands in the wall", filed = "2026-10-22", note = "We are looking at it." },
		{ id = 23, summary = "Quest Reporting for Duty", status = "filed", status_text = "with the developers", retest = nil,
			target = "Reporting for Duty", category = "Quest", description = "Cannot hand in", filed = "2026-10-21" } } })
	local list = addon.wndBug:FindChild("ReportList")
	local byId = {}
	for _, row in ipairs(rows(list, "RetestActions")) do byId[rowReport(row)] = row end
	check(rowLines(byId[21]) == "Martin Fury\nYou wrote: \"Martin Fury hits twice\"\nFiled 2026-10-22\nWith the developers", "an ability: " .. rowLines(byId[21]))
	check(rowLines(byId[22]) == "Darkspur Smuggler\nYou wrote: \"It stands in the wall\"\nFiled 2026-10-22\nConfirmed, we are on it\nWe said: We are looking at it.", "a creature, with the reply: " .. rowLines(byId[22]))
	check(rowLines(byId[23]) == "Reporting for Duty\nYou wrote: \"Cannot hand in\"\nFiled 2026-10-21\nWith the developers", "a quest: " .. rowLines(byId[23]))
	check(not byId[21].kids.TakeBtn.shown, "no quest, no Take me there")
end

tests["layout: a report row is as tall as its words and buttons, the gap to the next row is 6 px, and it grows with the text"] = function()
	local addon = load()
	connect(addon, false, { retest_waiting = 2 })
	addon:OnMyReports()
	answer(lastOf("bug.status"), { reports = {} })
	local short = { kind = "report", report_id = 31, about = "a door", state = "check", status_text = "fixed, please check it", description = "Door" }
	local long = { kind = "report", report_id = 32, about = "a door", state = "check", status_text = "fixed, please check it",
		description = string.rep("the door stays shut ", 20), filed = "2026-10-20" }
	answer(lastOf("bug.retest"), { tester = false, teleport = false, entries = { short, long } })
	local list = addon.wndBug:FindChild("ReportList")
	local rShort, rLong
	for _, row in ipairs(rows(list, "RetestActions")) do
		if rowReport(row) == 31 then rShort = row end
		if rowReport(row) == 32 then rLong = row end
	end
	-- the short one's words: the heading, what was written and the status, three lines of 18 px; the buttons 50 px
	local nWords = heightOf(rShort.kids.RetestHead)
	check(nWords == 3 * 18, "the words are three lines of 18 px: " .. tostring(nWords))
	local nButtons = heightOf(rShort.kids.WorksBtn)
	check(nButtons == 50, "the buttons keep their 50 px: " .. tostring(nButtons))
	check(heightOf(rShort) == 2 + nWords + 6 + nButtons + 6, "the row: pad, words, gap, buttons, gap: " .. heightOf(rShort))
	check(rShort.offsets[4] - rShort.kids.WorksBtn.offsets[4] == 6, "the gap to the next row is 6 px")
	-- the long one: its words are whole and the window wraps them, so the row is taller
	check(heightOf(rLong.kids.RetestHead) > nWords, "the long report's words wrap in the window: " .. heightOf(rLong.kids.RetestHead))
	check(rLong.offsets[4] > rShort.offsets[4], "a longer report is a taller row: " .. rLong.offsets[4] .. " > " .. rShort.offsets[4])
	check(table.concat(paragraphs(rLong.kids.RetestHead), "\n"):find(string.rep("the door stays shut ", 20):sub(1, -2), 1, true), "and nothing of it is cut")
end

tests["layout: a text window with no content-height call is sized by its line count"] = function()
	local bare = { lines = nil, offsets = { 6, 2, 300, 100 } }
	function bare:SetAML(t) self.text = t end
	function bare:GetAnchorOffsets() return self.offsets[1], self.offsets[2], self.offsets[3], self.offsets[4] end
	function bare:SetAnchorOffsets(l, t, r, b) self.offsets = { l, t, r, b } end
	FieldKitCore.SetRowText(bare, { "one", "two", "three" })
	check(bare.offsets[4] - bare.offsets[2] == 3 * FieldKitCore.RowLineHeight, "three lines, one line height each: " .. (bare.offsets[4] - bare.offsets[2]))
	FieldKitCore.SetRowText(bare, {})
	check(bare.offsets[4] - bare.offsets[2] == FieldKitCore.RowLineHeight, "an empty text is one line high")
end

tests["the version in toc.xml is the version in Config"] = function()
	local version = FieldKitCore.Config.Version
	local toc = assert(io.open(root .. "/toc.xml")):read("*a")
	check(toc:find('Version="' .. version .. '"', 1, true) ~= nil, "toc.xml names " .. tostring(version))
end

-- The rows and the gaps of the report and news pages (FieldKit.xml): a control's bottom edge is its
-- BAnchorOffset (every control here is anchored to its top), a row's height is its TAnchorOffset to BAnchorOffset.
-- A control by "Form/Name": the control of that name inside that form (names repeat across forms).
local function formControl(path)
	local strForm, name = path:match("^(%w+)/(%w+)$")
	local found
	local function walk(def)
		if def.attrs.Name == name then found = found or def.attrs end
		for _, kid in ipairs(def.kids) do walk(kid) end
	end
	walk(forms()[strForm])
	assert(found, path)
	return found
end
local function bottomOf(a) return tonumber(a.BAnchorOffset) end
local function topOf(a) return tonumber(a.TAnchorOffset) end

tests["layout: a list row is its content plus one gap, and the gap is small"] = function()
	local gap = FieldKitCore.RowGap
	check(gap >= 4 and gap <= 8, "the row gap is small: " .. tostring(gap))
	local nRetest = formControl("RetestActions/RetestActions")
	check(bottomOf(nRetest) - bottomOf(formControl("RetestActions/TakeBtn")) == gap, "RetestActions: the buttons, then one gap")
	check(bottomOf(nRetest) <= 60, "RetestActions is at most the buttons, the gap and a little: " .. bottomOf(nRetest))
	-- the boxes open below the buttons, and the row grows by its own box plus the gap
	check(bottomOf(formControl("RetestActions/NoteBox")) - bottomOf(formControl("RetestActions/TakeBtn")) <= 40, "the retest note box is at most 40 px below the buttons")
end

tests["layout: the done step: the thank-you line, the buttons and the report list follow each other with small gaps"] = function()
	local step, title, text = formControl("FieldKitForm/DoneStep"), formControl("FieldKitForm/StepTitle"), formControl("FieldKitForm/DoneText")
	check(topOf(step) - bottomOf(title) <= 4, "the done step starts right under the title: " .. (topOf(step) - bottomOf(title)))
	check(bottomOf(text) <= 56, "the thank-you text box is three lines: " .. bottomOf(text))
	local btn = formControl("FieldKitForm/MyReportsBtn")
	check(topOf(btn) - bottomOf(text) <= 6, "the buttons follow the text: " .. (topOf(btn) - bottomOf(text)))
	local loading, frame, list = formControl("FieldKitForm/ReportLoading"), formControl("FieldKitForm/ReportFrame"), formControl("FieldKitForm/ReportList")
	check(topOf(loading) - bottomOf(btn) <= 8 and topOf(frame) - bottomOf(loading) <= 6, "the loading line sits between the buttons and the list")
	check(topOf(list) - topOf(frame) <= 8, "the list starts in its frame")
end

tests["tester: the radio group sits together (4 px apart), and the level boxes are next to their labels"] = function()
	local none, giver, nxt = formControl("FieldKitForm/TravelNone"), formControl("FieldKitForm/TravelGiver"), formControl("FieldKitForm/TravelNext")
	local nGap1 = tonumber(giver.LAnchorOffset) - tonumber(none.RAnchorOffset)
	local nGap2 = tonumber(nxt.LAnchorOffset) - tonumber(giver.RAnchorOffset)
	check(nGap1 >= 0 and nGap1 <= 6 and nGap2 >= 0 and nGap2 <= 6, "the radios are one group, a gap of at most 6 px: " .. nGap1 .. ", " .. nGap2)
	check(none.RadioGroup == "FieldKitTravel" and giver.RadioGroup == none.RadioGroup and nxt.RadioGroup == none.RadioGroup, "one radio group")
	check(tonumber(none.RAnchorOffset) - tonumber(none.LAnchorOffset) <= 80, "Stay is no wider than its label needs")
	local stepLevel, levelValue = formControl("FieldKitForm/StepLevel"), formControl("FieldKitForm/LevelValue")
	local nLevelGap = tonumber(levelValue.LAnchorOffset) - tonumber(stepLevel.RAnchorOffset)
	check(nLevelGap >= 0 and nLevelGap <= 8, "the level box follows its label: " .. nLevelGap)
	local revive, quick = formControl("FieldKitForm/ReviveBtn"), formControl("FieldKitForm/QuickLevel")
	local nReviveX = tonumber(revive.LAnchorPoint) * 560 + tonumber(revive.LAnchorOffset)
	local nQuickX = tonumber(quick.LAnchorPoint) * 560 + tonumber(quick.LAnchorOffset)
	check(nQuickX == nReviveX, "the quick level box is on the Revive column: " .. nQuickX .. " vs " .. nReviveX)
end

-- Layout: the sizes and flags come from the shipped forms (the client's ui_addons/UI), counted
-- over all of them, not chosen here:
--   btnHolo_Blue_Small and btnHolo_Red_Small: 53 px with CRB_Button (the lowest of ~250 uses is 50;
--     the sprite, BK3.xml, is 53 px high with 27 px fixed at the top), DT_CENTER and DT_VCENTER.
--   btnHolo_Blue_Med and btnHolo_Red_Med: the sprite is 72 px high; the uses run from 53 up.
--   btnHolo_Check: the sprite is 26 px high. btnHolo_Radio_Small: 19 px, used at 19 or 20.
--     The label of both: DT_CENTER="0" DT_VCENTER="1" (ClientLoginForms.xml:18, ChallengeTracker.xml:76,
--     Achievements.xml:23), so it sits at the middle of the box, not at the top of the row.
--   btnHolo_ListView_Mid 25 (QuestTracker), btnHolo_ListView_Simple 28.
--   A pop-up list: Template="Holo_List" with UseTemplateBG (Character.xml DropdownContents,
--     MatchMaker.xml and InstanceSettings.xml PrimeLevelList), whose frame (sprHolo_Alert_Flyout) is the
--     panel behind the list; UI_BK3_Holo_InsetFlyout is only drawn inside such a panel.
-----------------------------------------------------------------------------------------------

local ktMinHeight = {
	["BK3:btnHolo_Blue_Small"] = 50, ["BK3:btnHolo_Red_Small"] = 50, ["BK3:btnHolo_Blue_Med"] = 53,
	["BK3:btnHolo_Red_Med"] = 53,
	["BK3:btnHolo_Check"] = 26, ["BK3:btnHolo_Radio_Small"] = 20,
	["BK3:btnHolo_ListView_Mid"] = 25, ["BK3:btnHolo_ListView_Simple"] = 28,
}
local ktStockSprites = {
	["BK3:UI_BK3_Holo_Framing_2"] = true, ["BK3:UI_BK3_Holo_Framing_3"] = true,
	["BK3:UI_BK3_Holo_InsetSimple"] = true, ["BK3:UI_BK3_Holo_InsetFlyout"] = true,
	["CRB_Anim_Spinner:sprAnim_SpinnerSmall"] = true, -- the loading lines (SpriteDocs/CRB_Anim_Spinner.xml:52)
	["BezgelorFieldKit_Logo"] = true, -- ours (FieldKitSprites.xml)
}
local ktStockFonts = {
	Default = true, Thick = true, CRB_Button = true, CRB_ButtonHeader = true, CRB_HeaderSmall = true,
	CRB_HeaderMedium = true, CRB_InterfaceSmall = true, CRB_InterfaceSmall_B = true,
	CRB_InterfaceMedium = true, CRB_InterfaceMedium_B = true,
}

local function eachDef(fn)
	local function walk(def, form)
		fn(def.attrs, form)
		for _, kid in ipairs(def.kids) do walk(kid, form) end
	end
	for name, def in pairs(forms()) do walk(def, name) end
end

-- The height of a control placed by offsets from one edge (both anchor points the same), or nil.
local function heightOf(a)
	if a.TAnchorPoint == a.BAnchorPoint and a.TAnchorOffset and a.BAnchorOffset then
		return tonumber(a.BAnchorOffset) - tonumber(a.TAnchorOffset)
	end
end

tests["layout: every button is as tall as its stock sprite needs, its label centred"] = function()
	local nButtons = 0
	eachDef(function(a, form)
		local nMin = ktMinHeight[a.Base or ""]
		if a.Class == "Button" and nMin then
			nButtons = nButtons + 1
			local nHeight = heightOf(a)
			if nHeight then
				check(nHeight >= nMin, form .. "/" .. a.Name .. " is " .. nHeight .. " px, the stock minimum for " .. a.Base .. " is " .. nMin)
			end
			if a.Base:find("Blue_") or a.Base:find("Red_") then
				check(a.DT_VCENTER == "1" and a.DT_CENTER == "1", form .. "/" .. a.Name .. " centres its label both ways")
				check(a.Font == "CRB_Button", form .. "/" .. a.Name .. " uses the stock button font: " .. tostring(a.Font))
			end
		end
	end)
	check(nButtons >= 40, "the buttons were found: " .. nButtons)
end

tests["layout: check boxes and radio buttons have their label at the middle of the box, left aligned"] = function()
	local nBoxes = 0
	eachDef(function(a, form)
		if a.Class == "Button" and (a.Base == "BK3:btnHolo_Check" or a.Base == "BK3:btnHolo_Radio_Small") then
			nBoxes = nBoxes + 1
			local who = form .. "/" .. a.Name
			check(a.DT_VCENTER == "1", who .. " has DT_VCENTER (else the label sits at the top of the row)")
			check(a.DT_CENTER == "0", who .. " has DT_CENTER=0 (the label starts after the box)")
			check(a.DrawAsCheckbox == "1" and a.ButtonType == "Check", who .. " is drawn as a check box")
			local nHeight = heightOf(a)
			check(nHeight and nHeight >= ktMinHeight[a.Base], who .. " is at least as tall as its box: " .. tostring(nHeight))
		end
	end)
	check(nBoxes == 11, "five check boxes (with Details) and six radio buttons: " .. nBoxes)
end

tests["layout: the quest log pop-up has the panel of a stock pop-up list behind it"] = function()
	local popup
	for _, kid in ipairs(forms().FieldKitForm.kids) do
		if kid.attrs.Name == "TesterPage" then
			for _, k in ipairs(kid.kids) do if k.attrs.Name == "QuestLogList" then popup = k end end
		end
	end
	check(popup, "the pop-up is on the Tester page")
	local a = popup.attrs
	check(a.Template == "Holo_List" and a.UseTemplateBG == "1" and a.Border == "1", "the Holo_List template draws its panel")
	check(a.Sprite == nil, "no bare InsetFlyout as the whole background")
	check(a.NewWindowDepth == "1" and a.Visible == "0" and a.TooltipType == "OnCursor", "in front, closed at first")
	local text = assert(io.open(root .. "/FieldKit.xml")):read("*a")
	check(text:find('Name="QuestLogList".-<Pixie[^>]-Sprite="BK3:UI_BK3_Holo_InsetFlyout"'), "the InsetFlyout is drawn inside the panel")
	local items = popup.kids[1].attrs
	check(items.Name == "QuestLogItems" and items.RelativeToClient == "0"
		and tonumber(items.LAnchorOffset) >= 40 and tonumber(items.TAnchorOffset) >= 45,
		"the list sits inside the panel's 45 px frame margins")
end

tests["layout: only stock sprites, fonts and buttons are named"] = function()
	local ktBases = {}
	for base in pairs(ktMinHeight) do ktBases[base] = true end
	for _, base in ipairs({ "BK3:btnHolo_Close", "BK3:btnMetal_TabMainLeft", "BK3:btnMetal_TabMainMid", "BK3:btnMetal_TabMainRight" }) do
		ktBases[base] = true
	end
	eachDef(function(a, form)
		local who = form .. "/" .. tostring(a.Name)
		if a.Sprite then check(ktStockSprites[a.Sprite], who .. " names a known sprite: " .. a.Sprite) end
		if a.Font then check(ktStockFonts[a.Font], who .. " names a stock font: " .. a.Font) end
		if a.Base then check(ktBases[a.Base], who .. " names a stock button: " .. a.Base) end
	end)
end

tests["layout: nothing on the Tester and Quests pages overlaps"] = function()
	local width, height = 560, 590 -- a page: 620 - 2 x 30 wide, from 158 to 52 above the bottom of the 800 px window
	local function rect(a)
		return tonumber(a.LAnchorPoint) * width + tonumber(a.LAnchorOffset), tonumber(a.TAnchorPoint) * height + tonumber(a.TAnchorOffset),
			tonumber(a.RAnchorPoint) * width + tonumber(a.RAnchorOffset), tonumber(a.BAnchorPoint) * height + tonumber(a.BAnchorOffset)
	end
	local ktAllowed = { -- drawn on purpose: a frame behind its list, the pop-up over the steps, Details in place of Waiting
		RecentFrame = true, RecentList = true, ResultsFrame = true, Results = true, QuestLogList = true,
		QuestListFrame = true, QuestList = true, AnswerFrame = true, AnswerList = true, DetailsWaiting = true,
	}
	local nPairs = 0
	for _, page in ipairs({ "TesterPage", "QuestsPage" }) do
		local kids = {}
		for _, kid in ipairs(forms().FieldKitForm.kids) do
			if kid.attrs.Name == page then kids = kid.kids end
		end
		check(#kids >= 10, page .. " has its controls")
		for i, p in ipairs(kids) do
			local l1, t1, r1, b1 = rect(p.attrs)
			check(b1 <= height, page .. "/" .. p.attrs.Name .. " ends inside the page: " .. b1)
			for j = i + 1, #kids do
				local q = kids[j]
				if not ktAllowed[p.attrs.Name] and not ktAllowed[q.attrs.Name] then
					local l2, t2, r2, b2 = rect(q.attrs)
					-- the art of a button reaches a few pixels past its box: 6 px across are allowed
					local nSlack = (p.attrs.Class == "Button" and q.attrs.Class == "Button") and 6 or 0
					local bOverlapX = math.min(r1, r2) - math.max(l1, l2) > nSlack
					local bOverlapY = math.min(b1, b2) > math.max(t1, t2)
					nPairs = nPairs + 1
					check(not (bOverlapX and bOverlapY), page .. ": " .. p.attrs.Name .. " and " .. q.attrs.Name .. " overlap")
				end
			end
		end
	end
	check(nPairs > 100, "the pairs were checked: " .. nPairs)
end

-----------------------------------------------------------------------------------------------

load()
Json = FieldKitCore.Json

local names = {}
for name in pairs(tests) do names[#names + 1] = name end
table.sort(names)
for _, name in ipairs(names) do
	clientErrors, caughtErrors, expectErrors = {}, {}, false
	local ok, err = pcall(tests[name])
	if not ok then
		failures = failures + 1
		io.stderr:write("ERROR in " .. name .. ": " .. tostring(err) .. "\n")
	end
	check(#clientErrors == 0, name .. ": no error reaches the client: " .. table.concat(clientErrors, " | "))
	check(expectErrors or #caughtErrors == 0, name .. ": no error caught: " .. table.concat(caughtErrors, " | "))
end

print(string.format("%d checks passed, %d failed (%d tests)", passed, failures, #names))
os.exit(failures == 0 and 0 or 1)
