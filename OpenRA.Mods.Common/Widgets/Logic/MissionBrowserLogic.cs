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
using System.IO;
using System.Linq;
using System.Threading;
using OpenRA.Graphics;
using OpenRA.Mods.Common.Campaigns;
using OpenRA.Mods.Common.Traits;
using OpenRA.Network;
using OpenRA.Traits;
using OpenRA.Widgets;

namespace OpenRA.Mods.Common.Widgets.Logic
{
	public class MissionBrowserLogic : ChromeLogic
	{
		enum PlayingVideo { None, Info, Briefing, GameStart }
		enum PanelType { MissionInfo, Options }

		[FluentReference]
		const string NoVideoTitle = "dialog-no-video.title";

		[FluentReference]
		const string NoVideoPrompt = "dialog-no-video.prompt";

		[FluentReference]
		const string NoVideoCancel = "dialog-no-video.cancel";

		[FluentReference]
		const string CantPlayTitle = "dialog-cant-play-video.title";

		[FluentReference]
		const string CantPlayPrompt = "dialog-cant-play-video.prompt";

		[FluentReference]
		const string CantPlayCancel = "dialog-cant-play-video.cancel";

		[FluentReference]
		const string NotAvailable = "label-not-available";

		[FluentReference("difficulty", "time")]
		const string Completed = "label-missionbrowser-completed";

		[FluentReference("difficulty")]
		const string CompletedOnDifficulty = "label-missionbrowser-completed-difficulty-only";

		[FluentReference]
		const string CompletedPlain = "label-missionbrowser-completed-plain";

		// Must match CampaignProgressId in mods/common/scripts/utils.lua, which records outcomes.
		const string ProgressCampaignId = "progress";

		readonly ModData modData;
		readonly Dictionary<string, Dictionary<string, string>> missionRecords;
		readonly int timestep;
		readonly Action onStart;
		readonly Widget missionDetail;
		readonly Widget optionsContainer;
		readonly Widget checkboxRowTemplate;
		readonly Widget dropdownRowTemplate;
		readonly ScrollPanelWidget descriptionPanel;
		readonly LabelWidget description;
		readonly SpriteFont descriptionFont;
		readonly ButtonWidget startBriefingVideoButton;
		readonly ButtonWidget stopBriefingVideoButton;
		readonly ButtonWidget startInfoVideoButton;
		readonly ButtonWidget stopInfoVideoButton;
		readonly VideoPlayerWidget videoPlayer;
		readonly BackgroundWidget fullscreenVideoPlayer;

		readonly ScrollPanelWidget missionList;
		readonly ScrollItemWidget headerTemplate;
		readonly ScrollItemWidget template;
		readonly List<(string Title, List<MapPreview> Previews)> missionGroups = [];

		readonly Widget miniOptions;
		readonly DropDownButtonWidget difficultyButton;
		readonly DropDownButtonWidget gameSpeedButton;
		readonly string unsetDifficulty;
		readonly string defaultTooltop;

		// For remembering options
		// TODO: this should be persistent across game sessions
		string selectedDifficulty;
		string selectedGameSpeed;

		bool minifiedOptions = true;
		bool showLockedMissions;
		MapPreview selectedMap;
		PlayingVideo playingVideo;
		readonly Dictionary<string, string> missionOptions = [];
		PanelType panel = PanelType.MissionInfo;

