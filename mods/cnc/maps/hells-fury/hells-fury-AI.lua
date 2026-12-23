--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   as published by the Free Software Foundation, either version 3 of
   the License, or (at your option) any later version. For more
   information, see COPYING.
]]

-- Nod AI for GDI Covert Op "Hell's Fury" (SCG23EA.INI).
--
-- Original time unit is 6 s per Time step. [Triggers] mapping
-- (hells-fury.lua):
--   prod    Player Enters (GoodGuy cells) -- Nod production runs
--           from 6 s instead (no BadGuy production trigger in the
--           INI; TD computer-house behaviour, gdicov2 pattern).
--   flme    Time 0    Create Team flame at once (FTNK x2, Guard
--           step; recruits the placed Guard pair).
--   xxxx    Time 4, Persist=2: inf team every 24 s until desx
--           (the tagged south NUK2 dies and cancels the loop).
--   scot    Time 60, Persist=2: scout team every 360 s
--           (LTNK x2, Move 9->8->10, Attack Base).
--   sct2    Time 80, Persist=2: scout2 team every 480 s
--           (BIKE x3, Move 11->12->13, Attack Base).
--   hand    Attacked on the south HAND: hand team once (E4 x1,
--           Attack Units/Base, loop).
--   tpl2    Time 400, Persist=2: temple nuke every 2400 s, only
--           while a live TMPL stands (LaunchTempleNuke below).
--           The cadence is anchored at Temple completion
--           (playtest round 7): TD's absolute 40:00 first tick
--           almost never fired before the player destroyed
--           the just-built Temple, so the first shot comes
--           600 s after completion, then every 2400 s.
--   auto    Player Enters (middle band): autocreate teams
--           auto1-auto8 from then on, MaxAllowed 2/3/3/2/3/1/1/1
--           exactly as in the INI. auto6's first step (Move:19)
--           names waypoint 19, which is -1 in the INI -- a dead
--           step, skipped (gdi13a pattern); the team starts at
--           its Attack Units step.
--   chin/mcv/civ1 live in hells-fury.lua (TRAN/MCV reinforcements
--           and the DELPHI walk), not in this team engine.
--
-- Team semantics follow the gdi13a/gdicov2 port engine: Create
-- Team recruits Guard-mission units of the house and otherwise
-- creates production demand. Only Guard-mission units are
-- recruitable (TeamClass::Add rejects Area Guard, Hunt, Sticky,
-- Sleep and Harvest). InitialGuardUnits below are exactly the
-- placed BadGuy Guard units: the FTNK pair (flame) and the
-- three remaining south-outpost E1s (inf; playtest fix round
-- 1, see InitialGuardUnits). The HARV stays outside the pool.
--
-- Loop follows the gdi13a convention: Loop:N resumes at step N
-- (0 = first step), so the looping teams repeat from their
-- first mission step (auto5 Loop:1 resumes at its Attack Base
-- step, step index 1).
--
-- Engineer teams (auto5) get the capture branch in WatchAttack:
-- Attack Base for an unarmed engineer means capturing the
-- nearest unclaimed capturable GDI building
-- (CA.CaptureWithEngineers); the map rules make ^BaseBuilding
-- captureable outright (TD behaviour) except the sabotage-only
-- Temple.
--
-- Cross-faction autocreate units (MSAM, RMBO, ARTY queues) are
-- made producible at the Nod factories via map-rules overrides
-- (see rules.yaml), otherwise those teams could never fill.
--
-- Base building: SCG23EA places no HAND/AFLD/HPAD in the north
-- base. The [Base] nodes (decoded location = y<<24 | x<<8,
-- calibrated against SCG13EA) are the TD build sites south of
-- the placed north base: AFLD (35,16), HAND (25,14)/(23,14),
-- a second PROC (34,11), NUK2/GUN/SAM/OBLI expansion sites in
-- y12-20, and the TMPL at (53,10). The plan below builds the
-- production chain first (AFLD, north HAND, second PROC, HPAD
-- at a port-chosen free site next to the AFLD), then restores
-- placed buildings and fills the remaining [Base] sites. The
-- Temple is gated (see TempleGate): built at the [Base]
-- site only after 900 s, with a live AFLD and funds >= cost +
-- 2000 reserve, and rebuilt at the same site after destruction
-- (the plan entry stays). FOUNDATION SHIFT: HAND/OBLI/TMPL plan
-- cells are the decoded cells +1 y, matching the importer and
-- the audit (ParseActorLocation). The south outpost buildings
-- have no [Base] nodes and are not rebuilt (TD behaviour).
--
-- Rebuild pacing matches infiltrated: the difficulty build
-- gap applies to genuine rebuilds only, first-time expansion
-- builds queue back-to-back, and a failed attempt does not
-- stall the plan (playtest round 3 alignment).
--
-- Defence/economy endgame follows the other covert ops
-- (bad-neighborhood, twist-of-fate), not an all-out attack:
-- local campaign-ai response to damage, alert-gated
-- IdleDefense box-gated to the north base (south-outpost
-- fighting stays purely local), Apache upkeep once a helipad
-- stands, and a lost harvester is replaced (no all-out on core
-- damage or last-harvester loss).
--
-- Shared with hells-fury.lua: MissionFinished, StartNodAI,
-- StartNodProduction, ActivateNodAutocreate, StartNodTeam,
-- TempleBuilt (called back into hells-fury.lua).
local AI = CampaignAI

