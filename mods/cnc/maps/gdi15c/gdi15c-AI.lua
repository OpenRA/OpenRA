--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   as published by the Free Software Foundation, either version 3 of
   the License, or (at your option) any later version. For more
   information, see COPYING.
]]

-- Nod AI for GDI mission 15c, The Temple of Nod (SCG15EC.INI).
--
-- Original time unit is 6 s per Time step. [Triggers] mapping (gdi15c.lua):
--   prod     Time 1    Nod production from 6 s.
--   grd1     Time 5    Create Team grd1 at 30 s (E3 patrol, Loop:1).
--   pat1     Time 10   Create Team pat1 at 60 s (Loop:0 patrol).
--   trup     Time 2    Create Team trup at 12 s (Loop:1 to Guard).
--   truk     Time 5    Create Team truk at 30 s (Loop:1 to Guard).
--   atk6     Time 200  Create Team atk6 at 1200 s.
--   auto     Time 230  Autocreate teams atk7/atk4/atk5/atk6 (the
--            IsAutocreate=1 teams with MaxAllowed=1, in file order)
--            from 1380 s.
--   atk1     Attacked on the twelve tagged guard infantry (once,
--            unless StopAtk1Creations was called before).
--   atk2     Destroyed on the nine tagged units (first loss, once).
--   atk5     Player Enters the 20 cells x16-25/y18-19 (once).
--   chn1     Discovered NUKE (48,1) -> SendNodChinook (drop at
--            waypoint 3, Attack Base for 300 s).
--   chn2     Attacked on the three tagged GUNs -> SendNodChinook2
--            (drop at waypoint 13, Attack Base for 300 s).
--   chn3     Attacked on the three tagged SAMs -> SendNodChinook3
--            (drop at waypoint 7, Attack Units for 300 s).
--   nuk2     Attacked on the Temple -> LaunchNodNuke "temple".
--   nuke     Destroyed on all four tagged north buildings ->
--            LaunchNodNuke "base".
--   hunt     Destroyed on all eight tagged south buildings ->
--            StartAllHunt.
-- dat1 (Destroyed, Dstry Teams atk1) has no tagged objects in the
-- original data and never fires; atk1 creations are only ever
-- stopped via StopAtk1Creations (called from gdi15c.lua triggers in
-- other variants / tests), modelled here as an AI-local flag.
--
-- Loop targets: Loop:N resumes at INI mission N (0-based). trup/truk
-- (Loop:1) and grd1 (Loop:1) resume at their Guard mission, which is
-- Lua step 2; pat1 (Loop:0) resumes at the first Move (Lua step 1).
-- Guard durations are Time units x 6 s (Guard:10 = 60 s, Guard:1 = 6 s).
--
-- Only Guard-mission units are recruitable (TeamClass::Add rejects
-- Area Guard, Hunt, Sticky, Sleep and Harvest). InitialGuardUnits
-- below are the Guard units by map actor; the Area Guard STNKs, the
-- Return STNK, the Area Guard infantry near the north-east NUKE and
-- the harvesters stay passive pickets outside the team pool.
--
-- Shared with gdi15c.lua: MissionFinished, StartNodAI,
-- StartNodProduction, ActivateNodAutocreate, StartNodTeam, StartAllHunt,
-- LaunchNodNuke, SendNodChinook, SendNodChinook2, SendNodChinook3,
-- StopAtk1Creations.
local AI = CampaignAI

-- Difficulty follows the campaign ScriptLobbyDropdown convention (gdi04b):
-- TD slows AI building construction on easy/normal (TechnoTypeClass::Raw_Cost)
-- and skips harvester replacement on easy (HouseClass::Suggest_New_Object).
-- Max produced combat units: 4/6/12. Nod start cash is fixed by the
-- original mission data: [BadGuy] Credits=80 -> 8000.
local GameDifficulty = Difficulty or "normal"
local DifficultySettings = {
	easy = { rebuildTimeMultiplier = 3, replaceHarvester = false, maxProducedUnits = 10, harvestersPerRefinery = 1 },
	normal = { rebuildTimeMultiplier = 2, replaceHarvester = true, maxProducedUnits = 14, harvestersPerRefinery = 1 },
	hard = { rebuildTimeMultiplier = 1, replaceHarvester = true, maxProducedUnits = 18, harvestersPerRefinery = 2 },
}
-- Standing vehicle production (nod13-style base garrisons): the
-- AFLDs keep this many produced, unclaimed vehicles topped up
-- continuously instead of idling between team demands (which the
-- map guard pool covers for a long time, so without this the AI
-- would barely build any armour at all).
local StandingVehicles = {
	easy = { ltnk = 1, bggy = 1 },
	normal = { ltnk = 2, bggy = 1, arty = 1, ftnk = 1 },
	hard = { ltnk = 3, bggy = 2, arty = 2, ftnk = 2, stnk = 2 },
}
local Settings = DifficultySettings[GameDifficulty] or DifficultySettings.normal
local NodStartCash = 8000

local GDI
local Nod
local nodBase
local northBase
local nodBases
local ctx
local SellForHarvester
local AdoptHarvestersToNearestBase
local Started = false
local ProductionStarted = false
local AutocreateActive = false
local Teams = {}
local Recruitable = {}
local Claims = {}
local ProducedUnits = {}
-- Units currently deployed on raids / local defense reactions.
-- They do not count against the produced-unit cap or the standing
-- vehicle pool, so production keeps flowing behind them instead
-- of stalling while they are out fighting.
local DeployedUnits = {}
local NextRebuildTime = 0
local AllHunting = false
local Atk1Stopped = false
local TeamCreations = {}

local Temple = Actor257

