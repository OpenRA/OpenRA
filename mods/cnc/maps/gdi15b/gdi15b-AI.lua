--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   as published by the Free Software Foundation, either version 3 of
   the License, or (at your option) any later version. For more
   information, see COPYING.
]]

-- Nod AI for GDI mission 15b, The Temple of Nod (SCG15EB.INI).
--
-- Original time unit is 6 s per Time step. [Triggers] mapping
-- (gdi15b.lua):
--   prod    Player Enters (45 cells) -> Nod production.
--   auto    Player Enters (22 cells) -> autocreate teams nod14,
--           nod13, nod12, nod6, nod7, nod9, nod10, nod11 (in this
--           order). nod8 is autocreate in [TeamTypes] but has
--           MaxAllowed=0 and is never created; it is kept in
--           TeamDefs so the audit stays complete.
--   atk1    Attacked on two BGGY -> Create Team nod3.
--   atk2/3/4 Time 90/140/180 -> Create Team nod4/nod5/nod6.
--   xxxx    Time 70, Persist=2 -> Create Team xxxx every 420 s
--           until delx (in gdi15b.lua).
--   yyyy    Time 100, Persist=2 -> Create Team yyyy every 600 s
--           until dely (in gdi15b.lua).
--   nuk2    Attacked on the TMPL -> LaunchNodNuke("temple").
--   nuk1    Destroyed on all four tagged buildings ->
--           LaunchNodNuke("base").
--   hunt    Destroyed on all eight tagged buildings ->
--           StartAllHunt.
--   chn1    Time 310 -> SendNodChinook (E6 x5 drop at waypoint 18).
--   chn2    # Bldgs Dstr. 450 BadGuy -> SendNodChinook2 (STNK drop
--           at waypoint 9), counted over all Nod building deaths.
-- Additionally the gdi13a all-out pattern is kept (not an
-- original [Triggers] entry, as in gdi13a/gdi15a/gdi15c): a core
-- base building damaged by GDI, or the loss of the last
-- harvester, sends every unclaimed Nod ground attacker (except
-- HARV/MCV) at the GDI base, one-shot; claimed team members keep
-- their routes and production continues. The hard-only complete
-- all-out on BIO damage from gdi13a is not part of this mission
-- (there is no BIO-complete-all-out trigger here).
-- nod1/nod2 are patrol TeamTypes referenced by no trigger and are
-- not autocreate: they are kept in TeamDefs and not wired. The
-- mcv/gdi1 TeamTypes are the rnf1/rnf2 landing-craft payloads
-- (sent from gdi15b.lua) and chin1/chin2 are the chinook payloads
-- below; all four stay in TeamDefs for completeness. There are no
-- IsPrebuilt teams and no prebuilt production quota in this
-- mission (the prebuilt list is empty).
--
-- Loop targets follow the gdi08a/gdi09/gdi11/gdi14 convention:
-- Loop:N resumes at INI mission N (0-based), i.e. at Lua step
-- N + 1; Loop:0 therefore resumes at the first step (loopTo = 1).
-- In this mission the only loops are the dead nod1/nod2 patrols
-- (both Loop:0).
--
-- Only Guard-mission units are recruitable (TeamClass::Add rejects
-- Area Guard, Hunt, Sticky, Sleep and Harvest). InitialGuardUnits
-- below are the Guard units by map actor; everything else must be
-- produced. The Area Guard vehicles/infantry, the Hunt FTNK and
-- both HARV stay passive pickets outside the team pool.
--
-- Shared with gdi15b.lua: MissionFinished, StartNodAI,
-- StartNodProduction, ActivateNodAutocreate, StartNodTeam,
-- StartAllHunt, LaunchNodNuke, SendNodChinook.
local AI = CampaignAI

-- Difficulty follows the campaign ScriptLobbyDropdown convention
-- (gdi04b/gdi13a): TD slows AI building construction on
-- easy/normal (TechnoTypeClass::Raw_Cost) and skips harvester
-- replacement on easy (HouseClass::Suggest_New_Object). Max
-- produced combat units: 4/6/12. Nod start cash is fixed by the
-- original mission data: [BadGuy] Credits=20 -> 2000.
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
local NodStartCash = 2000

