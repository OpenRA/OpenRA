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
local Dinosaur
---@type player
local Civilian

---@type integer
local InvestigateObj
---@type integer
local ReachVillageObj
---@type integer
local KillDinos
local InitialUnitsArrived = false

local RifleReinforcements = { "e1", "e1", "e1", "bike" }
local BazookaReinforcements = { "e3", "e3", "e3", "bike" }
local BikeReinforcements = { "bike" }

WorldLoaded = function()
	Nod = Player.GetPlayer("Nod")
	Dinosaur = Player.GetPlayer("Dinosaur")
	Civilian = Player.GetPlayer("Civilian")

	InitObjectives(Nod)
	InvestigateObj = AddPrimaryObjective(Nod, "investigate-village")
	ReachVillageObj = AddPrimaryObjective(Nod, "reach-village")

	Trigger.OnPlayerDiscovered(Civilian, function(_, discoverer)
		if discoverer == Nod and not Nod.IsObjectiveCompleted(ReachVillageObj) then
			if not Dinosaur.HasNoRequiredUnits() then
				KillDinos = AddPrimaryObjective(Nod, "kill-creatures")
			end

			Nod.MarkCompletedObjective(ReachVillageObj)
		end
	end)

	DinoTric.Patrol({ WP0.Location, WP1.Location }, true, 3)
	Trigger.OnDamaged(DinoTric, function()
		DinoTric.Stop()
		IdleHunt(DinoTric)
	end)

	DinoTrex.AttackMove(WP2.Location)
	DinoTrex.AttackMove(WP3.Location)
	IdleHunt(DinoTrex)

	ReinforceWithLandingCraft(Nod, RifleReinforcements, SeaEntryA.Location, BeachReinforceA.Location, BeachReinforceA.Location)
	Trigger.AfterDelay(DateTime.Seconds(3), function() InitialUnitsArrived = true end)

	Trigger.AfterDelay(DateTime.Seconds(15), function() ReinforceWithLandingCraft(Nod, BazookaReinforcements, SeaEntryB.Location, BeachReinforceB.Location, BeachReinforceB.Location) end)
	if Difficulty == "easy" then
		Trigger.AfterDelay(DateTime.Seconds(25), function() ReinforceWithLandingCraft(Nod, BikeReinforcements, SeaEntryA.Location, BeachReinforceA.Location, BeachReinforceA.Location) end)
		Trigger.AfterDelay(DateTime.Seconds(30), function() ReinforceWithLandingCraft(Nod, BikeReinforcements, SeaEntryB.Location, BeachReinforceB.Location, BeachReinforceB.Location) end)
	end

	Camera.Position = CameraStart.CenterPosition
end

Tick = function()
	if InitialUnitsArrived then
		if Nod.HasNoRequiredUnits() then
			Nod.MarkFailedObjective(InvestigateObj)
		end

		if Dinosaur.HasNoRequiredUnits() then
			if KillDinos ~= nil then Nod.MarkCompletedObjective(KillDinos) end
			Nod.MarkCompletedObjective(InvestigateObj)
		end
	end
end
