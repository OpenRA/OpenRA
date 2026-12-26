-- Nod mission 07a: Sick and Dying (SCB07EA)
--
-- GDI campaign AI. The original triggers, team compositions and routes stay in
-- nod07a.lua. This file adds the original `prod=Player Enters,Production`
-- behaviour (production only starts when Nod reaches the base approach), the
-- economy/rebuild from the original [Base] list and the Difficulty profiles.
--
-- hunt (All to Hunt) is also handled here because it turns the whole GDI army
-- aggressive; it is driven by the mission script.
--
-- Shared with nod07a.lua: MissionFinished, InitAI, SendGDIWave,
-- StartGDIProduction, AllGDIHunt.

local AI = CampaignAI

---@type player
local Nod = Player.GetPlayer("Nod")
---@type player
local GDI = Player.GetPlayer("GDI")

local MAINTENANCE_INTERVAL = 20

local ECONOMY_OPTIONS = {
	harvesterKind = "harv",
	refineryKind = "proc",
	harvesterProductionKind = "weap",
	harvestersPerRefinery = 1,
	incomeWindow = 180,
	strainedFunds = 1500,
	crisisFunds = 700,
}

-- [Base] Count=13: FACT, PROC, WEAP, HQ, PYLE, NUKE x3, SILO x3, GTWR x2.
-- Positions are the original [STRUCTURES] cells.
local RebuildPlan = {
	{ "fact", 22, 57 },
	{ "proc", 22, 51 },
	{ "weap", 27, 54 },
	{ "hq", 20, 57 },
	{ "pyle", 18, 54 },
	{ "nuke", 16, 56 },
	{ "nuke", 18, 57 },
	{ "nuke", 27, 51 },
	{ "silo", 25, 51 },
	{ "silo", 14, 58 },
	{ "silo", 25, 53 },
	{ "gtwr", 10, 53 },
	{ "gtwr", 13, 50 },
}

-- Hard keeps the previous Normal pacing as the reference pressure. Normal is
-- toned down because this is only mission 7; Easy goes further down. No new
-- team types or unit types.
local Profiles = {
	easy = {
		productionInterval = 70,
		maxProduced = 6,
		maxPerCategory = 3,
		reserve = 800,
		idleDefenseDelay = 150,
	},
	normal = {
		productionInterval = 50,
		maxProduced = 8,
		maxPerCategory = 4,
		reserve = 600,
		idleDefenseDelay = 90,
	},
	hard = {
		productionInterval = 32,
		maxProduced = 12,
		maxPerCategory = 6,
		reserve = 400,
		idleDefenseDelay = 45,
	},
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
local ClaimedUnits = {}
---@type table<integer, boolean>
local RegisteredBuildings = {}
---@type boolean
local ProductionStarted = false
---@type boolean
local AllHunting = false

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

---@param unit actor
---@return boolean
local function WaveExclude(unit)
	return ClaimedUnits[unit.ActorID] == true
end

-- Create Team: form the team from the existing GDI army (nearest the route
-- start, as the original does), then AttackMove along the original route.
-- `baseAttack` switches an empty route to the nearest enemy building.
---@param units table
---@param route actor[]?
---@param baseAttack boolean
function SendGDIWave(units, route, baseAttack)
	if MissionFinished or units == nil or #units == 0 then
		return
	end

	local routeCells = {}
	for _, waypoint in ipairs(route or {}) do
		routeCells[#routeCells + 1] = waypoint.Location
	end
	local team = AI.FormTeam(GDIHome, GIContext, ScaleComposition(units), {
		routeStart = routeCells[1],
		exclude = WaveExclude,
	})
	if team == nil or #team == 0 then
		return
	end

	for _, unit in ipairs(team) do
		ClaimedUnits[unit.ActorID] = true
	end
	AI.SendTeam(team, GDI, routeCells, true, baseAttack == true, GIContext)
end

-- hunt "All to Hunt": ground actors only, never aircraft.
function AllGDIHunt()
	if MissionFinished then
		return
	end
	AllHunting = true
	for _, unit in ipairs(GDI.GetGroundAttackers()) do
		if AI.IsAliveAndInWorld(unit) then
			if unit.HasProperty("Stance") then
				unit.Stance = "AttackAnything"
			end
			IdleHunt(unit)
		end
	end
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

-- prod: production starts only when the mission calls this (Nod entered the
-- original prod zone). CA.StartProduction then keeps the factories busy.
function StartGDIProduction()
	if ProductionStarted or MissionFinished then
		return
	end
	ProductionStarted = true

	local profile = Profile()
	AI.StartProduction(GDIHome, GIContext, {
		pools = {
			infantry = { "e1", "e2" },
			vehicle = { "jeep", "mtnk" },
		},
		factories = { infantry = "pyle", vehicle = "weap" },
		interval = profile.productionInterval,
		maxTotal = profile.maxProduced,
		maxPerCategory = profile.maxPerCategory,
		reserve = profile.reserve,
		economy = ECONOMY_OPTIONS,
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

	GDIHome = AI.NewBase({
		player = GDI,
		yard = { 22, 57 },
		defenderReserve = 0,
		baseRadius = 26,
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
		targets = {
			fact = 1, proc = 1, weap = 1, hq = 1, pyle = 1,
			nuke = 3, silo = 3, gtwr = 2,
		},
		targetOrder = { "nuke", "proc", "weap", "pyle" },
		lateTargetOrder = { "silo", "hq", "gtwr" },
		reserve = 0,
		siteOptions = { owner = GDI },
		onComplete = RegisterGDIBuilding,
		isActive = function() return Active() and GDIHasBase() end,
	}

	AI.InitEconomy(GDIHome, ECONOMY_OPTIONS)

	if AI.IsAliveAndInWorld(GDIHarvester) and GDIHarvester.Owner == GDI then
		AI.TrackHarvester(GDIHome, GDIHarvester)
		if GDIHarvester.HasProperty("FindResources") then
			GDIHarvester.FindResources()
		end
	end

	for _, unit in ipairs(GDI.GetGroundAttackers()) do
		RegisterGDIUnit(unit)
		if AI.IsAliveAndInWorld(unit) and unit.HasProperty("Stance") then
			unit.Stance = "Defend"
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
		if unit.Type == "a10" or unit.Type == "tran" or unit.Type == "apc" then
			return
		end
		RegisterGDIUnit(unit)
		AI.AddToPool(GDIHome, unit, GIContext)
		if AllHunting then
			if unit.HasProperty("Stance") then
				unit.Stance = "AttackAnything"
			end
			IdleHunt(unit)
		end
	end)

	if Difficulty == "hard" then
		Trigger.AfterDelay(DateTime.Seconds(Profile().idleDefenseDelay), function()
			if not MissionFinished then
				AI.StartIdleDefense(GIContext, 3)
			end
		end)
	end

	Trigger.AfterDelay(DateTime.Seconds(MAINTENANCE_INTERVAL), MaintenanceTick)
end
