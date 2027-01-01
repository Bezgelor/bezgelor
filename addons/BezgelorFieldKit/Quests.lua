-----------------------------------------------------------------------------------------------
-- Bezgelor Field Kit: "Why isn't this working?" for every player.
--
-- The Quests page lists your quests (tracked first). Pick one and the server explains it step by
-- step (why.quest, the same as typing /c why quest <id>): what each step counts, what it still
-- waits for, where its creatures are, and the known issues. Each step has "Report a problem"
-- (the bug wizard with the quest, the step and the answer filled in) and "Take me there" (a map
-- pin and the direction arrow; Game Masters also get "Teleport there"). "Why? (my target)" asks
-- about your target (/c why), "Known issues" lists the ones in your quests (/c known).
--
-- The quest tracker's own entries (Tracker.lua) open this page on a quest or a step.
-----------------------------------------------------------------------------------------------

require "Window"
require "GameLib"
require "QuestLib"

local FK = FieldKitCore
local FieldKit = FK.Addon

local kcrStep = "ffffffff"
local kcrBody = "ffd7d7d7"
local kcrWarn = "ffffb35c"
local kcrBad = "ffff6a6a"
local kcrNote = "ff9fe2ff"

function FieldKit:QuestsInit()
	self.tWhy = nil
	self:QuestsDrawList()
end

function FieldKit:QuestsOnStatus(strState)
	local bOnline = strState == "online"
	local wnd = self.wndQuests
	wnd:FindChild("WhyTargetBtn"):Enable(bOnline)
	wnd:FindChild("KnownBtn"):Enable(bOnline)
	wnd:FindChild("DetailsBtn"):Show(bOnline and self.link:Allows("quest.info"))
	-- Testers get Details here once the server has said who may: until then, say so in its place.
	wnd:FindChild("DetailsWaiting"):Show(self:TesterAccess() == "unknown")
	if bOnline then
		self:QuestsDrawList()
	end
end