		[ObjectCreator.UseCtor]
		public MissionBrowserLogic(Widget widget, ModData modData, World world, Action onStart, Action onExit, string initialMap)
		{
			this.modData = modData;

			// Read the progress file exactly once, when the browser opens. Every mission is then
			// evaluated from memory, including when the locked-missions toggle rebuilds the list.
			missionRecords = CampaignProgressStore.CreateForMod(modData.Manifest.Id).ReadAllMissions(ProgressCampaignId);
			timestep = world.Timestep;
			this.onStart = onStart;
			Game.BeforeGameStart += OnGameStart;

			missionList = widget.Get<ScrollPanelWidget>("MISSION_LIST");

			headerTemplate = widget.Get<ScrollItemWidget>("HEADER");
			template = widget.Get<ScrollItemWidget>("TEMPLATE");

			var title = widget.GetOrNull<LabelWidget>("MISSIONBROWSER_TITLE");
			if (title != null)
			{
				var titleText = title.GetText();
				title.GetText = () => playingVideo != PlayingVideo.None ? selectedMap.Title : titleText;
			}

			widget.Get("MISSION_INFO").IsVisible = () => selectedMap != null;

			var previewWidget = widget.Get<MapPreviewWidget>("MISSION_PREVIEW");
			previewWidget.Preview = () => selectedMap;
			previewWidget.IsVisible = () => playingVideo == PlayingVideo.None;

			videoPlayer = widget.Get<VideoPlayerWidget>("MISSION_VIDEO");
			widget.Get("MISSION_BIN").IsVisible = () => playingVideo != PlayingVideo.None;
			fullscreenVideoPlayer = Ui.LoadWidget<BackgroundWidget>("FULLSCREEN_PLAYER", Ui.Root, new WidgetArgs { { "world", world } });

			missionDetail = widget.Get("MISSION_DETAIL");

			descriptionPanel = missionDetail.Get<ScrollPanelWidget>("MISSION_DESCRIPTION_PANEL");
			descriptionPanel.IsVisible = () => panel == PanelType.MissionInfo;

			description = descriptionPanel.Get<LabelWidget>("MISSION_DESCRIPTION");
			descriptionFont = Game.Renderer.Fonts[description.Font];

			optionsContainer = missionDetail.Get("MISSION_OPTIONS");
			optionsContainer.IsVisible = () => panel == PanelType.Options;
			checkboxRowTemplate = optionsContainer.Get("CHECKBOX_ROW_TEMPLATE");
			dropdownRowTemplate = optionsContainer.Get("DROPDOWN_ROW_TEMPLATE");

			startBriefingVideoButton = widget.Get<ButtonWidget>("START_BRIEFING_VIDEO_BUTTON");
			stopBriefingVideoButton = widget.Get<ButtonWidget>("STOP_BRIEFING_VIDEO_BUTTON");
			stopBriefingVideoButton.IsVisible = () => playingVideo == PlayingVideo.Briefing;
			stopBriefingVideoButton.OnClick = () => StopVideo(videoPlayer);

			startInfoVideoButton = widget.Get<ButtonWidget>("START_INFO_VIDEO_BUTTON");
			stopInfoVideoButton = widget.Get<ButtonWidget>("STOP_INFO_VIDEO_BUTTON");
			stopInfoVideoButton.IsVisible = () => playingVideo == PlayingVideo.Info;
			stopInfoVideoButton.OnClick = () => StopVideo(videoPlayer);

			miniOptions = widget.GetOrNull("MISSION_MINIFIED_OPTIONS");
			if (miniOptions != null)
			{
				miniOptions.IsVisible = () => minifiedOptions;
				difficultyButton = miniOptions.GetOrNull<DropDownButtonWidget>("DIFFICULTY");
				gameSpeedButton = miniOptions.GetOrNull<DropDownButtonWidget>("GAMESPEED");
				unsetDifficulty = FluentProvider.GetMessage(difficultyButton.Text);
				defaultTooltop = FluentProvider.GetMessage(difficultyButton.TooltipText);
			}

			// Add a group for each campaign
			if (modData.Manifest.Missions.Length > 0)
			{
				var stringPool = new HashSet<string>(); // Reuse common strings in YAML
				var yaml = MiniYaml.Merge(modData.Manifest.Missions.Select(
					m => MiniYaml.FromStream(modData.DefaultFileSystem.Open(m), m, stringPool: stringPool)));

				foreach (var kv in yaml)
				{
					var missionMapPaths = kv.Value.Nodes.Select(n => n.Key).ToList();

					var previews = modData.MapCache
						.Where(p => p.Class == MapClassification.System && p.Status == MapStatus.Available)
						.Select(p => new
						{
							Preview = p,
							Index = missionMapPaths.IndexOf(Path.GetFileName(p.Path))
						})
						.Where(x => x.Index != -1)
						.OrderBy(x => x.Index)
						.Select(x => x.Preview)
						.ToList();

					if (previews.Count != 0)
						missionGroups.Add((kv.Key, previews));
				}
			}

			// Add an additional group for loose missions
			var allPreviews = missionGroups.SelectMany(g => g.Previews).ToList();
			var loosePreviews = modData.MapCache
				.Where(p => p.Status == MapStatus.Available &&
					p.Visibility.HasFlag(MapVisibility.MissionSelector) &&
					!allPreviews.Any(a => a.Uid == p.Uid))
				.ToList();

			if (loosePreviews.Count != 0)
			{
				missionGroups.Add(("Missions", loosePreviews));
				allPreviews.AddRange(loosePreviews);
			}

			MapPreview preferredMap = null;
			if (allPreviews.Count > 0)
			{
				var uid = modData.MapCache.GetUpdatedMap(initialMap);
				var map = uid == null ? null : modData.MapCache[uid];
				if (map != null && map.Visibility.HasFlag(MapVisibility.MissionSelector))
					preferredMap = map;
			}

			PopulateMissionList(onExit, preferredMap);

			// Preload map preview to reduce jank
			new Thread(() =>
			{
				foreach (var p in allPreviews)
					p.GetMinimap();
			}).Start();

			var startButton = widget.Get<ButtonWidget>("STARTGAME_BUTTON");
			startButton.OnClick = () => StartMissionClicked(onExit);
			startButton.IsDisabled = () => selectedMap == null;

			var showAllMissions = widget.GetOrNull<CheckboxWidget>("SHOW_ALL_MISSIONS");
			if (showAllMissions != null)
			{
				showAllMissions.IsChecked = () => showLockedMissions;
				showAllMissions.OnClick = () =>
				{
					showLockedMissions = !showLockedMissions;
					PopulateMissionList(onExit);
				};
			}

			widget.Get<ButtonWidget>("BACK_BUTTON").OnClick = () =>
			{
				StopVideo(videoPlayer);
				Ui.CloseWindow();
				onExit();
			};

			var tabContainer = widget.Get("MISSION_TABS");
			tabContainer.IsVisible = () => !minifiedOptions;

			var optionsTab = tabContainer.Get<ButtonWidget>("OPTIONS_TAB");
			optionsTab.IsHighlighted = () => panel == PanelType.Options;
			optionsTab.OnClick = () => panel = PanelType.Options;

			var missionTab = tabContainer.Get<ButtonWidget>("MISSIONINFO_TAB");
			missionTab.IsHighlighted = () => panel == PanelType.MissionInfo;
			missionTab.OnClick = () => panel = PanelType.MissionInfo;
		}

