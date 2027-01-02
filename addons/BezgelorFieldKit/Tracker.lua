-----------------------------------------------------------------------------------------------
-- Bezgelor Field Kit: entries in the game's own quest tracker and target menu.
--
-- Carbine's QuestTracker addon draws the quests on screen; nothing of it is replaced or copied.
-- What the shipped addons offer, and what this uses (docs/design/field-kit.md, "The quest
-- tracker"), least fragile first:
--
--   * The tracker's right-click menu on a quest (QuestTracker:ShowQuestRightClick(queQuest), which
--     builds the menu afresh each time): after it runs, our own small form is added at the
--     bottom of that menu: "Why isn't this working?", "Report a problem", one "Why?" per step
--     (objectives have no menu of their own), and the quest's known issue when there is one.
--   * The objective tracker's own way for addons to add a section (the ObjectiveTracker_NewAddOn
--     event, used by the shipped contract, event and challenge trackers): a "Known issues"
--     section with the known issues of the quests you track, shown only when there are any.
--   * The target's right-click menu (ContextMenuPlayer, which the target frame opens for any
--     unit): one entry, "Why isn't this working?".
--
-- Each hook is optional: when an addon is missing or replaced, or a method is not what we
-- expect, nothing is hooked and the same entries stay on the Field Kit's Quests page.
-----------------------------------------------------------------------------------------------

require "Window"
require "GameLib"
require "QuestLib"

local FK = FieldKitCore
local FieldKit = FK.Addon

-- The stock addons and windows this hooks into (names from the shipped addons).
local ktStock = {
	QuestTracker = "QuestTracker",
	ContextMenu = "ContextMenuPlayer",
	ButtonList = "ButtonList",
	RightClickList = "RightClickList",
	AbandonBtn = "RightClickAbandonBtn",
	AbandonConfirm = "AbandonConfirmWindow",
}
local kstrMenuKey = "BezgelorFieldKitWhy"
local kstrSectionSort = "004BezgelorFieldKitKnown"
local knMaxSteps = 6

-- The rows of the stock right-click menus, which ours copy (QuestTracker.xml, QuestTrackerRightClick:
-- buttons 25 px high, BK3:btnHolo_ListView_Mid, CRB_InterfaceSmall, ButtonTextXMargin 8, in a list
-- inset 30 px from each side of the 200 px menu; ContextMenuPlayer.xml, BtnRegularContainer: 25 px,
-- the text 8 px in). Our rows are the TrackerMenuItem form, the same.
local knRowHeight = 25
local knMenuInset = 30
local knTextMargin = 8
local kstrRowFont = "CRB_InterfaceSmall"
local knTextWidthGuess = 7 -- px per character of kstrRowFont, when the client cannot measure

-- The width of a text in a font: the client's own measure (Apollo.GetTextWidth), else a guess.
function FK.TextWidth(strFont, strText)
	if Apollo and type(Apollo.GetTextWidth) == "function" then
		local bOk, nWidth = pcall(Apollo.GetTextWidth, strFont, strText)
		if bOk and type(nWidth) == "number" then
			return nWidth
		end
	end
	return #strText * knTextWidthGuess
end

