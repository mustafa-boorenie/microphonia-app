"""End-to-end checks for the independent text reference workflow."""
from pathlib import Path
import json
import os
import subprocess
import tempfile
import unittest


class TextScoreTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.path = Path(temp.name) / 'private test'
        self.path.mkdir()
        self.targets = self.path / 'targets.json'
        self.rows = [
            dict(id=2, input='draft one', a='Draft one.', b='Draft one!'),
            dict(id=1, input='draft two', a='Draft two.', b='Draft two.'),
            dict(id=3, input='draft three', a='Draft tree.', b='Draft three.'),
        ]
        self.keys = [dict(id=1, candidate='a'), dict(id=3, candidate='b'), dict(id=2, candidate='a')]
        self.write('review', self.rows)
        self.write('key', self.keys)

    def write(self, name, rows):
        (self.path / (name + '.json')).write_text(json.dumps(rows))

    def probe(self, command, success=True):
        proc = subprocess.run([os.environ['TEXT_SCORE'], command, self.path, self.targets],
                              capture_output=True, text=True)
        self.assertEqual(proc.returncode == 0, success, proc.stderr)
        self.assertNotIn('draft', (proc.stdout + proc.stderr).lower())
        return proc.stdout

    def prepare(self):
        self.probe('prepare')
        rows = json.loads(self.targets.read_text())
        self.assertEqual(self.targets.stat().st_mode & 0o077, 0)
        self.assertEqual(rows, [dict(id=r['id'],input=r['input'],clean='') for r in self.rows])
        for row in rows:
            row['clean'] = row['input'].capitalize() + '.'
        self.write('targets', list(reversed(rows)))
        return rows

    def test_prepare_and_score(self):
        self.prepare()
        original = self.targets.read_bytes()
        self.probe('prepare', False)
        self.assertEqual(original, self.targets.read_bytes())
        score = json.loads(self.probe('score'))
        self.assertEqual(score['strict']['clips'], 3)
        self.assertEqual(score['strict']['wins'], 2)
        self.assertEqual(score['strict']['microphoniaError'], 0)
        self.assertEqual(score['strict']['wisprError'], 2/9)
        self.assertEqual(score['words']['wisprError'], 1/6)
        self.assertEqual(score['rawStrictError'], 6/9)
        # Only (1/3)^3 draws contain three ties, fewer than the top 5%.
        self.assertEqual(score['strict']['pairedErrorDeltaUpper95'], -1/9)
        self.assertEqual(score['formatExact'], dict(microphonia=3,wispr=1))

    def test_fails_closed(self):
        rows = self.prepare()
        for broken in [rows[1:],rows+[rows[0]],[], [dict(rows[0],clean=' ')] + rows[1:],
                       [dict(rows[0],input='wrong')] + rows[1:]]:
            self.write('targets',broken)
            self.probe('score',False)
        self.write('targets',rows)
        self.write('key',[dict(self.keys[0],candidate='x')]+self.keys[1:])
        self.probe('score',False)
        self.write('key',self.keys[:-1])
        self.probe('score',False)

    def test_duplicate_transcript_is_rejected(self):
        self.rows[1]["input"] = "  DRAFT   ONE "
        self.write("review", self.rows)
        self.probe("prepare",False)
        self.assertFalse(self.targets.exists())

    def test_reports_explicit_provenance(self):
        self.prepare()
        self.assertEqual(json.loads(self.probe("score"))["referenceSource"], "unverified")
        proc = subprocess.run([os.environ["TEXT_SCORE"], "score", self.path, self.targets, "agent"],
                              capture_output=True, text=True, check=True)
        self.assertEqual(json.loads(proc.stdout)["referenceSource"], "agent")
        self.write("key", [self.keys[0],self.keys[0],self.keys[1]])
        self.probe("score",False)

    def test_layout_is_separate(self):
        rows = self.prepare()
        rows[0]['clean'] = 'Draft\n\none.'
        self.write('targets',rows)
        score=json.loads(self.probe('score'))
        self.assertEqual(score['strict']['microphoniaError'], 0)
        self.assertEqual(score['formatExact']['microphonia'], 2)


if __name__ == '__main__':
    unittest.main()
