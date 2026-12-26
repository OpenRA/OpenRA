--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   as published by the Free Software Foundation, either version 3 of
   the License, or (at your option) any later version. For more
   information, see COPYING.
]]

-- Port of the original Nod mission 11a ("Ezekiel's Wheel", SCB11EA.INI).
--
-- Original win/lose conditions ([Triggers] in SCB11EA.INI):
--   win  = All Destr.,Win, 0,GoodGuy  -> all GDI forces destroyed
--   lose = All Destr.,Lose,0,BadGuy   -> all Nod forces destroyed
--
-- The scripted attacks, cell triggers and GDI production live in nod11a-AI.lua.
-- Original [Triggers] entries for reference:
--   grd1  Time,Create Team,  4,GoodGuy,gdi2   (Mammoth Tank patrol, TeamTypes)
--   chn1  Time,Create Team,  5,GoodGuy,gdi9   (Chinook drop)
--   atk2  Time,Create Team,150,GoodGuy,gdi6
--   atk3  Time,Create Team,160,GoodGuy,gdi7
--   zzzz  Time,Reinforce., 170,GoodGuy,gdi4
--   atk4  Time,Create Team,180,GoodGuy,gdi7
--   atk5  Time,Create Team,210,GoodGuy,gdi5
--   atk6  Time,Create Team,220,GoodGuy,gdi8
--   auto  Time,Autocreate, 270,GoodGuy
--   atk1  Player Enters -> Create Team gdi5  ([CellTriggers] cells)
--   prod  Player Enters -> Production
--   dzne  Player Enters -> destroy trigger 'zzzz' (dead trigger in the original)
--   dely  Player Enters -> destroy trigger 'yyyy'
--   yyyy  Destroyed   -> Lose
--   hunt  Destroyed   -> All to Hunt
-- Team compositions and waypoint paths are in [TeamTypes]; the waypoint
-- numbers there refer to the waypoint0..waypoint15 actors on this map.
-- The original splits the player's forces across a river; both groups are
-- imported separately.
--
-- Shared with nod11a-AI.lua: BaseDefenseTriggered, BaseTakenOver, CheckForSams,
-- EliminateGDI, GDI, InitialUnits, Nod, PendingGDIReinforcementsUntil,
-- SetupAI, StartAttackSchedule, StartMammothPatrol, TryStartGDIProduction.
-- (The map actor `Commando` is only read here, never overwritten.)

local NodBase = { NodConYard }

-- Extra starting cash for Nod on top of the 2000 from rules.yaml.
local RefineryGoal = 3
local StartingCashBonus = { easy = 1500, normal = 1000, hard = 0 }

local CommandoTypes = { easy = "rmbo.easy", normal = "rmbo", hard = "rmbo" }

---@type integer
local FindBase
---@type integer
local CaptureTechCenter
---@type integer
local BuildRefineries
---@type integer
local BuildSAMs
---@type actor
local Boat

-- Assigned in WorldLoaded; captures the difficulty-dependent boat type.
local SpawnBoat

-- Shared with nod11a-AI.lua.
BaseTakenOver = false

-- The map ships the normal Commando. Only Easy gets the tougher, regenerating
-- variant; Normal and Hard keep AutoTarget and AttackMove.
---@param nod player
---@param difficulty string
local function SetCommandoVariant(nod, difficulty)
	local commandoType = CommandoTypes[difficulty] or "rmbo"
	-- Never overwrite the map-actor global Commando: keep the (possibly
	-- replaced) actor in a local instead. InitialUnits is patched by
	-- identity below, which is all nod11a-AI.lua needs.
	local commandoActor = Commando
	if commandoType ~= "rmbo" and not commandoActor.IsDead then
		local location = commandoActor.Location
		local facing = commandoActor.Facing
		commandoActor.Destroy()
		local newCommando = Actor.Create(commandoType, true, { Owner = nod, Location = location, Facing = facing })
		for i, actor in ipairs(InitialUnits) do
			if actor == commandoActor then
				InitialUnits[i] = newCommando
			end
		end
		commandoActor = newCommando
	end

	commandoActor.Stance = "Defend"
end

-- Called from nod11a-AI.lua.
StartMammothPatrol = function()
	if Mammoth.IsDead or BaseDefenseTriggered then
		return
	end

	Mammoth.Patrol({ waypoint1.Location, waypoint2.Location, waypoint3.Location, waypoint2.Location }, true, DateTime.Seconds(1))
end

---@param _ any
---@param discoverer any
local function ConYardDiscovered(_, discoverer)
	if not Nod.IsObjectiveCompleted(FindBase) and discoverer == Nod then
		Nod.MarkCompletedObjective(FindBase)

		Utils.Do(NodBase, function(actor)
			if not actor.IsDead then
				actor.Owner = Nod
			end
		end)

		BaseTakenOver = true

		Utils.Do(GDI.GetActorsByType("harv"), function(harv)
			harv.FindResources()
		end)
		TryStartGDIProduction()
		StartAttackSchedule()

		Trigger.AfterDelay(DateTime.Seconds(1), function()
			Media.PlaySpeechNotification(Nod, "NewOptions")
		end)
	end
