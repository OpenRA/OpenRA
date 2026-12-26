--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   as published by the Free Software Foundation, either version 3 of
   the License, or (at your option) any later version. For more
   information, see COPYING.
]]

-- Nod mission 08b: Battle for Zaire (SCB08EB)
--
-- Original triggers (SCB08EB.INI; one Time tick is 6 s):
--   prod  Time 5 (30 s) -> GDI Production at 30 s.
--   atk1  Time 90 (540 s)  -> Create Team gdi1.
--   atk2  Time 110 (660 s) -> Create Team gdi3.
--   atk3  Time 120 (720 s) -> Create Team gdi1 again.
--   atk4  Time 160 (960 s) -> Create Team gdi4.
--   atk5  Time 175 (1050 s)-> Create Team gdi2.
--   auto  Time 210 (1260 s) -> Autocreate; auto1..auto7 cycle with maxima.
--   hunt  Destroyed, All to Hunt, persist 1 -> the seven core GDI buildings
--         (FACT, PROC, PYLE, WEAP, NUKE x3). All dead -> every GDI ground
--         unit hunts.
--   xxxx  Time 150 (900 s) -> Reinforce a10s (A10 x2), repeating; delx
--         (destroyed HQ) ends the series.
--   yyyy  Destroyed, Lose, persist 1 -> the ten Nod start infantry
--         (6x E1, 4x E3). All dead -> lose, unless dely removed it.
--   dely  Player Enters (54-56,2-3)+(54-55,4-5)+(54-56,6-8)+(56,9), BadGuy
--         -> destroy yyyy.
--   dzne  Player Enters (52-53,2-8), BadGuy -> drop-zone flare.
--   chin  Destroyed, Reinforce, persist 1 -> tagged GDI MTNK 011, E2 032,
--         E2 031, E1 030; all dead -> BadGuy chin1 TRAN (Move 0).
--   lose  All Destr BadGuy -> Lose.
--   win   All Destr GoodGuy -> Win (the Outpost is GDI-owned, so it counts).
--
-- grd1 (JEEP x2 patrol) is defined in the INI but attached to no trigger; it
-- is not implemented. The port keeps the established helicopter start; the
-- spawned infantry are registered for the yyyy lose trigger.
--
-- Shared with nod08b-AI.lua: MissionFinished, InitAI, SendGDIWave,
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
local YyyyCancelled = false
---@type boolean
local A10Cancelled = false
---@type boolean
local DzTriggered = false
---@type boolean
local ChinSent = false
---@type boolean
local AutoStarted = false
---@type boolean
local AttackScheduleStarted = false
---@type boolean
local StartDeployed = false

---@type actor[]
local NodBaseActors = { NodCYard, NodHand, NodNuke }
---@type actor[]
local Outpost = { OutpostCYard, OutpostProc }
-- The four chin-tagged GDI units (MTNK 011, E2 032, E2 031, E1 030).
---@type actor[]
local ChinUnits = { Actor145, Actor161 }
-- The seven hunt-tagged core GDI buildings.
---@type actor[]
local HuntBuildings = { GDICYard, GDIProc, GDIPyle, GDIWeap, GDINuke1, GDINuke2, GDINuke3 }

---@type actor[]
local StartInfantry = {}

local IntroReinforcements = { "e1", "e1", "e1", "e1", "e1", "e1", "e3", "e3", "e3", "e3" }

local WaypointGroup1 = { waypoint1, waypoint2, waypoint3, waypoint9, waypoint10 }
local WaypointGroup2 = { waypoint5, waypoint6, waypoint7, waypoint8 }
local WaypointGroup3 = { waypoint1, waypoint2, waypoint4, waypoint11 }

---@type cpos[]
local DelyCells = {
	CPos.New(54, 2), CPos.New(55, 2), CPos.New(56, 2),
	CPos.New(54, 3), CPos.New(55, 3), CPos.New(56, 3),
	CPos.New(54, 4), CPos.New(55, 4),
	CPos.New(54, 5), CPos.New(55, 5),
	CPos.New(54, 6), CPos.New(55, 6), CPos.New(56, 6),
	CPos.New(54, 7), CPos.New(55, 7), CPos.New(56, 7),
	CPos.New(54, 8), CPos.New(55, 8), CPos.New(56, 8),
	CPos.New(56, 9),
}

---@type cpos[]
local DzCells = {
	CPos.New(52, 2), CPos.New(53, 2),
	CPos.New(52, 3), CPos.New(53, 3),
	CPos.New(52, 4), CPos.New(53, 4),
	CPos.New(52, 5), CPos.New(53, 5),
	CPos.New(52, 6), CPos.New(53, 6),
	CPos.New(52, 7), CPos.New(53, 7),
	CPos.New(52, 8), CPos.New(53, 8),
}

local AtkWaves = {
	{ delay = 90, units = { { "e2", 2 }, { "e3", 2 } }, route = WaypointGroup1, baseAttack = false },
	{ delay = 110, units = { { "e1", 3 }, { "e2", 3 } }, route = WaypointGroup3, baseAttack = false },
	{ delay = 120, units = { { "e2", 2 }, { "e3", 2 } }, route = WaypointGroup1, baseAttack = false },
	{ delay = 160, units = { { "jeep", 2 } }, route = WaypointGroup2, baseAttack = false },
	{ delay = 175, units = { { "mtnk", 1 } }, route = WaypointGroup2, baseAttack = true },
}

