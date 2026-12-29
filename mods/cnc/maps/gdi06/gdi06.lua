--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   as published by the Free Software Foundation, either version 3 of
   the License, or (at your option) any later version. For more
   information, see COPYING.
]]

-- GDI mission 06, Infiltrate Nod Base (SCG06EA.INI).
--
-- Original time unit is 6 s per Time step (HouseClass::AI,
-- TriggerTime = TICKS_PER_MINUTE/10). [Triggers] mapping:
--   rnf1  Time 0      Reinforce gdi1 (RMBO + LST); manual landing at UnitsRally.
--   prd1  Time 2      Production BadGuy (12 s), intentionally a no-op: Nod has
--                     0 credits, no harvester, no prebuilt teams and no
--                     production queue in the campaign bot.
--   atk1  Player Enters, 12 cells (56-57,21-26) -> team nod6
--                     (LTNK:2, Move 10, Attack Units:20).
--   atk2  Destroyed AttackTrigger2 (39,6) -> team nod8
--                     (E4:3, Move 4,12, Guard 2, Move 4,6, Guard 1).
--   atk3  Player Enters, no cells in [CellTriggers]; team nod9 is dead.
--   atk4  Player Enters, no cells in [CellTriggers]; team nod0 is dead.
--   hnt1  Destroyed volatile on SAM03-06: the first destroyed SAM hunts.
--   hnt2  Attacked volatile on LightTank1-3, Buggy1/2, Turret1/2: the first
--                     attack on any of them hunts.
--   hnt3  # Units Dstr. 20 BadGuy: 20 destroyed Nod units hunt (no difficulty
--                     scaling; the trigger data is part of the scenario).
--   chn1  Destroyed semipersistent on SAM01/02: both destroyed -> Reinforce
--                     gdi2 (TRAN, Move 0) at TransportRally.
--   dzne  Destroyed Actor271 (43,40) -> DZ at 'Z' (Waypoint 25/Flare).
--   civ1  Destroyed CivFleeTrigger (23,36) -> team civ1 (C8, Move 1,2,3).
--   win2  Destroyed volatile on the 14 Nod base buildings: the first one wins.
--   win   All Destr. BadGuy: Tick fallback via Nod.HasNoRequiredUnits().
--   lose  All Destr. GoodGuy: the commando is GDI's only required unit
--                     (TD excludes transports from All Destr).
--
-- TeamTime: TEAM_DELAY = TICKS_PER_MINUTE/10 = 6 s (HOUSE.CPP). The six
-- TeamTypes with MaxAllowed=1 and IsAutocreate=0 (nod7, nod2, nod1, nod3,
-- nod4, nod5, in [TeamTypes] order) are created one per 6 s from the
-- original Guard units, in the original INFANTRY/UNITS file order. Each
-- team runs its original Move/Guard/Loop route. Teams with MaxAllowed=0
-- (nod0, nod9, nod8, nod6) are never created by TeamTime.
-- With this order nod1 recruits AttackTrigger2 (atk2) at ~18 s; the object
-- trigger stays attached and still fires when that E1 is killed.
--
-- Port conventions (kept deliberately, Normal matches the original):
--   * Difficulty only swaps the RMBO variant (rules.yaml). Easy gets 30000 HP
--     and regeneration, Hard loses AttackMove. All variants keep the normal
--     AutoTarget stances (the old EnableStances:false override is removed).
--   * Camera starts at WAYPT_HOME (waypoint 26, 46,49), the cell TD uses in
--     DisplayClass::Init (DISPLAY.CPP); [MAP] TacticalPos is not read by the
--     TD engine. lstStart/lstEnd/UnitsRally use the SOURCE_BEACH result
--     (57,53) of DisplayClass::Calculated_Cell and its unload neighbour.
--   * Map waypoints 5 and 14-17 are the walkable neighbours of the original
--     cells; waypoint 1 is the missing original waypoint used by civ1.
--   * TD's random building-debris survivors are not modelled; the SAM
--     SpawnActorOnDeath hack was removed. Village husks are disabled in
--     rules.yaml (H6), and C8 is kept from wandering until civ1 starts.

