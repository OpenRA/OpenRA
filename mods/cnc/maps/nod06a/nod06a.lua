--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   as published by the Free Software Foundation, either version 3 of
   the License, or (at your option) any later version. For more
   information, see COPYING.
]]

-- Nod mission 06a: Steal the Detonator (SCB06EA)
--
-- Original triggers (SCB06EA.INI; one Time tick is 6 s):
--   grd1  Time 3 (18 s)   -> Create Team gdi3
--         MTNK x2, Move 1, Guard 1, Move 3, Guard 1, Move 7, Guard 1,
--         Move 8, Guard 1, Move 9, Guard 1, Move 10, Loop 1.
--   grd2  Discovered      -> Create Team gdi4
--         E1 x2, E2 x1, JEEP x1, Move 4,10,9,11,9,10 (no loop).
--   atk1  Attacked        -> Create Team gdi5
--         E1 x3, E2 x3, Move 0,1,4, Attack Units.
--   atk2  Attacked        -> Create Team gdi6
--         MTNK x1, JEEP x1, Move 2,3, Attack Units.
--   atk3  Attacked (V25)  -> Reinforce a10s (A10 x1, one airplane).
--   chn1  Destroyed       -> Reinforce gdi1 (TRAN + E1 x5, Move 5,
--         Unload 5, Attack Units).
--   chn2  Destroyed       -> Reinforce gdi2 (TRAN + E2 x5, Move 6,
--         Unload 6, Attack Units).
--   chn3  Player Enters   -> Reinforce nod1 (Nod TRAN, Move 17).
--   dzne  Player Enters   -> DZ flare at waypoint 17.
--   win   Player Enters (59,43)          -> Allow Win (detonator).
--   win2  Player Enters (52-54,55-58)    -> Win (evacuation).
--   lose  All Destr. (BadGuy)            -> Lose.
--   gdi   All Destr. Win (GoodGuy) is not a Nod win path; the mission is
--         decided by the detonator/evacuation objectives.
--
-- The original start block is on-map; the port keeps the existing two-entry
-- reinforcement mechanic but matches the original types and counts on Normal.

---@type player
local Nod
---@type player
local GDI

---@type integer
local StealDetonator
---@type integer
local EvacuateObjective
---@type integer
local GDIObjective

local AI = CampaignAI

---@type table
local RecruitBase

-- Hard-only GDI reinforcements, spread along the Nod route instead of inside
-- the base: west approach, village exit, centre, south route, tower approach.
---@type { [1]: string, [2]: integer, [3]: integer }[]
local HardDefenders = {
	{ "e1", 19, 31 },
	{ "e1", 38, 52 },
	{ "e2", 39, 28 },
	{ "e2", 42, 52 },
	{ "e3", 20, 33 },
	{ "e3", 38, 51 },
	{ "mtnk", 31, 41 },
}

---@type integer
local DiversionObjective
---@type boolean
local MissionFinished = false
---@type boolean
local DiversionTriggered = false
---@type boolean
local Grd1Started = false
---@type boolean
local Grd2Triggered = false
---@type boolean
local Atk1Triggered = false
---@type boolean
local Atk2Triggered = false
---@type boolean
local Atk3Triggered = false
---@type boolean
local Chn1Triggered = false
---@type boolean
local Chn2Triggered = false

---@type table<integer, boolean>
local HandledByTeams = {}

-- Original start block, split along the two entry/rally pairs:
--   west: LTNK 19,18 / 21,18, BGGY 20,18, E1 19,19 x4, E3 21,19 x4
--   east: LTNK 26,18, BIKE 27,18, E1 26,19 x2, E3 27,19 x2
local StartBlock = {
	easy = {
		-- Normal plus the playtest Easy bonus:
		-- left +1 LTNK, +2 E1, +2 E3; right +1 BIKE, +2 E1, +2 E3.
		left = { "ltnk", "ltnk", "ltnk", "bggy", "e1", "e1", "e1", "e1", "e1", "e1", "e3", "e3", "e3", "e3", "e3", "e3" },
		right = { "ltnk", "bike", "bike", "e1", "e1", "e1", "e1", "e3", "e3", "e3", "e3" },
	},
	normal = {
		left = { "ltnk", "ltnk", "bggy", "e1", "e1", "e1", "e1", "e3", "e3", "e3", "e3" },
		right = { "ltnk", "bike", "e1", "e1", "e3", "e3" },
	},
	hard = {
		left = { "ltnk", "ltnk", "bggy", "e1", "e1", "e1", "e1", "e3", "e3", "e3", "e3" },
		right = { "ltnk", "bike", "e1", "e1", "e3", "e3" },
	},
}