local GDI
local Nod
local nodBase
local eastBase
local nodBases
local ctx
local SellForHarvester
local AdoptHarvestersToNearestBase
-- Local only (scope cleanup): the harness reaches it via
-- lua-locals (H.AIFile.SendNodChinook2); gdi15b.lua does not
-- call it (the caller is WatchNodBuilding in this file).
local SendNodChinook2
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
local ChinookSent = false
local ChinookPassengers = {}
local ChinookAttackUntil = 0
local Chinook2Sent = false
local Chinook2Passengers = {}
local Chinook2AttackUntil = 0
local NodBuildingDeaths = 0
local AllOutStarted = false
local TrackedHarvesterKills = {}
local TempleNukeLaunched = false
local BaseNukeLaunched = false
-- East house-edge entry for the chin1/chin2 TRANs (BadGuy Edge=East
-- in the original mission data), aligned with the TD Unload cells:
-- waypoint 18 (4,53) for chin1 and waypoint 9 (13,31) for chin2.
local EastEntry53 = CPos.New(61, 53)
local EastEntry31 = CPos.New(61, 31)

-- Guard-mission units only (TeamClass::Add): the 25 Guard vehicles
-- and infantry of the south-eastern Nod cluster (Actor257-260,
-- Actor263-267 and Actor274-289). Actor261 (FTNK, Hunt), the Area
-- Guard pickets Actor250-256/Actor268-273 and both HARV are not
-- recruitable.
local InitialGuardUnits = {
	Actor257, Actor258, Actor259, Actor260,
	Actor263, Actor264, Actor265, Actor266, Actor267,
	Actor274, Actor275, Actor276, Actor277, Actor278, Actor279,
	Actor280, Actor281, Actor282, Actor283, Actor284, Actor285,
	Actor286, Actor287, Actor288, Actor289,
}

-- Hard-only extra map pickets (38 units): duplicates of the 38
-- numbered Nod combat map units (Actor250-289 without HARV/MCV),
-- on the nearest free neighbouring cell next to each original,
-- Defend stance, not part of the team recruitment pool.
local HardExtraPlan = {
	{ "ftnk", 51, 13, 0 },
	{ "arty", 58, 45, 0 },
	{ "stnk", 10, 12, 640 },
	{ "stnk", 38, 26, 0 },
	{ "stnk", 31, 22, 0 },
	{ "stnk", 50, 7, 0 },
	{ "ltnk", 46, 40, 0 },
	{ "ltnk", 47, 40, 0 },
	{ "bggy", 48, 40, 0 },
	{ "bggy", 49, 40, 0 },
	{ "ftnk", 12, 50, 384 },
	{ "ftnk", 51, 38, 512 },
	{ "ftnk", 52, 35, 512 },
	{ "stnk", 42, 42, 0 },
	{ "ltnk", 50, 38, 512 },
	{ "ltnk", 50, 35, 512 },
	{ "e3", 42, 33, 0 },
	{ "e3", 51, 26, 0 },
	{ "e3", 49, 26, 0 },
	{ "e3", 35, 21, 0 },
	{ "e3", 13, 47, 384 },
	{ "e3", 12, 47, 384 },
	{ "e1", 51, 40, 0 },
	{ "e1", 50, 40, 0 },
	{ "e1", 52, 40, 0 },
	{ "e1", 50, 39, 0 },
	{ "e1", 53, 40, 0 },
	{ "e1", 51, 39, 0 },
	{ "e3", 55, 42, 0 },
	{ "e3", 55, 41, 0 },
	{ "e3", 56, 42, 0 },
	{ "e3", 53, 39, 0 },
	{ "e3", 52, 39, 0 },
	{ "e3", 56, 41, 0 },
	{ "e4", 56, 40, 0 },
	{ "e4", 45, 40, 0 },
	{ "e4", 50, 47, 0 },
	{ "e4", 56, 39, 0 },
}
local HardExtraUnits = {}
local HardRageWatched = {}

local TeamCreations = {}

