--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   as published by the Free Software Foundation, either version 3 of
   the License, or (at your option) any later version. For more
   information, see COPYING.
]]

-- Nod mission 06c: Steal the Detonator (SCB06EC)
--
-- Original triggers (SCB06EC.INI; one Time tick is 6 s):
--   prod  Time 5 (30 s)  -> GDI production (Production, GoodGuy). Disabled
--         per playtest (PRODUCTION_ENABLED = false in nod06c-AI.lua).
--   atk1  Time 3 (18 s)  -> Create Team grd1
--         E2 x2, E3 x2, MTNK x1, Move 0,1, Guard 3, Move 2, Guard 3,
--         Move 3, Guard 3, Move 4, Guard 3, Move 5, Guard 3, Loop 0.
--   atk2  Destroyed      -> Create Team gdi3
--         E1 x2, E2 x3, JEEP x1; per playtest holds on Defend (no chase).
--   chin  Player Enters  -> Reinforce chin (Nod TRAN, Move 10; 36 cells).
--   dzon  Player Enters  -> DZ flare; moved to the win (detonator) pickup.
--   win   Player Enters (24,22)        -> Allow Win (detonator).
--   win2  Player Enters (19-20,52-55)  -> Win (evacuation).
--   NOD   All Destr. (BadGuy)          -> Lose.
--
-- SCB06EC has no capture trigger; the previous port's BuildingsToCapture /
-- OnCapture objective is a port invention and has been removed.
--
-- The original start block is on-map; the port keeps the reinforcement
-- mechanic, matching the original types and counts on Normal
-- (LTNK x3, BGGY x1, BIKE x1, E1 x4, E3 x2, E4 x4, E6 x2).

-- Shared with nod06c-AI.lua: MissionFinished, InitAI, SendGDIWave.
---@type boolean
MissionFinished = false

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

local StartBlock = {
	easy = {
		vehicle = { "ltnk", "ltnk", "ltnk", "ltnk", "bggy", "bike", "arty" },
		right = { "e1", "e1", "e1", "e1", "e1" },
		middle = { "e6", "e6", "e3", "e3", "e3" },
		left = { "e4", "e4", "e4", "e4", "e4" },
	},
	normal = {
		vehicle = { "ltnk", "ltnk", "ltnk", "bggy", "bike" },
		right = { "e1", "e1", "e1", "e1" },
		middle = { "e6", "e6", "e3", "e3" },
		left = { "e4", "e4", "e4", "e4" },
	},
	hard = {
		vehicle = { "ltnk", "ltnk", "ltnk", "bggy", "bike" },
		right = { "e1", "e1", "e1", "e1" },
		middle = { "e6", "e6", "e3", "e3" },
		left = { "e4", "e4", "e4", "e4" },
	},
}

local Grd1Composition = { { "e2", 2 }, { "e3", 2 }, { "mtnk", 1 } }
local Atk2Composition = { { "e1", 2 }, { "e2", 3 }, { "jeep", 1 } }

-- grd1 Move/Guard pairs. Guard 3 is 18 s.
---@type { [1]: actor, [2]: integer }[]
local Grd1Steps = {
	{ waypoint0, 0 },
	{ waypoint1, 18 },
	{ waypoint2, 18 },
	{ waypoint3, 18 },
	{ waypoint4, 18 },
	{ waypoint5, 18 },
}

---@type cpos[]
local DetonatorCell = CPos.New(24, 22)

---@type cpos[]
local Win2Cells = {
	CPos.New(20, 55), CPos.New(19, 55),
	CPos.New(20, 54), CPos.New(19, 54),
	CPos.New(20, 53), CPos.New(19, 53),
	CPos.New(20, 52), CPos.New(19, 52),
}


---@type cpos[]
local ChinCells = {
	CPos.New(31, 49), CPos.New(30, 49), CPos.New(29, 49), CPos.New(28, 49),
	CPos.New(27, 49), CPos.New(26, 49), CPos.New(25, 49), CPos.New(24, 49),
	CPos.New(23, 49), CPos.New(22, 49), CPos.New(21, 49), CPos.New(20, 49),
	CPos.New(31, 48), CPos.New(30, 48), CPos.New(29, 48), CPos.New(28, 48),
	CPos.New(27, 48), CPos.New(26, 48), CPos.New(25, 48), CPos.New(24, 48),
	CPos.New(23, 48), CPos.New(22, 48), CPos.New(21, 48), CPos.New(20, 48),
	CPos.New(31, 47), CPos.New(30, 47), CPos.New(29, 47), CPos.New(28, 47),
	CPos.New(27, 47), CPos.New(26, 47), CPos.New(25, 47), CPos.New(24, 47),
	CPos.New(23, 47), CPos.New(22, 47), CPos.New(21, 47), CPos.New(20, 47),
}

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

