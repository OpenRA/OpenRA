--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   as published by the Free Software Foundation, either version 3 of
   the License, or (at your option) any later version. For more
   information, see COPYING.
]]

-- GDI Covert Op "Hell's Fury" (SCG23EA.INI, Scenario 73). The GDI
-- player starts with infantry only in the south (4x E1, 8x E2,
-- 4x E3 around x8-29, y56-58) and 0 credits; Nod holds the north
-- base (FACT, PROC, 5x OBLI, 6x SAM, 10x NUK2, 4x GUN, 2x FTNK,
-- HARV -- no HAND/AFLD/HPAD placed, those are [Base] build sites)
-- plus the south-east outpost (HAND, HQ, 2x SAM untagged, 4x GUN,
-- NUK2, 3x E1 -- playtest fix round 1 (2026-12-21) reduced
-- the outpost rifles to one third; the south HAND builds
-- nothing). Two money crates on the south edge are the only
-- starting cash. The full economy/production/AI lives in
-- hells-fury-AI.lua.
--
-- Original time unit is 6 s per Time step (HouseClass::AI,
-- TriggerTime = TICKS_PER_MINUTE/10). [Triggers] mapping:
--   airs    Destroyed, Persist=1 on the ten SAMs tagged "arst"
--           (sam1-sam10 in map.yaml) -> Airstrike granted once all
--           ten are destroyed + secondary objective done.
--   win     All Destr. BadGuy (Tick check, STNK counts via
--           rules.yaml MustBeDestroyed).
--   lose    All Destr. GoodGuy with the 30 s EndCountDown.
--   tpl2    Time 400, Nuclear Missile, Persist=2 -> temple nuke
--           every 2400 s, only while a live TMPL stands (in the
--           AI file; fires into the void before the Temple is
--           built, as in TD without a Temple).
--   scot    Time 60, Create Team scout, Persist=2 -> every 360 s.
--   sct2    Time 80, Create Team scout2, Persist=2 -> every 480 s.
--   xxxx    Time 4, Create Team inf, Persist=2 -> every 24 s until
--           desx destroys it (south NUK2 destroyed).
--   desx    Destroyed on NUK2 (40,55) -> Dstry Trig 'XXXX'.
--   hand    Attacked on HAND (35,54) -> Create Team hand once.
--   flme    Time 0 -> Create Team flame at once (the two placed
--           Guard FTNKs, Guard step loops).
--   dzne    Time 100 -> DZ flare at waypoint 25 at 600 s (gdi09).
--   chin    Built It, parameter 9 = HPAD (TD StructType 9 =
--           HELIPAD; 6 = FACT and 10 = SAM are the calibrated
--           neighbours from cloak-and-dagger/nod05 -- see the
--           mission review) -> TRAN reinforcement, Move to
--           waypoint 15. Polled once a second (nod05 pattern).
--   prod    Player Enters (GoodGuy, celltrigger prod): the
--           player's production gate opens. No production lock
--           is needed in rules.yaml: the player owns no
--           production building until the MCV arrives, and the
--           MCV cells lie east of the prod cells, so every
--           ground approach crosses the gate first (see review).
--   auto    Player Enters (celltrigger auto) -> Nod autocreate
--           teams active from then on (gdi15b pattern).
--   mcv     Player Enters (celltrigger mcv) -> Reinforce team
--           mcv (MTNK x2, JEEP, MCV) moving to waypoint 18.
--   civ1    Player Enters (celltrigger civ1) -> the placed
--           DELPHI moves to waypoint 1 (team civ1).
-- Nod production runs from 6 s (port convention: SCG23EA has no
-- BadGuy production trigger; TD's computer house builds from the
-- start -- gdicov2 pattern). Defence follows the other covert
-- ops (bad-neighborhood/twist-of-fate): pickets on Defend, local
-- campaign-ai response, alert-gated idle defence box-gated to
-- the north base, Apache upkeep once a helipad stands, and no
-- all-out attack (see hells-fury-AI.lua).
--
-- Shared with hells-fury-AI.lua: MissionFinished, StartNodAI,
-- StartNodProduction, ActivateNodAutocreate, StartNodTeam,
-- TempleBuilt.

