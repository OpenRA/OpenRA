--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   as published by the Free Software Foundation, either version 3 of
   the License, or (at your option) any later version. For more
   information, see COPYING.
]]

-- Nod mission 07b: Sick and Dying (SCB07EB)
--
-- Original triggers (SCB07EB.INI; one Time tick is 6 s):
--   prod  Time 3 (18 s) -> GDI Production.
--   hunt  Destroyed, All to Hunt, persist 1 -> attached to FACT, PROC, PYLE,
--         WEAP, NUKE x2; plus a 9-cell footprint. All GDI ground units hunt.
--   atk1  Player Enters (25 cells) -> Create Team gdi5.
--   atk2  Player Enters (40 cells) -> Create Team gdi4.
--   atk3  Player Enters (12 cells) -> Create Team gdi6.
--   atk4  Player Enters (23 cells) -> Reinforce gdi1 (APC + E2 x2 + E6 x1,
--         Move 9,10,11,6,7,14, Unload:14, Attack Base:40).
--   atk5  Time 10 (60 s)  -> Create Team gdi2.
--   yyyy  Time 55 (330 s) -> Create Team gdi2 (cancelable by dely/delz).
--   zzzz  Time 85 (510 s) -> Create Team gdi3.
--   xxxx  Time 130 (780 s) -> Reinforce air1 (A10 x1); delx cancels it when
--         the GDI HQ is destroyed.
--   auto  Discovered -> Autocreate; attached to the four GTWRs. The original
--         auto1..auto8 teams are sent from the existing GDI army.
--   win   Destroyed, persist 1 -> the 15 win-tagged villagers (C1-C9
--         infantry, not the houses). Killing all of them wins.
--   lose  All Destr BadGuy -> Lose.
--
-- dely and delz both destroy 'YYYY' in the original INI (not 'ZZZZ'); zzzz
-- always fires. The original win targets are civilian infantry, which matches
-- the briefing "Eliminate the villagers".
--
-- The port keeps the established reinforcement start; Normal matches the
-- original start block: LTNK x3, BGGY x3, BIKE x3, MCV x1, E1 x3, E3 x3.

-- Shared with nod07b-AI.lua: MissionFinished, InitAI, SendGDIWave,
-- StartGDIProduction, AllGDIHunt.
---@type boolean
MissionFinished = false

---@type player
local Nod
---@type player
local GDI

---@type integer
local DestroyVillage
---@type integer
local EliminateGDI
---@type integer
local GDIObjective

---@type boolean
local YyyyCancelled = false
---@type boolean
local XxxxCancelled = false
---@type boolean
local Atk1Triggered = false
---@type boolean
local Atk2Triggered = false
---@type boolean
local Atk3Triggered = false
---@type boolean
local Atk4Triggered = false
---@type boolean
local HuntTriggered = false
---@type boolean
local AutoStarted = false

-- Hard keeps the original pressure. Normal is toned down because this is only
-- mission 7; Easy goes further down while keeping the MCV.
local StartBlock = {
	easy = {
		tanks = { "ltnk", "ltnk" },
		bikes = { "bike" },
		buggys = { "bggy" },
		gunners = { "e1", "e1" },
		rockets = { "e3", "e3" },
	},
	normal = {
		tanks = { "ltnk", "ltnk" },
		bikes = { "bike", "bike" },
		buggys = { "bggy", "bggy" },
		gunners = { "e1", "e1" },
		rockets = { "e3", "e3" },
	},
	hard = {
		tanks = { "ltnk", "ltnk", "ltnk" },
		bikes = { "bike", "bike", "bike" },
		buggys = { "bggy", "bggy", "bggy" },
		gunners = { "e1", "e1", "e1" },
		rockets = { "e3", "e3", "e3" },
	},
}

-- The six hunt-tagged GDI structures.
---@type actor[]
local HuntBuildings = { GDICYard, GDIProc, GDIPyle, GDIWeap, GDINuke1, GDINuke2 }
-- The four autocreate-tagged GTWRs. Discovering any of them starts autocreate.
---@type actor[]
local AutoTowers = { GDIBuilding1, GDIBuilding2, GDIBuilding3, GDIBuilding5 }

-- The 15 win-tagged villagers (civilian infantry).
---@type actor[]
local WinVillagers = {
	WinVillager1, WinVillager2, WinVillager3, WinVillager4, WinVillager5,
	WinVillager6, WinVillager7, WinVillager8, WinVillager9, WinVillager10,
	WinVillager11, WinVillager12, WinVillager13, WinVillager14, WinVillager15,
}