-----------------------------------------------------------------------------------------------
-- The quest list (from the client's own log, tracked first)
-----------------------------------------------------------------------------------------------

function FieldKit:QuestsDrawList()
	local wndList = self.wndQuests:FindChild("QuestList")
	wndList:DestroyChildren()
	local tQuests = self:TesterQuestsInLog()
	if #tQuests == 0 then
		local wndItem = Apollo.LoadForm(self.xmlDoc, "ListItem", wndList, self)
		FK.SetItemText(wndItem, "Your quest log is empty.")
		wndItem:Enable(false)
	end
	for _, tQuest in ipairs(tQuests) do
		-- QuestListItem takes right-clicks too (ProcessRightClick): they open the quest's menu.
		local wndItem = Apollo.LoadForm(self.xmlDoc, "QuestListItem", wndList, self)
		local strKnown = self:TrackerKnownCount(tQuest.id) > 0 and "  (known issue)" or ""
		FK.SetItemText(wndItem, string.format("%s%s%s", tQuest.tracked and "* " or "", tQuest.title or ("Quest " .. tQuest.id), strKnown))
		wndItem:SetData({ kind = "whyquest", id = tQuest.id, title = tQuest.title })
		wndItem:SetCheck(self.tWhy ~= nil and self.tWhy.quest_id == tQuest.id)
	end
	wndList:ArrangeChildrenVert(0)
end

-- A click on a quest of the list asks the server about it; a right-click opens the same entries the
-- quest tracker's menu gets (Tracker.lua): why, Report a problem, Why? per unfinished step. The
-- client passes the mouse button to ButtonCheck and ButtonUncheck (the stock tracker reads it the
-- same way, QuestTracker:OnQuestHintArrow), for a button with ProcessRightClick.
function FieldKit:QuestsOnListItem(wndControl, tData, eMouseButton)
	local nRight = (GameLib.CodeEnumInputMouse and GameLib.CodeEnumInputMouse.Right) or 1
	if eMouseButton == nRight then
		wndControl:SetCheck(self.tWhy ~= nil and self.tWhy.quest_id == tData.id)
		self:QuestsMenu(tData.id, tData.title)
	else
		self:QuestsAsk(tData.id, tData.title, nil)
	end
end

-- The client's quest object for an id, from the log (nil when it is not there).
function FieldKit:QuestsFind(nQuestId)
	local bOk, tEpisodes = pcall(QuestLib.GetAllEpisodes, true, true)
	if not bOk or type(tEpisodes) ~= "table" then
		return nil
	end
	for _, epiCurr in ipairs(tEpisodes) do
		for _, queCurr in ipairs(epiCurr:GetVisibleQuests(true, true, true, true) or {}) do
			if queCurr:GetId() == nQuestId then
				return queCurr
			end
		end
	end
end

-- Our own right-click menu for a quest on the Quests page, built like the tracker's
-- (QuestTrackerRightClick: 200 px, the holo frame, 30 px of frame around the rows) at the pointer.
function FieldKit:QuestsMenu(nQuestId, strTitle)
	self:QuestsCloseMenu()
	local queQuest = self:QuestsFind(nQuestId) or {
		GetId = function() return nQuestId end,
		GetTitle = function() return strTitle end,
		GetVisibleObjectiveData = function() return {} end,
	}
	local tEntries = self:TrackerMenuEntries(queQuest)
	local wndMenu = Apollo.LoadForm(self.xmlDoc, "QuestMenu", nil, self)
	local tMouse = { x = 0, y = 0 }
	if type(Apollo.GetMouse) == "function" then
		local bOk, tAt = pcall(Apollo.GetMouse)
		if bOk and type(tAt) == "table" then
			tMouse = tAt
		end
	end
	local nLeft, nTop, nRight, nBottom = wndMenu:GetAnchorOffsets()
	local nX, nY = (tMouse.x or 0) - 20, (tMouse.y or 0) - 20
	wndMenu:SetAnchorOffsets(nX, nY, nX + (nRight - nLeft), nY + (nBottom - nTop))
	self:MenuAddRows(wndMenu, tEntries, nil)
	self.wndQuestMenu = wndMenu
	wndMenu:Invoke()
	wndMenu:ToFront()
	return wndMenu
end

function FieldKit:QuestsCloseMenu()
	local wndMenu = self.wndQuestMenu
	self.wndQuestMenu = nil
	if wndMenu and wndMenu:IsValid() then
		wndMenu:Destroy()
	end
end

function FieldKit:OnQuestMenuClosed()
	self:QuestsCloseMenu()
end

-----------------------------------------------------------------------------------------------
-- Asking
-----------------------------------------------------------------------------------------------

-- Explain a quest (and a step: nIndex, 0-based as the tracker counts, or nil for all).
function FieldKit:QuestsAsk(nQuestId, strTitle, nIndex)
	self:Open("quests")
	self.tWhy = { quest_id = nQuestId, title = strTitle, index = nIndex }
	self:QuestsDrawList()
	self:QuestsClear()
	local strWhat = strTitle or ("quest " .. tostring(nQuestId))
	if nIndex then
		strWhat = string.format("step %d of %s", nIndex + 1, strWhat)
	end
	self:QuestsLine("Asking about " .. strWhat .. "...", kcrNote)
	local bDetails = self.wndQuests:FindChild("DetailsBtn"):IsChecked()
	self:RequestLoading(self.wndQuests:FindChild("AnswerLoading"), nil, "why.quest", { quest_id = nQuestId, objective = nIndex, details = bDetails }, function(tReply)
		self:QuestsShowAnswer(tReply)
	end)
end

function FieldKit:QuestsShowAnswer(tReply)
	self:QuestsClear()
	if not tReply.ok then
		local tError = tReply.error or {}
		self:QuestsLine(tError.message or "The server could not answer.", kcrBad)
		return
	end
	local tData = tReply.data or {}
	self.tWhy = self.tWhy or {}
	self.tWhy.quest_id = tData.quest_id or self.tWhy.quest_id
	self.tWhy.answer = tReply.lines or {}
	self.tWhy.where = tData.where

	for _, strLine in ipairs(tData.quest_lines or {}) do
		self:QuestsLine(strLine, kcrBody)
	end
	for _, tStep in ipairs(tData.objectives or {}) do
		local strDone = tStep.done and "  (done)" or ""
		self:QuestsLine(string.format("%d. %s%s", (tStep.index or 0) + 1, tStep.text or "", strDone), kcrStep)
		if tStep.counts then
			self:QuestsLine("   " .. tStep.counts, kcrBody)
		end
		for _, strWait in ipairs(tStep.waiting or {}) do
			self:QuestsLine("   " .. strWait, tStep.blocked and kcrWarn or kcrBody)
		end
		if not tStep.done then
			for _, tUnit in ipairs(tStep.units or {}) do
				local crUnit = (tUnit.status == "no_spawn" or tUnit.status == "hidden") and kcrWarn or kcrBody
				self:QuestsLine("   - " .. (tUnit.text or ""), crUnit)
			end
		end
		for _, strDetail in ipairs(tStep.details or {}) do
			self:QuestsLine("   " .. strDetail, kcrNote)
		end
		self:QuestsStepActions(self.tWhy.quest_id, tStep.index, not tStep.done)
	end
	if tData.state == "not_taken" then
		self:QuestsStepActions(self.tWhy.quest_id, nil, true)
	end
	if tData.where and tData.where.label then
		self:QuestsLine("Where to go: " .. tData.where.label, kcrNote)
	end
	for _, tKnown in ipairs(tData.known or {}) do
		self:QuestsKnownLines(tKnown)
	end
	for _, strDetail in ipairs(tData.details or {}) do
		self:QuestsLine(strDetail, kcrNote)
	end
	if #(tData.objectives or {}) == 0 and #(tData.quest_lines or {}) == 0 then
		for _, strLine in ipairs(tReply.lines or {}) do
			self:QuestsLine(strLine, kcrBody)
		end
	end
end

function FieldKit:QuestsKnownLines(tKnown)
	local strSteps = ""
	if tKnown.objectives and #tKnown.objectives > 0 then
		local tNumbers = {}
		for i, nIndex in ipairs(tKnown.objectives) do
			tNumbers[i] = tostring(nIndex + 1)
		end
		strSteps = " (step " .. table.concat(tNumbers, ", ") .. ")"
	end
	self:QuestsLine("Known issue" .. strSteps .. ": " .. (tKnown.summary or ""), kcrWarn)
	if tKnown.workaround then
		self:QuestsLine("   What you can do: " .. tKnown.workaround, kcrBody)
	end
	if tKnown.gm_workaround then
		self:QuestsLine("   For Game Masters: " .. tKnown.gm_workaround, kcrNote)
	end
end

function FieldKit:QuestsClear()
	self.wndQuests:FindChild("AnswerList"):DestroyChildren()
end

function FieldKit:QuestsLine(strText, crText)
	local wndList = self.wndQuests:FindChild("AnswerList")
	local wndLine = Apollo.LoadForm(self.xmlDoc, "ResultLine", wndList, self)
	wndLine:SetAML(string.format('<P Font="CRB_InterfaceSmall" TextColor="%s">%s</P>', crText or kcrBody, FK.Escape(strText)))
	wndLine:SetHeightToContentHeight()
	wndList:ArrangeChildrenVert(0)
end

-- The buttons under a step (or under a quest not taken: report it, go to its giver).
function FieldKit:QuestsStepActions(nQuestId, nIndex, bTake)
	local wndList = self.wndQuests:FindChild("AnswerList")
	local wndRow = Apollo.LoadForm(self.xmlDoc, "StepActions", wndList, self)
	local tData = { quest_id = nQuestId, index = nIndex }
	for _, strName in ipairs({ "ReportStepBtn", "TakeStepBtn", "TeleportStepBtn" }) do
		wndRow:FindChild(strName):SetData(tData)
	end
	wndRow:FindChild("TakeStepBtn"):Show(bTake)
	wndRow:FindChild("TeleportStepBtn"):Show(bTake and (self.link:Allows("tp.quest") or self.link:Allows("tp.next")))
	wndList:ArrangeChildrenVert(0)
end

-----------------------------------------------------------------------------------------------
-- The page's buttons
-----------------------------------------------------------------------------------------------

function FieldKit:OnTabQuests()
	self.bPageChosen = true
	self:ShowPage("quests")
end

function FieldKit:OnQuestsWhyTarget()
	self:QuestsWhyTarget()
end

-- Why about the current target (also from the target's right-click menu and /fk why).
function FieldKit:QuestsWhyTarget()
	self:Open("quests")
	self:QuestsClear()
	local unitTarget = GameLib.GetTargetUnit()
	if not unitTarget or not unitTarget:IsValid() then
		self:QuestsLine("Target a creature or an object first.", kcrWarn)
		return
	end
	self:QuestsLine("Asking about " .. (unitTarget:GetName() or "your target") .. "...", kcrNote)
	self:RequestLoading(self.wndQuests:FindChild("AnswerLoading"), nil, "why.target", {}, function(tReply)
		self:QuestsClear()
		if not tReply.ok then
			self:QuestsLine((tReply.error and tReply.error.message) or "The server could not answer.", kcrBad)
			return
		end
		for _, strLine in ipairs(tReply.lines or {}) do
			self:QuestsLine(strLine, kcrBody)
		end
		for _, strDetail in ipairs((tReply.data and tReply.data.details) or {}) do
			self:QuestsLine(strDetail, kcrNote)
		end
	end)
end

function FieldKit:OnQuestsKnown()
	local tIds = {}
	for _, tQuest in ipairs(self:TesterQuestsInLog()) do
		tIds[#tIds + 1] = tQuest.id
	end
	self:QuestsClear()
	self:RequestLoading(self.wndQuests:FindChild("AnswerLoading"), nil, "known.quests", { quest_ids = FK.Take(tIds, 40) }, function(tReply)
		self:QuestsClear()
		if not tReply.ok then
			self:QuestsLine((tReply.error and tReply.error.message) or "The server could not answer.", kcrBad)
			return
		end
		local tIssues = (tReply.data and tReply.data.issues) or {}
		self:TrackerRememberKnown(tIds, tIssues)
		if #tIssues == 0 then
			self:QuestsLine("We know of no problem in your quests. If something does not work, pick the quest above.", kcrBody)
		end
		for _, strLine in ipairs(tReply.lines or {}) do
			self:QuestsLine(strLine, kcrWarn)
		end
	end)
end

function FieldKit:OnQuestsDetails()
	if self.tWhy and self.tWhy.quest_id then
		self:QuestsAsk(self.tWhy.quest_id, self.tWhy.title, self.tWhy.index)
	end
end

function FieldKit:OnStepReport(wndHandler, wndControl)
	local tData = wndControl:GetData() or {}
	local tWhy = self.tWhy or {}
	self:WizardFromQuest(tData.quest_id, tWhy.title, tData.index, tWhy.answer)
end

function FieldKit:OnStepTake(wndHandler, wndControl)
	local tData = wndControl:GetData() or {}
	self:TakeMeThere(tData.quest_id, tData.index)
end

function FieldKit:OnStepTeleport(wndHandler, wndControl)
	local tData = wndControl:GetData() or {}
	self:TeleportThere(tData.quest_id, tData.index)
end

-----------------------------------------------------------------------------------------------
-- Take me there: a map pin and the direction arrow (everyone); Teleport there (Game Masters)
-----------------------------------------------------------------------------------------------

-- Ask the server where the quest's giver or step is, then pin it and point the arrow at it.
function FieldKit:TakeMeThere(nQuestId, nIndex, fnDone)
	self:RequestLoading(self.wndQuests:FindChild("AnswerLoading"), nil, "quest.where", { quest_id = nQuestId, objective = nIndex }, function(tReply)
		local strText
		if tReply.ok then
			local tPlace = tReply.data or {}
			strText = self:PinPlace(tPlace)
			self.tLastPlace = tPlace
		else
			strText = (tReply.error and tReply.error.message) or "The server does not know a place for that."
		end
		self:QuestsLine(strText, tReply.ok and kcrNote or kcrBad)
		if fnDone then
			fnDone(tReply, strText)
		end
	end)
end

-- The same from a quest's menu, where the page may be closed: the map opens at the pin, and only a place
-- that cannot be shown opens the page, to say so.
function FieldKit:ShowMeWhere(nQuestId)
	self:TakeMeThere(nQuestId, nil, function(tReply, strText)
		if not tReply.ok or not self.bPinned then
			self:Open("quests")
			self:QuestsClear()
			self:QuestsLine(strText, kcrBad)
		end
	end)
end

-- The client's own navigation point (the map pin), its arrow, and the map opened at it. It
-- replaces a pin you set yourself.
function FieldKit:PinPlace(tPlace)
	self.bPinned = false
	local tPos = tPlace.position
	if type(tPos) ~= "table" then
		return "The server sent no position."
	end
	local bSet = pcall(GameLib.SetNavPoint, { x = tPos.x, y = tPos.y, z = tPos.z }, tPlace.map_zone_id or 0)
	if not bSet then
		return "The game would not set a map pin there: " .. (tPlace.label or "?")
	end
	self.bPinned = true
	pcall(GameLib.ShowNavPointHintArrow)
	if tPlace.map_zone_id then
		Event_FireGenericEvent("ContentFinder_OpenMapToNavPoint", tPlace.map_zone_id)
	end
	if tPlace.here == false then
		return "Pinned on your map (in another world): " .. (tPlace.label or "?")
	end
	return "Pinned on your map, follow the arrow: " .. (tPlace.label or "?")
end

-- Game Masters: the teleport the server offered (it checks the permission again).
function FieldKit:TeleportThere(nQuestId, nIndex)
	self:RequestLoading(self.wndQuests:FindChild("AnswerLoading"), nil, "quest.where", { quest_id = nQuestId, objective = nIndex }, function(tReply)
		if not tReply.ok then
			self:QuestsLine((tReply.error and tReply.error.message) or "No place known.", kcrBad)
			return
		end
		local tPlace = tReply.data or {}
		if not tPlace.teleport then
			self:QuestsLine("Teleporting needs a Game Master's permission. The map pin works for everyone.", kcrWarn)
			return
		end
		local strOp = tPlace.teleport_op == "tp.next" and "tp.next" or "tp.quest"
		self:RequestLoading(self.wndQuests:FindChild("AnswerLoading"), nil, strOp, { quest_id = nQuestId }, function(tGo)
			if tGo.ok then
				self:QuestsLine((tGo.lines and tGo.lines[1]) or "On your way.", kcrNote)
			else
				self:QuestsLine((tGo.error and tGo.error.message) or "The teleport was refused.", kcrBad)
			end
		end)
	end)
end
