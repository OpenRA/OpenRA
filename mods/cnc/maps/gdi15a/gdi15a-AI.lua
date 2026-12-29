--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   as published by the Free Software Foundation, either version 3 of
   the License, or (at your option) any later version. For more
   information, see COPYING.
]]

-- Nod AI for GDI mission 15a, The Temple of Nod (SCG15EA.INI).
--
-- Original time unit is 6 s per Time step. [Triggers] mapping (gdi15a.lua):
--   prod    Time 5    Nod production from 30 s.
--   grd1    Time 2    Create Team grd1 at 12 s (LTNK x2 patrol, Loop:0).
--   auto    Time 250  Autocreate teams auto1-auto12 from 1500 s
--           (MaxAllowed=1 each, one team per 6 s TeamTime tick).
--   atk1    Time 90   Create Team nod1 at 540 s.
--   atk2    Time 95   Create Team nod4 at 570 s.
--   atk3    Time 150  Create Team nod2 at 900 s.
--   atk4    Time 155  Create Team nod3 at 930 s.
--   atk5    Time 180  Create Team nod5 at 1080 s.
--   hunt    Destroyed on all eight tagged buildings -> StartAllHunt.
--   nuk1    Destroyed on all five tagged buildings -> base nuke.
--   nuk2    Attacked on the TMPL -> temple nuke (LaunchNodNuke below).
-- gdi1/gdi2 are the GDI MCV/MTNK reinforcements (gdi15a.lua), not AI
-- teams. chn1 (E3/E6/TRAN) has no INI trigger; it is wired by port
-- decision as a one-shot drop at 1200 s (SendNodChinook below).
-- nod1 and nod2 are IsPrebuilt=1 and supply the production
-- quota (HouseClass::Suggest_New_Object); the other teams only create
-- demand while they exist and are below strength.
--
-- Loop targets follow the gdi13a convention: Loop:N resumes at INI
-- mission N (0-based), so the Lua loopTo is that step (1-based):
-- grd1 Loop:0 -> step 1, auto2 Loop:4 -> its Guard step (5), auto1/auto3
-- Loop:5 -> their Guard steps (6). There is no Rampage in this mission.
--
-- Only Guard-mission units are recruitable (TeamClass::Add rejects Area
-- Guard, Hunt, Sticky, Sleep and Harvest). InitialGuardUnits below are
-- the Guard units by map actor; everything else must be produced. The
-- Area Guard vehicles/infantry and the Harvest-mission HARV stay
-- passive pickets.
--
-- Wiped clusters are pruned from the [Base] rebuild plan (gdi13a
-- SouthBaseGone pattern generalized to both FACT clusters; see
-- CheckWipedBases at RebuildTick). The HAND/OBLI cells below are
-- already the TD-foundation/OpenRA cells, raw anchors +1 row, like
-- the imported map actors.
--
-- Shared with gdi15a.lua: MissionFinished, StartNodAI,
-- StartNodProduction, ActivateNodAutocreate, StartNodTeam, StartAllHunt,
-- LaunchNodNuke.
local AI = CampaignAI

-- Difficulty follows the campaign ScriptLobbyDropdown convention (gdi04b):
-- TD slows AI building construction on easy/normal (TechnoTypeClass::Raw_Cost)
-- and skips harvester replacement on easy (HouseClass::Suggest_New_Object).
-- Max produced combat units: 4/6/12. Nod start cash is fixed by the
-- original mission data: [BadGuy] Credits=50 -> 5000.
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
local NodStartCash = 5000

local GDI
local Nod
local nodBase
local westBase
local midBase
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
local AllOutStarted = false
local TrackedHarvesterKills = {}

