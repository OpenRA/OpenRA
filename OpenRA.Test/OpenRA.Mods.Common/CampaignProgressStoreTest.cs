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
using NUnit.Framework;
using OpenRA.Mods.Common.Campaigns;
using OpenRA.Mods.Common.Scripting.Global;

namespace OpenRA.Test
{
	[TestFixture]
	sealed class CampaignProgressStoreTest
	{
		string directory;
		CampaignProgressStore store;

		[SetUp]
		public void SetUp()
		{
			// The store logs unreadable files to the "debug" channel, which the game registers
			// at startup; register a discarding one here so tests do not crash the host.
			Log.AddChannel("debug", null);

			directory = Path.Combine(Path.GetTempPath(), "OpenRA-CampaignProgressStoreTest-" + Guid.NewGuid().ToString("N"));
			Directory.CreateDirectory(directory);
			store = new CampaignProgressStore(directory);
		}

		[TearDown]
		public void TearDown()
		{
			if (Directory.Exists(directory))
				Directory.Delete(directory, true);
		}

		string PathFor(string campaignId)
		{
			return Path.Combine(directory, campaignId + ".yaml");
		}

		[TestCase(TestName = "Reading a campaign with no saved file returns an empty record")]
		public void ReadCampaign_MissingFile_ReturnsEmptyDictionary()
		{
			Assert.That(store.ReadCampaign("gdi"), Is.Empty);
		}

		[TestCase(TestName = "Reading a mission with no saved file returns an empty record")]
		public void ReadMission_MissingFile_ReturnsEmptyDictionary()
		{
			Assert.That(store.ReadMission("gdi", "gdi01"), Is.Empty);
		}

		[TestCase(TestName = "Reading all missions with no saved file returns an empty record")]
		public void ReadAllMissions_MissingFile_ReturnsEmptyDictionary()
		{
			Assert.That(store.ReadAllMissions("gdi"), Is.Empty);
		}

		[TestCase(TestName = "A written campaign record round-trips and is replaced wholesale")]
		public void WriteAndReadCampaign_RoundTripsKeyValuePairs()
		{
			var record = new Dictionary<string, string>
			{
				["completed"] = "true",
				["difficulty"] = "hard"
			};

			store.WriteCampaign("gdi", record);
			Assert.That(store.ReadCampaign("gdi"), Is.EqualTo(record));

			var replacement = new Dictionary<string, string> { ["difficulty"] = "easy" };
			store.WriteCampaign("gdi", replacement);
			Assert.That(store.ReadCampaign("gdi"), Is.EqualTo(replacement));
		}

		[TestCase(TestName = "Writing missions preserves the campaign record and other missions")]
		public void WriteAndReadMission_PreservesCampaignAndOtherMissions()
		{
			var campaign = new Dictionary<string, string> { ["unlocked"] = "gdi02" };
			var gdi01 = new Dictionary<string, string> { ["completed"] = "true" };
			var gdi02 = new Dictionary<string, string> { ["attempts"] = "2" };

			store.WriteCampaign("gdi", campaign);
			store.WriteMission("gdi", "gdi01", gdi01);
			store.WriteMission("gdi", "gdi02", gdi02);

			var updatedGdi01 = new Dictionary<string, string> { ["completed"] = "true", ["difficulty"] = "normal" };
			store.WriteMission("gdi", "gdi01", updatedGdi01);

			Assert.That(store.ReadCampaign("gdi"), Is.EqualTo(campaign));
			Assert.That(store.ReadMission("gdi", "gdi01"), Is.EqualTo(updatedGdi01));
			Assert.That(store.ReadMission("gdi", "gdi02"), Is.EqualTo(gdi02));

			var allMissions = store.ReadAllMissions("gdi");
			Assert.That(allMissions, Has.Count.EqualTo(2));
			Assert.That(allMissions["gdi01"], Is.EqualTo(updatedGdi01));
			Assert.That(allMissions["gdi02"], Is.EqualTo(gdi02));
		}

