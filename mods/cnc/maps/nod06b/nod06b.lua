--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   as published by the Free Software Foundation, either version 3 of
   the License, or (at your option) any later version. For more
   information, see COPYING.
]]

-- Nod mission 06b: Steal the Detonator (SCB06EB)
--
-- Original triggers (SCB06EB.INI; one Time tick is 6 s):
--   prod  Time 3 (18 s)  -> GDI production (Production, GoodGuy). Disabled
--         per playtest (PRODUCTION_ENABLED = false in nod06b-AI.lua); the
--         garrison stays static and defensive.
--   chn1  Attacked       -> Reinforce gdi1 (TRAN + E1 x2, E2 x3,
--         Move 0, Unload 0, then exit west over the Nod start and hunt).
--         Attached to FACT and SILO.
--   chn2  Attacked       -> Reinforce gdi6 (TRAN + E1 x2, E2 x3,
--         Move 0, Unload 0, then exit west over the Nod start and hunt).
--         Attached to WEAP.
--   atk1  Attacked       -> Create Team gdi4 (E1 x2, E2 x2, JEEP x1).
--         Per playtest the team holds on Defend instead of hunting.
--   atk2  Attacked       -> Create Team gdi5 (E1 x2, E2 x2,
--         Move 1,2,3,4,5,6,7), then Defend; no chase.
--   hunt  Player Enters  -> removed per playtest (All-to-Hunt made every GDI
--         unit chase across the map).
--   chin  Player Enters  -> Reinforce nod1 (Nod TRAN, Move 17; 12 cells).
--   dzne  Player Enters  -> DZ flare; moved to the win1 (detonator) pickup.
--   win1  Player Enters (47,27)       -> Allow Win (detonator).
--   win2  Player Enters (55-57,52-57) -> Win (evacuation).
--   lose  All Destr. (BadGuy)         -> Lose.
--
-- The original start block is on-map; the port keeps the reinforcement
-- mechanic that the previous port used, but matches the original types and
-- counts on Normal (LTNK x3, BGGY x2, BIKE x3, E1 x6, E3 x6). Easy also gets
-- one ARTY. GDI starts with
-- 3000 credits (Credits=30), Nod with 0.

-- Shared with nod06b-AI.lua: MissionFinished, InitAI, SendGDIWave.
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
		vehicle1 = { "bggy", "bggy", "bggy", "bike", "bike", "bike", "bike" },
		vehicle2 = { "ltnk", "ltnk", "ltnk", "ltnk", "arty" },
		gunner = { "e1", "e1", "e1", "e1", "e1", "e1", "e1", "e1" },
		rocket = { "e3", "e3", "e3", "e3", "e3", "e3", "e3", "e3" },
	},
	normal = {
		vehicle1 = { "bggy", "bggy", "bike", "bike", "bike" },
		vehicle2 = { "ltnk", "ltnk", "ltnk" },
		gunner = { "e1", "e1", "e1", "e1", "e1", "e1" },
		rocket = { "e3", "e3", "e3", "e3", "e3", "e3" },
	},
	hard = {
		vehicle1 = { "bggy", "bggy", "bike", "bike", "bike" },
		vehicle2 = { "ltnk", "ltnk", "ltnk" },
		gunner = { "e1", "e1", "e1", "e1", "e1", "e1" },
		rocket = { "e3", "e3", "e3", "e3", "e3", "e3" },
	},
}

local Chn1Composition = { { "e1", 2 }, { "e2", 3 } }
local Chn2Composition = { { "e1", 2 }, { "e2", 3 } }
local Atk1Composition = { { "e1", 2 }, { "e2", 2 }, { "jeep", 1 } }
local Atk2Composition = { { "e1", 2 }, { "e2", 2 } }

---@type actor[]
local Atk2Route = { waypoint1, waypoint2, waypoint3, waypoint4, waypoint5, waypoint6, waypoint7 }

local Chn1Triggered = false
local Chn2Triggered = false
local Atk1Triggered = false
local Atk2Triggered = false
local Chn1TriggerFunction
local Chn2TriggerFunction
local Atk1TriggerFunction
local Atk2TriggerFunction

local GdiEntry = CPos.New(61, 23)
-- Both transports leave to the far west, over the Nod start, and remove
-- themselves there.
local TransportExit = CPos.New(16, 20)



---@type cpos[]
local DetonatorCell = CPos.New(47, 27)

---@type cpos[]
local Win2Cells = {
	CPos.New(57, 57), CPos.New(56, 57), CPos.New(55, 57),
	CPos.New(57, 56), CPos.New(56, 56), CPos.New(55, 56),
	CPos.New(57, 55), CPos.New(56, 55), CPos.New(55, 55),
	CPos.New(57, 54), CPos.New(56, 54), CPos.New(55, 54),
	CPos.New(57, 53), CPos.New(56, 53), CPos.New(55, 53),
	CPos.New(57, 52), CPos.New(56, 52), CPos.New(55, 52),
}

