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
using Eluant;
using NUnit.Framework;
using OpenRA.Mods.Common.Campaigns;
using OpenRA.Mods.Common.Scripting.Global;
using OpenRA.Network;
using OpenRA.Scripting;

namespace OpenRA.Test
{
	/// <summary>
	/// Exercises the reference branched GDI campaign graph (mods/cnc/scripts/campaign-gdi.lua)
	/// in a real Eluant LuaRuntime. The Campaign global is stubbed with delegates backed by a
	/// real <see cref="CampaignProgressStore"/> in an isolated temp directory, and CampaignUI
	/// is stubbed to capture what StartCampaign hands to the selection screen, so the tests
	/// assert the exact entries the engine bridge would receive.
	/// </summary>
	[TestFixture]
	sealed class CampaignProgressionGraphTest
	{
		const string CampaignId = "gdi";

		string directory;
		CampaignProgressStore store;
		LuaRuntime runtime;

		sealed class TestEntry
		{
			public string MissionId;
			public bool Available;
			public bool Bonus;
			public bool Visible;
			public readonly Dictionary<string, string> Metadata = [];
		}

		[SetUp]
		public void SetUp()
		{
			// The store logs to the "debug" channel, which the game registers at startup.
			Log.AddChannel("debug", null);

			directory = Path.Combine(Path.GetTempPath(), "OpenRA-CampaignProgressionGraphTest-" + Guid.NewGuid().ToString("N"));
			Directory.CreateDirectory(directory);
			store = new CampaignProgressStore(directory);

			CreateRuntime(store);
		}

		[TearDown]
		public void TearDown()
		{
			runtime.Dispose();
			if (Directory.Exists(directory))
				Directory.Delete(directory, true);
		}

		void CreateRuntime(CampaignProgressStore backingStore)
		{
			runtime = new LuaRuntime();

			var campaignTable = runtime.CreateTable();
			using (var read = runtime.CreateFunctionFromDelegate((string campaign, string mission) => ReadMissionStub(backingStore, campaign, mission)))
			using (LuaValue key = "ReadMissionData")
				campaignTable.Add(key, read);
			using (var write = runtime.CreateFunctionFromDelegate(
				(string campaign, string mission, LuaTable data) => WriteMissionStub(backingStore, campaign, mission, data)))
			using (LuaValue key = "WriteMissionData")
				campaignTable.Add(key, write);
			runtime.Globals["Campaign"] = campaignTable;

			var mapTable = runtime.CreateTable();
			using (LuaValue key = "MissionId", value = "gdi01")
				mapTable.Add(key, value);
			using (LuaValue key = "CampaignId", value = "gdi")
				mapTable.Add(key, value);
			runtime.Globals["Map"] = mapTable;

			var dateTimeTable = runtime.CreateTable();
			using (LuaValue key = "GameTime", value = 0)
				dateTimeTable.Add(key, value);
			runtime.Globals["DateTime"] = dateTimeTable;

			runtime.DoString(
				"CampaignUI = { OpenMissionSelect = function(campaignId, entries, campaignCompleted)\n" +
				"\tCapturedCampaignId = campaignId\n" +
				"\tCapturedEntries = entries\n" +
				"\tCapturedCompleted = campaignCompleted\n" +
				"\treturn true\n" +
				"end }\n").Dispose();

			runtime.DoBuffer(File.ReadAllText(FindUtilsLua()), "utils.lua").Dispose();
			runtime.DoBuffer(File.ReadAllText(FindCampaignGraphLua()), "campaign-gdi.lua").Dispose();
		}

		LuaTable ReadMissionStub(CampaignProgressStore backingStore, string campaignId, string missionId)
		{
			var table = runtime.CreateTable();
			foreach (var kv in backingStore.ReadMission(campaignId, missionId))
				using (LuaValue key = kv.Key, value = kv.Value)
					table.Add(key, value);

			return table;
		}

