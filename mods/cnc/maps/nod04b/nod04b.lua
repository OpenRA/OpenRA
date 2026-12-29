--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   as published by the Free Software Foundation, either version 3 of
   the License, or (at your option) any later version. For more
   information, see COPYING.
]]

---@type player
local Nod
---@type player
local GDI

---@type integer
local KillGDI
---@type integer
local ProtectCivilians

---@type boolean
local MissionFinished = false
---@type boolean
local Atk5Triggered = false
---@type boolean
local CancelledXxxx = false
---@type boolean
local CancelledYyyy = false
---@type boolean
local CancelledZzzz = false

-- Original SCB04EB: Nod start force is BIKE x3, BGGY x5, E1 x6, E3 x6.
---@type string[]
local NodUnitsBuggy = { "bggy", "bggy", "bggy", "bggy", "bggy" }
---@type string[]
local NodUnitsBikes = { "bike", "bike", "bike" }
---@type string[]
local NodUnitsGunner = { "e1", "e1", "e1", "e1", "e1", "e1" }
---@type string[]
local NodUnitsRocket = { "e3", "e3", "e3", "e3", "e3", "e3" }

-- Reinforce teams (new units).
---@type string[]
local Atk6Cargo = { "c1", "c2", "c3" }
---@type string[]
local Atk5Cargo = { "e1", "e1", "e2", "e2" }
---@type string[]
local Atk1Units = { "e1", "e1" }
---@type string[]
local Atk4Units = { "e1", "e1", "e2" }

-- Create Team compositions (existing units).
---@type string[]
local Atk3Composition = { "e1", "e1", "e1", "e2", "e2", "mtnk" }
---@type string[]
local Atk2Composition = { "jeep" }
---@type string[]
local Atk4Composition = { "e1", "e1", "e2" }
---@type string[]
local GcivComposition = { "e1", "e1", "c1", "c2", "c3", "c4" }

---@type cpos[]
local Atk2Cells = {
	CPos.New(41, 22), CPos.New(40, 22), CPos.New(39, 22),
	CPos.New(41, 21), CPos.New(40, 21), CPos.New(39, 21),
}
---@type cpos[]
local Atk3Cells = {
	CPos.New(18, 18), CPos.New(17, 18), CPos.New(16, 18), CPos.New(15, 18),
	CPos.New(14, 18), CPos.New(13, 18), CPos.New(12, 18), CPos.New(11, 18),
	CPos.New(24, 17), CPos.New(23, 17), CPos.New(22, 17), CPos.New(21, 17),
	CPos.New(20, 17), CPos.New(19, 17),
	CPos.New(17, 17), CPos.New(16, 17), CPos.New(15, 17), CPos.New(14, 17),
	CPos.New(13, 17), CPos.New(12, 17), CPos.New(11, 17),
}
---@type cpos[]
local Atk4Cells = {
	CPos.New(29, 28), CPos.New(28, 28), CPos.New(29, 27), CPos.New(28, 27),
	CPos.New(29, 26), CPos.New(28, 26), CPos.New(29, 25), CPos.New(28, 25),
	CPos.New(29, 24), CPos.New(28, 24), CPos.New(29, 23), CPos.New(28, 23),
	CPos.New(29, 22), CPos.New(28, 22),
}
---@type cpos[]
local GcivCells = {
	CPos.New(51, 17), CPos.New(50, 17), CPos.New(49, 17), CPos.New(48, 17),
	CPos.New(47, 17), CPos.New(46, 17), CPos.New(45, 17), CPos.New(44, 17),
	CPos.New(43, 17), CPos.New(42, 17), CPos.New(41, 17), CPos.New(40, 17),
	CPos.New(39, 17), CPos.New(38, 17), CPos.New(37, 17), CPos.New(36, 17),
	CPos.New(35, 17),
	CPos.New(52, 16), CPos.New(51, 16), CPos.New(50, 16), CPos.New(49, 16),
	CPos.New(48, 16), CPos.New(47, 16), CPos.New(46, 16), CPos.New(45, 16),
	CPos.New(44, 16), CPos.New(43, 16), CPos.New(42, 16), CPos.New(41, 16),
	CPos.New(40, 16), CPos.New(39, 16), CPos.New(38, 16), CPos.New(37, 16),
	CPos.New(36, 16), CPos.New(35, 16),
}
---@type cpos[]
local DelxCells = {
	CPos.New(42, 20), CPos.New(41, 20), CPos.New(40, 20), CPos.New(39, 20), CPos.New(38, 20),
}
---@type cpos[]
local DelyCells = {
	CPos.New(31, 28), CPos.New(30, 28), CPos.New(31, 27), CPos.New(30, 27),
	CPos.New(31, 26), CPos.New(30, 26), CPos.New(31, 25), CPos.New(30, 25),
	CPos.New(31, 24), CPos.New(30, 24),
}
---@type cpos[]
local DelzCells = {
	CPos.New(18, 20), CPos.New(17, 20), CPos.New(16, 20), CPos.New(15, 20),
	CPos.New(14, 20), CPos.New(13, 20), CPos.New(12, 20), CPos.New(11, 20),
	CPos.New(25, 19), CPos.New(24, 19), CPos.New(23, 19), CPos.New(22, 19),
	CPos.New(21, 19), CPos.New(20, 19), CPos.New(19, 19), CPos.New(18, 19),
	CPos.New(17, 19), CPos.New(16, 19), CPos.New(15, 19), CPos.New(14, 19),
	CPos.New(13, 19), CPos.New(12, 19), CPos.New(11, 19),
	CPos.New(25, 18), CPos.New(24, 18), CPos.New(23, 18), CPos.New(22, 18),
	CPos.New(21, 18), CPos.New(20, 18), CPos.New(19, 18),
}

