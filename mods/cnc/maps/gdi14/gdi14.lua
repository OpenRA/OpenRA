--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is subject to the
   terms of the GNU General Public License as published by its COPYING
   file, such as https://raw.githubusercontent.com/OpenRA/OpenRA/pdf-head/COPYING.
]]

-- GDI 14 "Fish in a Barrel" (SCG14EA): a pure survival/advance mission with
-- no economy. The GDI forces start in the south-west corner, a Nod convoy
-- streams north-to-south through the valley, and the mission is won once
-- every BadGuy unit is destroyed (original All Destr. trigger, including
-- STNKs; see rules.yaml) and lost once the GDI force is gone (30 s
-- EndCountDown like gdi13a).
--
-- Triggers (SCG14EA.INI [Triggers]/[CellTriggers], decoded below):
--   Player Enters (BadGuy) ftk1/ftk2/bug1/bug2/ltk1/ltk2 -> Reinforce waves
--   Player Enters (GoodGuy) art1/art2 -> Create Team from the Guard ARTY pool
--   Player Enters (GoodGuy) stk3 -> Reinforce stank3
--   Destroyed (Actor43, a Guard ARTY) stk1 -> Reinforce stank1
--   # Units Dstr. 8 (BadGuy) stk2 -> Reinforce stank2 (in gdi14-AI.lua)

local AI = CampaignAI
MissionFinished = false
local GDI = nil
local Nod = nil
local DestroyConvoyObjective = nil

---@param cellNumbers cpos
---@return table
local function Cells(cellNumbers)
	local result = {}
	for _, cell in ipairs(cellNumbers) do
		result[#result + 1] = CPos.New(cell % 64, math.floor(cell / 64))
	end
	return result
end

-- [CellTriggers] of SCG14EA (INI cell numbers, x = cell % 64, y = cell / 64).
local Art1Cells = Cells({
	2845, 2846, 2847, 2848, 2849,
	2909, 2910, 2911, 2912, 2913,
})
local Art2Cells = Cells({
	2653, 2654, 2655, 2656, 2657, 2658,
	2717, 2718, 2719, 2720, 2721, 2722,
})
local Bug1Cells = Cells({
	2478, 2479, 2480, 2481, 2482, 2483, 2484, 2485, 2486, 2487, 2488, 2489,
	2542, 2543, 2544, 2545, 2546, 2547, 2548, 2549, 2550, 2551, 2552, 2553,
})
local Bug2Cells = Cells({
	2022, 2023, 2086, 2087, 2150, 2151,
	2214, 2215, 2278, 2279, 2342, 2343,
})
local Ftk1Cells = Cells({
	1172, 1173, 1174, 1175, 1176, 1177, 1178,
	1236, 1237, 1238, 1239, 1240, 1241, 1242,
})
local Ftk2Cells = Cells({
	1355, 1356, 1357, 1358, 1359, 1360,
	1419, 1420, 1421, 1422, 1423, 1424,
})
local Ltk1Cells = Cells({
	1809, 1810, 1873, 1874, 1937, 1938,
	2001, 2002, 2065, 2066, 2129, 2130,
})
local Ltk2Cells = Cells({
	1435, 1436, 1499, 1500, 1563, 1564,
	1627, 1628, 1691, 1692, 1755, 1756,
})
local Stk3Cells = Cells({
	2099, 2100, 2101, 2162, 2163, 2164, 2225, 2226, 2227,
})

local function IsDone()
	return MissionFinished
end

---@param cells cpos
---@param owner player
---@param callback any
local function OnFirstEntry(cells, owner, callback)
	AI.OnFirstEntry(cells, owner, callback, {
		isFinished = IsDone,
	})
end

---@param name string
local function StartWave(name)
	if MissionFinished then return end
	SendWaveTeam(name)
end

local function CheckObjectives()
	if MissionFinished then return end

	if Nod.HasNoRequiredUnits() then
		MissionFinished = true
		GDI.MarkCompletedObjective(DestroyConvoyObjective)
		return
	end

	if DateTime.GameTime > DateTime.Seconds(30) and GDI.HasNoRequiredUnits() then
		MissionFinished = true
		GDI.MarkFailedObjective(DestroyConvoyObjective)
	end
end

function WorldLoaded()
	GDI = Player.GetPlayer("GDI")
	Nod = Player.GetPlayer("Nod")

	InitObjectives(GDI)
	DestroyConvoyObjective = AddPrimaryObjective(GDI, "destroy-convoy")

	Camera.Position = Map.CenterOfCell(Actor46.Location)

	StartNodWaves(GDI, Nod)
	SpawnEasyReinforcements()

	-- stk1: the (27,44) Guard ARTY dies -> stank1 Reinforce.
	Trigger.OnKilled(Actor43, function()
		if MissionFinished then return end
		StartWave("stank1")
	end)

	-- Reinforce waves: BadGuy Player Enters triggers.
	OnFirstEntry(Ftk1Cells, Nod, function() StartWave("ftank1") end)
	OnFirstEntry(Ftk2Cells, Nod, function() StartWave("ftank2") end)
	OnFirstEntry(Bug1Cells, Nod, function() StartWave("buggy1") end)
	OnFirstEntry(Bug2Cells, Nod, function() StartWave("buggy2") end)
	OnFirstEntry(Ltk1Cells, Nod, function() StartWave("ltank1") end)
	OnFirstEntry(Ltk2Cells, Nod, function() StartWave("ltank2") end)

	-- Create Team ARTY teams and stank3: GoodGuy Player Enters triggers.
	OnFirstEntry(Art1Cells, GDI, function() StartArtTeam("art1") end)
	OnFirstEntry(Art2Cells, GDI, function() StartArtTeam("art2") end)
	OnFirstEntry(Stk3Cells, GDI, function() StartWave("stank3") end)
end

function Tick()
	CheckObjectives()
end
