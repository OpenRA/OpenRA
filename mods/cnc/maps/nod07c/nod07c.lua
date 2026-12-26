--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   as published by the Free Software Foundation, either version 3 of
   the License, or (at your option) any later version. For more
   information, see COPYING.
]]

-- Nod mission 07c: Orca Theft (SCB07EC)
--
-- Original triggers (SCB07EC.INI; one Time tick is 6 s):
--   grd3  Time 2 (12 s) -> Create Team gdi3 (JEEP x1 patrol).
--   grd4  Time 8 (48 s) -> Create Team gdi1 (E1 x2 patrol).
--   grd2  Destroyed -> Create Team mtank, attached to GTWR (55,48)
--         (MTNK x1, Move 14, Guard 5, Loop 1).
--   grd1  Attacked -> Create Team gdi2, attached to GTWR (36,51)/(36,57)
--         (E1 x10, E2 x8, MTNK x1, JEEP x1, Move 12,15,0, Guard:60,
--         Attack Units:50).
--   norc  Player Enters (49-56,49-50) -> DZ at 'Z' (Orca flare).
--   win   Destroyed, persist 1 -> the five tagged village houses
--         V20(48,6) / V22(46,9) / V22(45,5) / V25(49,4) / V27(44,8).
--         Persist 1 is semipersistent: all five must be destroyed.
--   yyyy  Destroyed, persist 1 -> the four engineers. All dead -> Lose.
--   dely  Player Enters (56-57,54) -> destroy YYYY (the engineers no longer
--         matter once the player reaches the helipad).
--   lose  All Destr BadGuy -> Lose.
--
-- There is no prod trigger and no [Base] production; no campaign AI is used.
-- The Orca is a port addition that makes the "steal the Orca" briefing
-- playable: capturing GDIHpad transfers GDIOrca to Nod. The original HPAD is
-- GDI-owned, so GDIHpad/GDIOrca are owned by GDI in the map.
--
-- The port keeps the established transport/helicopter start. Normal matches
-- the original start block: LTNK x3, BIKE x2, BGGY x2, E6 x4, E3 x4, E1 x4,
-- E4 x4.

---@type player
local Nod
---@type player
local GDI

---@type integer
local DestroyVillage
---@type integer
local GDIObjective

---@type boolean
local MissionFinished = false
---@type boolean
local DelyTriggered = false
---@type boolean
local Grd1Triggered = false
---@type boolean
local NorcTriggered = false

local StartBlock = {
	easy = {
		vehicles1 = { "bggy", "bggy", "bike", "bike" },
		vehicles2 = { "ltnk", "ltnk", "ltnk", "ltnk" },
		engineers = { "e6", "e6", "e6", "e6" },
		rockets = { "e3", "e3", "e3", "e3", "e3", "e3" },
		gunners = { "e1", "e1", "e1", "e1", "e1", "e1" },
		flamers = { "e4", "e4", "e4", "e4" },
	},
	normal = {
		vehicles1 = { "bggy", "bggy", "bike", "bike" },
		vehicles2 = { "ltnk", "ltnk", "ltnk" },
		engineers = { "e6", "e6", "e6", "e6" },
		rockets = { "e3", "e3", "e3", "e3" },
		gunners = { "e1", "e1", "e1", "e1" },
		flamers = { "e4", "e4", "e4", "e4" },
	},
	hard = {
		vehicles1 = { "bggy", "bggy", "bike", "bike" },
		vehicles2 = { "ltnk", "ltnk", "ltnk" },
		engineers = { "e6", "e6", "e6", "e6" },
		rockets = { "e3", "e3", "e3", "e3" },
		gunners = { "e1", "e1", "e1", "e1" },
		flamers = { "e4", "e4", "e4", "e4" },
	},
}

-- win-tagged village houses.
---@type actor[]
local WinTargets = { WinTarget1, WinTarget2, WinTarget3, WinTarget4, WinTarget5 }

-- grd1 (the Attacked counterattack) scales by difficulty. Hard keeps the
-- original full response and hunts after a 30 s guard phase; Easy/Normal send
-- a smaller local response that returns to the base and never global-hunts.
local CounterAttackBlock = {
	easy = {
		e1 = 3,
		e2 = 2,
		guardDelay = 60,
		hunt = false,
	},
	normal = {
		e1 = 5,
		e2 = 4,
		mtnk = 1,
		guardDelay = 60,
		hunt = false,
	},
	hard = {
		e1 = 10,
		e2 = 8,
		mtnk = 1,
		jeep = 1,
		guardDelay = 30,
		hunt = true,
	},
}

