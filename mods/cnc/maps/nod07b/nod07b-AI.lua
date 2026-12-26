-- Nod mission 07b: Sick and Dying (SCB07EB)
--
-- GDI campaign AI. The original triggers, team compositions and routes stay in
-- nod07b.lua. This file adds `prod=Time,Production,3` (18 s), the economy and
-- rebuild from the original [Base] Count=14 list, and the Difficulty profiles.
--
-- Shared with nod07b.lua: MissionFinished, InitAI, SendGDIWave,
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

-- [Base] Count=14: FACT, PROC, PYLE, NUKE x3, SILO x4, HQ, WEAP, GTWR x2.
local RebuildPlan = {
	{ "fact", 55, 43 },
	{ "proc", 49, 36 },
	{ "pyle", 52, 39 },
	{ "nuke", 56, 36 },
	{ "nuke", 54, 36 },
	{ "nuke", 52, 36 },
	{ "silo", 44, 45 },
	{ "silo", 46, 45 },
	{ "silo", 46, 47 },
	{ "silo", 44, 47 },
	{ "hq", 42, 36 },
	{ "weap", 55, 38 },
	{ "gtwr", 40, 42 },
	{ "gtwr", 40, 46 },
}

-- Hard keeps the previous Normal pacing (32 s / 14 / 7). Normal is toned
-- down for mission 7; Easy goes further down.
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
		maxProduced = 9,
		maxPerCategory = 4,
		reserve = 600,
		idleDefenseDelay = 90,
	},
	hard = {
		productionInterval = 32,
		maxProduced = 14,
		maxPerCategory = 7,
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

-- GDI engineers from atk4/gdi1: order the capture immediately after the APC
-- unloads. Trigger.OnIdle never fires reliably for a freshly unloaded
-- passenger, which is why the old version did nothing (same issue as the
-- hostile-takeover Chinook drop).
local CaptureClaims = {}
---@param engineer actor
function OrderGDICapture(engineer)
	if not AI.IsAliveAndInWorld(engineer) or not engineer.HasProperty("Capture") then return end
	AI.CaptureWithEngineers({ engineer }, Nod, {
		claims = CaptureClaims,
		context = GIContext,
		---@param unit actor
		onNoTarget = function(unit)
			AI.OrderAttackBase(unit, GIContext)
		end,
	})
end

function InitAI()

	GDIHome = AI.NewBase({
		player = GDI,
		yard = { 55, 43 },
		defenderReserve = 0,
		baseRadius = 26,
	})
	-- GDI economy uses the field north of the village, not the bottom-left one.
	GDIHome.harvesterDestination = NorthTiberium.Location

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
			fact = 1, proc = 1, pyle = 1, nuke = 3, silo = 4,
			hq = 1, weap = 1, gtwr = 2,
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
		AI.StartHarvester(GDIHarvester, GDIHome)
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
			AI.StartHarvester(unit, GDIHome)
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
