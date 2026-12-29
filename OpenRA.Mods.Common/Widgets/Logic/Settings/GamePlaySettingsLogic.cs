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
using OpenRA.Graphics;
using OpenRA.Mods.Common.Traits;
using OpenRA.Widgets;

namespace OpenRA.Mods.Common.Widgets.Logic
{
	public class GameplaySettingsLogic : ChromeLogic
	{
		[FluentReference]
		const string ButtonForumProfileLink = "button-forum-profile-link";

		[FluentReference]
		const string ButtonForumProfileUnlink = "button-forum-profile-unlink";

		[FluentReference]
		const string LabelForumProfileResultUnlinked = "label-forum-profile-result-unlinked";

		[FluentReference]
		const string LabelForumProfileResultLinked = "label-forum-profile-result-linked";

		[FluentReference]
		const string LabelForumProfileResultAuthFailure = "label-forum-profile-result-auth-failure";

		[FluentReference]
		const string LabelForumProfileResultLoginAttempts = "label-forum-profile-result-login-attempts";

		[FluentReference]
		const string LabelForumProfileResultBanned = "label-forum-profile-result-banned";

		[FluentReference]
		const string LabelForumProfileResultConnectionFailed = "label-forum-profile-result-connection-failed";

		[FluentReference]
		const string LabelForumProfileResultError = "label-forum-profile-result-error";

		[FluentReference]
		const string AutoSaveIntervalOptions = "auto-save-interval.options";

		[FluentReference]
		const string AutoSaveIntervalDisabled = "auto-save-interval.disabled";

		[FluentReference]
		const string AutoSaveIntervalMinuteOptions = "auto-save-interval.minute-options";

		[FluentReference]
		const string AutoSaveMaxFileNumber = "auto-save-max-file-number";
		readonly int[] autoSaveSeconds = [0, 10, 30, 45, 60, 120, 180, 300, 600];

		readonly int[] autoSaveFileNumbers = [3, 5, 10, 20, 50, 100];
		readonly AutoSaveSettings autoSaveSettings;
		readonly GameSettings gameSettings;
		readonly PlayerSettings playerSettings;
		readonly WorldRenderer worldRenderer;
		readonly ModData modData;

		TextFieldWidget nameTextfield;
		TextFieldWidget profileUsernameTextfield;
		PasswordFieldWidget profilePasswordTextfield;
		LocalPlayerProfile.LinkState lastState;

		// Pending language selection, committed to playerSettings.Language when
		// leaving the panel. Tracked separately so that leaving a mod that does
		// not offer the stored language does not overwrite it.
		string pendingLanguage;
		string originalEffectiveLanguage;
		bool languageSelectionChanged;

		[ObjectCreator.UseCtor]
		public GameplaySettingsLogic(ModData modData, SettingsLogic settingsLogic, string panelID, string label, WorldRenderer worldRenderer)
		{
			this.modData = modData;
			this.worldRenderer = worldRenderer;

			autoSaveSettings = modData.GetSettings<AutoSaveSettings>();
			gameSettings = modData.GetSettings<GameSettings>();
			playerSettings = modData.GetSettings<PlayerSettings>();
			settingsLogic.RegisterSettingsPanel(panelID, label, InitPanel, ResetPanel);
		}

