--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   as published by the Free Software Foundation, either version 3 of
   the License, or (at your option) any later version. For more
   information, see COPYING.
]]

-- Nod AI for GDI mission 07 (SCG07EA.INI).
--
-- The original campaign AI uses a team-driven production model:
-- HouseClass::Suggest_New_Object counts every under-strength team (plus the
-- prebuilt nod2/nod3 quota), subtracts unteamed units that are not Area
-- Guard/Hunt/Sticky/Sleep, and lets the Hand/Airfield build the type with the
-- highest count. TeamClass::Add rejects MISSION_STICKY, SLEEP, GUARD_AREA,
-- HUNT and HARVEST, so the Area Guard/Hunt units on the map never join teams.
-- Only Actor252-Actor255 and Actor264-Actor267 are recruitable at start.
--
-- Shared with gdi07.lua: MissionFinished, StartNodAI, StartNodProduction,
-- ActivateNodAutocreate, StartNodTeam, AllNodHunt.
--
-- Wired to campaign-ai.lua through `local AI = CampaignAI`: NewBase,
-- InitEconomy, AdoptFreeHarvesters, TrackHarvester, StartHarvester,
-- MaintainHarvesters, ReplaceHarvester, RegisterDamageHandler (standard
-- defense/repair), StartIdleDefense, RepeatingTick, GetActorsByType,
-- ActorID, IsLive, Funds, BuildingAt, SiteFree, TryRebuildEntry and
-- OrderAttackBase. Only the
-- original TeamType demand and route layer is mission-specific.

local AI = CampaignAI

