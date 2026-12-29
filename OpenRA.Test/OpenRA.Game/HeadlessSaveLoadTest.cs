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
using OpenRA.Network;

namespace OpenRA.Test
{
	[TestFixture]
	[Category("Integration")]
	sealed class HeadlessSaveLoadTest
	{
		const string SaveFileName = "headless-regression.orasav";
		const int SaveTimeoutSeconds = 30;
		const int LoadTimeoutSeconds = 60;

		string realSupportDir;
		string isolatedSupportDir;

		static string ResolveDefaultUserSupportDir()
		{
			if (OperatingSystem.IsMacOS())
				return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "Library", "Application Support", "OpenRA");

			if (OperatingSystem.IsWindows())
				return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "OpenRA");

			var xdg = Environment.GetEnvironmentVariable("XDG_CONFIG_HOME");
			var configRoot = !string.IsNullOrEmpty(xdg)
				? xdg
				: Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), ".config");
			return Path.Combine(configRoot, "openra");
		}

		[OneTimeSetUp]
		public void OneTimeSetUp()
		{
			realSupportDir = ResolveDefaultUserSupportDir();
			var realContentDir = Path.Combine(realSupportDir, "Content");
			if (!Directory.Exists(Path.Combine(realContentDir, "cnc")))
				Assert.Ignore("Content for mod 'cnc' is not installed in the user support directory.");

			// Run the whole test in an isolated support directory so that the
			// real Platform.SupportDir (and any existing user savegames) stays
			// untouched. This must happen before Platform.SupportDir is first
			// accessed by the headless runner.
			isolatedSupportDir = Path.Combine(Path.GetTempPath(), "OpenRA-HeadlessSaveLoad-" + Guid.NewGuid().ToString("N"));
			Directory.CreateDirectory(isolatedSupportDir);
			Directory.CreateSymbolicLink(Path.Combine(isolatedSupportDir, "Content"), realContentDir);
			Platform.OverrideSupportDir(isolatedSupportDir);
		}

		[OneTimeTearDown]
		public void OneTimeTearDown()
		{
			if (string.IsNullOrEmpty(isolatedSupportDir))
				return;

			try
			{
				var contentLink = Path.Combine(isolatedSupportDir, "Content");
				if (Directory.Exists(contentLink))
					Directory.Delete(contentLink, false);
				if (Directory.Exists(isolatedSupportDir))
					Directory.Delete(isolatedSupportDir, true);
			}
			catch (Exception)
			{
				// Best effort cleanup only.
			}
		}

		static List<(string Type, CPos Location)> SnapshotHumanUnits(World world)
		{
			var human = world.Players.First(p => !p.NonCombatant && !p.IsBot);
			return world.Actors
				.Where(a => !a.IsDead && a.IsInWorld && a.OccupiesSpace != null && a.Owner == human)
				.Select(a => (Type: a.Info.Name, a.Location))
				.OrderBy(u => u.Type)
				.ThenBy(u => u.Location.X)
				.ThenBy(u => u.Location.Y)
				.ToList();
		}

		[TestCase(TestName = "Headless save/load round-trip preserves concrete game state (in-process).")]
		public void HeadlessSaveLoadPreservesGameState()
		{
			string mapUid;
			int savedTick;
			List<(string Type, CPos Location)> savedUnits;

			// 1. Start gdi01 headlessly, wait until the starting MCV and
			// infantry have landed and settled, remember the concrete game
			// state, then request a savegame.
			using (var runner = HeadlessWorldRunner.StartMap("cnc", "gdi01"))
			{
				mapUid = runner.World.Map.Uid;
				runner.TickTo(200);

				savedUnits = SnapshotHumanUnits(runner.World);
				Assert.That(savedUnits.Count(u => u.Type == "mcv"), Is.GreaterThanOrEqualTo(1), "Expected the starting MCV to have landed before saving.");
				Assert.That(savedUnits.Count(u => u.Type == "e1"), Is.GreaterThanOrEqualTo(3), "Expected the starting infantry to have landed before saving.");

				savedTick = runner.World.WorldTick;
				runner.World.RequestGameSave(SaveFileName, isAutosave: false);

				// Wait for the real save to be written (GameSaved confirmation
				// via the .orasav file appearing in the isolated SupportDir)
				// instead of relying on a rigid tick count.
				var saveSw = Stopwatch.StartNew();
				while (Directory.GetFiles(isolatedSupportDir, SaveFileName, SearchOption.AllDirectories).Length == 0)
				{
					Assert.That(saveSw.Elapsed.TotalSeconds, Is.LessThan(SaveTimeoutSeconds),
						$"Timed out after {SaveTimeoutSeconds}s waiting for the savegame to be written.");
					Assert.That(runner.World.HasFatalScriptError, Is.False, "Fatal Lua script error while saving.");
					if (!Game.StepHeadless())
						Thread.Yield();
				}
			}

			var saveFiles = Directory.GetFiles(isolatedSupportDir, SaveFileName, SearchOption.AllDirectories);
			Assert.That(saveFiles, Has.Length.EqualTo(1), "Expected exactly one savegame inside the isolated SupportDir.");
			Assert.That(Directory.GetFiles(realSupportDir, SaveFileName, SearchOption.AllDirectories), Is.Empty,
				"Savegame was written to the real user SupportDir instead of the isolated one.");

			// 2. Boot a fresh headless world and load the savegame into it,
			// waiting until the loaded world is fully restored.
			using (var runner = HeadlessWorldRunner.StartMap("cnc", "gdi01"))
			{
				var initialWorld = runner.World;
				var orders = new List<Order>
				{
					Order.FromTargetString("LoadGameSave", SaveFileName, true),
					Order.Command($"state {Session.ClientState.Ready}")
				};
				Game.CreateAndStartLocalServer(mapUid, orders);

				var loadSw = Stopwatch.StartNew();
				while (Game.HeadlessWorld == null || Game.HeadlessWorld == initialWorld || Game.HeadlessWorld.IsLoadingGameSave)
				{
					Assert.That(loadSw.Elapsed.TotalSeconds, Is.LessThan(LoadTimeoutSeconds),
						$"Timed out after {LoadTimeoutSeconds}s waiting for the savegame to load.");
					if (!Game.StepHeadless())
						Thread.Yield();
				}

				var loadedWorld = Game.HeadlessWorld;
				Assert.That(loadedWorld.HasFatalScriptError, Is.False, "Fatal Lua script error after loading the savegame.");
				Assert.That(loadedWorld.WorldTick, Is.GreaterThanOrEqualTo(savedTick), "Loaded world did not restore to at least the saved tick.");

				// The concrete saved state (unit types and positions) must
				// round-trip exactly through the savegame.
				Assert.That(SnapshotHumanUnits(loadedWorld), Is.EqualTo(savedUnits),
					"Loaded game state does not match the saved game state.");

				// The loaded simulation must keep running cleanly.
				var stableTick = loadedWorld.WorldTick + 20;
				while (loadedWorld.WorldTick < stableTick)
				{
					Assert.That(loadSw.Elapsed.TotalSeconds, Is.LessThan(LoadTimeoutSeconds),
						$"Timed out after loading at WorldTick={loadedWorld.WorldTick}.");
					Assert.That(loadedWorld.HasFatalScriptError, Is.False, "Fatal Lua script error after loading the savegame.");
					if (!Game.StepHeadless())
						Thread.Yield();
				}
			}
		}
	}
}
