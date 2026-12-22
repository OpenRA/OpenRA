--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   as published by the Free Software Foundation, either version 3 of
   the License, or (at your option) any later version. For more
   information, see COPYING.
]]

-- GDI mission 11, Code Name Delphi (SCG11EA.INI).
--
-- Original time unit is 6 s per Time step (HouseClass::AI,
-- TriggerTime = TICKS_PER_MINUTE/10). [Triggers] mapping:
--   prod    Time 5    Nod production from 30 s (in gdi11-AI.lua).
--   atk1    Time 70   Create Team nod2 at 420 s.
--   atk2    Time 90   Create Team nod3 at 540 s.
--   atk3    Time 95   Create Team nod1 at 570 s.
--   atk4    Time 150  Create Team nod4 at 900 s.
--   atk5    Time 170  Create Team nod5 at 1020 s.
--   auto    Time 200  Autocreate teams auto1-auto9 from 1200 s.
--   grd1    Destroyed (volatile) on the FTNK at (51,27) -> team grd1
--           (in gdi11-AI.lua).
--   rnf1    Time 0    Reinforce GDI2 (E2 x3 + LST) at mission start.
--   rnf4    Time 0    Reinforce GDI2 again: the original ships two
--           identical Time-0 waves (like gdi07 rnf1/rnf2); the port
--           staggers them 5 s apart so their LSTs do not overlap.
--   rnf2    Player Enters (GoodGuy) on the beach cells -> Reinforce GDI1
--           (MCV + LST) once. Cells: x 9-17, y 49-50 plus x 16-17,
--           y 51-54.
--   chin    Player Enters (GoodGuy), cells x 48-49, y 3-15 -> Reinforce
--           chin: an empty TRAN flies to waypoint 24 (56,6) next to
--           Delphi and lands there (no exit path, gdi09 empty-Chinook
--           pattern). Boarding Delphi wins the mission (Civ. Evac.).
--   dzne    Player Enters (GoodGuy), cells x 35-37, y 3-13 -> DZ flare
--           at waypoint 25 ('Z').
--   hunt    Destroyed, Persist=1 on eight buildings -> All to Hunt.
--   air1    Destroyed, Persist=1 on four SAMs -> GDI airstrike.
--   win     Civ. Evac. -- Delphi boarded on the extraction Chinook.
--           Destroying all Nod does NOT win this mission.
--   los1    Destroyed on DELPHI -> immediate defeat.
--   lose    All Destr. GoodGuy with the 30 s EndCountDown.
-- There are no dead triggers or TeamTypes in this mission.
--
-- Shared with gdi11-AI.lua: MissionFinished, StartNodAI, StartNodProduction,
-- ActivateNodAutocreate, StartNodTeam, AllNodHunt.

MissionFinished = false

local AI = CampaignAI

local SamSites = { sam1, sam2, sam3, sam4 }
-- hunt: FACT, PROC, AFLD, HAND and the four tagged NUKE power plants
-- (nodpower1-4 at (41,9), (43,9), (24,10), (26,10)).
local HuntBuildings = {
	NodCYard, nodrefinery, nodairfield, handofnod,
	nodpower1, nodpower2, nodpower3, nodpower4,
}

local GDI
local Nod
local EvacuateDelphi
local DestroySams
local ExtractionTran

local LandingWave = { "e2", "e2", "e2" }
-- Shoreline from the imported terrain: solid land reaches y 53 at
-- lanes 11/12/15, open water starts at y 54. The LSTs therefore
-- unload at (lane, 54) so passengers step ashore onto (lane, 53)
-- and rally inland; the first two waves use lanes 11 and 15 so
-- their craft stay apart, the MCV wave uses lane 12.
local FirstLane = 11
local SecondLane = 15
local McvLane = 12
local BeachRally = CPos.New(13, 51)

---@param tenths any
local function TriggerTime(tenths)
	return DateTime.Seconds(tenths * 6)
end

---@param actor actor
local function SetDefendStance(actor)
	if not actor.IsDead and actor.HasProperty("Stance") then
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

---@param units actor[]
---@param lane any
local function SendLandingWave(units, lane)
	ReinforceWithLandingCraft(GDI, units, CPos.New(lane, 58), CPos.New(lane, 54), BeachRally)
end

local function SendInitialWaves()
	-- rnf1 and rnf4 are both Time 0 Reinforce GDI2 in the original.
	SendLandingWave(LandingWave, FirstLane)
	Trigger.AfterDelay(DateTime.Seconds(5), function()
		if MissionFinished then return end
		SendLandingWave(LandingWave, SecondLane)
	end)
end

local function SendMcvWave()
	if MissionFinished then return end
	Media.PlaySpeechNotification(GDI, "Reinforce")
	SendLandingWave({ "mcv" }, McvLane)
end

local function SendExtraction()
	if MissionFinished or ExtractionTran ~= nil then return end
	Media.PlaySpeechNotification(GDI, "Reinforce")
	-- chin: an empty TRAN (Move:24 only, no Unload) flies in from the
	-- north edge and lands at waypoint 24 next to Delphi; without an
	-- exit path it stays there (gdi09 empty-Chinook pattern).
	local result = Reinforcements.ReinforceWithTransport(GDI, "tran", nil,
		{ CPos.New(56, 2), waypoint24.Location })
	ExtractionTran = result[1]
end

local function WinMission()
	if MissionFinished then return end
	MissionFinished = true
	GDI.MarkCompletedObjective(EvacuateDelphi)
