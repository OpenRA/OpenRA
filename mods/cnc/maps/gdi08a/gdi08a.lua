--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   for more information, see COPYING.
]]

-- GDI mission 08a, Restore GDI Presence Near Salzburg (SCG08EA.INI).
--
-- Original time unit is 6 s per Time step (HouseClass::AI,
-- TriggerTime = TICKS_PER_MINUTE/10). [Triggers] mapping:
--   prod    Time 3    Nod production from 18 s.
--   auto    Discovered on either auto GUN -> autocreate (in gdi08a-AI.lua).
--   atk1    Destroyed on the LTNK at (40,35) -> team atk1 (in gdi08a-AI.lua).
--   atk2    Attacked on the BGGY at (10,21) -> team atk2 (in gdi08a-AI.lua).
--   atk3    Time 40   -> team nod6 at 240 s.
--   yyyy    Time 90   -> team nod1 at 540 s, Persist=2: repeats every 540 s
--                        until dely removes the trigger.
--   atk4    Time 130  -> team nod2 at 780 s.
--   xxxx    Time 170  -> team nod8 at 1020 s, Persist=2: repeats every
--                        1020 s until delx removes the trigger.
--   atk5    Time 200  -> team nod4 at 1200 s.
--   atk6    Time 250  -> team nod5 at 1500 s.
--   civ1    Destroyed, Persist=1 on four E1 -> all four dead first, then the
--           Neutral C3 flees along waypoints 0,1,2,3 (Guard 3, Guard 4).
--   hunt    Destroyed, Persist=1 on six buildings -> All to Hunt.
--   air1    Destroyed, Persist=1 on three SAMs -> GDI airstrike.
--   delx    Player Enters (GoodGuy) on rows 26-27 -> destroy trigger XXXX.
--   dely    Player Enters (GoodGuy) on rows 24-25 -> destroy trigger YYYY.
--   win/lose All Destr. BadGuy/GoodGuy with the 30 s EndCountDown.
-- nod3 and nod7 are dead original data (no trigger references them).
--
-- Shared with gdi08a-AI.lua: MissionFinished, StartNodAI, StartNodProduction,
-- StartNodTeam, AllNodHunt.

MissionFinished = false

local AI = CampaignAI

local SamSites = { sam1, sam2, sam3 }
local HuntBuildings = { NodYard, nodrefinery, nodairfield, nodpower2, nodpower4, handofnod }
-- The four civ1-tagged BadGuy E1 infantry at the southern village.
local Civ1E1 = { Actor181, Actor182, Actor183, Actor184 }
-- GDI base buildings and vehicles that start damaged; the secondary
-- repair objective checks this fixed port list (infantry excluded).
local DamagedGDIAssets = {
	Actor126, Actor127, Actor128, Actor129, Actor130, Actor131, Actor132,
	Actor133, Actor134, Actor135, Actor136, Actor137, Actor138,
	Actor160, Actor161, Actor162, Actor163, Actor164, Actor165, Actor166,
	Actor168, Actor169, Actor170,
}

local GDI
local Nod
local Neutral
local SecureArea
local RepairAssets
local DestroySams
local DelXEntered = false
local DelYEntered = false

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
	Utils.Do(Neutral.GetActors(), SetDefendStance)
end

---@param a cpos
---@param b cpos
local function CellDistance(a, b)
	local dx = a.X - b.X
	local dy = a.Y - b.Y
	return dx * dx + dy * dy
end

---@param actor actor
---@param cell cpos
---@param nextStep function
local function MoveThen(actor, cell, nextStep)
	if actor.HasProperty("Stop") then actor.Stop() end
	if actor.HasProperty("Stance") then actor.Stance = "Defend" end
	actor.Move(cell)
	local remaining = 40
	local function poll()
		if MissionFinished or actor.IsDead then return end
		if CellDistance(actor.Location, cell) <= 4 or remaining <= 0 then
			nextStep()
			return
		end
		remaining = remaining - 1
		Trigger.AfterDelay(DateTime.Seconds(1), poll)
	end
	poll()
end