		static void WriteMissionStub(CampaignProgressStore backingStore, string campaignId, string missionId, LuaTable dataTable)
		{
			var record = new Dictionary<string, string>();
			foreach (var kv in dataTable)
			{
				using (kv.Key)
				using (kv.Value)
				{
					if (!kv.Key.TryGetClrValue<string>(out var key) || !kv.Value.TryGetClrValue<string>(out var value))
						throw new InvalidOperationException("CampaignProgressionGraphTest stub only supports string keys and values.");
					record[key] = value;
				}
			}

			backingStore.WriteMission(campaignId, missionId, record);
		}

		static string FindUtilsLua()
		{
			foreach (var start in new[] { Directory.GetCurrentDirectory(), AppContext.BaseDirectory })
			{
				for (var dir = new DirectoryInfo(start); dir != null; dir = dir.Parent)
				{
					var candidate = Path.Combine(dir.FullName, "mods", "common", "scripts", "utils.lua");
					if (File.Exists(candidate))
						return candidate;
				}
			}

			Assert.Fail("Could not locate mods/common/scripts/utils.lua from the test working or output directory.");
			return null;
		}

		static string FindCampaignGraphLua()
		{
			foreach (var start in new[] { Directory.GetCurrentDirectory(), AppContext.BaseDirectory })
			{
				for (var dir = new DirectoryInfo(start); dir != null; dir = dir.Parent)
				{
					var candidate = Path.Combine(dir.FullName, "mods", "cnc", "scripts", "campaign-gdi.lua");
					if (File.Exists(candidate))
						return candidate;
				}
			}

			Assert.Fail("Could not locate mods/cnc/scripts/campaign-gdi.lua from the test working or output directory.");
			return null;
		}

		void WriteProgress(string missionId, bool completed, Dictionary<string, string> extra = null)
		{
			var record = new Dictionary<string, string> { ["attempts"] = "1" };
			if (completed)
				record["completed"] = "true";
			if (extra != null)
				foreach (var kv in extra)
					record[kv.Key] = kv.Value;

			store.WriteMission(CampaignId, missionId, record);
		}

		List<TestEntry> ReadCapturedEntries()
		{
			var byIndex = new SortedDictionary<int, TestEntry>();
			using (var table = (LuaTable)runtime.Globals["CapturedEntries"])
			{
				foreach (var kv in table)
				{
					using (kv.Key)
					using (kv.Value)
					{
						if (kv.Key is not LuaNumber number || kv.Value is not LuaTable entryTable)
							continue;

						var entry = new TestEntry();
						foreach (var field in entryTable)
						{
							using (field.Key)
							using (field.Value)
							{
								if (!field.Key.TryGetClrValue<string>(out var name))
									continue;

								if (name == "missionId" && field.Value.TryGetClrValue<string>(out var id))
									entry.MissionId = id;
								else if (name == "available" && field.Value.TryGetClrValue<bool>(out var available))
									entry.Available = available;
								else if (name == "bonus" && field.Value.TryGetClrValue<bool>(out var bonus))
									entry.Bonus = bonus;
								else if (name == "visible" && field.Value.TryGetClrValue<bool>(out var visible))
									entry.Visible = visible;
								else if (name == "metadata" && field.Value is LuaTable metadataTable)
								{
									foreach (var meta in metadataTable)
									{
										using (meta.Key)
										using (meta.Value)
										{
											if (meta.Key.TryGetClrValue<string>(out var metaKey)
												&& meta.Value.TryGetClrValue<string>(out var metaValue))
												entry.Metadata[metaKey] = metaValue;
										}
									}
								}
							}
						}

						byIndex[(int)number.Value] = entry;
					}
				}
			}

			return byIndex.Values.ToList();
		}

		bool ReadCapturedCompleted()
		{
			using var completed = runtime.Globals["CapturedCompleted"];
			return completed.ToBoolean();
		}

