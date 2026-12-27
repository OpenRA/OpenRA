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
using System.Linq;
using NUnit.Framework;
using OpenRA.FileFormats;
using OpenRA.Network;

namespace OpenRA.Test
{
	[TestFixture]
	[Category("Integration")]
	sealed class HeadlessReportTest
	{
		[TestCase(TestName = "Headless runs with the same Launch.Seed are deterministic and record no replay when disabled.")]
		public void DeterministicSeedAndNoRecordedReplay()
		{
			using var env = HeadlessIsolatedSupport.Create();
			var report1 = env.TempFilePath("deterministic-report-1.yaml");
			var report2 = env.TempFilePath("deterministic-report-2.yaml");

			var (exit1, output1) = env.RunHeadless(
				"Launch.Map=gdi01",
				"Launch.Seed=12345",
				"Launch.MaxTicks=500",
				"Launch.TimeoutSeconds=60",
				"Launch.RecordReplay=false",
				$"Launch.ReportPath={report1}");
			Assert.That(exit1, Is.EqualTo(0), output1);

			var (exit2, output2) = env.RunHeadless(
				"Launch.Map=gdi01",
				"Launch.Seed=12345",
				"Launch.MaxTicks=500",
				"Launch.TimeoutSeconds=60",
				"Launch.RecordReplay=false",
				$"Launch.ReportPath={report2}");
			Assert.That(exit2, Is.EqualTo(0), output2);

			var nodes1 = ReadReport(report1);
			var nodes2 = ReadReport(report2);
			Assert.That(Value(nodes1, "Seed"), Is.EqualTo("12345"));
			Assert.That(Value(nodes2, "Seed"), Is.EqualTo("12345"));
			Assert.That(Value(nodes1, "FinalSyncHash"), Is.Not.Empty);
			Assert.That(Value(nodes1, "FinalSyncHash"), Is.EqualTo(Value(nodes2, "FinalSyncHash")),
				"Two runs with the same seed must produce identical sync hashes.");

			Assert.That(
				!Directory.Exists(env.ReplaysDir) || Directory.GetFiles(env.ReplaysDir, "*.orarep").Length == 0,
				"Launch.RecordReplay=false must not create a replay file.");
		}

		[TestCase(TestName = "Headless report contains the expected schema and mission objectives.")]
		public void ReportContainsExpectedSchema()
		{
			using var env = HeadlessIsolatedSupport.Create();
			var reportPath = env.TempFilePath("schema-report.yaml");

			var (exitCode, output) = env.RunHeadless(
				"Launch.Map=gdi01",
				"Launch.Seed=999",
				"Launch.MaxTicks=500",
				"Launch.TimeoutSeconds=60",
				"Launch.RecordReplay=false",
				$"Launch.ReportPath={reportPath}");
			Assert.That(exitCode, Is.EqualTo(0), output);

			var report = ReadReport(reportPath);
			Assert.That(Value(report, "ReportVersion"), Is.EqualTo("1"));
			Assert.That(Value(report, "Status"), Is.EqualTo("Success"));
			Assert.That(Value(report, "EndReason"), Is.EqualTo("MaxTicks"));
			Assert.That(Value(report, "Seed"), Is.EqualTo("999"));
			Assert.That(Value(report, "MapUid"), Is.Not.Empty);
			Assert.That(Value(report, "Language"), Is.Not.Empty);
			Assert.That(Value(report, "FinalSyncHash"), Is.Not.Empty);
			Assert.That(Value(report, "WorldTick"), Is.EqualTo("500"));
			Assert.That(Value(report, "IsGameOver"), Is.EqualTo("False"));

			Assert.That(report.TryGetValue("Players", out var players), Is.True, "Report has no Players node.");
			var gdiPlayer = players.Value.Nodes
				.Select(p => p.Value.Nodes.ToDictionary(n => n.Key, n => n))
				.FirstOrDefault(p => Value(p, "InternalName") == "GDI");
			Assert.That(gdiPlayer, Is.Not.Null, "Report has no GDI player.");
			Assert.That(Value(gdiPlayer, "WinState"), Is.Not.Empty);
			Assert.That(gdiPlayer.TryGetValue("Objectives", out var objectives), Is.True, "GDI player has no Objectives node.");
			Assert.That(objectives.Value.Nodes.Length, Is.GreaterThanOrEqualTo(1));

			var objectiveFields = objectives.Value.Nodes[0].Value.Nodes.ToDictionary(n => n.Key, n => n);
			Assert.That(Value(objectiveFields, "Type"), Is.EqualTo("Primary"));
			Assert.That(Value(objectiveFields, "Required"), Is.EqualTo("true"));
			Assert.That(Value(objectiveFields, "State"), Is.EqualTo("Incomplete"));
			Assert.That(Value(objectiveFields, "Description"), Is.Not.Empty);
		}

		[TestCase(TestName = "Replay playback report records verified sync frames.")]
		public void ReplayPlaybackReportVerifiesSyncFrames()
		{
			using var env = HeadlessIsolatedSupport.Create();
			var (recordExit, recordOutput) = env.RunHeadless(
				"Launch.Map=gdi01",
				"Launch.MaxTicks=150",
				"Launch.TimeoutSeconds=60");
			Assert.That(recordExit, Is.EqualTo(0), recordOutput);

			var recordedReplay = Directory.GetFiles(env.ReplaysDir, "*.orarep")
				.OrderByDescending(File.GetLastWriteTimeUtc)
				.FirstOrDefault();
			Assert.That(recordedReplay, Is.Not.Null, "No replay was recorded during the headless gdi01 run.");

			var reportPath = env.TempFilePath("replay-report.yaml");
			var (replayExit, replayOutput) = env.RunHeadless(
				$"Launch.Replay={recordedReplay}",
				"Launch.TimeoutSeconds=60",
				$"Launch.ReportPath={reportPath}");
			Assert.That(replayExit, Is.EqualTo(0), replayOutput);

			var report = ReadReport(reportPath);
			Assert.That(Value(report, "Status"), Is.EqualTo("Success"));
			Assert.That(Value(report, "EndReason"), Is.EqualTo("ReplayFinished"));
			Assert.That(Value(report, "ReplayPath"), Is.EqualTo(recordedReplay));
			var lastVerified = int.Parse(Value(report, "LastVerifiedSyncFrame"), CultureInfo.InvariantCulture);
			Assert.That(lastVerified, Is.GreaterThan(0), "Replay playback must verify at least one recorded sync hash.");
		}