local WaypointGroup2 = { waypoint0, waypoint1, waypoint2, waypoint3, waypoint4, waypoint5, waypoint8 }
local WaypointGroup3 = { waypoint0, waypoint1, waypoint2, waypoint3, waypoint9, waypoint10, waypoint11, waypoint6, waypoint7 }

-- gdi1: APC + E2 x2 + E6 x1, Move 9,10,11,6,7,14, Unload:14, Attack Base:40.
local Gdi1Cargo = { "e2", "e2", "e6" }
local Gdi1Route = { waypoint9, waypoint10, waypoint11, waypoint6, waypoint7, waypoint14 }

-- Create Team compositions.
local Gdi2 = { units = { { "e1", 2 }, { "e2", 1 } }, route = WaypointGroup3, baseAttack = false }
local Gdi3 = { units = { { "e2", 1 }, { "e3", 1 }, { "jeep", 1 } }, route = WaypointGroup2, baseAttack = false }
local Gdi4 = { units = { { "mtnk", 1 } }, route = WaypointGroup3, baseAttack = true }
local Gdi5 = { units = { { "e1", 1 }, { "e2", 2 }, { "e3", 1 } }, route = WaypointGroup2, baseAttack = false }
local Gdi6 = { units = { { "e2", 2 }, { "e3", 2 } }, route = { waypoint0, waypoint15 }, baseAttack = false }

-- Original auto1..auto8. They are formed from existing GDI units.
local AutoTeams = {
	{ units = { { "e1", 3 }, { "e2", 2 } }, route = WaypointGroup3, baseAttack = false },
	{ units = { { "e1", 1 }, { "e2", 3 } }, route = WaypointGroup2, baseAttack = true },
	{ units = { { "e1", 2 }, { "e3", 2 } }, route = WaypointGroup2, baseAttack = false },
	{ units = { { "e2", 2 }, { "e3", 2 } }, route = WaypointGroup3, baseAttack = true },
	{ units = { { "jeep", 1 } }, route = WaypointGroup2, baseAttack = false },
	{ units = { { "jeep", 1 } }, route = WaypointGroup3, baseAttack = true },
	{ units = { { "mtnk", 1 } }, route = WaypointGroup2, baseAttack = true },
	{ units = { { "mtnk", 1 } }, route = WaypointGroup3, baseAttack = false },
}

---@type integer
local AutoIndex = 1
-- Hard = previous Normal pacing; Easy/Normal are stretched.
local AutoIntervals = { easy = 90, normal = 65, hard = 45 }

---@type cpos[]
local Atk1Cells = {
	CPos.New(19, 37), CPos.New(20, 37), CPos.New(21, 37), CPos.New(22, 37),
	CPos.New(23, 37), CPos.New(24, 37),
	CPos.New(19, 38), CPos.New(20, 38), CPos.New(21, 38), CPos.New(22, 38),
	CPos.New(23, 38),
	CPos.New(5, 42), CPos.New(6, 42), CPos.New(7, 42), CPos.New(8, 42),
	CPos.New(9, 42), CPos.New(10, 42), CPos.New(11, 42),
	CPos.New(5, 43), CPos.New(6, 43), CPos.New(7, 43), CPos.New(8, 43),
	CPos.New(9, 43), CPos.New(10, 43), CPos.New(11, 43),
}

---@type cpos[]
local Atk2Cells = {
	CPos.New(21, 43), CPos.New(22, 43), CPos.New(23, 43), CPos.New(24, 43),
	CPos.New(25, 43), CPos.New(26, 43), CPos.New(27, 43), CPos.New(28, 43),
	CPos.New(29, 43), CPos.New(30, 43), CPos.New(31, 43),
	CPos.New(21, 44), CPos.New(22, 44), CPos.New(23, 44), CPos.New(24, 44),
	CPos.New(25, 44), CPos.New(26, 44), CPos.New(27, 44), CPos.New(28, 44),
	CPos.New(29, 44), CPos.New(30, 44), CPos.New(31, 44),
	CPos.New(8, 51), CPos.New(9, 51), CPos.New(10, 51), CPos.New(11, 51),
	CPos.New(12, 51), CPos.New(13, 51), CPos.New(14, 51), CPos.New(15, 51),
	CPos.New(16, 51),
	CPos.New(8, 52), CPos.New(9, 52), CPos.New(10, 52), CPos.New(11, 52),
	CPos.New(12, 52), CPos.New(13, 52), CPos.New(14, 52), CPos.New(15, 52),
	CPos.New(16, 52),
}

