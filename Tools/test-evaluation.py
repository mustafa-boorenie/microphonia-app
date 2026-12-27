import hashlib
import importlib.util
import json
from pathlib import Path
import sqlite3
import tempfile
import unittest
from unittest.mock import patch
import shutil
import subprocess
import sys
import audio_formats


def load(name):
    spec = importlib.util.spec_from_file_location(name,Path(__file__).with_name(name+".py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


class ReferenceTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.path = Path(folder.name) / "ref.json"
        self.tool = load("reference-audio")
        self.db = sqlite3.connect(":memory:")
        self.addCleanup(self.db.close)
        self.db.execute("""CREATE TABLE History(transcriptEntityId TEXT, isArchived INT,
                         audio BLOB, asrText TEXT, formattedText TEXT)""")
        self.played = []

    def insert(self, *rows):
        self.db.executemany("INSERT INTO History VALUES(?,?,?, 'hidden1','hidden2')", rows)

    def collect(self, *answers, limit=20, since=None):
        responses = iter(answers)

        def play(name):
            self.assertEqual(Path(name).stat().st_mode & 0o777, 0o600)
            self.played.append(Path(name).read_bytes())
            return True

        return self.tool.run(self.db, self.path, limit, play, lambda _: next(responses), since=since)

    def test_do_not_save_empty_edited_text_and_stop_when_paused(self):
        self.insert(("first", 0, b"RIFFa"), ("second", 0, b"RIFFb"))
        self.assertFalse(self.collect("hello", r"\n", "/q", limit=2))
        self.assertFalse(self.path.exists())
        self.assertTrue(self.collect("hello", r"Hello.\nWorld.", limit=1))
        self.assertEqual(json.loads(self.path.read_text())["first"]["clean"], "Hello.\nWorld.")

    def test_new_recordings_exclude_known_ids_and_identical_old_audio(self):
        marker = self.path.with_name("before.json")
        self.insert(("private-id", 0, b"RIFFprivate"), ("partial", 0, None))
        self.tool.mark_existing(self.db, marker)
        self.assertEqual(marker.stat().st_mode & 0o777, 0o400)
        self.assertNotIn("private", marker.read_text())
        self.assertNotIn("hidden", marker.read_text())
        with self.assertRaises(FileExistsError):
            self.tool.mark_existing(self.db, marker)
        self.db.execute("UPDATE History SET audio=?", (b"RIFFchanged",))
        self.insert(("another-id", 0, b"RIFFprivate"), ("new", 0, b"RIFFnew"))
        self.assertTrue(self.collect("new words", "New words.", limit=1, since=marker))
        self.assertTrue(self.collect(limit=1, since=marker))
        self.assertEqual(self.played, [b"RIFFnew"])
        self.assertEqual(list(json.loads(self.path.read_text())), ["new"])
        self.path.write_text(json.dumps({"another-id": "words"}))
        with self.assertRaises(ValueError):
            self.collect(limit=1, since=marker)
        self.assertEqual(self.played, [b"RIFFnew"])

    def test_invalid_history_marker_fails_before_playback(self):
        self.insert(("old", 0, b"RIFForiginal"))
        marker = self.path.with_name("before.json")
        for data in (None, {}, {"ids": [], "audio": ["not a digest"]}, {"old": "word"}):
            if data is not None:
                marker.write_text(json.dumps(data))
            with self.assertRaises(ValueError):
                self.collect("old", "Old.", limit=1, since=marker)
            self.assertFalse(self.path.exists())
        self.assertEqual(self.played, [])

    def test_references(self):
        self.insert(("one", 1, b"RIFFarchived"), ("one", 0, b"RIFFa"),
                    ("two", 1, b"RIFFb"), ("three", 0, b"unknown"))
        self.collect("/r", "words", "Words.")
        self.collect()
        self.assertEqual(self.played, [b"RIFFa", b"RIFFa"])
        self.assertEqual(json.loads(self.path.read_text()), {
            "one": {"spoken": "words", "clean": "Words.",
                    "audioSHA256": hashlib.sha256(b"RIFFa").hexdigest()}})
        self.assertEqual(self.path.stat().st_mode & 0o777, 0o600)

    def test_duplicate_ids_rejected_before_playback_even_on_resume(self):
        self.insert(("first", 0, b"RIFFa"), ("private-id", 0, b"RIFFb"),
                    ("private-id", 0, b"RIFFc"))
        for resume in (False, True):
            if resume:
                self.path.write_text(json.dumps({"private-id": "private words"}))
            with self.assertRaises(ValueError) as raised:
                self.collect(limit=1)
            self.assertNotIn("private", str(raised.exception))
            self.assertEqual(self.played, [])

    def test_binding_uses_original_bytes_and_checks_resume_before_playback(self):
        self.insert(("private-id", 0, b"OggSsource"))
        with patch.object(audio_formats, "convert",
                          side_effect=lambda blob, output: output.write_bytes(b"RIFFdecoded")):
            self.collect("private words", "Private words.")
        self.assertEqual(self.played, [b"RIFFdecoded"])
        saved = self.path.read_bytes()
        self.assertEqual(json.loads(saved)["private-id"]["audioSHA256"],
                         hashlib.sha256(b"OggSsource").hexdigest())
        self.db.execute("UPDATE History SET audio=?", (b"OggSchanged",))
        self.insert(("first", 0, b"RIFFa"))
        for limit in (1, 2):
            with self.assertRaises(ValueError) as raised:
                self.collect(limit=limit)
            self.assertNotIn("private", str(raised.exception))
            self.assertEqual(self.played, [b"RIFFdecoded"])
            self.assertEqual(self.path.read_bytes(), saved)

    def test_duplicate_audio_skipped_within_run_and_on_resume(self):
        self.insert(("first", 0, b"RIFFa"), ("second", 0, b"RIFFa"))
        self.collect("words", "Words.")
        self.insert(("earlier", 0, b"RIFFa"), ("last", 0, b"RIFFb"))
        self.collect("other", "Other.")
        self.assertEqual(self.played, [b"RIFFa", b"RIFFb"])
        self.assertEqual(set(json.loads(self.path.read_text())), {"first", "last"})

    def test_invalid_saved_cohorts_rejected_before_playback(self):
        self.insert(("first", 0, b"RIFFa"), ("second", 0, b"RIFFa"))
        label = {"spoken": "words", "clean": "Words.",
                 "audioSHA256": hashlib.sha256(b"RIFFa").hexdigest()}
        for contents in ('{"first":"one","first":"two"}',
                         json.dumps({"first": label, "second": label}),
                         json.dumps({"missing": label})):
            self.path.write_text(contents)
            with self.assertRaises(ValueError):
                self.collect(limit=1)
            self.assertEqual(self.played, [])
            self.assertEqual(self.path.read_text(), contents)

    def test_unrelated_or_malformed_file_cannot_become_a_reference_store(self):
        self.insert(("one", 0, b"RIFFa"))
        for contents in ({"unrelated": "settings"}, {"one": []}, {"one": "   "},
                         {"one": {"spoken": "A", "extra": True}},
                         {"one": {"spoken": "A", "audioSHA256": None}},
                         {"one": {"spoken": "A", "clean": 1}}):
            before = json.dumps(contents)
            self.path.write_text(before)
            with self.assertRaises(ValueError):
                self.collect(limit=1)
            self.assertEqual(self.path.read_text(), before)
        self.assertEqual(self.played, [])

    def test_cli_reference_validation_no_history(self):
        script = Path(__file__).with_name("reference-audio.py")
        for content, expected in [('{"a":{"spoken":"valid"}}', 0),
                                  ('{"a":{"spoken":"one","spoken":"two"}}', 1),
                                  ('{"a":"first","a":"second"}', 1),
                                  ('{"a":{"spoken":"one","audioSHA256":"wrong"}}', 1)]:
            self.path.write_text(content)
            result = subprocess.run([sys.executable, "-B", str(script),
                                     "--validate", str(self.path)], capture_output=True)
            self.assertEqual(result.returncode, expected)
            self.assertEqual(result.stdout, b"")

    def test_legacy_references_remain_unbound(self):
        self.insert(("old", 0, b"RIFFa"), ("string", 0, b"RIFFb"),
                    ("copy", 0, b"RIFFa"), ("new", 0, b"RIFFc"))
        legacy = {"old": {"spoken": "one", "clean": "One."}, "string": "two"}
        self.path.write_text(json.dumps(legacy))
        self.collect("three", "Three.")
        self.assertEqual(self.played, [b"RIFFc"])
        saved = json.loads(self.path.read_text())
        self.assertIn("audioSHA256", saved.pop("new"))
        self.assertEqual(saved, legacy)

    def test_reference_output_refuses_symlinks_and_removes_failed_writes(self):
        self.insert(("first", 0, b"RIFFa"))
        target = self.path.with_name("existing.json")
        target.write_text("{}")
        self.path.symlink_to(target)
        with self.assertRaises(ValueError):
            self.collect("words", "Words.")
        self.assertTrue(self.path.is_symlink())
        self.assertEqual(self.played, [])
        self.path.unlink()
        with patch.object(self.tool.os, "replace", side_effect=OSError):
            with self.assertRaises(OSError):
                self.collect("words", "Words.")
        self.assertEqual(list(self.path.parent.iterdir()), [target])


class ReviewTests(unittest.TestCase):

    def test_headers(self):
        for data, expected in [(b"\xff\xfb", "mp3"), (b"\xff\xf1","aac"),
                               (b"fLaC","flac"), (b"???",None)]:
            self.assertEqual(audio_formats.kind(data),expected)

    @unittest.skipUnless(shutil.which("ffmpeg"), "optional local decoder")
    def test_opus(self):
        for fmt in ("ogg", "webm"):
            sample = subprocess.check_output(["ffmpeg","-v","error","-f","lavfi","-i",
                "sine=duration=0.1","-c:a","libopus","-f",fmt,"pipe:1"])
            self.assertEqual(audio_formats.kind(sample),fmt)
            with tempfile.TemporaryDirectory() as folder:
                out = Path(folder)/"clip.wav"
                self.assertTrue(audio_formats.convert(sample,out))
                self.assertEqual(out.read_bytes()[:4],b"RIFF")
                self.assertFalse(audio_formats.convert(b"unknown",out))

    def test_text_only_source(self):
        with tempfile.TemporaryDirectory() as folder:
            db_path = Path(folder)/"flow.sqlite"
            export = Path(folder)/"pairs.json"
            with sqlite3.connect(db_path) as db:
                db.execute("""CREATE TABLE History(transcriptEntityId TEXT, timestamp INT,
                    isArchived INT, asrText TEXT, formattedText TEXT)""")
                db.executemany("INSERT INTO History VALUES(?,?,?,?,?)", [
                    ("a", 1, 0, "hello", "Hello."), ("b", 2, 1, "archived", "Archived."),
                    ("c", 3, 0, "incomplete", ""), ("d", 4, 0, "okay", "Okay.")])
            load("cleanup-report").export_history(db_path, export)
            self.assertEqual(json.loads(export.read_text()), [
                dict(raw="okay",cleaned="Okay."),dict(raw="hello",cleaned="Hello.")])

    def test_text_summary(self):
        summarize = load("cleanup-report").summarize
        with tempfile.TemporaryDirectory() as folder:
            d=Path(folder)
            keys=[dict(id=i,candidate=side,milliseconds=i+1,engine=engine)
                  for i,(side,engine) in enumerate([("b","Rules (guard)"),("a","Apple Intelligence")])]
            rows=[dict(id=0,input="private",a="Private.",b="private"),
                  dict(id=1,input="private two",a="Private two.",b="Private two.")]
            (d/"key.json").write_text(json.dumps(keys))
            (d/"review.json").write_text(json.dumps(rows))
            result=summarize(d)
            self.assertNotIn("private",json.dumps(result).lower())
            self.assertEqual(result["exactOutputMatches"],1)
            self.assertEqual(result["onlyWisprChanged"],1)
            self.assertEqual(result["fallbackClips"],1)
            self.assertEqual(result["modelOnlyChanged"],1)
            self.assertEqual(result["warmP95Ms"],2)
            rows.pop()
            (d/"review.json").write_text(json.dumps(rows))
            with self.assertRaises(ValueError):
                summarize(d)

    def test_intentional_rules_are_not_fallbacks(self):
        summarize = load("cleanup-report").summarize
        with tempfile.TemporaryDirectory() as folder:
            d = Path(folder)
            engines = ["rules", "Rules", "Rules (model unavailable)", "Rules (guard)",
                       "OpenWhispr 0.8B + Rules (guard)", "Literal"]
            keys = [dict(id=i, candidate="a", milliseconds=1, engine=name)
                    for i, name in enumerate(engines)]
            rows = [dict(id=i, input=str(i), a="a", b="b") for i in range(len(keys))]
            (d/"key.json").write_text(json.dumps(keys))
            (d/"review.json").write_text(json.dumps(rows))
            result = summarize(d)
            self.assertEqual(result["fallbackClips"], 3)
            self.assertEqual(result["basicClips"], 2)
            self.assertEqual(result["clipsAttemptingModel"], 2)
            self.assertEqual(result["clipsUsingModel"], 1)

    def test_probe_does_not_read_history(self):
        tool = load("cleanup-report")
        with patch("sys.argv", ["cleanup-report.py","--check"]), \
             patch.object(tool, "export_history") as export, \
             patch.object(tool.subprocess, "run") as runner:
            tool.main()
            export.assert_not_called()
            runner.assert_called_once()
            self.assertEqual(runner.call_args[0][0][-1], "--check")

    def test_local_probe_does_not_read_history(self):
        tool = load("cleanup-report")
        with patch("sys.argv", ["cleanup-report.py","--openwhispr","--check"]), \
             patch.object(tool, "export_history") as export, \
             patch.object(tool.subprocess, "run") as runner:
            tool.main()
            export.assert_not_called()
            self.assertEqual(runner.call_args[0][0][-1], "--check-openwhispr")

    def test_automatic_probe_and_explicit_export(self):
        tool = load("cleanup-report")
        with patch.object(tool, "export_history") as export, \
             patch.object(tool.subprocess, "run") as runner, \
             patch.object(tool, "summarize", return_value={}), patch("builtins.print"):
            with patch("sys.argv", ["cleanup-report.py", "--automatic", "--check"]):
                tool.main()
                self.assertEqual(runner.call_args[0][0][-1], "--check-openwhispr")
            with patch("sys.argv", ["cleanup-report.py", "--automatic", "export.json"]):
                tool.main()
                self.assertEqual(runner.call_args[0][0][-4:-1], ["export.json", "dev", "automatic"])
            export.assert_not_called()

    def test_model_coverage(self):
        summarize = load("cleanup-report").summarize
        with tempfile.TemporaryDirectory() as folder:
            d = Path(folder)
            key = dict(id=1, candidate="a", milliseconds=1.3, engine="Rules (model unavailable)",
                       availability="modelNotReady")
            (d/"review.json").write_text(json.dumps([dict(id=1,input="abc",a="abc",b="abc")]))
            (d/"key.json").write_text(json.dumps([key]))
            report = summarize(d)
            self.assertEqual(report["modelAvailability"], {"modelNotReady":1})
            self.assertEqual(report["clipsUsingModel"],0)
            self.assertEqual(report["clipsAttemptingModel"],0)
            for label, accepted in [("Rules (guard)",0), ("Rules (model error)",0),
                                    ("OpenWhispr 0.8B",1), ("OpenWhispr 0.8B + Rules (guard)",1),
                                    ("Apple Intelligence + Rules (guard)",1)]:
                key.update(availability="available",engine=label)
                (d/"key.json").write_text(json.dumps([key]))
                self.assertEqual(summarize(d)["clipsUsingModel"], accepted)
                self.assertEqual(summarize(d)["mixedClips"], int(" + " in label))
                self.assertEqual(summarize(d)["modelOnlyClips"], int(label == "OpenWhispr 0.8B"))
                self.assertEqual(summarize(d)["modelOnlyChanged"], 0)
                self.assertEqual(summarize(d)["clipsAttemptingModel"],1)
            key["availability"] = "private arbitrary text"
            (d/"key.json").write_text(json.dumps([key]))
            with self.assertRaises(ValueError):
                summarize(d)

    def test_shared_critical_errors_and_private_labels(self):
        score = load('score-blind').score
        with tempfile.TemporaryDirectory() as folder:
            d = Path(folder)
            rows = [dict(id=i, a="left", b="right") for i in range(4)]
            keys = [dict(id=i, candidate="b", milliseconds=2, engine="rules") for i in range(4)]
            votes = [dict(id=i, winner="tie", critical=c)
                     for i,c in enumerate(["a","b","both","none"])]
            (d/"review.json").write_text(json.dumps(rows))
            (d/"key.json").write_text(json.dumps(keys))
            (d/"votes.json").write_text(json.dumps(votes))
            counts = score(d, d/"votes.json")
            self.assertEqual(counts["bothCritical"], 1)
            self.assertEqual(counts["candidateOnlyCritical"], 1)
            self.assertEqual(counts["referenceOnlyCritical"], 1)
            self.assertEqual(counts["candidateCritical"], 2)
            for invalid in [dict(engine="private transcript"), dict(milliseconds="secret"),
                            dict(milliseconds=True),dict(milliseconds=float("nan")),
                            dict(milliseconds=-1),dict(milliseconds=float("inf"))]:
                bad = [dict(keys[0], **invalid)] + keys[1:]
                (d/"key.json").write_text(json.dumps(bad))
                with self.assertRaises(ValueError):
                    score(d, d/"votes.json")

    def test_incremental_review(self):
        tool = load("score-blind")
        with tempfile.TemporaryDirectory() as folder:
            d = Path(folder)
            old, new = d/"old", d/"new"
            old.mkdir()
            new.mkdir()
            def trial(path, rows, side):
                (path/"review.json").write_text(json.dumps(rows))
                keys = [dict(id=r["id"], candidate=side, engine="rules", milliseconds=1)
                        for r in rows]
                (path/"key.json").write_text(json.dumps(keys))
            trial(old, [dict(id=1, input="one", a="cat", b="dog"),
                        dict(id=2, input="two", a="hi", b="Hi.")], "a")
            sealed = old/"votes.json"
            sealed.write_text(json.dumps([dict(id=1, winner="a", critical="b"),
                                          dict(id=2, winner="b", critical="none")]))
            rows = [dict(id=12, input="two", a="Hi.", b="Hi!", hidden="secret"),
                    dict(id=11, input="one", a="dog", b="cat")]
            trial(new, rows, "b")
            carried, fresh = tool.changes(new, old, sealed)
            self.assertEqual(fresh, [dict(id=12, input="two", a="Hi.", b="Hi!")])
            self.assertEqual(list(fresh[0]), ["id", "input", "a", "b"])
            self.assertEqual(carried[11]["critical"], "a")
            self.assertEqual(carried[11]["winner"], "b")
            previous = (old, sealed)
            with self.assertRaises(ValueError):
                tool.score(new, None, previous)
            updated = new/"votes.json"
            voted = [dict(id=12, winner="tie", critical="none")]
            updated.write_text(json.dumps(voted))
            report = tool.score(new, updated, previous)
            self.assertEqual(report["carriedRatings"], 1)
            self.assertEqual(report["preferenceCredit"], 0.75)
            self.assertEqual(report["referenceCritical"], 1)
            updated.write_text(json.dumps(voted + [dict(id=11, winner="a", critical="none")]))
            with self.assertRaises(ValueError):
                tool.score(new, updated, previous)
            for altered in [dict(rows[0], input="drift"), dict(rows[0], input="one"),
                            dict(rows[0], a="changed comparator")]:
                trial(new, [altered, rows[1]], "b")
                with self.assertRaises(ValueError):
                    tool.changes(new, old, sealed)
            trial(new, [dict(rows[0], b="hi"), rows[1]], "b")
            report = tool.score(new, None, previous)
            self.assertEqual(report["carriedRatings"], 2)
            self.assertEqual(report["preferenceCredit"], 0.5)

    def test_round_trip_locked_ratings_across_multiple_rounds(self):
        tool = load("score-blind")
        with tempfile.TemporaryDirectory() as folder:
            d = Path(folder)
            for n in range(3):
                path = d/str(n)
                path.mkdir()
                left = n % 2 == 0
                reviews, keys = [], []
                for i in range(2):
                    k = 10*n+i
                    value = "edited" if i and n else "draft"
                    reviews.append(dict(id=k, input=f"secret {i}",
                                        a=value if left else "reference",
                                        b="reference" if left else value))
                    keys.append(dict(id=k, candidate="a" if left else "b",
                                     milliseconds=2, engine="Rules"))
                (path/"key.json").write_text(json.dumps(keys))
                (path/"review.json").write_text(json.dumps(reviews))
            old = d/"0"/"votes.json"
            old.write_text(json.dumps([dict(id=i, winner="a", critical="b", reason="private")
                                       for i in range(2)]))
            changed = d/"new.json"
            changed.write_text(json.dumps([
                dict(id=11, winner="a", critical="b", reason="private", note="secret")]))
            locked = d/"combined.json"
            prior = (d/"0",old)
            with self.assertRaises(ValueError):
                tool.score(d/"1", None, prior, save_votes=locked)
            self.assertFalse(locked.exists())
            report = tool.score(d/"1", changed, prior, save_votes=locked)
            self.assertEqual(report["carriedRatings"], 1)
            self.assertEqual(locked.stat().st_mode & 0o777, 0o400)
            self.assertEqual(sorted(json.loads(locked.read_text()), key=lambda v:v["id"]),
                             [dict(id=10, winner="b", critical="a"),
                              dict(id=11, winner="a", critical="b")])
            with self.assertRaises(FileExistsError):
                tool.score(d/"1", changed, prior, save_votes=locked)
            next_round = tool.score(d/"2", None, (d/"1",locked))
            self.assertEqual(next_round["carriedRatings"], 2)
            for key in ["win","loss","candidateOnlyCritical","referenceOnlyCritical"]:
                self.assertEqual(next_round[key], 1)

    def test_audio_panel_scope_length_and_no_carry(self):
        tool = load("score-blind")
        with tempfile.TemporaryDirectory() as folder:
            d = Path(folder)
            keys = [dict(id=i, candidate="a", engine="Rules", milliseconds=5, scope="endToEnd")
                    for i in (1, 2)]
            rows = [dict(id=i, input="unshared " * n, a="one", b="two")
                    for i, n in [(1, 20), (2, 21)]]
            (d/"review.json").write_text(json.dumps(rows))
            (d/"key.json").write_text(json.dumps(keys))
            votes = d/"votes.json"
            votes.write_text(json.dumps([dict(id=1, winner="a", critical="none"),
                                         dict(id=2, winner="tie", critical="both")]))
            summary = tool.score(d, votes)
            self.assertEqual(summary["scope"], "endToEnd")
            self.assertEqual(summary["bySpokenLength"]["upTo20Words"]["win"], 1)
            self.assertEqual(summary["bySpokenLength"]["over20Words"]["bothCritical"], 1)
            self.assertEqual(summary["bySpokenLength"]["over20Words"]["preferenceCredit"], .5)
            self.assertNotIn("unshared", json.dumps(summary))
            with self.assertRaises(ValueError):
                tool.changes(d, d, votes)
            del keys[0]["scope"]
            (d/"key.json").write_text(json.dumps(keys))
            with self.assertRaises(ValueError):
                tool.score(d, votes)

    def test_blind(self):
        score = load('score-blind').score
        with tempfile.TemporaryDirectory() as folder:
            d=Path(folder)
            (d/'key.json').write_text(json.dumps([dict(id=12,candidate='b',milliseconds=2,engine='rules')]))
            (d/'review.json').write_text(json.dumps([dict(id=12,a='abc',b='def')]))
            v=d/'votes.json'
            for identifier in [12,99]:
                v.write_text(json.dumps([dict(id=identifier,winner='b',critical='a')]))
                if identifier == 12:
                    result=score(d,v)
                    self.assertEqual(result["preferenceCredit"],1)
                    self.assertIsNone(result["preferenceLower95"])
                    self.assertEqual((result['win'],result['referenceCritical']),(1,1))
                else:
                    with self.assertRaises(ValueError):
                        score(d,v)


if __name__ == "__main__":
    unittest.main()
