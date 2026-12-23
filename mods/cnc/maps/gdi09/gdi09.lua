--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   as published by the Free Software Foundation, either version 3 of
   the License, or (at your option) any later version. For more
   information, see COPYING.
]]

-- GDI mission 09, Secure the Danube (SCG09EA.INI).
--
-- Original time unit is 6 s per Time step (HouseClass::AI,
-- TriggerTime = TICKS_PER_MINUTE/10). [Triggers] mapping:
--   prod    Time 80   Nod production from 480 s (in gdi09-AI.lua).
--   grd1    Time 2    Create Team grd1 at 12 s.
--   atk1    Time 80   Create Team nod1 at 480 s.
--   atk2    Time 95   Create Team nod2 at 570 s.
--   atk3    Time 130  Create Team nod3 at 780 s.
--   atk4    Time 135  Create Team nod4 at 810 s.
--   atk5    Time 180  Create Team nod5 at 1080 s.
--   auto    Time 210  Autocreate teams auto1-auto8 from 1260 s.
--   grd2    Destroyed (volatile) on the Sticky ARTY/E4 -> team grd2
--           (in gdi09-AI.lua).
--   chn2    Time 5    Reinforce gdi2 at 30 s: Chinook with E2 x3, E3 x2
--           unloading at waypoint 0.
--   chn1    Destroyed, Persist=1 on both southern GUNs -> Reinforce gdi3
--           (empty Chinook to waypoint 0).
--   bot1    Player Enters (GoodGuy) on the shore footprint -> Reinforce
--           gdi1 (gunboat).
--   bot2    Destroyed on the GUN at (34,33) -> Reinforce gdi1 (gunboat).
--   bot3    Destroyed on the GUN at (32,33) -> Reinforce gdi1 (gunboat).
--   air1    Destroyed, Persist=1 on four SAMs -> GDI airstrike.
--   dzne    Time 2    DZ at 'Z': drop-zone flare at waypoint 25 at 12 s.
--   hunt    Destroyed, Persist=1 on ten buildings -> All to Hunt.
--   win/lose All Destr. BadGuy/GoodGuy with the 30 s EndCountDown.
-- There are no dead triggers or TeamTypes in this mission.
--
-- Shared with gdi09-AI.lua: MissionFinished, StartNodAI, StartNodProduction,
-- ActivateNodAutocreate, StartNodTeam, AllNodHunt.

MissionFinished = false

local AI = CampaignAI

local SamSites = { sam1, sam2, sam3, sam4 }
-- hunt: FACT, PROC, AFLD, HAND, OBLI and the five NUKE power plants.
local HuntBuildings = {
	NodCYard, nodrefinery, nodairfield, handofnod, nodobelisk,
	nodpower1, nodpower2, nodpower3, nodpower4, nodpower5,
}
-- The four shore turrets: the southern pair carries chn1, the village
-- pair (32,33)/(34,33) carries bot3/bot2.
local ShoreBunkers = { gun1, gun2, gun3, gun4 }

local GDI
local Nod
local DestroyBunkers
local SecureArea
local DestroySams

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

local function SpawnBoat()
	if MissionFinished then return end
	Media.PlaySpeechNotification(GDI, "Reinforce")
	-- gdi1 is a BOAT reinforcement along the shipping lane (Move:23 at
	-- row 37); the TD gunboat trait sails it west from the east edge.
	Actor.Create("boat", true, { Owner = GDI, Facing = Angle.West, Location = CPos.New(62, 37) })
end

local function SendGDIInsertion()
	if MissionFinished then return end
	Media.PlaySpeechNotification(GDI, "Reinforce")
	-- gdi2: Move:0, Unload:0. Entry is waypoint 27 (GDIHeliEntryNorth),
	-- unload at waypoint 0 (GDIHeliLZ); the empty Chinook leaves east.
	Reinforcements.ReinforceWithTransport(GDI, "tran.insertion",
		{ "e2", "e2", "e2", "e3", "e3" },
		{ GDIHeliEntryNorth.Location, GDIHeliLZ.Location },
		{ CPos.New(61, 44) })
end