		Func<bool> InitPanel(Widget panel)
		{
			var scrollPanel = panel.Get<ScrollPanelWidget>("SETTINGS_SCROLLPANEL");
			var world = worldRenderer.World;

			var escPressed = false;
			nameTextfield = panel.Get<TextFieldWidget>("PLAYERNAME");
			nameTextfield.IsDisabled = () => world.Type != WorldType.Shellmap;
			nameTextfield.Text = Settings.SanitizedPlayerName(playerSettings.Name);
			nameTextfield.OnLoseFocus = () =>
			{
				if (escPressed)
				{
					escPressed = false;
					return;
				}

				nameTextfield.Text = nameTextfield.Text.Trim();
				if (nameTextfield.Text.Length == 0)
					nameTextfield.Text = Settings.SanitizedPlayerName(playerSettings.Name);
				else
				{
					nameTextfield.Text = Settings.SanitizedPlayerName(nameTextfield.Text);
					playerSettings.Name = nameTextfield.Text;
				}
			};

			nameTextfield.OnEnterKey = _ => { nameTextfield.YieldKeyboardFocus(); return true; };
			nameTextfield.OnEscKey = _ =>
			{
				nameTextfield.Text = Settings.SanitizedPlayerName(playerSettings.Name);
				escPressed = true;
				nameTextfield.YieldKeyboardFocus();
				return true;
			};

			var colorManager = modData.DefaultRules.Actors[SystemActors.World].TraitInfo<IColorPickerManagerInfo>();

			var colorDropdown = panel.Get<DropDownButtonWidget>("PLAYERCOLOR");
			colorDropdown.IsDisabled = () => world.Type != WorldType.Shellmap;
			colorDropdown.OnMouseDown = _ => colorManager.ShowColorDropDown(colorDropdown, playerSettings.Color, null, worldRenderer, color =>
			{
				playerSettings.Color = color;
				playerSettings.Save();
			});
			colorDropdown.Get<ColorBlockWidget>("COLORBLOCK").GetColor = () => playerSettings.Color;

			SettingsUtils.BindCheckboxPref(panel, "HIDE_REPLAY_CHAT_CHECKBOX", gameSettings, "HideReplayChat");

			var localProfile = Game.LocalPlayerProfile;
			profileUsernameTextfield = panel.Get<TextFieldWidget>("USERNAME");
			profileUsernameTextfield.IsDisabled = () => localProfile.State != LocalPlayerProfile.LinkState.Unlinked;

			profilePasswordTextfield = panel.Get<PasswordFieldWidget>("PASSWORD");
			profilePasswordTextfield.IsDisabled = profileUsernameTextfield.IsDisabled;

			localProfile.OnStateChanged += UpdateForumAuthFields;
			UpdateForumAuthFields();

			var checkingFingerprintLabel = panel.Get<LabelWidget>("CHECKING_FINGERPRINT");
			checkingFingerprintLabel.IsVisible = () => localProfile.State == LocalPlayerProfile.LinkState.CheckingLink;

			var connectionErrorLabel = panel.Get<LabelWidget>("CONNECTION_ERROR");
			connectionErrorLabel.IsVisible = () => localProfile.State == LocalPlayerProfile.LinkState.ConnectionFailed;

			var linkResult = LocalPlayerProfile.LinkResult.Success;
			var resultLabels = new Dictionary<LocalPlayerProfile.LinkResult, string>
			{
				{ LocalPlayerProfile.LinkResult.Success, null },
				{ LocalPlayerProfile.LinkResult.AuthFailure, FluentProvider.GetMessage(LabelForumProfileResultAuthFailure) },
				{ LocalPlayerProfile.LinkResult.LoginAttempts, FluentProvider.GetMessage(LabelForumProfileResultLoginAttempts) },
				{ LocalPlayerProfile.LinkResult.Banned, FluentProvider.GetMessage(LabelForumProfileResultBanned) },
				{ LocalPlayerProfile.LinkResult.Error, FluentProvider.GetMessage(LabelForumProfileResultError) },
				{ LocalPlayerProfile.LinkResult.ConnectionFailed, FluentProvider.GetMessage(LabelForumProfileResultConnectionFailed) },
			};

			var resultLinkedLabel = FluentProvider.GetMessage(LabelForumProfileResultLinked);
			var resultUnlinkedLabel = FluentProvider.GetMessage(LabelForumProfileResultUnlinked);

			var profileStatusLabel = panel.Get<LabelWidget>("PROFILE_STATUS");
			profileStatusLabel.IsVisible = () => localProfile.State != LocalPlayerProfile.LinkState.ConnectionFailed &&
				localProfile.State != LocalPlayerProfile.LinkState.CheckingLink;
			profileStatusLabel.GetText = () => resultLabels[linkResult] ?? (
				localProfile.State == LocalPlayerProfile.LinkState.Linked ? resultLinkedLabel : resultUnlinkedLabel);

			var linkLabel = FluentProvider.GetMessage(ButtonForumProfileLink);
			var unlinkLabel = FluentProvider.GetMessage(ButtonForumProfileUnlink);
			var linkButton = panel.Get<ButtonWidget>("LINK_BUTTON");
			linkButton.IsVisible = () => localProfile.State != LocalPlayerProfile.LinkState.ConnectionFailed;
			linkButton.IsDisabled = () =>
			{
				if (localProfile.State == LocalPlayerProfile.LinkState.Unlinked)
					return string.IsNullOrWhiteSpace(profileUsernameTextfield.Text) || string.IsNullOrWhiteSpace(profilePasswordTextfield.Text);
				return localProfile.State != LocalPlayerProfile.LinkState.Linked;
			};

			linkButton.GetText = () => localProfile.State == LocalPlayerProfile.LinkState.Unlinked ? linkLabel : unlinkLabel;
			linkButton.OnClick = () =>
			{
				if (localProfile.State == LocalPlayerProfile.LinkState.Linked)
					localProfile.DeleteKeypair();
				else if (localProfile.State == LocalPlayerProfile.LinkState.Unlinked)
					localProfile.LinkForumAccount(profileUsernameTextfield.Text, profilePasswordTextfield.Text, r => linkResult = r);
			};

			var retryButton = panel.Get<ButtonWidget>("RETRY_BUTTON");
			retryButton.IsVisible = connectionErrorLabel.IsVisible;
			retryButton.OnClick = localProfile.RefreshPlayerData;

			var playerDatabase = modData.GetOrCreate<PlayerDatabase>();
			var forumButton = panel.Get<ButtonWidget>("FORUM_BUTTON");
			forumButton.OnClick = () => Game.Renderer.TryOpenUrl(playerDatabase.Forum);

			var autoSaveIntervalDropDown = panel.Get<DropDownButtonWidget>("AUTO_SAVE_INTERVAL_DROP_DOWN");
			autoSaveIntervalDropDown.OnClick = () =>
				ShowAutoSaveIntervalDropdown(autoSaveIntervalDropDown, autoSaveSeconds);
			autoSaveIntervalDropDown.GetText = () => GetMessageForAutoSaveInterval(autoSaveSettings.AutoSaveInterval);

			// Setup dropdown for auto-save number.
			var autoSaveNoDropDown = panel.Get<DropDownButtonWidget>("AUTO_SAVE_FILE_NUMBER_DROP_DOWN");

			autoSaveNoDropDown.OnMouseDown = _ => ShowAutoSaveFileNumberDropdown(autoSaveNoDropDown, autoSaveFileNumbers);
			autoSaveNoDropDown.GetText = () => FluentProvider.GetMessage(AutoSaveMaxFileNumber, "saves", autoSaveSettings.AutoSaveMaxFileCount);
			autoSaveNoDropDown.IsDisabled = () => autoSaveSettings.AutoSaveInterval <= 0;

			var manifest = modData.Manifest;
			pendingLanguage = FluentProvider.ResolveEffectiveCulture(playerSettings.Language, manifest.FluentCulture, manifest.FluentTranslations.Keys);
			originalEffectiveLanguage = pendingLanguage;
			languageSelectionChanged = false;

			// Only show the language selection when the mod actually offers translations.
			// Widgets are looked up with GetOrNull so external mods with custom gameplay
			// settings layouts that omit the language widgets do not crash.
			var languageRow = panel.GetOrNull("LANGUAGE_ROW");
			if (languageRow != null)
				languageRow.IsVisible = () => manifest.AvailableFluentCultures.Length > 1;

			var languageDropdown = panel.GetOrNull<DropDownButtonWidget>("LANGUAGE_DROP_DOWN");
			if (languageDropdown != null)
			{
				languageDropdown.OnMouseDown = _ => ShowLanguageDropdown(languageDropdown);
				languageDropdown.GetText = () => manifest.GetFluentCultureDisplayName(pendingLanguage);
			}

			var languageRestartDesc = panel.GetOrNull("LANGUAGE_RESTART_REQUIRED_DESC");
			if (languageRestartDesc != null)
				languageRestartDesc.IsVisible = () => languageSelectionChanged &&
					!string.Equals(pendingLanguage, originalEffectiveLanguage, StringComparison.OrdinalIgnoreCase);

			// Hide the whole restart row for single-culture mods so their layout is unchanged.
			var languageRestartContainer = panel.GetOrNull("LANGUAGE_RESTART_REQUIRED_CONTAINER");
			if (languageRestartContainer != null)
				languageRestartContainer.IsVisible = () => manifest.AvailableFluentCultures.Length > 1;

			SettingsUtils.AdjustSettingsScrollPanelLayout(scrollPanel);

			return () =>
			{
				nameTextfield.YieldKeyboardFocus();

				if (!languageSelectionChanged)
					return false;

				// Store the empty string when the mod's source culture was selected,
				// which is the default value and is not serialized to the settings file.
				playerSettings.Language = string.Equals(pendingLanguage, manifest.FluentCulture, StringComparison.OrdinalIgnoreCase)
					? ""
					: pendingLanguage;

				var newEffectiveLanguage = FluentProvider.ResolveEffectiveCulture(playerSettings.Language, manifest.FluentCulture, manifest.FluentTranslations.Keys);
				return !string.Equals(newEffectiveLanguage, originalEffectiveLanguage, StringComparison.OrdinalIgnoreCase);
			};
		}

