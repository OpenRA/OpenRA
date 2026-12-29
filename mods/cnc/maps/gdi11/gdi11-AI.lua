--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   as published by the Free Software Foundation, either version 3 of
   the License, or (at your option) any later version. For more
   information, see COPYING.
]]

-- Nod AI for GDI mission 11, Code Name Delphi (SCG11EA.INI).
--
-- Original time unit is 6 s per Time step. [Triggers] mapping:
--   prod    Time 5    Nod production from 30 s (in gdi11.lua).
--   atk1    Time 70   Create Team nod2 at 420 s (in gdi11.lua).
--   atk2    Time 90   Create Team nod3 at 540 s (in gdi11.lua).
--   atk3    Time 95   Create Team nod1 at 570 s (in gdi11.lua).
--   atk4    Time 150  Create Team nod4 at 900 s (in gdi11.lua).
--   atk5    Time 170  Create Team nod5 at 1020 s (in gdi11.lua).
--   auto    Time 200  Autocreate teams auto1-auto9 from 1200 s (in gdi11.lua).
--   grd1    Destroyed (volatile) on the FTNK at (51,27) -> Create Team
--           grd1 (below).
--   hunt    Destroyed, Persist=1 on eight buildings -> All to Hunt
--           (in gdi11.lua).
-- nod1, nod2 and nod3 are IsPrebuilt=1 and supply the production quota
-- (HouseClass::Suggest_New_Object); the other teams only create demand
-- while they exist and are below strength. The GDI reinforcement and
-- evacuation triggers (rnf1/rnf2/rnf4/chin), the dzne flare and the
-- airstrike trigger (air1) are handled in gdi11.lua; there are no dead
-- TeamTypes in this mission. Loop targets follow the gdi08a/gdi09
-- convention: Loop:N resumes at step N (0 = first step), so the grd1
-- Loop:4 patrol holds its final Guard step at waypoint 2.
--
-- Only Guard-mission units are recruitable (TeamClass::Add rejects Area
-- Guard, Hunt, Sticky, Sleep and Harvest). InitialGuardUnits below are the
-- Guard units by map actor and subcell; everything else must be produced.
--
-- Shared with gdi11.lua: MissionFinished, StartNodAI, StartNodProduction,
-- ActivateNodAutocreate, StartNodTeam, AllNodHunt.
--
-- Wired to campaign-ai.lua through `local AI = CampaignAI`: NewBase,
-- InitEconomy, AdoptFreeHarvesters, TrackHarvester, StartHarvester,
-- MaintainHarvesters, ReplaceHarvester, RegisterDamageHandler (standard
-- defense/repair at 0.7), StartIdleDefense, RepeatingTick,
-- GetActorsByType, ActorID, IsLive, Funds, BuildingAt, SiteFree,
-- TryRebuildEntry and OrderAttackBase. Only the original TeamType demand,
-- the grd1 object trigger and the team routes are mission-specific.
local AI = CampaignAI

-- Difficulty follows the campaign ScriptLobbyDropdown convention (gdi04b):
-- TD slows AI building construction on easy/normal (TechnoTypeClass::Raw_Cost)
-- and skips harvester replacement on easy (HouseClass::Suggest_New_Object).
local GameDifficulty = Difficulty or "normal"
local DifficultySettings = {
	easy = { rebuildTimeMultiplier = 3, replaceHarvester = false, nodStartCash = 5000, maxProducedUnits = 4 },
	normal = { rebuildTimeMultiplier = 2, replaceHarvester = true, nodStartCash = 5000, maxProducedUnits = 6 },
	hard = { rebuildTimeMultiplier = 1, replaceHarvester = true, nodStartCash = 5000, maxProducedUnits = 12 },
}
local Settings = DifficultySettings[GameDifficulty] or DifficultySettings.normal

local GDI
local Nod
local nodBase
local ctx
local Started = false
local ProductionStarted = false
local AutocreateActive = false
local AllHunting = false
local Teams = {}
local Recruitable = {}
local Claims = {}
local ProducedUnits = {}
local NextRebuildTime = 0
local Grd1Fired = false
local GdiBuildingsBuilt = 0
local MapTankHunting = {}

