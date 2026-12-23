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
using OpenRA.Traits;

namespace OpenRA.Mods.Common.Traits
{
	[TraitLocation(SystemActors.World)]
	[Desc("Allows loose resource cells to grow in density and spread to adjacent cells without a seeding actor.")]
	public class ResourceGrowthInfo : TraitInfo, IRulesetLoaded<ActorInfo>, Requires<IResourceLayerInfo>
	{
		[FieldLoader.Require]
		[Desc("Resource type to grow and spread.")]
		public readonly string ResourceType = null;

		[Desc("Ticks between density growth attempts. Set to 0 or negative to disable density growth.")]
		public readonly int GrowthInterval = 250;

		[Desc("Percentage chance (0-100) for each selected cell to grow in density.")]
		public readonly int GrowthChance = 100;

		[Desc("Amount of density added per growth step.")]
		public readonly int GrowthAmount = 1;

		[Desc("Ticks between spread attempts to adjacent empty cells. Set to 0 or negative to disable spreading.")]
		public readonly int SpreadInterval = 500;

		[Desc("Percentage chance (0-100) for each selected cell to spread to an adjacent empty cell.")]
		public readonly int SpreadChance = 100;

		[Desc("Initial density of newly spread resource cells.")]
		public readonly int SpreadAmount = 1;

		[Desc("Minimum density a resource cell must have before it can spread to adjacent cells.")]
		public readonly int MinSpreadDensity = 6;

		[Desc("Maximum number of resource cells processed per growth/spread interval. Set to 0 to process all cells.")]
		public readonly int MaxCellsPerStep = 1;

		void IRulesetLoaded<ActorInfo>.RulesetLoaded(Ruleset rules, ActorInfo ai)
		{
			var resourceLayerInfo = ai.TraitInfoOrDefault<IResourceLayerInfo>();
			if (resourceLayerInfo != null && !resourceLayerInfo.TryGetResourceIndex(ResourceType, out _))
				throw new YamlException($"ResourceGrowth references unknown ResourceType '{ResourceType}'.");
		}

		public override object Create(ActorInitializer init) { return new ResourceGrowth(init.Self, this); }
	}

	public class ResourceGrowth : ITick, ISeedableResource, INotifyActorDisposing
	{
		readonly ResourceGrowthInfo info;
		readonly IResourceLayer resourceLayer;
		readonly List<CPos> trackedCells = [];
		readonly CellLayer<int> cellIndices;

		bool initialized;
		int growthTicks;
		int spreadTicks;

		public ResourceGrowth(Actor self, ResourceGrowthInfo info)
		{
			this.info = info;
			resourceLayer = self.Trait<IResourceLayer>();
			cellIndices = new CellLayer<int>(self.World.Map);
			cellIndices.Clear(-1);

			growthTicks = info.GrowthInterval;
			spreadTicks = info.SpreadInterval;

			resourceLayer.CellChanged += OnCellChanged;
		}

		void EnsureInitialized(World world)
		{
			if (initialized)
				return;

			initialized = true;
			foreach (var cell in world.Map.AllCells)
				if (resourceLayer.GetResource(cell).Type == info.ResourceType)
					TrackCell(cell);
		}

		void OnCellChanged(CPos cell, string resourceType)
		{
			if (resourceType == info.ResourceType)
				TrackCell(cell);
			else
				UntrackCell(cell);
		}

		void TrackCell(CPos cell)
		{
			if (!cellIndices.Contains(cell) || cellIndices[cell] != -1)
				return;

			cellIndices[cell] = trackedCells.Count;
			trackedCells.Add(cell);
		}

		void UntrackCell(CPos cell)
		{
			if (!cellIndices.Contains(cell))
				return;

			var index = cellIndices[cell];
			if (index == -1)
				return;

			var lastIndex = trackedCells.Count - 1;
			if (index != lastIndex)
			{
				var lastCell = trackedCells[lastIndex];
				trackedCells[index] = lastCell;
				cellIndices[lastCell] = index;
			}

			trackedCells.RemoveAt(lastIndex);
			cellIndices[cell] = -1;
		}

		void ITick.Tick(Actor self)
		{
			EnsureInitialized(self.World);

			if (info.GrowthInterval > 0 && --growthTicks <= 0)
			{
				GrowStep(self.World);
				growthTicks = info.GrowthInterval;
			}

			if (info.SpreadInterval > 0 && --spreadTicks <= 0)
			{
				SpreadStep(self.World);
				spreadTicks = info.SpreadInterval;
			}
		}

		void ISeedableResource.Seed(Actor self)
		{
			EnsureInitialized(self.World);

			if (info.GrowthInterval > 0)
				GrowStep(self.World);

			if (info.SpreadInterval > 0)
				SpreadStep(self.World);
		}

		void GrowStep(World world)
		{
			if (trackedCells.Count == 0 || info.GrowthChance <= 0 || info.GrowthAmount <= 0)
				return;

			if (info.MaxCellsPerStep > 0)
			{
				var attempts = Math.Min(info.MaxCellsPerStep, trackedCells.Count);
				for (var i = 0; i < attempts; i++)
				{
					var cell = trackedCells[world.SharedRandom.Next(trackedCells.Count)];
					TryGrowCell(world, cell);
				}
			}
			else
			{
				var count = trackedCells.Count;
				for (var i = 0; i < count; i++)
					TryGrowCell(world, trackedCells[i]);
			}
		}

		void TryGrowCell(World world, CPos cell)
		{
			if (info.GrowthChance < 100 && world.SharedRandom.Next(100) >= info.GrowthChance)
				return;

			if (resourceLayer.CanAddResource(info.ResourceType, cell, 1))
			{
				var amount = (byte)Math.Min(info.GrowthAmount, resourceLayer.GetMaxDensity(info.ResourceType));
				resourceLayer.AddResource(info.ResourceType, cell, amount);
			}
		}

		void SpreadStep(World world)
		{
			if (trackedCells.Count == 0 || info.SpreadChance <= 0 || info.SpreadAmount <= 0)
				return;

			if (info.MaxCellsPerStep > 0)
			{
				var attempts = Math.Min(info.MaxCellsPerStep, trackedCells.Count);
				for (var i = 0; i < attempts; i++)
				{
					var cell = trackedCells[world.SharedRandom.Next(trackedCells.Count)];
					TrySpreadCell(world, cell);
				}
			}
			else
			{
				var count = trackedCells.Count;
				for (var i = 0; i < count; i++)
					TrySpreadCell(world, trackedCells[i]);
			}
		}

		void TrySpreadCell(World world, CPos cell)
		{
			if (resourceLayer.GetResource(cell).Density < info.MinSpreadDensity)
				return;

			if (info.SpreadChance < 100 && world.SharedRandom.Next(100) >= info.SpreadChance)
				return;

			var spreadAmount = (byte)Math.Min(info.SpreadAmount, resourceLayer.GetMaxDensity(info.ResourceType));
			var directions = CVec.Directions;
			var startIndex = world.SharedRandom.Next(directions.Length);
			for (var d = 0; d < directions.Length; d++)
			{
				var neighbor = cell + directions[(startIndex + d) % directions.Length];
				if (resourceLayer.GetResource(neighbor).Type == null &&
					resourceLayer.CanAddResource(info.ResourceType, neighbor, spreadAmount))
				{
					resourceLayer.AddResource(info.ResourceType, neighbor, spreadAmount);
					break;
				}
			}
		}

		void INotifyActorDisposing.Disposing(Actor self)
		{
			resourceLayer.CellChanged -= OnCellChanged;
		}
	}
}
