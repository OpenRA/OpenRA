--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   as published by the Free Software Foundation, either version 3 of
   the License, or (at your option) any later version. For more
   information, see COPYING.
]]

--[[
   Original: SCB03EB.INI (CD1/GENERAL.MIX), Nod mission 3b.

   Trigger times are 6-second ticks: atk3 (40) is 240 s, atk4 (80) is 480 s,
   atk5 (130) is 780 s and auto (150) is 900 s.

   Original triggers:
     win    Capture/Destroy of the prison (MISS) -> win/lose
     hunt   Destroyed, semipersistent, attached to all seven GDI base
            structures -> All to Hunt after the last one is gone
     atk1   Player Enters -> gdi4 (2x E2, patrol 0,1,2,3, Guard/Loop)
     atk2   Player Enters -> gdi5 (2x E2, patrol 0,1,5,6,7,8, Guard/Loop)
     atk3   Time 240 s -> gdi1 (2x E1 + 1x E2, Move 0,1,2,3,4,5, Attack Units)
     atk4   Time 480 s -> gdi2 (3x E1, Move 0,1,5,6,7, Attack Units)
     atk5   Time 780 s -> gdi3 (3x E1 + 1x E2, Move 0,1,2,3,4, Attack Base)
     auto   Time 900 s -> the original Autocreate teams auto1-auto5
     lose   All Destr. (BadGuy)

   The original Nod start block is 8x E1, 2x BIKE, 4x BGGY, 3x E6 and one
   MCV. It enters from the east edge (OpenRA#6834) instead of standing on the
   original cells. Create Team recruits existing units through
   CampaignAI.FormTeam; no units are spawned. The original guard patrols are
   approximated with a route move plus Defend, and Autocreate is a
   deterministic cycle of its team types.
]]

-- Shared with nod03b-AI.lua: MissionFinished, InitAI, SendGDIWave, AllGDIHunt.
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
	"e1", "e1", "e1", "e1",
	"bike", "bike",
	"bggy", "bggy", "bggy", "bggy",
	"e6", "e6", "e6",
}

-- Structures carrying the original semipersistent `hunt` tag.
---@type actor[]
local HuntBuildings = { Base1, Base2, Base3, Base4, Base5, Base6, Base7 }

---@type cpos[]
local Atk1Cells = {
	CPos.New(36, 49), CPos.New(37, 49), CPos.New(38, 49),
	CPos.New(36, 48), CPos.New(37, 48), CPos.New(38, 48),
}
---@type cpos[]
local Atk2Cells = {
	CPos.New(41, 27), CPos.New(42, 27), CPos.New(43, 27),
	CPos.New(42, 28), CPos.New(43, 28), CPos.New(44, 28),
	CPos.New(43, 29), CPos.New(44, 29), CPos.New(45, 29),
}

---@type table<string, {units: table, route: actor[]?, attack: boolean?, baseAttack: boolean?}>
local Teams = {
	gdi1 = {
		units = { { "e1", 2 }, { "e2", 1 } },
		route = { WP0, WP1, WP2, WP3, WP4, WP5 },
		baseAttack = false,
	},
	gdi2 = {
		units = { { "e1", 3 } },
		route = { WP0, WP1, WP5, WP6, WP7 },
		baseAttack = false,
	},
	gdi3 = {
		units = { { "e1", 3 }, { "e2", 1 } },
		route = { WP0, WP1, WP2, WP3, WP4 },
		baseAttack = true,
	},
	gdi4 = {
		units = { { "e2", 2 } },
		route = { WP0, WP1, WP2, WP3 },
		attack = false,
	},
	gdi5 = {
		units = { { "e2", 2 } },
		route = { WP0, WP1, WP5, WP6, WP7, WP8 },
		attack = false,
	},
	auto1 = {
		units = { { "e1", 2 }, { "e2", 1 } },
		route = { WP0, WP1, WP2, WP3, WP4 },
		baseAttack = false,
	},
	auto2 = {
		units = { { "e1", 2 }, { "e2", 1 } },
		route = { WP0, WP1, WP5, WP6, WP7 },
		baseAttack = true,
	},
	auto3 = {
		units = { { "jeep", 1 } },
		route = { WP0, WP1, WP2, WP3, WP4 },
		baseAttack = false,
	},
	auto4 = {
		units = { { "e1", 1 }, { "e2", 1 }, { "jeep", 1 } },
		route = { WP0, WP1, WP5, WP6, WP7 },
		baseAttack = false,
	},
	auto5 = {
		units = { { "e2", 2 } },
		route = { WP0, WP1, WP5, WP6, WP7 },
		baseAttack = true,
	},
}

local AutoTeams = { Teams.auto1, Teams.auto2, Teams.auto3, Teams.auto4, Teams.auto5 }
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

	Trigger.OnAllRemovedFromWorld(HuntBuildings, AllGDIHunt)

	Trigger.OnEnteredFootprint(Atk1Cells, function(actor, id)
		if actor.Owner ~= Nod or MissionFinished then
			return
		end
		Trigger.RemoveFootprintTrigger(id)
		SendOriginalTeam(Teams.gdi4)
	end)

	Trigger.OnEnteredFootprint(Atk2Cells, function(actor, id)
		if actor.Owner ~= Nod or MissionFinished then
			return
		end
		Trigger.RemoveFootprintTrigger(id)
		SendOriginalTeam(Teams.gdi5)
	end)

	Trigger.AfterDelay(DateTime.Seconds(240), function()
		SendOriginalTeam(Teams.gdi1)
	end)
	Trigger.AfterDelay(DateTime.Seconds(480), function()
		SendOriginalTeam(Teams.gdi2)
	end)
	Trigger.AfterDelay(DateTime.Seconds(780), function()
		SendOriginalTeam(Teams.gdi3)
	end)

	Trigger.AfterDelay(DateTime.Seconds(900), AutoWave)

	Media.PlaySpeechNotification(Nod, "Reinforce")
	Utils.Do(Reinforcements.Reinforce(Nod, { "mcv" }, { McvEntry.Location, McvDeploy.Location }), PrepareNodUnit)
	Utils.Do(Reinforcements.Reinforce(Nod, NodUnits, { NodEntry.Location, NodRallypoint.Location }), PrepareNodUnit)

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
