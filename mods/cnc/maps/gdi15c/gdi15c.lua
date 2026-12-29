--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   as published by the Free Software Foundation, either version 3 of
   the License, or (at your option) any later version. For more
   information, see COPYING.
]]

-- GDI mission 15c, The Temple of Nod (SCG15EC.INI).
--
-- Original time unit is 6 s per Time step (HouseClass::AI,
-- TriggerTime = TICKS_PER_MINUTE/10). [Triggers] mapping:
--   prod    Time 1     Nod production from 6 s (in gdi15c-AI.lua).
--   grd1    Time 5     Create Team grd1 at 30 s.
--   pat1    Time 10    Create Team pat1 at 60 s.
--   trup    Time 2     Create Team trup at 12 s.
--   truk    Time 5     Create Team truk at 30 s (GoodGuy house in the
--           original data; the team is still a BadGuy Create Team).
--   atk6    Time 200   Create Team atk6 at 1200 s.
--   auto    Time 230   Autocreate from 1380 s (in gdi15c-AI.lua). The
--           single AFLD tagged "auto" (Actor217 (9,14)) is vestigial:
--           the original attaches it to no effective action, so no
--           trigger is wired to it here.
--   mcv     Time 2     Reinforce GoodGuy mtank at 12 s: one MTNK from
--           the east edge (60,4) to waypoint 6 (55,4).
--   apc     Time 7     Reinforce GoodGuy apc at 42 s: APC + E1 + E2 x2
--           + E6 x2 from the east edge via waypoint 6.
--   atk1    Attacked (Persist=0) on the twelve tagged units (guard
--           infantry E1 x6 + E3 x6) -> Create Team atk1 once. The
--           creation can be suppressed beforehand via
--           StopAtk1Creations (in gdi15c-AI.lua).
--   atk2    Destroyed (Persist=0) on the nine tagged units
--           (BGGY x3 + E4 x6) -> Create Team atk2 once, on the first
--           loss.
--   atk5    Player Enters cells (x16-25, y18-19) -> Create Team atk5
--           once.
--   dat1    Destroyed, Dstry Teams atk1 -- has NO tagged objects in
--           the original INI (tag list is empty) and therefore never
--           fires; nothing is wired for it (Dat1Tagged stays empty).
--   chn1    Discovered on the NUKE at (48,1) -> SendNodChinook
--           (E3 x2 + E6 x3 drop at waypoint 3, then Attack Base).
--           EXEMPT by user request: the NE outpost next to the
--           player MCV must not trigger anything when poked, so
--           this trigger is NOT wired (sender kept for tests).
--   chn2    Attacked on the three tagged GUNs -> SendNodChinook2
--           (E3 x3 + E6 x2 drop at waypoint 13, then Attack Base).
--   chn3    Attacked on the three tagged SAMs -> SendNodChinook3
--           (E3 x2 + E4 x3 drop at waypoint 7, then Attack Units).
--   nuk2    Attacked on the Temple (TMPL (9,46)) -> LaunchNodNuke
--           "temple" (one-shot nuclear strike on the GDI base).
--   nuke    Destroyed (Persist=1) on the four tagged north buildings
--           (PROC (11,9), NUK2 (5,14), NUK2 (3,14), NUK2 (3,11)) ->
--           LaunchNodNuke "base" once all four are gone.
--   air1    Destroyed (Persist=1) on the five tagged SAMs -> the
--           secondary objective completes and GDI receives one
--           airstrike. The other five SAMs on the map are untagged
--           and do not count.
--   hunt    Destroyed (Persist=1) on the eight tagged south-base
--           buildings -> All to Hunt (StartAllHunt in gdi15c-AI.lua).
--   win     All Destr. BadGuy -> victory once no required Nod units
--           remain. Destroying the Temple completes the primary
--           objective but does not end the mission; the mission is
--           only won when Nod is wiped out.
--   lose    All Destr. GoodGuy with the 30 s EndCountDown.
--
-- Shared with gdi15c-AI.lua: MissionFinished, StartNodAI,
-- StartNodProduction, ActivateNodAutocreate, StartNodTeam, StartAllHunt,
-- LaunchNodNuke, SendNodChinook, SendNodChinook2, SendNodChinook3,
-- StopAtk1Creations.

MissionFinished = false

local AI = CampaignAI

