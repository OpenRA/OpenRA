--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   as published by the Free Software Foundation, either version 3 of
   the License, or (at your option) any later version. For more
   information, see COPYING.
]]

-- GDI Covert Op "Twist of Fate" (SCG41EA.INI, Scenario 41). The GDI
-- player holds a small recon post in the south-east (2x GTWR,
-- 2x HPAD, tanks/APCs/Jeeps/MSAM and infantry around x48-59,
-- y43-58) with 3000 credits. Nod holds three clusters: the
-- south-west main base (FACT tagged "nuke", TMPL, HAND, AFLD,
-- HPADs, SAMs/GUNs/OBLIs -- no PROC placed, the two [Base] PROC
-- sites are built by the AI), the north-west outpost (HQ tagged
-- "airx", NUKE, OBLI, NUK2, GUN) and the north-east base (FACT
-- tagged "boom", HPAD, SAM, NUK2s, GUNs, OBLI). The full
-- economy/production/AI lives in twist-of-fate-AI.lua.
--
-- Original time unit is 6 s per Time step (HouseClass::AI,
-- TriggerTime = TICKS_PER_MINUTE/10). [Triggers] mapping:
--   gdar    Destroyed, Persist=1 on the six SAMs tagged "gdar"
--           (sam1-sam6 in map.yaml) -> Airstrike granted once all
--           six are destroyed + secondary objective done. The
--           seventh SAM (north-east base) is untagged.
--   nukx    Destroyed on TMPL (6,51) -> Dstry Trig 'YYYY'.
--   dzon    Time 45 -> DZ flare at waypoint 25; coupled to the
--           MCV arrival (reporter decision 2026-12-22: flare
--           appears together with the convoy, early or at the
--           300 s fallback, instead of at a fixed 270 s).
--   yyyy    Time 1200, Nuclear Missile, Persist=2 -> temple nuke
--           every 7200 s while a live TMPL stands (in practice
--           inert: the absolute first tick is two hours out and
--           the Temple is placed from the start, unlike
--           hells-fury's tpl2 -- see the mission review).
--   win     All Destr. BadGuy (Tick check, STNK counts via
--           rules.yaml MustBeDestroyed).
--   lose    All Destr. GoodGuy with the 30 s EndCountDown.
--   boom    Destroyed on the north-east FACT -> Reinforce team
--           airstk2 (A10 x4) once.
--   xxxx    Time 200, Persist=2 -> Reinforce team airstrk
--           (A10 x2) every 1200 s until airx destroys it.
--   airx    Destroyed on HQ (11,3) -> Dstry Trig 'XXXX'.
--   cnst    Time 50 -> Reinforce team mcv (MCV) at 300 s, Move
--           WP0->1->2->3->4 (GoodGuy Edge=North: entry at the
--           north edge below WP0, never inside a base).
--   nuke    Attacked on FACT (6,57) -> Nuclear Missile once.
--   divr    Attacked on the four GUNs tagged "divr" ->
--           Reinforce team helieng once (E6 x3 + TRAN, Unload
--           at WP11, Attack Base). The empty TRAN stays parked
--           at the landing zone (no touch-and-go).
--   ramb    Player Enters (20 cells) -> Reinforce team arnie
--           once (RMBO + TRAN, Unload at WP12, Attack Base).
--   prod    Time 120 -> Nod production from 720 s.
--   auto    Time 160 -> Nod autocreate teams from 960 s.
-- A10 reinforcements are ported as TargetAirstrike strikes
-- (nod09 pattern): the original teams spawn A10 aircraft that
-- bomb a target and leave; SquadSize in rules.yaml carries the
-- team compositions (airstrk x2, airstk2 x4).
--
-- Shared with twist-of-fate-AI.lua: MissionFinished, StartNodAI,
-- StartNodProduction, ActivateNodAutocreate.

MissionFinished = false

local AI = CampaignAI

-- gdar: the six SAM sites tagged "gdar" in the INI, named
-- sam1-sam6 in map.yaml (INI order 016-020, 044).
local GdarSams = { sam1, sam2, sam3, sam4, sam5, sam6 }
-- divr: the four GUN sites tagged "divr" (INI 045-048).
local DivrGuns = { divrGun1, divrGun2, divrGun3, divrGun4 }

local GDI
local Nod
local EliminateNod
local DestroySams
local DestroyTemple
local AirstrikeGranted = false
local TempleObjectiveDone = false
local XxxxCancelled = false
local YyyyCancelled = false
local NukeFired = false
local DivrSent = false
local ArnieSent = false
local BoomSent = false
local AstkLoopProxy
local AstkBoomProxy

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
	-- Covert-ops Area Guard semantics (bad-neighborhood/gdicov3):
	-- pickets hold their posts on Defend; the alert-gated
	-- IdleDefense in twist-of-fate-AI.lua keeps them from
	-- walking off toward distant enemies until a Nod base box
	-- is alerted by first damage inside it.
	Utils.Do(Nod.GetGroundAttackers(), SetDefendStance)
end

-- Target priorities for Nod strikes (gdi15a pattern, shared by
-- the temple nuke and the A10 strikes): production/economy
-- buildings first, then the MCV, then the nearest GDI ground
-- attacker to the anchor.
local NukePriorities = {
	fact = 100, proc = 90, weap = 80, hpad = 70, hand = 60,
	afld = 60, pyle = 60, nuk2 = 50, nuke = 50, silo = 40,
	hq = 40, eye = 40, fix = 30,
}

---@param a actor
---@param b actor
---@return boolean
local function KeyLess(a, b)
	local keyA = a.ActorID
	local keyB = b.ActorID
	if type(keyA) == "number" and type(keyB) == "number" then return keyA < keyB end
	return tostring(keyA) < tostring(keyB)
end

local function FindStrikeTarget()
	local best = nil
	local bestPriority = nil
	for _, actor in ipairs(GDI.GetActors()) do
		if AI.IsAliveAndInWorld(actor) then
			local priority = NukePriorities[actor.Type]
			if priority == nil and actor.HasProperty("Building") then
				priority = 20
			end
			if priority ~= nil then
				if best == nil or priority > bestPriority
					or (priority == bestPriority and KeyLess(actor, best)) then
					best, bestPriority = actor, priority
				end
			end
		end
	end
	if best ~= nil then return best end

	for _, actor in ipairs(GDI.GetActorsByType("mcv")) do
		if AI.IsAliveAndInWorld(actor) then return actor end
	end

	-- Fallback: the GDI ground attacker nearest the Temple.
	local anchorX, anchorY = 0, 0
	if nodTmpl ~= nil and AI.IsAliveAndInWorld(nodTmpl) and nodTmpl.HasProperty("Location") then
		anchorX, anchorY = nodTmpl.Location.X, nodTmpl.Location.Y
	end
	local nearest = nil
	local bestDistance = nil
	for _, actor in ipairs(GDI.GetGroundAttackers()) do
		if AI.IsAliveAndInWorld(actor) and actor.HasProperty("Location") then
			local dx = actor.Location.X - anchorX
			local dy = actor.Location.Y - anchorY
			local distance = dx * dx + dy * dy
			if bestDistance == nil or distance < bestDistance
				or (distance == bestDistance and KeyLess(actor, nearest)) then
				nearest, bestDistance = actor, distance
			end
		end
	end
	return nearest
end

local function LaunchTempleNuke()
	if MissionFinished then return end
	if nodTmpl == nil or not AI.IsAliveAndInWorld(nodTmpl) then return end
	if not nodTmpl.HasProperty("ActivateNukePower") then return end
	local target = FindStrikeTarget()
	if target == nil or not target.HasProperty("Location") then return end
	Media.PlaySpeechNotification(GDI, "NuclearWarheadApproaching")
	nodTmpl.ActivateNukePower(target.Location)
end

---@param proxy actor
local function LaunchAirstrike(proxy)
	if MissionFinished or proxy == nil then return end
	if not AI.IsAliveAndInWorld(proxy) or not proxy.HasProperty("TargetAirstrike") then return end
	local target = FindStrikeTarget()
	if target == nil or not target.HasProperty("Location") then return end
	-- TargetAirstrike takes a WPos (AirstrikeProperties.cs);
	-- passing the CPos Location raised "Unable to convert
	-- parameter 0 to WPos" (playtest 2026-12-22, fatal).
	proxy.TargetAirstrike(Map.CenterOfCell(target.Location), Angle.SouthEast)
end

-- Transport teams (helieng/arnie): the TRAN enters at the
-- BadGuy (West) house edge, unloads at the waypoint, and stays
-- parked there -- no exit path (an empty transport must not
-- touch-and-go; the rules keep it out of all-destroyed
-- accounting). Cargo then attacks the GDI post; engineers
-- capture what they can (CA.CaptureWithEngineers needs no
-- context), everyone else AttackMoves the post anchor.
local GdiPostAnchor = CPos.New(55, 56)

---@param unit actor
local function OrderTransportPassenger(unit)
	if unit == nil or not AI.IsAlive(unit) then return end
	if unit.HasProperty("Stop") then unit.Stop() end
	if unit.HasProperty("Stance") then unit.Stance = "AttackAnything" end
	if unit.HasProperty("Capture") then
		AI.CaptureWithEngineers({ unit }, GDI, {
			---@param capturer actor
			onNoTarget = function(capturer)
				if AI.IsAliveAndInWorld(capturer) and capturer.HasProperty("AttackMove") then
					capturer.AttackMove(GdiPostAnchor, 2)
				end
			end,
		})
	elseif unit.HasProperty("AttackMove") then
		unit.AttackMove(GdiPostAnchor, 2)
	end
end

---@param cargoTypes any
---@param unloadCell cpos
local function SendTransportTeam(cargoTypes, unloadCell)
	if MissionFinished then return end
	Media.PlaySpeechNotification(GDI, "BaseAttack")
	-- No exit path: the empty TRAN stays parked at the unload
	-- waypoint (gdi09/gdicov3 empty-transport pattern). Cargo
	-- orders ride OnPassengerExited, deferred one tick because
	-- the callback fires before the passenger joins the world
	-- (gdi13a chn1 pattern).
	local result = Reinforcements.ReinforceWithTransport(Nod, "tran", cargoTypes,
		{ CPos.New(2, 32), unloadCell })
	local tran = result[1]
	Trigger.OnPassengerExited(tran, function(_, passenger)
		if MissionFinished or passenger == nil or passenger.IsDead then return end
		Trigger.AfterDelay(0, function()
			if MissionFinished then return end
			OrderTransportPassenger(passenger)
		end)
	end)
end

local McvSent = false

local function SendMcvTeam()
	if MissionFinished or McvSent then return end
	McvSent = true
	Media.PlaySpeechNotification(GDI, "Reinforce")
	-- Team mcv (MCV x1; Move WP0->1->2->3->4). GoodGuy's edge is
	-- North: the convoy enters at the north edge cell below WP0
	-- (56,3) -- never spawned inside a base (gdicov3 round 2/5)
	-- -- then drives WP0 (56,3) -> WP1 (55,17) -> WP2 (49,17) ->
	-- WP3 (50,46) -> WP4 (57,54), beside the player's GTWRs.
	Reinforcements.Reinforce(GDI, { "mcv" },
		{ CPos.New(56, 2), waypoint0.Location, waypoint1.Location,
			waypoint2.Location, waypoint3.Location, waypoint4.Location }, 25, function()
			Media.PlaySpeechNotification(GDI, "Reinforce")
		end)
	-- Drop-zone flare at waypoint 25 with the convoy (dzon,
	-- coupled to the MCV arrival; see the header).
	Actor.Create("flare", true, { Owner = GDI, Location = DefaultFlareLocation.Location })
end

-- Early MCV (reporter playtest 2026-12-22): if the player
-- has already destroyed every Nod unit along the convoy
-- route, the MCV comes immediately instead of waiting for
-- the cnst tick at 300 s. The route is the WP0-WP4 polyline;
-- a corridor of radius 3 cells around it must be free of
-- live Nod ground units. The 300 s timer stays as fallback.
local McvRouteSegments = {
	{ 56, 3, 55, 17 },
	{ 55, 17, 49, 17 },
	{ 49, 17, 50, 46 },
	{ 50, 46, 57, 54 },
}
local McvCorridorRadiusSquared = 9

---@return boolean
local function McvRouteIsClear()
	for _, unit in ipairs(Nod.GetGroundAttackers()) do
		if AI.IsAliveAndInWorld(unit) and unit.HasProperty("Location") then
			local ux, uy = unit.Location.X, unit.Location.Y
			for _, seg in ipairs(McvRouteSegments) do
				local x1, y1, x2, y2 = seg[1], seg[2], seg[3], seg[4]
				local dx, dy = x2 - x1, y2 - y1
				local lengthSquared = dx * dx + dy * dy
				local t = lengthSquared > 0
					and ((ux - x1) * dx + (uy - y1) * dy) / lengthSquared or 0
				if t < 0 then t = 0 elseif t > 1 then t = 1 end
				local px, py = x1 + t * dx, y1 + t * dy
				local ddx, ddy = ux - px, uy - py
				if ddx * ddx + ddy * ddy <= McvCorridorRadiusSquared then
					return false
				end
			end
		end
	end
	return true
end

local function ScheduleEarlyMcvPoll()
	---@param delaySeconds integer
	local function schedule(delaySeconds)
		Trigger.AfterDelay(DateTime.Seconds(delaySeconds), function()
			if MissionFinished or McvSent then return end
			if McvRouteIsClear() then
				SendMcvTeam()
				return
			end
			schedule(5)
		end)
	end
	schedule(5)
end

local function ScheduleRepeatingAirstrike()
	---@param delaySeconds integer
	local function schedule(delaySeconds)
		Trigger.AfterDelay(DateTime.Seconds(delaySeconds), function()
			if MissionFinished or XxxxCancelled then return end
			LaunchAirstrike(AstkLoopProxy)
			if not MissionFinished and not XxxxCancelled then
				schedule(1200)
			end
		end)
	end
	schedule(1200)
end

local function ScheduleRepeatingNuke()
	---@param delaySeconds integer
	local function schedule(delaySeconds)
		Trigger.AfterDelay(DateTime.Seconds(delaySeconds), function()
			if MissionFinished or YyyyCancelled then return end
			LaunchTempleNuke()
			if not MissionFinished and not YyyyCancelled then
				schedule(7200)
			end
		end)
	end
	schedule(7200)
end

local function CheckObjectives()
	if MissionFinished then return end

	if Nod.HasNoRequiredUnits() then
		MissionFinished = true
		if not TempleObjectiveDone then
			TempleObjectiveDone = true
			GDI.MarkCompletedObjective(DestroyTemple)
		end
		GDI.MarkCompletedObjective(EliminateNod)
		return
	end

	-- HouseClass::EndCountDown is 30 s.
	if DateTime.GameTime > DateTime.Seconds(30) and GDI.HasNoRequiredUnits() then
		MissionFinished = true
		GDI.MarkFailedObjective(EliminateNod)
	end
end

-- ramb footprints decoded from [CellTriggers] (cell = y*64 + x):
-- y22 x35; y23 x33-36; y24 x33-35; y25 x33-34; y27 x32-33;
-- y28 x32-33; y29 x31-33; y30 x31-33 (20 cells, the approach
-- south of the north-east base).
local RambCells = {
	CPos.New(35, 22),
	CPos.New(33, 23), CPos.New(34, 23), CPos.New(35, 23), CPos.New(36, 23),
	CPos.New(33, 24), CPos.New(34, 24), CPos.New(35, 24),
	CPos.New(33, 25), CPos.New(34, 25),
	CPos.New(32, 27), CPos.New(33, 27),
	CPos.New(32, 28), CPos.New(33, 28),
	CPos.New(31, 29), CPos.New(32, 29), CPos.New(33, 29),
	CPos.New(31, 30), CPos.New(32, 30), CPos.New(33, 30),
}

WorldLoaded = function()
	GDI = Player.GetPlayer("GDI")
	Nod = Player.GetPlayer("Nod")

	-- Original [GoodGuy] credits: 30 -> 3000 (every difficulty;
	-- the Nod bot start cash is set in twist-of-fate-AI.lua).
	GDI.Cash = 3000

	Camera.Position = Map.CenterOfCell(DefaultCameraPosition.Location)

	InitObjectives(GDI)
	EliminateNod = AddPrimaryObjective(GDI, "eliminate-nod")
	DestroySams = AddSecondaryObjective(GDI, "destroy-sams")
	-- The Temple is placed from the start (tag nukx): the
	-- secondary objective exists immediately and completes
	-- when no live Nod Temple remains (Tick poll below).
	DestroyTemple = AddSecondaryObjective(GDI, "destroy-temple")
	StartNodAI(GDI, Nod)
	SetupInitialStances()


	AstkLoopProxy = Actor.Create("AstkLoop", true, { Owner = Nod })
	AstkBoomProxy = Actor.Create("AstkBoom", true, { Owner = Nod })

	-- prod: Time 120 -> Nod production from 720 s.
	Trigger.AfterDelay(TriggerTime(120), StartNodProduction)

	-- auto: Time 160 -> Nod autocreate teams from 960 s.
	Trigger.AfterDelay(TriggerTime(160), ActivateNodAutocreate)

	-- cnst: Time 50 -> the MCV reinforcement at 300 s, or
	-- earlier once the route corridor is clear (see above).
	Trigger.AfterDelay(TriggerTime(50), SendMcvTeam)
	ScheduleEarlyMcvPoll()

	-- The dzon flare is created by SendMcvTeam (coupled to
	-- the MCV arrival) -- no separate timer here.

	-- xxxx: Time 200, Persist=2 -> A10 x2 every 1200 s until
	-- airx (the tagged HQ destroyed) cancels the loop.
	ScheduleRepeatingAirstrike()
	Trigger.OnKilled(airxHq, function()
		if MissionFinished then return end
		XxxxCancelled = true
	end)

	-- yyyy: Time 1200, Persist=2 -> temple nuke every 7200 s
	-- (practically inert, see the header) until nukx.
	ScheduleRepeatingNuke()
	Trigger.OnKilled(nodTmpl, function()
		if MissionFinished then return end
		YyyyCancelled = true
	end)

	-- boom: the tagged north-east FACT destroyed -> team
	-- airstk2 (A10 x4) once.
	Trigger.OnKilled(boomFact, function()
		if MissionFinished or BoomSent then return end
		BoomSent = true
		LaunchAirstrike(AstkBoomProxy)
	end)

	-- nuke: Attacked on the tagged south-west FACT -> temple
	-- nuke once (Persist=0: first damage of any kind; the shot
	-- falls away if the Temple is already dead).
	Trigger.OnDamaged(nukeFact, function(self, attacker, damage)
		if MissionFinished or NukeFired then return end
		if damage == nil or damage <= 0 then return end
		if self == nil or self.IsDead then return end
		if attacker == nil or attacker.Owner ~= GDI then return end
		NukeFired = true
		LaunchTempleNuke()
	end)

	-- divr: Attacked on any of the four tagged GUNs -> team
	-- helieng once (E6 x3 + TRAN, Unload at WP11 (36,59),
	-- Attack Base; the TRAN stays parked there).
	for _, gun in ipairs(DivrGuns) do
		Trigger.OnDamaged(gun, function(self, _, damage)
			if MissionFinished or DivrSent then return end
			if damage == nil or damage <= 0 then return end
			if self == nil or self.IsDead then return end
			DivrSent = true
			SendTransportTeam({ "e6", "e6", "e6" }, waypoint11.Location)
		end)
	end

	-- ramb: Player Enters (20 cells south of the north-east
	-- base) -> team arnie once (RMBO + TRAN, Unload at WP12
	-- (48,60), Attack Base; the TRAN stays parked there).
	AI.OnFirstEntry(RambCells, GDI, function()
		if MissionFinished or ArnieSent then return end
		ArnieSent = true
		SendTransportTeam({ "rmbo" }, waypoint12.Location)
	end, {
		isFinished = function() return MissionFinished end,
	})

	-- gdar: all six tagged SAMs destroyed -> secondary
	-- objective and the (single) player airstrike grant.
	Trigger.OnAllKilled(GdarSams, function()
		if MissionFinished or AirstrikeGranted then return end
		AirstrikeGranted = true
		GDI.MarkCompletedObjective(DestroySams)
		Actor.Create("airstrike.proxy", true, { Owner = GDI })
	end)
end

Tick = function()
	CheckObjectives()

	-- destroy-temple: completes when no live TMPL remains
	-- (a rebuilt Temple does not reopen it -- TD secondary-
	-- objective semantics).
	if not MissionFinished and not TempleObjectiveDone then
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
