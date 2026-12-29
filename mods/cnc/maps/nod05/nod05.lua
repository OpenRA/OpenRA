-- Nod mission 05: Warthog Hunt (SCB05EA)
--
-- Shared with nod05-AI.lua: MissionFinished, InitAI, SendGDIWave,
-- SendGDIPatrol, AllGDIHunt.

---@type boolean
MissionFinished = false

---@type player
local Nod
---@type player
local GDI

---@type integer
local BuildSamObjective
---@type integer
local DestroyGDI
---@type integer
local GDIObjective

---@type boolean
local SamBuilt = false
---@type integer
local NextSamCheck = 0
---@type boolean
local YyyyCancelled = false
---@type boolean
local ZzzzCancelled = false
---@type boolean
local XxxxCancelled = false
---@type boolean
local Atk1Triggered = false
---@type boolean
local Atk5Triggered = false
---@type boolean
local Alerted = false

---@type table<string, { gdi10Cargo: integer }>
local DifficultySettings = {
	easy = { gdi10Cargo = 4 },
	normal = { gdi10Cargo = 5 },
	hard = { gdi10Cargo = 5 },
}

---@return { gdi10Cargo: integer }
local function Settings()
	return DifficultySettings[Difficulty or "normal"] or DifficultySettings.normal
end

---@return integer
local function SamGoal()
	return Difficulty == "hard" and 3 or 1
end

---@type string[]
local NodUnitsVehicle = { "bike", "bike", "bggy", "ltnk", "bike", "bike" }
---@type string[]
local NodUnitsRocket = { "e1", "e1", "e1", "e1" }
---@type string[]
local NodUnitsGunner = { "e3", "e3", "e3", "e3" }

---@type { [1]: string, [2]: integer }[]
local GDI1Composition = { { "e1", 3 }, { "e2", 1 } }
---@type { [1]: string, [2]: integer }[]
local GDI2Composition = { { "e1", 2 }, { "e2", 1 } }
---@type { [1]: string, [2]: integer }[]
local GDI3Composition = { { "jeep", 1 } }
---@type { [1]: string, [2]: integer }[]
local GDI4Composition = { { "mtnk", 1 } }
---@type { [1]: string, [2]: integer }[]
local GDI12Composition = { { "mtnk", 1 } }

---@type actor[]
local GDI1Route = { waypoint0, waypoint1, waypoint2 }
---@type actor[]
local GDI2Route = { waypoint0, waypoint1, waypoint3, waypoint4, waypoint5 }
---@type actor[]
local GDI3Route = { waypoint0, waypoint1, waypoint2 }
---@type actor[]
local GDI4Route = { waypoint0, waypoint1, waypoint3, waypoint4, waypoint5 }
---@type actor[]
local GDI5Route = { waypoint0, waypoint1, waypoint3, waypoint1, waypoint6 }
---@type actor[]
local GDI12Route = { waypoint0, waypoint1, waypoint3, waypoint11, waypoint12 }

-- atk1: y16 x50-54 (5), y15 x50-54 (5). Original CellTrigger list 1078-1074,
-- 1014-1010. This is deliberately not the atk5 footprint.
---@type cpos[]
local Atk1Cells = {
	CPos.New(54, 16), CPos.New(53, 16), CPos.New(52, 16), CPos.New(51, 16), CPos.New(50, 16),
	CPos.New(54, 15), CPos.New(53, 15), CPos.New(52, 15), CPos.New(51, 15), CPos.New(50, 15),
}

-- atk5: 2122,2121,2120, 2057,2056,2055, 1992,1991,1990.
---@type cpos[]
local Atk5Cells = {
	CPos.New(10, 33), CPos.New(9, 33), CPos.New(8, 33),
	CPos.New(9, 32), CPos.New(8, 32), CPos.New(7, 32),
	CPos.New(8, 31), CPos.New(7, 31), CPos.New(6, 31),
}

-- dely: y30 x21-29 (9), y29 x22-29 (8).
---@type cpos[]
local DelyCells = {
	CPos.New(29, 30), CPos.New(28, 30), CPos.New(27, 30), CPos.New(26, 30),
	CPos.New(25, 30), CPos.New(24, 30), CPos.New(23, 30), CPos.New(22, 30),
	CPos.New(21, 30),
	CPos.New(29, 29), CPos.New(28, 29), CPos.New(27, 29), CPos.New(26, 29),
	CPos.New(25, 29), CPos.New(24, 29), CPos.New(23, 29), CPos.New(22, 29),
}

-- delz: y27 x24-29 (6), y26 x24-29 (6).
---@type cpos[]
local DelzCells = {
	CPos.New(29, 27), CPos.New(28, 27), CPos.New(27, 27),
	CPos.New(26, 27), CPos.New(25, 27), CPos.New(24, 27),
	CPos.New(29, 26), CPos.New(28, 26), CPos.New(27, 26),
	CPos.New(26, 26), CPos.New(25, 26), CPos.New(24, 26),
}

