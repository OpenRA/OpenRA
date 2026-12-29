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
using System.IO;
using System.Linq;
using Eluant;
using OpenRA.Mods.Common.Traits;
using OpenRA.Network;
using OpenRA.Scripting;
using OpenRA.Traits;
using OpenRA.Widgets;

namespace OpenRA.Mods.Common.Scripting
{
	[ScriptGlobal("Map")]
	public class MapGlobal : ScriptGlobal
	{
		readonly SpawnMapActors sma;
		readonly World world;
		readonly GameSettings gameSettings;
		bool missionStartRequested;

		public MapGlobal(ScriptContext context)
			: base(context)
		{
			sma = context.World.WorldActor.Trait<SpawnMapActors>();
			world = context.World;
			gameSettings = Game.Settings.Game;

			// Register map actors as globals (yuck!)
			foreach (var kv in sma.Actors)
				context.RegisterMapActor(kv.Key, kv.Value);
		}

		[Desc("Returns a table of all actors within the requested region, filtered using the specified function.")]
		public Actor[] ActorsInCircle(WPos location, WDist radius, [ScriptEmmyTypeOverride("fun(a: actor):boolean")] LuaFunction filter = null)
		{
			var actors = Context.World.FindActorsInCircle(location, radius);
			return FilteredObjects(actors, filter).ToArray();
		}

		[Desc("Returns a table of all actors within the requested rectangle, filtered using the specified function.")]
		public Actor[] ActorsInBox(WPos topLeft, WPos bottomRight, [ScriptEmmyTypeOverride("fun(a: actor):boolean")] LuaFunction filter = null)
		{
			var actors = Context.World.ActorMap.ActorsInBox(topLeft, bottomRight);
			return FilteredObjects(actors, filter).ToArray();
		}

		// HACK: This API method abuses the coordinate system, and should be removed
		// in favour of proper actor queries.  See #8549.
		[Obsolete("This function will be removed in future versions. Use Map.ActorsInWorld instead.")]
		[Desc("Returns the location of the top-left corner of the map (assuming zero terrain height).")]
		public WPos TopLeft => Context.World.Map.ProjectedTopLeft;

		// HACK: This API method abuses the coordinate system, and should be removed
		// in favour of proper actor queries.  See #8549.
		[Obsolete("This function will be removed in future versions. Use Map.ActorsInWorld instead.")]
		[Desc("Returns the location of the bottom-right corner of the map (assuming zero terrain height).")]
		public WPos BottomRight => Context.World.Map.ProjectedBottomRight;

		[Desc("Returns a random cell inside the visible region of the map.")]
		public CPos RandomCell()
		{
			return Context.World.Map.ChooseRandomCell(Context.World.SharedRandom);
		}

		[Desc("Returns a random cell on the visible border of the map.")]
		public CPos RandomEdgeCell()
		{
			return Context.World.Map.ChooseRandomEdgeCell(Context.World.SharedRandom);
		}

		[Desc("Returns the closest cell on the visible border of the map from the given cell.")]
		public CPos ClosestEdgeCell(CPos givenCell)
		{
			return Context.World.Map.ChooseClosestEdgeCell(givenCell);
		}

		[Desc("Returns the first cell on the visible border of the map from the given cell,",
			"matching the filter function called as function(cell: cpos):boolean.")]
		public CPos ClosestMatchingEdgeCell(CPos givenCell, [ScriptEmmyTypeOverride("fun(cell: cpos):boolean")] LuaFunction filter)
		{
			return FilteredObjects(Context.World.Map.AllEdgeCells.OrderBy(c => (givenCell - c).Length), filter).FirstOrDefault();
		}

		[Desc("Returns the center of a cell in world coordinates.")]
		public WPos CenterOfCell(CPos cell)
		{
			return Context.World.Map.CenterOfCell(cell);
		}

		[Desc("Returns the type of the terrain at the target cell.")]
		public string TerrainType(CPos cell)
		{
			return Context.World.Map.GetTerrainInfo(cell).Type;
		}

		[Desc("Returns the name of the map's folder or file, which is how missions.yaml identifies a mission.")]
		public string MissionId => Path.GetFileName(world.Map.Package.Name.TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar));

		[Desc("Returns the id of the campaign this mission was started in (via the campaign browser), " +
			"or nil when the mission was started from the classic mission browser. " +
			"The id is carried in the lobby settings, so it survives save/load.")]
		public string CampaignId
		{
			get
			{
				var campaignId = world.LobbyInfo.GlobalSettings.OptionOrDefault(Session.Global.CampaignIdOptionId, null);
				return string.IsNullOrEmpty(campaignId) ? null : campaignId;
			}
		}

		[Desc("Returns true if there is only one human player.")]
		public bool IsSinglePlayer => Context.World.LobbyInfo.NonBotPlayers.Count() == 1;

		[Desc("Returns true if this is a shellmap and the player has paused animations.")]
		public bool IsPausedShellmap => Context.World.Type == WorldType.Shellmap && gameSettings.PauseShellmap;