		void OnGameStart()
		{
			Ui.CloseWindow();

			DiscordService.UpdateStatus(DiscordState.PlayingCampaign);

			onStart();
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

		public static bool IsCompletedMission(IReadOnlyDictionary<string, string> record)
		{
			return record != null && record.TryGetValue("completed", out var completed) && completed == "true";
		}

		public static bool IsLockedMission(IReadOnlyDictionary<string, string> record)
		{
			return record != null && record.TryGetValue("locked", out var locked) && locked == "true";
		}

		void PopulateMissionList(Action onExit, MapPreview preferred = null)
		{
			missionList.RemoveChildren();

			MapPreview firstVisible = null;
			var visibleUids = new HashSet<string>();
			foreach (var (title, previews) in missionGroups)
			{
				// Missions without a progress record behave exactly as before.
				// Only missions explicitly marked as locked are hidden by default.
				var visible = previews.Where(p => showLockedMissions || !IsLockedMission(RecordFor(p))).ToList();
				if (visible.Count == 0)
					continue;

				firstVisible ??= visible[0];
				foreach (var preview in visible)
					visibleUids.Add(preview.Uid);

				CreateMissionGroup(title, visible, onExit, RecordFor);
			}

			if (firstVisible == null)
			{
				selectedMap = null;
				return;
			}

			if (preferred != null && visibleUids.Contains(preferred.Uid))
			{
				SelectMap(preferred);
				missionList.ScrollToSelectedItem();
			}
			else if (selectedMap == null || !visibleUids.Contains(selectedMap.Uid))
			{
				SelectMap(firstVisible);
				missionList.ScrollToSelectedItem();
			}
		}

		Dictionary<string, string> RecordFor(MapPreview preview)
		{
			// This must match the mission id that Map.MissionId reports in game. Missions without
			// a record are not in missionRecords and behave exactly as before this feature existed.
			var missionId = Path.GetFileName(preview.Path.TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar));
			return missionRecords.TryGetValue(missionId, out var record) ? record : null;
		}

