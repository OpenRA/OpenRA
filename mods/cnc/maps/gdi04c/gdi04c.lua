--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   as published by the Free Software Foundation, either version 3 of
   the License, or (at your option) any later version. For more
   information, see COPYING.
]]

-- GDI mission 04c: Take Bialystok (SCG04WB).
--
-- Original triggers (one Time unit is 6 s, HouseClass::AI):
--   civ3  Destroyed, Create Team civ3 (attached to the four E3 civ guards):
--         the C8 civilian runs the long route Move 9, Guard 2, Move 4,
--         Guard 2, Move 5, Move 6, Guard 2, Move 8, Move 7, Move 1, Move 2.
--   civ2  Destroyed, Create Team civ2 (all four E1/E3 civ guards):
--         the C3 civilian moves to waypoint 17 and guards there.
--   hunt  Discovered, All to Hunt (V06 at (45,43)); Hard only. On Easy and
--         Normal the garrison stays defensive to keep the mission playable.
--   rnf1  Discovered, Reinforce RNF1 (2xJEEP, Move 12, Move 10).
--   rnf2  Discovered, Reinforce rnf2 (5xE2 + APC, Move 13, Move 11, Unload 11).
--   CIV1  Time 0 (first 6 s tick), Create Team CIV1:
--         C3 + C8 move to waypoint 3 and guard for 6 s.
--   atk1  Player Enters (39-46,47-51) -> Reinforce atk1
--         (4xE1 + 4xE3, Move 0, Move 1, Move 2, Attack Civilians 50).
--   Atk2  Player Enters (43-45,46-47) -> Reinforce ATK2
--         (2xLTNK, Move 0, Move 1, Move 2, Attack Civilians 50).
--   Atk3  Player Enters (41-44,47-49) -> Reinforce ATK3
--         (2xBGGY, Move 0, Move 1, Move 2, Attack Civilians 50).
--   delx  Player Enters (30-33,50-53) -> Destroy Trigger 'XXXX'. SCG04WB has
--         no XXXX trigger, so the action is a no-op and is not ported.
--   los2  Destroyed, Lose (all four farm buildings tagged los2, persist 1):
--         lose only after all four farms are gone.
--   WIN   All Destr, BadGuy -> GDI wins when every Nod unit is destroyed.
--   LOSE  All Destr, GoodGuy -> GDI loses when every GDI unit is destroyed.
--
-- Start credits: GoodGuy 0, BadGuy 0, Neutral 0.
--
-- The farm discovery triggers only spring for the human GDI player
-- (TechnoClass::Revealed checks house == PlayerPtr). OnDiscovered is therefore
-- filtered with `discoverer == GDI`.

---@type player
local GDI
---@type player
local Nod
---@type player
local Civilians

---@type integer
local DefendTown
---@type integer
local EliminateNod

---@type boolean
local MissionFinished = false
---@type boolean
local Civ1Triggered = false
---@type boolean
local Civ2Triggered = false
---@type boolean
local Civ3Triggered = false
---@type boolean
local HuntTriggered = false
---@type boolean
local Rnf1Triggered = false
---@type boolean
local Rnf2Triggered = false
---@type boolean
local Atk1Triggered = false
---@type boolean
local VillageReinforcementsSent = false
---@type boolean
local Atk2Triggered = false
---@type boolean
local Atk3Triggered = false

local Civ2Guards = { Civ2Guard1, Civ2Guard2, Civ2Guard3, Civ2Guard4 }
local Civ3Guards = { Civ3Guard1, Civ3Guard2, Civ3Guard3, Civ3Guard4 }
local Los2Farms = { TrigLos2Farm1, TrigLos2Farm2, TrigLos2Farm3, TrigLos2Farm4 }

local Atk1Trigger = {
	CPos.New(39, 47), CPos.New(40, 47),
	CPos.New(39, 48), CPos.New(40, 48),
	CPos.New(39, 49), CPos.New(40, 49), CPos.New(45, 49), CPos.New(46, 49),
	CPos.New(39, 50), CPos.New(40, 50), CPos.New(41, 50), CPos.New(42, 50), CPos.New(43, 50), CPos.New(44, 50),
	CPos.New(45, 50), CPos.New(46, 50),
	CPos.New(39, 51), CPos.New(40, 51), CPos.New(41, 51), CPos.New(42, 51), CPos.New(43, 51), CPos.New(44, 51),
	CPos.New(45, 51), CPos.New(46, 51),
}
local Atk2Trigger = {
	CPos.New(43, 46), CPos.New(44, 46), CPos.New(45, 46),
	CPos.New(43, 47), CPos.New(44, 47), CPos.New(45, 47),
}
local Atk3Trigger = {
	CPos.New(41, 47), CPos.New(42, 47),
	CPos.New(41, 48), CPos.New(42, 48), CPos.New(43, 48), CPos.New(44, 48),
	CPos.New(41, 49), CPos.New(42, 49), CPos.New(43, 49), CPos.New(44, 49),
}

