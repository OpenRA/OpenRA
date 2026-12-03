--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   as published by the Free Software Foundation, either version 3 of
   the License, or (at your option) any later version. For more
   information, see COPYING.
]]

--[[
   Original: SCB02EA.INI (CD1/GENERAL.MIX), Nod mission 2a.

   Trigger times are 6-second ticks (HouseClass::AI): atk7 (80) is 480 s,
   atk8 (85) is 510 s and prd1 (1) is 6 s.

   Original triggers:
     grd2  Attacked  -> gdi5 (5x E1, Attack Units; once)
     atk3  Destroyed -> gdi1 (2x E1, Move 0-3, Attack Units; Guard4)
     atk4  Destroyed -> gdi3 (3x E1, Move 0,1,4,5,6,7,9, Attack Base; Guard1)
     atk5  Discovered -> gdi3 (harvester discovered by Nod)
     atk6  Destroyed -> gdi1 (semipersistent: Guard2 and Guard3)
     atk7  Time 480  -> gdi3
     atk8  Time 510  -> gdi1
     prd1  Time 6    -> GDI production start
     win   All Destr. (GoodGuy), lose All Destr. (BadGuy)

   gdi2 and gdi4 are defined in [TeamTypes] but are not referenced by any
   trigger; they are not spawned here.

   OpenRA deviation: the starting group enters from off-map (OpenRA#6834)
   instead of standing on the original cells. The original static block is
   8x E1, 3x BGGY and one MCV.

   The GDI base production, economy, repair/rebuild and Create Team waves
   use campaign-ai.lua. Create Team recruits existing E1 through
   CampaignAI.FormTeam and never spawns units.
]]

-- Shared with nod02a-AI.lua: MissionFinished, InitAI, SendGDIWave.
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
local GDIWaypoints1 = { waypoint0, waypoint1, waypoint2, waypoint3 }
---@type actor[]
local GDIWaypoints2 = { waypoint0, waypoint1, waypoint4, waypoint5, waypoint6, waypoint7, waypoint9 }

-- Original team sizes: gdi5 5, gdi1 2, gdi3 3. Easy only reduces the
-- pressure; Hard keeps the original teams and adds the full campaign AI
-- production/rebuild.
---@type table<string, {grd2: integer, atk3: integer, atk4: integer, atk5: integer, atk6: integer, atk7: integer, atk8: integer}>
local DifficultyUnits = {
	easy = { grd2 = 3, atk3 = 1, atk4 = 2, atk5 = 2, atk6 = 1, atk7 = 2, atk8 = 1 },
	normal = { grd2 = 5, atk3 = 2, atk4 = 3, atk5 = 3, atk6 = 2, atk7 = 3, atk8 = 2 },
	hard = { grd2 = 5, atk3 = 2, atk4 = 3, atk5 = 3, atk6 = 2, atk7 = 3, atk8 = 2 },
}
---@type {grd2: integer, atk3: integer, atk4: integer, atk5: integer, atk6: integer, atk7: integer, atk8: integer}
local Units = DifficultyUnits[Difficulty] or DifficultyUnits.normal

local ATK7_DELAY = 480
local ATK8_DELAY = 510

---@type boolean
local Grd2Triggered = false
---@type boolean
local Atk5Triggered = false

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

WorldLoaded = function()
	InitObjectives(Nod)

	GDIObjective = AddPrimaryObjective(GDI, "")
	BuildBaseObjective = AddPrimaryObjective(Nod, "build-base")
	DestroyGDI = AddPrimaryObjective(Nod, "destroy-gdi-units")

	Utils.Do({ Refinery, Yard }, function(actor)
		Trigger.OnDamaged(actor, function()
			if Grd2Triggered or MissionFinished then
				return
			end
			Grd2Triggered = true
			SendWave(Units.grd2, {}, false)
		end)
	end)

	Trigger.AfterDelay(DateTime.Seconds(ATK7_DELAY), function()
		SendWave(Units.atk7, GDIWaypoints2, true)
	end)

	Trigger.AfterDelay(DateTime.Seconds(ATK8_DELAY), function()
		SendWave(Units.atk8, GDIWaypoints1, false)
	end)

	Trigger.OnKilled(Guard1, function()
		SendWave(Units.atk4, GDIWaypoints2, true)
	end)

	Trigger.OnKilled(Guard4, function()
		SendWave(Units.atk3, GDIWaypoints1, false)
	end)

	-- atk6 is semipersistent: it fires once, after both guards are gone.
	Trigger.OnAllKilled({ Guard2, Guard3 }, function()
		SendWave(Units.atk6, GDIWaypoints1, false)
	end)

	-- The original trigger is Discovered, not Attacked. Only the Nod player
	-- can discover the GDI harvester in this mission.
	Trigger.OnDiscovered(Harvester, function(_, discoverer)
		if Atk5Triggered or discoverer ~= Nod or MissionFinished then
			return
		end
		Atk5Triggered = true
		SendWave(Units.atk5, GDIWaypoints2, true)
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