-- The Temple of Nod (Actor248 at 55,57), the source of both nuclear
-- shots (nuk2 tag; TD target selection in LaunchNodNuke below).
local Temple = Actor248
local TempleNukeLaunched = false
local BaseNukeLaunched = false
-- Nod missile target priorities (TD computer-player threat order):
-- SAMs and advanced guard towers first, then command/defense assets.
local NukePriorities = {
	sam = 100, atwr = 100, gtwr = 100,
	eye = 90,
	hq = 80,
	fact = 70,
	weap = 60,
	proc = 50, hand = 50, afld = 50,
	nuk2 = 40, nuke = 40,
	silo = 10,
}
local NukeBuildingTypes = {
	fact = true, proc = true, hand = true, barr = true, afld = true,
	hpad = true, silo = true, sam = true, gun = true, obli = true,
	nuk2 = true, nuke = true, tmpl = true, hq = true, eye = true,
	weap = true, gtwr = true, atwr = true, pyle = true, miss = true,
	bio = true, fix = true, hosp = true,
}

-- Guard-mission units only (TeamClass::Add): LTNK Actor305 (37,40) and
-- Actor306 (38,40), FTNK Actor307 (39,40) and Actor308 (40,40), BGGY
-- Actor309 (33,56) and Actor310 (32,56), ARTY Actor311 (31,56) and
-- Actor312 (30,56) plus E3 Actor313 (18,4) and Actor314 (10,13) are the
-- only Guard-mission units on the map. The Area Guard STNK/FTNK/BGGY/
-- ARTY/E1/E3/E4 pickets, the Hunt FTNK and the Harvest HARV stay passive
-- outside the team pool; all other team infantry must be produced.
local InitialGuardUnits = {
	Actor305, Actor306, Actor307, Actor308, Actor309,
	Actor310, Actor311, Actor312, Actor313, Actor314,
}

-- Hard-only extra map units (SCG15EA hard pickets): one duplicate of
-- every Nod combat map unit on Hard, placed next to the original,
-- Defend stance, not part of the team recruitment pool. 27 extra
-- (3 STNK, 3 FTNK, 2 LTNK, 2 BGGY, 2 ARTY, 4 E1, 7 E3, 4 E4).
local HardExtraPlan = {
	{ "stnk", 52, 54, 128 }, -- dup of Actor298
	{ "stnk", 30, 45, 0 }, -- dup of Actor299
	{ "stnk", 45, 43, 0 }, -- dup of Actor300
	{ "ftnk", 33, 9, 256 }, -- dup of Actor304
	{ "ltnk", 37, 39, 0 }, -- dup of Actor305
	{ "ltnk", 38, 39, 0 }, -- dup of Actor306
	{ "ftnk", 39, 39, 0 }, -- dup of Actor307
	{ "ftnk", 41, 40, 0 }, -- dup of Actor308
	{ "bggy", 33, 55, 0 }, -- dup of Actor309
	{ "bggy", 32, 55, 0 }, -- dup of Actor310
	{ "arty", 31, 55, 0 }, -- dup of Actor311
	{ "arty", 30, 55, 0 }, -- dup of Actor312
	{ "e3", 18, 3, 0 }, -- dup of Actor313
	{ "e3", 10, 12, 0 }, -- dup of Actor314
	{ "e1", 33, 41, 0 }, -- dup of Actor315
	{ "e1", 42, 38, 0 }, -- dup of Actor316
	{ "e1", 33, 38, 0 }, -- dup of Actor317
	{ "e1", 40, 38, 0 }, -- dup of Actor318
	{ "e3", 38, 52, 0 }, -- dup of Actor319
	{ "e3", 47, 32, 0 }, -- dup of Actor320
	{ "e3", 39, 41, 0 }, -- dup of Actor321
	{ "e3", 45, 39, 0 }, -- dup of Actor322
	{ "e3", 44, 42, 0 }, -- dup of Actor323
	{ "e4", 41, 36, 0 }, -- dup of Actor324
	{ "e4", 44, 39, 0 }, -- dup of Actor325
	{ "e4", 43, 40, 0 }, -- dup of Actor326
	{ "e4", 45, 30, 0 }, -- dup of Actor327
}
local HardExtraUnits = {}
local HardRageWatched = {}

