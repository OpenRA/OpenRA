--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   as published by the Free Software Foundation, either version 3 of
   the License, or (at your option) any later version. For more
   information, see COPYING.
]]

-- Nod mission 09: Reinforce Egypt (SCB09EA)
--
-- Original triggers (SCB09EA.INI; one Time tick is 6 s):
--   rnf1  Time 2 (12 s)  -> BadGuy nod1: E3 x4 + TRAN, Move 1, Unload 1.
--   rnf2  Time 3 (18 s)  -> BadGuy nod2: E6 x2 + TRAN, Move 2, Unload 2.
--   xxxx  # Units Dstr 7, BadGuy -> lose after seven BadGuy unit losses;
--         delx disables the counter when any Nod unit enters the base ring.
--   dzne  Time 0 -> drop-zone flare on waypoint 25 (9,4).
--   prod  Time 90 (540 s) -> GDI production and [Base] rebuild.
--   atk1..5 Time 110/140/145/170/175 (660/840/870/1020/1050 s)
--         -> Create Team gdi1/gdi5/gdi2/gdi4/gdi1 from existing GDI units.
--   auto  Time 220 (1320 s) -> Autocreate rotation auto1..auto10 with maxima.
--   yyyy  Time 150 (900 s) -> a10 x2, repeating; dely (HQ destroyed) stops it.
--   hunt  Destroyed, All to Hunt -> tagged FACT, NUKE x3, WEAP, PYLE.
--   lose  All Destr BadGuy; win All Destr GoodGuy (the GDI outpost is GDI-owned).
--
-- The RMBO is placed on the map at (58,25) as in the original; the two
-- transports only deliver E3 x4 and E6 x2. In the port they are triggered by
-- approaching WP1/WP2 instead of the original Time 2/3 (playtest request).
-- The abandoned Nod base starts
-- under the non-combatant NodBase player and is handed to Nod when a unit
-- reaches it (`locate-nod-base`). The GDI outpost PROC/NUKE are GDI-owned
-- inside the Nod base perimeter; capturing the refinery funds the Nod war
-- effort (port convention, documented in the mission review).
--
-- Shared with nod09-AI.lua: MissionFinished, InitAI, SendGDIWave,
-- StartGDIProduction, AllGDIHunt.

---@type boolean
MissionFinished = false

---@type player
local Nod
---@type player
local GDI
---@type player
local NodBase
---@type player
local NodTransport

---@type integer
local LocateNodBase
---@type integer
local CallInRockets
---@type integer
local CallInEngineers
---@type integer
local CaptureRefinery
---@type integer
local EliminateGDI
---@type integer
local GDIObjective

---@type boolean
local BaseTakenOver = false
---@type boolean
local RefineryResolved = false
---@type boolean
local XxxxCancelled = false
---@type boolean
local A10Cancelled = false
---@type boolean
local HuntTriggered = false
---@type boolean
local AttackScheduleStarted = false
---@type boolean
local AutoStarted = false
---@type integer
local AutoIndex = 1

-- Active autocreate teams per entry (concurrent maxima are the original ones).
---@type table<integer, actor[][]>
local AutoActive = {}

-- BadGuy unit losses counted by xxxx (cumulative, as in the original
-- "# Units Dstr" counter; the seven start units are the typical case).
---@type integer
local NodUnitLosses = 0
-- Passengers still inside an inbound transport are not in the world yet, so
-- they do not satisfy Nod.HasNoRequiredUnits. Keep the lose check paused
-- until they have actually exited.
---@type integer
local PendingReinforcements = 0
---@type table<integer, boolean>
local RegisteredNodUnits = {}

local WaypointGroup1 = { waypoint0, waypoint3, waypoint2, waypoint4, waypoint5, waypoint7 }
local WaypointGroup2 = { waypoint0, waypoint3, waypoint2, waypoint4, waypoint5, waypoint6 }
local WaypointGroup3 = { waypoint0, waypoint8, waypoint9, waypoint10, waypoint11, waypoint12, waypoint6, waypoint13 }
local WaypointGroup4 = { waypoint0, waypoint3, waypoint2, waypoint4 }
local WaypointGroup5 = { waypoint0, waypoint8, waypoint9, waypoint10 }

