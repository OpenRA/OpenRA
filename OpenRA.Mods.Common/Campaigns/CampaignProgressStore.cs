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
using System.IO;
using System.Linq;

namespace OpenRA.Mods.Common.Campaigns
{
	/// <summary>
	/// Stores campaign playthrough progress as one MiniYAML file per campaign, holding the
	/// campaign record and a record for each played mission. Values are strings.
	/// Concurrent access from multiple game instances is not supported.
	/// </summary>
	public sealed class CampaignProgressStore
	{
		const string FormatVersionKey = "FormatVersion";
		const string FormatVersionValue = "1";
		const string CampaignKey = "Campaign";
		const string MissionsKey = "Missions";

		// Upper bounds prevent a rogue map script from filling disk space via the Lua API
		// while leaving ample headroom for large official and community campaigns.
		public const int MaxIdLength = 64;
		public const int MaxKeyLength = 128;
		public const int MaxValueLength = 1024;
		public const int MaxEntriesPerRecord = 128;
		public const int MaxMissionsPerCampaign = 256;
		public const int MaxCampaignFilesPerMod = 64;

		readonly string directory;

		public CampaignProgressStore(string directory)
		{
			this.directory = directory;
		}

		public static CampaignProgressStore CreateForMod(string modId)
		{
			return new CampaignProgressStore(Path.Combine(Platform.SupportDir, "Campaigns", modId));
		}

		/// <summary>Ids become path segments, so they are restricted to characters that are safe on every platform.</summary>
		public static bool IsValidId(string id)
		{
			if (string.IsNullOrEmpty(id) || id.Length > MaxIdLength || id.Contains("..", StringComparison.Ordinal))
				return false;

			if (!char.IsAsciiLetterOrDigit(id[0]))
				return false;

			foreach (var c in id)
				if (!char.IsAsciiLetterOrDigit(c) && c != '-' && c != '_' && c != '.')
					return false;

			return true;
		}

		/// <summary>Returns why the key cannot be stored, or null if it can.</summary>
		public static string InvalidKeyReason(string key)
		{
			if (string.IsNullOrEmpty(key))
				return "it is empty";

			if (key.Length > MaxKeyLength)
				return $"it exceeds the maximum length of {MaxKeyLength} characters";

			if (key.AsSpan().IndexOfAny(":#\n\r\t") >= 0)
				return "it contains a colon, hash, tab or line break";

			if (char.IsWhiteSpace(key[0]) || char.IsWhiteSpace(key[^1]))
				return "it starts or ends with whitespace";

			return null;
		}

		/// <summary>Returns why the value cannot be stored, or null if it can.</summary>
		public static string InvalidValueReason(string value)
		{
			if (string.IsNullOrEmpty(value))
				return null;

			if (value.Length > MaxValueLength)
				return $"it exceeds the maximum length of {MaxValueLength} characters";

			// A hash is fine in a value: MiniYaml escapes it to \# when writing and
			// resolves the escape when reading, so it round-trips intact.
			if (value.AsSpan().IndexOfAny("\n\r\t") >= 0)
				return "it contains a tab or line break";

			if (char.IsWhiteSpace(value[0]) || char.IsWhiteSpace(value[^1]))
				return "it starts or ends with whitespace";

			return null;
		}

		string PathFor(string campaignId)
		{
			// Guards against an id escaping the campaign directory. Callers are expected to have
			// rejected it already with a message that suits them.
			if (!IsValidId(campaignId))
				throw new ArgumentException($"'{campaignId}' is not a valid campaign id.", nameof(campaignId));

			return Path.Combine(directory, campaignId + ".yaml");
		}

		public Dictionary<string, string> ReadCampaign(string campaignId)
		{
			return Section(Read(PathFor(campaignId)), CampaignKey);
		}

		public Dictionary<string, string> ReadMission(string campaignId, string missionId)
		{
			if (!IsValidId(missionId))
				throw new ArgumentException($"'{missionId}' is not a valid mission id.", nameof(missionId));

			var missions = NodeOrNull(Read(PathFor(campaignId)), MissionsKey);
			return missions == null ? [] : Section(missions.Value, missionId);
		}

		/// <summary>
		/// Reads the whole file once and returns every mission record it holds, keyed by mission id.
		/// An empty dictionary is returned if the file or the missions section is missing or malformed,
		/// and a single malformed mission entry is skipped rather than failing the whole read.
		/// </summary>
		public Dictionary<string, Dictionary<string, string>> ReadAllMissions(string campaignId)
		{
			var missions = NodeOrNull(Read(PathFor(campaignId)), MissionsKey);
			if (missions == null)
				return [];

			var records = new Dictionary<string, Dictionary<string, string>>();
			foreach (var node in missions.Value.Nodes)
			{
				try
				{
					records[node.Key] = node.Value.ToDictionary(n => n.Value ?? "");
				}
				catch (InvalidDataException e)
				{
					Log.Write("debug", e);
				}
			}

			return records;
		}

