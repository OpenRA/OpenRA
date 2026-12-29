--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   as published by the Free Software Foundation, either version 3 of
   the License, or (at your option) any later version. For more
   information, see COPYING.
]]

-- Nod AI for GDI Covert Op "Infiltrated!" (SCG36EA.INI).
--
-- Original time unit is 6 s per Time step. [Triggers] mapping
-- (infiltrated.lua):
--   prod    Time 1    Nod production from 6 s.
--   flme    Time 0    Create Team flame at once (FTNK x1,
--           Move 18->19, Loop).
--   eng1    Time 0    Create Team eng1 at once (E6 x3, Attack
--           Base: starts partially at once with the placed
--           Guard engineer capturing GDI buildings; produced
--           engineers join the running team -- playtest halving
--           2026-12-21 removed two of the three placed
--           engineers, see InitialGuardUnits).
--   stlh    Time 20   Create Team stlth at 120 s (STNK x2,
--           Attack Base).
--   eng2    Time 20   Create Team eng2 at 120 s (E6 x1, Attack
--           Base; fires once, the engineer must be produced).
--   ptrl    Time 70   Create Team patrol at 420 s (STNK x4,
--           Move 6->7->8->9->10, Loop).
--   auto    Time 40   Autocreate teams from 240 s: auto1, auto2,
--           auto3, auto5, auto6, Auto7, auto8, auto9, auto10 with
--           MaxAllowed 1/1/1/1/2/3/3/2/2 exactly as in the INI
--           (note the capital A in Auto7).
--
-- Team semantics follow the gdi13a/gdi15a port engine: Create
-- Team recruits Guard-mission units of the house and otherwise
-- creates production demand; autocreate teams do the same from
-- their activation time. Only Guard-mission units are recruitable
-- (TeamClass::Add rejects Area Guard, Hunt, Sticky, Sleep and
-- Harvest). InitialGuardUnits below are exactly the placed BadGuy
-- Guard units; the Area Guard pickets and both HARV stay passive
-- outside the team pool.
--
-- Loop follows the gdi08a/gdi09/gdi11 convention: Loop:N resumes
-- at step N (0 = first step), so patrol/flame (Loop:0) repeat
-- their route from the first Move step and the looping autocreate
-- teams repeat from their first mission step.
--
-- Engineer teams (eng1, eng2, auto5) get the capture branch in
-- WatchAttack: Attack Base for an unarmed engineer means
-- capturing the nearest unclaimed capturable GDI building
-- (CA.CaptureWithEngineers, deceit/gdi13a-chinook pattern; the
-- map rules make ^BaseBuilding captureable outright, TD
-- behaviour). AttackMove/OrderAttackBase alone does nothing for
-- an engineer.
--
-- Cross-faction autocreate units (MSAM, RMBO in the original
-- teams; MLRS already queues at Vehicle.Nod upstream) are made
-- producible at the Nod factories via map-rules queue overrides
-- (see rules.yaml), otherwise those teams could never fill --
-- TD teams are house-agnostic spawns, OpenRA queues are not.
--
-- Defence/economy endgame follows the other covert ops
-- (bad-neighborhood, twist-of-fate), not the main-campaign
-- gdi13a all-out: local campaign-ai response to damage,
-- alert-gated IdleDefense, Apache upkeep at the helipads, and
-- a lost harvester is simply replaced (no all-out on core
-- damage or last-harvester loss).
--
-- Shared with infiltrated.lua: MissionFinished, StartNodAI,
-- StartNodProduction, ActivateNodAutocreate, StartNodTeam.
local AI = CampaignAI

-- Difficulty follows the gdi13a/gdi15a convention: TD slows AI
-- building construction on easy/normal and skips harvester
-- replacement on easy. Max produced combat units 4/6/12 (the
-- gdi13a matrix). Nod start cash is fixed by the original mission
-- data on every difficulty: [BadGuy] Credits=120 -> 12000.
local GameDifficulty = Difficulty or "normal"
local DifficultySettings = {
	easy = { rebuildTimeMultiplier = 3, replaceHarvester = false, maxProducedUnits = 4 },
	normal = { rebuildTimeMultiplier = 2, replaceHarvester = true, maxProducedUnits = 6 },
	hard = { rebuildTimeMultiplier = 1, replaceHarvester = true, maxProducedUnits = 12 },
}
local Settings = DifficultySettings[GameDifficulty] or DifficultySettings.normal
-- Helipad aircraft maintenance (bad-neighborhood Orca pattern):
-- the bot keeps up to this many HELIs from its placed HPADs.
local MaxHelisByDifficulty = { easy = 1, normal = 2, hard = 2 }
Settings.maxHelis = MaxHelisByDifficulty[GameDifficulty] or 2
local NodStartCash = 12000

