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
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Threading;
using NUnit.Framework;

namespace OpenRA.Test
{
	[SetUpFixture]
	sealed class HeadlessTestEngineDirSetup
	{
		[OneTimeSetUp]
		public void ConfigureEngineDir()
		{
			var repoRoot = Directory.GetParent(Platform.BinDir.TrimEnd(Path.DirectorySeparatorChar))?.FullName;
			if (repoRoot != null && Directory.Exists(Path.Combine(repoRoot, "mods")))
				Platform.OverrideEngineDir(repoRoot);
		}
	}

	/// <summary>
	/// In-process headless simulation harness for C# gameplay tests.
	/// Boots a real <see cref="World"/> with <c>Game.Renderer == null</c>
	/// directly inside the test process so tests can step ticks, inspect
	/// actors/players and issue orders without spawning an external process
	/// or injecting Lua probe scripts.
	/// </summary>
	sealed class HeadlessWorldRunner : IDisposable
	{
		readonly string replaysDir;
		readonly HashSet<string> existingReplays;

		HeadlessWorldRunner(string replaysDir, HashSet<string> existingReplays)
		{
			this.replaysDir = replaysDir;
			this.existingReplays = existingReplays;
		}

		public World World { get; private set; }

		public static HeadlessWorldRunner StartMap(string mod, string map, int timeoutSeconds = 60)
		{
			var repoRoot = Directory.GetParent(Platform.BinDir.TrimEnd(Path.DirectorySeparatorChar))?.FullName;
			if (repoRoot == null || !Directory.Exists(Path.Combine(repoRoot, "mods", mod, "maps", map)))
				Assert.Ignore($"Map '{map}' for mod '{mod}' could not be found next to the engine binaries.");

			var contentDir = Path.Combine(Platform.SupportDir, "Content");
			if (!Directory.Exists(Path.Combine(contentDir, mod)))
				Assert.Ignore($"Content for mod '{mod}' is not installed in the support directory.");

			var versionPath = Path.Combine(repoRoot, "VERSION");
			var engineVersion = File.Exists(versionPath) ? File.ReadAllText(versionPath).Trim() : "{DEV_VERSION}";
			var replaysDir = Path.Combine(Platform.SupportDir, "Replays", mod, engineVersion);
			var existingReplays = Directory.Exists(replaysDir)
				? Directory.GetFiles(replaysDir, "*.orarep").ToHashSet()
				: [];

			var runner = new HeadlessWorldRunner(replaysDir, existingReplays);
			try
			{
				var args = new Arguments(
				[
					$"Game.Mod={mod}",
					"Launch.Headless=true",
					$"Launch.Map={map}",
					$"Launch.TimeoutSeconds={timeoutSeconds}",
				]);

				Game.InitializeHeadless(args);
				runner.World = WaitForWorld(timeoutSeconds);
				return runner;
			}
			catch
			{
				runner.Dispose();
				throw;
			}
		}

		public void TickTo(int targetWorldTick, int timeoutSeconds = 60)
		{
			TickUntil(w => w.WorldTick >= targetWorldTick, timeoutSeconds);
		}

		public void TickUntil(Func<World, bool> predicate, int timeoutSeconds = 60)
		{
			var sw = Stopwatch.StartNew();
			while (!predicate(World))
			{
				if (sw.Elapsed.TotalSeconds >= timeoutSeconds)
					Assert.Fail($"Timed out after {timeoutSeconds}s at WorldTick={World.WorldTick}.");

				if (!Game.IsHeadlessRunning)
					Assert.Fail($"Headless engine stopped unexpectedly at WorldTick={World.WorldTick}.");

				if (Game.IsHeadlessOutOfSync)
					Assert.Fail($"Desync detected at WorldTick={World.WorldTick}.");

				if (World.HasFatalScriptError)
					Assert.Fail($"Fatal Lua script error at WorldTick={World.WorldTick}.");

				if (!Game.StepHeadless())
					Thread.Yield();
			}
		}

		static World WaitForWorld(int timeoutSeconds)
		{
			var sw = Stopwatch.StartNew();
			while (Game.HeadlessWorld == null)
			{
				if (sw.Elapsed.TotalSeconds >= timeoutSeconds)
					Assert.Fail($"Timed out after {timeoutSeconds}s waiting for World to load.");

				if (!Game.IsHeadlessRunning)
					Assert.Fail("Headless initialization failed before World loaded.");

				if (!Game.StepHeadless())
					Thread.Yield();
			}

			return Game.HeadlessWorld;
		}

		public void Dispose()
		{
			try
			{
				Game.ShutdownHeadless();
			}
			finally
			{
				if (Directory.Exists(replaysDir))
				{
					foreach (var file in Directory.GetFiles(replaysDir, "*.orarep"))
					{
						if (!existingReplays.Contains(file))
						{
							try
							{
								File.Delete(file);
							}
							catch (Exception)
							{
								// Best effort cleanup only.
							}
						}
					}
				}
			}
		}
	}
}
