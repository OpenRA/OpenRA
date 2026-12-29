--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   as published by the Free Software Foundation, either version 3 of
   the License, or (at your option) any later version. For more
   information, see COPYING.
]]

-- Funpark 02 ("Lost Contact", SCJ02EA): four commandos have
-- lost contact with their base in the south and must find
-- it, then eliminate every dinosaur in the area. Win/lose
-- in the original are the All Destr. triggers on
-- Special/Multi4, ported as Tick checks (win = the initial
-- dinosaur roster captured at WorldLoaded is wiped, counted
-- explicitly rather than via HasNoRequiredUnits). The
-- `heli` team (a lone TRAN flying to waypoint 0) and the
-- `drop` DZ flare on the first dinosaur kill come from the
-- original [TeamTypes]/[Triggers].

---@type player
local Nod
---@type player
local Dinosaur

---@type integer
local FindBaseObj
---@type integer
local EliminateObj
local BaseReached = false
local DropFlareCreated = false
local MaxDinosaursSeen = 0

-- Secondary in the objectives panel, but required for
-- victory: the original win trigger is All Destr. on
-- Special, so completing reach-base alone must not end
-- the mission before the dinosaurs are wiped.
---@param player player
---@param description string
---@return integer
local function AddRequiredSecondaryObjective(player, description)
	local translation = UserInterface.GetFluentMessage(description)
	Media.DisplayMessageToPlayer(player, translation, UserInterface.GetFluentMessage("new-secondary-objective"))
	return player.AddObjective(translation, UserInterface.GetFluentMessage("secondary"), true)
end

WorldLoaded = function()
	Nod = Player.GetPlayer("Nod")
	Dinosaur = Player.GetPlayer("Dinosaur")

	InitObjectives(Nod)
	FindBaseObj = AddPrimaryObjective(Nod, "reach-base")

	-- The base perimeter around the southern buildings.
	local baseCells = {}
	for x = 32, 40 do
		for y = 53, 59 do
			baseCells[#baseCells + 1] = CPos.New(x, y)
		end
	end

	Trigger.OnEnteredFootprint(baseCells, function(actor)
		-- Mobile actors only: the resident base buildings sit
		-- inside the perimeter from spawn and must not complete
		-- the objective instantly.
		if BaseReached or actor.Owner ~= Nod or not actor.HasProperty("Move") then return end
		BaseReached = true
		Nod.MarkCompletedObjective(FindBaseObj)
		EliminateObj = AddRequiredSecondaryObjective(Nod, "eliminate-dinosaurs")
	end)

	-- The `heli` reinforcement team: one empty Chinook flies
	-- to waypoint 0 by the commandos and parks there.
	Reinforcements.ReinforceWithTransport(Nod, "tran", {}, { CPos.New(35, 2), waypoint0.Location })

	-- The `drop` trigger (Destroyed -> DZ at 'Z'): in the
	-- original only the weak triceratops (tag "drop", hp 20)
	-- drops the DZ flare at the base when it dies.
	for _, tric in ipairs(Dinosaur.GetActorsByType("tric")) do
		Trigger.OnKilled(tric, function()
			if DropFlareCreated then return end
			DropFlareCreated = true
			Actor.Create("flare", true, { Owner = Nod, Location = DefaultFlareLocation.Location })
		end)
	end

	Camera.Position = Map.CenterOfCell(DefaultCameraPosition.Location)
end

Tick = function()
	if Nod.HasNoRequiredUnits() then
		if not BaseReached then
			Nod.MarkFailedObjective(FindBaseObj)
		elseif EliminateObj ~= nil then
			Nod.MarkFailedObjective(EliminateObj)
		end
		return
	end

	-- Live dinosaur count this tick (explicit roster counting
	-- is immune to HasNoRequiredUnits quirks: short-game
	-- filtering, NonCombatant handling, first-frame
	-- IsInWorld timing -- all of which made earlier versions
	-- end instantly or never, depending on the path taken).
	local dinosaursAlive = 0
	for _, kind in ipairs({ "tric", "trex", "rapt", "steg" }) do
		for _, dino in ipairs(Dinosaur.GetActorsByType(kind)) do
			if not dino.IsDead then dinosaursAlive = dinosaursAlive + 1 end
		end
	end
	if dinosaursAlive > MaxDinosaursSeen then MaxDinosaursSeen = dinosaursAlive end

	if MaxDinosaursSeen > 0 and dinosaursAlive == 0 then
		if not BaseReached then
			BaseReached = true
			Nod.MarkCompletedObjective(FindBaseObj)
		end
		if EliminateObj == nil then
			EliminateObj = AddRequiredSecondaryObjective(Nod, "eliminate-dinosaurs")
		end
		Nod.MarkCompletedObjective(EliminateObj)
	end
end
