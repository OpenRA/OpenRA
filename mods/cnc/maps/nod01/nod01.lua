--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   as published by the Free Software Foundation, either version 3 of
   the License, or (at your option) any later version. For more
   information, see COPYING.
]]

--[[
   Original: SCB01EA.INI (CD1/GENERAL.MIX), Nod mission 1.

   Trigger times in the original are ticks of 6 seconds: rnf1 (time 2) is
   12 s and rnf2 (time 4) is 24 s. Both teams are four E1.
   `atk1` is semipersistent and fires after both guards at (28,28)/(29,28)
   die, then the existing jeep attacks. `atk2` fires when the guard at
   (51,30) dies and two nearby riflemen attack.
   `gh`/`gg` are Nod cell triggers that call in GDI reinforcements.
   The starting units enter from off-map (OpenRA#6834), which replaces the
   static starting block of the original map.

   OpenRA extension, restored deliberately: the briefing says Nikoomba and
   "his whole group" must be eliminated, so destroying the village is a
   primary objective. The original INI only puts `win` on C10. Five E3
   arrive when Nikoomba dies or when all GDI units are gone, whichever
   happens first, to make the village phase playable (ported 2014, polish
   commit bb3dc06227). Discovering the village reveals all of its buildings
   for the Nod player, like the guard-tower reveals in nod11a/nod11b; it
   also guarantees both GDI reinforcement waves, because the original
   cell triggers can be bypassed on the northern route. Player-controlled
   Nod units switch to AttackAnything once they have entered the map.
]]

---@type player
local Nod
---@type player
local GDI
---@type player
local Villagers
---@type integer
local KillNikoomba
---@type integer
local DestroyVillage
---@type integer
local DestroyGDI
---@type integer
local GDIObjective
---@type boolean
local MissionFinished = false
---@type boolean
local RocketSupportSent = false
---@type boolean
local VillageRevealed = false

local InitialForcesA = { "bggy", "e1", "e1", "e1", "e1" }
local InitialForcesB = { "e1", "e1", "bggy", "e1", "e1" }
local NodReinforcements = { "e1", "e1", "e1", "e1" }
local RocketInfantryReinforcements = { "e3", "e3", "e3", "e3", "e3" }

---@type actor[]
local VillageBuildings = {
	Vil01, Vil02, Vil03, Vil04, Vil05, Vil06, Vil07,
	Vil08, Vil09, Vil10, Vil11, Vil12, Vil13,
}

---@type table<string, {gh: integer, gg: integer, atk2: integer}>
local DifficultyUnits = {
	easy = { gh = 1, gg = 2, atk2 = 1 },
	normal = { gh = 2, gg = 3, atk2 = 2 },
	hard = { gh = 3, gg = 4, atk2 = 3 },
}
---@type {gh: integer, gg: integer, atk2: integer}
local Units = DifficultyUnits[Difficulty] or DifficultyUnits.normal

---@type boolean
local GHWaveSent = false
---@type boolean
local GGWaveSent = false
local SendGHWave
local SendGGWave

---@type actor[]
local HuntUnits = { HuntGuardA, HuntGuardB, HuntGuardC, HuntGuardD }

---@type cpos[]
local GHFootprint = {
	CPos.New(47, 24), CPos.New(48, 24),
	CPos.New(47, 25), CPos.New(48, 25),
	CPos.New(48, 26), CPos.New(49, 26),
	CPos.New(48, 27), CPos.New(49, 27),
	CPos.New(48, 28), CPos.New(49, 28),
}

---@type cpos[]
local GGFootprint = {
	CPos.New(50, 29), CPos.New(51, 29), CPos.New(52, 29), CPos.New(53, 29), CPos.New(54, 29),
	CPos.New(52, 30), CPos.New(53, 30), CPos.New(54, 30),
}

---@param kind string
---@param count integer
---@return string[]
local function UnitList(kind, count)
	local units = {}
	for _ = 1, count do
		table.insert(units, kind)
	end
	return units
end

---@param actor actor
local function PrepareNodUnit(actor)
	actor.Stance = "Defend"
	actor.CallFunc(function()
		if not actor.IsDead then
			actor.Stance = "AttackAnything"
		end
	end)
end

local function SendInitialForces()
	Media.PlaySpeechNotification(Nod, "Reinforce")
	local forcesA = Reinforcements.Reinforce(Nod, InitialForcesA, { StartSpawnPointLeft.Location, StartRallyPoint.Location }, 5)
	local forcesB = Reinforcements.Reinforce(Nod, InitialForcesB, { StartSpawnPointRight.Location, StartRallyPoint.Location }, 10)
	Utils.Do(forcesA, PrepareNodUnit)
	Utils.Do(forcesB, PrepareNodUnit)
end

---@param entry actor
---@param rally actor
local function SendNodReinforcements(entry, rally)
	if MissionFinished then
		return
	end

	Media.PlaySpeechNotification(Nod, "Reinforce")
	local forces = Reinforcements.Reinforce(Nod, NodReinforcements, { entry.Location, rally.Location }, 15)
	Utils.Do(forces, PrepareNodUnit)
end

local function SendLastInfantryReinforcements()
	if MissionFinished or RocketSupportSent or Nod.IsObjectiveCompleted(DestroyVillage) then
		return
	end

	RocketSupportSent = true
	Media.PlaySpeechNotification(Nod, "Reinforce")
	local forces = Reinforcements.Reinforce(Nod, RocketInfantryReinforcements,
		{ VillageSpawnPoint.Location, VillageRallyPoint.Location }, 8)
	Utils.Do(forces, PrepareNodUnit)
end

local function RevealVillage()
	if VillageRevealed then
		return
	end

	VillageRevealed = true
	Utils.Do(VillageBuildings, function(building)
		if not building.IsDead then
			building.GrantCondition("revealed")
		end
	end)

	-- The original cell triggers can be bypassed on the northern route.
	-- Discovering or approaching the village therefore always calls in
	-- both GDI waves, so neither can be skipped.
	SendGHWave()
	SendGGWave()
end

local function PrepareVillageReveal()
	Utils.Do(VillageBuildings, function(building)
		Trigger.OnDiscovered(building, function(_, discoverer)
			if discoverer == Nod then
				RevealVillage()
			end
		end)
	end)

	-- Fallback for the shroud-based discovery, like the tower reveals in
	-- nod11a/nod11b: approaching the village is enough. 12 cells also
	-- guarantees the GDI waves before Nikoomba can be engaged.
	Trigger.OnEnteredProximityTrigger(Vil11.CenterPosition, WDist.FromCells(12), function(actor, id)
		if actor.Owner ~= Nod or actor.IsDead then
			return
		end

		Trigger.RemoveProximityTrigger(id)
		RevealVillage()
	end)
end

---@param position wpos
---@param count integer
---@return actor[]
local function ClosestGDIInfantry(position, count)
	local candidates = {}
	for _, unit in ipairs(GDI.GetActorsByType("e1")) do
		if not unit.IsDead then
			table.insert(candidates, unit)
		end
	end

	table.sort(candidates, function(a, b)
		local ax, ay = a.CenterPosition.X - position.X, a.CenterPosition.Y - position.Y
		local bx, by = b.CenterPosition.X - position.X, b.CenterPosition.Y - position.Y
		return ax * ax + ay * ay < bx * bx + by * by
	end)

	local units = {}
	for i = 1, math.min(count, #candidates) do
		table.insert(units, candidates[i])
	end
	return units
end

---@param entry actor
---@param rally actor|nil
---@param count integer
local function SendGDIWave(entry, rally, count)
	if MissionFinished then
		return
	end

	local path = { entry.Location }
	if rally ~= nil then
		table.insert(path, rally.Location)
	end

	Reinforcements.Reinforce(GDI, UnitList("e1", count), path, 15, IdleHunt)
end

SendGHWave = function()
	if MissionFinished or GHWaveSent then
		return
	end

	GHWaveSent = true
	SendGDIWave(GDIEntry, nil, Units.gh)
end

SendGGWave = function()
	if MissionFinished or GGWaveSent then
		return
	end

	GGWaveSent = true
	SendGDIWave(GDIEntryGG, GDIWaypoint6, Units.gg)
end

WorldLoaded = function()
	Nod = Player.GetPlayer("Nod")
	GDI = Player.GetPlayer("GDI")
	Villagers = Player.GetPlayer("Villagers")

	InitObjectives(Nod)

	KillNikoomba = AddPrimaryObjective(Nod, "kill-nikoomba")
	DestroyVillage = AddPrimaryObjective(Nod, "destroy-village")
	DestroyGDI = AddSecondaryObjective(Nod, "destroy-gdi-troops-area")
	GDIObjective = AddPrimaryObjective(GDI, "")

	Trigger.OnKilled(Nikoomba, function()
		Nod.MarkCompletedObjective(KillNikoomba)
		Trigger.AfterDelay(DateTime.Seconds(1), function()
			if MissionFinished or Nod.IsObjectiveCompleted(DestroyVillage) then
				return
			end

			SendLastInfantryReinforcements()
		end)
	end)

	Trigger.OnAllKilled({ Atk1GuardA, Atk1GuardB }, function()
		if MissionFinished or GDIJeep.IsDead then
			return
		end

		GDIJeep.Stance = "AttackAnything"
		IdleHunt(GDIJeep)
	end)

	Trigger.OnKilled(Atk2Guard, function(actor)
		if MissionFinished then
			return
		end

		Utils.Do(ClosestGDIInfantry(actor.CenterPosition, Units.atk2), function(unit)
			unit.Stance = "AttackAnything"
			IdleHunt(unit)
		end)
	end)

	Trigger.OnEnteredFootprint(GHFootprint, function(actor, id)
		if actor.Owner ~= Nod then
			return
		end

		Trigger.RemoveFootprintTrigger(id)
		SendGHWave()
	end)

	Trigger.OnEnteredFootprint(GGFootprint, function(actor, id)
		if actor.Owner ~= Nod then
			return
		end

		Trigger.RemoveFootprintTrigger(id)
		SendGGWave()
	end)

	Utils.Do(HuntUnits, IdleHunt)

	PrepareVillageReveal()

	Camera.Position = StartRallyPoint.CenterPosition

	SendInitialForces()
	Trigger.AfterDelay(DateTime.Seconds(12), function()
		SendNodReinforcements(StartSpawnPointRight, FirstReinforcementRally)
	end)
	Trigger.AfterDelay(DateTime.Seconds(24), function()
		SendNodReinforcements(SecondReinforcementSpawnPoint, SecondReinforcementRally)
	end)
end

Tick = function()
	if MissionFinished or DateTime.GameTime <= 2 then
		return
	end

	if Nod.HasNoRequiredUnits() then
		MissionFinished = true
		GDI.MarkCompletedObjective(GDIObjective)
		return
	end

	if not Nod.IsObjectiveCompleted(DestroyVillage) and Villagers.HasNoRequiredUnits() then
		Nod.MarkCompletedObjective(DestroyVillage)
	end

	if GDI.HasNoRequiredUnits() then
		if not Nod.IsObjectiveCompleted(DestroyGDI) then
			Nod.MarkCompletedObjective(DestroyGDI)
		end

		SendLastInfantryReinforcements()
	end
end