---@type { [1]: string, [2]: integer }[]
local Grd2Composition = { { "e1", 2 }, { "e2", 1 }, { "jeep", 1 } }
---@type { [1]: string, [2]: integer }[]
local Atk1Composition = { { "e1", 3 }, { "e2", 3 } }
---@type { [1]: string, [2]: integer }[]
local Atk2Composition = { { "mtnk", 1 }, { "jeep", 1 } }

---@type actor[]
local Grd2Route = { waypoint4, waypoint10, waypoint9, waypoint11, waypoint9, waypoint10 }
---@type actor[]
local Atk1Route = { waypoint0, waypoint1, waypoint4 }
---@type actor[]
local Atk2Route = { waypoint2, waypoint3 }

-- grd1: Move/Guard pairs of the original gdi3 team. Guard 1 is 6 s.
---@type { [1]: actor, [2]: integer }[]
local Grd1Steps = {
	{ waypoint1, 6 },
	{ waypoint3, 6 },
	{ waypoint7, 6 },
	{ waypoint8, 6 },
	{ waypoint9, 6 },
	{ waypoint10, 0 },
}

---@type cpos[]
local Chn3Cells = {
	CPos.New(49, 58), CPos.New(48, 58), CPos.New(49, 57), CPos.New(48, 57),
	CPos.New(49, 56), CPos.New(48, 56), CPos.New(49, 55), CPos.New(48, 55),
}

-- Diversion zone: the cells directly around the two guard towers
-- (48,43) and (51,46). It is deliberately tight so only a unit actually sent
-- to the towers completes the secondary objective.
---@type cpos[]
local DiversionCells = {
	CPos.New(47, 42), CPos.New(48, 42), CPos.New(49, 42),
	CPos.New(47, 43), CPos.New(48, 43), CPos.New(49, 43),
	CPos.New(47, 44), CPos.New(48, 44), CPos.New(49, 44),
	CPos.New(50, 45), CPos.New(51, 45), CPos.New(52, 45),
	CPos.New(50, 46), CPos.New(51, 46), CPos.New(52, 46),
	CPos.New(50, 47), CPos.New(51, 47), CPos.New(52, 47),
}


local DetonatorCell = CPos.New(59, 43)

---@type cpos[]
local EvacuationCells = {
	CPos.New(54, 58), CPos.New(53, 58), CPos.New(52, 58),
	CPos.New(54, 57), CPos.New(53, 57), CPos.New(52, 57),
	CPos.New(54, 56), CPos.New(53, 56), CPos.New(52, 56),
	CPos.New(54, 55), CPos.New(53, 55), CPos.New(52, 55),
}

-- GDI reinforcements enter from the GoodGuy home edge (North).
local GdiEntry = CPos.New(38, 17)
local GdiExit = CPos.New(38, 17)

---@param actor actor
---@return boolean
local function IsLive(actor)
	return actor ~= nil and not actor.IsDead and actor.IsInWorld
end

---@param actor actor
local function PrepareNodUnit(actor)
	if actor.HasProperty("Stance") then
		actor.Stance = "Defend"
	end
end

-- Guard towers reveal themselves (2.5-cell enemy shroud, as in nod11a/nod11b)
-- when a Nod mobile unit approaches within 9 cells.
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

