--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   as published by the Free Software Foundation, either version 3 of
   the License, or (at your option) any later version. For more
   information, see COPYING.
]]

-- GDI mission 04b: Knock out the Nod airfield (SCG04WA).
--
-- Original triggers (one Time unit is 6 s, HouseClass::AI):
--   atk2  Player Enters (8-14,43-45)   -> Create Team nod1
--         (2xE1 + 2xE3, Move 1, Move 2, Attack Units 40).
--   atk1  Player Enters (34-36,36-38)  -> Create Team nod2
--         (2xE1 + 2xE3, Move 1-4, Attack Units 30).
--   heli  Player Enters (12-17,11-15)  -> GDI TRAN, Move 24 = (8,14), once.
--   prod  Time 2 (12 s)                -> BadGuy production enabled; the
--         Hand only fills the prebuilt-team quota (3xE1+3xE3), then stops.
--   rein  # Units Dstr 8, GoodGuy      -> GDI reinfor
--         (4xE2 + APC, Move 0 = (50,45)); one wave, no unload mission.
--   lose  All Destr, GoodGuy           -> lose.
--   win   Player Enters (14,13)        -> win; the SCRATE is on that cell.
--   bhnd  Player Enters (37-42,21-22)  -> BadGuy behind
--         (2xE1 + 2xE3 + TRAN, Move 21, Unload 21, Attack Units 90).
--   auto  Player Enters (5-15,30-31)   -> Autocreate: Nod alert, which lets
--         Nod form the single autocreate team auto1 (3xE1 + 2xE3, MaxAllowed 1).
--
-- Team types not instantiated in SCG04WA and therefore not ported:
--   air1 (never referenced by a trigger)
--   nod3 (prebuilt team, MaxAllowed 0, never referenced by a trigger)
--
-- Start credits: GoodGuy 0, BadGuy 50 (x100 in the original = 5000).
-- Nod has no income in this mission; the Hand only fills the small
-- prebuilt-team quota (5000 credits start, no production loop).
--
-- The `atk1`/`atk2`/`auto` teams are Create Team / Autocreate actions: they
-- recruit the requested infantry from existing Nod units (TeamClass::Recruit)
-- and wait until full strength before starting their mission. Replacement
-- units are never spawned for them.

---@type player
local GDI
---@type player
local Nod

---@type integer
local GDIObjective

---@type boolean
local MissionFinished = false
---@type boolean
local BhndTriggered = false
---@type boolean
local Atk1Triggered = false
---@type boolean
local Atk2Triggered = false
---@type boolean
local AutoTriggered = false
---@type boolean
local GDIHeliTriggered = false
---@type boolean
local GDIReinforcementsSent = false
---@type integer
local GDILosses = 0

---@type table<actor, boolean>
local AssignedUnits = {}
---@type table<actor, boolean>
local RegisteredGDIUnits = {}

