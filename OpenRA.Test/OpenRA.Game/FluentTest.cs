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
using System.Text;
using NUnit.Framework;
using OpenRA.FileSystem;

namespace OpenRA.Test
{
	[TestFixture]
	sealed class FluentTest
	{
		[OneTimeSetUp]
		public void Setup()
		{
			// FluentBundle logs diagnostics to the debug channel; register it
			// (discarding output) so logging cannot crash the test host.
			Log.AddChannel("debug", null);
		}

		readonly string pluralForms = @"
label-players = {$player ->
    [one] One player
   *[other] {$player} players
}
";

		[TestCase(TestName = "Fluent Plural Terms")]
		public void TestOne()
		{
			var bundle = new FluentBundle("en", pluralForms, e => Console.WriteLine(e.Message));
			var label = bundle.GetMessage("label-players", ["player", 1]);
			Assert.That("One player", Is.EqualTo(label));
			label = bundle.GetMessage("label-players", ["player", 2]);
			Assert.That("2 players", Is.EqualTo(label));
		}

		static FluentBundle TextBundle(string culture, string text)
		{
			return new FluentBundle(culture, text, e => Console.WriteLine(e.Message));
		}

		[TestCase(TestName = "ResolveEffectiveCulture falls back to the source culture")]
		public void ResolveEffectiveCultureFallsBack()
		{
			Assert.That(FluentProvider.ResolveEffectiveCulture("", "en", ["de"]), Is.EqualTo("en"));
			Assert.That(FluentProvider.ResolveEffectiveCulture(null, "en", ["de"]), Is.EqualTo("en"));
			Assert.That(FluentProvider.ResolveEffectiveCulture("fr", "en", ["de"]), Is.EqualTo("en"));
			Assert.That(FluentProvider.ResolveEffectiveCulture("en", "en", ["de"]), Is.EqualTo("en"));
			Assert.That(FluentProvider.ResolveEffectiveCulture("EN", "en", ["de"]), Is.EqualTo("en"));
		}

		[TestCase(TestName = "ResolveEffectiveCulture returns an offered culture")]
		public void ResolveEffectiveCultureOffered()
		{
			Assert.That(FluentProvider.ResolveEffectiveCulture("de", "en", ["de"]), Is.EqualTo("de"));
			Assert.That(FluentProvider.ResolveEffectiveCulture("DE", "en", ["de"]), Is.EqualTo("de"));
			Assert.That(FluentProvider.ResolveEffectiveCulture("de", "de", []), Is.EqualTo("de"));
		}

		[TestCase(TestName = "Bundle chain ranks mod-selected, mod-source, map-selected, map-source")]
		public void ChainResolutionOrder()
		{
			var modSelected = TextBundle("de", "mod-key = Mod DE\nshared-key = Mod DE\n");
			var modSource = TextBundle("en", "shared-key = Mod EN\nmod-en-only = Mod EN\n");
			var mapSelected = TextBundle("de", "shared-key = Map DE\nmod-en-only = Map DE\nmap-key = Map DE\n");
			var mapSource = TextBundle("en", "map-key = Map EN\n");

			var chain = new FluentBundleChain(modSelected, modSource, mapSelected, mapSource);

			// A german map translation must not override an english mod key:
			// the source mod bundle (rank 2) wins over the selected map bundle (rank 3)
			// even for keys that the selected mod bundle does not define.
			Assert.That(chain.GetMessage("shared-key"), Is.EqualTo("Mod DE"));
			Assert.That(chain.GetMessage("mod-en-only"), Is.EqualTo("Mod EN"));
			Assert.That(chain.GetMessage("mod-key"), Is.EqualTo("Mod DE"));
			Assert.That(chain.GetMessage("map-key"), Is.EqualTo("Map DE"));
			Assert.That(chain.GetMessage("missing-key"), Is.EqualTo("missing-key"));
			Assert.That(chain.TryGetMessage("missing-key", out _), Is.False);
		}

		[TestCase(TestName = "Bundle chain falls back per attribute")]
		public void ChainPartialAttributeFallback()
		{
			var german = TextBundle("de", "welcome = Willkommen\n    .title = Titel\n");
			var english = TextBundle("en", "welcome = Welcome\n    .title = Title\n    .description = Description\n");

			var chain = new FluentBundleChain(german, english);

			Assert.That(chain.GetMessage("welcome"), Is.EqualTo("Willkommen"));
			Assert.That(chain.GetMessage("welcome.title"), Is.EqualTo("Titel"));
			Assert.That(chain.GetMessage("welcome.description"), Is.EqualTo("Description"));
		}

