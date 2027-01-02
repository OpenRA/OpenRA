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

namespace OpenRA
{
	public readonly struct Hotkey : IEquatable<Hotkey>
	{
		public static Hotkey Invalid = new(Scancode.UNKNOWN, Modifiers.None);
		public bool IsValid()
		{
			return Key != Scancode.UNKNOWN;
		}

		public readonly Scancode Key;
		public readonly Modifiers Modifiers;

		public static bool TryParse(ReadOnlySpan<char> s, out Hotkey result)
		{
			result = Invalid;

			Span<Range> ranges = stackalloc Range[2];
			var count = s.Split(ranges, ' ');
			if (count == 0)
				return false;

			// Mods may still use the keycode names of these two keys
			var name = s[ranges[0]];
			if (name.Equals("QUOTE", StringComparison.OrdinalIgnoreCase))
				name = nameof(Scancode.APOSTROPHE);
			else if (name.Equals("BACKQUOTE", StringComparison.OrdinalIgnoreCase))
				name = nameof(Scancode.GRAVE);

			if (!Enum.TryParse(name, true, out Scancode key))
				return false;

			var mods = Modifiers.None;
			if (count == 2 && !Enum.TryParse(s[ranges[1]], true, out mods))
				return false;

			result = new Hotkey(key, mods);
			return true;
		}

		public static Hotkey FromKeyInput(KeyInput ki)
		{
			return new Hotkey(ki.Key, ki.Modifiers);
		}

		public Hotkey(Scancode scanKey, Modifiers mod)
		{
			Key = scanKey;
			Modifiers = mod;
		}

		public static bool operator !=(Hotkey a, Hotkey b) { return !(a == b); }
		public static bool operator ==(Hotkey a, Hotkey b)
		{
			// Unknown keys are never equal
			if (a.Key == Scancode.UNKNOWN)
				return false;

			return a.Key == b.Key && a.Modifiers == b.Modifiers;
		}

		public override int GetHashCode() { return Key.GetHashCode() ^ Modifiers.GetHashCode(); }

		public bool Equals(Hotkey other)
		{
			return other == this;
		}

		public override bool Equals(object obj)
		{
			return obj is Hotkey o && (Hotkey?)o == this;
		}

		public override string ToString() { return $"{Key} {Modifiers:F}"; }

		public string DisplayString()
		{
			var ret = ScancodeExts.DisplayString(Key);

			if (Modifiers.HasModifier(Modifiers.Shift))
				ret = $"{ModifiersExts.DisplayString(Modifiers.Shift)} + {ret}";

			if (Modifiers.HasModifier(Modifiers.Alt))
				ret = $"{ModifiersExts.DisplayString(Modifiers.Alt)} + {ret}";

			if (Modifiers.HasModifier(Modifiers.Ctrl))
				ret = $"{ModifiersExts.DisplayString(Modifiers.Ctrl)} + {ret}";

			if (Modifiers.HasModifier(Modifiers.Meta))
				ret = $"{ModifiersExts.DisplayString(Modifiers.Meta)} + {ret}";

			return ret;
		}
	}
}