-- Guard-mission units only (TeamClass::Add): LTNK (32,6)/(32,9) and the
-- five Guard E3 at the base, by map actor and subcell (Actor182=(39,26)
-- sub3, Actor186=(23,6) sub1, Actor187=(23,6) sub3, Actor188=(22,6) sub2,
-- Actor189=(22,6) sub4). Delphi (Actor192) is GoodGuy-owned and never
-- enters the Nod pool.
local InitialGuardUnits = {
	Actor174, Actor175,
	Actor182, Actor186, Actor187, Actor188, Actor189,
}

-- The map-placed tanks and flamethrower tanks that stand around the map
-- (LTNK Actor172/173/174/175/177 and FTNK Actor176/178). They stay passive
-- pickets until the GDI player has built their fourth structure (placed
-- from the construction queue; deploying the MCV is not a placement),
-- then switch to AttackAnything (local TD hunt, never a map-wide hunt
-- activity) when damaged.
local MapTanks = {
	Actor172, Actor173, Actor174, Actor175, Actor176, Actor177, Actor178,
}
local GdiBuildingsBuiltThreshold = 4

-- Hard-only extras (easy/normal unchanged):
--   * all-out attack when a Nod building is damaged or the last harvester
--     is destroyed;
--   * a dedicated base defense garrison that sallies out once the Obelisk
--     has fired its laser.
local AllOutStarted = false
local HardDefenseAttacking = false
local HardDefenseUnits = {}
local HardDefenseKeys = {}
local ObeliskFired = false
local ObeliskWatchedActors = {}
local TrackedHarvesterKills = {}
local WatchHarvesters

-- 5 Rocket Soldiers and 5 Minigunners in the north-east corner just
-- outside the east wall; 4 Light Tanks, 2 Buggies and 4 Recon Bikes on the
-- open yard inside the east compound near the construction yard (inside
-- the sandbag walls). All cells verified Clear and free of map actors.
local HardDefensePlan = {
	{ "e3", 48, 3 }, { "e3", 48, 4 }, { "e3", 49, 4 }, { "e3", 48, 5 }, { "e3", 49, 5 },
	{ "e1", 48, 6 }, { "e1", 49, 6 }, { "e1", 48, 7 }, { "e1", 49, 7 }, { "e1", 48, 8 },
	{ "ltnk", 42, 7 }, { "ltnk", 43, 7 }, { "ltnk", 44, 7 }, { "ltnk", 45, 7 },
	{ "bggy", 40, 7 }, { "bggy", 46, 7 },
	{ "bike", 42, 8 }, { "bike", 43, 8 }, { "bike", 44, 8 }, { "bike", 45, 8 },
}
-- Hard only: one extra gun turret south of the construction-yard compound
-- wall, outside the base (Clear cell just south of the wall at y 12).
local HardDefenseGunCell = CPos.New(45, 13)