		/// <summary>
		/// The best time recorded for the mission's highest completed difficulty, or null if there
		/// is none. Deliberately no fallback to another difficulty's best time: that would display
		/// one difficulty together with a time achieved on a different one.
		/// </summary>
		public static int? BestTimeTicksForHighestDifficulty(IReadOnlyDictionary<string, string> record)
		{
			if (record == null || !record.TryGetValue("highestDifficulty", out var difficulty))
				return null;

			return record.TryGetValue("bestTime." + difficulty, out var ticksText) &&
				int.TryParse(ticksText, NumberStyles.Integer, CultureInfo.InvariantCulture, out var ticks) && ticks >= 0
				? ticks
				: null;
		}

		string FormatCompletedText(IReadOnlyDictionary<string, string> record, MapPreview preview)
		{
			var difficultyText = record.TryGetValue("highestDifficulty", out var difficulty)
				? ResolveDifficultyText(preview, difficulty)
				: null;

			var ticks = BestTimeTicksForHighestDifficulty(record);
			var timeText = ticks != null ? WidgetUtils.FormatTime(ticks.Value, timestep) : null;

			if (difficultyText != null && timeText != null)
				return FluentProvider.GetMessage(Completed, "difficulty", difficultyText, "time", timeText);
			if (difficultyText != null)
				return FluentProvider.GetMessage(CompletedOnDifficulty, "difficulty", difficultyText);

			return FluentProvider.GetMessage(CompletedPlain);
		}

		static string ResolveDifficultyText(MapPreview preview, string difficultyId)
		{
			if (preview.PlayerActorInfo != null && preview.WorldActorInfo != null)
			{
				var option = preview.PlayerActorInfo.TraitInfos<ILobbyOptions>()
					.Concat(preview.WorldActorInfo.TraitInfos<ILobbyOptions>())
					.SelectMany(t => t.LobbyOptions(preview))
					.FirstOrDefault(o => o.Id == "difficulty" && o.IsVisible);
				if (option != null && option.Values.TryGetValue(difficultyId, out var text))
					return text;
			}

			return difficultyId;
		}

		void CreateMissionGroup(string title, IEnumerable<MapPreview> previews, Action onExit, Func<MapPreview, Dictionary<string, string>> recordFor)
		{
			var header = ScrollItemWidget.Setup(headerTemplate, () => false, () => { });
			header.Get<LabelWidget>("LABEL").GetText = () => title;
			missionList.AddChild(header);

			foreach (var preview in previews)
			{
				var item = ScrollItemWidget.Setup(template,
					() => selectedMap != null && selectedMap.Uid == preview.Uid,
					() => SelectMap(preview),
					() => StartMissionClicked(onExit));

				var label = item.Get<LabelWithTooltipWidget>("TITLE");
				var record = recordFor(preview);
				var completedText = IsCompletedMission(record) ? FormatCompletedText(record, preview) : null;
				var displayTitle = completedText == null ? preview.Title : $"{preview.Title} ({completedText})";
				WidgetUtils.TruncateLabelToTooltip(label, displayTitle);
				if (completedText != null)
					label.GetTooltipText = () => preview.Title + "\n" + completedText;

				missionList.AddChild(item);
			}
		}

