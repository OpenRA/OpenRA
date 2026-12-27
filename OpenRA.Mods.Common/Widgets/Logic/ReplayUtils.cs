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
using OpenRA.FileFormats;

namespace OpenRA.Mods.Common.Widgets.Logic
{
	public static class ReplayUtils
	{
		[FluentReference]
		const string IncompatibleReplayTitle = "dialog-incompatible-replay.title";

		[FluentReference]
		const string IncompatibleReplayPrompt = "dialog-incompatible-replay.prompt";

		[FluentReference]
		const string IncompatibleReplayAccept = "dialog-incompatible-replay.confirm";

		[FluentReference]
		const string UnknownVersion = "dialog-incompatible-replay.prompt-unknown-version";

		[FluentReference]
		const string UnknownMod = "dialog-incompatible-replay.prompt-unknown-mod";

		[FluentReference("mod")]
		const string UnvailableMod = "dialog-incompatible-replay.prompt-unavailable-mod";

		[FluentReference("version")]
		const string IncompatibleVersion = "dialog-incompatible-replay.prompt-incompatible-version";

		[FluentReference("map")]
		const string UnvailableMap = "dialog-incompatible-replay.prompt-unavailable-map";

		static readonly Action DoNothing = () => { };

		static bool TryValidateReplayCompatibilityKey(ReplayMetadata replayMeta, ModData modData, out string key, out object[] args)
		{
			if (replayMeta == null)
			{
				key = IncompatibleReplayPrompt;
				args = [];
				return false;
			}

			var version = replayMeta.GameInfo.Version;
			if (version == null)
			{
				key = UnknownVersion;
				args = [];
				return false;
			}

			var mod = replayMeta.GameInfo.Mod;
			if (mod == null)
			{
				key = UnknownMod;
				args = [];
				return false;
			}

			if (!Game.Mods.TryGetValue(mod, out var installedMod))
			{
				key = UnvailableMod;
				args = ["mod", mod];
				return false;
			}

			if (installedMod.Metadata.Version != version)
			{
				key = IncompatibleVersion;
				args = ["version", version];
				return false;
			}

			if (replayMeta.GameInfo.GetMapPreview(modData).Status != MapStatus.Available)
			{
				key = UnvailableMap;
				args = ["map", replayMeta.GameInfo.MapUid];
				return false;
			}

			key = null;
			args = [];
			return true;
		}

		public static bool TryValidateReplayCompatibility(ReplayMetadata replayMeta, ModData modData, out string error)
		{
			if (TryValidateReplayCompatibilityKey(replayMeta, modData, out var key, out var args))
			{
				error = null;
				return true;
			}

			error = FluentProvider.GetMessage(key, args);
			return false;
		}

		public static bool PromptConfirmReplayCompatibility(ReplayMetadata replayMeta, ModData modData, Action onCancel = null)
		{
			onCancel ??= DoNothing;

			if (TryValidateReplayCompatibilityKey(replayMeta, modData, out var key, out var args))
				return true;

			return IncompatibleReplayDialog(modData, onCancel, key, args);
		}

		static bool IncompatibleReplayDialog(ModData modData, Action onCancel, string text, params object[] args)
		{
			ConfirmationDialogs.ButtonPrompt(
				modData, IncompatibleReplayTitle, text, textArguments: args, onCancel: onCancel, cancelText: IncompatibleReplayAccept);
			return false;
		}
	}
}
