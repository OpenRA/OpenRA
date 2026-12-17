--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   as published by the Free Software Foundation, either version 3 of
   the License, or (at your option) any later version. For more
   information, see COPYING.
]]

-- Nod mission 07a: Sick and Dying (SCB07EA)
--
-- Original triggers (SCB07EA.INI; one Time tick is 6 s):
--   hunt  Destroyed, All to Hunt, persist 1 -> attached to FACT, PROC, WEAP,
--         NUKE x3. Fires when all six key GDI buildings are destroyed
--         (semipersistent, as in nod05); every GDI ground unit then hunts.
--   prod  Player Enters (20-21,43-48) -> GDI Production.
--   atk1  Player Enters (46-57,18-19)+(46-47,11-17) -> Create Team gdi2
--         (MTNK x2, Move 0,1,2,3,4,9, Attack Base:30).
--   hlp2  Player Enters (34-35,12-23) -> Reinforce nod1
--         (Nod TRAN + E3 x5, Move 24, Unload 24).
--   hlp1  Player Enters (10-12,42)+(11-13,41)+(12-14,40)+(4-6,38-40)
--         -> DZ at 'Z' (flare at the drop zone).
--   win2  Destroyed, Allow Win, persist 1 -> the 12 win2-tagged village
--         houses. All of them must be destroyed.
--   win   All Destr GoodGuy -> Win, gated by win2 (Allow Win).
--   lose  All Destr BadGuy -> Lose.
--   xxxx  Time 140 (840 s) -> Reinforce air1 (A10 x1).
--   delx  Destroyed (HQ) -> cancel xxxx.
--   grd1  no original cells; not implemented (unused team gdi1).
--   auto  Time 180 (1080 s) -> Autocreate; the original autocreate teams
--         gdi3/gdi4/gdi5/gdi6/gdi7/gdi9 are sent from existing GDI units.
--   apc1  Time 350 (2100 s) -> Reinforce gdi8
--         (APC + E2 x3 + E6 x2, Move 12,11,10,4,5,6,7,8, Unload:8).
--
-- The original start block and the Nod base (FACT 54,11 / PROC 51,11 /
-- NUKE 55,14) are on-map and already owned by Nod. The port keeps the
-- established reinforcement start mechanic from nod03-nod06 but matches the
-- original types and counts on Normal: LTNK x2, E4 x4, E3 x4, E1 x4, E6 x2.

-- Shared with nod07a-AI.lua: MissionFinished, InitAI, SendGDIWave,
-- StartGDIProduction, AllGDIHunt.
---@type boolean
MissionFinished = false

---@type player
local Nod
---@type player
local GDI

---@type integer
local DestroyVillage
---@type integer
local EliminateGDI
---@type integer
local FindBase
---@type integer
local GDIObjective

---@type boolean
local BaseTakenOver = false
---@type boolean
local VillageDestroyed = false
---@type boolean
local GdiWiped = false

---@type boolean
local ProdStarted = false
---@type boolean
local Atk1Triggered = false
---@type boolean
local Hlp1Triggered = false
---@type boolean
local Hlp2Triggered = false
---@type boolean
local XxxxCancelled = false
---@type boolean
local AutoStarted = false
---@type boolean
local Apc1Sent = false

-- Original start block split over the two entry/rally pairs. Cutscene and
-- Easy give Nod the stronger original cutscene block; Normal is toned down
-- because this is only mission 7; Hard keeps the original composition.
local StartBlock = {
	easy = {
		tank1 = { "ltnk", "ltnk" },
		tank2 = { "ltnk" },
		engineers = { "e6", "e6" },
		rockets = { "e3", "e3", "e3", "e3", "e3", "e3" },
		gunners = { "e1", "e1", "e1", "e1", "e1", "e1" },
		flamers = { "e4", "e4", "e4", "e4" },
	},
	normal = {
		tank1 = { "ltnk" },
		tank2 = { "ltnk" },
		engineers = { "e6", "e6" },
		rockets = { "e3", "e3", "e3", "e3" },
		gunners = { "e1", "e1", "e1" },
		flamers = { "e4", "e4" },
	},
	hard = {
		tank1 = { "ltnk" },
		tank2 = { "ltnk" },
		engineers = { "e6", "e6" },
		rockets = { "e3", "e3", "e3", "e3" },
		gunners = { "e1", "e1", "e1", "e1" },
		flamers = { "e4", "e4", "e4", "e4" },
	},
}

