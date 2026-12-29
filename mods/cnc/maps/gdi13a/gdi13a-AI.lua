--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   as published by the Free Software Foundation, either version 3 of
   the License, or (at your option) any later version. For more
   information, see COPYING.
]]

-- Nod AI for GDI mission 13a, Ion Cannon Strike (SCG13EA.INI).
-- SCG13EB is byte-identical to SCG13EA, so only this (13a) entry
-- is shipped; there is no separate gdi13b-AI.lua.
--
-- Original time unit is 6 s per Time step. [Triggers] mapping (gdi13a.lua):
--   prod    Time 5    Nod production from 30 s.
--   grd1    Time 4    Create Team grd1 at 24 s (LTNK patrol, Loop:0).
--   auto    Time 50   Autocreate teams auto1-auto9 from 300 s; auto7
--           (FTNK) has MaxAllowed=0 in the original data and is never
--           created (kept in TeamDefs so the audit stays complete).
--   atk1-4  Player Enters -> Create Team nod1/nod3/nod2/nod2.
--   grd2    Player Enters -> Create Team grd2.
--   chn1    Time 450 / Destroyed chn2 NUK2 -> SendNodChinook (E6 x3 drop
--           at waypoint 10, then Attack Base for 300 s).
--   hunt    Destroyed on all six tagged buildings -> StartAllHunt.
-- chn2 (E3/E4/TRAN drop) is defined in [TeamTypes] but referenced by no
-- trigger (the chn2 trigger itself reinforces chn1); it is kept in
-- TeamDefs without being wired (dead TeamType).
-- nod1, nod2, auto3 and auto4 are IsPrebuilt=1 and supply the production
-- quota (HouseClass::Suggest_New_Object); the other teams only create
-- demand while they exist and are below strength.
--
-- Loop targets follow the gdi08a/gdi09/gdi11 convention: Loop:N resumes
-- at step N (0 = first step), so grd1 (Loop:0) repeats its patrol from
-- the first Move step. grd2 has no loop in the original.
--
-- Only Guard-mission units are recruitable (TeamClass::Add rejects Area
-- Guard, Hunt, Sticky, Sleep and Harvest). InitialGuardUnits below are
-- the Guard units by map actor; everything else must be produced. The
-- Area Guard vehicles/infantry and both HARV stay passive pickets.
--
-- Shared with gdi13a.lua: MissionFinished, StartNodAI, StartNodProduction,
-- ActivateNodAutocreate, StartNodTeam, StartAllHunt, SendNodChinook.
local AI = CampaignAI

-- Difficulty follows the campaign ScriptLobbyDropdown convention (gdi04b):
-- TD slows AI building construction on easy/normal (TechnoTypeClass::Raw_Cost)
-- and skips harvester replacement on easy (HouseClass::Suggest_New_Object).
-- Max produced combat units: 4/6/12 (hard raised by playtest feedback). Nod start cash is fixed by the
-- original mission data: [BadGuy] Credits=40 -> 4000.
local GameDifficulty = Difficulty or "normal"
local DifficultySettings = {
	easy = { rebuildTimeMultiplier = 3, replaceHarvester = false, maxProducedUnits = 4 },
	normal = { rebuildTimeMultiplier = 2, replaceHarvester = true, maxProducedUnits = 6 },
	hard = { rebuildTimeMultiplier = 1, replaceHarvester = true, maxProducedUnits = 12 },
}
local Settings = DifficultySettings[GameDifficulty] or DifficultySettings.normal
local NodStartCash = 4000

local GDI
local Nod
local nodBase
local ctx
local Started = false
local ProductionStarted = false
local AutocreateActive = false
local Teams = {}
local Recruitable = {}
local Claims = {}
local ProducedUnits = {}
local NextRebuildTime = 0
local AllHunting = false
local CompleteAllOutStarted = false
local ChinookSent = false
local ChinookPassengers = {}
local ChinookAttackUntil = 0
-- North house-edge entry for the chn1 TRAN, aligned with waypoint 10
-- (58,42): the BadGuy edge is North, waypoint 10 is the TD Unload cell.
local NorthEntry = CPos.New(58, 1)

