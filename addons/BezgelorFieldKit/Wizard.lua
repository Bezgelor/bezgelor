-----------------------------------------------------------------------------------------------
-- Bezgelor Field Kit: the bug report wizard, for every player.
--
-- The same report as typing /c bug, in a few clicks: what it is about, the details the game can
-- fill in (your quest, your target, the ability you used), your own words, a last look, send.
-- The server answers with the report's number, and tells you later when its status changes.
-- When the server does not answer the Field Kit, the report goes through the game's own Report a
-- Bug message instead (the server files that too, without a number to show here).
-----------------------------------------------------------------------------------------------

require "Window"
require "GameLib"
require "QuestLib"

local FK = FieldKitCore
local FieldKit = FK.Addon

local ktSteps = { "AreaStep", "DetailStep", "DescribeStep", "ReviewStep", "DoneStep" }
local ktTitles = {
	AreaStep = "What is it about?",
	DetailStep = "The details",
	DescribeStep = "What happened?",
	ReviewStep = "Ready to send",
	DoneStep = "Thank you!",
}
local ktHints = {
	AreaStep = "Pick the part of the game the problem is in.",
	DetailStep = "We filled in what the game knows. Change anything that is wrong.",
	DescribeStep = "In your own words: what you did, what you expected, what happened instead.",
	ReviewStep = "This is what the developers will see, with where you are and what you were doing.",
	DoneStep = "",
}
-- Areas whose details step has something to ask.
local ktDetailAreas = { quest = true, combat = true, npc = true, challenge = true }

local function serverAreas(self)
	local tHello = self.link and self.link:Hello()
	return tHello and tHello.bug and tHello.bug.areas
end

local function areas(self)
	return serverAreas(self) or FK.DefaultAreas
end

-- A player can start a challenge report before an older server sends its list of areas.
local function fallbackReason(self)
	if not self.link:IsOnline() then
		return "The Field Kit is not connected"
	end
	if self.tBug.area == "challenge" then
		for _, tArea in ipairs(serverAreas(self) or {}) do
			if tArea.id == "challenge" then return nil end
		end
		return "This server does not offer challenge reports"
	end
end

local function issues(self)
	local tHello = self.link and self.link:Hello()
	return (tHello and tHello.bug and tHello.bug.issues) or FK.DefaultIssues
end

local function maxDescription(self)
	local tHello = self.link and self.link:Hello()
	return (tHello and tHello.bug and tHello.bug.max_description) or 500
end

local function labelOf(tList, strId)
	for _, tEntry in ipairs(tList) do
		if tEntry.id == strId then
			return tEntry.label
		end
	end
	return strId
end

function FieldKit:WizardInit()
	local wndDescription = self.wndBug:FindChild("Description")
	wndDescription:SetMaxTextLength(maxDescription(self))
	self:WizardReset()
end

function FieldKit:WizardReset()
	self:WizardStopPicking()
	self.tBug = { step = "AreaStep" }
	self.wndBug:FindChild("Description"):SetText("")
	self.wndBug:FindChild("ReportList"):DestroyChildren()
	self:WizardShow("AreaStep")
end

function FieldKit:WizardOnStatus(strState)
	local bOnline = strState == "online"
	local wndNote = self.wndBug:FindChild("OfflineNote")
	wndNote:Show(strState == "offline" or strState == "outdated")
	if bOnline then
		self:RetestOnHello(self.link:Hello())
	else
		self.wndBug:FindChild("RetestBanner"):Show(false)
	end
	local wndMine = self.wndBug:FindChild("MyReportsBtn")
	wndMine:Enable(bOnline)
	wndMine:SetTooltip(bOnline and "Typed: /c bug status" or "Waiting for the server: your reports show here once connected.")
	if self.tBug and self.tBug.step == "AreaStep" then
		self:WizardDrawAreas()
	elseif self.tBug and self.tBug.step == "DetailStep" and bOnline and self.tBug.area == "challenge" then
		self:WizardFetchContext()
	end
end

-----------------------------------------------------------------------------------------------
-- Moving between the steps
-----------------------------------------------------------------------------------------------