-- Original atk1..5. The delays are in Time ticks (6 s each); Difficulty
-- scales the start times but keeps Normal identical to the original.
local AtkWaves = {
	{ units = { { "e2", 3 }, { "e3", 2 } }, route = WaypointGroup1, baseAttack = false, delay = 110 },
	{ units = { { "mtnk", 1 } }, route = WaypointGroup3, baseAttack = true, delay = 140 },
	{ units = { { "e1", 2 }, { "e2", 4 } }, route = WaypointGroup2, baseAttack = true, delay = 145 },
	{ units = { { "jeep", 2 } }, route = WaypointGroup1, baseAttack = false, delay = 170 },
	{ units = { { "e2", 3 }, { "e3", 2 } }, route = WaypointGroup1, baseAttack = false, delay = 175 },
}

-- Original auto1..auto10. Maxima are enforced as concurrent teams below.
local AutoTeams = {
	{ units = { { "e1", 2 }, { "e3", 3 } }, route = WaypointGroup3, baseAttack = false, max = 2 },
	{ units = { { "e2", 3 }, { "e3", 2 } }, route = WaypointGroup1, baseAttack = false, max = 2 },
	{ units = { { "e1", 3 }, { "e2", 2 } }, route = WaypointGroup2, baseAttack = true, max = 2 },
	{ units = { { "mtnk", 1 } }, route = WaypointGroup1, baseAttack = true, max = 1 },
	{ units = { { "mtnk", 1 } }, route = WaypointGroup3, baseAttack = true, max = 1 },
	{ units = { { "e1", 2 }, { "e3", 2 } }, route = WaypointGroup3, baseAttack = false, max = 2 },
	{ units = { { "msam", 1 } }, route = WaypointGroup1, baseAttack = true, max = 1 },
	{ units = { { "msam", 1 } }, route = WaypointGroup3, baseAttack = false, max = 1 },
	{ units = { { "msam", 1 } }, route = WaypointGroup4, baseAttack = false, patrol = true, max = 1 },
	{ units = { { "mtnk", 1 } }, route = WaypointGroup5, baseAttack = false, patrol = true, max = 1 },
}

-- Difficulty changes the scripted waves, not production.
local TimeScale = { easy = 1.25, normal = 1.0, hard = 0.8 }
-- The original autocreate field in the TeamTypes is 15 Time ticks (90 s).
local AutoInterval = { easy = 120, normal = 90, hard = 60 }
local A10Interval = { easy = 1125, normal = 900, hard = 720 }