local TeamCreations = {}

local TeamDefs = {
	nod1 = {
		name = "nod1",
		composition = { { "e1", 4 }, { "e3", 2 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint2.Location },
			{ kind = "move", cell = waypoint3.Location },
			{ kind = "move", cell = waypoint4.Location },
			{ kind = "attack", target = "units", seconds = 540 },
		},
	},
	nod2 = {
		name = "nod2",
		composition = { { "e3", 2 }, { "e4", 2 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint10.Location },
			{ kind = "attack", target = "base", seconds = 300 },
		},
	},
	nod3 = {
		name = "nod3",
		composition = { { "e3", 2 }, { "ltnk", 1 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint2.Location },
			{ kind = "move", cell = waypoint3.Location },
			{ kind = "move", cell = waypoint4.Location },
			{ kind = "attack", target = "base", seconds = 360 },
		},
	},
	nod4 = {
		name = "nod4",
		composition = { { "e4", 2 }, { "bggy", 1 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint10.Location },
			{ kind = "attack", target = "units", seconds = 240 },
		},
	},
	nod5 = {
		name = "nod5",
		composition = { { "e1", 3 }, { "arty", 1 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint2.Location },
			{ kind = "move", cell = waypoint3.Location },
			{ kind = "move", cell = waypoint4.Location },
			{ kind = "attack", target = "base", seconds = 300 },
		},
	},
	grd1 = {
		name = "grd1",
		composition = { { "ltnk", 2 } },
		steps = {
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "guard", seconds = 12 },
			{ kind = "move", cell = waypoint2.Location },
			{ kind = "guard", seconds = 12 },
			{ kind = "move", cell = waypoint8.Location },
			{ kind = "guard", seconds = 12 },
			{ kind = "move", cell = waypoint2.Location },
			{ kind = "guard", seconds = 12 },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "guard", seconds = 12 },
			{ kind = "move", cell = waypoint5.Location },
			{ kind = "guard", seconds = 12 },
			{ kind = "move", cell = waypoint9.Location },
			{ kind = "guard", seconds = 12 },
			{ kind = "move", cell = waypoint5.Location },
			{ kind = "guard", seconds = 12 },
		},
		-- Loop:0 -> first step (gdi13a convention).
		loopTo = 1,
	},
	auto1 = {
		name = "auto1",
		composition = { { "arty", 1 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint5.Location },
			{ kind = "move", cell = waypoint6.Location },
			{ kind = "move", cell = waypoint7.Location },
			{ kind = "guard", seconds = 30 },
		},
		-- Loop:5 -> the Guard step above (Lua step 6).
		loopTo = 6,
	},
	auto2 = {
		name = "auto2",
		composition = { { "stnk", 1 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint5.Location },
			{ kind = "move", cell = waypoint11.Location },
			{ kind = "guard", seconds = 30 },
		},
		-- Loop:4 -> the Guard step above (Lua step 5).
		loopTo = 5,
	},
	auto3 = {
		name = "auto3",
		composition = { { "arty", 1 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint2.Location },
			{ kind = "move", cell = waypoint8.Location },
			{ kind = "move", cell = waypoint12.Location },
			{ kind = "guard", seconds = 30 },
		},
		-- Loop:5 -> the Guard step above (Lua step 6).
		loopTo = 6,
	},
	auto4 = {
		name = "auto4",
		composition = { { "e1", 3 }, { "e3", 2 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint2.Location },
			{ kind = "move", cell = waypoint3.Location },
			{ kind = "move", cell = waypoint4.Location },
			{ kind = "attack", target = "units", seconds = 300 },
		},
	},
	auto5 = {
		name = "auto5",
		composition = { { "e3", 3 }, { "e4", 2 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint10.Location },
			{ kind = "attack", target = "base", seconds = 300 },
		},
	},
	auto6 = {
		name = "auto6",
		composition = { { "e4", 2 }, { "bggy", 1 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint2.Location },
			{ kind = "move", cell = waypoint3.Location },
			{ kind = "move", cell = waypoint4.Location },
			{ kind = "attack", target = "units", seconds = 300 },
		},
	},
	auto7 = {
		name = "auto7",
		composition = { { "bggy", 2 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint10.Location },
			{ kind = "attack", target = "base", seconds = 300 },
		},
	},
	auto8 = {
		name = "auto8",
		composition = { { "e3", 2 }, { "ltnk", 1 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint10.Location },
			{ kind = "attack", target = "base", seconds = 300 },
		},
	},
	auto9 = {
		name = "auto9",
		composition = { { "e1", 2 }, { "ltnk", 2 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint2.Location },
			{ kind = "move", cell = waypoint3.Location },
			{ kind = "move", cell = waypoint4.Location },
			{ kind = "attack", target = "units", seconds = 360 },
		},
	},
	auto10 = {
		name = "auto10",
		composition = { { "e4", 2 }, { "stnk", 1 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint10.Location },
			{ kind = "attack", target = "units", seconds = 240 },
		},
	},
	auto11 = {
		name = "auto11",
		composition = { { "stnk", 2 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint2.Location },
			{ kind = "move", cell = waypoint3.Location },
			{ kind = "move", cell = waypoint4.Location },
			{ kind = "attack", target = "base", seconds = 300 },
		},
	},
	auto12 = {
		name = "auto12",
		composition = { { "e3", 2 }, { "ftnk", 1 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint10.Location },
			{ kind = "attack", target = "units", seconds = 300 },
		},
	},
	-- Dead TeamType: referenced by no trigger and never wired.
	chn1 = {
		name = "chn1",
		composition = { { "e3", 2 }, { "e6", 3 }, { "tran", 1 } },
		steps = {
			{ kind = "move", cell = waypoint13.Location },
			{ kind = "unload", cell = waypoint13.Location },
			{ kind = "attack", target = "base", seconds = 540 },
		},
	},
}
local AutoTeamOrder = { "auto1", "auto2", "auto3", "auto4", "auto5", "auto6", "auto7", "auto8", "auto9", "auto10", "auto11", "auto12" }
local AutoMaxAllowed = { auto1 = 1, auto2 = 1, auto3 = 1, auto4 = 1, auto5 = 1, auto6 = 1, auto7 = 1, auto8 = 1, auto9 = 1, auto10 = 1, auto11 = 1, auto12 = 1 }
local InfantryOrder = { "e1", "e3", "e4" }
local VehicleOrder = { "bggy", "ltnk", "arty", "ftnk", "stnk" }
local KindOrder = { e1 = 1, e3 = 2, e4 = 3, bggy = 1, ltnk = 2, arty = 3, ftnk = 4, stnk = 5 }

