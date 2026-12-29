--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   as published by the Free Software Foundation, either version 3 of
   the License, or (at your option) any later version. For more
   information, see COPYING.
]]

-- Nod AI for GDI Covert Op "Twist of Fate" (SCG41EA.INI).
--
-- Original time unit is 6 s per Time step. [Triggers] mapping
-- (twist-of-fate.lua):
--   prod    Time 120: Nod production from 720 s.
--   auto    Time 160: autocreate teams from 960 s (see below).
--   cnst/dzon/xxxx/yyyy/nuke/boom/gdar/divr/ramb/airx/nukx live
--   in twist-of-fate.lua (MCV convoy, flare, A10 strikes,
--   temple nukes, SAM grant and the two transport teams).
--
-- Autocreate (IsAutocreate field = 1, MaxAllowed in field 10,
-- calibrated against SCG13EA/SCG23EA): asslt (LTNK x2, MLRS),
-- bikes (E4 x2, BIKE), stealth (STNK x2), bikepat (BIKE x3,
-- Move loop), aslt2 (LTNK x2, ARTY x2), grunts (E1, E3 x2,
-- E4 x2), beavis (FTNK x2, BIKE), butthd (E3 x2, E6 x2) and
-- aslt3 (BGGY x3). Attack durations are the INI values x6.
-- bikepat is the only looping autocreate team (Loop:0). The
-- infantry autocreate teams (bikes, grunts, butthd) supply the
-- prebuilt production quota (cap 5, gdi13a pattern).
--
-- Team semantics follow the gdi13a/gdicov2/gdicov3 port engine:
-- Create/autocreate teams recruit Guard-mission units of the
-- house and otherwise create production demand. Only Guard
-- units are recruitable (TeamClass::Add); InitialGuardUnits
-- below are exactly the placed BadGuy Guard units.
--
-- Base building: SCG41EA places FACT x2, HAND, AFLD, HPAD x3,
-- TMPL, NUKE, HQ and the SW defences, but no PROC and no HARV.
-- The 32 [Base] nodes (location = y<<24 | x<<8, calibrated
-- against SCG13EA) match the placed SW buildings exactly plus
-- the two unplaced PROC sites (12,49) and (10,41) -- the plan
-- builds those first, then restores the SW cluster in INI
-- order (HAND/OBLI/TMPL cells carry the +1 y foundation shift
-- of the importer/audit). One expansion PROC at the
-- south-central field (30,52) follows the two [Base]
-- refineries; it is built exactly once and never rebuilt
-- (reporter playtest 2026-12-22: the map's Tiberium far
-- exceeds what two refineries can work).
-- of the importer/audit). The north-east and north-west
-- clusters have no [Base] nodes and are not rebuilt (TD
-- behaviour); neither FACT has a node, so a destroyed FACT is
-- never rebuilt -- the plan gates on either FACT staying
-- alive (CA.HasConstructionYard / the FACT count check).
--
-- Defence/economy endgame follows the other covert ops
-- (bad-neighborhood, infiltrated, hells-fury), not an all-out
-- attack: pickets on Defend, local campaign-ai response,
-- alert-gated IdleDefense box-gated to the three Nod clusters
-- (SW main base, NE base, NW outpost), Apache upkeep at the
-- placed helipads (released only for combatants inside a box,
-- engaged box-locally -- the dzon flare at WP25 (45,53) sits
-- outside every box and is filtered out regardless), and a
-- lost harvester is replaced (no all-out, no building sales).
--
-- Shared with twist-of-fate.lua: MissionFinished, StartNodAI,
-- StartNodProduction, ActivateNodAutocreate.
local AI = CampaignAI