-- [TeamTypes] of SCG15EB, exactly as decoded: composition and
-- missions (Move waypoint steps, Guard/Unload, Attack Base/Units
-- and Rampage with seconds = value x 6 s). Loop:0 -> loopTo = 1.
local TeamDefs = {
	nod1 = {
		name = "nod1",
		composition = { { "ltnk", 2 } },
		steps = {
			{ kind = "move", cell = waypoint4.Location },
			{ kind = "guard", seconds = 6 },
			{ kind = "move", cell = waypoint5.Location },
			{ kind = "guard", seconds = 6 },
			{ kind = "move", cell = waypoint4.Location },
			{ kind = "guard", seconds = 6 },
			{ kind = "move", cell = waypoint8.Location },
			{ kind = "guard", seconds = 6 },
		},
		-- Loop:0 -> first step (dead patrol TeamType, not wired).
		loopTo = 1,
	},
	nod2 = {
		name = "nod2",
		composition = { { "bggy", 2 } },
		steps = {
			{ kind = "move", cell = waypoint4.Location },
			{ kind = "move", cell = waypoint5.Location },
			{ kind = "move", cell = waypoint6.Location },
			{ kind = "move", cell = waypoint15.Location },
			{ kind = "move", cell = waypoint7.Location },
			{ kind = "move", cell = waypoint17.Location },
			{ kind = "move", cell = waypoint6.Location },
			{ kind = "move", cell = waypoint16.Location },
			{ kind = "move", cell = waypoint8.Location },
		},
		-- Loop:0 -> first step (dead patrol TeamType, not wired).
		loopTo = 1,
	},
	nod3 = {
		name = "nod3",
		composition = { { "bggy", 2 } },
		steps = {
			{ kind = "attack", target = "units", seconds = 300 },
		},
	},
	nod4 = {
		name = "nod4",
		composition = { { "ltnk", 2 } },
		steps = {
			{ kind = "move", cell = waypoint4.Location },
			{ kind = "move", cell = waypoint5.Location },
			{ kind = "move", cell = waypoint17.Location },
			{ kind = "move", cell = waypoint7.Location },
			{ kind = "attack", target = "base", seconds = 300 },
		},
	},
	nod5 = {
		name = "nod5",
		composition = { { "ftnk", 1 } },
		steps = {
			{ kind = "move", cell = waypoint4.Location },
			{ kind = "move", cell = waypoint5.Location },
			{ kind = "move", cell = waypoint6.Location },
			-- Rampage:50 -> attack the nearest GDI units (300 s).
			{ kind = "attack", target = "units", seconds = 300 },
		},
	},
	nod6 = {
		name = "nod6",
		composition = { { "stnk", 1 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint2.Location },
			{ kind = "move", cell = waypoint3.Location },
			{ kind = "move", cell = waypoint4.Location },
			{ kind = "move", cell = waypoint5.Location },
			{ kind = "move", cell = waypoint17.Location },
			{ kind = "move", cell = waypoint7.Location },
			{ kind = "attack", target = "base", seconds = 300 },
		},
	},
	nod7 = {
		name = "nod7",
		composition = { { "stnk", 1 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint2.Location },
			{ kind = "move", cell = waypoint3.Location },
			{ kind = "attack", target = "base", seconds = 480 },
		},
	},
	nod8 = {
		name = "nod8",
		composition = { { "bggy", 2 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint2.Location },
			{ kind = "move", cell = waypoint3.Location },
			{ kind = "attack", target = "units", seconds = 480 },
		},
	},
	nod9 = {
		name = "nod9",
		composition = { { "ltnk", 2 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint2.Location },
			{ kind = "move", cell = waypoint3.Location },
			{ kind = "move", cell = waypoint4.Location },
			{ kind = "move", cell = waypoint5.Location },
			{ kind = "move", cell = waypoint17.Location },
			{ kind = "move", cell = waypoint7.Location },
			{ kind = "attack", target = "base", seconds = 300 },
		},
	},
	nod10 = {
		name = "nod10",
		composition = { { "ftnk", 2 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint2.Location },
			{ kind = "move", cell = waypoint3.Location },
			{ kind = "move", cell = waypoint4.Location },
			{ kind = "move", cell = waypoint8.Location },
			{ kind = "move", cell = waypoint16.Location },
			{ kind = "attack", target = "base", seconds = 300 },
		},
	},
	nod11 = {
		name = "nod11",
		composition = { { "e1", 3 }, { "e4", 3 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint2.Location },
			{ kind = "move", cell = waypoint3.Location },
			{ kind = "attack", target = "units", seconds = 60 },
			{ kind = "attack", target = "base", seconds = 300 },
		},
	},
	nod12 = {
		name = "nod12",
		composition = { { "e6", 2 }, { "ftnk", 1 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint2.Location },
			{ kind = "move", cell = waypoint3.Location },
			{ kind = "attack", target = "base", seconds = 300 },
		},
	},
	nod13 = {
		name = "nod13",
		composition = { { "e3", 2 }, { "arty", 1 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint2.Location },
			{ kind = "move", cell = waypoint3.Location },
			{ kind = "attack", target = "units", seconds = 360 },
		},
	},
	nod14 = {
		name = "nod14",
		composition = { { "e3", 2 }, { "arty", 1 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint2.Location },
			{ kind = "move", cell = waypoint3.Location },
			{ kind = "attack", target = "base", seconds = 360 },
		},
	},
	xxxx = {
		name = "xxxx",
		composition = { { "e3", 3 }, { "e4", 3 } },
		steps = {
			{ kind = "move", cell = waypoint4.Location },
			{ kind = "move", cell = waypoint8.Location },
			{ kind = "move", cell = waypoint16.Location },
			{ kind = "attack", target = "units", seconds = 300 },
		},
	},
	yyyy = {
		name = "yyyy",
		composition = { { "e1", 5 }, { "e3", 3 } },
		steps = {
			{ kind = "move", cell = waypoint4.Location },
			{ kind = "move", cell = waypoint5.Location },
			{ kind = "move", cell = waypoint17.Location },
			{ kind = "move", cell = waypoint7.Location },
			{ kind = "attack", target = "units", seconds = 300 },
		},
	},
	chin1 = {
		name = "chin1",
		composition = { { "e6", 5 }, { "tran", 1 } },
		steps = {
			{ kind = "move", cell = waypoint18.Location },
			{ kind = "unload", cell = waypoint18.Location },
			{ kind = "attack", target = "base", seconds = 360 },
		},
	},
	chin2 = {
		name = "chin2",
		composition = { { "tran", 1 }, { "stnk", 1 } },
		steps = {
			{ kind = "move", cell = waypoint9.Location },
			{ kind = "unload", cell = waypoint9.Location },
			{ kind = "attack", target = "base", seconds = 300 },
		},
	},
	mcv = {
		name = "mcv",
		composition = { { "lst", 1 }, { "mcv", 1 } },
		steps = {},
	},
	gdi1 = {
		name = "gdi1",
		composition = { { "mtnk", 1 }, { "lst", 1 } },
		steps = {},
	},
}
local AutoTeamOrder = { "nod14", "nod13", "nod12", "nod6", "nod7", "nod9", "nod10", "nod11" }
-- nod8 MaxAllowed=0 in the original [TeamTypes]: TeamTime never
-- creates it (kept in AutoMaxAllowed and TeamDefs for the audit).
local AutoMaxAllowed = {
	nod14 = 1, nod13 = 1, nod12 = 1, nod6 = 1, nod7 = 1,
	nod8 = 0, nod9 = 1, nod10 = 1, nod11 = 1,
}
local InfantryOrder = { "e1", "e3", "e4" }
local VehicleOrder = { "bggy", "ltnk", "arty", "ftnk" }
local KindOrder = { e1 = 1, e3 = 2, e4 = 3, bggy = 1, ltnk = 2, arty = 3, ftnk = 4 }

