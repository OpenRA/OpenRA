--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   as published by the Free Software Foundation, either version 3 of
   MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
   GNU General Public License for more details.
   You should have received a copy of the GNU General Public License
   along with OpenRA.  If not, see <http://www.gnu.org/licenses/>.
]]

-- GDI Covert Ops, Ground Zero (SCG40EA.INI, Scenario 40).
--
-- Escort/evacuation special mission: no economy, no production and no
-- AI base ([Base] is empty, both houses start with 0 credits). The
-- three GoodGuy MOEBIUS delegates at the peace conference in the
-- north-west must get south to the evacuation Chinook. There is no
-- -AI.lua by design (like gdi06): Nod consists of map pickets plus
-- the scripted trigger teams below.
--
-- Original time unit is 6 s per Time step (HouseClass::AI,
-- TriggerTime = TICKS_PER_MINUTE/10). [Triggers] mapping:
--   gdi2    Time 30   Reinforce gdirnf2 (E1 x2, E2 x2, Move:1) at
--           180 s from the GDI (east) edge to waypoint 1 (59,36).
--   heli    Player Enters (GoodGuy), cells x 19-20, y 54-55 ->
--           Reinforce chinook: an empty TRAN lands at waypoint 23
--           (19,56) and stays (no Unload step, gdi11 pattern).
--   nuk2    Player Enters (GoodGuy), cells x 17-19, y 15-16 ->
--           Nuclear Missile from the BadGuy temple: the conference
--           (MISS at (15,4)) is nuked at once.
--   xxxx    Time 175  Nuclear Missile at 1050 s, unless delx has
--           cancelled it. Crossing at x 19 fires nuk2 but not delx,
--           so the timed strike can still follow (two strikes are
--           possible in the original, per the mission trivia).
--   delx    Player Enters (GoodGuy), y 13 x 12-16 plus y 14 x 15-18
--           -> Destroy Trigger 'XXXX' (cancels the timed nuke).
--   dzon    Player Enters (GoodGuy), cells (22,15), (23,15),
--           (22,16), (23,16), (23,17) -> DZ flare at waypoint 25
--           ('Z' = DefaultFlareLocation (20,57), the evac point).
--   nod2    Player Enters (GoodGuy), cells x 20-21, y 15-16 ->
--           Reinforce gdirnf3 (E3 x3, JEEP, Move:1) from the east
--           edge to waypoint 1. (Despite the trigger name this is a
--           GDI reinforcement team.)
--   rnf3    Destroyed (volatile) on the FTNK at (47,15) ->
--           Reinforce gdirnf3 again.
--   renf    Destroyed, Persist=1 on nine weakened BadGuy infantry
--           -> Reinforce gdi1 (MTNK, Move:1) from the east edge.
--   yyyy    Time 190  Reinforce nod2 (FTNK x2, Attack Units) at
--           1140 s from the BadGuy (north) edge.
--   warn    Player Enters (GoodGuy), cells (28,2), (28,3), (28,4),
--           (29,3), (29,4) -> Create Team civvy1: the closest
--           Neutral C4, C6 and C8 walk to waypoint 2 (37,3).
--   stlt    Player Enters (GoodGuy), cells x 21-22, y 52-53 ->
--           Create Team stlt: the placed STNK at (7,54) attacks
--           (Attack Units against the evac area).
--   win     Civ. Evac. -- a delegate (MOEBIUS) aboard the extraction
--           Chinook. The TD event fires once, on the first evacuated
--           civilian, so one delegate aboard wins the mission.
--           Secondary objective (port addition): all three CHAN
--           civilians evacuated as well; it fails if a CHAN dies
--           or if the mission ends first, so load the CHANs before
--           any delegate boards.
--   losc    Destroyed, Persist=1 on the three MOEBIUS -> defeat.
--   lose    All Destr. GoodGuy with the 30 s EndCountDown.
-- Dead TeamTypes (never triggered in the original): gdirnf1, nod1.