-- win is attached to twelve GoodGuy civilians; GDICiv1 (C9 at 20,12) has neither
-- win nor lose in SCB04EB. lose is attached to all nine BadGuy civilians.
---@type actor[]
local GDICivilians = {
	GDICiv2, GDICiv3, GDICiv4, GDICiv5, GDICiv6, GDICiv7,
	GDICiv8, GDICiv9, GDICiv10, GDICiv11, GDICiv12, GDICiv13,
}
---@type actor[]
local NodCivilians = {
	NodCiv1, NodCiv2, NodCiv3, NodCiv4, NodCiv5,
	NodCiv6, NodCiv7, NodCiv8, NodCiv9,
}

-- atk6 is attached to the V33 at (48,34) and the V32 at (46,37) in SCB04EB.
---@type actor[]
local Atk6Activators = { Civilian1, Actor39 }
-- atk5 is attached to the three Area Guard soldiers.
---@type actor[]
local Atk5Activators = { Soldier1, Soldier2, Soldier3 }
-- Original Hunt units (missions 045 and 025) roam; everything else holds.
---@type actor[]
local HuntUnits = { Gciv2, Actor107 }

---@type actor[]
local Atk1Route = {
	waypoint0, waypoint1, waypoint2, waypoint3, waypoint4, waypoint5, waypoint6,
}
---@type actor[]
local Atk5Route = { waypoint0, waypoint9 }
---@type actor[]
local Atk3Route = { waypoint0 }
---@type actor[]
local Atk2Route = { waypoint6 }
---@type actor[]
local Atk4Route = { waypoint0, waypoint9 }
---@type actor[]
local GcivRoute = {
	waypoint0, waypoint1, waypoint2, waypoint3, waypoint4, waypoint7, waypoint8, waypoint7,
}
---@type actor[]
local Atk6Route = { waypoint0, waypoint1, waypoint2, waypoint3, waypoint4, waypoint7 }
---@type actor[]
local Atk6HuntRoute = { waypoint8, waypoint7 }

---@type table<string, {timeScale: number, sizeDelta: integer}>
local DifficultySettings = {
	easy = { timeScale = 1.5, sizeDelta = -1 },
	normal = { timeScale = 1.0, sizeDelta = 0 },
	hard = { timeScale = 0.75, sizeDelta = 0 },
}
---@type {timeScale: number, sizeDelta: integer}
local Settings = DifficultySettings[Difficulty] or DifficultySettings.normal

---@param seconds integer
---@return integer
local function ScaledTime(seconds)
	return math.floor(seconds * Settings.timeScale + 0.5)
end

---@param units string[]
---@param delta integer
---@return string[]
local function ScaleComposition(units, delta)
	if delta == 0 then
		return units
	end

	local counts = {}
	local order = {}
	for _, kind in ipairs(units) do
		if counts[kind] == nil then
			counts[kind] = 0
			table.insert(order, kind)
		end

		counts[kind] = counts[kind] + 1
	end

	local scaled = {}
	for _, kind in ipairs(order) do
		for _ = 1, math.max(1, counts[kind] + delta) do
			table.insert(scaled, kind)
		end
	end

	return scaled
end