		Action ResetPanel(Widget panel)
		{
			var defaultAutoSaveSettings = new AutoSaveSettings();
			var defaultGameSettings = new GameSettings();
			var defaultPlayerSettings = new PlayerSettings();
			return () =>
			{
				nameTextfield.Text = playerSettings.Name = defaultPlayerSettings.Name;
				playerSettings.Color = defaultPlayerSettings.Color;
				playerSettings.Language = defaultPlayerSettings.Language;
				pendingLanguage = modData.Manifest.FluentCulture;

				// A reset only counts as a change (and thus requires a restart) when
				// it actually moves away from the language that was active when the
				// panel was opened.
				languageSelectionChanged = !string.Equals(pendingLanguage, originalEffectiveLanguage, StringComparison.OrdinalIgnoreCase);
				autoSaveSettings.AutoSaveInterval = defaultAutoSaveSettings.AutoSaveInterval;
				autoSaveSettings.AutoSaveMaxFileCount = defaultAutoSaveSettings.AutoSaveMaxFileCount;
				gameSettings.HideReplayChat = defaultGameSettings.HideReplayChat;
			};
		}

		void ShowAutoSaveIntervalDropdown(DropDownButtonWidget dropdown, IEnumerable<int> options)
		{
			ScrollItemWidget SetupItem(int o, ScrollItemWidget itemTemplate)
			{
				var item = ScrollItemWidget.Setup(itemTemplate,
					() => autoSaveSettings.AutoSaveInterval == o,
					() =>
					{
						autoSaveSettings.AutoSaveInterval = o;
						autoSaveSettings.Save();
					});

				var deviceLabel = item.Get<LabelWidget>("LABEL");
				deviceLabel.GetText = () => GetMessageForAutoSaveInterval(o);

				return item;
			}

			dropdown.ShowDropDown("LABEL_DROPDOWN_TEMPLATE", 500, options, SetupItem);
		}