---@type cpos[]
local DelxCells = {
	CPos.New(8, 45), CPos.New(9, 45), CPos.New(10, 45), CPos.New(11, 45), CPos.New(12, 45), CPos.New(13, 45),
	CPos.New(14, 45), CPos.New(15, 45), CPos.New(16, 45), CPos.New(17, 45), CPos.New(18, 45), CPos.New(19, 45),
	CPos.New(20, 45), CPos.New(21, 45), CPos.New(22, 45), CPos.New(23, 45), CPos.New(24, 45), CPos.New(25, 45),
	CPos.New(26, 45), CPos.New(8, 46), CPos.New(9, 46), CPos.New(10, 46), CPos.New(11, 46), CPos.New(12, 46),
	CPos.New(13, 46), CPos.New(14, 46), CPos.New(15, 46), CPos.New(16, 46), CPos.New(17, 46), CPos.New(18, 46),
	CPos.New(19, 46), CPos.New(20, 46), CPos.New(21, 46), CPos.New(22, 46), CPos.New(23, 46), CPos.New(24, 46),
	CPos.New(25, 46), CPos.New(26, 46), CPos.New(8, 47), CPos.New(9, 47), CPos.New(10, 47), CPos.New(11, 47),
	CPos.New(12, 47), CPos.New(13, 47), CPos.New(14, 47), CPos.New(15, 47), CPos.New(16, 47), CPos.New(17, 47),
	CPos.New(18, 47), CPos.New(19, 47), CPos.New(20, 47), CPos.New(21, 47), CPos.New(22, 47), CPos.New(23, 47),
	CPos.New(24, 47), CPos.New(25, 47), CPos.New(26, 47), CPos.New(8, 48), CPos.New(9, 48), CPos.New(10, 48),
	CPos.New(24, 48), CPos.New(25, 48), CPos.New(26, 48), CPos.New(8, 49), CPos.New(9, 49), CPos.New(10, 49),
	CPos.New(24, 49), CPos.New(25, 49), CPos.New(26, 49), CPos.New(8, 50), CPos.New(9, 50), CPos.New(10, 50),
	CPos.New(24, 50), CPos.New(25, 50), CPos.New(26, 50), CPos.New(8, 51), CPos.New(9, 51), CPos.New(10, 51),
	CPos.New(24, 51), CPos.New(25, 51), CPos.New(26, 51), CPos.New(8, 52), CPos.New(9, 52), CPos.New(10, 52),
	CPos.New(24, 52), CPos.New(25, 52), CPos.New(26, 52), CPos.New(8, 53), CPos.New(9, 53), CPos.New(10, 53),
	CPos.New(24, 53), CPos.New(25, 53), CPos.New(26, 53), CPos.New(8, 54), CPos.New(9, 54), CPos.New(10, 54),
	CPos.New(24, 54), CPos.New(25, 54), CPos.New(26, 54), CPos.New(8, 55), CPos.New(9, 55), CPos.New(10, 55),
	CPos.New(24, 55), CPos.New(25, 55), CPos.New(26, 55), CPos.New(8, 56), CPos.New(9, 56), CPos.New(10, 56),
}

-- The six original hunt tags: FACT, NUKE x3, WEAP, PYLE.
local HuntBuildings = { GDICYard, GDINuke1, GDINuke2, GDINuke3, GDIWeap, GDIPyle }

-- GDI pickets moved east of the WP1 drop zone. They only become visible when
-- a Nod unit approaches, like the guarding tank and the base GTWRs.
local ApproachUnits = {
	ApproachGrenadier1, ApproachGrenadier2, ApproachGrenadier3, ApproachGrenadier4,
	ApproachJeep,
	SouthGrenadier1, SouthGrenadier2, SouthGrenadier3, SouthGrenadier4,
	SouthJeep, SouthwestJeep,
}

local NodCarrier = { "e3", "e3", "e3", "e3" }
local EngineerCarrier = { "e6", "e6" }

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

-- The abandoned Nod base starts under the non-combatant NodBase player so it
-- is not player-owned/visible at mission start. A Nod unit reaching it takes
-- it over (nod07a/nod08a discovery pattern) and cancels the xxxx start-force
-- counter, because the base is then the mission's required force.
local function BaseDiscovered()
	if BaseTakenOver or MissionFinished then
		return
	end
	BaseTakenOver = true
	XxxxCancelled = true
	if not Nod.IsObjectiveCompleted(LocateNodBase) then
		Nod.MarkCompletedObjective(LocateNodBase)
	end
	local baseActors = {}
	for _, actor in ipairs(NodBase.GetActors()) do
		table.insert(baseActors, actor)
	end
	for _, actor in ipairs(baseActors) do
		if IsLive(actor) then
			actor.Owner = Nod
		end
	end
	Media.PlaySpeechNotification(Nod, "NewOptions")
end