-- The six hunt-tagged GDI structures (persist 1: all must be destroyed).
---@type actor[]
local HuntBuildings = { GDICYard, GDIProc, GDIWeap, GDINuke1, GDINuke2, GDINuke3 }

-- The old Nod base starts under the non-combatant NodBase player so its
-- buildings (and the parked harvester) are not auto-visible to Nod at start.
-- Discovering any base building hands everything over to the player.
---@type actor[]
local NodBaseActors = { NodBuilding1, NodBuilding2, NodBuilding3 }

-- The 12 win2-tagged village houses (persist 1: all must be destroyed).
---@type actor[]
local Win2Buildings = {
	Win2Building1, Win2Building2, Win2Building3, Win2Building4,
	Win2Building5, Win2Building6, Win2Building7, Win2Building8,
	Win2Building9, Win2Building10, Win2Building11, Win2Building12,
}

---@type cpos[]
local ProdCells = {
	CPos.New(20, 48), CPos.New(21, 48),
	CPos.New(20, 47), CPos.New(21, 47),
	CPos.New(20, 46), CPos.New(21, 46),
	CPos.New(20, 45), CPos.New(21, 45),
	CPos.New(20, 44), CPos.New(21, 44),
	CPos.New(20, 43), CPos.New(21, 43),
}

---@type cpos[]
local Atk1Cells = {
	CPos.New(46, 19), CPos.New(47, 19), CPos.New(48, 19), CPos.New(49, 19),
	CPos.New(50, 19), CPos.New(51, 19), CPos.New(52, 19), CPos.New(53, 19),
	CPos.New(54, 19), CPos.New(55, 19), CPos.New(56, 19), CPos.New(57, 19),
	CPos.New(46, 18), CPos.New(47, 18), CPos.New(48, 18), CPos.New(49, 18),
	CPos.New(50, 18), CPos.New(51, 18), CPos.New(52, 18), CPos.New(53, 18),
	CPos.New(54, 18), CPos.New(55, 18), CPos.New(56, 18), CPos.New(57, 18),
	CPos.New(46, 17), CPos.New(47, 17),
	CPos.New(46, 16), CPos.New(47, 16),
	CPos.New(46, 15), CPos.New(47, 15),
	CPos.New(46, 14), CPos.New(47, 14),
	CPos.New(46, 13), CPos.New(47, 13),
	CPos.New(46, 12), CPos.New(47, 12),
	CPos.New(46, 11), CPos.New(47, 11),
}

---@type cpos[]
local Hlp1Cells = {
	CPos.New(10, 42), CPos.New(11, 42), CPos.New(12, 42),
	CPos.New(11, 41), CPos.New(12, 41), CPos.New(13, 41),
	CPos.New(12, 40), CPos.New(13, 40), CPos.New(14, 40),
	CPos.New(4, 40), CPos.New(5, 40), CPos.New(6, 40),
	CPos.New(4, 39), CPos.New(5, 39), CPos.New(6, 39),
	CPos.New(4, 38), CPos.New(5, 38), CPos.New(6, 38),
}

---@type cpos[]
local Hlp2Cells = {
	CPos.New(34, 23), CPos.New(35, 23),
	CPos.New(34, 22), CPos.New(35, 22),
	CPos.New(34, 21), CPos.New(35, 21),
	CPos.New(34, 20), CPos.New(35, 20),
	CPos.New(34, 19), CPos.New(35, 19),
	CPos.New(34, 18), CPos.New(35, 18),
	CPos.New(34, 17), CPos.New(35, 17),
	CPos.New(34, 16), CPos.New(35, 16),
	CPos.New(34, 15), CPos.New(35, 15),
	CPos.New(34, 14), CPos.New(35, 14),
	CPos.New(34, 13), CPos.New(35, 13),
	CPos.New(34, 12), CPos.New(35, 12),
}

-- gdi2: MTNK x2, Move 0,1,2,3,4,9, Attack Base.
---@type { [1]: string, [2]: integer }[]
local Atk1Composition = { { "mtnk", 2 } }
---@type actor[]
local Atk1Route = { waypoint0, waypoint1, waypoint2, waypoint3, waypoint4, waypoint9 }