local TeamDefs = {
	nod1 = {
		name = "nod1",
		composition = { { "e1", 2 }, { "e3", 2 }, { "e4", 1 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint4.Location },
			{ kind = "move", cell = waypoint9.Location },
			{ kind = "move", cell = waypoint10.Location },
			{ kind = "attack", target = "units", seconds = 300 },
		},
	},
	nod2 = {
		name = "nod2",
		composition = { { "e3", 2 }, { "e4", 2 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint4.Location },
			{ kind = "move", cell = waypoint9.Location },
			{ kind = "move", cell = waypoint5.Location },
			{ kind = "attack", target = "base", seconds = 240 },
		},
	},
	nod3 = {
		name = "nod3",
		composition = { { "e1", 3 }, { "e3", 2 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint4.Location },
			{ kind = "move", cell = waypoint9.Location },
			{ kind = "move", cell = waypoint10.Location },
			{ kind = "attack", target = "units", seconds = 300 },
		},
	},
	nod4 = {
		name = "nod4",
		composition = { { "e3", 2 }, { "bggy", 1 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint4.Location },
			{ kind = "move", cell = waypoint9.Location },
			{ kind = "move", cell = waypoint5.Location },
			{ kind = "attack", target = "units", seconds = 240 },
		},
	},
	nod5 = {
		name = "nod5",
		composition = { { "e1", 2 }, { "ltnk", 1 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint4.Location },
			{ kind = "move", cell = waypoint9.Location },
			{ kind = "move", cell = waypoint10.Location },
			{ kind = "attack", target = "base", seconds = 240 },
		},
	},
	grd1 = {
		name = "grd1",
		composition = { { "ltnk", 2 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint2.Location },
			{ kind = "guard", seconds = 30 },
		},
		-- Original Loop:4 -> loopTo 4 (gdi08a/gdi09 convention):
		-- the patrol reaches waypoint 2 and holds its Guard step.
		loopTo = 4,
	},
	auto1 = {
		name = "auto1",
		composition = { { "arty", 1 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint4.Location },
			{ kind = "move", cell = waypoint9.Location },
			{ kind = "move", cell = waypoint10.Location },
			{ kind = "move", cell = waypoint11.Location },
			{ kind = "move", cell = waypoint12.Location },
			{ kind = "attack", target = "base", seconds = 300 },
		},
	},
	auto2 = {
		name = "auto2",
		composition = { { "ltnk", 1 }, { "bggy", 1 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint9.Location },
			{ kind = "move", cell = waypoint10.Location },
			{ kind = "attack", target = "units", seconds = 240 },
		},
	},
	auto3 = {
		name = "auto3",
		composition = { { "bggy", 2 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint4.Location },
			{ kind = "move", cell = waypoint9.Location },
			{ kind = "move", cell = waypoint5.Location },
			{ kind = "attack", target = "units", seconds = 300 },
		},
	},
	auto4 = {
		name = "auto4",
		composition = { { "e1", 2 }, { "e3", 2 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint4.Location },
			{ kind = "move", cell = waypoint9.Location },
			{ kind = "move", cell = waypoint10.Location },
			{ kind = "move", cell = waypoint7.Location },
			{ kind = "move", cell = waypoint8.Location },
			{ kind = "move", cell = waypoint13.Location },
			{ kind = "move", cell = waypoint12.Location },
			{ kind = "move", cell = waypoint11.Location },
			{ kind = "attack", target = "units", seconds = 300 },
		},
	},
	auto5 = {
		name = "auto5",
		composition = { { "e3", 2 }, { "e4", 2 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint9.Location },
			{ kind = "move", cell = waypoint10.Location },
			{ kind = "attack", target = "base", seconds = 300 },
		},
	},
	auto6 = {
		name = "auto6",
		composition = { { "e1", 3 }, { "e4", 1 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint4.Location },
			{ kind = "move", cell = waypoint9.Location },
			{ kind = "move", cell = waypoint5.Location },
			{ kind = "attack", target = "units", seconds = 300 },
		},
	},
	auto7 = {
		name = "auto7",
		composition = { { "ltnk", 2 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint4.Location },
			{ kind = "move", cell = waypoint9.Location },
			{ kind = "move", cell = waypoint10.Location },
			{ kind = "attack", target = "base", seconds = 360 },
		},
	},
	auto8 = {
		name = "auto8",
		composition = { { "arty", 2 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint4.Location },
			{ kind = "move", cell = waypoint9.Location },
			{ kind = "move", cell = waypoint10.Location },
			{ kind = "move", cell = waypoint7.Location },
			{ kind = "move", cell = waypoint8.Location },
			{ kind = "move", cell = waypoint13.Location },
			{ kind = "move", cell = waypoint12.Location },
			{ kind = "move", cell = waypoint14.Location },
			{ kind = "attack", target = "base", seconds = 300 },
		},
	},
	auto9 = {
		name = "auto9",
		composition = { { "ftnk", 1 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "move", cell = waypoint1.Location },
			{ kind = "move", cell = waypoint4.Location },
			{ kind = "move", cell = waypoint9.Location },
			{ kind = "move", cell = waypoint5.Location },
			{ kind = "attack", target = "units", seconds = 300 },
		},
	},
}
local AutoTeamOrder = { "auto1", "auto2", "auto3", "auto4", "auto5", "auto6", "auto7", "auto8", "auto9" }
local AutoMaxAllowed = { auto1 = 1, auto2 = 1, auto3 = 1, auto4 = 1, auto5 = 1, auto6 = 1, auto7 = 1, auto8 = 1, auto9 = 1 }
local InfantryOrder = { "e1", "e3", "e4" }
local VehicleOrder = { "bggy", "ltnk", "arty", "ftnk" }
local KindOrder = { e1 = 1, e3 = 2, e4 = 3, bggy = 1, ltnk = 2, arty = 3, ftnk = 4 }

