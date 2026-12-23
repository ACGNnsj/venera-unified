#!/usr/bin/env python3
"""Enforce a line-count ratchet on lib/**/*.dart against a checked-in baseline."""

import argparse
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
LIB_DIR = ROOT / "lib"
BASELINE_PATH = ROOT / "doc/architecture/file_size_baseline.json"
DEFAULT_MAX_LINES = 800
IGNORED_SUFFIXES = (".g.dart", ".freezed.dart")


def is_checked_dart_file(path: Path) -> bool:
    name = path.name
    if not name.endswith(".dart"):
        return False
    return not (name.startswith("generated_") or name.endswith(IGNORED_SUFFIXES))


def count_lines(path: Path) -> int:
    with path.open("r", encoding="utf-8") as fh:
        return sum(1 for _ in fh)


def scan_lib_lines(lib_dir: Path = LIB_DIR) -> dict[str, int]:
    result: dict[str, int] = {}
    for path in sorted(lib_dir.rglob("*.dart")):
        if not is_checked_dart_file(path):
            continue
        rel = path.relative_to(lib_dir.parent).as_posix()
        try:
            result[rel] = count_lines(path)
        except (OSError, UnicodeDecodeError) as error:
            raise ValueError(f"cannot read {rel}: {error}") from error
    return result


def validate(actual: dict[str, int], baseline: dict) -> tuple[list[str], list[str]]:
    limit = int(baseline.get("default_max_lines", DEFAULT_MAX_LINES))
    overrides: dict[str, int] = baseline.get("overrides", {})
    errors: list[str] = []
    notices: list[str] = []

    for rel, max_allowed in sorted(overrides.items()):
        if rel not in actual:
            errors.append(f"stale baseline entry (file removed/renamed): {rel}")
            continue
        lines = actual[rel]
        if lines <= limit:
            errors.append(
                f"baseline entry now within default limit ({lines} <= {limit}); "
                f"remove from overrides: {rel}"
            )
        elif lines > max_allowed:
            errors.append(
                f"ratchet regression: {rel} grew to {lines} lines (baseline {max_allowed})"
            )
        elif max_allowed - lines >= 20:
            notices.append(
                f"can tighten baseline: {rel} {max_allowed} -> {lines} "
                f"(run with --tighten)"
            )

    for rel, lines in sorted(actual.items()):
        if rel in overrides:
            continue
        if lines > limit:
            errors.append(
                f"file exceeds {limit}-line limit: {rel} ({lines} lines)"
            )

    return errors, notices


def write_baseline(path: Path, limit: int, overrides: dict[str, int]) -> None:
    payload = {
        "description": (
            "Line-count ratchet for lib/**/*.dart. New files must stay within "
            "default_max_lines; grandfathered files may only shrink."
        ),
        "default_max_lines": limit,
        "overrides": dict(sorted(overrides.items())),
    }
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")


def _load_baseline(path: Path) -> dict | None:
    try:
        baseline = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, UnicodeDecodeError, json.JSONDecodeError) as error:
        print(f"ERROR: cannot read baseline {path}: {error}", file=sys.stderr)
        return None
    overrides = baseline.get("overrides", {}) if isinstance(baseline, dict) else None
    if (
        not isinstance(baseline, dict)
        or not isinstance(overrides, dict)
        or not all(isinstance(value, int) for value in overrides.values())
        or not isinstance(baseline.get("default_max_lines", DEFAULT_MAX_LINES), int)
    ):
        print(f"ERROR: invalid baseline shape in {path}", file=sys.stderr)
        return None
    return baseline


def _raised_entries(
    old_overrides: dict, overrides: dict[str, int]
) -> list[tuple[str, int, int]]:
    if not isinstance(old_overrides, dict):
        return []
    return [
        (rel, old_overrides[rel], overrides[rel])
        for rel in sorted(set(old_overrides) & set(overrides))
        if isinstance(old_overrides[rel], int)
        and overrides[rel] > old_overrides[rel]
    ]


def _run_init(path: Path, actual: dict[str, int], limit: int) -> int:
    overrides = {rel: n for rel, n in actual.items() if n > limit}
    raised = []
    if path.is_file():
        try:
            old_baseline = json.loads(path.read_text(encoding="utf-8"))
        except (OSError, UnicodeDecodeError, json.JSONDecodeError) as error:
            print(f"ERROR: cannot read baseline {path}: {error}", file=sys.stderr)
            return 1
        old_overrides = (
            old_baseline.get("overrides", {})
            if isinstance(old_baseline, dict)
            else {}
        )
        raised = _raised_entries(old_overrides, overrides)
    write_baseline(path, limit, overrides)
    print(f"Wrote {len(overrides)} overrides to {path}")
    for rel, old_max, lines in raised:
        print(
            f"WARNING: --init raised baseline for {rel}: {old_max} -> {lines}",
            file=sys.stderr,
        )
    return 1 if raised else 0


def _run_tighten(path: Path, actual: dict[str, int], baseline: dict) -> int:
    limit = int(baseline.get("default_max_lines", DEFAULT_MAX_LINES))
    old_overrides: dict[str, int] = baseline.get("overrides", {})
    new_overrides: dict[str, int] = {}
    grew = []
    for rel, old_max in old_overrides.items():
        if rel in actual and actual[rel] > limit:
            new_overrides[rel] = min(old_max, actual[rel])
            if actual[rel] > old_max:
                grew.append((rel, old_max, actual[rel]))
    write_baseline(path, limit, new_overrides)
    print(f"Tightened baseline ({len(old_overrides)} -> {len(new_overrides)} entries).")
    for rel, old_max, lines in grew:
        print(
            f"WARNING: {rel} grew beyond baseline ({lines} > {old_max}); "
            f"limit kept at {old_max} and validation will fail until the "
            f"file shrinks or the baseline is deliberately regenerated",
            file=sys.stderr,
        )
    return 1 if grew else 0


def main() -> int:
    parser = argparse.ArgumentParser()
    group = parser.add_mutually_exclusive_group()
    group.add_argument(
        "--init",
        action="store_true",
        help="Generate initial baseline from current lib/**/*.dart line counts.",
    )
    group.add_argument(
        "--tighten",
        action="store_true",
        help="Lower shrunk overrides and prune resolved/deleted entries (never raises limits).",
    )
    parser.add_argument("--limit", type=int, default=None)
    args = parser.parse_args()
    if args.limit is not None and not args.init:
        parser.error("--limit is only supported with --init")
    if args.limit is None:
        args.limit = DEFAULT_MAX_LINES

    try:
        actual = scan_lib_lines()
    except (OSError, UnicodeDecodeError, ValueError) as error:
        print(f"ERROR: cannot scan Dart files: {error}", file=sys.stderr)
        return 1

    if args.init:
        return _run_init(BASELINE_PATH, actual, args.limit)
    if not BASELINE_PATH.is_file():
        print(f"Missing baseline file: {BASELINE_PATH}", file=sys.stderr)
        return 1
    baseline = _load_baseline(BASELINE_PATH)
    if baseline is None:
        return 1
    if args.tighten:
        return _run_tighten(BASELINE_PATH, actual, baseline)

    errors, notices = validate(actual, baseline)
    for note in notices:
        print(f"Notice: {note}")
    if errors:
        for err in errors:
            print(f"ERROR: {err}", file=sys.stderr)
        return 1

    print(
        f"File size ratchet is clean "
        f"({len(actual)} files checked, {len(baseline.get('overrides', {}))} grandfathered)."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
