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
using System.Globalization;
using System.Linq;
using OpenRA.Mods.Common.Campaigns;
using OpenRA.Mods.Common.Scripting;
using OpenRA.Network;
using OpenRA.Traits;
using OpenRA.Widgets;

namespace OpenRA.Mods.Common.Widgets.Logic
{
	/// <summary>
	/// Generic campaign mission selection screen (flat list). It consumes the
	/// <see cref="CampaignMissionEntry"/> values computed by the campaign script and the stored
	/// progress records: available missions can be started, completed/locked/bonus states are
	/// annotated, and the read-only "show all" toggle reveals hidden missions without touching
	/// the stored progress. Starting a mission records the campaign id in the lobby options so
	/// that it survives save/load and the post-mission flow can continue the campaign.
	/// </summary>
	public class CampaignMissionSelectLogic : ChromeLogic
	{
		[FluentReference]
		const string CompletedText = "label-campaign-mission-completed";

		[FluentReference]
		const string LockedText = "label-campaign-mission-locked";

		[FluentReference]
		const string BonusText = "label-campaign-mission-bonus";

		[FluentReference("difficulty", "time")]
		const string BestTimeText = "label-campaign-mission-best-time";

		[FluentReference("difficulty")]
		const string HighestDifficultyText = "label-campaign-mission-highest-difficulty";

		readonly ModData modData;
		readonly World world;
		readonly string campaignId;
		readonly List<CampaignMissionEntry> entries;
		readonly Action onExit;
		readonly ScrollPanelWidget missionList;
		readonly ScrollItemWidget headerTemplate;
		readonly ScrollItemWidget template;
		readonly MapPreviewWidget previewWidget;
		readonly LabelWidget missionTitle;
		readonly LabelWidget missionStatus;
		readonly LabelWidget missionProgress;
		readonly LabelForInputWidget difficultyLabel;
		readonly DropDownButtonWidget difficultyDropdown;
		readonly LabelForInputWidget gameSpeedLabel;
		readonly DropDownButtonWidget gameSpeedDropdown;
		readonly Dictionary<string, string> selectedOptions = [];
		readonly string campaignTitle;
		readonly string completedLabel;
		readonly string lockedLabel;
		readonly string bonusLabel;

		bool showAll;
		CampaignMissionEntry selected;

		[ObjectCreator.UseCtor]
		public CampaignMissionSelectLogic(Widget widget, ModData modData, World world, string campaignId,
			List<CampaignMissionEntry> entries, bool campaignCompleted, Action onExit)
		{
			this.modData = modData;
			this.world = world;
			this.campaignId = campaignId;
			this.entries = entries;
			this.onExit = onExit;

			Game.BeforeGameStart += OnGameStart;

			campaignTitle = modData.Manifest.Campaigns.FirstOrDefault(c => c.Id == campaignId)?.TitleTranslated ?? campaignId;
			completedLabel = FluentProvider.GetMessage(CompletedText);
			lockedLabel = FluentProvider.GetMessage(LockedText);
			bonusLabel = FluentProvider.GetMessage(BonusText);

			missionList = widget.Get<ScrollPanelWidget>("MISSION_LIST");
			headerTemplate = widget.Get<ScrollItemWidget>("HEADER");
			template = widget.Get<ScrollItemWidget>("TEMPLATE");

			previewWidget = widget.Get<MapPreviewWidget>("MISSION_PREVIEW");
			previewWidget.Preview = () => selected?.MapPreview;

			missionTitle = widget.Get<LabelWidget>("MISSION_TITLE");
			missionTitle.GetText = () => selected?.MapPreview?.Title ?? "";
			missionStatus = widget.Get<LabelWidget>("MISSION_STATUS");
			missionStatus.GetText = () => selected != null ? StatusText(selected) : "";
			missionProgress = widget.Get<LabelWidget>("MISSION_PROGRESS");
			missionProgress.GetText = () => selected != null ? ProgressText(selected) : "";

			difficultyLabel = widget.GetOrNull<LabelForInputWidget>("DIFFICULTY_DESC");
			difficultyDropdown = widget.GetOrNull<DropDownButtonWidget>("DIFFICULTY");
			gameSpeedLabel = widget.GetOrNull<LabelForInputWidget>("GAMESPEED_DESC");
			gameSpeedDropdown = widget.GetOrNull<DropDownButtonWidget>("GAMESPEED");

			var completedWidget = widget.GetOrNull<LabelWidget>("CAMPAIGN_COMPLETED_LABEL");
			if (completedWidget != null)
				completedWidget.IsVisible = () => campaignCompleted;

			var showAllCheckbox = widget.Get<CheckboxWidget>("SHOW_ALL_CHECKBOX");
			showAllCheckbox.IsChecked = () => showAll;
			showAllCheckbox.OnClick = () =>
			{
				showAll = !showAll;
				RefreshList();
			};

			var startButton = widget.Get<ButtonWidget>("START_BUTTON");
			startButton.OnClick = StartSelectedMission;

			// With "show all" enabled the screen doubles as a test mode: locked missions can be started.
			startButton.IsDisabled = () => selected == null || (!selected.IsAvailable && !showAll);

			widget.Get<ButtonWidget>("BACK_BUTTON").OnClick = () =>
			{
				Ui.CloseWindow();
				this.onExit();
			};

			RefreshList();
		}