local GDI
local Nod
local nodBase
local IsDone
local ctx
local Started = false
local ProductionStarted = false
local AutocreateActive = false
local Teams = {}
local Recruitable = {}
local Claims = {}
local ProducedUnits = {}
local NextRebuildTime = 0
-- Covert-ops defence state (bad-neighborhood/twist-of-fate
-- pattern): the house starts quiet -- pickets hold their posts
-- on Defend and IdleDefense stays gated off -- until the first
-- GDI-caused damage inside the north-east base area alerts it
-- (proactive idle defence). There is no all-out attack in the
-- covert missions: local campaign-ai defence response handles
-- attacks, and a lost harvester is simply replaced.
--
-- Base-defence area (round 6, reporter): damage to captured
-- ex-GDI buildings in the south-west (the PYLE eng1 takes at
-- mission start) must NOT count as base defence -- it neither
-- raises the alert nor releases the helicopters. Only actors
-- inside this box (the NE base cluster and its approaches)
-- trigger the alert; the helicopter guard additionally
-- requires an actual enemy inside the box (twist-of-fate
-- ApacheGuard box pattern). Local response around the
-- damaged actor still applies everywhere (the SW
-- infiltrators defend their captured building locally).
local Alerted = false
local DefenceMinX = 38
local DefenceMaxY = 28

---@param actor actor
---@return boolean
local function InDefenceBox(actor)
	-- HasProperty guard: .Location access throws on
	-- location-less actors (hidden per-player actor) in the
	-- real engine (twist-of-fate playtest 2026-12-22).
	if actor == nil or not actor.HasProperty("Location") then return false end
	return actor.Location.X >= DefenceMinX and actor.Location.Y <= DefenceMaxY
end

-- Placed HPADs by map actor (Actor115 (48,3), Actor117 (55,13)).
local Helipads = { Actor115, Actor117 }


-- Guard-mission BadGuy units only (TeamClass::Add), by map actor:
-- STNK Actor132 (49,11) and Actor133 (47,9), APC Actor134 (8,53),
-- LTNK Actor140 (16,47), FTNK Actor146 (43,4), E6 Actor149 (8,52),
-- E4 Actor152 (13,54). The Area Guard pickets (the remaining
-- STNK/LTNK/BIKE/FTNK vehicles) and both HARV stay passive
-- outside the team pool.
-- (Playtest fixes 2026-12-21: half of the placed GDI-base
-- infiltrators -- E6 Actor150/151, E4 Actor156, APC Actor135 --
-- were removed from the map at the reporter's request (OpenRA
-- balancing made them unbeatable at mission start; eng1 starts
-- right away with the one remaining placed engineer -- partial
-- start, produced engineers join the running team, see
-- FormationTick), and two of the three southern LTNKs
-- Actor136/137 were removed as well; Actor140 was put back in
-- round 3 after removing all three proved too much.)
local InitialGuardUnits = {
	Actor132, Actor133,
	Actor134,
	Actor140, Actor146,
	Actor149,
	Actor152,
}

-- Hard-only extra map pickets (gdi13a pattern): double the placed
-- Nod combat units (vehicles + E4 infantry, without HARV/APC/E6 --
-- the empty APCs and unarmed engineers gain nothing from a
-- duplicate standing next to them). Every extra sits on the first
-- free neighbouring cell of its original (checked against all
-- actor locations, building footprints and Tiberium cells in
-- map.yaml/map.bin at port time), Defend stance, not part of the
-- team recruitment pool. 22 extras (21 vehicles + remaining E4).
local HardExtraPlan = {
	{ "stnk", 56, 7, 0 }, -- Actor119 55,6
	{ "ltnk", 51, 7, 384 }, -- Actor120 51,8
	{ "ltnk", 54, 10, 256 }, -- Actor121 55,10
	{ "ltnk", 46, 4, 384 }, -- Actor122 45,4
	{ "bike", 43, 7, 512 }, -- Actor123 43,8
	{ "bike", 51, 3, 384 }, -- Actor124 51,4
	{ "bike", 47, 5, 640 }, -- Actor125 47,4
	{ "bike", 59, 15, 0 }, -- Actor126 59,14
	{ "bike", 58, 13, 0 }, -- Actor127 58,14
	{ "bike", 59, 12, 0 }, -- Actor128 59,13
	{ "ftnk", 57, 12, 128 }, -- Actor129 58,12
	{ "ftnk", 51, 6, 256 }, -- Actor130 52,6
	{ "ftnk", 57, 7, 384 }, -- Actor131 58,7
	{ "stnk", 49, 10, 384 }, -- Actor132 49,11
	{ "stnk", 47, 8, 384 }, -- Actor133 47,9
	{ "ltnk", 16, 46, 512 }, -- Actor140 16,47 (restored in playtest round 3)
	{ "ftnk", 46, 10, 384 }, -- Actor144 45,10
	{ "ftnk", 46, 13, 128 }, -- Actor145 46,14
	{ "ftnk", 43, 5, 384 }, -- Actor146 43,4
	{ "stnk", 48, 14, 0 }, -- Actor147 48,15
	{ "stnk", 46, 6, 0 }, -- Actor148 46,7
	{ "e4", 13, 53, 0 }, -- Actor152 13,54 (Actor156 removed by playtest halving)
}
local HardExtraUnits = {}
local HardRageWatched = {}

