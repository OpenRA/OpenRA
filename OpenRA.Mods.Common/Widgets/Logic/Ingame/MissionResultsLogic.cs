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
using OpenRA.Widgets;

namespace OpenRA.Mods.Common.Widgets.Logic
{
	public class MissionResultsLogic : ChromeLogic
	{
		[ObjectCreator.UseCtor]
		public MissionResultsLogic(Widget widget, ModData modData, World world, bool won, Action onContinue, Action onLoad, Action onRestart, Action onExit)
		{
			var continueButton = widget.Get<ButtonWidget>("CONTINUE");
			continueButton.IsVisible = () => won;
			continueButton.OnClick = onContinue;

			var restartButton = widget.Get<ButtonWidget>("RESTART");
			restartButton.IsVisible = () => !won;
			restartButton.OnClick = onRestart;

			// Loading a savegame is only offered after a defeat, using the
			// same availability checks as the ingame menu load button.
			var loadButton = widget.GetOrNull<ButtonWidget>("LOAD");
			if (loadButton != null)
			{
				loadButton.IsVisible = () => !won
					&& world.Type == WorldType.Regular
					&& world.LobbyInfo.GlobalSettings.EnableGameSaves
					&& !world.IsReplay;
				loadButton.IsDisabled = () => !LoadGameBrowserLogic.IsLoadPanelEnabled(modData.Manifest);
				loadButton.OnClick = onLoad;
			}

			widget.Get<ButtonWidget>("MENU").OnClick = onExit;

			var stats = widget.Get("STATS");
			Game.LoadWidget(world, "SKIRMISH_STATS", stats, new WidgetArgs()
			{
				{ "hideMenu", (Action<bool>)(hidden => stats.IsVisible = () => !hidden) },
				{ "closeMenu", onExit }
			});
		}
	}
}