---@type actor[]
local WinEngineers = {}

-- grd3: JEEP x1, original patrol loop.
local JeepPatrolPath = {
	waypoint0, waypoint1, waypoint2, waypoint3, waypoint4,
	waypoint3, waypoint2, waypoint5, waypoint6, waypoint7,
}
-- grd4: E1 x2, original patrol loop.
local InfantryPatrolPath = { waypoint0, waypoint1, waypoint2, waypoint8, waypoint9, waypoint2 }
-- grd2: MTNK x1. Original Move 14, Guard 5, Loop 1; the port keeps the
-- established two-point patrol 14/5 instead of parking it at 14.
local TankPatrolPath = { waypoint14, waypoint5 }
-- grd1 route: Move 12, 15, 0. Hard keeps a short Guard phase and then attacks
-- units; Easy/Normal hold the route briefly and retreat to the base.
local CounterAttackRoute = { waypoint12, waypoint15, waypoint0 }

---@type cpos[]
local DelyCells = { CPos.New(56, 54), CPos.New(57, 54) }

---@type cpos[]
local NorcCells = {
	CPos.New(49, 49), CPos.New(50, 49), CPos.New(51, 49), CPos.New(52, 49),
	CPos.New(53, 49), CPos.New(54, 49), CPos.New(55, 49), CPos.New(56, 49),
	CPos.New(49, 50), CPos.New(50, 50), CPos.New(51, 50), CPos.New(52, 50),
	CPos.New(53, 50), CPos.New(54, 50), CPos.New(55, 50), CPos.New(56, 50),
}

---@param actor actor
---@return boolean
local function IsLive(actor)
	return actor ~= nil and not actor.IsDead and actor.IsInWorld
end

-- Stable identity key, read via pcall so a disposed/dead actor can never
-- throw here. Callers only use the key of actors that were live when the
-- key was frozen.
---@param actor actor
---@return integer?
local function ActorKey(actor)
	if actor == nil then
		return nil
	end
	local ok, id = pcall(function() return actor.ActorID end)
	if ok and id ~= nil then
		return id
	end
	return nil
end

---@param unit actor
local function PrepareNodUnit(unit)
	if unit.HasProperty("Stance") then
		unit.Stance = "Defend"
	end
end

-- Guard towers reveal themselves when a Nod mobile unit approaches, matching
-- the nod06a pattern and giving the player a chance to see the tower before
-- it fires.
---@param tower actor
local function RevealTowerOnApproach(tower)
	if not IsLive(tower) then
		return
	end
	Trigger.OnEnteredProximityTrigger(tower.CenterPosition, WDist.FromCells(9), function(actor, id)
		if actor.Owner ~= Nod or not actor.HasProperty("Move") then
			return
		end
		Trigger.RemoveProximityTrigger(id)
		if IsLive(tower) then
			tower.GrantCondition("revealed")
		end
	end)
end

