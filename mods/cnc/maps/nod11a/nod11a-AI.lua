--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   as published by the Free Software Foundation, either version 3 of
   the License, or (at your option) any later version. For more
   information, see COPYING.
]]

-- GDI attacks, cell triggers and production for Nod mission 11a.
--
-- Shared with nod11a.lua: BaseDefenseTriggered, BaseTakenOver, CheckForSams,
-- EliminateGDI, GDI, InitialUnits, Nod, PendingGDIReinforcementsUntil,
-- SetupAI, StartAttackSchedule, StartMammothPatrol, TryStartGDIProduction.
-- (InitialUnits seeds the map actor `Commando` below; nod11a.lua only reads
-- that global and patches InitialUnits by identity on Easy.)

-- Seconds after the Nod base was taken over. Hard is the original schedule
-- plus 20 s; Normal and Easy are stretched further.
local WaveTimes = {
	easy = { chn1 = 15, atk2 = 290, atk3 = 305, zzzz = 325, atk4 = 340, atk5 = 390, atk6 = 410, auto = 495 },
	normal = { chn1 = 10, atk2 = 230, atk3 = 245, zzzz = 255, atk4 = 270, atk5 = 310, atk6 = 325, auto = 390 },
	hard = { chn1 = 5, atk2 = 170, atk3 = 180, zzzz = 190, atk4 = 200, atk5 = 230, atk6 = 240, auto = 290 },
}

-- Seconds between repeated A10 strikes (HQ alive, fewer than 3 powered SAMs).
local AirstrikeInterval = { easy = 160, normal = 140, hard = 120 }

-- Seconds after the base takeover until GDI starts producing units.
local ProductionStartDelay = { easy = 420, normal = 300, hard = 240 }
-- Produced units wait in a pool. When the pool is full (reserve + group size)
-- GDI sends a group of the oldest units on an attack route and keeps the
-- reserve as defenders. MaxProducedUnits = reserve + group size.
local AttackGroupSize = { easy = 4, normal = 5, hard = 6 }
local DefenderReserve = { easy = 2, normal = 3, hard = 4 }
local MaxProducedUnits = { easy = 6, normal = 8, hard = 10 }
-- Minimum seconds between two produced attack groups.
local AttackGroupCooldown = { easy = 150, normal = 110, hard = 80 }
-- Seconds during which damage reactions of the defenders are not repeated.
local DefenseLockoutSeconds = 10

-- Extra strong assault this many seconds after the last scripted wave (atk6).
-- Not in the original mission.
local FinalWaveDelay = 420
-- Hard only: every further final wave gets FinalWaveExtraStep more units
-- (up to FinalWaveMaxUnits), and once the first one has come every auto wave
-- gets extra units (see AutoWaveExtras).
local FinalWaveExtraStep = { "e2", "e3" }
local FinalWaveMaxUnits = 25
local FinalWaveCount = 0
local FinalWaveUnits = {
	easy = { "e2", "e2", "e2", "e2", "e3", "e3", "e3", "mtnk", "mtnk", "htnk" },
	normal = { "e1", "e1", "e2", "e2", "e2", "e2", "e3", "e3", "e3", "mtnk", "mtnk", "jeep", "htnk" },
	hard = { "e1", "e1", "e1", "e2", "e2", "e2", "e2", "e3", "e3", "e3", "e3", "mtnk", "mtnk", "mtnk", "jeep", "htnk", "htnk" },
}

-- The original "Autocreate" trigger keeps producing teams from the auto1..auto8
-- pool instead of spawning a single team.
local AutoWaveDelays = {
	-- Stretched (~1.5x) because produced groups now add pressure.
	easy = { min = 210, max = 285 },
	normal = { min = 150, max = 210 },
	hard = { min = 120, max = 165 },
}

-- Mission state.
-- The 'dely' cell trigger disables the original 'yyyy' lose trigger.
local YyyyDisabled = false
local ProdTriggered = false
local GDIProductionStarted = false
local AirstrikeDisabled = false
local HuntTriggered = false
local AttackScheduleStarted = false
-- Set for good once the GDI Construction Yard is destroyed or captured: no more waves.
local WavesStopped = false
-- 'atk1' was entered before the base takeover; StartAttackSchedule sends it.
local Atk1Sent = false
local Atk1Pending = false
local ProducedGDIUnits = {}
local ProductionBusy = {}
local OrcaBusy = nil
local NextGroupTime = 0
local DefenseLockUntil = 0
-- Timestamp of the harvester order in flight (see WatchGDIHarvester).
local HarvesterStamp
-- GDI economy: first frame without a harvester, and the refinery rebuild in flight.
local NoHarvesterSince = nil
local RefineryBusy = false

-- Shared with nod11a.lua.
BaseDefenseTriggered = false
-- Wave actors are created off-world and installed at frame end. Keep the
-- mission victory check from firing in that window.
PendingGDIReinforcementsUntil = 0

-- Forward declarations: only assigned where defined below.
local ProcessGDIRebuild
local PullDefenders
local SpendGDIFunds
local FinishGDIBuilding
local GDIFunds
local IsOrcaRetreating
local QueueGDIRebuild
local ProduceGDIUnit
local StartBaseDefense

-- TD [Triggers] "Time" values are seconds (e.g. SCG05EB atk1=40 is
-- 40 seconds in the gdi05b port), not 1/10 minute.
---@param seconds number
local function WaveDelay(seconds)
	return DateTime.Seconds(seconds)
end

InitialUnits = {
	Engineer1, Engineer2, Engineer3,
	Rifleman1, Rifleman2, Rifleman3, Rifleman4,
	RocketSoldier1, RocketSoldier2, RocketSoldier3, RocketSoldier4,
	Commando,
}

local HuntBuildings = {
	GDINuke1, GDINuke2, GDINuke3,
	GDIBarracks, GDICYard, GDIProc, GDIWeaponsFactory,
}

---@param actor actor
---@return boolean
local function IsMobileNod(actor)
	return actor.Owner == Nod and actor.HasProperty("Move")
end

-- AttackMove is not defined on every mobile actor (e.g. harvesters).
---@param actor actor
---@return boolean
local function CanAttackMove(actor)
	return actor.HasProperty("AttackMove")
end

---@param actor actor
---@return actor
local function IsDeadOrIdle(actor)
	return actor.IsDead or actor.IsIdle
end

-- Guard units stay near their post, attack intruders in a small area and then
-- return. Once the group is idle again it is re-armed.
---@param guards table
---@param center any
---@param range any
local function GuardArea(guards, center, range)
	guards = Utils.Where(guards, function(guard)
		return not guard.IsDead
	end)

	if #guards == 0 then
		return
	end

	local activated = false
	local refreshed = false

	local function activeGuards()
		local out = {}
		for _, guard in ipairs(guards) do
			if not guard.IsDead and CanAttackMove(guard) then
				table.insert(out, guard)
			end
		end
		return out
	end

	Trigger.OnEnteredProximityTrigger(center, range, function(target, id)
		if activated or not IsMobileNod(target) or not CanAttackMove(target) then
			return
		end

		activated = true
		Trigger.RemoveProximityTrigger(id)

		Utils.Do(activeGuards(), function(guard)
			if not guard.IsIdle then
				return
			end

			guard.AttackMove(target.Location, 2)
			guard.AttackMove(guard.Location)
		end)
	end)

	Utils.Do(guards, function(guard)
		guard.Stance = "Defend"

		Trigger.OnIdle(guard, function()
			-- The general base alarm and the global hunt trigger install their
			-- own persistent IdleHunt callbacks. Clearing OnIdle here would
			-- delete them.
			if BaseDefenseTriggered or HuntTriggered then
				return
			end

			if refreshed or not activated or not Utils.All(guards, IsDeadOrIdle) then
				return
			end

			refreshed = true

			Utils.Do(guards, function(g)
				if g.IsDead then
					return
				end

				Trigger.Clear(g, "OnIdle")
			end)

			Trigger.AfterDelay(10, function()
				GuardArea(guards, center, range)
			end)
		end)
	end)
end

local function PrepareAreaGuards()
	local teams =
	{
		{ actors = { SouthGrenadier1, SouthGrenadier2, SouthGrenadier3, SouthGrenadier4 }, range = 6 },
		{ actors = { SouthBridgeTank }, range = 8 },
		{ actors = { WestEdgeTank } },
		-- 6 instead of the default 7: the northern starting squad is 6.3 cells
		-- away, so the jeep does not attack it before the player has moved.
		{ actors = { BridgeHumvee }, range = 6 },
	}

	Utils.Do(teams, function(team)
		local radius = WDist.FromCells(team.range or 7)
		local center = team.center or team.actors[1].CenterPosition
		GuardArea(team.actors, center, radius)
	end)
end

-- The two guard towers at the hidden Nod base reveal themselves when a Nod
-- unit approaches from the north. This is cosmetic (2.5 cells around the
-- tower) and mirrors the original mission's reveal-on-approach.
---@param tower actor
local function RevealTechBaseTower(tower)
	if tower.IsDead then
		return
	end

	tower.GrantCondition("revealed")
end

local function PrepareTowerReveals()
	Utils.Do({ TechBaseTower1, TechBaseTower2 }, function(tower)
		Trigger.OnEnteredProximityTrigger(tower.CenterPosition, WDist.FromCells(9), function(actor, id)
			if not IsMobileNod(actor) then
				return
			end

			Trigger.RemoveProximityTrigger(id)
			RevealTechBaseTower(tower)
		end)
	end)
