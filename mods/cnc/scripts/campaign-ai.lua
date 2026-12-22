--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   as published by the Free Software Foundation, either version 3 of
   the License, or (at your option) any later version. For more
   information, see COPYING.
]]

-- Shared, mission-agnostic building blocks for campaign AI scripts.
--
-- Mission scripts keep their scenario-specific triggers, wave tables and
-- scripted reinforcements. This file only provides the reusable parts that
-- would otherwise be copied between missions:
--
--   * land-region and reachability helpers
--   * a home-guard / attack-pool model (reserve vs. produced)
--   * target selection and attack orders with land checks
--   * local damage response and proactive idle defence
--   * Orca retreat / return-to-base handling
--   * base maintenance: rebuild plans, production queues, harvesters
--   * small funds and storage helpers
--   * repeating timer helpers
--
-- IsAliveAndInWorld requires IsInWorld. Callbacks that fire before an actor
-- enters the world (OnPassengerExited, OnCapture) must use CA.IsAlive instead;
-- using IsAliveAndInWorld there silently skips every healthy actor.
--
-- The module exposes one global table, CampaignAI, so mission scripts can
-- use CampaignAI.TakeForAttack(...) etc. without polluting the global
-- namespace with generic short names.
--
-- Minimal usage sketch for a single-base mission:
--
--   local base = CampaignAI.NewBase({ player = GDI, yard = { x, y },
--       defenderReserve = 4 })
--   CampaignAI.InitEconomy(base, { harvesterKind = "harv", refineryKind = "proc" })
--   CampaignAI.TrackHarvester(base, harvester)
--   CampaignAI.UpdateIncomeWatchdog(base)
--   local context = { enemy = Nod, players = { GDI }, base = base,
--       isActive = function() return not MissionFinished end }
--   CampaignAI.SeedPool(base, context)
--   CampaignAI.RegisterDamageHandler(actor, context)
--   CampaignAI.StartIdleDefense(context, 3)
--   CampaignAI.StartHeliWatch({ base }, context, 5)
--   local team = CampaignAI.TakeForAttack(base, 3, true)
--   CampaignAI.SendTeam(team, GDI, route, true, true, context)

CampaignAI = CampaignAI or {}
local CA = CampaignAI

local function log(fmt, ...)
	print(("[CampaignAI] " .. fmt):format(...))
end

CA.Log = log

-- Repeating timer. `isActive` pauses the work while keeping the timer
-- scheduled, so a gate that becomes true later still starts the loop.
-- `isFinished` is the hard stop; a body returning false also stops the loop.
---@param interval number Delay between ticks in seconds.
---@param body fun(): boolean?
---@param isActive? fun(): boolean
---@param isFinished? fun(): boolean
---@return fun()
function CA.RepeatingTick(interval, body, isActive, isFinished)
	local function step()
		if isFinished and isFinished() then return end
		if isActive == nil or isActive() then
			if body() == false then
				return
			end
		end
		Trigger.AfterDelay(DateTime.Seconds(interval), step)
	end
	return step
end

-- Schedule a repeating, mission-specific threat. This is the timed sibling of
-- CA.RepeatingTick: the first execution can be delayed independently of the
-- repeat interval, and the body can stop the series by returning false.
--
-- options: firstDelay, interval, execute, isActive, isFinished
---@param context? table
---@param options? table
---@return fun()
function CA.StartSpecialThreat(context, options)
	options = options or {}
	context = context or {}
	local step = CA.RepeatingTick(
		options.interval or 300,
		options.execute,
		options.isActive or context.isActive,
		options.isFinished or context.isFinished)
	Trigger.AfterDelay(DateTime.Seconds(options.firstDelay or 0), step)
	return step
end

---@param actor? actor
---@return boolean
function CA.IsAliveAndInWorld(actor)
	return actor ~= nil and not actor.IsDead and actor.IsInWorld
end

-- Only checks the death flag. Use this inside callbacks that run before the
-- engine adds the actor to the world (OnPassengerExited, OnCapture, spawn
-- callbacks), where CA.IsAliveAndInWorld would be false even for a healthy actor.
---@param actor? actor
---@return boolean
function CA.IsAlive(actor)
	return actor ~= nil and not actor.IsDead
end

---@param actor? actor
---@param players? player[]
---@return boolean
function CA.IsOwnedBy(actor, players)
	if players == nil then return true end
	if actor == nil or actor.Owner == nil then return false end
	for _, player in ipairs(players) do
		if actor.Owner == player then return true end
	end
	return false
end

local function yardCell(base)
	if base == nil or base.yard == nil then return nil end
	if base.yard.X ~= nil and base.yard.Y ~= nil then return base.yard end
	return CPos.New(base.yard[1], base.yard[2])
end

-- ---------------------------------------------------------------- land

---@param a? cpos
---@param b? cpos
---@param locomotor? string
---@return boolean
function CA.SameLand(a, b, locomotor)
	if a == nil or b == nil then return false end
	return Map.PathExists(locomotor or "tracked", a, b)
end

---@param origin? cpos
---@param target? cpos
---@param locomotor? string
---@return boolean
function CA.TargetOnLand(origin, target, locomotor)
	return CA.SameLand(origin, target, locomotor)
end

local function canReach(unit, targetCell)
	if unit == nil or targetCell == nil then return false end
	if unit.HasProperty("CanReach") then
		return unit.CanReach(targetCell)
	end
	if not unit.HasProperty("Location") then return false end
	return CA.SameLand(unit.Location, targetCell)
end

-- ---------------------------------------------------------------- bases

---@param config table
---@return table
function CA.NewBase(config)
	return {
		player = config.player,
		yard = config.yard or { 0, 0 },
		nodes = config.nodes or {},
		reserve = {},
		produced = {},
		defenderReserve = config.defenderReserve or 3,
		baseRadius = config.baseRadius or 32,
		defending = false,
		defenseUntil = 0,
		rebuilding = false,
		allOut = false,
	}
end

---@param base? table
---@param actor? actor
---@param radius? number
---@return boolean
function CA.IsLocal(base, actor, radius)
	local yard = yardCell(base)
	if yard == nil or actor == nil or not actor.HasProperty("Location") or actor.Location == nil then return false end
	local dx = actor.Location.X - yard.X
	local dy = actor.Location.Y - yard.Y
	local limit = radius or base.baseRadius or 32
	return dx * dx + dy * dy <= limit * limit
end

---@param base? table
---@param kind? string
---@param radius? number
---@return actor[]
function CA.GetLocalActors(base, kind, radius)
	local actors = {}
	if base == nil or base.player == nil or kind == nil then return actors end
	for _, actor in ipairs(base.player.GetActorsByType(kind)) do
		if CA.IsAliveAndInWorld(actor) and actor.HasProperty("Location") and CA.IsLocal(base, actor, radius) then
			table.insert(actors, actor)
		end
	end
	return actors
end

---@param base? table
---@param kind? string
---@param radius? number
---@return actor?
function CA.LocalBuilding(base, kind, radius)
	local actors = CA.GetLocalActors(base, kind, radius)
	return actors[1]
end

-- Find a building of kind at exactly x/y. Unlike a player-local lookup this
-- also sees captured buildings, so a captured refinery/factory is treated as
-- present instead of causing an endless rebuild attempt at the occupied site.
---@param kind string
---@param x integer
---@param y integer
---@param owner? player
---@return actor?
function CA.BuildingAt(kind, x, y, owner)
	for _, actor in ipairs(Map.ActorsInWorld) do
		if CA.IsAliveAndInWorld(actor) and actor.Type == kind and actor.HasProperty("Location")
			and actor.Location.X == x and actor.Location.Y == y
			and (owner == nil or actor.Owner == owner) then
			return actor
		end
	end
	return nil
end

-- Footprint-aware rebuild-site check backed by the engine's placement rules.
-- When placement fails and options.owner is set, friendly mobile units
-- overlapping the footprint are moved out of the way so a parked unit cannot
-- block a rebuild indefinitely.
---@param entry table
---@param options? table
---@return boolean
function CA.SiteFree(entry, options)
	options = options or {}
	local kind, x, y = entry[1], entry[2], entry[3]
	local origin = CPos.New(x, y)
	if Map.CanPlaceBuilding(kind, origin, options.ignore) then
		return true
	end

	local owner = options.owner
	if owner == nil then
		return false
	end

	local footprint = Actor.Footprint(kind)
	local cells = {}
	local maxX, maxY = x, y
	for _, offset in ipairs(footprint) do
		local cx, cy = x + offset.X, y + offset.Y
		cells[cy * 1024 + cx] = true
		if cx > maxX then maxX = cx end
		if cy > maxY then maxY = cy end
	end

	for _, actor in ipairs(Map.ActorsInWorld) do
		if CA.IsAliveAndInWorld(actor) and actor ~= options.ignore
			and actor.Owner == owner and actor.HasProperty("Location")
			and actor.HasProperty("Move") and not actor.HasProperty("Land") then
			local loc = actor.Location
			if cells[loc.Y * 1024 + loc.X] then
				local destination = CA.FindFreeCell(math.floor((x + maxX) / 2),
					maxY + 1, 8, { ignore = actor })
				if destination ~= nil then
					actor.Move(destination)
				end
				-- A displaced harvester must resume harvesting; otherwise
				-- rebuilding silently parks it forever.
				if actor.HasProperty("FindResources") then
					actor.FindResources()
				end
			end
		end
	end
	return false
end

-- Find a passable, unoccupied cell near (x, y). Used to displace units that
-- block a rebuild footprint and as a general "park unit somewhere safe" helper.
---@param x integer
---@param y integer
---@param radius? integer
---@param options? table
---@return cpos?
function CA.FindFreeCell(x, y, radius, options)
	options = options or {}
	radius = radius or 6
	local ignore = options.ignore
	local locomotor = options.locomotor or "tracked"

	for r = 1, radius do
		for dx = -r, r do
			for dy = -r, r do
				if math.abs(dx) == r or math.abs(dy) == r then
					local cx, cy = x + dx, y + dy
					local cell = CPos.New(cx, cy)
					if Map.Contains(cell) and Map.PathExists(locomotor, cell, cell) then
						local blocked = false
						for _, actor in ipairs(Map.ActorsInWorld) do
							if actor ~= ignore and CA.IsAliveAndInWorld(actor)
								and actor.HasProperty("Location")
								and not actor.HasProperty("Land") then
								for _, offset in ipairs(Actor.Footprint(actor.Type)) do
									if actor.Location.X + offset.X == cx
										and actor.Location.Y + offset.Y == cy then
										blocked = true
										break
									end
								end
								if blocked then break end
							end
						end
						if not blocked then
							return cell
						end
					end
				end
			end
		end
	end
	return nil