-- Difficulty follows the gdi05a convention: scale the Nod production,
-- alert teams and a few static guards; original cells and timings stay.
local DifficultySettings = {
	easy = {
		atk1 = { "e1", "e1", "e3", "e3" },
		atk2 = { "ltnk" },
		atk3 = { "bggy" },
		actorRemovals = { Actor136, Actor137, Actor142, Actor143, Actor144, Actor145, Actor146, Actor155, Actor184, Actor165, Actor166 },
		extraUnits = { "jeep", "e1", "e1", "e1", "e1", "e1", "e1", "e2", "e2", "e2", "e2", "jeep", "jeep" },
		villageReinforcements = {
			"e1", "e1", "e1", "e1", "e1", "e1", "e1", "e1", "e1", "e1",
			"e2", "e2", "e2", "e2", "e2", "e2", "e2", "e2",
			"apc", "apc", "jeep", "jeep", "jeep", "jeep",
		},
	},
	normal = {
		atk1 = { "e1", "e1", "e1", "e1", "e3", "e3", "e3", "e3" },
		atk2 = { "ltnk", "ltnk" },
		atk3 = { "bggy", "bggy" },
		actorRemovals = { },
		extraUnits = { "e1", "e1", "e1", "e2", "e2", "jeep", "jeep" },
		villageReinforcements = {
			"e1", "e1", "e1", "e1", "e1", "e1", "e1",
			"e2", "e2", "e2", "e2", "e2", "e2",
			"apc", "apc", "jeep", "jeep", "jeep",
		},
	},
	hard = {
		atk1 = { "e1", "e1", "e1", "e1", "e1", "e3", "e3", "e3", "e3", "e3" },
		atk2 = { "ltnk", "ltnk", "ltnk" },
		atk3 = { "bggy", "bggy", "bggy" },
		actorRemovals = { },
		extraUnits = { "e1", "e1", "e1", "e2", "e2", "jeep", "jeep" },
		villageReinforcements = {
			"e1", "e1", "e1", "e1", "e1", "e1", "e1",
			"e2", "e2", "e2", "e2", "e2", "e2",
			"apc", "apc", "jeep", "jeep", "jeep",
		},
	},
}
local Settings = DifficultySettings[Difficulty] or DifficultySettings.normal
local AllDefensive = Difficulty == "easy"
local ExtraUnitCells = {
	CPos.New(30, 15),
	CPos.New(26, 15), CPos.New(26, 16), CPos.New(28, 16), CPos.New(30, 16),
	CPos.New(26, 17), CPos.New(28, 17), CPos.New(30, 17),
	CPos.New(26, 18), CPos.New(31, 18), CPos.New(30, 18),
	CPos.New(27, 19), CPos.New(29, 19),
}

local Rnf1Units = { "jeep", "jeep" }
local Rnf2Cargo = { "e2", "e2", "e2", "e2", "e2" }

