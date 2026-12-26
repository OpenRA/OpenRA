--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   as published by the Free Software Foundation, either version 3 of
   the License, or (at your option) any later version. For more
   information, see COPYING.
]]

-- SCB13EC: Nod starts with a single MCV on the northern peninsula. The
-- original `lse2` trigger attached to that MCV loses the mission if it is
-- destroyed. GDI owns three bases: a large northern base, a south-western
-- base with the EYE and helipads, and a small south-eastern outpost whose
-- construction yard is meant to be captured. A second MCV arrives in the
-- west at 20 minutes. The original `yyyy` trigger gives an early MCV when
-- the central GDI outpost HQ is destroyed; `dely` disables that fallback
-- when Nod reaches the western landing area.
--
-- Airstrikes are tied to the northern base's Communications Center
-- (GDINorthHQ): destroying or capturing it stops them permanently. The
-- south-western EYE controls both the Ion Cannon and the western relief
-- force; destroying or capturing it stops both.
--
-- Shared with nod13c-AI.lua: AirstrikeStopped, GDI, GDISouth, GDIWest,
-- HouseEliminated, IonCannonStopped, IsStartingLand, MissionFinished,
-- MultiRefineryEnabled, Nod, SetupAI, WestReinforcementsStopped.

local StartingCashBonus = { easy = 2000, normal = 1000, hard = 0 }
local OutcomeCheckPending = false
local SecondMCVSent = false
local MCVFallbackEnabled = true
local MCVInFlight = false
local MCVResends = 0
local MaxMCVResends = 2

-- Original times, converted from tenths of a minute: the empty GDI
-- transport lands at 0.1 minutes (6 s), the Nod commando and its transport
-- arrive at 0.8 minutes (48 s), the second MCV at 20 minutes (1200 s).
local FirstTransportDelay = 6
local CommandoDelay = 48
local SecondMCVDelay = { easy = 1440, normal = 1200, hard = 1020 }
local MCVRetryDelay = 90

---@type integer
local EliminateGDI
---@type integer
local BuildTemple
---@type integer
local StopAirstrikesObjective
---@type integer
local StopEyeObjective

-- Shared with nod13c-AI.lua.
MissionFinished = false
AirstrikeStopped = false
IonCannonStopped = false
WestReinforcementsStopped = false

-- dely: entering this western strip cancels the early MCV that the
-- destroyed central GDI outpost HQ would otherwise provide.
local DelyCells = {
	CPos.New(3, 30), CPos.New(3, 31), CPos.New(3, 32), CPos.New(3, 33),
	CPos.New(3, 34), CPos.New(3, 35), CPos.New(3, 36), CPos.New(3, 37),
	CPos.New(3, 38), CPos.New(3, 39), CPos.New(3, 40),
}

---@param actor actor
---@return boolean
local function IsLive(actor)
	return actor ~= nil and actor.Owner ~= nil and not actor.IsDead
end

---@param player player
---@return boolean
local function IsGDIPlayer(player)
	return player == GDI or player == GDIWest or player == GDISouth
end

-- Empty aircraft are ignored by All Destr., but passengers still count.
-- Scan transports as well so a loaded helicopter cannot be mistaken for an
-- eliminated house.
---@param player player
---@return boolean
HouseEliminated = function(player)
	if not player.HasNoRequiredUnits() then
		return false
	end

	for _, actorType in ipairs({ "tran", "tran.in", "tran.capture" }) do
		for _, transport in ipairs(player.GetActorsByType(actorType)) do
			if not transport.IsDead and transport.IsInWorld and transport.HasProperty("Passengers") then
				for _, passenger in ipairs(transport.Passengers) do
					if not passenger.IsDead and passenger.Owner == player then
						return false
					end
				end
			end
		end
	end

	return true
end

-- The AI computes the map's land regions. Anything not connected to the
-- starting peninsula counts as the mainland, so a base next to the northern
-- GDI base is recognised just like one in the west.
---@param cell cpos
---@return boolean
local function IsMainland(cell)
	-- The AI script defines IsStartingLand; fall back to a coordinate test
	-- if the mission runs without it.
	if IsStartingLand == nil then return cell.Y >= 25 end
	return not IsStartingLand(cell)
end

---@return boolean
local function MainlandBaseExists()
	for _, kind in ipairs({ "fact", "mcv" }) do
		for _, actor in ipairs(Nod.GetActorsByType(kind)) do
			if IsLive(actor) and actor.HasProperty("Location")
				and IsMainland(actor.Location) then return true end
		end
	end
	return false