MissionFinished = false

local AI = CampaignAI

-- airs: the ten SAM sites tagged "arst" in the INI, named
-- sam1-sam10 in map.yaml.
local AirsSams = { sam1, sam2, sam3, sam4, sam5, sam6, sam7, sam8, sam9, sam10 }

local GDI
local Nod
local EliminateNod
local DestroySams
local DestroyTemple
local AirstrikeGranted = false
local TempleObjectiveActive = false
local TempleObjectiveDone = false
local PlayerProductionOpen = false
local ChinDone = false
local XxxxCancelled = false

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
	-- pickets hold their posts on Defend; the alert-gated
	-- IdleDefense in hells-fury-AI.lua keeps them from walking
	-- off toward distant enemies until the north base is
	-- alerted by first damage inside its box.
	Utils.Do(Nod.GetGroundAttackers(), SetDefendStance)
end

-- CellTrigger footprints decoded from [CellTriggers]
-- (cell = y*64 + x), grouped by row as in the INI.
---@param rows table
---@return cpos
local function CellsFromRows(rows)
	local cells = {}
	for _, row in ipairs(rows) do
		for x = row[1], row[2] do
			cells[#cells + 1] = CPos.New(x, row[3])
		end
	end
	return cells
end

-- mcv: y52-53 x36-39, y54-55 x37-39, y56-61 x37-38.
local McvCells = CellsFromRows({
	{ 36, 39, 52 }, { 36, 39, 53 }, { 37, 39, 54 }, { 37, 39, 55 },
	{ 37, 38, 56 }, { 37, 38, 57 }, { 37, 38, 58 }, { 37, 38, 59 },
	{ 37, 38, 60 }, { 37, 38, 61 },
})
-- prod: y54-55 x32, y56-59 x32-33, y60-61 x32.
local ProdCells = CellsFromRows({
	{ 32, 32, 54 }, { 32, 32, 55 }, { 32, 33, 56 }, { 32, 33, 57 },
	{ 32, 33, 58 }, { 32, 33, 59 }, { 32, 32, 60 }, { 32, 32, 61 },
})
-- auto: y47-48 x32-43, y49-51 x32-33 and x42-43.
local AutoCells = CellsFromRows({
	{ 32, 43, 47 }, { 32, 43, 48 },
	{ 32, 33, 49 }, { 42, 43, 49 }, { 32, 33, 50 }, { 42, 43, 50 },
	{ 32, 33, 51 }, { 42, 43, 51 },
})
-- civ1: y1 x23-38, y2 x28-31.
local Civ1Cells = CellsFromRows({
	{ 23, 38, 1 }, { 28, 31, 2 },
})

---@param cells cpos
---@param callback any
local function OnFirstEntry(cells, callback)
	AI.OnFirstEntry(cells, GDI, callback, {
		isFinished = function() return MissionFinished end,
	})
end

local function SendMcvTeam()
	if MissionFinished then return end
	Media.PlaySpeechNotification(GDI, "Reinforce")
	-- Team mcv (MTNK x2, JEEP, MCV; Move to waypoint 18 (23,57)).
	-- TD spawns the convoy at the house edge (Edge=South) below
	-- its move target -- by the player's starting infantry in
	-- the south-west, as in the original game (reporter round
	-- 5: the round-2 south-east entry at (48,61) east of the
	-- fence was wrong; the original convoy comes from about
	-- where your own units start). The entry cell (23,61) is
	-- verified free (map.bin tile 255, no actor); the convoy
	-- drives north to WP18 (23,57) and is then the player's.
	Reinforcements.Reinforce(GDI, { "mtnk", "mtnk", "jeep", "mcv" },
		{ CPos.New(23, 61), waypoint18.Location }, 10, function()
			Media.PlaySpeechNotification(GDI, "Reinforce")
		end)
end

local function SendChinTran()
	if MissionFinished then return end
	Media.PlaySpeechNotification(GDI, "Reinforce")
	-- Team chin (TRAN, Move to waypoint 15 (23,59)): an empty
	-- Chinook flies in from the south edge and LANDS at WP15,
	-- staying there parked (gdi09 empty-transport pattern). An
	-- exit path would make it a touch-and-go -- land, unload
	-- nothing and immediately leave (playtest round 4). The
	-- rules.yaml TRAN override keeps it out of the
	-- all-destroyed accounting either way.
	Reinforcements.ReinforceWithTransport(GDI, "tran", nil,
		{ CPos.New(23, 61), waypoint15.Location })
end

-- Called from hells-fury-AI.lua when the AI completes a TMPL at
-- the [Base] temple site: the destroy-temple secondary objective
-- appears once the Temple exists.
function TempleBuilt()
	if MissionFinished or TempleObjectiveActive or TempleObjectiveDone then return end
	DestroyTemple = AddSecondaryObjective(GDI, "destroy-temple")
	TempleObjectiveActive = true
end

local function CheckObjectives()
	if MissionFinished then return end

	if Nod.HasNoRequiredUnits() then
		MissionFinished = true
		if TempleObjectiveActive and not TempleObjectiveDone then
			GDI.MarkCompletedObjective(DestroyTemple)
			TempleObjectiveDone = true
		end
		GDI.MarkCompletedObjective(EliminateNod)
		return
	end

	-- HouseClass::EndCountDown is 30 s.
	if DateTime.GameTime > DateTime.Seconds(30) and GDI.HasNoRequiredUnits() then
		MissionFinished = true
		GDI.MarkFailedObjective(EliminateNod)
	end

	-- chin: Built It 9 (HPAD) -- the player has just built (or
	-- otherwise acquired) a helipad. Polled once a second like
	-- nod05's SAM check. The prod gate must be open first (the
	-- MCV convoy cannot arrive before it in practice).
	if not ChinDone and PlayerProductionOpen and DateTime.GameTime >= DateTime.Seconds(1) then
		for _, pad in ipairs(GDI.GetActorsByType("hpad")) do
			if AI.IsAliveAndInWorld(pad) then
				ChinDone = true
				SendChinTran()
				break
			end
		end
	end