		void OnGameStart()
		{
			Ui.CloseWindow();

			// Unlike the mission browser there is no shellmap-menu callback to run here:
			// this screen may have been opened from a finished mission's Lua callback, and
			// the world load clears the remaining shellmap UI either way.
			DiscordService.UpdateStatus(DiscordState.PlayingCampaign);
		}

		bool disposed;
		protected override void Dispose(bool disposing)
		{
			if (disposing && !disposed)
			{
				disposed = true;
				Game.BeforeGameStart -= OnGameStart;
			}

			base.Dispose(disposing);
		}

		void RefreshList()
		{
			missionList.RemoveChildren();

			var header = ScrollItemWidget.Setup(headerTemplate, () => false, () => { });
			header.Get<LabelWidget>("LABEL").GetText = () => campaignTitle;
			missionList.AddChild(header);

			var visible = entries.Where(e => showAll || e.IsVisible || e.IsAvailable || e.IsCompleted).ToList();
			foreach (var entry in visible)
			{
				var captured = entry;
				var item = ScrollItemWidget.Setup(template,
					() => selected == captured,
					() => SelectEntry(captured),
					() => { SelectEntry(captured); StartSelectedMission(); });

				var label = item.Get<LabelWithTooltipWidget>("TITLE");
				WidgetUtils.TruncateLabelToTooltip(label, captured.MapPreview.Title);

				var status = item.Get<LabelWidget>("STATUS");
				status.GetText = () => StatusText(captured);

				missionList.AddChild(item);
			}

			if (selected == null || !visible.Contains(selected))
				SelectEntry(visible.FirstOrDefault(e => e.IsAvailable) ?? visible.FirstOrDefault());
		}

		void SelectEntry(CampaignMissionEntry entry)
		{
			selected = entry;
			RefreshOptionDropdowns();
		}

		void RefreshOptionDropdowns()
		{
			if (difficultyDropdown == null && gameSpeedDropdown == null)
				return;

			var options = selected?.MapPreview != null
				? selected.MapPreview.PlayerActorInfo.TraitInfos<ILobbyOptions>()
					.Concat(selected.MapPreview.WorldActorInfo.TraitInfos<ILobbyOptions>())
					.SelectMany(t => t.LobbyOptions(selected.MapPreview))
					.ToArray()
				: [];

			SetupOptionDropdown(difficultyLabel, difficultyDropdown, options.FirstOrDefault(o => o.Id == "difficulty"));
			SetupOptionDropdown(gameSpeedLabel, gameSpeedDropdown, options.FirstOrDefault(o => o.Id == "gamespeed"));
		}

		void SetupOptionDropdown(LabelForInputWidget label, DropDownButtonWidget dropdown, LobbyOption option)
		{
			if (dropdown == null)
				return;

			if (option == null)
			{
				if (label != null)
					label.IsVisible = () => false;
				dropdown.IsVisible = () => false;
				return;
			}

			var initial = selectedOptions.TryGetValue(option.Id, out var prev) && option.Values.ContainsKey(prev)
				? prev
				: world.LobbyInfo.GlobalSettings.OptionOrDefault(option.Id, option.DefaultValue);
			if (!option.Values.ContainsKey(initial))
				initial = option.DefaultValue;

			selectedOptions[option.Id] = initial;

			if (label != null)
				label.IsVisible = () => true;
			dropdown.IsVisible = () => true;
			dropdown.IsDisabled = () => option.IsLocked;
			dropdown.GetText = () => option.Values.TryGetValue(selectedOptions[option.Id], out var label) ? label : option.DefaultValue;
			dropdown.OnMouseDown = _ =>
			{
				ScrollItemWidget SetupItem(KeyValuePair<string, string> c, ScrollItemWidget itemTemplate)
				{
					bool IsSelected() => selectedOptions[option.Id] == c.Key;
					void OnClick() => selectedOptions[option.Id] = c.Key;

					var item = ScrollItemWidget.Setup(itemTemplate, IsSelected, OnClick);
					item.Get<LabelWidget>("LABEL").GetText = () => c.Value;
					return item;
				}

				dropdown.ShowDropDown("LABEL_DROPDOWN_TEMPLATE", option.Values.Count * 30, option.Values, SetupItem);
			};
		}