---@param composition string[]
---@param route actor[]
---@return actor[]
local function RecruitTeam(composition, route)
	if MissionFinished then
		return {}
	end

	local available = {}
	local chosen = {}
	for _, kind in ipairs(composition) do
		if available[kind] == nil then
			available[kind] = GDI.GetActorsByType(kind)
		end

		local unit = table.remove(available[kind], 1)
		if unit ~= nil and not unit.IsDead then
			table.insert(chosen, unit)
		end
	end

	if #chosen == 0 then
		return chosen
	end

	Utils.Do(chosen, function(unit)
		if unit.HasProperty("Stance") then
			unit.Stance = "AttackAnything"
		end
	end)
	MoveAndHunt(chosen, route)
	return chosen
end

---@param units string[]
---@param route actor[]
local function SendReinforce(units, route)
	if MissionFinished then
		return
	end

	local deployed = Reinforcements.Reinforce(GDI, ScaleComposition(units, Settings.sizeDelta), { waypoint0.Location }, 15)
	Utils.Do(deployed, function(unit)
		if unit.HasProperty("Stance") then
			unit.Stance = "AttackAnything"
		end
	end)
	MoveAndHunt(deployed, route)
end

---@param cargo string[]
---@param route actor[]
---@param afterUnload? fun(passengers: actor[])
local function SendApc(cargo, route, afterUnload)
	if MissionFinished then
		return
	end

	local entryPath = {}
	Utils.Do(route, function(point)
		table.insert(entryPath, point.Location)
	end)

	Reinforcements.ReinforceWithTransport(GDI, "apc", ScaleComposition(cargo, Settings.sizeDelta), entryPath, nil,
		function(transport, passengers)
			transport.UnloadPassengers()
			Utils.Do(passengers, function(unit)
				if not unit.IsDead and unit.HasProperty("Stance") then
					unit.Stance = "AttackAnything"
				end
			end)

			if afterUnload then
				afterUnload(passengers)
			end
		end)
end

-- The original GDI place units are Guard/Area Guard/Sticky (two are Hunt).
-- Keeping the whole static army at Defend is deliberate: on Hard the mission
-- must not turn every GDI villager/soldier into a map-wide hunter, otherwise
-- the Nod village is overrun instantly. Hard only shortens the scripted waves.
local function SetStaticStances()
	local hunt = {}
	for _, unit in ipairs(HuntUnits) do
		hunt[unit] = true
	end

	Utils.Do(GDI.GetGroundAttackers(), function(unit)
		if hunt[unit] then
			unit.Stance = "AttackAnything"
			IdleHunt(unit)
		else
			unit.Stance = "Defend"
		end
	end)
end

---@param types string[]
---@param path cpos[]
---@param interval integer
local function SendNodStart(types, path, interval)
	local units = Reinforcements.Reinforce(Nod, types, path, interval)
	Utils.Do(units, function(unit)
		if unit.HasProperty("Stance") then
			unit.Stance = "Defend"
		end
	end)
end

