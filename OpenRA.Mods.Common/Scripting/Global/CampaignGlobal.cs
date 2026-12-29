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
using System.Globalization;
using Eluant;
using OpenRA.Mods.Common.Campaigns;
using OpenRA.Scripting;

namespace OpenRA.Mods.Common.Scripting.Global
{
	[ScriptGlobal("Campaign")]
	public class CampaignGlobal : ScriptGlobal
	{
		readonly CampaignProgressStore store;

		public CampaignGlobal(ScriptContext context)
			: base(context)
		{
			store = CampaignProgressStore.CreateForMod(Game.ModData.Manifest.Id);
		}

		[Desc("Returns the saved campaign data for the given campaign, or an empty table if nothing has been saved yet. " +
			"Campaign data is shared by all of the campaign's missions, and campaigns can read each other's data. " +
			"Values are strings; use tonumber to compare a value that was written as a number. " +
			"This data is saved on the local machine only, so using it to influence game logic in a multiplayer game will desync.")]
		[return: ScriptEmmyTypeOverride("{ string: string }")]
		public LuaTable ReadCampaignData(string campaignId)
		{
			EnsureValidId(campaignId, "campaign");
			return ToLuaTable(store.ReadCampaign(campaignId));
		}

		[Desc("Returns the saved data for the given mission of the given campaign, or an empty table if nothing has been " +
			"saved yet. The mission id is the map's folder name, as listed in missions.yaml. " +
			"Values are strings; use tonumber to compare a value that was written as a number.")]
		[return: ScriptEmmyTypeOverride("{ string: string }")]
		public LuaTable ReadMissionData(string campaignId, string missionId)
		{
			EnsureValidId(campaignId, "campaign");
			EnsureValidId(missionId, "mission");
			return ToLuaTable(store.ReadMission(campaignId, missionId));
		}

		[Desc("Saves the given table as the campaign data of the given campaign, replacing anything saved before. " +
			"Keys must be strings and values must be strings, numbers or booleans; nested tables are not supported. " +
			"Ignored while watching a replay or loading a save.")]
		public void WriteCampaignData(string campaignId, [ScriptEmmyTypeOverride("{ string: any }")] LuaTable dataTable)
		{
			EnsureValidId(campaignId, "campaign");
			var record = ToRecord(dataTable, nameof(WriteCampaignData));
			if (ShouldSkipWrite())
				return;

			store.WriteCampaign(campaignId, record);
		}

		[Desc("Saves the given table as the data of the given mission of the given campaign, replacing anything saved " +
			"before. The mission id is the map's folder name, as listed in missions.yaml. " +
			"Keys must be strings and values must be strings, numbers or booleans; nested tables are not supported. " +
			"Ignored while watching a replay or loading a save.")]
		public void WriteMissionData(string campaignId, string missionId, [ScriptEmmyTypeOverride("{ string: any }")] LuaTable dataTable)
		{
			EnsureValidId(campaignId, "campaign");
			EnsureValidId(missionId, "mission");
			var record = ToRecord(dataTable, nameof(WriteMissionData));
			if (ShouldSkipWrite())
				return;

			store.WriteMission(campaignId, missionId, record);
		}

		bool ShouldSkipWrite()
		{
			return ShouldSkipWrite(Context.World.IsReplay, Context.World.IsLoadingGameSave);
		}

		/// <summary>
		/// A replay and a restored save both re-run the mission from its first frame, so any write
		/// the script performs has already been saved by the playthrough being replayed.
		/// </summary>
		public static bool ShouldSkipWrite(bool isReplay, bool isLoadingGameSave)
		{
			return isReplay || isLoadingGameSave;
		}

		static void EnsureValidId(string id, string description)
		{
			if (!CampaignProgressStore.IsValidId(id))
				throw new LuaException($"'{id}' is not a valid {description} id: use letters, digits, '-', '_' and '.', starting with a letter or digit.");
		}

		LuaTable ToLuaTable(Dictionary<string, string> record)
		{
			var table = Context.CreateTable();
			foreach (var kv in record)
				using (LuaValue key = kv.Key, value = kv.Value)
					table.Add(key, value);

			return table;
		}

		static Dictionary<string, string> ToRecord(LuaTable dataTable, string method)
		{
			if (dataTable == null)
				throw new LuaException($"{method} requires a table of [\"key\"]=value pairs.");

			if (dataTable.Count > CampaignProgressStore.MaxEntriesPerRecord)
				throw new LuaException($"{method} cannot save more than {CampaignProgressStore.MaxEntriesPerRecord} entries per record.");

			var record = new Dictionary<string, string>(dataTable.Count);
			foreach (var kv in dataTable)
			{
				using (kv.Key)
				using (kv.Value)
				{
					if (!kv.Key.TryGetClrValue<string>(out var key))
						throw new LuaException($"{method} requires string keys. Received a {kv.Key.WrappedClrType().Name} key.");

					var invalidKey = CampaignProgressStore.InvalidKeyReason(key);
					if (invalidKey != null)
						throw new LuaException($"{method} cannot save the key \"{key}\" because {invalidKey}.");

					var value = ToValue(kv.Value, key, method);
					var invalidValue = CampaignProgressStore.InvalidValueReason(value);
					if (invalidValue != null)
						throw new LuaException($"{method} cannot save the value of \"{key}\" because {invalidValue}.");

					record[key] = value;
				}
			}

			return record;
		}

		static string ToValue(LuaValue value, string key, string method)
		{
			switch (value)
			{
				case LuaString s:
					return s.Value;
				case LuaBoolean b:
					return b.Value ? "true" : "false";
				case LuaNumber n:
					return n.Value.ToString("R", NumberFormatInfo.InvariantInfo);
				case LuaTable:
					throw new LuaException($"{method} cannot save the value of \"{key}\": nested tables are not supported.");
				default:
					throw new LuaException($"{method} cannot save the value of \"{key}\": {value.WrappedClrType().Name} values are not supported.");
			}
		}
	}
}