end

local function LoseMission()
	if MissionFinished then return end
	MissionFinished = true
	GDI.MarkFailedObjective(EvacuateDelphi)
end

---@return boolean
local function IsDelphiAboard()
	if ExtractionTran == nil or not AI.IsAliveAndInWorld(ExtractionTran)
		or not ExtractionTran.HasProperty("Passengers") then
		return false
	end
	for _, passenger in ipairs(ExtractionTran.Passengers) do
		if passenger.ActorID == Actor192.ActorID then
			return true
		end
	end
	return false
end

local function BoardDelphi()
	if MissionFinished or ExtractionTran == nil or not AI.IsAliveAndInWorld(ExtractionTran)
		or not ExtractionTran.HasProperty("LoadPassenger")
		or Actor192.IsDead or not Actor192.IsInWorld then
		return
	end
	-- LoadPassenger requires an idle passenger: cancel Delphi's walk and
	-- board on the next tick once the engine has made him idle.
	if not Actor192.IsIdle then
		if Actor192.HasProperty("Stop") then Actor192.Stop() end
		Trigger.AfterDelay(0, BoardDelphi)
		return
	end
	-- Cargo passengers are out of the world. Scripted LoadPassenger does not
	-- remove an in-world actor itself, so leave the map first (frame-end
	-- removal) and board on the following tick.
	Actor192.IsInWorld = false
	Trigger.AfterDelay(0, function()
		if MissionFinished or Actor192.IsDead then return end
		if ExtractionTran ~= nil and AI.IsAliveAndInWorld(ExtractionTran)
			and ExtractionTran.HasProperty("LoadPassenger") then
			ExtractionTran.LoadPassenger(Actor192)
		end
	end)
end

local function CheckObjectives()
	if MissionFinished then return end

	-- Civ. Evac.: Delphi is aboard the extraction Chinook. Passengers are
	-- out of the world while carried, so this also catches a manual load
	-- ordered by the player.
	if IsDelphiAboard() then
		WinMission()
		return
	end

	-- HouseClass::EndCountDown is 30 s.
	if DateTime.GameTime <= DateTime.Seconds(30) then return end

	if GDI.HasNoRequiredUnits() then
		LoseMission()
	end
end

WorldLoaded = function()
	GDI = Player.GetPlayer("GDI")
	Nod = Player.GetPlayer("Nod")

	GDI.Cash = 4000

	Camera.Position = Map.CenterOfCell(DefaultCameraPosition.Location)

	InitObjectives(GDI)
	EvacuateDelphi = AddPrimaryObjective(GDI, "evacuate-delphi")
	DestroySams = AddSecondaryObjective(GDI, "destroy-sams")

	StartNodAI(GDI, Nod)
	SetupInitialStances()

	Trigger.AfterDelay(TriggerTime(5), StartNodProduction)
	Trigger.AfterDelay(TriggerTime(70), function()
		StartNodTeam("nod2")
	end)
	Trigger.AfterDelay(TriggerTime(90), function()
		StartNodTeam("nod3")
	end)
	Trigger.AfterDelay(TriggerTime(95), function()
		StartNodTeam("nod1")
	end)
	Trigger.AfterDelay(TriggerTime(150), function()
		StartNodTeam("nod4")
	end)
	Trigger.AfterDelay(TriggerTime(170), function()
		StartNodTeam("nod5")
	end)
	Trigger.AfterDelay(TriggerTime(200), ActivateNodAutocreate)

	SendInitialWaves()

	-- rnf2: the first GDI unit on the beach calls in the MCV wave
	-- (once; a Nod entry does not count).
	AI.OnFirstEntry(FootprintCells({ { 9, 17, 49, 50 }, { 16, 17, 51, 54 } }),
		GDI, SendMcvWave, { isFinished = function() return MissionFinished end })

	-- chin: a GDI unit in the north-east corridor calls the extraction
	-- Chinook (once).
	AI.OnFirstEntry(FootprintCells({ { 48, 49, 3, 15 } }),
		GDI, SendExtraction, { isFinished = function() return MissionFinished end })

	-- dzne: a GDI unit in the northern corridor drops the DZ flare at
	-- waypoint 25 ('Z'); no unit is invented for it.
	AI.OnFirstEntry(FootprintCells({ { 35, 37, 3, 13 } }),
		GDI, function()
			if MissionFinished then return end
			Actor.Create("flare", true, { Owner = GDI, Location = DefaultFlareLocation.Location })
		end, { isFinished = function() return MissionFinished end })

	-- Boarding assist: Delphi walking into the touchdown cells next to
	-- the landed Chinook gets loaded (TD civilians enter the helicopter
	-- on contact); the player can also load him manually.
	Trigger.OnEnteredFootprint(FootprintCells({ { 55, 57, 5, 7 } }), function(actor)
		if MissionFinished or actor == nil or actor.Type ~= "delphi" then return end
		BoardDelphi()
	end)

	-- los1: Delphi dies -> immediate defeat.
	Trigger.OnKilled(Actor192, function()
		LoseMission()
	end)

	Trigger.OnAllKilled(HuntBuildings, function()
		if MissionFinished then return end
		AllNodHunt()
	end)

	Trigger.OnAllKilled(SamSites, function()
		if MissionFinished then return end
		GDI.MarkCompletedObjective(DestroySams)
		Actor.Create("airstrike.proxy", true, { Owner = GDI })
	end)

end

Tick = function()
	CheckObjectives()
end