end

-- Waves enter on the top map edge (y = 3) instead of inside the playable
-- area, so they walk in rather than pop up.
local WaveSpawn = CPos.New(waypoint6.Location.X, 3)

local TeamDefs = {
	atk1 = { units = { "e1", "e1", "e2", "e2", "e2" }, start = WaveSpawn, moves = { waypoint1.Location, waypoint7.Location, waypoint11.Location, waypoint9.Location, waypoint8.Location } },
	atk2 = { units = { "e2", "e2", "e3", "e3", "e3" }, start = WaveSpawn, moves = { waypoint1.Location, waypoint4.Location, waypoint5.Location, waypoint9.Location, waypoint8.Location } },
	atk3 = { units = { "e1", "e1", "e1", "e1", "e2", "e2" }, start = WaveSpawn, moves = { waypoint1.Location, waypoint4.Location, waypoint5.Location, waypoint9.Location, waypoint8.Location } },
	atk4 = { units = { "e1", "e1", "e1", "e1", "e2", "e2" }, start = WaveSpawn, moves = { waypoint1.Location, waypoint4.Location, waypoint5.Location, waypoint9.Location, waypoint8.Location } },
	atk5 = { units = { "e1", "e1", "e2", "e2", "e2" }, start = WaveSpawn, moves = { waypoint1.Location, waypoint7.Location, waypoint11.Location, waypoint9.Location, waypoint8.Location } },
	atk6 = { units = { "mtnk", "jeep" }, start = WaveSpawn, moves = { waypoint1.Location, waypoint7.Location, waypoint11.Location, waypoint9.Location, waypoint8.Location } },
	auto1 = { units = { "e2", "e2", "e2", "e3", "e3", "e3" }, start = WaveSpawn, moves = { waypoint1.Location, waypoint4.Location, waypoint5.Location, waypoint9.Location, waypoint8.Location } },
	auto2 = { units = { "e1", "e1", "e1", "e1", "e2", "e2" }, start = WaveSpawn, moves = { waypoint1.Location, waypoint7.Location, waypoint11.Location, waypoint9.Location, waypoint8.Location } },
	auto3 = { units = { "jeep", "jeep" }, start = WaveSpawn, moves = { waypoint1.Location, waypoint4.Location, waypoint5.Location, waypoint9.Location, waypoint8.Location } },
	auto4 = { units = { "e1", "e1", "mtnk" }, start = WaveSpawn, moves = { waypoint1.Location, waypoint7.Location, waypoint11.Location, waypoint9.Location, waypoint8.Location } },
	auto5 = { units = { "msam", "e2", "e2", "e2" }, start = WaveSpawn, moves = { waypoint1.Location, waypoint4.Location, waypoint5.Location, waypoint9.Location, waypoint8.Location } },
	auto6 = { units = { "msam", "e3", "e3" }, start = WaveSpawn, moves = { waypoint1.Location, waypoint4.Location, waypoint5.Location, waypoint10.Location, waypoint12.Location, waypoint13.Location } },
	auto7 = { units = { "e1", "e1", "htnk" }, start = WaveSpawn, moves = { waypoint1.Location, waypoint7.Location, waypoint11.Location, waypoint9.Location, waypoint8.Location } },
	auto8 = { units = { "e1", "e1", "mtnk" }, start = WaveSpawn, moves = { waypoint1.Location } },
}

-- The first AutoInfantryOnlyWaves auto waves are drawn from infantry-only teams.
local AutoInfantryOnlyWaves = 4
local AutoInfantryTeamNames = { "auto1", "auto2" }
local AutoWaveCount = 0

local AutoTeamNames = { "auto1", "auto2", "auto3", "auto4", "auto5", "auto6", "auto7", "auto8" }

local GDIBaseBuildings = {
	{ type = "nuke", pos = CPos.New(54, 4) },
	{ type = "nuke", pos = CPos.New(53, 6) },
	{ type = "nuke", pos = CPos.New(42, 4) },
	{ type = "nuke", pos = CPos.New(56, 4) },
	{ type = "atwr", pos = CPos.New(47, 12) },
	{ type = "atwr", pos = CPos.New(56, 12) },
	{ type = "gtwr", pos = CPos.New(54, 14) },
	{ type = "gtwr", pos = CPos.New(49, 14) },
	{ type = "silo", pos = CPos.New(46, 4) },
	{ type = "silo", pos = CPos.New(52, 4) },
	{ type = "silo", pos = CPos.New(48, 4) },
	{ type = "silo", pos = CPos.New(50, 4) },
	{ type = "pyle", pos = CPos.New(51, 6) },
	{ type = "fact", pos = CPos.New(41, 7) },
	{ type = "proc", pos = CPos.New(45, 6) },
	{ type = "hq", pos = CPos.New(48, 6) },
	{ type = "weap", pos = CPos.New(56, 8) },
	{ type = "hpad", pos = CPos.New(44, 4) },
}

local GDIProductionTypes = {
	pyle = { "e1", "e2", "e3" },
	weap = { "jeep", "mtnk" },
}

-- Skip rotations whose prerequisites are currently missing. HTNK is not in
-- the rotation at all: 11a has no EYE, so ordering it would let the queue
-- reject the order while the script waits for a callback that never comes.
local GDIUnitPrerequisites = {
	e1 = { "barracks" },
	e2 = { "anyhq" },
	e3 = { "barracks" },
	jeep = { "weap" },
	mtnk = { "anyhq" },
}

---@param indices table
---@return cpos
local function Cells(indices)
	local cells = {}
	for _, cell in ipairs(indices) do
		table.insert(cells, CPos.New(cell % 64, math.floor(cell / 64)))
	end
	return cells
end

local Atk1Cells = Cells({
	2831, 2830, 2829, 2767, 2766, 2765,
	2703, 2702, 2701, 2639, 2638, 2637,
})

local DelyCells = Cells({
	2574, 2573, 2572, 2571, 2570, 2569, 2568, 2567,
	2510, 2509, 2508, 2507, 2506, 2505, 2504, 2503,
	2446, 2445, 2444, 2443, 2442, 2441, 2440, 2439,
})

-- Units spawn at the start cell and then attack-move along the path, so they
-- engage everything on the way instead of walking past it.
---@param units actor[]
---@param start any
---@param moves any
local function SendTeam(units, start, moves)
	PendingGDIReinforcementsUntil = DateTime.GameTime + DateTime.Seconds(2)
	-- DateTime.Seconds(0.25) truncates to 0 ticks. Use a quarter second worth
	-- of ticks so the squad is still spaced out.
	Reinforcements.Reinforce(GDI, units, { start }, math.floor(DateTime.Seconds(1) / 4), function(unit)
		unit.Stance = "AttackAnything"
		Utils.Do(moves, function(cell)
			unit.AttackMove(cell)
		end)
		IdleHunt(unit)
	end)
end

---@param def table
local function AttackWave(def)
	if WavesStopped or GDI.HasNoRequiredUnits() then
		return
	end

	SendTeam(def.units, def.start, def.moves)
end

local function FinalWave()
	if WavesStopped or GDI.HasNoRequiredUnits() then
		return
	end

	local units = {}
	Utils.Do(FinalWaveUnits[Difficulty or "normal"], function(unit) table.insert(units, unit) end)

	-- Hard: the 2nd, 3rd, ... final wave is slightly bigger.
	if Difficulty == "hard" then
		for _ = 1, FinalWaveCount do
			Utils.Do(FinalWaveExtraStep, function(unit)
				if #units < FinalWaveMaxUnits then
					table.insert(units, unit)
				end
			end)
		end
	end
	FinalWaveCount = FinalWaveCount + 1

	Media.PlaySpeechNotification(Nod, "EnemyUnitsApproaching")
	SendTeam(units, WaveSpawn,
		{ waypoint1.Location, waypoint4.Location, waypoint5.Location, waypoint9.Location, waypoint8.Location })

	-- On Hard the final wave keeps coming.
	if Difficulty == "hard" then
		Trigger.AfterDelay(DateTime.Seconds(FinalWaveDelay), FinalWave)
	end
end

local function ChinookDrop()
	if WavesStopped or GDI.HasNoRequiredUnits() then
		return
	end

	PendingGDIReinforcementsUntil = DateTime.GameTime + DateTime.Seconds(2)
	local reinforcements = Reinforcements.ReinforceWithTransport(GDI, "tran.in", { "e2", "e2", "e2", "e2", "e2" },
		{ waypoint3.Location, waypoint0.Location }, { waypoint3.Location })

	Utils.Do(reinforcements[2], function(unit)
		unit.Stance = "AttackAnything"
		IdleHunt(unit)
	end)
end

---@return boolean
CheckForSams = function()
	return #Nod.GetActorsByType("sam") >= 3 and Nod.PowerState == "Normal"
end

-- Until minute 20 (Hard: 15) of the mission the southern force (4 ARTY, 6 E1,
-- 6 E3, found by position at start) is protected from the A10s, as if it had
-- not been found yet. Not only those units but also everything within
-- SouthSafeRadius of a living member is skipped, so napalm cannot splash onto
-- them, and the protection follows the units wherever the player moves them.
-- Afterwards they are normal targets.
local SouthSafeUntil = { easy = DateTime.Minutes(20), normal = DateTime.Minutes(20), hard = DateTime.Minutes(15) }
local SouthSafeRadius = 10 * 1024
local SouthGroup = {}