-- Difficulty matrix (gdi13a/gdicov2 convention, no credit
-- changes: [BadGuy] Credits=50 -> 5000 on every difficulty;
-- [GoodGuy] Credits=0). TD slows AI building construction on
-- easy/normal and skips harvester replacement on easy. Max
-- produced combat units 4/6/12.
local GameDifficulty = Difficulty or "normal"
local DifficultySettings = {
	easy = { rebuildTimeMultiplier = 3, replaceHarvester = false, maxProducedUnits = 4 },
	normal = { rebuildTimeMultiplier = 2, replaceHarvester = true, maxProducedUnits = 6 },
	hard = { rebuildTimeMultiplier = 1, replaceHarvester = true, maxProducedUnits = 12 },
}
local Settings = DifficultySettings[GameDifficulty] or DifficultySettings.normal
local MaxHelisByDifficulty = { easy = 1, normal = 2, hard = 2 }
Settings.maxHelis = MaxHelisByDifficulty[GameDifficulty] or 2
local NodStartCash = 5000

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
-- pattern): pickets hold their posts on Defend and IdleDefense
-- stays gated off until the first GDI-caused damage inside the
-- north-base box alerts the house. Damage in the south
-- outpost (the player start area) never raises the alert and
-- never releases the helicopters -- it stays a purely local
-- fight (the hand-trigger case). There is no all-out attack.
local Alerted = false
local DefenceMaxY = 24

---@param actor actor
---@return boolean
local function InDefenceBox(actor)
	-- HasProperty guard: .Location access throws on
	-- location-less actors (hidden per-player actor) in the
	-- real engine (twist-of-fate playtest 2026-12-22).
	if actor == nil or not actor.HasProperty("Location") then return false end
	return actor.Location.Y <= DefenceMaxY
end

-- Counts as a box intrusion: combatants and buildings only.
-- The dzne drop-zone flare (GDI-owned, WP25 (28,2)) sits
-- inside the north box; without this filter it released the
-- helicopters permanently from 600 s on and their global
-- Hunt() dragged them across the map -- including into the
-- south outpost fight (playtest round 6; infiltrated has no
-- flare). FLARE has neither Mobile/Land nor a building trait.



-- Forward declarations: the rebuild onComplete (below) starts
-- the temple-nuke cadence on first Temple completion.
local ScheduleTempleNuke

-- Guard-mission BadGuy units only (TeamClass::Add), by map
-- actor: FTNK Actor363 (10,7) and Actor364 (8,7) (flame),
-- E1 Actor370 (34,58), Actor372 (35,54), Actor374 (38,57)
-- (south-outpost inf pool). Playtest fix round 1
-- (2026-12-21, reporter): the other five south rifles
-- (Actor366/367/368/371/373) were removed -- the outpost
-- hunted too hard with a full squad; one third remains.
local InitialGuardUnits = {
	Actor363, Actor364,
	Actor370, Actor372, Actor374,
}