local TeamCreations = {}

-- Attack durations are the INI mission values (in 6 s TeamTime
-- units) times six, as in the gdi13a port.
local TeamDefs = {
	patrol = {
		name = "patrol",
		composition = { { "stnk", 4 } },
		steps = {
			{ kind = "move", cell = waypoint6.Location },
			{ kind = "move", cell = waypoint7.Location },
			{ kind = "move", cell = waypoint8.Location },
			{ kind = "move", cell = waypoint9.Location },
			{ kind = "move", cell = waypoint10.Location },
		},
		-- Loop:0 -> first step.
		loopTo = 1,
	},
	flame = {
		name = "flame",
		composition = { { "ftnk", 1 } },
		steps = {
			{ kind = "move", cell = waypoint18.Location },
			{ kind = "move", cell = waypoint19.Location },
		},
		loopTo = 1,
	},
	stlth = {
		name = "stlth",
		composition = { { "stnk", 2 } },
		steps = {
			{ kind = "attack", target = "base", seconds = 480 },
		},
	},
	eng1 = {
		name = "eng1",
		composition = { { "e6", 3 } },
		steps = {
			{ kind = "attack", target = "base", seconds = 480 },
		},
	},
	eng2 = {
		name = "eng2",
		composition = { { "e6", 1 } },
		steps = {
			{ kind = "attack", target = "base", seconds = 480 },
		},
	},
	auto1 = {
		name = "auto1",
		composition = { { "ltnk", 2 } },
		steps = {
			{ kind = "attack", target = "base", seconds = 540 },
		},
	},
	auto2 = {
		name = "auto2",
		composition = { { "ftnk", 2 } },
		steps = {
			{ kind = "attack", target = "base", seconds = 540 },
			{ kind = "attack", target = "units", seconds = 540 },
		},
		loopTo = 1,
	},
	auto3 = {
		name = "auto3",
		composition = { { "bike", 3 } },
		steps = {
			{ kind = "attack", target = "base", seconds = 540 },
		},
	},
	auto5 = {
		name = "auto5",
		composition = { { "e6", 1 } },
		steps = {
			{ kind = "attack", target = "base", seconds = 360 },
		},
	},
	auto6 = {
		name = "auto6",
		composition = { { "bggy", 2 }, { "bike", 1 } },
		steps = {
			{ kind = "move", cell = waypoint4.Location },
			{ kind = "attack", target = "base", seconds = 480 },
		},
	},
	Auto7 = {
		name = "Auto7",
		composition = { { "e3", 2 }, { "e4", 1 }, { "rmbo", 1 } },
		steps = {
			{ kind = "attack", target = "units", seconds = 180 },
		},
		loopTo = 1,
	},
	auto8 = {
		name = "auto8",
		composition = { { "ltnk", 2 }, { "msam", 2 }, { "mlrs", 2 } },
		steps = {
			{ kind = "attack", target = "base", seconds = 240 },
			{ kind = "attack", target = "units", seconds = 240 },
		},
		loopTo = 1,
	},
	auto9 = {
		name = "auto9",
		composition = { { "e3", 4 }, { "e4", 3 } },
		steps = {
			{ kind = "attack", target = "units", seconds = 240 },
		},
		loopTo = 1,
	},
	auto10 = {
		name = "auto10",
		composition = { { "ftnk", 2 }, { "msam", 3 } },
		steps = {
			{ kind = "attack", target = "base", seconds = 360 },
			{ kind = "attack", target = "units", seconds = 360 },
		},
		loopTo = 1,
	},
}
local AutoTeamOrder = { "auto1", "auto2", "auto3", "auto5", "auto6", "Auto7", "auto8", "auto9", "auto10" }
-- MaxAllowed exactly as in the original [TeamTypes].
local AutoMaxAllowed = { auto1 = 1, auto2 = 1, auto3 = 1, auto5 = 1, auto6 = 2, Auto7 = 3, auto8 = 3, auto9 = 2, auto10 = 2 }
local InfantryOrder = { "e3", "e4", "e6", "rmbo" }
local VehicleOrder = { "bike", "ltnk", "ftnk", "stnk", "bggy", "msam", "mlrs" }
local KindOrder = {
	e3 = 1, e4 = 2, e6 = 3, rmbo = 4,
	bike = 1, ltnk = 2, ftnk = 3, stnk = 4, bggy = 5, msam = 6, mlrs = 7,
}