---@type player
local GDI
---@type player
local Nod
---@type integer
local DestroyObjective
---@type integer
local DestroySamsObjective
---@type boolean
local MissionFinished = false
---@type boolean
local HuntActive = false
---@type boolean
local HuntTrigger2Fired = false
---@type integer
local NodLossCount = 0
---@type integer
local AutoTeamsCreated = 0
---@type actor
local Commando
---@type actor
local Chinook
---@type string
local CommandoType = "rmbo"
---@type table[]
local ThreatReveals = {}

local NodBase = {
	PowerPlant1, PowerPlant2, PowerPlant3, PowerPlant4, PowerPlant5,
	Refinery, HandOfNod, Silo1, Silo2, Silo3, Silo4, ConYard, CommCenter, Airfield,
}

local HuntSams = { SAM03, SAM04, SAM05, SAM06 }
local HuntAttackTargets = { LightTank1, LightTank2, LightTank3, Buggy1, Buggy2, Turret1, Turret2 }

local AttackCells = {
	CPos.New(57, 26), CPos.New(56, 26), CPos.New(57, 25), CPos.New(56, 25),
	CPos.New(57, 24), CPos.New(56, 24), CPos.New(57, 23), CPos.New(56, 23),
	CPos.New(57, 22), CPos.New(56, 22), CPos.New(57, 21), CPos.New(56, 21),
}

-- Original INFANTRY/UNITS file order (Read_INI enumerates the INI keys in
-- file order, i.e. 034->000 and 004->000), filtered to units that can be
-- recruited: the TD Guard units only (Sticky/Area Guard are excluded by
-- TeamClass::Recruit). E3.sticky is the map alias for five original E3s.
local E1Pool = { MiniGunner1, MiniGunner2, AttackTrigger2, MiniGunner5, MiniGunner6, MiniGunner3, MiniGunner4 }
local E3Pool = { RocketSoldier2, RocketSoldier3, RocketSoldier4, Actor250, RocketSoldier1 }
local E4Pool = { FlameGuy1, FlameGuy2, FlameGuy3 }
local BggyPool = { Buggy1, Buggy2 }
local LtnkPool = { LightTank1, LightTank2, LightTank3 }
local CivPool = { Civilian }

local Nod7Route = {
	{ "Move", waypoint4.Location }, { "Move", waypoint12.Location }, { "Move", waypoint13.Location },
	{ "Move", waypoint3.Location }, { "Move", waypoint2.Location }, { "Move", waypoint7.Location },
	{ "Move", waypoint6.Location }, { "Guard", 1 }, { "Loop", 0 },
}

local Nod2Route = {
	{ "Move", waypoint6.Location }, { "Guard", 2 }, { "Move", waypoint7.Location },
	{ "Move", waypoint2.Location }, { "Guard", 1 }, { "Move", waypoint8.Location },
	{ "Guard", 1 }, { "Move", waypoint9.Location }, { "Guard", 3 },
	{ "Move", waypoint8.Location }, { "Guard", 1 }, { "Move", waypoint2.Location },
	{ "Guard", 1 }, { "Move", waypoint7.Location }, { "Guard", 1 }, { "Loop", 0 },
}

local Nod1Route = {
	{ "Move", waypoint4.Location }, { "Guard", 1 }, { "Move", waypoint5.Location },
	{ "Guard", 1 }, { "Loop", 0 },
}

local Nod3Route = {
	{ "Move", waypoint6.Location }, { "Guard", 1 }, { "Move", waypoint10.Location },
	{ "Guard", 1 }, { "Move", waypoint11.Location }, { "Guard", 1 },
	{ "Move", waypoint10.Location }, { "Guard", 1 }, { "Loop", 0 },
}

local Nod4Route = {
	{ "Move", waypoint14.Location }, { "Guard", 1 }, { "Move", waypoint16.Location },
	{ "Guard", 1 }, { "Loop", 0 },
}

local Nod5Route = {
	{ "Move", waypoint15.Location }, { "Guard", 1 }, { "Move", waypoint17.Location },
	{ "Guard", 1 }, { "Loop", 0 },
}

local Nod6Route = {
	{ "Move", waypoint10.Location }, { "AttackUnits", 20 },
}