		[TestCase(TestName = "A value containing a hash round-trips intact")]
		public void WriteAndRead_ValueContainingHash_RoundTripsIntact()
		{
			var campaign = new Dictionary<string, string> { ["title"] = "Mission #1 - GDI" };
			var mission = new Dictionary<string, string> { ["note"] = "Skirmish #7: a:b" };

			store.WriteCampaign("gdi", campaign);
			store.WriteMission("gdi", "gdi01", mission);

			Assert.That(store.ReadCampaign("gdi"), Is.EqualTo(campaign));
			Assert.That(store.ReadMission("gdi", "gdi01"), Is.EqualTo(mission));

			// MiniYaml escapes the hash on disk, which is what stops it starting a comment on the next read.
			Assert.That(File.ReadAllText(PathFor("gdi")), Does.Contain("\\#"));
		}

		[TestCase(TestName = "Only safe single-segment ids are accepted")]
		public void IsValidId_AcceptsValidAndRejectsInvalidIds()
		{
			foreach (var id in new[] { "gdi", "td-1", "a_b.1" })
				Assert.That(CampaignProgressStore.IsValidId(id), Is.True, id);

			foreach (var id in new[] { "", "../x", "-abc", "a/b", "a b" })
				Assert.That(CampaignProgressStore.IsValidId(id), Is.False, id);
		}

		[TestCase(TestName = "Reading or writing a mission with an invalid id throws")]
		public void ReadAndWriteMission_InvalidMissionId_Throws()
		{
			var record = new Dictionary<string, string> { ["completed"] = "true" };

			Assert.That(() => store.ReadMission("gdi", "../x"), Throws.TypeOf<ArgumentException>());
			Assert.That(() => store.WriteMission("gdi", "-gdi01", record), Throws.TypeOf<ArgumentException>());
		}

		[TestCase(TestName = "Keys and values that would corrupt the MiniYAML file are rejected")]
		public void InvalidKeyAndValueReason_RejectsCorruptingCharacters()
		{
			foreach (var key in new[] { "", "a:b", "a#b", "a\nb", "a\rb", "a\tb", " a", "a " })
				Assert.That(CampaignProgressStore.InvalidKeyReason(key), Is.Not.Null, key);

			foreach (var key in new[] { "completed", "timeInTicks" })
				Assert.That(CampaignProgressStore.InvalidKeyReason(key), Is.Null, key);

			foreach (var value in new[] { "a\nb", "a\rb", "a\tb", " a", "a " })
				Assert.That(CampaignProgressStore.InvalidValueReason(value), Is.Not.Null, value);

			Assert.That(CampaignProgressStore.InvalidValueReason("a\tb"),
				Is.EqualTo("it contains a tab or line break"));

			// Empty values are allowed, a colon is harmless in a value, and a hash round-trips
			// intact because MiniYaml escapes it on disk (see WriteAndRead_ValueContainingHash).
			foreach (var value in new[] { "", "true", "a:b", "Mission #1" })
				Assert.That(CampaignProgressStore.InvalidValueReason(value), Is.Null, value);
		}

		[TestCase(TestName = "Writing over an unreadable file moves it aside and writes a fresh one")]
		public void WriteOnCorruptFile_MovesUnreadableFileToInvalidAndWritesFreshFile()
		{
			// A level jump of more than one makes MiniYaml.FromFile throw.
			const string Corrupt = "Campaign:\n\t\t\tcompleted: true\n";
			File.WriteAllText(PathFor("gdi"), Corrupt);

			var record = new Dictionary<string, string> { ["completed"] = "true" };
			store.WriteCampaign("gdi", record);

			Assert.That(File.Exists(PathFor("gdi") + ".invalid"), Is.True);
			Assert.That(File.ReadAllText(PathFor("gdi") + ".invalid"), Is.EqualTo(Corrupt));
			Assert.That(store.ReadCampaign("gdi"), Is.EqualTo(record));
		}

