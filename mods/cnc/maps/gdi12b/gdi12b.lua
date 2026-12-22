--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   as published by the Free Software Foundation, either version 3 of
   the License, or (at your option) any later version. For more
   information, see COPYING.
]]

-- GDI mission 12b, Saving Doctor Mobius (SCG12EB.INI).
--
-- Original time unit is 6 s per Time step (HouseClass::AI,
-- TriggerTime = TICKS_PER_MINUTE/10). [Triggers] mapping:
--   prod    Time 4    Nod production from 24 s (in gdi12b-AI.lua).
--   atk1    Player Enters cells (24 cells) -> Create Team nod1 once.
--   atk2    Player Enters cells (6 cells) -> Create Team nod2 once.
--   atk3    Player Enters cells (6 cells) -> Create Team nod3 once.
--   atk4    Player Enters cells (9 cells) -> Create Team nod4 once.
--   xxxx    Time 100, Persist=2 (repeating every 600 s) -> Create Team
--           nod1 repeatedly until delx destroys trigger XXXX.
--   yyyy    Time 185, Persist=2 (repeating every 1110 s) -> Create Team
--           nod2 repeatedly until dely destroys trigger YYYY.
--   delx    Player Enters cells -> Dstry Trig XXXX.
--   dely    Player Enters cells -> Dstry Trig YYYY.
--   auto    Discovered (volatile) on five structures -> ActivateNodAutocreate
--           (a GDI discoverer or the engine's nil discoverer counts; Nod
--           discovering its own buildings does not).
--   rnf1    Time 0    Reinforce gdi1: E2 x4 + APC at the south house edge,
--           route waypoint 0, 1, 4, Unload at waypoint 4, then Guard.
--   rnf2    Time 10   Reinforce gdi2: TRAN, route waypoint 0, 14, 15, 16;
--           lands at waypoint 16 (empty Chinook, no exit path).
--   rnf3    Player Enters cells (8 cells) -> Reinforce gdi3: MTNK, route
--           waypoint 0, 1, 2.
--   rnf4    Time 6    Reinforce gdi4: MSAM, route waypoint 0, 1, 3.
--   rnf5    Time 8    Reinforce gdi5: HTNK, route waypoint 0, 1.
--   rnf6    Destroyed, Persist=1 on all seven SAM sites -> Reinforce gdi2
--           again (the Time trigger sends the extraction TRAN before the
--           SAMs are gone; the SAMs may shoot it down).
--   win     Civ. Evac. -> Mobius boards an extraction TRAN, the TRAN flies
--           south out of the map (House Edge=South) -> victory.
--   los1    Destroyed on MOEBIUS -> immediate defeat.
--   lose    All Destr. GoodGuy with the 30 s EndCountDown.
--
-- grd1 ([TeamTypes]) is referenced by no trigger in this mission and is not
-- wired (documented dead TeamType). There is no hunt, airstrike or
-- dead-trigger port in this mission.
--
-- Shared with gdi12b-AI.lua: MissionFinished, StartNodAI, StartNodProduction,
-- ActivateNodAutocreate, StartNodTeam.

MissionFinished = false

local AI = CampaignAI

-- rnf6 is attached to all seven SAM sites.
local SamSites = { Actor156, Actor157, Actor158, Actor159, Actor186, Actor187, Actor191 }
-- auto is attached to the two OBLI and three GUN of the Nod base.
local AutoBuildings = { Actor174, Actor175, Actor176, Actor188, Actor192 }

local GDI
local Nod
local EvacuateMobius
local DestroySams
local Mobius
local MobiusID
local ExtractionTrans = {}
local RetreatOrdered = {}
local XxxxCancelled = false
local YyyyCancelled = false