		[TestCase(TestName = "Paused simulation aborts with StallTimeout status in the report.")]
		public void PausedReplayAbortsWithStallTimeout()
		{
			using var env = HeadlessIsolatedSupport.Create();
			var (recordExit, recordOutput) = env.RunHeadless(
				"Launch.Map=gdi01",
				"Launch.MaxTicks=150",
				"Launch.TimeoutSeconds=60");
			Assert.That(recordExit, Is.EqualTo(0), recordOutput);

			var recordedReplay = Directory.GetFiles(env.ReplaysDir, "*.orarep")
				.OrderByDescending(File.GetLastWriteTimeUtc)
				.FirstOrDefault();
			Assert.That(recordedReplay, Is.Not.Null, "No replay was recorded during the headless gdi01 run.");

			// Inject a PauseGame order and keep the replay busy with empty
			// frames afterwards (without recorded sync hashes, which would
			// otherwise desync against the frozen world). The paused world
			// makes no tick progress, so the stall timeout must abort the run.
			var pausedReplay = env.TempFilePath("paused-replay.orarep");
			CreatePausedReplay(recordedReplay, pausedReplay);

			var reportPath = env.TempFilePath("stall-report.yaml");
			var (exitCode, output) = env.RunHeadless(
				$"Launch.Replay={pausedReplay}",
				"Launch.TimeoutSeconds=60",
				"Launch.StallTimeoutSeconds=1",
				$"Launch.ReportPath={reportPath}");
			Assert.That(exitCode, Is.Not.EqualTo(0), $"Paused replay unexpectedly exited with 0:\n{output}");
			Assert.That(output, Does.Contain("Simulation stalled for 1s"), output);
			Assert.That(output, Does.Contain("(Paused=True)"), output);

			var report = ReadReport(reportPath);
			Assert.That(Value(report, "Status"), Is.EqualTo("StallTimeout"));
			Assert.That(Value(report, "EndReason"), Is.EqualTo("Error"));
			Assert.That(Value(report, "ErrorMessage"), Does.Contain("stalled"));
		}

		static Dictionary<string, MiniYamlNode> ReadReport(string path)
		{
			Assert.That(File.Exists(path), Is.True, $"Report was not written: {path}");
			return MiniYaml.FromFile(path).ToDictionary(n => n.Key, n => n);
		}

		static string Value(Dictionary<string, MiniYamlNode> nodes, string key)
		{
			return nodes.TryGetValue(key, out var node) ? node.Value.Value ?? "" : null;
		}

		static void CreatePausedReplay(string recordedReplay, string destinationPath)
		{
			const int PauseFrame = 30;
			const int PaddingFrames = 150000;

			var pausePacket = new OrderPacket([Order.FromTargetString("PauseGame", "Pause", false)]).Serialize(PauseFrame);
			var pauseOrderBytes = pausePacket.Skip(4).ToArray();

			var entries = new List<(int ClientId, byte[] Packet)>();
			var bytes = File.ReadAllBytes(recordedReplay);
			var trailerStart = -1;
			using (var reader = new BinaryReader(new MemoryStream(bytes)))
			{
				while (reader.BaseStream.Position < reader.BaseStream.Length)
				{
					var clientId = reader.ReadInt32();
					if (clientId == ReplayMetadata.MetaStartMarker)
					{
						trailerStart = (int)reader.BaseStream.Position - 4;
						break;
					}

					var packetLength = reader.ReadInt32();
					entries.Add((clientId, reader.ReadBytes(packetLength)));
				}
			}

			Assert.That(trailerStart, Is.GreaterThanOrEqualTo(0), "Recorded replay has no metadata trailer.");

			var pauseClient = entries
				.Where(e => e.Packet.Length == 4 && BitConverter.ToInt32(e.Packet, 0) == PauseFrame)
				.Select(e => e.ClientId)
				.FirstOrDefault();
			var pauseEntry = entries.FindIndex(e =>
				e.ClientId == pauseClient && e.Packet.Length == 4 && BitConverter.ToInt32(e.Packet, 0) == PauseFrame);
			Assert.That(pauseEntry, Is.GreaterThanOrEqualTo(0), $"Recorded replay has no empty packet for frame {PauseFrame}.");

			using (var stream = new FileStream(destinationPath, FileMode.Create, FileAccess.Write))
			using (var writer = new BinaryWriter(stream))
			{
				for (var i = 0; i <= pauseEntry; i++)
				{
					var packet = entries[i].Packet;
					if (i == pauseEntry)
						packet = packet.Concat(pauseOrderBytes).ToArray();

					writer.Write(entries[i].ClientId);
					writer.Write(packet.Length);
					writer.Write(packet);
				}

				for (var frame = PauseFrame + 1; frame <= PauseFrame + PaddingFrames; frame++)
				{
					writer.Write(pauseClient);
					writer.Write(4);
					writer.Write(frame);
				}

				writer.Write(bytes, trailerStart, bytes.Length - trailerStart);
			}
		}
	}
}
