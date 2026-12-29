--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   for more information, see COPYING.
]]

-- GDI mission 08b, Protect Mobius In Bratislava (SCG08EB.INI).
--
-- Original time unit is 6 s per Time step (HouseClass::AI,
-- TriggerTime = TICKS_PER_MINUTE/10). [Triggers] mapping:
--   prod    Time 30   Nod production from 180 s.
--   arty    Time 8    Create Team arty1 at 48 s.
--   art2    Time 20   Create Team arty2 at 120 s.
--   tank    Time 50   Create Team tank1 at 300 s.
--   Auto    Time 80   Autocreate from 480 s.
--   tnk2    Time 90   Create Team tank1 at 540 s.
--   air2    Time 130  Reinforce air2, Persist=2: repeats every 780 s.
--   vllg    Time 170  Reinforce Terror, Persist=2: repeats every 1020 s.
--   air1    Destroyed, Persist=0 (volatile) on the tagged HARV, LTNK x3,
--           ARTY x3, BGGY and the western PROC -> first loss sends air1.
--   airs    Destroyed, Persist=1 on five SAMs -> GDI airstrike.
--   dzne    Time 0    DZ at 'Z': drop-zone flare at waypoint 25.
--   civ     # Units Dstr. 9 Neutral -> Lose (fixed original value on all
--           difficulties; the trigger carries no difficulty scaling).
--   los3    Destroyed, Persist=0 on HOSP and MOEBIUS -> Lose.
--   los2    Destroyed/Lose with Persist=1 is attached to no actor and no
--           cell in SCG08EB.INI: dead original data, not implemented.
--   win/lose All Destr. BadGuy/GoodGuy with the 30 s EndCountDown.
-- There is no hunt trigger in this mission.
--
-- Shared with gdi08b-AI.lua: MissionFinished, StartNodAI, StartNodProduction,
-- ActivateNodAutocreate, StartNodTeam, StartNodHeliTeam.

MissionFinished = false

local SamSites = { sam1, sam2, sam3, sam4, sam5 }
local Civilians = { civ1, civ2, civ3, civ4, civ5, civ6, civ7, civ8, civ9, civ10, civ11, civ12, civ13, civ14 }
local CiviliansKilledLimit = 9

local GDI
local Nod
local ProtectMobius
local ProtectHospital
local ProtectCivilians
local DestroyNodBases
local DestroySams
local CivilianCasualties = 0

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

local function SetupInitialStances()
	Utils.Do(Nod.GetGroundAttackers(), SetDefendStance)
end

---@param failedObjective any
local function LoseMission(failedObjective)
	if MissionFinished then return end
	MissionFinished = true
	GDI.MarkFailedObjective(failedObjective)
	GDI.MarkFailedObjective(DestroyNodBases)
end

local function CheckObjectives()
	if MissionFinished then return end

	-- HouseClass::EndCountDown is 30 s.
	if DateTime.GameTime <= DateTime.Seconds(30) then return end

	if GDI.HasNoRequiredUnits() then
		LoseMission(DestroyNodBases)
		return
	end

	if Nod.HasNoRequiredUnits() then
		MissionFinished = true
		GDI.MarkCompletedObjective(DestroyNodBases)
		GDI.MarkCompletedObjective(ProtectMobius)
		GDI.MarkCompletedObjective(ProtectHospital)
		GDI.MarkCompletedObjective(ProtectCivilians)
	end
end

WorldLoaded = function()
	GDI = Player.GetPlayer("GDI")
	Nod = Player.GetPlayer("Nod")

	GDI.Cash = 5000

	Camera.Position = Map.CenterOfCell(DefaultCameraPosition.Location)

	InitObjectives(GDI)
	ProtectMobius = AddPrimaryObjective(GDI, "protect-mobius")
	ProtectHospital = AddPrimaryObjective(GDI, "protect-hospital")
	-- 14 civilians, lose at 9 killed: at least 6 must stay alive.
	local keepAlive = UserInterface.GetFluentMessage("keep-civilians-alive",
		{ ["civilians"] = #Civilians - CiviliansKilledLimit + 1 })
	ProtectCivilians = AddPrimaryObjective(GDI, keepAlive)
	DestroyNodBases = AddPrimaryObjective(GDI, "destroy-nod-bases")
	DestroySams = AddSecondaryObjective(GDI, "destroy-sams")

	Trigger.OnKilled(DrMoebius, function()
		LoseMission(ProtectMobius)
	end)
	Trigger.OnKilled(Hospital, function()
		LoseMission(ProtectHospital)
	end)

	Utils.Do(Civilians, function(civilian)
		Trigger.OnKilled(civilian, function()
			if MissionFinished then return end
			CivilianCasualties = CivilianCasualties + 1
			if CivilianCasualties >= CiviliansKilledLimit then
				LoseMission(ProtectCivilians)
			end
		end)
	end)

	Trigger.OnAllKilled(SamSites, function()
		if MissionFinished then return end
		GDI.MarkCompletedObjective(DestroySams)
		Actor.Create("airstrike.proxy", true, { Owner = GDI })
	end)

	-- dzne: DZ at 'Z' marks waypoint 25 (DefaultFlareLocation) with a flare.
	Actor.Create("flare", true, { Owner = GDI, Location = DefaultFlareLocation.Location })

	StartNodAI(GDI, Nod)
	SetupInitialStances()

	Trigger.AfterDelay(TriggerTime(30), StartNodProduction)
	Trigger.AfterDelay(TriggerTime(8), function()
		StartNodTeam("arty1")
	end)
	Trigger.AfterDelay(TriggerTime(20), function()
		StartNodTeam("arty2")
	end)
	Trigger.AfterDelay(TriggerTime(50), function()
		StartNodTeam("tank1")
	end)
	Trigger.AfterDelay(TriggerTime(80), ActivateNodAutocreate)
	Trigger.AfterDelay(TriggerTime(90), function()
		StartNodTeam("tank1")
	end)

	-- air2 and vllg are Persist=2 (repeating) Time triggers.
	---@param name string
	---@param tenths any
	local function ScheduleHeli(name, tenths)
		Trigger.AfterDelay(TriggerTime(tenths), function()
			if MissionFinished then return end
			StartNodHeliTeam(name)
			ScheduleHeli(name, tenths)
		end)
	end
	ScheduleHeli("air2", 130)
	ScheduleHeli("terror", 170)
end

Tick = function()
	CheckObjectives()
end