end

---@return integer
local function MainlandMCVCount()
	local count = 0
	for _, mcv in ipairs(Nod.GetActorsByType("mcv")) do
		if IsLive(mcv) and mcv.HasProperty("Location")
			and IsMainland(mcv.Location) then count = count + 1 end
	end
	return count
end

---@param messageKey any
local function SendMCV(messageKey)
	MCVInFlight = true
	Trigger.AfterDelay(DateTime.Seconds(30), function() MCVInFlight = false end)
	Reinforcements.Reinforce(Nod, { "mcv" }, { NodMCVEntry.Location, waypoint13.Location }, 15)
	Media.DisplayMessageToPlayer(Nod, UserInterface.GetFluentMessage(messageKey))
	Media.PlaySpeechNotification(Nod, "Reinforce")
end

local function SendSecondMCV()
	if MissionFinished or SecondMCVSent then return end
	SecondMCVSent = true
	SendMCV("mcv-arrived")
end

-- Replace a destroyed reinforcement MCV so the mission cannot become
-- unwinnable, but never flood the map with construction vehicles.
local function EnsureMainlandAccess()
	if MissionFinished then return end
	if SecondMCVSent and not MCVInFlight and not MainlandBaseExists()
		and MainlandMCVCount() == 0 and MCVResends < MaxMCVResends then
		MCVResends = MCVResends + 1
		SendMCV("mcv-lost")
	end
	Trigger.AfterDelay(DateTime.Seconds(MCVRetryDelay), EnsureMainlandAccess)
end

-- chn1: an empty GDI transport lands west of the starting area. It is
-- capturable by an engineer and is the intended way to reach the mainland.
local function SendGDIChinook()
	if MissionFinished then return end
	Reinforcements.ReinforceWithTransport(GDI, "tran.capture", nil,
		{ GDIChinookEntry.Location, waypoint0.Location })
	Media.DisplayMessageToPlayer(Nod, UserInterface.GetFluentMessage("reinforcements-chinook"))
end

-- nchn: a Nod commando and transport helicopter arrive near the church.
local function SendNodCommando()
	if MissionFinished then return end
	Reinforcements.ReinforceWithTransport(Nod, "tran", { "rmbo" },
		{ NodChinookEntry.Location, waypoint1.Location })
	Media.DisplayMessageToPlayer(Nod, UserInterface.GetFluentMessage("commando-arrived"))
end

-- delx: the northern base's Communications Center feeds the A10 strikes.
-- Destroying or capturing it stops them for the rest of the mission.
local function StopAirstrikes()
	if AirstrikeStopped then return end
	AirstrikeStopped = true
	Media.DisplayMessageToPlayer(Nod, UserInterface.GetFluentMessage("airstrikes-stopped"))
	Nod.MarkCompletedObjective(StopAirstrikesObjective)
end

-- delz + west relief relay: the south-western EYE controls both the Ion
-- Cannon and the western base's relief force. Losing it stops both for good.
local function StopEyePowers()
	if IonCannonStopped and WestReinforcementsStopped then return end
	IonCannonStopped = true
	WestReinforcementsStopped = true
	Media.DisplayMessageToPlayer(Nod, UserInterface.GetFluentMessage("ion-cannon-offline"))
	Nod.MarkCompletedObjective(StopEyeObjective)
end

