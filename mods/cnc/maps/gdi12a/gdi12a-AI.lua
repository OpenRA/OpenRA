--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   as published by the Free Software Foundation, either version 3 of
   the License, or (at your option) any later version. For more
   information, see COPYING.
]]

-- Nod AI for GDI mission 12a, Saving Doctor Mobius (SCG12EA.INI).
--
-- Original time unit is 6 s per Time step. [Triggers] mapping (gdi12a.lua):
--   prod    Time 5    Nod production from 30 s.
--   grd2    Time 8    Create Team grd2 at 48 s.
--   grd1    Time 10   Create Team grd1 at 60 s.
--   atk1-4  Player Enters -> Create Team nod1..nod4.
--   atk5    Time 210  Create Team nod5 at 1260 s.
--   xxxx    Time 120 (Persist=0, volatile) -> Create Team nod1 once at
--           720 s unless deactivated by delx.
--   yyyy    Time 170 (Persist=0, volatile) -> Create Team nod3 once at
--           1020 s unless deactivated by dely.
--   auto    Discovered/Autocreate on four OBLI/GUN -> auto1..auto5.
-- nod1 is the only IsPrebuilt=1 team and supplies the production quota
-- (HouseClass::Suggest_New_Object); the other teams only create demand
-- while they exist and are below strength.
--
-- Loop targets follow the gdi08a/gdi09/gdi11 convention: Loop:N resumes
-- at step N (0 = first step), so grd1/grd2 (Loop:0) repeat their patrol
-- from the first Move step.
--
-- Only Guard-mission units are recruitable (TeamClass::Add rejects Area
-- Guard, Hunt, Sticky, Sleep and Harvest). InitialGuardUnits below are
-- the Guard units by map actor; everything else must be produced.
--
-- Shared with gdi12a.lua: MissionFinished, StartNodAI, StartNodProduction,
-- ActivateNodAutocreate, StartNodTeam.
local AI = CampaignAI