end

---@param teamName string
---@param intervalSeconds any
---@param isCancelled function
local function ScheduleRepeatingTeam(teamName, intervalSeconds, isCancelled)
	local function schedule()
		Trigger.AfterDelay(DateTime.Seconds(intervalSeconds), function()
			if MissionFinished then return end
			if isCancelled ~= nil and isCancelled() then return end
			StartNodTeam(teamName)
			if not MissionFinished and (isCancelled == nil or not isCancelled()) then
				schedule()
			end
		end)
	end
	schedule()
end

WorldLoaded = function()
	GDI = Player.GetPlayer("GDI")
	Nod = Player.GetPlayer("Nod")

	-- Original [GoodGuy] credits: 0 (every difficulty; the two
	-- south-edge money crates are the only starting cash, and
	-- the Nod bot start cash is set in hells-fury-AI.lua).
	GDI.Cash = 0

	Camera.Position = Map.CenterOfCell(DefaultCameraPosition.Location)

	InitObjectives(GDI)
	EliminateNod = AddPrimaryObjective(GDI, "eliminate-nod")
	DestroySams = AddSecondaryObjective(GDI, "destroy-sams")
	StartNodAI(GDI, Nod)
	SetupInitialStances()

	-- Easy bonus (difficulty matrix): two extra infantry on
	-- cells of the starting GDI infantry -- an E1 at (17,57)
	-- (the E1 pair's cell) and an E2 at (17,56) (the E2 pair's
	-- cell); the free subcells of those cells keep the
	-- placement collision-free. Normal/Hard get no extra units.
	if Difficulty == "easy" then
		local easyE1 = Actor.Create("e1", true, {
			Owner = GDI,
			Location = CPos.New(17, 57),
			Facing = Angle.New(0),
		})
		local easyE2 = Actor.Create("e2", true, {
			Owner = GDI,
			Location = CPos.New(17, 56),
			Facing = Angle.New(0),
		})
		Trigger.AfterDelay(0, function()
			for _, actor in ipairs({ easyE1, easyE2 }) do
				if actor ~= nil and not actor.IsDead
					and actor.HasProperty("Stance") then
					actor.Stance = "Defend"
				end
			end
		end)
	end

	-- Nod production from 6 s (no BadGuy production trigger in
	-- the INI; TD computer-house behaviour, gdicov2 pattern).
	Trigger.AfterDelay(TriggerTime(1), StartNodProduction)

	-- flme: Time 0 -> flame team at once (the placed FTNK pair).
	StartNodTeam("flame")

	-- xxxx: Time 4, Persist=2 -> inf team every 24 s until desx.
	ScheduleRepeatingTeam("inf", 24, function() return XxxxCancelled end)

	-- scot/sct2: Time 60/80, Persist=2 -> scout teams every
	-- 360 s / 480 s.
	ScheduleRepeatingTeam("scout", 360, nil)
	ScheduleRepeatingTeam("scout2", 480, nil)

	-- dzne: Time 100 -> drop-zone flare at waypoint 25 (the
	-- DefaultFlareLocation) at 600 s (gdi09 pattern).
	Trigger.AfterDelay(TriggerTime(100), function()
		if MissionFinished then return end
		Actor.Create("flare", true, { Owner = GDI, Location = DefaultFlareLocation.Location })
	end)

	-- desx: the tagged south NUK2 (40,55) destroyed -> the xxxx
	-- trigger is destroyed (Dstry Trig 'XXXX').
	Trigger.OnKilled(southNuke, function()
		if MissionFinished then return end
		XxxxCancelled = true
	end)

	-- hand: Attacked on the tagged south HAND (35,54) -> Create
	-- Team hand once, on first damage of any kind.
	local handFired = false
	Trigger.OnDamaged(southHand, function(self, _, damage)
		if MissionFinished or handFired then return end
		if damage == nil or damage <= 0 then return end
		if self == nil or self.IsDead then return end
		handFired = true
		StartNodTeam("hand")
	end)

	-- prod: Player Enters -> the player's production gate opens
	-- (see the header: no rules lock needed, the MCV cells lie
	-- east of these cells).
	OnFirstEntry(ProdCells, function()
		PlayerProductionOpen = true
	end)

	-- auto: Player Enters -> Nod autocreate teams from the first
	-- GDI entry into the middle band (gdi15b pattern).
	OnFirstEntry(AutoCells, ActivateNodAutocreate)

	-- mcv: Player Enters -> the MCV convoy reinforcement.
	OnFirstEntry(McvCells, SendMcvTeam)

	-- civ1: Player Enters -> the placed DELPHI (team civ1) moves
	-- to waypoint 1 (39,1).
	OnFirstEntry(Civ1Cells, function()
		if MissionFinished then return end
		if delphi ~= nil and AI.IsAliveAndInWorld(delphi) then
			if delphi.HasProperty("Stop") then delphi.Stop() end
			delphi.Move(waypoint1.Location)
		end
	end)

	-- airs: all ten tagged SAMs destroyed -> secondary objective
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

	-- destroy-temple: once active, completes when no live TMPL
	-- remains. The AI rebuilds the Temple at the same site, but
	-- the objective stays completed once accomplished (TD
	-- secondary-objective semantics).
	if not MissionFinished and TempleObjectiveActive and not TempleObjectiveDone then
		local templeAlive = false
		for _, temple in ipairs(Nod.GetActorsByType("tmpl")) do
			if AI.IsAliveAndInWorld(temple) then templeAlive = true break end
		end
		if not templeAlive then
			TempleObjectiveDone = true
			GDI.MarkCompletedObjective(DestroyTemple)
		end
	end
end
