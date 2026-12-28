from contextlib import redirect_stdout
import csv
import io
import json
from pathlib import Path
import tempfile
import unittest
import wave

import evaluate_voice as ev


class EvaluationTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)

    def wav(self, seed, windows=50, quiet=0, value=1000, baseline=False):
        path = (self.root / "base" if baseline else self.root) / str(seed) / "short-01.wav"
        path.parent.mkdir(parents=True, exist_ok=True)
        with wave.open(str(path), "wb") as target:
            target.setparams((1, 2, 24000, 0, "NONE", ""))
            target.writeframes(bytes(960 * quiet) + value.to_bytes(2, "little") * 480 * (windows - quiet))

    def check_pair(self, baseline=None):
        return ev.evaluate(self.root, [42, 17], ["short-01"], baseline)

    def test_prompt_contract_and_missing_samples(self):
        with ev.PROMPTS.open(encoding="utf-8") as source:
            rows = list(csv.DictReader(source, delimiter="\t"))
        for key in ("id", "text"):
            self.assertEqual(len({row[key] for row in rows if row[key]}), 100)
        self.assertEqual(len(rows), 100)
        with redirect_stdout(io.StringIO()) as out:
            self.assertEqual(ev.main([str(self.root)]), 1)
        self.assertNotIn(str(self.root), out.getvalue())
        report = json.loads(out.getvalue())
        self.assertEqual(report["warnings"], {"missing": 200})
        self.assertIsNone(report["median_seconds"])

    def test_seed_and_matched_baseline_duration(self):
        self.wav(42)
        self.wav(17)
        self.assertFalse(self.check_pair()["review_required"])
        self.wav(42, 100)
        self.wav(42, baseline=True)
        report = self.check_pair(self.root / "base")
        self.assertEqual(report["warnings"], {"seed_duration": 1, "baseline_duration": 1, "baseline_missing": 1})
        self.assertEqual(report["seed_comparisons"][0]["max_min_ratio"], 2)

    def test_silence_and_near_silence(self):
        self.wav(42, 100, quiet=95)
        self.wav(17, 100, quiet=100)
        self.assertEqual(self.check_pair()["warnings"], {"silent": 1, "near_silent": 1})

    def test_short_clipped_and_invalid(self):
        self.wav(42, 4, value=32767)
        (self.root / "17").mkdir()
        (self.root / "17/short-01.wav").write_bytes(b"broken")
        report = self.check_pair()
        self.assertEqual(report["warnings"], {"clipped": 1, "short": 1, "invalid_audio": 1})
        self.assertFalse(report["seed_comparisons"])