		(List<TestEntry> Entries, bool CampaignCompleted) ComputeEntries()
		{
			runtime.DoString($"CapturedEntries, CapturedCompleted = ComputeCampaignEntries('{CampaignId}')").Dispose();
			return (ReadCapturedEntries(), ReadCapturedCompleted());
		}

		static TestEntry Entry(List<TestEntry> entries, string missionId)
		{
			return entries.First(e => e.MissionId == missionId);
		}

		static string Canonical(List<TestEntry> entries, bool campaignCompleted)
		{
			var builder = new StringBuilder();
			builder.Append("completed=").Append(campaignCompleted);
			foreach (var entry in entries)
			{
				builder.Append('|').Append(entry.MissionId)
					.Append(":available=").Append(entry.Available)
					.Append(":visible=").Append(entry.Visible)
					.Append(":bonus=").Append(entry.Bonus);
				foreach (var kv in entry.Metadata.OrderBy(k => k.Key))
					builder.Append(':').Append(kv.Key).Append('=').Append(kv.Value);
			}

			return builder.ToString();
		}

		[Test]
		public void NewCampaign_OnlyFirstMissionAvailable()
		{
			// Through the shellmap entry point, exactly as the campaign browser invokes it.
			runtime.DoString($"CapturedOk = StartCampaign('{CampaignId}')").Dispose();
			using (var ok = runtime.Globals["CapturedOk"])
				Assert.That(ok.ToBoolean(), Is.True);
			using (var captured = runtime.Globals["CapturedCampaignId"])
				Assert.That(captured.ToString(), Is.EqualTo(CampaignId));

			var entries = ReadCapturedEntries();
			Assert.That(entries.Select(e => e.MissionId),
				Is.EqualTo(new[] { "gdi01", "gdi02", "gdi03", "gdi04a", "gdi04b", "gdi04c", "gdi05a", "funpark01" }));

			var first = Entry(entries, "gdi01");
			Assert.That(first.Available, Is.True, "gdi01 must be available without any progress.");
			Assert.That(first.Visible, Is.True);
			Assert.That(first.Bonus, Is.False);

			foreach (var missionId in new[] { "gdi02", "gdi03", "gdi04a", "gdi04b", "gdi04c", "gdi05a" })
			{
				Assert.That(Entry(entries, missionId).Available, Is.False, $"{missionId} must start locked.");
				Assert.That(Entry(entries, missionId).Visible, Is.False, $"{missionId} must start hidden.");
			}

			var bonus = Entry(entries, "funpark01");
			Assert.That(bonus.Available, Is.False);
			Assert.That(bonus.Visible, Is.False);
			Assert.That(bonus.Bonus, Is.True, "funpark01 must be flagged as a bonus mission.");

			Assert.That(ReadCapturedCompleted(), Is.False, "A fresh campaign cannot be completed.");
		}

		[Test]
		public void FirstMissionWon_UnlocksNextMission()
		{
			WriteProgress("gdi01", completed: true);

			var (entries, campaignCompleted) = ComputeEntries();
			Assert.That(Entry(entries, "gdi02").Available, Is.True);
			Assert.That(Entry(entries, "gdi02").Visible, Is.True);
			Assert.That(Entry(entries, "gdi03").Available, Is.False);
			Assert.That(Entry(entries, "gdi03").Visible, Is.False);
			Assert.That(campaignCompleted, Is.False);
		}

		[Test]
		public void ThirdMissionWon_AllAlternativePathsAvailable()
		{
			WriteProgress("gdi01", completed: true);
			WriteProgress("gdi02", completed: true);
			WriteProgress("gdi03", completed: true);

			var (entries, _) = ComputeEntries();
			foreach (var (missionId, branch) in new[] { ("gdi04a", "a"), ("gdi04b", "b"), ("gdi04c", "c") })
			{
				var entry = Entry(entries, missionId);
				Assert.That(entry.Available, Is.True, $"{missionId} must be available after gdi03.");
				Assert.That(entry.Visible, Is.True);
				Assert.That(entry.Metadata["branch"], Is.EqualTo(branch), $"{missionId} must carry its branch metadata.");
			}

			Assert.That(Entry(entries, "gdi05a").Available, Is.False, "gdi05a must wait for one of the alternative missions.");
			Assert.That(Entry(entries, "gdi05a").Visible, Is.False);
		}