local BhndTrigger = {
	CPos.New(37, 21), CPos.New(38, 21), CPos.New(39, 21), CPos.New(40, 21), CPos.New(41, 21), CPos.New(42, 21),
	CPos.New(37, 22), CPos.New(38, 22), CPos.New(39, 22), CPos.New(40, 22), CPos.New(41, 22), CPos.New(42, 22),
}
local Atk1Trigger = {
	CPos.New(34, 36), CPos.New(35, 36), CPos.New(36, 36),
	CPos.New(34, 37), CPos.New(35, 37), CPos.New(36, 37),
	CPos.New(34, 38), CPos.New(35, 38), CPos.New(36, 38),
}
local Atk2Trigger = {
	CPos.New(8, 43), CPos.New(9, 43), CPos.New(10, 43), CPos.New(11, 43), CPos.New(12, 43), CPos.New(13, 43), CPos.New(14, 43),
	CPos.New(8, 44), CPos.New(9, 44), CPos.New(10, 44), CPos.New(11, 44), CPos.New(12, 44), CPos.New(13, 44), CPos.New(14, 44),
	CPos.New(8, 45), CPos.New(9, 45), CPos.New(10, 45), CPos.New(11, 45), CPos.New(12, 45), CPos.New(13, 45), CPos.New(14, 45),
}
local AutoTrigger = {
	CPos.New(5, 30), CPos.New(6, 30), CPos.New(7, 30), CPos.New(8, 30), CPos.New(9, 30), CPos.New(10, 30), CPos.New(11, 30),
	CPos.New(12, 30), CPos.New(13, 30), CPos.New(14, 30), CPos.New(15, 30),
	CPos.New(5, 31), CPos.New(6, 31), CPos.New(7, 31), CPos.New(8, 31), CPos.New(9, 31), CPos.New(10, 31), CPos.New(11, 31),
	CPos.New(12, 31), CPos.New(13, 31), CPos.New(14, 31), CPos.New(15, 31),
}
local GDIHeliTrigger = {
	CPos.New(12, 11), CPos.New(13, 11),
	CPos.New(12, 12), CPos.New(13, 12),
	CPos.New(12, 13), CPos.New(13, 13),
	CPos.New(12, 14), CPos.New(13, 14), CPos.New(14, 14), CPos.New(15, 14), CPos.New(16, 14), CPos.New(17, 14),
	CPos.New(12, 15), CPos.New(13, 15), CPos.New(14, 15), CPos.New(15, 15), CPos.New(16, 15), CPos.New(17, 15),
}

local WinTrigger = { CPos.New(14, 13) }

-- Difficulty follows the gdi05a convention: scale the alert/cell teams and
-- a few static guards; original cells, timings and the small prebuilt-team
-- production quota stay unchanged.
local DifficultySettings = {
	easy = {
		autoTeam = { e1 = 2, e3 = 1 },
		teamSize = { e1 = 1, e3 = 1 },
		actorRemovals = { Hunter1, Hunter2, Hunter3, Hunter4, Hunter5 },
		extraUnits = { "jeep", "e1", "e1", "e2" },
		reinforcementJeep = true,
	},
	normal = {
		autoTeam = { e1 = 3, e3 = 2 },
		teamSize = { e1 = 2, e3 = 2 },
		actorRemovals = { },
		extraUnits = { "jeep", "e1", "e1", "e2" },
		reinforcementJeep = true,
	},
	hard = {
		autoTeam = { e1 = 4, e3 = 3 },
		teamSize = { e1 = 3, e3 = 3 },
		actorRemovals = { },
		extraUnits = { },
		reinforcementJeep = false,
	},
}
local Settings = DifficultySettings[Difficulty] or DifficultySettings.normal
local AllDefensive = Difficulty == "easy"
local BehindCargo = { "e1", "e1", "e3", "e3" }
local GDIReinforcements = { "e2", "e2", "e2", "e2" }

local ExtraUnitCells = {
	CPos.New(48, 45), CPos.New(52, 45), CPos.New(47, 47), CPos.New(53, 47),
}
local GDIReinforcementJeepEntry = CPos.New(51, 48)

local Hunters = { Hunter1, Hunter2, Hunter3, Hunter4, Hunter5 }
local Atk2Route = { NodPatrol1, NodPatrol2 }
local Atk1Route = { NodPatrol1, NodPatrol2, NodPatrol3, NodPatrol4 }

local function SpawnExtraUnits()
	for index, actorType in ipairs(Settings.extraUnits) do
		Actor.Create(actorType, true, { Owner = GDI, Location = ExtraUnitCells[index], Facing = Angle.North })
	end
end

---@param actor actor
local function SetDefendStance(actor)
	if not actor.IsDead and actor.HasProperty("Stance") then
		actor.Stance = "Defend"
	end
end

