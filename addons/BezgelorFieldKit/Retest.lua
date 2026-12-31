-----------------------------------------------------------------------------------------------
-- Bezgelor Field Kit: reported, fixed, confirmed (the retest queue).
--
-- When a bug you reported is fixed and the fix is in the server, "My reports" lists it as
-- "fixed, please check it" with:
--   * Take me there: a map pin and the direction arrow to the quest (Game Masters also get
--     Teleport there, which the server allows only to them);
--   * Works now: closes the report (/c bug confirm <n>); a thank-you mail follows;
--   * Still broken: reopens it with your words (/c bug reopen <n> <words>).
-- A report still open has Delete, which takes it off your list (/c bug withdraw <n>): the first press
-- asks, the second does it.
-- Testers also see the beads marked for a retest, each with "Set it up" (the quest setup that
-- resets the quest, raises the level, gives it and goes to its giver).
-----------------------------------------------------------------------------------------------

require "Window"

local FK = FieldKitCore
local FieldKit = FK.Addon

function FieldKit:RetestInit()
	self.nRetestWaiting = 0
end

-- The hello said how many fixed reports wait for this account's check.
function FieldKit:RetestOnHello(tHello)
	self:RetestSetWaiting((tHello and tHello.retest_waiting) or 0)
end

-- How many wait; a quiet alert on the Interface Menu entry when there are more than before.
function FieldKit:RetestSetWaiting(nWaiting)
	local nBefore = self.nRetestWaiting or 0
	self.nRetestWaiting = nWaiting
	local wndBanner = self.wndBug:FindChild("RetestBanner")
	if nWaiting > 0 then
		wndBanner:SetText(nWaiting == 1 and "A problem you reported is fixed: please check it"
			or string.format("%d problems you reported are fixed: please check them", nWaiting))
	end
	if nWaiting > nBefore then
		Event_FireGenericEvent("InterfaceMenuList_AlertAddOn", FK.Config.DisplayName, { true, "A problem you reported is fixed.", nWaiting })
	end
	self:RetestShowBanner()
end

-- The banner sits above the wizard's buttons; the report list has the room on the last page.
function FieldKit:RetestShowBanner()
	local bShow = (self.nRetestWaiting or 0) > 0 and self.link:IsOnline() and not (self.tBug and self.tBug.step == "DoneStep")
	self.wndBug:FindChild("RetestBanner"):Show(bShow)
end

-- A push: a report's status changed. A fix to check raises the count.
function FieldKit:RetestOnStatusPush(tData)
	if tData.retest == "check" then
		self:RetestSetWaiting((self.nRetestWaiting or 0) + 1)
	end
end

-----------------------------------------------------------------------------------------------
-- My reports: the list, and the queue under it
-----------------------------------------------------------------------------------------------

-- A retest row's lines, top to bottom (RetestActions in FieldKit.xml): the words, the question Delete
-- asks, the buttons, the note box (shown while Still broken is being answered), Teleport there.
local function retestRowLines(wndRow)
	return {
		{ wnds = { wndRow:FindChild("RetestHead") } },
		{ wnds = { wndRow:FindChild("DeleteAsk") } },
		{ wnds = { wndRow:FindChild("TakeBtn"), wndRow:FindChild("WorksBtn"), wndRow:FindChild("BrokenBtn"), wndRow:FindChild("SetupBtn"),
			wndRow:FindChild("DeleteBtn"), wndRow:FindChild("KeepBtn") } },
		{ wnds = { wndRow:FindChild("NoteBox") } },
		{ wnds = { wndRow:FindChild("TeleportBtn") } },
	}
end

