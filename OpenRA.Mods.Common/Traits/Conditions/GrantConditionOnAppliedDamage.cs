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
	[Desc("Grants a condition to this actor when it applies damage to another actor.")]
	public class GrantConditionOnAppliedDamageInfo : ConditionalTraitInfo
	{
		[FieldLoader.Require]
		[GrantedConditionReference]
		[Desc("The condition to grant.")]
		public readonly string Condition = null;

		[Desc("Duration of the condition (in ticks). Set to 0 for a permanent condition.")]
		public readonly int Duration = 0;

		[Desc("If true, subsequent triggers add Duration to the remaining time instead of resetting it.",
			"Only applies when Duration > 0.")]
		public readonly bool AccumulateDuration = false;

		[Desc("Damage states of the damaged actor after the hit that trigger the condition.",
			"Available options are: Undamaged, Light, Medium, Heavy, Critical, Dead.")]
		public readonly DamageState ValidDamageStates =
			DamageState.Undamaged | DamageState.Light | DamageState.Medium | DamageState.Heavy | DamageState.Critical | DamageState.Dead;

		[Desc("Player relationships of the damaged actor that trigger the condition.")]
		public readonly PlayerRelationship ValidRelationships = PlayerRelationship.Enemy | PlayerRelationship.Neutral;

		[Desc("Target types of the damaged actor that trigger the condition.",
			"Leave empty to allow all target types.")]
		public readonly BitSet<TargetableType> ValidTargets = default;

		[Desc("Target types of the damaged actor that do not trigger the condition.",
			"Overrules ValidTargets.")]
		public readonly BitSet<TargetableType> InvalidTargets = default;

		[Desc("Damage types that trigger the condition.",
			"Leave empty to allow all damage types.")]
		public readonly BitSet<DamageType> DamageTypes = default;

		public override object Create(ActorInitializer init) { return new GrantConditionOnAppliedDamage(this); }
	}

	public class GrantConditionOnAppliedDamage : ConditionalTrait<GrantConditionOnAppliedDamageInfo>, INotifyAppliedDamage, ITick, ISync
	{
		int token = Actor.InvalidConditionToken;

		[VerifySync]
		int remainingTicks;

		public GrantConditionOnAppliedDamage(GrantConditionOnAppliedDamageInfo info)
			: base(info) { }

		void INotifyAppliedDamage.AppliedDamage(Actor self, Actor damaged, AttackInfo e)
		{
			if (IsTraitDisabled || self.IsDead || damaged == self || e.Damage.Value <= 0)
				return;

			if (!Info.ValidDamageStates.HasFlag(e.DamageState))
				return;

			if (!Info.ValidRelationships.HasRelationship(self.Owner.RelationshipWith(damaged.Owner)))
				return;

			if (!Info.DamageTypes.IsEmpty && !e.Damage.DamageTypes.Overlaps(Info.DamageTypes))
				return;

			var targetTypes = damaged.GetEnabledTargetTypes();
			if (!Info.ValidTargets.IsEmpty && !Info.ValidTargets.Overlaps(targetTypes))
				return;

			if (Info.InvalidTargets.Overlaps(targetTypes))
				return;

			if (Info.Duration > 0)
			{
				if (Info.AccumulateDuration)
					remainingTicks += Info.Duration;
				else
					remainingTicks = Info.Duration;
			}

			if (token == Actor.InvalidConditionToken)
				token = self.GrantCondition(Info.Condition);
		}

		void ITick.Tick(Actor self)
		{
			if (Info.Duration <= 0 || token == Actor.InvalidConditionToken)
				return;

			if (--remainingTicks <= 0)
			{
				self.World.AddFrameEndTask(_ =>
				{
					if (!self.Disposed && remainingTicks <= 0 && token != Actor.InvalidConditionToken)
						token = self.RevokeCondition(token);
				});
			}
		}

		protected override void TraitDisabled(Actor self)
		{
			remainingTicks = 0;
			if (token != Actor.InvalidConditionToken)
				token = self.RevokeCondition(token);
		}
	}
}