-- [Base], in the original node order. The campaign AI rebuilds holes
-- at the exact node coordinates (BUILDING.CPP Exit_Object, GAME_NORMAL).
local BasePlan = {
	{ "obli", 21, 5 },
	{ "hq", 42, 4 },
	{ "fact", 44, 4 },
	{ "silo", 24, 4 },
	{ "silo", 40, 4 },
	{ "silo", 22, 4 },
	{ "silo", 31, 4 },
	{ "sam", 32, 12 },
	{ "sam", 39, 11 },
	{ "afld", 28, 10 },
	{ "nuke", 41, 9 },
	{ "nuke", 26, 10 },
	{ "nuke", 24, 10 },
	{ "hand", 29, 3 },
	{ "proc", 26, 4 },
	{ "gun", 18, 6 },
	{ "gun", 18, 11 },
	{ "nuke", 22, 10 },
	{ "nuke", 43, 9 },
	{ "nuke", 45, 9 },
}

local SupportQueue = { silo = true, gun = true, obli = true, sam = true }

---@param kind string
local function QueueFor(kind)
	return SupportQueue[kind] and "Support.Nod" or "Building.Nod"
end

-- campaign-ai's default CA.Footprints only lists GDI structures; pass an
-- extended mission-local table so hand (2x3) and afld (4x3) do not fall back
-- to 1x1 during SiteFree checks.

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
	if actor == nil or not AI.IsAliveAndInWorld(actor) or kind == nil then return end
	local key = actor.ActorID
	if Recruitable[key] ~= nil then return end
	Recruitable[key] = kind
	Trigger.OnKilled(actor, function()
		Recruitable[key] = nil
		if Claims[key] ~= nil then Claims[key] = nil end
	end)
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
		if MissionFinished or AllHunting or team.deleted then return end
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
		if MissionFinished or AllHunting or team.deleted then return end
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
	if MissionFinished or AllHunting or team.deleted then return end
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
		WatchAttack(team, step.target, step.seconds, function()
			if team.loop then
				StartStep(team, 1)
			else
				RemoveTeam(team)
			end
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

	-- IsPrebuilt=1 in [TeamTypes] (nod1/nod2/nod3). HOUSE.CPP caps the running
	-- counter at 5 after each prebuilt class, not just the prebuilt value.
	local prebuilt = { TeamDefs.nod1, TeamDefs.nod2, TeamDefs.nod3 }
	for _, definition in ipairs(prebuilt) do
		for _, entry in ipairs(definition.composition) do
			need[entry[1]] = math.min(math.max(need[entry[1]], entry[2]), 5)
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
			-- Like the Nod missions' produced pool: units already committed
			-- to a team do not count against the standing production cap.
			if Claims[key] == nil then count = count + 1 end
		else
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
		isActive = function() return not MissionFinished and not AllHunting end,
		---@param building actor
		onComplete = function(building)
			AI.RegisterDamageHandler(building, ctx)
		end,
	}

	for _, entry in ipairs(BasePlan) do
		-- TD's BaseClass::Get_Building checks type+cell only, not ownership: a
		-- captured building still occupies its node and does not trigger a
		-- pointless rebuild attempt.
		if AI.BuildingAt(entry[1], entry[2], entry[3]) == nil then
			-- The original AI places at the exact node and aborts if the site is
			-- blocked; do not relocate the rebuild.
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
	if AllHunting then return end
	AI.MaintainHarvesters(nodBase, { harvestersPerRefinery = 1 })
	WatchHarvesters()
end

---@param definition table
local function CreateTeam(definition)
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
	if MissionFinished or AllHunting then return end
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
	return MissionFinished or AllHunting
end

function ActivateNodAutocreate()
	if MissionFinished then return end
	AutocreateActive = true
end

local function RegisterGrd1Trigger()
	-- grd1 is Destroyed/Create Team with Persist=0 (volatile) on the FTNK
	-- at (51,27): losing that one actor creates the LTNK patrol team.
	Trigger.OnKilled(Actor176, function()
		if Grd1Fired or MissionFinished then return end
		Grd1Fired = true
		StartNodTeam("grd1")
	end)
end

local function RegisterMapTankHuntTriggers()
	for _, actor in ipairs(MapTanks) do
		if AI.IsAliveAndInWorld(actor) then
			local key = actor.ActorID
			Trigger.OnDamaged(actor, function(self, attacker, damage)
				if MissionFinished or AllHunting then return end
				if GdiBuildingsBuilt < GdiBuildingsBuiltThreshold then return end
				if self == nil or self.IsDead then return end
				-- Team members follow their TeamType route; only unclaimed
				-- map pickets go onto hunt.
				if Claims[key] ~= nil or MapTankHunting[key] then return end
				MapTankHunting[key] = true
				if self.HasProperty("Stop") then self.Stop() end
				if self.HasProperty("Stance") then self.Stance = "AttackAnything" end
			end)
		end
	end
