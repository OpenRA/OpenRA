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
using System.IO;
using OpenRA.Network;
using OpenRA.Traits;

namespace OpenRA
{
	/// <summary>
	/// Writes the structured headless completion report (MiniYaml) requested
	/// via <c>Launch.ReportPath</c>. The simulation result (<c>Status</c>),
	/// the reason the simulation ended (<c>EndReason</c>) and the mission
	/// outcome (<c>WinState</c>, per player) are recorded as independent
	/// fields so that an expected defeat can still be a successful test run.
	/// </summary>
	public static class HeadlessReportWriter
	{
		public const int ReportVersion = 1;

		public static void Write(string path, string status, string endReason, string errorMessage, double loadSeconds, double simSeconds)
		{
			var orderManager = Game.OrderManager;
			var world = orderManager?.World;
			var lobbyInfo = orderManager?.LobbyInfo;

			var nodes = new List<MiniYamlNode>
			{
				Leaf("ReportVersion", ReportVersion.ToStringInvariant()),
				Leaf("Status", status),
				Leaf("EndReason", endReason),
			};

			if (!string.IsNullOrEmpty(errorMessage))
				nodes.Add(Leaf("ErrorMessage", errorMessage.Trim()));

			nodes.Add(Leaf("Seed", (lobbyInfo?.GlobalSettings.RandomSeed ?? Game.HeadlessSeed ?? 0).ToStringInvariant()));
			nodes.Add(Leaf("MapUid", world?.Map.Uid ?? lobbyInfo?.GlobalSettings.Map ?? ""));
			nodes.Add(Leaf("EngineVersion", Game.EngineVersion ?? ""));
			nodes.Add(Leaf("ModVersion", Game.ModData?.Manifest.Metadata.Version ?? ""));
			nodes.Add(Leaf("Difficulty", lobbyInfo?.GlobalSettings.OptionOrDefault("difficulty", "") ?? ""));
			nodes.Add(Leaf("Language", Game.ModData?.Manifest.FluentCulture ?? ""));

			var replayPath = ReplayPath(orderManager);
			if (!string.IsNullOrEmpty(replayPath))
				nodes.Add(Leaf("ReplayPath", replayPath));

			var worldTick = world?.WorldTick ?? 0;
			nodes.Add(Leaf("WorldTick", worldTick.ToStringInvariant()));
			nodes.Add(Leaf("NetFrame", orderManager?.NetFrameNumber.ToStringInvariant() ?? "0"));
			nodes.Add(Leaf("FinalSyncHash", SafeSyncHash(world)));
			nodes.Add(Leaf("LastVerifiedSyncFrame", orderManager?.LastVerifiedSyncFrame.ToStringInvariant() ?? "-1"));
			nodes.Add(Leaf("IsGameOver", FieldSaver.FormatValue(world?.IsGameOver ?? false)));

			var ticksPerSecond = simSeconds > 0 ? worldTick / simSeconds : 0;
			nodes.Add(Leaf("LoadSeconds", FormatSeconds(loadSeconds)));
			nodes.Add(Leaf("SimSeconds", FormatSeconds(simSeconds)));
			nodes.Add(Leaf("TPS", ticksPerSecond.ToString("F1", CultureInfo.InvariantCulture)));

			nodes.Add(new MiniYamlNode("Players", new MiniYaml("", PlayerNodes(world))));

			var directory = Path.GetDirectoryName(path);
			if (!string.IsNullOrEmpty(directory))
				Directory.CreateDirectory(directory);

			nodes.WriteToFile(path);
		}

		static IEnumerable<MiniYamlNode> PlayerNodes(World world)
		{
			if (world == null)
				yield break;

			for (var i = 0; i < world.Players.Length; i++)
			{
				var player = world.Players[i];
				var children = new List<MiniYamlNode>
				{
					Leaf("InternalName", player.InternalName ?? ""),
					Leaf("WinState", player.WinState.ToString()),
				};

				foreach (var contributor in player.PlayerActor.TraitsImplementing<IHeadlessPlayerReportContributor>())
					children.AddRange(contributor.WriteHeadlessPlayerReport(player));

				yield return new MiniYamlNode(i.ToStringInvariant(), new MiniYaml("", children));
			}
		}

		static string SafeSyncHash(World world)
		{
			if (world == null)
				return "0";

			try
			{
				return world.SyncHash().ToStringInvariant();
			}
			catch (Exception)
			{
				return "0";
			}
		}

		static string ReplayPath(OrderManager orderManager)
		{
			if (orderManager?.Connection is ReplayConnection replay)
				return replay.Filename;

			if (orderManager?.Connection is NetworkConnection network)
				return network.Recorder?.Filename;

			return null;
		}

		static MiniYamlNode Leaf(string key, string value)
		{
			var escaped = (value ?? "").Replace("\r", "\\r").Replace("\n", "\\n");
			return new MiniYamlNode(key, escaped);
		}

		static string FormatSeconds(double value)
		{
			return value.ToString("F3", CultureInfo.InvariantCulture);
		}
	}
}
