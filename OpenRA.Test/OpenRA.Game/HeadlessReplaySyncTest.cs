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
using System.Diagnostics;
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
			var binDir = Platform.BinDir;
			var launcher = Path.Combine(binDir, "OpenRA.dll");
			if (!File.Exists(launcher))
				Assert.Ignore("OpenRA.dll launcher has not been built; run 'make' or 'make check' first.");

			var repoRoot = Directory.GetParent(binDir.TrimEnd(Path.DirectorySeparatorChar))?.FullName;
			if (repoRoot == null || !Directory.Exists(Path.Combine(repoRoot, "mods", "cnc", "maps", "gdi01")))
				Assert.Ignore("The gdi01 map could not be found next to the engine binaries.");

			if (!Directory.Exists(Path.Combine(Platform.SupportDir, "Content", "cnc")))
				Assert.Ignore("CnC content is not installed in the support directory.");

			var versionPath = Path.Combine(repoRoot, "VERSION");
			var engineVersion = File.Exists(versionPath) ? File.ReadAllText(versionPath).Trim() : "{DEV_VERSION}";
			var replaysDir = Path.Combine(Platform.SupportDir, "Replays", "cnc", engineVersion);
			var existingReplays = Directory.Exists(replaysDir)
				? Directory.GetFiles(replaysDir, "*.orarep").ToHashSet()
				: [];

			string recordedReplay = null;
			string corruptedReplay = null;
			try
			{
				// Record a short headless gdi01 replay.
				var (recordExit, recordOutput) = RunHeadless(
					launcher,
					repoRoot,
					"Launch.Map=gdi01",
					"Launch.MaxTicks=150",
					"Launch.TimeoutSeconds=60");
				Assert.That(recordExit, Is.EqualTo(0), recordOutput);

				Assert.That(Directory.Exists(replaysDir), Is.True, $"Replays directory not found: {replaysDir}");
				recordedReplay = Directory.GetFiles(replaysDir, "*.orarep")
					.Where(f => !existingReplays.Contains(f))
					.OrderByDescending(File.GetLastWriteTimeUtc)
					.FirstOrDefault();
				Assert.That(recordedReplay, Is.Not.Null, "No replay was recorded during the headless gdi01 run.");

				// Positive test: unmodified replay must finish cleanly with exit code 0.
				var (replayExit, replayOutput) = RunHeadless(
					launcher,
					repoRoot,
					$"Launch.Replay={recordedReplay}",
					"Launch.TimeoutSeconds=60");
				Assert.That(replayExit, Is.EqualTo(0), replayOutput);
				Assert.That(replayOutput, Does.Contain("Headless simulation finished:"));

				// Negative test: corrupt the final recorded SyncHash packet and verify
				// that headless playback detects the desync and exits with a non-zero code.
				corruptedReplay = Path.Combine(Path.GetTempPath(), $"openra-corrupted-sync-{Guid.NewGuid():N}.orarep");
				var corruptedFrame = CreateReplayWithCorruptedLastSyncHash(recordedReplay, corruptedReplay);
				Assert.That(corruptedFrame, Is.GreaterThan(0), "Recorded replay did not contain any SyncHash packets.");

				var (desyncExit, desyncOutput) = RunHeadless(
					launcher,
					repoRoot,
					$"Launch.Replay={corruptedReplay}",
					"Launch.TimeoutSeconds=60");
				Assert.That(desyncExit, Is.Not.EqualTo(0), $"Corrupted replay (frame {corruptedFrame}) unexpectedly exited with 0:\n{desyncOutput}");
				Assert.That(desyncOutput, Does.Contain($"Desync detected at frame {corruptedFrame}"), desyncOutput);
			}
			finally
			{
				if (recordedReplay != null && File.Exists(recordedReplay))
					File.Delete(recordedReplay);
				if (corruptedReplay != null && File.Exists(corruptedReplay))
					File.Delete(corruptedReplay);
			}
		}

		static (int ExitCode, string Output) RunHeadless(string launcher, string repoRoot, params string[] extraArgs)
		{
			var startInfo = new ProcessStartInfo("dotnet")
			{
				RedirectStandardOutput = true,
				RedirectStandardError = true,
				UseShellExecute = false,
				CreateNoWindow = true,
				ArgumentList =
				{
					launcher,
					$"Engine.EngineDir={repoRoot}",
					"Game.Mod=cnc",
					"Launch.Headless=true",
				},
			};

			foreach (var arg in extraArgs)
				startInfo.ArgumentList.Add(arg);

			using var process = Process.Start(startInfo);
			Assert.That(process, Is.Not.Null);
			var stdout = process.StandardOutput.ReadToEndAsync();
			var stderr = process.StandardError.ReadToEndAsync();
			if (!process.WaitForExit(180000))
			{
				process.Kill();
				Assert.Fail("Headless OpenRA process did not terminate within 180 seconds.");
			}

			return (process.ExitCode, stdout.GetAwaiter().GetResult() + stderr.GetAwaiter().GetResult());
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
