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
using OpenRA.FileSystem;

namespace OpenRA
{
	public sealed class HotkeyManager
	{
		[YamlNode("ScancodeKeys", shared: true)]
		sealed class HotkeySettings : SettingsModule
		{
			public bool KeycodeKeysImported = false;
		}

		// Bindings saved as keycodes by previous releases. This node is only read,
		// so that those releases keep working with the same settings file.
		[YamlNode("Keys", shared: true)]
		sealed class KeycodeHotkeySettings : SettingsModule { }

		readonly Dictionary<string, HotkeyDefinition> definitions = [];
		readonly Dictionary<string, Hotkey> keys = [];
		readonly HotkeySettings hotkeySettings;

		public HotkeyManager(IReadOnlyFileSystem fileSystem, ObjectCreator objectCreator, Manifest manifest)
		{
			hotkeySettings = Game.Settings.GetOrCreate<HotkeySettings>(objectCreator, manifest.Id);

			// The conversion needs the keyboard layout, which is unknown without a platform window (e.g. in the utility)
			if (!hotkeySettings.KeycodeKeysImported && ScancodeExts.GetScancodeFromKeycode != null)
			{
				var keycodeSettings = Game.Settings.GetOrCreate<KeycodeHotkeySettings>(objectCreator, manifest.Id);
				ImportKeycodeHotkeys(keycodeSettings.Yaml, hotkeySettings.Yaml, ScancodeExts.GetScancodeFromKeycode);
				hotkeySettings.KeycodeKeysImported = true;
			}

			var keyDefinitions = MiniYaml.Load(fileSystem, manifest.Hotkeys, null);
			foreach (var kd in keyDefinitions)
			{
				var definition = new HotkeyDefinition(kd.Key, kd.Value);
				definitions[kd.Key] = definition;
				keys[kd.Key] = definition.Default;
			}

			foreach (var node in hotkeySettings.Yaml.Nodes)
				if (definitions.TryGetValue(node.Key, out var definition) && !definition.Readonly)
					keys[node.Key] = FieldLoader.GetValue<Hotkey>(node.Key, node.Value.Value);

			foreach (var hd in definitions)
				hd.Value.HasDuplicates = GetFirstDuplicate(hd.Value, this[hd.Value.Name].GetValue()) != null;
		}

		// Converts each "<Keycode> <Modifiers>" binding to the physical key that produces this keycode.
		// Bindings that cannot be converted are left out, so that the default applies.
		static void ImportKeycodeHotkeys(MiniYamlBuilder source, MiniYamlBuilder target, Func<Keycode, Scancode> getScancode)
		{
			foreach (var node in source.Nodes)
			{
				var value = node.Value.Value;
				var parts = value?.Split(' ', 2);
				var modifiers = Modifiers.None;
				if (parts == null
					|| !Enum.TryParse(parts[0], true, out Keycode keycode)
					|| (parts.Length == 2 && !Enum.TryParse(parts[1], true, out modifiers)))
				{
					Console.WriteLine($"Cannot import hotkey `{node.Key}: {value}`; using the default");
					continue;
				}

				var scancode = keycode switch
				{
					Keycode.MOUSE4 => Scancode.MOUSE4,
					Keycode.MOUSE5 => Scancode.MOUSE5,
					Keycode.UNKNOWN => Scancode.UNKNOWN,
					_ => getScancode(keycode)
				};

				// An UNKNOWN keycode is a hotkey that the player has unbound, and must stay unbound
				if (scancode == Scancode.UNKNOWN && keycode != Keycode.UNKNOWN)
				{
					Console.WriteLine($"No physical key for hotkey `{node.Key}: {value}`; using the default");
					continue;
				}

				target.Nodes.RemoveAll(n => n.Key == node.Key);
				target.Nodes.Add(new MiniYamlNodeBuilder(node.Key, FieldSaver.FormatValue(new Hotkey(scancode, modifiers))));
			}
		}

		[System.Diagnostics.CodeAnalysis.SuppressMessage(
			"Performance", "CA1854:Prefer the 'IDictionary.TryGetValue(TKey, out TValue)' method",
			Justification = "Func must perform a live lookup in the collection, as the lookup value can change.")]
		internal Func<Hotkey> GetHotkeyReference(string name)
		{
			// Is this a mod-defined hotkey?
			if (keys.ContainsKey(name))
				return () => keys[name];

			// Try and parse as a hardcoded definition
			if (!Hotkey.TryParse(name, out var key))
				key = Hotkey.Invalid;

			return () => key;
		}

		public void Set(string name, Hotkey value)
		{
			if (!definitions.TryGetValue(name, out var definition))
				return;

			if (definition.Readonly)
				return;

			keys[name] = value;
			hotkeySettings.Yaml.Nodes.RemoveAll(n => n.Key == name);
			if (value != definition.Default)
				hotkeySettings.Yaml.Nodes.Add(new MiniYamlNodeBuilder(name, FieldSaver.FormatValue(value)));

			var hadDuplicates = definition.HasDuplicates;
			definition.HasDuplicates = GetFirstDuplicate(definition, this[definition.Name].GetValue()) != null;

			if (hadDuplicates || definition.HasDuplicates)
			{
				foreach (var hd in definitions)
				{
					if (hd.Value == definition)
						continue;

					hd.Value.HasDuplicates = GetFirstDuplicate(hd.Value, this[hd.Value.Name].GetValue()) != null;
				}
			}
		}

		public HotkeyDefinition GetFirstDuplicate(HotkeyDefinition definition, Hotkey value)
		{
			if (definition == null)
				return null;

			foreach (var kv in keys)
			{
				if (kv.Key == definition.Name)
					continue;

				if (kv.Value == value && definitions[kv.Key].Contexts.Overlaps(definition.Contexts))
					return definitions[kv.Key];
			}

			return null;
		}

		public HotkeyReference this[string name] => new(GetHotkeyReference(name));

		public IEnumerable<HotkeyDefinition> Definitions => definitions.Values;

		public void Save()
		{
			hotkeySettings.Save();
		}
	}
}
