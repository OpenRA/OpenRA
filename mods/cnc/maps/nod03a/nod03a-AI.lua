--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   as published by the Free Software Foundation, either version 3 of
   the License, or (at your option) any later version. For more
   information, see COPYING.

   GDI campaign AI for nod03a. Original triggers and routes stay in
   nod03a.lua; this file provides production, economy, repair/rebuild,
   defense and the Create Team recruitment used by the original waves.

   Shared with nod03a.lua: MissionFinished, InitAI, SendGDIWave, AllGDIHunt.
]]

local AI = CampaignAI

---@type player
local Nod = Player.GetPlayer("Nod")
---@type player
local GDI = Player.GetPlayer("GDI")

local MAINTENANCE_INTERVAL = 20
local PRODUCTION_DELAY = 6
local STARTING_CASH = 3000

local ECONOMY_OPTIONS = {
	harvesterKind = "harv",
	refineryKind = "proc",
	harvesterProductionKind = "weap",
	harvestersPerRefinery = 1,
	incomeWindow = 180,
	strainedFunds = 2000,
	crisisFunds = 800,
}

local RebuildPlan = {
	{ "fact", 27, 20 },
	{ "pyle", 25, 20 },
	{ "proc", 20, 17 },
	{ "nuke", 25, 17 },
	{ "nuke", 27, 17 },
	{ "silo", 23, 17 },
	{ "silo", 23, 19 },
}

-- Original Hunt missions: Actor95/Actor96/Actor99 (E1) and Actor119 (E2).
local HuntUnits = { Actor95, Actor96, Actor99, Actor119 }

-- Normal keeps the original team sizes. Easy removes one unit per type
-- (minimum one); Hard keeps the original teams and gets the full CA loop.
local Profiles = {
	easy = { productionInterval = 50, maxProduced = 4, reserve = 600 },
	normal = { productionInterval = 38, maxProduced = 6, reserve = 400 },
	hard = { productionInterval = 28, maxProduced = 8, reserve = 250 },
}

---@type table
local GDIHome
---@type table
local GIContext
---@type table
local GIUnitContext
---@type table
local RebuildOptions

---@type table<integer, boolean>
local HuntUnitKeys = {}
---@type table<integer, boolean>
local RegisteredBuildings = {}
---@type boolean
local GDIProductionStarted = false

local MaintenanceTick

local function Profile()
	return Profiles[Difficulty] or Profiles.normal
end

---@return boolean
local function Active()
	return not MissionFinished
end

local function Finished()
	return MissionFinished
end

---@return boolean
local function GDIHasBase()
	return #GDI.GetActorsByType("fact") > 0
end

---@param building actor
local function RegisterGDIBuilding(building)
	if not AI.IsAliveAndInWorld(building) or building.Owner ~= GDI or not building.HasProperty("StartBuildingRepairs") then
		return
	end
	local key = building.ActorID
	if RegisteredBuildings[key] then
		return
	end
	RegisteredBuildings[key] = true
	AI.RegisterDamageHandler(building, GIContext)
end

---@param unit actor
local function RegisterGDIUnit(unit)
	if not AI.IsAliveAndInWorld(unit) or unit.Owner ~= GDI or unit.Type == "harv" then
		return
	end
	AI.RegisterUnit(unit, GIUnitContext)
end

---@param units table
---@return table
local function ScaleComposition(units)
	if Difficulty ~= "easy" then
		return units
	end
	local scaled = {}
	for _, entry in ipairs(units) do
		local count = entry[2]
		if count > 1 then
			count = count - 1
		end
		table.insert(scaled, { entry[1], count })
	end
	return scaled
end

