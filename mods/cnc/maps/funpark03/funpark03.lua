-- Copyright (c) The OpenRA Developers and Contributors
-- This file is part of OpenRA, see AUTHORS for details.
--
-- Funpark 03 (SCJ03EA), "Into the Woods": clear the
-- woods of dinosaurs so future troops can pass safely.
-- The player starts in the south with vehicles and
-- infantry; placed raptors and a trex hold the north.
-- Stegos and triceratopses are reinforced when the
-- player enters specific forest cells (stg1/stg2,
-- trc1/trc2 in the original), and killing every
-- reinforced-tagged southern (rein) or northern (re2)
-- raptor group brings a player reinforcement wave
-- (semipersistent Destroyed triggers in the original).
--
-- The original Time-80 Create Team trigger (`rapt`)
-- recruits only free Guard-mission units in TD; every
-- placed raptor is Area Guard, so it never fires in
-- the original and is intentionally not ported. The
-- `rex` team likewise has no trigger; the placed trex
-- stays Area Guard.
--
-- Win/lose in the original are All Destr. triggers on
-- Special/Multi4 and are ported as Tick checks that
-- count live actors explicitly (counting only
-- currently existing dinosaurs is the faithful
-- behaviour: killing everything spawned so far wins,
-- even before the remaining cell triggers are visited).

---@type player
local Nod
---@type player
local Dinosaur

---@type integer
local EliminateObj
local Finished = false
local MaxDinosaursSeen = 0
local ReinDead = 0
local Re2Dead = 0
local ReinSpawned = false
local Re2Spawned = false

local DinoTypes = { "trex", "tric", "rapt", "steg" }

-- Razors tagged `rein` (southern group) and `re2`
-- (northern group) in the original INI, keyed by cell.
local ReinCells = { ["45,45"] = true, ["49,44"] = true, ["43,48"] = true }
local Re2Cells = { ["27,19"] = true, ["15,22"] = true, ["18,21"] = true, ["23,21"] = true }

-- Secondary in the objectives panel, but required for
-- victory: the original win trigger is All Destr. on
-- Special, so this single objective must gate the win
-- (same pattern as funpark02).
---@param player player
---@param description string
---@return integer
local function AddRequiredSecondaryObjective(player, description)
	local translation = UserInterface.GetFluentMessage(description)
	Media.DisplayMessageToPlayer(player, translation, UserInterface.GetFluentMessage("new-secondary-objective"))
	return player.AddObjective(translation, UserInterface.GetFluentMessage("secondary"), true)
end

---@return integer
local function CountLiveDinosaurs()
	local count = 0
	for _, kind in ipairs(DinoTypes) do
		for _, actor in ipairs(Dinosaur.GetActorsByType(kind)) do
			if not actor.IsDead then
				count = count + 1
			end
		end
	end
	return count
end

---@param unitTypes table
local function SpawnPlayerReinforcements(unitTypes)
	Reinforcements.Reinforce(Nod, unitTypes, { CPos.New(24, 50) }, 10, function(unit)
		unit.Move(waypoint0.Location)
	end)
end

-- One-shot Player-Enters cell triggers (trc1/trc2, stg1/stg2):
-- reinforcements spawn at the south map edge (Special edge)
-- and hunt the player like their Attack Base team mission.
---@param cell CPos
---@param dinoType string
---@param entryCell CPos
local function RegisterDinoCellTrigger(cell, dinoType, entryCell)
	local done = false
	Trigger.OnEnteredFootprint({ cell }, function(actor)
		if done or actor.Owner ~= Nod or not actor.HasProperty("Move") then return end
		done = true
		Reinforcements.Reinforce(Dinosaur, { dinoType }, { entryCell }, 10, function(unit)
			IdleHunt(unit)
		end)
	end)
end

WorldLoaded = function()
	Nod = Player.GetPlayer("Nod")
	Dinosaur = Player.GetPlayer("Dinosaur")

	InitObjectives(Nod)
	EliminateObj = AddRequiredSecondaryObjective(Nod, "eliminate-dinosaurs")

	RegisterDinoCellTrigger(CPos.New(29, 23), "tric", CPos.New(32, 50))
	RegisterDinoCellTrigger(CPos.New(38, 41), "tric", CPos.New(32, 50))
	RegisterDinoCellTrigger(CPos.New(32, 27), "steg", CPos.New(20, 50))
	RegisterDinoCellTrigger(CPos.New(45, 26), "steg", CPos.New(20, 50))

	-- Semipersistent Destroyed triggers: each wave only
	-- arrives once every raptor of its tagged group is dead.
	for _, rapt in ipairs(Dinosaur.GetActorsByType("rapt")) do
		local key = rapt.Location.X .. "," .. rapt.Location.Y
		if ReinCells[key] then
			Trigger.OnKilled(rapt, function()
				ReinDead = ReinDead + 1
				if ReinDead >= 3 and not ReinSpawned then
					ReinSpawned = true
					SpawnPlayerReinforcements({ "e3", "e3", "e3", "e3", "e3", "e5", "e5", "e5", "e5", "e5", "bike", "bike", "bike" })
				end
			end)
		elseif Re2Cells[key] then
			Trigger.OnKilled(rapt, function()
				Re2Dead = Re2Dead + 1
				if Re2Dead >= 4 and not Re2Spawned then
					Re2Spawned = true
					SpawnPlayerReinforcements({ "e3", "e3", "e3", "e3", "e3", "e5", "e5", "e5", "e5", "e5", "bike", "bike", "bike" })
				end
			end)
		end
	end

	Camera.Position = Map.CenterOfCell(DefaultCameraPosition.Location)
end

Tick = function()
	if Finished then return end

	local dinos = CountLiveDinosaurs()
	if dinos > MaxDinosaursSeen then
		MaxDinosaursSeen = dinos
	end

	-- Win: no live dinosaurs left (All Destr. on Special).
	if MaxDinosaursSeen > 0 and dinos == 0 then
		Finished = true
		Nod.MarkCompletedObjective(EliminateObj)
	-- Lose: no required units left (All Destr. on Multi4).
	elseif Nod.HasNoRequiredUnits() then
		Finished = true
		Nod.MarkFailedObjective(EliminateObj)
	end
end
