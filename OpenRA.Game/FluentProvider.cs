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
using System.Collections.Frozen;
using System.Collections.Generic;
using System.Collections.Immutable;
using System.Text;
using System.Threading;
using OpenRA.FileSystem;

namespace OpenRA
{
	public static class FluentProvider
	{
		// Ensure thread-safety.
		static readonly Lock SyncObject = new();

		// Resolution order, highest priority first:
		//   1. mod in the selected culture      2. mod in its source culture
		//   3. map in the selected culture      4. map in its source culture
		// The mod chains are always consulted before the map chains so that a map
		// cannot overwrite the mod's (UI) strings, mirroring the previous behaviour.
		static FluentBundleChain modFluentChain;
		static FluentBundleChain mapFluentChain;

		public static void Initialize(Manifest manifest, IReadOnlyFileSystem fileSystem)
		{
			Initialize(manifest, fileSystem, Game.Settings?.Player?.Language);
		}

		public static void Initialize(Manifest manifest, IReadOnlyFileSystem fileSystem, string language)
		{
			var map = fileSystem as Map;
			Initialize(manifest, fileSystem, map?.FluentMessageDefinitions, map?.FluentTranslationDefinitions, language);
		}

		public static void Initialize(Manifest manifest, IReadOnlyFileSystem fileSystem,
			MiniYaml mapFluentMessages, MiniYaml mapFluentTranslations, string language)
		{
			lock (SyncObject)
			{
				modFluentChain = CreateModBundleChain(manifest, fileSystem, language);

				// Always reset the map chain, even when the new map (or a plain
				// non-map filesystem) has no fluent definitions of its own.
				// Otherwise messages from a previously loaded map would leak
				// through into the next map or back into the shell.
				mapFluentChain = CreateMapBundleChain(manifest, fileSystem, mapFluentMessages, mapFluentTranslations, language);
			}
		}

		/// <summary>
		/// Resolves the culture to actually use for a requested language.
		/// An empty request, or a language that is neither the source culture nor
		/// one of the available cultures, falls back to the source culture.
		/// </summary>
		public static string ResolveEffectiveCulture(string requestedLanguage, string sourceCulture, IEnumerable<string> availableCultures)
		{
			if (string.IsNullOrWhiteSpace(sourceCulture))
				sourceCulture = "en";

			sourceCulture = sourceCulture.Trim();
			if (string.IsNullOrWhiteSpace(requestedLanguage))
				return sourceCulture;

			var requested = requestedLanguage.Trim();
			if (string.Equals(requested, sourceCulture, StringComparison.OrdinalIgnoreCase))
				return sourceCulture;

			if (availableCultures != null)
			{
				foreach (var culture in availableCultures)
				{
					if (!string.IsNullOrWhiteSpace(culture) && string.Equals(culture.Trim(), requested, StringComparison.OrdinalIgnoreCase))
						return culture.Trim();
				}
			}

			return sourceCulture;
		}

		/// <summary>
		/// Parses a map's optional <c>FluentTranslations</c> section of the form
		/// <c>de: path1.ftl, path2.ftl</c> into a culture to files map.
		/// </summary>
		public static FrozenDictionary<string, ImmutableArray<string>> ParseMapFluentTranslations(MiniYaml definitions)
		{
			if (definitions == null || definitions.Nodes.Length == 0)
				return FrozenDictionary<string, ImmutableArray<string>>.Empty;

			var translations = new Dictionary<string, ImmutableArray<string>>(StringComparer.OrdinalIgnoreCase);
			foreach (var node in definitions.Nodes)
			{
				translations[node.Key.Trim()] = !string.IsNullOrWhiteSpace(node.Value.Value)
					? FieldLoader.GetValue<ImmutableArray<string>>(node.Key, node.Value.Value)
					: [];
			}

			return translations.ToFrozenDictionary(StringComparer.OrdinalIgnoreCase);
		}

		/// <summary>
		/// Creates the mod-level chain: mod in the selected culture (if the mod offers a
		/// translation for it) followed by the mod in its source culture. No selected bundle
		/// is created when the effective culture is the source culture.
		/// </summary>
		public static FluentBundleChain CreateModBundleChain(Manifest manifest, IReadOnlyFileSystem fileSystem, string language)
		{
			var sourceCulture = string.IsNullOrWhiteSpace(manifest.FluentCulture) ? "en" : manifest.FluentCulture.Trim();
			var modSourceBundle = new FluentBundle(sourceCulture, manifest.FluentMessages, fileSystem);

			var effectiveCulture = ResolveEffectiveCulture(language, sourceCulture, manifest.FluentTranslations.Keys);
			if (!string.Equals(effectiveCulture, sourceCulture, StringComparison.OrdinalIgnoreCase) &&
				manifest.TryGetFluentTranslation(effectiveCulture, out var translation))
			{
				var modSelectedBundle = TryCreateOptionalBundle(effectiveCulture, translation.Files, fileSystem);
				if (modSelectedBundle != null)
					return new FluentBundleChain(modSelectedBundle, modSourceBundle);
			}

			return new FluentBundleChain(modSourceBundle);
		}

