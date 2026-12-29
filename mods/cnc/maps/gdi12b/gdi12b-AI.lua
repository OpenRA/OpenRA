--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   as published by the Free Software Foundation, either version 3 of
   the License, or (at your option) any later version. For more
   information, see COPYING.
]]

-- Nod AI for GDI mission 12b, Saving Doctor Mobius (SCG12EB.INI).
--
-- Original time unit is 6 s per Time step. [Triggers] mapping (gdi12b.lua):
--   prod    Time 4    Nod production from 24 s.
--   atk1-4  Player Enters -> Create Team nod1..nod4.
--   xxxx    Time 100 (Persist=2, repeating every 600 s) -> Create Team
--           nod1 repeatedly until delx destroys trigger XXXX.
--   yyyy    Time 185 (Persist=2, repeating every 1110 s) -> Create Team
--           nod2 repeatedly until dely destroys trigger YYYY.
--   auto    Discovered/Autocreate on two OBLI and three GUN -> auto1..auto7;
--           auto6 (ARTY) has MaxAllowed=0 in the original data and is never
--           created by TeamTime Suggested_New_Team (kept in TeamDefs so the
--           audit stays complete; not silently raised to 1).
-- grd1 (E4:4 patrol) is defined in [TeamTypes] but referenced by no
-- trigger; it is kept in TeamDefs without being wired (dead TeamType).
-- nod1 is the only IsPrebuilt=1 team and supplies the production quota
-- (HouseClass::Suggest_New_Object); the other teams only create demand
-- while they exist and are below strength.
--
-- Loop targets follow the gdi08a/gdi09/gdi11 convention: Loop:N resumes
-- at step N (0 = first step), so grd1 (Loop:0) repeats its patrol from the
-- first Move step.
--
-- Only Guard-mission units are recruitable (TeamClass::Add rejects Area
-- Guard, Hunt, Sticky, Sleep and Harvest). InitialGuardUnits below are
-- the Guard units by map actor; everything else must be produced.
--
-- Shared with gdi12b.lua: MissionFinished, StartNodAI, StartNodProduction,
-- ActivateNodAutocreate, StartNodTeam.
local AI = CampaignAI

-- Difficulty follows the campaign ScriptLobbyDropdown convention (gdi04b):
-- TD slows AI building construction on easy/normal (TechnoTypeClass::Raw_Cost)
-- and skips harvester replacement on easy (HouseClass::Suggest_New_Object).
-- Max produced combat units: 4/6/8 standard. Nod start cash is fixed by the
-- original mission data: [BadGuy] Credits=30 -> 3000.
local GameDifficulty = Difficulty or "normal"
local DifficultySettings = {
	easy = { rebuildTimeMultiplier = 3, replaceHarvester = false, maxProducedUnits = 4 },
	normal = { rebuildTimeMultiplier = 2, replaceHarvester = true, maxProducedUnits = 6 },
	hard = { rebuildTimeMultiplier = 1, replaceHarvester = true, maxProducedUnits = 8 },
}
local Settings = DifficultySettings[GameDifficulty] or DifficultySettings.normal
local NodStartCash = 3000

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

-- Guard-mission units only (TeamClass::Add): LTNK Actor193 (41,22), BGGY
-- Actor194 (42,22) and the four Guard E4 Actor197-200 at (42,31), (41,31),
-- (41,30), (42,30). The HARV stays on its own economy assignment and
-- MOEBIUS is GDI-owned and never enters the Nod pool.
local InitialGuardUnits = {
	Actor193, Actor194,
	Actor197, Actor198, Actor199, Actor200,
}

-- Hard-only extra map pickets (Nutzer-Vorgabe 2026-12-16): double all Nod
-- combat units placed on the map (vehicles + infantry, without HARV/MCV).
-- Every Nod combat map unit gets one duplicate on the nearest free Clear/
-- Road/Beach/Rough cell next to it, Defend stance, not part of the team
-- recruitment pool. 12a: 33 extra (13 vehicles + 20 infantry) -> 66;
-- 12b: 6 duplicates plus 12 additional pickets at base/SAM approaches
-- (2 LTNK, 2 BGGY, 1 FTNK, 4 E3, 3 E4) = 18 extra -> 24 combat units.
local HardExtraPlan = {
	{ "ltnk", 41, 23, 512 }, -- Actor193 41,22
	{ "bggy", 42, 23, 512 }, -- Actor194 42,22
	{ "e4", 43, 30, 0 }, -- Actor197 42,31
	{ "e4", 40, 31, 0 }, -- Actor198 41,31
	{ "e4", 41, 29, 0 }, -- Actor199 41,30
	{ "e4", 42, 29, 0 }, -- Actor200 42,30
	{ "ltnk", 38, 32, 512 },
	{ "ltnk", 30, 24, 512 },
	{ "bggy", 48, 32, 512 },
	{ "bggy", 34, 27, 512 },
	{ "ftnk", 45, 28, 512 },
	{ "e3", 54, 33, 0 },
	{ "e3", 25, 20, 0 },
	{ "e3", 43, 28, 0 },
	{ "e3", 36, 26, 0 },
	{ "e4", 17, 44, 0 },
	{ "e4", 25, 48, 0 },
	{ "e4", 4, 44, 0 },
}
local HardExtraUnits = {}
local HardRageWatched = {}