-- Create Team: draw the units nearest the team's first waypoint, as the
-- original team script does. This is what pulls the base garrison out when
-- the guard towers or their tagged E1 are attacked.
---@param composition { [1]: string, [2]: integer }[]
---@param routeStart actor?
---@return actor[]
local function Recruit(composition, routeStart)
	local team = AI.FormTeam(RecruitBase, nil, composition, { routeStart = routeStart and routeStart.Location })
	return team or {}
end

---@param team actor[]
---@param route actor[]
local function MoveRoute(team, route)
	Utils.Do(team, function(unit)
		if not IsLive(unit) then
			return
		end
		if unit.HasProperty("Stance") then
			unit.Stance = "Defend"
		end
		Utils.Do(route, function(point)
			unit.Move(point.Location)
		end)
	end)
end

---@param team actor[]
---@param route actor[]
local function MoveAndAttack(team, route)
	Utils.Do(team, function(unit)
		if not IsLive(unit) then
			return
		end
		if unit.HasProperty("Stance") then
			unit.Stance = "Defend"
		end
		Utils.Do(route, function(point)
			unit.AttackMove(point.Location)
		end)
	end)
end

-- grd1 keeps the original Move/Guard sequence and Loop 1 (restart at the
-- first waypoint). Plain Move plus Defend, as the original team script does.
---@param team actor[]
---@param steps { [1]: actor, [2]: integer }[]
---@param index integer
local function PatrolStep(team, steps, index)
	if MissionFinished then
		return
	end

	local live = {}
	for _, unit in ipairs(team) do
		if IsLive(unit) then
			table.insert(live, unit)
		end
	end
	if #live == 0 then
		return
	end

	local entry = steps[index]
	for _, unit in ipairs(live) do
		if unit.HasProperty("Stance") then
			unit.Stance = "Defend"
		end
		if unit.HasProperty("Move") then
			unit.Move(entry[1].Location)
		end
	end

	local nextIndex = index % #steps + 1
	Trigger.AfterDelay(DateTime.Seconds(entry[2]), function()
		PatrolStep(team, steps, nextIndex)
	end)
end

local Grd1TriggerFunction
local Grd2TriggerFunction
local DiversionTriggerFunction
local Atk1TriggerFunction
local Atk2TriggerFunction
local Atk3TriggerFunction

Grd1TriggerFunction = function()
	if MissionFinished or Grd1Started then
		return
	end
	Grd1Started = true
	PatrolStep(Recruit({ { "mtnk", 2 } }, Grd1Steps[1][1]), Grd1Steps, 1)
end

Grd2TriggerFunction = function()
	if MissionFinished or Grd2Triggered then
		return
	end
	Grd2Triggered = true
	MoveRoute(Recruit(Grd2Composition, Grd2Route[1]), Grd2Route)
end

---@param unit actor
---@return boolean
local function IsGDIBaseDefender(unit)
	if unit.Owner ~= GDI or not IsLive(unit) then
		return false
	end
	local loc = unit.Location
	return loc.X >= 48 and loc.X <= 61 and loc.Y >= 30 and loc.Y <= 48
end

-- The player-requested diversion: once the guard towers are engaged (or a Nod
-- unit reaches the tower zone), the whole GDI base garrison is ordered to the
-- original tower waypoints, so the base itself is empty for the second group.
DiversionTriggerFunction = function()
	if MissionFinished or DiversionTriggered then
		return
	end
	DiversionTriggered = true

	if DiversionObjective ~= nil then
		Nod.MarkCompletedObjective(DiversionObjective)
	end

	for _, unit in ipairs(GDI.GetGroundAttackers()) do
		if IsGDIBaseDefender(unit) and not HandledByTeams[unit.ActorID] then
			if unit.HasProperty("Stance") then
				unit.Stance = "Defend"
			end
			if unit.HasProperty("Move") then
				unit.Move(waypoint1.Location)
				unit.Move(waypoint4.Location)
			end
		end
	end
end

---@param team actor[]
local function MarkHandled(team)
	for _, unit in ipairs(team) do
		HandledByTeams[unit.ActorID] = true
	end
end

