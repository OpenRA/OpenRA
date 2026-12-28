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
using OpenRA.Mods.Common.Scripting;
using OpenRA.Widgets;

namespace OpenRA.Mods.Common.Widgets.Logic
{
	/// <summary>
	/// Lists the campaigns declared in the mod manifest (`Campaigns` in mod.yaml) and hands the
	/// chosen campaign id to the shellmap's Lua script (`StartCampaign(campaignId)`), which opens
	/// the campaign's mission selection screen. Campaigns without a working script surface an
	/// error message here instead of failing silently.
	/// </summary>
	public class CampaignBrowserLogic : ChromeLogic
	{
		[FluentReference]
		const string ScriptMissing = "label-campaign-browser-script-missing";

		[FluentReference]
		const string ScriptUnavailable = "label-campaign-browser-script-unavailable";

		readonly ModData modData;
		readonly World world;
		readonly ScrollPanelWidget campaignList;
		readonly ScrollItemWidget headerTemplate;
		readonly ScrollItemWidget template;
		readonly string statusDefaultText;
		CampaignDefinition selected;
		string status;

		[ObjectCreator.UseCtor]
		public CampaignBrowserLogic(Widget widget, ModData modData, World world, Action onExit)
		{
			this.modData = modData;
			this.world = world;

			campaignList = widget.Get<ScrollPanelWidget>("CAMPAIGN_LIST");
			headerTemplate = widget.Get<ScrollItemWidget>("HEADER");
			template = widget.Get<ScrollItemWidget>("TEMPLATE");

			var header = ScrollItemWidget.Setup(headerTemplate, () => false, () => { });
			campaignList.AddChild(header);

			foreach (var definition in modData.Manifest.Campaigns)
			{
				var captured = definition;
				var item = ScrollItemWidget.Setup(template,
					() => selected == captured,
					() => SelectCampaign(captured),
					() => { SelectCampaign(captured); StartSelectedCampaign(); });

				var label = item.Get<LabelWithTooltipWidget>("TITLE");
				WidgetUtils.TruncateLabelToTooltip(label, captured.TitleTranslated ?? captured.Id);
				campaignList.AddChild(item);
			}

			if (modData.Manifest.Campaigns.Length > 0)
				SelectCampaign(modData.Manifest.Campaigns[0]);

			var statusLabel = widget.Get<LabelWidget>("STATUS");
			statusDefaultText = statusLabel.GetText();
			statusLabel.GetText = () => status ?? statusDefaultText;
			statusLabel.IsVisible = () => !string.IsNullOrEmpty(status);

			var startButton = widget.Get<ButtonWidget>("START_BUTTON");
			startButton.OnClick = StartSelectedCampaign;
			startButton.IsDisabled = () => selected == null;

			widget.Get<ButtonWidget>("BACK_BUTTON").OnClick = () =>
			{
				Ui.CloseWindow();
				onExit();
			};
		}

		void SelectCampaign(CampaignDefinition definition)
		{
			selected = definition;
			status = null;
		}

		void StartSelectedCampaign()
		{
			if (selected == null)
				return;

			status = null;

			var context = world.WorldActor.TraitOrDefault<LuaScript>()?.Context;
			if (context == null)
			{
				status = FluentProvider.GetMessage(ScriptUnavailable);
				return;
			}

			if (!string.IsNullOrEmpty(selected.Script))
			{
				if (!modData.DefaultFileSystem.Exists(selected.Script))
				{
					Log.Write("lua", $"Campaign '{selected.Id}' declares the script '{selected.Script}', which does not exist in the mod files.");
					status = FluentProvider.GetMessage(ScriptMissing);
					return;
				}

				using (var stream = modData.DefaultFileSystem.Open(selected.Script))
					context.LoadScript(stream.ReadAllText(), selected.Script);

				if (context.FatalErrorOccurred)
				{
					status = FluentProvider.GetMessage(ScriptUnavailable);
					return;
				}
			}

			if (!context.TryInvokeGlobal("StartCampaign", selected.Id))
				status = FluentProvider.GetMessage(ScriptUnavailable);
		}
	}
}
