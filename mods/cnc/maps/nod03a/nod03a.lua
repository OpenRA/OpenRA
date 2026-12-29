--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   as published by the Free Software Foundation, either version 3 of
   the License, or (at your option) any later version. For more
   information, see COPYING.
]]

--[[
   Original: SCB03EA.INI (CD1/GENERAL.MIX), Nod mission 3a.

   Trigger times are 6-second ticks: grd1 (2) is 12 s, prd1 (1) is 6 s,
   atk1 (20) is 120 s, atk2 (30) is 180 s, atk3 (50) is 300 s and auto (50)
   is 300 s.

   Original triggers:
     win1  Capture/Destroy of the prison (MISS) -> win/lose
     hunt  Destroyed, semipersistent, attached to PYLE, FACT, PROC and both
           NUKEs -> All to Hunt after the last of them is gone
     grd2  Player Enters -> gdi10 (3x E2, Move 0,1, Attack Units; once)
     grd1  Time 12 s -> gdi9 (1x JEEP, patrol 0,1,2,3,4,5,8, Guard/Loop)
     lose  All Destr. (BadGuy)
     prd1  Time 6 s -> GDI production start
     atk1  Time 120 s -> gdi1 (3x E1 + 1x E2, Move 0,1,2,3,7, Attack Units)
     atk2  Time 180 s -> gdi2 (2x E1 + 1x E2, Move 0,8,5,6, Attack Units)
     atk3  Time 300 s -> gdi3 (2x E1 + 1x E2, Move 0,1,2,3,4,7, Attack Base)
     auto  Time 300 s -> Autocreate teams gdi4-gdi8 continue to arrive

   The original Nod start block is 4x E1, 4x E3, 4x BIKE, 4x BGGY and one
   MCV. It enters from the east edge (OpenRA#6834) instead of standing on the
   original cells.

   Create Team recruits existing units through CampaignAI.FormTeam; no units
   are spawned. The original Autocreate trigger is a deterministic cycle of
   its team types, not a random team. The one-JEEP guard patrol and the
   utility-crew patrols are approximated with a route move plus Defend.
]]

-- Shared with nod03a-AI.lua: MissionFinished, InitAI, SendGDIWave, AllGDIHunt.
---@type boolean
MissionFinished = false

---@type player
local Nod = Player.GetPlayer("Nod")
---@type player
local GDI = Player.GetPlayer("GDI")

---@type integer
local CapturePrison
---@type integer
local DestroyGDI

local NodUnits = {
	"e1", "e1", "e1", "e1",
	"e3", "e3", "e3", "e3",
	"bike", "bike", "bike", "bike",
	"bggy", "bggy", "bggy", "bggy",
}

-- Structures carrying the original semipersistent `hunt` tag.
---@type actor[]
local HuntBuildings = { Base2, Base1, Base3, Base6, Base7 }

---@type cpos[]
local Grd2Cells = {
	CPos.New(30, 48), CPos.New(31, 48), CPos.New(32, 48),
	CPos.New(30, 47), CPos.New(31, 47), CPos.New(32, 47),
	CPos.New(30, 46), CPos.New(31, 46), CPos.New(32, 46),
}

---@type table<string, {units: table, route: actor[]?, attack: boolean?, baseAttack: boolean?}>
local Teams = {
	gdi1 = {
		units = { { "e1", 3 }, { "e2", 1 } },
		route = { waypoint0, waypoint1, waypoint2, waypoint3, waypoint7 },
		baseAttack = false,
	},
	gdi2 = {
		units = { { "e1", 2 }, { "e2", 1 } },
		route = { waypoint0, waypoint8, waypoint5, waypoint6 },
		baseAttack = false,
	},
	gdi3 = {
		units = { { "e1", 2 }, { "e2", 1 } },
		route = { waypoint0, waypoint1, waypoint2, waypoint3, waypoint4, waypoint7 },
		baseAttack = true,
	},
	gdi4 = {
		units = { { "e1", 2 }, { "e2", 1 } },
		route = { waypoint0, waypoint1, waypoint2, waypoint3, waypoint4, waypoint7 },
		baseAttack = true,
	},
	gdi5 = {
		units = { { "e1", 1 }, { "e2", 1 } },
		route = { waypoint0, waypoint8, waypoint5, waypoint6 },
		baseAttack = true,
	},
	gdi6 = {
		units = { { "e1", 2 } },
		baseAttack = false,
	},
	gdi7 = {
		units = { { "e1", 2 } },
		baseAttack = true,
	},
	gdi8 = {
		units = { { "e1", 2 }, { "jeep", 1 } },
		baseAttack = false,
	},
	gdi9 = {
		units = { { "jeep", 1 } },
		route = { waypoint0, waypoint1, waypoint2, waypoint3, waypoint4, waypoint5, waypoint8 },
		attack = false,
	},
	gdi10 = {
		units = { { "e2", 3 } },
		route = { waypoint0, waypoint1 },
		baseAttack = false,
	},
}

-- The original Autocreate flag (TeamType field 5) is set for gdi4-gdi8.
local AutoTeams = { Teams.gdi4, Teams.gdi5, Teams.gdi6, Teams.gdi7, Teams.gdi8 }
local AutoDelay = { easy = 90, normal = 60, hard = 45 }

local AutoIndex = 1

---@param actor actor
local function PrepareNodUnit(actor)
	if actor.HasProperty("Stance") then
		actor.Stance = "Defend"
	end
end

---@param team table
local function SendOriginalTeam(team)
	if MissionFinished then
		return
	end
	SendGDIWave(team.units, team.route, team.attack ~= false, team.baseAttack)
end

local function AutoWave()
	if MissionFinished then
		return
	end
	local team = AutoTeams[AutoIndex]
	AutoIndex = AutoIndex % #AutoTeams + 1
	SendOriginalTeam(team)
	Trigger.AfterDelay(DateTime.Seconds(AutoDelay[Difficulty] or AutoDelay.normal), AutoWave)
end

WorldLoaded = function()
	InitObjectives(Nod)

	CapturePrison = AddPrimaryObjective(Nod, "capture-prison")
	DestroyGDI = AddSecondaryObjective(Nod, "destroy-gdi-forces")

	Trigger.OnCapture(TechCenter, function(_, _, _, newOwner)
		if newOwner ~= Nod then
			return
		end
		Trigger.AfterDelay(DateTime.Seconds(2), function()
			if MissionFinished then
				return
			end
			MissionFinished = true
			Nod.MarkCompletedObjective(CapturePrison)
		end)
	end)

	Trigger.OnKilled(TechCenter, function()
		if MissionFinished then
			return
		end
		MissionFinished = true
		Nod.MarkFailedObjective(CapturePrison)
	end)

	-- hunt is semipersistent: it fires once, after all five tagged buildings
	-- are gone. The two silos and the guard tower are not tagged.
	Trigger.OnAllRemovedFromWorld(HuntBuildings, AllGDIHunt)

	Trigger.OnEnteredFootprint(Grd2Cells, function(actor, id)
		if actor.Owner ~= Nod or MissionFinished then
			return
		end
		Trigger.RemoveFootprintTrigger(id)
		SendOriginalTeam(Teams.gdi10)
	end)

	Trigger.AfterDelay(DateTime.Seconds(12), function()
		SendOriginalTeam(Teams.gdi9)
	end)

	Trigger.AfterDelay(DateTime.Seconds(120), function()
		SendOriginalTeam(Teams.gdi1)
	end)
	Trigger.AfterDelay(DateTime.Seconds(180), function()
		SendOriginalTeam(Teams.gdi2)
	end)
	Trigger.AfterDelay(DateTime.Seconds(300), function()
		SendOriginalTeam(Teams.gdi3)
	end)

	Trigger.AfterDelay(DateTime.Seconds(300), AutoWave)

	Media.PlaySpeechNotification(Nod, "Reinforce")
	Utils.Do(Reinforcements.Reinforce(Nod, NodUnits, { NodEntry.Location, NodRallyPoint.Location }), PrepareNodUnit)
	Utils.Do(Reinforcements.Reinforce(Nod, { "mcv" }, { NodEntry.Location, PlayerBase.Location }), PrepareNodUnit)

	InitAI()
end

Tick = function()
	if DateTime.GameTime > 2 and Nod.HasNoRequiredUnits() then
		if not MissionFinished then
			MissionFinished = true
			if not Nod.IsObjectiveCompleted(CapturePrison) then
				Nod.MarkFailedObjective(CapturePrison)
			end
		end
	end

	if GDI.HasNoRequiredUnits() and not Nod.IsObjectiveCompleted(DestroyGDI) then
		Nod.MarkCompletedObjective(DestroyGDI)
	end
end