function FieldKit:WizardShow(strStep)
	self.tBug.step = strStep
	for _, strName in ipairs(ktSteps) do
		self.wndBug:FindChild(strName):Show(strName == strStep)
	end

	local nIndex = ({ AreaStep = 1, DetailStep = 2, DescribeStep = 3, ReviewStep = 4 })[strStep]
	local strCount = nIndex and string.format("Step %d of 4: ", nIndex) or ""
	self.wndBug:FindChild("StepTitle"):SetText(strCount .. ktTitles[strStep])
	local strHint = ktHints[strStep]
	if self.tBug.area == "challenge" then
		if strStep == "DetailStep" then
			strHint = "Pick a Challenge or press Next to describe it without choosing one."
		elseif strStep == "DescribeStep" and not self.tBug.challenge then
			strHint = "Describe what happened. Include the Challenge name and zone if you know them."
		end
	end
	self.wndBug:FindChild("StepHint"):SetText(strHint)

	local wndBack = self.wndBug:FindChild("BackBtn")
	local wndNext = self.wndBug:FindChild("NextBtn")
	wndBack:Show(strStep ~= "AreaStep" and strStep ~= "DoneStep")
	wndNext:Show(strStep ~= "DoneStep")
	wndNext:SetText(strStep == "ReviewStep" and "Send" or "Next")
	if self.link then
		self:RetestShowBanner()
	end

	if strStep == "AreaStep" then
		self:WizardDrawAreas()
	elseif strStep == "DetailStep" then
		self:WizardDrawDetails()
		self:WizardFetchContext()
	elseif strStep == "DescribeStep" then
		self:OnDescriptionChanged()
		self.wndBug:FindChild("Description"):SetFocus()
	elseif strStep == "ReviewStep" then
		self:WizardDrawReview()
	end
	self:WizardUpdateNext()
end

function FieldKit:WizardUpdateNext()
	local tBug = self.tBug
	local bReady = true
	if tBug.step == "AreaStep" then
		bReady = tBug.area ~= nil
	elseif tBug.step == "DescribeStep" then
		local strText = self.wndBug:FindChild("Description"):GetText() or ""
		bReady = strText:match("%S") ~= nil or tBug.quest ~= nil or tBug.issue ~= nil
	elseif tBug.step == "ReviewStep" then
		bReady = not tBug.bSending
	end
	self.wndBug:FindChild("NextBtn"):Enable(bReady)
end

function FieldKit:OnWizardNext()
	local strStep = self.tBug.step
	if strStep == "AreaStep" then
		self:WizardShow(ktDetailAreas[self.tBug.area] and "DetailStep" or "DescribeStep")
	elseif strStep == "DetailStep" then
		self:WizardStopPicking()
		self:WizardShow("DescribeStep")
	elseif strStep == "DescribeStep" then
		self.tBug.description = self.wndBug:FindChild("Description"):GetText() or ""
		self:WizardShow("ReviewStep")
	elseif strStep == "ReviewStep" then
		self:WizardSend()
	end
end

function FieldKit:OnWizardBack()
	local strStep = self.tBug.step
	self:WizardStopPicking()
	if strStep == "DetailStep" then
		self:WizardShow("AreaStep")
	elseif strStep == "DescribeStep" then
		self.tBug.description = self.wndBug:FindChild("Description"):GetText() or ""
		self:WizardShow(ktDetailAreas[self.tBug.area] and "DetailStep" or "AreaStep")
	elseif strStep == "ReviewStep" then
		self:WizardShow("DescribeStep")
	end
end

function FieldKit:OnNewReport()
	self:WizardReset()
end

-- "Report a problem" from the quest tracker or the Quests page: the wizard with the quest, the
-- step (nIndex, 0-based, or nil for the whole quest), the server's why answer and your target
-- filled in, so only your words are left. A step goes straight to the words; the whole quest
-- asks what went wrong first. The server files its own why answer with the report.
function FieldKit:WizardFromQuest(nQuestId, strTitle, nIndex, tWhyLines)
	self:WizardReset()
	local tBug = self.tBug
	tBug.area = "quest"
	tBug.quest = { id = nQuestId, title = strTitle }
	tBug.objective = nIndex
	tBug.origin = "tracker"
	tBug.issue = nIndex and "didnt_count" or nil
	tBug.why = tWhyLines
	self:WizardUseTarget(true)
	self:Open("bug")
	self:WizardShow(nIndex and "DescribeStep" or "DetailStep")

	if not tWhyLines and self.link:IsOnline() then
		self.link:Request("why.quest", { quest_id = nQuestId, objective = nIndex }, function(tReply)
			if tReply.ok and self.tBug == tBug and tBug.quest and tBug.quest.id == nQuestId and tBug.objective == nIndex then
				tBug.why = tReply.lines
			end
		end)
	end
