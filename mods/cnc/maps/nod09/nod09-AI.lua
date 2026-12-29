-- Nod mission 09: Reinforce Egypt (SCB09EA)
--
-- GDI campaign AI. The original triggers, team compositions and routes stay in
-- nod09.lua. This file adds the original `prod=Time,Production,90` behaviour
-- (production/rebuild from 540 s), the economy/rebuild from the original
-- [Base] Count=18 list and the Difficulty profiles.
--
-- Shared with nod09.lua: MissionFinished, InitAI, SendGDIWave,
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

-- [Base] Count=18: FACT, HQ, NUKE x4, WEAP, PYLE, SILO x4, GTWR x3,
-- ATWR x2, PROC. This is the rebuild plan only; the initial map keeps the
-- original [STRUCTURES] set (no PROC/NUKE4/ATWR at mission start).
local RebuildPlan = {
	{ "fact", 58, 4 },
	{ "hq", 57, 10 },
	{ "nuke", 57, 7 },
	{ "nuke", 55, 7 },
	{ "nuke", 59, 7 },
	{ "nuke", 59, 10 },
	{ "weap", 51, 6 },
	{ "pyle", 49, 4 },
	{ "silo", 59, 13 },
	{ "silo", 57, 13 },
	{ "silo", 46, 6 },
	{ "silo", 46, 4 },
	{ "gtwr", 42, 11 },
	{ "gtwr", 42, 7 },
	{ "gtwr", 43, 17 },
	{ "atwr", 45, 6 },
	{ "atwr", 45, 10 },
	{ "proc", 54, 10 },
}

-- Production is identical on every difficulty ("Normal = Original", Difficulty
-- only changes the scripted waves).
local PRODUCTION = {
	interval = 90,
	maxProduced = 4,
	maxPerCategory = 2,
	reserve = 1000,
}

-- Hard-only main-base idle defence. Easy/Normal do not run it.
local HARD_IDLE_DEFENSE_DELAY = 45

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

-- Two defensive Orcas are spawned on the GDI helipads (nod08a pattern). They
-- are deliberately not added to the CA attack pool: they guard the main base
-- and are released only by base damage / all-out defence.
---@type actor[]
local BaseOrcas = {}
---@type table
local AllOutContext
---@type table
local IdleDefenseContext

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
	return unit == NodApproachTank or ClaimedUnits[unit.ActorID] == true
end

---@param route actor[]
---@return cpos[]
local function RouteCells(route)
	local cells = {}
	for _, waypoint in ipairs(route or {}) do
		if waypoint ~= nil then
			local ok, location = pcall(function() return waypoint.Location end)
			if ok and location ~= nil then
				table.insert(cells, location)
			end
		end
	end
	return cells
end

-- Create Team: form the team from the existing GDI army (nearest the route
-- start, as the original does), then move/attack along the original route.
-- auto9/auto10 are the original Guard:3,Loop:4 patrol teams.
---@param units table
---@param route actor[]?
---@param baseAttack boolean
---@param patrol boolean?
---@return actor[]|nil
function SendGDIWave(units, route, baseAttack, patrol)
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

	if patrol then
		local cells = RouteCells(route)
		for _, unit in ipairs(team) do
			if AI.IsAliveAndInWorld(unit) then
				if unit.HasProperty("Stance") then
					unit.Stance = "Defend"
				end
				if unit.HasProperty("Patrol") and #cells > 0 then
					unit.Patrol(cells, true, DateTime.Seconds(3))
				end
			end
		end
	else
		AI.SendTeam(team, GDI, routeCells, true, baseAttack == true, GIContext)
	end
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

-- Guard towers reveal themselves (2.5-cell enemy shroud, as in nod06/nod11)
-- when a Nod mobile unit approaches within 9 cells. Rebuilt towers get the
-- same proximity trigger through RegisterGDIBuilding.
---@param tower actor
local function RevealTowerOnApproach(tower)
	if not AI.IsAliveAndInWorld(tower) then
		return
	end
	Trigger.OnEnteredProximityTrigger(tower.CenterPosition, WDist.FromCells(9), function(actor, id)
		if actor.Owner ~= Nod or not actor.HasProperty("Move") then
			return
		end
		Trigger.RemoveProximityTrigger(id)
		if AI.IsAliveAndInWorld(tower) and tower.HasProperty("GrantCondition") then
			tower.GrantCondition("revealed")
		end
	end)
end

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

-- Keep GDI mobile units two cells inside the playable bounds. A jeep that
-- was ordered to a map-edge cell (east of the bridge) could otherwise sit on
-- the boundary and be hard/impossible to reach.
local function ClampGDIUnits()
	for _, unit in ipairs(GDI.GetGroundAttackers()) do
		if AI.IsAliveAndInWorld(unit) and unit.HasProperty("Location") then
			local x, y = unit.Location.X, unit.Location.Y
			local nx = math.max(3, math.min(59, x))
			local ny = math.max(5, math.min(59, y))
			if nx ~= x or ny ~= y then
				if unit.HasProperty("Stop") then
					unit.Stop()
				end
				if unit.HasProperty("Move") then
					unit.Move(CPos.New(nx, ny))
				end
			end
		end
	end
end