-- Guard-mission units only (TeamClass::Add): LTNK Actor290 (38,14) and
-- Actor291 (39,14) plus BGGY Actor293 (23,13) and Actor294 (24,13) are
-- the only Guard-mission units on the map. The Area Guard FTNK/LTNK/BGGY/
-- ARTY/E3 pickets and the Harvest-mission E3 and HARV stay passive
-- outside the team pool; all E1/E3/E4 team infantry must be produced.
local InitialGuardUnits = {
	Actor290, Actor291,
	Actor293, Actor294,
}

-- Hard-only extra map pickets (Nutzer-Vorgabe, gdi12): double all Nod
-- combat units placed on the map (vehicles + infantry, without HARV/MCV).
-- Every Nod combat map unit gets one duplicate on the nearest free
-- neighbouring cell next to it, Defend stance, not part of the team
-- recruitment pool. 15 extra (9 vehicles + 6 E3) -> 30 combat units.
local HardExtraPlan = {
	{ "arty", 30, 36, 512 }, -- Actor287 30,35
	{ "ftnk", 49, 23, 640 }, -- Actor288 49,24
	{ "ftnk", 50, 27, 640 }, -- Actor289 50,28
	{ "ltnk", 38, 13, 0 }, -- Actor290 38,14
	{ "ltnk", 39, 13, 0 }, -- Actor291 39,14
	{ "ltnk", 23, 6, 0 }, -- Actor292 24,6
	{ "bggy", 23, 12, 0 }, -- Actor293 23,13
	{ "bggy", 24, 12, 0 }, -- Actor294 24,13
	{ "bggy", 38, 8, 0 }, -- Actor295 38,7
	{ "e3", 18, 36, 0 }, -- Actor300 18,37 (Harvest post)
	{ "e3", 15, 33, 0 }, -- Actor301 15,34
	{ "e3", 16, 33, 0 }, -- Actor302 16,34
	{ "e3", 17, 33, 0 }, -- Actor303 17,34
	{ "e3", 55, 22, 0 }, -- Actor304 55,23
	{ "e3", 54, 22, 0 }, -- Actor305 54,23
}
local HardExtraUnits = {}
local HardRageWatched = {}

local TeamCreations = {}