-- House Edge=South: Map.Calculated_Cell(SOURCE_SOUTH) picks a clear cell on
-- row MapCellY+MapCellHeight = 61, which is outside the playable bounds
-- (y 17-60) in this scenario. The imported terrain has the clear gap
-- x 30-33 in the south rock border; use (31,60), the playable cell directly
-- in front of it, so reinforcements spawn inside the map.
local SouthEntry = CPos.New(31, 60)
-- MISSION_RETREAT flies toward the friendly map edge (South): one row
-- outside the playable bounds (y 17-60) at the landing longitude.
local ExitCell = CPos.New(5, 61)
-- Boarding assist around the waypoint 16 touchdown (5,51).
local TouchdownRanges = { { 4, 7, 49, 53 } }

---@param tenths any
local function TriggerTime(tenths)
	return DateTime.Seconds(tenths * 6)
end

---@param actor actor
local function SetDefendStance(actor)
	if actor ~= nil and not actor.IsDead and actor.HasProperty("Stance") then
		actor.Stance = "Defend"
	end
end

local function SetupInitialStances()
	Utils.Do(Nod.GetGroundAttackers(), SetDefendStance)
end

---@param ranges table
---@return cpos
local function FootprintCells(ranges)
	local cells = {}
	for _, range in ipairs(ranges) do
		for y = range[3], range[4] do
			for x = range[1], range[2] do
				cells[#cells + 1] = CPos.New(x, y)
			end
		end
	end
	return cells
end

-- Exact [CellTriggers] cells from SCG12EB.INI.
local ATK1Cells = FootprintCells({ { 41, 43, 53, 60 } })
local ATK2Cells = FootprintCells({ { 11, 12, 45, 45 }, { 10, 11, 46, 46 }, { 9, 10, 47, 47 } })
local ATK3Cells = FootprintCells({ { 52, 53, 47, 47 }, { 51, 52, 48, 48 }, { 50, 51, 49, 49 } })
local ATK4Cells = FootprintCells({ { 16, 18, 27, 29 } })
local DELXCells = FootprintCells({ { 24, 25, 24, 35 }, { 49, 56, 39, 39 }, { 48, 56, 40, 40 } })
local DELYCells = FootprintCells({ { 33, 34, 23, 30 }, { 33, 36, 31, 32 }, { 48, 56, 34, 35 } })
local RNF3Cells = FootprintCells({ { 19, 20, 53, 56 } })

local function SendGdi1()
	if MissionFinished then return end
	Media.PlaySpeechNotification(GDI, "Reinforce")
	local result = Reinforcements.ReinforceWithTransport(GDI, "apc",
		{ "e2", "e2", "e2", "e2" },
		{ SouthEntry, waypoint0.Location, waypoint1.Location, waypoint4.Location })
	local apc = result[1]
	Trigger.AfterDelay(0, function()
		SetDefendStance(apc)
	end)
	Trigger.OnPassengerExited(apc, function(_, passenger)
		SetDefendStance(passenger)
	end)
end

local function SendGdi3()
	if MissionFinished then return end
	Media.PlaySpeechNotification(GDI, "Reinforce")
	Reinforcements.Reinforce(GDI, { "mtnk" },
		{ SouthEntry, waypoint0.Location, waypoint1.Location, waypoint2.Location },
		25, SetDefendStance)
end

local function SendGdi4()
	if MissionFinished then return end
	Media.PlaySpeechNotification(GDI, "Reinforce")
	-- Easy bonus: one extra MSAM in the rnf4 reinforcement wave.
	local units = { "msam" }
	if Difficulty == "easy" then
		units = { "msam", "msam" }
	end
	Reinforcements.Reinforce(GDI, units,
		{ SouthEntry, waypoint0.Location, waypoint1.Location, waypoint3.Location },
		25, SetDefendStance)
end

local function SendGdi5()
	if MissionFinished then return end
	Media.PlaySpeechNotification(GDI, "Reinforce")
	Reinforcements.Reinforce(GDI, { "htnk" },
		{ SouthEntry, waypoint0.Location, waypoint1.Location },
		25, SetDefendStance)
end

local function SendExtractionTran()
	if MissionFinished then return end
	Media.PlaySpeechNotification(GDI, "Reinforce")
	local result = Reinforcements.ReinforceWithTransport(GDI, "tran", nil,
		{ SouthEntry, waypoint0.Location, waypoint14.Location, waypoint15.Location, waypoint16.Location })
	if result ~= nil and result[1] ~= nil then
		ExtractionTrans[#ExtractionTrans + 1] = result[1]
	end
end

local function PruneExtractionTrans()
	for index = #ExtractionTrans, 1, -1 do
		if not AI.IsAliveAndInWorld(ExtractionTrans[index]) then
			table.remove(ExtractionTrans, index)
		end
	end
end

local function FindCarrierTran()
	for _, tran in ipairs(ExtractionTrans) do
		if AI.IsAliveAndInWorld(tran) and tran.HasProperty("Passengers") then
			for _, passenger in ipairs(tran.Passengers) do
				if passenger.ActorID == MobiusID then
					return tran
				end
			end
		end
	end
	return nil
end

local function FindBoardableTran()
	local best, bestDistance
	for _, tran in ipairs(ExtractionTrans) do
		if AI.IsAliveAndInWorld(tran) and tran.HasProperty("LoadPassenger") then
			local dx = tran.Location.X - Mobius.Location.X
			local dy = tran.Location.Y - Mobius.Location.Y
			local distance = dx * dx + dy * dy
			if bestDistance == nil or distance < bestDistance then
				best, bestDistance = tran, distance
			end
		end
	end
	return best
end

local function BoardMobius()
	if MissionFinished or Mobius == nil or Mobius.IsDead or not Mobius.IsInWorld then return end
	local tran = FindBoardableTran()
	if tran == nil then return end
	-- LoadPassenger requires an idle passenger: cancel Mobius' walk and
	-- board on the next tick once the engine has made him idle.
	if not Mobius.IsIdle then
		if Mobius.HasProperty("Stop") then Mobius.Stop() end
		Trigger.AfterDelay(0, BoardMobius)
		return
	end
	-- Cargo passengers are out of the world. Scripted LoadPassenger does not
	-- remove an in-world actor itself, so leave the map first (frame-end
	-- removal) and board on the following tick.
	Mobius.IsInWorld = false
	Trigger.AfterDelay(0, function()
		if MissionFinished or Mobius.IsDead then return end
		if tran ~= nil and AI.IsAlive(tran) and tran.HasProperty("LoadPassenger") then
			tran.LoadPassenger(Mobius)
		end
	end)
end

local function WinMission()
	if MissionFinished then return end
	MissionFinished = true
	GDI.MarkCompletedObjective(EvacuateMobius)
end

local function LoseMission()
	if MissionFinished then return end
	MissionFinished = true
	GDI.MarkFailedObjective(EvacuateMobius)
end

local function CheckObjectives()
	if MissionFinished then return end

	PruneExtractionTrans()
	local carrier = FindCarrierTran()
	if carrier ~= nil then
		local key = carrier.ActorID
		if not RetreatOrdered[key] then
			RetreatOrdered[key] = true
			if carrier.HasProperty("Move") then
				carrier.Move(ExitCell)
			end
			-- Civ. Evac.: trigger the win as soon as Mobius is aboard and
			-- the TRAN starts its retreat (do not wait until it reaches or
			-- stops at the map edge; the level ends during the retreat).
			WinMission()
			return
		end
	end

	-- HouseClass::EndCountDown is 30 s.
	if DateTime.GameTime <= DateTime.Seconds(30) then return end

	if GDI.HasNoRequiredUnits() then
		LoseMission()
	end
end

---@param _ any
---@param discoverer any
local function OnAutoDiscovered(_, discoverer)
	if MissionFinished then return end
	if discoverer ~= nil and discoverer == Nod then return end
	ActivateNodAutocreate()
end

---@param cells cpos
---@param callback any
local function OnFirstEntry(cells, callback)
	AI.OnFirstEntry(cells, GDI, callback, {
		isFinished = function() return MissionFinished end,
	})
end

-- xxxx/yyyy are Persist=2 Time triggers: they fire every 100 / 185 time
-- units (600 s / 1110 s) until delx/dely destroy them. The first fire is
-- 600 s / 1110 s after mission start.
---@param teamName string
---@param intervalSeconds any
---@param isCancelled function
local function ScheduleRepeatingTeam(teamName, intervalSeconds, isCancelled)
	local function schedule()
		Trigger.AfterDelay(DateTime.Seconds(intervalSeconds), function()
			if MissionFinished then return end
			if isCancelled() then return end
			StartNodTeam(teamName)
			if not MissionFinished and not isCancelled() then
				schedule()
			end
		end)
	end
	schedule()
end

WorldLoaded = function()
	GDI = Player.GetPlayer("GDI")
	Nod = Player.GetPlayer("Nod")
	Mobius = Actor196
	MobiusID = Mobius.ActorID

	-- Easy bonus: 1000 extra credits for GDI (Normal/Hard: original 5000).
	GDI.Cash = Difficulty == "easy" and 6000 or 5000

	Camera.Position = Map.CenterOfCell(DefaultCameraPosition.Location)

	InitObjectives(GDI)
	EvacuateMobius = AddPrimaryObjective(GDI, "evacuate-mobius")
	DestroySams = AddSecondaryObjective(GDI, "destroy-all-sams")

	StartNodAI(GDI, Nod)
	SetupInitialStances()

	-- prod: Time 4 -> 24 s.
	Trigger.AfterDelay(TriggerTime(4), StartNodProduction)

	-- xxxx: Time 100, Persist=2 -> nod1 every 600 s until delx.
	ScheduleRepeatingTeam("nod1", 600, function() return XxxxCancelled end)
	-- yyyy: Time 185, Persist=2 -> nod2 every 1110 s until dely.
	ScheduleRepeatingTeam("nod2", 1110, function() return YyyyCancelled end)

	-- atk1-atk4: Player Enters -> Create Team nod1-nod4 once.
	OnFirstEntry(ATK1Cells, function() StartNodTeam("nod1") end)
	OnFirstEntry(ATK2Cells, function() StartNodTeam("nod2") end)
	OnFirstEntry(ATK3Cells, function() StartNodTeam("nod3") end)
	OnFirstEntry(ATK4Cells, function() StartNodTeam("nod4") end)

	-- delx/dely: Player Enters -> Dstry Trig XXXX/YYYY.
	OnFirstEntry(DELXCells, function() XxxxCancelled = true end)
	OnFirstEntry(DELYCells, function() YyyyCancelled = true end)

	-- auto: Discovered (Persist=0, volatile) on five Nod structures.
	for _, building in ipairs(AutoBuildings) do
		Trigger.OnDiscovered(building, OnAutoDiscovered)
	end

	-- rnf1 at t=0 (HouseClass::AI fires Time-0 triggers immediately).
	SendGdi1()
	-- rnf2: Time 10 -> 60 s.
	Trigger.AfterDelay(TriggerTime(10), SendExtractionTran)
	-- rnf3: Player Enters -> gdi3.
	OnFirstEntry(RNF3Cells, SendGdi3)
	-- rnf4: Time 6 -> 36 s; rnf5: Time 8 -> 48 s.
	Trigger.AfterDelay(TriggerTime(6), SendGdi4)
	Trigger.AfterDelay(TriggerTime(8), SendGdi5)

	-- rnf6: Destroyed, Persist=1 on all seven SAM sites -> second TRAN.
	Trigger.OnAllKilled(SamSites, function()
		if MissionFinished then return end
		GDI.MarkCompletedObjective(DestroySams)
		SendExtractionTran()
	end)

	-- Boarding assist: Mobius walking into the touchdown cells next to the
	-- landed TRAN gets loaded (the player can also load him manually).
	Trigger.OnEnteredFootprint(FootprintCells(TouchdownRanges), function(actor)
		if MissionFinished or actor == nil or actor ~= Mobius then return end
		BoardMobius()
	end)

	-- los1: Mobius dies -> immediate defeat.
	Trigger.OnKilled(Mobius, function()
		LoseMission()
	end)
end

Tick = function()
	CheckObjectives()
end
