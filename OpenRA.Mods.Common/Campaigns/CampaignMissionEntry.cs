#region Copyright & License Information
/*
 * Copyright (c) The OpenRA Developers and Contributors
 * This file is part of OpenRA, which is free software. It is made
 * available to you under the terms of the GNU General Public License
 * as published by the Free Software Foundation, either version 3 of
 * the License, or (at your option) any later version. For more
 * information, see COPYING.
 */
#endregion

using System.Collections.Generic;

namespace OpenRA.Mods.Common.Campaigns
{
	/// <summary>
	/// One mission of a campaign as presented by a mission selection screen.
	/// Availability, visibility and bonus flag plus custom metadata are computed by the
	/// campaign's Lua script when the view is created; the map preview and the progress
	/// record are filled in by the engine from the map cache and a single
	/// <see cref="CampaignProgressStore.ReadAllMissions"/> read. Nothing here is persisted
	/// redundantly: the progress record stays the only stored per-mission state.
	/// </summary>
	public sealed class CampaignMissionEntry
	{
		public CampaignMissionEntry(
			string missionId,
			MapPreview mapPreview,
			IReadOnlyDictionary<string, string> progressRecord,
			bool isCompleted,
			bool isAvailable,
			bool isBonus,
			bool isVisible,
			IReadOnlyDictionary<string, string> customMetadata)
		{
			MissionId = missionId;
			MapPreview = mapPreview;
			ProgressRecord = progressRecord;
			IsCompleted = isCompleted;
			IsAvailable = isAvailable;
			IsBonus = isBonus;
			IsVisible = isVisible;
			CustomMetadata = customMetadata;
		}

		/// <summary>Map folder/file name, as listed in missions.yaml.</summary>
		public string MissionId { get; }

		public MapPreview MapPreview { get; }

		/// <summary>Stored progress values of this mission (empty when never played).</summary>
		public IReadOnlyDictionary<string, string> ProgressRecord { get; }

		/// <summary>True when the stored record marks the mission as completed.</summary>
		public bool IsCompleted { get; }

		/// <summary>Computed by the campaign script: the mission can be started now.</summary>
		public bool IsAvailable { get; }

		/// <summary>Computed by the campaign script: the mission is an optional bonus mission.</summary>
		public bool IsBonus { get; }

		/// <summary>Computed by the campaign script: the mission is shown (it may still be locked).</summary>
		public bool IsVisible { get; }

		/// <summary>Mod-specific values from the campaign script (e.g. map coordinates for a hub screen).</summary>
		public IReadOnlyDictionary<string, string> CustomMetadata { get; }
	}
}