-- Guard-mission units only (TeamClass::Add): the 30 Guard units by
-- map actor (LTNK/BGGY/ARTY/STNK vehicles plus the E1/E3/E4 guard
-- infantry). The Area Guard STNKs (Actor280/293/295/296), the Return
-- STNK (Actor294), the Area Guard infantry near the north-east NUKE
-- (Actor298-300) and all HARV stay passive outside the team pool.
local InitialGuardUnits = {
	Actor281, Actor282, Actor283, Actor284, Actor285,
	Actor286, Actor287, Actor288,
	Actor289, Actor290, Actor291, Actor292,
	Actor301, Actor302, Actor303, Actor304, Actor305, Actor306,
	Actor307, Actor308, Actor309, Actor310, Actor311, Actor312,
	Actor313, Actor314, Actor315, Actor316, Actor317, Actor318,
}

-- Hard-only extra map units (spec): duplicate every Nod combat map
-- unit placed on the map (vehicles + infantry, without HARV/MCV) on
-- the nearest free neighbouring cell, Defend stance, not part of
-- the team recruitment pool. 38 extra units.
local HardExtraPlan = {
	{ "stnk", 51, 46, 0 }, -- Actor280
	{ "ltnk", 10, 5, 0 }, -- Actor281
	{ "ltnk", 22, 3, 896 }, -- Actor282
	{ "ltnk", 8, 11, 0 }, -- Actor283
	{ "ltnk", 13, 13, 0 }, -- Actor284
	{ "ltnk", 14, 13, 0 }, -- Actor285
	{ "bggy", 15, 13, 0 }, -- Actor286
	{ "bggy", 16, 13, 0 }, -- Actor287
	{ "bggy", 17, 14, 0 }, -- Actor288
	{ "arty", 13, 18, 0 }, -- Actor289
	{ "arty", 14, 12, 0 }, -- Actor290
	{ "arty", 12, 18, 0 }, -- Actor291
	{ "stnk", 7, 33, 0 }, -- Actor292
	{ "stnk", 23, 25, 128 }, -- Actor293
	{ "stnk", 30, 25, 896 }, -- Actor294
	{ "stnk", 36, 30, 896 }, -- Actor295
	{ "stnk", 11, 50, 640 }, -- Actor296
	{ "e3", 47, 4, 640 }, -- Actor298
	{ "e1", 48, 4, 640 }, -- Actor299
	{ "e1", 50, 4, 640 }, -- Actor300
	{ "e1", 15, 12, 0 }, -- Actor301
	{ "e1", 16, 10, 0 }, -- Actor302
	{ "e1", 17, 10, 0 }, -- Actor303
	{ "e1", 18, 11, 0 }, -- Actor304
	{ "e1", 17, 13, 0 }, -- Actor305
	{ "e1", 18, 12, 0 }, -- Actor306
	{ "e3", 23, 15, 0 }, -- Actor307
	{ "e3", 23, 14, 0 }, -- Actor308
	{ "e3", 19, 15, 0 }, -- Actor309
	{ "e3", 21, 16, 0 }, -- Actor310
	{ "e3", 20, 13, 0 }, -- Actor311
	{ "e3", 19, 14, 0 }, -- Actor312
	{ "e4", 19, 13, 0 }, -- Actor313
	{ "e4", 23, 13, 0 }, -- Actor314
	{ "e4", 23, 12, 0 }, -- Actor315
	{ "e4", 24, 13, 0 }, -- Actor316
	{ "e4", 18, 13, 0 }, -- Actor317
	{ "e4", 24, 12, 0 }, -- Actor318
}
local HardExtraUnits = {}
local HardRageWatched = {}