-- Difficulty follows the campaign ScriptLobbyDropdown convention (gdi04b):
-- TD slows AI building construction on easy/normal (TechnoTypeClass::Raw_Cost)
-- and skips harvester replacement on easy (HouseClass::Suggest_New_Object).
-- Max produced combat units: 4/6/8 standard. Nod start cash is fixed by the
-- original mission data: [BadGuy] Credits=40 -> 4000.
local GameDifficulty = Difficulty or "normal"
local DifficultySettings = {
	easy = { rebuildTimeMultiplier = 3, replaceHarvester = false, maxProducedUnits = 4 },
	normal = { rebuildTimeMultiplier = 2, replaceHarvester = true, maxProducedUnits = 6 },
	hard = { rebuildTimeMultiplier = 1, replaceHarvester = true, maxProducedUnits = 8 },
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

-- Guard-mission units only (TeamClass::Add): LTNK Actor242 (19,22) and BGGY
-- Actor243 (14,22), plus the four Guard E3 (Actor258-261 at (20,21), (20,20),
-- (21,20), (21,21)) and four Guard E4 (Actor262-265 at (23,20), (22,20),
-- (22,21), (23,21)). The Hunt/Area Guard/Sleep units and the HARV stay
-- passive pickets outside the team pool.
local InitialGuardUnits = {
	Actor242, Actor243,
	Actor258, Actor259, Actor260, Actor261,
	Actor262, Actor263, Actor264, Actor265,
}

-- Hard-only extra map pickets (Nutzer-Vorgabe 2026-12-16): double all Nod
-- combat units placed on the map (vehicles + infantry, without HARV/MCV).
-- Every Nod combat map unit gets one duplicate on the nearest free Clear/
-- Road/Beach/Rough cell next to it, Defend stance, not part of the team
-- recruitment pool. 12a: 33 extra (13 vehicles + 20 infantry) -> 66;
-- 12b: 6 extra (2 vehicles + 4 E4) -> 12.
local HardExtraPlan = {
	{ "ltnk", 19, 21, 0 }, -- Actor242 19,22
	{ "bggy", 14, 21, 0 }, -- Actor243 14,22
	{ "bggy", 17, 17, 0 }, -- Actor244 17,18
	{ "ltnk", 17, 35, 640 }, -- Actor245 17,36
	{ "ltnk", 14, 36, 640 }, -- Actor246 14,37
	{ "ftnk", 36, 47, 640 }, -- Actor247 36,48
	{ "arty", 26, 46, 768 }, -- Actor248 26,47
	{ "arty", 39, 11, 384 }, -- Actor249 39,12
	{ "bggy", 20, 8, 768 }, -- Actor250 20,9
	{ "bggy", 19, 10, 768 }, -- Actor251 20,10
	{ "ltnk", 35, 35, 384 }, -- Actor253 35,36
	{ "ltnk", 29, 34, 640 }, -- Actor254 29,35
	{ "ltnk", 34, 32, 384 }, -- Actor255 34,33
	{ "e4", 21, 18, 0 }, -- Actor256 21,19
	{ "e4", 20, 18, 0 }, -- Actor257 20,19
	{ "e3", 20, 22, 0 }, -- Actor258 20,21
	{ "e3", 19, 20, 0 }, -- Actor259 20,20
	{ "e3", 22, 19, 0 }, -- Actor260 21,20
	{ "e3", 22, 22, 0 }, -- Actor261 21,21
	{ "e4", 23, 19, 0 }, -- Actor262 23,20
	{ "e4", 22, 18, 0 }, -- Actor263 22,20
	{ "e4", 23, 22, 0 }, -- Actor264 22,21
	{ "e4", 24, 22, 0 }, -- Actor265 23,21
	{ "e3", 45, 41, 0 }, -- Actor266 45,42
	{ "e3", 38, 42, 384 }, -- Actor267 38,43
	{ "e3", 18, 46, 0 }, -- Actor268 18,47
	{ "e1", 53, 36, 512 }, -- Actor269 53,37
	{ "e1", 52, 39, 768 }, -- Actor276 52,38
	{ "e4", 5, 52, 0 }, -- Actor278 5,53
	{ "e3", 43, 42, 0 }, -- Actor279 43,43
	{ "e3", 37, 43, 384 }, -- Actor280 38,43
	{ "e3", 42, 42, 384 }, -- Actor281 42,43
	{ "e4", 44, 43, 0 }, -- Actor282 43,43
}
local HardExtraUnits = {}
local HardRageWatched = {}

local TeamCreations = {}

local TeamDefs = {
	nod1 = {
		name = "nod1",
		composition = { { "e1", 2 }, { "e3", 2 }, { "e4", 2 } },
		steps = {
			{ kind = "move", cell = waypoint7.Location },
			{ kind = "move", cell = waypoint8.Location },
			{ kind = "move", cell = waypoint9.Location },
			{ kind = "move", cell = waypoint10.Location },
			{ kind = "move", cell = waypoint11.Location },
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "attack", target = "base", seconds = 300 },
		},
	},
	nod2 = {
		name = "nod2",
		composition = { { "e3", 2 }, { "ltnk", 1 } },
		steps = {
			{ kind = "move", cell = waypoint12.Location },
			{ kind = "move", cell = waypoint13.Location },
			{ kind = "move", cell = waypoint14.Location },
			{ kind = "move", cell = waypoint15.Location },
			{ kind = "move", cell = waypoint16.Location },
			{ kind = "move", cell = waypoint17.Location },
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "attack", target = "units", seconds = 300 },
		},
	},
	nod3 = {
		name = "nod3",
		composition = { { "e4", 2 }, { "bggy", 1 } },
		steps = {
			{ kind = "move", cell = waypoint7.Location },
			{ kind = "move", cell = waypoint8.Location },
			{ kind = "move", cell = waypoint9.Location },
			{ kind = "move", cell = waypoint10.Location },
			{ kind = "move", cell = waypoint11.Location },
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "attack", target = "base", seconds = 300 },
		},
	},
	nod4 = {
		name = "nod4",
		composition = { { "e1", 2 }, { "arty", 1 } },
		steps = {
			{ kind = "move", cell = waypoint12.Location },
			{ kind = "move", cell = waypoint13.Location },
			{ kind = "move", cell = waypoint14.Location },
			{ kind = "move", cell = waypoint15.Location },
			{ kind = "move", cell = waypoint16.Location },
			{ kind = "move", cell = waypoint17.Location },
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "attack", target = "base", seconds = 300 },
		},
	},
	nod5 = {
		name = "nod5",
		composition = { { "arty", 1 } },
		steps = {
			{ kind = "move", cell = waypoint7.Location },
			{ kind = "move", cell = waypoint8.Location },
			{ kind = "move", cell = waypoint9.Location },
			{ kind = "move", cell = waypoint10.Location },
			{ kind = "move", cell = waypoint22.Location },
			{ kind = "attack", target = "base", seconds = 300 },
		},
	},
	auto1 = {
		name = "auto1",
		composition = { { "e1", 2 }, { "e3", 2 }, { "e4", 2 } },
		steps = {
			{ kind = "move", cell = waypoint7.Location },
			{ kind = "move", cell = waypoint8.Location },
			{ kind = "move", cell = waypoint9.Location },
			{ kind = "move", cell = waypoint10.Location },
			{ kind = "move", cell = waypoint11.Location },
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "attack", target = "base", seconds = 300 },
		},
	},
	auto2 = {
		name = "auto2",
		composition = { { "e4", 2 }, { "ltnk", 1 } },
		steps = {
			{ kind = "move", cell = waypoint12.Location },
			{ kind = "move", cell = waypoint13.Location },
			{ kind = "move", cell = waypoint14.Location },
			{ kind = "move", cell = waypoint15.Location },
			{ kind = "move", cell = waypoint16.Location },
			{ kind = "move", cell = waypoint17.Location },
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "attack", target = "units", seconds = 300 },
		},
	},
	auto3 = {
		name = "auto3",
		composition = { { "e3", 2 }, { "bggy", 1 } },
		steps = {
			{ kind = "move", cell = waypoint7.Location },
			{ kind = "move", cell = waypoint8.Location },
			{ kind = "move", cell = waypoint9.Location },
			{ kind = "move", cell = waypoint10.Location },
			{ kind = "move", cell = waypoint11.Location },
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "attack", target = "units", seconds = 360 },
		},
	},
	auto4 = {
		name = "auto4",
		composition = { { "e3", 2 }, { "arty", 1 } },
		steps = {
			{ kind = "move", cell = waypoint12.Location },
			{ kind = "move", cell = waypoint13.Location },
			{ kind = "move", cell = waypoint14.Location },
			{ kind = "move", cell = waypoint15.Location },
			{ kind = "move", cell = waypoint16.Location },
			{ kind = "move", cell = waypoint17.Location },
			{ kind = "move", cell = waypoint0.Location },
			-- Attack Units:5 = 30 s, then Attack Base:60 = 360 s.
			{ kind = "attack", target = "units", seconds = 30 },
			{ kind = "attack", target = "base", seconds = 360 },
		},
	},
	auto5 = {
		name = "auto5",
		composition = { { "ftnk", 1 } },
		steps = {
			{ kind = "move", cell = waypoint7.Location },
			{ kind = "move", cell = waypoint8.Location },
			{ kind = "move", cell = waypoint9.Location },
			{ kind = "move", cell = waypoint10.Location },
			{ kind = "move", cell = waypoint11.Location },
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "attack", target = "base", seconds = 300 },
		},
	},
	grd1 = {
		name = "grd1",
		composition = { { "e4", 4 } },
		steps = {
			{ kind = "move", cell = waypoint20.Location },
			{ kind = "guard", seconds = 12 },
			{ kind = "move", cell = waypoint21.Location },
			{ kind = "guard", seconds = 12 },
		},
		-- Loop:0 -> first step (gdi08a/gdi09/gdi11 convention).
		loopTo = 1,
	},
	grd2 = {
		name = "grd2",
		composition = { { "e3", 4 } },
		steps = {
			{ kind = "move", cell = waypoint18.Location },
			{ kind = "guard", seconds = 12 },
			{ kind = "move", cell = waypoint19.Location },
			{ kind = "guard", seconds = 12 },
		},
		-- Loop:0 -> first step (gdi08a/gdi09/gdi11 convention).
		loopTo = 1,
	},
}
local AutoTeamOrder = { "auto1", "auto2", "auto3", "auto4", "auto5" }
local AutoMaxAllowed = { auto1 = 1, auto2 = 1, auto3 = 1, auto4 = 1, auto5 = 1 }
local InfantryOrder = { "e1", "e3", "e4" }
local VehicleOrder = { "bggy", "ltnk", "arty", "ftnk" }
local KindOrder = { e1 = 1, e3 = 2, e4 = 3, bggy = 1, ltnk = 2, arty = 3, ftnk = 4 }

-- [Base], in the original node order. The campaign AI rebuilds holes
-- at the exact node coordinates (BUILDING.CPP Exit_Object, GAME_NORMAL).
local BasePlan = {
	{ "obli", 6, 22 },
	{ "obli", 21, 22 },
	{ "hand", 5, 16 },
	{ "nuk2", 5, 19 },
	{ "afld", 15, 20 },
	{ "silo", 9, 14 },
	{ "silo", 14, 14 },
	{ "proc", 11, 14 },
	{ "fact", 16, 14 },
	{ "hq", 7, 14 },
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
		yard = { 16, 14 },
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