end

-----------------------------------------------------------------------------------------------
-- Lists (one choice per group)
-----------------------------------------------------------------------------------------------

function FieldKit:WizardAddItem(wndList, strText, tData, bChecked)
	local wndItem = Apollo.LoadForm(self.xmlDoc, "ListItem", wndList, self)
	FK.SetItemText(wndItem, strText)
	wndItem:SetData(tData)
	wndItem:SetCheck(bChecked == true)
	return wndItem
end

function FieldKit:WizardAddHeader(wndList, strText)
	local wndHeader = Apollo.LoadForm(self.xmlDoc, "SectionHeader", wndList, self)
	wndHeader:SetText(strText)
	return wndHeader
end

function FieldKit:WizardOnListItem(wndControl, tData)
	local tBug = self.tBug
	-- One choice per group: uncheck the others, keep this one checked.
	for _, wndSibling in ipairs(wndControl:GetParent():GetChildren()) do
		local tOther = wndSibling:GetData()
		if wndSibling ~= wndControl and type(tOther) == "table" and tOther.kind == tData.kind then
			wndSibling:SetCheck(false)
		end
	end
	wndControl:SetCheck(true)

	if tData.kind == "area" then
		if tBug.area ~= tData.id then
			tBug.quest, tBug.issue, tBug.ability = nil, nil, nil
			tBug.challenge, tBug.context, tBug.contextRequest = nil, nil, nil
			tBug.objective, tBug.origin, tBug.why = nil, nil, nil
			if tData.id == "challenge" then
				tBug.unit = nil
			end
		end
		tBug.area = tData.id
	elseif tData.kind == "quest" then
		if not tBug.quest or tBug.quest.id ~= tData.id then
			-- Another quest: the step and the answer were about the one before.
			tBug.objective, tBug.why = nil, nil
		end
		tBug.quest = tData.id and { id = tData.id, title = tData.title } or nil
	elseif tData.kind == "challenge" then
		tBug.challenge = tData.id and tData or nil
	elseif tData.kind == "issue" then
		tBug.issue = tData.id
	elseif tData.kind == "ability" then
		tBug.ability = tData.id and { id = tData.id, name = tData.name } or nil
	end
	self:WizardUpdateNext()
end

function FieldKit:WizardDrawAreas()
	local wndList = self.wndBug:FindChild("AreaList")
	wndList:DestroyChildren()
	for _, tArea in ipairs(areas(self)) do
		self:WizardAddItem(wndList, tArea.label, { kind = "area", id = tArea.id }, self.tBug.area == tArea.id)
	end
	wndList:ArrangeChildrenVert(0)
end

-----------------------------------------------------------------------------------------------
-- The details step: quest and problem, challenge, ability, creature
-----------------------------------------------------------------------------------------------

-- The tracked quests first, then the rest of the log (the client knows these without asking).
function FieldKit:WizardQuestsFromLog()
	local tQuests = self:TesterQuestsInLog()
	if not self.tBug.quest and tQuests[1] and tQuests[1].tracked then
		self.tBug.quest = { id = tQuests[1].id, title = tQuests[1].title }
	end
	return tQuests
end

local function challengeName(tChallenge)
	return (tChallenge.title or "Challenge") .. " (#" .. tChallenge.id .. ")"
end