-- [TeamTypes] of SCG15EC, decoded exactly. Attack durations are the
-- original Attack Base/Attack Units values x 6 s (50 -> 300 s).
-- chn1/chn2/chn3 are flown as SendNodChinook* drops (see below) and
-- mtank/apc arrive via Reinforcements.Reinforce in gdi15c.lua; all
-- of them stay in TeamDefs for the audit and are never routed as
-- normal teams.
local TeamDefs = {
	grd1 = {
		name = "grd1",
		composition = { { "e3", 2 }, { "e4", 1 } },
		steps = {
			{ kind = "move", cell = waypoint7.Location },
			{ kind = "guard", seconds = 60 },
		},
		-- Loop:1 -> the Guard step (Lua step 2).
		loopTo = 2,
	},
	pat1 = {
		name = "pat1",
		composition = { { "e1", 2 }, { "e3", 2 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint2.Location },
			{ kind = "move", cell = waypoint1.Location },
		},
		-- Loop:0 -> the first step (Lua step 1).
		loopTo = 1,
	},
	trup = {
		name = "trup",
		composition = { { "e1", 3 }, { "e3", 3 }, { "e4", 3 } },
		steps = {
			{ kind = "move", cell = waypoint18.Location },
			{ kind = "guard", seconds = 6 },
		},
		-- Loop:1 -> the Guard step (Lua step 2).
		loopTo = 2,
	},
	truk = {
		name = "truk",
		composition = { { "ltnk", 1 }, { "ftnk", 1 }, { "bggy", 2 }, { "arty", 1 }, { "bike", 4 } },
		steps = {
			{ kind = "move", cell = waypoint19.Location },
			{ kind = "guard", seconds = 6 },
		},
		-- Loop:1 -> the Guard step (Lua step 2).
		loopTo = 2,
	},
	atk1 = {
		name = "atk1",
		composition = { { "e4", 2 }, { "bggy", 1 } },
		steps = {
			{ kind = "attack", target = "base", seconds = 300 },
		},
	},
	atk2 = {
		name = "atk2",
		composition = { { "ltnk", 2 }, { "arty", 1 } },
		steps = {
			{ kind = "attack", target = "base", seconds = 300 },
		},
	},
	atk4 = {
		name = "atk4",
		composition = { { "stnk", 2 } },
		steps = {
			{ kind = "attack", target = "units", seconds = 300 },
		},
	},
	atk5 = {
		name = "atk5",
		composition = { { "ltnk", 2 }, { "ftnk", 1 } },
		steps = {
			{ kind = "attack", target = "units", seconds = 300 },
		},
	},
	atk6 = {
		name = "atk6",
		composition = { { "e1", 3 }, { "e4", 2 }, { "bggy", 2 } },
		steps = {
			{ kind = "attack", target = "base", seconds = 300 },
		},
	},
	atk7 = {
		name = "atk7",
		composition = { { "ltnk", 2 }, { "ftnk", 1 } },
		steps = {
			{ kind = "attack", target = "units", seconds = 300 },
		},
	},
	chn1 = {
		name = "chn1",
		composition = { { "e3", 2 }, { "e6", 3 }, { "tran", 1 } },
		steps = {
			{ kind = "move", cell = waypoint3.Location },
			{ kind = "unload", cell = waypoint3.Location },
			{ kind = "attack", target = "base", seconds = 300 },
		},
	},
	chn2 = {
		name = "chn2",
		composition = { { "e3", 3 }, { "e6", 2 }, { "tran", 1 } },
		steps = {
			{ kind = "move", cell = waypoint13.Location },
			{ kind = "unload", cell = waypoint13.Location },
			{ kind = "attack", target = "base", seconds = 300 },
		},
	},
	chn3 = {
		name = "chn3",
		composition = { { "e3", 2 }, { "e4", 3 }, { "tran", 1 } },
		steps = {
			{ kind = "move", cell = waypoint7.Location },
			{ kind = "unload", cell = waypoint7.Location },
			{ kind = "attack", target = "units", seconds = 300 },
		},
	},
	mtank = {
		name = "mtank",
		composition = { { "mtnk", 1 } },
		steps = {
			{ kind = "move", cell = waypoint6.Location },
		},
	},
	apc = {
		name = "apc",
		composition = { { "e1", 1 }, { "e2", 2 }, { "e6", 2 }, { "apc", 1 } },
		steps = {
			{ kind = "move", cell = waypoint6.Location },
		},
	},
}
-- Autocreate pool: the IsAutocreate=1 teams with MaxAllowed=1, in
-- original file order (atk7, atk4, atk2, atk5, atk6). atk2 also has
-- its own Destroyed trigger; MaxAllowed is ignored for trigger
-- creation and only caps the autocreate copies.
local AutoTeamOrder = { "atk7", "atk4", "atk2", "atk5", "atk6" }
local AutoMaxAllowed = { atk7 = 1, atk4 = 1, atk2 = 1, atk5 = 1, atk6 = 1 }
local InfantryOrder = { "e1", "e3", "e4" }
local VehicleOrder = { "bggy", "ltnk", "arty", "ftnk", "stnk", "bike" }
local KindOrder = { e1 = 1, e3 = 2, e4 = 3, bggy = 1, ltnk = 2, arty = 3, ftnk = 4, stnk = 5, bike = 6 }

