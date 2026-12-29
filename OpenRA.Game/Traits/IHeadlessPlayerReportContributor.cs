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

using System.Collections.Generic;

namespace OpenRA.Traits
{
	/// <summary>
	/// Implemented by player traits that want to contribute mod-specific
	/// state (as MiniYaml nodes) to the structured headless completion
	/// report written for <c>Launch.ReportPath</c>. This keeps
	/// <c>OpenRA.Game</c> free of dependencies on mod trait types while
	/// still allowing mods to export additional per-player information.
	/// </summary>
	public interface IHeadlessPlayerReportContributor
	{
		IEnumerable<MiniYamlNode> WriteHeadlessPlayerReport(Player player);
	}
}