end

-- Try the planned cell and then a small ring around it. Fixed [Base] plans are
-- only roughly aligned with imported maps, so a member of the footprint set is
-- often occupied by a pre-placed unit.
---@param entry table
---@param options? table
---@return table?
function CA.FindFreeSite(entry, options)
	if entry == nil then return nil end
	if CA.SiteFree(entry, options) then
		return entry
	end

	for radius = 1, 4 do
		for dx = -radius, radius do
			for dy = -radius, radius do
				if math.abs(dx) == radius or math.abs(dy) == radius then
					local candidate = { entry[1], entry[2] + dx, entry[3] + dy }
					if CA.SiteFree(candidate, options) then
						return candidate
					end
				end
			end
		end
	end
	return nil
end

local function optionValue(value)
	if type(value) == "function" then return value() end
	return value
end

---@param kind string
---@param options? table
---@return string?
function CA.BuildQueue(kind, options)
	options = options or {}
	if options.queueFor ~= nil then return options.queueFor(kind) end
	local queues = Actor.BuildQueues(kind)
	return queues[1]
end

---@param plan table[]
---@param kind string
---@return table?
function CA.MissingBuilding(plan, kind)
	for _, entry in ipairs(plan or {}) do
		if entry[1] == kind and CA.BuildingAt(entry[1], entry[2], entry[3]) == nil then
			return entry
		end
	end
	return nil
end

-- Spend money and build one plan entry after the engine build time. The entry
-- is relocated to the first free site and the entry itself is updated so a
-- later tick does not build the same structure again next to the old cell.
---@param base table
---@param entry table
---@param options? table
---@return boolean
function CA.TryRebuildEntry(base, entry, options)
	if base == nil or entry == nil then return false end
	options = options or {}
	if base.rebuilding then return false end

	local siteOptions = options.siteOptions or {}
	local site = CA.FindFreeSite(entry, siteOptions)
	if site == nil then return false end
	entry[2], entry[3] = site[2], site[3]

	local player = options.player or base.player
	local cost = Actor.Cost(entry[1])
	local reserve = optionValue(options.reserve) or 0
	if CA.Funds(player) < cost + reserve then return false end
	if not CA.SpendFunds(player, cost) then return false end
	base.rebuilding = true

	local buildTime = Actor.BuildTime(entry[1], CA.BuildQueue(entry[1], options))
	Trigger.AfterDelay(buildTime, function()
		base.rebuilding = false

		if options.isActive ~= nil and not options.isActive() then
			CA.RefundFunds(player, cost)
			return
		end
		if not CA.SiteFree(site, siteOptions) then
			CA.RefundFunds(player, cost)
			return
		end

		local building = Actor.Create(entry[1], true, { Owner = player, Location = CPos.New(site[2], site[3]) })
		if not CA.IsAliveAndInWorld(building) then
			CA.RefundFunds(player, cost)
			return
		end
		if options.onComplete ~= nil then
			options.onComplete(building)
		end
	end)

	return true
end

-- One maintenance pass of the shared rebuild plan. Order follows the classic
-- campaign priority: keep the power on, restore the income/production chain,
-- then optional structures while the economy is healthy.
--
-- options: plan, targets, targetOrder, lateTargetOrder, optionalEntries,
-- optionalFunds, reserve, siteOptions, onComplete, isActive, player
---@param base? table
---@param options? table
function CA.MaintainBase(base, options)
	if base == nil then return end
	options = options or {}
	local player = options.player or base.player
	local plan = options.plan or {}
	local siteOptions = options.siteOptions or {}

	local function count(kind)
		return #player.GetActorsByType(kind)
	end

	local function addMissing(order, kind)
		local entry = CA.MissingBuilding(plan, kind)
		if entry ~= nil then table.insert(order, entry) end
	end

	local lowPower = player.PowerState == "Low" or player.PowerState == "Critical"
	local storageFull = CA.IsStorageNearlyFull(player, 500)

	local order = {}
	if lowPower then
		for _, entry in ipairs(plan) do
			if entry[1] == "nuk2" then table.insert(order, entry) end
		end
	end

	local targets = options.targets or {}
	for _, kind in ipairs(options.targetOrder or { "proc", "weap", "pyle" }) do
		local target = targets[kind]
		if target ~= nil and count(kind) < target then
			addMissing(order, kind)
		end
	end

	for _, entry in ipairs(plan) do
		if (entry[1] == "nuk2" and not lowPower) or (storageFull and entry[1] == "silo") then
			table.insert(order, entry)
		end
	end

	for _, kind in ipairs(options.lateTargetOrder or { "hpad" }) do
		local target = targets[kind]
		if target ~= nil and count(kind) < target then
			addMissing(order, kind)
		end
	end

	if player.PowerState == "Normal" and CA.Funds(player) >= (options.optionalFunds or 1500) then
		local optional = optionValue(options.optionalEntries)
		for _, entry in ipairs(optional or {}) do
			table.insert(order, entry)
		end
	end

	local seen = {}
	for _, entry in ipairs(order) do
		local key = entry[1] .. entry[2] .. "," .. entry[3]
		if not seen[key] and CA.BuildingAt(entry[1], entry[2], entry[3]) == nil then
			seen[key] = true
			if CA.TryRebuildEntry(base, entry, options) then
				return
			end
		else
			seen[key] = true
		end
	end
end

local function pruneList(list, owner)
	local i = 1
	while i <= #list do
		local actor = list[i]
		if not CA.IsAliveAndInWorld(actor) or (owner ~= nil and actor.Owner ~= owner) then
			table.remove(list, i)
		else
			i = i + 1
		end
	end
end

---@param base? table
function CA.PruneReserve(base)
	if base == nil then return end
	pruneList(base.reserve, base.player)
	pruneList(base.produced, base.player)
end

local function inList(list, actor)
	for _, entry in ipairs(list) do
		if entry == actor then return true end
	end
	return false
end

local function isCombatType(actor)
	return actor.Type ~= "harv" and actor.Type ~= "mcv"
end

---@param base? table
---@param unit? actor
---@param context? table
function CA.AddToPool(base, unit, context)
	if base == nil or not CA.IsAliveAndInWorld(unit) or unit.Owner ~= base.player then return end
	if not isCombatType(unit) then return end
	CA.PruneReserve(base)
	if inList(base.reserve, unit) or inList(base.produced, unit) then return end

	if unit.HasProperty("Stance") then
		unit.Stance = "Defend"
	end

	local localUnit = CA.IsLocal(base, unit, base.baseRadius)
	-- During an all-out the base keeps replacements at home instead of
	-- trickling them into the attacker one by one.
	if base.allOut then
		if localUnit and #base.reserve < base.defenderReserve then
			table.insert(base.reserve, unit)
		end
		return
	end

	if localUnit and #base.reserve < base.defenderReserve then
		table.insert(base.reserve, unit)
	else
		table.insert(base.produced, unit)
	end
end

-- Seed the pool with the already placed units at mission start. Far-away
-- units become attack-pool units; local units become the initial garrison.
-- With options.nearestFirst the closest units become the home guard instead
-- of whichever units happen to appear first in the map file.
---@param base? table
---@param context? table
---@param options? table
function CA.SeedPool(base, context, options)
	if base == nil then return end
	options = options or {}
	CA.PruneReserve(base)

	local units = {}
	for _, unit in ipairs(base.player.GetGroundAttackers()) do
		if CA.IsAliveAndInWorld(unit) and isCombatType(unit)
			and (options.exclude == nil or not options.exclude(unit)) then
			table.insert(units, unit)
		end
	end

	if options.nearestFirst then
		local yard = yardCell(base)
		if yard ~= nil then
			table.sort(units, function(a, b)
				local ax, ay = a.Location.X - yard.X, a.Location.Y - yard.Y
				local bx, by = b.Location.X - yard.X, b.Location.Y - yard.Y
				return ax * ax + ay * ay < bx * bx + by * by
			end)
		end
	end

	for _, unit in ipairs(units) do
		CA.AddToPool(base, unit, context)
	end
end

---@param base? table
---@param context? table
---@return actor[]
function CA.GetCombatUnits(base, context)
	local units = {}
	if base == nil or base.player == nil then return units end
	context = context or {}
	for _, unit in ipairs(base.player.GetGroundAttackers()) do
		if CA.IsAliveAndInWorld(unit) and isCombatType(unit)
			and (context.exclude == nil or not context.exclude(unit)) then
			table.insert(units, unit)
		end
	end
	return units
end