-- Hard-only extra map pickets (gdi13a pattern): double the
-- placed Nod combat units (FTNK x2 + the three remaining
-- south E1s; the HARV is excluded, and the five rifles
-- removed by playtest fix round 1 get no extra). Every extra
-- sits on the first free neighbouring cell of its original
-- (checked against map.yaml footprints, map.bin tiles and
-- the INI Tiberium cells at port time), Defend stance, not
-- part of the team recruitment pool.
local HardExtraPlan = {
	{ "ftnk", 10, 6, 512 }, -- Actor363 10,7
	{ "ftnk", 7, 6, 512 }, -- Actor364 8,7
	{ "e1", 33, 57, 0 }, -- Actor370 34,58
	{ "e1", 36, 54, 0 }, -- Actor372 35,54
	{ "e1", 37, 56, 0 }, -- Actor374 38,57
}
local HardExtraUnits = {}
local HardRageWatched = {}

local TeamCreations = {}

-- Attack durations are the INI mission values (in 6 s TeamTime
-- units) times six, as in the gdi13a port.
local TeamDefs = {
	inf = {
		name = "inf",
		composition = { { "e1", 1 } },
		steps = {
			{ kind = "attack", target = "units", seconds = 240 },
			{ kind = "attack", target = "base", seconds = 240 },
		},
		loopTo = 1,
	},
	hand = {
		name = "hand",
		composition = { { "e4", 1 } },
		steps = {
			{ kind = "attack", target = "units", seconds = 240 },
			{ kind = "attack", target = "base", seconds = 240 },
		},
		loopTo = 1,
	},
	flame = {
		name = "flame",
		composition = { { "ftnk", 2 } },
		steps = {
			{ kind = "guard", seconds = 480 },
		},
		-- Loop:0 -> the (only) Guard step repeats forever: the
		-- pair holds its post and re-guards after each period,
		-- as TD's Guard:80 team does.
		loopTo = 1,
	},
	scout = {
		name = "scout",
		composition = { { "ltnk", 2 } },
		steps = {
			{ kind = "move", cell = waypoint9.Location },
			{ kind = "move", cell = waypoint8.Location },
			{ kind = "move", cell = waypoint10.Location },
			{ kind = "attack", target = "base", seconds = 480 },
		},
	},
	scout2 = {
		name = "scout2",
		composition = { { "bike", 3 } },
		steps = {
			{ kind = "move", cell = waypoint11.Location },
			{ kind = "move", cell = waypoint12.Location },
			{ kind = "move", cell = waypoint13.Location },
			{ kind = "attack", target = "base", seconds = 480 },
		},
	},
	auto1 = {
		name = "auto1",
		composition = { { "ltnk", 2 }, { "ftnk", 1 } },
		steps = {
			{ kind = "attack", target = "units", seconds = 480 },
		},
		loopTo = 1,
	},
	auto2 = {
		name = "auto2",
		composition = { { "ltnk", 2 }, { "ftnk", 1 }, { "bike", 4 } },
		steps = {
			{ kind = "attack", target = "base", seconds = 480 },
		},
		loopTo = 1,
	},
	auto3 = {
		name = "auto3",
		composition = { { "stnk", 2 }, { "ftnk", 2 }, { "arty", 2 } },
		steps = {
			{ kind = "attack", target = "base", seconds = 480 },
		},
		loopTo = 1,
	},
	auto4 = {
		name = "auto4",
		composition = { { "bggy", 2 }, { "bike", 4 } },
		steps = {
			{ kind = "attack", target = "units", seconds = 480 },
		},
		loopTo = 1,
	},
	auto5 = {
		name = "auto5",
		composition = { { "e4", 2 }, { "e6", 3 }, { "rmbo", 2 } },
		steps = {
			-- AttackMove (not a passive Move): the squad fights
			-- through to WP16 instead of arriving in Defend
			-- order and only then becoming active (playtest
			-- round 4: the auto5 squad reached the player area
			-- and did not really attack).
			{ kind = "move", cell = waypoint16.Location, attack = true },
			{ kind = "attack", target = "base", seconds = 480 },
			{ kind = "attack", target = "units", seconds = 480 },
		},
		-- Loop:1 -> second step (Attack Base).
		loopTo = 2,
	},
	auto6 = {
		name = "auto6",
		composition = { { "stnk", 4 } },
		steps = {
			-- Move:19 is a dead step (waypoint 19 = -1 in the
			-- INI) and is skipped, as documented in the header.
			{ kind = "attack", target = "units", seconds = 480 },
		},
	},
	auto7 = {
		name = "auto7",
		composition = { { "stnk", 3 } },
		steps = {
			{ kind = "attack", target = "units", seconds = 540 },
		},
		loopTo = 1,
	},
	auto8 = {
		name = "auto8",
		composition = { { "stnk", 5 } },
		steps = {
			{ kind = "attack", target = "units", seconds = 540 },
		},
		loopTo = 1,
	},
}
local AutoTeamOrder = { "auto1", "auto2", "auto3", "auto4", "auto5", "auto6", "auto7", "auto8" }
-- MaxAllowed exactly as in the original [TeamTypes].
local AutoMaxAllowed = { auto1 = 2, auto2 = 3, auto3 = 3, auto4 = 2, auto5 = 3, auto6 = 1, auto7 = 1, auto8 = 1 }
local InfantryOrder = { "e1", "e4", "e6", "rmbo" }
local VehicleOrder = { "bike", "ltnk", "ftnk", "stnk", "bggy", "arty" }
local KindOrder = {
	e1 = 1, e4 = 2, e6 = 3, rmbo = 4,
	bike = 1, ltnk = 2, ftnk = 3, stnk = 4, bggy = 5, arty = 6,
}