-- hunt is attached to FACT, PROC, PYLE, NUKE, NUKE and WEAP only.
---@type actor[]
local HuntTargets = { Factory, Refinery, Barracks, Plant1, Plant2, Yard }

---@param units actor[]
local function PrepareNodUnits(units)
	Utils.Do(units, function(unit)
		if unit.HasProperty("Stance") then
			unit.Stance = "Defend"
		end
	end)
end

---@param companions { [1]: string, [2]: integer }[]
---@param route actor[]
---@param baseAttack boolean
local function SendWave(companions, route, baseAttack)
	if MissionFinished then return end
	SendGDIWave(companions, route, true, baseAttack)
end

---@param companions { [1]: string, [2]: integer }[]
---@param route actor[]
---@param baseAttack boolean
---@param delay integer
---@param cancelled fun(): boolean
local function SendRepeatingWave(companions, route, baseAttack, delay, cancelled)
	if MissionFinished or cancelled() then return end
	SendGDIWave(companions, route, true, baseAttack)
	Trigger.AfterDelay(DateTime.Seconds(delay), function()
		SendRepeatingWave(companions, route, baseAttack, delay, cancelled)
	end)
end

---@return wpos|nil
local function A10Target()
	for _, unit in ipairs(Nod.GetGroundAttackers()) do
		if not unit.IsDead and unit.IsInWorld then
			return unit.CenterPosition
		end
	end

	for _, actor in ipairs(Nod.GetActors()) do
		if not actor.IsDead and actor.IsInWorld then
			return actor.CenterPosition
		end
	end
end

-- xxxx: Time 100 = 600 s, Reinforce gdi13 (A10 x1), persistent. delx cancels
-- it when the GDI HQ is destroyed. AirstrikePower's TargetAirstrike is the
-- engine path that gives AttackBomber a target; a plain Reinforce would only
-- fly the plane over the map without bombing.
local function SendA10()
	if MissionFinished or XxxxCancelled then return end

	if CommCenter.IsDead or not CommCenter.IsInWorld
		or CommCenter.Owner ~= GDI or not CommCenter.HasProperty("TargetAirstrike") then
		XxxxCancelled = true
		return
	end

	local target = A10Target()
	if target ~= nil then
		CommCenter.TargetAirstrike(target, Angle.NorthEast + Angle.New(16))
	end

	Trigger.AfterDelay(DateTime.Seconds(600), SendA10)
end

-- atk1: Player Enters (50-54,15-16) -> Reinforce gdi10
-- (E2 x5 + TRAN, Move 9, Unload 9, Move 10, Attack Units).
local function SendGDI10()
	if MissionFinished or Atk1Triggered then return end
	Atk1Triggered = true

	local cargo = {}
	for _ = 1, Settings().gdi10Cargo do
		table.insert(cargo, "e2")
	end

	local deployed = Reinforcements.ReinforceWithTransport(GDI, "tran", cargo,
		{ CPos.New(52, 11), waypoint9.Location }, { waypoint10.Location },
		function(transport, passengers)
			transport.UnloadPassengers()
			Trigger.AfterDelay(DateTime.Seconds(2), function()
				if MissionFinished then return end
				Utils.Do(passengers, function(unit)
					if unit.IsInWorld and not unit.IsDead then
						if unit.HasProperty("Stance") then
							unit.Stance = "AttackAnything"
						end
						IdleHunt(unit)
					end
				end)
			end)
		end)
	local transport = deployed[1]

	Trigger.AfterDelay(DateTime.Seconds(60), function()
		if transport ~= nil and not transport.IsDead and transport.IsInWorld then
			transport.Destroy()
		end
	end)
end

-- atk5: Player Enters (6-10,31-33) -> Create Team gdi12 (MTNK x1,
-- 0,1,3,11,12, Attack Units).
local function SendGDI12()
	if MissionFinished or Atk5Triggered then return end
	Atk5Triggered = true
	SendWave(GDI12Composition, GDI12Route, false)
end

---@param _ any
---@param discoverer any
local function OnTowerDiscovered(_, discoverer)
	if MissionFinished or Alerted or discoverer ~= Nod then return end
	Alerted = true
	AllGDIHunt()
end

---@param a actor
---@param id integer
local function OnAtk1Entered(a, id)
	if MissionFinished or a.Owner ~= Nod or Atk1Triggered then return end
	Trigger.RemoveFootprintTrigger(id)
	SendGDI10()
end

---@param a actor
---@param id integer
local function OnAtk5Entered(a, id)
	if MissionFinished or a.Owner ~= Nod or Atk5Triggered then return end
	Trigger.RemoveFootprintTrigger(id)
	SendGDI12()
end

---@param a actor
---@param id integer
local function OnDelyEntered(a, id)
	if MissionFinished or a.Owner ~= Nod then return end
	YyyyCancelled = true
	Trigger.RemoveFootprintTrigger(id)
end