local AI = CampaignAI

---@type player
local GDI
---@type player
local Nod
---@type player
local Neutral
---@type integer
local EvacuateDelegates
---@type integer
local RescueChans

local MissionFinished = false
local TimedNukeCancelled = false
-- Frozen at WorldLoaded while the building lives: by the time the
-- timed nuke (990-1230 s) or the yyyy wave (1140 s) fires, the
-- conference is usually already rubble, and reading .Location of
-- the disposed building throws (dead-actor rules).
---@type cpos
local ConferenceLocation
---@type actor
local ExtractionTran
-- Stable delegate keys, frozen while the delegates are live.
local DelegateIds = {}
-- Stable CHAN keys, frozen while the CHANs are live.
local ChanIds = {}
local ChansFailed = false
local ChansCompleted = false
-- Grace timer for the win: when the first delegate is aboard, the
-- mission does not end instantly but 3 s later, so civilians still
-- walking into the touchdown zone (above all the CHANs for the
-- secondary objective) are counted before the debrief. Discarded
-- if no delegate is aboard any more when it expires.
---@type integer
local WinPendingAt
local Delegates = { delegate1, delegate2, delegate3 }
-- The three GoodGuy CHAN civilians (secondary objective).
local Chans = { chan1, chan2, chan3 }
-- renf: the nine weakened BadGuy infantry carrying the renf tag.
local RenfInfantry = {
	renf1, renf2, renf3, renf4, renf5, renf6, renf7, renf8, renf9,
}

-- Rightmost playable column (Bounds x 2..61): x 63 is outside the
-- map bounds on the last column, where the spawned waves had no
-- passable ground and stayed outside instead of moving in.
local EastEntry = CPos.New(61, 36)
-- North-edge entry on clear ground (tile 255) directly north of
-- the conference; (20,2) is mountain terrain where the flame
-- tanks spawned stuck and never moved.
local NorthEntry = CPos.New(13, 2)

---@param tenths any
local function TriggerTime(tenths)
	return DateTime.Seconds(tenths * 6)
end

local function FailChansObjective()
	if ChansFailed or ChansCompleted then return end
	ChansFailed = true
	GDI.MarkFailedObjective(RescueChans)
end

local function WinMission()
	if MissionFinished then return end
	-- The mission ends on the first delegate aboard; a CHAN rescue
	-- that is not already complete fails with it.
	FailChansObjective()
	MissionFinished = true
	GDI.MarkCompletedObjective(EvacuateDelegates)
end

local function LoseMission()
	if MissionFinished then return end
	FailChansObjective()
	MissionFinished = true
	GDI.MarkFailedObjective(EvacuateDelegates)
end

---@param actor actor
local function SetDefendStance(actor)
	if not actor.IsDead and actor.HasProperty("Stance") then
		actor.Stance = "Defend"
	end
end

local function SetupInitialStances()
	-- Nod map pickets (Guard missions in the INI) start on
	-- ReturnFire, not Defend: Defend scans on idle and opens fire
	-- on anything in range, and several renf-tagged pickets stand
	-- right next to the unarmed CHAN/C groups and the east GDI
	-- group, so they executed those civilians from the first
	-- second. ReturnFire units only retaliate when damaged
	-- (TD Guard behaviour for these posts); the stlt ambush and
	-- the yyyy wave switch to AttackAnything when released.
	Utils.Do(Nod.GetGroundAttackers(), function(actor)
		if not actor.IsDead and actor.HasProperty("Stance") then
			actor.Stance = "ReturnFire"
		end
	end)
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