end

---@return integer
local function LiveHarvesterCount()
	local count = 0
	for _, harv in ipairs(Nod.GetActorsByType("harv")) do
		if AI.IsAliveAndInWorld(harv) then count = count + 1 end
	end
	return count
end

---@param actor actor
---@return boolean
local function IsMainBaseBuilding(actor)
	if actor == nil or actor.Owner ~= Nod then return false end
	local loc = actor.Location
	-- Main Nod base perimeter; the beach guns (gunSouth1-3 at (12,45),
	-- (16,48), (7,48)), the outpost guns at (8,30)/(20,28) and the hard-only
	-- wall gun south of the compound at (45,13) are outside, so attacking
	-- them at mission start must not trigger the all-out.
	return loc.X >= 17 and loc.X <= 46 and loc.Y >= 2 and loc.Y <= 12
end

local function StartAllOut()
	if AllOutStarted or MissionFinished then return end
	if GameDifficulty ~= "hard" then return end
	AllOutStarted = true
	for _, unit in ipairs(Nod.GetGroundAttackers()) do
		if AI.IsAliveAndInWorld(unit) and unit.Type ~= "harv" and unit.Type ~= "mcv" then
			local key = unit.ActorID
			if Claims[key] == nil and not HardDefenseKeys[key] then
				if unit.HasProperty("Stop") then unit.Stop() end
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
		if MissionFinished or AllHunting then return end
		if LiveHarvesterCount() == 0 then StartAllOut() end
	end)
end

WatchHarvesters = function()
	for _, harv in ipairs(Nod.GetActorsByType("harv")) do
		WatchHarvester(harv)
	end
end

local function StartHardDefenseAttack()
	if HardDefenseAttacking or MissionFinished then return end
	if GameDifficulty ~= "hard" then return end
	HardDefenseAttacking = true
	for _, unit in ipairs(HardDefenseUnits) do
		if AI.IsAliveAndInWorld(unit) then
			if unit.HasProperty("Stop") then unit.Stop() end
			if unit.HasProperty("Stance") then unit.Stance = "AttackAnything" end
			AI.OrderAttackBase(unit, ctx)
		end
	end
end

---@return boolean
local function WatchGdiActorsForObelisk()
	if MissionFinished or ObeliskFired then return false end
	for _, actor in ipairs(GDI.GetActors()) do
		if AI.IsAliveAndInWorld(actor) then
			local key = actor.ActorID
			if not ObeliskWatchedActors[key] then
				ObeliskWatchedActors[key] = true
				Trigger.OnDamaged(actor, function(self, attacker, damage)
					if ObeliskFired or MissionFinished then return end
					if attacker ~= nil and attacker.Type == "obli" then
						ObeliskFired = true
						StartHardDefenseAttack()
					end
				end)
			end
		end
	end
	return true
end