		[TestCase(TestName = "Different campaigns are stored in separate files")]
		public void CrossCampaignIsolation_WritesToSeparateFiles()
		{
			var gdi = new Dictionary<string, string> { ["completed"] = "true" };
			var nod = new Dictionary<string, string> { ["completed"] = "false" };

			store.WriteCampaign("gdi", gdi);
			store.WriteCampaign("nod", nod);
			store.WriteMission("nod", "nod01", nod);

			Assert.That(File.Exists(PathFor("gdi")), Is.True);
			Assert.That(File.Exists(PathFor("nod")), Is.True);
			Assert.That(store.ReadCampaign("gdi"), Is.EqualTo(gdi));
			Assert.That(store.ReadCampaign("nod"), Is.EqualTo(nod));

			store.WriteCampaign("gdi", nod);
			Assert.That(store.ReadCampaign("nod"), Is.EqualTo(nod));
		}

		[TestCase(TestName = "Writes are skipped for replays and save loads, but not for live play")]
		public void ShouldSkipWrite_SkipsReplaysAndSaveLoadsOnly()
		{
			Assert.That(CampaignGlobal.ShouldSkipWrite(isReplay: true, isLoadingGameSave: false), Is.True);
			Assert.That(CampaignGlobal.ShouldSkipWrite(isReplay: false, isLoadingGameSave: true), Is.True);
			Assert.That(CampaignGlobal.ShouldSkipWrite(isReplay: true, isLoadingGameSave: true), Is.True);
			Assert.That(CampaignGlobal.ShouldSkipWrite(isReplay: false, isLoadingGameSave: false), Is.False);
		}

		[TestCase(TestName = "A store on an isolated directory writes only inside that directory")]
		public void IsolatedStore_WritesOnlyToItsOwnDirectory()
		{
			// Every test in this fixture uses an isolated temp directory, as headless runs do,
			// so the real user support directory is never touched here.
			var record = new Dictionary<string, string> { ["completed"] = "true" };
			store.WriteMission("gdi", "gdi01", record);

			Assert.That(File.Exists(PathFor("gdi")), Is.True);
			Assert.That(store.ReadAllMissions("gdi")["gdi01"], Is.EqualTo(record));
		}

		[TestCase(TestName = "Oversized ids, keys, values and records are rejected")]
		public void Limits_RejectOversizedInputs()
		{
			Assert.That(CampaignProgressStore.IsValidId(new string('a', CampaignProgressStore.MaxIdLength)), Is.True);
			Assert.That(CampaignProgressStore.IsValidId(new string('a', CampaignProgressStore.MaxIdLength + 1)), Is.False);

			Assert.That(CampaignProgressStore.InvalidKeyReason(new string('k', CampaignProgressStore.MaxKeyLength)), Is.Null);
			Assert.That(CampaignProgressStore.InvalidKeyReason(new string('k', CampaignProgressStore.MaxKeyLength + 1)), Is.Not.Null);

			Assert.That(CampaignProgressStore.InvalidValueReason(new string('v', CampaignProgressStore.MaxValueLength)), Is.Null);
			Assert.That(CampaignProgressStore.InvalidValueReason(new string('v', CampaignProgressStore.MaxValueLength + 1)), Is.Not.Null);

			var oversized = new Dictionary<string, string>();
			for (var i = 0; i <= CampaignProgressStore.MaxEntriesPerRecord; i++)
				oversized[$"k{i}"] = "v";

			Assert.Throws<ArgumentException>(() => store.WriteCampaign("gdi", oversized));
			Assert.Throws<ArgumentException>(() => store.WriteMission("gdi", "gdi01", oversized));
		}

		[TestCase(TestName = "New campaign files stop being created once the per-mod file cap is reached")]
		public void Limits_CapsCampaignFilesPerMod()
		{
			var record = new Dictionary<string, string> { ["completed"] = "true" };
			for (var i = 0; i < CampaignProgressStore.MaxCampaignFilesPerMod; i++)
				store.WriteCampaign($"camp{i}", record);

			// Creating an additional file is refused, while updating an existing file still works.
			store.WriteCampaign("overflow", record);
			Assert.That(File.Exists(PathFor("overflow")), Is.False);

			store.WriteCampaign("camp0", new Dictionary<string, string> { ["completed"] = "updated" });
			Assert.That(store.ReadCampaign("camp0")["completed"], Is.EqualTo("updated"));
		}
	}
}