local Civ3Route = {
	{ point = CivvieWpts4 },
	{ wait = 12 },
	{ point = CivvieWpts5 },
	{ wait = 12 },
	{ point = CivvieWpts6 },
	{ point = CivvieWpts7 },
	{ wait = 12 },
	{ point = CivvieWpts8 },
	{ point = CivvieWpts9 },
	{ point = CivvieWpts10 },
	{ point = CivvieWpts11 },
}
local Civ2Route = {
	{ point = CivvieWpts2 },
	{ wait = 12 },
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
local function SetAttackStance(actor)
	if not actor.IsDead and actor.HasProperty("Stance") then
		actor.Stance = "AttackAnything"
	end
end

---@param actor actor
---@param route { point: actor|nil, wait: integer|nil }[]
local function FollowRoute(actor, route)
	if not actor or actor.IsDead then
		return
	end

	actor.Stop()
	for _, step in ipairs(route) do
		if step.point then
			actor.Move(step.point.Location, 2)
		else
			actor.Wait(DateTime.Seconds(step.wait))
		end
	end
end

local function SendCivilians()
	if MissionFinished then
		return
	end

	Utils.Do({ civvie1, civvie2 }, function(actor)
		if not actor.IsDead then
			actor.Stop()
			actor.Move(CivvieWpts1.Location, 2)
		end
	end)
end

local function SendCiv3()
	if MissionFinished then
		return
	end

	FollowRoute(civvie1, Civ3Route)
end

local function SendCiv2()
	if MissionFinished then
		return
	end

	FollowRoute(civvie2, Civ2Route)
end

local function AllToHunt()
	-- Easy keeps the garrison fully defensive. On Normal the map-wide hunt
	-- starts with the village attack; on Hard it can also start on the
	-- original V06 discovery.
	if MissionFinished or AllDefensive then
		return
	end

	Utils.Do(Nod.GetGroundAttackers(), function(actor)
		if actor.IsDead then
			return
		end

		SetAttackStance(actor)
		if actor.HasProperty("Hunt") then
			actor.Hunt()
			IdleHunt(actor)
		end
	end)
end

local function SendRnf1()
	if MissionFinished then
		return
	end

	Media.PlaySpeechNotification(GDI, "Reinforce")
	local units = Reinforcements.Reinforce(GDI, Rnf1Units,
		{ GDIReinfEntry1.Location, GDIReinfRally1.Location, GDIReinfRally3.Location }, DateTime.Seconds(1))
	Utils.Do(units, SetDefendStance)
end

local function SendRnf2()
	if MissionFinished then
		return
	end

	Media.PlaySpeechNotification(GDI, "Reinforce")
	local result = Reinforcements.ReinforceWithTransport(GDI, "apc", Rnf2Cargo,
		{ GDIReinfEntry2.Location, GDIReinfRally2.Location, GDIUnloadWpt.Location },
		{ GDIReinfEntry2.Location })
	Utils.Do(result[2], SetDefendStance)
end

---@param actor actor
local function NearestCivilian(actor)
	local best, bestDistance
	for _, target in ipairs(Civilians.GetActors()) do
		-- Player.GetActors() also contains the invisible player actor, which
		-- has no Location. Destroyed buildings leave husks that are still
		-- owned by the Civilians player but are invalid attack targets; skip
		-- both so the ATK teams do not stall on them after a few buildings.
		if not target.IsDead and target.IsInWorld
			and target.HasProperty("Location") and target.HasProperty("Health")
			and not target.Type:find("%.husk$") then
			local dx = target.Location.X - actor.Location.X
			local dy = target.Location.Y - actor.Location.Y
			local distance = dx * dx + dy * dy
			if bestDistance == nil or distance < bestDistance then
				bestDistance = distance
				best = target
			end
		end
	end
	return best
end

---@param actor actor
local function AttackCivilians(actor)
	if MissionFinished or actor.IsDead then
		return
	end

	local target = NearestCivilian(actor)
	if target ~= nil then
		actor.Attack(target)
	else
		SetDefendStance(actor)
	end
end

local function SendVillageReinforcements()
	if VillageReinforcementsSent or MissionFinished then
		return
	end

	VillageReinforcementsSent = true
	Media.PlaySpeechNotification(GDI, "Reinforce")
	Reinforcements.Reinforce(GDI, Settings.villageReinforcements,
		{ GDIStartReinforEntry.Location, GDIStartReinforRally.Location },
		DateTime.Seconds(1), SetDefendStance)
end

---@param actor actor
---@param deadline any
local function AttackWhenAtVillage(actor, deadline)
	if MissionFinished or actor.IsDead then
		return
	end

	local dx = actor.Location.X - TownAttackWpt.Location.X
	local dy = actor.Location.Y - TownAttackWpt.Location.Y
	if dx * dx + dy * dy <= 25 or DateTime.GameTime >= deadline then
		Trigger.OnIdle(actor, function() AttackCivilians(actor) end)
		AttackCivilians(actor)
		return
	end

	Trigger.AfterDelay(DateTime.Seconds(2), function() AttackWhenAtVillage(actor, deadline) end)
end

---@param units actor[]
local function SendAttackTeam(units)
	if MissionFinished then
		return
	end

	SendVillageReinforcements()
	if not HuntTriggered then
		HuntTriggered = true
		AllToHunt()
	end
	Media.PlaySpeechNotification(Nod, "Reinforce")
	local team = Reinforcements.Reinforce(Nod, units,
		{ NodReinfEntry.Location, NodReinfRally.Location }, DateTime.Seconds(1))
	if AllDefensive then
		Utils.Do(team, SetDefendStance)
		return
	end

	local deadline = DateTime.GameTime + DateTime.Seconds(90)
	Utils.Do(team, function(actor)
		if actor.IsDead then
			return
		end

		SetDefendStance(actor)
		actor.Move(CivvieWpts10.Location, 2)
		actor.Move(CivvieWpts11.Location, 2)
		actor.Move(TownAttackWpt.Location, 2)
		-- Do not search for civilian targets while still on the approach:
		-- that selected the isolated eastern farm. Wait until the team has
		-- reached the bottom-left village (or a safety timeout).
		AttackWhenAtVillage(actor, deadline)
	end)
end

local function WinMission()
	if MissionFinished then
		return
	end

	MissionFinished = true
	GDI.MarkCompletedObjective(DefendTown)
	GDI.MarkCompletedObjective(EliminateNod)
end

local function LoseMission()
	if MissionFinished then
		return
	end

	MissionFinished = true
	if not GDI.IsObjectiveCompleted(DefendTown) then
		GDI.MarkFailedObjective(DefendTown)
	end
	if not GDI.IsObjectiveCompleted(EliminateNod) then
		GDI.MarkFailedObjective(EliminateNod)
	end
end

---@param flag boolean
---@param discoverer player
---@return boolean
local function DiscoveryAllowed(flag, discoverer)
	return not flag and not MissionFinished and discoverer == GDI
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
	if not AllDefensive then
		Utils.Do(Civ2Guards, SetAttackStance)
		Utils.Do(Civ3Guards, SetAttackStance)
	end
	Utils.Do({ civvie1, civvie2 }, function(actor)
		if actor.HasProperty("Stance") then
			actor.Stance = "HoldFire"
		end
	end)

	Trigger.AfterDelay(DateTime.Seconds(6), function()
		if Civ1Triggered or MissionFinished then
			return
		end
		Civ1Triggered = true
		SendCivilians()
	end)

	Trigger.OnAnyKilled(Civ3Guards, function()
		if MissionFinished or Civ3Triggered then
			return
		end
		Civ3Triggered = true
		SendCiv3()
	end)

	Trigger.OnAllKilled(Civ2Guards, function()
		if MissionFinished or Civ2Triggered then
			return
		end
		Civ2Triggered = true
		SendCiv2()
	end)

	Trigger.OnDiscovered(TrigHuntFarm1, function(_, discoverer)
		if not DiscoveryAllowed(HuntTriggered, discoverer) or Difficulty ~= "hard" then
			return
		end
		HuntTriggered = true
		AllToHunt()
	end)

	Trigger.OnDiscovered(TrigRNF1Farm1, function(_, discoverer)
		if not DiscoveryAllowed(Rnf1Triggered, discoverer) then
			return
		end
		Rnf1Triggered = true
		SendRnf1()
	end)
	Trigger.OnDiscovered(TrigRNF1Farm2, function(_, discoverer)
		if not DiscoveryAllowed(Rnf1Triggered, discoverer) then
			return
		end
		Rnf1Triggered = true
		SendRnf1()
	end)

	Trigger.OnDiscovered(TrigRNF2Farm1, function(_, discoverer)
		if not DiscoveryAllowed(Rnf2Triggered, discoverer) then
			return
		end
		Rnf2Triggered = true
		SendRnf2()
	end)
	Trigger.OnDiscovered(TrigRNF2Farm2, function(_, discoverer)
		if not DiscoveryAllowed(Rnf2Triggered, discoverer) then
			return
		end
		Rnf2Triggered = true
		SendRnf2()
	end)

	Trigger.OnEnteredFootprint(Atk1Trigger, function(actor, id)
		if Atk1Triggered or MissionFinished or actor.Owner ~= GDI then
			return
		end
		Atk1Triggered = true
		Trigger.RemoveFootprintTrigger(id)
		SendAttackTeam(Settings.atk1)
	end)

	Trigger.OnEnteredFootprint(Atk2Trigger, function(actor, id)
		if Atk2Triggered or MissionFinished or actor.Owner ~= GDI then
			return
		end
		Atk2Triggered = true
		Trigger.RemoveFootprintTrigger(id)
		SendAttackTeam(Settings.atk2)
	end)

	Trigger.OnEnteredFootprint(Atk3Trigger, function(actor, id)
		if Atk3Triggered or MissionFinished or actor.Owner ~= GDI then
			return
		end
		Atk3Triggered = true
		Trigger.RemoveFootprintTrigger(id)
		SendAttackTeam(Settings.atk3)
	end)

	Trigger.OnAllKilled(Los2Farms, LoseMission)
end

WorldLoaded = function()
	GDI = Player.GetPlayer("GDI")
	Nod = Player.GetPlayer("Nod")
	Civilians = Player.GetPlayer("Civilians")

	InitObjectives(GDI)

	DefendTown = AddPrimaryObjective(GDI, "defend-bialystok")
	EliminateNod = AddPrimaryObjective(GDI, "eliminate-nod")

	SetupWorld()

	Camera.Position = Actor141.CenterPosition
end

Tick = function()
	if MissionFinished or DateTime.GameTime < DateTime.Seconds(2) then
		return
	end

	if GDI.HasNoRequiredUnits() then
		LoseMission()
	elseif Nod.HasNoRequiredUnits() then
		WinMission()
	end
end
