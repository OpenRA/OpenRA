--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   as published by the Free Software Foundation, either version 3 of
   the License, or (at your option) any later version. For more
   information, see COPYING.
]]

-- Nod mission 10b: Destroy the Mammoth Tank Facility (SCB10EB)
--
-- Original triggers (SCB10EB.INI; one Time tick is 6 s):
--   dzne  Time 0 -> drop-zone flare.
--   htnk  Time 1 (6 s) -> Create Team mamth2 (1x HTNK patrol, loop).
--   nod1  Time 1 (6 s) -> Reinforce. RMBO + TRAN, unload WP11.
--   gdi1  Attacked -> Create Team mamth1 (1x HTNK, WP0, attack).
--   huh1  Attacked -> Create Team mtank1 (2x MTNK, WP21/20/19, guard).
--   huh2  Attacked -> Create Team grend1 (4x E2, WP19/20/21, guard).
--   gol1  Destroyed (C8 at 57,54) -> Create Team civ2 (C3 + C4 patrol).
--   alrt  Player Enters, Neutral (23-28,41-42) -> Create Team gdi1 (6x E3).
--   civ1  Player Enters, BadGuy (46-50,44-46) -> Create Team dwight (C8).
--   grd2  Time 2 (12 s) -> Create Team gdi2 (4x E1 patrol).
--   win2  Destroyed (3x HTNK + WEAP) -> Win.
--   win   All Destr GoodGuy -> Win.
--   lose  All Destr BadGuy -> Lose.
--
-- Create Team recruits existing units; only Reinforce. spawns new ones.
-- The three win2 Mammoths are on Sleep and are never recruited by a team.
--
-- Shared with campaign-ai.lua: only the shared helper API. Mission state is
-- file-local.

---@type boolean
local MissionFinished = false

---@type player
local NodPlayer
---@type player
local GDIPlayer
---@type player
local CiviliansPlayer
---@type player
local NodTransportPlayer

---@type integer
local DestroyTanksObjective
---@type integer
local WarFactoryObjective
---@type integer
local GDIObjective

---@type function
local CheckGameOver

---@type boolean
local TanksCompleted = false
---@type boolean
local FactoryCompleted = false
---@type boolean
local Nod1Sent = false
---@type boolean
local HtnkSent = false
---@type boolean
local Grd2Sent = false
---@type boolean
local Civ1Triggered = false
---@type boolean
local AlrtTriggered = false
---@type boolean
local Civ2Triggered = false
---@type boolean
local DzTriggered = false
---@type boolean
local AttackedTriggered = false
---@type integer
local PendingNod1 = 0

---@type table<string, table>
local ActiveTeams = {}

local AI = CampaignAI

local TimeScale = { easy = 1.25, normal = 1.0, hard = 0.8 }

---@param ticks integer
local function Scaled(ticks)
	return math.floor(ticks * 6 * (TimeScale[Difficulty] or 1) + 0.5)
end

---@param units actor[]
local function ScaleComposition(units)
	if Difficulty == "normal" then
		return units
	end
	local scaled = {}
	for _, entry in ipairs(units) do
		local count = entry[2]
		if Difficulty == "easy" and count > 1 then
			count = count - 1
		elseif Difficulty == "hard" then
			count = count + 1
		end
		table.insert(scaled, { entry[1], count })
	end
	return scaled
end