		[Desc("Queue a locally available mission by folder/file name (as in missions.yaml) or map UID, " +
			"from a shellmap or a finished singleplayer mission. " +
			"Returns false for an unavailable map, a duplicate pending request, replay, or an unsupported world. " +
			"Launch occurs after this Lua call returns; true means queued, not that loading has completed. " +
			"Compatible unlocked difficulty and gamespeed options are retained; other options use map defaults. " +
			"The script is responsible for playing any intro movie before calling this method.")]
		public bool StartMission(string mapIdOrUid)
		{
			if (missionStartRequested || string.IsNullOrEmpty(mapIdOrUid) || !Game.IsCurrentWorld(world) || world.IsReplay
				|| (world.Type != WorldType.Shellmap && (world.Type != WorldType.Regular || !world.IsGameOver
					|| world.LocalPlayer == null || world.LobbyInfo.GlobalSettings.Dedicated
					|| world.LobbyInfo.NonBotClients.Count() != 1)))
				return false;

			var modData = Game.ModData;
			var uid = modData.MapCache.GetUpdatedMap(mapIdOrUid) ?? modData.MapCache.GetByFileName(mapIdOrUid)?.Uid;
			if (uid == null)
				return false;

			var map = modData.MapCache[uid];
			if (map.Status != MapStatus.Available)
				return false;

			var orders = new List<Order>();
			var options = map.PlayerActorInfo.TraitInfos<ILobbyOptions>()
				.Concat(map.WorldActorInfo.TraitInfos<ILobbyOptions>())
				.SelectMany(t => t.LobbyOptions(map));
			foreach (var option in options)
			{
				if (option.IsLocked || (option.Id != "difficulty" && option.Id != "gamespeed"))
					continue;

				var value = world.LobbyInfo.GlobalSettings.OptionOrDefault(option.Id, option.DefaultValue);
				if (option.Values.ContainsKey(value))
					orders.Add(Order.Command($"option {option.Id} {value}"));
			}

			// Carry the campaign context into the next mission's lobby settings, where the
			// game save serialization preserves it across save/load.
			var campaignId = world.LobbyInfo.GlobalSettings.OptionOrDefault(Session.Global.CampaignIdOptionId, null);
			if (!string.IsNullOrEmpty(campaignId) && !campaignId.Any(char.IsWhiteSpace))
				orders.Add(Order.Command($"option {Session.Global.CampaignIdOptionId} {campaignId}"));

			orders.Add(Order.Command($"state {Session.ClientState.Ready}"));
			missionStartRequested = true;

			// Never dispose the calling ScriptContext while it is still executing Lua.
			Game.RunAfterTick(() =>
			{
				if (!Game.IsCurrentWorld(world))
					return;

				var updatedUid = modData.MapCache.GetUpdatedMap(uid);
				if (updatedUid == null)
				{
					missionStartRequested = false;
					Log.Write("lua", $"Mission '{uid}' is no longer available; launch cancelled.");
					return;
				}

				Game.Disconnect();
				Ui.ResetAll();
				Game.CreateAndStartLocalServer(updatedUid, orders);
			});

			return true;
		}

		[Desc("Returns the value of a `" + nameof(ScriptLobbyDropdown) + "` selected in the game lobby.")]
		public string LobbyOption(string id)
		{
			var option = Context.World.WorldActor.TraitsImplementing<ScriptLobbyDropdown>()
				.FirstOrDefault(sld => sld.Info.ID == id);

			if (option == null)
			{
				Log.Write("lua", $"A {nameof(ScriptLobbyDropdown)} with ID `{id}` was not found.");
				return null;
			}

			return option.Value;
		}

		[Desc("Returns the value of a `" + nameof(ScriptLobbyDropdown) + "` selected in the game lobby or fallback to a default value.")]
		public string LobbyOptionOrDefault(string id, string fallback)
		{
			var option = Context.World.WorldActor.TraitsImplementing<ScriptLobbyDropdown>()
				.FirstOrDefault(sld => sld.Info.ID == id);

			if (option == null)
				return fallback;

			return option.Value;
		}

		[Desc("Returns a table of all the actors that were specified in the map file.")]
		public Actor[] NamedActors => sma.Actors.Values.ToArray();

		[Desc("Returns the actor that was specified with a given name in " +
			"the map file (or nil, if the actor is dead or not found).")]
		public Actor NamedActor(string actorName)
		{
			if (!sma.Actors.TryGetValue(actorName, out var ret))
				return null;

			if (ret.Disposed)
				return null;

			return ret;
		}

		[Desc("Returns true if actor was originally specified in the map file.")]
		public bool IsNamedActor(Actor actor)
		{
			return actor.ActorID <= sma.LastMapActorID && actor.ActorID > sma.LastMapActorID - sma.Actors.Count;
		}

		[Desc("Returns a table of all actors tagged with the given string.")]
		public Actor[] ActorsWithTag(string tag)
		{
			return Context.World.ActorsHavingTrait<ScriptTags>(t => t.HasTag(tag)).ToArray();
		}

		[Desc("Returns a table of all the actors that are currently on the map/in the world.")]
		public Actor[] ActorsInWorld => world.Actors.ToArray();
	}
}
