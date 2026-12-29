--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   as published by the Free Software Foundation, either version 3 of
   the License, or (at your option) any later version. For more
   information, see COPYING.
]]

-- Nod mission 10a: Terminate Doctor Wong (SCB10EA)
--
-- Original triggers (SCB10EA.INI; one Time tick is 6 s):
--   prod  Time 1 (6 s) -> GDI Production and [Base] rebuild.
--   pat1  Time 48 (288 s) -> Create Team pat1 (3x E1, WP0 -> WP1, loop).
--   yyyy  Time 150 (900 s) -> Create Team atk2 (3x E1, WP5 -> WP6, attack).
--   zzzz  Time 300 (1800 s) -> Create Team atk3 (4x E1 + 1x E2, same route).
--   atk1  Player Enters (25 cells) -> Reinforce. E2 x5 + TRAN, unload WP4.
--   atk2  Player Enters (30 cells) -> Create Team atk2.
--   atk3  Player Enters (18 cells) -> Create Team atk3.
--   atk4  Player Enters (14 cells) -> Create Team atk4 (1x JEEP).
--   n1    Player Enters (19 cells) -> Reinforce. Nod TRAN, Move WP13.
--   chan  Player Enters (6 cells) -> DZ flare on waypoint 25 (30,42).
--   delz  Player Enters (18 cells) -> cancel zzzz.
--   dely  Player Enters (27 cells) -> cancel yyyy.
--   win   Destroyed (CHAN) -> Win.
--   lose  All Destr BadGuy -> Lose.
--
-- Create Team recruits existing units (original engine behaviour); only
-- Reinforce. spawns new ones. pat2 is defined in the original but referenced
-- by no trigger or cell zone, so it is deliberately not ported.
--
-- Shared with nod10a-AI.lua: MissionFinished, InitAI, StartGDIProduction.

---@type boolean
MissionFinished = false

---@type player
local NodPlayer
---@type player
local GDIPlayer
---@type integer
local KillScientistObjective
---@type integer
local GDIObjective
---@type integer?
local CrossRiverObjective

---@type function
local CheckGameOver

---@type boolean
local Atk1Sent = false
---@type boolean
local N1Sent = false
---@type boolean
local ChinookUsed = false
---@type integer
local ChinookCargo = 0
---@type boolean
local ChanTriggered = false
---@type boolean
local ZzzzCancelled = false
---@type boolean
local YyyyCancelled = false

---@type table<string, table>
local ActiveTeams = {}

local AI = CampaignAI

-- Difficulty: Normal is the original. Easy reduces team size and delays the
-- timed waves; Hard increases both.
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

-- Original [CellTriggers]. One row helper keeps the irregular zones readable.
---@type cpos[]
local Atk1Cells = {}
AddRow(Atk1Cells, 2, 8, 34)
AddRow(Atk1Cells, 2, 7, 35)
AddRow(Atk1Cells, 19, 20, 56)
AddRow(Atk1Cells, 19, 20, 57)
AddRow(Atk1Cells, 19, 20, 58)
AddRow(Atk1Cells, 19, 20, 59)
AddRow(Atk1Cells, 19, 20, 60)
AddRow(Atk1Cells, 19, 20, 61)

---@type cpos[]
local Atk2Cells = {}
AddRow(Atk2Cells, 2, 11, 25)
AddRow(Atk2Cells, 2, 11, 26)
AddRow(Atk2Cells, 40, 41, 52)
AddRow(Atk2Cells, 40, 41, 53)
AddRow(Atk2Cells, 40, 41, 54)
AddRow(Atk2Cells, 40, 41, 55)
AddRow(Atk2Cells, 40, 41, 56)

---@type cpos[]
local Atk3Cells = {}
AddRow(Atk3Cells, 7, 8, 8)
AddRow(Atk3Cells, 9, 9, 9)
AddRow(Atk3Cells, 9, 12, 10)
AddRow(Atk3Cells, 12, 12, 11)
AddRow(Atk3Cells, 12, 12, 12)
AddRow(Atk3Cells, 54, 58, 23)
AddRow(Atk3Cells, 55, 58, 24)

