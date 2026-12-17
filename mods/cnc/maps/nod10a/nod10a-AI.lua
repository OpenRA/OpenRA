-- Nod mission 10a: Terminate Doctor Wong (SCB10EA)
--
-- GDI campaign AI. The original triggers, team compositions and routes stay in
-- nod10a.lua. This file implements the original `prod=Time,1` behaviour:
-- production and the [Base] rebuild plan start six seconds into the mission.
-- There is no refinery or harvester in SCB10EA, so the economy hooks are not
-- used; GDI spends its original start credits on the production queue.
--
-- Shared with nod10a.lua: MissionFinished, InitAI, StartGDIProduction.

local AI = CampaignAI

---@type player
local NodPlayer = Player.GetPlayer("Nod")
---@type player
local GDIPlayer = Player.GetPlayer("GDI")

local MAINTENANCE_INTERVAL = 20

-- Production is identical on every difficulty ("Normal = Original");
-- Difficulty only changes the scripted teams in nod10a.lua.
local PRODUCTION = {
	interval = 50,
	maxProduced = 8,
	maxPerCategory = 4,
	reserve = 300,
}

-- [Base] Count=9: FACT, NUKE x3, HQ, WEAP, GTWR x3. PYLE is on the map
-- (30,24) but intentionally not in the original rebuild plan.
local RebuildPlan = {
	{ "fact", 21, 23 },
	{ "nuke", 24, 23 },
	{ "nuke", 26, 23 },
	{ "nuke", 28, 23 },
	{ "hq", 32, 23 },
	{ "weap", 23, 25 },
	{ "gtwr", 32, 26 },
	{ "gtwr", 30, 35 },
	{ "gtwr", 25, 35 },
}

---@type table
local GDIHome
---@type table
local GIContext
---@type table
local GIUnitContext
---@type table
local RebuildOptions

---@type table<string, boolean>
local RegisteredBuildings = {}
---@type table<string, boolean>
local RegisteredUnits = {}
---@type boolean
local ProductionStarted = false

local MaintenanceTick

local function Active()
	return not MissionFinished
end

local function Finished()
	return MissionFinished
end

local function GDIHasBase()
	return #AI.GetActorsByType(GDIPlayer, "fact") > 0
end

-- Base guard towers reveal themselves (2.5-cell enemy shroud, as in
-- nod06/09/11) when a Nod mobile unit approaches within 9 cells. Rebuilt
-- towers get the same proximity trigger through RegisterGDIBuilding.
---@param tower actor
local function RevealTowerOnApproach(tower)
	if not AI.IsLive(tower) then
		return
	end
	Trigger.OnEnteredProximityTrigger(tower.CenterPosition, WDist.FromCells(9), function(actor, id)
		if MissionFinished or actor.Owner ~= NodPlayer or not actor.HasProperty("Move") then
			return
		end
		Trigger.RemoveProximityTrigger(id)
		if AI.IsLive(tower) and tower.HasProperty("GrantCondition") then
			tower.GrantCondition("revealed")
		end
	end)
end

---@param building actor
local function RegisterGDIBuilding(building)
	if not AI.IsLive(building) or building.Owner ~= GDIPlayer
		or not building.HasProperty("StartBuildingRepairs") then
		return
	end
	local key = AI.ActorKey(building)
	if RegisteredBuildings[key] then
		return
	end
	RegisteredBuildings[key] = true
	AI.RegisterDamageHandler(building, GIContext)
	if building.Type == "gtwr" then
		RevealTowerOnApproach(building)
	end
end

---@param unit actor
local function RegisterGDIUnit(unit)
	if not AI.IsLive(unit) or unit.Owner ~= GDIPlayer
		or unit.Type == "harv" or unit.Type == "mcv" then
		return
	end
	local key = AI.ActorKey(unit)
	if RegisteredUnits[key] then
		return
	end
	RegisteredUnits[key] = true
	AI.RegisterUnit(unit, GIUnitContext)
end

-- prod: production and rebuild start at the original six-second trigger.
function StartGDIProduction()
	if ProductionStarted or MissionFinished then
		return
	end
	ProductionStarted = true

	AI.StartProduction(GDIHome, GIContext, {
		pools = {
			infantry = { "e1", "e2", "e3" },
			vehicle = { "jeep", "mtnk", "apc" },
		},
		factories = { infantry = "pyle", vehicle = "weap" },
		interval = PRODUCTION.interval,
		maxTotal = PRODUCTION.maxProduced,
		maxPerCategory = PRODUCTION.maxPerCategory,
		reserve = PRODUCTION.reserve,
		produceOrcas = false,
		firstDelay = 0,
		isActive = function() return Active() and GDIHasBase() end,
		isFinished = Finished,
	})
	MaintenanceTick()
end

MaintenanceTick = function()
	if MissionFinished then
		return
	end
	AI.SafeCall("gdi-maintenance", function()
		if GDIHasBase() and ProductionStarted then
			AI.MaintainBase(GDIHome, RebuildOptions)
		end
	end)
end

function InitAI()
	AI.ConfigureLand({ minX = 2, maxX = 61, minY = 2, maxY = 61, stride = 64 })
	AI.BuildLandRegions()

	GDIHome = AI.NewBase({
		player = GDIPlayer,
		yard = { 21, 23 },
		defenderReserve = 0,
		baseRadius = 20,
	})

	GIContext = {
		enemy = NodPlayer,
		players = { GDIPlayer },
		base = GDIHome,
		keepAttackers = true,
		repairThreshold = 0.7,
		noResponse = true,
		isActive = Active,
		isFinished = Finished,
	}

	GIUnitContext = AI.UnitContext(GDIHome, NodPlayer, {
		isActive = Active,
		isFinished = Finished,
		noResponse = true,
	})

	RebuildOptions = {
		plan = RebuildPlan,
		targets = {
			fact = 1, nuke = 3, hq = 1, weap = 1, gtwr = 3,
		},
		targetOrder = { "nuke", "weap" },
		lateTargetOrder = { "hq", "gtwr" },
		reserve = 0,
		siteOptions = { owner = GDIPlayer },
		onComplete = RegisterGDIBuilding,
		isActive = function() return Active() and GDIHasBase() and ProductionStarted end,
	}

	for _, unit in ipairs(GDIPlayer.GetGroundAttackers()) do
		RegisterGDIUnit(unit)
		if AI.IsLive(unit) and unit.HasProperty("Stance") then
			unit.Stance = "Defend"
		end
	end

	for _, building in ipairs(GDIPlayer.GetActors()) do
		RegisterGDIBuilding(building)
	end

	Trigger.OnAnyProduction(function(_, unit)
		if unit == nil or unit.Owner ~= GDIPlayer then
			return
		end
		if unit.Type == "tran" or unit.Type == "a10" then
			return
		end
		RegisterGDIUnit(unit)
		AI.AddToPool(GDIHome, unit, GIContext)
	end)

	Trigger.AfterDelay(DateTime.Seconds(MAINTENANCE_INTERVAL), MaintenanceTick)
end