function FieldKit:WizardDrawDetails()
	local tBug = self.tBug
	local tContext = tBug.context or {}
	local wndList = self.wndBug:FindChild("DetailList")
	wndList:DestroyChildren()

	if tBug.area == "quest" then
		self:WizardAddHeader(wndList, "Which quest?")
		local tSeen = {}
		for _, tQuest in ipairs(self:WizardQuestsFromLog()) do
			tSeen[tQuest.id] = true
			self:WizardAddItem(wndList, tQuest.title or ("Quest " .. tQuest.id), { kind = "quest", id = tQuest.id, title = tQuest.title },
				tBug.quest and tBug.quest.id == tQuest.id)
		end
		for _, tQuest in ipairs(tContext.quests or {}) do
			if not tSeen[tQuest.id] then
				self:WizardAddItem(wndList, tQuest.title or ("Quest " .. tQuest.id), { kind = "quest", id = tQuest.id, title = tQuest.title },
					tBug.quest and tBug.quest.id == tQuest.id)
			end
		end
		self:WizardAddItem(wndList, "None of these", { kind = "quest" }, tBug.quest == nil)

		self:WizardAddHeader(wndList, "What went wrong?")
		for _, tIssue in ipairs(issues(self)) do
			self:WizardAddItem(wndList, tIssue.label, { kind = "issue", id = tIssue.id }, tBug.issue == tIssue.id)
		end
	elseif tBug.area == "challenge" then
		self:WizardAddHeader(wndList, "Which challenge? (optional)")
		local bListed = false
		for _, tChallenge in ipairs(tContext.challenges or {}) do
			local bSelected = tBug.challenge and tBug.challenge.id == tChallenge.id
			local strText = challengeName(tChallenge) .. (tChallenge.active and " (active)" or "")
			self:WizardAddItem(wndList, strText, { kind = "challenge", id = tChallenge.id, title = tChallenge.title }, bSelected)
			bListed = bListed or bSelected
		end
		-- Going back after the timer ran out must still show the player's choice.
		if tBug.challenge and not bListed then
			self:WizardAddItem(wndList, challengeName(tBug.challenge), tBug.challenge, true)
		end
		self:WizardAddItem(wndList, "Not listed or unsure. I'll describe it.", { kind = "challenge" }, tBug.challenge == nil)
	elseif tBug.area == "combat" then
		self:WizardAddHeader(wndList, "Which ability? (the ones you used last)")
		local tAbilities = tContext.abilities or {}
		if #tAbilities == 0 then
			self:WizardAddHeader(wndList, "None used in the last few minutes.")
		end
		for _, tAbility in ipairs(tAbilities) do
			self:WizardAddItem(wndList, tAbility.name or ("Ability " .. tAbility.id), { kind = "ability", id = tAbility.id, name = tAbility.name },
				tBug.ability and tBug.ability.id == tAbility.id)
		end
		self:WizardAddItem(wndList, "None of these", { kind = "ability" }, tBug.ability == nil)
	end
	wndList:ArrangeChildrenVert(0)

	local bTarget = tBug.area == "combat" or tBug.area == "npc"
	self.wndBug:FindChild("TargetRow"):Show(bTarget)
	if bTarget and not tBug.unit then
		self:WizardUseTarget(true)
	end
	self:WizardDrawTarget()
end

-- Ask the server what /c bug would offer (quests, challenges, recent abilities, target).
function FieldKit:WizardFetchContext()
	if fallbackReason(self) then
		return
	end
	local tBug = self.tBug
	local tArgs = tBug.area == "challenge" and { area = "challenge" } or {}
	-- Each visit gets its own request. A late reply after Back must not replace the current list.
	tBug.contextRequest = tArgs
	self.link:Request("bug.context", tArgs, function(tReply)
		if tReply.ok and self.tBug == tBug and tBug.step == "DetailStep" and tBug.contextRequest == tArgs then
			tBug.context = tReply.data
			self:WizardDrawDetails()
		end
	end)
end

function FieldKit:WizardDrawTarget()
	local unit = self.tBug.unit
	local strText
	if self.bPicking then
		strText = "Click a creature or character in the world..."
	elseif unit then
		strText = "About: " .. (unit.name or "?")
	else
		strText = "No creature picked."
	end
	self.wndBug:FindChild("TargetText"):SetText(strText)
	self.wndBug:FindChild("PickBtn"):SetText(self.bPicking and "Stop picking" or "Pick in the world")
end

-- Take the current target as the creature the report is about.
function FieldKit:WizardUseTarget(bQuiet)
	local unitTarget = GameLib.GetTargetUnit()
	if unitTarget and unitTarget:IsValid() then
		self.tBug.unit = { id = unitTarget:GetId(), name = unitTarget:GetName(), object = unitTarget }
	elseif not bQuiet then
		self.tBug.unit = nil
	end
	self:WizardDrawTarget()
