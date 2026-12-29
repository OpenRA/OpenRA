--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   as published by the Free Software Foundation, either version 3 of
   the License, or (at your option) any later version. For more
   information, see COPYING.
]]

-- GDI mission 07, Finish the Nod Base (SCG07EA.INI).
--
-- Original time unit is 6 s per Time step (HouseClass::AI,
-- TriggerTime = TICKS_PER_MINUTE/10). [Triggers] mapping:
--   rnf1/rnf2  Time 0    LST waves gdi1 (E1 x2, E2, LST), two at once.
--   rnf3       Time 5    gdi2 (JEEP + LST).
--   rnf4       Time 10   gdi3 (MTNK + LST).
--   rnf5       Time 12   gdi3 (MTNK + LST).
--   rnf6       Time 20   gdi4 (MCV + LST).
-- Port balance: all six GDI landing waves now arrive in a 5 s cadence
-- (0/5/10/15/20/25 s) instead of 0/0/30/60/72/120 s.
--   prod       Time 3    Nod production starts at 18 s.
--   atk1/atk2  Time 40   Teams nod2 and nod3 at 240 s.
--   atk3/atk4  Time 80   Teams nod4 and nod3 at 480 s.
--   atk5       Time 110  Team nod5 at 660 s.
--   atk6       Time 110  Create Team with Team=None: dead/invalid original data.
--   auto       Time 140  Nod autocreate teams from 840 s onwards.
--   hunt       Destroyed  All seven tagged base buildings -> all Nod ground
--                        combat units hunt.
--   air1       Destroyed  All four SAMs -> GDI airstrike.
--   win/lose   All Destr. BadGuy/GoodGuy.
--
-- Shared with gdi07-AI.lua: MissionFinished, StartNodAI, StartNodProduction,
-- ActivateNodAutocreate, StartNodTeam, AllNodHunt.

MissionFinished = false

local InfantryReinforcements = { "e1", "e1", "e2" }
local JeepReinforcements = { "jeep" }
local TankReinforcements = { "mtnk" }
local BaseReinforcements = { "mcv" }
local GDIBaseBuildings = { "pyle", "fact", "nuke", "hq", "weap" }

local SamSites = { sam1, sam2, sam3, sam4 }
local HuntBuildings = { handofnod, nodpower1, nodpower2, nodpower3, nodairfield, nodrefinery, nodconyard }
-- [UNITS]/[INFANTRY] missions: 008/009 BGGY, 006 LTNK and the four E4 at
-- (29,41/42) start on Hunt; everything else is Guard or Area Guard.
local HuntUnits = { sleeper1, sleeper2, sleeper3, sleeper4, Actor248, Actor249, Actor251 }

local GDI
local Nod
local Neutral
local DestroyNod
local ConstructBase
local DestroySams

-- The original SOURCE_BEACH calculation picks (16,47) for this map. The
-- original enters from the south edge at y=51 (outside the playable bounds),
-- so the port starts at y=50. The two simultaneous 0 s waves use 16 and 20 to
-- keep their LSTs apart; later waves follow the remaining 75th-percentile
-- candidates (15, 13, 10, 9) as the beach becomes occupied. The original has
-- no named spawn points; this is a port-only mapping.
local LandingLanes = { 16, 20, 15, 13, 10, 9 }

---@param tenths any
local function TriggerTime(tenths)
	return DateTime.Seconds(tenths * 6)
end

---@param units actor[]
---@param lane any
---@param rallypoint any
local function SendLandingWave(units, lane, rallypoint)
	ReinforceWithLandingCraft(GDI, units, CPos.New(lane, 50), CPos.New(lane, 47), rallypoint)
end