---@param kind string
---@param count integer
---@param routeStart actor?
---@param excluded table<integer, boolean>
---@return actor[]
local function SelectTeam(kind, count, routeStart, excluded)
	local start = routeStart and routeStart.Location
	local candidates = {}
	local candidateKeys = {}
	for _, unit in ipairs(GDI.GetActorsByType(kind)) do
		if IsLive(unit) and unit.HasProperty("Location") then
			local key = ActorKey(unit)
			if key ~= nil and not excluded[key] then
				table.insert(candidates, unit)
				candidateKeys[unit] = key
			end
		end
	end
	table.sort(candidates, function(a, b)
		if start == nil then return candidateKeys[a] < candidateKeys[b] end
		local da = (a.Location.X - start.X) ^ 2 + (a.Location.Y - start.Y) ^ 2
		local db = (b.Location.X - start.X) ^ 2 + (b.Location.Y - start.Y) ^ 2
		if da ~= db then return da < db end
		return candidateKeys[a] < candidateKeys[b]
	end)

	local team = {}
	for i = 1, math.min(count, #candidates) do
		local unit = candidates[i]
		local key = candidateKeys[unit]
		if key ~= nil then
			excluded[key] = true
		end
		table.insert(team, unit)
	end
	return team
end

---@param team actor[]
---@param path actor[]
local function PatrolTeam(team, path)
	local cells = {}
	for _, point in ipairs(path) do
		table.insert(cells, point.Location)
	end
	for _, unit in ipairs(team) do
		if IsLive(unit) and unit.HasProperty("Patrol") then
			unit.Patrol(cells)
		end
	end
end

-- grd3: 12 s jeep patrol.
local function StartJeepPatrol()
	if MissionFinished then
		return
	end
	local excluded = {}
	local team = SelectTeam("jeep", 1, waypoint0, excluded)
	PatrolTeam(team, JeepPatrolPath)
end

-- grd4: 48 s infantry patrol.
local function StartInfantryPatrol()
	if MissionFinished then
		return
	end
	local excluded = {}
	local team = SelectTeam("e1", 2, waypoint0, excluded)
	PatrolTeam(team, InfantryPatrolPath)
end

-- grd2: a MTNK leaves its post when GTWR (55,48) is destroyed.
local function StartTankPatrol()
	if MissionFinished then
		return
	end
	local excluded = {}
	local team = SelectTeam("mtnk", 1, waypoint14, excluded)
	PatrolTeam(team, TankPatrolPath)
end

-- grd1: the GDI counterattack when the two southern GTWRs are attacked.
local function StartCounterAttack()
	if MissionFinished or Grd1Triggered then
		return
	end
	Grd1Triggered = true

	local response = CounterAttackBlock[Difficulty] or CounterAttackBlock.normal
	local excluded = {}
	local team = {}
	---@param kind string
	---@param count integer
	local function add(kind, count)
		if count == nil or count <= 0 then
			return
		end
		for _, unit in ipairs(SelectTeam(kind, count, waypoint12, excluded)) do
			table.insert(team, unit)
		end
	end
	add("e1", response.e1)
	add("e2", response.e2)
	add("mtnk", response.mtnk)
	add("jeep", response.jeep)

	if #team == 0 then
		return
	end

	for _, unit in ipairs(team) do
		if IsLive(unit) then
			if unit.HasProperty("Stance") then
				unit.Stance = "Defend"
			end
			for _, point in ipairs(CounterAttackRoute) do
				if unit.HasProperty("AttackMove") then
					unit.AttackMove(point.Location)
				elseif unit.HasProperty("Move") then
					unit.Move(point.Location)
				end
			end
		end
	end

	-- Hard: Guard 30 -> Attack Units 50 (global hunt). Easy/Normal: hold the
	-- route briefly, then return to the base and stay defensive.
	Trigger.AfterDelay(DateTime.Seconds(response.guardDelay), function()
		if MissionFinished then
			return
		end
		for _, unit in ipairs(team) do
			if IsLive(unit) then
				if response.hunt then
					if unit.HasProperty("Stance") then
						unit.Stance = "AttackAnything"
					end
					IdleHunt(unit)
				else
					if unit.HasProperty("Stance") then
						unit.Stance = "Defend"
					end
					if unit.HasProperty("Move") then
						unit.Move(waypoint12.Location)
					end
				end
			end
		end
	end)
end

local function LoseMission()
	if MissionFinished then
		return
	end
	MissionFinished = true
	if not Nod.IsObjectiveCompleted(DestroyVillage) then
		Nod.MarkFailedObjective(DestroyVillage)
	end
	GDI.MarkCompletedObjective(GDIObjective)
end

local function WinMission()
	if MissionFinished then
		return
	end
	MissionFinished = true
	Nod.MarkCompletedObjective(DestroyVillage)
end

local function InsertNodUnits()
	local start = StartBlock[Difficulty] or StartBlock.normal
	Media.PlaySpeechNotification(Nod, "Reinforce")
	Reinforcements.Reinforce(Nod, { "ltnk" },
		{ ReinforcementsTopSpawn.Location, ReinforcementsTankRally.Location }, 1)

	local engineers = Reinforcements.Reinforce(Nod, start.engineers,
		{ ReinforcementsTopSpawn.Location, ReinforcementsEngineersRally.Location }, 10)
	Reinforcements.Reinforce(Nod, start.rockets,
		{ ReinforcementsBottomSpawn.Location, ReinforcementsRocketsRally.Location }, 10)

	Trigger.AfterDelay(DateTime.Seconds(3), function()
		Reinforcements.Reinforce(Nod, start.gunners,
			{ ReinforcementsBottomSpawn.Location, ReinforcementsGunnersRally.Location }, 10)
		Reinforcements.Reinforce(Nod, start.flamers,
			{ ReinforcementsTopSpawn.Location, ReinforcementsFlamersRally.Location }, 10)
	end)

	Trigger.AfterDelay(DateTime.Seconds(5), function()
		Reinforcements.ReinforceWithTransport(Nod, "tran.in", start.vehicles1,
			{ GunboatRight.Location, ReinforcementsHelicopter1Rally.Location },
			{ GunboatRight.Location })

		Trigger.AfterDelay(DateTime.Seconds(3), function()
			Reinforcements.ReinforceWithTransport(Nod, "tran.in", start.vehicles2,
				{ GunboatRight.Location, ReinforcementsHelicopter2Rally.Location },
				{ GunboatRight.Location })
		end)
	end)

	for _, engineer in ipairs(engineers) do
		table.insert(WinEngineers, engineer)
		PrepareNodUnit(engineer)
	end
end

WorldLoaded = function()
	Nod = Player.GetPlayer("Nod")
	GDI = Player.GetPlayer("GDI")

	Nod.Cash = 0
	GDI.Cash = 5000

	Camera.Position = waypoint26.CenterPosition

	InsertNodUnits()

	InitObjectives(Nod)
	DestroyVillage = AddPrimaryObjective(Nod, "destroy-village")
	GDIObjective = AddPrimaryObjective(GDI, "")

	-- grd3 / grd4.
	Trigger.AfterDelay(DateTime.Seconds(12), StartJeepPatrol)
	Trigger.AfterDelay(DateTime.Seconds(48), StartInfantryPatrol)

	-- grd2: GTWR (55,48) destroyed.
	Trigger.OnKilled(GuardTower3, StartTankPatrol)
	-- grd1: the two southern GTWRs were attacked.
	Trigger.OnDamaged(GuardTower1, StartCounterAttack)
	Trigger.OnDamaged(GuardTower2, StartCounterAttack)

	for _, tower in ipairs({ GuardTower1, GuardTower2, GuardTower3 }) do
		RevealTowerOnApproach(tower)
	end

	-- norc: Orca flare when the player reaches the helipad approach.
	Trigger.OnEnteredFootprint(NorcCells, function(a, id)
		if MissionFinished or NorcTriggered or a.Owner ~= Nod then
			return
		end
		NorcTriggered = true
		Trigger.RemoveFootprintTrigger(id)
		Camera.Position = GDIHpad.CenterPosition
		Actor.Create("flare", true, { Owner = Nod, Location = GDIHpad.Location })
	end)

	-- dely: reaching the helipad cancels the engineer objective.
	Trigger.OnEnteredFootprint(DelyCells, function(a, id)
		if MissionFinished or DelyTriggered or a.Owner ~= Nod then
			return
		end
		DelyTriggered = true
		Trigger.RemoveFootprintTrigger(id)
	end)

	-- Capture the GDI helipad to steal the Orca. The original HPAD is a GDI
	-- building; the port transfers the docked Orca to Nod.
	Trigger.OnCapture(GDIHpad, function()
		DelyTriggered = true
		if IsLive(GDIOrca) then
			GDIOrca.Owner = Nod
		end
		Camera.Position = GDIHpad.CenterPosition
		Actor.Create("flare", true, { Owner = Nod, Location = GDIHpad.Location })
		Media.PlaySpeechNotification(Nod, "NewOptions")
	end)

	-- win: the five tagged village houses.
	Trigger.OnAllKilled(WinTargets, function()
		WinMission()
	end)

	-- yyyy: all four engineers dead -> Lose, unless dely/capture already fired.
	Trigger.OnAllKilled(WinEngineers, function()
		if MissionFinished or DelyTriggered then
			return
		end
		LoseMission()
	end)

	-- Static garrison: Defend instead of the invented global OnDamaged hunt.
	for _, unit in ipairs(GDI.GetGroundAttackers()) do
		if IsLive(unit) and unit.HasProperty("Stance") then
			unit.Stance = "Defend"
		end
	end
end

Tick = function()
	if MissionFinished then
		return
	end

	if DateTime.GameTime > DateTime.Seconds(2) and Nod.HasNoRequiredUnits() then
		LoseMission()
	end
end