-- hunt: the eight south-base buildings tagged "hunt": FACT (55,43),
-- HAND (29,52), NUK2 (27,51), PROC (24,51), PROC (21,51),
-- NUK2 (29,57), FACT (26,57), AFLD (21,57).
local HuntBuildings = { Actor229, Actor238, Actor239, Actor240, Actor241, Actor242, Actor243, Actor244 }
-- nuke: the four north buildings tagged "nuke": PROC (11,9),
-- NUK2 (5,14), NUK2 (3,14), NUK2 (3,11).
local NukeNorthBuildings = { Actor214, Actor218, Actor219, Actor249 }
-- nuk2/win: the Temple (TMPL (9,46)), tagged "nuk2".
local Temple = Actor257
-- air1: only the five SAMs tagged "air1" count; the other five SAMs
-- on the map are untagged.
local Air1Sams = { Actor245, Actor246, Actor270, Actor271, Actor274 }
-- atk1: the twelve tagged guard infantry (E1 x6 + E3 x6).
local Atk1Units = {
	Actor301, Actor302, Actor303, Actor304, Actor305, Actor306,
	Actor307, Actor308, Actor309, Actor310, Actor311, Actor312,
}
-- atk2: BGGY x3 + E4 x6 tagged "atk2".
local Atk2Units = {
	Actor286, Actor287, Actor288,
	Actor313, Actor314, Actor315, Actor316, Actor317, Actor318,
}
-- chn1: the NUKE (48,1) is tagged "chn1" in the INI (Health 43)
-- but deliberately NOT wired to a trigger: the NE outpost next
-- to the player MCV is exempt from reactions (user request).
-- chn2: the three GUNs tagged "chn2": (32,13), (15,7), (19,7).
local Chn2Guns = { Actor215, Actor264, Actor265 }
-- chn3: the three SAMs tagged "chn3": (14,16), (3,10), (28,16).
local Chn3Sams = { Actor207, Actor208, Actor259 }
-- auto: the single AFLD tagged "auto" (Actor217 at (9,14)) is
-- vestigial in the original: the tag is attached to no effective
-- action, so no trigger is wired to it (autocreate is Time-based).
-- dat1: the original trigger has NO tagged objects (empty tag list,
-- verified against SCG15EC.INI) and can never fire, so atk1 creation
-- is never stopped by it; the wiring below mirrors the TD trigger
-- shape over the (empty) list for audit completeness.
local Dat1Tagged = {}

local GDI
local Nod
local DestroyTemple
local DestroySams
local EasyExtraUnit
local Atk1Fired = false
local Atk2Fired = false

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

