-- Copyright (c) The OpenRA Developers and Contributors
-- This file is part of OpenRA, see AUTHORS for details.
--
-- Funpark 04 (SCJ04EA), "Untamed Land": establish a
-- base with the starting MCV and defend it against the
-- migrating dinosaur herds. Every 12 minutes one more
-- dinosaur of each species is reinforced from the east
-- edge (persistent Time triggers xxxx/yyyy/zzzz/rapt in
-- the original); entering the far west, southwest and
-- northeast cell groups cancels the trex, triceratops
-- and stegosaurus timers (dx/dy/dz Dstry Trig actions).
-- The raptor timer cannot be cancelled. Entering the
-- southern cells drops the DZ flare at waypoint Z
-- (original `drop` trigger).
--
-- Win/lose in the original are All Destr. triggers on
-- Special/Multi4 and are ported as Tick checks that
-- count live actors explicitly (counting only
-- currently existing dinosaurs is the faithful
-- behaviour: wiping everything spawned so far wins,
-- even though the raptor timer keeps running).

---@type player
local GDI
---@type player
local Dinosaur

---@type integer
local EstablishObj
---@type integer
local EliminateObj
local Finished = false
local BaseEstablished = false
local MaxDinosaursSeen = 0
local DropFlareCreated = false

local DinoTypes = { "trex", "tric", "rapt", "steg" }

-- Persistent 12-minute reinforcement waves, one per
-- species (TD Time 120 = 720 s, Persist=2). Entry cells
-- are free cells on the east map edge (Special edge).
---@type table
local DinoWaves = {
	{ kind = "trex", cancelled = false },
	{ kind = "tric", cancelled = false },
	{ kind = "steg", cancelled = false },
	{ kind = "rapt", cancelled = false },
}

-- Secondary in the objectives panel, but required for
-- victory: the original win trigger is All Destr. on
-- Special, so this objective must gate the win even
-- though establish-base is the narrative primary
-- (same pattern as funpark02/funpark03).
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

---@param wave table
local function ScheduleWave(wave)
	Trigger.AfterDelay(DateTime.Seconds(720), function()
		if not wave.cancelled then
			Reinforcements.Reinforce(Dinosaur, { wave.kind }, { wave.entry }, 10, function(unit)
				IdleHunt(unit)
			end)
		end
		ScheduleWave(wave)
	end)
end

-- One-shot Player-Enters trigger that cancels one
-- persistent reinforcement timer (original Dstry Trig).
---@param cells table
---@param wave table
local function RegisterCancelTrigger(cells, wave)
	local done = false
	Trigger.OnEnteredFootprint(cells, function(actor)
		if done or actor.Owner ~= GDI or not actor.HasProperty("Move") then return end
		done = true
		wave.cancelled = true
	end)
end

WorldLoaded = function()
	GDI = Player.GetPlayer("GDI")
	Dinosaur = Player.GetPlayer("Dinosaur")
	GDI.Cash = 7000

	InitObjectives(GDI)
	EstablishObj = AddPrimaryObjective(GDI, "establish-base")
	EliminateObj = AddRequiredSecondaryObjective(GDI, "eliminate-dinosaurs")

	DinoWaves[1].entry = CPos.New(62, 10)
	DinoWaves[2].entry = CPos.New(62, 20)
	DinoWaves[3].entry = CPos.New(62, 30)
	DinoWaves[4].entry = CPos.New(62, 40)
	for _, wave in ipairs(DinoWaves) do
		ScheduleWave(wave)
	end

	RegisterCancelTrigger({ CPos.New(1, 31), CPos.New(2, 31), CPos.New(3, 31), CPos.New(4, 31) }, DinoWaves[1])
	RegisterCancelTrigger({ CPos.New(2, 52), CPos.New(14, 52) }, DinoWaves[2])
	RegisterCancelTrigger({ CPos.New(47, 1), CPos.New(60, 7), CPos.New(61, 7), CPos.New(62, 7) }, DinoWaves[3])

	-- DZ flare at waypoint Z (16,6) when the player
	-- enters the southern drop cells.
	Trigger.OnEnteredFootprint({ CPos.New(35, 57), CPos.New(36, 57), CPos.New(37, 57) }, function(actor)
		if DropFlareCreated or actor.Owner ~= GDI or not actor.HasProperty("Move") then return end
		DropFlareCreated = true
		Actor.Create("flare", true, { Owner = GDI, Location = DefaultFlareLocation.Location })
	end)

	Camera.Position = Map.CenterOfCell(DefaultCameraPosition.Location)
end

Tick = function()
	if Finished then return end

	if not BaseEstablished and #GDI.GetActorsByType("fact") > 0 then
		BaseEstablished = true
		GDI.MarkCompletedObjective(EstablishObj)
	end

	local dinos = CountLiveDinosaurs()
	if dinos > MaxDinosaursSeen then
		MaxDinosaursSeen = dinos
	end

	-- Win: no live dinosaurs left (All Destr. on Special).
	if MaxDinosaursSeen > 0 and dinos == 0 then
		Finished = true
		GDI.MarkCompletedObjective(EliminateObj)
	-- Lose: no required units left (All Destr. on Multi4).
	elseif GDI.HasNoRequiredUnits() then
		Finished = true
		if not BaseEstablished then
			GDI.MarkFailedObjective(EstablishObj)
		else
			GDI.MarkFailedObjective(EliminateObj)
		end
	end
end