-- Original autocreate teams. They are formed from the existing GDI army and
-- follow the original routes; the list is cycled once autocreate fires.
local AutoTeams = {
	{
		units = { { "e2", 4 } },
		route = { waypoint0, waypoint4, waypoint5, waypoint6, waypoint7, waypoint8 },
		baseAttack = false,
	},
	{
		units = { { "e1", 1 }, { "e2", 2 } },
		route = { waypoint0, waypoint4, waypoint9 },
		baseAttack = true,
	},
	{
		units = { { "mtnk", 1 } },
		route = { waypoint0, waypoint4, waypoint10, waypoint11, waypoint12, waypoint13 },
		baseAttack = true,
	},
	{
		units = { { "mtnk", 1 } },
		route = { waypoint0, waypoint4, waypoint9 },
		baseAttack = true,
	},
	{
		units = { { "jeep", 1 } },
		route = { waypoint0, waypoint4, waypoint5, waypoint6, waypoint7, waypoint8 },
		baseAttack = false,
	},
	{
		units = { { "e2", 4 } },
		route = {},
		baseAttack = false,
	},
}

---@type integer
local AutoIndex = 1
-- Hard (the previous Normal pacing) stays the reference; Easy/Normal are
-- stretched because the mission is early in the campaign.
local AutoIntervals = { easy = 90, normal = 65, hard = 45 }

-- apc1: Time 350 = 2100 s.
local Apc1Ticks = 350
-- gdi8 route: Move 12,11,10,4,5,6,7,8, Unload:8.
---@type actor[]
local ApcRoute = {
	waypoint12, waypoint11, waypoint10, waypoint4,
	waypoint5, waypoint6, waypoint7, waypoint8,
}

---@param actor actor
---@return boolean
local function IsLive(actor)
	return actor ~= nil and not actor.IsDead and actor.IsInWorld
end

-- The old Nod base is handed over the first time any of its buildings is
-- discovered (nod11a/hostile-takeover pattern). Using a separate NodBase
-- player keeps the base and the parked harvester out of Nod's always-visible
-- own-actor shroud until the player actually finds it.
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
	Nod.MarkCompletedObjective(FindBase)

	for _, building in ipairs(NodBaseActors) do
		if IsLive(building) then
			building.Owner = Nod
		end
	end

	if IsLive(NodHarvester) and NodHarvester.Owner ~= Nod then
		NodHarvester.Owner = Nod
		if NodHarvester.HasProperty("Stance") then
			NodHarvester.Stance = "Defend"
		end
		-- FindResources() takes no destination, so drive across the bridge to
		-- the field south of the Nod base first and search from there. If the
		-- path is blocked the harvester falls back to a normal search.
		if NodHarvester.HasProperty("Move") then
			NodHarvester.Move(SouthTiberium.Location)
		end
		if NodHarvester.HasProperty("FindResources") then
			NodHarvester.FindResources()
		end
	end

	Trigger.AfterDelay(DateTime.Seconds(1), function()
		Media.PlaySpeechNotification(Nod, "NewOptions")
	end)
end

---@param actor actor
local function PrepareNodUnit(actor)
	if actor.HasProperty("Stance") then
		actor.Stance = "Defend"
	end
end

---@param wave table
local function SendAutoWave(wave)
	if MissionFinished then
		return
	end
	-- FormTeam draws the units nearest the route start, as the original
	-- Create Team does. The claimed-unit set prevents the same unit from being
	-- pulled into two auto waves at once.
	SendGDIWave(wave.units, wave.route, wave.baseAttack)
end

local function AutoWaveTick()
	if MissionFinished then
		return
	end
	local wave = AutoTeams[AutoIndex]
	AutoIndex = AutoIndex % #AutoTeams + 1
	SendAutoWave(wave)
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

-- xxxx: Time 140 = 840 s, a single A10 (SquadSize: 1). delx cancels it when
-- the GDI HQ is destroyed. TargetAirstrike is the engine path that makes the
-- bomber actually attack; a plain Reinforce would only fly over the map.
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

local function SendA10()
	if MissionFinished or XxxxCancelled then
		return
	end
	if not IsLive(GDIHQ) or GDIHQ.Owner ~= GDI
		or not GDIHQ.HasProperty("TargetAirstrike") then
		XxxxCancelled = true
		return
	end
	local target = A10Target()
	if target ~= nil then
		GDIHQ.TargetAirstrike(target, Angle.NorthEast + Angle.New(16))
	end
end

