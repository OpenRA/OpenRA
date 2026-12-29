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

using NUnit.Framework;

namespace OpenRA.Test
{
	[TestFixture]
	sealed class WRotTest
	{
		static WRot Slope(int roll) => new(new WAngle(roll), WAngle.Zero, WAngle.Zero);

		[Test]
		public void SLerpPreservesIdenticalSlopes()
		{
			var ramp = Slope(64);
			Assert.That(WRot.SLerp(ramp, ramp, 1, 2), Is.EqualTo(ramp));
		}

		[Test]
		public void SLerpChoosesTheNearerEndpointWhenBothWeightsAreZero()
		{
			var ramp = Slope(64);

			// Interpolating produces a slightly different quaternion than constructing the same roll directly.
			var nearRamp = WRot.SLerp(ramp, Slope(32), 1, 4);
			Assert.That(WRot.SLerp(nearRamp, ramp, 17, 256), Is.EqualTo(nearRamp));
			Assert.That(WRot.SLerp(nearRamp, ramp, 1, 2), Is.EqualTo(nearRamp));
			Assert.That(WRot.SLerp(nearRamp, ramp, 239, 256), Is.EqualTo(ramp));
		}

		[Test]
		public void SLerpInterpolatesFromSlopeToFlatGround()
		{
			Assert.That(WRot.SLerp(Slope(64), WRot.None, 1, 2), Is.EqualTo(Slope(32)));
		}
	}
}