-- A row's buttons for an entry: Take me there for a quest; Works now and Still broken for a fixed
-- report to check; Set it up and Teleport there for a tester (the server sends the setup and
-- allows the teleport); Delete for a report the server says can be withdrawn, when it knows how (an
-- older server does not). The row is laid out again, so a button that is not shown takes no room.
function FieldKit:RetestRowButtons(wndRow, tEntry, bTeleport)
	for _, strName in ipairs({ "TakeBtn", "WorksBtn", "BrokenBtn", "SetupBtn", "TeleportBtn", "DeleteBtn" }) do
		wndRow:FindChild(strName):SetData(tEntry)
	end
	local bMine = tEntry.kind == "report" and tEntry.state == "check"
	wndRow:FindChild("TakeBtn"):Show(tEntry.quest_id ~= nil)
	wndRow:FindChild("WorksBtn"):Show(bMine)
	wndRow:FindChild("BrokenBtn"):Show(bMine)
	wndRow:FindChild("SetupBtn"):Show(type(tEntry.setup_plan) == "table")
	wndRow:FindChild("TeleportBtn"):Show(bTeleport == true and tEntry.quest_id ~= nil)
	wndRow:FindChild("DeleteBtn"):Show(tEntry.withdrawable == true and self.link:Allows("bug.withdraw"))
	self:RetestAskDelete(wndRow, false)
end

-- Opens or closes the question Delete asks, and lays the row out for it.
function FieldKit:RetestAskDelete(wndRow, bAsk)
	wndRow:FindChild("DeleteAsk"):Show(bAsk)
	wndRow:FindChild("KeepBtn"):Show(bAsk)
	wndRow:FindChild("DeleteBtn"):SetText(bAsk and "Yes, delete" or "Delete")
	FK.LayoutRow(wndRow, retestRowLines(wndRow))
end

-- The queue: a fixed report already listed in My reports gets its buttons on its own row; the rest
-- (beads, and reports the list did not show) get a row under a "To check:" line.
function FieldKit:RetestDraw(tEntries, bTeleport)
	local wndList = self.wndBug:FindChild("ReportList")
	local nChecks, bHeaded = 0, false
	for _, tEntry in ipairs(tEntries or {}) do
		local wndRow = tEntry.kind == "report" and self.tListedRows and self.tListedRows[tEntry.report_id]
		if not wndRow then
			if not bHeaded then
				self:WizardAddReportLine("")
				self:WizardAddReportLine("To check:")
				bHeaded = true
			end
			wndRow = Apollo.LoadForm(self.xmlDoc, "RetestActions", wndList, self)
			FK.FillReportRow(wndRow, wndRow:FindChild("RetestHead"), tEntry, FK.RowTextWidth(wndList))
		end
		self:RetestRowButtons(wndRow, tEntry, bTeleport)
		if tEntry.kind == "report" and tEntry.state == "check" then
			nChecks = nChecks + 1
		end
	end
	wndList:ArrangeChildrenVert(0)
	self:RetestSetWaiting(nChecks)
end

function FieldKit:RetestReload()
	self:RequestLoading(self.wndBug:FindChild("ReportLoading"), nil, "bug.retest", {}, function(tReply)
		if tReply.ok then
			local tData = tReply.data or {}
			self:RetestDraw(tData.entries, tData.teleport)
		end
	end)
end

-----------------------------------------------------------------------------------------------
-- The buttons
-----------------------------------------------------------------------------------------------

function FieldKit:OnRetestTake(wndHandler, wndControl)
	local tEntry = wndControl:GetData() or {}
	self:TakeMeThere(tEntry.quest_id, nil, function(tReply, strText)
		self:WizardAddReportLine(strText)
	end)
end

function FieldKit:OnRetestTeleport(wndHandler, wndControl)
	local tEntry = wndControl:GetData() or {}
	self:RequestLoading(self.wndBug:FindChild("ReportLoading"), nil, "tp.quest", { quest_id = tEntry.quest_id }, function(tReply)
		self:WizardAddReportLine(tReply.ok and ((tReply.lines and tReply.lines[1]) or "On your way.")
			or ((tReply.error and tReply.error.message) or "The teleport was refused."))
	end)
end

function FieldKit:OnRetestWorks(wndHandler, wndControl)
	local tEntry = wndControl:GetData() or {}
	wndControl:Enable(false)
	self:RequestLoading(self.wndBug:FindChild("ReportLoading"), "Saving your answer", "bug.confirm", { report_id = tEntry.report_id }, function(tReply)
		self:WizardAddReportLine(tReply.ok and ((tReply.lines and tReply.lines[1]) or "Thank you!")
			or ((tReply.error and tReply.error.message) or "That could not be saved."))
		if tReply.ok then
			self:RetestSetWaiting(math.max((self.nRetestWaiting or 1) - 1, 0))
		else
			wndControl:Enable(true)
		end
	end)
