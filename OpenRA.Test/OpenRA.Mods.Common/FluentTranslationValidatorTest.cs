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
using System.IO;
using System.Text;
using NUnit.Framework;
using OpenRA.FileSystem;
using OpenRA.Mods.Common.Lint;

namespace OpenRA.Test
{
	[TestFixture]
	sealed class FluentTranslationValidatorTest
	{
		const string Source =
			"greeting = Hello {$name}\n" +
			"    .title = Title for {$name}\n" +
			"    .description = Description for {$name} in {$place}\n" +
			"items = {$count ->\n" +
			"    [one] {$count} item\n" +
			"   *[other] {$count} items\n" +
			"}\n";

		static FluentTranslationValidator.ValidationResult Validate(string translation)
		{
			return FluentTranslationValidator.Validate("Mod `test`", "de",
				[new("common.ftl", Source)],
				[new("de.ftl", translation)]);
		}

		[TestCase(TestName = "Valid partial translation is accepted")]
		public void ValidPartialTranslation()
		{
			// Missing messages and attributes are fine: the runtime falls back to the source.
			var result = Validate("greeting = Hallo {$name}\n");
			Assert.That(result.Errors, Is.Empty);
			Assert.That(result.Warnings, Is.Empty);
		}

		[TestCase(TestName = "Missing variable is an error")]
		public void MissingVariable()
		{
			var result = Validate("greeting = Hallo\n");
			Assert.That(result.Errors, Has.Count.EqualTo(1));
			Assert.That(result.Errors[0], Does.Contain("expected [$name], found []"));
		}

		[TestCase(TestName = "Renamed variable is an error")]
		public void RenamedVariable()
		{
			var result = Validate("greeting = Hallo {$spieler}\n");
			Assert.That(result.Errors, Has.Count.EqualTo(1));
			Assert.That(result.Errors[0], Does.Contain("expected [$name], found [$spieler]"));
		}

		[TestCase(TestName = "Unexpected extra variable is an error")]
		public void ExtraVariable()
		{
			var result = Validate("greeting = Hallo {$name} {$extra}\n");
			Assert.That(result.Errors, Has.Count.EqualTo(1));
			Assert.That(result.Errors[0], Does.Contain("expected [$name], found [$extra, $name]"));
		}

		[TestCase(TestName = "Defective fluent syntax is an error")]
		public void DefectiveSyntax()
		{
			var result = Validate("greeting = {{{\n");
			Assert.That(result.Errors, Is.Not.Empty);
		}

		[TestCase(TestName = "Unknown translation key is a warning")]
		public void UnknownKey()
		{
			var result = Validate("no-such-key = Gibt es nicht\n");
			Assert.That(result.Errors, Is.Empty);
			Assert.That(result.Warnings, Has.Count.EqualTo(1));
			Assert.That(result.Warnings[0], Does.Contain("no-such-key"));
		}

		[TestCase(TestName = "Duplicate key in one culture is an error")]
		public void DuplicateKey()
		{
			var result = FluentTranslationValidator.Validate("Mod `test`", "de",
				[new("common.ftl", Source)],
				[new("a.ftl", "greeting = Hallo {$name}\n"), new("b.ftl", "greeting = Moin {$name}\n")]);
			Assert.That(result.Errors, Has.Count.EqualTo(1));
			Assert.That(result.Errors[0], Does.Contain("Duplicate"));
		}

		[TestCase(TestName = "Culture specific plural forms with the same variables are accepted")]
		public void PluralFormsAndReorderedArguments()
		{
			// German plural forms differ from the source, and the variable is used
			// in a different order/place, but the variable set is the same.
			const string Translation =
				"items = {$count ->\n" +
				"    [one] Ein Element von {$count}\n" +
				"   *[other] {$count} Elemente insgesamt\n" +
				"}\n" +
				"greeting = {$name} wurde begrüßt\n" +
				"    .description = Beschreibung von {$place} für {$name}\n";
			var result = Validate(Translation);
			Assert.That(result.Errors, Is.Empty);
			Assert.That(result.Warnings, Is.Empty);
		}

		[TestCase(TestName = "Attribute variables are compared per attribute")]
		public void AttributeVariableMismatch()
		{
			var result = Validate("greeting = Hallo {$name}\n    .description = Nur für {$name}\n");
			Assert.That(result.Errors, Has.Count.EqualTo(1));
			Assert.That(result.Errors[0], Does.Contain("greeting.description"));
			Assert.That(result.Errors[0], Does.Contain("$place"));
		}

		[TestCase(TestName = "No translations means no findings")]
		public void NoTranslations()
		{
			var result = FluentTranslationValidator.Validate("Mod `test`", "de",
				[new("common.ftl", Source)],
				[]);
			Assert.That(result.Errors, Is.Empty);
			Assert.That(result.Warnings, Is.Empty);
		}