		public void WriteCampaign(string campaignId, IReadOnlyDictionary<string, string> record)
		{
			if (record.Count > MaxEntriesPerRecord)
				throw new ArgumentException($"A record cannot have more than {MaxEntriesPerRecord} entries.", nameof(record));

			var path = PathFor(campaignId);
			var root = Read(path, moveUnreadableAside: true);
			Save(path, ToNodes(record), NodeOrNull(root, MissionsKey)?.Value.Nodes);
		}

		public void WriteMission(string campaignId, string missionId, IReadOnlyDictionary<string, string> record)
		{
			if (!IsValidId(missionId))
				throw new ArgumentException($"'{missionId}' is not a valid mission id.", nameof(missionId));

			if (record.Count > MaxEntriesPerRecord)
				throw new ArgumentException($"A record cannot have more than {MaxEntriesPerRecord} entries.", nameof(record));

			var path = PathFor(campaignId);
			var root = Read(path, moveUnreadableAside: true);
			var updated = new MiniYamlNode(missionId, null, ToNodes(record));

			var missions = NodeOrNull(root, MissionsKey)?.Value.Nodes.ToList() ?? [];
			var existing = missions.FindIndex(n => n.Key == missionId);
			if (existing >= 0)
				missions[existing] = updated;
			else
			{
				if (missions.Count >= MaxMissionsPerCampaign)
				{
					Log.Write("debug", $"Campaign progress file {path} reached the limit of {MaxMissionsPerCampaign} missions; refusing to add '{missionId}'.");
					return;
				}

				missions.Add(updated);
			}

			Save(path, NodeOrNull(root, CampaignKey)?.Value.Nodes, missions);
		}

		static IEnumerable<MiniYamlNode> ToNodes(IReadOnlyDictionary<string, string> record)
		{
			return record.Select(kv => new MiniYamlNode(kv.Key, kv.Value));
		}

		/// <summary>
		/// The node with this key, or null if it is absent. A key defined more than once can only
		/// come from a bad hand edit, and is treated as absent rather than failing the mission.
		/// </summary>
		static MiniYamlNode NodeOrNull(MiniYaml parent, string key)
		{
			try
			{
				return parent.NodeWithKeyOrDefault(key);
			}
			catch (InvalidDataException e)
			{
				Log.Write("debug", e);
				return null;
			}
		}

		/// <summary>The named section as string pairs, or an empty set if it is absent or malformed.</summary>
		static Dictionary<string, string> Section(MiniYaml parent, string key)
		{
			try
			{
				return NodeOrNull(parent, key)?.Value.ToDictionary(node => node.Value ?? "") ?? [];
			}
			catch (InvalidDataException e)
			{
				Log.Write("debug", e);
				return [];
			}
		}

		/// <summary>
		/// Returns the file's contents, or an empty document if it is missing or unreadable.
		/// Callers that are about to write pass <paramref name="moveUnreadableAside"/> so that an
		/// unreadable file is preserved instead of being overwritten from an empty record.
		/// </summary>
		static MiniYaml Read(string path, bool moveUnreadableAside = false)
		{
			if (!File.Exists(path))
				return new MiniYaml(null);

			try
			{
				// FromFile opens the stream eagerly and its iterator is single-use.
				return new MiniYaml(null, MiniYaml.FromFile(path));
			}
			catch (Exception e)
			{
				Log.Write("debug", $"Failed to read campaign progress from {path}.");
				Log.Write("debug", e);

				if (moveUnreadableAside)
					MoveAside(path);

				return new MiniYaml(null);
			}
		}

		static void MoveAside(string path)
		{
			var invalidPath = path + ".invalid";
			try
			{
				File.Move(path, invalidPath, true);
				Log.Write("debug", $"Campaign progress file {path} was unreadable and has been moved to {invalidPath}.");
			}
			catch (Exception e)
			{
				Log.Write("debug", e);
			}
		}

		void Save(string path, IEnumerable<MiniYamlNode> campaign, IEnumerable<MiniYamlNode> missions)
		{
			var root = new List<MiniYamlNode>
			{
				new(FormatVersionKey, FormatVersionValue),
				new(CampaignKey, null, campaign ?? []),
				new(MissionsKey, null, missions ?? [])
			};

			try
			{
				Directory.CreateDirectory(directory);
				if (!File.Exists(path) && Directory.GetFiles(directory, "*.yaml").Length >= MaxCampaignFilesPerMod)
				{
					Log.Write("debug", $"Campaign progress directory {directory} reached the limit of {MaxCampaignFilesPerMod} files; refusing to create {path}.");
					return;
				}

				root.WriteToFile(path);
			}
			catch (Exception e)
			{
				Log.Write("debug", $"Failed to write campaign progress to {path}.");
				Log.Write("debug", e);
			}
		}
	}
}