-- apc1: Reinforce gdi8 from the GDI north edge, follow the original route and
-- unload at waypoint 8. The cargo hunts after it leaves the APC.
local function SendApcWave()
	if MissionFinished or Apc1Sent then
		return
	end
	Apc1Sent = true

	local cargo = { "e2", "e2", "e2", "e6", "e6" }
	Reinforcements.ReinforceWithTransport(GDI, "apc", cargo,
		{ CPos.New(14, 6), waypoint12.Location }, nil,
		function(transport, passengers)
			Utils.Do(ApcRoute, function(point)
				if IsLive(transport) and transport.HasProperty("Move") then
					transport.Move(point.Location)
				end
			end)
			-- Register before UnloadPassengers so the event cannot be missed.
			Trigger.OnPassengerExited(transport, function(_, passenger)
				-- OnPassengerExited fires before the passenger is added to
				-- the world, so IsLive (which requires IsInWorld) is always
				-- false here. Only a destroyed actor is skipped now; the
				-- orders are deferred by one tick until the passenger is live.
				if passenger == nil or passenger.IsDead then
					return
				end
				Trigger.AfterDelay(0, function()
					if MissionFinished or not IsLive(passenger) then
						return
					end
					if passenger.HasProperty("Stance") then
						passenger.Stance = "AttackAnything"
					end
					IdleHunt(passenger)
				end)
			end)
			if transport.HasProperty("UnloadPassengers") then
				transport.UnloadPassengers()
			end
			if IsLive(transport) then
				if transport.HasProperty("Stance") then
					transport.Stance = "AttackAnything"
				end
				IdleHunt(transport)
			end
		end)
end

local function InsertNodUnits()
	local start = StartBlock[Difficulty] or StartBlock.normal
	Camera.Position = waypoint26.CenterPosition
	Media.PlaySpeechNotification(Nod, "Reinforce")

	Utils.Do(Reinforcements.Reinforce(Nod, start.tank1,
		{ ReinforcementsTopSpawn.Location, ReinforcementsTank1Rally.Location }, 1), PrepareNodUnit)
	Utils.Do(Reinforcements.Reinforce(Nod, start.engineers,
		{ ReinforcementsTopSpawn.Location, ReinforcementsEngineersRally.Location }, 10), PrepareNodUnit)
	Utils.Do(Reinforcements.Reinforce(Nod, start.rockets,
		{ ReinforcementsTopSpawn.Location, ReinforcementsRocketsRally.Location }, 10), PrepareNodUnit)

	Trigger.AfterDelay(DateTime.Seconds(3), function()
		Utils.Do(Reinforcements.Reinforce(Nod, start.gunners,
			{ ReinforcementsBottomSpawn.Location, ReinforcementsGunnersRally.Location }, 10), PrepareNodUnit)
		Utils.Do(Reinforcements.Reinforce(Nod, start.flamers,
			{ ReinforcementsTopSpawn.Location, ReinforcementsFlamersRally.Location }, 10), PrepareNodUnit)
		Utils.Do(Reinforcements.Reinforce(Nod, start.tank2,
			{ ReinforcementsBottomSpawn.Location, ReinforcementsTank2Rally.Location }, 10), PrepareNodUnit)
	end)
end

local function LoseMission()
	if MissionFinished then
		return
	end
	MissionFinished = true
	if not Nod.IsObjectiveCompleted(DestroyVillage) then
		Nod.MarkFailedObjective(DestroyVillage)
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
	Nod.MarkCompletedObjective(DestroyVillage)
	Nod.MarkCompletedObjective(EliminateGDI)
end

