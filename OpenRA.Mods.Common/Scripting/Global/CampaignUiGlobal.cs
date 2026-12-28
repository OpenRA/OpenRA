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

using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using Eluant;
using OpenRA.Mods.Common.Campaigns;
using OpenRA.Scripting;
using OpenRA.Widgets;

namespace OpenRA.Mods.Common.Scripting.Global
{
	/// <summary>
	/// Lua-facing bridge that opens a campaign's mission selection screen. The campaign script
	/// computes availability, visibility, bonus flag and custom metadata per mission and passes
	/// them as a plain Lua table; this global converts the table into
	/// <see cref="CampaignMissionEntry"/> values (filling in map previews and stored progress
	/// records) and opens the selection widget declared by the campaign. No Lua handles are
	/// retained beyond the call.
	/// </summary>
	[ScriptGlobal("CampaignUI")]
	public class CampaignUiGlobal : ScriptGlobal
	{
		readonly CampaignProgressStore store;

		public CampaignUiGlobal(ScriptContext context)
			: base(context)
		{
			store = CampaignProgressStore.CreateForMod(Game.ModData.Manifest.Id);
		}

		[Desc("Opens the mission selection screen of the given campaign. The entries table lists one " +
			"{missionId, available, bonus, visible, metadata} table per mission, in display order. " +
			"Returns false (and logs) for an unknown campaign, malformed entries, or a selection widget that cannot be opened.")]
		public bool OpenMissionSelect(string campaignId, [ScriptEmmyTypeOverride("{ [number]: table }")] LuaTable entriesTable, bool campaignCompleted)
		{
			if (string.IsNullOrEmpty(campaignId) || !CampaignProgressStore.IsValidId(campaignId) || entriesTable == null)
			{
				Log.Write("lua", "CampaignUI.OpenMissionSelect was called with an invalid campaign id or without entries.");
				return false;
			}

			var definition = Game.ModData.Manifest.Campaigns.FirstOrDefault(c => c.Id == campaignId);
			if (definition == null)
			{
				Log.Write("lua", $"CampaignUI.OpenMissionSelect: campaign '{campaignId}' is not declared in the mod manifest.");
				return false;
			}

			var records = store.ReadAllMissions(campaignId);
			var entries = new List<CampaignMissionEntry>();
			foreach (var raw in ParseEntries(entriesTable))
			{
				var preview = Game.ModData.MapCache.GetByFileName(raw.MissionId);
				if (preview == null)
				{
					Log.Write("lua", $"Campaign '{campaignId}' lists mission '{raw.MissionId}', which is not available in the map cache; skipping it.");
					continue;
				}

				if (!records.TryGetValue(raw.MissionId, out var record))
					record = [];

				var isCompleted = record.TryGetValue("completed", out var completed) && completed == "true";
				entries.Add(new CampaignMissionEntry(raw.MissionId, preview, record, isCompleted, raw.Available, raw.Bonus, raw.Visible, raw.Metadata));
			}

			var world = Context.World;
			var selectionWidget = string.IsNullOrEmpty(definition.SelectionWidget) ? "CAMPAIGN_MISSION_SELECT" : definition.SelectionWidget;

			// Going back from the selection returns to the window underneath it (the campaign
			// browser, when opened from the shellmap). After a finished mission there is no
			// browser underneath, so going back returns to the ingame menu instead.
			Action onExit = world.Type == WorldType.Shellmap ? () => { } : () => UserInterfaceGlobal.OpenIngameMenu(world);

			try
			{
				Sync.RunUnsynced(world, () => Ui.OpenWindow(selectionWidget, new WidgetArgs
				{
					{ "world", world },
					{ "campaignId", campaignId },
					{ "entries", entries },
					{ "campaignCompleted", campaignCompleted },
					{ "onExit", onExit }
				}));
			}
			catch (Exception e)
			{
				Log.Write("lua", $"Failed to open mission selection widget '{selectionWidget}' for campaign '{campaignId}'.");
				Log.Write("lua", e);
				return false;
			}

			return true;
		}

		sealed class RawEntry
		{
			public string MissionId;
			public bool Available;
			public bool Bonus;
			public bool Visible;
			public Dictionary<string, string> Metadata = [];
		}

		static List<RawEntry> ParseEntries(LuaTable entriesTable)
		{
			var parsed = new List<(int Index, RawEntry Entry)>();
			foreach (var kv in entriesTable)
			{
				using (kv.Key)
				using (kv.Value)
				{
					if (kv.Key is not LuaNumber number || kv.Value is not LuaTable entryTable)
						continue;

					var entry = ParseEntry(entryTable);
					if (entry != null)
						parsed.Add(((int)number.Value, entry));
				}
			}

			return parsed.OrderBy(p => p.Index).Select(p => p.Entry).ToList();
		}

		static RawEntry ParseEntry(LuaTable entryTable)
		{
			var entry = new RawEntry();
			foreach (var kv in entryTable)
			{
				using (kv.Key)
				using (kv.Value)
				{
					if (!kv.Key.TryGetClrValue<string>(out var field))
						continue;

					switch (field)
					{
						case "missionId":
							if (kv.Value.TryGetClrValue<string>(out var missionId))
								entry.MissionId = missionId;
							break;
						case "available":
							if (kv.Value.TryGetClrValue<bool>(out var available))
								entry.Available = available;
							break;
						case "bonus":
							if (kv.Value.TryGetClrValue<bool>(out var bonus))
								entry.Bonus = bonus;
							break;
						case "visible":
							if (kv.Value.TryGetClrValue<bool>(out var visible))
								entry.Visible = visible;
							break;
						case "metadata":
							if (kv.Value is LuaTable metadataTable)
								entry.Metadata = ParseMetadata(metadataTable);
							break;
					}
				}
			}

			return string.IsNullOrEmpty(entry.MissionId) ? null : entry;
		}

		static Dictionary<string, string> ParseMetadata(LuaTable metadataTable)
		{
			var metadata = new Dictionary<string, string>();
			foreach (var kv in metadataTable)
			{
				using (kv.Key)
				using (kv.Value)
				{
					if (!kv.Key.TryGetClrValue<string>(out var key))
						continue;

					switch (kv.Value)
					{
						case LuaString s:
							metadata[key] = s.Value;
							break;
						case LuaBoolean b:
							metadata[key] = b.Value ? "true" : "false";
							break;
						case LuaNumber n:
							metadata[key] = n.Value.ToString("R", NumberFormatInfo.InvariantInfo);
							break;
					}
				}
			}

			return metadata;
		}
	}
}
