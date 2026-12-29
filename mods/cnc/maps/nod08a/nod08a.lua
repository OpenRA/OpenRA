--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   as published by the Free Software Foundation, either version 3 of
   the License, or (at your option) any later version. For more
   information, see COPYING.
]]

-- Nod mission 08a: Battle for Zaire (SCB08EA)
--
-- Original triggers (SCB08EA.INI; one Time tick is 6 s):
--   auto  Time 200 (1200 s) -> Autocreate; the original auto1..auto5 teams
--         are formed from the existing GDI army and cycle with their maxima.
--   atk1..5  Time 80/90/120/165/175 (480/540/720/990/1050 s)
--         -> Create Team gdi1..gdi5 from existing GDI units.
--   prod  Player Enters (20-24,51)+(21-24,52)+(23-24,53-60), BadGuy
--         -> GDI Production and [Base] rebuild only after Nod reaches the
--         base approach. Not at mission start.
--   hunt  Destroyed, All to Hunt, persist 0 -> tagged GDI FACT (59,13) only.
--         When the GDI construction yard falls, every GDI ground unit hunts.
--   yyyy  Time 140 (840 s) -> Reinforce air1 (A10 x1), repeating; dely
--         (destroyed HQ) ends the series.
--   xxxx  Destroyed, Lose, persist 1 -> the ten Nod start infantry
--         (6x E1, 4x E3). All dead -> lose, unless desx/delx removed it.
--   desx  Player Enters (57-58,51-60), BadGuy -> destroy xxxx.
--   delx  Player Enters (55-56,51-60)+(56,51), GoodGuy -> destroy xxxx.
--   dzne  Player Enters (53-54,52-60), BadGuy -> drop-zone flare.
--   chn1  Destroyed, Reinforce, persist 1 -> tagged GDI MTNK 001, E1 013,
--         E1 002, E2 001; all dead -> BadGuy chin1 TRAN (Move 15).
--   lose  All Destr BadGuy -> Lose.
--   win   All Destr GoodGuy -> Win (the Outpost is GDI-owned, so it counts).
--
-- The original ten start infantry are placed on-map. The port keeps the
-- established helicopter start (nod03-nod07); the spawned infantry are
-- registered for the xxxx lose trigger and the deviation is documented in the
-- mission review.
--
-- Shared with nod08a-AI.lua: MissionFinished, InitAI, SendGDIWave,
-- StartGDIProduction, AllGDIHunt.

---@type boolean
MissionFinished = false

---@type player
local Nod
---@type player
local GDI

---@type integer
local LocateNodBase
---@type integer
local CaptureGDIOutpost
---@type integer
local EliminateGDI
---@type integer
local GDIObjective

---@type boolean
local BaseTakenOver = false
---@type boolean
local OutpostTaken = false
---@type boolean
local ProdStarted = false
---@type boolean
local HuntTriggered = false
---@type boolean
local XxxxCancelled = false
---@type boolean
local A10Cancelled = false
---@type boolean
local DzTriggered = false
---@type boolean
local Chin1Sent = false
---@type boolean
local AutoStarted = false
---@type boolean
local AttackScheduleStarted = false
---@type boolean
local StartDeployed = false
---@type boolean
local Atk1Triggered = false
---@type boolean
local Atk2Triggered = false
---@type boolean
local Atk3Triggered = false
---@type boolean
local Atk4Triggered = false
---@type boolean
local Atk5Triggered = false

-- The Nod start proves the player can reach the old base; the actual base
-- is handed over on discovery (nod07a pattern).
---@type actor[]
local NodBaseActors = { NodCYard, NodHand, NodNuke }
-- The GDI outpost buildings that complete the capture objective.
---@type actor[]
local Outpost = { OutpostCYard, OutpostProc }
-- The four chn1-tagged GDI units (MTNK 001, E1 013, E1 002, E2 001).
---@type actor[]
local Chin1Units = { Actor89, Actor124, Actor135 }
-- Filled from the helicopter cargo so xxxx can track the ten start infantry.
---@type actor[]
local StartInfantry = {}