local Nod8Route = {
	{ "Move", waypoint4.Location }, { "Move", waypoint12.Location }, { "Guard", 2 },
	{ "Move", waypoint4.Location }, { "Move", waypoint6.Location }, { "Guard", 1 },
}

local Civ1Route = {
	{ "Move", waypoint1.Location }, { "Move", waypoint2.Location }, { "Move", waypoint3.Location },
}

local AutoTeams = {
	{ name = "nod7", units = { { E1Pool, 2 }, { E3Pool, 1 } }, route = Nod7Route },
	{ name = "nod2", units = { { BggyPool, 1 } }, route = Nod2Route },
	{ name = "nod1", units = { { E1Pool, 1 } }, route = Nod1Route },
	{ name = "nod3", units = { { BggyPool, 1 } }, route = Nod3Route },
	{ name = "nod4", units = { { E1Pool, 2 } }, route = Nod4Route },
	{ name = "nod5", units = { { E1Pool, 2 } }, route = Nod5Route },
}

---@type table<actor, boolean>
local Claimed = {}

---@param unit actor
local function SetDefendStance(unit)
	if not unit.IsDead and unit.HasProperty("Stance") then
		unit.Stance = "Defend"
	end
end

---@param team table
---@return actor[]
local function LivingMembers(team)
	local living = {}
	for _, member in ipairs(team.members) do
		if not member.IsDead then
			living[#living + 1] = member
		end
	end
	return living
end

---@param unit actor
---@param cell cpos
---@return boolean
local function AtCell(unit, cell)
	-- TeamClass::Coordinate_Move considers members within STRAY_DISTANCE
	-- (2 cells) of the waypoint as arrived.
	return math.abs(unit.Location.X - cell.X) <= 2 and math.abs(unit.Location.Y - cell.Y) <= 2
end

---@param pool actor[]
---@param count integer
---@return boolean
local function HasUnits(pool, count)
	local found = 0
	for _, unit in ipairs(pool) do
		if not unit.IsDead and not Claimed[unit] then
			found = found + 1
			if found >= count then
				return true
			end
		end
	end
	return false
end

---@param pool actor[]
---@param count integer
---@return actor[]?
local function TakeUnits(pool, count)
	local taken = {}
	for _, unit in ipairs(pool) do
		if not unit.IsDead and not Claimed[unit] then
			taken[#taken + 1] = unit
			if #taken == count then
				for _, member in ipairs(taken) do
					Claimed[member] = true
				end
				return taken
			end
		end
	end
	return nil
end

local StartNextStep

---@param team table
StartNextStep = function(team)
	if MissionFinished or HuntActive then
		return
	end

	local living = LivingMembers(team)
	if #living == 0 then
		return
	end

	team.step = team.step + 1
	local command = team.route[team.step]
	if command == nil then
		return
	end

	if command[1] == "Move" then
		local cell = command[2]
		local deadline = DateTime.GameTime + DateTime.Seconds(45)

		local function Poll()
			if MissionFinished or HuntActive then
				return
			end

			local members = LivingMembers(team)
			if #members == 0 then
				return
			end

			local allThere = true
			for _, member in ipairs(members) do
				if not AtCell(member, cell) then
					allThere = false
					break
				end
			end

			if allThere or DateTime.GameTime >= deadline then
				StartNextStep(team)
				return
			end

			for _, member in ipairs(members) do
				if not AtCell(member, cell) then
					member.Move(cell)
				end
			end
			Trigger.AfterDelay(DateTime.Seconds(1), Poll)
		end

		for _, member in ipairs(living) do
			member.Move(cell)
		end
		Trigger.AfterDelay(DateTime.Seconds(1), Poll)
	elseif command[1] == "Guard" then
		for _, member in ipairs(living) do
			member.Stop()
		end
		Trigger.AfterDelay(DateTime.Seconds(6 * command[2]), function()
			StartNextStep(team)
		end)
	elseif command[1] == "AttackUnits" then
		for _, member in ipairs(living) do
			if member.HasProperty("Stance") then
				member.Stance = "AttackAnything"
			end
			if member.HasProperty("Hunt") then
				IdleHunt(member)
			end
		end
	elseif command[1] == "Loop" then
		-- TD's Loop argument is a mission index; next tick advances past it.
		team.step = command[2]
		StartNextStep(team)
	end
end

---@param composition table
---@param route table
---@param name string
---@return table?
local function StartTeam(composition, route, name)
	if MissionFinished or HuntActive then
		return nil
	end

	for _, entry in ipairs(composition) do
		if not HasUnits(entry[1], entry[2]) then
			return nil
		end
	end

	local members = {}
	for _, entry in ipairs(composition) do
		local taken = TakeUnits(entry[1], entry[2])
		if taken == nil then
			return nil
		end
		for _, unit in ipairs(taken) do
			members[#members + 1] = unit
		end
	end

	local team = { name = name, members = members, route = route, step = 0 }
	for _, member in ipairs(members) do
		SetDefendStance(member)
	end
	StartNextStep(team)
	return team
end

local function AllToHunt()
	if MissionFinished or HuntActive then
		return
	end

	HuntActive = true
	Utils.Do(Nod.GetGroundAttackers(), function(unit)
		if unit.HasProperty("Stop") then
			unit.Stop()
		end
		if unit.HasProperty("Stance") then
			unit.Stance = "AttackAnything"
		end
		if unit.HasProperty("Hunt") then
			IdleHunt(unit)
		end
	end)
end

local function OnNodUnitKilled()
	if MissionFinished then
		return
	end

	NodLossCount = NodLossCount + 1
	if NodLossCount >= 20 then
		AllToHunt()
	end
end

local function StartNod6()
	StartTeam({ { LtnkPool, 2 } }, Nod6Route, "nod6")
end

local function StartNod8()
	StartTeam({ { E4Pool, 3 } }, Nod8Route, "nod8")
end

local function StartCiv1()
	StartTeam({ { CivPool, 1 } }, Civ1Route, "civ1")
end

local function SpawnFlare()
	if MissionFinished then
		return
	end

	Actor.Create("flare", true, { Owner = GDI, Location = Flare.Location })
end

local function ExtractChinook()
	if MissionFinished then
		return
	end

	GDI.MarkCompletedObjective(DestroySamsObjective)
	Media.PlaySpeechNotification(GDI, "Reinforce")
	local transport = Reinforcements.ReinforceWithTransport(GDI, "tran", nil, { lstStart.Location, TransportRally.Location })
	Chinook = transport[1]
end

local function WinMission()
	if MissionFinished then
		return
	end

	MissionFinished = true
	GDI.MarkCompletedObjective(DestroyObjective)
	-- Both objectives are primary; once the base is crippled the mission is
	-- over, so close the SAM objective as well.
	GDI.MarkCompletedObjective(DestroySamsObjective)
end

local function LoseMission()
	if MissionFinished then
		return
	end

	MissionFinished = true
	GDI.MarkFailedObjective(DestroyObjective)
	if not GDI.IsObjectiveCompleted(DestroySamsObjective) then
		GDI.MarkFailedObjective(DestroySamsObjective)
	end
end

local function TryCreateAutoTeam()
	local def = AutoTeams[AutoTeamsCreated + 1]
	if def == nil then
		return
	end

	if StartTeam(def.units, def.route, def.name) ~= nil then
		AutoTeamsCreated = AutoTeamsCreated + 1
	end
end

local function ScheduleAutoTeams()
	if MissionFinished or HuntActive or AutoTeamsCreated >= #AutoTeams then
		return
	end

	Trigger.AfterDelay(DateTime.Seconds(6), function()
		if MissionFinished or HuntActive then
			return
		end

		TryCreateAutoTeam()
		ScheduleAutoTeams()
	end)
end

-- SAMs and buggies are much deadlier than in the original and would otherwise
-- kill the commando from under the shroud. Revealing them (like the nod11a/b
-- watchtowers) permanently once the commando gets close gives the player a
-- fair warning. SAM range is 10 cells and the Chinook is fast (Speed 150), so
-- SAMs are revealed at 12 cells for the commando and 20 cells while flying the
-- transport helicopter; buggies use 7 cells. The two distances are tracked
-- separately so the helicopter gets its earlier warning.
---@param threat actor
---@param location cpos
---@param radius number
---@return boolean
local function IsWithin(threat, location, radius)
	local dx = threat.Location.X - location.X
	local dy = threat.Location.Y - location.Y
	return dx * dx + dy * dy <= radius * radius
end

local function RevealNearbyThreats()
	local commandoLocation
	if Commando ~= nil and Commando.IsInWorld and not Commando.IsDead then
		commandoLocation = Commando.Location
	end

	local chinookLocation
	if Chinook ~= nil and Chinook.IsInWorld and not Chinook.IsDead then
		chinookLocation = Chinook.Location
	end

	if commandoLocation == nil and chinookLocation == nil then
		return
	end

	for i = #ThreatReveals, 1, -1 do
		local threat, groundRadius, airRadius = ThreatReveals[i][1], ThreatReveals[i][2], ThreatReveals[i][3]
		if threat.IsDead then
			table.remove(ThreatReveals, i)
		elseif (commandoLocation ~= nil and IsWithin(threat, commandoLocation, groundRadius))
			or (chinookLocation ~= nil and IsWithin(threat, chinookLocation, airRadius)) then
			threat.GrantCondition("revealed")
			table.remove(ThreatReveals, i)
		end
	end
end

WorldLoaded = function()
	GDI = Player.GetPlayer("GDI")
	Nod = Player.GetPlayer("Nod")

	InitObjectives(GDI)
	DestroyObjective = AddPrimaryObjective(GDI, "destroy-nod-building")
	DestroySamsObjective = AddPrimaryObjective(GDI, "destroy-island-sams")

	if Difficulty == "easy" then
		CommandoType = "rmbo.easy"
	elseif Difficulty == "hard" then
		CommandoType = "rmbo.hard"
	end

	Utils.Do(Nod.GetGroundAttackers(), function(unit)
		SetDefendStance(unit)
		Trigger.OnKilled(unit, OnNodUnitKilled)
	end)

	ThreatReveals = {
		{ SAM01, 12, 20 }, { SAM02, 12, 20 }, { SAM03, 12, 20 }, { SAM04, 12, 20 },
		{ SAM05, 12, 20 }, { SAM06, 12, 20 }, { Actor238, 12, 20 }, { Actor239, 12, 20 },
		{ Actor240, 12, 20 },
		{ Buggy1, 7, 7 }, { Buggy2, 7, 7 },
	}

	Trigger.OnAnyKilled(HuntSams, AllToHunt)

	Utils.Do(HuntAttackTargets, function(unit)
		Trigger.OnDamaged(unit, function()
			if MissionFinished or HuntTrigger2Fired then
				return
			end

			HuntTrigger2Fired = true
			AllToHunt()
		end)
	end)

	Trigger.OnAllKilled({ SAM01, SAM02 }, ExtractChinook)
	Trigger.OnKilled(Actor271, SpawnFlare)
	Trigger.OnKilled(CivFleeTrigger, StartCiv1)
	Trigger.OnKilled(AttackTrigger2, StartNod8)
	Trigger.OnAnyKilled(NodBase, WinMission)

	Trigger.OnEnteredFootprint(AttackCells, function(actor, id)
		if actor.Owner ~= GDI then
			return
		end

		Trigger.RemoveFootprintTrigger(id)
		StartNod6()
	end)

	Camera.Position = Map.CenterOfCell(waypoint26.Location)
	Media.PlaySpeechNotification(GDI, "Reinforce")

	local Lst = Actor.Create("lst", true, { Owner = GDI, Location = lstStart.Location })
	Commando = Actor.Create(CommandoType, false, { Owner = GDI, Location = lstEnd.Location })
	Lst.LoadPassenger(Commando)
	Lst.ScriptedMove(lstEnd.Location)
	Lst.CallFunc(function()
		local Unloaded = Lst.UnloadPassenger()
		Unloaded.IsInWorld = true
		Unloaded.MoveIntoWorld(Lst.Location - CVec.New(0, 1))
		Unloaded.Move(UnitsRally.Location)
	end)
	Lst.Wait(5)
	Lst.ScriptedMove(lstStart.Location)
	Lst.Destroy()

	ScheduleAutoTeams()
end

Tick = function()
	if MissionFinished then
		return
	end

	RevealNearbyThreats()

	if Commando ~= nil and Commando.IsDead then
		LoseMission()
	elseif Nod.HasNoRequiredUnits() then
		WinMission()
	end
end
