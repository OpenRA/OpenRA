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
using OpenRA.Network;

namespace OpenRA
{
	public class LaunchArguments
	{
		[Desc("Connect to the following server given as IP:PORT on startup.")]
		public string Connect;

		[Desc("Connect to the unified resource identifier openra://IP:PORT on startup.")]
		public string URI;

		[Desc("Automatically start playing the given replay file.")]
		public string Replay;

		[Desc("Dump performance data into cpu.csv and render.csv in the logs folder with the given prefix.")]
		public string Benchmark;

		[Desc("Automatically start playing the given map.")]
		public string Map;

		[Desc("Run the simulation headless without a window, GPU or audio output.")]
		public bool Headless;

		[Desc("Maximum number of simulation ticks to run in headless mode. 0 means unlimited.")]
		public uint MaxTicks;

		[Desc("Maximum wall-clock time in seconds for a headless simulation. 0 disables the timeout.")]
		public int TimeoutSeconds = 30;

		[Desc("Random seed for a match started via Launch.Map (applies to both normal and headless launches). " +
			"Unset uses a time-based random seed. Ignored for Launch.Replay, which always uses its recorded seed.")]
		public int? Seed;

		[Desc("Record a replay for a match started via Launch.Map (applies to both normal and headless launches). " +
			"Defaults to true; set to false to skip replay recording in automated batch runs.")]
		public bool RecordReplay = true;

		[Desc("Abort a headless simulation if WorldTick does not advance for this many seconds. 0 disables the stall timeout.")]
		public int StallTimeoutSeconds;

		[Desc("Write a structured MiniYaml completion report to the given path at the end of a headless simulation.")]
		public string ReportPath;

		public LaunchArguments(Arguments args)
		{
			if (args == null)
				return;

			foreach (var f in GetType().GetFields())
				if (args.Contains("Launch." + f.Name))
					FieldLoader.LoadFieldOrProperty(this, f.Name, args.GetValue("Launch." + f.Name, ""));
		}

		public ConnectionTarget GetConnectEndPoint()
		{
			try
			{
				Uri uri;
				if (!string.IsNullOrEmpty(URI))
					uri = new Uri(URI);
				else if (!string.IsNullOrEmpty(Connect))
					uri = new Uri("tcp://" + Connect);
				else
					return null;

				if (uri.IsAbsoluteUri)
					return new ConnectionTarget(uri.Host, uri.Port);
				else
					return null;
			}
			catch (Exception ex)
			{
				Log.Write("client", $"Failed to parse Launch.URI or Launch.Connect: {ex.Message}");
				return null;
			}
		}
	}
}