end

-- The first press opens the box for your words; the second sends them.
function FieldKit:OnRetestBroken(wndHandler, wndControl)
	local tEntry = wndControl:GetData() or {}
	local wndRow = wndControl:GetParent()
	local wndNote = wndRow:FindChild("NoteBox")
	if not wndNote:IsShown() then
		wndNote:Show(true)
		FK.LayoutRow(wndRow, retestRowLines(wndRow))
		wndNote:SetFocus()
		wndControl:SetText("Send")
		return
	end
	local strNote = wndNote:GetText() or ""
	if not strNote:match("%S") then
		self:WizardAddReportLine("Please add a few words about what still happens.")
		return
	end
	wndControl:Enable(false)
	self:RequestLoading(self.wndBug:FindChild("ReportLoading"), "Saving your answer", "bug.reopen", { report_id = tEntry.report_id, note = strNote }, function(tReply)
		self:WizardAddReportLine(tReply.ok and ((tReply.lines and tReply.lines[1]) or "Reopened. Thank you.")
			or ((tReply.error and tReply.error.message) or "That could not be saved."))
		if tReply.ok then
			wndNote:Show(false)
			FK.LayoutRow(wndRow, retestRowLines(wndRow))
			self:RetestSetWaiting(math.max((self.nRetestWaiting or 1) - 1, 0))
		else
			wndControl:Enable(true)
		end
	end)
end

-- The first press asks; the second withdraws the report, and its row goes.
function FieldKit:OnRetestDelete(wndHandler, wndControl)
	local tEntry = wndControl:GetData() or {}
	local wndRow = wndControl:GetParent()
	if not wndRow:FindChild("DeleteAsk"):IsShown() then
		self:RetestAskDelete(wndRow, true)
		return
	end
	wndControl:Enable(false)
	self:RequestLoading(self.wndBug:FindChild("ReportLoading"), "Deleting your report", "bug.withdraw", { report_id = tEntry.report_id }, function(tReply)
		-- My reports may have been read again meanwhile: only the row still listed for the report is ours.
		local bListed = self.tListedRows and self.tListedRows[tEntry.report_id] == wndRow
		if tReply.ok and bListed then
			self.tListedRows[tEntry.report_id] = nil
			wndRow:Destroy()
		elseif bListed then
			wndControl:Enable(true)
			self:RetestAskDelete(wndRow, false)
		end
		if not tReply.ok then
			self:WizardAddReportLine((tReply.error and tReply.error.message) or "That could not be saved.")
			return
		end
		-- One line each: the second is the command that brings the report back.
		for _, strLine in ipairs(tReply.lines or { "Your report is removed from your list." }) do
			self:WizardAddReportLine(strLine)
		end
	end)
end

function FieldKit:OnRetestKeep(wndHandler, wndControl)
	self:RetestAskDelete(wndControl:GetParent(), false)
end

-- Testers: the quest setup the server suggested for this item (quest.setup, the same as typing
-- /c quest setup <id> reset level add go).
function FieldKit:OnRetestSetup(wndHandler, wndControl)
	local tEntry = wndControl:GetData() or {}
	local tPlan = tEntry.setup_plan
	if type(tPlan) ~= "table" then
		return
	end
	self:WizardAddReportLine("Setting up quest " .. tostring(tPlan.quest_id) .. "...")
	self:RequestLoading(self.wndBug:FindChild("ReportLoading"), "Setting up the quest", "quest.setup", tPlan, function(tReply)
		if tReply.ok then
			self:WizardAddReportLine("Ready: quest " .. tostring(tPlan.quest_id) .. ".")
		else
			self:WizardAddReportLine((tReply.error and tReply.error.message) or "The setup failed.")
		end
	end, FK.Config.SetupTimeout)
end
