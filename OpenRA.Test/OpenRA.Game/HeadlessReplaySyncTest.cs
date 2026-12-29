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
using System.IO;
using System.Linq;
using NUnit.Framework;
using OpenRA.FileFormats;
using OpenRA.Network;

namespace OpenRA.Test
{
	[TestFixture]
	[Category("Integration")]
	sealed class HeadlessReplaySyncTest
	{
		[TestCase(TestName = "Headless replay playback verifies sync hashes and detects corrupted final sync hash.")]
		public void HeadlessReplayVerifiesFinalSyncHash()
		{
			using var env = HeadlessIsolatedSupport.Create();
			var replaysDir = env.ReplaysDir;

			string recordedReplay = null;
			string corruptedReplay = null;
			try
			{
				// Record a short headless gdi01 replay.
				var (recordExit, recordOutput) = env.RunHeadless(
					"Launch.Map=gdi01",
					"Launch.MaxTicks=150",
					"Launch.TimeoutSeconds=60");
				Assert.That(recordExit, Is.EqualTo(0), recordOutput);

				Assert.That(Directory.Exists(replaysDir), Is.True, $"Replays directory not found: {replaysDir}");
				recordedReplay = Directory.GetFiles(replaysDir, "*.orarep")
					.OrderByDescending(File.GetLastWriteTimeUtc)
					.FirstOrDefault();
				Assert.That(recordedReplay, Is.Not.Null, "No replay was recorded during the headless gdi01 run.");

				// Positive test: unmodified replay must finish cleanly with exit code 0.
				var (replayExit, replayOutput) = env.RunHeadless(
					$"Launch.Replay={recordedReplay}",
					"Launch.TimeoutSeconds=60");
				Assert.That(replayExit, Is.EqualTo(0), replayOutput);
				Assert.That(replayOutput, Does.Contain("Headless simulation finished:"));

				// Negative test: corrupt the final recorded SyncHash packet and verify
				// that headless playback detects the desync and exits with a non-zero code.
				corruptedReplay = env.TempFilePath($"openra-corrupted-sync-{Guid.NewGuid():N}.orarep");
				var corruptedFrame = CreateReplayWithCorruptedLastSyncHash(recordedReplay, corruptedReplay);
				Assert.That(corruptedFrame, Is.GreaterThan(0), "Recorded replay did not contain any SyncHash packets.");

				var (desyncExit, desyncOutput) = env.RunHeadless(
					$"Launch.Replay={corruptedReplay}",
					"Launch.TimeoutSeconds=60");
				Assert.That(desyncExit, Is.Not.EqualTo(0), $"Corrupted replay (frame {corruptedFrame}) unexpectedly exited with 0:\n{desyncOutput}");
				Assert.That(desyncOutput, Does.Contain($"Desync detected at frame {corruptedFrame}"), desyncOutput);

				var logsDir = Path.Combine(env.SupportDir, "Logs");
				Assert.That(Directory.Exists(logsDir), Is.True, $"Expected logs directory at {logsDir}.");
				var syncReports = Directory.GetFiles(logsDir, "syncreport-*.log");
				Assert.That(syncReports, Is.Not.Empty, "Expected a syncreport-*.log file to be written on desync.");
			}
			finally
			{
				if (recordedReplay != null && File.Exists(recordedReplay))
					File.Delete(recordedReplay);
				if (corruptedReplay != null && File.Exists(corruptedReplay))
					File.Delete(corruptedReplay);
			}
		}

		static int CreateReplayWithCorruptedLastSyncHash(string sourcePath, string destinationPath)
		{
			var bytes = File.ReadAllBytes(sourcePath);
			var lastSyncOffset = -1;
			var lastSyncFrame = -1;

			using (var ms = new MemoryStream(bytes))
			{
				while (ms.Position < ms.Length)
				{
					var client = ms.ReadInt32();
					if (client == ReplayMetadata.MetaStartMarker)
						break;

					var packetLen = ms.ReadInt32();
					var packetStart = (int)ms.Position;
					var packet = ms.ReadBytes(packetLen);
					if (OrderIO.TryParseSync(packet, out var sync))
					{
						lastSyncOffset = packetStart + 5;
						lastSyncFrame = sync.Frame;
					}
				}
			}

			if (lastSyncOffset < 0)
				return -1;

			bytes[lastSyncOffset] ^= 0xFF;
			File.WriteAllBytes(destinationPath, bytes);
			return lastSyncFrame;
		}
	}
}
