--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   as published by the Free Software Foundation, either version 3 of
   the License, or (at your option) any later version. For more
   information, see COPYING.
]]

-- GDI mission 15b, The Temple of Nod (SCG15EB.INI).
--
-- Original time unit is 6 s per Time step (HouseClass::AI,
-- TriggerTime = TICKS_PER_MINUTE/10). [Triggers] mapping:
--   win     All Destr. BadGuy -> victory when Nod has no required
--           units; destroying the TMPL completes the primary
--           "destroy-temple" objective only (the mission does not
--           end there). Nod MustBeDestroyed units (STNK) therefore
--           still block the win, as in the original.
--   lose    All Destr. GoodGuy with the 30 s EndCountDown.
--   nuk2    Attacked on the TMPL (Actor203) -> Nod nuclear strike
--           "temple" (LaunchNodNuke in gdi15b-AI.lua).
--   nuk1    Destroyed, Persist=1 on four buildings (hand/afld south
--           and the two south-eastern nuk2) -> nuclear strike "base".
--   air1    Destroyed, Persist=1 on ten SAM sites -> one GDI
--           airstrike (airstrike.proxy) and the secondary
--           "destroy-sams" objective completes.
--   hunt    Destroyed, Persist=1 on eight buildings -> All to Hunt
--           (StartAllHunt in gdi15b-AI.lua).
--   prod    Player Enters (45 cells) -> Nod production from the
--           first GDI entry (StartNodProduction in gdi15b-AI.lua);
--           the original Time trigger does not exist here, so the
--           production start is not time-shifted.
--   auto    Player Enters (22 cells) -> autocreate teams from the
--           first GDI entry (ActivateNodAutocreate).
--   xxxx    Time 70, Persist=2 -> Create Team xxxx at 420 s, then
--           every 420 s, until delx destroys trigger XXXX.
--   yyyy    Time 100, Persist=2 -> Create Team yyyy at 600 s, then
--           every 600 s, until dely destroys trigger YYYY.
--   delx    Player Enters (14 cells) -> Dstry Trig XXXX.
--   dely    Player Enters (25 cells) -> Dstry Trig YYYY.
--   atk1    Attacked on the two tagged BGGY (Actor259/260) ->
--           Create Team nod3 once, on the first damage.
--   atk2    Time 90  -> Create Team nod4 at 540 s.
--   atk3    Time 140 -> Create Team nod5 (Rampage) at 840 s.
--   atk4    Time 180 -> Create Team nod6 at 1080 s.
--   rnf1    Time 0    Reinforce Team mcv: an LST with the MCV from
--           the south at t=0 (ReinforceWithLandingCraft).
--   rnf2    Discovered on the FTNK Actor261 -> an LST with one
--           MTNK, once.
--   chn1    Time 310  Reinforce Team chin1 at 1860 s: TRAN with
--           E6 x5 from the east edge to waypoint 18, then Attack
--           Base (SendNodChinook in gdi15b-AI.lua).
--   chn2    # Bldgs Dstr. 450 BadGuy -> Reinforce Team chin2: TRAN
--           with one STNK from the east edge to waypoint 9, then
--           Attack Base (SendNodChinook2 in gdi15b-AI.lua). The
--           original count is practically unreachable, but is
--           implemented exactly with a Nod building-death counter.
-- nod1/nod2 (patrol TeamTypes without a trigger and not
-- autocreate) and the mcv/gdi1 reinforce TeamTypes are kept as
-- dead definitions in gdi15b-AI.lua and are not wired here.
--
-- Shared with gdi15b-AI.lua: MissionFinished, StartNodAI,
-- StartNodProduction, ActivateNodAutocreate, StartNodTeam,
-- StartAllHunt, LaunchNodNuke, SendNodChinook.

MissionFinished = false

local AI = CampaignAI

-- hunt (Persist=1): the eight buildings tagged "hunt".
local HuntBuildings = { Actor190, Actor219, Actor220, Actor221, Actor234, Actor236, Actor238, Actor240 }
-- nuk1 (Persist=1): the four buildings tagged "nuk1" (nuk2/hand/afld in
-- the south-east cluster).
local Nuk1Buildings = { Actor199, Actor201, Actor241, Actor242 }
-- air1 (Persist=1): the ten SAM sites tagged "air1".
local Air1Sams = { Actor211, Actor228, Actor229, Actor230, Actor231, Actor232, Actor233, Actor243, Actor244, Actor245 }
-- atk1: the two BGGY tagged "atk1".
local Atk1Buggies = { Actor259, Actor260 }
-- nuk2/win-primary: the Temple of Nod.
local Temple = Actor203
-- rnf2: the FTNK whose discovery sends the MTNK LST.
local Rnf2Ftnk = Actor261