local function SpawnHardDefense()
	if GameDifficulty ~= "hard" then return end
	for _, entry in ipairs(HardDefensePlan) do
		local unit = Actor.Create(entry[1], true, {
			Owner = Nod,
			Location = CPos.New(entry[2], entry[3]),
			Facing = Angle.South,
		})
		-- Actor.Create adds to the world at frame end, so IsLive (which
		-- requires IsInWorld) is false here; use IsAlive for the initial
		-- bookkeeping and set the stance explicitly (SetupInitialStances
		-- runs before the frame-end world add).
		if AI.IsAlive(unit) then
			if unit.HasProperty("Stance") then unit.Stance = "Defend" end
			HardDefenseUnits[#HardDefenseUnits + 1] = unit
			HardDefenseKeys[unit.ActorID] = true
		end
	end
	-- Extra hard-only gun turret south of the compound wall, outside the
	-- base. It is a static defense, not part of the obelisk sally group,
	-- and gets the standard building repair/damage hook.
	local gun = Actor.Create("gun", true, {
		Owner = Nod,
		Location = HardDefenseGunCell,
		Facing = Angle.South,
	})
	if AI.IsAlive(gun) then
		AI.RegisterDamageHandler(gun, ctx)
	end
end

---@return boolean
local function AllOutTick()
	if MissionFinished then return false end
	for _, unit in ipairs(Nod.GetGroundAttackers()) do
		if AI.IsAliveAndInWorld(unit) and unit.IsIdle
			and unit.Type ~= "harv" and unit.Type ~= "mcv" then
			local key = unit.ActorID
			local defense = HardDefenseKeys[key] == true
			if defense and HardDefenseAttacking then
				if unit.HasProperty("Stance") then unit.Stance = "AttackAnything" end
				AI.OrderAttackBase(unit, ctx)
			elseif not defense and AllOutStarted and Claims[key] == nil then
				if unit.HasProperty("Stance") then unit.Stance = "AttackAnything" end
				AI.OrderAttackBase(unit, ctx)
			end
		end
	end
	return true
end

---@param gdi player
---@param nod player
function StartNodAI(gdi, nod)
	if Started then return end
	Started = true
	GDI, Nod = gdi, nod
	Nod.Cash = Settings.nodStartCash


	nodBase = AI.NewBase({
		player = Nod,
		yard = { 44, 4 },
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
		-- posts instead of proactively walking toward nearby enemies
		-- (e.g. the Area Guard FTNKs must not hunt the landing force).
		noResponse = true,
		-- Standard campaign-ai behavior: repair Nod buildings below 70 %, for
		-- example like nod07a/nod09/under-siege.
		repairThreshold = 0.7,
		-- Hard-only all-out: a main base building damaged by GDI triggers
		-- the all-out attack (one-shot; see StartAllOut). Outlying guns and
		-- defenses (beach/outpost) do not count as an attack on the base.
		---@param self any
		---@param attacker actor
		---@param damage integer
		onDamage = function(self, attacker, damage)
			if GameDifficulty ~= "hard" or damage == nil or damage <= 0 then return end
			if attacker == nil or attacker.Owner ~= GDI then return end
			if not IsMainBaseBuilding(self) then return end
			StartAllOut()
		end,
		-- Team members keep their route; only unclaimed base guards are pulled
		-- toward attackers.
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
		SpawnHardDefense()
		AI.RepeatingTick(1, WatchGdiActorsForObelisk,
			nil, function() return MissionFinished end)()
		AI.RepeatingTick(10, AllOutTick,
			nil, function() return MissionFinished end)()
	end

	Trigger.OnAnyProduction(function(_, unit)
		if MissionFinished or unit == nil or unit.Owner ~= Nod then return end
		if unit.Type == "harv" then
			AI.TrackHarvester(nodBase, unit)
			AI.StartHarvester(unit, nodBase)
			WatchHarvester(unit)
			if unit.HasProperty("Stance") then
				unit.Stance = (AllHunting or AllOutStarted) and "AttackAnything" or "Defend"
			end
			return
		end
		RegisterActor(unit, unit.Type)
		if AI.IsAliveAndInWorld(unit) then
			local key = unit.ActorID
			ProducedUnits[key] = unit
			Trigger.OnKilled(unit, function()
				ProducedUnits[key] = nil
			end)
		end
		if AllHunting or AllOutStarted then
			if unit.HasProperty("Stance") then unit.Stance = "AttackAnything" end
		elseif unit.HasProperty("Stance") then
			unit.Stance = "Defend"
		end
	end)

	for _, actor in ipairs(InitialGuardUnits) do
		RegisterActor(actor, actor.Type)
	end

	Trigger.OnBuildingPlaced(GDI, function(_, placed)
		if placed ~= nil then GdiBuildingsBuilt = GdiBuildingsBuilt + 1 end
	end)
	RegisterMapTankHuntTriggers()
	RegisterGrd1Trigger()

	Trigger.AfterDelay(DateTime.Seconds(6),
		AI.RepeatingTick(6, TeamTimeTick, nil, IsDone))
	AI.RepeatingTick(2, FormationTick, nil, IsDone)()
	AI.RepeatingTick(2, HandTick,
		function() return ProductionStarted and not AllHunting end,
		IsDone)()
	AI.RepeatingTick(2, AirfieldTick,
		function() return ProductionStarted and not AllHunting end,
		IsDone)()
	AI.RepeatingTick(15, RebuildTick,
		function() return ProductionStarted and not AllHunting end,
		IsDone)()
	AI.RepeatingTick(15, EconomyTick, nil, IsDone)()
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

function AllNodHunt()
	if MissionFinished or AllHunting then return end
	AllHunting = true
	for _, actor in ipairs(Nod.GetGroundAttackers()) do
		if AI.IsAliveAndInWorld(actor) then
			if actor.HasProperty("Stop") then actor.Stop() end
			if actor.HasProperty("Stance") then actor.Stance = "AttackAnything" end
		end
	end
end
