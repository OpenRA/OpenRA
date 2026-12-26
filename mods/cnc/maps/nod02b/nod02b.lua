--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   as published by the Free Software Foundation, either version 3 of
   the License, or (at your option) any later version. For more
   information, see COPYING.
]]

--[[
   Original: SCB02EB.INI (CD1/GENERAL.MIX), Nod mission 2b.

   Trigger times are 6-second ticks (HouseClass::AI): pat1 (30) is 180 s,
   atk2 (40) is 240 s, atk7 (50) is 300 s, atk5 (75) is 450 s, atk6 (80)
   is 480 s and prod (1) is 6 s.

   Original triggers:
     atk1  Player Enters (BadGuy) -> atk1 (5x E1, Move 2,4,5,6, Attack Units)
     atk2  Time 240 -> atk2 (3x E1, Move 2,5,7,6, Attack Base)
     atk3  Attacked -> atk3 (4x E1, Move 2,7,8,9, Attack Units; all 7 guards)
     atk4  Player Enters (BadGuy) -> atk2
     atk5  Time 450, persist 2 -> atk2 (repeats)
     atk6  Time 480 -> atk3
     atk7  Time 300, persist 2 -> atk4 (3x E1, Move 0,8,9, Attack Units; repeats)
     pat1  Time 180 -> pat1 (3x E1, Move 0-3; original patrol, approximated)
     prod  Time 6 -> GDI production start
     dfnd  Destroyed, semipersistent -> all GDI ground units hunt after the
           four triggered base buildings are gone
     win   All Destr. (GoodGuy), lose All Destr. (BadGuy)

   grd1 and grd2 are defined in [TeamTypes] but are not referenced by any
   trigger; they are not spawned here.

   atk1/atk4 footprints come from [CellTriggers]; only Nod may trigger them,
   and each trigger removes itself after the first activation.

   OpenRA deviation: the starting group enters from off-map (OpenRA#6834)
   instead of standing on the original cells. The original static block is
   8x E1, 3x BGGY and one MCV.

   The GDI base production, economy, repair/rebuild and Create Team waves
   use campaign-ai.lua. Create Team recruits existing E1 through
   CampaignAI.FormTeam and never spawns units. The original patrol's
   Guard-at-waypoint mission has no OpenRA equivalent; its route and size
   are kept and the squad hunts after reaching the last waypoint.
]]

-- Shared with nod02b-AI.lua: MissionFinished, InitAI, SendGDIWave, AllGDIHunt.
---@type boolean
MissionFinished = false

---@type player
local Nod = Player.GetPlayer("Nod")
---@type player
local GDI = Player.GetPlayer("GDI")

---@type integer
local GDIObjective
---@type integer
local BuildBaseObjective
---@type integer
local DestroyGDI

local NodUnits = { "bggy", "e1", "e1", "e1", "e1", "e1", "bggy", "e1", "e1", "e1", "bggy" }
local NodBaseBuildings = { "hand", "fact", "nuke" }

---@type actor[]
local GDIBase = { Refinery, Barracks, Powerplant, Yard }
---@type actor[]
local Guards = { Guard1, Guard2, Guard3, Guard4, Guard5, Guard6, Guard7 }

---@type cpos[]
local Atk1CellTriggerActivator = {
	CPos.New(45, 37), CPos.New(44, 37), CPos.New(45, 36), CPos.New(44, 36),
	CPos.New(45, 35), CPos.New(44, 35), CPos.New(45, 34), CPos.New(44, 34),
}
---@type cpos[]
local Atk4CellTriggerActivator = {
	CPos.New(50, 47), CPos.New(49, 47), CPos.New(48, 47), CPos.New(47, 47),
	CPos.New(46, 47), CPos.New(45, 47), CPos.New(44, 47), CPos.New(43, 47),
	CPos.New(42, 47), CPos.New(41, 47), CPos.New(40, 47), CPos.New(39, 47),
	CPos.New(38, 47), CPos.New(37, 47),
	CPos.New(50, 46), CPos.New(49, 46), CPos.New(48, 46), CPos.New(47, 46),
	CPos.New(46, 46), CPos.New(45, 46), CPos.New(44, 46), CPos.New(43, 46),
	CPos.New(42, 46), CPos.New(41, 46), CPos.New(40, 46), CPos.New(39, 46),
	CPos.New(38, 46),
}

---@type actor[]
local Atk1Waypoints = { waypoint2, waypoint4, waypoint5, waypoint6 }
---@type actor[]
local Atk2Waypoints = { waypoint2, waypoint5, waypoint7, waypoint6 }
---@type actor[]
local Atk3Waypoints = { waypoint2, waypoint7, waypoint8, waypoint9 }
---@type actor[]
local Atk4Waypoints = { waypoint0, waypoint8, waypoint9 }
---@type actor[]
local Pat1Waypoints = { waypoint0, waypoint1, waypoint2, waypoint3 }

-- Original team sizes: atk1 5, atk2 3, atk3 4, atk4 3, pat1 3. Easy only
-- reduces the pressure; Hard keeps the original teams and adds the full
-- campaign AI production/rebuild.
---@type table<string, {atk1: integer, atk2: integer, atk3: integer, atk4: integer, pat1: integer}>
local DifficultyUnits = {
	easy = { atk1 = 4, atk2 = 2, atk3 = 3, atk4 = 2, pat1 = 2 },
	normal = { atk1 = 5, atk2 = 3, atk3 = 4, atk4 = 3, pat1 = 3 },
	hard = { atk1 = 5, atk2 = 3, atk3 = 4, atk4 = 3, pat1 = 3 },
}
---@type {atk1: integer, atk2: integer, atk3: integer, atk4: integer, pat1: integer}
local Units = DifficultyUnits[Difficulty] or DifficultyUnits.normal

local ATK2_DELAY = 240
local ATK5_DELAY = 450
local ATK6_DELAY = 480
local ATK7_DELAY = 300
local PAT1_DELAY = 180

---@type boolean
local Atk3Triggered = false

---@param actor actor
local function PrepareNodUnit(actor)
	if actor.HasProperty("Stance") then
		actor.Stance = "Defend"
	end
end

---@param count integer
---@param route actor[]
---@param baseAttack boolean
local function SendWave(count, route, baseAttack)
	if MissionFinished then
		return
	end
	SendGDIWave(count, route, baseAttack)
end

-- Persistent Time triggers (persist 2) keep firing every original interval.
---@param delay integer
---@param count integer
---@param route actor[]
---@param baseAttack boolean
local function RepeatWave(delay, count, route, baseAttack)
	local function step()
		if MissionFinished then
			return
		end
		SendWave(count, route, baseAttack)
		Trigger.AfterDelay(DateTime.Seconds(delay), step)
	end
	Trigger.AfterDelay(DateTime.Seconds(delay), step)
end

WorldLoaded = function()
	InitObjectives(Nod)

	BuildBaseObjective = AddPrimaryObjective(Nod, "build-base")
	DestroyGDI = AddPrimaryObjective(Nod, "destroy-gdi-base")
	GDIObjective = AddPrimaryObjective(GDI, "")

	Utils.Do(Guards, function(actor)
		Trigger.OnDamaged(actor, function()
			if Atk3Triggered or MissionFinished then
				return
			end
			Atk3Triggered = true
			SendWave(Units.atk3, Atk3Waypoints, false)
		end)
	end)

	-- dfnd is semipersistent: it fires once, after all four triggered base
	-- buildings are gone (the two silos are not attached in the original).
	Trigger.OnAllRemovedFromWorld(GDIBase, function()
		AllGDIHunt()
	end)

	Trigger.AfterDelay(DateTime.Seconds(ATK2_DELAY), function()
		SendWave(Units.atk2, Atk2Waypoints, true)
	end)

	Trigger.AfterDelay(DateTime.Seconds(ATK6_DELAY), function()
		SendWave(Units.atk3, Atk3Waypoints, false)
	end)

	RepeatWave(ATK7_DELAY, Units.atk4, Atk4Waypoints, false)
	RepeatWave(ATK5_DELAY, Units.atk2, Atk2Waypoints, true)

	Trigger.AfterDelay(DateTime.Seconds(PAT1_DELAY), function()
		SendWave(Units.pat1, Pat1Waypoints, false)
	end)

	Trigger.OnEnteredFootprint(Atk1CellTriggerActivator, function(actor, id)
		if actor.Owner ~= Nod or MissionFinished then
			return
		end
		Trigger.RemoveFootprintTrigger(id)
		SendWave(Units.atk1, Atk1Waypoints, false)
	end)

	Trigger.OnEnteredFootprint(Atk4CellTriggerActivator, function(actor, id)
		if actor.Owner ~= Nod or MissionFinished then
			return
		end
		Trigger.RemoveFootprintTrigger(id)
		SendWave(Units.atk2, Atk2Waypoints, true)
	end)

	Media.PlaySpeechNotification(Nod, "Reinforce")
	Utils.Do(Reinforcements.Reinforce(Nod, NodUnits, { UnitsEntry.Location, UnitsRally.Location }, 15), PrepareNodUnit)
	Utils.Do(Reinforcements.Reinforce(Nod, { "mcv" }, { McvEntry.Location, McvRally.Location }), PrepareNodUnit)

	InitAI()
end

Tick = function()
	if DateTime.GameTime > 2 and Nod.HasNoRequiredUnits() then
		MissionFinished = true
		if not GDI.IsObjectiveCompleted(GDIObjective) then
			GDI.MarkCompletedObjective(GDIObjective)
		end
	end

	if GDI.HasNoRequiredUnits() then
		MissionFinished = true
		if not Nod.IsObjectiveCompleted(DestroyGDI) then
			Nod.MarkCompletedObjective(DestroyGDI)
		end
	end

	if not MissionFinished and DateTime.GameTime % DateTime.Seconds(1) == 0
		and not Nod.IsObjectiveCompleted(BuildBaseObjective)
		and CheckForBase(Nod, NodBaseBuildings) then
		Nod.MarkCompletedObjective(BuildBaseObjective)
	end
end