---@param actor actor
local function RegisterGDIUnit(actor)
	if not actor or actor.IsDead or not actor.HasProperty("Health") or RegisteredGDIUnits[actor] then
		return
	end

	RegisteredGDIUnits[actor] = true
	Trigger.OnKilled(actor, function()
		if MissionFinished then
			return
		end

		GDILosses = GDILosses + 1
		if GDILosses >= 8 and not GDIReinforcementsSent then
			GDIReinforcementsSent = true
			Media.PlaySpeechNotification(GDI, "Reinforce")
			local apc = Actor.Create("apc", true, { Owner = GDI, Location = GDIReinforcementsEntry.Location, Facing = Angle.North })
			Utils.Do(GDIReinforcements, function(unitType)
				local passenger = Actor.Create(unitType, false, { Owner = GDI, Location = GDIReinforcementsEntry.Location })
				apc.LoadPassenger(passenger)
				RegisterGDIUnit(passenger)
			end)
			apc.Move(GDIReinforcementsWP1.Location)
			RegisterGDIUnit(apc)

			if Settings.reinforcementJeep then
				local jeep = Actor.Create("jeep", true, { Owner = GDI, Location = GDIReinforcementJeepEntry, Facing = Angle.North })
				jeep.Move(GDIReinforcementsWP1.Location)
				SetDefendStance(jeep)
				RegisterGDIUnit(jeep)
			end
		end
	end)
end

