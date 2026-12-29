--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   as published by the Free Software Foundation, either version 3 of
   the License, or (at your option) any later version. For more
   information, see COPYING.
]]

-- GDI mission 05c: Repair the GDI base (SCG05EB).
--
-- Original trigger times are in tenths of a minute (TD's Time unit is
-- 6 seconds: HouseClass::AI / TriggerTime = TICKS_PER_MINUTE/10):
--   prod  Time 3 (18 s)   -> BadGuy production starts.
--   atk1  Time 40 (240 s) -> Create Team nod1 (E1:2 + E3:2, Move 0-4).
--   atk2  Time 60 (360 s) -> Create Team nod2 (E3:4, Move 0-8-4).
--   atk3  Time 80 (480 s) -> Create Team nod4 (E1:2 + LTNK:1, Move 0-4).
--   atk4  Time 100 (600 s)-> Create Team nod3 (BGGY:1, Move 0-8-4).
--   auto  Time 120 (720 s)-> Autocreate: Nod alert, two autocreate teams now
--                            and more every 5-20 minutes (difficulty range).
--   hunt  Destroyed (semipersistent on HAND/NUKE/NUKE/AFLD/PROC/FACT)
--         -> all Nod ground attackers hunt.
--   air1  Destroyed (semipersistent on the three SAMs) -> GDI airstrike.
--   xxxx/yyyy Destroyed (semipersistent on the GDI start units / GDI base)
--         -> lose until dsyx/dsyy are triggered by a GDI unit entering
--         the original cell sets.
--
-- Nod production only fills the prebuilt nod1/nod2 infantry quota
-- (E1:2 + E3:4, reduced by unassigned Guard units). Nod starts with
-- 20 x 100 = 2000 credits.

---@type player
local GDI
---@type player
local Nod
---@type player
local AbandonedBase

---@type integer
local FindBase
---@type integer
local EliminateNod
---@type integer
local DestroySams

---@type boolean
local BaseDiscovered = false
---@type boolean
local MissionFinished = false
---@type boolean
local ProductionStarted = false
---@type boolean
local ProductionRunning = false
---@type boolean
local AutoTriggered = false
---@type boolean
local XXXXActive = true
---@type boolean
local YYYYActive = true

-- Keys are ActorID values: actor userdata is not stable across
-- GetActorsByType calls, and dead actors cannot expose ActorID later.
---@type table<integer, table>
local Claims = {}
---@type table<integer, boolean>
local Recruitable = {}
---@type table<string, boolean>
local AutoCreated = {}

-- Assigned after ProductionTick; teams and kill hooks only call it at runtime.
local RequestProduction

local TeamDefs = {
	nod1 = { attackUnits = true, units = { e1 = 2, e3 = 2 }, route = { waypoint0, waypoint1, waypoint2, waypoint3, waypoint4 } },
	nod2 = { units = { e3 = 4 }, route = { waypoint0, waypoint8, waypoint4 } },
	nod4 = { units = { e1 = 2, ltnk = 1 }, route = { waypoint0, waypoint1, waypoint2, waypoint3, waypoint4 } },
	nod3 = { attackUnits = true, units = { bggy = 1 }, route = { waypoint0, waypoint8, waypoint4 } },
}

-- TeamTypes with MaxAllowed >= 1 and IsAutocreate=1, in original order.
-- auto6 has MaxAllowed 0 and is therefore unreachable.
local AutoTeams = {
	{ name = "auto2", units = { e1 = 1, e3 = 2 }, route = { waypoint0, waypoint8, waypoint4 } },
	{ name = "auto1", attackUnits = true, units = { e1 = 2, e3 = 2 }, route = { waypoint0, waypoint1, waypoint2, waypoint3, waypoint4 } },
	{ name = "auto3", units = { ltnk = 1 }, route = { waypoint0, waypoint8, waypoint4 } },
	{ name = "auto5", attackUnits = true, units = { bggy = 1 }, route = { waypoint0, waypoint8, waypoint4 } },
	{ name = "auto4", units = { bggy = 1 }, route = { waypoint0, waypoint1, waypoint2, waypoint3, waypoint4 } },
	{ name = "auto7", units = { bggy = 1 }, route = { waypoint0, waypoint8, waypoint9, waypoint10, waypoint11 } },
}