local TeamCreations = {}

local TeamDefs = {
	nod1 = {
		name = "nod1",
		composition = { { "e1", 2 }, { "e3", 2 }, { "e4", 2 } },
		steps = {
			{ kind = "move", cell = waypoint5.Location },
			{ kind = "move", cell = waypoint6.Location },
			{ kind = "move", cell = waypoint7.Location },
			{ kind = "move", cell = waypoint8.Location },
			{ kind = "attack", target = "base", seconds = 300 },
		},
	},
	nod2 = {
		name = "nod2",
		composition = { { "e3", 2 }, { "bggy", 1 } },
		steps = {
			{ kind = "move", cell = waypoint9.Location },
			{ kind = "move", cell = waypoint10.Location },
			{ kind = "move", cell = waypoint11.Location },
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "attack", target = "units", seconds = 300 },
		},
	},
	nod3 = {
		name = "nod3",
		composition = { { "e4", 2 }, { "ltnk", 1 } },
		steps = {
			{ kind = "move", cell = waypoint5.Location },
			{ kind = "move", cell = waypoint6.Location },
			{ kind = "move", cell = waypoint7.Location },
			{ kind = "move", cell = waypoint8.Location },
			{ kind = "attack", target = "base", seconds = 360 },
		},
	},
	nod4 = {
		name = "nod4",
		composition = { { "arty", 1 } },
		steps = {
			{ kind = "move", cell = waypoint9.Location },
			{ kind = "move", cell = waypoint10.Location },
			{ kind = "move", cell = waypoint11.Location },
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "attack", target = "base", seconds = 300 },
		},
	},
	auto1 = {
		name = "auto1",
		composition = { { "e1", 3 }, { "e3", 2 } },
		steps = {
			{ kind = "move", cell = waypoint9.Location },
			{ kind = "move", cell = waypoint10.Location },
			{ kind = "move", cell = waypoint11.Location },
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "attack", target = "units", seconds = 300 },
		},
	},
	auto2 = {
		name = "auto2",
		composition = { { "e1", 3 }, { "e4", 2 } },
		steps = {
			{ kind = "move", cell = waypoint5.Location },
			{ kind = "move", cell = waypoint6.Location },
			{ kind = "move", cell = waypoint7.Location },
			{ kind = "move", cell = waypoint8.Location },
			{ kind = "attack", target = "base", seconds = 300 },
		},
	},
	auto3 = {
		name = "auto3",
		composition = { { "ltnk", 1 } },
		steps = {
			{ kind = "move", cell = waypoint9.Location },
			{ kind = "move", cell = waypoint10.Location },
			{ kind = "move", cell = waypoint11.Location },
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "attack", target = "base", seconds = 300 },
		},
	},
	auto4 = {
		name = "auto4",
		composition = { { "ltnk", 1 } },
		steps = {
			{ kind = "move", cell = waypoint5.Location },
			{ kind = "move", cell = waypoint6.Location },
			{ kind = "move", cell = waypoint7.Location },
			{ kind = "move", cell = waypoint8.Location },
			{ kind = "attack", target = "base", seconds = 300 },
		},
	},
	auto5 = {
		name = "auto5",
		composition = { { "ftnk", 1 } },
		steps = {
			{ kind = "move", cell = waypoint9.Location },
			{ kind = "move", cell = waypoint10.Location },
			{ kind = "move", cell = waypoint11.Location },
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "attack", target = "units", seconds = 300 },
		},
	},
	auto6 = {
		name = "auto6",
		composition = { { "arty", 1 } },
		steps = {
			{ kind = "move", cell = waypoint5.Location },
			{ kind = "move", cell = waypoint6.Location },
			{ kind = "move", cell = waypoint7.Location },
			{ kind = "move", cell = waypoint8.Location },
			{ kind = "attack", target = "base", seconds = 300 },
		},
	},
	auto7 = {
		name = "auto7",
		composition = { { "bggy", 1 } },
		steps = {
			{ kind = "move", cell = waypoint9.Location },
			{ kind = "move", cell = waypoint10.Location },
			{ kind = "move", cell = waypoint11.Location },
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "attack", target = "units", seconds = 300 },
		},
	},
	auto8 = {
		name = "auto8",
		composition = { { "bggy", 1 } },
		steps = {
			{ kind = "move", cell = waypoint5.Location },
			{ kind = "move", cell = waypoint6.Location },
			{ kind = "move", cell = waypoint7.Location },
			{ kind = "move", cell = waypoint8.Location },
			{ kind = "attack", target = "base", seconds = 300 },
		},
	},
	grd1 = {
		name = "grd1",
		composition = { { "e4", 4 } },
		steps = {
			{ kind = "move", cell = waypoint12.Location },
			{ kind = "guard", seconds = 12 },
			{ kind = "move", cell = waypoint13.Location },
			{ kind = "guard", seconds = 12 },
		},
		-- Loop:0 -> first step (gdi08a/gdi09/gdi11 convention).
		loopTo = 1,
	},
}
local AutoTeamOrder = { "auto1", "auto2", "auto3", "auto4", "auto5", "auto6", "auto7", "auto8" }
-- auto6 MaxAllowed=0 in the original [TeamTypes]: TeamTime never creates it.
local AutoMaxAllowed = { auto1 = 1, auto2 = 1, auto3 = 1, auto4 = 1, auto5 = 1, auto6 = 0, auto7 = 1, auto8 = 1 }
local InfantryOrder = { "e1", "e3", "e4" }
local VehicleOrder = { "bggy", "ltnk", "arty", "ftnk" }
local KindOrder = { e1 = 1, e3 = 2, e4 = 3, bggy = 1, ltnk = 2, arty = 3, ftnk = 4 }

