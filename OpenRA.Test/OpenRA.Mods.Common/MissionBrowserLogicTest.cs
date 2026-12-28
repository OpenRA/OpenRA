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
using NUnit.Framework;
using OpenRA.Mods.Common.Widgets.Logic;

namespace OpenRA.Test
{
	[TestFixture]
	sealed class MissionBrowserLogicTest
	{
		[TestCase(TestName = "Missions without a progress record are neither completed nor locked")]
		public void MissingRecord_IsNeitherCompletedNorLocked()
		{
			Assert.That(MissionBrowserLogic.IsCompletedMission(null), Is.False);
			Assert.That(MissionBrowserLogic.IsLockedMission(null), Is.False);
			Assert.That(MissionBrowserLogic.IsCompletedMission(new Dictionary<string, string>()), Is.False);
			Assert.That(MissionBrowserLogic.IsLockedMission(new Dictionary<string, string>()), Is.False);
		}

		[TestCase(TestName = "Only the exact value true marks a mission as completed")]
		public void IsCompletedMission_RequiresExactTrue()
		{
			Assert.That(MissionBrowserLogic.IsCompletedMission(new Dictionary<string, string> { ["completed"] = "true" }), Is.True);
			Assert.That(MissionBrowserLogic.IsCompletedMission(new Dictionary<string, string> { ["completed"] = "false" }), Is.False);
			Assert.That(MissionBrowserLogic.IsCompletedMission(new Dictionary<string, string> { ["completed"] = "TRUE" }), Is.False);
			Assert.That(MissionBrowserLogic.IsCompletedMission(new Dictionary<string, string> { ["attempts"] = "3" }), Is.False);
		}

		[TestCase(TestName = "Only the exact value true marks a mission as locked")]
		public void IsLockedMission_RequiresExactTrue()
		{
			Assert.That(MissionBrowserLogic.IsLockedMission(new Dictionary<string, string> { ["locked"] = "true" }), Is.True);
			Assert.That(MissionBrowserLogic.IsLockedMission(new Dictionary<string, string> { ["locked"] = "false" }), Is.False);
			Assert.That(MissionBrowserLogic.IsLockedMission(new Dictionary<string, string> { ["locked"] = "TRUE" }), Is.False);
			Assert.That(MissionBrowserLogic.IsLockedMission(new Dictionary<string, string> { ["completed"] = "true" }), Is.False);
		}

		[TestCase(TestName = "The best time of the highest difficulty is returned")]
		public void BestTimeTicksForHighestDifficulty_ReturnsMatchingBestTime()
		{
			var record = new Dictionary<string, string>
			{
				["highestDifficulty"] = "hard",
				["bestTime.easy"] = "18850",
				["bestTime.hard"] = "40050"
			};

			Assert.That(MissionBrowserLogic.BestTimeTicksForHighestDifficulty(record), Is.EqualTo(40050));
		}

		[TestCase(TestName = "A missing best time for the highest difficulty never falls back to another difficulty")]
		public void BestTimeTicksForHighestDifficulty_DoesNotFallBackToOtherDifficulties()
		{
			var record = new Dictionary<string, string>
			{
				["highestDifficulty"] = "hard",
				["bestTime.easy"] = "18850"
			};

			Assert.That(MissionBrowserLogic.BestTimeTicksForHighestDifficulty(record), Is.Null);
		}

		[TestCase(TestName = "Without a highest difficulty there is no best time to show")]
		public void BestTimeTicksForHighestDifficulty_RequiresHighestDifficulty()
		{
			var record = new Dictionary<string, string> { ["bestTime.hard"] = "40050" };

			Assert.That(MissionBrowserLogic.BestTimeTicksForHighestDifficulty(record), Is.Null);
			Assert.That(MissionBrowserLogic.BestTimeTicksForHighestDifficulty(null), Is.Null);
			Assert.That(MissionBrowserLogic.BestTimeTicksForHighestDifficulty(new Dictionary<string, string>()), Is.Null);
		}

		[TestCase(TestName = "A malformed best time is ignored")]
		public void BestTimeTicksForHighestDifficulty_IgnoresMalformedTicks()
		{
			var record = new Dictionary<string, string>
			{
				["highestDifficulty"] = "hard",
				["bestTime.hard"] = "soon"
			};

			Assert.That(MissionBrowserLogic.BestTimeTicksForHighestDifficulty(record), Is.Null);
		}

		[TestCase(TestName = "A negative best time is ignored")]
		public void BestTimeTicksForHighestDifficulty_RejectsNegativeTicks()
		{
			var record = new Dictionary<string, string>
			{
				["highestDifficulty"] = "hard",
				["bestTime.hard"] = "-40050"
			};

			Assert.That(MissionBrowserLogic.BestTimeTicksForHighestDifficulty(record), Is.Null);
		}
	}
}