-- The first of the labels that fits nWidth; failing all, the last one cut with "...".
function FK.FitText(strFont, nWidth, tLabels)
	for _, strLabel in ipairs(tLabels) do
		if FK.TextWidth(strFont, strLabel) <= nWidth then
			return strLabel
		end
	end
	local strText = tLabels[#tLabels] or ""
	while #strText > 1 and FK.TextWidth(strFont, strText .. "...") > nWidth do
		strText = strText:sub(1, #strText - 1)
	end
	return strText .. "..."
end

function FieldKit:TrackerInit()
	self.tKnown = self.tKnown or {} -- quest id -> { issues }
	self:TrackerHook()
end

-- Hook what is there (called at load and again when the character is in the world, since the
-- stock addons may load after us). Each hook is made once.
function FieldKit:TrackerHook()
	if not self.bQuestMenuHooked then
		self.bQuestMenuHooked = self:TrackerHookQuestMenu()
	end
	if not self.bTargetMenuHooked then
		self.bTargetMenuHooked = self:TrackerHookTargetMenu()
	end
	if not self.bSectionAsked then
		self.bSectionAsked = true
		Event_FireGenericEvent("ObjectiveTracker_RequestParent")
	end
end

-----------------------------------------------------------------------------------------------
-- The quest's right-click menu
-----------------------------------------------------------------------------------------------

function FieldKit:TrackerHookQuestMenu()
	local tracker = Apollo.GetAddon(ktStock.QuestTracker)
	if type(tracker) ~= "table" or type(tracker.ShowQuestRightClick) ~= "function" then
		return false
	end
	local fnOriginal = tracker.ShowQuestRightClick
	local addon = self
	-- Our part runs guarded (Errors.lua): an error in it is ours to show and report, and must not
	-- reach the client as the stock tracker's.
	tracker.ShowQuestRightClick = function(trackerSelf, queQuest, ...)
		local tResult = { fnOriginal(trackerSelf, queQuest, ...) }
		FK.Errors.Call("the quest tracker's menu", addon.TrackerExtendMenu, addon, trackerSelf, queQuest)
		return unpack(tResult)
	end
	return true
end

-- The entries of our part of the menu for a quest: `labels`, longest first, for the row (the first
-- that fits the menu's width), and `text`, the whole of it, for the row's tooltip.
function FieldKit:TrackerMenuEntries(queQuest)
	local nQuestId = queQuest:GetId()
	local strTitle = queQuest:GetTitle()
	local tEntries = {
		{ text = "Why isn't this working? The server explains the quest step by step.", labels = { "Why isn't this working?", "Why? (this quest)", "Why?" },
			action = "why", quest_id = nQuestId, title = strTitle },
		{ text = "Report a problem with this quest (Bezgelor Field Kit).", labels = { "Report a problem", "Report" },
			action = "report", quest_id = nQuestId, title = strTitle },
	}
	local bOk, tObjectives = pcall(queQuest.GetVisibleObjectiveData, queQuest)
	if bOk and type(tObjectives) == "table" then
		for _, tObjective in ipairs(tObjectives) do
			if #tEntries >= 2 + knMaxSteps then
				break
			end
			local bDone = (tObjective.nCompleted or 0) >= (tObjective.nNeeded or 1)
			if not bDone and tObjective.nIndex then
				local strText = tostring(tObjective.strDescription or ""):gsub("<[^>]*>", "")
				tEntries[#tEntries + 1] = { text = "Why isn't this step working? " .. strText, labels = { "Why? " .. strText },
					action = "why", quest_id = nQuestId, title = strTitle, index = tObjective.nIndex }
			end
		end
	end
	for _, tIssue in ipairs(self:TrackerKnown(nQuestId)) do
		local strKnown = "Known issue: " .. (tIssue.summary or "")
		tEntries[#tEntries + 1] = { text = strKnown, labels = { strKnown }, action = "known", quest_id = nQuestId, title = strTitle }
		break
	end
	return tEntries
end

function FieldKit:TrackerExtendMenu(trackerSelf, queQuest)
	local wndMenu = trackerSelf.wndQuestRightClick
	if not wndMenu or not queQuest then
		return
	end
	local tEntries = self:TrackerMenuEntries(queQuest)
	local nExtra, wndExtra = self:MenuAddRows(wndMenu, tEntries, trackerSelf)
	-- In the tracker's menu our rows go above the stock ones, which move down by their height. Its Abandon
	-- row opens the Yes / No confirmation (QuestTracker.xml: AbandonConfirmWindow, a child of
	-- RightClickAbandonBtn, 25 to 115 px below its top, drawn past the list) over whatever lies below the
	-- stock rows: our rows there took its Yes, so Abandon opened the Field Kit and the quest stayed (bez-5c1r).
	local wndList = wndMenu:FindChild(ktStock.RightClickList)
	if wndExtra and wndList and nExtra > 0 then
		local nLeft, nTop, nRight, nBottom = wndList:GetAnchorOffsets()
		wndList:SetAnchorOffsets(nLeft, nTop + nExtra, nRight, nBottom)
		wndExtra:SetAnchorPoints(0, 0, 1, 0)
		wndExtra:SetAnchorOffsets(knMenuInset, nTop, -knMenuInset, nTop + nExtra)
		self:TrackerKeepOnScreen(wndMenu, wndList)
	end
end

-- The stock tracker opens its menu at the pointer, and the client lets a window reach past the screen
-- (Window:Move, 0x1400d7fc0, only stores the place). Our rows move Abandon and its Yes / No popout down by
-- their height, so low on the screen Yes lay below the edge, where the pointer cannot go: the quest stayed
-- (#4980). So the menu moves up until the popout fits, and in from the sides. The display size, the pointer
-- and a menu's offsets have the same unit at every interface scale (ContextMenuPlayer: CheckWindowBounds).
function FieldKit:TrackerKeepOnScreen(wndMenu, wndList)
	local tDisplay = Apollo.GetDisplaySize()
	if not tDisplay or not tDisplay.nWidth or not tDisplay.nHeight then
		return
	end
	local nLeft, nTop, nRight, nBottom = wndMenu:GetAnchorOffsets()
	local nWidth, nHeight = nRight - nLeft, nBottom - nTop
	-- How far down from the menu's top something has to be seen: its own end, or the popout's below it.
	local nReach = nHeight
	local wndAbandon = wndList:FindChild(ktStock.AbandonBtn)
	local wndConfirm = wndAbandon and wndAbandon:FindChild(ktStock.AbandonConfirm)
	if wndConfirm then
		local _, nListTop = wndList:GetAnchorOffsets()
		local _, nRowTop = wndAbandon:GetAnchorOffsets()
		local _, _, _, nConfirmBottom = wndConfirm:GetAnchorOffsets()
		nReach = math.max(nReach, nListTop + nRowTop + nConfirmBottom)
	end
	local nNewLeft = math.max(0, math.min(nLeft, tDisplay.nWidth - nWidth))
	-- The lower edge comes last: on a screen too low for both ends, our rows are cut and Yes is not.
	local nNewTop = math.min(math.max(0, nTop), tDisplay.nHeight - nReach)
	if nNewLeft ~= nLeft or nNewTop ~= nTop then
		wndMenu:SetAnchorOffsets(nNewLeft, nNewTop, nNewLeft + nWidth, nNewTop + nHeight)
	end
end

-- Our rows at the bottom of a stock-style menu (the tracker's, or our own on the Quests page): the
-- menu grows by exactly their height, they sit in the same column as its own rows (inset 30 px),
-- and each label fits the row (the whole text is its tooltip). The stock menu was laid out with
-- absolute offsets (its Move), so growing its bottom offset grows it.
function FieldKit:MenuAddRows(wndMenu, tEntries, trackerSelf)
	local nLeft, nTop, nRight, nBottom = wndMenu:GetAnchorOffsets()
	local nTextWidth = (nRight - nLeft) - 2 * knMenuInset - 2 * knTextMargin
	local nExtra = #tEntries * knRowHeight
	wndMenu:SetAnchorOffsets(nLeft, nTop, nRight, nBottom + nExtra)
	local wndExtra = Apollo.LoadForm(self.xmlDoc, "TrackerMenuExtra", wndMenu, self)
	wndExtra:SetAnchorOffsets(knMenuInset, -knMenuInset - nExtra, -knMenuInset, -knMenuInset)
	local wndList = wndExtra:FindChild("ExtraList")
	for _, tEntry in ipairs(tEntries) do
		local wndItem = Apollo.LoadForm(self.xmlDoc, "TrackerMenuItem", wndList, self)
		wndItem:SetText(FK.FitText(kstrRowFont, nTextWidth, tEntry.labels or { tEntry.text }))
		wndItem:SetTooltip(tEntry.text)
		tEntry.tracker = trackerSelf
		wndItem:SetData(tEntry)
	end
	wndList:ArrangeChildrenVert(0)
	return nExtra, wndExtra
end

function FieldKit:OnTrackerMenuItem(wndHandler, wndControl)
	local tEntry = wndControl:GetData()
	if type(tEntry) ~= "table" then
		return
	end
	-- Close the tracker's menu as its own buttons do (or the Quests page's own menu).
	if tEntry.tracker and type(tEntry.tracker.OnQuestTrackerRightClickClose) == "function" then
		pcall(tEntry.tracker.OnQuestTrackerRightClickClose, tEntry.tracker)
	end
	self:QuestsCloseMenu()
	if tEntry.action == "report" then
		self:WizardFromQuest(tEntry.quest_id, tEntry.title, tEntry.index, nil)
	else
		self:QuestsAsk(tEntry.quest_id, tEntry.title, tEntry.index)
	end
end

-----------------------------------------------------------------------------------------------
-- The target's right-click menu
-----------------------------------------------------------------------------------------------

function FieldKit:TrackerHookTargetMenu()
	local menu = Apollo.GetAddon(ktStock.ContextMenu)
	if type(menu) ~= "table" or type(menu.RedrawAll) ~= "function" or type(menu.ProcessContextClick) ~= "function"
		or type(menu.HelperBuildRegularButton) ~= "function" or type(menu.ResizeAndRedraw) ~= "function" then
		return false
	end
	local addon = self
	local fnRedraw, fnClick = menu.RedrawAll, menu.ProcessContextClick

	menu.RedrawAll = function(menuSelf, ...)
		local tResult = { fnRedraw(menuSelf, ...) }
		FK.Errors.Call("the target's menu", addon.TrackerExtendTargetMenu, addon, menuSelf)
		return unpack(tResult)
	end
	menu.ProcessContextClick = function(menuSelf, eButtonType, ...)
		if eButtonType == kstrMenuKey then
			FK.Errors.Call("the target menu's Why", addon.QuestsWhyTarget, addon)
			return
		end
		return fnClick(menuSelf, eButtonType, ...)
	end
	return true
end

-- Only for a creature or an object (not another player), and only once the menu is built.
function FieldKit:TrackerExtendTargetMenu(menuSelf)
	local unit = menuSelf.unitTarget
	if not unit or not menuSelf.wndMain or (unit.IsACharacter and unit:IsACharacter()) then
		return
	end
	local wndButtonList = menuSelf.wndMain:FindChild(ktStock.ButtonList)
	if not wndButtonList then
		return
	end
	-- The stock row: the text 8 px in from the left of the list (200 px menu, list inset 30 px).
	local nListWidth = 200 - 2 * knMenuInset
	if type(wndButtonList.GetWidth) == "function" then
		local bOk, nWidth = pcall(wndButtonList.GetWidth, wndButtonList)
		if bOk and type(nWidth) == "number" and nWidth > 0 then
			nListWidth = nWidth
		end
	end
	local strLabel = FK.FitText(kstrRowFont, nListWidth - 2 * knTextMargin, { "Why isn't this working?", "Why? (target)", "Why?" })
	local wndRow = menuSelf:HelperBuildRegularButton(wndButtonList, kstrMenuKey, strLabel)
	if type(wndRow) == "table" or type(wndRow) == "userdata" then
		pcall(wndRow.SetTooltip, wndRow, "Why isn't this working? The server explains your target (Bezgelor Field Kit).")
	end
	-- RedrawAll has already sorted and sized the menu, without our row, and ResizeAndRedraw does
	-- that once per menu (bSortedAndSized): ask it again, or our row hangs below the frame.
	menuSelf.bSortedAndSized = false
	menuSelf:ResizeAndRedraw()
end

-----------------------------------------------------------------------------------------------
-- Known issues: a cache per quest, the tracker section
-----------------------------------------------------------------------------------------------

-- The known issues of a quest. Safe before TrackerInit: the Quests page and the quest events can
-- draw before it runs.
function FieldKit:TrackerKnown(nQuestId)
	return (self.tKnown or {})[nQuestId] or {}
end

function FieldKit:TrackerKnownCount(nQuestId)
	return #self:TrackerKnown(nQuestId)
end

-- Remember the server's answer for the quests asked about (none known clears them).
function FieldKit:TrackerRememberKnown(tQuestIds, tIssues)
	self.tKnown = self.tKnown or {}
	for _, nId in ipairs(tQuestIds) do
		self.tKnown[nId] = {}
	end
	for _, tIssue in ipairs(tIssues or {}) do
		local tList = self.tKnown[tIssue.quest_id] or {}
		tList[#tList + 1] = tIssue
		self.tKnown[tIssue.quest_id] = tList
	end
	self:TrackerDrawSection()
end

-- Ask for the known issues of the quests in the log (on connect, and when the log changes).
function FieldKit:TrackerRefreshKnown()
	if not self.link:IsOnline() then
		return
	end
	local tIds = {}
	for _, tQuest in ipairs(self:TesterQuestsInLog()) do
		tIds[#tIds + 1] = tQuest.id
	end
	tIds = FK.Take(tIds, 40)
	if #tIds == 0 then
		return
	end
	self.link:Request("known.quests", { quest_ids = tIds }, function(tReply)
		if tReply.ok then
			self:TrackerRememberKnown(tIds, tReply.data and tReply.data.issues)
		end
	end)
end

-- The objective tracker hands addons the window their section goes in.
function FieldKit:OnObjectiveTrackerLoaded(wndForm)
	if not wndForm or self.wndSection then
		return
	end
	self.wndSection = Apollo.LoadForm(self.xmlDoc, "TrackerKnownSection", wndForm, self)
	self.wndSection:SetData(kstrSectionSort)
	self.wndSection:Show(false)
	Event_FireGenericEvent("ObjectiveTracker_NewAddOn", {
		strAddon = FK.Config.DisplayName,
		strIcon = "",
		strDefaultSort = kstrSectionSort,
		bNoBtn = true,
		bShow = false,
	})
	self:TrackerDrawSection()
end

-- The section lists the known issues of the tracked quests; it shows only when there are any.
function FieldKit:TrackerDrawSection()
	if not self.wndSection then
		return
	end
	local wndLines = self.wndSection:FindChild("SectionLines")
	wndLines:DestroyChildren()
	local nLines = 0
	for _, tQuest in ipairs(self:TesterQuestsInLog()) do
		if tQuest.tracked then
			for _, tIssue in ipairs(self:TrackerKnown(tQuest.id)) do
				local wndLine = Apollo.LoadForm(self.xmlDoc, "ResultLine", wndLines, self)
				local strText = (tQuest.title or "?") .. ": " .. (tIssue.summary or "")
				if tIssue.workaround then
					strText = strText .. " " .. tIssue.workaround
				end
				wndLine:SetAML(string.format('<P Font="CRB_InterfaceSmall" TextColor="ffffb35c">%s</P>', FK.Escape(strText)))
				wndLine:SetHeightToContentHeight()
				nLines = nLines + 1
			end
		end
	end
	-- ArrangeChildrenVert returns the height of what it arranged (as the shipped action bar uses it).
	local nHeight = wndLines:ArrangeChildrenVert(0)
	if type(nHeight) ~= "number" then
		nHeight = nLines * 18
	end
	local l, t, r = self.wndSection:GetAnchorOffsets()
	self.wndSection:SetAnchorOffsets(l, t, r, t + 28 + nHeight)
	self.wndSection:Show(nLines > 0)
	Event_FireGenericEvent("ObjectiveTracker_UpdateAddOn", {
		strAddon = FK.Config.DisplayName,
		strText = tostring(nLines),
		bShow = nLines > 0,
	})
end

-- The quest log changed: ask again, at most every few seconds (a burst of changes asks once,
-- when it is over).
function FieldKit:OnQuestLogChanged()
	local nNow = FK.Now()
	if self.nKnownAskedAt and nNow - self.nKnownAskedAt < 3000 then
		if not self.timerKnown then
			self.timerKnown = ApolloTimer.Create(3.0, false, "OnQuestLogSettled", self)
		end
		return
	end
	self.nKnownAskedAt = nNow
	self:TrackerRefreshKnown()
	if self.wndQuests and self.wndQuests:IsShown() then
		self:QuestsDrawList()
	end
end

function FieldKit:OnQuestLogSettled()
	self.timerKnown = nil
	self.nKnownAskedAt = nil
	self:OnQuestLogChanged()
end