local TeamDefs = {
	nod1 = {
		name = "nod1",
		composition = { { "e3", 2 }, { "bggy", 1 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint2.Location },
			{ kind = "move", cell = waypoint3.Location },
			{ kind = "move", cell = waypoint4.Location },
			{ kind = "move", cell = waypoint5.Location },
			{ kind = "attack", target = "units", seconds = 240 },
		},
	},
	nod2 = {
		name = "nod2",
		composition = { { "e3", 3 }, { "e4", 3 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint2.Location },
			{ kind = "move", cell = waypoint3.Location },
			{ kind = "move", cell = waypoint4.Location },
			{ kind = "move", cell = waypoint5.Location },
			{ kind = "attack", target = "base", seconds = 300 },
		},
	},
	nod3 = {
		name = "nod3",
		composition = { { "e1", 2 }, { "ltnk", 2 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint6.Location },
			{ kind = "move", cell = waypoint7.Location },
			{ kind = "move", cell = waypoint8.Location },
			{ kind = "attack", target = "base", seconds = 300 },
		},
	},
	chn1 = {
		name = "chn1",
		composition = { { "e6", 3 }, { "tran", 1 } },
		steps = {
			{ kind = "move", cell = waypoint10.Location },
			{ kind = "unload", cell = waypoint10.Location },
			{ kind = "attack", target = "base", seconds = 300 },
		},
	},
	chn2 = {
		name = "chn2",
		composition = { { "e3", 3 }, { "e4", 2 }, { "tran", 1 } },
		steps = {
			{ kind = "move", cell = waypoint10.Location },
			{ kind = "unload", cell = waypoint10.Location },
			{ kind = "attack", target = "base", seconds = 300 },
		},
	},
	auto1 = {
		name = "auto1",
		composition = { { "ltnk", 2 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint2.Location },
			{ kind = "move", cell = waypoint3.Location },
			{ kind = "move", cell = waypoint4.Location },
			{ kind = "move", cell = waypoint5.Location },
			{ kind = "attack", target = "base", seconds = 300 },
		},
	},
	auto2 = {
		name = "auto2",
		composition = { { "e4", 2 }, { "ltnk", 1 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint6.Location },
			{ kind = "move", cell = waypoint7.Location },
			{ kind = "move", cell = waypoint8.Location },
			{ kind = "attack", target = "units", seconds = 240 },
		},
	},
	auto3 = {
		name = "auto3",
		composition = { { "e1", 2 }, { "e3", 2 }, { "e4", 2 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint2.Location },
			{ kind = "move", cell = waypoint3.Location },
			{ kind = "move", cell = waypoint4.Location },
			{ kind = "move", cell = waypoint5.Location },
			{ kind = "attack", target = "units", seconds = 300 },
		},
	},
	auto4 = {
		name = "auto4",
		composition = { { "e1", 3 }, { "e3", 2 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint6.Location },
			{ kind = "move", cell = waypoint7.Location },
			{ kind = "move", cell = waypoint8.Location },
			{ kind = "attack", target = "base", seconds = 240 },
		},
	},
	auto5 = {
		name = "auto5",
		composition = { { "e3", 3 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint2.Location },
			{ kind = "move", cell = waypoint3.Location },
			{ kind = "move", cell = waypoint4.Location },
			{ kind = "move", cell = waypoint5.Location },
			{ kind = "attack", target = "base", seconds = 300 },
		},
	},
	auto6 = {
		name = "auto6",
		composition = { { "arty", 2 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint6.Location },
			{ kind = "move", cell = waypoint7.Location },
			{ kind = "move", cell = waypoint8.Location },
			{ kind = "attack", target = "base", seconds = 300 },
		},
	},
	auto7 = {
		name = "auto7",
		composition = { { "ftnk", 1 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint2.Location },
			{ kind = "move", cell = waypoint3.Location },
			{ kind = "move", cell = waypoint4.Location },
			{ kind = "move", cell = waypoint5.Location },
			{ kind = "attack", target = "units", seconds = 300 },
		},
	},
	auto8 = {
		name = "auto8",
		composition = { { "e1", 2 }, { "ltnk", 1 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint6.Location },
			{ kind = "move", cell = waypoint7.Location },
			{ kind = "move", cell = waypoint8.Location },
			{ kind = "attack", target = "units", seconds = 300 },
		},
	},
	auto9 = {
		name = "auto9",
		composition = { { "ltnk", 1 }, { "bggy", 1 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint2.Location },
			{ kind = "move", cell = waypoint3.Location },
			{ kind = "move", cell = waypoint4.Location },
			{ kind = "move", cell = waypoint5.Location },
			{ kind = "attack", target = "base", seconds = 300 },
		},
	},
	grd1 = {
		name = "grd1",
		composition = { { "ltnk", 1 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "guard", seconds = 12 },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "guard", seconds = 12 },
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "guard", seconds = 12 },
			{ kind = "move", cell = waypoint6.Location },
			{ kind = "guard", seconds = 12 },
			{ kind = "move", cell = waypoint7.Location },
			{ kind = "guard", seconds = 12 },
			{ kind = "move", cell = waypoint6.Location },
			{ kind = "guard", seconds = 12 },
		},
		-- Loop:0 -> first step (gdi08a/gdi09/gdi11 convention).
		loopTo = 1,
	},
	grd2 = {
		name = "grd2",
		composition = { { "bggy", 2 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint11.Location },
			{ kind = "move", cell = waypoint12.Location },
			{ kind = "guard", seconds = 300 },
		},
	},
}
local AutoTeamOrder = { "auto1", "auto2", "auto3", "auto4", "auto5", "auto6", "auto7", "auto8", "auto9" }
-- auto7 MaxAllowed=0 in the original [TeamTypes]: TeamTime never creates it.
local AutoMaxAllowed = { auto1 = 1, auto2 = 1, auto3 = 1, auto4 = 1, auto5 = 1, auto6 = 1, auto7 = 0, auto8 = 1, auto9 = 1 }
local InfantryOrder = { "e1", "e3", "e4" }
local VehicleOrder = { "bggy", "ltnk", "arty", "ftnk" }
local KindOrder = { e1 = 1, e3 = 2, e4 = 3, bggy = 1, ltnk = 2, arty = 3, ftnk = 4 }