local ProductionQuota = { e1 = 2, e3 = 4 }
local ProductionKinds = { "e1", "e3" }

local GDIStartUnits = {
	GdiStartE1_1, GdiStartE1_2, GdiStartE1_3, GdiStartE1_4,
	GdiStartE2_1, GdiStartE2_2, GdiStartE2_3, GdiStartE2_4,
	GdiStartMtnk1, GdiStartMtnk2, GdiStartApc1, GdiStartApc2, GdiStartJeep,
}

local GDIBaseBuildings = { GdiNuke1, GdiProc1, GdiWeap1, GdiNuke2, GdiNuke3, GdiPyle1, GdiSilo1, GdiRadar1 }

local NodHuntBuildings = { Hand1, Nuke2, Nuke1, Afld1, Proc1, Fact1 }
local NodSams = { Sam1, Sam2, Sam3 }

local DsyyCells = {
	CPos.New(39, 12), CPos.New(38, 12), CPos.New(37, 12), CPos.New(36, 12), CPos.New(35, 12),
	CPos.New(34, 12), CPos.New(33, 12), CPos.New(32, 12), CPos.New(31, 12), CPos.New(30, 12),
	CPos.New(29, 12), CPos.New(28, 12), CPos.New(27, 12), CPos.New(26, 12), CPos.New(25, 12),
	CPos.New(24, 12), CPos.New(23, 12), CPos.New(22, 12), CPos.New(39, 11), CPos.New(38, 11),
	CPos.New(37, 11), CPos.New(36, 11), CPos.New(35, 11), CPos.New(34, 11), CPos.New(33, 11),
	CPos.New(32, 11), CPos.New(31, 11), CPos.New(30, 11), CPos.New(29, 11), CPos.New(28, 11),
	CPos.New(27, 11), CPos.New(26, 11), CPos.New(25, 11), CPos.New(24, 11), CPos.New(23, 11),
	CPos.New(22, 11), CPos.New(39, 10), CPos.New(38, 10), CPos.New(39, 9), CPos.New(38, 9),
	CPos.New(19, 9), CPos.New(18, 9), CPos.New(39, 8), CPos.New(38, 8), CPos.New(19, 8),
	CPos.New(18, 8), CPos.New(39, 7), CPos.New(38, 7), CPos.New(19, 7), CPos.New(18, 7),
	CPos.New(39, 6), CPos.New(38, 6), CPos.New(19, 6), CPos.New(18, 6), CPos.New(39, 5),
	CPos.New(38, 5), CPos.New(19, 5), CPos.New(18, 5), CPos.New(39, 4), CPos.New(38, 4),
	CPos.New(19, 4), CPos.New(18, 4), CPos.New(39, 3), CPos.New(38, 3), CPos.New(19, 3),
	CPos.New(18, 3), CPos.New(39, 2), CPos.New(38, 2), CPos.New(39, 1), CPos.New(38, 1),
}

