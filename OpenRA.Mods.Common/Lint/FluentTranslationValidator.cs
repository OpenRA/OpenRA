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
using System.IO;
using System.Linq;
using Linguini.Syntax.Ast;
using Linguini.Syntax.Parser;
using OpenRA.FileSystem;

namespace OpenRA.Mods.Common.Lint
{
	/// <summary>
	/// Validates optional fluent translation files against the messages of their source culture.
	/// Partial translations are allowed: a missing message or attribute is not an error because
	/// the runtime falls back to the source culture per key. Variables must match the source
	/// exactly for every translated message value and attribute; a key without any counterpart
	/// in the source culture is reported as a warning.
	/// </summary>
	public static class FluentTranslationValidator
	{
		public sealed class ValidationResult
		{
			public readonly List<string> Errors = [];
			public readonly List<string> Warnings = [];
		}

		public static ValidationResult Validate(string context, string culture, IReadOnlyFileSystem fileSystem,
			IEnumerable<(string Path, string Contents)> sourceFiles, IEnumerable<string> translationPaths)
		{
			var result = new ValidationResult();
			var translationFiles = new List<(string Path, string Contents)>();
			foreach (var path in translationPaths)
			{
				if (!fileSystem.TryOpen(path, out var stream))
				{
					result.Errors.Add($"Missing fluent translation file `{path}` declared for culture `{culture}` ({context}).");
					continue;
				}

				using (stream)
				using (var reader = new StreamReader(stream))
					translationFiles.Add((path, reader.ReadToEnd()));
			}

			var innerResult = Validate(context, culture, sourceFiles, translationFiles);
			result.Errors.AddRange(innerResult.Errors);
			result.Warnings.AddRange(innerResult.Warnings);
			return result;
		}

		public static ValidationResult Validate(string context, string culture,
			IEnumerable<(string Path, string Contents)> sourceFiles,
			IEnumerable<(string Path, string Contents)> translationFiles)
		{
			var result = new ValidationResult();
			var sourcePatterns = BuildPatternMap(sourceFiles.Select(f => new LinguiniParser(f.Contents).Parse()));

			// Parse each translation file once to avoid double enumeration and double parsing.
			var parsedTranslations = translationFiles
				.Select(f => (f.Path, Resource: new LinguiniParser(f.Contents).Parse()))
				.ToList();
			var translationPatterns = BuildPatternMap(parsedTranslations.Select(p => p.Resource));
			var translationTerms = BuildTermSet(parsedTranslations.Select(p => p.Resource));

			// Resolve the expected variables per source key, following message
			// references within the source files themselves.
			var sourceVariables = new Dictionary<string, HashSet<string>>();
			foreach (var (key, pattern) in sourcePatterns)
			{
				var variables = new HashSet<string>();
				CollectVariables(pattern, sourcePatterns, variables, [key]);
				sourceVariables[key] = variables;
			}

			var seenIds = new HashSet<string>();
			foreach (var (path, resource) in parsedTranslations)
			{
				var junkErrorEmitted = false;

				foreach (var entry in resource.Entries)
				{
					if (entry is Junk junk)
					{
						junkErrorEmitted = true;
						result.Errors.Add(
							$"Invalid fluent syntax in translation file `{path}` for culture `{culture}` ({context}): " +
							$"{junk.GetId()}: {junk.AsStr()} {junk.Content}.");
						continue;
					}

					if (entry is AstTerm term)
					{
						var termId = term.Id.Name.ToString();
						ValidateReferences(term.Value, "term", $"-{termId}", path, culture, context,
							translationPatterns, translationTerms, result.Errors);

						foreach (var attribute in term.Attributes)
						{
							ValidateReferences(attribute.Value, "term", $"-{termId}.{attribute.Id.Name}", path, culture, context,
								translationPatterns, translationTerms, result.Errors);
						}

						continue;
					}

					if (entry is not AstMessage message)
						continue;

					var id = message.Id.Name.ToString();
					if (!seenIds.Add(id))
					{
						result.Errors.Add(
							$"Duplicate fluent key `{id}` in `{path}` for culture `{culture}` ({context}). " +
							"Each key may only be defined once per culture.");
						continue;
					}

					var seenAttributes = new HashSet<string>();
					foreach (var attribute in message.Attributes)
					{
						var attributeName = attribute.Id.Name.ToString();
						if (!seenAttributes.Add(attributeName))
						{
							result.Errors.Add(
								$"Duplicate fluent attribute `{attributeName}` on key `{id}` in `{path}` for culture `{culture}` ({context}).");
						}
					}

					var seenFullKeys = new HashSet<string>();
					foreach (var (fullKey, pattern) in Flatten(message))
					{
						if (!seenFullKeys.Add(fullKey))
							continue;

						if (!sourceVariables.TryGetValue(fullKey, out var expectedVariables))
						{
							result.Warnings.Add(
								$"Fluent translation in `{path}` for culture `{culture}` ({context}) defines key `{fullKey}` " +
								"which has no counterpart in the source culture.");
							continue;
						}

						ValidateReferences(pattern, "key", fullKey, path, culture, context,
							translationPatterns, translationTerms, result.Errors);

						var actualVariables = new HashSet<string>();
						CollectVariables(pattern, translationPatterns, actualVariables, [fullKey]);
						if (actualVariables.SetEquals(expectedVariables))
							continue;

						var expectedList = string.Join(", ", expectedVariables.OrderBy(v => v, StringComparer.Ordinal).Select(v => $"${v}"));
						var foundList = string.Join(", ", actualVariables.OrderBy(v => v, StringComparer.Ordinal).Select(v => $"${v}"));
						result.Errors.Add(
							$"Fluent translation in `{path}` for culture `{culture}` ({context}) key `{fullKey}` has mismatched variables: " +
							$"expected [{expectedList}], found [{foundList}].");
					}
				}

				// Parser errors that do not surface as junk entries are still errors.
				if (!junkErrorEmitted)
				{
					foreach (var error in resource.Errors)
					{
						result.Errors.Add(
							$"Invalid fluent syntax in translation file `{path}` for culture `{culture}` ({context}): {error.Message}");
					}
				}
			}

			return result;
		}