		[TestCase(TestName = "Validator ignores comments and terms without variables")]
		public void CommentsAndTerms()
		{
			var result = Validate("# comment\ngreeting = Hallo {$name}\n    .title = Titel für {$name}\n");
			Assert.That(result.Errors, Is.Empty);
			Assert.That(result.Warnings, Is.Empty);
		}

		[TestCase(TestName = "Missing declared translation file is an error")]
		public void MissingTranslationFileIsError()
		{
			var fileSystem = new FakeFileSystem(new Dictionary<string, string>
			{
				["de.ftl"] = "greeting = Hallo {$name}\n",
			});

			var result = FluentTranslationValidator.Validate("Mod `test`", "de", fileSystem,
				[new("common.ftl", Source)],
				["de.ftl", "missing.ftl"]);

			Assert.That(result.Errors, Has.Count.EqualTo(1));
			Assert.That(result.Errors[0], Does.Contain("Missing fluent translation file `missing.ftl`"));
			Assert.That(result.Errors[0], Does.Contain("culture `de`"));
		}

		[TestCase(TestName = "Duplicate attribute on one key is an error")]
		public void DuplicateAttributeIsError()
		{
			var result = Validate("greeting = Hallo {$name}\n    .title = Titel {$name}\n    .title = Titel {$name}\n");
			Assert.That(result.Errors, Has.Count.EqualTo(1));
			Assert.That(result.Errors[0], Does.Contain("Duplicate fluent attribute `title` on key `greeting`"));
		}

		[TestCase(TestName = "Variables behind message references are collected")]
		public void MessageReferenceVariablesAreCollected()
		{
			const string ReferenceSource =
				"inner = Hello {$name}\n" +
				"outer = {$name}\n";

			static FluentTranslationValidator.ValidationResult ValidateReference(string translation)
			{
				return FluentTranslationValidator.Validate("Mod `test`", "de",
					[new("common.ftl", ReferenceSource)],
					[new("de.ftl", translation)]);
			}

			// Referencing the translated inner message provides the variable transitively.
			var viaReference = ValidateReference("inner = Hallo {$name}\nouter = { inner }\n");
			Assert.That(viaReference.Errors, Is.Empty);

			// Dropping the variable is still caught when the reference target is not used.
			var dropped = ValidateReference("inner = Hallo {$name}\nouter = Hallo\n");
			Assert.That(dropped.Errors, Has.Count.EqualTo(1));
			Assert.That(dropped.Errors[0], Does.Contain("expected [$name], found []"));

			// Cyclic references must terminate instead of overflowing the stack.
			const string CycleSource =
				"a = {$x}\n" +
				"b = {$x}\n";
			var cyclic = FluentTranslationValidator.Validate("Mod `test`", "de",
				[new("common.ftl", CycleSource)],
				[new("de.ftl", "a = { b }\nb = { a }\n")]);
			Assert.That(cyclic.Errors, Has.Count.EqualTo(2));
		}

		[TestCase(TestName = "Selector-only and nested select variables are collected")]
		public void NestedSelectAndSelectorOnlyVariable()
		{
			const string SelectSource =
				"sel = {$count ->\n" +
				"    [one] One\n" +
				"   *[other] Many\n" +
				"}\n" +
				"nested = {$a ->\n" +
				"    [one] {$b ->\n" +
				"        [one] X\n" +
				"       *[other] Y\n" +
				"    }\n" +
				"   *[other] Z\n" +
				"}\n";

			static FluentTranslationValidator.ValidationResult ValidateSelect(string translation)
			{
				return FluentTranslationValidator.Validate("Mod `test`", "de",
					[new("common.ftl", SelectSource)],
					[new("de.ftl", translation)]);
			}

			var matching = ValidateSelect(
				"sel = {$count ->\n" +
				"    [one] Eins\n" +
				"   *[other] Viele\n" +
				"}\n" +
				"nested = {$a ->\n" +
				"    [one] {$b ->\n" +
				"        [one] X\n" +
				"       *[other] Y\n" +
				"    }\n" +
				"   *[other] Z\n" +
				"}\n");
			Assert.That(matching.Errors, Is.Empty);

			// The variable only appears in the selector here, so dropping the
			// whole select expression must be reported as a missing variable.
			var selectorDropped = ValidateSelect("sel = Eins\n");
			Assert.That(selectorDropped.Errors, Has.Count.EqualTo(1));
			Assert.That(selectorDropped.Errors[0], Does.Contain("expected [$count], found []"));
		}