Atk1TriggerFunction = function()
	if MissionFinished or Atk1Triggered then
		return
	end
	Atk1Triggered = true
	local team = Recruit(Atk1Composition, Atk1Route[1])
	MarkHandled(team)
	MoveAndAttack(team, Atk1Route)
end

Atk2TriggerFunction = function()
	if MissionFinished or Atk2Triggered then
		return
	end
	Atk2Triggered = true
	local team = Recruit(Atk2Composition, Atk2Route[1])
	MarkHandled(team)
	MoveAndAttack(team, Atk2Route)
end

-- 06a village (V20-V36) occupies roughly (34-45,17-24). Exclude a small
-- margin so the A10 response never bombs the village it is supposed to defend.
local VillageMinX, VillageMaxX = 32, 47
local VillageMinY, VillageMaxY = 15, 26

---@param location cpos
---@return boolean
local function IsInsideVillage(location)
	return location.X >= VillageMinX and location.X <= VillageMaxX
		and location.Y >= VillageMinY and location.Y <= VillageMaxY
end

---@param attacker actor|nil
---@return wpos|nil
local function NodAirstrikeTarget(attacker)
	local origin = Atk3Activator
	if attacker ~= nil and IsLive(attacker) and attacker.HasProperty("Location") then
		origin = attacker
	end

	local best
	local bestDistance
	for _, unit in ipairs(Nod.GetGroundAttackers()) do
		if IsLive(unit) and unit.HasProperty("Location") and not IsInsideVillage(unit.Location) then
			local dx = unit.Location.X - origin.Location.X
			local dy = unit.Location.Y - origin.Location.Y
			local distance = dx * dx + dy * dy
			if best == nil or distance < bestDistance then
				best = unit
				bestDistance = distance
			end
		end
	end

	if best == nil then
		return nil
	end

	return best.CenterPosition
end

-- atk3: Reinforce a10s (A10 x1). TargetAirstrike is the engine path that makes
-- the bomber actually attack; SquadSize: 1 in rules.yaml keeps it one plane.
---@param _ any
---@param attacker actor
Atk3TriggerFunction = function(_, attacker)
	if MissionFinished or Atk3Triggered then
		return
	end
	Atk3Triggered = true

	if not IsLive(CommCenter) or CommCenter.Owner ~= GDI
		or not CommCenter.HasProperty("TargetAirstrike") then
		return
	end

	local target = NodAirstrikeTarget(attacker)
	if target == nil then
		return
	end
	CommCenter.TargetAirstrike(target, Angle.NorthEast + Angle.New(16))
end

---@param cargo actor[]
local function SendCargo(cargo)
	Trigger.AfterDelay(DateTime.Seconds(2), function()
		if MissionFinished then
			return
		end
		Utils.Do(cargo, function(unit)
			if IsLive(unit) then
				if unit.HasProperty("Stance") then
					unit.Stance = "AttackAnything"
				end
				IdleHunt(unit)
			end
		end)
	end)
end

---@param cargoTypes string[]
---@param unload actor
local function SendChnTransport(cargoTypes, unload)
	local deployed = Reinforcements.ReinforceWithTransport(GDI, "tran", cargoTypes,
		{ GdiEntry, unload.Location }, { GdiExit }, nil, nil)
	if deployed == nil then
		return
	end
	SendCargo(deployed[2])
end

local function InsertNodUnits()
	local start = StartBlock[Difficulty] or StartBlock.normal
	Camera.Position = UnitsRallyRight.CenterPosition
	Media.PlaySpeechNotification(Nod, "Reinforce")
	Utils.Do(Reinforcements.Reinforce(Nod, start.left,
		{ UnitsEntryLeft.Location, UnitsRallyLeft.Location }, 1), PrepareNodUnit)
	Utils.Do(Reinforcements.Reinforce(Nod, start.right,
		{ UnitsEntryRight.Location, UnitsRallyRight.Location }, 1), PrepareNodUnit)
end

-- The primary objective is completed only when a Nod unit touches the
-- detonator crate at the original cell (not merely by entering a nearby cell).
-- Issue #8346: the unit that picks up the detonator is the only one allowed to
-- reach the evacuation cells; it is marked with a decoration while carrying.
local CrateTouchedDone = false
---@type actor|nil
local DetonatorCarrier = nil