WorldLoaded = function()
	Nod = Player.GetPlayer("Nod")
	GDI = Player.GetPlayer("GDI")
	GDIWest = Player.GetPlayer("GDIWest")
	GDISouth = Player.GetPlayer("GDISouth")

	Camera.Position = DefaultCameraPosition.CenterPosition
	InitObjectives(Nod)
	EliminateGDI = AddPrimaryObjective(Nod, "eliminate-gdi-forces")
	BuildTemple = AddSecondaryObjective(Nod, "build-temple")
	StopAirstrikesObjective = AddSecondaryObjective(Nod, "destroy-gdi-communications-center")
	StopEyeObjective = AddSecondaryObjective(Nod, "destroy-gdi-advanced-communications-center")
	Nod.Cash = Nod.Cash + StartingCashBonus[Difficulty or "normal"]

	-- lse2: the starting MCV is the only construction vehicle. Losing it
	-- before it can deploy ends the mission. This is a failure condition,
	-- not a secondary objective.
	if IsLive(NodStartMCV) then
		Trigger.OnKilled(NodStartMCV, function()
			if MissionFinished then return end
			MissionFinished = true
			Nod.MarkFailedObjective(EliminateGDI)
		end)
	end

	-- yyyy: destroying or capturing the central GDI outpost HQ (22,26) grants
	-- an early MCV, unless Nod has already entered the western landing area
	-- (dely). The original attaches the trigger to this HQ, not to the
	-- northern base's HQ.
	if IsLive(GDIHQ) then
		Trigger.OnKilled(GDIHQ, function()
			if MCVFallbackEnabled and IsGDIPlayer(GDIHQ.Owner) then
				SendSecondMCV()
				Media.DisplayMessageToPlayer(Nod, UserInterface.GetFluentMessage("gdi-hq-destroyed"))
			end
		end)
		Trigger.OnCapture(GDIHQ, function(_, _, oldOwner, newOwner)
			if MCVFallbackEnabled and IsGDIPlayer(oldOwner) and not IsGDIPlayer(newOwner) then
				SendSecondMCV()
				Media.DisplayMessageToPlayer(Nod, UserInterface.GetFluentMessage("gdi-hq-destroyed"))
			end
		end)
	end

	Trigger.OnEnteredFootprint(DelyCells, function(actor, id)
		if actor.Owner ~= Nod then return end
		MCVFallbackEnabled = false
		Trigger.RemoveFootprintTrigger(id)
	end)

	-- delx: the northern base's Communications Center is the airstrike
	-- source. Destroying or capturing it stops the A10 strikes for good.
	if IsLive(GDINorthHQ) then
		Trigger.OnKilled(GDINorthHQ, StopAirstrikes)
		Trigger.OnCapture(GDINorthHQ, function(_, _, oldOwner, newOwner)
			if IsGDIPlayer(oldOwner) and not IsGDIPlayer(newOwner) then StopAirstrikes() end
		end)
	end

	-- delz + relief relay: the south-western EYE controls the Ion Cannon and
	-- the western relief force. Destroying or capturing it stops both.
	if IsLive(GDIEYE) then
		Trigger.OnKilled(GDIEYE, StopEyePowers)
		Trigger.OnCapture(GDIEYE, function(_, _, oldOwner, newOwner)
			if IsGDIPlayer(oldOwner) and not IsGDIPlayer(newOwner) then StopEyePowers() end
		end)
	end

	-- The original church spawns a money crate when demolished. The crate
	-- itself is created by the CHURCH SpawnActorOnDeath rules.
	if IsLive(Church) then
		Trigger.OnKilled(Church, function()
			Media.DisplayMessageToPlayer(Nod, UserInterface.GetFluentMessage("church-destroyed"))
		end)
	end

	Trigger.AfterDelay(DateTime.Seconds(FirstTransportDelay), SendGDIChinook)
	Trigger.AfterDelay(DateTime.Seconds(CommandoDelay), SendNodCommando)
	Trigger.AfterDelay(DateTime.Seconds(SecondMCVDelay[Difficulty or "normal"]), SendSecondMCV)
	Trigger.AfterDelay(DateTime.Seconds(120), EnsureMainlandAccess)

	-- Mission-specific only (not part of the generic economy spec): the
	-- northern base is meant to be the economic heart of the GDI defence and
	-- maintains two refineries with two harvesters each.
	MultiRefineryEnabled = MultiRefineryEnabled ~= false

	SetupAI()
end

local function CheckOutcome()
	OutcomeCheckPending = false
	if MissionFinished then
		return
	end

	if DateTime.GameTime > DateTime.Seconds(2) and HouseEliminated(Nod) then
		MissionFinished = true
		Nod.MarkFailedObjective(EliminateGDI)
	elseif HouseEliminated(GDI) and HouseEliminated(GDIWest) and HouseEliminated(GDISouth) then
		MissionFinished = true
		Nod.MarkCompletedObjective(EliminateGDI)
	end
end

Tick = function()
	if MissionFinished or DateTime.GameTime % DateTime.Seconds(1) ~= 0 then
		return
	end

	-- Cargo is removed from its transport before it is added back to the world
	-- at frame end. Confirm elimination on the next tick to avoid a false result.
	if not OutcomeCheckPending and ((DateTime.GameTime > DateTime.Seconds(2) and HouseEliminated(Nod))
		or (HouseEliminated(GDI) and HouseEliminated(GDIWest) and HouseEliminated(GDISouth))) then
		OutcomeCheckPending = true
		Trigger.AfterDelay(1, CheckOutcome)
	end

	if not Nod.IsObjectiveCompleted(BuildTemple) and #Nod.GetActorsByType("tmpl") > 0 then
		Nod.MarkCompletedObjective(BuildTemple)
	end
end