-- [Base] (27 nodes), in the original node order. The campaign AI rebuilds
-- holes at the exact node coordinates (BUILDING.CPP Exit_Object,
-- GAME_NORMAL). hand/obli nodes use the shifted TD-foundation/OpenRA
-- cells (raw anchors +1 row, like the imported map actors). The south
-- HAND (34,27) is deliberately absent: it is not in [Base] and is never
-- rebuilt, although the live south HAND still produces infantry.
local BasePlan = {
	{ "silo", 37, 28 },
	{ "silo", 39, 28 },
	{ "hand", 34, 8 },
	{ "nuk2", 24, 10 },
	{ "nuk2", 38, 25 },
	{ "nuk2", 36, 25 },
	{ "nuk2", 22, 7 },
	{ "nuk2", 24, 7 },
	{ "nuk2", 22, 10 },
	{ "afld", 29, 9 },
	{ "sam", 35, 14 },
	{ "sam", 25, 14 },
	{ "silo", 41, 6 },
	{ "silo", 41, 8 },
	{ "silo", 39, 30 },
	{ "silo", 41, 10 },
	{ "silo", 39, 7 },
	{ "silo", 37, 30 },
	{ "proc", 31, 25 },
	{ "proc", 38, 9 },
	{ "fact", 31, 6 },
	{ "gun", 34, 16 },
	{ "gun", 27, 16 },
	{ "gun", 29, 4 },
	{ "gun", 35, 4 },
	{ "obli", 34, 13 },
	{ "obli", 27, 13 },
}

-- Southern base (map buildings): south PROC/HAND, both south NUK2,
-- all four south SILOs, both south SAMs and both south GUNs. Once
-- every one of them is dead or no longer owned by Nod, the southern
-- cluster counts as wiped out: CheckSouthBaseGone drops its [Base]
-- nodes (y >= 25; every north node is y <= 16) from the rebuild
-- plan, so the AI stops rebuilding SILOs (and the south PROC/NUK2)
-- at the ruined base while the north FACT is still alive.
local SouthBaseBuildings = { Actor237, Actor242, Actor243, Actor256, Actor238, Actor239, Actor252, Actor255, Actor233, Actor234, Actor235, Actor236 }
local SouthBaseGone = false

