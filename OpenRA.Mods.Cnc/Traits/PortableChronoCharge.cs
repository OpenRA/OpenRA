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

using OpenRA.Traits;

namespace OpenRA.Mods.Cnc.Traits
{
	[Desc("Shared cooldown for actors with multiple conditional PortableChrono traits.")]
	sealed class PortableChronoChargeInfo : TraitInfo
	{
		public override object Create(ActorInitializer init) { return new PortableChronoCharge(); }
	}

	sealed class PortableChronoCharge : ITick, ISync
	{
		[VerifySync]
		public int ChargeTick { get; private set; }

		public bool IsReady => ChargeTick <= 0;

		public void ResetChargeTime(int delay)
		{
			ChargeTick = delay;
		}

		void ITick.Tick(Actor self)
		{
			if (ChargeTick > 0)
				ChargeTick--;
		}
	}
}