		static Dictionary<string, Pattern> BuildPatternMap(IEnumerable<Resource> resources)
		{
			var patterns = new Dictionary<string, Pattern>();
			foreach (var resource in resources)
			{
				// Syntax problems in the source files themselves are reported by the
				// regular fluent syntax pass; here we only use the well-formed messages.
				foreach (var entry in resource.Entries)
				{
					if (entry is not AstMessage message)
						continue;

					foreach (var (fullKey, pattern) in Flatten(message))
						patterns[fullKey] = pattern;
				}
			}

			return patterns;
		}

		static void ValidateReferences(Pattern pattern, string entryKind, string entryName, string path, string culture,
			string context, Dictionary<string, Pattern> patterns, HashSet<string> terms, List<string> errors)
		{
			var missingMessages = new HashSet<string>();
			var missingTerms = new HashSet<string>();
			CollectMissingReferences(pattern, patterns, terms, missingMessages, missingTerms);

			foreach (var missingMessage in missingMessages.OrderBy(m => m, StringComparer.Ordinal))
			{
				errors.Add(
					$"Fluent translation in `{path}` for culture `{culture}` ({context}) {entryKind} `{entryName}` references message `{missingMessage}`, " +
					$"which is not defined in culture `{culture}`.");
			}

			foreach (var missingTerm in missingTerms.OrderBy(t => t, StringComparer.Ordinal))
			{
				errors.Add(
					$"Fluent translation in `{path}` for culture `{culture}` ({context}) {entryKind} `{entryName}` references term `-{missingTerm}`, " +
					$"which is not defined in culture `{culture}`.");
			}
		}

		static HashSet<string> BuildTermSet(IEnumerable<Resource> resources)
		{
			var terms = new HashSet<string>();
			foreach (var resource in resources)
			{
				foreach (var entry in resource.Entries)
				{
					if (entry is not AstTerm term)
						continue;

					var id = term.Id.Name.ToString();
					terms.Add(id);
					foreach (var attribute in term.Attributes)
						terms.Add($"{id}.{attribute.Id.Name}");
				}
			}

			return terms;
		}

		static void CollectMissingReferences(Pattern pattern, Dictionary<string, Pattern> patterns, HashSet<string> terms,
			HashSet<string> missingMessages, HashSet<string> missingTerms)
		{
			if (pattern == null)
				return;

			foreach (var element in pattern.Elements)
			{
				if (element is Placeable placeable)
					CollectMissingReferences(placeable.Expression, patterns, terms, missingMessages, missingTerms);
			}
		}

