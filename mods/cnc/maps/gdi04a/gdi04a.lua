--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   as published by the Free Software Foundation, either version 3 of
   the License, or (at your option) any later version. For more
   information, see COPYING.
]]

-- GDI mission 04a: Restoring the rods (SCG04EA).
--
-- Original triggers (one Time unit is 6 s, HouseClass::AI):
--   heli  Player Enters (24-27,56-59) -> GDI TRAN, Move 24 (27,58), once.
--   auto  Player Enters (50-55,46-47) -> Autocreate: Nod alert, which lets
--         Nod form the single autocreate team auto1 (2xE1 + 1xE3, MaxAllowed 1).
--   win   Player Enters (25,58)       -> win; the SCRATE is on that cell.
--   rein  # Units Dstr 8, GoodGuy     -> GDI reinforcement reinfor
--         (4xE2 + APC, Move 0 = (11,52)); one wave, no unload mission.
--   lose  All Destr, GoodGuy          -> lose.
--   prod  Time 1 (6 s)                -> BadGuy production enabled; the
--         Hand only fills the prebuilt-team quota (1xE1+1xE3), then stops.
--   air1  Time 55 (330 s), persistent -> 1xE1 + 2xE3 + TRAN,
--         Move 10 (31,39), Unload 10, Attack Units.
--   air2  Time 64 (384 s), persistent -> 5xE1 + TRAN,
--         Move 11 (17,24), Unload 11, Attack Units.
--   air3  Time 76 (456 s), persistent -> 2xE1 + 1xE3 + TRAN,
--         Move 12 / Unload 12. Waypoint 12 is -1 in SCG04EA, so the original
--         team has no valid landing cell; it is not ported (see review).
--
-- Team types not instantiated in SCG04EA and therefore not ported:
--   nod1  (prebuilt team, MaxAllowed 0, never referenced by a trigger)
--   rein2 (GoodGuy team, never referenced by a trigger)
--
-- Start credits: GoodGuy 0, BadGuy 70 (x100 in the original = 7000).
-- Nod has no income in this mission; the Hand only fills the small
-- prebuilt-team quota (7000 credits start, no production loop).

---@type player
local GDI
---@type player
local Nod

---@type integer
local GDIObjective

---@type boolean
local MissionFinished = false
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

local AutoTrigger = {
	CPos.New(50, 46), CPos.New(51, 46), CPos.New(52, 46), CPos.New(53, 46), CPos.New(54, 46), CPos.New(55, 46),
	CPos.New(50, 47), CPos.New(51, 47), CPos.New(52, 47), CPos.New(53, 47), CPos.New(54, 47), CPos.New(55, 47),
}
local GDIHeliTrigger = {
	CPos.New(24, 56), CPos.New(25, 56), CPos.New(26, 56), CPos.New(27, 56),
	CPos.New(24, 57), CPos.New(25, 57), CPos.New(26, 57), CPos.New(27, 57),
	CPos.New(26, 58), CPos.New(27, 58), CPos.New(26, 59), CPos.New(27, 59),
}

local WinTrigger = { CPos.New(25, 58) }

-- Difficulty follows the gdi05a convention: scale the alert teams and a
-- few static guards; original cells, timings and the small prebuilt-team
-- production quota stay unchanged.
local DifficultySettings = {
	easy = {
		autoTeam = { e1 = 1, e3 = 1 },
		actorRemovals = { Actor63, Actor61, Actor62, Actor65, Actor80, Actor91, Actor99 },
		extraUnits = { "jeep", "e1", "e1", "e2" },
		reinforcementJeep = true,
	},
	normal = {
		autoTeam = { e1 = 2, e3 = 1 },
		actorRemovals = { },
		extraUnits = { "jeep", "e1", "e1", "e2" },
		reinforcementJeep = true,
	},
	hard = {
		autoTeam = { e1 = 3, e3 = 2 },
		actorRemovals = { },
		extraUnits = { },
		reinforcementJeep = false,
	},
}
local Settings = DifficultySettings[Difficulty] or DifficultySettings.normal
local AllDefensive = Difficulty == "easy"
local GDIReinforcements = { "e2", "e2", "e2", "e2" }

local ExtraUnitCells = {
	CPos.New(10, 53), CPos.New(11, 53), CPos.New(15, 53), CPos.New(16, 53),
}
local GDIReinforcementJeepEntry = CPos.New(12, 59)

local NodHeliWaves = {
	{ delay = DateTime.Seconds(330), cargo = { "e1", "e3", "e3" }, lz = NodHeliLZ1 },
	{ delay = DateTime.Seconds(384), cargo = { "e1", "e1", "e1", "e1", "e1" }, lz = NodHeliLZ2 },
}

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

---Form the original team from existing units. TeamClass recruits until full
---strength before it starts its mission; poll until the requested composition
---is available instead of spawning replacement units.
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
local function AttackWithTeam(team)
	Utils.Do(team, function(actor)
		if actor.IsDead then
			return
		end

		if actor.HasProperty("Stance") then
			actor.Stance = "AttackAnything"
		end
		IdleHunt(actor)
	end)
end

local function AlertNod()
	if AllDefensive then
		return
	end

	local composition = { e1 = Settings.autoTeam.e1, e3 = Settings.autoTeam.e3 }
	FormTeam(composition, AttackWithTeam)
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

	-- SCG04EA's prod trigger only fills the prebuilt team quota. The map
	-- already carries the Guard infantry that reduces that quota, so the
	-- original Hand produces exactly one E1 and one E3, then stops.
	local types = { "e1", "e3" }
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

---@param wave { delay: integer, cargo: string[], lz: actor }
local function SendNodHeli(wave)
	if MissionFinished then
		return
	end

	Media.PlaySpeechNotification(Nod, "Reinforce")
	local result = Reinforcements.ReinforceWithTransport(Nod, "tran", wave.cargo,
		{ NodHeliEntry.Location, wave.lz.Location }, { NodHeliEntry.Location })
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

---@param wave { delay: integer, cargo: string[], lz: actor }
local function RepeatNodHeli(wave)
	if MissionFinished then
		return
	end

	Trigger.AfterDelay(wave.delay, function()
		SendNodHeli(wave)
		RepeatNodHeli(wave)
	end)
end

local function SendGDIHeli()
	Media.PlaySpeechNotification(GDI, "Reinforce")
	local result = Reinforcements.ReinforceWithTransport(GDI, "tran", nil,
		{ GDIHeliEntry.Location, GDIHeliLZ.Location })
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

	Utils.Do({ Hunter1, Hunter2 }, function(actor)
		if not actor.IsDead and not AllDefensive then
			if actor.HasProperty("Stance") then
				actor.Stance = "AttackAnything"
			end
			actor.Hunt()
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

	Trigger.AfterDelay(DateTime.Seconds(6), StartNodProduction)

	Utils.Do(NodHeliWaves, RepeatNodHeli)

	Trigger.OnEnteredFootprint(AutoTrigger, function(actor, id)
		if AutoTriggered or MissionFinished or actor.Owner ~= GDI then
			return
		end

		AutoTriggered = true
		Trigger.RemoveFootprintTrigger(id)
		AlertNod()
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

	Nod.Cash = 7000

	SetupWorld()

	Camera.Position = Actor56.CenterPosition
end

Tick = function()
	if MissionFinished then
		return
	end

	if GDI.HasNoRequiredUnits() then
		LoseMission()
	end
end