-- [Base] (34 nodes), in the original node order. The campaign AI
-- rebuilds holes at the exact node coordinates while any FACT is
-- alive (BUILDING.CPP Exit_Object, GAME_NORMAL); wiped FACT
-- clusters are pruned from the plan (CheckWipedBases, gdi13a
-- SouthBaseGone pattern).
local BasePlan = {
	{ "obli", 24, 55 },
	{ "nuk2", 23, 56 },
	{ "hand", 25, 56 },
	{ "afld", 45, 43 },
	{ "hand", 47, 37 },
	{ "hand", 29, 13 },
	{ "nuk2", 31, 18 },
	{ "nuk2", 27, 12 },
	{ "nuk2", 55, 4 },
	{ "nuk2", 31, 12 },
	{ "nuk2", 12, 6 },
	{ "afld", 21, 18 },
	{ "sam", 19, 12 },
	{ "sam", 19, 20 },
	{ "sam", 12, 10 },
	{ "sam", 7, 10 },
	{ "sam", 39, 7 },
	{ "sam", 30, 7 },
	{ "silo", 22, 5 },
	{ "silo", 26, 5 },
	{ "silo", 24, 5 },
	{ "silo", 24, 7 },
	{ "silo", 22, 7 },
	{ "silo", 26, 7 },
	{ "proc", 24, 12 },
	{ "proc", 21, 12 },
	{ "fact", 26, 18 },
	{ "fact", 57, 4 },
	{ "gun", 35, 18 },
	{ "gun", 35, 13 },
	{ "gun", 52, 28 },
	{ "obli", 33, 19 },
	{ "obli", 33, 12 },
	{ "obli", 10, 5 },
}