-- [Base] (38 nodes), in the original node order. The campaign AI
-- rebuilds holes at the exact node coordinates. hand nodes use the
-- shifted TD-foundation/OpenRA cells (raw anchors +1 row, like the
-- imported map actors). hq/nuke have campaign-ai footprint defaults,
-- so they rebuild like every other node.
local BasePlan = {
	{ "silo", 9, 9 },
	{ "silo", 5, 9 },
	{ "silo", 3, 8 },
	{ "proc", 11, 9 },
	{ "gun", 32, 13 },
	{ "hand", 20, 10 },
	{ "afld", 9, 14 },
	{ "nuk2", 5, 14 },
	{ "nuk2", 3, 14 },
	{ "hq", 22, 9 },
	{ "nuk2", 26, 39 },
	{ "gun", 57, 59 },
	{ "gun", 43, 62 },
	{ "gun", 35, 57 },
	{ "gun", 35, 52 },
	{ "nuk2", 12, 45 },
	{ "obli", 10, 44 },
	{ "nuk2", 58, 43 },
	{ "fact", 55, 43 },
	{ "obli", 54, 44 },
	{ "silo", 29, 61 },
	{ "silo", 27, 61 },
	{ "silo", 25, 61 },
	{ "silo", 22, 46 },
	{ "silo", 24, 46 },
	{ "silo", 26, 46 },
	{ "nuke", 31, 51 },
	{ "hand", 29, 52 },
	{ "nuk2", 27, 51 },
	{ "proc", 24, 51 },
	{ "proc", 21, 51 },
	{ "nuk2", 29, 57 },
	{ "fact", 26, 57 },
	{ "afld", 21, 57 },
	{ "sam", 19, 51 },
	{ "sam", 19, 59 },
	{ "obli", 33, 58 },
	{ "obli", 33, 51 },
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
			-- Team finished: back to Defend so a dissolved team
			-- does not keep its last order (gdi14 pattern).
			for _, entry in ipairs(members) do
				if entry.actor.HasProperty("Stance") then entry.actor.Stance = "Defend" end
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
		-- Only documented for the chn1/chn2/chn3 TeamTypes (never
		-- routed as a normal team; the drops are SendNodChinook*
		-- below).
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

	for _, kind in ipairs(InfantryOrder) do
		need[kind] = need[kind] - UnteamedCount(kind)
	end
	return need
end

local function VehicleNeed()
	local need = { bggy = 0, ltnk = 0, arty = 0, ftnk = 0, stnk = 0, bike = 0 }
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
	local standing = StandingVehicles[GameDifficulty] or StandingVehicles.normal
	local producedUnclaimed = {}
	for key, actor in pairs(ProducedUnits) do
		if AI.IsAliveAndInWorld(actor) and Claims[key] == nil and DeployedUnits[key] == nil and standing[actor.Type] ~= nil then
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
			if Claims[key] == nil and DeployedUnits[key] == nil then count = count + 1 end
		elseif actor.IsDead then
			ProducedUnits[key] = nil
			DeployedUnits[key] = nil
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
	for _, base in ipairs(nodBases) do
		local factory = AI.LocalBuilding(base, "hand", base.baseRadius)
		if factory ~= nil and ProducedCombatUnitCount() < Settings.maxProducedUnits then
			TryBuild(factory, InfantryOrder, InfantryNeed())
		end
	end
end

local function AirfieldTick()
	-- Adopt fresh replacements first so NeededHarvesters sees them
	-- (otherwise the 15 s EconomyTick adoption lags and the same
	-- deficit queues repeatedly).
	AdoptHarvestersToNearestBase()
	-- Per-base production (nod13 multi-base pattern): each cluster
	-- builds at its own AFLD; harvester replacement is checked per
	-- base before the shared team vehicle demand.
	for _, base in ipairs(nodBases) do
		local factory = AI.LocalBuilding(base, "afld", base.baseRadius)
		if factory ~= nil then
			-- Suggest_New_Object checks the harvester before any team counter.
			-- The harvester is economy and does not count against MaxProducedUnits.
			if not (Settings.replaceHarvester
				and AI.ReplaceHarvester(base, { harvesterProductionKind = "afld", harvestersPerRefinery = Settings.harvestersPerRefinery })) then
				if ProducedCombatUnitCount() < Settings.maxProducedUnits then
					TryBuild(factory, VehicleOrder, VehicleNeed())
				end
			end
		end
	end
end


-- Wiped-cluster pruning (gdi13a SouthBaseGone pattern, generalized
-- to both clusters): once every building of a cluster is dead (or
-- no longer owned by Nod), its [Base] nodes leave the rebuild plan,
-- so the AI stops rebuilding at a ruined base while the other
-- cluster's FACTs still live. The north cluster has no FACT of its
-- own (HQ base); it rebuilds off the southern FACTs until wiped.
local NorthBaseBuildings = { Actor204, Actor206, Actor207, Actor208, Actor211, Actor212, Actor213, Actor214, Actor215, Actor216, Actor217, Actor218, Actor219, Actor220, Actor249, Actor259, Actor260, Actor261, Actor263, Actor264, Actor265 }
local NorthBaseGone = false
local SouthBaseBuildings = { Actor229, Actor238, Actor239, Actor240, Actor241, Actor242, Actor243, Actor244 }
local SouthBaseGone = false

local function CheckWipedBases()
	if not NorthBaseGone then
		local alive = false
		for _, building in ipairs(NorthBaseBuildings) do
			if AI.IsAliveAndInWorld(building) and building.Owner == Nod then
				alive = true
				break
			end
		end
		if not alive then
			NorthBaseGone = true
			local kept = {}
			for _, entry in ipairs(BasePlan) do
				if entry[3] > 16 then kept[#kept + 1] = entry end
			end
			BasePlan = kept
		end
	end
	if not SouthBaseGone then
		local alive = false
		for _, building in ipairs(SouthBaseBuildings) do
			if AI.IsAliveAndInWorld(building) and building.Owner == Nod then
				alive = true
				break
			end
		end
		if not alive then
			SouthBaseGone = true
			local kept = {}
			for _, entry in ipairs(BasePlan) do
				if entry[3] < 39 then kept[#kept + 1] = entry end
			end
			BasePlan = kept
		end
	end
end


-- Per-cluster construction-yard gate (nod13 per-base rebuild
-- pattern): the south cluster only rebuilds its non-FACT nodes
-- while one of its FACTs lives. The FACT nodes themselves may be
-- rebuilt with help from any live FACT (the global gate in
-- RebuildTick still applies). The north cluster has no FACT of
-- its own and is not gated here.
local SouthFactBuildings = { Actor243, Actor229 }

---@param entry table
local function BaseForEntry(entry)
	if entry[3] >= 39 then return nodBase end
	return northBase
end

---@param entry table
---@return boolean
local function ClusterFactAlive(entry)
	if entry[1] == "fact" then return true end
	if entry[3] < 39 then return true end
	for _, fact in ipairs(SouthFactBuildings) do
		if AI.IsAliveAndInWorld(fact) and fact.Owner == Nod then return true end
	end
	return false
end

local function RebuildTick()
	CheckWipedBases()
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
		if AI.BuildingAt(entry[1], entry[2], entry[3]) == nil and ClusterFactAlive(entry) then
			if AI.SiteFree(entry, siteOptions) then
				if AI.TryRebuildEntry(BaseForEntry(entry), entry, options) then
					local buildTime = Actor.BuildTime(entry[1], QueueFor(entry[1]))
					NextRebuildTime = DateTime.GameTime
						+ math.floor(buildTime * (Settings.rebuildTimeMultiplier - 1))
				end
			end
			return
		end
	end
end


-- Multi-base harvester bookkeeping: campaign-ai's
-- AdoptFreeHarvesters tracks every harvester into whichever base
-- it is called on, which would corrupt per-base counts (and
-- MaintainHarvesters calls it). Adopt untracked harvesters into
-- their nearest base instead; replacements are adopted here on
-- the next EconomyTick after production completes.
AdoptHarvestersToNearestBase = function()
	for _, harv in ipairs(Nod.GetActorsByType("harv")) do
		if AI.IsAliveAndInWorld(harv) then
			local key = harv.ActorID
			local tracked = false
			for _, base in ipairs(nodBases) do
				if base.harvesters ~= nil and base.harvesters[key] ~= nil then
					tracked = true
					break
				end
			end
			if not tracked then
				local bestBase, bestDistance = nodBase, nil
				for _, base in ipairs(nodBases) do
					local dx = harv.Location.X - base.yard[1]
					local dy = harv.Location.Y - base.yard[2]
					local distance = dx * dx + dy * dy
					if bestDistance == nil or distance < bestDistance then
						bestBase, bestDistance = base, distance
					end
				end
				AI.TrackHarvester(bestBase, harv)
			end
		end
	end
end

local function EconomyTick()
	-- EconomyTick also runs while AllHunting (the RebuildTick
	-- predicate does not), so wiped-cluster pruning lives here too:
	-- a hunt-set wipe must still drop the cluster's nodes.
	CheckWipedBases()
	AdoptHarvestersToNearestBase()
	SellForHarvester()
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
	if MissionFinished or AllHunting then return end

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

-- Suppresses every future atk1 creation (StartNodTeam checks this
-- flag). Models Dstry Teams atk1 for callers that stop the team
-- before it is ever created; the original dat1 trigger itself has
-- no tagged objects and never fires.
function StopAtk1Creations()
	Atk1Stopped = true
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

-- One generalized Chinook drop: passengers attack the GDI base in
-- "base" mode (engineers capture, CA.CaptureWithEngineers pattern)
-- or the nearest GDI unit in "units" mode (gdi13a WatchAttack
-- AttackNearestUnit pattern).
---@param mode any
---@return table
local function MakeChinookDrop(mode)
	return { sent = false, passengers = {}, attackUntil = 0, mode = mode }
end

local Chinook1 = MakeChinookDrop("base")
local Chinook2 = MakeChinookDrop("base")
local Chinook3 = MakeChinookDrop("units")
local ChinookDrops = { Chinook1, Chinook2, Chinook3 }

---@param passenger actor
---@param mode string
local function OrderChinookPassenger(passenger, mode)
	if not AI.IsAliveAndInWorld(passenger) then return end
	if passenger.HasProperty("Stance") then passenger.Stance = "AttackAnything" end
	if mode == "units" then
		AttackNearestUnit(passenger)
	elseif passenger.HasProperty("Capture") then
		-- E6 engineers are unarmed: the original Attack Base order
		-- means capturing the nearest capturable GDI structure
		-- (CA.CaptureWithEngineers, deceit/nod07 pattern).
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
	if MissionFinished then return end
	for _, drop in ipairs(ChinookDrops) do
		if drop.sent and DateTime.GameTime <= drop.attackUntil then
			for _, unit in ipairs(drop.passengers) do
				if AI.IsAliveAndInWorld(unit) and unit.IsIdle then
					OrderChinookPassenger(unit, drop.mode)
				end
			end
		end
	end
end

-- BadGuy edge is South, so the TRANs enter from the southern map
-- edge (same column as their unload waypoint), like the north-edge
-- pattern of gdi13a.
---@param drop table
---@param cargo actor
---@param entry table
---@param unload any
local function SendChinook(drop, cargo, entry, unload)
	if MissionFinished or drop.sent then return end
	drop.sent = true
	Media.PlaySpeechNotification(Nod, "Reinforce")
	local result = Reinforcements.ReinforceWithTransport(Nod, "tran",
		cargo, { entry, unload }, { entry })
	local tran = result[1]
	Trigger.OnPassengerExited(tran, function(_, passenger)
		if MissionFinished or passenger == nil or passenger.IsDead then return end
		drop.passengers[#drop.passengers + 1] = passenger
		if passenger.HasProperty("Stance") then passenger.Stance = "AttackAnything" end
		-- OnPassengerExited fires before the passenger joins the world;
		-- defer the attack order by one tick (deceit pattern).
		Trigger.AfterDelay(0, function()
			if MissionFinished then return end
			OrderChinookPassenger(passenger, drop.mode)
		end)
	end)
	drop.attackUntil = DateTime.GameTime + DateTime.Seconds(300)
end

-- chn1: E3 x2 + E6 x3 from the south edge (45,61) to waypoint 3
-- (45,17), then Attack Base for 300 s.
function SendNodChinook()
	SendChinook(Chinook1, { "e3", "e3", "e6", "e6", "e6" }, CPos.New(45, 61), waypoint3.Location)
end

-- chn2: E3 x3 + E6 x2 from the south edge (56,61) to waypoint 13
-- (56,22), then Attack Base for 300 s.
function SendNodChinook2()
	SendChinook(Chinook2, { "e3", "e3", "e3", "e6", "e6" }, CPos.New(56, 61), waypoint13.Location)
end

-- chn3: E3 x2 + E4 x3 from the south edge (15,61) to waypoint 7
-- (15,3), then Attack Units for 300 s.
function SendNodChinook3()
	SendChinook(Chinook3, { "e3", "e3", "e4", "e4", "e4" }, CPos.New(15, 61), waypoint7.Location)
end

-- Nuclear strikes (one-shot per kind): "temple" fires when the
-- Temple is attacked, "base" when the four north buildings tagged
-- "nuke" are all destroyed. Target priority over live GDI
-- buildings: SAM/ATWR/GTWR 100, EYE 90, HQ 80, FACT 70, WEAP 60,
-- PROC/HAND/AFLD 50, NUK2/NUKE 40, other buildings 20, SILO 10;
-- ties go to the smallest actor key. Fallback: MCV, then any
-- ground attacker, then no launch at all.
local NukeLaunched = { temple = false, base = false }
local NukeBuildingPriority = {
	sam = 100, atwr = 100, gtwr = 100,
	eye = 90,
	hq = 80,
	fact = 70,
	weap = 60,
	proc = 50, hand = 50, afld = 50,
	nuk2 = 40, nuke = 40,
	silo = 10,
}
local OtherBuildingTypes = {
	tmpl = true, obli = true, gun = true, pyle = true, hpad = true,
	fix = true, hosp = true, miss = true, bio = true,
}

---@param actor actor
local function NukeTargetScore(actor)
	local score = NukeBuildingPriority[actor.Type]
	if score ~= nil then return score end
	if OtherBuildingTypes[actor.Type] then return 20 end
	return nil
end

---@param a any
---@param b any
---@return boolean
local function KeyLess(a, b)
	if type(a) == "number" and type(b) == "number" then return a < b end
	return tostring(a) < tostring(b)
end

local function FindNukeTarget()
	local best, bestScore, bestKey = nil, nil, nil
	for _, actor in ipairs(GDI.GetActors()) do
		if AI.IsAliveAndInWorld(actor) and actor.HasProperty("Location") then
			local score = NukeTargetScore(actor)
			if score ~= nil then
				local key = actor.ActorID
				if best == nil or score > bestScore or (score == bestScore and KeyLess(key, bestKey)) then
					best, bestScore, bestKey = actor, score, key
				end
			end
		end
	end
	if best ~= nil then return best end

	for _, kind in ipairs({ "mcv" }) do
		for _, actor in ipairs(GDI.GetActorsByType(kind)) do
			if AI.IsAliveAndInWorld(actor) then return actor end
		end
	end

	local fallback, fallbackKey = nil, nil
	for _, actor in ipairs(GDI.GetGroundAttackers()) do
		if AI.IsAliveAndInWorld(actor) then
			local key = actor.ActorID
			if fallback == nil or KeyLess(key, fallbackKey) then
				fallback, fallbackKey = actor, key
			end
		end
	end
	return fallback
end

---@param kind string
function LaunchNodNuke(kind)
	if MissionFinished then return end
	if NukeLaunched[kind] then return end
	-- The TD trigger is volatile: the one-shot grant is consumed by
	-- the attempt even if the Temple is already gone or no target
	-- exists (gdi15a/b semantics).
	NukeLaunched[kind] = true
	if Temple == nil or not AI.IsAliveAndInWorld(Temple) then return end
	local target = FindNukeTarget()
	if target == nil then return end
	Media.PlaySpeechNotification(GDI, "NuclearWarheadApproaching")
	-- Engine binding (twist-of-fate pattern): dot call, target only.
	Temple.ActivateNukePower(target.Location)
end

-- All-out attack (gdi13a pattern, here on every difficulty): a core
-- base building damaged by GDI, or the loss of the last harvester,
-- sends every unclaimed Nod ground attacker (except HARV/MCV) at
-- the GDI base, one-shot, with idle units re-ordered every 10 s.
-- Claimed team members keep their routes; production continues.
-- Outlying defenses (SAM/GUN/OBLI) and the Temple/BIO do not count
-- as an attack on the base (the Temple has its own nuke trigger).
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


-- Local defense response (nod13a/b/c broad base alarm, adapted to
-- campaign-ai): damage to a non-core Nod building or a harvester by
-- GDI sends the nearest unclaimed combat units (pickets included)
-- to defend the spot. Core-building damage still starts the global
-- all-out instead (see ctx.onDamage). Easy keeps the narrow
-- core-only alarm. Artillery stays out (it must not advance).
local LocalResponseLast = {}

---@param self actor
local function LocalDefenseResponse(self)
	if MissionFinished or AllOutStarted or AllHunting then return end
	if GameDifficulty == "easy" then return end
	if self == nil or not AI.IsAliveAndInWorld(self) or not self.HasProperty("Location") then return end
	-- The NE outpost (HQ (50,1) / NUKE (48,1)) right next to the
	-- player MCV is exempt from reactions (user request):
	-- poking it must not summon defenders.
	if self == Actor260 or self == Actor261 then return end
	local key = self.ActorID
	local last = LocalResponseLast[key]
	if last ~= nil and DateTime.GameTime - last < DateTime.Seconds(20) then return end
	LocalResponseLast[key] = DateTime.GameTime

	local candidates = {}
	for _, unit in ipairs(Nod.GetGroundAttackers()) do
		if AI.IsAliveAndInWorld(unit) and unit.Type ~= "harv" and unit.Type ~= "mcv" and unit.Type ~= "arty"
			and Claims[unit.ActorID] == nil
			and unit.HasProperty("Location") and unit.HasProperty("AttackMove") then
			candidates[#candidates + 1] = { unit = unit, distance = Distance(unit.Location, self.Location) }
		end
	end
	table.sort(candidates, function(a, b) return a.distance < b.distance end)
	-- Local responders first (<= 12 cells, squared <= 144); if none
	-- are near, the nearest two units anywhere act as relief
	-- (nod13a/b/c base-relief pattern).
	local responders = 0
	for _, candidate in ipairs(candidates) do
		if candidate.distance <= 144 and responders < 3 then
			if candidate.unit.HasProperty("Stop") then candidate.unit.Stop() end
			DeployedUnits[candidate.unit.ActorID] = true
			candidate.unit.AttackMove(self.Location)
			responders = responders + 1
		end
	end
	if responders == 0 then
		for i = 1, math.min(2, #candidates) do
			local unit = candidates[i].unit
			if unit.HasProperty("Stop") then unit.Stop() end
			DeployedUnits[unit.ActorID] = true
			unit.AttackMove(self.Location)
		end
	end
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
	Trigger.OnDamaged(harv, function(actor, attacker, damage)
		if damage == nil or damage <= 0 then return end
		if attacker == nil or attacker.Owner ~= GDI then return end
		LocalDefenseResponse(actor)
	end)
	Trigger.OnKilled(harv, function()
		TrackedHarvesterKills[key] = nil
		LocalResponseLast[key] = nil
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

local RaidClusters = {
	{ buildings = NorthBaseBuildings, gone = function() return NorthBaseGone end },
	{ buildings = SouthBaseBuildings, gone = function() return SouthBaseGone end },
}

-- Attack groups and economy recovery (nod13a/b/c patterns adapted
-- to campaign-ai; see the mission review): from minute 8
-- (minute 10 on Easy) on, once the player has established a
-- base (>= 4 buildings, the nod13a escalation gate),
-- intact clusters periodically launch a raid group of unclaimed
-- units at the player base. Wiped (pruned) clusters do not raid.
-- A broke AI whose harvester replacement is unaffordable sells a
-- SILO to fund it (nod13c SellForEconomy, trimmed to silos).
-- Continuous escalation (user request): from the raid start the
-- groups grow by one every growEvery minutes up to maxBonus extra
-- units, while the cooldown shrinks by shrink seconds per step
-- down to minCooldown. Hard grows from minute 8 every 2 minutes
-- to a 16-unit / 30 s cap; Easy/Normal grow slower and lower.
local RaidTuning = {
	easy = { size = 3, cooldown = 150, startsAt = 600, growEvery = 5, maxBonus = 3, shrink = 25, minCooldown = 75 },
	normal = { size = 4, cooldown = 110, startsAt = 480, growEvery = 4, maxBonus = 4, shrink = 14, minCooldown = 55 },
	hard = { size = 6, cooldown = 80, startsAt = 480, growEvery = 2, maxBonus = 6, shrink = 8, minCooldown = 32 },
}
local RaidCooldownUntil = 0
local LastEconomySellTime = -1000000

---@return integer
local function PlayerBuildingCount()
	local count = 0
	for _, actor in ipairs(GDI.GetActors()) do
		if AI.IsAliveAndInWorld(actor) and actor.HasProperty("StartBuildingRepairs") then
			count = count + 1
		end
	end
	return count
end


-- Raid strength grows continuously over the match (the AI knows
-- the player is building up a large army): every growEvery
-- minutes past the start the group gains one unit and the
-- cooldown shrinks, both capped (see RaidTuning). Returns
-- startsAt (seconds), group size, cooldown (seconds).
---@param gameTime any
---@return any, any, any
local function RaidTierAt(gameTime)
	local tuning = RaidTuning[GameDifficulty] or RaidTuning.normal
	local minutes = math.floor(gameTime / DateTime.Seconds(60))
	local elapsed = minutes - math.floor(tuning.startsAt / 60)
	if elapsed < 0 then elapsed = 0 end
	local steps = math.min(tuning.maxBonus, math.floor(elapsed / tuning.growEvery))
	local cooldown = math.max(tuning.minCooldown, tuning.cooldown - steps * tuning.shrink)
	return tuning.startsAt, tuning.size + steps, cooldown
end

local function RaidTick()
	if MissionFinished or AllHunting or AllOutStarted then return end
	local startsAt, raidSize, raidCooldown = RaidTierAt(DateTime.GameTime)
	-- Raids are late-game pressure only: not before minute 8
	-- (minute 10 on Easy), and only once the player has built a
	-- base of their own (>= 4 buildings, nod13a escalation gate).
	if DateTime.GameTime < DateTime.Seconds(startsAt) then return end
	if DateTime.GameTime < RaidCooldownUntil then return end
	if PlayerBuildingCount() < 4 then return end
	-- Launch from the richest intact cluster with whatever it can
	-- muster (at least a minimum group): demanding the full target
	-- size from one cluster meant late raids silently never fired
	-- once the target outgrew the reachable pool.
	local bestCandidates = nil
	for _, cluster in ipairs(RaidClusters) do
		if not cluster.gone() then
			local anchor = nil
			for _, building in ipairs(cluster.buildings) do
				if AI.IsAliveAndInWorld(building) and building.Owner == Nod then
					anchor = building
					break
				end
			end
			if anchor ~= nil and anchor.HasProperty("Location") then
				local candidates = {}
				for _, unit in ipairs(Nod.GetGroundAttackers()) do
					if AI.IsAliveAndInWorld(unit) and unit.Type ~= "harv" and unit.Type ~= "mcv"
						and Claims[unit.ActorID] == nil
						and unit.HasProperty("Location") and unit.HasProperty("AttackMove") then
						local distance = Distance(unit.Location, anchor.Location)
						if distance <= 900 then
							candidates[#candidates + 1] = { unit = unit, distance = distance }
						end
					end
				end
				if bestCandidates == nil or #candidates > #bestCandidates then
					bestCandidates = candidates
				end
			end
		end
	end
	if bestCandidates == nil then return end
	local launchSize = math.min(raidSize, #bestCandidates)
	if launchSize < math.min(raidSize, 4) then return end
	table.sort(bestCandidates, function(a, b) return a.distance < b.distance end)
	for i = 1, launchSize do
		local unit = bestCandidates[i].unit
		if unit.HasProperty("Stop") then unit.Stop() end
		if unit.HasProperty("Stance") then unit.Stance = "AttackAnything" end
		DeployedUnits[unit.ActorID] = true
		AI.OrderAttackBase(unit, ctx)
	end
	RaidCooldownUntil = DateTime.GameTime + DateTime.Seconds(raidCooldown)
end


SellForHarvester = function()
	if not Settings.replaceHarvester then return end
	if DateTime.GameTime - LastEconomySellTime < DateTime.Seconds(20) then return end
	local procs = 0
	for _, proc in ipairs(Nod.GetActorsByType("proc")) do
		if AI.IsAliveAndInWorld(proc) and proc.Owner == Nod then procs = procs + 1 end
	end
	if procs == 0 then return end
	if LiveHarvesterCount() >= procs * Settings.harvestersPerRefinery then return end
	if Nod.Cash >= Actor.Cost("harv") then return end
	for _, silo in ipairs(Nod.GetActorsByType("silo")) do
		if AI.IsAliveAndInWorld(silo) and silo.Owner == Nod and silo.Sell ~= nil then
			LastEconomySellTime = DateTime.GameTime
			silo.Sell()
			return
		end
	end
end

---@param gdi player
---@param nod player
function StartNodAI(gdi, nod)
	if Started then return end
	Started = true
	GDI, Nod = gdi, nod
	-- nod13-style difficulty scaling: Hard gets a war chest on top
	-- of the INI credits (Easy/Normal unchanged).
	Nod.Cash = NodStartCash + (GameDifficulty == "hard" and 3000 or 0)


	nodBase = AI.NewBase({
		player = Nod,
		yard = { 26, 57 },
		defenderReserve = 0,
		-- 52 (not the gdi13a 24): the north PROC (11,9) sits ~50 cells
		-- South main base radius; the north PROC (11,9) belongs to
		-- the north base below, so this radius only covers the south.
		baseRadius = 20,
	})
	-- Per-cluster bases (nod13b/c multi-base economy pattern on a
	-- single Nod house): the north cluster keeps its own refinery,
	-- harvesters and production buildings; nodBase above stays the
	-- south main base for contexts. The radii partition the
	-- refineries (north PROC (11,9) belongs to the north base,
	-- south PROCs to the main base), so the south radius no longer
	-- needs to reach across the map.
	northBase = AI.NewBase({ player = Nod, yard = { 22, 9 }, defenderReserve = 0, baseRadius = 20 })
	nodBases = { nodBase, northBase }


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
		-- Standard campaign-ai behavior: repair Nod buildings below 70 %.
		repairThreshold = 0.7,
		-- All-out trigger: a core base building damaged by GDI starts
		-- the all-out attack (one-shot; see StartAllOut).
		---@param self any
		---@param attacker actor
		---@param damage integer
		onDamage = function(self, attacker, damage)
			if damage == nil or damage <= 0 then return end
			if attacker == nil or attacker.Owner ~= GDI then return end
			if IsCoreBaseBuilding(self) then
				StartAllOut()
			else
				LocalDefenseResponse(self)
			end
		end,
		---@param actor actor
		---@return boolean
		exclude = function(actor)
			if not AI.IsAliveAndInWorld(actor) then return false end
			return Claims[actor.ActorID] ~= nil
		end,
	}

	for _, base in ipairs(nodBases) do
		AI.InitEconomy(base, {
			harvesterKind = "harv",
			refineryKind = "proc",
			harvesterProductionKind = "afld",
		})
		-- No AdoptFreeHarvesters here: it would track every
		-- harvester into every base (see EconomyTick helper).
	end
	for _, harv in ipairs(Nod.GetActorsByType("harv")) do
		if AI.IsAliveAndInWorld(harv) then
			-- Each harvester belongs to its nearest cluster base.
			local bestBase, bestDistance = nodBase, nil
			for _, base in ipairs(nodBases) do
				local dx = harv.Location.X - base.yard[1]
				local dy = harv.Location.Y - base.yard[2]
				local distance = dx * dx + dy * dy
				if bestDistance == nil or distance < bestDistance then
					bestBase, bestDistance = base, distance
				end
			end
			AI.TrackHarvester(bestBase, harv)
			AI.StartHarvester(harv, bestBase)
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
			-- Track into the nearest cluster base (the replacement was
			-- built at that cluster's AFLD), not always the main base.
			local bestBase = nodBase
			if unit.HasProperty("Location") then
				local bestDistance = nil
				for _, base in ipairs(nodBases) do
					local dx = unit.Location.X - base.yard[1]
					local dy = unit.Location.Y - base.yard[2]
					local distance = dx * dx + dy * dy
					if bestDistance == nil or distance < bestDistance then
						bestBase, bestDistance = base, distance
					end
				end
			end
			AI.TrackHarvester(bestBase, unit)
			AI.StartHarvester(unit, bestBase)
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
	AI.RepeatingTick(15, RaidTick,
		function() return ProductionStarted and not AllHunting and not AllOutStarted end, IsDone)()
	AI.RepeatingTick(15, EconomyTick, nil, IsDone)()
	AI.RepeatingTick(10, HuntTick,
		function() return AllHunting end, IsDone)()
	AI.RepeatingTick(10, AllOutTick,
		function() return AllOutStarted end, IsDone)()
	AI.RepeatingTick(10, ChinookAttackTick,
		function() return Chinook1.sent or Chinook2.sent or Chinook3.sent end, IsDone)()
end

function StartNodProduction()
	if MissionFinished then return end
	ProductionStarted = true
end

---@param name string
function StartNodTeam(name)
	if MissionFinished or AllHunting then return end
	if name == "atk1" and Atk1Stopped then return end
	local definition = TeamDefs[name]
	if definition == nil then return end
	CreateTeam(definition)
end
