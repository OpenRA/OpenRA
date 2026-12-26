-- Nod mission 05: Warthog Hunt (SCB05EA)
--
-- GDI campaign AI. Original triggers, team compositions, routes and times
-- stay in nod05.lua. This file adds the original GDI base production
-- (prod=Time,Production,0), economy, repair/rebuild, defense and the
-- production teams gdi6-gdi9/gdi11.
--
-- Shared with nod05.lua: MissionFinished, InitAI, SendGDIWave,
-- SendGDIPatrol, AllGDIHunt.

local AI = CampaignAI

---@type player
local Nod = Player.GetPlayer("Nod")
---@type player
local GDI = Player.GetPlayer("GDI")

local MAINTENANCE_INTERVAL = 20
local STARTING_CASH = 2000

local ECONOMY_OPTIONS = {
	harvesterKind = "harv",
	refineryKind = "proc",
	harvesterProductionKind = "weap",
	harvestersPerRefinery = 1,
	incomeWindow = 180,
	strainedFunds = 1500,
	crisisFunds = 700,
}

-- [Base] has HQ, SILO x3, PROC, PYLE, NUKE x2 and FACT. WEAP is not in
-- [Base] in the original, so it is not rebuilt.
local RebuildPlan = {
	{ "fact", 18, 14 },
	{ "proc", 18, 17 },
	{ "pyle", 25, 18 },
	{ "nuke", 21, 17 },
	{ "nuke", 23, 17 },
	{ "silo", 16, 20 },
	{ "silo", 16, 18 },
	{ "silo", 16, 16 },
	{ "hq", 21, 14 },
}

-- Normal keeps the original production team sizes. Easy removes one unit per
-- type (minimum one); Hard keeps the original teams and runs production and
-- defense faster.
local Profiles = {
	easy = {
		productionInterval = 45,
		maxProduced = 8,
		maxPerCategory = 4,
		reserve = 600,
		pressureInterval = 90,
		firstPressureDelay = 60,
		idleDefenseDelay = 120,
	},
	normal = {
		productionInterval = 32,
		maxProduced = 12,
		maxPerCategory = 6,
		reserve = 400,
		pressureInterval = 60,
		firstPressureDelay = 45,
		idleDefenseDelay = 60,
	},
	hard = {
		productionInterval = 22,
		maxProduced = 18,
		maxPerCategory = 9,
		reserve = 250,
		pressureInterval = 45,
		firstPressureDelay = 30,
		idleDefenseDelay = 30,
	},
}

-- Production teams. gdi6-gdi9 and gdi11 have no Time trigger; they are the
-- original GDI production/AI teams that consume produced units.
local ProductionTeams = {
	{
		units = { { "e1", 1 }, { "e2", 2 } },
		route = { waypoint0, waypoint1, waypoint3, waypoint4, waypoint5 },
		baseAttack = true,
	},
	{
		units = { { "e1", 3 } },
		route = { waypoint0, waypoint1, waypoint2 },
		baseAttack = false,
	},
	{
		units = { { "mtnk", 1 } },
		route = { waypoint0, waypoint1, waypoint2 },
		baseAttack = true,
	},
	{
		units = { { "e2", 2 }, { "jeep", 1 } },
		route = {},
		baseAttack = false,
	},
	{
		units = { { "mtnk", 1 } },
		route = { waypoint0, waypoint1, waypoint3, waypoint4, waypoint7, waypoint8 },
		baseAttack = true,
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
local RegisteredBuildings = {}
---@type boolean
local GDIProductionStarted = false
---@type boolean
local AllHunting = false
---@type integer
local ProductionTeamIndex = 1

local MaintenanceTick
local ProductionTeamTick
local PatrolStep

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

-- gdi5: 2 JEEPs, Move 0, Guard 2, Move 1, Guard 2, Move 3, Guard 2,
-- Move 1, Guard 2, Move 6, Guard 2, Loop 1.
---@param team actor[]
---@param route actor[]
---@param index integer
PatrolStep = function(team, route, index)
	if MissionFinished then
		return
	end

	local live = {}
	for _, unit in ipairs(team) do
		if AI.IsAliveAndInWorld(unit) then
			table.insert(live, unit)
		end
	end
	if #live == 0 then
		return
	end

	local waypoint = route[index]
	for _, unit in ipairs(live) do
		if unit.HasProperty("Stance") then
			unit.Stance = "Defend"
		end
		if unit.HasProperty("Move") then
			unit.Move(waypoint.Location)
		end
	end

	local nextIndex = index % #route + 1
	Trigger.AfterDelay(DateTime.Seconds(15), function()
		PatrolStep(team, route, nextIndex)
	end)
end

---@param route actor[]
function SendGDIPatrol(route)
	if MissionFinished then
		return
	end

	local team = AI.FormTeam(GDIHome, GIContext, { { "jeep", 2 } }, {})
	if team == nil then
		return
	end
	PatrolStep(team, route, 1)
end

-- hunt "All to Hunt": only ground actors, never aircraft.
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

local function StartGDIProduction()
	if GDIProductionStarted or MissionFinished then
		return
	end
	GDIProductionStarted = true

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

---@param composition table
---@return actor[]|nil
local function TakeProducedTeam(composition)
	local available = {}
	for _, unit in ipairs(GDIHome.produced) do
		if AI.IsAliveAndInWorld(unit) and unit.Owner == GDI then
			available[unit.Type] = (available[unit.Type] or 0) + 1
		end
	end

	for _, entry in ipairs(composition) do
		if (available[entry[1]] or 0) < entry[2] then
			return nil
		end
	end

	local team = {}
	for _, entry in ipairs(composition) do
		local kind, count = entry[1], entry[2]
		local taken = 0
		for i = #GDIHome.produced, 1, -1 do
			if taken >= count then
				break
			end
			local unit = GDIHome.produced[i]
			if AI.IsAliveAndInWorld(unit) and unit.Type == kind then
				table.remove(GDIHome.produced, i)
				table.insert(team, unit)
				taken = taken + 1
			end
		end
	end
	return team
end

---@return boolean
local function SendProductionTeam()
	for _ = 1, #ProductionTeams do
		local def = ProductionTeams[ProductionTeamIndex]
		ProductionTeamIndex = ProductionTeamIndex % #ProductionTeams + 1
		local team = TakeProducedTeam(ScaleComposition(def.units))
		if team ~= nil and #team > 0 then
			local routeCells = {}
			for _, waypoint in ipairs(def.route or {}) do
				routeCells[#routeCells + 1] = waypoint.Location
			end
			AI.SendTeam(team, GDI, routeCells, true, def.baseAttack, GIContext)
			return true
		end
	end
	return false
end

ProductionTeamTick = function()
	if MissionFinished then
		return
	end

	local sent = false
	if Active() and GDIHasBase() then
		sent = SendProductionTeam()
	end

	local delay = sent and Profile().pressureInterval or 15
	Trigger.AfterDelay(DateTime.Seconds(delay), ProductionTeamTick)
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
		yard = { 18, 14 },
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
		targets = { fact = 1, proc = 1, pyle = 1, nuke = 2, silo = 3, hq = 1 },
		targetOrder = { "nuke", "proc", "pyle" },
		lateTargetOrder = { "silo", "hq" },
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
		if unit.Type == "a10" or unit.Type == "tran" then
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

	-- prod is Time 0: GDI production starts immediately.
	StartGDIProduction()
	Trigger.AfterDelay(DateTime.Seconds(MAINTENANCE_INTERVAL), MaintenanceTick)
	Trigger.AfterDelay(DateTime.Seconds(Profile().firstPressureDelay), ProductionTeamTick)
end