		[TestCase(TestName = "Bundle chain plural forms use the culture of the matching bundle")]
		public void ChainPluralCulture()
		{
			// Russian has a "few" plural category that English lacks, so the selected
			// form proves that the matching bundle's culture drives plural selection.
			var russian = TextBundle("ru", "items = {$n ->\n    [one] {$n} элемент\n    [few] {$n} элемента\n   *[other] {$n} элементов\n}\n");
			var english = TextBundle("en", "items = {$n ->\n    [one] {$n} item\n   *[other] {$n} items\n}\namount = {$n} cards\n");

			var chain = new FluentBundleChain(russian, english);

			Assert.That(chain.GetMessage("items", ["n", 1]), Is.EqualTo("1 элемент"));
			Assert.That(chain.GetMessage("items", ["n", 2]), Is.EqualTo("2 элемента"));

			// A message only present in the source bundle still resolves with that bundle.
			Assert.That(chain.GetMessage("amount", ["n", 2]), Is.EqualTo("2 cards"));
		}

		[TestCase(TestName = "Manifest parses FluentCulture and FluentTranslations")]
		public void ManifestParsesFluentTranslations()
		{
			var manifest = CreateManifest(withGerman: true);
			Assert.That(manifest.FluentCulture, Is.EqualTo("en"));
			Assert.That(manifest.TryGetFluentTranslation("de", out var translation), Is.True);
			Assert.That(translation.Name, Is.EqualTo("Deutsch"));
			Assert.That(translation.Files, Is.EqualTo(new[] { "de.ftl" }));
			Assert.That(manifest.TryGetFluentTranslation("fr", out _), Is.False);
			Assert.That(manifest.AvailableFluentCultures, Is.EqualTo(new[] { "en", "de" }));
			Assert.That(manifest.GetFluentCultureDisplayName("de"), Is.EqualTo("Deutsch"));
			Assert.That(manifest.GetFluentCultureDisplayName("en"), Is.Not.Null.And.Not.Empty);
		}

		[TestCase(TestName = "Manifest defaults keep unchanged mods working")]
		public void ManifestWithoutTranslations()
		{
			var manifest = CreateManifest(withGerman: false);
			Assert.That(manifest.FluentCulture, Is.EqualTo("en"));
			Assert.That(manifest.FluentTranslations, Is.Empty);
			Assert.That(manifest.AvailableFluentCultures, Is.EqualTo(new[] { "en" }));
		}

		[TestCase(TestName = "Provider without mod translations behaves as before")]
		public void ProviderWithoutTranslations()
		{
			var manifest = CreateManifest(withGerman: false);
			var fileSystem = new FakeFileSystem(new Dictionary<string, string>
			{
				["common.ftl"] = "hello = Hello\n",
			});

			FluentProvider.Initialize(manifest, fileSystem, "de");
			Assert.That(FluentProvider.GetMessage("hello"), Is.EqualTo("Hello"));
			Assert.That(FluentProvider.GetMessage("unknown"), Is.EqualTo("unknown"));
		}

		[TestCase(TestName = "Provider selects the requested translation with source fallback")]
		public void ProviderSelectsTranslation()
		{
			var manifest = CreateManifest(withGerman: true);
			var fileSystem = new FakeFileSystem(new Dictionary<string, string>
			{
				["common.ftl"] = "welcome = Welcome\n    .title = Title\n    .description = Description\n",
				["de.ftl"] = "welcome = Willkommen\n    .title = Titel\n",
			});

			FluentProvider.Initialize(manifest, fileSystem, "de");
			Assert.That(FluentProvider.GetMessage("welcome"), Is.EqualTo("Willkommen"));
			Assert.That(FluentProvider.GetMessage("welcome.title"), Is.EqualTo("Titel"));
			Assert.That(FluentProvider.GetMessage("welcome.description"), Is.EqualTo("Description"));

			// Unknown or empty languages fall back to the source culture.
			FluentProvider.Initialize(manifest, fileSystem, "fr");
			Assert.That(FluentProvider.GetMessage("welcome"), Is.EqualTo("Welcome"));

			FluentProvider.Initialize(manifest, fileSystem, "");
			Assert.That(FluentProvider.GetMessage("welcome"), Is.EqualTo("Welcome"));

			// Re-initializing replaces the previous bundles instead of keeping stale ones.
			FluentProvider.Initialize(manifest, fileSystem, "de");
			Assert.That(FluentProvider.GetMessage("welcome"), Is.EqualTo("Willkommen"));
		}

		[TestCase(TestName = "Provider survives a missing optional translation file")]
		public void ProviderMissingTranslationFile()
		{
			var manifest = CreateManifest(withGerman: true);
			var fileSystem = new FakeFileSystem(new Dictionary<string, string>
			{
				// de.ftl is declared by the manifest but not present in the filesystem.
				["common.ftl"] = "hello = Hello\n",
			});

			Assert.DoesNotThrow(() => FluentProvider.Initialize(manifest, fileSystem, "de"));
			Assert.That(FluentProvider.GetMessage("hello"), Is.EqualTo("Hello"));
		}

		[TestCase(TestName = "Provider survives a defective optional translation file")]
		public void ProviderDefectiveTranslationFile()
		{
			var manifest = CreateManifest(withGerman: true);
			var fileSystem = new FakeFileSystem(new Dictionary<string, string>
			{
				["common.ftl"] = "hello = Hello\n",
				["de.ftl"] = "hello = {{{\nthis is not valid fluent\n",
			});

			Assert.DoesNotThrow(() => FluentProvider.Initialize(manifest, fileSystem, "de"));
			Assert.That(FluentProvider.GetMessage("hello"), Is.EqualTo("Hello"));
		}