---@type cpos[]
local Atk4Cells = {}
AddRow(Atk4Cells, 40, 46, 8)
AddRow(Atk4Cells, 40, 46, 9)

---@type cpos[]
local ChanCells = {}
AddRow(ChanCells, 40, 42, 40)
AddRow(ChanCells, 40, 42, 41)

---@type cpos[]
local N1Cells = {}
AddRow(N1Cells, 32, 34, 36)
AddRow(N1Cells, 34, 43, 37)
AddRow(N1Cells, 36, 36, 38)
AddRow(N1Cells, 39, 43, 38)

---@type cpos[]
local DelzCells = {}
AddRow(DelzCells, 6, 6, 8)
AddRow(DelzCells, 7, 8, 9)
AddRow(DelzCells, 8, 8, 10)
AddRow(DelzCells, 9, 11, 11)
AddRow(DelzCells, 11, 11, 12)
AddRow(DelzCells, 11, 11, 13)
AddRow(DelzCells, 57, 60, 25)
AddRow(DelzCells, 57, 61, 26)

---@type cpos[]
local DelyCells = {}
AddRow(DelyCells, 2, 11, 28)
AddRow(DelyCells, 2, 11, 29)
AddRow(DelyCells, 39, 39, 52)
AddRow(DelyCells, 39, 39, 53)
AddRow(DelyCells, 39, 39, 54)
AddRow(DelyCells, 39, 39, 55)
AddRow(DelyCells, 39, 39, 56)
AddRow(DelyCells, 39, 40, 57)