		void SelectMap(MapPreview preview)
		{
			selectedMap = preview;

			var briefingVideo = "";
			var briefingVideoVisible = false;

			var infoVideo = "";
			var infoVideoVisible = false;

			new Thread(() =>
			{
				var missionData = preview.WorldActorInfo.TraitInfoOrDefault<MissionDataInfo>();
				if (missionData != null)
				{
					briefingVideo = missionData.BriefingVideo;
					briefingVideoVisible = briefingVideo != null;

					infoVideo = missionData.BackgroundVideo;
					infoVideoVisible = infoVideo != null;

					var briefing = preview.TryGetMessage(missionData.Briefing, out var translation) ? translation : missionData.Briefing;
					var wrapped = WidgetUtils.WrapText(briefing, description.Bounds.Width, descriptionFont);
					var height = descriptionFont.Measure(wrapped).Y;
					Game.RunAfterTick(() =>
					{
						if (preview == selectedMap)
						{
							description.GetText = () => wrapped;
							description.Bounds.Height = height;
							descriptionPanel.Layout.AdjustChildren();
							panel = PanelType.MissionInfo;
						}
					});
				}
			}).Start();

			startBriefingVideoButton.IsVisible = () => briefingVideoVisible && playingVideo != PlayingVideo.Briefing;
			startBriefingVideoButton.OnClick = () => PlayVideo(videoPlayer, briefingVideo, PlayingVideo.Briefing);

			startInfoVideoButton.IsVisible = () => infoVideoVisible && playingVideo != PlayingVideo.Info;
			startInfoVideoButton.OnClick = () => PlayVideo(videoPlayer, infoVideo, PlayingVideo.Info);

			descriptionPanel.ScrollToTop();

			RebuildOptions();
		}

		void RebuildOptions()
		{
			if (selectedMap == null || selectedMap.WorldActorInfo == null)
				return;

			missionOptions.Clear();
			optionsContainer.RemoveChildren();

			var allOptions = selectedMap.PlayerActorInfo.TraitInfos<ILobbyOptions>()
					.Concat(selectedMap.WorldActorInfo.TraitInfos<ILobbyOptions>())
					.SelectMany(t => t.LobbyOptions(selectedMap))
					.Where(o => o.IsVisible)
					.OrderBy(o => o.DisplayOrder).ToArray();

			minifiedOptions = allOptions.All(o => o.Id == "difficulty" || o.Id == "gamespeed");
			if (minifiedOptions)
				BuildMinifiedOptions(allOptions);
			else
				BuildOptions(allOptions);
		}

		void SetMapDifficulty(LobbyOption option)
		{
			selectedDifficulty ??= option.DefaultValue;
			if (option.Values.ContainsKey(selectedDifficulty))
				missionOptions[option.Id] = selectedDifficulty;
			else
				missionOptions[option.Id] = option.DefaultValue;
		}

		void SetMapSpeed(LobbyOption option)
		{
			selectedGameSpeed ??= option.DefaultValue;
			if (option.Values.ContainsKey(selectedGameSpeed))
				missionOptions[option.Id] = selectedGameSpeed;
			else
				missionOptions[option.Id] = option.DefaultValue;
		}

		void OnOptionSelected(string optionId, string value)
		{
			// Only remember when the user manually changes the value
			if (optionId == "difficulty")
				selectedDifficulty = value;
			else if (optionId == "gamespeed")
				selectedGameSpeed = value;

			missionOptions[optionId] = value;
		}

