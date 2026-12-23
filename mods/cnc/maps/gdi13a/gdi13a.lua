--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   as published by the Free Software Foundation, either version 3 of
   the License, or (at your option) any later version. For more
   information, see COPYING.
]]

-- GDI mission 13a, Ion Cannon Strike (SCG13EA.INI).
-- SCG13EB is byte-identical to SCG13EA, so only this (13a) entry
-- is shipped; there is no separate gdi13b map.
--
-- Original time unit is 6 s per Time step (HouseClass::AI,
-- TriggerTime = TICKS_PER_MINUTE/10). [Triggers] mapping:
--   prod    Time 5    Nod production from 30 s (in gdi13a-AI.lua).
--   grd1    Time 4    Create Team grd1 at 24 s (LTNK patrol, Loop:0).
--   auto    Time 50   Autocreate teams auto1-auto9 from 300 s
--           (auto7 MaxAllowed=0 in the original and is never created).
--   atk1    Player Enters cells (x44-45, y37-51) -> Create Team nod1 once.
--   atk2    Player Enters cells (x53-60, y30-31) -> Create Team nod3 once.
--   atk3    Player Enters cells (x54-60, y19-20) -> Create Team nod2 once.
--   atk4    Player Enters cells (x25-27, y37-55) -> Create Team nod2 once
--           (second nod2 trigger).
--   grd2    Player Enters cells (x10-11, y15-20) -> Create Team grd2 once.
--   chn1    Time 450  Reinforce Team chn1 at 2700 s: E6 x3 + TRAN unload
--           at waypoint 10 (58,42), then Attack Base (in gdi13a-AI.lua).
--   chn2    Destroyed (Persist=0) on NUK2 (22,7) or (22,10) -> the same
--           single chn1 drop (SendNodChinook is idempotent; the chn2
--           TeamType itself is referenced by no trigger and stays dead).
--   hunt    Destroyed, Persist=1 on six buildings (HAND north, NUK2
--           (24,10), NUK2 (24,7), AFLD, PROC north, FACT) -> All to Hunt
--           (StartAllHunt in gdi13a-AI.lua).
--   win     Destroyed on BIO (47,7) -> primary objective complete, victory.
--           Capturing BIO does not win (only Destroyed fires).
--   lose    All Destr. GoodGuy with the 30 s EndCountDown.
-- Secondary objective (original mission script): placing a live GDI EYE
-- (Advanced Communications Center) completes build-adv-comm.
--
-- Shared with gdi13a-AI.lua: MissionFinished, StartNodAI,
-- StartNodProduction, ActivateNodAutocreate, StartNodTeam, StartAllHunt,
-- SendNodChinook.

MissionFinished = false

local AI = CampaignAI

-- hunt: HAND north (34,8), NUK2 (24,10), NUK2 (24,7), AFLD (29,9),
-- PROC north (38,9), FACT (31,6) — the six buildings tagged "hunt".
local HuntBuildings = { Actor240, Actor241, Actor245, Actor247, Actor257, Actor258 }
-- chn2: the two NUK2 tagged "chn2": (22,7) and (22,10).
local Chn2Nukes = { Actor244, Actor246 }
-- win: the BIO lab on the north-east plateau.
local BioLab = Actor265

local GDI
local Nod
local DestroyBioLab
local BuildAdvComm
local EasyExtraUnit
-- Hard-only extra split2 blossom (tiberium) trees east of the
-- northern split2 at (23,3), placed in map.yaml (Actor306/307);
-- removed again on Easy/Normal in WorldLoaded.
local HardTreeExtras = { Actor306, Actor307 }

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

-- Exact [CellTriggers] rectangles from SCG13EA.INI.
local ATK1Cells = FootprintCells({ { 44, 45, 37, 51 } })
local ATK2Cells = FootprintCells({ { 53, 60, 30, 31 } })
local ATK3Cells = FootprintCells({ { 54, 60, 19, 20 } })
local ATK4Cells = FootprintCells({ { 25, 27, 37, 55 } })
local GRD2Cells = FootprintCells({ { 10, 11, 15, 20 } })

local function WinMission()
	if MissionFinished then return end
	MissionFinished = true
	GDI.MarkCompletedObjective(DestroyBioLab)
end