---Recruit a Create Team / Autocreate team from existing units and wait until
---the original composition is full before giving it orders.
---@param composition table<string, integer>
---@param onReady fun(team: actor[])
local function FormTeam(composition, onReady)
	local wanted = 0
	for _, count in pairs(composition) do
		wanted = wanted + count
	end

	local team = {}
	local function TryRecruit()
		if MissionFinished then
			return
		end

		for index = #team, 1, -1 do
			if team[index].IsDead then
				composition[team[index].Type] = composition[team[index].Type] + 1
				table.remove(team, index)
			end
		end

		for _, actor in ipairs(Nod.GetGroundAttackers()) do
			local remaining = composition[actor.Type]
			if remaining and remaining > 0 and not AssignedUnits[actor] then
				AssignedUnits[actor] = true
				composition[actor.Type] = remaining - 1
				team[#team + 1] = actor
			end
		end

		if #team >= wanted then
			onReady(team)
			return
		end

		Trigger.AfterDelay(DateTime.Seconds(2), TryRecruit)
	end

	TryRecruit()
end

---@param team actor[]
---@param route actor[]
local function OrderTeam(team, route)
	if AllDefensive then
		Utils.Do(team, SetDefendStance)
		return
	end

	Utils.Do(team, function(actor)
		if actor.IsDead then
			return
		end

		if actor.HasProperty("Stance") then
			actor.Stance = "AttackAnything"
		end
		Utils.Do(route, function(point)
			actor.AttackMove(point.Location, 2)
		end)
		IdleHunt(actor)
	end)
end

---@param types string[]
local function CostOf(types)
	local cost = 0
	for _, actorType in ipairs(types) do
		cost = cost + Actor.Cost(actorType)
	end
	return cost
end

local function StartNodProduction()
	if MissionFinished or HandOfNod.IsDead then
		return
	end

	-- SCG04WA's prod trigger only fills the prebuilt nod3 quota
	-- (3xE1 + 3xE3); after that the original Hand stays idle.
	local types = { "e1", "e1", "e1", "e3", "e3", "e3" }
	if Nod.Cash < CostOf(types) then
		return
	end

	HandOfNod.Build(types, function(units)
		if MissionFinished then
			return
		end
		Utils.Do(units, SetDefendStance)
	end)
end

local function SendBehind()
	if MissionFinished then
		return
	end

	Media.PlaySpeechNotification(Nod, "Reinforce")
	local result = Reinforcements.ReinforceWithTransport(Nod, "tran", BehindCargo,
		{ NodHeliLZ.Location }, { CPos.New(54, 30) })
	if AllDefensive then
		Utils.Do(result[2], SetDefendStance)
		return
	end

	Utils.Do(result[2], function(actor)
		if MissionFinished or actor.IsDead then
			return
		end

		if actor.HasProperty("Stance") then
			actor.Stance = "AttackAnything"
		end
		IdleHunt(actor)
	end)
end

local function SendGDIHeli()
	Media.PlaySpeechNotification(GDI, "Reinforce")
	local result = Reinforcements.ReinforceWithTransport(GDI, "tran", nil,
		{ HeliEntry.Location, GDIHeliLZ.Location })
	RegisterGDIUnit(result[1])
end

local function WinMission()
	if MissionFinished then
		return
	end

	MissionFinished = true
	GDI.MarkCompletedObjective(GDIObjective)
end

local function LoseMission()
	if MissionFinished then
		return
	end

	MissionFinished = true
	GDI.MarkFailedObjective(GDIObjective)
end

local function SetupWorld()
	SpawnExtraUnits()

	Utils.Do(Settings.actorRemovals, function(actor)
		if not actor.IsDead then
			actor.Destroy()
		end
	end)

	Utils.Do(GDI.GetActors(), SetDefendStance)
	Utils.Do(Nod.GetActors(), SetDefendStance)

	Utils.Do(Hunters, function(actor)
		if not actor.IsDead and not AllDefensive then
			if actor.HasProperty("Stance") then
				actor.Stance = "AttackAnything"
			end
			IdleHunt(actor)
		end
	end)

	Utils.Do(GDI.GetActors(), RegisterGDIUnit)

	Trigger.OnEnteredFootprint(WinTrigger, function(actor, id)
		if MissionFinished or actor.Owner ~= GDI or actor.HasProperty("Land") then
			return
		end
		Trigger.RemoveFootprintTrigger(id)
		WinMission()
	end)

	Trigger.AfterDelay(DateTime.Seconds(12), StartNodProduction)

	Trigger.OnEnteredFootprint(BhndTrigger, function(actor, id)
		if BhndTriggered or MissionFinished or actor.Owner ~= GDI then
			return
		end

		BhndTriggered = true
		Trigger.RemoveFootprintTrigger(id)
		SendBehind()
	end)

	Trigger.OnEnteredFootprint(Atk1Trigger, function(actor, id)
		if Atk1Triggered or MissionFinished or actor.Owner ~= GDI then
			return
		end

		Atk1Triggered = true
		Trigger.RemoveFootprintTrigger(id)
		local composition = { e1 = Settings.teamSize.e1, e3 = Settings.teamSize.e3 }
		FormTeam(composition, function(team) OrderTeam(team, Atk1Route) end)
	end)

	Trigger.OnEnteredFootprint(Atk2Trigger, function(actor, id)
		if Atk2Triggered or MissionFinished or actor.Owner ~= GDI then
			return
		end

		Atk2Triggered = true
		Trigger.RemoveFootprintTrigger(id)
		local composition = { e1 = Settings.teamSize.e1, e3 = Settings.teamSize.e3 }
		FormTeam(composition, function(team) OrderTeam(team, Atk2Route) end)
	end)

	Trigger.OnEnteredFootprint(AutoTrigger, function(actor, id)
		if AutoTriggered or MissionFinished or actor.Owner ~= GDI then
			return
		end

		AutoTriggered = true
		Trigger.RemoveFootprintTrigger(id)
		local composition = { e1 = Settings.autoTeam.e1, e3 = Settings.autoTeam.e3 }
		FormTeam(composition, function(team)
			if AllDefensive then
				Utils.Do(team, SetDefendStance)
				return
			end

			Utils.Do(team, function(unit)
				if unit.IsDead then
					return
				end

				if unit.HasProperty("Stance") then
					unit.Stance = "AttackAnything"
				end
				IdleHunt(unit)
			end)
		end)
	end)

	Trigger.OnEnteredFootprint(GDIHeliTrigger, function(actor, id)
		if GDIHeliTriggered or MissionFinished or actor.Owner ~= GDI then
			return
		end

		GDIHeliTriggered = true
		Trigger.RemoveFootprintTrigger(id)
		SendGDIHeli()
	end)
end

WorldLoaded = function()
	GDI = Player.GetPlayer("GDI")
	Nod = Player.GetPlayer("Nod")

	InitObjectives(GDI)

	GDIObjective = AddPrimaryObjective(GDI, "retrieve-rods")

	Nod.Cash = 5000

	SetupWorld()

	Camera.Position = GDIReinforcementsWP1.CenterPosition
end

Tick = function()
	if MissionFinished then
		return
	end

	if GDI.HasNoRequiredUnits() then
		LoseMission()
	end
end