local IntroReinforcements = { "e1", "e1", "e1", "e1", "e1", "e1", "e3", "e3", "e3", "e3" }

---@type cpos[]
local ProdCells = {
	CPos.New(20, 51), CPos.New(21, 51), CPos.New(22, 51), CPos.New(23, 51), CPos.New(24, 51),
	CPos.New(21, 52), CPos.New(22, 52), CPos.New(23, 52), CPos.New(24, 52),
	CPos.New(23, 53), CPos.New(24, 53),
	CPos.New(23, 54), CPos.New(24, 54),
	CPos.New(23, 55), CPos.New(24, 55),
	CPos.New(23, 56), CPos.New(24, 56),
	CPos.New(23, 57), CPos.New(24, 57),
	CPos.New(23, 58), CPos.New(24, 58),
	CPos.New(23, 59), CPos.New(24, 59),
	CPos.New(23, 60), CPos.New(24, 60),
}

---@type cpos[]
local DesxCells = {
	CPos.New(57, 51), CPos.New(58, 51),
	CPos.New(57, 52), CPos.New(58, 52),
	CPos.New(57, 53), CPos.New(58, 53),
	CPos.New(57, 54), CPos.New(58, 54),
	CPos.New(57, 55), CPos.New(58, 55),
	CPos.New(57, 56), CPos.New(58, 56),
	CPos.New(57, 57), CPos.New(58, 57),
	CPos.New(57, 58), CPos.New(58, 58),
	CPos.New(57, 59), CPos.New(58, 59),
	CPos.New(57, 60), CPos.New(58, 60),
}

---@type cpos[]
local DelxCells = {
	CPos.New(56, 51),
	CPos.New(55, 52), CPos.New(56, 52),
	CPos.New(55, 53), CPos.New(56, 53),
	CPos.New(55, 54), CPos.New(56, 54),
	CPos.New(55, 55), CPos.New(56, 55),
	CPos.New(55, 56), CPos.New(56, 56),
	CPos.New(55, 57), CPos.New(56, 57),
	CPos.New(55, 58), CPos.New(56, 58),
	CPos.New(55, 59), CPos.New(56, 59),
	CPos.New(55, 60), CPos.New(56, 60),
}

---@type cpos[]
local DzCells = {
	CPos.New(53, 52), CPos.New(54, 52),
	CPos.New(53, 53), CPos.New(54, 53),
	CPos.New(53, 54), CPos.New(54, 54),
	CPos.New(53, 55), CPos.New(54, 55),
	CPos.New(53, 56), CPos.New(54, 56),
	CPos.New(53, 57), CPos.New(54, 57),
	CPos.New(53, 58), CPos.New(54, 58),
	CPos.New(53, 59), CPos.New(54, 59),
	CPos.New(53, 60), CPos.New(54, 60),
}

-- Original atk1..5 Create Team definitions.
local AtkWaves = {
	{ delay = 80, units = { { "e1", 2 }, { "e2", 2 } },
		route = { waypoint0, waypoint1, waypoint2, waypoint3, waypoint4, waypoint5 }, baseAttack = false },
	{ delay = 90, units = { { "e2", 3 }, { "e3", 2 } },
		route = { waypoint0, waypoint1, waypoint2, waypoint3, waypoint6, waypoint10 }, baseAttack = true },
	{ delay = 120, units = { { "e1", 2 }, { "e3", 3 } },
		route = { waypoint0, waypoint1, waypoint2, waypoint3, waypoint6, waypoint7, waypoint8, waypoint9, waypoint11 }, baseAttack = false },
	{ delay = 165, units = { { "jeep", 2 } },
		route = { waypoint0, waypoint1, waypoint2, waypoint3, waypoint6, waypoint10 }, baseAttack = false },
	{ delay = 175, units = { { "mtnk", 1 } },
		route = { waypoint0, waypoint1, waypoint2, waypoint3, waypoint4, waypoint5 }, baseAttack = true },
}