-- Make a hidden GDI picket visible once a Nod mobile unit gets close.
---@param unit actor
local function RevealOnApproach(unit)
	if not IsLive(unit) then
		return
	end
	Trigger.OnEnteredProximityTrigger(unit.CenterPosition, WDist.FromCells(9), function(actor, id)
		if actor.Owner ~= Nod or not actor.HasProperty("Move") then
			return
		end
		Trigger.RemoveProximityTrigger(id)
		if IsLive(unit) and unit.HasProperty("GrantCondition") then
			unit.GrantCondition("revealed")
		end
	end)
end

local function LoseMission()
	if MissionFinished then
		return
	end
	MissionFinished = true
	if not Nod.IsObjectiveCompleted(LocateNodBase) and not Nod.IsObjectiveFailed(LocateNodBase) then
		Nod.MarkFailedObjective(LocateNodBase)
	end
	if not Nod.IsObjectiveCompleted(CallInRockets) and not Nod.IsObjectiveFailed(CallInRockets) then
		Nod.MarkFailedObjective(CallInRockets)
	end
	if not Nod.IsObjectiveCompleted(CallInEngineers) and not Nod.IsObjectiveFailed(CallInEngineers) then
		Nod.MarkFailedObjective(CallInEngineers)
	end
	if not Nod.IsObjectiveCompleted(CaptureRefinery) and not Nod.IsObjectiveFailed(CaptureRefinery) then
		Nod.MarkFailedObjective(CaptureRefinery)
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
	if not Nod.IsObjectiveCompleted(LocateNodBase) and not Nod.IsObjectiveFailed(LocateNodBase) then
		Nod.MarkCompletedObjective(LocateNodBase)
	end
	Nod.MarkCompletedObjective(EliminateGDI)
end

-- xxxx: the original "# Units Dstr 7, BadGuy" counter. We count every BadGuy
-- ground unit destroyed after registration; the seven start units are the
-- typical case. delx removes the trigger before seven losses.
local function CountNodLoss()
	if MissionFinished or XxxxCancelled then
		return
	end
	NodUnitLosses = NodUnitLosses + 1
	if NodUnitLosses >= 7 then
		LoseMission()
	end
end

---@param unit actor
local function RegisterNodUnit(unit)
	if not IsLive(unit) or unit.Owner ~= Nod then
		return
	end
	if unit.Type == "tran" or unit.Type == "a10" then
		return
	end
	local key = unit.ActorID
	if RegisteredNodUnits[key] then
		return
	end
	RegisteredNodUnits[key] = true
	Trigger.OnKilled(unit, CountNodLoss)
end