-- [Base], in the original node order. The campaign AI rebuilds holes
-- at the exact node coordinates (BUILDING.CPP Exit_Object, GAME_NORMAL).
local BasePlan = {
	{ "silo", 50, 24 },
	{ "hand", 46, 25 },
	{ "nuk2", 54, 27 },
	{ "afld", 50, 27 },
	{ "silo", 52, 25 },
	{ "silo", 51, 22 },
	{ "silo", 54, 25 },
	{ "proc", 43, 22 },
	{ "fact", 53, 22 },
	{ "gun", 38, 29 },
	{ "obli", 53, 31 },
	{ "obli", 45, 31 },
}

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

	-- IsPrebuilt=1 in [TeamTypes] (nod1 only in this mission).
	-- HOUSE.CPP caps the running counter at 5 after each prebuilt class.
	for _, entry in ipairs(TeamDefs.nod1.composition) do
		need[entry[1]] = math.min(math.max(need[entry[1]], entry[2]), 5)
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

---@param gdi player
---@param nod player
function StartNodAI(gdi, nod)
	if Started then return end
	Started = true
	GDI, Nod = gdi, nod
	Nod.Cash = NodStartCash


	nodBase = AI.NewBase({
		player = Nod,
		yard = { 53, 22 },
		defenderReserve = 0,
		baseRadius = 24,
	})

	ctx = {
		player = Nod,
		enemy = GDI,
		players = { Nod },
		base = nodBase,
		isActive = function() return not MissionFinished end,
		isFinished = IsDone,
		keepAttackers = true,
		-- Picket opt-out (campaign-ai IdleDefense): map units keep their
		-- posts instead of proactively walking toward nearby enemies.
		noResponse = true,
		-- Standard campaign-ai behavior: repair Nod buildings below 70 %,
		-- for example like nod07a/nod09/under-siege.
		repairThreshold = 0.7,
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
		function() return ProductionStarted end, IsDone)()
	AI.RepeatingTick(2, AirfieldTick,
		function() return ProductionStarted end, IsDone)()
	AI.RepeatingTick(15, RebuildTick,
		function() return ProductionStarted end, IsDone)()
	AI.RepeatingTick(15, EconomyTick, nil, IsDone)()
end

function StartNodProduction()
	if MissionFinished then return end
	ProductionStarted = true
end

---@param name string
function StartNodTeam(name)
	if MissionFinished then return end
	local definition = TeamDefs[name]
	if definition == nil or definition.teamTime then return end
	CreateTeam(definition)
end
