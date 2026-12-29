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
using Eluant;
using NUnit.Framework;
using OpenRA.Mods.Common.Campaigns;
using OpenRA.Scripting;

namespace OpenRA.Test
{
	/// <summary>
	/// Runs <c>RecordMissionOutcome</c> from mods/common/scripts/utils.lua in a real
	/// Eluant LuaRuntime with minimal in-memory stubs for the globals it reads
	/// (Map.MissionId, DateTime.GameTime, Difficulty), except Campaign, which is
	/// backed by a real CampaignProgressStore in an isolated temp directory.
	/// </summary>
	[TestFixture]
	sealed class RecordMissionOutcomeTest
	{
		const string CampaignId = "progress";
		const string MissionId = "gdi01";

		string directory;
		CampaignProgressStore store;
		LuaRuntime runtime;

		[SetUp]
		public void SetUp()
		{
			// The store logs to the "debug" channel, which the game registers at startup.
			Log.AddChannel("debug", null);

			directory = Path.Combine(Path.GetTempPath(), "OpenRA-RecordMissionOutcomeTest-" + Guid.NewGuid().ToString("N"));
			Directory.CreateDirectory(directory);
			store = new CampaignProgressStore(directory);

			runtime = new LuaRuntime();

			var mapTable = runtime.CreateTable();
			using (LuaValue key = "MissionId", value = MissionId)
				mapTable.Add(key, value);
			runtime.Globals["Map"] = mapTable;

			var dateTimeTable = runtime.CreateTable();
			using (LuaValue key = "GameTime", value = 0)
				dateTimeTable.Add(key, value);
			runtime.Globals["DateTime"] = dateTimeTable;

			var campaignTable = runtime.CreateTable();
			using (var read = runtime.CreateFunctionFromDelegate(ReadMissionStub))
			using (LuaValue key = "ReadMissionData")
				campaignTable.Add(key, read);
			using (var write = runtime.CreateFunctionFromDelegate(WriteMissionStub))
			using (LuaValue key = "WriteMissionData")
				campaignTable.Add(key, write);
			runtime.Globals["Campaign"] = campaignTable;

			runtime.DoBuffer(File.ReadAllText(FindUtilsLua()), "utils.lua").Dispose();
		}

		[TearDown]
		public void TearDown()
		{
			runtime.Dispose();
			if (Directory.Exists(directory))
				Directory.Delete(directory, true);
		}

		LuaTable ReadMissionStub(string campaignId, string missionId)
		{
			var table = runtime.CreateTable();
			foreach (var kv in store.ReadMission(campaignId, missionId))
				using (LuaValue key = kv.Key, value = kv.Value)
					table.Add(key, value);

			return table;
		}

		void WriteMissionStub(string campaignId, string missionId, LuaTable dataTable)
		{
			var record = new Dictionary<string, string>();
			foreach (var kv in dataTable)
			{
				using (kv.Key)
				using (kv.Value)
				{
					if (!kv.Key.TryGetClrValue<string>(out var key) || !kv.Value.TryGetClrValue<string>(out var value))
						throw new InvalidOperationException("RecordMissionOutcomeTest stub only supports string keys and values.");
					record[key] = value;
				}
			}

			store.WriteMission(campaignId, missionId, record);
		}

		void Play(bool won, string difficulty, int ticks)
		{
			// Reload utils.lua for each mission run to mirror a fresh mission ScriptContext.
			runtime.DoBuffer(File.ReadAllText(FindUtilsLua()), "utils.lua").Dispose();
			var difficultyLua = difficulty == null ? "nil" : $"'{difficulty}'";
			var code = $"DateTime.GameTime = {ticks}; Difficulty = {difficultyLua}; RecordMissionOutcome({(won ? "true" : "false")})";
			runtime.DoBuffer(code, "RecordMissionOutcomeTest").Dispose();
		}

