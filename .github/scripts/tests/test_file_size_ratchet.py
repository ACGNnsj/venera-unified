import importlib.util
import json
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

SPEC = importlib.util.spec_from_file_location(
    "file_size_ratchet",
    Path(__file__).resolve().parents[1] / "check_file_size_ratchet.py",
)
MODULE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(MODULE)


class FileSizeRatchetTest(unittest.TestCase):
    def baseline(self, overrides):
        return {"default_max_lines": 800, "overrides": overrides}

    def test_new_file_over_limit_is_an_error(self):
        errors, _ = MODULE.validate(
            {"lib/new.dart": 801}, self.baseline({})
        )
        self.assertEqual(len(errors), 1)
        self.assertIn("exceeds 800-line limit", errors[0])
        self.assertIn("lib/new.dart", errors[0])

    def test_grandfathered_file_at_or_below_baseline_passes(self):
        baseline = self.baseline({"lib/big.dart": 1200})
        for lines in (1200, 1150):
            with self.subTest(lines=lines):
                errors, _ = MODULE.validate({"lib/big.dart": lines}, baseline)
                self.assertEqual(errors, [])

    def test_grandfathered_file_growth_is_a_regression(self):
        errors, _ = MODULE.validate(
            {"lib/big.dart": 1201}, self.baseline({"lib/big.dart": 1200})
        )
        self.assertEqual(len(errors), 1)
        self.assertIn("ratchet regression", errors[0])

    def test_grandfathered_file_back_within_limit_must_leave_baseline(self):
        errors, _ = MODULE.validate(
            {"lib/big.dart": 800}, self.baseline({"lib/big.dart": 1200})
        )
        self.assertEqual(len(errors), 1)
        self.assertIn("remove from overrides", errors[0])

    def test_stale_baseline_entry_is_an_error(self):
        errors, _ = MODULE.validate(
            {"lib/other.dart": 10}, self.baseline({"lib/gone.dart": 1200})
        )
        self.assertEqual(len(errors), 1)
        self.assertIn("stale baseline entry", errors[0])

    def test_shrunk_grandfathered_file_produces_a_tighten_notice(self):
        _, notices = MODULE.validate(
            {"lib/big.dart": 1100}, self.baseline({"lib/big.dart": 1200})
        )
        self.assertEqual(len(notices), 1)
        self.assertIn("can tighten baseline", notices[0])

    def run_main(self, argv, actual, baseline_payload):
        with tempfile.TemporaryDirectory() as directory:
            baseline_path = Path(directory) / "baseline.json"
            if baseline_payload is not None:
                baseline_path.write_text(
                    json.dumps(baseline_payload), encoding="utf-8"
                )
            with (
                patch.object(sys, "argv", ["check_file_size_ratchet.py", *argv]),
                patch.object(MODULE, "BASELINE_PATH", baseline_path),
                patch.object(MODULE, "scan_lib_lines", return_value=actual),
            ):
                exit_code = MODULE.main()
            written = (
                json.loads(baseline_path.read_text(encoding="utf-8"))
                if baseline_path.is_file()
                else None
            )
            return exit_code, written

    def test_limit_without_init_is_rejected(self):
        with patch.object(
            sys, "argv", ["check_file_size_ratchet.py", "--limit", "500"]
        ), self.assertRaises(SystemExit) as caught:
            MODULE.main()
        self.assertEqual(caught.exception.code, 2)

    def test_explicit_default_limit_without_init_is_rejected(self):
        with patch.object(
            sys, "argv", ["check_file_size_ratchet.py", "--limit", "800"]
        ), self.assertRaises(SystemExit) as caught:
            MODULE.main()
        self.assertEqual(caught.exception.code, 2)

    def test_init_repairs_a_structurally_bad_baseline(self):
        exit_code, written = self.run_main(
            ["--init"],
            {"lib/big.dart": 1300},
            {"overrides": []},
        )
        self.assertEqual(exit_code, 0)
        self.assertEqual(written["overrides"], {"lib/big.dart": 1300})

    def test_tighten_lowers_shrunk_entries_and_exits_zero(self):
        exit_code, written = self.run_main(
            ["--tighten"],
            {"lib/big.dart": 1100},
            {"default_max_lines": 800, "overrides": {"lib/big.dart": 1200}},
        )
        self.assertEqual(exit_code, 0)
        self.assertEqual(written["overrides"], {"lib/big.dart": 1100})

    def test_tighten_never_raises_but_warns_on_growth(self):
        exit_code, written = self.run_main(
            ["--tighten"],
            {"lib/big.dart": 1300, "lib/shrunk.dart": 900},
            {
                "default_max_lines": 800,
                "overrides": {"lib/big.dart": 1200, "lib/shrunk.dart": 1000},
            },
        )
        self.assertEqual(exit_code, 1)
        self.assertEqual(
            written["overrides"], {"lib/big.dart": 1200, "lib/shrunk.dart": 900}
        )

    def test_init_warns_and_fails_when_raising_an_existing_entry(self):
        exit_code, written = self.run_main(
            ["--init"],
            {"lib/big.dart": 1300},
            {"default_max_lines": 800, "overrides": {"lib/big.dart": 1200}},
        )
        self.assertEqual(exit_code, 1)
        self.assertEqual(written["overrides"], {"lib/big.dart": 1300})

    def test_init_fresh_baseline_exits_zero(self):
        exit_code, written = self.run_main(
            ["--init"], {"lib/big.dart": 1300, "lib/small.dart": 10}, None
        )
        self.assertEqual(exit_code, 0)
        self.assertEqual(written["overrides"], {"lib/big.dart": 1300})

    def test_count_lines_handles_crlf_and_missing_trailing_newline(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "sample.dart"
            path.write_bytes(b"one\r\ntwo")
            self.assertEqual(MODULE.count_lines(path), 2)
            path.write_bytes(b"")
            self.assertEqual(MODULE.count_lines(path), 0)

    def test_generated_dart_files_are_not_checked(self):
        root = Path("lib")
        self.assertFalse(MODULE.is_checked_dart_file(root / "generated_x.dart"))
        self.assertFalse(MODULE.is_checked_dart_file(root / "x.g.dart"))
        self.assertFalse(MODULE.is_checked_dart_file(root / "x.freezed.dart"))
        self.assertTrue(MODULE.is_checked_dart_file(root / "x.dart"))


if __name__ == "__main__":
    unittest.main()