---@type cpos[]
local Atk3Cells = {
	CPos.New(51, 55), CPos.New(52, 55), CPos.New(53, 55),
	CPos.New(51, 56), CPos.New(52, 56), CPos.New(53, 56),
	CPos.New(51, 57), CPos.New(52, 57), CPos.New(53, 57),
	CPos.New(51, 58), CPos.New(52, 58), CPos.New(53, 58),
}

---@type cpos[]
local Atk4Cells = {
	CPos.New(43, 42),
	CPos.New(41, 43), CPos.New(42, 43), CPos.New(43, 43),
	CPos.New(41, 44), CPos.New(42, 44), CPos.New(43, 44),
	CPos.New(41, 45), CPos.New(42, 45), CPos.New(43, 45),
	CPos.New(41, 46), CPos.New(42, 46), CPos.New(43, 46), CPos.New(44, 46),
	CPos.New(45, 46), CPos.New(46, 46), CPos.New(47, 46), CPos.New(48, 46),
	CPos.New(49, 46), CPos.New(50, 46), CPos.New(51, 46), CPos.New(52, 46),
	CPos.New(53, 46), CPos.New(54, 46),
	CPos.New(43, 47), CPos.New(44, 47), CPos.New(45, 47), CPos.New(46, 47),
	CPos.New(47, 47), CPos.New(48, 47), CPos.New(49, 47), CPos.New(50, 47),
	CPos.New(51, 47), CPos.New(52, 47), CPos.New(53, 47), CPos.New(54, 47),
}

---@type cpos[]
local HuntCells = {
	CPos.New(46, 33), CPos.New(47, 33), CPos.New(48, 33),
	CPos.New(47, 32), CPos.New(48, 32), CPos.New(49, 32),
	CPos.New(48, 31), CPos.New(49, 31), CPos.New(50, 31),
}

---@type cpos[]
local DelzCells = {
	CPos.New(26, 35), CPos.New(27, 35), CPos.New(28, 35), CPos.New(29, 35), CPos.New(30, 35),
	CPos.New(26, 36), CPos.New(27, 36), CPos.New(28, 36), CPos.New(29, 36), CPos.New(30, 36),
	CPos.New(34, 47), CPos.New(35, 47),
	CPos.New(34, 48), CPos.New(35, 48),
	CPos.New(34, 49), CPos.New(35, 49),
	CPos.New(34, 50), CPos.New(35, 50),
}

---@type cpos[]
local DelyCells = {
	CPos.New(27, 37), CPos.New(28, 37), CPos.New(29, 37),
	CPos.New(27, 38), CPos.New(28, 38), CPos.New(29, 38),
	CPos.New(32, 47), CPos.New(33, 47),
	CPos.New(32, 48), CPos.New(33, 48),
	CPos.New(32, 49), CPos.New(33, 49),
	CPos.New(32, 50), CPos.New(33, 50),
}

---@param actor actor
---@return boolean
local function IsLive(actor)
	return actor ~= nil and not actor.IsDead and actor.IsInWorld
end

local function CancelYyyy()
	YyyyCancelled = true
end

local AutoWaveTick

local function StartAutoWaves()
	if MissionFinished or AutoStarted then
		return
	end
	AutoStarted = true
	Trigger.AfterDelay(DateTime.Seconds(5), AutoWaveTick)
end

AutoWaveTick = function()
	if MissionFinished then
		return
	end
	local wave = AutoTeams[AutoIndex]
	AutoIndex = AutoIndex % #AutoTeams + 1
	SendGDIWave(wave.units, wave.route, wave.baseAttack)
	local interval = AutoIntervals[Difficulty] or AutoIntervals.normal
	Trigger.AfterDelay(DateTime.Seconds(interval), AutoWaveTick)
end

-- xxxx: Time 130 = 780 s, a single A10 (SquadSize: 1). delx cancels it when
-- the GDI HQ is destroyed.
---@return wpos|nil
local function A10Target()
	for _, unit in ipairs(Nod.GetGroundAttackers()) do
		if IsLive(unit) then
			return unit.CenterPosition
		end
	end
	for _, actor in ipairs(Nod.GetActors()) do
		if IsLive(actor) and actor.HasProperty("CenterPosition") then
			return actor.CenterPosition
		end
	end
	return nil