local AutoTeams = {
	{ units = { { "e1", 3 }, { "e2", 1 } }, route = WaypointGroup2, baseAttack = false, max = 2 },
	{ units = { { "e1", 2 }, { "e2", 1 }, { "e3", 2 } }, route = WaypointGroup3, baseAttack = true, max = 3 },
	{ units = { { "e1", 2 }, { "e2", 2 } }, route = WaypointGroup1, baseAttack = false, max = 2 },
	{ units = { { "mtnk", 1 } }, route = WaypointGroup1, baseAttack = true, max = 1 },
	{ units = { { "mtnk", 1 } }, route = WaypointGroup3, baseAttack = false, max = 1 },
	{ units = { { "jeep", 1 } }, route = WaypointGroup2, baseAttack = false, max = 1 },
	{ units = { { "jeep", 1 } }, route = WaypointGroup3, baseAttack = true, max = 1 },
}

---@type integer
local AutoIndex = 1
local AutoActive = {}
local AutoIntervals = { easy = 90, normal = 65, hard = 45 }
-- Difficulty changes the scripted waves, not production ("ohne Produktion").
local TimeScale = { easy = 1.25, normal = 1.0, hard = 0.8 }

local A10Interval = 900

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
	YyyyCancelled = true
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

local function StartInfantryLost()
	if MissionFinished or YyyyCancelled then
		return
	end
	LoseMission()
end

---@param wave actor
local function SendAtkWave(wave)
	if MissionFinished then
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

-- xxxx: air1 (A10 x2) at 900 s, repeating until delx kills the HQ.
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

	Trigger.AfterDelay(DateTime.Seconds(WaveSeconds(AtkWaves[1].delay)), function() SendAtkWave(AtkWaves[1]) end)
	Trigger.AfterDelay(DateTime.Seconds(WaveSeconds(AtkWaves[2].delay)), function() SendAtkWave(AtkWaves[2]) end)
	Trigger.AfterDelay(DateTime.Seconds(WaveSeconds(AtkWaves[3].delay)), function() SendAtkWave(AtkWaves[3]) end)
	Trigger.AfterDelay(DateTime.Seconds(WaveSeconds(AtkWaves[4].delay)), function() SendAtkWave(AtkWaves[4]) end)
	Trigger.AfterDelay(DateTime.Seconds(WaveSeconds(AtkWaves[5].delay)), function() SendAtkWave(AtkWaves[5]) end)

	-- xxxx: the A10 series also waits for the refinery.
	Trigger.AfterDelay(DateTime.Seconds(A10Interval), SendA10Series)

	-- auto: Autocreate at 1260 s (Time 210), scaled per difficulty.
	Trigger.AfterDelay(DateTime.Seconds(WaveSeconds(210)), StartAutoWaves)
end

-- The ten start infantry land on the original western cluster at x36-38,y4-5.
-- Keep the helicopter drop there (dropRange 0) so the passengers do not
-- unload inside the range of the GDI pickets at x44-45,y4-5, and pin every
-- passenger on Defend so it holds the start instead of auto-chasing.
local function InsertNodUnits()
	Media.PlaySpeechNotification(Nod, "Reinforce")
	local result = Reinforcements.ReinforceWithTransport(Nod, "tran.in", IntroReinforcements,
		{ ReinforcementsHelicopterSpawn.Location, ReinforcementsHelicopterRally.Location },
		{ ReinforcementsHelicopterSpawn.Location }, nil, nil, 0)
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

	-- Once the supply crate is collected, two defensive Orcas appear at the
	-- GDI helipads (base defence only, never part of the attack waves).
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

	Trigger.OnAllKilledOrCaptured(Outpost, function()
		if MissionFinished or OutpostTaken then
			return
		end
		OutpostTaken = true
		Nod.MarkCompletedObjective(CaptureGDIOutpost)
	end)

	-- hunt: the seven core GDI buildings (persist 1).
	Trigger.OnAllKilled(HuntBuildings, function()
		if MissionFinished or HuntTriggered then
			return
		end
		HuntTriggered = true
		AllGDIHunt()
	end)

	-- prod: GDI production starts at 30 s (Time 5).
	Trigger.AfterDelay(DateTime.Seconds(30), function()
		if ProdStarted or MissionFinished then
			return
		end
		ProdStarted = true
		StartGDIProduction()
	end)

	-- dely: the player reaches the base approach and disarms yyyy.
	Trigger.OnEnteredFootprint(DelyCells, function(a, id)
		if MissionFinished or YyyyCancelled or a.Owner ~= Nod then
			return
		end
		YyyyCancelled = true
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

	-- chin: all four tagged GDI units destroyed -> Nod TRAN to waypoint 0.
	Trigger.OnAllKilled(ChinUnits, function()
		if MissionFinished or ChinSent then
			return
		end
		ChinSent = true
		Reinforcements.Reinforce(Nod, { "tran" },
			{ ReinforcementsHelicopterSpawn.Location, waypoint0.Location })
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
