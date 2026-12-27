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
using System.Linq;
using NUnit.Framework;
using OpenRA.Mods.Common.Traits;

namespace OpenRA.Test
{
	[TestFixture]
	[Category("Integration")]
	sealed class HeadlessGdi01ReinforcementsTest
	{
		[TestCase(TestName = "Headless gdi01 delivers timed reinforcements (in-process).")]
		public void Gdi01HeadlessReinforcements()
		{
			// Track every GDI unit ever added to the world (or carried by a GDI
			// landing craft) directly in C#, without modifying gdi01.lua or
			// spawning an external process.
			var seenIds = new HashSet<uint>();
			var seenByType = new Dictionary<string, int>();

			using var runner = HeadlessWorldRunner.StartMap("cnc", "gdi01");
			var world = runner.World;

			void RecordGdiActors()
			{
				foreach (var actor in world.Actors)
				{
					if (actor.Owner?.InternalName != "GDI")
						continue;

					RecordActor(actor);

					var cargo = actor.TraitOrDefault<Cargo>();
					if (cargo != null)
						foreach (var passenger in cargo.Passengers)
							RecordActor(passenger);
				}
			}

			void RecordActor(Actor actor)
			{
				if (seenIds.Add(actor.ActorID))
					seenByType[actor.Info.Name] = seenByType.GetValueOrDefault(actor.Info.Name) + 1;
			}

			// Mission start: MCV + 3 infantry reinforcements arrive by landing craft.
			runner.TickTo(100);
			RecordGdiActors();
			Assert.That(seenByType.GetValueOrDefault("mcv"), Is.GreaterThanOrEqualTo(1), "Expected starting MCV reinforcement.");
			Assert.That(seenByType.GetValueOrDefault("e1"), Is.GreaterThanOrEqualTo(3), "Expected starting infantry reinforcements.");

			// 10s (tick 250): second wave of 3 infantry arrives.
			runner.TickTo(400);
			RecordGdiActors();
			Assert.That(seenByType.GetValueOrDefault("e1"), Is.GreaterThanOrEqualTo(6), "Expected 10s infantry reinforcements.");

			// 60s (tick 1500): jeep reinforcement arrives.
			runner.TickTo(1600);
			RecordGdiActors();
			Assert.That(seenByType.GetValueOrDefault("jeep"), Is.GreaterThanOrEqualTo(1), "Expected 60s jeep reinforcement.");

			// Full 90s run (2250 ticks) completes cleanly without Lua errors.
			runner.TickTo(2250);
			Assert.That(world.WorldTick, Is.EqualTo(2250));
			Assert.That(world.HasFatalScriptError, Is.False);
			Assert.That(world.Players.Any(p => p.InternalName == "GDI"), Is.True);
		}
	}
}
