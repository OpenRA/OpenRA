--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   as published by the Free Software Foundation, either version 3 of
   the License, or (at your option) any later version. For more
   information, see COPYING.
]]

-- GDI Covert Op "Infiltrated!" (SCG36EA.INI, Scenario 36). Nod has
-- taken over the GDI base in Eastern Sudan: the human GDI player
-- starts with a surviving partial base in the south-west (WEAP, PYLE,
-- FACT, PROC, HQ, 2x GTWR, 2x NUK2, JEEP, MTNK, HARV, 2x E1, E2),
-- while Nod holds the complete north-east base (HAND, AFLD, FACT,
-- 2x PROC, 2x SILO, 2x HPAD, 4x SAM, 4x NUK2, 4x GUN) plus the
-- infiltrators already inside the GDI base (placed BadGuy E6,
-- E4, APC -- halved by playtest fix 2026-12-21, originally
-- E6 x3/E4 x2/APC x2/LTNK x3 in the south; see
-- infiltrated-AI.lua). Credits are
-- deliberately lopsided in Nod's
-- favour, as in the original (GoodGuy 40 -> 4000, BadGuy 120 ->
-- 12000, on every difficulty). Full economy/production/AI lives in
-- infiltrated-AI.lua.
--
-- Original time unit is 6 s per Time step (HouseClass::AI,
-- TriggerTime = TICKS_PER_MINUTE/10). [Triggers] mapping:
--   airs    Destroyed, Persist=1 on the four SAMs -> Airstrike
--           granted once all four are destroyed + secondary done.
--   ptrl    Time 70   Create Team patrol at 420 s (STNK x4,
--           Move 6->7->8->9->10, Loop) in infiltrated-AI.lua.
--   flme    Time 0    Create Team flame at once (FTNK x1,
--           Move 18->19, Loop).
--   stlh    Time 20   Create Team stlth at 120 s (STNK x2,
--           Attack Base).
--   eng1    Time 0    Create Team eng1 at once (E6 x3, Attack
--   Base; partial start with the placed Guard engineer, who
--           captures GDI buildings at once -- see the -AI
--           capture branch; produced engineers join)
--   eng2    Time 20   Create Team eng2 at 120 s (E6 x1, Attack
--           Base; produced engineer, trigger fires once).
--   prod    Time 1    Nod production from 6 s (in infiltrated-AI.lua).
--   auto    Time 40   Autocreate teams from 240 s (auto1/2/3/5/6,
--           Auto7, auto8/9/10 with their original MaxAllowed
--           1/1/1/1/2/3/3/2/2, in infiltrated-AI.lua).
--   WIN     All Destr. BadGuy (Tick check, STNK counts via
--           rules.yaml MustBeDestroyed).
--   LOSE    All Destr. GoodGuy with the 30 s EndCountDown.
-- No CellTriggers, no hunt trigger and no Chinook drop exist in
-- the original. Defence follows the other covert ops
-- (bad-neighborhood/twist-of-fate): pickets on Defend, local
-- campaign-ai response to damage, alert-gated proactive idle
-- defence, Apache upkeep at the helipads -- and no all-out
-- attack on core damage or last-harvester loss (port round 5,
-- in the-AI).
--
-- Shared with infiltrated-AI.lua: MissionFinished, StartNodAI,
-- StartNodProduction, ActivateNodAutocreate, StartNodTeam.

MissionFinished = false

local AI = CampaignAI

-- airs: the four SAM sites tagged "airs": (57,15), (46,15),
-- (46,3) and (45,8), named sam1-sam4 in map.yaml.
local AirsSams = { sam1, sam2, sam3, sam4 }

local GDI
local Nod
local EliminateNod
local DestroySams
local AirstrikeGranted = false

---@param tenths any
local function TriggerTime(tenths)
	return DateTime.Seconds(tenths * 6)
end

---@param actor actor
local function SetDefendStance(actor)
	if actor ~= nil and AI.IsAliveAndInWorld(actor) and actor.HasProperty("Stance") then
		actor.Stance = "Defend"
	end