WorldLoaded = function()
	Nod = Player.GetPlayer("Nod")
	GDI = Player.GetPlayer("GDI")

	Nod.Cash = 1000
	GDI.Cash = 3000

	Camera.Position = waypoint26.CenterPosition

	InsertNodUnits()
	InitAI()

	InitObjectives(Nod)
	DestroyVillage = AddPrimaryObjective(Nod, "destroy-village")
	EliminateGDI = AddPrimaryObjective(Nod, "eliminate-gdi-forces")
	FindBase = AddSecondaryObjective(Nod, "find-nod-base")
	GDIObjective = AddPrimaryObjective(GDI, "")

	-- The old Nod base and its parked harvester are NodBase-owned until the
	-- player discovers one of the base buildings.
	for _, building in ipairs(NodBaseActors) do
		Trigger.OnDiscovered(building, BaseDiscovered)
	end

	-- Fallback for the shroud-based discovery trigger (nod11a pattern):
	-- walking a Nod unit up to the yard is enough.
	Trigger.OnEnteredProximityTrigger(NodBuilding1.CenterPosition, WDist.FromCells(8), function(unit, id)
		if unit.Owner == Nod then
			Trigger.RemoveProximityTrigger(id)
			BaseDiscovered(NodBuilding1, Nod)
		end
	end)

	-- Keep the parked collector idle until the base is taken over, even if a
	-- stale/default SearchOnCreation queues a harvest activity.
	if IsLive(NodHarvester) and NodHarvester.HasProperty("Stop") then
		NodHarvester.Stop()
	end

	-- HARV.SearchOnCreation is off so the parked collector only starts after
	-- the base is found; new Nod harvesters may start immediately.
	Trigger.OnAnyProduction(function(_, unit)
		if unit ~= nil and unit.Owner == Nod and unit.Type == "harv"
			and unit.HasProperty("FindResources") then
			unit.FindResources()
		end
	end)

	-- hunt: FACT, PROC, WEAP, NUKE x3. Persist 1 -> all six must fall.
	Trigger.OnAllKilled(HuntBuildings, function()
		-- All-to-Hunt is the Hard pressure spike the playtest liked. Easy and
		-- Normal keep the garrison on Defend instead of sending the whole
		-- base after the player when the village/base edge is reached.
		if MissionFinished or Difficulty ~= "hard" then
			return
		end
		AllGDIHunt()
	end)

	-- prod: GDI production starts when Nod enters the zone next to the base.
	Trigger.OnEnteredFootprint(ProdCells, function(a, id)
		if MissionFinished or ProdStarted or a.Owner ~= Nod then
			return
		end
		ProdStarted = true
		Trigger.RemoveFootprintTrigger(id)
		StartGDIProduction()
	end)

	-- atk1: Create Team gdi2.
	Trigger.OnEnteredFootprint(Atk1Cells, function(a, id)
		if MissionFinished or Atk1Triggered or a.Owner ~= Nod then
			return
		end
		Atk1Triggered = true
		Trigger.RemoveFootprintTrigger(id)
		SendGDIWave(Atk1Composition, Atk1Route, true)
	end)

	-- hlp1: DZ at 'Z'. Cosmetic drop-zone flare at the Nod landing point.
	Trigger.OnEnteredFootprint(Hlp1Cells, function(a, id)
		if MissionFinished or Hlp1Triggered or a.Owner ~= Nod then
			return
		end
		Hlp1Triggered = true
		Trigger.RemoveFootprintTrigger(id)
		Actor.Create("camera", true, { Owner = Nod, Location = waypoint25.Location })
		Actor.Create("flare", true, { Owner = Nod, Location = waypoint25.Location })
		Trigger.AfterDelay(DateTime.Seconds(2), function()
			Media.PlaySpeechNotification(Nod, "NewOptions")
		end)
	end)

	-- hlp2: Reinforce nod1 (Nod TRAN + E3 x5, Move 24, Unload 24).
	Trigger.OnEnteredFootprint(Hlp2Cells, function(a, id)
		if MissionFinished or Hlp2Triggered or a.Owner ~= Nod then
			return
		end
		Hlp2Triggered = true
		Trigger.RemoveFootprintTrigger(id)
		Media.PlaySpeechNotification(Nod, "Reinforce")
		Reinforcements.ReinforceWithTransport(Nod, "tran",
			{ "e3", "e3", "e3", "e3", "e3" },
			{ ReinforcementsHelicopterSpawn.Location, waypoint24.Location },
			{ ReinforcementsHelicopterSpawn.Location })
	end)

	-- win2: all 12 tagged village houses must be destroyed.
	Trigger.OnAllKilled(Win2Buildings, function()
		if MissionFinished or VillageDestroyed then
			return
		end
		VillageDestroyed = true
		Nod.MarkCompletedObjective(DestroyVillage)
		if GdiWiped then
			WinMission()
		end
	end)

	-- xxxx / delx: a single A10 at 840 s, cancelled by the destroyed HQ.
	Trigger.AfterDelay(DateTime.Seconds(840), SendA10)
	Trigger.OnKilled(GDIHQ, function()
		XxxxCancelled = true
	end)

	-- auto: Autocreate at 1080 s.
	Trigger.AfterDelay(DateTime.Seconds(1080), StartAutoWaves)

	-- apc1: gdi8 APC reinforcement at 2100 s.
	Trigger.AfterDelay(DateTime.Seconds(Apc1Ticks * 6), SendApcWave)
end

Tick = function()
	if MissionFinished then
		return
	end

	if DateTime.GameTime > DateTime.Seconds(2) and Nod.HasNoRequiredUnits() then
		LoseMission()
		return
	end

	if not GdiWiped and GDI.HasNoRequiredUnits() then
		GdiWiped = true
		Nod.MarkCompletedObjective(EliminateGDI)
		if VillageDestroyed then
			WinMission()
		end
	end
end