end

local function SendA10()
	if MissionFinished or XxxxCancelled then
		return
	end
	if not IsLive(GDIHQ) or GDIHQ.Owner ~= GDI
		or not GDIHQ.HasProperty("TargetAirstrike") then
		XxxxCancelled = true
		return
	end
	local target = A10Target()
	if target ~= nil then
		GDIHQ.TargetAirstrike(target, Angle.NorthEast + Angle.New(16))
	end
end

-- atk4: Reinforce gdi1 from the GDI south edge.
local function SendAtk4()
	if MissionFinished or Atk4Triggered then
		return
	end
	Atk4Triggered = true

	Reinforcements.ReinforceWithTransport(GDI, "apc", Gdi1Cargo,
		{ CPos.New(26, 58), waypoint9.Location }, nil,
		function(transport, passengers)
			Utils.Do(Gdi1Route, function(point)
				if IsLive(transport) and transport.HasProperty("Move") then
					transport.Move(point.Location)
				end
			end)
			-- Register before UnloadPassengers so the event cannot be missed.
			Trigger.OnPassengerExited(transport, function(_, passenger)
				-- OnPassengerExited fires before the passenger is added to
				-- the world, so IsLive (which requires IsInWorld) is always
				-- false here. Only a destroyed actor is skipped now; the
				-- orders are deferred by one tick until the passenger is live.
				if passenger == nil or passenger.IsDead then
					return
				end
				Trigger.AfterDelay(0, function()
					if MissionFinished or not IsLive(passenger) then
						return
					end
					if passenger.Type == "e6" then
						OrderGDICapture(passenger)
					else
						if passenger.HasProperty("Stance") then
							passenger.Stance = "AttackAnything"
						end
						IdleHunt(passenger)
					end
				end)
			end)
			if transport.HasProperty("UnloadPassengers") then
				transport.UnloadPassengers()
			end
			if IsLive(transport) then
				if transport.HasProperty("Stance") then
					transport.Stance = "AttackAnything"
				end
				IdleHunt(transport)
			end
		end)
end