		void BuildOptions(LobbyOption[] allOptions)
		{
			Widget row = null;
			var checkboxColumns = new Queue<CheckboxWidget>();
			var dropdownColumns = new Queue<DropDownButtonWidget>();

			var yOffset = 0;
			foreach (var option in allOptions.Where(o => o is LobbyBooleanOption))
			{
				missionOptions[option.Id] = option.DefaultValue;

				if (checkboxColumns.Count == 0)
				{
					row = checkboxRowTemplate.Clone();
					row.Bounds.Y = yOffset;
					yOffset += row.Bounds.Height;
					foreach (var child in row.Children)
						if (child is CheckboxWidget childCheckbox)
							checkboxColumns.Enqueue(childCheckbox);

					optionsContainer.AddChild(row);
				}

				var checkbox = checkboxColumns.Dequeue();

				checkbox.GetText = () => option.Name;
				if (option.Description != null)
				{
					var (text, desc) = LobbyUtils.SplitOnFirstToken(option.Description);
					checkbox.GetTooltipText = () => text;
					checkbox.GetTooltipDesc = () => desc;
				}

				checkbox.IsVisible = () => true;
				checkbox.IsChecked = () => missionOptions[option.Id] == "True";
				checkbox.IsDisabled = () => option.IsLocked;
				checkbox.OnClick = () =>
				{
					if (missionOptions[option.Id] == "True")
						missionOptions[option.Id] = "False";
					else
						missionOptions[option.Id] = "True";
				};
			}

			foreach (var option in allOptions.Where(o => o is not LobbyBooleanOption))
			{
				if (option.Id == "difficulty")
					SetMapDifficulty(option);
				else if (option.Id == "gamespeed")
					SetMapSpeed(option);
				else
					missionOptions[option.Id] = option.DefaultValue;

				if (dropdownColumns.Count == 0)
				{
					row = dropdownRowTemplate.Clone();
					row.Bounds.Y = yOffset;
					yOffset += row.Bounds.Height;
					foreach (var child in row.Children)
						if (child is DropDownButtonWidget dropDown)
							dropdownColumns.Enqueue(dropDown);

					optionsContainer.AddChild(row);
				}

				var val = dropdownColumns.Dequeue();
				SetupDropdown(val, option);

				var label = row.GetOrNull<LabelWidget>(val.Id + "_DESC");
				if (label != null)
				{
					label.GetText = () => option.Name + ":";
					label.IsVisible = () => true;
				}
			}
		}

		void BuildMinifiedOptions(LobbyOption[] allOptions)
		{
			if (difficultyButton != null)
			{
				var mapDifficulty = allOptions.FirstOrDefault(sld => sld.Id == "difficulty");
				if (mapDifficulty != null)
				{
					SetMapDifficulty(mapDifficulty);
					SetupDropdown(difficultyButton, mapDifficulty);
				}
				else
				{
					difficultyButton.IsDisabled = () => true;
					difficultyButton.GetText = () => unsetDifficulty;
					difficultyButton.GetTooltipText = () => defaultTooltop;
				}
			}

			if (gameSpeedButton != null)
			{
				var gameSpeed = allOptions.FirstOrDefault(sld => sld.Id == "gamespeed");
				if (gameSpeed != null)
				{
					SetMapSpeed(gameSpeed);
					SetupDropdown(gameSpeedButton, gameSpeed);
				}
				else
				{
					gameSpeedButton.IsDisabled = () => true;
					gameSpeedButton.GetText = () => FluentProvider.GetMessage(NotAvailable);
				}
			}
		}