WorldLoaded = function()
	Nod = Player.GetPlayer("Nod")
	GDI = Player.GetPlayer("GDI")

	InitObjectives(Nod)
	KillGDI = AddPrimaryObjective(Nod, "kill-gdi-supporters")
	ProtectCivilians = AddPrimaryObjective(Nod, "protect-nod-supporters")

	SetStaticStances()

	-- atk6: Destroyed (volatile) on the two village buildings, Reinforce an APC + C1-C3.
	Trigger.OnAnyKilled(Atk6Activators, function()
		SendApc(Atk6Cargo, Atk6Route, function(passengers)
			MoveAndHunt(passengers, Atk6HuntRoute)
		end)
	end)

	-- atk5: Attacked (volatile) on the three Area Guard soldiers, Reinforce an APC + E1/E2.
	Utils.Do(Atk5Activators, function(actor)
		Trigger.OnDamaged(actor, function()
			if MissionFinished or Atk5Triggered then
				return
			end

			Atk5Triggered = true
			SendApc(Atk5Cargo, Atk5Route, function(passengers)
				MoveAndHunt(passengers, { waypoint9 })
			end)
		end)
	end)

	-- atk3: Player Enters, Create Team. Persistent (original persistence 2).
	Trigger.OnEnteredFootprint(Atk3Cells, function(a)
		if MissionFinished or a.Owner ~= Nod then
			return
		end

		RecruitTeam(ScaleComposition(Atk3Composition, Settings.sizeDelta), Atk3Route)
	end)

	-- atk2: Player Enters, Create Team (volatile).
	Trigger.OnEnteredFootprint(Atk2Cells, function(a, id)
		if MissionFinished or a.Owner ~= Nod then
			return
		end

		Trigger.RemoveFootprintTrigger(id)
		RecruitTeam(ScaleComposition(Atk2Composition, Settings.sizeDelta), Atk2Route)
	end)

	-- gciv: Player Enters, Create Team (volatile).
	Trigger.OnEnteredFootprint(GcivCells, function(a, id)
		if MissionFinished or a.Owner ~= Nod then
			return
		end

		Trigger.RemoveFootprintTrigger(id)
		RecruitTeam(ScaleComposition(GcivComposition, Settings.sizeDelta), GcivRoute)
	end)

	-- atk4: Player Enters, Create Team (volatile).
	Trigger.OnEnteredFootprint(Atk4Cells, function(a, id)
		if MissionFinished or a.Owner ~= Nod then
			return
		end

		Trigger.RemoveFootprintTrigger(id)
		RecruitTeam(ScaleComposition(Atk4Composition, Settings.sizeDelta), Atk4Route)
	end)

	-- Original trigger times are ticks: 20/50/100/160 -> 120/300/600/960 s.
	Trigger.AfterDelay(DateTime.Seconds(ScaledTime(120)), function()
		SendReinforce(Atk1Units, Atk1Route)
	end)
	Trigger.AfterDelay(DateTime.Seconds(ScaledTime(300)), function()
		if CancelledXxxx then
			return
		end

		SendReinforce(Atk2Composition, Atk2Route)
	end)
	Trigger.AfterDelay(DateTime.Seconds(ScaledTime(600)), function()
		if CancelledYyyy then
			return
		end

		SendReinforce(Atk4Units, Atk4Route)
	end)
	Trigger.AfterDelay(DateTime.Seconds(ScaledTime(960)), function()
		if CancelledZzzz then
			return
		end

		SendApc(Atk5Cargo, Atk5Route, function(passengers)
			MoveAndHunt(passengers, { waypoint9 })
		end)
	end)

	-- delx/dely/delz: Player Enters cancels the XXXX/YYYY/ZZZZ timers.
	Trigger.OnEnteredFootprint(DelxCells, function(a, id)
		if a.Owner ~= Nod then
			return
		end

		CancelledXxxx = true
		Trigger.RemoveFootprintTrigger(id)
	end)
	Trigger.OnEnteredFootprint(DelyCells, function(a, id)
		if a.Owner ~= Nod then
			return
		end

		CancelledYyyy = true
		Trigger.RemoveFootprintTrigger(id)
	end)
	Trigger.OnEnteredFootprint(DelzCells, function(a, id)
		if a.Owner ~= Nod then
			return
		end

		CancelledZzzz = true
		Trigger.RemoveFootprintTrigger(id)
	end)

	-- win/lose are semipersistent: fire only after the last tagged actor is gone.
	Trigger.OnAllKilled(GDICivilians, function()
		if MissionFinished then
			return
		end

		MissionFinished = true
		Nod.MarkCompletedObjective(KillGDI)
		if not Nod.IsObjectiveFailed(ProtectCivilians) then
			Nod.MarkCompletedObjective(ProtectCivilians)
		end
	end)

	Trigger.OnAllKilled(NodCivilians, function()
		if MissionFinished then
			return
		end

		MissionFinished = true
		Nod.MarkFailedObjective(ProtectCivilians)
	end)

	Media.PlaySpeechNotification(Nod, "Reinforce")
	SendNodStart(NodUnitsBuggy, { UnitsEntryBuggy.Location, UnitsRallyBuggy.Location }, 11)
	SendNodStart(NodUnitsBikes, { UnitsEntryBikes.Location, UnitsRallyBikes.Location }, 15)
	SendNodStart(NodUnitsGunner, { UnitsEntryGunner.Location, UnitsRallyGunner.Location }, 15)
	SendNodStart(NodUnitsRocket, { UnitsEntryRocket.Location, UnitsRallyRocket.Location }, 15)

	Utils.Do(NodCivilians, function(actor)
		if not actor.IsDead and actor.HasProperty("Stance") then
			actor.Stance = "Defend"
		end
	end)

	Camera.Position = waypoint6.CenterPosition
end

Tick = function()
	if MissionFinished or DateTime.GameTime <= 2 then
		return
	end

	if Nod.HasNoRequiredUnits() then
		MissionFinished = true
		Nod.MarkFailedObjective(KillGDI)
	end
end
