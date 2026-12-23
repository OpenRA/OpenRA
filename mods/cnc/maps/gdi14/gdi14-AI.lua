--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is subject to the
   terms of the GNU General Public License as published by its COPYING
   file, such as https://raw.githubusercontent.com/OpenRA/OpenRA/pdf-head/COPYING.
]]

-- GDI 14 "Fish in a Barrel" (SCG14EA) on campaign-ai.
--
-- There is no economy and no production in this mission: Nod has no
-- buildings at all and its only starting units are the four Guard ARTYs of
-- the stk1 pool, three static pickets (one Area Guard ARTY, two Sticky
-- ARTYs) and one Area Guard STNK. Every other BadGuy unit arrives through
-- the original [TeamTypes] waves: Reinforce teams spawned at the north
-- edge (same column as waypoint 0) once the player enters their
-- [CellTriggers] footprints, the two Create Team ARTY teams taken from the
-- Guard pool, stank1 when a pool ARTY dies (trigger `stk1`, Destroyed on
-- Actor43), and stank2 once eight BadGuy units have died (trigger `stk2`,
-- # Units Dstr. 8). Win/lose itself lives in gdi14.lua.
--
-- Team steps follow the gdi13a pattern (Move/Guard/Attack Units with the
-- 10 s WaitForArrival-style polls), but teams start immediately: Reinforce
-- waves collect their units in the Reinforce actionFunc and only start the
-- route once the whole squad has arrived (deceit SpawnTeam pattern), with a
-- 60 s fallback so a unit lost en route cannot strand the rest.

local AI = CampaignAI
local GameDifficulty = Difficulty
local Started = false
local GDI = nil
local Nod = nil
local ctx = nil
local Claims = {}
local Recruitable = {}
local Teams = {}
local TeamCreations = {}
local BadGuyDeaths = 0
local Stank2Sent = false
local DeathWatched = {}
local HardRageWatched = {}
local HardExtraUnits = {}
local EasyExtraUnits = {}

-- The four Guard ARTYs of the stk1 pool. They only ever march as the two
-- Create Team teams art1/art2 (2 ARTY each); the pickets below are never
-- recruitable.
local ARTYPool = { Actor39, Actor40, Actor41, Actor42 }

local HardExtraPlan = {
	{ "stnk", 44, 13, 0 }, -- duplicate of the (44,12) Area Guard picket
	{ "arty", 27, 43, 640 }, -- duplicate of Actor43 (27,44)
	{ "arty", 26, 45, 640 }, -- duplicate of Actor44 (26,46)
	{ "arty", 25, 45, 640 }, -- duplicate of Actor45 (25,46)
}

local EasyExtraPlan = {
	{ "mtnk", 8, 54, 0 },
	{ "msam", 11, 53, 0 },
}

local function IsDone()
	return MissionFinished
end

---@param actor actor
local function SetDefendStance(actor)
	if actor ~= nil and actor.HasProperty("Stance") then
		actor.Stance = "Defend"
	end
end

-- Hard only: a damaged BadGuy unit turns AttackAnything and engages
-- attackers on-its-own-side (gdi13a pattern). Registration is deferred one
-- tick for actors that are not in the world yet (Actor.Create delivery).
---@param unit actor
local function RegisterHardRage(unit)
	if GameDifficulty ~= "hard" then return end
	if unit == nil or unit.Owner ~= Nod then return end

	---@param u actor
	local function attach(u)
		if MissionFinished or u == nil or u.IsDead then return end
		local key = u.ActorID
		if key == nil or HardRageWatched[key] then return end
		HardRageWatched[key] = true
		Trigger.OnDamaged(u, function(self, attacker)
			if MissionFinished or self == nil or self.IsDead then return end
			if attacker ~= nil and attacker.Owner == Nod then return end
			if attacker ~= nil and attacker.Owner ~= GDI then return end
			if self.HasProperty("Stance") then
				self.Stance = "AttackAnything"
			end
		end)
	end

	if AI.IsAliveAndInWorld(unit) then
		attach(unit)
	else
		Trigger.AfterDelay(0, function() attach(unit) end)
	end
end

local function SpawnHardExtras()
	for _, entry in ipairs(HardExtraPlan) do
		local unit = Actor.Create(entry[1], true, {
			Location = CPos.New(entry[2], entry[3]),
			Owner = Nod,
			Facing = Angle.New(entry[4]),
		})
		HardExtraUnits[#HardExtraUnits + 1] = unit
		if AI.IsAlive(unit) then
			if unit.HasProperty("Stance") then unit.Stance = "Defend" end
		end
	end
end

local function SpawnEasyExtras()
	for _, entry in ipairs(EasyExtraPlan) do
		local unit = Actor.Create(entry[1], true, {
			Location = CPos.New(entry[2], entry[3]),
			Owner = Nod,
			Facing = Angle.New(entry[4]),
		})
		EasyExtraUnits[#EasyExtraUnits + 1] = unit
		if AI.IsAlive(unit) and unit.HasProperty("Stance") then
			unit.Stance = "Defend"
		end
	end
end

-- [TeamTypes] of SCG14EA. Time basis: 1 unit = 6 s, so Guard:3 = 18 s,
-- Guard:7 = 42 s, Attack Units:90 = 540 s. Loop:N resumes at INI mission N
-- (0-based); every looping team sets N to its final Guard mission, so the
-- Lua loopTo is that Guard step (1-based), i.e. the team stays guarding its
-- final waypoint. Priorities are not modelled (gdi13a pattern).
local TeamDefs = {
	art1 = {
		name = "art1",
		composition = { { "arty", 2 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint7.Location },
			{ kind = "move", cell = waypoint8.Location },
			{ kind = "move", cell = waypoint9.Location },
			{ kind = "move", cell = waypoint4.Location },
			{ kind = "move", cell = waypoint5.Location },
			{ kind = "move", cell = waypoint12.Location },
			{ kind = "move", cell = waypoint13.Location },
			{ kind = "move", cell = waypoint14.Location },
			{ kind = "move", cell = waypoint15.Location },
			{ kind = "move", cell = waypoint16.Location },
			{ kind = "guard", seconds = 18 },
		},
		-- Loop:11 -> the Guard step above (Lua step 12).
		loopTo = 12,
	},
	art2 = {
		name = "art2",
		composition = { { "arty", 2 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint2.Location },
			{ kind = "move", cell = waypoint3.Location },
			{ kind = "move", cell = waypoint4.Location },
			{ kind = "move", cell = waypoint5.Location },
			{ kind = "move", cell = waypoint17.Location },
			{ kind = "move", cell = waypoint18.Location },
			{ kind = "move", cell = waypoint19.Location },
			{ kind = "guard", seconds = 18 },
		},
		-- Loop:9 -> the Guard step above (Lua step 10).
		loopTo = 10,
	},
	ftank1 = {
		name = "ftank1",
		composition = { { "ftnk", 2 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint2.Location },
			{ kind = "move", cell = waypoint3.Location },
			{ kind = "move", cell = waypoint4.Location },
			{ kind = "move", cell = waypoint5.Location },
			{ kind = "move", cell = waypoint6.Location },
			{ kind = "attack", target = "units", seconds = 540 },
		},
	},
	ftank2 = {
		name = "ftank2",
		composition = { { "ftnk", 2 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint7.Location },
			{ kind = "move", cell = waypoint8.Location },
			{ kind = "move", cell = waypoint9.Location },
			{ kind = "move", cell = waypoint4.Location },
			{ kind = "move", cell = waypoint5.Location },
			{ kind = "move", cell = waypoint6.Location },
			{ kind = "attack", target = "units", seconds = 540 },
		},
	},
	buggy1 = {
		name = "buggy1",
		composition = { { "bggy", 2 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint2.Location },
			{ kind = "move", cell = waypoint3.Location },
			{ kind = "move", cell = waypoint4.Location },
			{ kind = "move", cell = waypoint5.Location },
			{ kind = "move", cell = waypoint12.Location },
			{ kind = "move", cell = waypoint13.Location },
			{ kind = "move", cell = waypoint14.Location },
			{ kind = "move", cell = waypoint15.Location },
			{ kind = "guard", seconds = 18 },
		},
		-- Loop:10 -> the Guard step above (Lua step 11).
		loopTo = 11,
	},
	buggy2 = {
		name = "buggy2",
		composition = { { "bggy", 2 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint7.Location },
			{ kind = "move", cell = waypoint8.Location },
			{ kind = "move", cell = waypoint9.Location },
			{ kind = "move", cell = waypoint4.Location },
			{ kind = "move", cell = waypoint5.Location },
			{ kind = "move", cell = waypoint6.Location },
			{ kind = "attack", target = "units", seconds = 540 },
		},
	},
	ltank1 = {
		name = "ltank1",
		composition = { { "ltnk", 2 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint2.Location },
			{ kind = "move", cell = waypoint3.Location },
			{ kind = "move", cell = waypoint4.Location },
			{ kind = "move", cell = waypoint10.Location },
			{ kind = "move", cell = waypoint11.Location },
			{ kind = "guard", seconds = 18 },
			{ kind = "guard", seconds = 42 },
		},
	},
	ltank2 = {
		name = "ltank2",
		composition = { { "ltnk", 2 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint7.Location },
			{ kind = "move", cell = waypoint8.Location },
			{ kind = "move", cell = waypoint9.Location },
			{ kind = "move", cell = waypoint4.Location },
			{ kind = "move", cell = waypoint5.Location },
			{ kind = "move", cell = waypoint12.Location },
			{ kind = "move", cell = waypoint13.Location },
			{ kind = "guard", seconds = 18 },
		},
		-- Loop:8 -> the Guard step above (Lua step 9).
		loopTo = 9,
	},
	stank1 = {
		name = "stank1",
		composition = { { "stnk", 2 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint2.Location },
			{ kind = "move", cell = waypoint3.Location },
			{ kind = "move", cell = waypoint4.Location },
			{ kind = "attack", target = "units", seconds = 540 },
		},
	},
	stank2 = {
		name = "stank2",
		composition = { { "stnk", 2 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint7.Location },
			{ kind = "move", cell = waypoint8.Location },
			{ kind = "move", cell = waypoint9.Location },
			{ kind = "move", cell = waypoint4.Location },
			{ kind = "move", cell = waypoint5.Location },
			{ kind = "move", cell = waypoint17.Location },
			{ kind = "move", cell = waypoint18.Location },
			{ kind = "guard", seconds = 18 },
		},
		-- Loop:8 -> the Guard step above (Lua step 9).
		loopTo = 9,
	},
	stank3 = {
		name = "stank3",
		composition = { { "stnk", 2 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint2.Location },
			{ kind = "move", cell = waypoint3.Location },
			{ kind = "move", cell = waypoint4.Location },
			{ kind = "move", cell = waypoint5.Location },
			{ kind = "move", cell = waypoint12.Location },
			{ kind = "guard", seconds = 18 },
		},
		-- Loop:7 -> the Guard step above (Lua step 8).
		loopTo = 8,
	},
}

---@param a cpos
---@param b cpos
local function Distance(a, b)
	local dx = a.X - b.X
	local dy = a.Y - b.Y
	return dx * dx + dy * dy
end

---@param team actor[]
local function LiveMembers(team)
	local live = {}
	for _, entry in ipairs(team.members) do
		if AI.IsAliveAndInWorld(entry.actor) then
			live[#live + 1] = entry
		end
	end
	return live
end

---@param team actor[]
local function RemoveTeam(team)
	if team.deleted then return end
	team.deleted = true
	for index, candidate in ipairs(Teams) do
		if candidate == team then
			table.remove(Teams, index)
			break
		end
	end
	for _, entry in ipairs(team.members) do
		if Claims[entry.key] == team then
			Claims[entry.key] = nil
		end
	end
end

---@param definition table
---@return table
local function NewTeam(definition)
	local total = 0
	for _, entry in ipairs(definition.composition) do
		total = total + entry[2]
	end
	return {
		name = definition.name,
		composition = definition.composition,
		steps = definition.steps,
		loopTo = definition.loopTo,
		total = total,
		members = {},
		started = false,
	}
end

---@param actor actor
local function AttackNearestUnit(actor)
	local target, bestDistance
	for _, enemy in ipairs(GDI.GetGroundAttackers()) do
		if AI.IsAliveAndInWorld(enemy) and enemy.HasProperty("Location") and AI.SameLand(actor.Location, enemy.Location) then
			local distance = Distance(actor.Location, enemy.Location)
			if bestDistance == nil or distance < bestDistance then
				target, bestDistance = enemy, distance
			end
		end
	end
	if target ~= nil then
		actor.AttackMove(target.Location, 2)
	end
end

---@param team actor[]
---@param target actor
---@param seconds number
---@param onDone function
local function WatchAttack(team, target, seconds, onDone)
	local deadline = DateTime.GameTime + DateTime.Seconds(seconds)

	local function tick()
		if MissionFinished or team.deleted then return end
		local members = LiveMembers(team)
		if #members == 0 then
			RemoveTeam(team)
			return
		end
		if DateTime.GameTime >= deadline then
			onDone()
			return
		end
		for _, entry in ipairs(members) do
			if entry.actor.IsIdle then
				if target == "base" then
					AI.OrderAttackBase(entry.actor, ctx)
				else
					AttackNearestUnit(entry.actor)
				end
			end
		end
		Trigger.AfterDelay(DateTime.Seconds(10), tick)
	end

	tick()
end

local StartStep

---@param team actor[]
---@param cell cpos
---@param nextStep function
local function WaitForArrival(team, cell, nextStep)
	local remaining = 30

	local function poll()
		if MissionFinished or team.deleted then return end
		local members = LiveMembers(team)
		if #members == 0 then
			RemoveTeam(team)
			return
		end
		local arrived = true
		for _, entry in ipairs(members) do
			if Distance(entry.actor.Location, cell) > 4 then
				arrived = false
			end
		end
		if arrived or remaining <= 0 then
			nextStep()
			return
		end
		remaining = remaining - 1
		Trigger.AfterDelay(DateTime.Seconds(1), poll)
	end

	poll()
end

---@param team actor[]
local function StartTeamRoute(team)
	team.started = true
	StartStep(team, 1)
end

---@param team actor[]
---@param index integer
StartStep = function(team, index)
	if MissionFinished or team.deleted then return end
	local members = LiveMembers(team)
	if #members == 0 then
		RemoveTeam(team)
		return
	end

	local step = team.steps[index]
	if step == nil then
		if team.loopTo then
			StartStep(team, team.loopTo)
		else
			-- Mission finished for this team: back to Defend so a
			-- dissolved Attack Units team does not keep hunting.
			for _, entry in ipairs(members) do
				SetDefendStance(entry.actor)
			end
			RemoveTeam(team)
		end
		return
	end

	local function nextStep()
		StartStep(team, index + 1)
	end

	if step.kind == "move" then
		for _, entry in ipairs(members) do
			if entry.actor.HasProperty("Stop") then entry.actor.Stop() end
			SetDefendStance(entry.actor)
			entry.actor.Move(step.cell)
		end
		WaitForArrival(team, step.cell, nextStep)
	elseif step.kind == "guard" then
		for _, entry in ipairs(members) do
			if entry.actor.HasProperty("Stop") then entry.actor.Stop() end
			SetDefendStance(entry.actor)
		end
		Trigger.AfterDelay(DateTime.Seconds(step.seconds), nextStep)
	elseif step.kind == "attack" then
		for _, entry in ipairs(members) do
			if entry.actor.HasProperty("Stance") then entry.actor.Stance = "AttackAnything" end
		end
		WatchAttack(team, step.target, step.seconds, nextStep)
	end
end

-- Create Team (art1/art2): claim up to the composition from the Guard ARTY
-- pool, nearest first. A partial pool (a pool ARTY lost before the trigger)
-- still marches with the survivors, like the original Create Team; only an
-- empty pool aborts the team.
---@param team actor[]
---@return boolean
local function TryFillTeam(team)
	local startCell = team.steps[1].cell
	local added = 0
	for _, entry in ipairs(team.composition) do
		local candidates = {}
		for key, kind in pairs(Recruitable) do
			if kind == entry[1] then
				candidates[#candidates + 1] = key
			end
		end
		table.sort(candidates, function(a, b)
			local actorA = team.poolByKey[a]
			local actorB = team.poolByKey[b]
			return Distance(actorA.Location, startCell) < Distance(actorB.Location, startCell)
		end)
		for index = 1, math.min(entry[2], #candidates) do
			local key = candidates[index]
			local actor = team.poolByKey[key]
			team.members[#team.members + 1] = { actor = actor, key = key, kind = entry[1] }
			Claims[key] = team
			Recruitable[key] = nil
			added = added + 1
		end
	end
	return added > 0
end

---@param units actor[]
---@param definition table
---@return actor[]
local function CreateTeamFromUnits(units, definition)
	local team = NewTeam(definition)
	Teams[#Teams + 1] = team
	TeamCreations[#TeamCreations + 1] = definition.name
	for _, unit in ipairs(units) do
		if AI.IsAliveAndInWorld(unit) then
			local key = unit.ActorID
			team.members[#team.members + 1] = { actor = unit, key = key, kind = unit.Type }
			Claims[key] = team
			Recruitable[key] = nil
		end
	end
	return team
end

-- Reinforce wave: spawn the composition at the north edge in the first
-- route waypoint's column, collect the units in the Reinforce actionFunc
-- (the engine runs it once a unit has reached its destination) and start
-- the route when the squad is complete. The 60 s fallback starts with
-- whatever arrived, so a unit lost on the way cannot strand the team; the
-- spawn interval is 10 ticks like the deceit/eviction-notice pattern.
local RegisterBadGuyUnit

---@param name string
function SendWaveTeam(name)
	if MissionFinished then return end
	local definition = TeamDefs[name]
	if definition == nil then return end

	local types = {}
	for _, entry in ipairs(definition.composition) do
		for _ = 1, entry[2] do
			types[#types + 1] = entry[1]
		end
	end

	local startCell = definition.steps[1].cell
	local spawnCell = CPos.New(startCell.X, 3)
	if not AI.SameLand(spawnCell, startCell) then
		spawnCell = startCell
	end

	local pending = { units = {}, expected = #types, started = false }
	local function begin()
		if pending.started then return end
		pending.started = true
		if MissionFinished or #pending.units == 0 then return end
		local team = CreateTeamFromUnits(pending.units, definition)
		if #team.members > 0 then
			StartTeamRoute(team)
		else
			RemoveTeam(team)
		end
	end

	Reinforcements.Reinforce(Nod, types, { spawnCell }, 10, function(unit)
		if MissionFinished or not AI.IsAliveAndInWorld(unit) then return end
		SetDefendStance(unit)
		RegisterBadGuyUnit(unit)
		pending.units[#pending.units + 1] = unit
		if #pending.units >= pending.expected then
			begin()
		end
	end)
	Trigger.AfterDelay(DateTime.Seconds(60), begin)
end

-- Death bookkeeping for trigger stk2 (# Units Dstr. 8): every BadGuy unit
-- death counts (start pickets, Guard pool, waves and Difficulty extras).
-- The 8th death sends stank2 exactly once.
---@param unit actor
local function WatchNodDeath(unit)
	if unit == nil or unit.Owner ~= Nod then return end
	local key = unit.ActorID
	if key == nil or DeathWatched[key] then return end
	DeathWatched[key] = true
	Trigger.OnKilled(unit, function()
		BadGuyDeaths = BadGuyDeaths + 1
		if BadGuyDeaths >= 8 and not Stank2Sent then
			Stank2Sent = true
			SendWaveTeam("stank2")
		end
	end)
end

---@param unit actor
RegisterBadGuyUnit = function(unit)
	if unit == nil then return end
	WatchNodDeath(unit)
	RegisterHardRage(unit)
end

---@param name string
function StartArtTeam(name)
	if MissionFinished then return end
	local definition = TeamDefs[name]
	if definition == nil then return end

	local team = NewTeam(definition)
	team.poolByKey = {}
	for _, actor in ipairs(ARTYPool) do
		if AI.IsAliveAndInWorld(actor) then
			team.poolByKey[actor.ActorID] = actor
		end
	end
	if TryFillTeam(team) then
		Teams[#Teams + 1] = team
		TeamCreations[#TeamCreations + 1] = definition.name
		StartTeamRoute(team)
	else
		RemoveTeam(team)
	end
end

function SpawnEasyReinforcements()
	if GameDifficulty ~= "easy" or MissionFinished then return end
	SpawnEasyExtras()
	for _, unit in ipairs(EasyExtraUnits) do
		RegisterBadGuyUnit(unit)
	end
end

---@param gdi player
---@param nod player
function StartNodWaves(gdi, nod)
	if Started then return end
	Started = true
	GDI, Nod = gdi, nod


	ctx = {
		player = Nod,
		enemy = GDI,
		players = { Nod },
		base = AI.NewBase({
			player = Nod,
			yard = { 8, 53 },
			defenderReserve = 0,
			baseRadius = 24,
		}),
		isActive = function() return not MissionFinished end,
		isFinished = IsDone,
	}

	for _, actor in ipairs(ARTYPool) do
		if AI.IsAliveAndInWorld(actor) then
			SetDefendStance(actor)
			local key = actor.ActorID
			Recruitable[key] = "arty"
			Trigger.OnKilled(actor, function()
				Recruitable[key] = nil
			end)
		end
	end

	for _, actor in ipairs(Nod.GetActors()) do
		if AI.IsAliveAndInWorld(actor) then
			-- Pickets and pool hold their posts (original Area Guard /
			-- Sticky missions): explicitly Defend so no initial unit
			-- keeps a roaming bot stance.
			SetDefendStance(actor)
			RegisterBadGuyUnit(actor)
		end
	end

	if GameDifficulty == "hard" then
		SpawnHardExtras()
		for _, unit in ipairs(HardExtraUnits) do
			RegisterBadGuyUnit(unit)
		end
	end
end