		void SetupDropdown(DropDownButtonWidget dropdown, LobbyOption option)
		{
			dropdown.GetText = () =>
			{
				if (option.Values.TryGetValue(missionOptions[option.Id], out var value))
					return value;

				return FluentProvider.GetMessage(NotAvailable);
			};

			if (option.Description != null)
			{
				var (text, desc) = LobbyUtils.SplitOnFirstToken(option.Description);
				dropdown.GetTooltipText = () => text;
				dropdown.GetTooltipDesc = () => desc;
			}

			dropdown.IsVisible = () => true;
			dropdown.IsDisabled = () => option.IsLocked;

			dropdown.OnMouseDown = _ =>
			{
				ScrollItemWidget SetupItem(KeyValuePair<string, string> c, ScrollItemWidget template)
				{
					bool IsSelected() => missionOptions[option.Id] == c.Key;
					void OnClick() => OnOptionSelected(option.Id, c.Key);

					var item = ScrollItemWidget.Setup(template, IsSelected, OnClick);
					item.Get<LabelWidget>("LABEL").GetText = () => c.Value;
					return item;
				}

				dropdown.ShowDropDown("LABEL_DROPDOWN_TEMPLATE", option.Values.Count * 30, option.Values, SetupItem);
			};
		}

		float cachedSoundVolume;
		float cachedMusicVolume;
		void MuteSounds()
		{
			cachedSoundVolume = Game.Sound.SoundVolume;
			cachedMusicVolume = Game.Sound.MusicVolume;
			Game.Sound.SoundVolume = Game.Sound.MusicVolume = 0;
		}

		void UnMuteSounds()
		{
			if (cachedSoundVolume > 0)
				Game.Sound.SoundVolume = cachedSoundVolume;

			if (cachedMusicVolume > 0)
				Game.Sound.MusicVolume = cachedMusicVolume;
		}

		void PlayVideo(VideoPlayerWidget player, string video, PlayingVideo pv, Action onComplete = null)
		{
			if (!modData.DefaultFileSystem.Exists(video))
			{
				ConfirmationDialogs.ButtonPrompt(modData,
					title: NoVideoTitle,
					text: NoVideoPrompt,
					onCancel: () => { },
					cancelText: NoVideoCancel);
			}
			else
			{
				StopVideo(player);

				playingVideo = pv;
				player.LoadAndPlay(video);

				if (player.Video == null)
				{
					StopVideo(player);

					ConfirmationDialogs.ButtonPrompt(modData,
						title: CantPlayTitle,
						text: CantPlayPrompt,
						onCancel: () => { },
						cancelText: CantPlayCancel);
				}
				else
				{
					// video playback runs asynchronously
					player.PlayThen(() =>
					{
						StopVideo(player);
						onComplete?.Invoke();
					});

					// Mute other distracting sounds
					MuteSounds();
				}
			}
		}

		void StopVideo(VideoPlayerWidget player)
		{
			if (playingVideo == PlayingVideo.None)
				return;

			UnMuteSounds();
			player.Stop();
			playingVideo = PlayingVideo.None;
		}

		void StartMissionClicked(Action onExit)
		{
			StopVideo(videoPlayer);

			// If selected mission becomes unavailable, exit MissionBrowser to refresh
			var map = modData.MapCache.GetUpdatedMap(selectedMap.Uid);
			if (map == null)
			{
				Game.Disconnect();
				Ui.CloseWindow();
				onExit();
				return;
			}

			selectedMap = modData.MapCache[map];
			var orders = new List<Order>();

			foreach (var option in missionOptions)
				orders.Add(Order.Command($"option {option.Key} {option.Value}"));

			orders.Add(Order.Command($"state {Session.ClientState.Ready}"));

			var missionData = selectedMap.WorldActorInfo.TraitInfoOrDefault<MissionDataInfo>();
			if (missionData != null && missionData.StartVideo != null && modData.DefaultFileSystem.Exists(missionData.StartVideo))
			{
				var fsPlayer = fullscreenVideoPlayer.Get<VideoPlayerWidget>("PLAYER");
				fullscreenVideoPlayer.Visible = true;
				PlayVideo(fsPlayer, missionData.StartVideo, PlayingVideo.GameStart,
					() => Game.CreateAndStartLocalServer(selectedMap.Uid, orders));
			}
			else
				Game.CreateAndStartLocalServer(selectedMap.Uid, orders);
		}
	}
}