local SupportQueue = { silo = true, gun = true, obli = true, sam = true }

---@param kind string
local function QueueFor(kind)
	return SupportQueue[kind] and "Support.Nod" or "Building.Nod"
end


-- Building recognition for the chn2 "# Bldgs Dstr." counter and
-- for nuke-target selection: StartBuildingRepairs is the engine
-- trait of a repairable structure, so it is the primary test. The
-- fallback type list covers the same structure types where that
-- property probe is unavailable (for example actor stubs), and
-- keeps walls/vehicles/infantry out of the building count.
local KnownBuildingTypes = {
	afld = true, atwr = true, bio = true, eye = true, fact = true,
	fix = true, gtwr = true, gun = true, hand = true, hosp = true,
	hq = true, miss = true, nuke = true, nuk2 = true, obli = true,
	proc = true, pyle = true, sam = true, silo = true, tmpl = true,
	weap = true,
}

---@param actor actor
---@return boolean
local function IsBuilding(actor)
	if actor == nil then return false end
	if actor.HasProperty("StartBuildingRepairs") then return true end
	return KnownBuildingTypes[actor.Type] == true
end

local WatchedNodBuildings = {}

---@param building actor
local function WatchNodBuilding(building)
	if building == nil or not AI.IsAlive(building) then return end
	if building.Owner ~= Nod then return end
	if not IsBuilding(building) then return end
	local key = building.ActorID
	if key == nil or WatchedNodBuildings[key] then return end
	WatchedNodBuildings[key] = true
	Trigger.OnKilled(building, function()
		WatchedNodBuildings[key] = nil
		NodBuildingDeaths = NodBuildingDeaths + 1
		if NodBuildingDeaths >= 450 then
			SendNodChinook2()
		end
	end)
end