local DsyxCells = {
	CPos.New(37, 10), CPos.New(36, 10), CPos.New(35, 10), CPos.New(34, 10), CPos.New(33, 10),
	CPos.New(32, 10), CPos.New(31, 10), CPos.New(30, 10), CPos.New(29, 10), CPos.New(28, 10),
	CPos.New(27, 10), CPos.New(26, 10), CPos.New(25, 10), CPos.New(24, 10), CPos.New(23, 10),
	CPos.New(22, 10), CPos.New(37, 9), CPos.New(36, 9), CPos.New(35, 9), CPos.New(34, 9),
	CPos.New(33, 9), CPos.New(32, 9), CPos.New(31, 9), CPos.New(30, 9), CPos.New(29, 9),
	CPos.New(28, 9), CPos.New(27, 9), CPos.New(26, 9), CPos.New(25, 9), CPos.New(24, 9),
	CPos.New(23, 9), CPos.New(22, 9), CPos.New(17, 9), CPos.New(37, 8), CPos.New(36, 8),
	CPos.New(17, 8), CPos.New(37, 7), CPos.New(36, 7), CPos.New(17, 7), CPos.New(37, 6),
	CPos.New(36, 6), CPos.New(17, 6), CPos.New(16, 6), CPos.New(37, 5), CPos.New(36, 5),
	CPos.New(17, 5), CPos.New(16, 5), CPos.New(37, 4), CPos.New(36, 4), CPos.New(17, 4),
	CPos.New(16, 4), CPos.New(37, 3), CPos.New(36, 3), CPos.New(17, 3), CPos.New(16, 3),
	CPos.New(37, 2), CPos.New(36, 2), CPos.New(16, 2), CPos.New(37, 1), CPos.New(36, 1),
}

local AlertDelay = {
	easy = { DateTime.Minutes(16), DateTime.Minutes(40) },
	normal = { DateTime.Minutes(5), DateTime.Minutes(20) },
	hard = { DateTime.Minutes(4), DateTime.Minutes(10) },
}

---@param tenths any
local function TriggerTime(tenths)
	return DateTime.Seconds(tenths * 6)
end

---@param actor actor
local function SetDefendStance(actor)
	if not actor.IsDead and actor.HasProperty("Stance") then
		actor.Stance = "Defend"
	end
end

-- Forward declarations: HuntUnit uses the unit-only helper defined below.
local NearestGDIUnit
local HuntGDIUnits
local HuntCallbackRegistered = {}

---@param actor actor
local function HuntUnit(actor)
	if actor.IsDead or not actor.HasProperty("Hunt") then
		return
	end

	if actor.HasProperty("Stance") then
		actor.Stance = "AttackAnything"
	end

	local key = actor.ActorID
	if not HuntCallbackRegistered[key] then
		Trigger.Clear(actor, "OnIdle")
		HuntCallbackRegistered[key] = true
		Trigger.OnIdle(actor, function() HuntUnit(actor) end)
	end

	HuntGDIUnits(actor)
end

local function AllToHunt()
	if MissionFinished then
		return
	end

	-- TD's Do_All_To_Hunt detaches the units from their teams and sets the
	-- Hunt mission, so later team orders must not reclaim them.
	for key in pairs(Claims) do
		Claims[key] = nil
	end
	Utils.Do(Nod.GetGroundAttackers(), function(actor)
		if not actor.IsDead and actor.IsInWorld then
			Recruitable[actor.ActorID] = false
		end
		HuntUnit(actor)
	end)
	RequestProduction()
end