end

function FieldKit:OnUseTarget()
	self:WizardUseTarget(false)
end

function FieldKit:OnClearTarget()
	self.tBug.unit = nil
	self:WizardDrawTarget()
end

function FieldKit:OnPickInWorld()
	self.bPicking = not self.bPicking
	self:WizardDrawTarget()
end

function FieldKit:WizardStopPicking()
	if self.bPicking then
		self.bPicking = false
		if self.tBug then
			self:WizardDrawTarget()
		end
	end
end

-- GameClickUnit: the next unit clicked while picking is the one the report is about.
function FieldKit:OnGameClickUnit(unitClicked)
	if not self.bPicking or not unitClicked then
		return
	end
	self.bPicking = false
	self.tBug.unit = { id = unitClicked:GetId(), name = unitClicked:GetName(), object = unitClicked }
	self:WizardDrawTarget()
end

-----------------------------------------------------------------------------------------------
-- Describe and review
-----------------------------------------------------------------------------------------------

function FieldKit:OnDescriptionChanged()
	local strText = self.wndBug:FindChild("Description"):GetText() or ""
	local nMax = maxDescription(self)
	self.wndBug:FindChild("CharCount"):SetText(string.format("%d / %d", Apollo.StringLength(strText), nMax))
	self:WizardUpdateNext()
end

