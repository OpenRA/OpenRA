-- Nod mission 06c: Steal the Detonator (SCB06EC)
--
-- GDI campaign AI. The original triggers, team compositions and routes stay in
-- nod06c.lua. Easy/Normal keep a static, defensive base. Hard additionally
-- builds a small reserve (cap 4) that stays on Defend and is released once when
-- a base building is first hit.
--
-- Shared with nod06c.lua: MissionFinished, InitAI, SendGDIWave.

local AI = CampaignAI

---@type player
local Nod = Player.GetPlayer("Nod")
---@type player
local GDI = Player.GetPlayer("GDI")

local MAINTENANCE_INTERVAL = 20
local RESERVE_CAP = 4
local RESERVE_FALLBACK = CPos.New(26, 26)

local ECONOMY_OPTIONS = {
	harvesterKind = "harv",
	refineryKind = "proc",
	harvesterProductionKind = "weap",
	harvestersPerRefinery = 1,
	incomeWindow = 180,
	strainedFunds = 1500,
	crisisFunds = 700,
}

-- [Base] holds GTWR and HQ, but per playtest the base must not rebuild guard
-- towers; only the HQ is rebuilt.
local RebuildPlan = {
	{ "hq", 28, 20 },
}

local Profiles = {
	easy = {
		productionInterval = 45,
		maxProduced = 0,
		maxPerCategory = 0,
		reserve = 600,
	},
	normal = {
		productionInterval = 30,
		maxProduced = 0,
		maxPerCategory = 0,
		reserve = 400,
	},
	hard = {
		productionInterval = 35,
		maxProduced = RESERVE_CAP,
		maxPerCategory = 3,
		reserve = 400,
	},
}

local PROD_DELAY = 30

---@type table
local GDIHome
---@type table
local GIContext
---@type table
local RebuildOptions

---@type boolean
local GDIProductionStarted = false
---@type boolean
local ReserveReleased = false

local MaintenanceTick

local function Profile()
	return Profiles[Difficulty] or Profiles.normal
end

local function Active()
	return not MissionFinished
end

local function Finished()
	return MissionFinished
end

local function GDIHasBase()
	return #AI.GetActorsByType(GDI, "fact") > 0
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

-- Create Team: form the team, put it on Defend and, where the original team
-- has a route, AttackMove along it. No IdleHunt, so the team does not chase
-- the player across the map.
---@param units table
---@param route actor[]?
function SendGDIWave(units, route)
	if MissionFinished or units == nil or #units == 0 then
		return
	end

	local team = AI.FormTeam(GDIHome, GIContext, ScaleComposition(units), {
		routeStart = route and route[1],
	})
	if team == nil then
		return
	end

	for _, unit in ipairs(team) do
		if AI.IsLive(unit) then
			if unit.HasProperty("Stance") then
				unit.Stance = "Defend"
			end
			if route ~= nil then
				for _, point in ipairs(route) do
					if unit.HasProperty("AttackMove") then
						unit.AttackMove(point.Location)
					end
				end
			end
		end
	end
end

-- Hard only: build a small unit reserve. It stays on Defend at the base and is
-- released once by ReleaseReserve.
local function StartGDIProduction()
	if Difficulty ~= "hard" or GDIProductionStarted or MissionFinished then
		return
	end
	GDIProductionStarted = true

	local profile = Profile()
	AI.StartProduction(GDIHome, GIContext, {
		pools = {
			infantry = { "e1", "e2" },
			vehicle = { "jeep" },
		},
		factories = { infantry = "pyle", vehicle = "weap" },
		interval = profile.productionInterval,
		maxTotal = profile.maxProduced,
		maxPerCategory = profile.maxPerCategory,
		reserve = profile.reserve,
		economy = ECONOMY_OPTIONS,
		produceOrcas = false,
		firstDelay = PROD_DELAY,
		isActive = function() return Active() and GDIHasBase() and not ReserveReleased end,
		isFinished = Finished,
	})
