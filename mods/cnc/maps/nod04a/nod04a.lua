--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   as published by the Free Software Foundation, either version 3 of
   the License, or (at your option) any later version. For more
   information, see COPYING.
]]

---@type player
local Nod
---@type player
local GDI
---@type player
local Villagers

---@type integer
local DestroyVillage

---@type boolean
local MissionFinished = false
---@type boolean
local CiviliansDestroyed = false
---@type boolean
local BuildingsDestroyed = false
---@type boolean
local Civ1Fled = false
---@type boolean
local Civ2Fled = false
---@type boolean
local Apc2Sent = false
---@type boolean
local Apc3Sent = false
---@type boolean
local Hummer1Sent = false

-- Original SCB04EA: Nod start force is BIKE x2, BGGY x2, E1 x6, E3 x6.
---@type string[]
local NodUnitsBuggy = { "bggy", "bggy", "bike", "bike" }
---@type string[]
local NodUnitsRocket = { "e3", "e3", "e3", "e3", "e3", "e3" }
---@type string[]
local NodUnitsGunner = { "e1", "e1", "e1", "e1", "e1", "e1" }

-- apc1 is a Reinforce team: the convoy APC carries C2-C5 (Reinforce spawns new units).
---@type string[]
local Apc1Cargo = { "c2", "c3", "c4", "c5" }

---@type cpos[]
local Civ1Cells = {
	CPos.New(24, 52), CPos.New(23, 52), CPos.New(22, 52),
	CPos.New(23, 51), CPos.New(22, 51), CPos.New(21, 51),
}
---@type cpos[]
local Civ2Cells = {
	CPos.New(26, 54), CPos.New(25, 54), CPos.New(24, 54),
	CPos.New(25, 53), CPos.New(24, 53), CPos.New(23, 53),
}
---@type cpos[]
local Apc3Cells = {
	CPos.New(28, 58), CPos.New(27, 58), CPos.New(28, 57), CPos.New(27, 57),
	CPos.New(28, 56), CPos.New(27, 56), CPos.New(28, 55), CPos.New(27, 55),
	CPos.New(28, 54), CPos.New(27, 54), CPos.New(28, 53), CPos.New(27, 53),
}
-- los1 belongs to the original Neutral house: a fleeing villager reaching the GDI
-- base corridor loses the mission.
---@type cpos[]
local Los1Cells = {
	CPos.New(49, 26), CPos.New(48, 26), CPos.New(49, 25), CPos.New(48, 25),
	CPos.New(49, 24), CPos.New(48, 24), CPos.New(49, 23), CPos.New(48, 23),
	CPos.New(49, 22), CPos.New(48, 22), CPos.New(49, 21), CPos.New(48, 21),
	CPos.New(49, 20), CPos.New(48, 20),
}

-- win1 is attached to C2-C9, win2 to the fourteen relocated civilian buildings.
---@type actor[]
local CivilianTargets = {
	Civilian1, Civilian2, Civilian3, Civilian4,
	Civilian5, Civilian6, Civilian7, Civilian8,
}
---@type actor[]
local BuildingTargets = {
	CivBuilding1, CivBuilding2, CivBuilding3, CivBuilding4, CivBuilding5,
	CivBuilding6, CivBuilding7, CivBuilding8, CivBuilding9, CivBuilding10,
	CivBuilding11, CivBuilding12, CivBuilding13, CivBuilding14,
}

-- civ1 = C2-C5, civ2 = C6-C9.
---@type actor[]
local Civ1Units = { Civilian1, Civilian8, Civilian7, Civilian6 }
---@type actor[]
local Civ2Units = { Civilian5, Civilian4, Civilian3, Civilian2 }

---@type actor[]
local Apc1Waypoints = {
	waypoint0, waypoint11, waypoint10, waypoint8, GDIBase,
}
---@type actor[]
local FleeWaypoints = {
	waypoint3, waypoint2, waypoint1, waypoint0, waypoint11, waypoint10, waypoint8, GDIBase,
}
---@type actor[]
local Apc2Waypoints = { waypoint8, waypoint7, waypoint6, waypoint5, waypoint4 }
---@type actor[]
local Apc3Waypoints = {
	waypoint3, waypoint2, waypoint1, waypoint0, waypoint11, waypoint10, waypoint8, GDIBase,
}
---@type actor[]
local Hummer1Waypoints = {
	waypoint8, waypoint7, waypoint6, waypoint5, waypoint4, waypoint3,
	waypoint2, waypoint1, waypoint0, waypoint11, waypoint10, waypoint8,
}

---@type table<string, {convoyDelay: integer, fleeDelay: integer}>
local DifficultySettings = {
	easy = { convoyDelay = 12, fleeDelay = 5 },
	normal = { convoyDelay = 6, fleeDelay = 0 },
	hard = { convoyDelay = 3, fleeDelay = 0 },
}
---@type {convoyDelay: integer, fleeDelay: integer}
local Settings = DifficultySettings[Difficulty] or DifficultySettings.normal

---@param composition string[]
---@param route actor[]
---@param player player
---@return actor[]
local function RecruitTeam(composition, route, player)
	local available = {}
	local chosen = {}
	for _, kind in ipairs(composition) do
		if available[kind] == nil then
			available[kind] = player.GetActorsByType(kind)
		end
		local unit = table.remove(available[kind], 1)
		if unit ~= nil and not unit.IsDead then
			table.insert(chosen, unit)
		end
	end

	Utils.Do(chosen, function(unit)
		if unit.HasProperty("Stance") then
			unit.Stance = "AttackAnything"
		end
	end)
	MoveAndHunt(chosen, route)
	return chosen