-- Original auto1..auto5. Maxima are enforced as concurrent teams below.
local AutoTeams = {
	{ units = { { "e1", 2 }, { "e2", 2 }, { "e3", 2 } },
		route = { waypoint0, waypoint1, waypoint2, waypoint3, waypoint4 }, baseAttack = false, max = 3 },
	{ units = { { "e2", 2 }, { "jeep", 1 } },
		route = { waypoint0, waypoint1, waypoint2, waypoint3, waypoint4, waypoint5 }, baseAttack = false, max = 2 },
	{ units = { { "mtnk", 1 } },
		route = { waypoint0, waypoint1, waypoint2, waypoint3, waypoint6, waypoint10 }, baseAttack = true, max = 1 },
	{ units = { { "e1", 2 }, { "mtnk", 1 } },
		route = { waypoint0, waypoint1, waypoint2, waypoint3, waypoint6, waypoint7, waypoint8, waypoint9, waypoint10 }, baseAttack = true, max = 2 },
	{ units = { { "e3", 2 }, { "jeep", 1 } },
		route = { waypoint0, waypoint1, waypoint2, waypoint3, waypoint6, waypoint10 }, baseAttack = false, max = 2 },
}

---@type integer
local AutoIndex = 1
-- Active autocreate teams per entry (concurrent maxima are the original ones).
local AutoActive = {}
local AutoIntervals = { easy = 90, normal = 65, hard = 45 }
-- Difficulty changes the scripted waves, not production ("ohne Produktion").
local TimeScale = { easy = 1.25, normal = 1.0, hard = 0.8 }

local A10Interval = 840

---@param ticks integer
---@return integer
local function WaveSeconds(ticks)
	return math.floor(ticks * 6 * (TimeScale[Difficulty] or 1))
end

---@param actor actor
---@return boolean
local function IsLive(actor)
	return actor ~= nil and not actor.IsDead and actor.IsInWorld
end

local function LoseMission()
	if MissionFinished then
		return
	end
	MissionFinished = true
	if not Nod.IsObjectiveCompleted(LocateNodBase) then
		Nod.MarkFailedObjective(LocateNodBase)
	end
	if not Nod.IsObjectiveCompleted(CaptureGDIOutpost) then
		Nod.MarkFailedObjective(CaptureGDIOutpost)
	end
	if not Nod.IsObjectiveCompleted(EliminateGDI) then
		Nod.MarkFailedObjective(EliminateGDI)
	end
	GDI.MarkCompletedObjective(GDIObjective)
end

local function WinMission()
	if MissionFinished then
		return
	end
	MissionFinished = true
	if not Nod.IsObjectiveCompleted(LocateNodBase) then
		Nod.MarkCompletedObjective(LocateNodBase)
	end
	if not Nod.IsObjectiveCompleted(CaptureGDIOutpost) then
		Nod.MarkCompletedObjective(CaptureGDIOutpost)
	end
	Nod.MarkCompletedObjective(EliminateGDI)
end

-- The old Nod base starts under the non-combatant NodBase player so its
-- buildings are not automatically visible. Discovering any building hands the
-- base to Nod and completes locate-nod-base (nod07a pattern).
---@param _ actor
---@param discoverer player?
local function BaseDiscovered(_, discoverer)
	if BaseTakenOver or MissionFinished then
		return
	end
	if discoverer ~= nil and discoverer ~= Nod then
		return
	end
	BaseTakenOver = true
	-- The old base now belongs to Nod and is the mission's required force.
	-- Losing the ten start infantry afterwards must no longer end the game.
	XxxxCancelled = true
	Nod.MarkCompletedObjective(LocateNodBase)
	for _, building in ipairs(NodBaseActors) do
		if IsLive(building) then
			building.Owner = Nod
		end
	end
	Trigger.AfterDelay(DateTime.Seconds(1), function()
		Media.PlaySpeechNotification(Nod, "NewOptions")
		Media.DisplayMessageToPlayer(Nod, UserInterface.GetFluentMessage("engineer-hint"))
	end)