local function CarrierLost()
	if MissionFinished then
		return
	end

	MissionFinished = true
	Nod.MarkFailedObjective(StealDetonator)
	if EvacuateObjective ~= nil then
		Nod.MarkFailedObjective(EvacuateObjective)
	end
	if DiversionObjective ~= nil and not Nod.IsObjectiveCompleted(DiversionObjective) then
		Nod.MarkFailedObjective(DiversionObjective)
	end
	GDI.MarkCompletedObjective(GDIObjective)
end

---@param actor actor|nil
---@return actor|nil
local function FindDetonatorCarrier(actor)
	if actor ~= nil and actor.Owner == Nod and IsLive(actor)
		and actor.HasProperty("Location") and not actor.HasProperty("Land") then
		return actor
	end

	for _, candidate in ipairs(Nod.GetActors()) do
		if IsLive(candidate) and candidate.HasProperty("Location")
			and not candidate.HasProperty("Land")
			and candidate.Location.X == DetonatorCell.X
			and candidate.Location.Y == DetonatorCell.Y then
			return candidate
		end
	end

	return nil
end

---@param actor actor|nil
local function CrateTouched(actor)
	if MissionFinished or CrateTouchedDone then
		return
	end

	local carrier = FindDetonatorCarrier(actor)
	if carrier == nil then
		return
	end

	CrateTouchedDone = true
	DetonatorCarrier = carrier
	carrier.GrantCondition("detonator-carrier")
	carrier.GrantCondition("detonator-pickup", DateTime.Seconds(5))
	carrier.Flash(HSLColor.FromHex("FFD700"), 3, 4, 0)
	Trigger.OnKilled(carrier, CarrierLost)
	if IsLive(Detonator) then
		Detonator.Destroy()
	end

	if EvacuateObjective == nil then
		EvacuateObjective = AddPrimaryObjective(Nod, "move-to-evacuation-point")
	end
	Nod.MarkCompletedObjective(StealDetonator)
	Actor.Create("flare", true, { Owner = Nod, Location = waypoint17.Location })
end