---@param composition table<string, integer>
---@param kind string
---@param allowSteal boolean
---@param stealFromAny boolean
---@param onReady fun(team: table)
local function FormTeam(composition, kind, allowSteal, stealFromAny, onReady)
	local remaining = {}
	local order = {}
	local wanted = 0
	for actorType, count in pairs(composition) do
		remaining[actorType] = count
		order[#order + 1] = actorType
		wanted = wanted + count
	end
	table.sort(order)

	local team = {}
	local teamObject = { kind = kind, members = team, keys = {}, active = false }

	---@param actor actor
	local function Take(actor)
		local key = actor.ActorID
		Claims[key] = teamObject
		team[#team + 1] = actor
		teamObject.keys[#teamObject.keys + 1] = key
		RequestProduction()
	end

	local function Try()
		if MissionFinished then
			return
		end

		for index = #team, 1, -1 do
			local actor = team[index]
			if actor.IsDead then
				local key = teamObject.keys[index]
				remaining[actor.Type] = (remaining[actor.Type] or 0) + 1
				if Claims[key] == teamObject then
					Claims[key] = nil
				end
				table.remove(team, index)
				table.remove(teamObject.keys, index)
			end
		end

		for _, actorType in ipairs(order) do
			local needed = remaining[actorType] or 0
			if needed > 0 then
				for _, actor in ipairs(Nod.GetActorsByType(actorType)) do
					if needed <= 0 then
						break
					end
					if not actor.IsDead and actor.IsInWorld then
						local key = actor.ActorID
						if Recruitable[key] and not Claims[key] then
							Take(actor)
							needed = needed - 1
							remaining[actorType] = needed
						end
					end
				end

				if needed > 0 and allowSteal then
					for _, actor in ipairs(Nod.GetActorsByType(actorType)) do
						if needed <= 0 then
							break
						end
						if not actor.IsDead and actor.IsInWorld then
							local claim = Claims[actor.ActorID]
							if claim and claim.active and (stealFromAny or claim.kind == "patrol") then
								Take(actor)
								needed = needed - 1
								remaining[actorType] = needed
							end
						end
					end
				end
			end
		end

		if #team >= wanted then
			onReady(teamObject)
			return
		end

		Trigger.AfterDelay(DateTime.Seconds(3), Try)
	end

	Try()
end

---@param actor actor
---@return actor|nil
NearestGDIUnit = function(actor)
	local best
	local bestDistance
	for _, unit in ipairs(GDI.GetActors()) do
		if not unit.IsDead and unit.IsInWorld and unit.HasProperty("Move") then
			local distance = math.abs(unit.Location.X - actor.Location.X)
				+ math.abs(unit.Location.Y - actor.Location.Y)
			if bestDistance == nil or distance < bestDistance then
				best = unit
				bestDistance = distance
			end
		end
	end
	return best
end

---Attack Units teams must not target the abandoned GDI base (only mobile GDI units).
---@param actor actor
HuntGDIUnits = function(actor)
	if actor.IsDead then
		return
	end

	local target = NearestGDIUnit(actor)
	if target ~= nil then
		actor.Attack(target)
	elseif actor.HasProperty("Stop") then
		actor.Stop()
	end
end

---@param team table
---@param route actor[]
---@param attackUnits boolean
local function OrderTeam(team, route, attackUnits)
	team.active = true
	for index, actor in ipairs(team.members) do
		if not actor.IsDead and Claims[team.keys[index]] == team then
			if actor.HasProperty("Stance") then
				actor.Stance = "AttackAnything"
			end
			Utils.Do(route, function(point)
				if not point.IsDead then
					actor.AttackMove(point.Location, 2)
				end
			end)
			if attackUnits or not BaseDiscovered then
				HuntGDIUnits(actor)
				Trigger.OnIdle(actor, function() HuntGDIUnits(actor) end)
			else
				if actor.HasProperty("Hunt") then
					actor.Hunt()
				end
				IdleHunt(actor)
			end
		end
	end
end

---@param name string
local function CreateTeam(name)
	local def = TeamDefs[name]
	if not def then
		return
	end

	FormTeam(def.units, "attack", true, false, function(team)
		OrderTeam(team, def.route, def.attackUnits == true)
	end)
end

---@param count integer
local function CreateAutoTeams(count)
	for _ = 1, count do
		local nextTeam
		for _, def in ipairs(AutoTeams) do
			if not AutoCreated[def.name] then
				nextTeam = def
				break
			end
		end

		if not nextTeam then
			return false
		end

		AutoCreated[nextTeam.name] = true
		FormTeam(nextTeam.units, "attack", true, true, function(team)
			OrderTeam(team, nextTeam.route, nextTeam.attackUnits == true)
		end)
	end

	return true
end

---@return boolean
local function HasAutoTeams()
	for _, def in ipairs(AutoTeams) do
		if not AutoCreated[def.name] then
			return true
		end
	end
	return false
end

local function ScheduleAutoTeams()
	if MissionFinished or not HasAutoTeams() then
		return
	end

	local range = AlertDelay[Difficulty] or AlertDelay.normal
	local delay = Utils.RandomInteger(range[1], range[2])
	Trigger.AfterDelay(delay, function()
		if MissionFinished then
			return
		end
		CreateAutoTeams(2)
		ScheduleAutoTeams()
	end)
end

local function ActivateAuto()
	if AutoTriggered or MissionFinished then
		return
	end

	AutoTriggered = true
	CreateAutoTeams(2)
	ScheduleAutoTeams()
end

---@param actorType string
---@return integer
local function CountRecruitable(actorType)
	local count = 0
	for _, actor in ipairs(Nod.GetActorsByType(actorType)) do
		if not actor.IsDead and actor.IsInWorld then
			local key = actor.ActorID
			if Recruitable[key] and not Claims[key] then
				count = count + 1
			end
		end
	end
	return count
end

local function ProductionTick()
	ProductionRunning = true
	if MissionFinished or not ProductionStarted then
		ProductionRunning = false
		return
	end

	if Hand1.IsDead or Hand1.Owner ~= Nod then
		ProductionRunning = false
		return
	end

	local bestType
	local bestNeed = 0
	for _, actorType in ipairs(ProductionKinds) do
		local need = ProductionQuota[actorType] - CountRecruitable(actorType)
		if need > bestNeed then
			bestType = actorType
			bestNeed = need
		end
	end

	if not bestType then
		ProductionRunning = false
		return
	end

	if Nod.Cash < Actor.Cost(bestType) then
		Trigger.AfterDelay(DateTime.Seconds(10), ProductionTick)
		return
	end

	local function Next()
		Trigger.AfterDelay(DateTime.Seconds(2), ProductionTick)
	end

	if not Hand1.Build({ bestType }, function(units)
		Utils.Do(units, function(actor)
			Recruitable[actor.ActorID] = true
			SetDefendStance(actor)
		end)
		Next()
	end) then
		Trigger.AfterDelay(DateTime.Seconds(3), ProductionTick)
	end
end

RequestProduction = function()
	if ProductionRunning or not ProductionStarted or MissionFinished then
		return
	end

	ProductionRunning = true
	ProductionTick()
end

local function StartNodProduction()
	if ProductionStarted or MissionFinished then
		return
	end

	ProductionStarted = true
	RequestProduction()
end

local function SpawnGDIHarv()
	if GdiProc1.IsDead or GdiProc1.Owner ~= GDI then
		return
	end

	if GdiHarv ~= nil and not GdiHarv.IsDead and GdiHarv.Owner ~= Nod then
		if GdiHarv.Owner ~= GDI then
			GdiHarv.Owner = GDI
		end
		return
	end

	if #GDI.GetActorsByType("harv") > 0 then
		return
	end

	Actor.Create("harv", true, {
		Owner = GDI,
		Location = CPos.New(GdiProc1.Location.X, GdiProc1.Location.Y + 2),
		Facing = Angle.SouthWest,
	})
end

local function StartGDIHarv()
	local harv = GDI.GetActorsByType("harv")[1]
	if harv ~= nil and harv.HasProperty("FindResources") then
		harv.FindResources()
	end
end

---@param _ any
---@param discoverer any
local function DiscoverGDIBase(_, discoverer)
	if BaseDiscovered or MissionFinished or discoverer ~= GDI then
		return
	end

	Utils.Do(AbandonedBase.GetActors(), function(actor)
		if actor.HasProperty("Health") then
			actor.Owner = GDI
			SetDefendStance(actor)
		end
	end)

	BaseDiscovered = true
	EliminateNod = AddPrimaryObjective(GDI, "eliminate-nod")
	GDI.MarkCompletedObjective(FindBase)

	SpawnGDIHarv()
	StartGDIHarv()
end

local function MissionLost()
	if MissionFinished then
		return
	end

	MissionFinished = true
	if BaseDiscovered and EliminateNod then
		GDI.MarkFailedObjective(EliminateNod)
	else
		GDI.MarkFailedObjective(FindBase)
	end
end

local function MissionWon()
	if MissionFinished then
		return
	end

	MissionFinished = true
	if not BaseDiscovered then
		GDI.MarkCompletedObjective(FindBase)
	end
	if EliminateNod then
		GDI.MarkCompletedObjective(EliminateNod)
	end
end

---@return boolean
local function GDIHasNoRequiredUnits()
	if not GDI.HasNoRequiredUnits() then
		return false
	end

	if not BaseDiscovered then
		for _, building in ipairs(GDIBaseBuildings) do
			-- Original GDI base buildings are GoodGuy-owned from the start;
			-- a Nod capture removes them from All Destroyed.
			if not building.IsDead and building.Owner == AbandonedBase then
				return false
			end
		end
	end

	return true
end

local function SetupWorld()
	Utils.Do(GDI.GetActors(), SetDefendStance)
	Utils.Do(Nod.GetActors(), SetDefendStance)
	if GdiHarv ~= nil then
		GdiHarv.Stop()
	end

	Utils.Do({ Actor179, Actor180, Actor182, Actor193, Actor194, Actor195 }, function(actor)
		Recruitable[actor.ActorID] = true
	end)

	Trigger.OnPlayerDiscovered(AbandonedBase, DiscoverGDIBase)

	Trigger.OnAllKilled(GDIStartUnits, function()
		if XXXXActive then
			MissionLost()
		end
	end)

	Trigger.OnAllKilled(GDIBaseBuildings, function()
		if YYYYActive then
			MissionLost()
		end
	end)

	Trigger.OnAllKilled(NodSams, function()
		if MissionFinished then
			return
		end
		GDI.MarkCompletedObjective(DestroySams)
		Actor.Create("airstrike.proxy", true, { Owner = GDI })
	end)

	Trigger.OnAllKilled(NodHuntBuildings, AllToHunt)

	Trigger.OnEnteredFootprint(DsyyCells, function(actor, id)
		if MissionFinished or actor.Owner ~= GDI or not actor.HasProperty("Move") then
			return
		end
		Trigger.RemoveFootprintTrigger(id)
		YYYYActive = false
	end)

	Trigger.OnEnteredFootprint(DsyxCells, function(actor, id)
		if MissionFinished or actor.Owner ~= GDI or not actor.HasProperty("Move") then
			return
		end
		Trigger.RemoveFootprintTrigger(id)
		XXXXActive = false
	end)

	Trigger.AfterDelay(TriggerTime(3), StartNodProduction)
	Trigger.AfterDelay(TriggerTime(40), function() CreateTeam("nod1") end)
	Trigger.AfterDelay(TriggerTime(60), function() CreateTeam("nod2") end)
	Trigger.AfterDelay(TriggerTime(80), function() CreateTeam("nod4") end)
	Trigger.AfterDelay(TriggerTime(100), function() CreateTeam("nod3") end)
	Trigger.AfterDelay(TriggerTime(120), ActivateAuto)
end

WorldLoaded = function()
	GDI = Player.GetPlayer("GDI")
	Nod = Player.GetPlayer("Nod")
	AbandonedBase = Player.GetPlayer("AbandonedBase")

	InitObjectives(GDI)
	RepairNamedActors(Nod, 0.25)

	FindBase = AddPrimaryObjective(GDI, "find-gdi-base")
	DestroySams = AddSecondaryObjective(GDI, "destroy-sams")

	Nod.Cash = 2000

	Camera.Position = GdiStartMtnk1.CenterPosition

	SetupWorld()
end

Tick = function()
	if MissionFinished then
		return
	end

	if DateTime.GameTime > 2 and GDIHasNoRequiredUnits() then
		MissionLost()
		return
	end

	if Nod.HasNoRequiredUnits() then
		MissionWon()
	end
end