local function LoseMission()
	if MissionFinished then return end
	MissionFinished = true
	GDI.MarkFailedObjective(DestroyBioLab)
end

local function CheckObjectives()
	if MissionFinished then return end

	-- HouseClass::EndCountDown is 30 s.
	if DateTime.GameTime <= DateTime.Seconds(30) then return end

	if GDI.HasNoRequiredUnits() then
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

	-- Easy bonus: 1000 extra credits for GDI (Normal/Hard: original 5000).
	GDI.Cash = Difficulty == "easy" and 6000 or 5000

	Camera.Position = Map.CenterOfCell(DefaultCameraPosition.Location)

	InitObjectives(GDI)
	DestroyBioLab = AddPrimaryObjective(GDI, "destroy-bio-lab")
	BuildAdvComm = AddSecondaryObjective(GDI, "build-adv-comm")

	StartNodAI(GDI, Nod)
	SetupInitialStances()

	-- Easy bonus: one extra MTNK next to the starting tanks at (49,46),
	-- between the two starting MTNKs (48,46)/(50,46).
	if Difficulty == "easy" then
		EasyExtraUnit = Actor.Create("mtnk", true, {
			Owner = GDI,
			Location = CPos.New(49, 46),
			Facing = Angle.New(0),
		})
		Trigger.AfterDelay(0, function()
			SetDefendStance(EasyExtraUnit)
		end)
	end

	-- Hard only: the two extra split2 blossom (tiberium) trees east
	-- of the northern split2 at (23,3) are placed statically in
	-- map.yaml (Actor306 (28,3), Actor307 (33,3) — anchors 5 cells
	-- apart on Clear terrain in the same row) and removed again on
	-- Easy/Normal below. Split trees seed tiberium over time, so on
	-- Hard the north-west field north of the north base grows
	-- faster. (Static placement like the original trees; spawning
	-- tc01 regular trees here was the wrong actor type.)
	if Difficulty ~= "hard" then
		Trigger.AfterDelay(0, function()
			for _, tree in ipairs(HardTreeExtras) do
				if tree ~= nil and not tree.IsDead then tree.Destroy() end
			end
		end)
	end

	-- prod: Time 5 -> 30 s.
	Trigger.AfterDelay(TriggerTime(5), StartNodProduction)

	-- grd1: Time 4 -> 24 s.
	Trigger.AfterDelay(TriggerTime(4), function()
		StartNodTeam("grd1")
	end)

	-- auto: Time 50 -> autocreate from 300 s (6 s TeamTime tick in AI).
	Trigger.AfterDelay(TriggerTime(50), ActivateNodAutocreate)

	-- chn1: Time 450 -> 2700 s (unless chn2 already sent the drop).
	Trigger.AfterDelay(TriggerTime(450), function()
		if MissionFinished then return end
		SendNodChinook()
	end)

	-- atk1-atk4/grd2: Player Enters -> Create Team once.
	OnFirstEntry(ATK1Cells, function() StartNodTeam("nod1") end)
	OnFirstEntry(ATK2Cells, function() StartNodTeam("nod3") end)
	OnFirstEntry(ATK3Cells, function() StartNodTeam("nod2") end)
	OnFirstEntry(ATK4Cells, function() StartNodTeam("nod2") end)
	OnFirstEntry(GRD2Cells, function() StartNodTeam("grd2") end)

	-- chn2: first loss of either tagged NUK2 sends the (single) chn1 drop.
	for _, nuke in ipairs(Chn2Nukes) do
		Trigger.OnKilled(nuke, function()
			if MissionFinished then return end
			SendNodChinook()
		end)
	end

	-- hunt: all six tagged buildings destroyed -> All to Hunt.
	Trigger.OnAllKilled(HuntBuildings, function()
		if MissionFinished then return end
		StartAllHunt()
	end)

	-- win: BIO destroyed (capture does not fire OnKilled and does not win).
	Trigger.OnKilled(BioLab, function()
		WinMission()
	end)

	-- Secondary: placing a live GDI Advanced Communications Center.
	Trigger.OnBuildingPlaced(GDI, function(_, placed)
		if MissionFinished then return end
		if placed ~= nil and not placed.IsDead and placed.Type == "eye" then
			GDI.MarkCompletedObjective(BuildAdvComm)
		end
	end)
end

Tick = function()
	CheckObjectives()
end