local function CheckSouthBaseGone()
	if SouthBaseGone then return end
	for _, building in ipairs(SouthBaseBuildings) do
		if AI.IsAliveAndInWorld(building) and building.Owner == Nod then return end
	end
	SouthBaseGone = true
	local kept = {}
	for _, entry in ipairs(BasePlan) do
		if entry[3] < 25 then kept[#kept + 1] = entry end
	end
	BasePlan = kept
end

local SupportQueue = { silo = true, gun = true, obli = true, sam = true }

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

---@param team actor[]
local function TryFillTeam(team)
	if team.started then return end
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
	elseif step.kind == "guard" then
		for _, entry in ipairs(members) do
			if entry.actor.HasProperty("Stop") then entry.actor.Stop() end
			if entry.actor.HasProperty("Stance") then entry.actor.Stance = "Defend" end
		end
		Trigger.AfterDelay(DateTime.Seconds(step.seconds), nextStep)
	elseif step.kind == "unload" then
		-- Only documented for the chn1/chn2 TeamTypes (never routed as a
		-- normal team; the drop itself is SendNodChinook below).
		nextStep()
	elseif step.kind == "invalid" then
		nextStep()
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
	local need = { e1 = 0, e3 = 0, e4 = 0 }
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

	-- IsPrebuilt=1 in [TeamTypes] (nod1, nod2, auto3, auto4, in that
	-- order). HOUSE.CPP caps the running counter at 5 after each prebuilt
	-- class, not just the prebuilt value. Vehicle entries of prebuilt
	-- teams (nod1 BGGY) are handled by VehicleNeed demand, not here.
	local prebuilt = { TeamDefs.nod1, TeamDefs.nod2, TeamDefs.auto3, TeamDefs.auto4 }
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
	local need = { bggy = 0, ltnk = 0, arty = 0, ftnk = 0 }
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
	CheckSouthBaseGone()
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
	if MissionFinished or AllHunting or CompleteAllOutStarted then return end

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
			if team.full then StartTeamRoute(team) end
		end
	end
end

local function IsDone()
	return MissionFinished
end

function ActivateNodAutocreate()
	if MissionFinished then return end
	AutocreateActive = true
end


local function HuntTick()
	if MissionFinished or not AllHunting then return end
	for _, unit in ipairs(Nod.GetGroundAttackers()) do
		if AI.IsAliveAndInWorld(unit) and unit.Type ~= "harv" and unit.Type ~= "mcv" and unit.IsIdle then
			local key = unit.ActorID
			if Claims[key] == nil then
				if unit.HasProperty("Stance") then unit.Stance = "AttackAnything" end
				AI.OrderAttackBase(unit, ctx)
			end
		end
	end
end

local ChinookCaptureClaims = {}

-- E6 engineers are unarmed: the original Attack Base order means
-- capturing the nearest capturable GDI structure
-- (CA.CaptureWithEngineers, deceit/nod07 pattern). AttackMove /
-- OrderAttackBase alone does nothing for an engineer.
---@param passenger actor
local function OrderChinookPassenger(passenger)
	if not AI.IsAliveAndInWorld(passenger) then return end
	if passenger.HasProperty("Stance") then passenger.Stance = "AttackAnything" end
	if passenger.HasProperty("Capture") then
		AI.CaptureWithEngineers({ passenger }, GDI, {
			claims = ChinookCaptureClaims,
			context = ctx,
			---@param unit actor
			onNoTarget = function(unit)
				AI.OrderAttackBase(unit, ctx)
			end,
		})
	else
		AI.OrderAttackBase(passenger, ctx)
	end
end

local function ChinookAttackTick()
	if MissionFinished or not ChinookSent then return end
	if DateTime.GameTime > ChinookAttackUntil then return end
	for _, unit in ipairs(ChinookPassengers) do
		if AI.IsAliveAndInWorld(unit) and unit.IsIdle then
			OrderChinookPassenger(unit)
		end
	end
end

-- All-out attack (gdi11 pattern, here on every difficulty): a core
-- base building damaged by GDI, or the loss of the last harvester,
-- sends every unclaimed Nod ground attacker (except HARV/MCV) at
-- the GDI base, one-shot, with idle units re-ordered every 10 s.
-- Claimed team members keep their routes; production continues.
-- Outlying defenses (SAM/GUN/OBLI) and BIO do not count as an
-- attack on the base.
local AllOutStarted = false
local TrackedHarvesterKills = {}

local CoreBaseTypes = { fact = true, hand = true, proc = true, afld = true, nuk2 = true, silo = true }

---@param actor actor
---@return boolean
local function IsCoreBaseBuilding(actor)
	return actor ~= nil and actor.Owner == Nod and CoreBaseTypes[actor.Type] == true
end

---@return integer
local function LiveHarvesterCount()
	local count = 0
	for _, harv in ipairs(Nod.GetActorsByType("harv")) do
		if AI.IsAliveAndInWorld(harv) then count = count + 1 end
	end
	return count
end

local function StartAllOut()
	if AllOutStarted or MissionFinished then return end
	AllOutStarted = true
	for _, unit in ipairs(Nod.GetGroundAttackers()) do
		if AI.IsAliveAndInWorld(unit) and unit.Type ~= "harv" and unit.Type ~= "mcv" then
			local key = unit.ActorID
			if Claims[key] == nil then
				if unit.HasProperty("Stop") then unit.Stop() end
				if unit.HasProperty("Stance") then unit.Stance = "AttackAnything" end
				AI.OrderAttackBase(unit, ctx)
			end
		end
	end
end

-- Hard-only escalation: attacking the Bio-Research Laboratory starts
-- the complete all-out. Unlike StartAllOut, every team is disbanded
-- (RemoveTeam clears the claims), so claimed units join in, and no
-- new teams are created afterwards (`CompleteAllOutStarted` gates
-- StartNodTeam/TeamTimeTick). Production continues; newly produced
-- unclaimed units are picked up by AllOutTick.
local function StartCompleteAllOut()
	if CompleteAllOutStarted or MissionFinished then return end
	if GameDifficulty ~= "hard" then return end
	CompleteAllOutStarted = true
	AllOutStarted = true
	for index = #Teams, 1, -1 do
		RemoveTeam(Teams[index])
	end
	for _, unit in ipairs(Nod.GetGroundAttackers()) do
		if AI.IsAliveAndInWorld(unit) and unit.Type ~= "harv" and unit.Type ~= "mcv" then
			if unit.HasProperty("Stop") then unit.Stop() end
			if unit.HasProperty("Stance") then unit.Stance = "AttackAnything" end
			AI.OrderAttackBase(unit, ctx)
		end
	end
end

local function AllOutTick()
	if MissionFinished or not AllOutStarted then return end
	for _, unit in ipairs(Nod.GetGroundAttackers()) do
		if AI.IsAliveAndInWorld(unit) and unit.IsIdle and unit.Type ~= "harv" and unit.Type ~= "mcv" then
			local key = unit.ActorID
			if Claims[key] == nil then
				if unit.HasProperty("Stance") then unit.Stance = "AttackAnything" end
				AI.OrderAttackBase(unit, ctx)
			end
		end
	end
end

---@param harv actor
local function WatchHarvester(harv)
	if not AI.IsAliveAndInWorld(harv) then return end
	local key = harv.ActorID
	if TrackedHarvesterKills[key] then return end
	TrackedHarvesterKills[key] = true
	Trigger.OnKilled(harv, function()
		TrackedHarvesterKills[key] = nil
		if MissionFinished then return end
		if LiveHarvesterCount() == 0 then StartAllOut() end
	end)
end

local function WatchHarvesters()
	for _, harv in ipairs(Nod.GetActorsByType("harv")) do
		WatchHarvester(harv)
	end
end

function StartAllHunt()
	if MissionFinished or AllHunting then return end
	AllHunting = true
	for _, unit in ipairs(Nod.GetGroundAttackers()) do
		if AI.IsAliveAndInWorld(unit) and unit.Type ~= "harv" and unit.Type ~= "mcv" then
			local key = unit.ActorID
			if Claims[key] == nil then
				if unit.HasProperty("Stop") then unit.Stop() end
				if unit.HasProperty("Stance") then unit.Stance = "AttackAnything" end
				AI.OrderAttackBase(unit, ctx)
			end
		end
	end
end

-- chn1 reinforcement: E6 x3 in a TRAN from the north edge to waypoint 10
-- (58,42), unloading there and attacking the GDI base for Attack Base:50
-- (300 s). Sent at most once: the Time-450 trigger, the chn2 NUK2 losses
-- and this guard together model the original single Persist=0 drop.
function SendNodChinook()
	if MissionFinished or ChinookSent then return end
	ChinookSent = true
	Media.PlaySpeechNotification(Nod, "Reinforce")
	local result = Reinforcements.ReinforceWithTransport(Nod, "tran",
		{ "e6", "e6", "e6" },
		{ NorthEntry, waypoint10.Location }, { NorthEntry })
	local tran = result[1]
	Trigger.OnPassengerExited(tran, function(_, passenger)
		if MissionFinished or passenger == nil or passenger.IsDead then return end
		ChinookPassengers[#ChinookPassengers + 1] = passenger
		if passenger.HasProperty("Stance") then passenger.Stance = "AttackAnything" end
		-- OnPassengerExited fires before the passenger joins the world;
		-- defer the attack order by one tick (deceit pattern).
		-- Deferred one tick: OnPassengerExited fires before the engine
		-- adds the passenger to the world (IsInWorld == false in the
		-- callback), so no IsLive-gated order may run synchronously.
		Trigger.AfterDelay(0, function()
			if MissionFinished then return end
			OrderChinookPassenger(passenger)
		end)
	end)
	ChinookAttackUntil = DateTime.GameTime + DateTime.Seconds(300)
end

---@param gdi player
---@param nod player
function StartNodAI(gdi, nod)
	if Started then return end
	Started = true
	GDI, Nod = gdi, nod
	Nod.Cash = NodStartCash


	nodBase = AI.NewBase({
		player = Nod,
		yard = { 31, 6 },
		defenderReserve = 0,
		baseRadius = 24,
	})

	ctx = {
		player = Nod,
		enemy = GDI,
		players = { Nod },
		base = nodBase,
		isActive = function() return not MissionFinished and not AllHunting end,
		isFinished = IsDone,
		keepAttackers = true,
		-- Picket opt-out (campaign-ai IdleDefense): map units keep their
		-- posts instead of proactively walking toward nearby enemies.
		noResponse = true,
		-- Standard campaign-ai behavior: repair Nod buildings below 70 %,
		-- for example like nod07a/nod09/under-siege.
		repairThreshold = 0.7,
		-- All-out trigger: a core base building damaged by GDI starts
		-- the all-out attack (one-shot; see StartAllOut).
		---@param self actor
		---@param attacker actor
		---@param damage integer
		onDamage = function(self, attacker, damage)
			if damage == nil or damage <= 0 then return end
			if attacker == nil or attacker.Owner ~= GDI then return end
			if self.Type == "bio" then
				-- Hard only: attacking the Bio-Research Laboratory
				-- starts the complete all-out (all teams disbanded).
				if GameDifficulty == "hard" then StartCompleteAllOut() end
				return
			end
			if not IsCoreBaseBuilding(self) then return end
			StartAllOut()
		end,
		---@param actor actor
		---@return boolean
		exclude = function(actor)
			if not AI.IsAliveAndInWorld(actor) then return false end
			return Claims[actor.ActorID] ~= nil
		end,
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
	WatchHarvesters()

	for _, actor in ipairs(Nod.GetActors()) do
		if AI.IsAliveAndInWorld(actor) and actor.HasProperty("StartBuildingRepairs") then
			AI.RegisterDamageHandler(actor, ctx)
		end
	end

	AI.StartIdleDefense(ctx, 10)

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
			WatchHarvester(unit)
			if unit.HasProperty("Stance") then unit.Stance = "Defend" end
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
		end
	end)

	for _, actor in ipairs(InitialGuardUnits) do
		RegisterActor(actor, actor.Type)
	end

	Trigger.AfterDelay(DateTime.Seconds(6),
		AI.RepeatingTick(6, TeamTimeTick, nil, IsDone))
	AI.RepeatingTick(2, FormationTick, nil, IsDone)()
	AI.RepeatingTick(2, HandTick,
		function() return ProductionStarted and not AllHunting end, IsDone)()
	AI.RepeatingTick(2, AirfieldTick,
		function() return ProductionStarted and not AllHunting end, IsDone)()
	AI.RepeatingTick(15, RebuildTick,
		function() return ProductionStarted and not AllHunting end, IsDone)()
	AI.RepeatingTick(15, EconomyTick, nil, IsDone)()
	AI.RepeatingTick(10, HuntTick,
		function() return AllHunting end, IsDone)()
	AI.RepeatingTick(10, AllOutTick,
		function() return AllOutStarted end, IsDone)()
	AI.RepeatingTick(10, ChinookAttackTick,
		function() return ChinookSent and DateTime.GameTime <= ChinookAttackUntil end, IsDone)()
end

function StartNodProduction()
	if MissionFinished then return end
	ProductionStarted = true
end

---@param name string
function StartNodTeam(name)
	if MissionFinished or AllHunting or CompleteAllOutStarted then return end
	local definition = TeamDefs[name]
	if definition == nil or definition.teamTime then return end
	CreateTeam(definition)
end