-- Original [TeamTypes]. Move/Guard/Attack values are trigger ticks (6 s each);
-- only the trigger times themselves are difficulty-scaled above.
local TeamDefs = {
	pat1 = {
		max = 1,
		units = { { "e1", 3 } },
		steps = {
			{ kind = "move", point = waypoint0 },
			{ kind = "move", point = waypoint1 },
			{ kind = "loop", index = 0 },
		},
	},
	atk2 = {
		max = 1,
		units = { { "e1", 3 } },
		steps = {
			{ kind = "move", point = waypoint5 },
			{ kind = "move", point = waypoint6 },
			{ kind = "attack" },
		},
	},
	atk3 = {
		max = 2,
		units = { { "e1", 4 }, { "e2", 1 } },
		steps = {
			{ kind = "move", point = waypoint5 },
			{ kind = "move", point = waypoint6 },
			{ kind = "attack" },
		},
	},
	atk4 = {
		max = 1,
		units = { { "jeep", 1 } },
		steps = {
			{ kind = "move", point = waypoint5 },
			{ kind = "move", point = waypoint6 },
			{ kind = "attack" },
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

local AdvanceRoute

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

---@param team actor[]
---@param steps table
---@param index integer
function AdvanceRoute(team, steps, index)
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
			if unit.HasProperty("Stance") then unit.Stance = "Defend" end
			unit.Move(step.point.Location)
		end

		local waited = 0
		local function check()
			if MissionFinished then
				return
			end
			waited = waited + 2
			if TeamAtPoint(team, step.point.Location) or waited >= 120 then
				AdvanceRoute(team, steps, index + 1)
			else
				Trigger.AfterDelay(DateTime.Seconds(2), check)
			end
		end
		Trigger.AfterDelay(DateTime.Seconds(2), check)
	elseif step.kind == "guard" then
		for _, unit in ipairs(live) do
			if unit.HasProperty("Stop") then unit.Stop() end
			if unit.HasProperty("Stance") then unit.Stance = "Defend" end
		end
		Trigger.AfterDelay(DateTime.Seconds(step.seconds), function()
			AdvanceRoute(team, steps, index + 1)
		end)
	elseif step.kind == "attack" then
		AI.SendTeam(team, GDIPlayer, {}, true, false, TeamContext)
	elseif step.kind == "loop" then
		Trigger.AfterDelay(0, function()
			AdvanceRoute(team, steps, step.index + 1)
		end)
	end
end

local SpawnExistingTeam

---@param name string
SpawnExistingTeam = function(name)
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

	local team = AI.FormTeam(FormationBase, TeamContext, ScaleComposition(def.units), {
		routeStart = def.steps[1].point.Location,
		reserve = ReservedKeys(),
	})
	if team == nil or #team == 0 then
		return
	end
	table.insert(active, team)
	AdvanceRoute(team, def.steps, 1)
end

local function SendAtk1()
	if MissionFinished or Atk1Sent then
		return
	end
	Atk1Sent = true

	local entry = CPos.New(3, 61)
	local cargo = {}
	for _ = 1, ScaleComposition({ { "e2", 5 } })[1][2] do
		table.insert(cargo, "e2")
	end
	local result = AI.ReinforceWithTransport(GDIPlayer, GDIPlayer, "tran", cargo,
		{ entry, waypoint4.Location }, { entry }, nil, nil, 1)
	local transport = result[1]
	if transport == nil then
		return
	end

	Trigger.OnPassengerExited(transport, function(_, passenger)
		if MissionFinished or passenger == nil or passenger.IsDead then
			return
		end
		if passenger.HasProperty("Stance") then
			passenger.Stance = "AttackAnything"
		end
		-- OnPassengerExited fires before Cargo.Unload adds the passenger to
		-- the world; CA.IsAliveAndInWorld would reject the order in this callback.
		Trigger.AfterDelay(0, function()
			if MissionFinished or not AI.IsAliveAndInWorld(passenger) then
				return
			end
			AI.OrderAttack(passenger, TeamContext)
		end)
	end)
end

local function SendNodTransport()
	if MissionFinished or N1Sent then
		return
	end
	N1Sent = true

	-- The original n1 transport belongs to BadGuy, so the player controls it.
	-- It is the Chinook used to cross the river to Dr. Wong's island; keep it
	-- on the map instead of flying it away after a scripted interval.
	local transport = Actor.Create("tran", true, {
		Owner = NodPlayer,
		Location = CPos.New(41, 2),
	})
	if transport == nil then
		return
	end

	Media.PlaySpeechNotification(NodPlayer, "Reinforce")
	CrossRiverObjective = AddSecondaryObjective(NodPlayer, "cross-river")

	Trigger.AfterDelay(DateTime.Seconds(1), function()
		if AI.IsAliveAndInWorld(transport) then
			transport.Move(waypoint13.Location)
		end
	end)
	Trigger.OnPassengerEntered(transport, function(_, passenger)
		if MissionFinished or passenger == nil or passenger.Owner ~= NodPlayer then
			return
		end
		ChinookCargo = ChinookCargo + 1
		if not ChinookUsed then
			ChinookUsed = true
			if CrossRiverObjective ~= nil then
				NodPlayer.MarkCompletedObjective(CrossRiverObjective)
			end
		end
	end)
	Trigger.OnPassengerExited(transport, function(_, passenger)
		if passenger ~= nil and passenger.Owner == NodPlayer then
			ChinookCargo = math.max(0, ChinookCargo - 1)
		end
	end)
	Trigger.OnKilled(transport, function()
		ChinookCargo = 0
		if not ChinookUsed and CrossRiverObjective ~= nil and not NodPlayer.IsObjectiveCompleted(CrossRiverObjective) then
			NodPlayer.MarkFailedObjective(CrossRiverObjective)
		end
	end)
end

local function TriggerFlare()
	if MissionFinished or ChanTriggered then
		return
	end
	ChanTriggered = true
	Actor.Create("flare", true, {
		Owner = NodPlayer,
		Location = waypoint25.Location,
	})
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

local function WinMission()
	if MissionFinished then
		return
	end
	MissionFinished = true
	NodPlayer.MarkCompletedObjective(KillScientistObjective)
	if not GDIPlayer.IsObjectiveFailed(GDIObjective) then
		GDIPlayer.MarkFailedObjective(GDIObjective)
	end
end

local function LoseMission()
	if MissionFinished then
		return
	end
	MissionFinished = true
	NodPlayer.MarkFailedObjective(KillScientistObjective)
	if CrossRiverObjective ~= nil and not NodPlayer.IsObjectiveCompleted(CrossRiverObjective) then
		NodPlayer.MarkFailedObjective(CrossRiverObjective)
	end
	if not GDIPlayer.IsObjectiveCompleted(GDIObjective) then
		GDIPlayer.MarkCompletedObjective(GDIObjective)
	end
end

-- Engine callbacks stay global; the mission loads them with DoBuffer.
function WorldLoaded()
	NodPlayer = Player.GetPlayer("Nod")
	GDIPlayer = Player.GetPlayer("GDI")

	FormationBase = { player = GDIPlayer, defenderReserve = 0, baseRadius = 50 }
	TeamContext = {
		enemy = NodPlayer,
		players = { GDIPlayer },
		isActive = function() return not MissionFinished end,
		isFinished = function() return MissionFinished end,
	}

	GDIPlayer.Cash = 3000
	NodPlayer.Cash = 0
	Camera.Position = Rambo.CenterPosition

	InitObjectives(NodPlayer)
	KillScientistObjective = AddPrimaryObjective(NodPlayer, "kill-gdi-scientist")
	GDIObjective = AddPrimaryObjective(GDIPlayer, "")

	for _, unit in ipairs(NodPlayer.GetGroundAttackers()) do
		if unit.HasProperty("Stance") then
			unit.Stance = "Defend"
		end
	end
	if Rambo.HasProperty("Stance") then
		Rambo.Stance = "Defend"
	end

	Trigger.OnKilled(DrChan, WinMission)

	OneShot(Atk1Cells, NodPlayer, SendAtk1)
	OneShot(Atk2Cells, NodPlayer, function() SpawnExistingTeam("atk2") end)
	OneShot(Atk3Cells, NodPlayer, function() SpawnExistingTeam("atk3") end)
	OneShot(Atk4Cells, NodPlayer, function() SpawnExistingTeam("atk4") end)
	OneShot(N1Cells, NodPlayer, SendNodTransport)
	OneShot(ChanCells, NodPlayer, TriggerFlare)
	OneShot(DelzCells, NodPlayer, function() ZzzzCancelled = true end)
	OneShot(DelyCells, NodPlayer, function() YyyyCancelled = true end)

	Trigger.AfterDelay(DateTime.Seconds(3), CheckGameOver)
	Trigger.AfterDelay(DateTime.Seconds(6), function()
		if not MissionFinished then
			StartGDIProduction()
		end
	end)
	Trigger.AfterDelay(DateTime.Seconds(Scaled(48)), function()
		SpawnExistingTeam("pat1")
	end)
	Trigger.AfterDelay(DateTime.Seconds(Scaled(150)), function()
		if not YyyyCancelled then
			SpawnExistingTeam("atk2")
		end
	end)
	Trigger.AfterDelay(DateTime.Seconds(Scaled(300)), function()
		if not ZzzzCancelled then
			SpawnExistingTeam("atk3")
		end
	end)

	InitAI()
end

CheckGameOver = function()
	if MissionFinished then
		return
	end
	-- Units inside the player-controlled Chinook are not counted by
	-- HasNoRequiredUnits; do not lose while the commando is still aboard.
	if NodPlayer.HasNoRequiredUnits() and ChinookCargo == 0 then
		LoseMission()
		return
	end
	Trigger.AfterDelay(DateTime.Seconds(5), CheckGameOver)
end

function Tick()
end