local function InsertNodUnits()
	local start = StartBlock[Difficulty] or StartBlock.normal
	Media.PlaySpeechNotification(Nod, "Reinforce")
	Reinforcements.Reinforce(Nod, start.bikes,
		{ ReinforcementsSpawnLeft.Location, ReinforcementsBikesRally.Location }, 1)
	Reinforcements.Reinforce(Nod, start.buggys,
		{ ReinforcementsSpawnRight.Location, ReinforcementsBuggyRally.Location }, 50)
	Reinforcements.Reinforce(Nod, start.gunners,
		{ ReinforcementsSpawnLeft.Location, ReinforcementsGunnersRally.Location }, 50)
	Reinforcements.Reinforce(Nod, start.rockets,
		{ ReinforcementsSpawnRight.Location, ReinforcementsRocketsRally.Location }, 50)

	Trigger.AfterDelay(DateTime.Seconds(6), function()
		Reinforcements.Reinforce(Nod, { "mcv" },
			{ ReinforcementsSpawnCenter.Location, ReinforcementsMCVRally.Location })
		Reinforcements.Reinforce(Nod, start.tanks,
			{ ReinforcementsSpawnCenter.Location, ReinforcementsTanksRally.Location }, 50)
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
	if not Nod.IsObjectiveCompleted(EliminateGDI) then
		Nod.MarkFailedObjective(EliminateGDI)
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

---@param cells cpos
---@param flag function
---@param callback function
local function OneShotFootprint(cells, flag, callback)
	Trigger.OnEnteredFootprint(cells, function(a, id)
		if MissionFinished or flag() or a.Owner ~= Nod then
			return
		end
		callback()
		Trigger.RemoveFootprintTrigger(id)
	end)
end

WorldLoaded = function()
	Nod = Player.GetPlayer("Nod")
	GDI = Player.GetPlayer("GDI")

	Nod.Cash = 4000
	GDI.Cash = 4000

	Camera.Position = waypoint26.CenterPosition

	InsertNodUnits()
	InitAI()

	InitObjectives(Nod)
	DestroyVillage = AddPrimaryObjective(Nod, "destroy-village")
	-- Optional flavour objective: the briefing calls the GDI only of secondary
	-- importance, and its base can be rebuilt, so this must never gate the win.
	EliminateGDI = AddSecondaryObjective(Nod, "eliminate-gdi-forces")
	GDIObjective = AddPrimaryObjective(GDI, "")

	-- hunt: six tagged buildings (persist 1) or the original 9-cell zone.
	Trigger.OnAllKilled(HuntBuildings, function()
		if not MissionFinished and not HuntTriggered then
			HuntTriggered = true
			if Difficulty == "hard" then AllGDIHunt() end
		end
	end)

	Trigger.OnEnteredFootprint(HuntCells, function(a, id)
		if MissionFinished or HuntTriggered or a.Owner ~= Nod then
			return
		end
		HuntTriggered = true
		Trigger.RemoveFootprintTrigger(id)
		if Difficulty == "hard" then AllGDIHunt() end
	end)

	-- prod: Time 3 = 18 s.
	Trigger.AfterDelay(DateTime.Seconds(18), StartGDIProduction)

	-- atk1 / atk2 / atk3: Create Team from existing GDI units.
	OneShotFootprint(Atk1Cells, function() return Atk1Triggered end, function()
		Atk1Triggered = true
		SendGDIWave(Gdi5.units, Gdi5.route, Gdi5.baseAttack)
	end)
	OneShotFootprint(Atk2Cells, function() return Atk2Triggered end, function()
		Atk2Triggered = true
		SendGDIWave(Gdi4.units, Gdi4.route, Gdi4.baseAttack)
	end)
	OneShotFootprint(Atk3Cells, function() return Atk3Triggered end, function()
		Atk3Triggered = true
		SendGDIWave(Gdi6.units, Gdi6.route, Gdi6.baseAttack)
	end)
	OneShotFootprint(Atk4Cells, function() return Atk4Triggered end, SendAtk4)

	-- dely and delz both destroy YYYY in the original INI.
	OneShotFootprint(DelyCells, function() return YyyyCancelled end, CancelYyyy)
	OneShotFootprint(DelzCells, function() return YyyyCancelled end, CancelYyyy)

	-- atk5 / yyyy / zzzz: 60 s / 330 s / 510 s.
	Trigger.AfterDelay(DateTime.Seconds(60), function()
		if not MissionFinished then
			SendGDIWave(Gdi2.units, Gdi2.route, Gdi2.baseAttack)
		end
	end)
	Trigger.AfterDelay(DateTime.Seconds(330), function()
		if not MissionFinished and not YyyyCancelled then
			SendGDIWave(Gdi2.units, Gdi2.route, Gdi2.baseAttack)
		end
	end)
	Trigger.AfterDelay(DateTime.Seconds(510), function()
		if not MissionFinished then
			SendGDIWave(Gdi3.units, Gdi3.route, Gdi3.baseAttack)
		end
	end)

	-- xxxx / delx: single A10 at 780 s.
	Trigger.AfterDelay(DateTime.Seconds(780), SendA10)
	Trigger.OnKilled(GDIHQ, function()
		XxxxCancelled = true
	end)

	-- auto: Discovered on the four autocreate-tagged GTWRs, with a
	-- proximity fallback in case the shroud notification does not fire.
	for _, tower in ipairs(AutoTowers) do
		Trigger.OnDiscovered(tower, function()
			StartAutoWaves()
		end)

		Trigger.OnEnteredProximityTrigger(tower.CenterPosition, WDist.FromCells(9), function(unit, id)
			if unit.Owner == Nod then
				Trigger.RemoveProximityTrigger(id)
				StartAutoWaves()
			end
		end)
	end

	-- win: the 15 tagged villagers must die (persist 1).
	Trigger.OnAllKilled(WinVillagers, function()
		WinMission()
	end)
end

Tick = function()
	if MissionFinished then
		return
	end

	if DateTime.GameTime > DateTime.Seconds(2) and Nod.HasNoRequiredUnits() then
		LoseMission()
		return
	end

	-- Secondary only: wiping out the GDI completes the optional objective but
	-- does not end the mission (that still requires the 15 villagers).
	if DateTime.GameTime > DateTime.Seconds(2)
		and not Nod.IsObjectiveCompleted(EliminateGDI)
		and GDI.HasNoRequiredUnits() then
		Nod.MarkCompletedObjective(EliminateGDI)
	end
end