local function InitSouthGroup()
	Utils.Do(Nod.GetActors(), function(actor)
		if actor.HasProperty("Location") and actor.Location.X >= 44 and actor.Location.Y >= 18 then
			table.insert(SouthGroup, actor)
		end
	end)
end

-- Distance in world units (1024 per cell) between two positions.
---@param a cpos
---@param b cpos
local function DistanceBetween(a, b)
	local dx = a.X - b.X
	local dy = a.Y - b.Y
	return math.sqrt(dx * dx + dy * dy)
end

---@param actor actor
---@return boolean
local function IsInAirstrikeSafeZone(actor)
	if DateTime.GameTime >= SouthSafeUntil[Difficulty or "normal"] then
		return false
	end

	for _, member in ipairs(SouthGroup) do
		if not member.IsDead and (member == actor or DistanceBetween(actor.CenterPosition, member.CenterPosition) <= SouthSafeRadius) then
			return true
		end
	end

	return false
end

-- Like GetAirstrikeTarget from campaign.lua (ground attackers, away from
-- SAM sites), but skipping the safe zone.
local function GetNodAirstrikeTarget()
	local candidates = Utils.Where(Nod.GetGroundAttackers(), function(actor)
		return not actor.IsDead and not IsInAirstrikeSafeZone(actor)
	end)

	if #candidates == 0 then
		return nil
	end

	-- Group the candidates into clusters (within 8 cells of a cluster's first
	-- unit) and pick a random CLUSTER, so the biggest army is not the
	-- most likely target.
	local clusters = {}
	Utils.Do(candidates, function(actor)
		for _, cluster in ipairs(clusters) do
			if DistanceBetween(actor.CenterPosition, cluster[1].CenterPosition) <= 8 * 1024 then
				table.insert(cluster, actor)
				return
			end
		end
		table.insert(clusters, { actor })
	end)

	for _ = 1, 6 do
		local cluster = Utils.Random(clusters)
		local target = Utils.Random(cluster).CenterPosition
		local sams = Map.ActorsInCircle(target, WDist.New(8 * 1024), function(actor)
			return actor.Type == "sam" and actor.Owner == Nod and not actor.IsDead
		end)

		-- A SAM without power cannot fire, so it must not shield the target.
		if Nod.PowerState ~= "Normal" or #sams == 0 then
			return target
		end
	end

	return nil
end

local function Airstrike()
	if not BaseTakenOver or AirstrikeDisabled or GDIHQ.IsDead or GDIHQ.Owner ~= GDI
		or not GDIHQ.HasProperty("TargetAirstrike") then
		return
	end

	-- Three powered SAMs stop the strikes (see the "Build 3 SAMs" objective).
	-- Keep checking in case they are lost or the power drops.
	if CheckForSams() then
		Trigger.AfterDelay(DateTime.Seconds(10), Airstrike)
		return
	end

	local target = GetNodAirstrikeTarget()
	if target then
		GDIHQ.TargetAirstrike(target)
		Trigger.AfterDelay(DateTime.Seconds(AirstrikeInterval[Difficulty or "normal"]), Airstrike)
	else
		-- No valid target (none or all under SAM cover): try again shortly.
		Trigger.AfterDelay(DateTime.Seconds(5), Airstrike)
	end
end

-- Hard only, after the first final wave: 2, 3, then 4 extra infantry units.
local function AutoWaveExtras()
	local extras = {}
	if Difficulty ~= "hard" or FinalWaveCount < 1 then
		return extras
	end

	local pool = { "e1", "e2", "e3", "e1" }
	for i = 1, math.min(1 + FinalWaveCount, 4) do
		table.insert(extras, pool[i])
	end
	return extras
end

local function AutoWave()
	if WavesStopped or GDI.HasNoRequiredUnits() then
		return
	end

	local names = AutoTeamNames
	if AutoWaveCount < AutoInfantryOnlyWaves then
		names = AutoInfantryTeamNames
	end
	AutoWaveCount = AutoWaveCount + 1

	local def = TeamDefs[Utils.Random(names)]
	local extras = AutoWaveExtras()
	if #extras > 0 then
		local units = {}
		Utils.Do(def.units, function(unit) table.insert(units, unit) end)
		Utils.Do(extras, function(unit) table.insert(units, unit) end)
		def = { units = units, start = def.start, moves = def.moves }
	end
	AttackWave(def)

	local delays = AutoWaveDelays[Difficulty or "normal"]
	Trigger.AfterDelay(Utils.RandomInteger(DateTime.Seconds(delays.min), DateTime.Seconds(delays.max)), AutoWave)
end

-- Rebuilding of the GDI main base (positions = GDIBaseBuildings).
--  * At the start of production every missing building is queued (all difficulties).
--  * Hard only: production-critical buildings are queued again every time they
--    are killed (OnKilled) and buildings GDI sold for money come back once the
--    economy runs again.
--  * One building at a time, paid up front, placed after its normal build time.
--  * Order by importance (Construction Yard first); the first affordable
--    building in that order is rebuilt next.
--  * Everything except the Construction Yard needs a living Construction Yard.
--  * The site must be free: GDI units are sent away, enemy units are waited out.
local RebuildQueue = {}
local RebuildWorkerRunning = false
local RebuildBusy = false
local RebuildPending = {}
local RebuildPollSeconds = 5
local RebuildSiteTimeoutAttempts = 30
-- Seconds a sold building needs before it counts as gone (sell animation).
local RebuildSoldDelaySeconds = 15

local GDIBuildingPriority = { fact = 1, proc = 2, weap = 3, pyle = 4, hq = 5, nuke = 6, atwr = 7, gtwr = 8, hpad = 9, silo = 10 }
-- Occupied cells (width, height) of each building, used for the free-site check.
local GDIBuildingFootprint = {
	fact = { 3, 3 }, proc = { 3, 4 }, weap = { 3, 3 }, pyle = { 2, 3 }, hq = { 2, 3 },
	nuke = { 2, 3 }, atwr = { 1, 1 }, gtwr = { 1, 1 }, hpad = { 2, 2 }, silo = { 2, 1 },
}

-- Prerequisites the normal GDI queues would enforce. Direct Actor.Create
-- rebuilds must not bypass them.
local GDIBuildingPrerequisites = {
	proc = { "anypower" },
	weap = { "proc" },
	pyle = { "anypower" },
	hq = { "proc" },
	nuke = { "fact" },
	nuk2 = { "anyhq" },
	atwr = { "anyhq" },
	gtwr = { "barracks" },
	hpad = { "proc" },
	silo = { "proc" },
}

---@param buildingType string
---@return boolean
local function CanBuildGDIBuilding(buildingType)
	local prerequisites = GDIBuildingPrerequisites[buildingType]
	return prerequisites == nil or GDI.HasPrerequisites(prerequisites)
end

-- Script rebuilds need a duration without a real production queue.
---@param buildingType string
local function ScriptBuildTime(buildingType)
	local time = Actor.BuildTime(buildingType)

	local power = GDI.PowerState
	if power == "Low" or power == "Critical" then
		time = math.floor(time * 1.5)
	end

	return time
end
-- Hard: restored every time they are killed.
local HardRebuildTypes = { fact = true, proc = true, weap = true, pyle = true, nuke = true, hq = true, hpad = true, silo = true }
-- Hard, while GDI has no harvester: only these are rebuilt (money is needed for the harvester).
local EconomyRebuildTypes = { fact = true, proc = true, weap = true, nuke = true }

---@param building actor
---@return string
local function BuildingKey(building)
	return building.type .. ":" .. building.pos.X .. "," .. building.pos.Y
end

---@param building actor
local function GDIBuildingExists(building)
	local exists = false
	Utils.Do(GDI.GetActorsByType(building.type), function(actor)
		if not actor.IsDead and actor.Location.X == building.pos.X and actor.Location.Y == building.pos.Y then
			exists = true
		end
	end)
	return exists
end

---@param buildingType string
---@param pos cpos
---@return boolean
local function IsMainBaseBuilding(buildingType, pos)
	for _, building in ipairs(GDIBaseBuildings) do
		if building.type == buildingType and building.pos.X == pos.X and building.pos.Y == pos.Y then
			return true
		end
	end
	return false
end

-- Ground units standing on the building site (aircraft do not block).
---@param building actor
---@param ignore any
local function BlockingUnits(building, ignore)
	local size = GDIBuildingFootprint[building.type] or { 2, 2 }
	local topLeft = WPos.New(building.pos.X * 1024, building.pos.Y * 1024, 0)
	local bottomRight = WPos.New((building.pos.X + size[1]) * 1024, (building.pos.Y + size[2]) * 1024, 0)
	return Map.ActorsInBox(topLeft, bottomRight, function(actor)
		return actor ~= ignore and not actor.IsDead and actor.HasProperty("Move") and not actor.HasProperty("Land")
	end)
end

-- Immobile actors (buildings, walls, wrecks) block a rebuild site. Movable
-- units are handled by ClearBuildingSite instead.
---@param building actor
local function FixedSiteBlocker(building)
	local size = GDIBuildingFootprint[building.type] or { 2, 2 }
	local topLeft = WPos.New(building.pos.X * 1024, building.pos.Y * 1024, 0)
	local bottomRight = WPos.New((building.pos.X + size[1]) * 1024, (building.pos.Y + size[2]) * 1024, 0)
	local blocker = nil
	Utils.Do(Map.ActorsInBox(topLeft, bottomRight), function(actor)
		if actor.IsDead or not actor.IsInWorld then
			return
		end
		-- Movable actors, including aircraft, are handled by BlockingUnits
		-- and must not turn a site into a permanent blocker.
		if actor.HasProperty("Move") then
			return
		end
		blocker = actor
	end)
	return blocker