		[Test]
		public void Merge_AnyAlternativeWinUnlocksFinalMission()
		{
			WriteProgress("gdi01", completed: true);
			WriteProgress("gdi02", completed: true);
			WriteProgress("gdi03", completed: true);
			WriteProgress("gdi04b", completed: true);

			var (entries, _) = ComputeEntries();
			Assert.That(Entry(entries, "gdi05a").Available, Is.True, "Winning any single gdi04 branch must unlock gdi05a.");
			Assert.That(Entry(entries, "gdi05a").Visible, Is.True);
			Assert.That(Entry(entries, "gdi04a").Available, Is.True, "Unplayed alternatives stay available in parallel.");
			Assert.That(Entry(entries, "gdi04c").Available, Is.True);
		}

		[Test]
		public void BonusMission_DependsOnSecondaryObjective()
		{
			WriteProgress("gdi01", completed: true);
			WriteProgress("gdi02", completed: true);

			var (entries, _) = ComputeEntries();
			var bonus = Entry(entries, "funpark01");
			Assert.That(bonus.Visible, Is.False, "Without the secondary objective the secret bonus stays hidden.");
			Assert.That(bonus.Available, Is.False, "Without the secondary objective the bonus stays locked.");
			Assert.That(bonus.Bonus, Is.True);

			// Same win, this time with the secondary objective recorded on gdi02.
			WriteProgress("gdi02", completed: true, new Dictionary<string, string> { ["objective.gdi02_beachhead"] = "true" });
			(entries, _) = ComputeEntries();
			bonus = Entry(entries, "funpark01");
			Assert.That(bonus.Visible, Is.True, "The secondary objective must reveal the bonus mission.");
			Assert.That(bonus.Available, Is.True, "The secondary objective must unlock the bonus mission.");
		}

		[Test]
		public void BonusSkipped_MainPathUnaffected()
		{
			WriteProgress("gdi01", completed: true);
			WriteProgress("gdi02", completed: true);

			var (entries, _) = ComputeEntries();
			Assert.That(Entry(entries, "gdi03").Available, Is.True, "The main path must not wait for the bonus mission.");

			WriteProgress("gdi03", completed: true);
			WriteProgress("gdi04a", completed: true);
			(entries, _) = ComputeEntries();
			Assert.That(Entry(entries, "gdi05a").Available, Is.True);
			Assert.That(Entry(entries, "funpark01").Available, Is.False, "The bonus remains unplayed and locked (objective missed).");
		}

		[Test]
		public void CampaignCompleted_DespiteSkippedAlternativesAndBonus()
		{
			WriteProgress("gdi01", completed: true);
			WriteProgress("gdi02", completed: true);
			WriteProgress("gdi03", completed: true);
			WriteProgress("gdi04a", completed: true);
			WriteProgress("gdi05a", completed: true);

			var (entries, campaignCompleted) = ComputeEntries();
			Assert.That(campaignCompleted, Is.True, "Winning the final mission completes the campaign.");

			foreach (var missionId in new[] { "gdi04b", "gdi04c", "funpark01" })
			{
				var record = store.ReadMission(CampaignId, missionId);
				Assert.That(record.TryGetValue("completed", out var completed) && completed == "true", Is.False,
					$"{missionId} was skipped and must not count as completed.");
			}

			// The skipped alternatives stay available for replay; the bonus mission stays
			// locked because its secondary objective was never met in this playthrough.
			Assert.That(Entry(entries, "gdi04b").Available, Is.True);
			Assert.That(Entry(entries, "gdi04c").Available, Is.True);
			Assert.That(Entry(entries, "funpark01").Available, Is.False);
		}