local GDI
local Nod
local DestroyTemple
local DestroySams
local EasyExtraUnit
local XxxxCancelled = false
local YyyyCancelled = false
local Atk1Sent = false
local Rnf2Sent = false
local AirstrikeGranted = false

---@param tenths any
local function TriggerTime(tenths)
	return DateTime.Seconds(tenths * 6)
end

---@param actor actor
local function SetDefendStance(actor)
	if actor ~= nil and not actor.IsDead and actor.HasProperty("Stance") then
		actor.Stance = "Defend"
	end
end

local function SetupInitialStances()
	Utils.Do(Nod.GetGroundAttackers(), SetDefendStance)
end

---@param ranges table
---@return cpos
local function FootprintCells(ranges)
	local cells = {}
	for _, range in ipairs(ranges) do
		for y = range[3], range[4] do
			for x = range[1], range[2] do
				cells[#cells + 1] = CPos.New(x, y)
			end
		end
	end
	return cells
end

-- Exact [CellTriggers] cells from SCG15EB.INI.
local ProdCells = FootprintCells({
	{ 1, 6, 33, 34 },
	{ 19, 21, 34, 34 },
	{ 20, 22, 35, 35 },
	{ 21, 23, 36, 36 },
	{ 22, 24, 37, 37 },
	{ 21, 23, 47, 52 },
	{ 23, 23, 53, 53 },
	{ 22, 23, 54, 54 },
})
local AutoCells = FootprintCells({ { 42, 43, 36, 46 } })
local DelxCells = FootprintCells({ { 39, 40, 38, 44 } })
local DelyCells = FootprintCells({ { 34, 40, 36, 37 }, { 34, 38, 44, 44 }, { 34, 39, 45, 45 } })

local function WinMission()
	if MissionFinished then return end
	MissionFinished = true
	GDI.MarkCompletedObjective(DestroyTemple)
end

local function LoseMission()
	if MissionFinished then return end
	MissionFinished = true
	GDI.MarkFailedObjective(DestroyTemple)
end

local function CheckObjectives()
	if MissionFinished then return end

	-- HouseClass::EndCountDown is 30 s.
	if DateTime.GameTime <= DateTime.Seconds(30) then return end

	if GDI.HasNoRequiredUnits() then
		LoseMission()
	elseif Nod.HasNoRequiredUnits() then
		WinMission()
	end
end

---@param cells cpos
---@param callback any
local function OnFirstEntry(cells, callback)
	AI.OnFirstEntry(cells, GDI, callback, {
		isFinished = function() return MissionFinished end,
	})
end

-- xxxx/yyyy are Persist=2 Time triggers: they fire every 70 / 100 time
-- units (420 s / 600 s) until delx/dely destroy them. The first fire is
-- 420 s / 600 s after mission start.
---@param teamName string
---@param intervalSeconds any
---@param isCancelled function
local function ScheduleRepeatingTeam(teamName, intervalSeconds, isCancelled)
	local function schedule()
		Trigger.AfterDelay(DateTime.Seconds(intervalSeconds), function()
			if MissionFinished then return end
			if isCancelled() then return end
			StartNodTeam(teamName)
			if not MissionFinished and not isCancelled() then
				schedule()
			end
		end)
	end
	schedule()
end

local function SendMcvLandingCraft()
	if MissionFinished then return end
	Media.PlaySpeechNotification(GDI, "Reinforce")
	ReinforceWithLandingCraft(GDI, { "mcv" }, CPos.New(1, 60), CPos.New(1, 58), CPos.New(3, 54))
end

local function SendMtnkLandingCraft()
	if MissionFinished then return end
	Media.PlaySpeechNotification(GDI, "Reinforce")
	ReinforceWithLandingCraft(GDI, { "mtnk" }, CPos.New(1, 60), CPos.New(1, 58), CPos.New(3, 54))
end

WorldLoaded = function()
	GDI = Player.GetPlayer("GDI")
	Nod = Player.GetPlayer("Nod")

	-- Easy bonus: 1000 extra credits for GDI (Normal/Hard: original 5000).
	GDI.Cash = Difficulty == "easy" and 6000 or 5000

	Camera.Position = Map.CenterOfCell(DefaultCameraPosition.Location)

	InitObjectives(GDI)
	DestroyTemple = AddPrimaryObjective(GDI, "destroy-temple")
	DestroySams = AddSecondaryObjective(GDI, "destroy-sams")

	StartNodAI(GDI, Nod)
	SetupInitialStances()

	-- Easy bonus: one extra MTNK at (1,53), next to the MCV landing
	-- lane in the south-west (the original EasyExtra cell).
	if Difficulty == "easy" then
		EasyExtraUnit = Actor.Create("mtnk", true, {
			Owner = GDI,
			Location = CPos.New(1, 53),
			Facing = Angle.New(0),
		})
		Trigger.AfterDelay(0, function()
			SetDefendStance(EasyExtraUnit)
		end)
	end

	-- rnf1: Time 0 -> the MCV LST runs in at t=0 from the south.
	SendMcvLandingCraft()

	-- rnf2: Discovered on the tagged FTNK -> one MTNK LST, once. A
	-- Nod discoverer (its own side) does not count, like the
	-- gdi12b autocreate discovery filter.
	Trigger.OnDiscovered(Rnf2Ftnk, function(_, discoverer)
		if MissionFinished or Rnf2Sent then return end
		if discoverer ~= nil and discoverer == Nod then return end
		Rnf2Sent = true
		SendMtnkLandingCraft()
	end)

	-- prod/auto: Player Enters -> production/autocreate from the
	-- first GDI entry into the tagged cells (no Time trigger here,
	-- so nothing is time-shifted when they start).
	OnFirstEntry(ProdCells, StartNodProduction)
	OnFirstEntry(AutoCells, ActivateNodAutocreate)

	-- xxxx/yyyy: Persist=2 repeating Create Team triggers.
	ScheduleRepeatingTeam("xxxx", 420, function() return XxxxCancelled end)
	ScheduleRepeatingTeam("yyyy", 600, function() return YyyyCancelled end)

	-- delx/dely: Player Enters -> Dstry Trig XXXX/YYYY.
	OnFirstEntry(DelxCells, function() XxxxCancelled = true end)
	OnFirstEntry(DelyCells, function() YyyyCancelled = true end)

	-- atk1: Attacked on either tagged BGGY -> Create Team nod3 once,
	-- on the first damage of any kind.
	for _, buggy in ipairs(Atk1Buggies) do
		Trigger.OnDamaged(buggy, function()
			if MissionFinished or Atk1Sent then return end
			Atk1Sent = true
			StartNodTeam("nod3")
		end)
	end

	-- atk2/atk3/atk4: Time Create Team triggers.
	Trigger.AfterDelay(TriggerTime(90), function()
		if MissionFinished then return end
		StartNodTeam("nod4")
	end)
	Trigger.AfterDelay(TriggerTime(140), function()
		if MissionFinished then return end
		StartNodTeam("nod5")
	end)
	Trigger.AfterDelay(TriggerTime(180), function()
		if MissionFinished then return end
		StartNodTeam("nod6")
	end)

	-- chn1: Time 310 -> 1860 s, one E6 x5 chinook (in gdi15b-AI.lua).
	Trigger.AfterDelay(TriggerTime(310), function()
		if MissionFinished then return end
		SendNodChinook()
	end)

	-- air1: all ten tagged SAMs destroyed -> the (single) GDI
	-- airstrike and the secondary objective (gdi08a pattern).
	Trigger.OnAllKilled(Air1Sams, function()
		if MissionFinished or AirstrikeGranted then return end
		AirstrikeGranted = true
		GDI.MarkCompletedObjective(DestroySams)
		Actor.Create("airstrike.proxy", true, { Owner = GDI })
	end)

	-- nuk1: all four tagged buildings destroyed -> nuclear strike
	-- on the GDI base (in gdi15b-AI.lua).
	Trigger.OnAllKilled(Nuk1Buildings, function()
		if MissionFinished then return end
		LaunchNodNuke("base")
	end)

	-- nuk2: the Temple is attacked -> nuclear strike on the
	-- highest-priority GDI building (in gdi15b-AI.lua).
	Trigger.OnDamaged(Temple, function()
		if MissionFinished then return end
		LaunchNodNuke("temple")
	end)

	-- hunt: all eight tagged buildings destroyed -> All to Hunt.
	Trigger.OnAllKilled(HuntBuildings, function()
		if MissionFinished then return end
		StartAllHunt()
	end)

	-- win-primary: TMPL destroyed -> primary objective complete,
	-- but the mission itself only ends on the All Destr. check in
	-- Tick (capture does not fire OnKilled and does not complete).
	Trigger.OnKilled(Temple, function()
		if MissionFinished then return end
		GDI.MarkCompletedObjective(DestroyTemple)
	end)
end

Tick = function()
	CheckObjectives()
end