		Dictionary<string, string> ReadRecord()
		{
			return store.ReadMission(CampaignId, MissionId);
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

		[TestCase(TestName = "A first lost attempt counts one attempt and no victory")]
		public void FirstAttemptLost_CountsAttemptOnly()
		{
			Play(won: false, difficulty: null, ticks: 12345);

			var record = ReadRecord();
			Assert.That(record["attempts"], Is.EqualTo("1"));
			Assert.That(record, Does.Not.ContainKey("completed"));
			Assert.That(record, Does.Not.ContainKey("victories"));
			Assert.That(record, Does.Not.ContainKey("highestDifficulty"));
			Assert.That(record.Keys.Any(k => k.StartsWith("bestTime.", StringComparison.Ordinal)), Is.False);
		}

		[TestCase(TestName = "Wins keep per-difficulty best times separate and only improvements overwrite them")]
		public void Wins_TrackPerDifficultyBestTimesAndHighestDifficulty()
		{
			Play(won: true, difficulty: "easy", ticks: 18850);
			var record = ReadRecord();
			Assert.That(record["completed"], Is.EqualTo("true"));
			Assert.That(record["attempts"], Is.EqualTo("1"));
			Assert.That(record["victories"], Is.EqualTo("1"));
			Assert.That(record["highestDifficulty"], Is.EqualTo("easy"));
			Assert.That(record["bestTime.easy"], Is.EqualTo("18850"));

			Play(won: true, difficulty: "normal", ticks: 27525);
			record = ReadRecord();
			Assert.That(record["attempts"], Is.EqualTo("2"));
			Assert.That(record["victories"], Is.EqualTo("2"));
			Assert.That(record["highestDifficulty"], Is.EqualTo("normal"));
			Assert.That(record["bestTime.normal"], Is.EqualTo("27525"));
			Assert.That(record["bestTime.easy"], Is.EqualTo("18850"));

			// A slower win on hard still promotes highestDifficulty without mixing in the easy best time.
			Play(won: true, difficulty: "hard", ticks: 40050);
			record = ReadRecord();
			Assert.That(record["attempts"], Is.EqualTo("3"));
			Assert.That(record["victories"], Is.EqualTo("3"));
			Assert.That(record["highestDifficulty"], Is.EqualTo("hard"));
			Assert.That(record["bestTime.hard"], Is.EqualTo("40050"));
			Assert.That(record["bestTime.easy"], Is.EqualTo("18850"));
			Assert.That(record["bestTime.normal"], Is.EqualTo("27525"));

			// A slower hard win does not overwrite the hard best time.
			Play(won: true, difficulty: "hard", ticks: 50000);
			record = ReadRecord();
			Assert.That(record["attempts"], Is.EqualTo("4"));
			Assert.That(record["victories"], Is.EqualTo("4"));
			Assert.That(record["bestTime.hard"], Is.EqualTo("40050"));

			// A faster hard win improves only the hard best time.
			Play(won: true, difficulty: "hard", ticks: 39000);
			record = ReadRecord();
			Assert.That(record["attempts"], Is.EqualTo("5"));
			Assert.That(record["victories"], Is.EqualTo("5"));
			Assert.That(record["bestTime.hard"], Is.EqualTo("39000"));
			Assert.That(record["bestTime.easy"], Is.EqualTo("18850"));

			// A faster easy win improves only the easy best time and does not demote highestDifficulty.
			Play(won: true, difficulty: "easy", ticks: 18000);
			record = ReadRecord();
			Assert.That(record["completed"], Is.EqualTo("true"));
			Assert.That(record["attempts"], Is.EqualTo("6"));
			Assert.That(record["victories"], Is.EqualTo("6"));
			Assert.That(record["highestDifficulty"], Is.EqualTo("hard"));
			Assert.That(record["bestTime.easy"], Is.EqualTo("18000"));
			Assert.That(record["bestTime.normal"], Is.EqualTo("27525"));
			Assert.That(record["bestTime.hard"], Is.EqualTo("39000"));
		}

		[TestCase(TestName = "A later loss after a win only increments attempts")]
		public void LossAfterWin_PreservesVictoryRecord()
		{
			Play(won: true, difficulty: "normal", ticks: 27525);
			var beforeLoss = ReadRecord();

			Play(won: false, difficulty: null, ticks: 99999);
			var afterLoss = ReadRecord();

			var expected = new Dictionary<string, string>(beforeLoss) { ["attempts"] = "2" };
			Assert.That(afterLoss, Is.EqualTo(expected));
			Assert.That(afterLoss["completed"], Is.EqualTo("true"));
			Assert.That(afterLoss["victories"], Is.EqualTo("1"));
			Assert.That(afterLoss["highestDifficulty"], Is.EqualTo("normal"));
			Assert.That(afterLoss["bestTime.normal"], Is.EqualTo("27525"));
		}

		[TestCase(TestName = "Mission-specific free keys survive wins and losses unchanged")]
		public void FreeKeys_ArePreservedUnchanged()
		{
			var freeKeys = new Dictionary<string, string>
			{
				["objective.bridgeDestroyed"] = "true",
				["objective.civiliansRescued"] = "true",
				["objective.enemyRadarCaptured"] = "false",
				["score"] = "4200"
			};
			store.WriteMission(CampaignId, MissionId, freeKeys);

			Play(won: true, difficulty: "easy", ticks: 18850);
			var record = ReadRecord();
			foreach (var kv in freeKeys)
				Assert.That(record[kv.Key], Is.EqualTo(kv.Value), kv.Key);
			Assert.That(record["completed"], Is.EqualTo("true"));
			Assert.That(record["victories"], Is.EqualTo("1"));

			Play(won: false, difficulty: null, ticks: 99999);
			record = ReadRecord();
			foreach (var kv in freeKeys)
				Assert.That(record[kv.Key], Is.EqualTo(kv.Value), kv.Key);
			Assert.That(record["attempts"], Is.EqualTo("2"));
			Assert.That(record["victories"], Is.EqualTo("1"));
		}

		[TestCase(TestName = "Repeated outcome callbacks within the same mission run only count once")]
		public void RepeatedCallsInSameRun_CountOnlyOnce()
		{
			runtime.DoBuffer(File.ReadAllText(FindUtilsLua()), "utils.lua").Dispose();
			runtime.DoBuffer("DateTime.GameTime = 500; Difficulty = 'normal'; " +
				"RecordMissionOutcome(false); RecordMissionOutcome(false); RecordMissionOutcome(false)", "RecordMissionOutcomeTest").Dispose();

			var record = ReadRecord();
			Assert.That(record["attempts"], Is.EqualTo("1"));
		}
	}
}
