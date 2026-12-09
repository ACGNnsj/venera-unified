#!/usr/bin/env python3
"""Regression tests for CJK-adjacent app versions in the issue policy.

Upstream reference: CyrilPeng/Venera-Next e85f89fb
("fix(issues): 识别与中文直接相连的应用版本").

The upstream fix replaced the ``\b`` word boundary with explicit ASCII
look-around, because ``\b`` treats CJK characters as word characters and
rejected a version that is glued to Chinese text. The unified tree already
carries that matcher in .github/scripts/issue_policy.py; this file keeps the
upstream matrix in a self-contained module (the sibling test module keeps its
own helpers) and extends it with punctuation, spacing and commit/revision
variants.
"""

from __future__ import annotations

import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import issue_policy as policy

LOG = "error Import 2026-11-06 10:11:12.123\nSqliteException(1): failed transaction"


def body_for(category="data", overrides=None):
    item = policy.CATEGORIES[category]
    fields = {
        policy.TYPE: item.value,
        policy.VERSION: "1.18.2+243（手机版）",
        policy.PLATFORM: "Android 手机／平板 / Android phone or tablet",
        policy.DEVICE: "小米 13，Android 16，HyperOS 3",
        policy.STEPS: "1. 打开本地入口\n2. 导入合成文件",
        policy.EXPECTED: "成功导入后应在本地列表显示",
        policy.ACTUAL: "导入后没有新增可见条目",
        item.context: "本地导入 CBZ，单个文件，总目录/漫画A/001.jpg",
        policy.DIAGNOSTIC_SOURCE: policy.PASTED,
        policy.DIAGNOSTICS: LOG,
        policy.UNAVAILABLE_REASON: "_No response_",
        policy.ALTERNATIVE: "_No response_",
        policy.CHECKLIST: "\n".join(
            f"- [X] {option}" for option in policy.AGREEMENTS
        ),
    }
    fields.update(overrides or {})
    return "\n\n".join(f"### {label}\n\n{value}" for label, value in fields.items())


class CjkVersionTests(unittest.TestCase):
    def validate_version(self, version):
        return policy.validate(
            "明确症状", body_for(overrides={policy.VERSION: version})
        )

    def test_versions_glued_to_chinese_text_are_accepted(self):
        for version in (
            "1.18.2手机版",
            "版本1.18.2",
            "关于页显示V1.18.2",
            "v1.18.2安卓版",
            "commit 4337ed6自编译",
        ):
            with self.subTest(version=version):
                result = self.validate_version(version)
                self.assertTrue(result.valid, result.missing)

    def test_versions_glued_to_ascii_word_characters_are_rejected(self):
        for version in (
            "commit effaceable",
            "build1.18.2手机版",
            "版本1.18.2beta",
            "1.18.2rc1",
        ):
            with self.subTest(version=version):
                self.assertFalse(self.validate_version(version).valid)

    def test_punctuation_around_versions_is_accepted(self):
        for version in (
            "1.18.2（手机版）",
            "版本 1.18.2",
            "1.18.2，崩溃",
            "显示 1.18.2。",
            "V1.18.2-rc.1 测试版",
        ):
            with self.subTest(version=version):
                result = self.validate_version(version)
                self.assertTrue(result.valid, result.missing)

    def test_commit_and_revision_next_to_chinese_text_are_accepted(self):
        for version in (
            "commit:4337ed6自编译",
            "revision 4337ed6 已验证",
            "自编译 commit 4337ed6bb318c22 版本",
        ):
            with self.subTest(version=version):
                result = self.validate_version(version)
                self.assertTrue(result.valid, result.missing)


if __name__ == "__main__":
    unittest.main()
