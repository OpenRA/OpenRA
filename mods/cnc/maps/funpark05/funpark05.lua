-- Copyright (c) The OpenRA Developers and Contributors
-- This file is part of OpenRA, see AUTHORS for details.
--
-- Funpark 05 (SCJ05EA), "Extinction": the player
-- leads the dinosaurs against the NOD base. Entering
-- forest cells reinforces more dinosaurs (rex1-4,
-- steg, tric, rapt and the large `lots` wave at the
-- base), and every destroyed `some`-tagged building
-- brings another wave. The enemy answers with
-- recurring rampage teams (tm1/tm2 Create Team
-- triggers, persistent) and base-defense teams when
-- tagged buildings are attacked (deft/defi). The
-- base itself does not produce: it has no bot, so
-- nothing ever issues production orders (tm3
-- Autocreate and prod House Discovered ->
-- Production are intentionally not ported) --
-- waves only ever recruit the placed guards.
-- sum2 likewise has no cells in the original INI.
--
-- Win/lose in the original are All Destr. triggers
-- on BadGuy/Multi4 and are ported as Tick checks:
-- the dinosaur side is counted explicitly, the NOD
-- side via HasNoRequiredUnits (counting only
-- currently existing actors is the faithful
-- behaviour: wiping everything present wins).

---@type player
local Dinosaur
---@type player
local Nod

---@type integer
local DestroyObj
local Finished = false
local MaxDinosaursSeen = 0
local DeftCooldown = false
local DefiCooldown = false

local DinoTypes = { "trex", "tric", "rapt", "steg" }

-- Buildings tagged `some` in the original: each
-- destruction brings one reinforcement wave.
local SomeCells = {
	["61,44"] = true, ["57,44"] = true, ["58,47"] = true,
	["55,52"] = true, ["50,44"] = true,
}

-- Buildings tagged `deft` / `defi` in the original:
-- attacks on them raise the defense teams.
-- Note: hand and tmpl cells use the importer's anchor
-- positions (+1y against the INI cells), as in the map.
local DeftCells = {
	["48,44"] = true, ["51,49"] = true, ["47,49"] = true,
	["48,52"] = true, ["53,52"] = true, ["57,52"] = true, ["60,47"] = true,
}
local DefiCells = {
	["46,53"] = true, ["59,44"] = true, ["55,44"] = true,
	["49,49"] = true, ["53,44"] = true, ["51,52"] = true,
}
local TaggedBuildingTypes = { "gtwr", "nuk2", "tmpl", "hand", "afld", "fact", "bio", "hq", "eye", "miss" }

-- Enemy units already claimed by a scripted team.
---@type table
local AssignedUnits = {}