---@param cells cpos
---@param x1 any
---@param x2 any
---@param y integer
local function AddRow(cells, x1, x2, y)
	for x = x1, x2 do
		cells[#cells + 1] = CPos.New(x, y)
	end
end

-- civ1: Nod enters the village (original BadGuy trigger).
---@type cpos[]
local Civ1Cells = {}
AddRow(Civ1Cells, 48, 50, 44)
AddRow(Civ1Cells, 47, 49, 45)
AddRow(Civ1Cells, 46, 48, 46)

-- alrt: a civilian walks through the GDI approach (original Neutral trigger).
---@type cpos[]
local AlrtCells = {}
AddRow(AlrtCells, 23, 28, 41)
AddRow(AlrtCells, 23, 28, 42)

-- Original [TeamTypes]. Guard/Attack parameters are trigger ticks (6 s); only
-- the timed trigger starts are difficulty-scaled.
local TeamDefs = {
	mamth1 = {
		max = 1,
		excludeTagged = true,
		units = { { "htnk", 1 } },
		steps = {
			{ kind = "move", point = waypoint0 },
			{ kind = "attack" },
		},
	},
	mamth2 = {
		max = 1,
		excludeTagged = true,
		units = { { "htnk", 1 } },
		steps = {
			{ kind = "move", point = waypoint13 },
			{ kind = "move", point = waypoint4 },
			{ kind = "move", point = waypoint5 },
			{ kind = "move", point = waypoint14 },
			{ kind = "move", point = waypoint15 },
			{ kind = "move", point = waypoint16 },
			{ kind = "move", point = waypoint17 },
			{ kind = "move", point = waypoint18 },
			{ kind = "move", point = waypoint17 },
			{ kind = "move", point = waypoint16 },
			{ kind = "move", point = waypoint15 },
			{ kind = "move", point = waypoint14 },
			{ kind = "move", point = waypoint5 },
			{ kind = "move", point = waypoint4 },
			{ kind = "loop", index = 0 },
		},
	},
	gdi1 = {
		max = 1,
		units = { { "e3", 6 } },
		steps = {
			{ kind = "move", point = waypoint0 },
			{ kind = "move", point = waypoint6 },
			{ kind = "move", point = waypoint5 },
			{ kind = "move", point = waypoint4 },
			{ kind = "move", point = waypoint3 },
			{ kind = "move", point = waypoint2 },
			{ kind = "attack" },
		},
	},
	gdi2 = {
		max = 1,
		units = { { "e1", 4 } },
		steps = {
			{ kind = "move", point = waypoint7 },
			{ kind = "guard", seconds = 18 },
			{ kind = "move", point = waypoint8 },
			{ kind = "guard", seconds = 18 },
			{ kind = "loop", index = 0 },
		},
	},
	grend1 = {
		max = 1,
		units = { { "e2", 4 } },
		steps = {
			{ kind = "move", point = waypoint19 },
			{ kind = "move", point = waypoint20 },
			{ kind = "move", point = waypoint21 },
			{ kind = "guard", seconds = 240 },
			{ kind = "loop", index = 3 },
		},
	},
	mtank1 = {
		max = 1,
		units = { { "mtnk", 2 } },
		steps = {
			{ kind = "move", point = waypoint21 },
			{ kind = "move", point = waypoint20 },
			{ kind = "move", point = waypoint19 },
			{ kind = "guard", seconds = 30 },
			{ kind = "loop", index = 3 },
		},
	},
}

---@type table
local FormationBase
---@type table
local TeamContext

---@param team actor[]
local function LiveTeam(team)
	local live = {}
	for _, unit in ipairs(team) do
		if AI.IsAliveAndInWorld(unit) then
			table.insert(live, unit)
		end
	end
	return live
end

local function PruneTeams()
	for _, teams in pairs(ActiveTeams) do
		for i = #teams, 1, -1 do
			if #LiveTeam(teams[i]) == 0 then
				table.remove(teams, i)
			end
		end
	end
end

local function ReservedKeys()
	local keys = {}
	for _, teams in pairs(ActiveTeams) do
		for _, team in ipairs(teams) do
			for _, unit in ipairs(team) do
				if AI.IsAliveAndInWorld(unit) then
					keys[unit.ActorID] = true
				end
			end
		end
	end
	return keys
end

---@param a cpos
---@param b cpos
local function Distance(a, b)
	local dx = a.X - b.X
	local dy = a.Y - b.Y
	return math.sqrt(dx * dx + dy * dy)
end

---@param team actor[]
---@param point any
---@return boolean
local function TeamAtPoint(team, point)
	for _, unit in ipairs(team) do
		if AI.IsAliveAndInWorld(unit) then
			if not unit.IsIdle or Distance(unit.Location, point) > 4 then
				return false
			end
		end
	end
	return true
end

local AdvanceRoute

---@param team actor[]
---@param steps table
---@param index integer
---@param stance any
function AdvanceRoute(team, steps, index, stance)
	if MissionFinished then
		return
	end
	local live = LiveTeam(team)
	if #live == 0 then
		return
	end

	local step = steps[index]
	if step == nil then
		return
	end

	if step.kind == "move" then
		for _, unit in ipairs(live) do
			if unit.HasProperty("Stop") then unit.Stop() end
			if unit.HasProperty("Stance") then unit.Stance = stance end
			unit.Move(step.point.Location)
		end

		local waited = 0
		local function check()
			if MissionFinished then
				return
			end
			waited = waited + 2
			if TeamAtPoint(team, step.point.Location) or waited >= 120 then
				AdvanceRoute(team, steps, index + 1, stance)
			else
				Trigger.AfterDelay(DateTime.Seconds(2), check)
			end
		end
		Trigger.AfterDelay(DateTime.Seconds(2), check)
	elseif step.kind == "guard" then
		for _, unit in ipairs(live) do
			if unit.HasProperty("Stop") then unit.Stop() end
			if unit.HasProperty("Stance") then unit.Stance = stance end
		end
		Trigger.AfterDelay(DateTime.Seconds(step.seconds), function()
			AdvanceRoute(team, steps, index + 1, stance)
		end)
	elseif step.kind == "attack" then
		AI.SendTeam(team, GDIPlayer, {}, true, false, TeamContext)
	elseif step.kind == "loop" then
		Trigger.AfterDelay(0, function()
			AdvanceRoute(team, steps, step.index + 1, stance)
		end)
	end
end

---@param unit actor
---@return boolean
local function ExcludeTaggedMammoth(unit)
	return unit == Mammoth1 or unit == Mammoth2 or unit == Mammoth3
end

---@param name string
local function SpawnExistingTeam(name)
	if MissionFinished then
		return
	end
	local def = TeamDefs[name]
	if def == nil then
		return
	end
	PruneTeams()
	local active = ActiveTeams[name]
	if active == nil then
		active = {}
		ActiveTeams[name] = active
	end
	if #active >= def.max then
		return
	end

	local exclude = nil
	if def.excludeTagged then
		exclude = ExcludeTaggedMammoth
	end
	local team = AI.FormTeam(FormationBase, TeamContext, ScaleComposition(def.units), {
		routeStart = def.steps[1].point.Location,
		reserve = ReservedKeys(),
		exclude = exclude,
	})
	if team == nil or #team == 0 then
		return
	end
	table.insert(active, team)
	AdvanceRoute(team, def.steps, 1, "Defend")
end

---@param name string
---@param kinds string[]
---@param steps any
---@param max integer
local function SpawnCivilianTeam(name, kinds, steps, max)
	if MissionFinished then
		return
	end
	PruneTeams()
	local active = ActiveTeams[name]
	if active == nil then
		active = {}
		ActiveTeams[name] = active
	end
	if #active >= (max or 1) then
		return
	end

	local team = {}
	for _, kind in ipairs(kinds) do
		local unit = Actor.Create(kind, true, {
			Owner = CiviliansPlayer,
			Location = waypoint1.Location,
		})
		if unit ~= nil then
			if unit.HasProperty("Stance") then
				unit.Stance = "HoldFire"
			end
			table.insert(team, unit)
		end
	end
	if #team == 0 then
		return
	end
	table.insert(active, team)
	AdvanceRoute(team, steps, 1, "HoldFire")
end

local function SpawnDwight()
	if MissionFinished or Civ1Triggered then
		return
	end
	Civ1Triggered = true
	SpawnCivilianTeam("dwight", { "c8" }, {
		{ kind = "move", point = waypoint1 },
		{ kind = "move", point = waypoint3 },
		{ kind = "move", point = waypoint4 },
		{ kind = "move", point = waypoint5 },
		{ kind = "move", point = waypoint9 },
		{ kind = "move", point = waypoint0 },
		{ kind = "guard", seconds = 24 },
		{ kind = "move", point = waypoint9 },
		{ kind = "move", point = waypoint5 },
		{ kind = "move", point = waypoint4 },
		{ kind = "move", point = waypoint3 },
		{ kind = "move", point = waypoint1 },
	})
end

local function SpawnCiv2()
	if MissionFinished or Civ2Triggered then
		return
	end
	Civ2Triggered = true
	SpawnCivilianTeam("civ2", { "c3", "c4" }, {
		{ kind = "move", point = waypoint1 },
		{ kind = "move", point = waypoint3 },
		{ kind = "move", point = waypoint4 },
		{ kind = "move", point = waypoint5 },
		{ kind = "move", point = waypoint6 },
		{ kind = "move", point = waypoint0 },
		{ kind = "guard", seconds = 18 },
		{ kind = "guard", seconds = 36 },
	}, 2)
end

local function TriggerAttackedResponse()
	if MissionFinished or AttackedTriggered then
		return
	end
	AttackedTriggered = true
	SpawnExistingTeam("mamth1")
	SpawnExistingTeam("mtank1")
	SpawnExistingTeam("grend1")
end

---@param actor actor
local function RegisterAttacked(actor)
	if not AI.IsAliveAndInWorld(actor) or actor.Owner ~= GDIPlayer then
		return
	end
	Trigger.OnDamaged(actor, function()
		TriggerAttackedResponse()
	end)
end

-- Guard towers reveal themselves (2.5-cell enemy shroud, as in nod06/09/11)
-- when a Nod mobile unit approaches within 9 cells. SCB10EB has no rebuild,
-- so only the two initial GTWRs need the trigger.
---@param tower actor
local function RevealTowerOnApproach(tower)
	if not AI.IsAliveAndInWorld(tower) then
		return
	end
	Trigger.OnEnteredProximityTrigger(tower.CenterPosition, WDist.FromCells(9), function(actor, id)
		if MissionFinished or actor.Owner ~= NodPlayer or not actor.HasProperty("Move") then
			return
		end
		Trigger.RemoveProximityTrigger(id)
		if AI.IsAliveAndInWorld(tower) and tower.HasProperty("GrantCondition") then
			tower.GrantCondition("revealed")
		end
	end)
end

local function SendNodReinforcement()
	if MissionFinished or Nod1Sent then
		return
	end
	Nod1Sent = true

	PendingNod1 = PendingNod1 + 1
	local entry = CPos.New(27, 8)
	local result = AI.ReinforceWithTransport(NodPlayer, NodTransportPlayer, "tran",
		{ "rmbo" }, { entry, waypoint11.Location }, { entry }, nil, nil, 1)
	local transport = result[1]

	local settled = false
	local function settle()
		if settled then
			return
		end
		settled = true
		PendingNod1 = math.max(0, PendingNod1 - 1)
	end

	if transport == nil then
		settle()
		return
	end

	Trigger.OnKilled(transport, settle)
	Trigger.OnRemovedFromWorld(transport, settle)
	Trigger.OnPassengerExited(transport, function(_, passenger)
		settle()
		if passenger ~= nil and not MissionFinished and passenger.HasProperty("Stance") then
			passenger.Stance = "Defend"
		end
	end)
end

local function TriggerFlare()
	if MissionFinished or DzTriggered then
		return
	end
	DzTriggered = true
	-- SCB10EB leaves waypoint 25 (-1); "DZ at 'Z'" therefore has no encoded
	-- cell. The only Nod drop zone in this mission is the nod1 landing zone,
	-- so the flare marks WP11 instead of an off-map cell.
	Actor.Create("flare", true, {
		Owner = NodPlayer,
		Location = waypoint11.Location,
	})
end

---@return boolean
local function MammothsDead()
	return not AI.IsAliveAndInWorld(Mammoth1) and not AI.IsAliveAndInWorld(Mammoth2) and not AI.IsAliveAndInWorld(Mammoth3)
end

---@return boolean
local function FactoryGone()
	return not AI.IsAliveAndInWorld(WeaponsFactory) or WeaponsFactory.Owner ~= GDIPlayer
end

local function WinMission()
	if MissionFinished then
		return
	end
	MissionFinished = true
	if not TanksCompleted then
		TanksCompleted = true
		NodPlayer.MarkCompletedObjective(DestroyTanksObjective)
	end
	if not FactoryCompleted then
		FactoryCompleted = true
		NodPlayer.MarkCompletedObjective(WarFactoryObjective)
	end
	if not GDIPlayer.IsObjectiveFailed(GDIObjective) then
		GDIPlayer.MarkFailedObjective(GDIObjective)
	end
end

local function LoseMission()
	if MissionFinished then
		return
	end
	MissionFinished = true
	if not TanksCompleted then
		NodPlayer.MarkFailedObjective(DestroyTanksObjective)
	end
	if not FactoryCompleted then
		NodPlayer.MarkFailedObjective(WarFactoryObjective)
	end
	if not GDIPlayer.IsObjectiveCompleted(GDIObjective) then
		GDIPlayer.MarkCompletedObjective(GDIObjective)
	end
end

local function CheckObjectives()
	if MissionFinished then
		return
	end
	if not TanksCompleted and MammothsDead() then
		TanksCompleted = true
		NodPlayer.MarkCompletedObjective(DestroyTanksObjective)
	end
	if not FactoryCompleted and FactoryGone() then
		FactoryCompleted = true
		NodPlayer.MarkCompletedObjective(WarFactoryObjective)
	end
	if TanksCompleted and FactoryCompleted then
		WinMission()
	end
end

---@param cells cpos
---@param owner player
---@param fn function
local function OneShot(cells, owner, fn)
	local done = false
	Trigger.OnEnteredFootprint(cells, function(actor, id)
		if done or MissionFinished or actor == nil or actor.Owner ~= owner then
			return
		end
		done = true
		Trigger.RemoveFootprintTrigger(id)
		fn()
	end)
end

function WorldLoaded()
	NodPlayer = Player.GetPlayer("Nod")
	GDIPlayer = Player.GetPlayer("GDI")
	CiviliansPlayer = Player.GetPlayer("Civilians")
	NodTransportPlayer = Player.GetPlayer("NodTransport")

	FormationBase = { player = GDIPlayer, defenderReserve = 0, baseRadius = 50 }
	TeamContext = {
		enemy = NodPlayer,
		players = { GDIPlayer },
		isActive = function() return not MissionFinished end,
		isFinished = function() return MissionFinished end,
	}

	GDIPlayer.Cash = 2000
	NodPlayer.Cash = 0
	Camera.Position = waypoint11.CenterPosition

	InitObjectives(NodPlayer)
	DestroyTanksObjective = AddPrimaryObjective(NodPlayer, "destroy-mammoth-tanks")
	WarFactoryObjective = AddPrimaryObjective(NodPlayer, "destroy-capture-warfactory")
	GDIObjective = AddPrimaryObjective(GDIPlayer, "")

	for _, unit in ipairs(NodPlayer.GetGroundAttackers()) do
		if unit.HasProperty("Stance") then
			unit.Stance = "Defend"
		end
	end
	for _, unit in ipairs(GDIPlayer.GetGroundAttackers()) do
		if unit.HasProperty("Stance") then
			unit.Stance = "Defend"
		end
	end
	for _, unit in ipairs(CiviliansPlayer.GetGroundAttackers()) do
		if unit.HasProperty("Stance") then
			unit.Stance = "HoldFire"
		end
	end
	for _, mammoth in ipairs({ Mammoth1, Mammoth2, Mammoth3 }) do
		if mammoth.HasProperty("Stance") then
			mammoth.Stance = "HoldFire"
		end
	end
	if PatrollingMammoth.HasProperty("Stance") then
		PatrollingMammoth.Stance = "Defend"
	end

	for _, actor in ipairs(GDIPlayer.GetActors()) do
		RegisterAttacked(actor)
	end
	for _, tower in ipairs(GDIPlayer.GetActorsByType("gtwr")) do
		RevealTowerOnApproach(tower)
	end

	Trigger.OnKilled(Mammoth1, CheckObjectives)
	Trigger.OnKilled(Mammoth2, CheckObjectives)
	Trigger.OnKilled(Mammoth3, CheckObjectives)
	Trigger.OnKilledOrCaptured(WeaponsFactory, CheckObjectives)
	Trigger.OnKilled(Civ2C8, SpawnCiv2)

	OneShot(Civ1Cells, NodPlayer, SpawnDwight)
	OneShot(AlrtCells, CiviliansPlayer, function()
		if AlrtTriggered or MissionFinished then
			return
		end
		AlrtTriggered = true
		SpawnExistingTeam("gdi1")
	end)

	Trigger.AfterDelay(0, TriggerFlare)
	Trigger.AfterDelay(DateTime.Seconds(3), CheckGameOver)
	Trigger.AfterDelay(DateTime.Seconds(6), SendNodReinforcement)
	Trigger.AfterDelay(DateTime.Seconds(Scaled(1)), function()
		if not HtnkSent then
			HtnkSent = true
			SpawnExistingTeam("mamth2")
		end
	end)
	Trigger.AfterDelay(DateTime.Seconds(Scaled(2)), function()
		if not Grd2Sent then
			Grd2Sent = true
			SpawnExistingTeam("gdi2")
		end
	end)
end

CheckGameOver = function()
	if MissionFinished then
		return
	end
	if NodPlayer.HasNoRequiredUnits() and PendingNod1 == 0 then
		LoseMission()
		return
	end
	if GDIPlayer.HasNoRequiredUnits() then
		WinMission()
		return
	end
	Trigger.AfterDelay(DateTime.Seconds(5), CheckGameOver)
end

function Tick()
end