---@param a actor
---@param id integer
local function OnDelzEntered(a, id)
	if MissionFinished or a.Owner ~= Nod then return end
	ZzzzCancelled = true
	Trigger.RemoveFootprintTrigger(id)
end

WorldLoaded = function()
	Nod = Player.GetPlayer("Nod")
	GDI = Player.GetPlayer("GDI")

	Nod.Cash = 5000
	GDI.Cash = 2000

	Camera.Position = UnitsEntry.CenterPosition

	InitObjectives(Nod)
	BuildSamObjective = AddPrimaryObjective(Nod,
		Difficulty == "hard" and "build-three-sam-sites" or "build-sam-site")
	DestroyGDI = AddPrimaryObjective(Nod, "destroy-gdi-base")
	GDIObjective = AddPrimaryObjective(GDI, "")

	Media.PlaySpeechNotification(Nod, "Reinforce")
	PrepareNodUnits(Reinforcements.Reinforce(Nod, NodUnitsVehicle,
		{ UnitsEntry.Location, UnitsRallyVehicle.Location }, 1))
	PrepareNodUnits(Reinforcements.Reinforce(Nod, NodUnitsRocket,
		{ UnitsEntry.Location, UnitsRallyRocket.Location }, 50))
	PrepareNodUnits(Reinforcements.Reinforce(Nod, NodUnitsGunner,
		{ UnitsEntry.Location, UnitsRallyGunner.Location }, 50))

	Trigger.AfterDelay(DateTime.Seconds(6), function()
		if MissionFinished then return end
		PrepareNodUnits(Reinforcements.Reinforce(Nod, { "mcv" },
			{ UnitsEntry.Location, UnitsRallyMCV.Location }))
	end)

	-- grd1 at 12 s; gdi5 is the two-JEEP patrol, not the gdi6 team.
	Trigger.AfterDelay(DateTime.Seconds(12), function()
		if MissionFinished then return end
		SendGDIPatrol(GDI5Route)
	end)

	-- atk2 at 420 s.
	Trigger.AfterDelay(DateTime.Seconds(420), function()
		SendWave(GDI1Composition, GDI1Route, false)
	end)

	-- yyyy at 540 s, persistent; dely stops it.
	Trigger.AfterDelay(DateTime.Seconds(540), function()
		SendRepeatingWave(GDI2Composition, GDI2Route, true, 540, function() return YyyyCancelled end)
	end)

	-- xxxx at 600 s, persistent; delx stops it.
	Trigger.AfterDelay(DateTime.Seconds(600), SendA10)

	-- atk6 and zzzz both at 900 s.
	Trigger.AfterDelay(DateTime.Seconds(900), function()
		SendWave(GDI4Composition, GDI4Route, true)
	end)
	Trigger.AfterDelay(DateTime.Seconds(900), function()
		SendRepeatingWave(GDI1Composition, GDI1Route, false, 900, function() return ZzzzCancelled end)
	end)

	-- atk3 at 1140 s and atk4 at 1560 s.
	Trigger.AfterDelay(DateTime.Seconds(1140), function()
		SendWave(GDI2Composition, GDI2Route, true)
	end)
	Trigger.AfterDelay(DateTime.Seconds(1560), function()
		SendWave(GDI3Composition, GDI3Route, true)
	end)

	Trigger.OnEnteredFootprint(Atk1Cells, OnAtk1Entered)
	Trigger.OnEnteredFootprint(Atk5Cells, OnAtk5Entered)
	Trigger.OnEnteredFootprint(DelyCells, OnDelyEntered)
	Trigger.OnEnteredFootprint(DelzCells, OnDelzEntered)

	Trigger.OnDiscovered(Tower1, OnTowerDiscovered)
	Trigger.OnDiscovered(Tower2, OnTowerDiscovered)

	Trigger.OnAllKilled(HuntTargets, function()
		if MissionFinished then return end
		AllGDIHunt()
	end)

	Trigger.OnKilled(CommCenter, function()
		if MissionFinished then return end
		XxxxCancelled = true
	end)

	InitAI()
end

Tick = function()
	if MissionFinished then return end

	if DateTime.GameTime > DateTime.Seconds(2) and Nod.HasNoRequiredUnits() then
		MissionFinished = true
		Nod.MarkFailedObjective(DestroyGDI)
		GDI.MarkCompletedObjective(GDIObjective)
		return
	end

	-- win2: Built It 10 (SAM), Allow Win, BadGuy. One SAM unlocks the win;
	-- the original does not require three. Checking once a second is enough.
	if not SamBuilt and DateTime.GameTime >= NextSamCheck then
		NextSamCheck = DateTime.GameTime + DateTime.Seconds(1)
		if #Nod.GetActorsByType("sam") >= SamGoal() then
			SamBuilt = true
			Nod.MarkCompletedObjective(BuildSamObjective)
		end
	end

	if SamBuilt and GDI.HasNoRequiredUnits() then
		MissionFinished = true
		Nod.MarkCompletedObjective(DestroyGDI)
	end
end