---@param counts table
---@return table
local function BuildWaveList(counts)
	local types = {}
	for kind, count in pairs(counts) do
		for _ = 1, count do
			types[#types + 1] = kind
		end
	end
	return types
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

-- Recruit living, unassigned NOD units of the given
-- composition and send them hunting (TD Rampage and
-- Defend Base teams both close on the attackers).
---@param counts table
local function RecruitForHunt(counts)
	for kind, wanted in pairs(counts) do
		local taken = 0
		for _, actor in ipairs(Nod.GetActorsByType(kind)) do
			if taken >= wanted then break end
			if not actor.IsDead and not AssignedUnits[actor] then
				AssignedUnits[actor] = true
				taken = taken + 1
				IdleHunt(actor)
			end
		end
	end
end

-- Persistent enemy wave timer (original tm1/tm2
-- Create Team triggers re-fire on their interval).
---@param counts table
---@param intervalSeconds integer
local function ScheduleEnemyWave(counts, intervalSeconds)
	Trigger.AfterDelay(DateTime.Seconds(intervalSeconds), function()
		RecruitForHunt(counts)
		ScheduleEnemyWave(counts, intervalSeconds)
	end)
end

-- One-shot Player-Enters cell trigger reinforcing
-- dinosaurs for the player (original rex/steg/tric/
-- rapt/lots triggers). Spawned animals move to the
-- team waypoint, then guard there.
---@param cells table
---@param counts table
---@param entryCell CPos
---@param destination actor
local function RegisterWaveTrigger(cells, counts, entryCell, destination)
	local done = false
	Trigger.OnEnteredFootprint(cells, function(actor)
		if done or actor.Owner ~= Dinosaur or not actor.HasProperty("Move") then return end
		done = true
		Reinforcements.Reinforce(Dinosaur, BuildWaveList(counts), { entryCell }, 10, function(unit)
			unit.Move(destination.Location)
		end)
	end)
end

WorldLoaded = function()
	Dinosaur = Player.GetPlayer("Dinosaur")
	Nod = Player.GetPlayer("Nod")

	InitObjectives(Dinosaur)
	DestroyObj = AddPrimaryObjective(Dinosaur, "destroy-nod-base")

	RegisterWaveTrigger({ CPos.New(38, 50), CPos.New(38, 48), CPos.New(38, 47) }, { trex = 1 }, CPos.New(4, 10), waypoint0)
	RegisterWaveTrigger({ CPos.New(35, 40), CPos.New(35, 38), CPos.New(34, 38), CPos.New(33, 38), CPos.New(32, 38), CPos.New(31, 38) }, { trex = 1 }, CPos.New(4, 10), waypoint0)
	RegisterWaveTrigger({ CPos.New(60, 30), CPos.New(61, 30), CPos.New(62, 30) }, { trex = 1 }, CPos.New(4, 10), waypoint0)
	RegisterWaveTrigger({ CPos.New(37, 33), CPos.New(38, 33), CPos.New(39, 33), CPos.New(40, 33) }, { trex = 1 }, CPos.New(4, 10), waypoint0)
	RegisterWaveTrigger({ CPos.New(19, 35), CPos.New(20, 35), CPos.New(21, 35), CPos.New(22, 35), CPos.New(23, 35), CPos.New(24, 35), CPos.New(25, 35), CPos.New(26, 35), CPos.New(27, 35), CPos.New(28, 35) }, { steg = 3 }, CPos.New(4, 20), waypoint0)
	RegisterWaveTrigger({ CPos.New(54, 5), CPos.New(55, 5), CPos.New(56, 5), CPos.New(42, 17), CPos.New(43, 17), CPos.New(44, 17) }, { tric = 3 }, CPos.New(4, 30), waypoint0)
	RegisterWaveTrigger({ CPos.New(19, 53), CPos.New(19, 54), CPos.New(19, 55), CPos.New(20, 55), CPos.New(21, 55), CPos.New(21, 56), CPos.New(21, 57), CPos.New(21, 58), CPos.New(21, 59), CPos.New(21, 60) }, { rapt = 6 }, CPos.New(4, 40), waypoint0)
	RegisterWaveTrigger({ CPos.New(43, 45), CPos.New(43, 47), CPos.New(44, 44), CPos.New(44, 45), CPos.New(44, 47), CPos.New(44, 48), CPos.New(44, 49) }, { tric = 5, trex = 3, rapt = 10, steg = 5 }, CPos.New(4, 50), waypoint0)

	for _, kind in ipairs(TaggedBuildingTypes) do
		for _, building in ipairs(Nod.GetActorsByType(kind)) do
			local key = building.Location.X .. "," .. building.Location.Y
			if SomeCells[key] then
				Trigger.OnKilled(building, function()
					Reinforcements.Reinforce(Dinosaur, BuildWaveList({ tric = 1, trex = 1, rapt = 3, steg = 1 }), { CPos.New(4, 34) }, 10, function(unit)
						unit.Move(waypoint1.Location)
					end)
				end)
			end
			if DeftCells[key] then
				Trigger.OnDamaged(building, function()
					if DeftCooldown then return end
					DeftCooldown = true
					Trigger.AfterDelay(DateTime.Seconds(60), function() DeftCooldown = false end)
					RecruitForHunt({ ltnk = 2, stnk = 2, ftnk = 2, arty = 1 })
				end)
			end
			if DefiCells[key] then
				Trigger.OnDamaged(building, function()
					if DefiCooldown then return end
					DefiCooldown = true
					Trigger.AfterDelay(DateTime.Seconds(60), function() DefiCooldown = false end)
					RecruitForHunt({ e3 = 5, e5 = 5 })
				end)
			end
		end
	end

	ScheduleEnemyWave({ e5 = 5, stnk = 1, ftnk = 1 }, 420)
	ScheduleEnemyWave({ bike = 4 }, 720)

	Camera.Position = Map.CenterOfCell(DefaultCameraPosition.Location)
end

Tick = function()
	if Finished then return end

	local dinos = CountLiveDinosaurs()
	if dinos > MaxDinosaursSeen then
		MaxDinosaursSeen = dinos
	end

	-- Win: NOD annihilated (All Destr. on BadGuy).
	if Nod.HasNoRequiredUnits() then
		Finished = true
		Dinosaur.MarkCompletedObjective(DestroyObj)
	-- Lose: every dinosaur dead (All Destr. on Multi4).
	elseif MaxDinosaursSeen > 0 and dinos == 0 then
		Finished = true
		Dinosaur.MarkFailedObjective(DestroyObj)
	end
end