end

---@param building actor
---@return boolean
local function PermanentSiteBlocker(building)
	return FixedSiteBlocker(building) ~= nil
end

-- Sends GDI units off the site; returns true if the site is free. Units of
-- other players cannot be moved, the rebuild simply waits for them to leave.
---@param building actor
---@param ignore any
local function ClearBuildingSite(building, ignore)
	if PermanentSiteBlocker(building) then
		return false
	end

	local size = GDIBuildingFootprint[building.type] or { 2, 2 }
	local free = true
	Utils.Do(BlockingUnits(building, ignore), function(unit)
		free = false
		if unit.Owner == GDI then
			unit.Move(CPos.New(building.pos.X, building.pos.Y + size[2] + 2))
		end
	end)
	return free
end

-- A captured (or otherwise permanently blocked) original site must not keep
-- GDI from restoring a building. Search a nearby free cell for the same
-- footprint instead of overbuilding the blocker. The plan is updated so later
-- existence checks and kill/capture handlers use the new site.
local AlternativeSiteSearchRadius = 10

---@param buildingType string
local function FootprintFor(buildingType)
	return GDIBuildingFootprint[buildingType] or { 2, 2 }
end

---@param aPos cpos
---@param aSize table
---@param bPos cpos
---@param bSize table
---@return boolean
local function FootprintsOverlap(aPos, aSize, bPos, bSize)
	return aPos.X < bPos.X + bSize[1] and bPos.X < aPos.X + aSize[1]
		and aPos.Y < bPos.Y + bSize[2] and bPos.Y < aPos.Y + aSize[2]
end

---@param cell cpos
local function IsTerrainBuildable(cell)
	-- C&C buildings use TerrainTypes Clear,Road. Out-of-map cells throw in the
	-- engine; catch that instead of relying on a separate bounds API.
	local ok, terrain = pcall(Map.TerrainType, cell)
	return ok and (terrain == "Clear" or terrain == "Road")
end

---@param site actor
---@param ignoreType string
---@param ignorePos cpos
---@return boolean
local function IsPlannedFootprintFree(site, ignoreType, ignorePos)
	local size = FootprintFor(site.type)
	for _, planned in ipairs(GDIBaseBuildings) do
		local isIgnored = planned.type == ignoreType
			and planned.pos.X == ignorePos.X and planned.pos.Y == ignorePos.Y
		if not isIgnored and FootprintsOverlap(site.pos, size, planned.pos, FootprintFor(planned.type)) then
			return false
		end
	end
	return true
end

---@param site actor
---@param ignoreType string
---@param ignorePos any
---@return boolean
local function IsVacantSite(site, ignoreType, ignorePos)
	if not IsPlannedFootprintFree(site, ignoreType, ignorePos) then
		return false
	end

	local size = FootprintFor(site.type)
	for x = site.pos.X, site.pos.X + size[1] - 1 do
		for y = site.pos.Y, site.pos.Y + size[2] - 1 do
			if not IsTerrainBuildable(CPos.New(x, y)) then
				return false
			end
		end
	end

	-- Do not move units for an alternative site: pick one that is already free.
	return FixedSiteBlocker(site) == nil and #BlockingUnits(site) == 0
end

---@param building actor
local function FindAlternativeSite(building)
	local origin = building.pos
	local candidates = {}
	for dx = -AlternativeSiteSearchRadius, AlternativeSiteSearchRadius do
		for dy = -AlternativeSiteSearchRadius, AlternativeSiteSearchRadius do
			if dx ~= 0 or dy ~= 0 then
				table.insert(candidates, {
					dx = dx,
					dy = dy,
					ring = math.max(math.abs(dx), math.abs(dy)),
					order = math.abs(dx) + math.abs(dy),
				})
			end
		end
	end

	table.sort(candidates, function(a, b)
		if a.ring ~= b.ring then
			return a.ring < b.ring
		end
		if a.order ~= b.order then
			return a.order < b.order
		end
		if a.dy ~= b.dy then
			return a.dy < b.dy
		end
		return a.dx < b.dx
	end)

	for _, candidate in ipairs(candidates) do
		local site = { type = building.type, pos = CPos.New(origin.X + candidate.dx, origin.Y + candidate.dy) }
		if IsVacantSite(site, building.type, origin) then
			return site.pos
		end
	end

	return nil
end

---@param building actor
---@param newPos any
local function RelocateRebuildSite(building, newPos)
	local oldPos = building.pos
	local exactMatch = nil
	local planEntries = 0
	for _, planned in ipairs(GDIBaseBuildings) do
		if planned.type == building.type then
			planEntries = planEntries + 1
			if planned.pos.X == oldPos.X and planned.pos.Y == oldPos.Y then
				exactMatch = planned
			end
		end
	end

	if exactMatch ~= nil then
		exactMatch.pos = newPos
	elseif planEntries == 1 then
		-- Emergency rebuilds can start from a position that already moved
		-- away from the plan; follow the single plan entry for this type. Do
		-- not move a plan whose current site still has a live building.
		for _, planned in ipairs(GDIBaseBuildings) do
			if planned.type == building.type then
				local occupied = false
				for _, actor in ipairs(GDI.GetActorsByType(planned.type)) do
					if not actor.IsDead and actor.Location.X == planned.pos.X
						and actor.Location.Y == planned.pos.Y then
						occupied = true
						break
					end
				end
				if not occupied then
					planned.pos = newPos
				end
				break
			end
		end
	end

	building.pos = newPos
end

---@param actor actor
local function RegisterGDIBuilding(actor)
	Trigger.OnDamaged(actor, PullDefenders)

	if Difficulty == "hard" then
		local info = { type = actor.Type, pos = actor.Location }
		if HardRebuildTypes[info.type] and IsMainBaseBuilding(info.type, info.pos) then
			Trigger.OnKilled(actor, function()
				QueueGDIRebuild(info, false)
			end)
			Trigger.OnCapture(actor, function(_, _, oldOwner, newOwner)
				if oldOwner == GDI and newOwner ~= GDI then
					QueueGDIRebuild(info, false)
				end
			end)
		end
	end
end

local function StartRebuildWorker()
	if RebuildWorkerRunning or not GDIProductionStarted then
		return
	end

	RebuildWorkerRunning = true
	Trigger.AfterDelay(DateTime.Seconds(1), ProcessGDIRebuild)
end

---@param building actor
---@param sold boolean
QueueGDIRebuild = function(building, sold)
	local key = BuildingKey(building)
	for _, entry in ipairs(RebuildQueue) do
		if BuildingKey(entry.building) == key then
			return
		end
	end

	local due = nil
	if sold then
		due = DateTime.GameTime + DateTime.Seconds(RebuildSoldDelaySeconds)
	end

	table.insert(RebuildQueue, { building = building, sold = sold, due = due })
	StartRebuildWorker()
end

-- Called once when GDI production starts: queue everything that is missing.
local function StartGDIRebuild()
	for _, building in ipairs(GDIBaseBuildings) do
		if not GDIBuildingExists(building) then
			QueueGDIRebuild(building, false)
		end
	end
end

-- Power plants can be lost after StartGDIRebuild has already run. Without
-- anypower the tech-gated rebuilds and the emergency refinery would stall.
local function EnsurePowerPlants()
	if GDI.PowerState == "Normal" then
		return
	end

	for _, building in ipairs(GDIBaseBuildings) do
		if building.type == "nuke" and not GDIBuildingExists(building) then
			QueueGDIRebuild(building, false)
		end
	end
end

-- HQ/EYE is the only anyhq source. If both are lost, E2 and MTNK can never be
-- produced again; keep the main-base HQ in the rebuild queue.
local function EnsureHQ()
	if #GDI.GetActorsByType("hq") > 0 or #GDI.GetActorsByType("eye") > 0 then
		return
	end

	for _, building in ipairs(GDIBaseBuildings) do
		if building.type == "hq" then
			QueueGDIRebuild(building, false)
			return
		end
	end
end

-- Without the airfield, Orcas cannot land and repair. Rebuild it on every
-- difficulty, not only when StartGDIRebuild runs once.
local function EnsureAirfield()
	if #GDI.GetActorsByType("hpad") > 0 then
		return
	end

	for _, building in ipairs(GDIBaseBuildings) do
		if building.type == "hpad" then
			QueueGDIRebuild(building, false)
			return
		end
	end
end

-- FACT is not in the build menu. Build an MCV in the Weapons Factory, drive
-- it to the old yard site and deploy it there with the regular transform.
local FactMcv = nil