end

---@param units actor[]
---@param route actor[]
local function Flee(units, route)
	Trigger.AfterDelay(DateTime.Seconds(Settings.fleeDelay), function()
		if MissionFinished then
			return
		end

		MoveAndIdle(units, route)
	end)
end

---@param types string[]
---@param entry cpos
---@param rally cpos
local function SendNodTransport(types, entry, rally)
	local deployed = Reinforcements.ReinforceWithTransport(Nod, "tran", types,
		{ entry, rally }, { entry })
	Utils.Do(deployed[2], function(unit)
		if not unit.IsDead and unit.HasProperty("Stance") then
			unit.Stance = "Defend"
		end
	end)
end

---@param actor actor
local function CheckWin()
	if not CiviliansDestroyed or not BuildingsDestroyed or MissionFinished then
		return
	end

	MissionFinished = true
	Nod.MarkCompletedObjective(DestroyVillage)
end

WorldLoaded = function()
	Nod = Player.GetPlayer("Nod")
	GDI = Player.GetPlayer("GDI")
	Villagers = Player.GetPlayer("Villagers")

	InitObjectives(Nod)
	DestroyVillage = AddPrimaryObjective(Nod, "destroy-village-kill-civilians")

	Camera.Position = CameraPoint.CenterPosition

	-- apc1: Time 1 tick (6 s), Reinforce the C2-C5 convoy.
	Trigger.AfterDelay(DateTime.Seconds(Settings.convoyDelay), function()
		if MissionFinished then
			return
		end

		local apc = Actor.Create("apc", true, { Owner = GDI, Location = Apc1Waypoints[1].Location, Cargo = Apc1Cargo })
		MoveAndIdle({ apc }, Apc1Waypoints)
	end)

	-- civ1 / civ2: the player's approach makes the villagers run for the GDI base.
	Trigger.OnEnteredFootprint(Civ1Cells, function(a, id)
		if MissionFinished or Civ1Fled or a.Owner ~= Nod then
			return
		end

		Civ1Fled = true
		Trigger.RemoveFootprintTrigger(id)
		Flee(Civ1Units, FleeWaypoints)
	end)

	Trigger.OnEnteredFootprint(Civ2Cells, function(a, id)
		if MissionFinished or Civ2Fled or a.Owner ~= Nod then
			return
		end

		Civ2Fled = true
		Trigger.RemoveFootprintTrigger(id)
		Flee(Civ2Units, FleeWaypoints)
	end)

	-- apc3: Player Enters Neutral, Create Team apc3.
	Trigger.OnEnteredFootprint(Apc3Cells, function(a, id)
		if MissionFinished or Apc3Sent or a.Owner ~= Villagers then
			return
		end

		Apc3Sent = true
		Trigger.RemoveFootprintTrigger(id)
		RecruitTeam({ "apc" }, Apc3Waypoints, GDI)
	end)

	-- los1: Player Enters Neutral, Lose.
	Trigger.OnEnteredFootprint(Los1Cells, function(a)
		if MissionFinished or a.Owner ~= Villagers then
			return
		end

		MissionFinished = true
		Nod.MarkFailedObjective(DestroyVillage)
	end)

	-- hum1: Discovered on the Sticky jeep, Create Team hummer1 (2 JEEPs).
	Trigger.OnDiscovered(Actor94, function()
		if MissionFinished or Hummer1Sent then
			return
		end

		Hummer1Sent = true
		RecruitTeam({ "jeep", "jeep" }, Hummer1Waypoints, GDI)
	end)

	-- apc2: Destroyed (volatile) on the three Area Guard riflemen.
	Trigger.OnAnyKilled({ GDIGunner1, GDIGunner2, GDIGunner3 }, function()
		if MissionFinished or Apc2Sent then
			return
		end

		Apc2Sent = true
		RecruitTeam({ "apc" }, Apc2Waypoints, GDI)
	end)

	-- win1 (Allow Win) and win2 (Win) are semipersistent: both groups must be gone.
	Trigger.OnAllKilled(CivilianTargets, function()
		CiviliansDestroyed = true
		CheckWin()
	end)

	Trigger.OnAllKilled(BuildingTargets, function()
		BuildingsDestroyed = true
		CheckWin()
	end)

	-- Nod start force: three transport planes from the north.
	Media.PlaySpeechNotification(Nod, "Reinforce")
	Trigger.AfterDelay(DateTime.Seconds(1), function()
		SendNodTransport(NodUnitsBuggy, EntryPointVehicle.Location, RallyPointVehicle.Location)
	end)
	SendNodTransport(NodUnitsRocket, EntryPointRocket.Location, RallyPointRocket.Location)
	SendNodTransport(NodUnitsGunner, EntryPointGunner.Location, RallyPointGunner.Location)

	-- The villagers must keep running, not fight; the start force is set on spawn.
	Utils.Do(Villagers.GetActors(), function(actor)
		if actor.HasProperty("Stance") then
			actor.Stance = "Defend"
		end
	end)

	-- Original static GDI units are Guard/Area Guard/Sticky, not bot AttackAnything.
	Utils.Do(GDI.GetGroundAttackers(), function(unit)
		unit.Stance = "Defend"
	end)
end

Tick = function()
	if MissionFinished or DateTime.GameTime <= 2 then
		return
	end

	if Nod.HasNoRequiredUnits() then
		MissionFinished = true
		Nod.MarkFailedObjective(DestroyVillage)
	end
end
