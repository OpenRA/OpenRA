--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   as published by the Free Software Foundation, either version 3 of
   the License, or (at your option) any later version. For more
   information, see COPYING.
]]

-- GDI mission 10b, Orcastration (SCG10EB.INI).
--
-- Original time unit is 6 s per Time step (HouseClass::AI,
-- TriggerTime = TICKS_PER_MINUTE/10). [Triggers] mapping:
--   prod    Time 2    Nod production from 12 s (in gdi10b-AI.lua).
--   atk1    Time 10   Create Team atk1 at 60 s.
--   atk5    Time 120  Create Team nod4 at 720 s.
--   atk4    Player Enters (GoodGuy) -> Create Team nod3: cells x 21-22,
--           y 4-10 and x 24-39, y 19-20 (in gdi10b-AI.lua for the team).
--   auto    Discovered on the OBLI or either auto GUN -> autocreate
--           (in gdi10b-AI.lua).
--   atk2    Discovered on any of four outpost GUNs -> Create Team nod1
--           (in gdi10b-AI.lua).
--   atk3    Discovered on any of four outpost GUNs -> Create Team nod2
--           (in gdi10b-AI.lua).
--   hunt    Destroyed, Persist=1 on FACT, PROC, AFLD, HAND -> All to Hunt.
--   air     Destroyed, Persist=1 on four SAMs -> GDI airstrike.
--   win/lose All Destr. BadGuy/GoodGuy with the 30 s EndCountDown.
-- There are no dead triggers or TeamTypes in this mission, and no
-- Loop steps; nod3 has no Attack step and simply ends after Move:8.
-- Waypoint 25 is -1 in the original: there is no dzne flare trigger.
--
-- Shared with gdi10b-AI.lua: MissionFinished, StartNodAI, StartNodProduction,
-- StartNodTeam, AllNodHunt.

MissionFinished = false

local AI = CampaignAI

local SamSites = { sam1, sam2, sam3, sam4 }
-- hunt: FACT, PROC, AFLD and HAND carry the hunt trigger (Persist=1).
local HuntBuildings = { NodCYard, nodrefinery, nodairfield, handofnod }

local GDI
local Nod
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

local function LoseMission()
	if MissionFinished then return end
	MissionFinished = true
	GDI.MarkFailedObjective(SecureArea)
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
	end
end

WorldLoaded = function()
	GDI = Player.GetPlayer("GDI")
	Nod = Player.GetPlayer("Nod")

	GDI.Cash = 5000

	Camera.Position = Map.CenterOfCell(DefaultCameraPosition.Location)

	InitObjectives(GDI)
	SecureArea = AddPrimaryObjective(GDI, "destroy-nod-force")
	DestroySams = AddSecondaryObjective(GDI, "destroy-sams")

	StartNodAI(GDI, Nod)
	SetupInitialStances()

	Trigger.AfterDelay(TriggerTime(2), StartNodProduction)
	Trigger.AfterDelay(TriggerTime(10), function()
		StartNodTeam("atk1")
	end)
	Trigger.AfterDelay(TriggerTime(120), function()
		StartNodTeam("nod4")
	end)

	-- atk4: a GDI unit entering either cell range creates team nod3
	-- (Move 0,1,7,8 and then nothing: the original team has no Attack
	-- step, so no attack is invented here). A Nod entry does not count.
	AI.OnFirstEntry(FootprintCells({ { 21, 22, 4, 10 }, { 24, 39, 19, 20 } }),
		GDI, function()
			StartNodTeam("nod3")
		end, { isFinished = function() return MissionFinished end })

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
