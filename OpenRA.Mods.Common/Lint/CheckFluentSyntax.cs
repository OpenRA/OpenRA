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
using System.Collections.Immutable;
using System.IO;
using System.Linq;
using System.Text;
using Linguini.Syntax.Ast;
using Linguini.Syntax.Parser;
using OpenRA.FileSystem;

namespace OpenRA.Mods.Common.Lint
{
	sealed class CheckFluentSyntax : ILintPass, ILintMapPass
	{
		void ILintMapPass.Run(Action<string> emitError, Action<string> emitWarning, ModData modData, Map map)
		{
			if (map.FluentMessageDefinitions != null && !string.IsNullOrWhiteSpace(map.FluentMessageDefinitions.Value))
				Run(emitError, emitWarning, map, FieldLoader.GetValue<ImmutableArray<string>>("value", map.FluentMessageDefinitions.Value));

			if (map.FluentTranslationDefinitions == null)
				return;

			var context = $"Map `{map.Package?.Name ?? "unknown"}`";
			var sourceFiles = ReadMapSourceFiles(map);
			foreach (var (culture, files) in FluentProvider.ParseMapFluentTranslations(map.FluentTranslationDefinitions).OrderBy(kv => kv.Key, StringComparer.Ordinal))
				Emit(FluentTranslationValidator.Validate(context, culture, map, sourceFiles, files), emitError, emitWarning);
		}

		void ILintPass.Run(Action<string> emitError, Action<string> emitWarning, ModData modData)
		{
			Run(emitError, emitWarning, modData.DefaultFileSystem, modData.Manifest.FluentMessages);

			if (modData.Manifest.FluentTranslations.Count == 0)
				return;

			var context = $"Mod `{modData.Manifest.Id}`";
			var sourceFiles = ReadFiles(modData.DefaultFileSystem, modData.Manifest.FluentMessages);
			foreach (var (cultureName, translation) in modData.Manifest.FluentTranslations.OrderBy(kv => kv.Key, StringComparer.Ordinal))
				Emit(FluentTranslationValidator.Validate(context, cultureName, modData.DefaultFileSystem, sourceFiles, translation.Files), emitError, emitWarning);
		}

		static void Emit(FluentTranslationValidator.ValidationResult result, Action<string> emitError, Action<string> emitWarning)
		{
			foreach (var error in result.Errors)
				emitError(error);

			foreach (var warning in result.Warnings)
				emitWarning(warning);
		}

		static List<(string Path, string Contents)> ReadMapSourceFiles(Map map)
		{
			var files = new List<(string Path, string Contents)>();
			if (map.FluentMessageDefinitions != null)
			{
				if (!string.IsNullOrWhiteSpace(map.FluentMessageDefinitions.Value))
				{
					var paths = FieldLoader.GetValue<ImmutableArray<string>>("value", map.FluentMessageDefinitions.Value);
					files.AddRange(ReadFiles(map, paths));
				}

				if (map.FluentMessageDefinitions.Nodes.Length > 0)
				{
					var builder = new StringBuilder();
					foreach (var node in map.FluentMessageDefinitions.Nodes)
					{
						if (node.Key == "base64")
							builder.Append(Encoding.UTF8.GetString(Convert.FromBase64String(node.Value.Value)));
					}

					if (builder.Length > 0)
						files.Add(("(embedded FluentMessages)", builder.ToString()));
				}
			}

			return files;
		}

		static List<(string Path, string Contents)> ReadFiles(IReadOnlyFileSystem fileSystem, IEnumerable<string> paths)
		{
			var files = new List<(string Path, string Contents)>();
			foreach (var path in paths)
			{
				// Problems with the source files themselves are reported by the
				// syntax checks above; the validator only needs their contents.
				if (!fileSystem.TryOpen(path, out var stream))
					continue;

				using (stream)
				using (var reader = new StreamReader(stream))
					files.Add((path, reader.ReadToEnd()));
			}

			return files;
		}

		static void Run(Action<string> emitError, Action<string> emitWarning, IReadOnlyFileSystem fileSystem, IEnumerable<string> paths)
		{
			foreach (var path in paths)
			{
				var stream = fileSystem.Open(path);
				using (var reader = new StreamReader(stream))
				{
					var ids = new List<string>();
					var parser = new LinguiniParser(reader);
					var resource = parser.Parse();
					foreach (var entry in resource.Entries)
					{
						if (entry is Junk junk)
							emitError($"{junk.GetId()}: {junk.AsStr()} in {path} {junk.Content}.");

						if (entry is AstMessage message)
						{
							if (ids.Contains(message.Id.Name.ToString()))
								emitWarning($"Duplicate ID `{message.Id.Name}` in {path}.");

							ids.Add(message.Id.Name.ToString());
						}
					}
				}
			}
		}
	}
}
