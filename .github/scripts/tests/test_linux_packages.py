import importlib.util
from pathlib import Path
import re
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch

SCRIPT = Path(__file__).resolve().parents[1] / "build_linux_packages.py"
spec = importlib.util.spec_from_file_location("linux_packages", SCRIPT)
packages = importlib.util.module_from_spec(spec)
spec.loader.exec_module(packages)


class LinuxPackagesTest(unittest.TestCase):
    def make_bundle(self, root, machine=62):
        bundle = root / "bundle"
        (bundle / "lib").mkdir(parents=True)
        (bundle / "data/flutter_assets").mkdir(parents=True)
        header = bytearray(20)
        header[:6] = b"\x7fELF\x02\x01"
        header[18:20] = machine.to_bytes(2, "little")
        (bundle / "venera-unified").write_bytes(header)
        (bundle / "lib/libflutter_linux_gtk.so").write_bytes(b"flutter")
        (bundle / "data/icudtl.dat").write_bytes(b"icu")
        (bundle / "data/flutter_assets/test.txt").write_text("asset")
        return bundle

    def test_rejects_wrong_architecture_and_incomplete_bundle(self):
        with tempfile.TemporaryDirectory() as temp:
            bundle = self.make_bundle(Path(temp))
            packages.validate_bundle(bundle, "x64")
            with self.assertRaises(ValueError):
                packages.validate_bundle(bundle, "arm64")
            (bundle / "data/icudtl.dat").unlink()
            with self.assertRaisesRegex(ValueError, "icudtl.dat"):
                packages.validate_bundle(bundle, "x64")

    def test_stages_all_flutter_assets_and_launcher(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            bundle = self.make_bundle(root, 183)
            appdir = root / "app with spaces.AppDir"
            packages.stage_appdir(bundle, appdir)
            packages.validate_bundle(appdir / "usr/lib/venera-unified", "arm64")
            self.assertEqual((appdir / "usr/lib/venera-unified/data/flutter_assets/test.txt").read_text(), "asset")
            self.assertTrue((appdir / "usr/lib/venera-unified/LICENSE").is_file())
            self.assertNotIn(b"\r", (appdir / "AppRun").read_bytes())
            self.assertIn('"$@"', (appdir / "AppRun").read_text())
            self.assertIn("Exec=AppRun %U", (appdir / "venera-unified.desktop").read_text())

    def test_versions_preserve_build_and_prerelease_order(self):
        self.assertEqual(packages.versions("1.16.0+225"), ("1.16.0", "225"))
        self.assertEqual(packages.versions("1.17.0-beta.2+226"), ("1.17.0~beta.2", "226"))
        self.assertEqual(packages.versions("1.17.0"), ("1.17.0", "1"))
        with self.assertRaises(ValueError):
            packages.versions("1.17.0\n%post")

    def test_rpm_filters_only_bundled_library_requirements(self):
        content = packages.rpm_spec("1.16.0", "225", {"libflutter_linux_gtk.so", "librhttp.so", "libstdc++.so.6"})
        expression = re.search(r"^%global __requires_exclude (.+)$", content, re.MULTILINE).group(1)
        self.assertNotIn("\\", expression)
        self.assertRegex("librhttp.so()(64bit)", expression)
        self.assertRegex("libflutter_linux_gtk.so()(64bit)", expression)
        self.assertRegex("libstdc++.so.6()(64bit)", expression)
        self.assertNotRegex("librhttpXso()(64bit)", expression)
        self.assertNotRegex("libgtk-3.so.0()(64bit)", expression)
        self.assertNotRegex("libc.so.6(GLIBC_2.35)(64bit)", expression)

    def test_rpm_spec_hardens_runtime_compat_and_format(self):
        content = packages.rpm_spec("1.16.0", "225", {"libflutter_linux_gtk.so"})
        self.assertIn("%global _rpmformat 4", content)
        self.assertIn("%global __provides_exclude_from ^/opt/venera-unified(-compat)?/.*$", content)
        requires_line = re.search(r"^Requires:\s*(.+)$", content, re.MULTILINE).group(1)
        for dep in (
            "gtk3",
            "webkit2gtk4.1",
            "libavif",
            "libayatana-appindicator-gtk3",
            "glib-networking",
            "glib2%{?_isa}",
        ):
            self.assertIn(dep, requires_line)
        self.assertIn('install -m755 "%{_sourcedir}/venera-unified-launcher.sh" "%{buildroot}/usr/bin/venera-unified"', content)
        self.assertIn('ln -s /usr/lib64/libgio-2.0.so.0 "%{buildroot}/opt/venera-unified-compat/libgio-2.0.so"', content)
        self.assertIn("/opt/venera-unified-compat", content)

    def test_rpm_launcher_uses_compat_dir_and_forwards_args(self):
        launcher = packages.rpm_launcher()
        self.assertTrue(launcher.startswith("#!/bin/sh\n"))
        self.assertNotIn("\r", launcher)
        self.assertIn("native_path=/opt/venera-unified-compat", launcher)
        self.assertIn('LD_LIBRARY_PATH="$native_path${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"', launcher)
        self.assertIn('exec /opt/venera-unified/venera-unified "$@"', launcher)

    def test_rpm_requirement_must_include_libavif(self):
        package = Path("venera-unified-1.16.0-225.x86_64.rpm")
        with patch.object(
            packages.subprocess,
            "run",
            return_value=SimpleNamespace(stdout="gtk3\nwebkit2gtk4.1\n"),
        ):
            with self.assertRaisesRegex(RuntimeError, "libavif"):
                packages.verify_rpm_avif_requirement(package)
        with patch.object(
            packages.subprocess,
            "run",
            return_value=SimpleNamespace(stdout="gtk3\nwebkit2gtk4.1\nlibavif\n"),
        ):
            packages.verify_rpm_avif_requirement(package)

    def test_rejects_download_checksum_mismatch(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "tool"
            path.write_bytes(b"corrupt")
            with self.assertRaisesRegex(RuntimeError, "SHA256"):
                packages.download_verified("https://example.invalid/tool", path, "0" * 64)
            self.assertFalse(path.exists())


if __name__ == "__main__":
    unittest.main()