---@param building actor
---@param attempt any
local function FinishGDIFact(building, attempt)
	local key = BuildingKey(building)
	local function ClearState()
		RebuildPending[key] = nil
		RebuildBusy = false
		FactMcv = nil
	end

	if not RebuildPending[key] then
		FactMcv = nil
		return
	end

	if GDI.HasNoRequiredUnits() or #GDI.GetActorsByType("fact") > 0 then
		ClearState()
		return
	end

	-- A captured building can occupy the original yard site. Move the plan to
	-- the nearest free footprint before ordering an MCV.
	if PermanentSiteBlocker(building) then
		local newPos = FindAlternativeSite(building)
		if newPos ~= nil then
			local oldKey = key
			RelocateRebuildSite(building, newPos)
			if RebuildPending[oldKey] then
				RebuildPending[oldKey] = nil
				key = BuildingKey(building)
				RebuildPending[key] = true
			end
		end
	end

	if PermanentSiteBlocker(building) or not ClearBuildingSite(building, FactMcv) then
		if attempt < RebuildSiteTimeoutAttempts then
			Trigger.AfterDelay(DateTime.Seconds(3), function()
				FinishGDIFact(building, attempt + 1)
			end)
		else
			ClearState()
			QueueGDIRebuild(building, false)
		end
		return
	end

	-- Get an MCV from the real production queue (or reuse an existing one).
	if FactMcv == nil or FactMcv.IsDead or FactMcv.Type ~= "mcv" then
		FactMcv = GDI.GetActorsByType("mcv")[1]
		if FactMcv == nil then
			local weapons = GDI.GetActorsByType("weap")
			if #weapons == 0 then
				-- Wait for the worker to restore a factory; do not block it.
				ClearState()
				QueueGDIRebuild(building, false)
				return
			end

			local queued = weapons[1].Build({ "mcv" }, function(units)
				if not RebuildPending[key] then
					return
				end

				local mcv = units[1]
				-- A stale callback can deliver a different product. Only a
				-- real MCV may be moved and deployed.
				if mcv == nil or mcv.IsDead or mcv.Type ~= "mcv" then
					Trigger.AfterDelay(DateTime.Seconds(5), function()
						FinishGDIFact(building, attempt)
					end)
					return
				end

				FactMcv = mcv
				Trigger.AfterDelay(DateTime.Seconds(1), function()
					FinishGDIFact(building, attempt)
				end)
			end)

			if queued then
				-- The real queue pays for the MCV. Retry if the factory is
				-- lost before the callback fires.
				Trigger.AfterDelay(DateTime.Seconds(240), function()
					if RebuildPending[key] and FactMcv == nil then
						FinishGDIFact(building, attempt)
					end
				end)
			else
				Trigger.AfterDelay(DateTime.Seconds(5), function()
					FinishGDIFact(building, attempt)
				end)
			end
			return
		end
	end

	local mcv = FactMcv
	if mcv == nil or mcv.IsDead or mcv.Type ~= "mcv" then
		FactMcv = nil
		Trigger.AfterDelay(DateTime.Seconds(5), function()
			FinishGDIFact(building, attempt)
		end)
		return
	end

	-- Transforms.Offset is -1,-1, so park the MCV one cell down-right of the
	-- intended FACT origin.
	local mcvPos = CPos.New(building.pos.X + 1, building.pos.Y + 1)
	if mcv.Location.X ~= mcvPos.X or mcv.Location.Y ~= mcvPos.Y or not mcv.IsIdle then
		if mcv.IsIdle then
			mcv.Move(mcvPos)
		end

		if attempt < RebuildSiteTimeoutAttempts then
			Trigger.AfterDelay(DateTime.Seconds(2), function()
				FinishGDIFact(building, attempt + 1)
			end)
		else
			ClearState()
			QueueGDIRebuild(building, false)
		end
		return
	end

	mcv.Deploy()

	Trigger.AfterDelay(DateTime.Seconds(2), function()
		local fact = GDI.GetActorsByType("fact")[1]
		if fact ~= nil then
			RegisterGDIBuilding(fact)
			ClearState()
		elseif attempt < RebuildSiteTimeoutAttempts then
			FinishGDIFact(building, attempt + 1)
		else
			ClearState()
			QueueGDIRebuild(building, false)
		end
	end)
end

-- Pays now, places the building after its build time (retrying while the site
-- is blocked; after RebuildSiteTimeoutAttempts tries the money is refunded and
-- the building queued again).
---@param building actor
local function PlaceGDIBuilding(building)
	RebuildPending[BuildingKey(building)] = true
	RebuildBusy = true

	-- FACT: the MCV is paid and produced by the normal Weapons Factory queue.
	if building.type == "fact" then
		FinishGDIFact(building, 0)
		return
	end

	SpendGDIFunds(Actor.Cost(building.type))

	Trigger.AfterDelay(ScriptBuildTime(building.type), function()
		FinishGDIBuilding(building, 0)
	end)
end

---@param building actor
---@param attempt any
FinishGDIBuilding = function(building, attempt)
	local key = BuildingKey(building)

	if building.type == "fact" then
		FinishGDIFact(building, attempt)
		return
	end

	-- The mission may already have been decided while this rebuild was in
	-- flight. Do not create a building after the last required GDI actor died.
	if GDI.HasNoRequiredUnits() then
		RebuildPending[key] = nil
		RebuildBusy = false
		return
	end

	if GDIBuildingExists(building) then
		RebuildPending[key] = nil
		RebuildBusy = false
		return
	end

	-- The yard or the required tech can disappear while the paid rebuild is
	-- in flight. Refund and keep the entry queued instead of creating it.
	if building.type ~= "fact" and #GDI.GetActorsByType("fact") == 0 then
		GDI.Cash = GDI.Cash + Actor.Cost(building.type)
		RebuildPending[key] = nil
		RebuildBusy = false
		QueueGDIRebuild(building, false)
		return
	end

	if not CanBuildGDIBuilding(building.type) then
		GDI.Cash = GDI.Cash + Actor.Cost(building.type)
		RebuildPending[key] = nil
		RebuildBusy = false
		QueueGDIRebuild(building, false)
		return
	end

	-- The original site may be permanently blocked by a captured building.
	-- Move to the nearest free footprint instead of overbuilding it.
	if PermanentSiteBlocker(building) then
		local newPos = FindAlternativeSite(building)
		if newPos ~= nil then
			local oldKey = key
			RelocateRebuildSite(building, newPos)
			if RebuildPending[oldKey] then
				RebuildPending[oldKey] = nil
				key = BuildingKey(building)
				RebuildPending[key] = true
			end
		end
	end

	if not ClearBuildingSite(building) then
		if attempt >= RebuildSiteTimeoutAttempts then
			GDI.Cash = GDI.Cash + Actor.Cost(building.type)
			RebuildPending[key] = nil
			RebuildBusy = false
			QueueGDIRebuild(building, false)
			return
		end

		Trigger.AfterDelay(DateTime.Seconds(3), function()
			FinishGDIBuilding(building, attempt + 1)
		end)
		return
	end

	RegisterGDIBuilding(Actor.Create(building.type, true, { Owner = GDI, Location = building.pos }))
	RebuildPending[key] = nil
	RebuildBusy = false
end

local function PickRebuildCandidate()
	local now = DateTime.GameTime
	local hard = Difficulty == "hard"
	local yardAlive = #GDI.GetActorsByType("fact") > 0
	local noHarvester = #GDI.GetActorsByType("harv") == 0
	local eligible = {}

	for _, entry in ipairs(RebuildQueue) do
		local buildingType = entry.building.type
		local ok = (entry.due == nil or now >= entry.due) and not GDIBuildingExists(entry.building)

		if ok and buildingType ~= "fact" and not yardAlive then
			ok = false
		end
		if ok and not CanBuildGDIBuilding(buildingType) then
			ok = false
		end
		-- A permanently blocked site is still rebuildable if a nearby free
		-- footprint exists. Relocate once here so the search does not run on
		-- every rebuild poll; Finish* handles a blocker that appears later.
		if ok and PermanentSiteBlocker(entry.building) then
			local newPos = FindAlternativeSite(entry.building)
			if newPos == nil then
				ok = false
			else
				RelocateRebuildSite(entry.building, newPos)
			end
		end
		if ok and hard and (NoHarvesterSince ~= nil or noHarvester) and (entry.sold or not EconomyRebuildTypes[buildingType]) then
			ok = false
		end
		if ok and buildingType == "proc" and RefineryBusy then
			ok = false
		end
		if ok and buildingType == "fact" and #GDI.GetActorsByType("weap") == 0
			and #GDI.GetActorsByType("mcv") == 0 then
			ok = false
		end

		if ok then
			table.insert(eligible, entry)
		end
	end

	table.sort(eligible, function(a, b)
		return GDIBuildingPriority[a.building.type] < GDIBuildingPriority[b.building.type]
	end)

	for _, entry in ipairs(eligible) do
		local cost = Actor.Cost(entry.building.type)
		if GDIFunds() >= cost then
			return entry
		end
	end

	return nil
end

ProcessGDIRebuild = function()
	if GDI.HasNoRequiredUnits() then
		RebuildWorkerRunning = false
		return
	end

	if RebuildBusy then
		Trigger.AfterDelay(DateTime.Seconds(2), ProcessGDIRebuild)
		return
	end

	-- Drop entries whose building exists again (keep sold ones until due).
	local now = DateTime.GameTime
	local remaining = {}
	for _, entry in ipairs(RebuildQueue) do
		if (entry.due ~= nil and now < entry.due) or not GDIBuildingExists(entry.building) then
			table.insert(remaining, entry)
		end
	end
	RebuildQueue = remaining

	if #RebuildQueue == 0 then
		RebuildWorkerRunning = false
		return
	end

	local candidate = PickRebuildCandidate()
	if candidate ~= nil then
		local rest = {}
		for _, entry in ipairs(RebuildQueue) do
			if entry ~= candidate then
				table.insert(rest, entry)
			end
		end
		RebuildQueue = rest
		PlaceGDIBuilding(candidate.building)
	end

	Trigger.AfterDelay(DateTime.Seconds(RebuildPollSeconds), ProcessGDIRebuild)
end

