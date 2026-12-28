--[[
   Copyright (c) The OpenRA Developers and Contributors
   This file is part of OpenRA, which is free software. It is made
   available to you under the terms of the GNU General Public License
   as published by the Free Software Foundation, either version 3 of
   the License, or (at your option) any later version. For more
   information, see COPYING.
]]

---@param actor actor
IdleHunt = function(actor)
	if actor.HasProperty("Hunt") and not actor.IsDead then
		Trigger.OnIdle(actor, actor.Hunt)
	end
end

---Adds a new mandatory objective, translates it and announces it via in-game chat message.
---@param player player recipient of the objective
---@param description string key of the translation string
---@return number id used to query for the objective later
AddPrimaryObjective = function(player, description)
	local translation = UserInterface.GetFluentMessage(description)
	Media.DisplayMessageToPlayer(player, translation, UserInterface.GetFluentMessage("new-primary-objective"))
	return player.AddObjective(translation, UserInterface.GetFluentMessage("primary"), true)
end

---Adds a new optional objective, translates it and announces it via in-game chat message.
---@param player player recipient of the objective
---@param description string key of the translation string
---@return number id used to query for the objective later
AddSecondaryObjective = function(player, description)
	local translation = UserInterface.GetFluentMessage(description)
	Media.DisplayMessageToPlayer(player, translation, UserInterface.GetFluentMessage("new-secondary-objective"))
	return player.AddObjective(translation, UserInterface.GetFluentMessage("secondary"), false)
end

--- The campaign that mission progress is recorded under until campaigns are defined properly.
CampaignProgressId = "progress"

local DifficultyRank = { easy = 1, normal = 2, hard = 3 }
local MissionOutcomeRecorded = false
local RecordMissionOutcomeInto

---Records the outcome of the current mission in the campaign progress store.
---Called for the player from InitObjectives, so missions need no boilerplate of their own.
---All stored values are strings, as the store only holds text. The mission record has the
---following standard keys:
---completed: "true" once the mission has been won at least once, absent otherwise. A later
---loss never clears it.
---attempts: number of finished attempts (wins and losses), as a string.
---victories: number of times the mission has been won, as a string.
---highestDifficulty: the hardest difficulty the mission was completed on
---("easy" < "normal" < "hard"); an unknown custom difficulty is only recorded while no
---known difficulty has been recorded yet, and never overwrites a known higher one.
---bestTime.<difficulty>: elapsed simulation ticks of the fastest completion on that
---difficulty (for example "bestTime.hard"), as a string. Ticks measure simulation time,
---so they do not vary with the game speed the player chose. Keeping one best time per
---difficulty stops a hard record from being paired with an easy run's time.
---Only these standard keys are updated: any mission-specific keys already in the record
---(for example "score" or "objective.bridgeDestroyed") are preserved unchanged.
---Completion sticks once earned, so replaying a mission can only improve its record.
---The outcome is recorded under the classic progress campaign and, when the mission was
---started from the campaign browser, additionally under that campaign's id -- the id its
---mission graph reads availability from.
---@param won boolean whether the mission was completed successfully
RecordMissionOutcome = function(won)
	-- MissionObjectives.MarkFailed fires OnPlayerLost once per failed primary objective
	-- (e.g. ForceDefeat / Surrender on missions with multiple primary objectives), and
	-- co-op missions call InitObjectives per player. Record at most once per mission run.
	if MissionOutcomeRecorded then
		return
	end

	MissionOutcomeRecorded = true

	local mission = Map.MissionId
	RecordMissionOutcomeInto(CampaignProgressId, mission, won)

	local campaignId = Map.CampaignId
	if campaignId and campaignId ~= "" and campaignId ~= CampaignProgressId then
		RecordMissionOutcomeInto(campaignId, mission, won)
	end
end

---Records the outcome of one mission run into the given campaign's record for the mission.
---Updates only the standard outcome keys and preserves any mission-specific keys.
---@param campaignId string campaign/campaign-progress id to record under
---@param mission string mission id (map folder name)
---@param won boolean whether the mission was completed successfully
RecordMissionOutcomeInto = function(campaignId, mission, won)
	local record = Campaign.ReadMissionData(campaignId, mission)

	record.attempts = tostring((tonumber(record.attempts) or 0) + 1)

	if won then
		record.completed = "true"
		record.victories = tostring((tonumber(record.victories) or 0) + 1)

		local difficulty = Difficulty or "normal"

		local rank = DifficultyRank[difficulty]
		local recordedRank = DifficultyRank[record.highestDifficulty]
		if rank ~= nil then
			if recordedRank == nil or rank > recordedRank then
				record.highestDifficulty = difficulty
			end
		elseif record.highestDifficulty == nil then
			record.highestDifficulty = difficulty
		end

		local timeKey = "bestTime." .. difficulty
		local time = DateTime.GameTime
		local best = tonumber(record[timeKey])
		if best == nil or time < best then
			record[timeKey] = tostring(time)
		end
	end

	Campaign.WriteMissionData(campaignId, mission, record)
end