-- [Base] (31 nodes), in the original node order. The campaign AI rebuilds
-- holes at the exact node coordinates (BUILDING.CPP Exit_Object,
-- GAME_NORMAL). hand/obli nodes use the shifted TD-foundation/OpenRA
-- cells (raw anchors +1 row, like the imported map actors).
local BasePlan = {
	{ "nuk2", 29, 37 },
	{ "nuk2", 27, 34 },
	{ "nuk2", 27, 37 },
	{ "hand", 44, 48 },
	{ "obli", 39, 58 },
	{ "obli", 54, 60 },
	{ "obli", 52, 49 },
	{ "gun", 38, 51 },
	{ "gun", 36, 56 },
	{ "gun", 8, 27 },
	{ "gun", 46, 46 },
	{ "gun", 52, 46 },
	{ "fact", 5, 54 },
	{ "fact", 44, 57 },
	{ "proc", 54, 48 },
	{ "proc", 41, 49 },
	{ "silo", 53, 41 },
	{ "silo", 55, 39 },
	{ "silo", 55, 41 },
	{ "silo", 57, 41 },
	{ "silo", 53, 39 },
	{ "silo", 57, 39 },
	{ "sam", 57, 51 },
	{ "sam", 40, 48 },
	{ "afld", 42, 54 },
	{ "nuk2", 42, 57 },
	{ "nuk2", 57, 48 },
	{ "nuk2", 40, 57 },
	{ "nuk2", 58, 57 },
	{ "nuk2", 50, 58 },
	{ "nuk2", 4, 56 },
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
			-- Mission finished for this team: back to Defend so a
			-- dissolved Attack team does not keep hunting (gdi14 pattern).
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
		-- Only documented for the dead chn1 TeamType (never routed as a
		-- normal team).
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

	-- IsPrebuilt=1 in [TeamTypes] (nod1, nod2, in that order).
	-- HOUSE.CPP caps the running counter at 5 after each prebuilt
	-- class, not just the prebuilt value. Vehicle entries of prebuilt
	-- teams are handled by VehicleNeed demand, not here.
	local prebuilt = { TeamDefs.nod1, TeamDefs.nod2 }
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
	local need = { bggy = 0, ltnk = 0, arty = 0, ftnk = 0, stnk = 0 }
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
-- to both FACT clusters): once every building of a cluster is dead
-- (or no longer owned by Nod), its [Base] nodes leave the rebuild
-- plan, so the AI stops rebuilding at a ruined base while the other
-- cluster's FACT still lives (playtest finding: after wiping a base
-- the AI kept rebuilding there). The mid-map cluster around
-- (27-38, 33-40) has no FACT of its own; its NUK2 nodes are pruned
-- once its buildings (the nuk1 set) are wiped.
local WestBaseBuildings = { Actor255, Actor273, Actor276, Actor296, Actor297 }
local WestBaseGone = false
local SouthEastBaseBuildings = { Actor247, Actor260, Actor261, Actor270, Actor271, Actor272, Actor280, Actor282 }
local SouthEastBaseGone = false
-- The mid-map cluster has no FACT (its buildings are the nuk1
-- trigger set); prune its three NUK2 nodes once wiped too.
local MidBaseBuildings = { Actor251, Actor252, Actor253, Actor283, Actor285 }
local MidBaseGone = false