end

local function SetupInitialStances()
	-- Covert-ops Area Guard semantics (bad-neighborhood/twist):
	-- pickets hold their posts on Defend -- they return fire on
	-- enemies in weapon range and answer local attacks, but the
	-- alert-gated IdleDefense in infiltrated-AI.lua keeps them
	-- from proactively walking off toward distant enemies until
	-- the house is alerted by first damage. Team-recruited
	-- members switch to their route stances when their team
	-- starts (in the-AI).
	Utils.Do(Nod.GetGroundAttackers(), SetDefendStance)
end

local function CheckObjectives()
	if MissionFinished then return end

	if Nod.HasNoRequiredUnits() then
		MissionFinished = true
		GDI.MarkCompletedObjective(EliminateNod)
		return
	end

	-- HouseClass::EndCountDown is 30 s.
	if DateTime.GameTime > DateTime.Seconds(30) and GDI.HasNoRequiredUnits() then
		MissionFinished = true
		GDI.MarkFailedObjective(EliminateNod)
	end
end

WorldLoaded = function()
	GDI = Player.GetPlayer("GDI")
	Nod = Player.GetPlayer("Nod")

	-- Original [GoodGuy] credits: 40 * 100 (every difficulty; the
	-- Nod bot start cash is set in infiltrated-AI.lua).
	GDI.Cash = 4000

	Camera.Position = Map.CenterOfCell(DefaultCameraPosition.Location)

	InitObjectives(GDI)
	EliminateNod = AddPrimaryObjective(GDI, "eliminate-nod")
	DestroySams = AddSecondaryObjective(GDI, "destroy-sams")

	StartNodAI(GDI, Nod)
	SetupInitialStances()

	-- Easy bonus (HANDOFF difficulty matrix): two extra infantry
	-- on cells of the starting GDI infantry (E1 at (12,55) and E2
	-- at (12,54)); the free subcells of those cells keep the
	-- placement collision-free. Normal/Hard get no extra units.
	if Difficulty == "easy" then
		local easyE2 = Actor.Create("e2", true, {
			Owner = GDI,
			Location = CPos.New(12, 55),
			Facing = Angle.New(0),
		})
		local easyE1 = Actor.Create("e1", true, {
			Owner = GDI,
			Location = CPos.New(12, 54),
			Facing = Angle.New(0),
		})
		-- Actor.Create adds to the world at frame end; set the
		-- (human-default) stance explicitly on the next tick.
		Trigger.AfterDelay(0, function()
			for _, actor in ipairs({ easyE2, easyE1 }) do
				if actor ~= nil and not actor.IsDead
					and actor.HasProperty("Stance") then
					actor.Stance = "Defend"
				end
			end
		end)
	end

	-- prod: Time 1 -> 6 s.
	Trigger.AfterDelay(TriggerTime(1), StartNodProduction)

	-- flme/eng1: Time 0 -> Create Team at once.
	StartNodTeam("flame")
	StartNodTeam("eng1")

	-- stlh/eng2: Time 20 -> 120 s.
	Trigger.AfterDelay(TriggerTime(20), function()
		if MissionFinished then return end
		StartNodTeam("stlth")
		StartNodTeam("eng2")
	end)

	-- ptrl: Time 70 -> 420 s.
	Trigger.AfterDelay(TriggerTime(70), function()
		if MissionFinished then return end
		StartNodTeam("patrol")
	end)

	-- auto: Time 40 -> autocreate from 240 s (6 s TeamTime tick in AI).
	Trigger.AfterDelay(TriggerTime(40), ActivateNodAutocreate)

	-- airs: all four tagged SAMs destroyed -> secondary objective
	-- and the (single) airstrike grant.
	Trigger.OnAllKilled(AirsSams, function()
		if MissionFinished or AirstrikeGranted then return end
		AirstrikeGranted = true
		GDI.MarkCompletedObjective(DestroySams)
		Actor.Create("airstrike.proxy", true, { Owner = GDI })
	end)
end

Tick = function()
	CheckObjectives()
end