WorldLoaded = function()
	Nod = Player.GetPlayer("Nod")
	GDI = Player.GetPlayer("GDI")

	Nod.Cash = 0
	GDI.Cash = 0
	RecruitBase = { player = GDI }

	if Difficulty == "hard" then
		Utils.Do(HardDefenders, function(entry)
			local unit = Actor.Create(entry[1], true, { Owner = GDI, Location = CPos.New(entry[2], entry[3]) })
			if unit ~= nil and unit.HasProperty("Stance") then
				unit.Stance = "Defend"
			end
		end)
	end

	-- GDI is a campaign AI player, so its units default to InitialStanceAI
	-- (AttackAnything) and chase. Keep the map garrison on Defend; only the
	-- original attack triggers may switch individual teams to hunt.
	Utils.Do(GDI.GetGroundAttackers(), function(unit)
		if unit.HasProperty("Stance") then
			unit.Stance = "Defend"
		end
	end)

	InitObjectives(Nod)
	StealDetonator = AddPrimaryObjective(Nod, "steal-nuclear-detonator")
	DiversionObjective = AddSecondaryObjective(Nod, "create-diversion")
	GDIObjective = AddPrimaryObjective(GDI, "")

	Utils.Do(GDI.GetActorsByType("gtwr"), RevealTowerOnApproach)

	InsertNodUnits()

	-- grd1: Time 3 = 18 s.
	Trigger.AfterDelay(DateTime.Seconds(18), Grd1TriggerFunction)

	Utils.Do({ Guard1, Guard2, Guard3 }, function(actor)
		Trigger.OnDiscovered(actor, function(_, discoverer)
			if discoverer == Nod then
				Grd2TriggerFunction()
			end
		end)
	end)

	Utils.Do({ Atk1Activator1, Atk1Activator2 }, function(actor)
		Trigger.OnDamaged(actor, Atk1TriggerFunction)
	end)
	Utils.Do({ Atk2Activator1, Atk2Activator2 }, function(actor)
		Trigger.OnDamaged(actor, Atk2TriggerFunction)
	end)
	Trigger.OnDamaged(Atk3Activator, Atk3TriggerFunction)

	-- create-diversion: deliberate tower engagement (damaging a GTWR) or a unit
	-- physically reaching the tower zone. Attacking the roaming tagged E1 does
	-- not complete it.
	Trigger.OnDamaged(Atk1Activator1, DiversionTriggerFunction)
	Trigger.OnDamaged(Atk2Activator1, DiversionTriggerFunction)

	Trigger.OnEnteredFootprint(DiversionCells, function(a, id)
		if MissionFinished or a.Owner ~= Nod then
			return
		end
		Trigger.RemoveFootprintTrigger(id)
		DiversionTriggerFunction()
	end)

	-- chn1/chn2: Destroyed on the tagged village houses. The original trigger
	-- is volatile, so the first destroyed house fires it once.
	Utils.Do({ Chn1Activator1, Chn1Activator2, Chn1Activator3, Chn1Activator4, Chn1Activator5 },
		function(actor)
			Trigger.OnKilled(actor, function()
				if MissionFinished or Chn1Triggered then
					return
				end
				Chn1Triggered = true
				SendChnTransport({ "e1", "e1", "e1", "e1", "e1" }, waypoint5)
			end)
		end)
	Utils.Do({ Chn2Activator1, Chn2Activator2, Chn2Activator3 }, function(actor)
		Trigger.OnKilled(actor, function()
			if MissionFinished or Chn2Triggered then
				return
			end
			Chn2Triggered = true
			SendChnTransport({ "e2", "e2", "e2", "e2", "e2" }, waypoint6)
		end)
	end)

	-- chn3: the Nod extraction chopper. It enters from the BadGuy edge (East)
	-- and lands at waypoint 17 as the evacuation marker. It is deliberately not
	-- a required unit (TRAN has -MustBeDestroyed), so it neither blocks a loss
	-- nor acts as a hidden 60-second mission timer.
	Trigger.OnEnteredFootprint(Chn3Cells, function(a, id)
		if MissionFinished or a.Owner ~= Nod then
			return
		end
		Trigger.RemoveFootprintTrigger(id)
		Media.PlaySpeechNotification(Nod, "Reinforce")
		Reinforcements.ReinforceWithTransport(Nod, "tran", nil,
			{ CPos.New(61, 57), waypoint17.Location }, nil, nil, nil)
	end)

	-- win: detonator cell -> allow win and open the evacuation objective.
	Trigger.OnRemovedFromWorld(Detonator, CrateTouched)
	Trigger.OnEnteredFootprint({ DetonatorCell }, function(a, id)
		if MissionFinished or a.Owner ~= Nod or not IsLive(Detonator) then
			return
		end
		Trigger.RemoveFootprintTrigger(id)
		CrateTouched(a)
	end)

	-- win2: only the unit that picked up the detonator may evacuate.
	Trigger.OnEnteredFootprint(EvacuationCells, function(a, id)
		if MissionFinished or a.Owner ~= Nod or a ~= DetonatorCarrier
			or EvacuateObjective == nil then
			return
		end
		Trigger.RemoveFootprintTrigger(id)
		Nod.MarkCompletedObjective(EvacuateObjective)
		MissionFinished = true
	end)
end

Tick = function()
	if MissionFinished then
		return
	end

	if DateTime.GameTime > DateTime.Seconds(2) and Nod.HasNoRequiredUnits() then
		MissionFinished = true
		Nod.MarkFailedObjective(StealDetonator)
		if EvacuateObjective ~= nil then
			Nod.MarkFailedObjective(EvacuateObjective)
		end
		if DiversionObjective ~= nil and not Nod.IsObjectiveCompleted(DiversionObjective) then
			Nod.MarkFailedObjective(DiversionObjective)
		end
		GDI.MarkCompletedObjective(GDIObjective)
	end
end
