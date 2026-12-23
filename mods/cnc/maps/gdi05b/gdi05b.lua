--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   as published by the Free Software Foundation, either version 3 of
   the License, or (at your option) any later version. For more
   information, see COPYING.
]]

-- GDI mission 05b: Repair the GDI base (SCG05WB).
--
-- Original trigger times are in tenths of a minute (TD's Time unit is
-- 6 seconds: HouseClass::AI / TriggerTime = TICKS_PER_MINUTE/10):
--   prod  Time 2 (12 s)   -> BadGuy production starts.
--   grd1  Time 5 (30 s)   -> Create Team grd1 (BGGY patrol 9-10-11-10).
--   atk1  Time 40 (240 s) -> Create Team nod2 (E1:2 + E3:3, Move 0-3).
--   atk2  Time 60 (360 s) -> Create Team nod1 (E1:2 + E3:3, Move 4-8).
--   atk3  Time 70 (420 s) -> Create Team nod4 (LTNK, Move 4-8).
--   atk4  Time 90 (540 s) -> Create Team nod3 (BGGY:2, Move 0-3).
--   atk5  Player Enters (14-17,52-55 or 48-50,52-54) -> nod5 (LTNK, Move 0-3).
--   auto  Time 115 (690 s)-> Autocreate: Nod alert, two autocreate teams now
--                            and more every 5-20 minutes (difficulty range).
--   hunt  Destroyed (semipersistent on PROC/AFLD/NUKE/NUKE/FACT)
--         -> all Nod ground attackers hunt.
--   air1  Destroyed (semipersistent on the four SAMs) -> GDI airstrike.
--   xxxx/yyyy Destroyed (semipersistent on the GDI start units / GDI base)
--         -> lose until delx/dely are triggered by a GDI unit entering
--         the original cell sets.
--
-- Nod production only fills the prebuilt nod1/nod2 infantry quota
-- (E1:2 + E3:3, reduced by unassigned Guard units). Nod starts with
-- 30 x 100 = 3000 credits.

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
local Atk5Triggered = false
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
	nod2 = { attackUnits = true, units = { e1 = 2, e3 = 3 }, route = { waypoint0, waypoint1, waypoint2, waypoint3 } },
	nod1 = { units = { e1 = 2, e3 = 3 }, route = { waypoint4, waypoint5, waypoint6, waypoint7, waypoint8 } },
	nod4 = { units = { ltnk = 1 }, route = { waypoint4, waypoint5, waypoint6, waypoint7, waypoint8 } },
	nod3 = { attackUnits = true, units = { bggy = 2 }, route = { waypoint0, waypoint1, waypoint2, waypoint3 } },
	nod5 = { units = { ltnk = 1 }, route = { waypoint0, waypoint1, waypoint2, waypoint3 } },
	grd1 = { units = { bggy = 1 }, patrol = true, route = { waypoint9, waypoint10, waypoint11, waypoint10 }, loop = true, wait = 12 },
}

-- TeamTypes with MaxAllowed >= 1 and IsAutocreate=1, in original order.
-- auto6/auto5 have MaxAllowed 0 and are therefore unreachable.
local AutoTeams = {
	{ name = "auto8", units = { e3 = 2, ltnk = 1 }, route = { waypoint4, waypoint5, waypoint6, waypoint7, waypoint8 } },
	{ name = "auto7", attackUnits = true, units = { e1 = 2, ltnk = 1 }, route = { waypoint0, waypoint1, waypoint2, waypoint3 } },
	{ name = "auto4", attackUnits = true, units = { e1 = 4 }, route = { waypoint4, waypoint5, waypoint6, waypoint7, waypoint8 } },
	{ name = "auto3", units = { e3 = 4 }, route = { waypoint4, waypoint5, waypoint6, waypoint7, waypoint8 } },
	{ name = "auto2", attackUnits = true, units = { e1 = 3, e3 = 1 }, route = { waypoint0, waypoint1, waypoint2, waypoint3 } },
	{ name = "auto1", units = { e1 = 1, e3 = 3 }, route = { waypoint0, waypoint1, waypoint2, waypoint3 } },
}

local ProductionQuota = { e1 = 2, e3 = 3 }
local ProductionKinds = { "e1", "e3" }

local GDIStartUnits = {
	GdiStartE1_1, GdiStartE1_2, GdiStartE1_3, GdiStartE1_4,
	GdiStartE2_1, GdiStartE2_2, GdiStartE2_3, GdiStartE2_4,
	GdiStartMtnk1, GdiStartMtnk2, GdiStartJeep1, GdiStartJeep2, GdiStartApc,
}

local GDIBaseBuildings = { GdiNuke1, GdiProc1, GdiWeap1, GdiNuke2, GdiPyle1, GdiSilo1, GdiSilo2 }

local NodHuntBuildings = { Proc1, Afld1, Nuke1, Nuke2, Fact1 }
local NodSams = { Sam1, Sam2, Sam3, Sam4 }
local HuntUnits = { Actor133, Actor148, Actor149, Actor151, Actor152, Actor154, Actor163 }

