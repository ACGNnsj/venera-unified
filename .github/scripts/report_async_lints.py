"""Compare opt-in async lints for two commits without editing the checkout."""

import argparse
from collections import Counter
from difflib import SequenceMatcher
import io
import json
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[2]
RULES = ("avoid_void_async", "unawaited_futures", "discarded_futures")
_SAFE_REF_RE = re.compile(r"^[0-9A-Za-z][0-9A-Za-z._/@~^-]*$")


def _validate_revision(ref: str) -> str:
    if not _SAFE_REF_RE.fullmatch(ref) or ".." in ref:
        raise ValueError(f"Invalid git revision: {ref}")
    return ref


def _resolve_output_path(raw: Path) -> Path:
    resolved = (ROOT / raw).resolve() if not raw.is_absolute() else raw.resolve()
    if not resolved.is_relative_to(ROOT):
        raise ValueError(f"Output path must stay inside repository root: {raw}")
    return resolved


def _safe_extract_zip(snapshot: zipfile.ZipFile, directory: Path) -> None:
    root = directory.resolve()
    root.mkdir(parents=True, exist_ok=True)
    for info in snapshot.infolist():
        if info.is_dir():
            continue
        target = (root / info.filename).resolve()
        if not target.is_relative_to(root):
            raise ValueError(f"Unsafe zip entry path: {info.filename}")
        target.parent.mkdir(parents=True, exist_ok=True)
        with snapshot.open(info, "r") as src, target.open("wb") as dst:
            shutil.copyfileobj(src, dst)


def analyze(revision: str, directory: Path) -> set[tuple[str, int, int, str]]:
    # Include relative imports from packages/ and tool/; only lib and test are scored.
    safe_revision = _validate_revision(revision)
    data = subprocess.check_output(
        ["git", "archive", "--format=zip", safe_revision, "--", "*.dart", "pubspec.yaml"], cwd=ROOT,
    )
    with zipfile.ZipFile(io.BytesIO(data)) as snapshot:
        _safe_extract_zip(snapshot, directory)
    (directory / ".dart_tool").mkdir(exist_ok=True)
    shutil.copyfile(ROOT / ".dart_tool/package_config.json", directory / ".dart_tool/package_config.json")
    (directory / "analysis_options.yaml").write_text(
        "linter:\n  rules: " + json.dumps(RULES) + "\n", encoding="utf-8",
    )
    result = subprocess.run(
        [shutil.which("dart") or "dart", "analyze", "--format=json", "lib", "test"],
        cwd=directory, stdout=subprocess.PIPE, encoding="utf-8",
    )
    if result.returncode not in (0, 1, 2):
        raise RuntimeError(f"Dart could not analyze {safe_revision} with the current dependencies")
    diagnostics = json.loads(result.stdout)["diagnostics"]
    findings = set()
    for issue in diagnostics:
        if issue["severity"].lower() == "error":
            raise RuntimeError(f"Analysis of {safe_revision} failed: {issue['code']}")
        code = issue["code"].lower()
        if code in RULES:
            loc = issue["location"]
            path = Path(loc["file"]).relative_to(directory).as_posix()
            start = loc["range"]["start"]
            findings.add((path, start["line"], start["column"], code))
    return findings


def added_lints(before, after, old: Path, new: Path):
    """Match diagnostics only within unchanged lines, including line shifts."""
    existing = set()
    for path in {row[0] for row in after} & {row[0] for row in before}:
        left = (old / path).read_text(encoding="utf-8").splitlines()
        right = (new / path).read_text(encoding="utf-8").splitlines()
        if left == right:
            existing.update(row for row in before if row[0] == path)
            continue
        lines = {}
        for i, j, count in SequenceMatcher(None, left, right, autojunk=False).get_matching_blocks():
            for offset in range(count):
                lines[i + offset + 1] = j + offset + 1
        for file, line, column, rule in before:
            if file == path and line in lines:
                existing.add((path, lines[line], column, rule))
    return sorted(after - existing)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base", required=True)
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    safe_base = _validate_revision(args.base)
    output_path = _resolve_output_path(args.output)
    base = subprocess.check_output(
        ["git", "rev-parse", "--verify", "--end-of-options", safe_base + "^{commit}"],
        cwd=ROOT, text=True,
    ).strip()
    with tempfile.TemporaryDirectory(prefix="async-lints-") as tmp:
        old, new = Path(tmp).resolve() / "base", Path(tmp).resolve() / "head"
        before = analyze(base, old)
        after = analyze("HEAD", new)
        added = added_lints(before, after, old, new)
    counts = [Counter(row[3] for row in rows) for rows in (before, after, added)]
    output_path.parent.mkdir(exist_ok=True, parents=True)
    output_path.write_text("".join(f"{path}:{line}:{column} {rule}\n" for path, line, column, rule in added), encoding="utf-8")
    print("### 异步调用检查（仅供审阅）\n\n| 规则 | 基准 | 当前 | 新增位置 |\n|---|---:|---:|---:|")
    for rule in RULES:
        print(f"| {rule} | {counts[0][rule]} | {counts[1][rule]} | {counts[2][rule]} |")
    if added:
        print("\n详见 async-lints 附件。修改过的行与重命名文件可能被视为新增。")


if __name__ == "__main__":
    main()