---@type cpos[]
local ChinCells = {
	CPos.New(61, 52), CPos.New(60, 52), CPos.New(59, 52), CPos.New(58, 52),
	CPos.New(61, 51), CPos.New(60, 51), CPos.New(59, 51), CPos.New(58, 51),
	CPos.New(61, 50), CPos.New(60, 50), CPos.New(59, 50), CPos.New(58, 50),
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

---@param actors actor[]
---@param fn function
local function OnFirstDamage(actors, fn)
	local triggered = false
	Utils.Do(actors, function(actor)
		if not IsLive(actor) then
			return
		end
		Trigger.OnDamaged(actor, function()
			if triggered or MissionFinished then
				return
			end
			triggered = true
			fn()
		end)
	end)
end

-- Orders a single passenger that just left the transport to go hunting.
-- OnPassengerExited fires before the passenger is added to the world, so the
-- order is deferred by one tick (same pattern as deceit/deceit-AI.lua).
---@param passenger actor
local function OrderCargoUnit(passenger)
	if passenger == nil or passenger.IsDead then
		return
	end
	if passenger.HasProperty("Stance") then
		passenger.Stance = "AttackAnything"
	end
	Trigger.AfterDelay(0, function()
		if MissionFinished or not IsLive(passenger) then
			return
		end
		if passenger.HasProperty("Hunt") then
			passenger.Hunt()
		end
		IdleHunt(passenger)
	end)
end

---@param composition { [1]: string, [2]: integer }[]
local function SendTransport(composition)
	if MissionFinished then
		return
	end

	local cargo = {}
	for _, entry in ipairs(composition) do
		for _ = 1, entry[2] do
			table.insert(cargo, entry[1])
		end
	end

	-- Do not pass an actionFunc here: ReinforceWithTransport then queues the
	-- aircraft Land + UnloadCargo activities before the exit path. A custom
	-- action would queue UnloadCargo behind RemoveSelf, so the transport
	-- flew away with its cargo still aboard and the passengers never hunted.
	-- The transport lands at waypoint 0, unloads, then flies west across the
	-- Nod start and removes itself at TransportExit.
	local result = Reinforcements.ReinforceWithTransport(GDI, "tran", cargo,
		{ GdiEntry, waypoint0.Location },
		{ TransportExit })
	local transport = result[1]
	if transport == nil then
		return
	end

	Trigger.OnPassengerExited(transport, function(_, passenger)
		OrderCargoUnit(passenger)
	end)
end

Chn1TriggerFunction = function()
	if MissionFinished or Chn1Triggered then
		return
	end
	Chn1Triggered = true
	SendTransport(Chn1Composition)
end

Chn2TriggerFunction = function()
	if MissionFinished or Chn2Triggered then
		return
	end
	Chn2Triggered = true
	SendTransport(Chn2Composition)
end

Atk1TriggerFunction = function()
	if MissionFinished or Atk1Triggered then
		return
	end
	Atk1Triggered = true
	SendGDIWave(Atk1Composition, {})
end

Atk2TriggerFunction = function()
	if MissionFinished or Atk2Triggered then
		return
	end
	Atk2Triggered = true
	SendGDIWave(Atk2Composition, Atk2Route)
end

local function InsertNodUnits()
	local start = StartBlock[Difficulty] or StartBlock.normal
	Camera.Position = UnitsRallyVehicle2.CenterPosition
	Media.PlaySpeechNotification(Nod, "Reinforce")
	Utils.Do(Reinforcements.Reinforce(Nod, start.vehicle1,
		{ UnitsEntryVehicle.Location, UnitsRallyVehicle1.Location }, 1), PrepareNodUnit)
	Utils.Do(Reinforcements.Reinforce(Nod, start.vehicle2,
		{ UnitsEntryVehicle.Location, UnitsRallyVehicle2.Location }, 1), PrepareNodUnit)
	Utils.Do(Reinforcements.Reinforce(Nod, start.gunner,
		{ UnitsEntryGunner.Location, UnitsRallyGunner.Location }, 1), PrepareNodUnit)
	Utils.Do(Reinforcements.Reinforce(Nod, start.rocket,
		{ UnitsEntryRocket.Location, UnitsRallyRocket.Location }, 1), PrepareNodUnit)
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
	Actor.Create("flare", true, { Owner = Nod, Location = waypoint17.Location })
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

	-- prod: Time 3 = 18 s (handled by InitAI's firstDelay).
	-- chn1: Attacked on FACT and SILO; transport drops at waypoint 0.
	OnFirstDamage({ Chn1Actor1, Chn1Actor2 }, Chn1TriggerFunction)
	-- chn2: Attacked on WEAP.
	OnFirstDamage({ Chn2Actor1 }, Chn2TriggerFunction)
	-- atk1: Attacked on the two guard towers; no Move, Attack Units.
	OnFirstDamage({ Atk1Actor1, Atk1Actor2 }, Atk1TriggerFunction)
	-- atk2: Attacked on the two E2; route 1..7, Attack Units.
	OnFirstDamage({ Atk2Actor1, Atk2Actor2 }, Atk2TriggerFunction)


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

	Trigger.OnEnteredFootprint(ChinCells, function(a, id)
		if MissionFinished or a.Owner ~= Nod then
			return
		end
		Trigger.RemoveFootprintTrigger(id)
		Media.PlaySpeechNotification(Nod, "Reinforce")
		Reinforcements.ReinforceWithTransport(Nod, "tran", nil,
			{ CPos.New(61, 53), waypoint17.Location }, nil, nil, nil)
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