function FieldKit:WizardSummary()
	local tBug = self.tBug
	local tLines = { "About: " .. labelOf(areas(self), tBug.area) }
	if tBug.quest then
		tLines[#tLines + 1] = "Quest: " .. (tBug.quest.title or ("quest " .. tBug.quest.id))
	end
	if tBug.challenge then
		tLines[#tLines + 1] = "Challenge: " .. challengeName(tBug.challenge)
	end
	if tBug.objective then
		tLines[#tLines + 1] = "Step: " .. (tBug.objective + 1)
	end
	if tBug.issue then
		tLines[#tLines + 1] = "Problem: " .. labelOf(issues(self), tBug.issue)
	end
	if tBug.ability then
		tLines[#tLines + 1] = "Ability: " .. (tBug.ability.name or tostring(tBug.ability.id))
	end
	if tBug.unit and (tBug.area == "combat" or tBug.area == "npc" or tBug.origin) then
		tLines[#tLines + 1] = (tBug.origin and "Your target: " or "Creature: ") .. (tBug.unit.name or "?")
	end
	local strWords = tBug.description or ""
	tLines[#tLines + 1] = ""
	tLines[#tLines + 1] = strWords:match("%S") and ('"' .. strWords .. '"') or "(no words of your own)"
	if type(tBug.why) == "table" and #tBug.why > 0 then
		tLines[#tLines + 1] = ""
		tLines[#tLines + 1] = "What the server says about it (sent with the report):"
		for i = 1, math.min(#tBug.why, 4) do
			tLines[#tLines + 1] = tBug.why[i]
		end
	end
	return tLines
end

function FieldKit:WizardDrawReview()
	local tLines = self:WizardSummary()
	local strReason = fallbackReason(self)
	if strReason then
		tLines[#tLines + 1] = ""
		tLines[#tLines + 1] = strReason .. ", so this goes through the game's own Report a Bug message."
	end
	self.wndBug:FindChild("ReviewText"):SetText(table.concat(tLines, "\n"))
end

-----------------------------------------------------------------------------------------------
-- Sending
-----------------------------------------------------------------------------------------------

function FieldKit:WizardSend()
	local tBug = self.tBug
	if fallbackReason(self) then
		self:WizardSendFallback()
		return
	end

	tBug.bSending = true
	self:WizardUpdateNext()
	local tArgs = {
		area = tBug.area,
		issue = tBug.issue,
		quest_id = tBug.quest and tBug.quest.id or nil,
		challenge_id = tBug.challenge and tBug.challenge.id or nil,
		ability_id = tBug.ability and tBug.ability.id or nil,
		unit_id = (tBug.unit and (tBug.area == "combat" or tBug.area == "npc" or tBug.origin)) and tBug.unit.id or nil,
		description = tBug.description or "",
		objective = tBug.quest and tBug.objective or nil,
		origin = tBug.origin,
	}
	self:RequestLoading(self.wndBug:FindChild("SendLine"), "Sending your report", "bug.submit", tArgs, function(tReply)
		tBug.bSending = false
		if tReply.ok then
			self:WizardDone(string.format("Your report was sent. Its number is %s. The developers will read it, and we will send you an in-game mail when we have looked at it.",
				tostring(tReply.data and tReply.data.report_id or "?")))
		else
			local tError = tReply.error or {}
			local strText = tError.message or "The report could not be sent."
			if tError.code == "rate_limited" and tError.retry_after then
				strText = strText .. string.format(" (You can send it in %d seconds; your report is kept here.)", tError.retry_after)
			end
			self.wndBug:FindChild("ReviewText"):SetText(table.concat(self:WizardSummary(), "\n") .. "\n\n" .. strText)
			self:WizardUpdateNext()
		end
	end)
end

-- Lua 5.1 string indices count bytes. Cut at the start of the first unwanted UTF-8 character.
local function firstCharacters(strText, nMax)
	for i in strText:gmatch("()[^\128-\191]") do
		if nMax == 0 then return strText:sub(1, i - 1) end
		nMax = nMax - 1
	end
	return strText
end

-- The server cannot take this Field Kit report: send the client's own report (GameLib.ReportBug),
-- which the server files as a report too, from the client's window.
function FieldKit:WizardSendFallback()
	local tBug = self.tBug
	local strText = tBug.description or ""
	if tBug.area == "challenge" then
		-- The native report has only a quest id. Put the challenge first so it survives the text limit.
		local strId = tBug.challenge and (" #" .. tBug.challenge.id) or ""
		strText = "[Challenge" .. strId .. "] " .. strText
	end
	local tExtra = {}
	if tBug.issue then
		tExtra[#tExtra + 1] = labelOf(issues(self), tBug.issue)
	end
	if tBug.ability then
		tExtra[#tExtra + 1] = "ability " .. (tBug.ability.name or tostring(tBug.ability.id))
	end
	if #tExtra > 0 then
		strText = strText .. " [" .. table.concat(tExtra, "; ") .. "]"
	end
	strText = firstCharacters(strText, maxDescription(self))

	local unit = tBug.unit and tBug.unit.object
	if unit and not unit:IsValid() then
		unit = nil
	end
	GameLib.ReportBug(FK.FallbackSubcategory[tBug.area] or 37, unit, tBug.quest and tBug.quest.id or 0, strText)
	self:WizardDone("Sent through the game's own Report a Bug message. The server answers that one in chat with your report's number.")
end

function FieldKit:WizardDone(strText)
	self:WizardShow("DoneStep")
	self.wndBug:FindChild("DoneText"):SetText(strText)
end

-----------------------------------------------------------------------------------------------
-- Your reports and their news
-----------------------------------------------------------------------------------------------

-- The words of a report row, in plain language, one paragraph each, so the player can recall what
-- they reported: the heading (the target: quest, creature or ability; else the category), what they
-- wrote, the filing date, the status and the staff reply. The words are whole: the row's text window
-- wraps each paragraph to its own width (a text wrapped here by a measured width breaks in the wrong
-- place when the window is narrower than measured). The tooltip has the report number and the
-- longer words. A bead (a tester's retest item) has no description or date: its heading is its name
-- and its note is labelled. Returns the paragraphs and the tooltip.
function FK.ReportRowText(tEntry)
	local tLines, tTip = {}, {}
	local bBead = tEntry.kind == "bead"

	local function add(strText)
		tLines[#tLines + 1] = strText
	end

	if tEntry.report_id then
		tTip[#tTip + 1] = "Report " .. tostring(tEntry.report_id)
	end
	local strHead = bBead and tEntry.about or (tEntry.target or tEntry.category or tEntry.about)
	if strHead and strHead:match("%S") then
		add(strHead)
	else
		add("Report " .. tostring(tEntry.report_id or "?"))
	end

	if not bBead then
		local strWrote = tEntry.description and ('You wrote: "' .. tEntry.description .. '"') or "You wrote: (no description)"
		add(strWrote)
		if tEntry.description then
			tTip[#tTip + 1] = strWrote
		end
		if tEntry.filed and tEntry.filed:match("%S") then
			add("Filed " .. tEntry.filed)
		end
	end

	local strStatus = tEntry.status_text or ""
	if strStatus:match("%S") then
		add(strStatus:sub(1, 1):upper() .. strStatus:sub(2))
	end

	if tEntry.note and tEntry.note:match("%S") then
		local strLabel = bBead and "Note: " or "We said: "
		add(strLabel .. tEntry.note)
		tTip[#tTip + 1] = strLabel .. tEntry.note
	end
	return tLines, table.concat(tTip, "\n")
end

-- The width a row's words wrap to: the list's width less the row's side insets, or a fallback when the
-- client has not measured the list yet.
local kRowInset, kRowFallbackWidth = 12, 420
function FK.RowTextWidth(wndList)
	local nWidth = wndList and wndList:GetWidth() or 0
	if nWidth <= 0 then
		nWidth = kRowFallbackWidth
	end
	return nWidth - kRowInset
end

-- Fills a row's text window with a report's words (FK.ReportRowText) and the row's tooltip. The
-- caller lays the row out (FK.LayoutRow), since the buttons under the words differ by form.
function FK.FillReportRow(wndRow, wndText, tEntry, nWidth)
	local tLines, strTip = FK.ReportRowText(tEntry)
	FK.SetRowText(wndText, tLines)
	wndRow:SetTooltip(strTip)
end

function FieldKit:WizardAddReportLine(strText, strTip)
	local wndList = self.wndBug:FindChild("ReportList")
	local wndLine = Apollo.LoadForm(self.xmlDoc, "ResultLine", wndList, self)
	wndLine:SetAML(string.format('<P Font="CRB_InterfaceSmall" TextColor="ffd7d7d7">%s</P>', FK.Escape(strText)))
	wndLine:SetHeightToContentHeight()
	if strTip then
		wndLine:SetTooltip(strTip)
	end
	wndList:ArrangeChildrenVert(0)
end

function FieldKit:OnMyReports()
	self:RequestLoading(self.wndBug:FindChild("ReportLoading"), nil, "bug.status", {}, function(tReply)
		self.wndBug:FindChild("ReportList"):DestroyChildren()
		if not tReply.ok then
			self:WizardAddReportLine((tReply.error and tReply.error.message) or "Could not get your reports.")
			return
		end
		local tReports = (tReply.data and tReply.data.reports) or {}
		if #tReports == 0 then
			self:WizardAddReportLine("No reports in your list.")
		end
		-- One row per report, with its words (FK.ReportRowText); a fixed one to check gets its answers
		-- here too, and the retest queue below fills in the rest for the same row.
		local wndList = self.wndBug:FindChild("ReportList")
		self.tListedRows = {}
		for _, tReport in ipairs(tReports) do
			local tEntry = {
				kind = "report",
				report_id = tReport.id,
				quest_id = tReport.quest_id,
				about = tReport.summary,
				target = tReport.target,
				category = tReport.category,
				description = tReport.description,
				filed = tReport.filed,
				note = tReport.note,
				status_text = tReport.status_text or tReport.status,
				state = tReport.retest,
				withdrawable = tReport.withdrawable,
			}
			local wndRow = Apollo.LoadForm(self.xmlDoc, "RetestActions", wndList, self)
			FK.FillReportRow(wndRow, wndRow:FindChild("RetestHead"), tEntry, FK.RowTextWidth(wndList))
			self.tListedRows[tReport.id] = wndRow
			self:RetestRowButtons(wndRow, tEntry, false)
		end
		-- The fixed ones to check (and, for testers, the retest beads), with their buttons.
		self:RetestReload()
	end)
	if self.tBug.step ~= "DoneStep" then
		self:WizardDone("Your latest reports:")
	end
end

-- A push: one of your reports changed status (a fix to check also raises the banner).
function FieldKit:WizardOnStatusPush(tData)
	self:RetestOnStatusPush(tData)
	local strText = string.format("News: report %s is now %s.", tostring(tData.report_id or "?"), tData.status_text or tData.status or "?")
	if self.tBug.step == "DoneStep" then
		self:WizardAddReportLine(strText)
	end
	if self.wndMain:FindChild("Results") then
		self:AddResult("info", strText)
	end
end
