--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   as published by the Free Software Foundation, either version 3 of
   the License, or (at your option) any later version. For more
   information, see COPYING.
]]

-- GDI mission 15a, The Temple of Nod (SCG15EA.INI).
--
-- Original time unit is 6 s per Time step (HouseClass::AI,
-- TriggerTime = TICKS_PER_MINUTE/10). [Triggers] mapping:
--   prod    Time 5    Nod production from 30 s (in gdi15a-AI.lua).
--   grd1    Time 2    Create Team grd1 at 12 s (LTNK x2 patrol, Loop:0).
--   auto    Time 250  Autocreate teams auto1-auto12 from 1500 s
--           (MaxAllowed=1 each, one team per 6 s TeamTime tick).
--   atk1    Time 90   Create Team nod1 at 540 s.
--   atk2    Time 95   Create Team nod4 at 570 s.
--   atk3    Time 150  Create Team nod2 at 900 s.
--   atk4    Time 155  Create Team nod3 at 930 s.
--   atk5    Time 180  Create Team nod5 at 1080 s.
--   chn1    (port-wired) TRAN drop at 1200 s -> SendNodChinook.
--   gdi1    Time 0    Reinforce GDI MCV from (3,3) to waypoint 13 (8,3).
--   gdi2    Time 3    Reinforce GDI MTNK from (3,4) to waypoint 14 (6,4)
--           at 18 s.
--   hunt    Destroyed, Persist=1 on eight buildings -> All to Hunt
--           (StartAllHunt in gdi15a-AI.lua).
--   air1    Destroyed, Persist=1 on four SAMs -> airstrike granted and
--           the destroy-sams secondary objective completes.
--   nuk1    Destroyed, Persist=1 on five buildings -> nuclear missile
--           on the GDI base (LaunchNodNuke("base") in gdi15a-AI.lua).
--   nuk2    Attacked on the TMPL -> nuclear missile (temple shot).
--   win     All Destr. BadGuy (Nod.HasNoRequiredUnits; STNKs count via
--           rules.yaml MustBeDestroyed).
--   lose    All Destr. GoodGuy with the 30 s EndCountDown.
-- The destroy-temple primary objective completes when the Temple dies,
-- but the mission itself only ends on the All Destr. checks above
-- (TD semantics: destroying the Temple alone does not win).
--
-- Shared with gdi15a-AI.lua: MissionFinished, StartNodAI,
-- StartNodProduction, ActivateNodAutocreate, StartNodTeam, StartAllHunt,
-- LaunchNodNuke.

MissionFinished = false

-- nuk2: the Temple of Nod (55,57).
local Temple = Actor248
-- air1: the four SAM sites tagged "air1".
local Air1Sams = { Actor262, Actor263, Actor286, Actor287 }
-- nuk1: PROC (38,33), AFLD (27,40), HAND (29,34) and the two NUK2 at
-- (27,37)/(29,37) tagged "nuk1".
local Nuk1Buildings = { Actor251, Actor252, Actor253, Actor283, Actor285 }
-- hunt: BIO (52,58), NUK2 (42,57), AFLD (42,54), PROC (41,49),
-- PROC (54,48), FACT (44,57), OBLI (54,60) and HAND (44,48).
local HuntBuildings = { Actor247, Actor260, Actor261, Actor270, Actor271, Actor272, Actor280, Actor282 }

local GDI
local Nod
local DestroyTemple
local DestroySams
local EasyExtraUnit
local AirstrikeGranted = false
local TempleObjectiveDone = false

---@param tenths any
local function TriggerTime(tenths)
	return DateTime.Seconds(tenths * 6)
end

---@param actor actor
local function SetDefendStance(actor)
	if actor ~= nil and not actor.IsDead and actor.HasProperty("Stance") then
		actor.Stance = "Defend"
	end
end

local function SetupInitialStances()
	Utils.Do(Nod.GetGroundAttackers(), SetDefendStance)
end

local function CheckObjectives()
	if MissionFinished then return end

	if Nod.HasNoRequiredUnits() then
		MissionFinished = true
		TempleObjectiveDone = true
		GDI.MarkCompletedObjective(DestroyTemple)
		return
	end

	-- HouseClass::EndCountDown is 30 s.
	if DateTime.GameTime > DateTime.Seconds(30) and GDI.HasNoRequiredUnits() then
		MissionFinished = true
		if not TempleObjectiveDone then
			GDI.MarkFailedObjective(DestroyTemple)
		end
	end
end