---@param actor actor
local function SetDefendStance(actor)
	if actor ~= nil and not actor.IsDead and actor.HasProperty("Stance") then
		actor.Stance = "Defend"
	end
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
			-- Team finished (gdi14 pattern): survivors return to
			-- Defend so a dissolved team does not keep hunting.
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
	elseif step.kind == "unload" then
		-- Only documented for the chin1/chin2 TeamTypes (never routed
		-- as a normal team; the drops are SendNodChinook below).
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

	-- No IsPrebuilt teams in this mission: the prebuilt list is
	-- empty, so there is no Suggest_New_Object prebuilt quota.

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
-- cluster's FACT still lives. The south-west outpost nodes (y >= 50,
-- no FACT of their own) are never pruned.
local WestBaseBuildings = { Actor190, Actor219, Actor220, Actor221, Actor234, Actor236, Actor238, Actor240 }
local WestBaseGone = false
local EastBaseBuildings = { Actor189, Actor191, Actor194, Actor197, Actor198, Actor199, Actor200, Actor201, Actor211, Actor215, Actor218, Actor237, Actor241, Actor242, Actor244, Actor246, Actor247, Actor248, Actor249 }
local EastBaseGone = false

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
				if not (entry[2] <= 35 and entry[3] <= 22) then kept[#kept + 1] = entry end
			end
			BasePlan = kept
		end
	end
	if not EastBaseGone then
		local alive = false
		for _, building in ipairs(EastBaseBuildings) do
			if AI.IsAliveAndInWorld(building) and building.Owner == Nod then
				alive = true
				break
			end
		end
		if not alive then
			EastBaseGone = true
			local kept = {}
			for _, entry in ipairs(BasePlan) do
				if entry[2] < 40 then kept[#kept + 1] = entry end
			end
			BasePlan = kept
		end
	end
end


-- Per-cluster construction-yard gate (nod13 per-base rebuild
-- pattern): a FACT cluster only rebuilds its non-FACT nodes while
-- its own FACT lives. The FACT node itself may be rebuilt with
-- help from any live FACT (the global gate in RebuildTick still
-- applies). The SW outpost nodes have no FACT of their own and
-- are not gated here.
local WestFactBuildings = { Actor219 }
local EastFactBuildings = { Actor218 }

---@param entry table
local function BaseForEntry(entry)
	if entry[2] >= 40 then return eastBase end
	return nodBase
end

---@param entry table
---@return boolean
local function ClusterFactAlive(entry)
	if entry[1] == "fact" then return true end
	local facts = nil
	if entry[2] <= 35 and entry[3] <= 22 then
		facts = WestFactBuildings
	elseif entry[2] >= 40 then
		facts = EastFactBuildings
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
			WatchNodBuilding(building)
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
	if MissionFinished then return end
	if ChinookSent and DateTime.GameTime <= ChinookAttackUntil then
		for _, unit in ipairs(ChinookPassengers) do
			if AI.IsAliveAndInWorld(unit) and unit.IsIdle then
				OrderChinookPassenger(unit)
			end
		end
	end
	if Chinook2Sent and DateTime.GameTime <= Chinook2AttackUntil then
		for _, unit in ipairs(Chinook2Passengers) do
			if AI.IsAliveAndInWorld(unit) and unit.IsIdle then
				OrderChinookPassenger(unit)
			end
		end
	end
end

-- All-out attack (gdi13a pattern, kept as in gdi15a/gdi15c): a
-- core base building damaged by GDI, or the loss of the last
-- harvester, sends every unclaimed Nod ground attacker (except
-- HARV/MCV) at the GDI base, one-shot, with idle units re-ordered
-- every 10 s. Claimed team members keep their routes; production
-- continues. Outlying defenses (SAM/GUN/OBLI) and the TMPL (its
-- own nuk2 trigger fires the temple nuke instead) do not count
-- as an attack on the base.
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

-- chn1 reinforcement: E6 x5 in a TRAN from the east edge (61,53)
-- to waypoint 18 (4,53), unloading there and attacking the GDI
-- base for Attack Base:60 (360 s). Sent at most once.
function SendNodChinook()
	if MissionFinished or ChinookSent then return end
	ChinookSent = true
	Media.PlaySpeechNotification(Nod, "Reinforce")
	local result = Reinforcements.ReinforceWithTransport(Nod, "tran",
		{ "e6", "e6", "e6", "e6", "e6" },
		{ EastEntry53, waypoint18.Location }, { EastEntry53 })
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
	ChinookAttackUntil = DateTime.GameTime + DateTime.Seconds(360)
end

-- chn2 reinforcement: one STNK in a TRAN from the east edge
-- (61,31) to waypoint 9 (13,31), unloading there and attacking
-- the GDI base for Attack Base:50 (300 s). Fires once, when the
-- Nod building-death counter reaches the original 450.
SendNodChinook2 = function()
	if MissionFinished or Chinook2Sent then return end
	Chinook2Sent = true
	Media.PlaySpeechNotification(Nod, "Reinforce")
	local result = Reinforcements.ReinforceWithTransport(Nod, "tran",
		{ "stnk" },
		{ EastEntry31, waypoint9.Location }, { EastEntry31 })
	local tran = result[1]
	Trigger.OnPassengerExited(tran, function(_, passenger)
		if MissionFinished or passenger == nil or passenger.IsDead then return end
		Chinook2Passengers[#Chinook2Passengers + 1] = passenger
		if passenger.HasProperty("Stance") then passenger.Stance = "AttackAnything" end
		-- Deferred one tick: OnPassengerExited fires before the engine
		-- adds the passenger to the world, so no IsLive-gated order
		-- may run synchronously.
		Trigger.AfterDelay(0, function()
			if MissionFinished then return end
			OrderChinookPassenger(passenger)
		end)
	end)
	Chinook2AttackUntil = DateTime.GameTime + DateTime.Seconds(300)
end

-- Nod nuclear strikes. Each kind ("temple" from an attack on the
-- TMPL, "base" from the loss of the four nuk1 buildings south-east)
-- launches at most once and needs the live Nod-owned Temple. The
-- target is the highest-priority live GDI building (sam/atwr/gtwr
-- 100, eye 90, hq 80, fact 70, weap 60, proc/hand/afld 50,
-- nuk2/nuke 40, other buildings 20, silo 10), ties broken by the
-- smallest ActorID; with no GDI building the MCV is targeted,
-- then the ground attacker nearest the Temple, and with no target
-- at all nothing launches (and the one-shot flag is not spent).
local NukeTargetPriorities = {
	sam = 100, atwr = 100, gtwr = 100,
	eye = 90,
	hq = 80,
	fact = 70,
	weap = 60,
	proc = 50, hand = 50, afld = 50,
	nuk2 = 40, nuke = 40,
	silo = 10,
}

---@param a any
---@param b any
---@return boolean
local function KeyLess(a, b)
	if type(a) == "number" and type(b) == "number" then return a < b end
	return tostring(a) < tostring(b)
end

---@param temple actor
local function PickNukeTarget(temple)
	local best, bestPriority, bestKey
	for _, actor in ipairs(GDI.GetActors()) do
		if AI.IsAliveAndInWorld(actor) and actor.Owner == GDI and actor.HasProperty("Location") and IsBuilding(actor) then
			local priority = NukeTargetPriorities[actor.Type] or 20
			local key = actor.ActorID
			if best == nil or priority > bestPriority
				or (priority == bestPriority and KeyLess(key, bestKey)) then
				best, bestPriority, bestKey = actor, priority, key
			end
		end
	end
	if best ~= nil then return best end

	for _, actor in ipairs(GDI.GetActorsByType("mcv")) do
		if AI.IsAliveAndInWorld(actor) then
			if best == nil or KeyLess(actor.ActorID, bestKey) then
				best, bestKey = actor, actor.ActorID
			end
		end
	end
	if best ~= nil then return best end

	local bestDistance
	for _, actor in ipairs(GDI.GetGroundAttackers()) do
		if AI.IsAliveAndInWorld(actor) and actor.HasProperty("Location") and temple.HasProperty("Location") then
			local distance = Distance(actor.Location, temple.Location)
			local key = actor.ActorID
			if best == nil or distance < bestDistance
				or (distance == bestDistance and KeyLess(key, bestKey)) then
				best, bestDistance, bestKey = actor, distance, key
			end
		end
	end
	return best
end

---@param kind string
---@return actor
function LaunchNodNuke(kind)
	if MissionFinished then return nil end
	if kind ~= "temple" and kind ~= "base" then return nil end
	-- The TD trigger is volatile: the one-shot grant is consumed by
	-- the attempt even if the Temple is already gone or no target
	-- exists (gdi15a/c semantics).
	if kind == "temple" then
		if TempleNukeLaunched then return nil end
		TempleNukeLaunched = true
	else
		if BaseNukeLaunched then return nil end
		BaseNukeLaunched = true
	end

	local temple = Actor203
	if temple == nil or not AI.IsAliveAndInWorld(temple) or temple.Owner ~= Nod then return nil end

	local target = PickNukeTarget(temple)
	if target == nil then return nil end
	Media.PlaySpeechNotification(GDI, "NuclearWarheadApproaching")
	-- Engine binding (twist-of-fate pattern): the method takes the
	-- target cell only, so it is called with a dot, not a colon.
	if temple.HasProperty("ActivateNukePower") then
		temple.ActivateNukePower(target.Location)
	end
	return target
end

local RaidClusters = {
	{ buildings = WestBaseBuildings, gone = function() return WestBaseGone end },
	{ buildings = EastBaseBuildings, gone = function() return EastBaseGone end },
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
		yard = { 26, 18 },
		defenderReserve = 0,
		baseRadius = 24,
	})
	-- Per-cluster bases (nod13b/c multi-base economy pattern on a
	-- single Nod house): the east cluster keeps its own production
	-- buildings and rebuild slot; nodBase above stays the west main
	-- base for contexts. The east cluster has no refinery, so its
	-- economy tick is a no-op there.
	eastBase = AI.NewBase({ player = Nod, yard = { 47, 40 }, defenderReserve = 0, baseRadius = 24 })
	nodBases = { nodBase, eastBase }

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
		-- chn2 counter: every starting Nod building counts once.
		WatchNodBuilding(actor)
	end
	-- chn2 counter: buildings placed/rebuilt later count as well.
	Trigger.OnBuildingPlaced(Nod, function(_, placed)
		WatchNodBuilding(placed)
	end)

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
		function()
			return (ChinookSent and DateTime.GameTime <= ChinookAttackUntil)
				or (Chinook2Sent and DateTime.GameTime <= Chinook2AttackUntil)
		end, IsDone)()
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