-- rnf1 / rnf2: the only scripted Nod reinforcements. The transports enter
-- from the north edge (BadGuy Edge=North), unload at the original waypoint
-- and leave the map again.
---@param cargo string[]
---@param waypoint actor
---@param entryX integer
local function InsertTransport(cargo, waypoint, entryX)
	Media.PlaySpeechNotification(Nod, "Reinforce")
	PendingReinforcements = PendingReinforcements + #cargo
	local entry = CPos.New(entryX, 3)
	-- Unload at the waypoint, then immediately fly back to the north edge and
	-- remove the transport (the engine's exit path calls RemoveSelf).
	local result = CampaignAI.ReinforceWithTransport(Nod, NodTransport, "tran", cargo,
		{ entry, waypoint.Location }, { entry }, nil, nil, 1)
	local transport = result[1]
	if transport ~= nil then
		Trigger.OnPassengerExited(transport, function(_, passenger)
			if passenger == nil or passenger.IsDead then
				return
			end
			-- The northern grenadiers/jeep have been moved east, so the
			-- unloaded rockets can use the normal Defend stance without
			-- starting an immediate fight at the landing zone.
			PendingReinforcements = math.max(0, PendingReinforcements - 1)
			if passenger.HasProperty("Stance") then
				passenger.Stance = "Defend"
			end
			RegisterNodUnit(passenger)
		end)
	end
end

---@return wpos|nil
local function A10Target()
	for _, unit in ipairs(Nod.GetGroundAttackers()) do
		if IsLive(unit) then
			return unit.CenterPosition
		end
	end
	if IsLive(NodCYard) and NodCYard.Owner == Nod then
		return NodCYard.CenterPosition
	end
	return nil
end

-- yyyy: a10 x2 at 900 s, repeating until dely kills the HQ.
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
	Trigger.AfterDelay(DateTime.Seconds(A10Interval[Difficulty] or A10Interval.normal), SendA10Series)
end

-- auto: cycle auto1..auto10, respecting the original concurrent maxima.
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
		local team = SendGDIWave(wave.units, wave.route, wave.baseAttack, wave.patrol)
		if team ~= nil and #team > 0 then
			active[#active + 1] = team
			AutoActive[teamIndex] = active
		end
	end
	Trigger.AfterDelay(DateTime.Seconds(AutoInterval[Difficulty] or AutoInterval.normal), AutoWaveTick)
end

local function StartAutoWaves()
	if MissionFinished or AutoStarted then
		return
	end
	AutoStarted = true
	Trigger.AfterDelay(0, AutoWaveTick)
end

-- The scripted attack clock (atk1..5, auto, A10) starts at mission load, as
-- in the original. GDI production/rebuild (`prod`) starts 540 s after the
-- refinery is captured (playtest request).
local function StartAttackSchedule()
	if MissionFinished or AttackScheduleStarted then
		return
	end
	AttackScheduleStarted = true

	for _, wave in ipairs(AtkWaves) do
		Trigger.AfterDelay(DateTime.Seconds(WaveSeconds(wave.delay)), function()
			if not MissionFinished then
				SendGDIWave(wave.units, wave.route, wave.baseAttack, false)
			end
		end)
	end

	Trigger.AfterDelay(DateTime.Seconds(WaveSeconds(220)), StartAutoWaves)
	Trigger.AfterDelay(DateTime.Seconds(A10Interval[Difficulty] or A10Interval.normal), SendA10Series)
end

WorldLoaded = function()
	Nod = Player.GetPlayer("Nod")
	GDI = Player.GetPlayer("GDI")
	NodBase = Player.GetPlayer("NodBase")
	NodTransport = Player.GetPlayer("NodTransport")

	Nod.Cash = 0
	GDI.Cash = 3000

	Camera.Position = NodRambo.CenterPosition

	-- dzne: a drop-zone flare on waypoint 25 at mission start, not a base or
	-- objective trigger.
	Actor.Create("camera", true, { Owner = Nod, Location = waypoint25.Location })
	Actor.Create("flare", true, { Owner = Nod, Location = waypoint25.Location })

	if NodRambo.HasProperty("Stance") then
		NodRambo.Stance = "Defend"
	end
	RegisterNodUnit(NodRambo)
	for _, unit in ipairs(Nod.GetGroundAttackers()) do
		RegisterNodUnit(unit)
	end

	-- The single GDI tank guarding the northern approach to the Nod base is
	-- defensive and becomes visible when a Nod unit approaches, so the
	-- commando does not walk into it blind.
	if IsLive(NodApproachTank) and NodApproachTank.HasProperty("Stance") then
		NodApproachTank.Stance = "Defend"
	end
	RevealOnApproach(NodApproachTank)
	for _, unit in ipairs(ApproachUnits) do
		RevealOnApproach(unit)
	end

	InitAI()

	-- rnf1/rnf2 are called by the commando (or any Nod unit) reaching the
	-- landing zones, not by a timer at mission start.
	Trigger.OnEnteredProximityTrigger(waypoint1.CenterPosition, WDist.FromCells(8), function(actor, id)
		if MissionFinished or actor.Owner ~= Nod or not actor.HasProperty("Move") then
			return
		end
		Trigger.RemoveProximityTrigger(id)
		InsertTransport(NodCarrier, waypoint1, 20)
		if not Nod.IsObjectiveCompleted(CallInRockets) then
			Nod.MarkCompletedObjective(CallInRockets)
		end
	end)
	Trigger.OnEnteredProximityTrigger(waypoint2.CenterPosition, WDist.FromCells(8), function(actor, id)
		if MissionFinished or actor.Owner ~= Nod or not actor.HasProperty("Move") then
			return
		end
		Trigger.RemoveProximityTrigger(id)
		InsertTransport(EngineerCarrier, waypoint2, 8)
		if not Nod.IsObjectiveCompleted(CallInEngineers) then
			Nod.MarkCompletedObjective(CallInEngineers)
		end
	end)

	InitObjectives(Nod)
	LocateNodBase = AddPrimaryObjective(Nod, "locate-nod-base")
	CallInRockets = AddSecondaryObjective(Nod, "call-in-rockets")
	CallInEngineers = AddSecondaryObjective(Nod, "call-in-engineers")
	CaptureRefinery = AddPrimaryObjective(Nod, "capture-refinery")
	EliminateGDI = AddPrimaryObjective(Nod, "eliminate-gdi-forces")
	GDIObjective = AddPrimaryObjective(GDI, "")

	-- The abandoned base is hidden under NodBase until a Nod unit reaches it.
	Trigger.OnDiscovered(NodCYard, function(_, discoverer)
		if discoverer == nil or discoverer == Nod then
			BaseDiscovered()
		end
	end)
	Trigger.OnEnteredProximityTrigger(NodCYard.CenterPosition, WDist.FromCells(8), function(unit, id)
		if MissionFinished or BaseTakenOver or unit.Owner ~= Nod then
			return
		end
		Trigger.RemoveProximityTrigger(id)
		BaseDiscovered()
	end)

	-- capture-refinery: the GDI outpost refinery inside the Nod base ring.
	Trigger.OnKilledOrCaptured(OutpostProc, function()
		if MissionFinished or RefineryResolved then
			return
		end
		RefineryResolved = true
		if OutpostProc.IsDead or OutpostProc.Owner ~= Nod then
			Nod.MarkFailedObjective(CaptureRefinery)
		else
			Nod.MarkCompletedObjective(CaptureRefinery)
			Nod.Cash = Nod.Cash + 1000
			-- GDI's only initial refinery is this outpost; its harvester is
			-- normally parked/driving here. Hand it to Nod with the refinery
			-- instead of leaving a GDI unit inside the captured base.
			if IsLive(GDIHarvester) and GDIHarvester.Owner == GDI then
				GDIHarvester.Owner = Nod
				if GDIHarvester.HasProperty("FindResources") then
					GDIHarvester.FindResources()
				end
			end
			-- prod starts 540 s after the refinery is actually captured,
			-- not at mission load.
			Trigger.AfterDelay(DateTime.Seconds(540), function()
				if not MissionFinished then
					StartGDIProduction()
				end
			end)
		end
	end)

	-- hunt: only the six original tagged buildings.
	Trigger.OnAllKilled(HuntBuildings, function()
		-- Defensive: the original tag group includes the construction yard.
		-- Do not turn the whole GDI army loose if a partial/stale list fires.
		if MissionFinished or HuntTriggered or IsLive(GDICYard) then
			return
		end
		HuntTriggered = true
		AllGDIHunt()
	end)

	-- delx: a Nod unit entering the base ring disables xxxx.
	Trigger.OnEnteredFootprint(DelxCells, function(actor, id)
		if MissionFinished or XxxxCancelled or actor.Owner ~= Nod then
			return
		end
		XxxxCancelled = true
		Trigger.RemoveFootprintTrigger(id)
	end)

	-- dely: a destroyed HQ ends the A10 series.
	Trigger.OnKilled(GDIHQ, function()
		A10Cancelled = true
	end)

	StartAttackSchedule()
end

Tick = function()
	if MissionFinished then
		return
	end

	if DateTime.GameTime > DateTime.Seconds(2) and PendingReinforcements == 0 and Nod.HasNoRequiredUnits() then
		LoseMission()
		return
	end

	if GDI.HasNoRequiredUnits() then
		WinMission()
	end
end