		void ShowAutoSaveFileNumberDropdown(DropDownButtonWidget dropdown, IEnumerable<int> options)
		{
			ScrollItemWidget SetupItem(int o, ScrollItemWidget itemTemplate)
			{
				var item = ScrollItemWidget.Setup(itemTemplate,
					() => autoSaveSettings.AutoSaveMaxFileCount == o,
					() =>
					{
						autoSaveSettings.AutoSaveMaxFileCount = o;
						autoSaveSettings.Save();
					});

				var deviceLabel = item.Get<LabelWidget>("LABEL");

				deviceLabel.GetText = () => FluentProvider.GetMessage(AutoSaveMaxFileNumber, "saves", o);

				return item;
			}

			dropdown.ShowDropDown("LABEL_DROPDOWN_TEMPLATE", 500, options, SetupItem);
		}

		void ShowLanguageDropdown(DropDownButtonWidget dropdown)
		{
			var manifest = modData.Manifest;

			ScrollItemWidget SetupItem(string culture, ScrollItemWidget itemTemplate)
			{
				var item = ScrollItemWidget.Setup(itemTemplate,
					() => string.Equals(pendingLanguage, culture, StringComparison.OrdinalIgnoreCase),
					() =>
					{
						pendingLanguage = culture;
						languageSelectionChanged = true;
					});

				var label = item.Get<LabelWidget>("LABEL");
				label.GetText = () => manifest.GetFluentCultureDisplayName(culture);

				return item;
			}

			dropdown.ShowDropDown("LABEL_DROPDOWN_TEMPLATE", 500, manifest.AvailableFluentCultures, SetupItem);
		}

		void UpdateForumAuthFields()
		{
			var state = Game.LocalPlayerProfile.State;
			if (state == LocalPlayerProfile.LinkState.Linked)
			{
				profileUsernameTextfield.Text = Game.LocalPlayerProfile.ProfileData.ProfileName;
				profilePasswordTextfield.Text = "";
			}
			else if (lastState == LocalPlayerProfile.LinkState.Linked)
				profileUsernameTextfield.Text = "";

			lastState = state;
		}

		protected override void Dispose(bool disposing)
		{
			Game.LocalPlayerProfile.OnStateChanged -= UpdateForumAuthFields;
			base.Dispose(disposing);
		}

		static string GetMessageForAutoSaveInterval(int value) =>
			value switch
			{
				0 => FluentProvider.GetMessage(AutoSaveIntervalDisabled),
				< 60 => FluentProvider.GetMessage(AutoSaveIntervalOptions, "seconds", value),
				_ => FluentProvider.GetMessage(AutoSaveIntervalMinuteOptions, "minutes", value / 60)
			};
	}
}
