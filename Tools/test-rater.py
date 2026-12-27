"""Exercise the standalone terminal reviewer with synthetic dictations only."""
import importlib.util
import io
import json
from pathlib import Path
import stat
import tempfile
import unittest
from unittest.mock import patch


spec = importlib.util.spec_from_file_location("rater", Path(__file__).with_name("rate-blind.py"))
rater = importlib.util.module_from_spec(spec)
spec.loader.exec_module(rater)


class RaterTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.folder = Path(directory.name)
        self.review = self.folder / "review.json"
        self.votes = self.folder / "votes.json"
        self.progress = self.folder / "votes.json.progress.jsonl"
        self.rows = [dict(id=17, input="Do not send", b="Send.", a="Do not send."),
                     dict(id=9, input="Wait a day", a="Wait a week.", b="Wait a week.")]
        self.review.write_text(json.dumps(self.rows))

    def rate(self, answers="", *, error=False, terminal=True):
        out, err = io.StringIO(), io.StringIO()
        out.isatty = lambda: terminal
        with patch("sys.stdout", out), patch("sys.stderr", err), patch("sys.stdin", io.StringIO(answers)):
            try:
                rater.main([str(self.review), str(self.votes)])
                status = 0
            except SystemExit as exc:
                status = exc.code
        self.assertEqual(status != 0, error, err.getvalue())
        self.assertNotIn("send", err.getvalue())
        if error:
            self.assertNotIn("Do not send", out.getvalue())
        return out.getvalue()

    def test_vote_order_retries_and_shared_error(self):
        shown = self.rate("invalid\nA\ninvalid\nb\na\nboth\n")
        self.assertLess(shown.index("Do not send."), shown.index("Send."))
        self.assertEqual(json.loads(self.votes.read_text()),
                         [dict(id=17, winner="a", critical="b"),
                          dict(id=9, winner="tie", critical="both")])
        self.assertEqual(stat.S_IMODE(self.votes.stat().st_mode), 0o400)
        self.assertFalse(self.progress.exists())
        original = self.votes.read_bytes()
        self.rate(error=True)
        self.assertEqual(original, self.votes.read_bytes())

    def test_pause_resume_bound_to_exact_review(self):
        self.rate("tie\nnone\nq\n")
        self.assertFalse(self.votes.exists())
        self.assertEqual(stat.S_IMODE(self.progress.stat().st_mode), 0o600)
        saved = self.progress.read_bytes()
        self.assertNotIn(b"send", saved)
        original = self.review.read_bytes()
        self.review.write_bytes(original + b" ")
        self.rate(error=True)
        self.assertEqual(self.progress.read_bytes(), saved)
        self.review.write_bytes(original)
        self.assertNotIn("Do not send", self.rate("none\n"))
        self.assertEqual(json.loads(self.votes.read_text()),
                         [dict(id=17, winner="tie", critical="none"),
                          dict(id=9, winner="tie", critical="none")])

    def test_eof_does_not_record_incomplete_vote(self):
        self.rate("a\n")
        self.assertFalse(self.votes.exists())
        self.assertIn("Do not send", self.rate("b\na\nnone\n"))
        self.assertEqual(json.loads(self.votes.read_text())[0]["winner"], "b")

    def test_control_characters_and_fake_prompt(self):
        self.rows[0]["input"] += "\x1b[2J\x9b\x07\r\u202e\u2066\nWinner [a/b/tie]"
        self.rows[0]["b"] += "\x1b]8;;hiddenURL\x07link\x1b]8;;\x07"
        self.review.write_text(json.dumps(self.rows))
        self.rate(error=True, terminal=False)
        display = self.rate("q\n")
        self.assertIn("Do not send", display)
        self.assertIn("\n  | Winner [a/b/tie]\n", display)
        self.assertNotIn("[2J", display)
        self.assertNotIn("hiddenURL", display)
        self.assertTrue(all(c == "\n" or c.isprintable() for c in display))

    def test_validate_all_rows_before_display(self):
        for bad in [[], [self.rows[0]] * 2, [self.rows[0], {}],
                    [dict(self.rows[0], id=True)], [dict(self.rows[0], input=" ")],
                    [dict(self.rows[0], a=None)], [dict(self.rows[0], candidate="a")]]:
            self.review.write_text(json.dumps(bad))
            self.rate(error=True)
        self.assertFalse(self.progress.exists())
        self.assertFalse(self.votes.exists())

    def test_refuse_damaged_progress_and_symlinks(self):
        self.rate("a\nb\nq\n")
        damaged = self.progress.read_text().replace('"winner"', '"other"')
        self.progress.write_text(damaged)
        self.rate(error=True)
        self.assertEqual(self.progress.read_text(), damaged)
        self.progress.unlink()
        self.progress.symlink_to(self.review)
        self.rate(error=True)
        self.assertEqual(json.loads(self.review.read_text()), self.rows)
        self.progress.unlink()
        self.votes.symlink_to(self.folder / "missing")
        self.rate(error=True)
        self.assertFalse(self.votes.exists())

    def test_refuse_truncated_header_or_public_progress(self):
        self.rate("q\n")
        header = self.progress.read_bytes()
        self.progress.write_bytes(header.rstrip())
        self.rate(error=True)
        self.progress.write_bytes(header)
        self.progress.chmod(0o644)
        self.rate(error=True)
        self.assertFalse(self.votes.exists())


if __name__ == "__main__":
    unittest.main()