-- Only units that can receive a scripted AttackMove count. Harvesters
-- queued on the vehicle factory do not count against the group size.
---@return integer
local function CountAttackGroupUnits()
	local count = 0
	for _, actor in ipairs(ProducedGDIUnits) do
		if not actor.IsDead and CanAttackMove(actor) then
			count = count + 1
		end
	end
	return count
end

-- Sends the oldest produced units as one attack group once the pool holds the
-- defender reserve plus a full group. Routes are the scripted wave routes.
local GroupRoutes = { "atk2", "atk5" }

local function TrySendGroup()
	if BaseDefenseTriggered or DateTime.GameTime < NextGroupTime then
		return
	end

	local difficulty = Difficulty or "normal"
	local size = AttackGroupSize[difficulty]

	-- A harvester queued on the vehicle factory would otherwise take a group
	-- slot and never be attack-moved. It stays in the defender pool.
	local movable = {}
	local remaining = {}
	for _, unit in ipairs(ProducedGDIUnits) do
		if CanAttackMove(unit) then
			table.insert(movable, unit)
		else
			table.insert(remaining, unit)
		end
	end

	if #movable < size + DefenderReserve[difficulty] then
		return
	end

	NextGroupTime = DateTime.GameTime + DateTime.Seconds(AttackGroupCooldown[difficulty])

	local moves = TeamDefs[Utils.Random(GroupRoutes)].moves
	local sent = 0
	for _, unit in ipairs(movable) do
		if sent < size then
			sent = sent + 1
			unit.Stance = "AttackAnything"
			Utils.Do(moves, function(cell)
				unit.AttackMove(cell)
			end)
			IdleHunt(unit)
		else
			table.insert(remaining, unit)
		end
	end
	ProducedGDIUnits = remaining
end

-- A GDI building or harvester was hit: the waiting defenders attack-move to the
-- attacker and return to where they stood. Not repeated for a few seconds.
---@param actor actor
---@param attacker actor
---@param damage integer
PullDefenders = function(actor, attacker, damage)
	if BaseDefenseTriggered or DateTime.GameTime < DefenseLockUntil then
		return
	end

	-- RepairableBuilding reports repair steps as negative damage with the
	-- building itself as the attacker. Neither is an enemy attack.
	if damage == nil or damage <= 0 or attacker == nil or attacker == actor
		or attacker.IsDead or not attacker.HasProperty("Location") then
		return
	end

	DefenseLockUntil = DateTime.GameTime + DateTime.Seconds(DefenseLockoutSeconds)

	local target = attacker.Location

	Utils.Do(ProducedGDIUnits, function(unit)
		if not unit.IsDead and CanAttackMove(unit) then
			local home = unit.Location
			unit.Stop()
			unit.AttackMove(target)
			unit.Move(home)
		end
	end)

	-- Orcas hover where they stop and never go back by themselves, so they are
	-- sent home to the helipad (landing there also repairs them) after the attack.
	Utils.Do(GDI.GetActorsByType("orca"), function(orca)
		if not orca.IsDead and not IsOrcaRetreating(orca) then
			orca.Stop()
			orca.AttackMove(target)
			orca.ReturnToBase()
		end
	end)
end

-- Register the defender reaction for every harvester, including replacements
-- built after setup and free harvesters spawned by a new refinery.
local RegisteredHarvesters = {}
-- Fallback for engines without the ActorID script property (older DLLs):
-- keep a list and compare with == instead of crashing on a missing property.
local RegisteredHarvesterList = {}

-- Actor wrappers do not have stable Lua table identity across callbacks.
-- Key by the stable ActorID when the running engine exposes it. The ID is
-- read only here, on the living actor at registration: after disposal the
-- engine no longer exposes ActorID, so HasProperty would answer false and
-- a dead actor added to the fallback list would leak. The captured key is
-- reused by the OnKilled cleanup instead of re-reading the dead actor.
---@param harv actor
local function RegisteredHarvesterKey(harv)
	if harv == nil then return nil end
	local ok, id = pcall(function() return harv.ActorID end)
	if ok and id ~= nil then return id end
	return nil
end

---@param harv actor
local function RegisterHarvesterDefense(harv)
	-- IsDead is a BaseActorProperty and stays readable after disposal.
	if harv == nil or harv.IsDead then
		return
	end
	local key = RegisteredHarvesterKey(harv)
	if key ~= nil then
		if RegisteredHarvesters[key] then return end
		RegisteredHarvesters[key] = true
		Trigger.OnKilled(harv, function()
			RegisteredHarvesters[key] = nil
		end)
	else
		for _, other in ipairs(RegisteredHarvesterList) do
			if other == harv then return end
		end
		table.insert(RegisteredHarvesterList, harv)
		Trigger.OnKilled(harv, function()
			for i = #RegisteredHarvesterList, 1, -1 do
				if RegisteredHarvesterList[i] == harv then
					table.remove(RegisteredHarvesterList, i)
				end
			end
		end)
	end
	Trigger.OnDamaged(harv, PullDefenders)
end

-- An Orca that lost more than 75 % of its health flies home to the helipad to
-- be repaired and is left out of further attacks until it is repaired
-- (OrcaWatch). Without a helipad it keeps fighting.
local OrcaRetreating = {}

---@param orca actor
---@return boolean
IsOrcaRetreating = function(orca)
	for _, other in ipairs(OrcaRetreating) do
		if other == orca then
			return true
		end
	end
	return false
end

---@param orca actor
---@param retreating boolean
local function SetOrcaRetreating(orca, retreating)
	local list = {}
	for _, other in ipairs(OrcaRetreating) do
		if other ~= orca and not other.IsDead then
			table.insert(list, other)
		end
	end
	if retreating then
		table.insert(list, orca)
	end
	OrcaRetreating = list
end

---@param orca actor
local function OrcaDamaged(orca)
	if orca.IsDead or IsOrcaRetreating(orca) then
		return
	end

	if orca.Health * 4 > orca.MaxHealth or #GDI.GetActorsByType("hpad") == 0 then
		return
	end

	SetOrcaRetreating(orca, true)
	orca.Stop()
	orca.ReturnToBase()
end

local function OrcaWatch()
	if GDI.HasNoRequiredUnits() then
		return
	end

	Trigger.AfterDelay(DateTime.Seconds(5), OrcaWatch)

	Utils.Do(GDI.GetActorsByType("orca"), function(orca)
		if not IsOrcaRetreating(orca) then
			return
		end

		if #GDI.GetActorsByType("hpad") == 0 then
			-- The pad is gone, so the retreat can never finish. Clear the flag;
			-- only the base alarm turns this into an active hunt.
			SetOrcaRetreating(orca, false)
			if BaseDefenseTriggered then
				IdleHunt(orca)
			end
		elseif orca.Health * 10 >= orca.MaxHealth * 9 then
			SetOrcaRetreating(orca, false)
			if BaseDefenseTriggered then
				IdleHunt(orca)
			end
		end
	end)
end

-- Orcas from the helipad defend the base: they wait on the pad and join
-- PullDefenders / the main-base alarm. SAMs are the counter.
local MaxOrcas = { easy = 1, normal = 2, hard = 3 }

-- Forward declaration: the watchdog is defined below but registered from
-- inside ProduceOrca. Without this the name resolves to a nil global.
local WatchOrcaProduction

local function ProduceOrca()
	if GDI.HasNoRequiredUnits() then
		return
	end

	local retry = function() ProduceOrca() end
	if OrcaBusy ~= nil then
		return
	end

	local pads = GDI.GetActorsByType("hpad")

	-- Same economy rule as ProduceGDIUnit: no harvester, no new units. ORCA
	-- also needs anyhq, so a rejected order must not occupy the Orca slot.
	if #pads == 0 or #GDI.GetActorsByType("harv") == 0
		or not GDI.HasPrerequisites({ "anyhq" })
		or #GDI.GetActorsByType("orca") >= MaxOrcas[Difficulty or "normal"] then
		Trigger.AfterDelay(DateTime.Seconds(15), retry)
		return
	end

	local stamp = DateTime.GameTime
	OrcaBusy = stamp
	local queued = pads[1].Build({ "orca" }, function(units)
		if OrcaBusy ~= stamp then
			return
		end

		OrcaBusy = nil
		Utils.Do(units, function(orca)
			if orca.Type ~= "orca" then
				return
			end

			orca.Stance = "AttackAnything"
			Trigger.OnDamaged(orca, OrcaDamaged)
			if BaseDefenseTriggered then
				IdleHunt(orca)
			end
		end)
		Trigger.AfterDelay(DateTime.Seconds(10), retry)
	end)

	if queued then
		-- Watchdog for a pad destroyed mid-build.
		Trigger.AfterDelay(DateTime.Seconds(240), function()
			WatchOrcaProduction(stamp, pads[1])
		end)
	else
		OrcaBusy = nil
		Trigger.AfterDelay(DateTime.Seconds(15), retry)
	end
end

---@param unitType string
---@return boolean
local function CanProduceGDIUnit(unitType)
	local prerequisites = GDIUnitPrerequisites[unitType]
	return prerequisites == nil or GDI.HasPrerequisites(prerequisites)
end

-- IsProducing is queue-wide and can stay true because of an unrelated order
-- on the same factory. Keep a hard cap so a lost callback cannot block the
-- production slot forever.
local ProductionWatchdogMaxChecks = 4