-- Difficulty follows the campaign ScriptLobbyDropdown convention (gdi04b):
-- TD slows AI building construction on easy/normal (TechnoTypeClass::Raw_Cost)
-- and skips harvester replacement on easy (HouseClass::Suggest_New_Object).
local GameDifficulty = Difficulty or "normal"
local DifficultySettings = {
	easy = { rebuildTimeMultiplier = 3, replaceHarvester = false, nodStartCash = 2000, maxProducedUnits = 4 },
	normal = { rebuildTimeMultiplier = 2, replaceHarvester = true, nodStartCash = 2000, maxProducedUnits = 6 },
	hard = { rebuildTimeMultiplier = 1, replaceHarvester = true, nodStartCash = 3000, maxProducedUnits = 8 },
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

local InitialGuardUnits = {
	Actor252, Actor253, Actor254, Actor255,
	Actor258, Actor259,
	Actor264, Actor265, Actor266, Actor267,
}

local TeamDefs = {
	grd1 = {
		name = "grd1",
		composition = { { "e1", 4 } },
		steps = {
			{ kind = "move", cell = waypoint2.Location },
			{ kind = "guard", seconds = 6 },
			{ kind = "move", cell = waypoint5.Location },
			{ kind = "guard", seconds = 6 },
		},
		loop = true,
		teamTime = true,
	},
	grd3 = {
		name = "grd3",
		composition = { { "e3", 2 } },
		steps = {
			{ kind = "move", cell = waypoint0.Location },
			{ kind = "guard", seconds = 6 },
			{ kind = "move", cell = waypoint1.Location },
			-- TD evaluates Move:-16 as Waypoint[-16], an out-of-bounds read.
			-- It is kept as an explicit invalid step instead of guessing 16.
			{ kind = "invalid", argument = -16 },
		},
		loop = true,
		teamTime = true,
	},
	nod2 = {
		name = "nod2",
		composition = { { "e1", 3 }, { "e3", 2 } },
		steps = {
			{ kind = "move", cell = waypoint11.Location },
			{ kind = "move", cell = waypoint12.Location },
			{ kind = "move", cell = waypoint15.Location },
			{ kind = "move", cell = waypoint16.Location },
			{ kind = "attack", target = "units", seconds = 40 * 6 },
		},
	},
	nod3 = {
		name = "nod3",
		composition = { { "e3", 3 }, { "e4", 2 } },
		steps = {
			{ kind = "move", cell = waypoint6.Location },
			{ kind = "move", cell = waypoint7.Location },
			{ kind = "move", cell = waypoint8.Location },
			{ kind = "move", cell = waypoint9.Location },
			{ kind = "move", cell = waypoint10.Location },
			{ kind = "attack", target = "base", seconds = 30 * 6 },
		},
	},
	nod4 = {
		name = "nod4",
		composition = { { "e1", 3 }, { "e3", 2 } },
		steps = {
			{ kind = "move", cell = waypoint11.Location },
			{ kind = "move", cell = waypoint12.Location },
			{ kind = "move", cell = waypoint15.Location },
			{ kind = "move", cell = waypoint16.Location },
			{ kind = "attack", target = "base", seconds = 40 * 6 },
		},
	},
	nod5 = {
		name = "nod5",
		composition = { { "bggy", 2 } },
		steps = {
			{ kind = "move", cell = waypoint11.Location },
			{ kind = "move", cell = waypoint12.Location },
			{ kind = "move", cell = waypoint15.Location },
			{ kind = "move", cell = waypoint16.Location },
			{ kind = "attack", target = "units", seconds = 30 * 6 },
		},
	},
	auto1 = {
		name = "auto1",
		composition = { { "e1", 3 }, { "e3", 3 } },
		steps = {
			{ kind = "move", cell = waypoint6.Location },
			{ kind = "move", cell = waypoint7.Location },
			{ kind = "move", cell = waypoint8.Location },
			{ kind = "move", cell = waypoint9.Location },
			{ kind = "move", cell = waypoint10.Location },
			{ kind = "attack", target = "units", seconds = 30 * 6 },
		},
	},
	auto2 = {
		name = "auto2",
		composition = { { "e3", 3 }, { "e4", 2 } },
		steps = {
			{ kind = "move", cell = waypoint6.Location },
			{ kind = "move", cell = waypoint7.Location },
			{ kind = "move", cell = waypoint8.Location },
			{ kind = "move", cell = waypoint9.Location },
			{ kind = "move", cell = waypoint10.Location },
			{ kind = "attack", target = "base", seconds = 40 * 6 },
		},
	},
	auto3 = {
		name = "auto3",
		composition = { { "e1", 3 }, { "e3", 2 } },
		steps = {
			{ kind = "move", cell = waypoint11.Location },
			{ kind = "move", cell = waypoint12.Location },
			{ kind = "move", cell = waypoint15.Location },
			{ kind = "move", cell = waypoint16.Location },
			{ kind = "attack", target = "units", seconds = 40 * 6 },
		},
	},
	auto4 = {
		name = "auto4",
		composition = { { "e1", 1 }, { "e3", 3 }, { "e4", 1 } },
		steps = {
			{ kind = "move", cell = waypoint11.Location },
			{ kind = "move", cell = waypoint12.Location },
			{ kind = "move", cell = waypoint15.Location },
			{ kind = "move", cell = waypoint16.Location },
			{ kind = "attack", target = "base", seconds = 40 * 6 },
		},
	},
	auto5 = {
		name = "auto5",
		composition = { { "ltnk", 2 } },
		steps = {
			{ kind = "move", cell = waypoint11.Location },
			{ kind = "move", cell = waypoint12.Location },
			{ kind = "move", cell = waypoint15.Location },
			{ kind = "move", cell = waypoint16.Location },
			{ kind = "attack", target = "base", seconds = 30 * 6 },
		},
	},
	auto6 = {
		name = "auto6",
		composition = { { "ltnk", 1 } },
		steps = {
			{ kind = "move", cell = waypoint6.Location },
			{ kind = "move", cell = waypoint7.Location },
			{ kind = "move", cell = waypoint8.Location },
			{ kind = "move", cell = waypoint9.Location },
			{ kind = "move", cell = waypoint10.Location },
			{ kind = "attack", target = "units", seconds = 30 * 6 },
		},
	},
	auto7 = {
		name = "auto7",
		composition = { { "bggy", 2 } },
		steps = {
			{ kind = "move", cell = waypoint6.Location },
			{ kind = "move", cell = waypoint7.Location },
			{ kind = "move", cell = waypoint8.Location },
			{ kind = "move", cell = waypoint9.Location },
			{ kind = "move", cell = waypoint10.Location },
			{ kind = "attack", target = "base", seconds = 40 * 6 },
		},
	},
}

local AutoTeamOrder = { "auto1", "auto2", "auto3", "auto4", "auto5", "auto6", "auto7" }
local InfantryOrder = { "e1", "e3", "e4" }
local VehicleOrder = { "bggy", "ltnk" }
local KindOrder = { e1 = 1, e3 = 2, e4 = 3, bggy = 1, ltnk = 2 }

-- [Base] Count=15, in the original node order. The campaign AI rebuilds holes
-- at the exact node coordinates (BUILDING.CPP Exit_Object, GAME_NORMAL).
local BasePlan = {
	{ "fact", 55, 14 },
	{ "nuke", 53, 14 },
	{ "nuke", 51, 14 },
	{ "proc", 54, 10 },
	{ "silo", 52, 10 },
	{ "silo", 50, 10 },
	{ "afld", 56, 4 },
	{ "nuke", 54, 4 },
	{ "nuke", 52, 4 },
	{ "hq", 50, 4 },
	{ "nuke", 42, 13 },
	{ "silo", 42, 16 },
	{ "silo", 44, 16 },
	{ "hand", 44, 12 },
	{ "gun", 46, 20 },
}

local SupportQueue = { silo = true, gun = true }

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
		if team.loop then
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

	-- IsPrebuilt=1 in [TeamTypes] (nod2/nod3). HOUSE.CPP caps the running
	-- counter at 5 after each prebuilt class, not just the prebuilt value.
	local prebuilt = { TeamDefs.nod2, TeamDefs.nod3 }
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
	local need = { bggy = 0, ltnk = 0 }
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

	if TeamCount("grd1") < 1 then
		CreateTeam(TeamDefs.grd1)
		return
	end
	if TeamCount("grd3") < 1 then
		CreateTeam(TeamDefs.grd3)
		return
	end

	if AutocreateActive then
		for _, name in ipairs(AutoTeamOrder) do
			if TeamCount(name) < 1 then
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

---@param gdi player
---@param nod player
function StartNodAI(gdi, nod)
	if Started then return end
	Started = true
	GDI, Nod = gdi, nod
	Nod.Cash = Settings.nodStartCash


	nodBase = AI.NewBase({
		player = Nod,
		yard = { 55, 14 },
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
		-- Standard campaign-ai behavior: repair Nod buildings below 70 %, for
		-- example like nod07a/nod09/under-siege.
		repairThreshold = 0.7,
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

	for _, actor in ipairs(Nod.GetActors()) do
		if AI.IsAliveAndInWorld(actor) and actor.HasProperty("StartBuildingRepairs") then
			AI.RegisterDamageHandler(actor, ctx)
		end
	end

	AI.StartIdleDefense(ctx, 10)

	Trigger.OnAnyProduction(function(_, unit)
		if MissionFinished or unit == nil or unit.Owner ~= Nod then return end
		if unit.Type == "harv" then
			AI.TrackHarvester(nodBase, unit)
			AI.StartHarvester(unit, nodBase)
			if unit.HasProperty("Stance") then
				unit.Stance = AllHunting and "AttackAnything" or "Defend"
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
		if AllHunting then
			if unit.HasProperty("Stance") then unit.Stance = "AttackAnything" end
		elseif unit.HasProperty("Stance") then
			unit.Stance = "Defend"
		end
	end)

	for _, actor in ipairs(InitialGuardUnits) do
		RegisterActor(actor, actor.Type)
	end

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

function ActivateNodAutocreate()
	if MissionFinished then return end
	AutocreateActive = true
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