end

-- Release the accumulated reserve once. The units AttackMove toward the unit
-- that hit the base and then hold; no IdleHunt.
---@param attacker actor?
local function ReleaseReserve(attacker)
	if Difficulty ~= "hard" or ReserveReleased or MissionFinished then
		return
	end

	local team = {}
	for i = #GDIHome.produced, 1, -1 do
		if #team >= RESERVE_CAP then
			break
		end
		local unit = GDIHome.produced[i]
		if AI.IsLive(unit) then
			table.remove(GDIHome.produced, i)
			table.insert(team, unit)
		end
	end
	if #team == 0 then
		return
	end

	ReserveReleased = true

	local target = RESERVE_FALLBACK
	if attacker ~= nil and AI.IsLive(attacker) and attacker.HasProperty("Location") then
		target = attacker.Location
	end

	for _, unit in ipairs(team) do
		if unit.HasProperty("Stance") then
			unit.Stance = "Defend"
		end
		if unit.HasProperty("AttackMove") then
			unit.AttackMove(target)
		end
	end
end

MaintenanceTick = function()
	if MissionFinished then
		return
	end

	AI.SafeCall("gdi-maintenance", function()
		if not GDIHasBase() then
			return
		end
		AI.MaintainBase(GDIHome, RebuildOptions)
		AI.AdoptFreeHarvesters(GDIHome)
		AI.MaintainHarvesters(GDIHome, ECONOMY_OPTIONS)
	end)

	Trigger.AfterDelay(DateTime.Seconds(MAINTENANCE_INTERVAL), MaintenanceTick)
end

function InitAI()
	AI.ConfigureLand({ minX = 15, maxX = 58, minY = 16, maxY = 57, stride = 64 })
	AI.BuildLandRegions()

	GDIHome = AI.NewBase({
		player = GDI,
		yard = { 20, 21 },
		defenderReserve = 0,
		baseRadius = 20,
	})

	GIContext = {
		enemy = Nod,
		players = { GDI },
		base = GDIHome,
		keepAttackers = false,
		isActive = Active,
		isFinished = Finished,
	}

	RebuildOptions = {
		plan = RebuildPlan,
		targets = { hq = 1 },
		targetOrder = { "hq" },
		lateTargetOrder = {},
		reserve = 0,
		siteOptions = { owner = GDI },
		isActive = function() return Active() and GDIHasBase() end,
	}

	AI.InitEconomy(GDIHome, ECONOMY_OPTIONS)

	if AI.IsLive(Harvester) and Harvester.Owner == GDI then
		AI.TrackHarvester(GDIHome, Harvester)
		if Harvester.HasProperty("FindResources") then
			Harvester.FindResources()
		end
	end

	-- The whole garrison holds on Defend.
	for _, unit in ipairs(GDI.GetGroundAttackers()) do
		if AI.IsLive(unit) and unit.HasProperty("Stance") then
			unit.Stance = "Defend"
		end
	end

	-- Hard reserve: produced units stay on Defend at the base until released.
	Trigger.OnAnyProduction(function(_, unit)
		if unit == nil or unit.Owner ~= GDI then
			return
		end
		if unit.Type == "a10" or unit.Type == "tran" then
			return
		end
		if unit.HasProperty("Stance") then
			unit.Stance = "Defend"
		end
		AI.AddToPool(GDIHome, unit, GIContext)
	end)

	if Difficulty == "hard" then
		for _, kind in ipairs({ "fact", "hq", "proc", "weap", "pyle", "gtwr", "nuke", "silo" }) do
			for _, building in ipairs(AI.GetActorsByType(GDI, kind)) do
				Trigger.OnDamaged(building, function(_, attacker)
					ReleaseReserve(attacker)
				end)
			end
		end
	end

	StartGDIProduction()
	Trigger.AfterDelay(DateTime.Seconds(MAINTENANCE_INTERVAL), MaintenanceTick)
end