---@param ranges table
---@return cpos
local function FootprintCells(ranges)
	local cells = {}
	for _, range in ipairs(ranges) do
		for y = range[3], range[4] do
			for x = range[1], range[2] do
				cells[#cells + 1] = CPos.New(x, y)
			end
		end
	end
	return cells
end

-- [CellTriggers] atk5: x16-25, y18-19 (20 cells).
local ATK5Cells = FootprintCells({ { 16, 25, 18, 19 } })

local function WinMission()
	if MissionFinished then return end
	MissionFinished = true
	GDI.MarkCompletedObjective(DestroyTemple)
end

local function LoseMission()
	if MissionFinished then return end
	MissionFinished = true
	GDI.MarkFailedObjective(DestroyTemple)
end

local function CheckObjectives()
	if MissionFinished then return end

	if Nod.HasNoRequiredUnits() then
		WinMission()
		return
	end

	-- HouseClass::EndCountDown is 30 s.
	if DateTime.GameTime > DateTime.Seconds(30) and GDI.HasNoRequiredUnits() then
		LoseMission()
	end
end

---@param cells cpos
---@param callback any
local function OnFirstEntry(cells, callback)
	AI.OnFirstEntry(cells, GDI, callback, {
		isFinished = function() return MissionFinished end,
	})
end

WorldLoaded = function()
	GDI = Player.GetPlayer("GDI")
	Nod = Player.GetPlayer("Nod")

	-- Original [GoodGuy] Credits=50 -> 5000 (Easy bonus +1000).
	GDI.Cash = Difficulty == "easy" and 6000 or 5000

	Camera.Position = Map.CenterOfCell(DefaultCameraPosition.Location)

	InitObjectives(GDI)
	DestroyTemple = AddPrimaryObjective(GDI, "destroy-temple")
	DestroySams = AddSecondaryObjective(GDI, "destroy-sams")

	StartNodAI(GDI, Nod)
	SetupInitialStances()

	-- Easy bonus: one extra MTNK at (55,5), next to the starting MCV
	-- at (55,6) and waypoint 6 (55,4).
	if Difficulty == "easy" then
		EasyExtraUnit = Actor.Create("mtnk", true, {
			Owner = GDI,
			Location = CPos.New(55, 5),
			Facing = Angle.New(0),
		})
		Trigger.AfterDelay(0, function()
			SetDefendStance(EasyExtraUnit)
		end)
	end

	-- prod: Time 1 -> 6 s.
	Trigger.AfterDelay(TriggerTime(1), StartNodProduction)

	-- trup: Time 2 -> 12 s.
	Trigger.AfterDelay(TriggerTime(2), function()
		StartNodTeam("trup")
	end)

	-- grd1/truk: Time 5 -> 30 s.
	Trigger.AfterDelay(TriggerTime(5), function()
		StartNodTeam("grd1")
		StartNodTeam("truk")
	end)

	-- pat1: Time 10 -> 60 s.
	Trigger.AfterDelay(TriggerTime(10), function()
		StartNodTeam("pat1")
	end)

	-- atk6: Time 200 -> 1200 s.
	Trigger.AfterDelay(TriggerTime(200), function()
		StartNodTeam("atk6")
	end)

	-- auto: Time 230 -> autocreate from 1380 s.
	Trigger.AfterDelay(TriggerTime(230), ActivateNodAutocreate)

	-- mcv: Time 2 -> 12 s. One MTNK from the GoodGuy east edge
	-- (60,4) to waypoint 6 (55,4).
	Trigger.AfterDelay(TriggerTime(2), function()
		if MissionFinished then return end
		Reinforcements.Reinforce(GDI, { "mtnk" }, { CPos.New(60, 4), waypoint6.Location }, 10, function(unit)
			if MissionFinished or unit == nil or unit.IsDead then return end
			unit.Move(waypoint6.Location)
		end)
	end)

	-- apc: Time 7 -> 42 s. APC + E1 + E2 x2 + E6 x2, same spawn/way.
	Trigger.AfterDelay(TriggerTime(7), function()
		if MissionFinished then return end
		Reinforcements.Reinforce(GDI, { "apc", "e1", "e2", "e2", "e6", "e6" },
			{ CPos.New(60, 4), waypoint6.Location }, 10, function(unit)
			if MissionFinished or unit == nil or unit.IsDead then return end
			unit.Move(waypoint6.Location)
		end)
	end)

	-- atk1: first damage on any of the twelve tagged units creates
	-- the team once (unless creation was stopped beforehand).
	for _, unit in ipairs(Atk1Units) do
		Trigger.OnDamaged(unit, function()
			if MissionFinished or Atk1Fired then return end
			Atk1Fired = true
			StartNodTeam("atk1")
		end)
	end

	-- dat1 (Destroyed, Dstry Teams atk1, Persist=0): the original
	-- tag list is empty (see Dat1Tagged above), so this registration
	-- loop is a no-op and atk1 creation is never stopped by it.
	for _, unit in ipairs(Dat1Tagged) do
		Trigger.OnKilled(unit, function()
			if MissionFinished then return end
			StopAtk1Creations()
		end)
	end

	-- atk2: first loss of any of the nine tagged units creates the
	-- team once.
	for _, unit in ipairs(Atk2Units) do
		Trigger.OnKilled(unit, function()
			if MissionFinished or Atk2Fired then return end
			Atk2Fired = true
			StartNodTeam("atk2")
		end)
	end

	-- atk5: Player Enters -> Create Team once.
	OnFirstEntry(ATK5Cells, function() StartNodTeam("atk5") end)

	-- chn1: NOT wired (NE-outpost exemption, see header).

	-- chn2/chn3: first damage on any tagged GUN/SAM sends the drop.
	for _, gun in ipairs(Chn2Guns) do
		Trigger.OnDamaged(gun, function()
			if MissionFinished then return end
			SendNodChinook2()
		end)
	end
	for _, sam in ipairs(Chn3Sams) do
		Trigger.OnDamaged(sam, function()
			if MissionFinished then return end
			SendNodChinook3()
		end)
	end

	-- nuk2: damaging the Temple launches the "temple" nuke (once).
	Trigger.OnDamaged(Temple, function()
		if MissionFinished then return end
		LaunchNodNuke("temple")
	end)

	-- nuke: all four tagged north buildings destroyed -> the "base"
	-- nuke (once).
	Trigger.OnAllKilled(NukeNorthBuildings, function()
		if MissionFinished then return end
		LaunchNodNuke("base")
	end)

	-- air1: all five tagged SAMs destroyed -> secondary objective
	-- complete and one airstrike for GDI.
	Trigger.OnAllKilled(Air1Sams, function()
		if MissionFinished then return end
		GDI.MarkCompletedObjective(DestroySams)
		Actor.Create("airstrike.proxy", true, { Owner = GDI })
	end)

	-- hunt: all eight tagged south buildings destroyed -> All to Hunt.
	Trigger.OnAllKilled(HuntBuildings, function()
		if MissionFinished then return end
		StartAllHunt()
	end)

	-- win: destroying the Temple completes the primary objective but
	-- does not end the mission; victory needs all of Nod destroyed
	-- (see CheckObjectives).
	Trigger.OnKilled(Temple, function()
		if MissionFinished then return end
		GDI.MarkCompletedObjective(DestroyTemple)
	end)
end

Tick = function()
	CheckObjectives()
end