-- Take up to limit units for an attack. With keepReserve (default true) the
-- home garrison is left intact and only surplus reserve units plus the
-- produced pool are committed.
--
-- options.prefer(unit) may return a numeric score; the lowest score is taken
-- first (for example "closest to the front"). Without it the previous LIFO
-- behaviour is kept: the most recently added units leave first.
---@param base? table
---@param limit integer
---@param keepReserve? boolean
---@param options? table
---@return actor[]
function CA.TakeForAttack(base, limit, keepReserve, options)
	local team = {}
	if base == nil then return team end
	options = options or {}
	CA.PruneReserve(base)
	limit = limit or math.huge
	keepReserve = keepReserve ~= false

	local taken = {}
	local function collect(list, count)
		if count <= 0 then return end

		local candidates = {}
		for _, unit in ipairs(list) do
			local key = unit.ActorID
			if CA.IsAliveAndInWorld(unit) and unit.Owner == base.player
				and not taken[key] then
				table.insert(candidates, unit)
			end
		end

		if options.prefer ~= nil then
			table.sort(candidates, function(a, b)
				return options.prefer(a) < options.prefer(b)
			end)
		else
			-- Keep the historical LIFO order: newest pool entry first.
			local reversed = {}
			for i = #candidates, 1, -1 do
				table.insert(reversed, candidates[i])
			end
			candidates = reversed
		end

		for i = 1, math.min(count, #candidates) do
			local unit = candidates[i]
			taken[unit.ActorID] = true
			table.insert(team, unit)
		end
	end

	local reserveAvailable = #base.reserve
	if keepReserve then
		reserveAvailable = math.max(0, reserveAvailable - base.defenderReserve)
	end

	local fromReserve = math.min(limit, reserveAvailable)
	if fromReserve > 0 then collect(base.reserve, fromReserve) end
	local remaining = limit - #team
	if remaining > 0 then collect(base.produced, remaining) end

	-- Remove the selected units from the pool lists.
	local selected = {}
	for _, unit in ipairs(team) do
		selected[unit.ActorID] = true
	end
	for _, list in ipairs({ base.reserve, base.produced }) do
		local i = 1
		while i <= #list do
			if selected[list[i].ActorID] then
				table.remove(list, i)
			else
				i = i + 1
			end
		end
	end

	return team
end

-- ---------------------------------------------------------------- targets

-- Script-side enemy scans cannot ask the engine "can my owner see this
-- actor?", so they must not look through cloak on their own. The original
-- TechnoClass::In_Range rejects cloaked objects outright, and OpenRA's own
-- AutoTarget already filters with Actor.CanBeViewedByPlayer (which honours
-- DetectCloaked). A scripted scan that ignores cloak would make idle defenders
-- chase cloaked units they cannot see. Detected cloaked actors are still
-- engaged by the engine's AutoTarget.
---@param actor? actor
---@return boolean
function CA.IsCloaked(actor)
	return actor ~= nil and actor.HasProperty("IsCloaked") and actor.IsCloaked
end

---@param unit? actor
---@param enemy? player
---@param maxDistance? number
---@param capture? boolean
---@param context? table
---@return actor?
function CA.ClosestEnemy(unit, enemy, maxDistance, capture, context)
	if not CA.IsAliveAndInWorld(unit) or enemy == nil or not unit.HasProperty("Location") then return nil end
	context = context or {}

	local target, distance
	for _, actor in ipairs(enemy.GetActors()) do
		if CA.IsAliveAndInWorld(actor) and actor.HasProperty("Location")
			and actor.HasProperty("Health") and not actor.HasProperty("Land")
			and canReach(unit, actor.Location)
			and (context.includeCloaked or not CA.IsCloaked(actor))
			and (context.exclude == nil or not context.exclude(actor))
			and (not capture or (unit.HasProperty("CanCapture") and unit.CanCapture(actor))) then
			local dx = unit.Location.X - actor.Location.X
			local dy = unit.Location.Y - actor.Location.Y
			local d = dx * dx + dy * dy
			if (maxDistance == nil or d <= maxDistance * maxDistance)
				and (distance == nil or d < distance) then
				target, distance = actor, d
			end
		end
	end
	return target
end

---@param unit? actor
---@param enemy? player
---@param context? table
---@return actor?
function CA.ClosestBuilding(unit, enemy, context)
	if not CA.IsAliveAndInWorld(unit) or enemy == nil or not unit.HasProperty("Location") then return nil end
	context = context or {}

	local target, distance
	for _, actor in ipairs(enemy.GetActors()) do
		if CA.IsAliveAndInWorld(actor) and actor.HasProperty("Location")
			and actor.HasProperty("StartBuildingRepairs")
			and canReach(unit, actor.Location)
			and (context.exclude == nil or not context.exclude(actor)) then
			local dx = unit.Location.X - actor.Location.X
			local dy = unit.Location.Y - actor.Location.Y
			local d = dx * dx + dy * dy
			if distance == nil or d < distance then
				target, distance = actor, d
			end
		end
	end
	return target
end

---@param unit? actor
---@param context? table
function CA.OrderAttack(unit, context)
	if not CA.IsAliveAndInWorld(unit) or context == nil or context.enemy == nil then return end
	if unit.HasProperty("AttackMove") then
		local target = CA.ClosestEnemy(unit, context.enemy, nil, false, context)
		if target ~= nil then unit.AttackMove(target.Location, 2) end
	elseif unit.HasProperty("Capture") and unit.HasProperty("CanCapture") then
		local target = CA.ClosestEnemy(unit, context.enemy, nil, true, context)
		if target ~= nil then
			unit.Capture(target)
		elseif unit.HasProperty("Move") then
			local enemy = CA.ClosestEnemy(unit, context.enemy, nil, false, context)
			if enemy ~= nil then unit.Move(enemy.Location) end
		end
	end
end

---@param unit? actor
---@param context? table
function CA.OrderAttackBase(unit, context)
	if not CA.IsAliveAndInWorld(unit) or not unit.HasProperty("AttackMove") or context == nil or context.enemy == nil then return end
	local target = CA.ClosestBuilding(unit, context.enemy, context)
	if target ~= nil then
		unit.AttackMove(target.Location, 2)
	else
		CA.OrderAttack(unit, context)
	end
end

---@param team actor[]
---@param owner player
---@param baseAttack? boolean
---@param context? table
function CA.WatchAttackers(team, owner, baseAttack, context)
	local function tick()
		local alive = false
		for _, unit in ipairs(team) do
			if CA.IsAliveAndInWorld(unit) and unit.Owner == owner then
				alive = true
				if unit.IsInWorld and unit.IsIdle then
					if baseAttack then
						CA.OrderAttackBase(unit, context)
					else
						CA.OrderAttack(unit, context)
					end
				end
			end
		end
		return alive
	end

	CA.RepeatingTick(10, tick, context and context.isActive, context and context.isFinished)()
end

-- Send an existing group along optional waypoints. Unlike a plain sequence
-- of AttackMove calls this cancels a running Guard/Patrol activity first, so
-- the new orders actually start. SameLand filtering keeps waypoints from
-- other islands out of the queue.
---@param team actor[]
---@param owner player
---@param route? cpos[]
---@param attack? boolean
---@param baseAttack? boolean
---@param context? table
function CA.SendTeam(team, owner, route, attack, baseAttack, context)
	if context and context.isActive and not context.isActive() then return end
	route = route or {}
	for _, unit in ipairs(team) do
		if CA.IsAliveAndInWorld(unit) and unit.Owner == owner and unit.HasProperty("Location") then
			if unit.HasProperty("Stop") then unit.Stop() end
			if unit.HasProperty("Stance") then
				unit.Stance = attack and "AttackAnything" or "Defend"
			end

			local ordered = false
			for _, cell in ipairs(route) do
				if cell ~= nil and canReach(unit, cell) then
					-- `attack = false` is a plain Move order; do not turn it
					-- into AttackMove just because the unit also supports it.
					if attack and unit.HasProperty("AttackMove") then
						unit.AttackMove(cell)
						ordered = true
					elseif unit.HasProperty("Move") then
						unit.Move(cell)
						ordered = true
					elseif unit.HasProperty("AttackMove") then
						unit.AttackMove(cell)
						ordered = true
					end
				end
			end

			if attack and not ordered then
				if baseAttack then
					CA.OrderAttackBase(unit, context)
				else
					CA.OrderAttack(unit, context)
				end
			end
		end
	end
	if attack and #team > 0 then
		CA.WatchAttackers(team, owner, baseAttack, context)
	end
end

-- Scripted reinforcement transport with a separate, non-playable owner.
-- `Reinforcements.ReinforceWithTransport` gives the transport and its cargo
-- the same owner, which makes the helicopter selectable/commandable by the
-- mission player. This wrapper creates the whole flight under
-- `transportPlayer` and then hands only the passengers to `player`.
--
-- Maps that use it need a non-playable transport player reference (for
-- example `NodTransport`), allied with the mission player.
---@param player player
---@param transportPlayer? player
---@param actorType string
---@param cargoTypes? string[]
---@param entryPath cpos[]
---@param exitPath? cpos[]
---@param actionFunc? fun(transport: actor, cargo: actor[])
---@param exitFunc? fun(transport: actor)
---@param dropRange? integer
---@return any
function CA.ReinforceWithTransport(player, transportPlayer, actorType, cargoTypes,
	entryPath, exitPath, actionFunc, exitFunc, dropRange)
	transportPlayer = transportPlayer or player
	local result = Reinforcements.ReinforceWithTransport(transportPlayer, actorType, cargoTypes,
		entryPath, exitPath, actionFunc, exitFunc, dropRange)
	for _, passenger in ipairs(result[2] or {}) do
		if passenger.Owner ~= player then
			passenger.Owner = player
		end
	end
	return result
end

-- Recruit an existing group by exact unit type. The original "Create Team"
-- action does not spawn units; it takes them from the house's existing army.
-- Existing callers hand-rolled this filter (Hostile Takeover's FindGDIUnits);
-- this is the shared, deterministic replacement.
--
-- companions: array of { kind, count }
-- options: routeStart (CPos/actor for nearest-first), exclude(actor),
--          reserve (set of ActorID values already claimed),
--          keepReserve (do not take base.reserve units)
-- Returns the selected units (possibly understrength) or nil if none.
---@param base? table
---@param context? table
---@param companions table[]
---@param options? table
---@return actor[]
function CA.FormTeam(base, context, companions, options)
	if base == nil or base.player == nil then return nil end
	options = options or {}
	local claimed = {}
	for key in pairs(options.reserve or {}) do claimed[key] = true end
	if options.keepReserve and base.reserve ~= nil then
		for _, unit in ipairs(base.reserve) do claimed[unit.ActorID] = true end
	end

	local start = options.routeStart

	local function distance(unit)
		if start == nil or not unit.HasProperty("Location") then return 0 end
		local dx = unit.Location.X - start.X
		local dy = unit.Location.Y - start.Y
		return dx * dx + dy * dy
	end

	local function available(unit)
		return CA.IsAliveAndInWorld(unit) and unit.Owner == base.player
			and unit.HasProperty("Location")
			and not claimed[unit.ActorID]
			and (options.exclude == nil or not options.exclude(unit))
	end

	local team = {}
	for _, entry in ipairs(companions or {}) do
		local kind, count = entry[1], entry[2] or 1
		local candidates = {}
		for _, unit in ipairs(base.player.GetActorsByType(kind)) do
			if available(unit) then table.insert(candidates, unit) end
		end
		table.sort(candidates, function(a, b)
			local da, db = distance(a), distance(b)
			if da ~= db then return da < db end
			local ka, kb = a.ActorID, b.ActorID
			if type(ka) == "number" and type(kb) == "number" then return ka < kb end
			return tostring(ka) < tostring(kb)
		end)

		for i = 1, math.min(count, #candidates) do
			local unit = candidates[i]
			claimed[unit.ActorID] = true
			table.insert(team, unit)
		end
	end
	if #team == 0 then return nil end
	return team
end

-- ---------------------------------------------------------------- production

-- Does the player still own a live construction yard (default
-- `fact`)? Used to gate rebuild plans and production ticks so
-- factories of a destroyed base stop producing standees after
-- the yard falls; teams already formed keep fighting.
-- producing standees long after the yard fell. Missions gate
-- their HandTick/AirfieldTick equivalents with this helper;
-- teams already formed keep fighting (their routes do not
-- consult the yard).
---@param player? player
---@param kind? string
---@return boolean
function CA.HasConstructionYard(player, kind)
	if player == nil then return false end
	for _, actor in ipairs(player.GetActorsByType(kind or "fact")) do
		if CA.IsAliveAndInWorld(actor) then return true end
	end
	return false
end

-- Queue one unit at a factory. Returns false instead of erroring when the
-- factory is missing/busy or the player cannot afford the unit.
---@param factory? actor
---@param kind string
---@param player? player
---@return boolean
function CA.QueueUnit(factory, kind, player)
	if not CA.IsAliveAndInWorld(factory) or not factory.HasProperty("Build")
		or not factory.HasProperty("IsProducing") or factory.IsProducing(kind) then
		return false
	end
	if CA.Funds(player) < Actor.Cost(kind) then
		return false
	end
	return factory.Build({ kind })
end

-- Try the entries of a shuffled unit pool. Random removal mirrors the original
-- AI, which picks a random buildable unit instead of a fixed order.
---@param factory? actor
---@param pool string[]
---@param player? player
---@param options? table
---@return boolean
function CA.TryQueueFromPool(factory, pool, player, options)
	options = options or {}
	if factory == nil then return false end

	local costs = options.costs or {}
	local prerequisites = options.prerequisites or {}
	local reserve = optionValue(options.reserve) or 0
	local funds = options.funds or CA.AvailableFunds(player, reserve)
	if funds < (options.minFunds or 0) + reserve then return false end

	local kinds = {}
	for _, kind in ipairs(pool) do table.insert(kinds, kind) end
	for _ = #kinds, 1, -1 do
		local kind = table.remove(kinds, Utils.RandomInteger(1, #kinds + 1))
		if funds >= (costs[kind] or options.defaultCost or 800) + reserve
			and (player.HasPrerequisites == nil or player.HasPrerequisites(prerequisites[kind] or {}))
			and CA.QueueUnit(factory, kind, player) then
			return true
		end
	end
	return false
end

-- ---------------------------------------------------------------- triggers

-- Run `onStarted` once the given player has placed `count` real buildings.
-- Wall segments (brik/barb/sbag/cycl/wood) fire OnBuildingPlaced once per
-- segment and would otherwise let three cheap wall pieces start the AI.
-- Captured buildings do not fire the trigger at all, so they never count.
--
-- options: ignoreTypes (extra actor names), fallbackSeconds (start anyway
-- after that many seconds), isFinished
---@param player player
---@param count integer
---@param onStarted? fun()
---@param options? table
---@return fun(): boolean
function CA.StartProductionAfterBuildings(player, count, onStarted, options)
	options = options or {}
	local placed = 0
	local started = false
	local fallback = options.fallbackSeconds
	local finished = options.isFinished or function() return false end

	local ignored = {
		brik = true, barb = true, sbag = true, cycl = true, wood = true,
	}
	for _, name in ipairs(options.ignoreTypes or {}) do
		ignored[name] = true
	end

	local function start()
		if started or finished() then return end
		started = true
		onStarted()
	end

	Trigger.OnBuildingPlaced(player, function(_, building)
		if started or finished() or building == nil then return end
		if building.Owner ~= player or ignored[building.Type] then return end
		placed = placed + 1
		if placed >= count then start() end
	end)

	if fallback ~= nil and fallback > 0 then
		Trigger.AfterDelay(DateTime.Seconds(fallback), start)
	end

	return function() return started end
end

-- Register a footprint trigger that fires for the first entry of one player
-- and removes itself afterwards. Covers the common mission pattern in one
-- place instead of a hand-written guard in every mission.
--
-- options: isFinished, onEnter(actor)
---@param cells cpos[]
---@param owner? player
---@param onEnter fun(actor: actor)
---@param options? table
function CA.OnFirstEntry(cells, owner, onEnter, options)
	options = options or {}
	local finished = options.isFinished or function() return false end
	local done = false

	Trigger.OnEnteredFootprint(cells, function(actor, id)
		if done or finished() or actor == nil or actor.Owner ~= owner then return end
		done = true
		Trigger.RemoveFootprintTrigger(id)
		onEnter(actor)
	end)
end

-- ---------------------------------------------------------------- scheduler

-- Deterministic production loop.
--
-- A mission supplies data (pools, caps, interval, factories, reserve) and
-- the loop handles the mechanics that were learned the hard way:
--   * only units produced by the AI count towards the cap, never the
--     starting garrison or scripted drops
--   * the pool is scanned, so one unaffordable entry (a 1500 $ Mammoth next
--     to a 600 $ Jeep) cannot stall the line
--   * one unit per tick, alternating categories
--   * a broken income chain pauses combat production, a missing harvester
--     does NOT (reserving its cost froze every CA mission)
--
-- options:
--   pools        = { infantry = {...}, vehicle = {...}, aircraft = {...} }
--                  or a single array used for every factory
--   factories    = { infantry = "pyle", vehicle = "weap", aircraft = "hpad" }
--   interval     = seconds between ticks (number or function)
--   maxTotal     = produced units total (number or function)
--   maxPerCategory = limit per category (default half of maxTotal, min 4)
--   reserve      = cash kept free (number or function)
--   extraReserve = optional function returning additional reserved cash
--   economy      = options for CA.ClassifyEconomy; if nil the gate is off
--   radius       = factory search radius (default base.baseRadius)
--   produceOrcas = true to also run one Orca per helipad
--   onQueue      = optional function(kind, factory)
--   isActive/isFinished
---@param base table
---@param context? table
---@param options? table
function CA.StartProduction(base, context, options)
	options = options or {}
	context = context or {}
	local factories = options.factories or { infantry = "pyle", vehicle = "weap" }
	local radius = options.radius or base.baseRadius or 24

	local indices = { infantry = 1, vehicle = 1, aircraft = 1 }
	local turn = false
	local pending = nil

	-- Clear the in-flight guard as soon as the factory actually produces the
	-- unit. Without this the guard only expires on its 60 s safety timeout, so
	-- the loop would build one unit per minute no matter what interval the
	-- mission configured (this regression appeared during the migration).
	Trigger.OnAnyProduction(function(factory, unit)
		if pending ~= nil and unit ~= nil
			and pending.factory == factory and pending.kind == unit.Type then
			pending = nil
		end
	end)

	local function option(value)
		if type(value) == "function" then return value() end
		return value
	end

	local function interval()
		return option(options.interval) or 30
	end

	local function pool(category)
		local pools = options.pools
		if pools == nil then return {} end
		if pools[category] ~= nil then return pools[category] end
		if pools[1] ~= nil then return pools end
		return {}
	end

	-- Exact category lookup by unit type. Deriving it from the mission's pools
	-- avoids the engine limitation that infantry cannot be detected by
	-- HasProperty (there is no "Infantry" script property).
	local typeCategory = {}
	local function buildTypeCategory()
		local pools = options.pools
		if pools == nil then return end
		for category, entries in pairs(pools) do
			if category ~= "1" and type(entries) == "table" then
				for _, kind in ipairs(entries) do
					if typeCategory[kind] == nil then typeCategory[kind] = category end
				end
			end
		end
	end
	buildTypeCategory()

	local function categoryOf(unit)
		if unit == nil then return "vehicle" end
		return typeCategory[unit.Type] or CA.DefaultUnitCategory(unit)
	end

	local countProduced = function()
		return CA.CountProducedUnits(base, categoryOf)
	end

	local function tryCategory(category)
		if pending ~= nil then return false end

		local factoryType = factories[category]
		if factoryType == nil then return false end

		local factory = CA.LocalBuilding(base, factoryType, radius)
		if factory == nil or not CA.IsAliveAndInWorld(factory) then return false end

		-- Optional category cap supplied by the mission.
		local categoryCap = options.maxPerCategory
		if type(categoryCap) == "table" then categoryCap = categoryCap[category] end
		if categoryCap ~= nil then
			local _, perCategory = countProduced()
			if (perCategory[category] or 0) >= categoryCap then return false end
		end

		local entries = pool(category)
		if #entries == 0 then return false end

		local reserve = (option(options.reserve) or 0) + (option(options.extraReserve) or 0)
		for offset = 0, #entries - 1 do
			local slot = (indices[category] - 1 + offset) % #entries + 1
			local kind = entries[slot]
			if not factory.IsProducing(kind) and CA.Funds(base.player) >= Actor.Cost(kind) + reserve then
				if CA.QueueUnit(factory, kind, base.player) then
					indices[category] = slot % #entries + 1
					pending = { factory = factory, kind = kind }
					Trigger.AfterDelay(DateTime.Seconds(60), function()
						if pending ~= nil and pending.factory == factory and pending.kind == kind then
							pending = nil
						end
					end)
					if options.onQueue ~= nil then
						options.onQueue(kind, factory)
					end
					return true
				end
			end
		end
		return false
	end

	local function tick()
		if options.isFinished ~= nil and options.isFinished() then return end
		if options.isActive ~= nil and not options.isActive() then
			Trigger.AfterDelay(DateTime.Seconds(interval()), tick)
			return
		end

		-- A structurally broken economy pauses combat production. A
		-- missing harvester does not; that mistake froze whole missions.
		local blocked = false
		if options.economy ~= nil then
			local economy = CA.ClassifyEconomy(base, options.economy)
			blocked = economy.state == "Crisis" or economy.state == "Liquidation"
		end

		if not blocked then
			local maxTotal = option(options.maxTotal)
			local total = countProduced()
			if maxTotal == nil or total < maxTotal then
				if turn then
					if not tryCategory("infantry") then tryCategory("vehicle") end
				else
					if not tryCategory("vehicle") then tryCategory("infantry") end
				end
				turn = not turn
			end

			if options.produceHelis or options.produceOrcas then
				local heliContext = options.heliOptions or options.orcaOptions or {}
				if heliContext.heliKind == nil and options.produceOrcas then
					heliContext = {
						heliKind = "orca",
						padKind = heliContext.padKind or "hpad",
						reserve = heliContext.reserve or 800,
						pads = heliContext.pads,
						radius = heliContext.radius,
						maxHelis = heliContext.maxHelis,
						lossCooldown = heliContext.lossCooldown,
						boxes = heliContext.boxes,
						prerequisites = heliContext.prerequisites,
					}
				end
				CA.MaintainHelis(base, heliContext)
			end
		end

		if options.isFinished ~= nil and options.isFinished() then return end
		Trigger.AfterDelay(DateTime.Seconds(interval()), tick)
	end

	Trigger.AfterDelay(DateTime.Seconds(options.firstDelay or 0), tick)
	return tick
end

-- Default unit category. HasProperty checks *member* names of the script
-- command classes, not trait names: there is no "Infantry" or "Aircraft"
-- member. Aircraft are identified by their AircraftProperties members
-- (Land/ReturnToBase), everything else falls back to "vehicle".
-- Missions that need infantry/vehicle caps rely on CA.StartProduction, which
-- derives the category from the mission's pools.
---@param unit actor
---@return string
function CA.DefaultUnitCategory(unit)
	if unit == nil then return "vehicle" end
	if unit.HasProperty("Land") or unit.HasProperty("ReturnToBase") then
		return "aircraft"
	end
	return "vehicle"
end

-- Count the units an AI has actually produced (base.produced), pruning dead
-- and captured entries. Missions that implement their own loop use this to
-- keep the cap semantics identical to CA.StartProduction.
--
-- categoryOf: optional function(unit) -> category name
---@param base? table
---@param categoryOf? fun(unit: actor): string
---@return integer, table<string, integer>
function CA.CountProducedUnits(base, categoryOf)
	if base == nil then return 0, { infantry = 0, vehicle = 0, aircraft = 0 } end
	categoryOf = categoryOf or CA.DefaultUnitCategory

	for i = #base.produced, 1, -1 do
		local unit = base.produced[i]
		if not CA.IsAlive(unit) or unit.Owner ~= base.player or not unit.IsInWorld then
			table.remove(base.produced, i)
		end
	end

	local total, perCategory = 0, { infantry = 0, vehicle = 0, aircraft = 0 }
	for _, unit in ipairs(base.produced) do
		total = total + 1
		local category = categoryOf(unit) or "vehicle"
		perCategory[category] = (perCategory[category] or 0) + 1
	end
	return total, perCategory
end



-- Unified helicopter/aircraft upkeep and defence.
--
-- Production (CA.MaintainHelis): builds aircraft of `context.heliKind`
-- (default "heli") at the least-loaded live pad (`context.padKind`, default
-- "hpad") up to `context.maxHelis` (default: number of live pads).
-- Loss feedback: when a tracked aircraft dies, its home pad pauses for
-- `context.lossCooldown` seconds (default 120), and when `context.boxes` is
-- set, pads inside a contested box are skipped.
--
-- Defence (CA.HeliGuard / CA.TrackHeli / CA.StartHeliWatch):
--   * Box-defence mode (`context.boxes ~= nil`): guards defence boxes with a
--     leash (`leashMargin`, default 6) and returns to pad when clear.
--   * Hunt/retreat mode (`context.boxes == nil`): CA.TrackHeli registers a
--     low-HP retreat handler (below 25% HP -> return to pad) and CA.HeliGuard
--     resumes IdleHunt once repaired to 90% HP while `base.defending` is true.
--
-- State lives on `base.heliState = { units = {}, cooldownUntil = {},
-- handled = {}, retreating = {} }`.

local function HeliDistanceSq(a, b)
	local dx, dy = a.X - b.X, a.Y - b.Y
	return dx * dx + dy * dy
end

local function HeliCountsAsEnemy(actor)
	return actor.HasProperty("AttackMove") or actor.HasProperty("Land")
		or actor.HasProperty("StartBuildingRepairs")
end

local function HeliBoxIndexAt(boxes, location)
	for index, box in ipairs(boxes or {}) do
		if location.X >= box.minX and location.X <= box.maxX
			and location.Y >= box.minY and location.Y <= box.maxY then
			return index
		end
	end
	return nil
end

local function HeliLivePads(base, context)
	local pads = {}
	if context.pads ~= nil then
		for _, pad in ipairs(context.pads) do
			if CA.IsAliveAndInWorld(pad) then pads[#pads + 1] = pad end
		end
		return pads
	end
	local radius = context.radius
	for _, pad in ipairs(base.player.GetActorsByType(context.padKind or "hpad")) do
		if CA.IsAliveAndInWorld(pad) and (radius == nil or CA.IsLocal(base, pad, radius)) then
			pads[#pads + 1] = pad
		end
	end
	return pads
end

local function HeliNearestPad(pads, actor)
	local best, bestDistance = nil, nil
	if actor == nil or not actor.HasProperty("Location") then return nil end
	for _, pad in ipairs(pads) do
		if pad.HasProperty("Location") then
			local distance = HeliDistanceSq(actor.Location, pad.Location)
			if bestDistance == nil or distance < bestDistance then
				best, bestDistance = pad, distance
			end
		end
	end
	return best
end

local function HeliEnsureState(base)
	base.heliState = base.heliState or { units = {}, cooldownUntil = {}, handled = {}, retreating = {} }
	base.heliState.handled = base.heliState.handled or {}
	base.heliState.retreating = base.heliState.retreating or {}
	return base.heliState
end

local function HeliUpdateState(base, context)
	local state = HeliEnsureState(base)
	local heliKind = context.heliKind or "heli"
	local now = DateTime.GameTime
	local pads = HeliLivePads(base, context)

	for key, entry in pairs(state.units) do
		if not CA.IsAliveAndInWorld(entry.actor) then
			if entry.pad ~= nil then
				state.cooldownUntil[entry.pad.ActorID] =
					now + DateTime.Seconds(context.lossCooldown or 120)
			end
			state.units[key] = nil
		elseif entry.pad == nil or not CA.IsAliveAndInWorld(entry.pad) then
			entry.pad = HeliNearestPad(pads, entry.actor)
		end
	end

	for key, actor in pairs(state.handled) do
		if not CA.IsAliveAndInWorld(actor) then state.handled[key] = nil end
	end
	for key, actor in pairs(state.retreating) do
		if not CA.IsAliveAndInWorld(actor) then state.retreating[key] = nil end
	end

	for _, heli in ipairs(base.player.GetActorsByType(heliKind)) do
		if CA.IsAliveAndInWorld(heli) then
			local key = heli.ActorID
			if state.units[key] == nil then
				state.units[key] = { actor = heli, pad = HeliNearestPad(pads, heli) }
			end
		end
	end
	return state
end

local function HeliContestedBoxes(context)
	local contested = {}
	if context.enemy == nil or context.boxes == nil then return contested end
	for _, enemy in ipairs(context.enemy.GetActors()) do
		if CA.IsAliveAndInWorld(enemy) and HeliCountsAsEnemy(enemy) and enemy.HasProperty("Location") then
			local index = HeliBoxIndexAt(context.boxes, enemy.Location)
			if index ~= nil then contested[index] = true end
		end
	end
	return contested
end

---@param base? table
---@param context? table
---@return boolean
function CA.MaintainHelis(base, context)
	if base == nil or base.player == nil or context == nil then return false end
	local state = HeliUpdateState(base, context)
	local heliKind = context.heliKind or "heli"
	local pads = HeliLivePads(base, context)
	if #pads == 0 then return false end

	local liveCount = 0
	for _ in pairs(state.units) do liveCount = liveCount + 1 end
	local maxHelis = context.maxHelis or #pads
	if liveCount >= maxHelis then return false end

	if context.prerequisites ~= nil and base.player.HasPrerequisites ~= nil
		and not base.player.HasPrerequisites(context.prerequisites) then
		return false
	end
	if CA.Funds(base.player) < Actor.Cost(heliKind) + (context.reserve or 500) then
		return false
	end

	local contested = HeliContestedBoxes(context)
	local now = DateTime.GameTime
	local loads = {}
	for _, pad in ipairs(pads) do loads[pad] = 0 end
	for _, entry in pairs(state.units) do
		if entry.pad ~= nil and loads[entry.pad] ~= nil then
			loads[entry.pad] = loads[entry.pad] + 1
		end
	end

	local best, bestLoad = nil, nil
	for _, pad in ipairs(pads) do
		local cooldownUntil = state.cooldownUntil[pad.ActorID]
		if cooldownUntil ~= nil and cooldownUntil > now then
			-- pad is resting after a loss
		elseif pad.HasProperty("IsProducing") and pad.IsProducing(heliKind) then
			-- already building one
		elseif context.boxes ~= nil and pad.HasProperty("Location")
			and contested[HeliBoxIndexAt(context.boxes, pad.Location)] then
			-- pad's box is contested: do not feed the kill zone
		else
			local load = loads[pad] or 0
			if bestLoad == nil or load < bestLoad then
				best, bestLoad = pad, load
			end
		end
	end
	if best == nil then return false end
	best.Build({ heliKind })
	return true
end

---@param base? table
---@param heli? actor
---@param context? table
---@param attack? boolean
function CA.TrackHeli(base, heli, context, attack)
	if base == nil or not CA.IsAliveAndInWorld(heli) then return end
	context = context or {}
	local state = HeliEnsureState(base)
	local key = heli.ActorID
	if state.handled[key] == nil then
		state.handled[key] = heli
		Trigger.OnDamaged(heli, function(actor)
			if not CA.IsAliveAndInWorld(actor) then return end
			if not actor.Health or not actor.MaxHealth or actor.Health * 4 > actor.MaxHealth then return end
			if state.retreating[actor.ActorID] then return end
			if #HeliLivePads(base, context) == 0 then return end
			state.retreating[actor.ActorID] = actor
			if actor.HasProperty("Stop") then actor.Stop() end
			if actor.HasProperty("ReturnToBase") then actor.ReturnToBase() end
		end)
	end

	if heli.HasProperty("Stance") then
		heli.Stance = attack and "AttackAnything" or "Defend"
	end
	if base.defending and heli.HasProperty("Stance") then
		heli.Stance = "AttackAnything"
		IdleHunt(heli)
	end
end

---@param base? table
---@param context? table
function CA.HeliGuard(base, context)
	if base == nil or base.player == nil or context == nil then return end
	local state = HeliUpdateState(base, context)
	local pads = HeliLivePads(base, context)

	-- Hunt/retreat mode when no defence boxes are configured.
	if context.boxes == nil then
		local hasPad = #pads > 0
		for key, entry in pairs(state.units) do
			local heli = entry.actor
			if state.retreating[key] then
				if not hasPad or (heli.Health and heli.MaxHealth and heli.Health * 10 >= heli.MaxHealth * 9) then
					state.retreating[key] = nil
					if base.defending and heli.HasProperty("Stance") then
						heli.Stance = "AttackAnything"
						IdleHunt(heli)
					end
				end
			end
		end
		return
	end

	-- Box-defence mode with leash.
	local boxes = context.boxes
	local contested = HeliContestedBoxes(context)
	local released = next(contested) ~= nil
	local margin = context.leashMargin or 6

	local function inExpandedBox(location)
		for _, box in ipairs(boxes) do
			if location.X >= box.minX - margin and location.X <= box.maxX + margin
				and location.Y >= box.minY - margin and location.Y <= box.maxY + margin then
				return true
			end
		end
		return false
	end

	for _, entry in pairs(state.units) do
		local heli = entry.actor
		local pad = entry.pad
		if pad == nil or not CA.IsAliveAndInWorld(pad) then
			pad = HeliNearestPad(pads, heli)
		end
		if released then
			if heli.HasProperty("Stance") then heli.Stance = "AttackAnything" end
			local target, bestDistance = nil, nil
			if heli.HasProperty("Location") then
				for _, enemy in ipairs(context.enemy.GetActors()) do
					if CA.IsAliveAndInWorld(enemy) and HeliCountsAsEnemy(enemy)
						and enemy.HasProperty("Location")
						and HeliBoxIndexAt(boxes, enemy.Location) ~= nil then
						local distance = HeliDistanceSq(heli.Location, enemy.Location)
						if bestDistance == nil or distance < bestDistance then
							target, bestDistance = enemy, distance
						end
					end
				end
			end
			if target ~= nil and heli.HasProperty("AttackMove")
				and heli.HasProperty("Location") and inExpandedBox(heli.Location) then
				heli.AttackMove(target.Location, 2)
			elseif pad ~= nil and heli.HasProperty("ReturnToBase") then
				heli.ReturnToBase(pad)
			end
		else
			if heli.HasProperty("Stop") then heli.Stop() end
			if pad ~= nil and heli.HasProperty("ReturnToBase") then heli.ReturnToBase(pad) end
		end
	end
end

---@param bases table[]
---@param context? table
---@param interval? number
function CA.StartHeliWatch(bases, context, interval)
	interval = interval or 5
	Trigger.AfterDelay(DateTime.Seconds(1), function()
		CA.RepeatingTick(interval, function()
			for _, base in ipairs(bases) do
				CA.HeliGuard(base, context or {})
			end
			return true
		end, context and context.isActive, context and context.isFinished)()
	end)
end

-- ---------------------------------------------------------------- all-out

---@param base? table
---@param target? actor
---@param context? table
function CA.AllOutAttack(base, target, context)
	if base == nil then return end
	base.allOut = true

	local team = CA.GetCombatUnits(base, context)
	base.reserve = {}
	base.produced = {}
	if #team > 0 then
		CA.SendTeam(team, base.player, {}, true, true, context)
	end

	local heliKind = (context and context.heliKind) or "orca"
	for _, heli in ipairs(base.player.GetActorsByType(heliKind)) do
		if CA.IsAliveAndInWorld(heli) then
			CA.TrackHeli(base, heli, context, true)
			if target ~= nil and heli.HasProperty("AttackMove")
				and CA.SameLand(heli.Location, target.Location) then
				heli.AttackMove(target.Location, 2)
			end
			IdleHunt(heli)
		end
	end
end

---@param base? table
---@param target? actor
---@param context? table
function CA.StartBaseDefense(base, target, context)
	if base == nil or base.allOut then return end
	context = context or {}
	local alarmSeconds = context.defenseAlarmSeconds or 30
	base.defending = true
	base.defenseUntil = DateTime.GameTime + DateTime.Seconds(alarmSeconds)
	-- context.allOutIncludeClaimed: the all-out team throws in
	-- claimed units too (team formation state must not leave
	-- the base undefended while everything stands claimed).
	local attackContext = context
	if context.allOutIncludeClaimed then
		attackContext = {}
		for key, value in pairs(context) do attackContext[key] = value end
		attackContext.exclude = nil
	end
	CA.AllOutAttack(base, target, attackContext)

	-- All-out is temporary: after the alarm window new replacements return to
	-- the normal pool/garrison behaviour and Orcas stop being force-released.
	Trigger.AfterDelay(DateTime.Seconds(alarmSeconds), function()
		if context.isFinished ~= nil and context.isFinished() then return end
		base.defending = false
		base.allOut = false
		if context.isActive == nil or context.isActive() then
			-- Survivors were removed from reserve/produced when the all-out
			-- started. Re-seed so a later TakeForAttack can commit them again.
			CA.SeedPool(base, context)
		end
	end)
end

-- Last-harvester response: when refineries stand but no
-- harvester lives, throw the base defence at the nearest enemy ground attacker and repeat
-- while the economy stays harvester-less (StartBaseDefense
-- re-entry is guarded by base.allOut). Missions call this
-- from their economy tick. Returns true when it fired.
---@param base? table
---@param context? table
---@return boolean
function CA.CheckLastHarvesterAllOut(base, context)
	if base == nil or base.player == nil or base.allOut then return false end
	context = context or {}
	local refineryKind = context.refineryKind or base.refineryKind or "proc"
	local harvesterKind = context.harvesterKind or base.harvesterKind or "harv"

	local refineries = {}
	for _, actor in ipairs(base.player.GetActorsByType(refineryKind)) do
		if CA.IsAliveAndInWorld(actor) then refineries[#refineries + 1] = actor end
	end
	if #refineries == 0 then return false end
	for _, actor in ipairs(base.player.GetActorsByType(harvesterKind)) do
		if CA.IsAliveAndInWorld(actor) then return false end
	end
	if context.enemy == nil then return false end

	local target, bestDistance = nil, nil
	for _, unit in ipairs(context.enemy.GetGroundAttackers()) do
		if CA.IsAliveAndInWorld(unit) and unit.HasProperty("Location") then
			for _, refinery in ipairs(refineries) do
				if refinery.HasProperty("Location") then
					local dx = unit.Location.X - refinery.Location.X
					local dy = unit.Location.Y - refinery.Location.Y
					local distance = dx * dx + dy * dy
					if bestDistance == nil or distance < bestDistance then
						target, bestDistance = unit, distance
					end
				end
			end
		end
	end
	if target == nil then return false end
	CA.StartBaseDefense(base, target, context)
	return true
end

-- ---------------------------------------------------------------- unit defence

-- `Defend` does not chase in OpenRA, and CA.DefendAgainst deliberately skips
-- the damaged actor itself. A lone picket (a tank on a bridge, a guard tower
-- post without neighbours) can therefore be outranged forever without ever
-- shooting back. This helper sends the damaged unit at its attacker once.
--
-- Enable per context with `selfDefend = true`; it runs from the damage hook.
---@param unit? actor
---@param attacker? actor
---@param context? table
function CA.SelfDefend(unit, attacker, context)
	if context ~= nil and context.isActive ~= nil and not context.isActive() then return end
	if not CA.IsAliveAndInWorld(unit) or not CA.IsAliveAndInWorld(attacker) then return end
	if not unit.HasProperty("Location") or not unit.HasProperty("AttackMove") then return end
	if not attacker.HasProperty("Location") then return end
	if not canReach(unit, attacker.Location) then return end
	if unit.HasProperty("Stop") then unit.Stop() end
	unit.AttackMove(attacker.Location, 2)
end

-- Convenience context for a unit pool that only needs "shoot back":
-- CA.UnitContext(base, enemy) plus optional overrides.
---@param base? table
---@param enemy? player
---@param overrides? table
---@return table
function CA.UnitContext(base, enemy, overrides)
	local context = {
		enemy = enemy,
		players = { base.player },
		base = base,
		isActive = function() return true end,
		keepAttackers = true,
		repairThreshold = 0.7,
		-- DefendAgainst calls CA.SelfDefend for non-buildings; no onDamage
		-- hook is needed, which avoids issuing the same order twice.
		selfDefend = true,
	}

	for key, value in pairs(overrides or {}) do
		context[key] = value
	end
	return context
end

-- Register a mobile unit for damage response and self-defence. Buildings use
-- CA.RegisterDamageHandler; units need the same handler, and without this a
-- produced or scripted unit never reacts at all.
---@param unit? actor
---@param context? table
function CA.RegisterUnit(unit, context)
	if unit == nil or context == nil then return end
	if not unit.HasProperty("Move") or not isCombatType(unit) then return end
	CA.RegisterDamageHandler(unit, context)
end

-- ---------------------------------------------------------------- capture

-- Engineers are consumed by a capture, so a group of engineers must spread
-- across different buildings. Sending them all to the nearest target leaves
-- the first capture to one engineer and the rest standing with a dead order.
--
-- targets: iterable any (towns, Nod.GetActors()) or an explicit list
---@param unit? actor
---@param enemy? player
---@param context? table
---@return actor[]
function CA.CaptureBuildingsFor(unit, enemy, context)
	local candidates = {}
	for _, actor in ipairs(enemy.GetActors()) do
		-- Only buildings this unit can actually capture: sabotage-only
		-- or otherwise uncapturable buildings must not be assigned,
		-- otherwise engineers re-order Capture on a target the engine
		-- refuses forever and never retarget in bases with mixed
		-- capturable and sabotage-only structures.
		if CA.IsAliveAndInWorld(actor) and actor.HasProperty("Location")
			and actor.HasProperty("StartBuildingRepairs")
			and canReach(unit, actor.Location)
			and (not unit.HasProperty("CanCapture") or unit.CanCapture(actor)) then
			table.insert(candidates, actor)
		end
	end

	table.sort(candidates, function(a, b)
		local da = (a.Location.X - unit.Location.X) ^ 2 + (a.Location.Y - unit.Location.Y) ^ 2
		local db = (b.Location.X - unit.Location.X) ^ 2 + (b.Location.Y - unit.Location.Y) ^ 2
		if da ~= db then return da < db end
		return a.ActorID < b.ActorID
	end)
	return candidates
end

-- Assign engineers to buildings, one claim per engineer. `claims` must be a
-- table shared by the whole drop (mission-owned) so parallel engineers see
-- each other's reservations.
--
-- options: claims, context, retrySeconds, onNoTarget
---@param units actor[]
---@param enemy? player
---@param options? table
function CA.CaptureWithEngineers(units, enemy, options)
	options = options or {}
	local claims = options.claims or {}
	local context = options.context

	local function pick(unit)
		for _, actor in ipairs(CA.CaptureBuildingsFor(unit, enemy, context)) do
			local claim = claims[actor.ActorID]
			if claim == nil or not CA.IsAlive(claim) then
				return actor
			end
		end
		return nil
	end

	local function order(unit)
		if context ~= nil and context.isActive ~= nil and not context.isActive() then return end
		if not CA.IsAlive(unit) then return end

		local target = pick(unit)
		if target == nil then
			if options.onNoTarget ~= nil then options.onNoTarget(unit) end
			return
		end

		local key = target.ActorID
		claims[key] = unit
		unit.Capture(target)

		Trigger.AfterDelay(DateTime.Seconds(options.retrySeconds or 10), function()
			if claims[key] == unit then claims[key] = nil end
			if not CA.IsAlive(unit) or not unit.IsIdle then return end
			if CA.IsAliveAndInWorld(target) and target.Owner == enemy then
				claims[key] = unit
				unit.Capture(target)
				return
			end
			order(unit)
		end)
	end

	for _, unit in ipairs(units or {}) do
		order(unit)
	end
end

-- Send the local garrison at the attacker. CA.StartBaseDefense/AllOutAttack
-- order "Attack Base", which marches the units to the nearest enemy building
-- instead of the thing that is actually shooting. Missions that want a real
-- response use this instead.
--
-- options: alarmSeconds (default 45), releaseOrcas (default true),
--          isFinished
---@param base? table
---@param attacker? actor
---@param context? table
---@param options? table
---@return boolean
function CA.DefendAgainstAttacker(base, attacker, context, options)
	options = options or {}
	if base == nil or base.allOut then return false end
	if not CA.IsAliveAndInWorld(attacker) or not attacker.HasProperty("Location") then return false end

	base.allOut = true
	base.underAttackUntil = DateTime.GameTime + DateTime.Seconds(options.alarmSeconds or 45)

	local team = CA.GetCombatUnits(base, context)
	base.reserve = {}
	base.produced = {}

	if #team > 0 then
		CA.SendTeam(team, base.player, { attacker.Location }, true, false, context)
	end

	if options.releaseOrcas ~= false then
		for _, orca in ipairs(base.player.GetActorsByType("orca")) do
			if CA.IsAliveAndInWorld(orca) and orca.HasProperty("Stance") then
				orca.Stance = "AttackAnything"
				IdleHunt(orca)
			end
		end
	end

	local finished = options.isFinished or function() return false end
	Trigger.AfterDelay(DateTime.Seconds(options.alarmSeconds or 45), function()
		if base == nil then return end
		base.allOut = false
		if not finished() then CA.SeedPool(base, context) end
	end)
	return true
end

-- ---------------------------------------------------------------- defence

-- Register the standard damage response for placed, produced or rebuilt
-- actors. Missions can hook scenario-specific alerting through context.onDamage
-- while the shared helper performs repairs and local defence.
---@param actor? actor
---@param context? table
function CA.RegisterDamageHandler(actor, context)
	-- Location-less actors (the hidden per-player actor in
	-- GetActors() lists) must not carry a damage handler:
	-- box tests in mission onDamage hooks would throw on
	-- .Location access in the engine.
	if actor == nil or context == nil or not actor.HasProperty("Location") then return end
	Trigger.OnDamaged(actor, function(self, attacker, damage)
		-- A captured building keeps its old handler; do not alert the former
		-- owner after ownership changed.
		if not CA.IsOwnedBy(self, context.players) then return end
		if context.onDamage ~= nil then
			context.onDamage(self, attacker, damage)
		end
		CA.DefendAgainst(self, attacker, damage, context)
	end)
end

---@param actor? actor
---@param attacker? actor
---@param damage? integer
---@param context? table
function CA.DefendAgainst(actor, attacker, damage, context)
	if context == nil or (context.isActive and not context.isActive()) then return end
	if not CA.IsAliveAndInWorld(actor) or not actor.HasProperty("Location") or damage == nil or damage <= 0 then return end
	if not CA.IsOwnedBy(actor, context.players) then return end
	if not CA.IsAliveAndInWorld(attacker) or attacker.Owner ~= context.enemy or not attacker.HasProperty("Location") then return end
	if context.exclude ~= nil and context.exclude(actor) then return end

	local building = actor.HasProperty("StartBuildingRepairs")
	if building and actor.Health and actor.MaxHealth
		and actor.Health < actor.MaxHealth * (context.repairThreshold or 0.7) then
		if context.canRepair == nil or context.canRepair(actor) then
			actor.StartBuildingRepairs()
		end
	end

	if building and context.allOutBuildings ~= nil and context.allOutBuildings[actor.Type] then
		CA.StartBaseDefense(context.base, attacker, context)
	end

	if building and context.releaseOrcas and context.base ~= nil then
		for _, orca in ipairs(context.base.player.GetActorsByType("orca")) do
			if CA.IsAliveAndInWorld(orca) and orca.HasProperty("Stance") then
				orca.Stance = "AttackAnything"
				IdleHunt(orca)
			end
		end
	end

	-- A damaged mobile unit shoots back at its attacker (see CA.SelfDefend).
	-- Buildings are handled by the repair/all-out logic above.
	if not building and context.selfDefend then
		CA.SelfDefend(actor, attacker, context)
	end

	-- Optional mission opt-out: units still return fire from their current
	-- position (AutoTarget/Defend), but nearby units are not pulled toward the
	-- attacker. Used by missions where scripted pickets must stay on post.
	if context.noResponse then
		return
	end

	-- Ground units cannot engage an aircraft by walking to its cell. Leave
	-- air attackers to the Orcas and anti-air towers instead of pulling the
	-- garrison underneath them.
	local attackerIsAir = attacker.HasProperty("Land")

	local radius = building and 18 or 10
	if attackerIsAir then
		return
	end

	for _, player in ipairs(context.players or {}) do
		for _, unit in ipairs(player.GetGroundAttackers()) do
			if CA.IsAliveAndInWorld(unit) and unit ~= actor
				and unit.HasProperty("AttackMove") and unit.HasProperty("Location") and unit.Owner == player
				and isCombatType(unit)
				and (context.exclude == nil or not context.exclude(unit))
				and (not context.keepAttackers or not unit.HasProperty("Stance") or unit.Stance ~= "AttackAnything")
				and canReach(unit, attacker.Location) then
				local dx = unit.Location.X - actor.Location.X
				local dy = unit.Location.Y - actor.Location.Y
				if dx * dx + dy * dy <= radius * radius then
					if unit.HasProperty("Stop") then unit.Stop() end
					unit.AttackMove(attacker.Location, 2)
				end
			end
		end
	end
end

-- Idle defenders proactively engage nearby enemies instead of waiting for
-- the first hit. Only units on Defend are considered, so units already on
-- the attack are not pulled back.
---@param context? table
---@param interval? number
function CA.IdleDefense(context, interval)
	if context == nil or context.enemy == nil then return end
	-- Same mission opt-out as DefendAgainst: keep pickets on post instead of
	-- proactively walking toward nearby enemies.
	if context.noResponse then return end
	interval = interval or 3

	local function tick()
		for _, player in ipairs(context.players or {}) do
			for _, unit in ipairs(player.GetGroundAttackers()) do
				if CA.IsAliveAndInWorld(unit) and unit.IsIdle
					and unit.HasProperty("AttackMove") and unit.HasProperty("Location") and unit.HasProperty("Stance")
					and unit.Stance == "Defend"
					and isCombatType(unit)
					and (context.exclude == nil or not context.exclude(unit)) then
					local target = CA.ClosestEnemy(unit, context.enemy, 16, false, context)
					if target ~= nil and canReach(unit, target.Location) then
						if unit.HasProperty("Stop") then unit.Stop() end
						unit.AttackMove(target.Location, 2)
					end
				end
			end
		end
		return true
	end

	CA.RepeatingTick(interval, tick, context.isActive, context.isFinished)()
end

---@param context? table
---@param interval? number
function CA.StartIdleDefense(context, interval)
	Trigger.AfterDelay(DateTime.Seconds(1), function()
		CA.IdleDefense(context, interval)
	end)
end

-- Bring idle home-guard units back once they wandered outside the base radius
-- (for example after chasing an attacker). Only units still tracked in
-- reserve are recalled, so an assault group is never pulled back.
---@param base? table
---@param radius? number
function CA.RecallReserve(base, radius)
	if base == nil or base.player == nil then return end
	local yard = yardCell(base)
	if yard == nil then return end

	CA.PruneReserve(base)
	radius = radius or base.baseRadius or 32
	for _, unit in ipairs(base.reserve) do
		if CA.IsAliveAndInWorld(unit) and unit.HasProperty("Move") and unit.HasProperty("Location")
			and unit.IsIdle then
			local dx, dy = unit.Location.X - yard.X, unit.Location.Y - yard.Y
			if dx * dx + dy * dy > radius * radius then
				unit.Move(CPos.New(yard.X, yard.Y))
			end
		end
	end
end

-- ---------------------------------------------------------------- economy

---@param base? table
---@param config? table
function CA.InitEconomy(base, config)
	config = config or {}
	base.harvesters = {}
	base.harvesterKind = config.harvesterKind or "harv"
	base.refineryKind = config.refineryKind or "proc"
	base.harvesterProductionKind = config.harvesterProductionKind or "weap"
	base.incomeWindow = config.incomeWindow or 120
	base.lastFunds = CA.Funds(base.player)
	base.lastIncomeTime = DateTime.GameTime
	base.incomeSuspect = false
end

---@param base? table
---@param harv? actor
function CA.TrackHarvester(base, harv)
	if base == nil or not CA.IsAliveAndInWorld(harv) or harv.Owner ~= base.player then return end
	if base.harvesterKind ~= nil and harv.Type ~= base.harvesterKind then return end
	base.harvesters = base.harvesters or {}
	local key = harv.ActorID
	if base.harvesters[key] ~= nil then return end
	base.harvesters[key] = harv
	Trigger.OnKilled(harv, function()
		base.harvesters[key] = nil
	end)
end

---@param base? table
function CA.AdoptFreeHarvesters(base)
	if base == nil or base.player == nil then return end
	base.harvesters = base.harvesters or {}
	for _, harv in ipairs(base.player.GetActorsByType(base.harvesterKind or "harv")) do
		if CA.IsAliveAndInWorld(harv) then CA.TrackHarvester(base, harv) end
	end
end

---@param base? table
---@return integer
function CA.LiveHarvesterCount(base)
	local count = 0
	if base == nil or base.harvesters == nil then return 0 end
	for key, harv in pairs(base.harvesters) do
		if CA.IsAliveAndInWorld(harv) and harv.Owner == base.player then
			count = count + 1
		else
			base.harvesters[key] = nil
		end
	end
	return count
end

-- Start a harvester on its mission-specific field first (if configured) and
-- then search. FindResources() itself takes no destination in the engine, so
-- the Move is needed to bias the search; a blocked path falls back to the
-- normal free search.
---@param harv? actor
---@param base? table
---@param config? table
function CA.StartHarvester(harv, base, config)
	if harv == nil or not CA.IsAliveAndInWorld(harv) then return end
	local destination = config ~= nil and config.harvesterDestination or nil
	if destination == nil and base ~= nil then
		destination = base.harvesterDestination
	end
	if destination ~= nil and harv.HasProperty("Move") then
		harv.Move(destination)
	end
	if harv.HasProperty("FindResources") then
		harv.FindResources()
	end
end

---@param base? table
---@param config? table
function CA.RestartIdleHarvesters(base, config)
	if base == nil or base.harvesters == nil then return end
	for key, harv in pairs(base.harvesters) do
		if CA.IsAliveAndInWorld(harv) and harv.Owner == base.player
			and harv.IsIdle and harv.HasProperty("FindResources") then
			CA.StartHarvester(harv, base, config)
		elseif not CA.IsAliveAndInWorld(harv) then
			base.harvesters[key] = nil
		end
	end
end

-- A harvester that was docking or delivering when the last refinery died can
-- stay in a wait loop that never re-targets the rebuilt refinery (the engine
-- keeps the dead refinery as LastReservedHost and the queued FindAndDeliver-
-- Resources/MoveToDock activity is not idle). Stop() and re-issue the search
-- for every tracked collector after a total refinery loss.
---@param base? table
---@param config? table
function CA.RestartHarvesters(base, config)
	if base == nil or base.harvesters == nil then return end
	for key, harv in pairs(base.harvesters) do
		if CA.IsAliveAndInWorld(harv) and harv.Owner == base.player then
			if harv.HasProperty("Stop") then harv.Stop() end
			CA.StartHarvester(harv, base, config)
		else
			base.harvesters[key] = nil
		end
	end
end

-- Shared maintenance pass for the income chain: adopt free harvesters from
-- rebuilt refineries, refresh claims, restart idle collectors and run the
-- watchdog. Returns false when there is no refinery to support harvesters.
---@param base? table
---@param config? table
---@return boolean
function CA.MaintainHarvesters(base, config)
	if base == nil or base.player == nil then return false end
	config = config or {}
	local refineryKind = config.refineryKind or base.refineryKind or "proc"
	local refineryCount = #base.player.GetActorsByType(refineryKind)
	local rebuiltFromZero = base.lastRefineryCount == 0 and refineryCount > 0
	base.lastRefineryCount = refineryCount
	if refineryCount == 0 then
		return false
	end

	CA.AdoptFreeHarvesters(base)
	if rebuiltFromZero then
		CA.RestartHarvesters(base, config)
	end
	CA.RefreshHarvesterClaims(base, config)
	CA.RestartIdleHarvesters(base, config)
	CA.UpdateIncomeWatchdog(base, config)
	return true
end

-- Build one replacement harvester when the local refineries are understaffed.
-- config.canBuild(kind) lets the mission apply its tech prerequisites, and
-- config.harvesterCost/reserve keep the spend in line with the mission.
---@param base? table
---@param config? table
---@return boolean
function CA.ReplaceHarvester(base, config)
	if base == nil or base.player == nil then return false end
	config = config or {}
	if CA.NeededHarvesters(base, config) <= 0 then return false end

	local factoryKind = config.harvesterProductionKind or base.harvesterProductionKind or "weap"
	local factory = CA.LocalBuilding(base, factoryKind, base.baseRadius)
	if factory == nil then return false end

	local harvKind = config.harvesterKind or base.harvesterKind or "harv"
	if config.canBuild ~= nil and not config.canBuild(harvKind) then return false end
	if factory.HasProperty("IsProducing") and factory.IsProducing(harvKind) then return false end

	local cost = config.harvesterCost or 1100
	if CA.Funds(base.player) < cost + (optionValue(config.reserve) or 0) then return false end

	return CA.QueueUnit(factory, harvKind, base.player)
end

-- Assign each tracked harvester to the nearest local refinery that still has
-- capacity. The claim tables are bookkeeping only; harvesters keep their
-- engine resource-finding behaviour.
---@param base? table
---@param config? table
---@return actor[]
function CA.RefreshHarvesterClaims(base, config)
	config = config or {}
	if base == nil or base.player == nil then return {} end
	local refineryKind = config.refineryKind or base.refineryKind or "proc"
	local harvesterKind = config.harvesterKind or base.harvesterKind or "harv"
	local perRefinery = config.harvestersPerRefinery or 1

	base.refineryClaims = {}
	base.harvesterClaims = {}
	local refineries = {}
	for _, proc in ipairs(base.player.GetActorsByType(refineryKind)) do
		if CA.IsAliveAndInWorld(proc) and CA.IsLocal(base, proc, base.baseRadius) then
			local entry = { actor = proc, harvesters = {} }
			base.refineryClaims[proc.ActorID] = entry
			table.insert(refineries, entry)
		end
	end

	base.harvesters = base.harvesters or {}
	for key, harv in pairs(base.harvesters) do
		if CA.IsAliveAndInWorld(harv) and harv.Owner == base.player and harv.Type == harvesterKind then
			local best, bestDistance
			for _, entry in ipairs(refineries) do
				if #entry.harvesters < perRefinery then
					local dx = harv.Location.X - entry.actor.Location.X
					local dy = harv.Location.Y - entry.actor.Location.Y
					local d = dx * dx + dy * dy
					if bestDistance == nil or d < bestDistance then
						best, bestDistance = entry, d
					end
				end
			end
			-- If every refinery is full, still attach the surplus harvester to
			-- the nearest one for diagnostics; it is not a build target.
			if best == nil then
				for _, entry in ipairs(refineries) do
					local dx = harv.Location.X - entry.actor.Location.X
					local dy = harv.Location.Y - entry.actor.Location.Y
					local d = dx * dx + dy * dy
					if bestDistance == nil or d < bestDistance then
						best, bestDistance = entry, d
					end
				end
			end
			if best ~= nil then
				table.insert(best.harvesters, harv)
				base.harvesterClaims[key] = best.actor.ActorID
			end
		else
			base.harvesters[key] = nil
		end
	end
	return refineries
end

-- Number of additional harvesters needed to staff the local refineries at
-- harvestersPerRefinery each. Returns 0 when no local refinery exists.
---@param base? table
---@param config? table
---@return integer
function CA.NeededHarvesters(base, config)
	config = config or {}
	local refineries = CA.RefreshHarvesterClaims(base, config)
	local perRefinery = config.harvestersPerRefinery or 1
	return math.max(0, #refineries * perRefinery - CA.LiveHarvesterCount(base))
end

-- Coarse, reusable economy state. Healthy means the income chain is staffed
-- and funded; Strained means income exists but is damaged or underfunded;
-- Crisis means the income chain is structurally broken; Liquidation is a
-- crisis without enough cash to rebuild the chain.
---@param base? table
---@param config? table
---@return table
function CA.ClassifyEconomy(base, config)
	config = config or {}
	if base == nil or base.player == nil then
		return {
			state = "Crisis",
			refineries = 0,
			harvesters = 0,
			neededHarvesters = 0,
			funds = 0,
			lowPower = false,
			storageFull = false,
		}
	end

	local refineries = CA.RefreshHarvesterClaims(base, config)
	local perRefinery = config.harvestersPerRefinery or 1
	local harvesters = CA.LiveHarvesterCount(base)
	local needed = math.max(0, #refineries * perRefinery - harvesters)
	local funds = CA.Funds(base.player)
	local lowPower = base.player.PowerState ~= nil and base.player.PowerState ~= "Normal"
	local storageFull = CA.IsStorageFull(base.player)

	local state = "Healthy"
	if #refineries == 0 or harvesters == 0 then
		state = funds < (config.crisisFunds or 500) and "Liquidation" or "Crisis"
	elseif needed > 0 or lowPower or funds < (config.strainedFunds or 1500) or base.incomeSuspect then
		state = "Strained"
	end

	return {
		state = state,
		refineries = #refineries,
		harvesters = harvesters,
		neededHarvesters = needed,
		funds = funds,
		lowPower = lowPower,
		storageFull = storageFull,
	}
end

-- Detect an economy that is not producing income despite live harvesters and
-- refineries. The watchdog only re-tasks idle harvesters; it does not sell or
-- rebuild anything, so it is safe to use as a low-frequency maintenance step.
---@param base? table
---@param config? table
---@return boolean
function CA.UpdateIncomeWatchdog(base, config)
	if base == nil or base.player == nil then return false end
	base.harvesters = base.harvesters or {}
	local funds = CA.Funds(base.player)
	if base.lastFunds == nil then
		base.lastFunds = funds
		base.lastIncomeTime = DateTime.GameTime
	end
	if funds > base.lastFunds then
		base.lastIncomeTime = DateTime.GameTime
		base.incomeSuspect = false
	end
	base.lastFunds = funds

	if CA.IsStorageFull(base.player) then
		base.incomeSuspect = false
		return false
	end
	if CA.LiveHarvesterCount(base) == 0 then
		base.incomeSuspect = false
		return false
	end
	if #base.player.GetActorsByType(base.refineryKind or "proc") == 0 then
		base.incomeSuspect = false
		return false
	end

	local window = base.incomeWindow or 120
	if DateTime.GameTime - (base.lastIncomeTime or 0) > DateTime.Seconds(window) then
		-- Spending can keep the cash total flat even while harvesters are
		-- delivering. Only flag a stalled economy when a harvester is
		-- actually idle; otherwise the watchdog would fight normal
		-- production and rebuild spending.
		local idle = false
		for _, harv in pairs(base.harvesters) do
			if CA.IsAliveAndInWorld(harv) and harv.IsIdle then
				idle = true
				break
			end
		end

		if idle then
			base.incomeSuspect = true
			CA.RestartIdleHarvesters(base, config)
		end
	end
	return base.incomeSuspect
end

---@param player? player
---@return integer
function CA.Funds(player)
	if player == nil then return 0 end
	return (player.Cash or 0) + (player.Resources or 0)
end

---@param player? player
---@param reserved? integer
---@return integer
function CA.AvailableFunds(player, reserved)
	return math.max(0, CA.Funds(player) - (reserved or 0))
end

---@param player? player
---@param amount? integer
---@return boolean
function CA.SpendFunds(player, amount)
	if player == nil or amount <= 0 then return true end
	if CA.Funds(player) < amount then return false end
	local resources = math.min(player.Resources or 0, amount)
	player.Resources = (player.Resources or 0) - resources
	player.Cash = (player.Cash or 0) - (amount - resources)
	return true
end

---@param player? player
---@param amount? integer
function CA.RefundFunds(player, amount)
	if player == nil or amount <= 0 then return end
	-- SpendFunds drains Resources first and falls back to Cash. Refunding to
	-- Cash keeps the full amount even when the resource storage is nearly
	-- full; refunding to Resources could be clamped by ResourceCapacity.
	player.Cash = (player.Cash or 0) + amount
end

---@param player? player
---@return boolean
function CA.IsStorageFull(player)
	if player == nil or (player.ResourceCapacity or 0) <= 0 then return false end
	return (player.Resources or 0) >= player.ResourceCapacity
end

---@param player? player
---@param reserve? integer
---@return boolean
function CA.IsStorageNearlyFull(player, reserve)
	if player == nil or (player.ResourceCapacity or 0) <= 0 then return false end
	return (player.Resources or 0) >= player.ResourceCapacity - (reserve or 500)
end