---@param composition { [1]: string, [2]: integer }[]
---@return actor[]
local function Recruit(composition)
	local team = {}
	for _, entry in ipairs(composition) do
		local taken = Utils.Take(entry[2], GDI.GetActorsByType(entry[1]))
		for _, unit in ipairs(taken) do
			table.insert(team, unit)
		end
	end
	return team
end

-- grd1: Move/Guard sequence with Loop 0 (restart at the first waypoint).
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

---@type boolean
local Atk2Triggered = false

local Atk1TriggerFunction
local Atk2TriggerFunction

-- atk1: Time 3 = 18 s; grd1 is created from the existing GDI army.
Atk1TriggerFunction = function()
	if MissionFinished then
		return
	end
	PatrolStep(Recruit(Grd1Composition), Grd1Steps, 1)
end

-- atk2: Destroyed on the fight-tagged base defenders; the first loss fires the
-- gdi3 counterattack once.
Atk2TriggerFunction = function()
	if MissionFinished or Atk2Triggered then
		return
	end
	Atk2Triggered = true
	SendGDIWave(Atk2Composition, {})
end

local function InsertNodUnits()
	local start = StartBlock[Difficulty] or StartBlock.normal
	Camera.Position = UnitsRallyRight.CenterPosition
	Media.PlaySpeechNotification(Nod, "Reinforce")
	Utils.Do(Reinforcements.Reinforce(Nod, start.vehicle,
		{ UnitsEntryMiddle.Location, UnitsRallyMiddle.Location }, 1), PrepareNodUnit)
	Utils.Do(Reinforcements.Reinforce(Nod, start.middle,
		{ UnitsEntryMiddle.Location, UnitsRallyMiddle.Location }, 1), PrepareNodUnit)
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
	Actor.Create("flare", true, { Owner = Nod, Location = waypoint10.Location })
end

WorldLoaded = function()
	Nod = Player.GetPlayer("Nod")
	GDI = Player.GetPlayer("GDI")

	Nod.Cash = 0
	GDI.Cash = 3000

	InitObjectives(Nod)
	StealDetonator = AddPrimaryObjective(Nod, "steal-nuclear-detonator")
	GDIObjective = AddPrimaryObjective(GDI, "")

	InsertNodUnits()

	-- prod is Time 5: production starts at 30 s (handled by InitAI).
	-- atk1 is Time 3: grd1 patrol starts at 18 s.
	Trigger.AfterDelay(DateTime.Seconds(18), Atk1TriggerFunction)

	Utils.Do({ Atk2Actor1, Atk2Actor2, Atk2Actor3, Atk2Actor4, Atk2Actor5, Atk2Actor6 }, function(actor)
		if not IsLive(actor) then
			return
		end
		Trigger.OnKilled(actor, Atk2TriggerFunction)
	end)

	Trigger.OnEnteredFootprint(ChinCells, function(a, id)
		if MissionFinished or a.Owner ~= Nod then
			return
		end
		Trigger.RemoveFootprintTrigger(id)
		Media.PlaySpeechNotification(Nod, "Reinforce")
		Reinforcements.ReinforceWithTransport(Nod, "tran", nil,
			{ ChnEntry.Location, waypoint10.Location }, nil, nil, nil)
	end)

	Trigger.OnRemovedFromWorld(Detonator, CrateTouched)
	Trigger.OnEnteredFootprint({ DetonatorCell }, function(a, id)
		if MissionFinished or a.Owner ~= Nod or not IsLive(Detonator) then
			return
		end
		Trigger.RemoveFootprintTrigger(id)
		CrateTouched(a)
	end)

	Trigger.OnEnteredFootprint(Win2Cells, function(a, id)
		if MissionFinished or a.Owner ~= Nod or a ~= DetonatorCarrier
			or EvacuateObjective == nil then
			return
		end
		Trigger.RemoveFootprintTrigger(id)
		Nod.MarkCompletedObjective(EvacuateObjective)
		MissionFinished = true
	end)

	Utils.Do(GDI.GetActorsByType("gtwr"), RevealTowerOnApproach)

	InitAI()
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
		GDI.MarkCompletedObjective(GDIObjective)
	end
end
