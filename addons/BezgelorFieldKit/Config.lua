-----------------------------------------------------------------------------------------------
-- Bezgelor Field Kit: settings shared by every file of the addon.
--
-- The addon's names live here. To rename it, change DisplayName below, the folder name and the
-- Name in toc.xml (the folder and the toc name must match). The channel name is the server's
-- and does not change with the addon's name.
-----------------------------------------------------------------------------------------------

FieldKitCore = FieldKitCore or {}
local FK = FieldKitCore

FK.Config = {
	DisplayName = "Bezgelor Field Kit",
	-- What the hello says (a hello must stay a small message: docs/design/field-kit.md, "Sending").
	ShortName = "FieldKit",
	Version = "1.1.15",

	-- The ICComm channel the server answers on (BezgelorWorld.FieldKit.channel_name/0).
	ChannelName = "BezgelorFieldKit",
	-- The protocol versions this addon speaks, newest first (docs/design/field-kit.md).
	Protocols = { 1 },

	SlashCommands = { "fk", "fieldkit" },
	-- Ctrl+Shift+<this key> opens the window; /fk key <letter> changes it.
	DefaultHotkey = "F",

	-- Seconds: to wait for the channel to open, between join attempts, for a reply.
	JoinTimeout = 8,
	JoinAttempts = 3,
	RequestTimeout = 12,
	SetupTimeout = 45,

	-- How many quest setups the tester panel remembers (saved in your client, never on the server).
	RecentSetups = 6,
	MaxResultLines = 60,

	-- Icon of the Interface Menu entry (a stock sprite).
	MenuIcon = "Icon_Windows32_UI_CRB_InterfaceMenu_SupportTicket",
}

-- The prototype of the addon object: Tester.lua and Wizard.lua add their methods to it, and
-- FieldKit.lua creates the one instance. Window events call methods on it by name.
FK.Addon = FK.Addon or {}
FK.Addon.__index = FK.Addon

-- The closest client bug subcategory for the fallback (GameLib.ReportBug). The client has no
-- Challenges or PvP subcategory. Both use Other (BezgelorWorld.BugReport.Categories).
FK.FallbackSubcategory = {
	quest = 23,
	combat = 8,
	item = 16,
	npc = 14,
	housing = 38,
	crafting = 17,
	pvp_instance = 37,
	challenge = 37,
	other = 37,
}

-- The areas and quest problems a report can name, used until the server's own list arrives
-- (they are the server's, from the hello reply).
FK.DefaultAreas = {
	{ id = "quest", label = "Quest" },
	{ id = "combat", label = "Combat or an ability" },
	{ id = "item", label = "An item or a vendor" },
	{ id = "npc", label = "A character in the world (NPC or creature)" },
	{ id = "housing", label = "Housing" },
	{ id = "crafting", label = "Crafting" },
	{ id = "pvp_instance", label = "PvP or an instance" },
	{ id = "challenge", label = "Challenges" },
	{ id = "other", label = "Something else" },
}

FK.DefaultIssues = {
	{ id = "didnt_count", label = "An objective didn't count" },
	{ id = "didnt_appear", label = "The quest didn't appear, or I can't get it" },
	{ id = "cant_hand_in", label = "I can't hand it in" },
	{ id = "other", label = "Something else" },
}

-- Milliseconds since some fixed moment, for timeouts.
function FK.Now()
	if Apollo and Apollo.GetTickCount then
		return Apollo.GetTickCount()
	end
	return os.time() * 1000
end

-- A shallow copy of a list, keeping at most n entries.
function FK.Take(list, n)
	local out = {}
	for i = 1, math.min(#list, n) do
		out[i] = list[i]
	end
	return out
end

-- The gap between two list rows: the row ends this far under its last line (FK.LayoutRow).
FK.RowGap = 6
-- The padding above a row's first line.
FK.RowPad = 2
-- The height of one line of CRB_InterfaceSmall, used only when the client cannot size a text to
-- its content (FK.SetRowText).
FK.RowLineHeight = 18

-- Sets a row's text window to tLines, one line each (already wrapped to the column), and sizes the
-- window to them. The client sizes it with SetHeightToContentHeight, as the stock addons do
-- (AbilityAMPs, CommDisplay); the estimate of one RowLineHeight per line is for a client without it.
-- Sets a row's text window to AML (its paragraphs, possibly with headings) and sizes the window to it;
-- nLines is the estimate of its line count for a client that cannot size a text (FK.RowLineHeight each).
function FK.SetRowAML(wndText, strAML, nLines)
	wndText:SetAML(strAML)
	if wndText.SetHeightToContentHeight then
		wndText:SetHeightToContentHeight()
	else
		local nLeft, nTop, nRight = wndText:GetAnchorOffsets()
		wndText:SetAnchorOffsets(nLeft, nTop, nRight, nTop + math.max(nLines, 1) * FK.RowLineHeight)
	end
end

function FK.SetRowText(wndText, tLines)
	local tParts = {}
	for i, strLine in ipairs(tLines) do
		tParts[i] = string.format('<P Font="CRB_InterfaceSmall" TextColor="ffd7d7d7">%s</P>', FK.Escape(strLine))
	end
	FK.SetRowAML(wndText, table.concat(tParts), #tLines)
end

-- Lays a row out from its lines, top to bottom. A line is { wnds = { ... } }: its shown windows
-- share its top, and its height is the tallest of their own heights (set the text window's height
-- with FK.SetRowText first). Each line sits FK.RowGap under the one above, and the row ends
-- FK.RowGap under the last, so the gap to the next row is FK.RowGap. A line with nothing shown
-- takes no room. Called when a row is drawn, and when a box or a button in it opens or closes.
function FK.LayoutRow(wndRow, tLines)
	local nLeft, nTop, nRight = wndRow:GetAnchorOffsets()
	local nY = FK.RowPad
	for _, tLine in ipairs(tLines) do
		local nLineHeight = 0
		for _, wnd in ipairs(tLine.wnds) do
			if wnd and wnd:IsShown() then
				local _, nTop2, _, nBottom = wnd:GetAnchorOffsets()
				nLineHeight = math.max(nLineHeight, nBottom - nTop2)
			end
		end
		if nLineHeight > 0 then
			for _, wnd in ipairs(tLine.wnds) do
				if wnd and wnd:IsShown() then
					local nWndLeft, _, nWndRight = wnd:GetAnchorOffsets()
					wnd:SetAnchorOffsets(nWndLeft, nY, nWndRight, nY + nLineHeight)
				end
			end
			nY = nY + nLineHeight + FK.RowGap
		end
	end
	if nY == FK.RowPad then
		nY = nY + FK.RowGap
	end
	wndRow:SetAnchorOffsets(nLeft, nTop, nRight, nTop + nY)
	local wndList = wndRow:GetParent()
	if wndList then
		wndList:ArrangeChildrenVert(0)
	end
end