-- Difficulty matrix (gdi13a/gdicov2 convention, no credit
-- changes: [BadGuy] Credits=110 -> 11000 on every difficulty;
-- [GoodGuy] Credits=30 -> 3000). TD slows AI building construction on
-- easy/normal and skips harvester replacement on easy. Max
-- produced combat units 4/6/12.
local GameDifficulty = Difficulty or "normal"
local DifficultySettings = {
	easy = { rebuildTimeMultiplier = 3, replaceHarvester = false, maxProducedUnits = 4 },
	normal = { rebuildTimeMultiplier = 2, replaceHarvester = true, maxProducedUnits = 6 },
	hard = { rebuildTimeMultiplier = 1, replaceHarvester = true, maxProducedUnits = 12 },
}
local Settings = DifficultySettings[GameDifficulty] or DifficultySettings.normal
-- One helicopter per live helipad (SW x2 + NE/middle = 3
-- pads; reporter playtest 2026-12-22: both helis parked on
-- the same pad while the NE pad stood empty). Easy keeps
-- a single heli.
local MaxHelisByDifficulty = { easy = 1, normal = 3, hard = 3 }
Settings.maxHelis = MaxHelisByDifficulty[GameDifficulty] or 3
local NodStartCash = 11000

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

-- The three Nod clusters (see the header): SW main base,
-- NE base around the "boom" FACT, NW outpost around the
-- "airx" HQ. The dzon flare at WP25 (45,53) and the whole
-- GDI south-east post lie outside all boxes. The
-- expansion refinery field (30,52) deliberately has NO
-- box (reporter playtest 2026-12-22, corrected same day):
-- alerting/helis there turned the whole route into a
-- counterattack zone. Its harvesters get only the local
-- CA response via the refinery damage handler.
local DefenceBoxes = {
	{ minX = 2, maxX = 21, minY = 35, maxY = 61 }, -- SW main base
	{ minX = 23, maxX = 42, minY = 21, maxY = 31 }, -- NE base + ramb approach
	{ minX = 2, maxX = 14, minY = 2, maxY = 8 }, -- NW outpost
}