end

-- xxxx: the ten start infantry. Overrides nothing; desx/delx only set a flag.
local function StartInfantryLost()
	if MissionFinished or XxxxCancelled then
		return
	end
	LoseMission()
end

-- atk1..5: Create Team from the existing GDI army at fixed original times.
---@param wave actor
---@param alreadySent function
local function SendAtkWave(wave, alreadySent)
	if MissionFinished or alreadySent() then
		return
	end
	SendGDIWave(wave.units, wave.route, wave.baseAttack)
end

---@return wpos|nil
local function A10Target()
	for _, unit in ipairs(Nod.GetGroundAttackers()) do
		if IsLive(unit) then
			return unit.CenterPosition
		end
	end
	for _, actor in ipairs(Nod.GetActors()) do
		if IsLive(actor) and actor.HasProperty("CenterPosition") then
			return actor.CenterPosition
		end
	end
	return nil
end

-- yyyy: air1 (A10 x1) at 840 s, repeating until dely kills the HQ.
local function SendA10Series()
	if MissionFinished or A10Cancelled then
		return
	end
	if not IsLive(GDIHQ) or GDIHQ.Owner ~= GDI or not GDIHQ.HasProperty("TargetAirstrike") then
		A10Cancelled = true
		return
	end
	local target = A10Target()
	if target ~= nil then
		GDIHQ.TargetAirstrike(target, Angle.NorthEast + Angle.New(16))
	end
	Trigger.AfterDelay(DateTime.Seconds(A10Interval), SendA10Series)
end

-- auto: cycle auto1..auto5, respecting the original concurrent maxima.
local function PruneAutoActive()
	for index, teams in pairs(AutoActive) do
		for i = #teams, 1, -1 do
			local alive = false
			for _, unit in ipairs(teams[i]) do
				if IsLive(unit) then
					alive = true
					break
				end
			end
			if not alive then
				table.remove(teams, i)
			end
		end
		if #teams == 0 then
			AutoActive[index] = nil
		end
	end
end

