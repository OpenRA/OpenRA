-- Nod mission 08a: Battle for Zaire (SCB08EA)
--
-- GDI campaign AI. The original triggers, team compositions and routes stay in
-- nod08a.lua. This file adds the original `prod=Player Enters,Production`
-- behaviour (production/rebuild only after Nod reaches the base approach), the
-- economy/rebuild from the original [Base] Count=16 list and the Difficulty
-- profiles.
--
-- Shared with nod08a.lua: MissionFinished, InitAI, SendGDIWave,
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

-- [Base] Count=16: FACT, PROC, WEAP, HQ, PYLE, NUKE x4, SILO x4, GTWR x2, ATWR.
-- The outpost (factout/procout) is not part of the original [Base] plan.
local RebuildPlan = {
	{ "fact", 59, 13 },
	{ "proc", 50, 16 },
	{ "weap", 48, 13 },
	{ "hq", 51, 13 },
	{ "pyle", 53, 14 },
	{ "nuke", 60, 17 },
	{ "nuke", 59, 19 },
	{ "nuke", 57, 18 },
	{ "nuke", 58, 16 },
	{ "silo", 57, 14 },
	{ "silo", 55, 13 },
	{ "silo", 55, 17 },
	{ "silo", 55, 15 },
	{ "gtwr", 52, 23 },
	{ "gtwr", 47, 23 },
	{ "atwr", 47, 20 },
}

-- Production is identical on every difficulty ("Normal = Original", Difficulty
-- only changes the scripted waves). 50 s ticks, max 9 produced, max 4 per
-- category, 600 credit reserve: the normal difficulty tuning from nod07.
local PRODUCTION = {
	interval = 50,
	maxProduced = 9,
	maxPerCategory = 4,
	reserve = 600,
}

-- Hard-only idle defence delay. Easy/Normal do not run it.
local IDLE_DEFENSE_DELAY = { easy = 150, normal = 90, hard = 45 }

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
	if Difficulty == "normal" then
		return units
	end
	local scaled = {}
	for _, entry in ipairs(units) do
		local count = entry[2]
		if Difficulty == "easy" and count > 1 then
			count = count - 1
		elseif Difficulty == "hard" then
			count = count + 1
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
-- start, as the original does), then move/attack along the original route.
-- Returns the chosen units so autocreate can enforce its concurrent maxima.
---@param units table
---@param route actor[]?
---@param baseAttack boolean
---@return actor[]|nil
function SendGDIWave(units, route, baseAttack)
	if MissionFinished or units == nil or #units == 0 then
		return nil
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
		return nil
	end

	for _, unit in ipairs(team) do
		ClaimedUnits[unit.ActorID] = true
	end
	AI.SendTeam(team, GDI, routeCells, true, baseAttack == true, GIContext)
	return team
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

-- Two base-defence Orcas are created after Nod collects the supply crate.
-- They are deliberately not part of CA's attack pool: they are parked on the
-- helipads and only react to damage on the GDI main base (the outpost does not
-- pull them, see OutpostBuildingTypes).
---@type actor[]
local BaseOrcas = {}
---@type boolean
local BaseOrcasEnabled = false

---@param building actor
local function GuardBaseOrcas(building)
	for _, orca in ipairs(BaseOrcas) do
		if AI.IsAliveAndInWorld(orca) then
			if orca.HasProperty("Stop") then
				orca.Stop()
			end
			if orca.HasProperty("Guard") then
				orca.Guard(building)
			end
		end
	end
end

local function SpawnBaseOrcas()
	if MissionFinished then
		return
	end

	local pads = {}
	for _, pad in ipairs(GDI.GetActorsByType("hpad")) do
		if AI.IsAliveAndInWorld(pad) and AI.IsLocal(GDIHome, pad, GDIHome.baseRadius) then
			table.insert(pads, pad)
		end
	end
	if #pads == 0 then
		return
	end

	for i = 1, math.min(2, #pads) do
		local orca = Actor.Create("orca", true, { Owner = GDI, CenterPosition = pads[i].CenterPosition })
		if orca ~= nil then
			table.insert(BaseOrcas, orca)
			AI.TrackHeli(GDIHome, orca, GIContext, false)
			if orca.HasProperty("Stance") then
				orca.Stance = "Defend"
			end
		end
	end
	AI.StartHeliWatch({ GDIHome }, GIContext, 5)
end

-- Called by nod08a.lua when the supply crate is removed from the world.
function EnableBaseOrcas()
	if BaseOrcasEnabled or MissionFinished then
		return
	end
	BaseOrcasEnabled = true
	Trigger.AfterDelay(DateTime.Seconds(15), SpawnBaseOrcas)
end

-- The southern GDI outpost is a capture objective, not part of the main base.
-- Damage there must not pull the base-defence Orcas across the map.
local OutpostBuildingTypes = {
	["factout.in"] = true,
	["procout.in"] = true,
	["nukeout.in"] = true,
}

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
	if not OutpostBuildingTypes[building.Type] then
		Trigger.OnDamaged(building, function(self)
			GuardBaseOrcas(self)
		end)
	end
end

---@param unit actor
local function RegisterGDIUnit(unit)
	if not AI.IsAliveAndInWorld(unit) or unit.Owner ~= GDI or unit.Type == "harv" then
		return
	end
	AI.RegisterUnit(unit, GIUnitContext)
end

-- prod: production starts only when the mission calls this (Nod entered the
-- original prod zone).
function StartGDIProduction()
	if ProductionStarted or MissionFinished then
		return
	end
	ProductionStarted = true

	local profile = PRODUCTION
	AI.StartProduction(GDIHome, GIContext, {
		pools = {
			infantry = { "e1", "e2" },
			vehicle = { "jeep", "mtnk" },
		},
		factories = { infantry = "pyle", vehicle = "weap" },
		interval = profile.interval,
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
		yard = { 59, 13 },
		defenderReserve = 0,
		baseRadius = 30,
	})

	GIContext = {
		heliKind = "orca",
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
			nuke = 4, silo = 4, gtwr = 2, atwr = 1,
		},
		targetOrder = { "nuke", "proc", "weap", "pyle" },
		lateTargetOrder = { "silo", "hq", "gtwr", "atwr" },
		reserve = 0,
		siteOptions = { owner = GDI },
		onComplete = RegisterGDIBuilding,
		isActive = function() return Active() and GDIHasBase() and ProductionStarted end,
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
		if unit.Type == "a10" or unit.Type == "tran" or unit.Type == "apc" or unit.Type == "orca" then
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
		Trigger.AfterDelay(DateTime.Seconds(IDLE_DEFENSE_DELAY[Difficulty] or IDLE_DEFENSE_DELAY.normal), function()
			if not MissionFinished then
				AI.StartIdleDefense(GIContext, 3)
			end
		end)
	end

	Trigger.AfterDelay(DateTime.Seconds(MAINTENANCE_INTERVAL), MaintenanceTick)
end