---@param buildingType string
---@param stamp any
---@param factory actor
---@param unitType string
---@param checks any
local function WatchGDIProduction(buildingType, stamp, factory, unitType, checks)
	checks = checks or 0
	if ProductionBusy[buildingType] ~= stamp then
		return
	end

	-- A valid order can take longer than the watchdog interval (money,
	-- blocked exit). Only treat it as lost once the factory is gone or no
	-- longer reports this exact product.
	local stillProducing = factory ~= nil and not factory.IsDead and factory.Owner == GDI and factory.IsInWorld
		and factory.HasProperty("IsProducing") and factory.IsProducing(unitType)
	if stillProducing and checks < ProductionWatchdogMaxChecks then
		Trigger.AfterDelay(DateTime.Seconds(240), function()
			WatchGDIProduction(buildingType, stamp, factory, unitType, checks + 1)
		end)
		return
	end

	-- Give a just-finished queue one more frame to deliver its callback.
	Trigger.AfterDelay(DateTime.Seconds(1), function()
		if ProductionBusy[buildingType] == stamp then
			ProductionBusy[buildingType] = nil
			ProduceGDIUnit(buildingType)
		end
	end)
end

---@param stamp any
---@param pad actor
---@param checks any
WatchOrcaProduction = function(stamp, pad, checks)
	checks = checks or 0
	if OrcaBusy ~= stamp then
		return
	end

	local stillProducing = pad ~= nil and not pad.IsDead and pad.Owner == GDI and pad.IsInWorld
		and pad.HasProperty("IsProducing") and pad.IsProducing("orca")
	if stillProducing and checks < ProductionWatchdogMaxChecks then
		Trigger.AfterDelay(DateTime.Seconds(240), function()
			WatchOrcaProduction(stamp, pad, checks + 1)
		end)
		return
	end

	Trigger.AfterDelay(DateTime.Seconds(1), function()
		if OrcaBusy == stamp then
			OrcaBusy = nil
			ProduceOrca()
		end
	end)
end

-- Real production through the GDI Barracks / Weapons Factory. Produced units
-- stay in the base as defenders; once the main base is attacked they hunt.
---@param buildingType string
ProduceGDIUnit = function(buildingType)
	if GDI.HasNoRequiredUnits() then
		return
	end

	local retry = function() ProduceGDIUnit(buildingType) end
	if ProductionBusy[buildingType] ~= nil then
		return
	end

	local factories = GDI.GetActorsByType(buildingType)

	-- Production depends on the economy: no harvester, no new units.
	if #factories == 0 or #GDI.GetActorsByType("harv") == 0
		or CountAttackGroupUnits() >= MaxProducedUnits[Difficulty or "normal"] then
		TrySendGroup()
		Trigger.AfterDelay(DateTime.Seconds(10), retry)
		return
	end

	local types = GDIProductionTypes[buildingType]
	local unitType
	for _ = 1, #types do
		local candidate = table.remove(types, 1)
		table.insert(types, candidate)
		if CanProduceGDIUnit(candidate) then
			unitType = candidate
			break
		end
	end
	if unitType == nil then
		Trigger.AfterDelay(DateTime.Seconds(10), retry)
		return
	end

	local stamp = DateTime.GameTime
	local queued = factories[1].Build({ unitType }, function(units)
		-- Ignore a late callback after the watchdog below already moved on.
		if ProductionBusy[buildingType] ~= stamp then
			return
		end

		ProductionBusy[buildingType] = nil
		Utils.Do(units, function(unit)
			-- A rejected order can make the same factory deliver a different
			-- product later. Never treat that product as the requested unit.
			if unit.Type == unitType and unit.HasProperty("AttackMove") then
				table.insert(ProducedGDIUnits, unit)
				if BaseDefenseTriggered then
					IdleHunt(unit)
				end
			end
		end)
		TrySendGroup()
		Trigger.AfterDelay(DateTime.Seconds(5), retry)
	end)

	if queued then
		ProductionBusy[buildingType] = stamp

		-- Watchdog: a factory destroyed mid-build never calls back.
		Trigger.AfterDelay(DateTime.Seconds(240), function()
			WatchGDIProduction(buildingType, stamp, factories[1], unitType)
		end)
	else
		Trigger.AfterDelay(DateTime.Seconds(5), retry)
	end
end

-- If GDI has lost its last harvester it (1) builds a new one at the
-- Weapons Factory, (2) without a factory re-creates the refinery (a new
-- refinery brings a free harvester), (3) sells buildings for money (never the
-- Construction Yard, HQ, Weapons Factory or Refinery; power plants only last
-- and only while power stays sufficient), (4) as a last resort all
-- GDI ground units and Orcas attack (not on Easy).
local EconomySellOrder = { "silo", "gtwr", "atwr", "pyle", "hpad" }
-- Power plants are sold last and only while the remaining power still covers
-- the drain (never the HQ: it is not in any sell list).
local PowerPlantType = "nuke"
local PowerPlantOutput = 100
-- PROC stores 1000 resources, SILO stores 3000 (structures.yaml). Do not
-- sell a silo if that would destroy stored resources.
local SiloCapacity = 3000
local EconomyGraceSeconds = 30
local EconomySellCooldownSeconds = 20
local GDIRefineryPosition = CPos.New(45, 6)
local HarvesterBuilding = false
local LastEconomySale = -100000
local AllOutAttackStarted = false

GDIFunds = function()
	return GDI.Cash + GDI.Resources
end

-- Spend stored resources first, then cash, matching PlayerResources.TakeCash.
---@param amount integer
SpendGDIFunds = function(amount)
	local fromResources = math.min(GDI.Resources, amount)
	GDI.Resources = GDI.Resources - fromResources
	GDI.Cash = GDI.Cash - (amount - fromResources)
end

---@param factory actor
---@param stamp any
---@param checks any
local function WatchGDIHarvester(factory, stamp, checks)
	checks = checks or 0
	if HarvesterStamp ~= stamp then
		return
	end

	local stillProducing = factory ~= nil and not factory.IsDead and factory.Owner == GDI and factory.IsInWorld
		and factory.HasProperty("IsProducing") and factory.IsProducing("harv")
	if stillProducing and checks < 10 then
		Trigger.AfterDelay(DateTime.Seconds(120), function()
			WatchGDIHarvester(factory, stamp, checks + 1)
		end)
		return
	end

	Trigger.AfterDelay(DateTime.Seconds(1), function()
		if HarvesterStamp == stamp then
			HarvesterStamp = nil
			HarvesterBuilding = false
		end
	end)
end

---@param factory actor
local function BuildGDIHarvester(factory)
	if HarvesterBuilding then
		return
	end

	HarvesterBuilding = true
	local stamp = DateTime.GameTime
	HarvesterStamp = stamp

	local queued = factory.Build({ "harv" }, function(units)
		if HarvesterStamp ~= stamp then
			return
		end

		HarvesterStamp = nil
		HarvesterBuilding = false
		Utils.Do(units, function(unit)
			-- A cancelled HARV order can let this callback receive a later
			-- Jeep/MCV from the same factory. Only real harvesters may call
			-- FindResources().
			if unit.Type == "harv" then
				RegisterHarvesterDefense(unit)
				unit.FindResources()
			end
		end)
	end)

	if queued then
		Trigger.AfterDelay(DateTime.Seconds(120), function()
			WatchGDIHarvester(factory, stamp)
		end)
	else
		HarvesterStamp = nil
		HarvesterBuilding = false
	end
end

-- Creates the refinery at `position` (paid, after its build time). A fresh
-- refinery spawns a free harvester. If the money was spent in the meantime
-- the refinery is not dropped: the payment is retried (RefineryPayAttempts).
local RefineryPayAttempts = 12
---@param position cpos
---@param delay number
---@param attempt any
local function CreateGDIRefinery(position, delay, attempt)
	attempt = attempt or 0
	RefineryBusy = true
	Trigger.AfterDelay(delay, function()
		if GDI.HasNoRequiredUnits() then
			RefineryBusy = false
			return
		end

		local site = { type = "proc", pos = position }
		if PermanentSiteBlocker(site) then
			local newPos = FindAlternativeSite(site)
			if newPos ~= nil then
				local oldPos = position
				RelocateRebuildSite(site, newPos)
				position = newPos
				if oldPos.X == GDIRefineryPosition.X and oldPos.Y == GDIRefineryPosition.Y then
					GDIRefineryPosition = newPos
				end
			end
		end

		local canPlace = #GDI.GetActorsByType("fact") > 0
			and CanBuildGDIBuilding("proc") and ClearBuildingSite(site)
		if not canPlace then
			if attempt < RefineryPayAttempts then
				CreateGDIRefinery(position, DateTime.Seconds(5), attempt + 1)
			else
				RefineryBusy = false
			end
			return
		end

		local cost = Actor.Cost("proc")
		if GDIFunds() >= cost then
			SpendGDIFunds(cost)
			RegisterGDIBuilding(Actor.Create("proc", true, { Owner = GDI, Location = position }))
			RefineryBusy = false

			-- A new refinery spawns a free harvester; it must get the same
			-- defender reaction as the starting harvesters.
			Trigger.AfterDelay(DateTime.Seconds(1), function()
				Utils.Do(GDI.GetActorsByType("harv"), RegisterHarvesterDefense)
			end)
		elseif attempt < RefineryPayAttempts then
			CreateGDIRefinery(position, DateTime.Seconds(5), attempt + 1)
		else
			RefineryBusy = false
		end
	end)
end