---@param units table
---@param route actor[]?
---@param attack boolean
---@param baseAttack boolean
function SendGDIWave(units, route, attack, baseAttack)
	if MissionFinished or units == nil or #units == 0 then
		return
	end

	local routeCells = {}
	for _, waypoint in ipairs(route or {}) do
		routeCells[#routeCells + 1] = waypoint.Location
	end
	local team = AI.FormTeam(GDIHome, GIContext, ScaleComposition(units), {
		routeStart = routeCells[1],
	})
	if team == nil then
		return
	end
	AI.SendTeam(team, GDI, routeCells, attack, baseAttack, GIContext)
end

-- hunt "All to Hunt": only ground actors, never aircraft.
function AllGDIHunt()
	if MissionFinished then
		return
	end
	for _, unit in ipairs(GDI.GetGroundAttackers()) do
		if AI.IsAliveAndInWorld(unit) then
			if unit.HasProperty("Stance") then
				unit.Stance = "AttackAnything"
			end
			IdleHunt(unit)
		end
	end
end

local function StartGDIProduction()
	if GDIProductionStarted or MissionFinished then
		return
	end
	GDIProductionStarted = true

	local profile = Profile()
	AI.StartProduction(GDIHome, GIContext, {
		pools = { infantry = { "e1", "e2" } },
		factories = { infantry = "pyle" },
		interval = profile.productionInterval,
		maxTotal = profile.maxProduced,
		maxPerCategory = profile.maxProduced,
		reserve = profile.reserve,
		produceOrcas = false,
		firstDelay = 0,
		isActive = function() return Active() and GDIHasBase() end,
		isFinished = Finished,
	})
end

MaintenanceTick = function()
	if MissionFinished then
		return
	end

	if not GDIHasBase() then
		return
	end

	AI.MaintainBase(GDIHome, RebuildOptions)
	AI.AdoptFreeHarvesters(GDIHome)
	AI.MaintainHarvesters(GDIHome, ECONOMY_OPTIONS)

	Trigger.AfterDelay(DateTime.Seconds(MAINTENANCE_INTERVAL), MaintenanceTick)
end

function InitAI()

	GDI.Cash = STARTING_CASH
	GDIHome = AI.NewBase({
		player = GDI,
		yard = { 27, 20 },
		defenderReserve = 0,
		baseRadius = 24,
	})

	GIContext = {
		enemy = Nod,
		players = { GDI },
		base = GDIHome,
		keepAttackers = true,
		repairThreshold = 0.7,
		isActive = Active,
		isFinished = Finished,
	}

	GIUnitContext = AI.UnitContext(GDIHome, Nod, {
		isActive = Active,
		isFinished = Finished,
	})

	RebuildOptions = {
		plan = RebuildPlan,
		targets = { fact = 1, pyle = 1, proc = 1, nuke = 2, silo = 2 },
		targetOrder = { "nuke", "proc", "pyle" },
		lateTargetOrder = { "silo" },
		reserve = 0,
		siteOptions = { owner = GDI },
		onComplete = RegisterGDIBuilding,
		isActive = function() return Active() and GDIHasBase() end,
	}

	AI.InitEconomy(GDIHome, ECONOMY_OPTIONS)

	if AI.IsAliveAndInWorld(Harvester) and Harvester.Owner == GDI then
		AI.TrackHarvester(GDIHome, Harvester)
		if Harvester.HasProperty("FindResources") then
			Harvester.FindResources()
		end
	end

	for _, unit in ipairs(HuntUnits) do
		HuntUnitKeys[unit.ActorID] = true
	end

	for _, unit in ipairs(GDI.GetGroundAttackers()) do
		RegisterGDIUnit(unit)
		if AI.IsAliveAndInWorld(unit) and unit.HasProperty("Stance") then
			if HuntUnitKeys[unit.ActorID] then
				unit.Stance = "AttackAnything"
				IdleHunt(unit)
			else
				unit.Stance = "Defend"
			end
		end
	end

	for _, building in ipairs(GDI.GetActors()) do
		RegisterGDIBuilding(building)
	end

	Trigger.OnAnyProduction(function(_, unit)
		if unit == nil or unit.Owner ~= GDI then
			return
		end
		if unit.Type == "harv" then
			AI.TrackHarvester(GDIHome, unit)
			if unit.HasProperty("FindResources") then
				unit.FindResources()
			end
			return
		end
		RegisterGDIUnit(unit)
		AI.AddToPool(GDIHome, unit, GIContext)
	end)

	if Difficulty == "hard" then
		Trigger.AfterDelay(DateTime.Seconds(60), function()
			if not MissionFinished then
				AI.StartIdleDefense(GIContext, 3)
			end
		end)
	end

	Trigger.AfterDelay(DateTime.Seconds(PRODUCTION_DELAY), function()
		StartGDIProduction()
		Trigger.AfterDelay(DateTime.Seconds(MAINTENANCE_INTERVAL), MaintenanceTick)
	end)
end