local DelyCells = {
	CPos.New(41, 59), CPos.New(40, 59), CPos.New(23, 59), CPos.New(22, 59), CPos.New(41, 58),
	CPos.New(40, 58), CPos.New(23, 58), CPos.New(22, 58), CPos.New(41, 57), CPos.New(40, 57),
	CPos.New(23, 57), CPos.New(22, 57), CPos.New(41, 56), CPos.New(40, 56), CPos.New(23, 56),
	CPos.New(22, 56), CPos.New(41, 55), CPos.New(40, 55), CPos.New(23, 55), CPos.New(22, 55),
	CPos.New(41, 54), CPos.New(40, 54), CPos.New(23, 54), CPos.New(22, 54), CPos.New(41, 53),
	CPos.New(40, 53), CPos.New(23, 53), CPos.New(22, 53), CPos.New(41, 52), CPos.New(40, 52),
	CPos.New(23, 52), CPos.New(22, 52), CPos.New(41, 51), CPos.New(40, 51), CPos.New(23, 51),
	CPos.New(22, 51), CPos.New(41, 50), CPos.New(40, 50), CPos.New(41, 49), CPos.New(40, 49),
}

local DelxCells = {
	CPos.New(39, 59), CPos.New(38, 59), CPos.New(25, 59), CPos.New(24, 59), CPos.New(39, 58),
	CPos.New(38, 58), CPos.New(25, 58), CPos.New(24, 58), CPos.New(39, 57), CPos.New(38, 57),
	CPos.New(25, 57), CPos.New(24, 57), CPos.New(39, 56), CPos.New(38, 56), CPos.New(25, 56),
	CPos.New(24, 56), CPos.New(39, 55), CPos.New(38, 55), CPos.New(25, 55), CPos.New(24, 55),
	CPos.New(39, 54), CPos.New(38, 54), CPos.New(25, 54), CPos.New(24, 54), CPos.New(39, 53),
	CPos.New(38, 53), CPos.New(25, 53), CPos.New(24, 53), CPos.New(39, 52), CPos.New(38, 52),
	CPos.New(25, 52), CPos.New(24, 52), CPos.New(39, 51), CPos.New(38, 51), CPos.New(25, 51),
	CPos.New(24, 51), CPos.New(39, 50), CPos.New(38, 50), CPos.New(39, 49), CPos.New(38, 49),
}

local Atk5Cells = {
	CPos.New(17, 55), CPos.New(16, 55), CPos.New(15, 55), CPos.New(50, 54), CPos.New(49, 54),
	CPos.New(48, 54), CPos.New(16, 54), CPos.New(15, 54), CPos.New(14, 54), CPos.New(50, 53),
	CPos.New(49, 53), CPos.New(48, 53), CPos.New(50, 52), CPos.New(49, 52),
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

---@param team table
---@param route actor[]
---@param loop boolean
---@param wait integer
local function PatrolTeam(team, route, loop, wait)
	team.active = true
	local cells = {}
	Utils.Do(route, function(point)
		if not point.IsDead then
			cells[#cells + 1] = point.Location
		end
	end)
	for index, actor in ipairs(team.members) do
		if not actor.IsDead and Claims[team.keys[index]] == team then
			if actor.HasProperty("Stance") then
				actor.Stance = "Defend"
			end
			if #cells > 0 then
				if loop then
					actor.Patrol(cells, true, DateTime.Seconds(wait))
				else
					Utils.Do(cells, function(cell)
						actor.AttackMove(cell, 2)
					end)
				end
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

	FormTeam(def.units, def.patrol and "patrol" or "attack", not def.patrol or def.stealFromAny == true, def.stealFromAny == true, function(team)
		if def.patrol then
			PatrolTeam(team, def.route, def.loop, def.wait)
		else
			OrderTeam(team, def.route, def.attackUnits == true)
		end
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
		Location = CPos.New(GdiProc1.Location.X + 2, GdiProc1.Location.Y + 3),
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
	Utils.Do(HuntUnits, HuntUnit)

	Utils.Do({ Actor128, Actor129, Actor130, Actor131, Actor132 }, function(actor)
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

	Trigger.OnEnteredFootprint(DelyCells, function(actor, id)
		if MissionFinished or actor.Owner ~= GDI or not actor.HasProperty("Move") then
			return
		end
		Trigger.RemoveFootprintTrigger(id)
		YYYYActive = false
	end)

	Trigger.OnEnteredFootprint(DelxCells, function(actor, id)
		if MissionFinished or actor.Owner ~= GDI or not actor.HasProperty("Move") then
			return
		end
		Trigger.RemoveFootprintTrigger(id)
		XXXXActive = false
	end)

	Trigger.OnEnteredFootprint(Atk5Cells, function(actor, id)
		if Atk5Triggered or MissionFinished or actor.Owner ~= GDI or not actor.HasProperty("Move") then
			return
		end
		Atk5Triggered = true
		Trigger.RemoveFootprintTrigger(id)
		CreateTeam("nod5")
	end)

	Trigger.AfterDelay(TriggerTime(2), StartNodProduction)
	Trigger.AfterDelay(TriggerTime(5), function() CreateTeam("grd1") end)
	Trigger.AfterDelay(TriggerTime(40), function() CreateTeam("nod2") end)
	Trigger.AfterDelay(TriggerTime(60), function() CreateTeam("nod1") end)
	Trigger.AfterDelay(TriggerTime(70), function() CreateTeam("nod4") end)
	Trigger.AfterDelay(TriggerTime(90), function() CreateTeam("nod3") end)
	Trigger.AfterDelay(TriggerTime(115), ActivateAuto)
end

WorldLoaded = function()
	GDI = Player.GetPlayer("GDI")
	Nod = Player.GetPlayer("Nod")
	AbandonedBase = Player.GetPlayer("AbandonedBase")

	InitObjectives(GDI)
	RepairNamedActors(Nod, 0.25)

	FindBase = AddPrimaryObjective(GDI, "find-gdi-base")
	DestroySams = AddSecondaryObjective(GDI, "destroy-sams")

	Nod.Cash = 3000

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