local function CheckWipedBases()
	if not WestBaseGone then
		local alive = false
		for _, building in ipairs(WestBaseBuildings) do
			if AI.IsAliveAndInWorld(building) and building.Owner == Nod then
				alive = true
				break
			end
		end
		if not alive then
			WestBaseGone = true
			local kept = {}
			for _, entry in ipairs(BasePlan) do
				if entry[2] > 12 then kept[#kept + 1] = entry end
			end
			BasePlan = kept
		end
	end
	if not MidBaseGone then
		local alive = false
		for _, building in ipairs(MidBaseBuildings) do
			if AI.IsAliveAndInWorld(building) and building.Owner == Nod then
				alive = true
				break
			end
		end
		if not alive then
			MidBaseGone = true
			local kept = {}
			for _, entry in ipairs(BasePlan) do
				if not (entry[2] < 36 and entry[3] >= 30 and entry[3] < 39) then kept[#kept + 1] = entry end
			end
			BasePlan = kept
		end
	end
	if not SouthEastBaseGone then
		local alive = false
		for _, building in ipairs(SouthEastBaseBuildings) do
			if AI.IsAliveAndInWorld(building) and building.Owner == Nod then
				alive = true
				break
			end
		end
		if not alive then
			SouthEastBaseGone = true
			local kept = {}
			for _, entry in ipairs(BasePlan) do
				if not (entry[3] >= 39 and entry[2] >= 36) then kept[#kept + 1] = entry end
			end
			BasePlan = kept
		end
	end
end


-- Per-cluster construction-yard gate (nod13 per-base rebuild
-- pattern): a FACT cluster only rebuilds its non-FACT nodes while
-- its own FACT lives. The FACT node itself may be rebuilt with
-- help from any live FACT (the global gate in RebuildTick still
-- applies). Clusters without a FACT of their own (EA mid) are not
-- gated here.
local WestFactBuildings = { Actor273 }
local SouthEastFactBuildings = { Actor272 }

---@param entry table
local function BaseForEntry(entry)
	if entry[2] <= 12 then return westBase end
	if entry[3] >= 39 and entry[2] >= 36 then return nodBase end
	return midBase
end

---@param entry table
---@return boolean
local function ClusterFactAlive(entry)
	if entry[1] == "fact" then return true end
	local facts = nil
	if entry[2] <= 12 then
		facts = WestFactBuildings
	elseif entry[3] >= 39 and entry[2] >= 36 then
		facts = SouthEastFactBuildings
	end
	if facts == nil then return true end
	for _, fact in ipairs(facts) do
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

-- All-out attack (gdi13a pattern, here on every difficulty): a core
-- base building damaged by GDI, or the loss of the last harvester,
-- sends every unclaimed Nod ground attacker (except HARV/MCV) at
-- the GDI base, one-shot, with idle units re-ordered every 10 s.
-- Claimed team members keep their routes; production continues.
-- Outlying defenses (SAM/GUN/OBLI) and BIO do not count as an
-- attack on the base.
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

-- Nuclear missiles. TD computer-player semantics: the Temple fires
-- immediately at the most threatening GDI building (priorities above,
-- smallest ActorID breaks ties), falling back to the GDI MCV and then
-- to the nearest GDI ground attacker. Each shot fires at most once:
-- "temple" when the Temple is attacked (nuk2), "base" when the five
-- nuk1 buildings are all destroyed. The TMPL itself is not buildable
-- here (rules.yaml); the missile comes from this Lua only.
---@param a actor
---@param b actor
---@return boolean
local function KeyLess(a, b)
	local keyA = a.ActorID
	local keyB = b.ActorID
	if type(keyA) == "number" and type(keyB) == "number" then return keyA < keyB end
	return tostring(keyA) < tostring(keyB)
end

---@param actorType string
local function NukePriorityOf(actorType)
	local priority = NukePriorities[actorType]
	if priority ~= nil then return priority end
	if NukeBuildingTypes[actorType] then return 20 end
	return nil
end

---@param temple actor
local function FindNukeTarget(temple)
	local best = nil
	local bestPriority = nil
	for _, actor in ipairs(GDI.GetActors()) do
		if AI.IsAliveAndInWorld(actor) then
			local priority = NukePriorityOf(actor.Type)
			if priority ~= nil then
				if best == nil or priority > bestPriority
					or (priority == bestPriority and KeyLess(actor, best)) then
					best, bestPriority = actor, priority
				end
			end
		end
	end
	if best ~= nil then return best end

	local mcv = nil
	for _, actor in ipairs(GDI.GetActorsByType("mcv")) do
		if AI.IsAliveAndInWorld(actor) and (mcv == nil or KeyLess(actor, mcv)) then
			mcv = actor
		end
	end
	if mcv ~= nil then return mcv end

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

---@param kind string
function LaunchNodNuke(kind)
	if MissionFinished or GDI == nil or Nod == nil then return end
	if kind == "temple" then
		if TempleNukeLaunched then return end
		TempleNukeLaunched = true
	else
		if BaseNukeLaunched then return end
		BaseNukeLaunched = true
	end

	local temple = Temple
	if not (AI.IsAliveAndInWorld(temple) and temple.Owner == Nod) then
		temple = nil
		for _, actor in ipairs(Nod.GetActorsByType("tmpl")) do
			if AI.IsAliveAndInWorld(actor) then
				temple = actor
				break
			end
		end
	end
	if temple == nil or not temple.HasProperty("ActivateNukePower") then return end

	local target = FindNukeTarget(temple)
	if target == nil then return end

	Media.PlaySpeechNotification(GDI, "NuclearWarheadApproaching")
	temple.ActivateNukePower(target.Location)
end

local RaidClusters = {
	{ buildings = WestBaseBuildings, gone = function() return WestBaseGone end },
	{ buildings = MidBaseBuildings, gone = function() return MidBaseGone end },
	{ buildings = SouthEastBaseBuildings, gone = function() return SouthEastBaseGone end },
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


-- chn1 transport drop. The INI TeamType has no trigger; wired by
-- port decision (transport helicopters in this mission) as a
-- one-shot late drop at 1200 s: one TRAN with E3 x2 + E6 x3 from
-- the north edge (BadGuy Edge=North) to waypoint 13 (8,3), the
-- E6s capturing like in gdi13a, the rest attacking the GDI base
-- for Attack Base:90 (540 s).
local ChinookSent = false
local ChinookPassengers = {}
local ChinookAttackUntil = 0
local ChinookCaptureClaims = {}
local NorthEntry13 = CPos.New(8, 2)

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
	if MissionFinished then return end
	if ChinookSent and DateTime.GameTime <= ChinookAttackUntil then
		for _, unit in ipairs(ChinookPassengers) do
			if AI.IsAliveAndInWorld(unit) and unit.IsIdle then
				OrderChinookPassenger(unit)
			end
		end
	end
end

function SendNodChinook()
	if MissionFinished or ChinookSent then return end
	ChinookSent = true
	Media.PlaySpeechNotification(Nod, "Reinforce")
	local result = Reinforcements.ReinforceWithTransport(Nod, "tran",
		{ "e3", "e3", "e6", "e6", "e6" },
		{ NorthEntry13, waypoint13.Location }, { NorthEntry13 })
	local tran = result[1]
	Trigger.OnPassengerExited(tran, function(_, passenger)
		if MissionFinished or passenger == nil or passenger.IsDead then return end
		ChinookPassengers[#ChinookPassengers + 1] = passenger
		if passenger.HasProperty("Stance") then passenger.Stance = "AttackAnything" end
		-- OnPassengerExited fires before the passenger joins the world;
		-- defer the attack order by one tick (deceit pattern).
		Trigger.AfterDelay(0, function()
			if MissionFinished then return end
			OrderChinookPassenger(passenger)
		end)
	end)
	ChinookAttackUntil = DateTime.GameTime + DateTime.Seconds(540)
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
		yard = { 44, 57 },
		defenderReserve = 0,
		-- SE main base radius; the mid PROC (38,33) belongs to the
		-- mid base below, the two SE PROCs to this base.
		baseRadius = 22,
	})
	-- Per-cluster bases (nod13b/c multi-base economy pattern on a
	-- single Nod house): each cluster keeps its own harvesters,
	-- production buildings and rebuild slot; nodBase above stays
	-- the SE main base for contexts. The radii partition the
	-- refineries (mid PROC (38,33) belongs to the mid base, both
	-- SE PROCs to the main base).
	westBase = AI.NewBase({ player = Nod, yard = { 5, 54 }, defenderReserve = 0, baseRadius = 16 })
	midBase = AI.NewBase({ player = Nod, yard = { 38, 33 }, defenderReserve = 0, baseRadius = 14 })
	nodBases = { nodBase, westBase, midBase }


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
	AI.RepeatingTick(10, ChinookAttackTick,
		function() return ChinookSent and DateTime.GameTime <= ChinookAttackUntil end, IsDone)()
	AI.RepeatingTick(15, EconomyTick, nil, IsDone)()
	AI.RepeatingTick(10, HuntTick,
		function() return AllHunting end, IsDone)()
	AI.RepeatingTick(10, AllOutTick,
		function() return AllOutStarted end, IsDone)()
end

function StartNodProduction()
	if MissionFinished then return end
	ProductionStarted = true
end

---@param name string
function StartNodTeam(name)
	if MissionFinished or AllHunting then return end
	local definition = TeamDefs[name]
	if definition == nil or definition.teamTime then return end
	CreateTeam(definition)
end
