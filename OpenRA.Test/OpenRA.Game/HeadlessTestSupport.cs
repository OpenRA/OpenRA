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
using System.Diagnostics;
using System.IO;
using NUnit.Framework;

namespace OpenRA.Test
{
	/// <summary>
	/// Runs the engine in an isolated temporary <c>Engine.SupportDir</c> so
	/// integration tests do not leave probe maps, replays or logs behind in
	/// the real user support directory. The installed content (which can be
	/// several gigabytes) is linked into the temporary directory instead of
	/// being copied.
	/// </summary>
	sealed class HeadlessIsolatedSupport : IDisposable
	{
		public readonly string SupportDir;
		public readonly string RepoRoot;
		public readonly string Launcher;
		public readonly string EngineVersion;

		HeadlessIsolatedSupport(string supportDir, string repoRoot, string launcher, string engineVersion)
		{
			SupportDir = supportDir;
			RepoRoot = repoRoot;
			Launcher = launcher;
			EngineVersion = engineVersion;
		}

		public string ReplaysDir => Path.Combine(SupportDir, "Replays", "cnc", EngineVersion);

		public string TempFilePath(string filename)
		{
			return Path.Combine(SupportDir, filename);
		}

		public static HeadlessIsolatedSupport Create()
		{
			var binDir = Platform.BinDir;
			var launcher = Path.Combine(binDir, "OpenRA.dll");
			if (!File.Exists(launcher))
				Assert.Ignore("OpenRA.dll launcher has not been built; run 'make' or 'make check' first.");

			var repoRoot = Directory.GetParent(binDir.TrimEnd(Path.DirectorySeparatorChar))?.FullName;
			if (repoRoot == null || !Directory.Exists(Path.Combine(repoRoot, "mods", "cnc", "maps", "gdi01")))
				Assert.Ignore("The gdi01 map could not be found next to the engine binaries.");

			var contentDir = Path.Combine(Platform.SupportDir, "Content");
			if (!Directory.Exists(Path.Combine(contentDir, "cnc")))
				Assert.Ignore("CnC content is not installed in the support directory.");

			var versionPath = Path.Combine(repoRoot, "VERSION");
			var engineVersion = File.Exists(versionPath) ? File.ReadAllText(versionPath).Trim() : "{DEV_VERSION}";

			var supportDir = Path.Combine(Path.GetTempPath(), $"openra-headless-test-{Guid.NewGuid():N}");
			Directory.CreateDirectory(supportDir);
			try
			{
				Directory.CreateSymbolicLink(Path.Combine(supportDir, "Content"), contentDir);
			}
			catch (Exception ex)
			{
				DeleteDirectory(supportDir);
				Assert.Ignore($"Failed to create a Content symlink in the temporary support directory: {ex.Message}");
			}

			return new HeadlessIsolatedSupport(supportDir, repoRoot, launcher, engineVersion);
		}

		public (int ExitCode, string Output) RunHeadless(params string[] extraArgs)
		{
			var startInfo = new ProcessStartInfo("dotnet")
			{
				RedirectStandardOutput = true,
				RedirectStandardError = true,
				UseShellExecute = false,
				CreateNoWindow = true,
				ArgumentList =
				{
					Launcher,
					$"Engine.EngineDir={RepoRoot}",
					$"Engine.SupportDir={SupportDir}",
					"Game.Mod=cnc",
					"Launch.Headless=true",
				},
			};

			foreach (var arg in extraArgs)
				startInfo.ArgumentList.Add(arg);

			using var process = Process.Start(startInfo);
			Assert.That(process, Is.Not.Null);
			var stdout = process.StandardOutput.ReadToEndAsync();
			var stderr = process.StandardError.ReadToEndAsync();
			if (!process.WaitForExit(180000))
			{
				process.Kill();
				Assert.Fail("Headless OpenRA process did not terminate within 180 seconds.");
			}

			return (process.ExitCode, stdout.GetAwaiter().GetResult() + stderr.GetAwaiter().GetResult());
		}

		public void Dispose()
		{
			// Remove the Content symlink first so the recursive delete below
			// can never descend into the real installed content.
			try
			{
				var contentLink = Path.Combine(SupportDir, "Content");
				if (Directory.Exists(contentLink))
					Directory.Delete(contentLink, recursive: false);
			}
			catch (Exception)
			{
				// Best effort cleanup only; the temporary directory is removed below.
			}

			DeleteDirectory(SupportDir);
		}

		static void DeleteDirectory(string path)
		{
			try
			{
				if (Directory.Exists(path))
					Directory.Delete(path, recursive: true);
			}
			catch (Exception)
			{
				// Best effort cleanup only; leftover temp files must not fail the test.
			}
		}

		public static void CopyDirectory(string source, string destination)
		{
			Directory.CreateDirectory(destination);
			foreach (var file in Directory.GetFiles(source))
				File.Copy(file, Path.Combine(destination, Path.GetFileName(file)));
			foreach (var directory in Directory.GetDirectories(source))
				CopyDirectory(directory, Path.Combine(destination, Path.GetFileName(directory)));
		}
	}
}