-- Engine default Sellable.RefundPercent: a sold building returns 50 % of its
-- sale value, scaled by its health. PROC overrides the sale value with
-- CustomSellValue 400 (structures.yaml), not half of its 1500 build cost.
local ReplaceRefundPercent = 50
local ProcSellValue = 400
---@param proc actor
local function ProcRefund(proc)
	return math.floor(ProcSellValue * ReplaceRefundPercent * proc.Health / (100 * proc.MaxHealth))
end

---@param proc actor
local function ReplaceGDIRefinery(proc)
	local position = proc.Location
	proc.Sell()
	CreateGDIRefinery(position, DateTime.Seconds(6) + ScriptBuildTime("proc"))
end

-- Returns true while a sale was made or is still cooling down, false if there
-- is nothing left to sell.
---@return boolean
local function SellForEconomy()
	local candidate = nil
	for _, buildingType in ipairs(EconomySellOrder) do
		local list = GDI.GetActorsByType(buildingType)
		-- Orcas need the helipad to repair and return: sold last.
		local keepPad = buildingType == "hpad" and #GDI.GetActorsByType("orca") > 0
		if #list > 0 and not keepPad then
			local destroysResources = buildingType == "silo"
				and GDI.Resources > math.max(0, GDI.ResourceCapacity - SiloCapacity)
			if not destroysResources then
				candidate = list[1]
				break
			end
		end
	end

	if candidate == nil then
		local plants = GDI.GetActorsByType(PowerPlantType)
		if #plants > 0 and GDI.PowerProvided - PowerPlantOutput >= GDI.PowerDrained then
			candidate = plants[1]
		end
	end

	if candidate == nil then
		return false
	end

	if DateTime.GameTime - LastEconomySale >= DateTime.Seconds(EconomySellCooldownSeconds) then
		LastEconomySale = DateTime.GameTime
		QueueGDIRebuild({ type = candidate.Type, pos = candidate.Location }, true)
		candidate.Sell()
	end

	return true
end

local function CheckGDIEconomy()
	if GDI.HasNoRequiredUnits() or AllOutAttackStarted then
		return
	end

	Trigger.AfterDelay(DateTime.Seconds(10), CheckGDIEconomy)
	EnsurePowerPlants()
	EnsureHQ()
	EnsureAirfield()

	if #GDI.GetActorsByType("harv") > 0 then
		NoHarvesterSince = nil
		return
	end

	if NoHarvesterSince == nil then
		NoHarvesterSince = DateTime.GameTime
	end

	if HarvesterBuilding or RefineryBusy or RebuildPending[BuildingKey({ type = "proc", pos = GDIRefineryPosition })] then
		return
	end

	local factories = GDI.GetActorsByType("weap")
	local refineries = GDI.GetActorsByType("proc")

	if #factories > 0 and #refineries > 0 then
		if GDIFunds() >= Actor.Cost("harv") then
			BuildGDIHarvester(factories[1])
			return
		end
	elseif #GDI.GetActorsByType("fact") > 0
		and GDIFunds() + (#refineries > 0 and ProcRefund(refineries[1]) or 0) >= Actor.Cost("proc") then
		-- No factory (or no refinery): a new refinery brings a free harvester.
		-- A replacement is paid partly by the refund of the sold refinery.
		if #refineries > 0 then
			ReplaceGDIRefinery(refineries[1])
		else
			CreateGDIRefinery(GDIRefineryPosition, ScriptBuildTime("proc"))
		end
		return
	end

	-- Not enough money: sell something after a short grace period.
	if DateTime.GameTime - NoHarvesterSince < DateTime.Seconds(EconomyGraceSeconds) then
		return
	end

	if SellForEconomy() then
		return
	end

	-- Nothing left to do: all-out attack. Easy never does this.
	if Difficulty ~= "easy" then
		AllOutAttackStarted = true
		StartBaseDefense()
	end
end

TryStartGDIProduction = function()
	if not BaseTakenOver or not ProdTriggered or GDIProductionStarted then
		return
	end

	GDIProductionStarted = true
	StartGDIRebuild()
	ProduceGDIUnit("pyle")
	ProduceGDIUnit("weap")
	ProduceOrca()
	OrcaWatch()

	Trigger.AfterDelay(DateTime.Seconds(10), CheckGDIEconomy)
end

StartBaseDefense = function()
	if BaseDefenseTriggered then
		return
	end

	BaseDefenseTriggered = true
	if Mammoth ~= nil and not Mammoth.IsDead then
		Mammoth.Stop()
	end
	Utils.Do(GDI.GetGroundAttackers(), IdleHunt)
	Utils.Do(GDI.GetActorsByType("orca"), function(orca)
		if not orca.IsDead and not IsOrcaRetreating(orca) then
			IdleHunt(orca)
		end
	end)
end

StartAttackSchedule = function()
	if AttackScheduleStarted then
		return
	end

	AttackScheduleStarted = true

	-- atk1 was entered before the takeover: send it now.
	if Atk1Pending and not Atk1Sent then
		Atk1Sent = true
		AttackWave(TeamDefs.atk1)
	end

	local times = WaveTimes[Difficulty or "normal"]

	Trigger.AfterDelay(DateTime.Seconds(4), StartMammothPatrol)
	Trigger.AfterDelay(WaveDelay(times.chn1), ChinookDrop)
	Trigger.AfterDelay(WaveDelay(times.atk2), function() AttackWave(TeamDefs.atk2) end)
	Trigger.AfterDelay(WaveDelay(times.atk3), function() AttackWave(TeamDefs.atk3) end)
	Trigger.AfterDelay(WaveDelay(times.atk4), function() AttackWave(TeamDefs.atk4) end)
	Trigger.AfterDelay(WaveDelay(times.atk5), function() AttackWave(TeamDefs.atk5) end)
	Trigger.AfterDelay(WaveDelay(times.atk6), function() AttackWave(TeamDefs.atk6) end)
	Trigger.AfterDelay(WaveDelay(times.zzzz), Airstrike)
	Trigger.AfterDelay(WaveDelay(times.auto), AutoWave)
	-- Final wave: Easy never, Normal once, Hard repeatedly (see FinalWave).
	if Difficulty ~= "easy" then
		Trigger.AfterDelay(WaveDelay(times.atk6) + DateTime.Seconds(FinalWaveDelay), FinalWave)
	end

	-- GDI starts producing units only after this fixed delay following the
	-- takeover (the original `prod` cell trigger no longer starts it early).
	Trigger.AfterDelay(DateTime.Seconds(ProductionStartDelay[Difficulty or "normal"]), function()
		ProdTriggered = true
		TryStartGDIProduction()
	end)
end

SetupAI = function()
	InitSouthGroup()
	PrepareAreaGuards()
	PrepareTowerReveals()

	Trigger.OnEnteredFootprint(Atk1Cells, function(actor, id)
		if actor.Owner == Nod and BaseTakenOver and not Atk1Sent then
			-- Several units can enter in the same tick; send the team only once.
			Atk1Sent = true
			Trigger.RemoveFootprintTrigger(id)
			AttackWave(TeamDefs.atk1)
		elseif actor.Owner == Nod and not BaseTakenOver then
			-- Base not yet taken over: keep the trigger, StartAttackSchedule sends the team.
			Atk1Pending = true
		end
	end)

	Trigger.OnEnteredFootprint(DelyCells, function(actor, id)
		if actor.Owner == Nod then
			Trigger.RemoveFootprintTrigger(id)
			YyyyDisabled = true
		end
	end)

	Trigger.OnAllRemovedFromWorld(InitialUnits, function()
		-- Once the Nod base is taken over the player is no longer dependent on
		-- the starting units; the regular HasNoRequiredUnits check applies.
		if not YyyyDisabled and not BaseTakenOver then
			-- Loading a unit into a transport temporarily removes it from the
			-- world. Only fail if the whole starting group is actually dead.
			local anyAlive = false
			for _, actor in ipairs(InitialUnits) do
				if not actor.IsDead then
					anyAlive = true
					break
				end
			end
			if not anyAlive then
				Nod.MarkFailedObjective(EliminateGDI)
			end
		end
	end)

	Trigger.OnAllKilled(HuntBuildings, function()
		HuntTriggered = true
		Utils.Do(GDI.GetGroundAttackers(), IdleHunt)
	end)

	-- React to attacks on the main GDI base (x >= 40, y <= 15): all GDI ground
	-- units start hunting and the base begins rebuilding/producing.
	Utils.Do(Map.ActorsInWorld, function(actor)
		if actor.Owner == GDI and actor.HasProperty("StartBuildingRepairs")
			and actor.Location.X >= 40 and actor.Location.Y <= 15 then
			Trigger.OnDamaged(actor, function(_, attacker, damage)
				if damage ~= nil and damage > 0 and attacker ~= nil and attacker ~= actor then
					StartBaseDefense()
				end
			end)
		end
	end)

	-- Any damaged GDI building or harvester pulls the waiting defenders in.
	Utils.Do(GDI.GetActors(), function(actor)
		if actor.HasProperty("Location") then
			if actor.HasProperty("StartBuildingRepairs") then
				RegisterGDIBuilding(actor)
			elseif actor.Type == "harv" then
				RegisterHarvesterDefense(actor)
			end
		end
	end)

	-- No more waves once the GDI Construction Yard is gone (it may still be
	-- rebuilt, the waves stay stopped).
	local stopWaves = function() WavesStopped = true end
	Trigger.OnKilled(GDICYard, stopWaves)
	Trigger.OnCapture(GDICYard, stopWaves)

	Trigger.OnKilled(GDIHQ, function()
		AirstrikeDisabled = true
	end)
end