		[TestCase(TestName = "Map chain resolves map translations and embedded messages")]
		public void MapChainTranslations()
		{
			var manifest = CreateManifest(withGerman: false);
			var fileSystem = new FakeFileSystem(new Dictionary<string, string>
			{
				["map.ftl"] = "objective = Objective EN\n",
				["map.de.ftl"] = "objective = Ziel DE\n",
			});

			var sourceDefinitions = MiniYaml.FromString("FluentMessages: map.ftl\n", "test.yaml").First(n => n.Key == "FluentMessages").Value;
			var translationDefinitions = MiniYaml.FromString("FluentTranslations:\n\tde: map.de.ftl\n", "test.yaml").First(n => n.Key == "FluentTranslations").Value;

			// The selected map culture wins over the map's source culture...
			var germanChain = FluentProvider.CreateMapBundleChain(manifest, fileSystem, sourceDefinitions, translationDefinitions, "de");
			Assert.That(germanChain.GetMessage("objective"), Is.EqualTo("Ziel DE"));

			// ...while no (or an unoffered) selection uses the source culture.
			var sourceChain = FluentProvider.CreateMapBundleChain(manifest, fileSystem, sourceDefinitions, translationDefinitions, "");
			Assert.That(sourceChain.GetMessage("objective"), Is.EqualTo("Objective EN"));

			// A map without any fluent definitions produces no chain (and therefore no stale messages).
			Assert.That(FluentProvider.CreateMapBundleChain(manifest, fileSystem, null, null, "de"), Is.Null);
		}

		[TestCase(TestName = "Provider clears previous map bundles when switching to a map without texts")]
		public void ProviderResetClearsPreviousMapBundles()
		{
			var manifest = CreateManifest(withGerman: false);
			var fileSystem = new FakeFileSystem(new Dictionary<string, string>
			{
				["common.ftl"] = "hello = Hello\n",
				["map.ftl"] = "objective = Objective EN\n",
				["map.de.ftl"] = "objective = Ziel DE\n",
			});

			var sourceDefinitions = MiniYaml.FromString("FluentMessages: map.ftl\n", "test.yaml").First(n => n.Key == "FluentMessages").Value;
			var translationDefinitions = MiniYaml.FromString("FluentTranslations:\n\tde: map.de.ftl\n", "test.yaml").First(n => n.Key == "FluentTranslations").Value;

			FluentProvider.Initialize(manifest, fileSystem, sourceDefinitions, translationDefinitions, "de");
			Assert.That(FluentProvider.GetMessage("objective"), Is.EqualTo("Ziel DE"));

			// Switching to a map without any fluent definitions must not leak the previous map's texts.
			FluentProvider.Initialize(manifest, fileSystem, null, null, "de");
			Assert.That(FluentProvider.TryGetMessage("objective", out _), Is.False);
			Assert.That(FluentProvider.GetMessage("objective"), Is.EqualTo("objective"));
		}

		[TestCase(TestName = "Map chain preserves embedded base64 fluent messages")]
		public void MapChainEmbeddedMessages()
		{
			var manifest = CreateManifest(withGerman: false);
			var fileSystem = new FakeFileSystem([]);
			var base64 = Convert.ToBase64String(Encoding.UTF8.GetBytes("embedded-key = Embedded EN\n"));
			var sourceDefinitions = MiniYaml.FromString($"FluentMessages:\n\tbase64: {base64}\n", "test.yaml").First(n => n.Key == "FluentMessages").Value;

			var chain = FluentProvider.CreateMapBundleChain(manifest, fileSystem, sourceDefinitions, null, "de");
			Assert.That(chain.GetMessage("embedded-key"), Is.EqualTo("Embedded EN"));
		}

		static Manifest CreateManifest(bool withGerman)
		{
			var yaml = "Metadata:\n\tTitle: test-title\n" +
				"FileSystem:\n\t:\n" +
				"LoadScreen:\n\tType: TestLoadScreen\n" +
				"FluentMessages:\n\tcommon.ftl\n" +
				(withGerman
					? "FluentTranslations:\n\tde:\n\t\tName: Deutsch\n\t\tFiles:\n\t\t\tde.ftl\n"
					: "");
			return new Manifest("test-mod", new FakePackage(yaml));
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

		sealed class FakePackage : IReadOnlyPackage
		{
			readonly string modYaml;

			public FakePackage(string modYaml)
			{
				this.modYaml = modYaml;
			}

			public string Name => "test-mod";

			public IEnumerable<string> Contents => ["mod.yaml"];

			public Stream GetStream(string filename)
			{
				return filename == "mod.yaml" ? new MemoryStream(Encoding.UTF8.GetBytes(modYaml)) : null;
			}

			public bool Contains(string filename)
			{
				return filename == "mod.yaml";
			}

			public IReadOnlyPackage OpenPackage(string filename, global::OpenRA.FileSystem.FileSystem context)
			{
				return null;
			}

			public void Dispose() { }
		}
	}
}