		static void CollectMissingReferences(IExpression expression, Dictionary<string, Pattern> patterns, HashSet<string> terms,
			HashSet<string> missingMessages, HashSet<string> missingTerms)
		{
			switch (expression)
			{
				case SelectExpression select:
					CollectMissingReferences(select.Selector, patterns, terms, missingMessages, missingTerms);
					foreach (var variant in select.Variants)
						CollectMissingReferences(variant.Value, patterns, terms, missingMessages, missingTerms);
					break;

				case FunctionReference function:
					foreach (var argument in function.Arguments.PositionalArgs)
						CollectMissingReferences(argument, patterns, terms, missingMessages, missingTerms);
					foreach (var argument in function.Arguments.NamedArgs)
						CollectMissingReferences(argument.Value, patterns, terms, missingMessages, missingTerms);
					break;

				case MessageReference messageReference:
				{
					var refKey = messageReference.Attribute != null
						? $"{messageReference.Id.Name}.{messageReference.Attribute.Name}"
						: messageReference.Id.Name.ToString();
					if (!patterns.ContainsKey(refKey))
						missingMessages.Add(refKey);
					break;
				}

				case TermReference term:
				{
					var termKey = term.Attribute != null
						? $"{term.Id.Name}.{term.Attribute.Name}"
						: term.Id.Name.ToString();
					if (!terms.Contains(termKey))
						missingTerms.Add(termKey);

					CollectMissingReferences(term.Arguments, patterns, terms, missingMessages, missingTerms);
					break;
				}

				case DynamicReference dynamicReference:
					CollectMissingReferences(dynamicReference.Arguments, patterns, terms, missingMessages, missingTerms);
					break;

				case Placeable placeable:
					CollectMissingReferences(placeable.Expression, patterns, terms, missingMessages, missingTerms);
					break;
			}
		}

		static void CollectMissingReferences(CallArguments? arguments, Dictionary<string, Pattern> patterns, HashSet<string> terms,
			HashSet<string> missingMessages, HashSet<string> missingTerms)
		{
			if (arguments == null)
				return;

			foreach (var argument in arguments.Value.PositionalArgs)
				CollectMissingReferences(argument, patterns, terms, missingMessages, missingTerms);
			foreach (var argument in arguments.Value.NamedArgs)
				CollectMissingReferences(argument.Value, patterns, terms, missingMessages, missingTerms);
		}

		static IEnumerable<(string FullKey, Pattern Pattern)> Flatten(AstMessage message)
		{
			var id = message.GetId();
			if (message.Attributes.Count == 0)
			{
				yield return (id, message.Value);
			}
			else
			{
				if (message.Value != null)
					yield return (id, message.Value);

				foreach (var attribute in message.Attributes)
					yield return ($"{id}.{attribute.Id.Name}", attribute.Value);
			}
		}

		static void CollectVariables(Pattern pattern, Dictionary<string, Pattern> patterns,
			HashSet<string> variables, HashSet<string> visited)
		{
			if (pattern == null)
				return;

			foreach (var element in pattern.Elements)
			{
				if (element is Placeable placeable)
					CollectVariables(placeable.Expression, patterns, variables, visited);
			}
		}

		static void CollectVariables(IExpression expression, Dictionary<string, Pattern> patterns,
			HashSet<string> variables, HashSet<string> visited)
		{
			switch (expression)
			{
				case VariableReference variable:
					variables.Add(variable.Id.Name.ToString());
					break;

				case SelectExpression select:
					CollectVariables(select.Selector, patterns, variables, visited);
					foreach (var variant in select.Variants)
						CollectVariables(variant.Value, patterns, variables, visited);
					break;

				case FunctionReference function:
					foreach (var argument in function.Arguments.PositionalArgs)
						CollectVariables(argument, patterns, variables, visited);
					foreach (var argument in function.Arguments.NamedArgs)
						CollectVariables(argument.Value, patterns, variables, visited);
					break;

				case MessageReference messageReference:
				{
					var refKey = messageReference.Attribute != null
						? $"{messageReference.Id.Name}.{messageReference.Attribute.Name}"
						: messageReference.Id.Name.ToString();

					// The visited set guards against reference cycles between messages.
					if (visited.Add(refKey) && patterns.TryGetValue(refKey, out var referencedPattern))
						CollectVariables(referencedPattern, patterns, variables, visited);
					break;
				}

				case TermReference term:
					CollectVariables(term.Arguments, patterns, variables, visited);
					break;

				case DynamicReference dynamicReference:
					CollectVariables(dynamicReference.Arguments, patterns, variables, visited);
					break;

				case Placeable placeable:
					CollectVariables(placeable.Expression, patterns, variables, visited);
					break;
			}
		}

		static void CollectVariables(CallArguments? arguments, Dictionary<string, Pattern> patterns,
			HashSet<string> variables, HashSet<string> visited)
		{
			if (arguments == null)
				return;

			foreach (var argument in arguments.Value.PositionalArgs)
				CollectVariables(argument, patterns, variables, visited);
			foreach (var argument in arguments.Value.NamedArgs)
				CollectVariables(argument.Value, patterns, variables, visited);
		}
	}
}