local function SendReinforcements()
	SendLandingWave(InfantryReinforcements, LandingLanes[1], waypoint10.Location)

	Trigger.AfterDelay(DateTime.Seconds(5), function()
		if MissionFinished then return end
		SendLandingWave(InfantryReinforcements, LandingLanes[2], waypoint10.Location)
	end)

	Trigger.AfterDelay(DateTime.Seconds(10), function()
		if MissionFinished then return end
		SendLandingWave(JeepReinforcements, LandingLanes[3], waypoint10.Location)
	end)

	Trigger.AfterDelay(DateTime.Seconds(15), function()
		if MissionFinished then return end
		SendLandingWave(TankReinforcements, LandingLanes[4], waypoint10.Location)
	end)

	Trigger.AfterDelay(DateTime.Seconds(20), function()
		if MissionFinished then return end
		SendLandingWave(TankReinforcements, LandingLanes[5], waypoint10.Location)
	end)

	Trigger.AfterDelay(DateTime.Seconds(25), function()
		if MissionFinished then return end
		SendLandingWave(BaseReinforcements, LandingLanes[6], waypoint26.Location)
	end)
end

---@param actor actor
local function SetDefendStance(actor)
	if not actor.IsDead and actor.HasProperty("Stance") then
		actor.Stance = "Defend"
	end
end

local function SetupInitialStances()
	Utils.Do(Nod.GetGroundAttackers(), SetDefendStance)
	Utils.Do(Neutral.GetActors(), SetDefendStance)
	Utils.Do(HuntUnits, function(actor)
		-- OpenRA's Hunt activity scans the whole map, while TD's mission Hunt
		-- uses a weapon-range threat scan. AttackAnything without IdleHunt keeps
		-- the Hunt-tagged units local instead of rushing the beach at 0 s.
		if actor.HasProperty("Stance") then actor.Stance = "AttackAnything" end
	end)
end

local function CheckObjectives()
	if MissionFinished then return end

	-- HouseClass::EndCountDown is 30 s; before that an empty GDI army is not
	-- a defeat (the first LSTs are still on their way).
	if DateTime.GameTime <= DateTime.Seconds(30) then return end

	if GDI.HasNoRequiredUnits() then
		MissionFinished = true
		GDI.MarkFailedObjective(DestroyNod)
		return
	end

	if Nod.HasNoRequiredUnits() then
		MissionFinished = true
		GDI.MarkCompletedObjective(DestroyNod)
		return
	end

	if not GDI.IsObjectiveCompleted(ConstructBase)
		and DateTime.GameTime % DateTime.Seconds(1) == 0
		and CheckForBase(GDI, GDIBaseBuildings) then
		GDI.MarkCompletedObjective(ConstructBase)
	end
end

WorldLoaded = function()
	GDI = Player.GetPlayer("GDI")
	Nod = Player.GetPlayer("Nod")
	Neutral = Player.GetPlayer("Neutral")

	GDI.Cash = 5000

	Camera.Position = Map.CenterOfCell(waypoint26.Location)

	InitObjectives(GDI)
	DestroyNod = AddPrimaryObjective(GDI, "destroy-nod")
	ConstructBase = AddSecondaryObjective(GDI, "construct-base")
	DestroySams = AddSecondaryObjective(GDI, "destroy-sams")

	SendReinforcements()
	SetupInitialStances()
	StartNodAI(GDI, Nod)

	Trigger.AfterDelay(TriggerTime(3), StartNodProduction)
	Trigger.AfterDelay(TriggerTime(40), function()
		StartNodTeam("nod2")
		StartNodTeam("nod3")
	end)
	Trigger.AfterDelay(TriggerTime(80), function()
		StartNodTeam("nod4")
		StartNodTeam("nod3")
	end)
	Trigger.AfterDelay(TriggerTime(110), function()
		StartNodTeam("nod5")
	end)
	Trigger.AfterDelay(TriggerTime(140), ActivateNodAutocreate)

	Trigger.OnAllKilled(HuntBuildings, function()
		if MissionFinished then return end
		AllNodHunt()
	end)

	Trigger.OnAllKilled(SamSites, function()
		if MissionFinished then return end
		GDI.MarkCompletedObjective(DestroySams)
		Actor.Create("airstrike.proxy", true, { Owner = GDI })
	end)
end

Tick = function()
	CheckObjectives()
end