-- Build/rebuild plan (see the header). Order: production chain
-- first (AFLD, north HAND, second PROC, HPAD), then the placed
-- FACT/PROC, the second HAND site, power and the remaining
-- [Base] expansion sites, then placed-building restorations,
-- and the gated Temple last. HAND/OBLI/TMPL cells carry the
-- +1 y foundation shift of the importer/audit.
local BasePlan = {
	{ "afld", 35, 16 },
	{ "hand", 25, 15 },
	{ "proc", 34, 11 },
	{ "hpad", 39, 16 },
	{ "fact", 8, 2 },
	{ "proc", 37, 12 },
	{ "hand", 23, 15 },
	{ "nuk2", 22, 12 },
	{ "nuk2", 40, 12 },
	{ "nuk2", 24, 12 },
	{ "nuk2", 51, 2 },
	{ "nuk2", 53, 2 },
	{ "nuk2", 55, 2 },
	{ "nuk2", 51, 5 },
	{ "nuk2", 53, 5 },
	{ "nuk2", 55, 5 },
	{ "nuk2", 6, 2 },
	{ "nuk2", 11, 2 },
	{ "nuk2", 13, 2 },
	{ "obli", 21, 16 },
	{ "obli", 31, 17 },
	{ "obli", 28, 19 },
	{ "obli", 33, 19 },
	{ "obli", 3, 3 },
	{ "obli", 9, 6 },
	{ "obli", 16, 3 },
	{ "obli", 13, 8 },
	{ "obli", 5, 8 },
	{ "gun", 19, 17 },
	{ "gun", 19, 19 },
	{ "gun", 28, 20 },
	{ "gun", 33, 20 },
	{ "gun", 7, 10 },
	{ "gun", 11, 10 },
	{ "gun", 46, 1 },
	{ "gun", 46, 10 },
	{ "sam", 39, 19 },
	{ "sam", 37, 20 },
	{ "sam", 21, 20 },
	{ "sam", 24, 20 },
	{ "sam", 3, 7 },
	{ "sam", 3, 4 },
	{ "sam", 15, 4 },
	{ "sam", 15, 7 },
	{ "sam", 9, 5 },
	{ "sam", 51, 11 },
	{ "sam", 56, 11 },
	{ "sam", 45, 3 },
	{ "sam", 45, 12 },
	{ "sam", 45, 7 },
	{ "tmpl", 53, 11 },
}

local SupportQueue = { gun = true, sam = true }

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