		[TestCase(TestName = "Variables passed to term references are collected")]
		public void TermReferenceArgumentsAreCollected()
		{
			const string TermSource =
				"-t = {$x}\n" +
				"msg = { -t(x: $count) }\n";

			static FluentTranslationValidator.ValidationResult ValidateTerm(string translation)
			{
				return FluentTranslationValidator.Validate("Mod `test`", "de",
					[new("common.ftl", TermSource)],
					[new("de.ftl", translation)]);
			}

			var matching = ValidateTerm("-t = {$x}\nmsg = { -t(x: $count) }\n");
			Assert.That(matching.Errors, Is.Empty);

			var literal = ValidateTerm("-t = {$x}\nmsg = { -t(x: 5) }\n");
			Assert.That(literal.Errors, Has.Count.EqualTo(1));
			Assert.That(literal.Errors[0], Does.Contain("expected [$count], found []"));
		}

		[TestCase(TestName = "Message reference missing from the translation culture is an error")]
		public void MissingMessageReferenceInTranslationIsError()
		{
			const string RefSource =
				"unit-name = Mammoth Tank\n" +
				"unit-ready = { unit-name } ready.\n";

			// The translation references unit-name without defining it in de; at runtime the
			// separate de bundle cannot resolve it against en, so lint must flag an error.
			var missingRef = FluentTranslationValidator.Validate("Mod `test`", "de",
				[new("common.ftl", RefSource)],
				[new("de.ftl", "unit-ready = { unit-name } bereit.\n")]);
			Assert.That(missingRef.Errors, Has.Count.EqualTo(1));
			Assert.That(missingRef.Errors[0], Does.Contain("references message `unit-name`"));
			Assert.That(missingRef.Errors[0], Does.Contain("not defined in culture `de`"));

			var completeRef = FluentTranslationValidator.Validate("Mod `test`", "de",
				[new("common.ftl", RefSource)],
				[new("de.ftl", "unit-name = Mammutpanzer\nunit-ready = { unit-name } bereit.\n")]);
			Assert.That(completeRef.Errors, Is.Empty);
		}

		[TestCase(TestName = "Term reference missing from the translation culture is an error")]
		public void MissingTermReferenceInTranslationIsError()
		{
			const string BrandSource =
				"-brand = OpenRA\n" +
				"about = About { -brand }\n";

			var missingTerm = FluentTranslationValidator.Validate("Mod `test`", "de",
				[new("common.ftl", BrandSource)],
				[new("de.ftl", "about = Über { -brand }\n")]);
			Assert.That(missingTerm.Errors, Has.Count.EqualTo(1));
			Assert.That(missingTerm.Errors[0], Does.Contain("references term `-brand`"));
			Assert.That(missingTerm.Errors[0], Does.Contain("not defined in culture `de`"));

			var completeTerm = FluentTranslationValidator.Validate("Mod `test`", "de",
				[new("common.ftl", BrandSource)],
				[new("de.ftl", "-brand = OpenRA\nabout = Über { -brand }\n")]);
			Assert.That(completeTerm.Errors, Is.Empty);
		}

		[TestCase(TestName = "Nested term reference missing from the translation culture is an error")]
		public void MissingNestedTermReferenceInTranslationIsError()
		{
			const string NestedTermSource =
				"-company = OpenRA Team\n" +
				"-brand = { -company } OpenRA\n" +
				"about = About { -brand }\n";

			var missingNested = FluentTranslationValidator.Validate("Mod `test`", "de",
				[new("common.ftl", NestedTermSource)],
				[new("de.ftl", "-brand = { -company } OpenRA\nabout = Über { -brand }\n")]);
			Assert.That(missingNested.Errors, Has.Count.EqualTo(1));
			Assert.That(missingNested.Errors[0], Does.Contain("term `-brand` references term `-company`"));
			Assert.That(missingNested.Errors[0], Does.Contain("not defined in culture `de`"));

			var completeNested = FluentTranslationValidator.Validate("Mod `test`", "de",
				[new("common.ftl", NestedTermSource)],
				[new("de.ftl", "-company = OpenRA Team\n-brand = { -company } OpenRA\nabout = Über { -brand }\n")]);
			Assert.That(completeNested.Errors, Is.Empty);
		}

		sealed class FakeFileSystem : IReadOnlyFileSystem
		{
			readonly Dictionary<string, string> files;

			public FakeFileSystem(Dictionary<string, string> files)
			{
				this.files = files;
			}

			public Stream Open(string filename)
			{
				if (!files.TryGetValue(filename, out var contents))
					throw new FileNotFoundException(filename);

				return new MemoryStream(Encoding.UTF8.GetBytes(contents));
			}

			public bool TryGetPackageContaining(string path, out IReadOnlyPackage package, out string filename)
			{
				package = null;
				filename = null;
				return false;
			}

			public bool TryOpen(string filename, out Stream s)
			{
				if (files.TryGetValue(filename, out var contents))
				{
					s = new MemoryStream(Encoding.UTF8.GetBytes(contents));
					return true;
				}

				s = null;
				return false;
			}

			public bool Exists(string filename)
			{
				return files.ContainsKey(filename);
			}

			public bool IsExternalFile(string filename)
			{
				return false;
			}
		}
	}
}