---@param points cpos[]
---@return cpos
local function ExplicitCells(points)
	local cells = {}
	for _, point in ipairs(points) do
		cells[#cells + 1] = CPos.New(point[1], point[2])
	end
	return cells
end

--- Reinforces a ground team from the east edge to waypoint 1
--- (Move:1), the GDI rally point next to the east picket.
---@param units string[]
local function SendEastWave(units)
	if MissionFinished then return end
	Media.PlaySpeechNotification(GDI, "Reinforce")
	Reinforcements.Reinforce(GDI, units,
		{ EastEntry, waypoint1.Location }, 10, SetDefendStance)
end

local function SendGdi2Wave()
	-- Easy bonus: one extra grenadier in the 180 s wave.
	local units = { "e1", "e1", "e2", "e2" }
	if Difficulty == "easy" then
		units = { "e1", "e1", "e2", "e2", "e2" }
	end
	SendEastWave(units)
end

local function SendGdirnf3Wave()
	SendEastWave({ "e3", "e3", "e3", "jeep" })
end

local YyyySent = false
local function SendYyyyWave()
	if MissionFinished or YyyySent then return end
	YyyySent = true
	Media.PlaySpeechNotification(Nod, "Reinforce")
	-- Hard bonus: one extra flame tank in the 1140 s wave.
	local units = { "ftnk", "ftnk" }
	if Difficulty == "hard" then
		units = { "ftnk", "ftnk", "ftnk" }
	end
	Reinforcements.Reinforce(Nod, units, { NorthEntry }, 10, function(unit)
		if MissionFinished or not AI.IsAliveAndInWorld(unit) then return end
		if unit.HasProperty("Stance") then unit.Stance = "AttackAnything" end
		-- TD Attack Units: hunt enemy units. AttackMove onto the
		-- conference building cell pathfinds nowhere (the tanks
		-- stayed at the spawn), so hunt directly, with a clear
		-- cell south of the conference as fallback.
		if unit.HasProperty("Hunt") then
			unit.Hunt()
		elseif unit.HasProperty("AttackMove") then
			unit.AttackMove(CPos.New(18, 9), 2)
		end
	end)
end

local function SendExtraction()
	if MissionFinished or ExtractionTran ~= nil then return end
	Media.PlaySpeechNotification(GDI, "Reinforce")
	-- heli: an empty TRAN (Move:23 only) flies in from the north and
	-- lands at waypoint 23; without an exit path it stays (gdi11
	-- empty-Chinook pattern).
	local result = Reinforcements.ReinforceWithTransport(GDI, "tran", nil,
		{ CPos.New(19, 2), waypoint23.Location })
	ExtractionTran = result[1]
end

local function LaunchNuke()
	if MissionFinished then return end
	if nodtmpl == nil or not AI.IsAliveAndInWorld(nodtmpl) then return end
	if not nodtmpl.HasProperty("ActivateNukePower") then return end
	Media.PlaySpeechNotification(GDI, "NuclearWarheadApproaching")
	-- Engine binding (twist-of-fate pattern): dot call, target only.
	-- The strike hits the conference building (MISS) at its frozen
	-- cell, even if the building is already rubble by launch time.
	nodtmpl.ActivateNukePower(ConferenceLocation)
end

---@return boolean
local function IsDelegateAboard()
	if ExtractionTran == nil or not AI.IsAliveAndInWorld(ExtractionTran)
		or not ExtractionTran.HasProperty("Passengers") then
		return false
	end
	for _, passenger in ipairs(ExtractionTran.Passengers) do
		if DelegateIds[passenger.ActorID] then
			return true
		end
	end
	return false
end

---@param location cpos
---@return boolean
local function InTouchdown(location)
	return location ~= nil and location.X >= 18 and location.X <= 20
		and location.Y >= 55 and location.Y <= 57
end

--- The extraction Chinook counts as usable only once it has
--- landed in the touchdown zone. While it is still flying in,
--- boarding must not happen: loading a civilian into the
--- airborne transport would teleport him into the plane (and
--- win the mission) before the Chinook even arrives.
local function IsTranLanded()
	if ExtractionTran == nil or not AI.IsAliveAndInWorld(ExtractionTran) then
		return false
	end
	if not ExtractionTran.IsIdle then return false end
	return InTouchdown(ExtractionTran.Location)
end

---@param civilian actor
local function BoardCivilian(civilian)
	if MissionFinished or not IsTranLanded()
		or not ExtractionTran.HasProperty("LoadPassenger")
		or civilian.IsDead or not civilian.IsInWorld then
		return
	end
	-- LoadPassenger requires an idle passenger: cancel the walk and
	-- board on the next tick once the engine has made him idle.
	if not civilian.IsIdle then
		if civilian.HasProperty("Stop") then civilian.Stop() end
		Trigger.AfterDelay(0, function() BoardCivilian(civilian) end)
		return
	end
	-- Cargo passengers are out of the world. Scripted LoadPassenger
	-- does not remove an in-world actor itself, so leave the map
	-- first (frame-end removal) and board on the following tick.
	civilian.IsInWorld = false
	Trigger.AfterDelay(0, function()
		if MissionFinished or civilian.IsDead then return end
		if IsTranLanded() and ExtractionTran.HasProperty("LoadPassenger") then
			ExtractionTran.LoadPassenger(civilian)
		end
	end)
end

--- Civilians already standing in the touchdown zone when the
--- Chinook lands (the entry trigger fired while it was still
--- airborne) get boarded on the next tick.
local function TryBoardWaitingCivilians()
	if MissionFinished or not IsTranLanded() then return end
	for _, civilian in ipairs(Delegates) do
		if not civilian.IsDead and civilian.IsInWorld
			and civilian.HasProperty("Location")
			and InTouchdown(civilian.Location) then
			BoardCivilian(civilian)
		end
	end
	for _, civilian in ipairs(Chans) do
		if not civilian.IsDead and civilian.IsInWorld
			and civilian.HasProperty("Location")
			and InTouchdown(civilian.Location) then
			BoardCivilian(civilian)
		end
	end
end

--- All three CHAN civilians aboard the extraction Chinook
--- (secondary objective; manual or assisted loads both count).
---@return boolean
local function AreChansAboard()
	if ExtractionTran == nil or not AI.IsAliveAndInWorld(ExtractionTran)
		or not ExtractionTran.HasProperty("Passengers") then
		return false
	end
	local aboard = 0
	for _, passenger in ipairs(ExtractionTran.Passengers) do
		if ChanIds[passenger.ActorID] then
			aboard = aboard + 1
		end
	end
	return aboard >= 3
end

local function CheckObjectives()
	if MissionFinished then return end

	TryBoardWaitingCivilians()

	-- Secondary: all three CHANs rescued (checked before the win,
	-- so a final simultaneous load still counts).
	if not ChansCompleted and not ChansFailed and AreChansAboard() then
		ChansCompleted = true
		GDI.MarkCompletedObjective(RescueChans)
	end

	-- Civ. Evac.: a delegate is aboard the extraction Chinook (the
	-- TD event fires once, on the first evacuated civilian). This
	-- also catches a manual load ordered by the player. The win is
	-- delayed by 3 s (see WinPendingAt) so that late boarders --
	-- above all the CHANs for the secondary objective -- still
	-- count; the secondary check above keeps running meanwhile.
	if IsDelegateAboard() then
		if WinPendingAt == nil then
			WinPendingAt = DateTime.GameTime
		end
		if DateTime.GameTime >= WinPendingAt + DateTime.Seconds(3) then
			WinMission()
		end
		return
	end
	WinPendingAt = nil

	-- HouseClass::EndCountDown is 30 s.
	if DateTime.GameTime <= DateTime.Seconds(30) then return end

	if GDI.HasNoRequiredUnits() then
		LoseMission()
	end
end

--- warn: Create Team civvy1 (C4:1, C6:1, C8:1, Move:2). TD recruits
--- the closest free Neutral infantry of each type; they stay Neutral
--- and walk to waypoint 2 (37,3).
local function RecruitCivilians()
	if MissionFinished then return end
	local anchor = CPos.New(28, 3)
	for _, kind in ipairs({ "c4", "c6", "c8" }) do
		local best = nil
		local bestDistance = nil
		for _, actor in ipairs(Neutral.GetActorsByType(kind)) do
			if AI.IsAliveAndInWorld(actor) and actor.HasProperty("Location") then
				local location = actor.Location
				local distance = math.abs(location.X - anchor.X)
					+ math.abs(location.Y - anchor.Y)
				if bestDistance == nil or distance < bestDistance then
					best = actor
					bestDistance = distance
				end
			end
		end
		if best ~= nil and best.HasProperty("Move") then
			best.Move(waypoint2.Location)
		end
	end
end

--- stlt: Create Team stlt (STNK:1, Attack Units:30). The single
--- placed stealth tank near the evac point attacks the evac area.
local function ReleaseAmbush()
	if MissionFinished then return end
	if ambushstnk == nil or not AI.IsAliveAndInWorld(ambushstnk) then return end
	if ambushstnk.HasProperty("Stop") then ambushstnk.Stop() end
	if ambushstnk.HasProperty("Stance") then
		ambushstnk.Stance = "AttackAnything"
	end
	if ambushstnk.HasProperty("AttackMove") then
		ambushstnk.AttackMove(waypoint23.Location, 2)
	end
end

WorldLoaded = function()
	ConferenceLocation = conferencemiss.Location

	GDI = Player.GetPlayer("GDI")
	Nod = Player.GetPlayer("Nod")
	Neutral = Player.GetPlayer("Neutral")

	Camera.Position = Map.CenterOfCell(DefaultCameraPosition.Location)

	InitObjectives(GDI)
	EvacuateDelegates = AddPrimaryObjective(GDI, "evacuate-delegates")
	RescueChans = AddSecondaryObjective(GDI, "rescue-chans")

	SetupInitialStances()

	-- Freeze the delegate keys while they are live (dead-actor rule).
	for _, delegate in ipairs(Delegates) do
		if delegate ~= nil and not delegate.IsDead then
			DelegateIds[delegate.ActorID] = true
		end
	end
	for _, chan in ipairs(Chans) do
		if chan ~= nil and not chan.IsDead then
			ChanIds[chan.ActorID] = true
		end
	end

	-- gdi2: timed GDI reinforcement from the east edge at 180 s
	-- (Hard one minute earlier, mirroring the 60 s earlier nuke).
	local gdi2Delay = TriggerTime(30)
	if Difficulty == "hard" then
		gdi2Delay = TriggerTime(20)
	end
	Trigger.AfterDelay(gdi2Delay, SendGdi2Wave)

	-- yyyy: timed Nod flame-tank wave from the north edge at
	-- 1140 s (19:00 game time; 9:30 real time at Fastest). Hard
	-- comes two minutes earlier at 1020 s (17:00 game time;
	-- 8:30 real time at Fastest), still after the 990 s nuke.
	local yyyyDelay = TriggerTime(190)
	if Difficulty == "hard" then
		yyyyDelay = TriggerTime(170)
	end
	Trigger.AfterDelay(yyyyDelay, SendYyyyWave)

	-- xxxx: the timed nuclear strike at 1050 s on Normal (Hard one
	-- minute earlier, Easy three minutes later), unless delx
	-- cancels it first. Independent of nuk2 (see the file header).
	local timedNukeDelay = TriggerTime(175)
	if Difficulty == "hard" then
		timedNukeDelay = TriggerTime(165)
	elseif Difficulty == "easy" then
		timedNukeDelay = TriggerTime(205)
	end
	Trigger.AfterDelay(timedNukeDelay, function()
		if not TimedNukeCancelled then LaunchNuke() end
	end)

	-- heli: a GDI unit near the evac point calls the Chinook (once).
	AI.OnFirstEntry(FootprintCells({ { 19, 20, 54, 55 } }),
		GDI, SendExtraction, { isFinished = function() return MissionFinished end })

	-- stlt: the stealth-tank ambush springs near the evac point.
	AI.OnFirstEntry(FootprintCells({ { 21, 22, 52, 53 } }),
		GDI, ReleaseAmbush, { isFinished = function() return MissionFinished end })

	-- dzon: crossing the dead-zone line drops the evac flare at
	-- waypoint 25 ('Z').
	AI.OnFirstEntry(ExplicitCells({ { 22, 15 }, { 23, 15 }, { 22, 16 },
		{ 23, 16 }, { 23, 17 } }),
		GDI, function()
			if MissionFinished then return end
			Actor.Create("flare", true, { Owner = GDI, Location = DefaultFlareLocation.Location })
		end, { isFinished = function() return MissionFinished end })

	-- nod2: crossing the line at x 20-21 calls in the E3/JEEP wave.
	AI.OnFirstEntry(FootprintCells({ { 20, 21, 15, 16 } }),
		GDI, SendGdirnf3Wave, { isFinished = function() return MissionFinished end })

	-- nuk2: stepping onto the marked cells nukes the conference,
	-- and the flame-tank wave follows 300 game-seconds later if it
	-- has not already come by the fixed timer above (whichever is
	-- first; SendYyyyWave sends only once).
	AI.OnFirstEntry(FootprintCells({ { 17, 19, 15, 16 } }),
		GDI, function()
			LaunchNuke()
			Trigger.AfterDelay(DateTime.Seconds(300), SendYyyyWave)
		end, { isFinished = function() return MissionFinished end })

	-- delx: stepping onto the line north of it disarms the timed
	-- strike (Destroy Trigger 'XXXX').
	AI.OnFirstEntry(ExplicitCells({ { 12, 13 }, { 13, 13 }, { 14, 13 },
		{ 15, 13 }, { 16, 13 }, { 15, 14 }, { 16, 14 }, { 17, 14 }, { 18, 14 } }),
		GDI, function()
			TimedNukeCancelled = true
		end, { isFinished = function() return MissionFinished end })

	-- warn: the northern civilians set out for waypoint 2.
	AI.OnFirstEntry(ExplicitCells({ { 28, 2 }, { 28, 3 }, { 28, 4 },
		{ 29, 3 }, { 29, 4 } }),
		GDI, RecruitCivilians, { isFinished = function() return MissionFinished end })

	-- Boarding assist: a delegate (or a CHAN, for the secondary
	-- objective) walking into the touchdown cells next to the
	-- landed Chinook gets loaded (TD civilian behaviour; the
	-- player can also load him manually).
	Trigger.OnEnteredFootprint(FootprintCells({ { 18, 20, 55, 57 } }), function(actor)
		if MissionFinished or actor == nil then return end
		for _, civilian in ipairs(Delegates) do
			if actor == civilian then
				BoardCivilian(civilian)
				return
			end
		end
		for _, civilian in ipairs(Chans) do
			if actor == civilian then
				BoardCivilian(civilian)
				return
			end
		end
	end)

	-- A dead CHAN makes the secondary rescue impossible.
	for _, chan in ipairs(Chans) do
		Trigger.OnKilled(chan, function()
			FailChansObjective()
		end)
	end

	-- rnf3: losing the marked flame tank calls the E3/JEEP wave.
	Trigger.OnKilled(renfftnk, function()
		SendGdirnf3Wave()
	end)

	-- renf: killing all nine weakened BadGuy infantry brings the
	-- medium tank from the east edge.
	Trigger.OnAllKilled(RenfInfantry, function()
		SendEastWave({ "mtnk" })
	end)

	-- losc: all three delegates dead -> immediate defeat.
	Trigger.OnAllKilled(Delegates, function()
		LoseMission()
	end)
end

Tick = function()
	CheckObjectives()
end