		[Test]
		public void ReentryAfterRestart_IdenticalView()
		{
			WriteProgress("gdi01", completed: true);
			WriteProgress("gdi02", completed: true, new Dictionary<string, string> { ["objective.gdi02_beachhead"] = "true" });
			WriteProgress("gdi03", completed: true);
			WriteProgress("gdi04c", completed: true);

			var (entriesBefore, completedBefore) = ComputeEntries();
			var viewBefore = Canonical(entriesBefore, completedBefore);

			// Simulate a game restart: fresh Lua VM, fresh store instance, same directory.
			runtime.Dispose();
			CreateRuntime(new CampaignProgressStore(directory));

			var (entriesAfter, completedAfter) = ComputeEntries();
			Assert.That(Canonical(entriesAfter, completedAfter), Is.EqualTo(viewBefore),
				"Re-entering the campaign after a restart must reproduce the identical view.");
		}

		[Test]
		public void CampaignWin_RecordsIntoCampaignStoreAndUnlocksNextMission()
		{
			// Simulate finishing gdi01 in a mission started from the campaign browser:
			// Map.CampaignId is "gdi" (see the Map stub in CreateRuntime), so the outcome
			// must be recorded under that id -- which the campaign graph reads -- as well
			// as under the classic progress id.
			runtime.DoString("Difficulty = 'normal'; DateTime.GameTime = 500; RecordMissionOutcome(true)").Dispose();

			var campaignRecord = store.ReadMission(CampaignId, "gdi01");
			Assert.That(campaignRecord["completed"], Is.EqualTo("true"), "Win was not recorded under the campaign id 'gdi'.");
			Assert.That(campaignRecord["attempts"], Is.EqualTo("1"));

			var progressRecord = store.ReadMission("progress", "gdi01");
			Assert.That(progressRecord["completed"], Is.EqualTo("true"), "Win was not recorded under the classic progress id.");

			var (entries, _) = ComputeEntries();
			Assert.That(Entry(entries, "gdi02").Available, Is.True,
				"The campaign win must unlock gdi02 in the campaign graph (gdi.yaml).");
		}

		[Test]
		public void CampaignId_SurvivesGlobalSettingsSerialization()
		{
			// The serialization core used by GameSave: the campaign id rides along in the
			// lobby options and must round-trip, so a loaded campaign save restores it.
			var global = new Session.Global();
			global.LobbyOptions[Session.Global.CampaignIdOptionId] = new Session.LobbyOptionState { Value = CampaignId };

			var restored = Session.Global.Deserialize(global.Serialize().Value);
			Assert.That(restored.OptionOrDefault(Session.Global.CampaignIdOptionId, null), Is.EqualTo(CampaignId));
		}

		[Test]
		public void ClassicMissionStart_HasNoCampaignId()
		{
			// A mission started from the classic mission browser never sets the reserved
			// option, so its lobby settings carry no campaign context and finishing it is
			// a classic completion without campaign continuation.
			var global = new Session.Global();
			Assert.That(global.OptionOrDefault(Session.Global.CampaignIdOptionId, null), Is.Null);
		}

		[Test]
		public void ReplayAndSaveLoad_DoNotRewriteProgress()
		{
			// Replays and restored saves re-run the mission from frame zero; progress
			// writes are skipped there, so they neither change progress nor continue a
			// campaign on their own.
			Assert.That(CampaignGlobal.ShouldSkipWrite(isReplay: true, isLoadingGameSave: false), Is.True);
			Assert.That(CampaignGlobal.ShouldSkipWrite(isReplay: false, isLoadingGameSave: true), Is.True);
			Assert.That(CampaignGlobal.ShouldSkipWrite(isReplay: false, isLoadingGameSave: false), Is.False);
		}
	}
}