end

---@param _ any
---@param _ any
---@param _ any
---@param newOwner any
local function TechCenterCaptured(_, _, _, newOwner)
	if not Nod.IsObjectiveCompleted(CaptureTechCenter) and newOwner == Nod then
		Nod.MarkCompletedObjective(CaptureTechCenter)

		Trigger.AfterDelay(DateTime.Seconds(3), function()
			Media.PlaySpeechNotification(Nod, "NewOptions")
		end)
	end
end

---@return boolean
local function CheckForRefineries()
	return #Nod.GetActorsByType("proc") >= RefineryGoal
end

-- A starting unit loaded into a transport is temporarily out of the world but
-- still alive. Do not treat that as the loss of the starting group.
---@return boolean
local function StartingGroupAlive()
	for _, actor in ipairs(InitialUnits or {}) do
		if not actor.IsDead then
			return true
		end
	end
	return false
end

WorldLoaded = function()
	Nod = Player.GetPlayer("Nod")
	GDI = Player.GetPlayer("GDI")

	Camera.Position = DefaultCameraPosition.CenterPosition

	InitObjectives(Nod)

	FindBase = AddPrimaryObjective(Nod, "find-nod-base")
	CaptureTechCenter = AddSecondaryObjective(Nod, "capture-tech-center")
	BuildRefineries = AddSecondaryObjective(Nod, "build-refineries")
	BuildSAMs = AddSecondaryObjective(Nod, UserInterface.GetFluentMessage("build-sams", { ["sams"] = 3 }))
	EliminateGDI = AddPrimaryObjective(Nod, "eliminate-gdi-forces")

	Trigger.OnDiscovered(NodConYard, ConYardDiscovered)

	-- Fallback for the discovery trigger: walking a Nod unit up to the yard is
	-- enough even if the shroud-based discovery notification does not fire.
	Trigger.OnEnteredProximityTrigger(NodConYard.CenterPosition, WDist.FromCells(6), function(actor, id)
		if actor.Owner == Nod then
			Trigger.RemoveProximityTrigger(id)
			ConYardDiscovered(NodConYard, Nod)
		end
	end)

	Trigger.OnCapture(TechCenter, TechCenterCaptured)

	-- The harvester next to the Nod base only starts working once the base is
	-- taken over (see ConYardDiscovered), so it does not strip the nearby
	-- Tiberium before the player can use it.
	-- Harvesters search for Tiberium on creation by default, so the west one
	-- has to be stopped explicitly.
	-- All GDI harvesters wait until the base is taken over, so GDI cannot
	-- stockpile money before the player has found the base.
	Utils.Do(GDI.GetActorsByType("harv"), function(harv)
		harv.Stop()
	end)

	local difficulty = Difficulty or "normal"

	SetCommandoVariant(Nod, difficulty)

	Nod.Cash = Nod.Cash + StartingCashBonus[difficulty]

	Utils.Do(Nod.GetActorsByType("arty"), function(arty)
		arty.GrantCondition("difficulty-" .. difficulty)
	end)

	local boatType = "BOAT"
	if difficulty == "easy" then
		boatType = "BOAT.easy"
	end

	SpawnBoat = function()
		Boat = Actor.Create(boatType, true, { Owner = GDI, Location = BoatLocation.Location, Facing = Angle.West })
		return Boat
	end

	local firstBoat = SpawnBoat()

	-- Hard only: a single replacement gunboat 20 minutes after the first one was destroyed
	-- (independent of the stopped waves; the GDI yard is usually dead by then).
	if difficulty == "hard" then
		Trigger.OnKilled(firstBoat, function()
			Trigger.AfterDelay(DateTime.Minutes(20), function()
				if not GDI.HasNoRequiredUnits() then
					SpawnBoat()
				end
			end)
		end)
	end

	SetupAI()
end

Tick = function()
	if not Nod.IsObjectiveCompleted(EliminateGDI) and not Nod.IsObjectiveFailed(EliminateGDI)
		and DateTime.GameTime >= (PendingGDIReinforcementsUntil or 0) and GDI.HasNoRequiredUnits() then
		Nod.MarkCompletedObjective(EliminateGDI)
	end

	if not Nod.IsObjectiveCompleted(EliminateGDI) and not Nod.IsObjectiveFailed(EliminateGDI)
		and DateTime.GameTime > DateTime.Seconds(2) and Nod.HasNoRequiredUnits()
		and (BaseTakenOver or not StartingGroupAlive()) then
		Nod.MarkFailedObjective(EliminateGDI)
	end

	if DateTime.GameTime % DateTime.Seconds(1) == 0 and not Nod.IsObjectiveCompleted(BuildRefineries) and CheckForRefineries() then
		Nod.MarkCompletedObjective(BuildRefineries)
	end

	if DateTime.GameTime % DateTime.Seconds(1) == 0 and not Nod.IsObjectiveCompleted(BuildSAMs) and CheckForSams() then
		Nod.MarkCompletedObjective(BuildSAMs)
	end
end