-- Rebuild plan. The original [Base] has only four nodes (HAND,
-- NUK2, GUN, FACT), and three of them do not match any placed
-- building under the TD packing (location = y<<24 | x<<8,
-- calibrated against SCG13EA where every node matches): HAND
-- decodes to (7,48), NUK2 to (50,3) and GUN to (13,52), while
-- FACT decodes to the placed FACT (56,4). The HAND/NUK2/GUN
-- nodes are stale/transposed authoring in the original, so the
-- port rebuilds the placed instances of those four types at
-- their map cells instead (HAND at its shifted foundation cell
-- (48,7), as imported). Once the FACT is gone nothing is
-- rebuilt (RebuildTick gate, gdi13a pattern).
local BasePlan = {
	{ "hand", 48, 7 },
	{ "fact", 56, 4 },
	{ "nuk2", 52, 3 },
	{ "nuk2", 54, 3 },
	{ "nuk2", 59, 3 },
	{ "nuk2", 59, 6 },
	{ "gun", 44, 16 },
	{ "gun", 44, 15 },
	{ "gun", 44, 10 },
	{ "gun", 43, 9 },
}

local SupportQueue = { gun = true }

---@param kind string
local function QueueFor(kind)
	return SupportQueue[kind] and "Support.Nod" or "Building.Nod"
end

