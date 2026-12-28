-- Reference branched GDI campaign for Tiberian Dawn.
--
-- The graph below is the campaign's single source of truth: mission order, the
-- alternative gdi04a/b/c branches, their merge into gdi05a, and the optional
-- funpark01 bonus mission. Availability is recomputed from the stored progress
-- records every time the selection screen is built -- nothing about the graph
-- state is persisted besides the per-mission records themselves.
--
-- Linear path:        gdi01 -> gdi02 -> gdi03 -> gdi04a -> gdi05a
-- Alternative branch:                     gdi03 -> gdi04b -|
-- Alternative branch:                     gdi03 -> gdi04c -| (merge: any one suffices)
-- Bonus (optional):   gdi02 + its secondary objective -> funpark01
--
-- The campaign counts as completed once gdi05a is won, even if the alternative
-- branches or the bonus mission were skipped.

local GdiCampaignId = "gdi"

local GdiMissions = {
	{ id = "gdi01", alwaysVisible = true },
	{ id = "gdi02", requires = { "gdi01" } },
	{ id = "gdi03", requires = { "gdi02" } },
	{ id = "gdi04a", requires = { "gdi03" }, metadata = { branch = "a" } },
	{ id = "gdi04b", requires = { "gdi03" }, metadata = { branch = "b" } },
	{ id = "gdi04c", requires = { "gdi03" }, metadata = { branch = "c" } },
	{ id = "gdi05a", requiresAny = { "gdi04a", "gdi04b", "gdi04c" } },
	{
		id = "funpark01",
		requires = { "gdi02" },
		bonus = true,
		objectiveMission = "gdi02",
		objectiveKey = "objective.gdi02_beachhead"
	},
}

local function AllCompleted(completed, ids)
	if not ids then
		return true
	end

	for _, id in ipairs(ids) do
		if not completed[id] then
			return false
		end
	end

	return true
end

local function AnyCompleted(completed, ids)
	if not ids then
		return false
	end

	for _, id in ipairs(ids) do
		if completed[id] then
			return true
		end
	end

	return false
end

--- Computes the selection entries of the GDI campaign from the stored progress
--- records. Returns the entries (in graph order) and whether the campaign as a
--- whole is completed.
function ComputeCampaignEntries(campaignId)
	local records = {}
	local completed = {}
	for _, mission in ipairs(GdiMissions) do
		local record = Campaign.ReadMissionData(campaignId, mission.id)
		records[mission.id] = record
		completed[mission.id] = record.completed == "true"
	end

	local entries = {}
	for _, mission in ipairs(GdiMissions) do
		local available = AllCompleted(completed, mission.requires)
		if mission.requiresAny and not AnyCompleted(completed, mission.requiresAny) then
			available = false
		end
		if mission.objectiveKey and records[mission.objectiveMission][mission.objectiveKey] ~= "true" then
			available = false
		end

		-- A mission is shown once it is available, or once its prerequisite path is done
		-- (unless it is gated on an unmet optional objective, so secret bonus missions stay
		-- hidden until unlocked rather than appearing as unplayable locked entries).
		local visible = mission.alwaysVisible == true or available
		if not mission.objectiveKey then
			if mission.requires and AllCompleted(completed, mission.requires) then
				visible = true
			end
			if mission.requiresAny and AnyCompleted(completed, mission.requiresAny) then
				visible = true
			end
		end

		entries[#entries + 1] = {
			missionId = mission.id,
			available = available,
			bonus = mission.bonus or false,
			visible = visible,
			metadata = mission.metadata or {},
		}
	end

	return entries, completed["gdi05a"] or false
end

--- Shellmap entry point called by the campaign browser with the chosen campaign id.
function StartCampaign(campaignId)
	if campaignId ~= GdiCampaignId then
		return false
	end

	local entries, campaignCompleted = ComputeCampaignEntries(campaignId)
	return CampaignUI.OpenMissionSelect(campaignId, entries, campaignCompleted)
end

--- Mission entry point used by the campaign mission selection screen.
function StartCampaignMission(missionId)
	return Map.StartMission(missionId)
end

--- Post-mission continuation, invoked through MissionData.GameOverCallback after a
--- victory. Inside a campaign it reopens the selection screen; in the classic
--- mission browser (no campaign context) it falls back to the ingame menu.
function CampaignContinue(won)
	if not won then
		return
	end

	local campaignId = Map.CampaignId
	if not campaignId then
		UserInterface.ShowIngameMenu()
		return
	end

	local entries, campaignCompleted = ComputeCampaignEntries(campaignId)
	CampaignUI.OpenMissionSelect(campaignId, entries, campaignCompleted)
end
