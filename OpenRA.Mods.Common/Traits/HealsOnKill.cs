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

using OpenRA.Primitives;
using OpenRA.Traits;

namespace OpenRA.Mods.Common.Traits
{
	[Desc("Heals this actor when it kills another actor.")]
	public class HealsOnKillInfo : ConditionalTraitInfo, Requires<IHealthInfo>
	{
		[Desc("Absolute amount of health points restored on kill.")]
		public readonly int Amount = 0;

		[Desc("Percentage of this actor's maximum health restored on kill.",
			"When both Amount and Percentage are defined, their sum will be applied.")]
		public readonly int Percentage = 0;

		[Desc("Player relationships of the killed actor that trigger healing.")]
		public readonly PlayerRelationship ValidRelationships = PlayerRelationship.Enemy | PlayerRelationship.Neutral;

		[Desc("Target types of the killed actor that trigger healing.",
			"Leave empty to allow all target types.")]
		public readonly BitSet<TargetableType> ValidTargets = default;

		[Desc("Target types of the killed actor that do not trigger healing.",
			"Overrules ValidTargets.")]
		public readonly BitSet<TargetableType> InvalidTargets = default;

		[Desc("DeathTypes that trigger healing.",
			"Leave empty to allow all DeathTypes.")]
		public readonly BitSet<DamageType> DeathTypes = default;

		[Desc("Damage types used when applying the heal.")]
		public readonly BitSet<DamageType> DamageTypes = default;

		public override object Create(ActorInitializer init) { return new HealsOnKill(init.Self, this); }
	}

	public class HealsOnKill : ConditionalTrait<HealsOnKillInfo>, INotifyAppliedDamage
	{
		readonly IHealth health;

		public HealsOnKill(Actor self, HealsOnKillInfo info)
			: base(info)
		{
			health = self.Trait<IHealth>();
		}

		void INotifyAppliedDamage.AppliedDamage(Actor self, Actor damaged, AttackInfo e)
		{
			if (IsTraitDisabled || e.DamageState != DamageState.Dead || damaged == self || self.IsDead)
				return;

			if (!Info.ValidRelationships.HasRelationship(self.Owner.RelationshipWith(damaged.Owner)))
				return;

			if (!Info.DeathTypes.IsEmpty && !e.Damage.DamageTypes.Overlaps(Info.DeathTypes))
				return;

			var targetTypes = damaged.GetEnabledTargetTypes();
			if (!Info.ValidTargets.IsEmpty && !Info.ValidTargets.Overlaps(targetTypes))
				return;

			if (Info.InvalidTargets.Overlaps(targetTypes))
				return;

			// Cast to long to avoid overflow when multiplying by the health
			var healAmount = (int)(Info.Amount + Info.Percentage * (long)health.MaxHP / 100);
			if (healAmount <= 0)
				return;

			health.InflictDamage(self, self, new Damage(-healAmount, Info.DamageTypes), true);
		}
	}
}
