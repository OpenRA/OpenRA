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
using AI.Fuzzy.Library;
using NUnit.Framework;
using OpenRA.Mods.Common.Traits.BotModules.Squads;

namespace OpenRA.Test
{
	[TestFixture]
	sealed class AttackOrFleeFuzzyTest
	{
		[TestCase(100, 100, 100, 100, 15)]
		[TestCase(100, 0, 0, 0, 15)]
		[TestCase(50, 50, 100, 100, 15)]
		[TestCase(30, 100, 0, 100, 36.946090047393362)]
		[TestCase(30, 100, 0, 50, double.NaN)]
		[TestCase(0, 0, 100, 70, 15)]
		[TestCase(0, 0, 100, 150, double.NaN)]
		[TestCase(0, 100, 100, 150, 36.666666666666664)]
		[TestCase(0, 100, 0, 100, 36.666666666666664)]
		[TestCase(35, 65, 87.5, 112.5, 23.483542319749233)]
		[TestCase(25, 35, 105, 95, 15)]
		[TestCase(55, 45, 115, 85, 15)]
		public void DefaultMatchesCharacterization(
			double ownHealth, double enemyHealth, double relativeAttackPower, double relativeSpeed, double expected)
		{
			var actual = CalculateAttackOrFlee(AttackOrFleeFuzzy.Default,
				ownHealth, enemyHealth, relativeAttackPower, relativeSpeed);

			if (double.IsNaN(expected))
				Assert.That(actual, Is.NaN);
			else
				Assert.That(actual, Is.EqualTo(expected).Within(0.000001));
		}

		[TestCase(100, 100, 150, 100, 15)]
		[TestCase(100, 100, 100, 100, 36.666666666666664)]
		[TestCase(100, 100, 50, 100, 36.666666666666664)]
		[TestCase(100, 0, 112.5, 100, 30.255880072370125)]
		[TestCase(100, 0, 87.5, 100, 37.305232558139537)]
		[TestCase(50, 100, 100, 100, 15)]
		public void RushMatchesCharacterization(
			double ownHealth, double enemyHealth, double relativeAttackPower, double relativeSpeed, double expected)
		{
			var actual = CalculateAttackOrFlee(AttackOrFleeFuzzy.Rush,
				ownHealth, enemyHealth, relativeAttackPower, relativeSpeed);

			Assert.That(actual, Is.EqualTo(expected).Within(0.000001));
		}

		[TestCase(100, 100, 100, 100, true)]
		[TestCase(30, 100, 0, 100, false)]
		[TestCase(0, 0, 100, 150, false)]
		public void CanAttackMatchesCharacterization(
			double ownHealth, double enemyHealth, double relativeAttackPower, double relativeSpeed, bool expected)
		{
			var attackChance = CalculateAttackOrFlee(AttackOrFleeFuzzy.Default,
				ownHealth, enemyHealth, relativeAttackPower, relativeSpeed);

			Assert.That(!double.IsNaN(attackChance) && attackChance < 30, Is.EqualTo(expected));
		}

		static double CalculateAttackOrFlee(
			AttackOrFleeFuzzy fuzzy, double ownHealth, double enemyHealth, double relativeAttackPower, double relativeSpeed)
		{
			lock (fuzzy.fuzzyEngineLock)
			{
				var inputs = new Dictionary<FuzzyVariable, double>
				{
					{ fuzzy.fuzzyEngine.InputByName("OwnHealth"), ownHealth },
					{ fuzzy.fuzzyEngine.InputByName("EnemyHealth"), enemyHealth },
					{ fuzzy.fuzzyEngine.InputByName("RelativeAttackPower"), relativeAttackPower },
					{ fuzzy.fuzzyEngine.InputByName("RelativeSpeed"), relativeSpeed }
				};

				var result = fuzzy.fuzzyEngine.Calculate(inputs);
				return result[fuzzy.fuzzyEngine.OutputByName("AttackOrFlee")];
			}
		}
	}
}