		/// <summary>
		/// Creates the map-level chain: map in the selected culture (if the map offers a
		/// translation for it) followed by the map in its source culture. Returns null when
		/// the map defines neither source messages nor translations. The map's embedded
		/// base64 message definitions are preserved as part of the source bundle.
		/// </summary>
		public static FluentBundleChain CreateMapBundleChain(Manifest manifest, IReadOnlyFileSystem fileSystem,
			MiniYaml fluentMessageDefinitions, MiniYaml fluentTranslationDefinitions, string language)
		{
			if (fluentMessageDefinitions == null && fluentTranslationDefinitions == null)
				return null;

			var sourceCulture = string.IsNullOrWhiteSpace(manifest.FluentCulture) ? "en" : manifest.FluentCulture.Trim();

			FluentBundle mapSourceBundle = null;
			if (fluentMessageDefinitions != null)
			{
				var files = ImmutableArray<string>.Empty;
				if (fluentMessageDefinitions.Value != null)
					files = FieldLoader.GetValue<ImmutableArray<string>>("value", fluentMessageDefinitions.Value);

				mapSourceBundle = new FluentBundle(sourceCulture, files, fileSystem, ExtractInlineFluentText(fluentMessageDefinitions));
			}

			FluentBundle mapSelectedBundle = null;
			var translations = ParseMapFluentTranslations(fluentTranslationDefinitions);
			var effectiveCulture = ResolveEffectiveCulture(language, sourceCulture, translations.Keys);
			if (!string.Equals(effectiveCulture, sourceCulture, StringComparison.OrdinalIgnoreCase) &&
				translations.TryGetValue(effectiveCulture, out var translationFiles))
			{
				mapSelectedBundle = TryCreateOptionalBundle(effectiveCulture, translationFiles, fileSystem);
			}

			if (mapSelectedBundle == null && mapSourceBundle == null)
				return null;

			return new FluentBundleChain(mapSelectedBundle, mapSourceBundle);
		}

		static FluentBundle TryCreateOptionalBundle(string culture, ImmutableArray<string> files, IReadOnlyFileSystem fileSystem)
		{
			try
			{
				return new FluentBundle(culture, files, fileSystem, null, error => Log.Write("debug", error.Message), optional: true);
			}
			catch (Exception e)
			{
				// A broken optional translation (e.g. an unknown culture code declared
				// by the mod) must not prevent the source texts from being used.
				Log.Write("debug", $"Failed to load optional fluent translations for `{culture}`: {e.Message}");
				return null;
			}
		}

		static string ExtractInlineFluentText(MiniYaml fluentMessageDefinitions)
		{
			if (fluentMessageDefinitions.Nodes.Length == 0)
				return null;

			var builder = new StringBuilder();
			foreach (var node in fluentMessageDefinitions.Nodes)
			{
				if (node.Key == "base64")
					builder.Append(Encoding.UTF8.GetString(Convert.FromBase64String(node.Value.Value)));
			}

			return builder.ToString();
		}

		public static string GetMessage(string key, params object[] args)
		{
			lock (SyncObject)
			{
				// By prioritizing mod-level fluent bundles we prevent maps from overwriting string keys. We do not want to
				// allow maps to change the UI nor any other strings not exposed to the map.
				if (modFluentChain != null && modFluentChain.TryGetMessage(key, out var message, args))
					return message;

				if (mapFluentChain != null)
					return mapFluentChain.GetMessage(key, args);

				return key;
			}
		}

		public static bool TryGetMessage(string key, out string message, params object[] args)
		{
			lock (SyncObject)
			{
				// By prioritizing mod-level bundle we prevent maps from overwriting string keys. We do not want to
				// allow maps to change the UI nor any other strings not exposed to the map.
				if (modFluentChain != null && modFluentChain.TryGetMessage(key, out message, args))
					return true;

				if (mapFluentChain != null && mapFluentChain.TryGetMessage(key, out message, args))
					return true;

				message = null;
				return false;
			}
		}

		/// <summary>Should only be used by <see cref="MapPreview"/>.</summary>
		internal static bool TryGetModMessage(string key, out string message, params object[] args)
		{
			lock (SyncObject)
			{
				if (modFluentChain != null && modFluentChain.TryGetMessage(key, out message, args))
					return true;

				message = null;
				return false;
			}
		}
	}
}