---@param actor actor
---@return boolean
local function InDefenceBox(actor)
	-- HasProperty guard, not ".Location == nil": in the real
	-- engine, accessing Location on an actor that does not
	-- define it (the hidden per-player 'player' actor, which
	-- Nod.GetActors() includes) throws instead of returning
	-- nil (playtest spam 2026-12-22: "damage-hook ... Actor
	-- 'player' does not define a property 'Location'").
	if actor == nil or not actor.HasProperty("Location") then return false end
	for _, box in ipairs(DefenceBoxes) do
		if actor.Location.X >= box.minX and actor.Location.X <= box.maxX
			and actor.Location.Y >= box.minY and actor.Location.Y <= box.maxY then
			return true
		end
	end
	return false
end


-- Counts as a box intrusion: combatants and buildings only.
-- The dzon drop-zone flare (GDI-owned, WP25 (45,53)) must
-- never release the helicopters (hells-fury round 6); it
-- also sits outside every cluster box here. FLARE has
-- neither AttackMove/Land nor a building trait.




-- Guard-mission BadGuy units only (TeamClass::Add): the 54
-- placed Guard units/infantry (25 vehicles, 29 infantry --
-- Area Guard/Hunt/Sticky units stay passive pickets).
local InitialGuardUnits = {
	Actor115,
	Actor116,
	Actor117,
	Actor118,
	Actor119,
	Actor120,
	Actor121,
	Actor122,
	Actor124,
	Actor127,
	Actor128,
	Actor130,
	Actor131,
	Actor134,
	Actor135,
	Actor146,
	Actor147,
	Actor151,
	Actor152,
	Actor153,
	Actor159,
	Actor160,
	Actor161,
	Actor162,
	Actor163,
	Actor164,
	Actor165,
	Actor166,
	Actor167,
	Actor168,
	Actor169,
	Actor170,
	Actor171,
	Actor172,
	Actor173,
	Actor174,
	Actor175,
	Actor176,
	Actor177,
	Actor178,
	Actor179,
	Actor180,
	Actor181,
	Actor182,
	Actor183,
	Actor184,
	Actor185,
	Actor186,
	Actor195,
	Actor197,
	Actor198,
	Actor204,
	Actor220,
}

-- No hard-mode extra pickets (reporter decision
-- 2026-12-22, corrected same day): placed unit counts
-- stay at the original values on every difficulty. The
-- hard adjustment is production-side only (standing
-- STNK/LTNK top-up below), so hard attacks still run
-- with stealth tanks and tanks without flooding the
-- map at mission start.

local HardRageWatched = {}

local TeamCreations = {}

-- Attack durations are the INI mission values (in 6 s TeamTime
-- units) times six, as in the gdi13a port.
local TeamDefs = {
	asslt = {
		name = "asslt",
		composition = { { "ltnk", 2 }, { "mlrs", 1 } },
		steps = {
			{ kind = "move", cell = waypoint10.Location, attack = true },
			{ kind = "move", cell = waypoint7.Location, attack = true },
			{ kind = "move", cell = waypoint8.Location, attack = true },
			{ kind = "attack", target = "base", seconds = 180 },
		},
	},
	bikes = {
		name = "bikes",
		composition = { { "e4", 2 }, { "bike", 1 } },
		steps = {
			{ kind = "attack", target = "base", seconds = 120 },
		},
	},
	stealth = {
		name = "stealth",
		composition = { { "stnk", 2 } },
		steps = {
			{ kind = "move", cell = waypoint5.Location, attack = true },
			{ kind = "move", cell = waypoint9.Location, attack = true },
			{ kind = "move", cell = waypoint2.Location, attack = true },
			{ kind = "attack", target = "units", seconds = 180 },
		},
	},
	bikepat = {
		name = "bikepat",
		composition = { { "bike", 3 } },
		steps = {
			{ kind = "move", cell = waypoint5.Location },
			{ kind = "move", cell = waypoint6.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint8.Location },
			{ kind = "move", cell = waypoint7.Location },
		},
		-- Loop:0 -> the patrol repeats from its first step.
		loopTo = 1,
	},
	aslt2 = {
		name = "aslt2",
		composition = { { "ltnk", 2 }, { "arty", 2 } },
		steps = {
			{ kind = "move", cell = waypoint5.Location, attack = true },
			{ kind = "move", cell = waypoint7.Location, attack = true },
			{ kind = "attack", target = "base", seconds = 180 },
		},
	},
	grunts = {
		name = "grunts",
		composition = { { "e1", 1 }, { "e3", 2 }, { "e4", 2 } },
		steps = {
			{ kind = "attack", target = "base", seconds = 180 },
		},
	},
	beavis = {
		name = "beavis",
		composition = { { "ftnk", 2 }, { "bike", 1 } },
		steps = {
			{ kind = "move", cell = waypoint10.Location, attack = true },
			{ kind = "move", cell = waypoint7.Location, attack = true },
			{ kind = "attack", target = "units", seconds = 180 },
		},
	},
	butthd = {
		name = "butthd",
		composition = { { "e3", 2 }, { "e6", 2 } },
		steps = {
			{ kind = "attack", target = "base", seconds = 180 },
		},
	},
	aslt3 = {
		name = "aslt3",
		composition = { { "bggy", 3 } },
		steps = {
			{ kind = "attack", target = "base", seconds = 180 },
		},
	},
}
local AutoTeamOrder = { "asslt", "bikes", "stealth", "bikepat", "aslt2", "grunts", "beavis", "butthd", "aslt3" }
-- MaxAllowed exactly as in the original [TeamTypes] (field 10).
local AutoMaxAllowed = { asslt = 2, bikes = 2, stealth = 1, bikepat = 1, aslt2 = 2, grunts = 3, beavis = 2, butthd = 2, aslt3 = 1 }
local InfantryOrder = { "e1", "e3", "e4", "e6" }
local VehicleOrder = { "bike", "ltnk", "ftnk", "stnk", "bggy", "arty", "mlrs" }
local KindOrder = {
	e1 = 1, e3 = 2, e4 = 3, e6 = 4,
	bike = 1, ltnk = 2, ftnk = 3, stnk = 4, bggy = 5, arty = 6, mlrs = 7,
}

local BasePlan = {
	{ "proc", 12, 49 },
	{ "proc", 10, 41 },
	{ "proc", 30, 52 },
	{ "nuk2", 9, 56 },
	{ "afld", 13, 54 },
	{ "hand", 16, 47 },
	{ "silo", 14, 44 },
	{ "silo", 14, 41 },
	{ "silo", 16, 42 },
	{ "nuk2", 7, 47 },
	{ "nuk2", 4, 45 },
	{ "sam", 5, 42 },
	{ "sam", 17, 44 },
	{ "sam", 15, 38 },
	{ "sam", 8, 60 },
	{ "sam", 17, 56 },
	{ "tmpl", 6, 51 },
	{ "nuk2", 6, 54 },
	{ "nuk2", 10, 53 },
	{ "obli", 9, 55 },
	{ "obli", 16, 37 },
	{ "nuk2", 11, 58 },
	{ "nuk2", 9, 50 },
	{ "nuk2", 12, 46 },
	{ "obli", 18, 54 },
	{ "obli", 19, 45 },
	{ "obli", 7, 45 },
	{ "silo", 16, 57 },
	{ "gun", 12, 57 },
	{ "gun", 15, 43 },
	{ "gun", 9, 42 },
	{ "gun", 11, 48 },
	{ "hq", 13, 57 },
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
					-- attacking (butthd's E6 contingent).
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
	local need = { e1 = 0, e3 = 0, e4 = 0, e6 = 0 }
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

	-- Prebuilt-quota autocreate infantry teams (bikes,
	-- grunts, butthd -- the gdicov3 auto5 pattern applied to
	-- this mission's infantry teams). HOUSE.CPP caps the
	-- running counter at 5 after each prebuilt class.
	local prebuilt = { TeamDefs.bikes, TeamDefs.grunts, TeamDefs.butthd }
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

-- Standing armour (gdi15 pattern; hard only in this
-- mission): keep this many produced, unclaimed vehicles
-- topped up continuously so attack teams launch with
-- tanks/stealth tanks instead of waiting on demand
-- production from a drained pool (reporter decision
-- 2026-12-22). Easy/Normal stay demand-only.
local StandingVehicles = {
	easy = {},
	normal = {},
	hard = { ltnk = 3, bggy = 2, arty = 2, ftnk = 2, stnk = 2 },
}

local function VehicleNeed()
	local need = { bike = 0, ltnk = 0, ftnk = 0, stnk = 0, bggy = 0, arty = 0, mlrs = 0 }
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
	local standing = StandingVehicles[GameDifficulty] or {}
	local producedUnclaimed = {}
	for key, actor in pairs(ProducedUnits) do
		if AI.IsAliveAndInWorld(actor) and Claims[key] == nil and standing[actor.Type] ~= nil then
			producedUnclaimed[actor.Type] = (producedUnclaimed[actor.Type] or 0) + 1
		end
	end
	for kind, target in pairs(standing) do
		local deficit = target - (producedUnclaimed[kind] or 0)
		if need[kind] ~= nil and deficit > need[kind] then
			need[kind] = deficit
		end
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

local function FirstLiveHand()
	return FirstLive("hand")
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
		and AI.ReplaceHarvester(nodBase, { harvesterProductionKind = "afld", harvestersPerRefinery = 2 }) then
		return
	end
	if ProducedCombatUnitCount() >= Settings.maxProducedUnits then return end
	TryBuild(factory, VehicleOrder, VehicleNeed())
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

-- Expansion refinery at the south-central field
-- (reporter playtest 2026-12-22: the map carries far
-- more Tiberium than two refineries can work). Built
-- exactly once via the plan; after destruction it is
-- never rebuilt (unlike the [Base] sites).
local ExpansionProcKey = PlanKey("proc", 30, 52)
local NeverRebuildEntries = {}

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
				local builtKey = PlanKey(building.Type, building.Location.X, building.Location.Y)
				BuiltOnceEntries[builtKey] = true
				if builtKey == ExpansionProcKey then
					NeverRebuildEntries[builtKey] = true
				end
			end
		end,
	}

	for _, entry in ipairs(BasePlan) do
		if AI.BuildingAt(entry[1], entry[2], entry[3]) == nil
			and not NeverRebuildEntries[PlanKey(entry[1], entry[2], entry[3])] then
			-- A failed attempt (funds, site blocked, another
			-- build in flight) does not stall the whole plan
			-- behind the first missing entry: the scan
			-- continues so cheaper later entries can proceed
			-- (gdicov3 round 3). The difficulty build gap
			-- applies to genuine rebuilds only, so the two
			-- initial PROC builds queue back-to-back.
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

local function EconomyTick()
	AI.MaintainHarvesters(nodBase, { harvestersPerRefinery = 2 })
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




-- Pad with the fewest helis based at it (a heli counts
-- toward its nearest pad), so upkeep spreads across pads
-- instead of stacking every helicopter on the first pad.


-- Twist-of-fate ApacheGuard pattern, deterministic 30 s tick:
-- released helicopters hunt, quiet ones return to their pad.
-- Hard-mode raid waves (gdi15 pattern, reporter
-- decision 2026-12-22): periodic attack groups --
-- stealth tanks first, then tanks and other armour --
-- sent against the player's base. The group grows by
-- one every growEvery seconds up to maxBonus extra
-- units while the cooldown shrinks (gdi15a hard
-- tuning). Hard only; Easy/Normal rely on the
-- autocreate teams alone. Raids launch as ordinary
-- teams (dynamic composition from the recruitable
-- pool: placed Guard units + produced standing
-- armour), so team cleanup releases survivors back
-- to the pool after the raid -- sentinel claims must
-- never leak (reporter playtest 2026-12-22).
local RaidTuning = {
	startsAt = 480, size = 6, cooldown = 80,
	growEvery = 120, maxBonus = 6, shrink = 8, minCooldown = 32,
}
local RaidKindOrder = { "stnk", "ltnk", "ftnk", "bggy", "arty", "mlrs", "bike" }
local RaidCooldownUntil = 0

---@param gameTime any
local function RaidTierAt(gameTime)
	local minutes = math.floor(gameTime / DateTime.Seconds(60))
	local elapsed = minutes - math.floor(RaidTuning.startsAt / 60)
	if elapsed < 0 then elapsed = 0 end
	local steps = math.min(RaidTuning.maxBonus, math.floor(elapsed / RaidTuning.growEvery))
	return RaidTuning.size + steps,
		math.max(RaidTuning.minCooldown, RaidTuning.cooldown - RaidTuning.shrink * steps)
end

local function RaidTick()
	if MissionFinished or GameDifficulty ~= "hard" then return end
	local now = DateTime.GameTime
	if now < DateTime.Seconds(RaidTuning.startsAt) or now < RaidCooldownUntil then return end

	local size, cooldown = RaidTierAt(now)
	local composition = {}
	local remaining = size
	for _, kind in ipairs(RaidKindOrder) do
		if remaining <= 0 then break end
		local take = math.min(UnteamedCount(kind), remaining)
		if take > 0 then
			composition[#composition + 1] = { kind, take }
			remaining = remaining - take
		end
	end

	if size - remaining < 3 then
		RaidCooldownUntil = now + DateTime.Seconds(15)
		return
	end

	local team = NewTeam({
		name = "raid",
		composition = composition,
		steps = { { kind = "attack", target = "base", seconds = 120 } },
	})
	Teams[#Teams + 1] = team
	TryFillTeam(team)
	if team.full then
		StartTeamRoute(team)
		RaidCooldownUntil = now + DateTime.Seconds(cooldown)
	else
		RemoveTeam(team)
		RaidCooldownUntil = now + DateTime.Seconds(15)
	end
end



---@param gdi player
---@param nod player
function StartNodAI(gdi, nod)
	if Started then return end
	Started = true
	GDI, Nod = gdi, nod
	Nod.Cash = NodStartCash

	-- Bounds 2,2,60,60 from [MAP] (X=2, Y=2, 60x60): playable
	-- cells x 2..61, y 2..61.

	nodBase = AI.NewBase({
		player = Nod,
		yard = { 12, 49 },
		defenderReserve = 0,
		baseRadius = 32,
	})

	local excludeClaimed = function(actor)
		if not AI.IsAliveAndInWorld(actor) then return false end
		return Claims[actor.ActorID] ~= nil
	end

	-- Damage/repair context (bad-neighborhood pattern): local
	-- response radius 18/10 via campaign-ai, box-gated alert.
	-- Core-building damage (proc/fact) throws the all-out
	-- base defence including claimed units (CA.StartBaseDefense;
	-- reporter playtest 2026-12-22: garrisons stood idle while
	-- the base burned). Last-harvester loss is covered by the
	-- economy tick (CA.CheckLastHarvesterAllOut).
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
		boxes = DefenceBoxes,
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
		-- Two harvesters per refinery (reporter playtest
		-- 2026-12-22: one per refinery was too weak -- a
		-- single harvester kill with a drained cash pool
		-- meant no replacement (CA Funds < harv cost gate)
		-- and a dead economy. Two per refinery doubles
		-- income and leaves working harvesters after a loss.
		harvestersPerRefinery = 2,
	})
	AI.AdoptFreeHarvesters(nodBase)
	for _, harv in ipairs(Nod.GetActorsByType("harv")) do
		if AI.IsAliveAndInWorld(harv) then
			AI.TrackHarvester(nodBase, harv)
			AI.StartHarvester(harv, nodBase)
		end
	end
	for _, actor in ipairs(Nod.GetActors()) do
		-- Skip the hidden per-player actor (no Location trait):
		-- it must not carry a damage handler whose box test
		-- would throw in the real engine (playtest 2026-12-22).
		if AI.IsAliveAndInWorld(actor) and actor.HasProperty("Location") then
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
	-- keeps captures outside the clusters from releasing the
	-- base defence.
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
	-- The rebuild plan runs from the start: SCG41EA places no
	-- PROC, so the economy exists only once the plan has built
	-- the two [Base] refineries (the `prod` trigger gates unit
	-- production below, not base construction).
	AI.RepeatingTick(5, RebuildTick, nil, IsDone)()
	AI.RepeatingTick(15, EconomyTick, nil, IsDone)()
	-- Helicopter upkeep + guard via campaign-ai (consolidated
	-- 2026-12-22): upkeep runs from mission start (reporter
	-- playtest: pads stood empty until the prod trigger);
	-- per-pad loss cooldown + contested-pad block live in
	-- CA.MaintainHelis. Ground/aircraft unit production
	-- stays prod-gated via HandTick/AirfieldTick.
	AI.RepeatingTick(30, function()
		AI.MaintainHelis(nodBase, heliCtx)
	end, nil, IsDone)()
	AI.RepeatingTick(10, RaidTick,
		function() return GameDifficulty == "hard" end, IsDone)()
	AI.RepeatingTick(10, function()
		AI.HeliGuard(nodBase, heliCtx)
	end, nil, IsDone)()
end

function StartNodProduction()
	if MissionFinished then return end
	ProductionStarted = true
end