local function SendEmptyTran()
	if MissionFinished then return end
	Media.PlaySpeechNotification(GDI, "Reinforce")
	-- gdi3: an empty TRAN (Move:0 only, no Unload) flies to waypoint 0
	-- and lands there; without an exit path it stays (deceit/gdi04a
	-- empty-transport pattern).
	Reinforcements.ReinforceWithTransport(GDI, "tran", nil,
		{ GDIHeliEntryNorth.Location, GDIHeliLZ.Location })
end

local function LoseMission()
	if MissionFinished then return end
	MissionFinished = true
	GDI.MarkFailedObjective(SecureArea)
	GDI.MarkFailedObjective(DestroyBunkers)
end

local function CheckObjectives()
	if MissionFinished then return end

	-- HouseClass::EndCountDown is 30 s.
	if DateTime.GameTime <= DateTime.Seconds(30) then return end

	if GDI.HasNoRequiredUnits() then
		LoseMission()
		return
	end

	if Nod.HasNoRequiredUnits() then
		MissionFinished = true
		GDI.MarkCompletedObjective(SecureArea)
		GDI.MarkCompletedObjective(DestroyBunkers)
	end
end

WorldLoaded = function()
	GDI = Player.GetPlayer("GDI")
	Nod = Player.GetPlayer("Nod")

	GDI.Cash = 4000

	Camera.Position = Map.CenterOfCell(DefaultCameraPosition.Location)

	InitObjectives(GDI)
	DestroyBunkers = AddPrimaryObjective(GDI, "destroy-nod-bunkers")
	SecureArea = AddPrimaryObjective(GDI, "destroy-nod-force")
	DestroySams = AddSecondaryObjective(GDI, "destroy-sams")

	StartNodAI(GDI, Nod)
	SetupInitialStances()

	Trigger.AfterDelay(TriggerTime(80), StartNodProduction)
	Trigger.AfterDelay(TriggerTime(2), function()
		StartNodTeam("grd1")
	end)
	Trigger.AfterDelay(TriggerTime(80), function()
		StartNodTeam("nod1")
	end)
	Trigger.AfterDelay(TriggerTime(95), function()
		StartNodTeam("nod2")
	end)
	Trigger.AfterDelay(TriggerTime(130), function()
		StartNodTeam("nod3")
	end)
	Trigger.AfterDelay(TriggerTime(135), function()
		StartNodTeam("nod4")
	end)
	Trigger.AfterDelay(TriggerTime(180), function()
		StartNodTeam("nod5")
	end)
	Trigger.AfterDelay(TriggerTime(210), ActivateNodAutocreate)

	-- chn2: the insertion Chinook at 30 s; dzne: the drop-zone flare at 12 s.
	Trigger.AfterDelay(TriggerTime(5), SendGDIInsertion)
	Trigger.AfterDelay(TriggerTime(2), function()
		if MissionFinished then return end
		Actor.Create("flare", true, { Owner = GDI, Location = DefaultFlareLocation.Location })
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

	-- The bunkers objective needs all four shore turrets gone.
	Trigger.OnAllKilled(ShoreBunkers, function()
		if MissionFinished then return end
		GDI.MarkCompletedObjective(DestroyBunkers)
	end)

	-- chn1 is Persist=1: only after both southern GUNs die does the empty
	-- Chinook fly in. bot2/bot3 are volatile single-gun triggers.
	Trigger.OnAllKilled({ gun1, gun2 }, function()
		SendEmptyTran()
	end)
	Trigger.OnKilled(gun3, function()
		SpawnBoat()
	end)
	Trigger.OnKilled(gun4, function()
		SpawnBoat()
	end)

	-- bot1: a GDI unit entering the shore footprint sends a gunboat.
	-- Cells: rows 30-32, x 31-38, plus (36-38,33) and (36-37,34).
	AI.OnFirstEntry(FootprintCells({ { 31, 38, 30, 32 }, { 36, 38, 33, 33 }, { 36, 37, 34, 34 } }),
		GDI, SpawnBoat, { isFinished = function() return MissionFinished end })

	-- A gunboat that sails through to the west edge leaves the map.
	Trigger.OnEnteredFootprint({ CPos.New(2, 37) }, function(a)
		if MissionFinished or a.Type ~= "boat" then return end
		a.Stop()
		if a.Destroy ~= nil then a.Destroy() end
		Media.DisplayMessageToPlayer(GDI, UserInterface.GetFluentMessage("convoy-passed-partly"))
	end)
end

Tick = function()
	CheckObjectives()
end