---@param team actor[]
local function TryFillTeam(team)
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
					-- Unarmed engineers capture instead of
					-- attacking (auto5's E6 contingent).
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
			if entry.actor.HasProperty("Stance") then
				entry.actor.Stance = step.attack and "AttackAnything" or "Defend"
			end
			if step.attack and entry.actor.HasProperty("AttackMove") then
				entry.actor.AttackMove(step.cell)
			else
				entry.actor.Move(step.cell)
			end
		end
		WaitForArrival(team, step.cell, nextStep)
	elseif step.kind == "attack" then
		for _, entry in ipairs(members) do
			if entry.actor.HasProperty("Stance") then entry.actor.Stance = "AttackAnything" end
		end
		WatchAttack(team, step.target, step.seconds, nextStep)
	elseif step.kind == "guard" then
		-- TD Guard team step (flame): hold the post on Defend
		-- for the step duration, then loop (Loop:0) re-guards.
		for _, entry in ipairs(members) do
			if entry.actor.HasProperty("Stop") then entry.actor.Stop() end
			if entry.actor.HasProperty("Stance") then entry.actor.Stance = "Defend" end
		end
		Trigger.AfterDelay(DateTime.Seconds(step.seconds), function()
			if MissionFinished or team.deleted then return end
			nextStep()
		end)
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
	local need = { e1 = 0, e4 = 0, e6 = 0, rmbo = 0 }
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

	-- IsPrebuilt=1 autocreate team with infantry (auto5).
	-- HOUSE.CPP caps the running counter at 5 after each
	-- prebuilt class (gdi13a pattern).
	local prebuilt = { TeamDefs.auto5 }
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
	local need = { bike = 0, ltnk = 0, ftnk = 0, stnk = 0, bggy = 0, arty = 0 }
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

-- Only the north HAND (built at the [Base] site, y=15)
-- produces infantry. The south-outpost HAND is a pure
-- defence building (playtest fix round 1, reporter: no units
-- are produced in the small southern base the player must
-- attack first -- it holds its placed garrison and the hand
-- trigger team, nothing more). Until the north HAND stands
-- there is no infantry production at all.
local function FirstLiveHand()
	for _, actor in ipairs(Nod.GetActorsByType("hand")) do
		if AI.IsAliveAndInWorld(actor) and actor.HasProperty("Location")
			and actor.Location.Y <= DefenceMaxY then
			return actor
		end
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
	-- No construction yard, no production (consolidation:
	-- CA.HasConstructionYard; the rebuild plan already gates
	-- on the FACT, the production ticks must too, otherwise a
	-- wiped base keeps producing standees at its surviving
	-- factories -- playtest round 4).
	if not AI.HasConstructionYard(Nod) then return end
	if ProducedCombatUnitCount() >= Settings.maxProducedUnits then return end
	local factory = FirstLiveHand()
	if factory == nil then return end
	TryBuild(factory, InfantryOrder, InfantryNeed())
end

local function AirfieldTick()
	if not AI.HasConstructionYard(Nod) then return end
	-- Helicopter upkeep runs on its own tick (CA.MaintainHelis).

	local factory = FirstLive("afld")
	if factory == nil then return end

	if Settings.replaceHarvester
		and AI.ReplaceHarvester(nodBase, { harvesterProductionKind = "afld" }) then
		return
	end
	if ProducedCombatUnitCount() >= Settings.maxProducedUnits then return end
	TryBuild(factory, VehicleOrder, VehicleNeed())
end

-- Temple build gate (port decision, see the header): TD builds
-- the Temple at its [Base] site when the house economy allows;
-- OpenRA has no such schedule to mirror, so the port gates on
-- time + production chain + reserve. 900 s mirrors a developed
-- base; the funds reserve keeps the Temple from starving the
-- production chain. On every difficulty (tempo differs only
-- through the production/rebuild multipliers, review §2.6/§4).
local TempleGateSeconds = 900
local TempleReserve = 2000

---@return boolean
local function TempleGateOpen()
	if DateTime.GameTime < DateTime.Seconds(TempleGateSeconds) then return false end
	if FirstLive("afld") == nil then return false end
	if AI.Funds(Nod) < Actor.Cost("tmpl") + TempleReserve then return false end
	return true
end

-- Which plan entries count as rebuilds (difficulty build gap)
-- vs first-time expansion builds: entries standing at mission
-- start (placed buildings) and entries already completed once.
-- In infiltrated the whole plan stands at start, so the gap
-- only ever slowed genuine rebuilds; here the initial
-- AFLD/HAND/PROC/HPAD chain must not idle between builds
-- (playtest alignment round 3).
local PrebuiltEntries = {}
local BuiltOnceEntries = {}

---@param kind string
---@param x integer
---@param y integer
---@return string
local function PlanKey(kind, x, y)
	return kind .. "," .. tostring(x) .. "," .. tostring(y)
end

local function RebuildTick()
	if #Nod.GetActorsByType("fact") == 0 then return end
	if DateTime.GameTime < NextRebuildTime then return end

	local siteOptions = { owner = Nod }
	local options = {
		player = Nod,
		queueFor = QueueFor,
		siteOptions = siteOptions,
		---@return boolean
		isActive = function()
			return not MissionFinished and #Nod.GetActorsByType("fact") > 0
		end,
		---@param building actor
		onComplete = function(building)
			AI.RegisterDamageHandler(building, ctx)
			if building ~= nil and building.HasProperty("Location") then
				BuiltOnceEntries[PlanKey(building.Type, building.Location.X, building.Location.Y)] = true
			end
			if building ~= nil and building.Type == "tmpl" and TempleBuilt ~= nil then
				TempleBuilt()
			end
			if building ~= nil and building.Type == "tmpl" then
				ScheduleTempleNuke()
			end
		end,
	}

	for _, entry in ipairs(BasePlan) do
		if AI.BuildingAt(entry[1], entry[2], entry[3]) == nil then
			-- The Temple entry is skipped while its gate is
			-- closed. A failed attempt (funds, site blocked,
			-- another build in flight) no longer stalls the
			-- whole plan behind the first missing entry: the
			-- scan continues so cheaper later entries can
			-- still proceed (infiltrated's all-placed plan
			-- never had this stall at mission start).
			if entry[1] ~= "tmpl" or TempleGateOpen() then
				if AI.SiteFree(entry, siteOptions) then
					if AI.TryRebuildEntry(nodBase, entry, options) then
						local key = PlanKey(entry[1], entry[2], entry[3])
						if PrebuiltEntries[key] or BuiltOnceEntries[key] then
							local buildTime = Actor.BuildTime(entry[1], QueueFor(entry[1]))
							NextRebuildTime = DateTime.GameTime
								+ math.floor(buildTime * (Settings.rebuildTimeMultiplier - 1))
						end
						return
					end
				end
			end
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
		if not team.started and not team.full then
			TryFillTeam(team)
			if team.full then StartTeamRoute(team) end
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

-- Helicopter maintenance at the (built) helipad (bad-neighborhood
-- Orca pattern adapted to the Nod HELI). The original places no
-- HPAD; the AI builds one at the plan site and TD's
-- HouseClass::AI_Aircraft builds Apaches from helipads, so this
-- is pure upkeep production -- no trigger/scripted flight
-- exists in SCG23EA.



-- Twist-of-fate ApacheGuard pattern, deterministic 30 s tick:
-- released helicopters hunt, quiet ones return to their pad.

-- Temple nuke (tpl2, Persist=2): every 2400 s from mission
-- start, fire at the most threatening GDI building while a
-- live Temple stands; before the Temple is built (or while it
-- is dead and awaiting rebuild) the shot falls away, as in TD
-- without a Temple. Target priorities follow gdi15a's port
-- (production/economy first), falling back to the MCV and then
-- the nearest GDI ground attacker.
local NukePriorities = {
	fact = 100, proc = 90, weap = 80, hpad = 70, hand = 60,
	afld = 60, pyle = 60, nuk2 = 50, nuke = 50, silo = 40,
	hq = 40, eye = 40, fix = 30,
}

---@param a actor
---@param b actor
---@return boolean
local function KeyLess(a, b)
	local keyA = a.ActorID
	local keyB = b.ActorID
	if type(keyA) == "number" and type(keyB) == "number" then return keyA < keyB end
	return tostring(keyA) < tostring(keyB)
end

---@param temple actor
local function FindNukeTarget(temple)
	local best = nil
	local bestPriority = nil
	for _, actor in ipairs(GDI.GetActors()) do
		if AI.IsAliveAndInWorld(actor) then
			local priority = NukePriorities[actor.Type]
			if priority == nil and actor.HasProperty("Building") then
				priority = 20
			end
			if priority ~= nil then
				if best == nil or priority > bestPriority
					or (priority == bestPriority and KeyLess(actor, best)) then
					best, bestPriority = actor, priority
				end
			end
		end
	end
	if best ~= nil then return best end

	for _, actor in ipairs(GDI.GetActorsByType("mcv")) do
		if AI.IsAliveAndInWorld(actor) then return actor end
	end

	local nearest = nil
	local bestDistance = nil
	for _, actor in ipairs(GDI.GetGroundAttackers()) do
		if AI.IsAliveAndInWorld(actor) and actor.HasProperty("Location") and temple.HasProperty("Location") then
			local distance = Distance(temple.Location, actor.Location)
			if bestDistance == nil or distance < bestDistance
				or (distance == bestDistance and KeyLess(actor, nearest)) then
				nearest, bestDistance = actor, distance
			end
		end
	end
	return nearest
end

local function LaunchTempleNuke()
	if MissionFinished then return end
	local temple = FirstLive("tmpl")
	if temple == nil or not temple.HasProperty("ActivateNukePower") then return end
	local target = FindNukeTarget(temple)
	if target == nil then return end
	Media.PlaySpeechNotification(GDI, "NuclearWarheadApproaching")
	temple.ActivateNukePower(target.Location)
end

-- tpl2 cadence anchored at the first Temple completion
-- (round 7): TD's absolute first tick at 2400 s from mission
-- start (Time 400 x 6 s) rarely ever fired -- the Temple
-- stands from ~900 s at the earliest and the player is
-- tasked with destroying it. First shot 600 s after
-- completion (a window to kill the Temple first), then
-- every 2400 s while a Temple lives; ticks firing with no
-- live Temple fall away, as in TD without a Temple.
local TempleNukeScheduled = false
ScheduleTempleNuke = function()
	if TempleNukeScheduled then return end
	TempleNukeScheduled = true
	---@param delaySeconds integer
	local function schedule(delaySeconds)
		Trigger.AfterDelay(DateTime.Seconds(delaySeconds), function()
			if MissionFinished then return end
			LaunchTempleNuke()
			if not MissionFinished then schedule(2400) end
		end)
	end
	schedule(600)
end

---@param gdi player
---@param nod player
function StartNodAI(gdi, nod)
	if Started then return end
	Started = true
	GDI, Nod = gdi, nod
	Nod.Cash = NodStartCash

	-- Bounds 2,1,59,61 from [MAP] (X=2, Y=1, 59x61): playable
	-- cells x 2..60, y 1..61.

	nodBase = AI.NewBase({
		player = Nod,
		yard = { 34, 11 },
		defenderReserve = 0,
		baseRadius = 32,
	})

	local excludeClaimed = function(actor)
		if not AI.IsAliveAndInWorld(actor) then return false end
		return Claims[actor.ActorID] ~= nil
	end

	-- Damage/repair context (bad-neighborhood pattern): local
	-- response radius 18/10 via campaign-ai, box-gated alert,
	-- no all-out.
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
			if InDefenceBox(self) then Alerted = true end
		end,
		exclude = excludeClaimed,
	}

	local heliCtx = {
		enemy = GDI,
		boxes = { { minX = 0, maxX = 999, minY = 0, maxY = DefenceMaxY } },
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
	for _, actor in ipairs(Nod.GetActors()) do
		if AI.IsAliveAndInWorld(actor) then
			AI.RegisterDamageHandler(actor, ctx)
		end
	end
	for _, entry in ipairs(BasePlan) do
		if AI.BuildingAt(entry[1], entry[2], entry[3]) ~= nil then
			PrebuiltEntries[PlanKey(entry[1], entry[2], entry[3])] = true
		end
	end

	-- Buildings Nod captures from the player join local
	-- defence/repair handling on capture; the box-gated alert
	-- keeps southern captures from releasing the north base.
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
			if AI.IsAlive(unit) then
								if unit.HasProperty("Stance") then unit.Stance = "AttackAnything" end
				AI.RegisterDamageHandler(unit, ctx)
			end
			return
		end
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
	AI.RepeatingTick(5, RebuildTick,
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