---@param team actor[]
local function LiveMembers(team)
	local live = {}
	for _, entry in ipairs(team.members) do
		if AI.IsAliveAndInWorld(entry.actor) then
			live[#live + 1] = entry
		elseif Claims[entry.key] == team then
			Claims[entry.key] = nil
		end
	end
	team.members = live
	return live
end

---@param team actor[]
local function RemoveTeam(team)
	team.deleted = true
	for index = #Teams, 1, -1 do
		if Teams[index] == team then
			table.remove(Teams, index)
		end
	end
	for _, entry in ipairs(team.members) do
		if Claims[entry.key] == team then
			Claims[entry.key] = nil
		end
	end
	team.members = {}
end

---@param team actor[]
---@param kind string
---@return integer
local function MembersOfKind(team, kind)
	local count = 0
	for _, entry in ipairs(team.members) do
		if entry.kind == kind then count = count + 1 end
	end
	return count
end

---@param team actor[]
---@return boolean
local function IsFull(team)
	return #LiveMembers(team) >= team.total
end

---@param actor actor
---@param kind string
local function RegisterActor(actor, kind)
	if actor == nil or not AI.IsAlive(actor) or kind == nil then return end
	local key = actor.ActorID
	if Recruitable[key] ~= nil then return end
	Recruitable[key] = kind
	Trigger.OnKilled(actor, function()
		Recruitable[key] = nil
		if Claims[key] ~= nil then Claims[key] = nil end
	end)
end

---@param unit actor
local function RegisterHardRage(unit)
	if GameDifficulty ~= "hard" then return end
	if unit == nil or not AI.IsAlive(unit) then return end
	if unit.Type == "harv" or unit.Type == "mcv" then return end

	local function attach()
		if MissionFinished or not AI.IsAlive(unit) then return end
		local key = unit.ActorID
		if HardRageWatched[key] then return end
		HardRageWatched[key] = true
		Trigger.OnDamaged(unit, function(self, attacker, damage)
			if MissionFinished or GameDifficulty ~= "hard" then return end
			if damage == nil or damage <= 0 then return end
			if attacker == nil or attacker.Owner ~= GDI then return end
			if self == nil or self.IsDead then return end
			if self.Type == "harv" or self.Type == "mcv" then return end
			-- Hard-only: an attacked Nod unit stops its picket order, goes to
			-- AttackAnything and chases the GDI attacker (local response, no
			-- map-wide hunt).
			if self.HasProperty("Stop") then self.Stop() end
			if self.HasProperty("Stance") then self.Stance = "AttackAnything" end
			if AI.IsAliveAndInWorld(attacker) and self.HasProperty("AttackMove")
				and self.HasProperty("Location") and attacker.HasProperty("Location")
				and AI.SameLand(self.Location, attacker.Location) then
				self.AttackMove(attacker.Location, 2)
			end
		end)
	end

	if AI.IsAliveAndInWorld(unit) then
		attach()
	else
		-- Actors created via Actor.Create add to the world at frame end.
		Trigger.AfterDelay(0, attach)
	end
end

local function SpawnHardExtras()
	if GameDifficulty ~= "hard" then return end
	for _, entry in ipairs(HardExtraPlan) do
		local unit = Actor.Create(entry[1], true, {
			Owner = Nod,
			Location = CPos.New(entry[2], entry[3]),
			Facing = Angle.New(entry[4]),
		})
		if AI.IsAlive(unit) then
			if unit.HasProperty("Stance") then unit.Stance = "Defend" end
			HardExtraUnits[#HardExtraUnits + 1] = unit
			RegisterHardRage(unit)
		end
	end
end

---@param team function
local function TryFillTeam(team)
	-- Also used to top up the partially started eng1 team (see
	-- FormationTick): late joiners of a started team immediately
	-- take the attack stance so WatchAttack can task them.
	LiveMembers(team)
	for _, entry in ipairs(team.composition) do
		local kind, wanted = entry[1], entry[2]
		local missing = wanted - MembersOfKind(team, kind)
		if missing > 0 then
			local candidates = {}
			for _, actor in ipairs(Nod.GetActorsByType(kind)) do
				if AI.IsAliveAndInWorld(actor) then
					local key = actor.ActorID
					if Recruitable[key] == kind and Claims[key] == nil then
						candidates[#candidates + 1] = { actor = actor, key = key }
					end
				end
			end
			table.sort(candidates, function(a, b)
				if type(a.key) == "number" and type(b.key) == "number" then return a.key < b.key end
				return tostring(a.key) < tostring(b.key)
			end)
			for index = 1, math.min(missing, #candidates) do
				local candidate = candidates[index]
				Claims[candidate.key] = team
				team.members[#team.members + 1] = {
					actor = candidate.actor,
					key = candidate.key,
					kind = kind,
				}
				if team.started and candidate.actor.HasProperty("Stance") then
					candidate.actor.Stance = "AttackAnything"
				end
			end
		end
	end
	team.full = IsFull(team)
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
		loop = definition.loop,
		loopTo = definition.loopTo,
		total = total,
		members = {},
		started = false,
		full = false,
		-- Shared engineer capture claims for this team (one claimed
		-- building per engineer, spread across the GDI base).
		captureClaims = {},
	}
end

---@param name string
---@return integer
local function TeamCount(name)
	local count = 0
	for _, team in ipairs(Teams) do
		if team.name == name then count = count + 1 end
	end
	return count
end

---@param a cpos
---@param b cpos
local function Distance(a, b)
	local dx = a.X - b.X
	local dy = a.Y - b.Y
	return dx * dx + dy * dy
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
				if target == "base" and entry.actor.HasProperty("Capture") then
					-- Unarmed engineers capture instead of attacking:
					-- Attack Base means taking the nearest unclaimed
					-- capturable GDI building (eng1/eng2/auto5).
					AI.CaptureWithEngineers({ entry.actor }, GDI, {
						claims = team.captureClaims,
						context = ctx,
						---@param unit actor
						onNoTarget = function(unit)
							AI.OrderAttackBase(unit, ctx)
						end,
					})
				elseif target == "base" then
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
		elseif team.loop then
			StartStep(team, 1)
		else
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
			if entry.actor.HasProperty("Stance") then entry.actor.Stance = "Defend" end
			entry.actor.Move(step.cell)
		end
		WaitForArrival(team, step.cell, nextStep)
	elseif step.kind == "attack" then
		for _, entry in ipairs(members) do
			if entry.actor.HasProperty("Stance") then entry.actor.Stance = "AttackAnything" end
		end
		WatchAttack(team, step.target, step.seconds, nextStep)
	end
end

---@param kind string
---@return integer
local function UnteamedCount(kind)
	local count = 0
	for _, actor in ipairs(Nod.GetActorsByType(kind)) do
		if AI.IsAliveAndInWorld(actor) then
			local key = actor.ActorID
			if Recruitable[key] == kind and Claims[key] == nil then
				count = count + 1
			end
		end
	end
	return count
end

local function InfantryNeed()
	local need = { e3 = 0, e4 = 0, e6 = 0, rmbo = 0 }
	for _, team in ipairs(Teams) do
		local live = LiveMembers(team)
		if #live < team.total then
			for _, entry in ipairs(team.composition) do
				if need[entry[1]] ~= nil then
					need[entry[1]] = need[entry[1]] + entry[2] + 1
				end
			end
		end
	end

	-- IsPrebuilt=1 autocreate teams with infantry (auto5, Auto7,
	-- auto9, in that order). HOUSE.CPP caps the running counter at
	-- 5 after each prebuilt class, not just the prebuilt value
	-- (gdi13a pattern).
	local prebuilt = { TeamDefs.auto5, TeamDefs.Auto7, TeamDefs.auto9 }
	for _, definition in ipairs(prebuilt) do
		for _, entry in ipairs(definition.composition) do
			if need[entry[1]] ~= nil then
				need[entry[1]] = math.min(math.max(need[entry[1]], entry[2]), 5)
			end
		end
	end

	for _, kind in ipairs(InfantryOrder) do
		need[kind] = need[kind] - UnteamedCount(kind)
	end
	return need
end

local function VehicleNeed()
	local need = { bike = 0, ltnk = 0, ftnk = 0, stnk = 0, bggy = 0, msam = 0, mlrs = 0 }
	for _, team in ipairs(Teams) do
		local live = LiveMembers(team)
		if #live < team.total then
			for _, entry in ipairs(team.composition) do
				if need[entry[1]] ~= nil then need[entry[1]] = 1 end
			end
		end
	end
	for _, kind in ipairs(VehicleOrder) do
		need[kind] = need[kind] - UnteamedCount(kind)
	end
	return need
end

---@return integer
local function ProducedCombatUnitCount()
	local count = 0
	for key, actor in pairs(ProducedUnits) do
		if AI.IsAliveAndInWorld(actor) then
			if Claims[key] == nil then count = count + 1 end
		elseif actor.IsDead then
			ProducedUnits[key] = nil
		end
	end
	return count
end

---@param kind string
local function FirstLive(kind)
	for _, actor in ipairs(Nod.GetActorsByType(kind)) do
		if AI.IsAliveAndInWorld(actor) then return actor end
	end
	return nil
end

---@param factory actor
---@param kinds string[]
---@param need table
---@return boolean
local function TryBuild(factory, kinds, need)
	local candidates = {}
	for _, kind in ipairs(kinds) do
		if need[kind] ~= nil and need[kind] > 0 then
			candidates[#candidates + 1] = kind
		end
	end
	table.sort(candidates, function(a, b)
		if need[a] ~= need[b] then return need[a] > need[b] end
		return KindOrder[a] < KindOrder[b]
	end)

	for _, kind in ipairs(candidates) do
		if AI.Funds(Nod) >= Actor.Cost(kind) and factory.Build({ kind }) then
			return true
		end
	end
	return false
end

local function HandTick()
	if ProducedCombatUnitCount() >= Settings.maxProducedUnits then return end
	local factory = FirstLive("hand")
	if factory == nil then return end
	TryBuild(factory, InfantryOrder, InfantryNeed())
end

local function AirfieldTick()
	-- Helicopter upkeep runs on its own tick (CA.MaintainHelis).

	local factory = FirstLive("afld")
	if factory == nil then return end

	-- Suggest_New_Object checks the harvester before any team counter.
	-- The harvester is economy and does not count against MaxProducedUnits.
	if Settings.replaceHarvester
		and AI.ReplaceHarvester(nodBase, { harvesterProductionKind = "afld" }) then
		return
	end
	if ProducedCombatUnitCount() >= Settings.maxProducedUnits then return end
	TryBuild(factory, VehicleOrder, VehicleNeed())
end

local function RebuildTick()
	if #Nod.GetActorsByType("fact") == 0 then return end
	if DateTime.GameTime < NextRebuildTime then return end

	local siteOptions = { owner = Nod }
	local options = {
		player = Nod,
		queueFor = QueueFor,
		siteOptions = siteOptions,
		-- A rebuild in flight must not complete after the construction
		-- yard was destroyed or captured (no structures without a FACT).
		---@return boolean
		isActive = function()
			return not MissionFinished and #Nod.GetActorsByType("fact") > 0
		end,
		---@param building actor
		onComplete = function(building)
			AI.RegisterDamageHandler(building, ctx)
		end,
	}

	for _, entry in ipairs(BasePlan) do
		if AI.BuildingAt(entry[1], entry[2], entry[3]) == nil then
			if AI.SiteFree(entry, siteOptions) then
				if AI.TryRebuildEntry(nodBase, entry, options) then
					local buildTime = Actor.BuildTime(entry[1], QueueFor(entry[1]))
					NextRebuildTime = DateTime.GameTime
						+ math.floor(buildTime * (Settings.rebuildTimeMultiplier - 1))
				end
			end
			return
		end
	end
end

local function EconomyTick()
	AI.MaintainHarvesters(nodBase, { harvestersPerRefinery = 1 })
	AI.CheckLastHarvesterAllOut(nodBase, {
		enemy = GDI,
		allOutIncludeClaimed = true,
		isActive = function() return not MissionFinished end,
		isFinished = IsDone,
	})
end

---@param definition table
local function CreateTeam(definition)
	TeamCreations[#TeamCreations + 1] = definition.name
	local team = NewTeam(definition)
	Teams[#Teams + 1] = team
	TryFillTeam(team)
	if team.full then StartTeamRoute(team) end
end

local function TeamTimeTick()
	if MissionFinished then return end

	if AutocreateActive then
		for _, name in ipairs(AutoTeamOrder) do
			if TeamCount(name) < (AutoMaxAllowed[name] or 1) then
				CreateTeam(TeamDefs[name])
				return
			end
		end
	end
end

local function FormationTick()
	if MissionFinished then return end
	local snapshot = {}
	for _, team in ipairs(Teams) do snapshot[#snapshot + 1] = team end
	for _, team in ipairs(snapshot) do
		if not team.started then
			TryFillTeam(team)
			-- eng1 partial start (playtest fix round 3): the placed
			-- engineer must not stand idle in the GDI base waiting
			-- for produced reinforcements -- start the route as
			-- soon as he is recruited; produced engineers join
			-- the running team in the branch below.
			if team.full or (team.name == "eng1" and #LiveMembers(team) >= 1) then
				StartTeamRoute(team)
			end
		elseif team.name == "eng1" then
			TryFillTeam(team)
		end
	end
end

IsDone = function()
	return MissionFinished
end

function ActivateNodAutocreate()
	if MissionFinished then return end
	AutocreateActive = true
end

-- Helicopter maintenance at the placed HPADs (bad-neighborhood
-- Orca pattern adapted to the Nod HELI; twist-of-fate guards its
-- Apaches the same way). The original AI builds aircraft from
-- its helipads (HouseClass AI_Aircraft); no trigger/scripted
-- flight exists in SCG36EA, so this is pure upkeep production.



-- Twist-of-fate ApacheGuard pattern, deterministic 30 s tick:
-- released helicopters hunt (and thereby attack ground targets
-- across the map), quiet ones return to their helipad.

---@param gdi player
---@param nod player
function StartNodAI(gdi, nod)
	if Started then return end
	Started = true
	GDI, Nod = gdi, nod
	Nod.Cash = NodStartCash

	-- Bounds 4,3,57,57 from [MAP] (X=4, Y=3, 57x57): playable cells
	-- x 4..60, y 3..59.

	nodBase = AI.NewBase({
		player = Nod,
		yard = { 56, 4 },
		defenderReserve = 0,
		baseRadius = 24,
	})

	-- Claimed team units keep their routes under every shared
	-- defence helper (local response and idle defence alike).
	local excludeClaimed = function(actor)
		if not AI.IsAliveAndInWorld(actor) then return false end
		return Claims[actor.ActorID] ~= nil
	end

	-- Damage/repair context (bad-neighborhood GDI_AI pattern):
	-- campaign-ai DefendAgainst performs repairs and pulls
	-- nearby unclaimed defenders to the attacker (radius 18
	-- around buildings, 10 around units). No all-out: the
	-- covert houses answer locally and keep producing; the
	-- first GDI-caused damage anywhere raises the alert
	-- (gates IdleDefense below and releases the helicopters).
	ctx = {
		player = Nod,
		enemy = GDI,
		players = { Nod },
		base = nodBase,
		isActive = function() return not MissionFinished end,
		isFinished = IsDone,
		keepAttackers = true,
		allOutBuildings = { proc = true, fact = true },
		allOutIncludeClaimed = true,
		repairThreshold = 0.7,
		---@param self any
		---@param attacker actor
		---@param damage integer
		onDamage = function(self, attacker, damage)
			if damage == nil or damage <= 0 then return end
			if attacker == nil or attacker.Owner ~= GDI then return end
			-- Only NE-base damage raises the alert; SW fighting
			-- (e.g. over the captured PYLE) stays purely local.
			if InDefenceBox(self) then Alerted = true end
		end,
		exclude = excludeClaimed,
	}

	-- Proactive idle defence, alert-gated exactly like
	-- bad-neighborhood's GDI_IDLE_DEFENSE: before the alert the
	-- pickets hold their posts on Defend (they return fire via
	-- AutoTarget in weapon range) without walking off toward
	-- enemies 16 cells away.
	local heliCtx = {
		enemy = GDI,
		boxes = { { minX = DefenceMinX, maxX = 999, minY = 0, maxY = DefenceMaxY } },
		maxHelis = Settings.maxHelis,
		prerequisites = { "hpad", "fact" },
	}

	local idleCtx = {
		enemy = GDI,
		players = { Nod },
		isActive = function() return not MissionFinished and Alerted end,
		isFinished = IsDone,
		exclude = excludeClaimed,
	}

	AI.InitEconomy(nodBase, {
		harvesterKind = "harv",
		refineryKind = "proc",
		harvesterProductionKind = "afld",
	})
	AI.AdoptFreeHarvesters(nodBase)
	for _, harv in ipairs(Nod.GetActorsByType("harv")) do
		if AI.IsAliveAndInWorld(harv) then
			AI.TrackHarvester(nodBase, harv)
			AI.StartHarvester(harv, nodBase)
		end
	end
	-- Damage handlers on every placed Nod actor (bad-neighborhood
	-- RegisterDamageResponse pattern): repairs for buildings,
	-- local defence response for units and buildings alike.
	for _, actor in ipairs(Nod.GetActors()) do
		if AI.IsAliveAndInWorld(actor) then
			AI.RegisterDamageHandler(actor, ctx)
		end
	end

	-- Buildings Nod captures from the GDI partial base (eng1's
	-- PYLE etc.) join the local defence/repair handling when
	-- they change owner -- but their damage stays local: the
	-- box-gated alert above keeps SW fighting from releasing
	-- the NE base defence (round 6).
	if Trigger.OnCapture ~= nil then
		local captureHandled = {}
		for _, actor in ipairs(GDI.GetActors()) do
			if AI.IsAliveAndInWorld(actor) and actor.HasProperty("StartBuildingRepairs") then
				Trigger.OnCapture(actor, function(self, _, _, newOwner)
					if newOwner ~= Nod then return end
					local key = self.ActorID
					if captureHandled[key] then return end
					captureHandled[key] = true
					AI.RegisterDamageHandler(self, ctx)
				end)
			end
		end
	end

	AI.StartIdleDefense(idleCtx, 10)

	if GameDifficulty == "hard" then
		for _, unit in ipairs(Nod.GetGroundAttackers()) do
			RegisterHardRage(unit)
		end
		SpawnHardExtras()
	end

	Trigger.OnAnyProduction(function(_, unit)
		if MissionFinished or unit == nil or unit.Owner ~= Nod then return end
		if unit.Type == "harv" then
			AI.TrackHarvester(nodBase, unit)
			AI.StartHarvester(unit, nodBase)
			if unit.HasProperty("Stance") then unit.Stance = "Defend" end
			AI.RegisterDamageHandler(unit, ctx)
			return
		end
		if unit.Type == "heli" then
			-- Aircraft upkeep is separate from the ground-army
			-- produced-unit cap (MaintainHeli counts live HELIs).
			if AI.IsAlive(unit) then
								if unit.HasProperty("Stance") then unit.Stance = "AttackAnything" end
				AI.RegisterDamageHandler(unit, ctx)
			end
			return
		end
		-- Actor.Create / production delivery adds the actor at frame end:
		-- IsLive (requires IsInWorld) is false in this callback, so use
		-- IsAlive for the initial bookkeeping and set the stance explicitly.
		RegisterActor(unit, unit.Type)
		if AI.IsAlive(unit) then
			local key = unit.ActorID
			ProducedUnits[key] = unit
			Trigger.OnKilled(unit, function()
				ProducedUnits[key] = nil
			end)
			if unit.HasProperty("Stance") then unit.Stance = "Defend" end
			RegisterHardRage(unit)
			AI.RegisterDamageHandler(unit, ctx)
		end
	end)

	for _, actor in ipairs(InitialGuardUnits) do
		RegisterActor(actor, actor.Type)
	end

	Trigger.AfterDelay(DateTime.Seconds(6),
		AI.RepeatingTick(6, TeamTimeTick, nil, IsDone))
	AI.RepeatingTick(2, FormationTick, nil, IsDone)()
	AI.RepeatingTick(2, HandTick,
		function() return ProductionStarted end, IsDone)()
	AI.RepeatingTick(2, AirfieldTick,
		function() return ProductionStarted end, IsDone)()
	AI.RepeatingTick(15, RebuildTick,
		function() return ProductionStarted end, IsDone)()
	AI.RepeatingTick(15, EconomyTick, nil, IsDone)()
	AI.RepeatingTick(30, function()
		AI.MaintainHelis(nodBase, heliCtx)
	end, nil, IsDone)()
	AI.RepeatingTick(30, function()
		AI.HeliGuard(nodBase, heliCtx)
	end, nil, IsDone)()
end

function StartNodProduction()
	if MissionFinished then return end
	ProductionStarted = true
end

---@param name string
function StartNodTeam(name)
	if MissionFinished then return end
	local definition = TeamDefs[name]
	if definition == nil then return end
	CreateTeam(definition)
end