local function AutoWaveTick()
	if MissionFinished then
		return
	end
	PruneAutoActive()
	local teamIndex = AutoIndex
	AutoIndex = AutoIndex % #AutoTeams + 1
	local wave = AutoTeams[teamIndex]
	local active = AutoActive[teamIndex] or {}
	if #active < wave.max then
		local team = SendGDIWave(wave.units, wave.route, wave.baseAttack)
		if team ~= nil and #team > 0 then
			active[#active + 1] = team
			AutoActive[teamIndex] = active
		end
	end
	local interval = AutoIntervals[Difficulty] or AutoIntervals.normal
	Trigger.AfterDelay(DateTime.Seconds(interval), AutoWaveTick)
end

local function StartAutoWaves()
	if MissionFinished or AutoStarted then
		return
	end
	AutoStarted = true
	Trigger.AfterDelay(DateTime.Seconds(5), AutoWaveTick)
end

-- The original attack clock starts only after Nod has taken the GDI outpost
-- refinery. Until then the player needs the refinery economy to survive the
-- scripted atk1..5 / auto / A10 series.
local function StartAttackSchedule()
	if MissionFinished or AttackScheduleStarted then
		return
	end
	AttackScheduleStarted = true

	Trigger.AfterDelay(DateTime.Seconds(WaveSeconds(AtkWaves[1].delay)), function()
		SendAtkWave(AtkWaves[1], function() return Atk1Triggered end)
		Atk1Triggered = true
	end)
	Trigger.AfterDelay(DateTime.Seconds(WaveSeconds(AtkWaves[2].delay)), function()
		SendAtkWave(AtkWaves[2], function() return Atk2Triggered end)
		Atk2Triggered = true
	end)
	Trigger.AfterDelay(DateTime.Seconds(WaveSeconds(AtkWaves[3].delay)), function()
		SendAtkWave(AtkWaves[3], function() return Atk3Triggered end)
		Atk3Triggered = true
	end)
	Trigger.AfterDelay(DateTime.Seconds(WaveSeconds(AtkWaves[4].delay)), function()
		SendAtkWave(AtkWaves[4], function() return Atk4Triggered end)
		Atk4Triggered = true
	end)
	Trigger.AfterDelay(DateTime.Seconds(WaveSeconds(AtkWaves[5].delay)), function()
		SendAtkWave(AtkWaves[5], function() return Atk5Triggered end)
		Atk5Triggered = true
	end)

	-- yyyy: the A10 series also waits for the refinery.
	Trigger.AfterDelay(DateTime.Seconds(A10Interval), SendA10Series)

	-- auto: Autocreate at 1200 s (Time 200), scaled per difficulty.
	Trigger.AfterDelay(DateTime.Seconds(WaveSeconds(200)), StartAutoWaves)
end

-- The ten start infantry are the mission's only required units: if they die,
-- xxxx ends the mission. The original places them at x34-37,y58-59, which is
-- outside the range of the GDI pickets at x43-50. Keep the helicopter drop on
-- that western cluster (dropRange 1) so the passengers do not unload inside
-- the GDI weapons range, and pin every passenger on Defend so it holds the
-- start instead of auto-chasing the Chn1 group.
local function InsertNodUnits()
	Media.PlaySpeechNotification(Nod, "Reinforce")
	local result = Reinforcements.ReinforceWithTransport(Nod, "tran.in", IntroReinforcements,
		{ ReinforcementsHelicopterSpawn.Location, ReinforcementsHelicopterRally.Location },
		{ ReinforcementsHelicopterSpawn.Location }, nil, nil, 1)
	local transport = result[1]
	StartInfantry = result[2] or {}
	if transport ~= nil then
		Trigger.OnPassengerExited(transport, function(_, passenger)
			-- The callback runs before the passenger is added to the world, so
			-- IsLive/Stop are not available yet. Only the stance is changed.
			if passenger ~= nil and not passenger.IsDead and passenger.HasProperty("Stance") then
				passenger.Stance = "Defend"
			end
		end)
	end
	if #StartInfantry > 0 then
		Trigger.OnAllKilled(StartInfantry, StartInfantryLost)
	end
end

-- The passengers are created inside the transport and only enter the world when
-- it unloads. Gate the generic "no required units" lose check until then so the
-- first Tick cannot end the mission while the helicopter is still inbound.
---@return boolean
local function StartUnitsReady()
	if StartDeployed then
		return true
	end
	for _, unit in ipairs(StartInfantry) do
		if unit.IsInWorld then
			StartDeployed = true
			return true
		end
	end
	return false
end

WorldLoaded = function()
	Nod = Player.GetPlayer("Nod")
	GDI = Player.GetPlayer("GDI")

	Nod.Cash = 0
	GDI.Cash = 3000

	Camera.Position = waypoint26.CenterPosition

	InsertNodUnits()
	InitAI()

	-- Once the northern supply crate is collected, two defensive Orcas appear
	-- at the GDI helipads (base defence only, never part of the attack waves).
	Trigger.OnRemovedFromWorld(MoneyCrate, function()
		EnableBaseOrcas()
	end)

	InitObjectives(Nod)
	LocateNodBase = AddPrimaryObjective(Nod, "locate-nod-base")
	CaptureGDIOutpost = AddPrimaryObjective(Nod, "capture-gdi-outpost")
	EliminateGDI = AddPrimaryObjective(Nod, "eliminate-gdi-forces")
	GDIObjective = AddPrimaryObjective(GDI, "")

	for _, building in ipairs(NodBaseActors) do
		Trigger.OnDiscovered(building, BaseDiscovered)
	end
	Trigger.OnEnteredProximityTrigger(NodCYard.CenterPosition, WDist.FromCells(8), function(unit, id)
		if unit.Owner == Nod then
			Trigger.RemoveProximityTrigger(id)
			BaseDiscovered(NodCYard, Nod)
		end
	end)

	-- capture-gdi-outpost: kill or capture both outpost buildings.
	Trigger.OnAllKilledOrCaptured(Outpost, function()
		if MissionFinished or OutpostTaken then
			return
		end
		OutpostTaken = true
		Nod.MarkCompletedObjective(CaptureGDIOutpost)
	end)

	-- hunt: the original tag is only on the GDI FACT (59,13).
	Trigger.OnKilled(GDICYard, function()
		if MissionFinished or HuntTriggered then
			return
		end
		HuntTriggered = true
		AllGDIHunt()
	end)

	-- prod: production and rebuild wait until Nod reaches the base approach.
	Trigger.OnEnteredFootprint(ProdCells, function(a, id)
		if MissionFinished or ProdStarted or a.Owner ~= Nod then
			return
		end
		ProdStarted = true
		Trigger.RemoveFootprintTrigger(id)
		StartGDIProduction()
	end)

	-- desx / delx: the player (or GDI) reaches the base approach and disarms
	-- the xxxx lose trigger.
	Trigger.OnEnteredFootprint(DesxCells, function(a, id)
		if MissionFinished or XxxxCancelled or a.Owner ~= Nod then
			return
		end
		XxxxCancelled = true
		Trigger.RemoveFootprintTrigger(id)
	end)
	Trigger.OnEnteredFootprint(DelxCells, function(a, id)
		if MissionFinished or XxxxCancelled or a.Owner ~= GDI then
			return
		end
		XxxxCancelled = true
		Trigger.RemoveFootprintTrigger(id)
	end)

	-- dzne: a drop-zone flare, not base discovery.
	Trigger.OnEnteredFootprint(DzCells, function(a, id)
		if MissionFinished or DzTriggered or a.Owner ~= Nod then
			return
		end
		DzTriggered = true
		Trigger.RemoveFootprintTrigger(id)
		Actor.Create("camera", true, { Owner = Nod, Location = a.Location })
		Actor.Create("flare", true, { Owner = Nod, Location = a.Location })
	end)

	-- chn1: all four tagged GDI units destroyed -> Nod TRAN to waypoint 15.
	Trigger.OnAllKilled(Chin1Units, function()
		if MissionFinished or Chin1Sent then
			return
		end
		Chin1Sent = true
		Reinforcements.Reinforce(Nod, { "tran" },
			{ ReinforcementsHelicopterSpawn.Location, waypoint15.Location })
	end)

	-- dely: a destroyed HQ cancels the A10 series even before it starts.
	Trigger.OnKilled(GDIHQ, function()
		A10Cancelled = true
	end)

	-- The attack clock (atk1..5, auto, A10) starts when Nod has captured the
	-- outpost refinery, not at mission load.
	Trigger.OnCapture(OutpostProc, function(self)
		if self.Owner == Nod then
			StartAttackSchedule()
		end
	end)
	if OutpostProc.Owner == Nod then
		StartAttackSchedule()
	end
end

Tick = function()
	if MissionFinished then
		return
	end

	if DateTime.GameTime > DateTime.Seconds(2) and (StartUnitsReady() or DateTime.GameTime > DateTime.Seconds(30))
		and Nod.HasNoRequiredUnits() then
		LoseMission()
		return
	end

	if GDI.HasNoRequiredUnits() then
		WinMission()
	end
end