local function SendCiv1()
	local civilian = nil
	for _, actor in ipairs(Neutral.GetActorsByType("c3")) do
		if not actor.IsDead then civilian = actor end
	end
	if civilian == nil then return end

	-- civ1 route: Move 0,1,2,3 then Guard 3 and Guard 4 (= 18 s and 24 s).
	MoveThen(civilian, waypoint0.Location, function()
		MoveThen(civilian, waypoint1.Location, function()
			MoveThen(civilian, waypoint2.Location, function()
				MoveThen(civilian, waypoint3.Location, function()
					Trigger.AfterDelay(DateTime.Seconds(18), function()
						if MissionFinished or civilian.IsDead then return end
						Trigger.AfterDelay(DateTime.Seconds(24), function() end)
					end)
				end)
			end)
		end)
	end)
end

local function CheckRepairAssets()
	if MissionFinished then return end
	local failed = false
	local repaired = true
	for _, actor in ipairs(DamagedGDIAssets) do
		if actor.IsDead then
			failed = true
		elseif actor.Health < actor.MaxHealth then
			repaired = false
		end
	end
	if failed then
		GDI.MarkFailedObjective(RepairAssets)
		return
	end
	if repaired then
		GDI.MarkCompletedObjective(RepairAssets)
		return
	end
	Trigger.AfterDelay(DateTime.Seconds(3), CheckRepairAssets)
end

local function CheckObjectives()
	if MissionFinished then return end

	-- HouseClass::EndCountDown is 30 s.
	if DateTime.GameTime <= DateTime.Seconds(30) then return end

	if GDI.HasNoRequiredUnits() then
		MissionFinished = true
		GDI.MarkFailedObjective(SecureArea)
		return
	end

	if Nod.HasNoRequiredUnits() then
		MissionFinished = true
		GDI.MarkCompletedObjective(SecureArea)
	end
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

WorldLoaded = function()
	GDI = Player.GetPlayer("GDI")
	Nod = Player.GetPlayer("Nod")
	Neutral = Player.GetPlayer("Neutral")

	GDI.Cash = 5000

	Camera.Position = Map.CenterOfCell(DefaultCameraPosition.Location)

	InitObjectives(GDI)
	SecureArea = AddPrimaryObjective(GDI, "destroy-nod-force")
	RepairAssets = AddSecondaryObjective(GDI, "repair-base-vehicles")
	DestroySams = AddSecondaryObjective(GDI, "destroy-sams")

	StartNodAI(GDI, Nod)
	SetupInitialStances()

	Trigger.AfterDelay(TriggerTime(3), StartNodProduction)
	Trigger.AfterDelay(TriggerTime(40), function()
		StartNodTeam("nod6")
	end)

	-- yyyy and xxxx are Persist=2 (repeating) Time triggers. delx/dely
	-- destroy them permanently, including before their first firing.
	local function ScheduleYyyy()
		Trigger.AfterDelay(TriggerTime(90), function()
			if MissionFinished or DelYEntered then return end
			StartNodTeam("nod1")
			ScheduleYyyy()
		end)
	end
	ScheduleYyyy()

	Trigger.AfterDelay(TriggerTime(130), function()
		StartNodTeam("nod2")
	end)

	local function ScheduleXxxx()
		Trigger.AfterDelay(TriggerTime(170), function()
			if MissionFinished or DelXEntered then return end
			StartNodTeam("nod8")
			ScheduleXxxx()
		end)
	end
	ScheduleXxxx()

	Trigger.AfterDelay(TriggerTime(200), function()
		StartNodTeam("nod4")
	end)
	Trigger.AfterDelay(TriggerTime(250), function()
		StartNodTeam("nod5")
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

	-- civ1 is Persist=1 (semipersistent): it fires only after all four
	-- tagged E1 are destroyed, hence OnAllKilled rather than OnKilled.
	Trigger.OnAllKilled(Civ1E1, function()
		if MissionFinished then return end
		SendCiv1()
	end)

	-- delx rows 26-27 (x 14-27) destroy XXXX; dely rows 24-25 destroy YYYY.
	-- A GDI unit entering from the south crosses delx first.
	AI.OnFirstEntry(FootprintCells({ { 14, 27, 26, 27 } }), GDI, function()
		DelXEntered = true
	end, { isFinished = function() return MissionFinished end })
	AI.OnFirstEntry(FootprintCells({ { 14, 25, 24, 24 }, { 14, 26, 25, 25 } }), GDI, function()
		DelYEntered = true
	end, { isFinished = function() return MissionFinished end })

	Trigger.AfterDelay(DateTime.Seconds(5), CheckRepairAssets)
end

Tick = function()
	CheckObjectives()
end