WorldLoaded = function()
	GDI = Player.GetPlayer("GDI")
	Nod = Player.GetPlayer("Nod")

	-- Easy bonus: 1000 extra credits for GDI (Normal/Hard: original 5000).
	GDI.Cash = Difficulty == "easy" and 6000 or 5000

	Camera.Position = Map.CenterOfCell(DefaultCameraPosition.Location)

	InitObjectives(GDI)
	DestroyTemple = AddPrimaryObjective(GDI, "destroy-temple")
	DestroySams = AddSecondaryObjective(GDI, "destroy-sams")

	StartNodAI(GDI, Nod)
	SetupInitialStances()

	-- Easy bonus: one extra MTNK at (8,2) (EasyExtra cell of SCG15EA).
	if Difficulty == "easy" then
		EasyExtraUnit = Actor.Create("mtnk", true, {
			Owner = GDI,
			Location = CPos.New(8, 2),
			Facing = Angle.New(0),
		})
		Trigger.AfterDelay(0, function()
			SetDefendStance(EasyExtraUnit)
		end)
	end

	-- gdi1: Time 0 -> GDI MCV from (3,3) to waypoint 13 (8,3).
	Reinforcements.Reinforce(GDI, { "mcv" }, { CPos.New(3, 3), waypoint13.Location }, 1, function()
		Media.PlaySpeechNotification(GDI, "Reinforce")
	end)

	-- gdi2: Time 3 -> 18 s: GDI MTNK from (3,4) to waypoint 14 (6,4).
	Trigger.AfterDelay(TriggerTime(3), function()
		if MissionFinished then return end
		Reinforcements.Reinforce(GDI, { "mtnk" }, { CPos.New(3, 4), waypoint14.Location }, 1, function()
			Media.PlaySpeechNotification(GDI, "Reinforce")
		end)
	end)

	-- prod: Time 5 -> 30 s.
	Trigger.AfterDelay(TriggerTime(5), StartNodProduction)

	-- grd1: Time 2 -> 12 s.
	Trigger.AfterDelay(TriggerTime(2), function()
		StartNodTeam("grd1")
	end)

	-- auto: Time 250 -> autocreate from 1500 s (6 s TeamTime tick in AI).
	Trigger.AfterDelay(TriggerTime(250), ActivateNodAutocreate)

	-- atk1-atk5: timed Create Team triggers.
	Trigger.AfterDelay(TriggerTime(90), function()
		StartNodTeam("nod1")
	end)
	Trigger.AfterDelay(TriggerTime(95), function()
		StartNodTeam("nod4")
	end)
	Trigger.AfterDelay(TriggerTime(150), function()
		StartNodTeam("nod2")
	end)
	Trigger.AfterDelay(TriggerTime(155), function()
		StartNodTeam("nod3")
	end)
	Trigger.AfterDelay(TriggerTime(180), function()
		StartNodTeam("nod5")
	end)

	-- chn1: transport-helicopter drop (port-wired late drop at
	-- 1200 s; the INI TeamType itself has no trigger).
	Trigger.AfterDelay(DateTime.Seconds(1200), function()
		if MissionFinished then return end
		SendNodChinook()
	end)

	-- hunt: all eight tagged buildings destroyed -> All to Hunt.
	Trigger.OnAllKilled(HuntBuildings, function()
		if MissionFinished then return end
		StartAllHunt()
	end)

	-- air1: all four tagged SAMs destroyed -> secondary objective and
	-- the (single) airstrike grant.
	Trigger.OnAllKilled(Air1Sams, function()
		if MissionFinished or AirstrikeGranted then return end
		AirstrikeGranted = true
		GDI.MarkCompletedObjective(DestroySams)
		Actor.Create("airstrike.proxy", true, { Owner = GDI })
	end)

	-- Primary objective: the Temple dies (the mission only ends on the
	-- All Destr. checks in Tick).
	Trigger.OnKilled(Temple, function()
		if TempleObjectiveDone then return end
		TempleObjectiveDone = true
		GDI.MarkCompletedObjective(DestroyTemple)
	end)

	-- nuk2: the Temple is attacked (any attacker, damage > 0) -> the
	-- temple nuclear shot (once, in gdi15a-AI.lua).
	Trigger.OnDamaged(Temple, function(_, _, damage)
		if MissionFinished then return end
		if damage == nil or damage <= 0 then return end
		LaunchNodNuke("temple")
	end)

	-- nuk1: all five tagged buildings destroyed -> the base nuclear
	-- shot (once, in gdi15a-AI.lua).
	Trigger.OnAllKilled(Nuk1Buildings, function()
		if MissionFinished then return end
		LaunchNodNuke("base")
	end)
end

Tick = function()
	CheckObjectives()
end