-- A save made before the SiteFree bounds fix can still contain a GDI
-- building outside the playable land. It is unreachable and would keep the
-- win condition open forever, so remove such leftovers once on load.
local function CleanupOffMapGDIBuildings()
	for _, building in ipairs(GDI.GetActors()) do
		if AI.IsAliveAndInWorld(building) and building.HasProperty("StartBuildingRepairs")
			and building.HasProperty("Location") then
			local size = Actor.Footprint(building.Type)
			local x, y = building.Location.X, building.Location.Y
			local maxOffsetX, maxOffsetY = 0, 0
			for _, offset in ipairs(size) do
				if offset.X > maxOffsetX then maxOffsetX = offset.X end
				if offset.Y > maxOffsetY then maxOffsetY = offset.Y end
			end
			if size ~= nil and (x < 1 or x + maxOffsetX > 61
				or y < 3 or y + maxOffsetY > 61) then
				building.Destroy()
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

-- A hit on a main-base building commits the local garrison and releases the
-- defensive Orcas (playtest request: all-out when the GDI base is attacked).
-- Outpost and remote pickets are not pulled; the base radius of GDIHome is 30.
---@param self any
---@param attacker actor
local function MainBaseDamaged(self, attacker)
	if MissionFinished or not AI.IsAliveAndInWorld(self) or not AI.IsAliveAndInWorld(attacker) then
		return
	end
	if attacker.Owner ~= Nod or not AI.IsLocal(GDIHome, self, GDIHome.baseRadius) then
		return
	end
	GuardBaseOrcas(self)
	AI.DefendAgainstAttacker(GDIHome, attacker, AllOutContext, {
		alarmSeconds = 45,
		isFinished = Finished,
	})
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
	if building.Type == "gtwr" then
		RevealTowerOnApproach(building)
	end
end

---@param unit actor
local function RegisterGDIUnit(unit)
	if not AI.IsAliveAndInWorld(unit) or unit.Owner ~= GDI or unit.Type == "harv" then
		return
	end
	AI.RegisterUnit(unit, GIUnitContext)
end

-- prod: production starts only when the mission calls this at 540 s.
function StartGDIProduction()
	if ProductionStarted or MissionFinished then
		return
	end
	ProductionStarted = true

	local profile = PRODUCTION
	AI.StartProduction(GDIHome, GIContext, {
		pools = {
			infantry = { "e1", "e2", "e3" },
			vehicle = { "jeep", "mtnk", "msam" },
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

	ClampGDIUnits()
	if GDIHasBase() then
		AI.MaintainBase(GDIHome, RebuildOptions)
		AI.MaintainHarvesters(GDIHome, ECONOMY_OPTIONS)
		AI.AdoptFreeHarvesters(GDIHome)
	end

	Trigger.AfterDelay(DateTime.Seconds(MAINTENANCE_INTERVAL), MaintenanceTick)
end

function InitAI()

	GDIHome = AI.NewBase({
		player = GDI,
		yard = { 58, 4 },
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
		noResponse = true,
		onDamage = MainBaseDamaged,
		isActive = Active,
		isFinished = Finished,
	}

	AllOutContext = {}
	for key, value in pairs(GIContext) do
		AllOutContext[key] = value
	end
	---@param unit actor
	---@return boolean
	AllOutContext.exclude = function(unit)
		return unit == NodApproachTank or not AI.IsLocal(GDIHome, unit, GDIHome.baseRadius)
	end

	-- Hard-only proactive defence of the main base. It deliberately uses a
	-- context without the noResponse opt-out, but excludes every unit/target
	-- outside the GDIHome radius so the remote pickets stay on their posts.
	IdleDefenseContext = {}
	for key, value in pairs(GIContext) do
		IdleDefenseContext[key] = value
	end
	IdleDefenseContext.noResponse = false
	---@param unit actor
	---@return boolean
	IdleDefenseContext.exclude = function(unit)
		return unit == NodApproachTank or not AI.IsLocal(GDIHome, unit, GDIHome.baseRadius)
	end

	GIUnitContext = AI.UnitContext(GDIHome, Nod, {
		noResponse = true,
		selfDefend = false,
		isActive = Active,
		isFinished = Finished,
	})

	RebuildOptions = {
		plan = RebuildPlan,
		targets = {
			-- The GDI outpost PROC/NUKE are GDI-owned extras outside the
			-- [Base] plan; count them in the targets so MaintainBase still
			-- rebuilds the missing main PROC (54,10) and NUKE4 (59,10).
			fact = 1, hq = 1, nuke = 5, weap = 1, pyle = 1,
			silo = 4, gtwr = 3, atwr = 2, proc = 2,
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
	end

	-- GDI is a bot player: any unit/building with AutoTarget otherwise starts
	-- on InitialStanceAI=AttackAnything. Force the whole placed army (including
	-- the gunboat) to Defend; waves/hunt switch individual units later.
	for _, actor in ipairs(GDI.GetActors()) do
		if AI.IsAliveAndInWorld(actor) and actor.HasProperty("Stance") then
			actor.Stance = "Defend"
		end
		RegisterGDIBuilding(actor)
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
		Trigger.AfterDelay(DateTime.Seconds(HARD_IDLE_DEFENSE_DELAY), function()
			if not MissionFinished then
				AI.StartIdleDefense(IdleDefenseContext, 3)
			end
		end)
	end

	CleanupOffMapGDIBuildings()
	ClampGDIUnits()
	SpawnBaseOrcas()
	Trigger.AfterDelay(DateTime.Seconds(MAINTENANCE_INTERVAL), MaintenanceTick)
end