		string StatusText(CampaignMissionEntry entry)
		{
			var parts = new List<string>();
			if (entry.IsBonus)
				parts.Add(bonusLabel);
			if (entry.IsCompleted)
				parts.Add(completedLabel);
			else if (!entry.IsAvailable)
				parts.Add(lockedLabel);

			return string.Join(" · ", parts);
		}

		static string ProgressText(CampaignMissionEntry entry)
		{
			var record = entry.ProgressRecord;
			if (!record.TryGetValue("highestDifficulty", out var difficulty) || string.IsNullOrEmpty(difficulty))
				return "";

			// Only ever show the best time of the highest difficulty: falling back to another
			// difficulty's time would claim a result the player did not achieve there.
			if (record.TryGetValue("bestTime." + difficulty, out var ticksText)
				&& long.TryParse(ticksText, NumberStyles.Integer, CultureInfo.InvariantCulture, out var ticks) && ticks >= 0)
			{
				return FluentProvider.GetMessage(BestTimeText, "difficulty", difficulty, "time", FormatTicks(ticks));
			}

			return FluentProvider.GetMessage(HighestDifficultyText, "difficulty", difficulty);
		}

		static string FormatTicks(long ticks)
		{
			// Mission outcome ticks are game ticks; display them at the default 40ms timestep.
			var time = TimeSpan.FromMilliseconds(ticks * 40L);
			return time.TotalHours >= 1
				? ((int)time.TotalHours).ToString(CultureInfo.InvariantCulture) + time.ToString(@"\:mm\:ss", CultureInfo.InvariantCulture)
				: time.ToString(@"m\:ss", CultureInfo.InvariantCulture);
		}

		void StartSelectedMission()
		{
			// With "show all" enabled the screen doubles as a test mode: locked missions can be started.
			if (selected == null || (!selected.IsAvailable && !showAll))
				return;

			// Record the campaign context and chosen difficulty/gamespeed on the lobby settings
			// of the world we launch from. Map.StartMission forwards them into the mission's
			// lobby, and game save serialization preserves them from there.
			world.LobbyInfo.GlobalSettings.LobbyOptions[Session.Global.CampaignIdOptionId] =
				new Session.LobbyOptionState { Value = campaignId };

			foreach (var kv in selectedOptions)
				world.LobbyInfo.GlobalSettings.LobbyOptions[kv.Key] =
					new Session.LobbyOptionState { Value = kv.Value, PreferredValue = kv.Value };

			var context = world.WorldActor.TraitOrDefault<LuaScript>()?.Context;
			if (context != null && context.TryInvokeGlobal("StartCampaignMission", selected.MissionId))
				return;

			LaunchDirect(selected);
		}

		void LaunchDirect(CampaignMissionEntry entry)
		{
			var uid = modData.MapCache.GetUpdatedMap(entry.MapPreview.Uid);
			if (uid == null)
			{
				Log.Write("lua", $"Campaign mission '{entry.MissionId}' is no longer available; launch cancelled.");
				return;
			}

			var preview = modData.MapCache[uid];
			var orders = new List<Order>();
			var options = preview.PlayerActorInfo.TraitInfos<ILobbyOptions>()
				.Concat(preview.WorldActorInfo.TraitInfos<ILobbyOptions>())
				.SelectMany(t => t.LobbyOptions(preview));
			foreach (var option in options)
			{
				if (option.IsLocked || (option.Id != "difficulty" && option.Id != "gamespeed"))
					continue;

				var value = world.LobbyInfo.GlobalSettings.OptionOrDefault(option.Id, option.DefaultValue);
				if (option.Values.ContainsKey(value))
					orders.Add(Order.Command($"option {option.Id} {value}"));
			}

			orders.Add(Order.Command($"option {Session.Global.CampaignIdOptionId} {campaignId}"));
			orders.Add(Order.Command($"state {Session.ClientState.Ready}"));

			// Defer the launch until after this UI handler returns, mirroring Map.StartMission:
			// never tear down the current world (and its script context) from inside the click.
			Game.RunAfterTick(() =>
			{
				Game.Disconnect();
				Ui.ResetAll();
				Game.CreateAndStartLocalServer(preview.Uid, orders);
			});
		}
	}
}
