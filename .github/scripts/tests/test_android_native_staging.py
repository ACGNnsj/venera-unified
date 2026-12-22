import importlib.util
import re
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[3]
SPEC = importlib.util.spec_from_file_location(
    "build_venera_native",
    Path(__file__).resolve().parents[1] / "build_venera_native.py",
)
MODULE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(MODULE)


def find_android_job(workflow):
    match = re.search(
        r"^  Build_Android:\n(.*?)(?=^  [A-Za-z0-9_-]+:\n|\Z)",
        workflow,
        re.MULTILINE | re.DOTALL,
    )
    if match is None:
        raise AssertionError("Build_Android job not found in build.yml")
    return match.group(1)


class AndroidNativeStagingTest(unittest.TestCase):
    def setUp(self):
        self.workflow = (ROOT / ".github/workflows/build.yml").read_text(encoding="utf-8")
        self.job = find_android_job(self.workflow)

    def test_cargo_build_uses_native_workspace_manifest_and_package(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            crate = root / "native/image_transpose"
            crate.mkdir(parents=True)
            (crate / "Cargo.toml").write_text(
                '[package]\nname = "venera_transpose"\nversion.workspace = true\n',
                encoding="utf-8",
            )
            calls = []

            with patch.object(MODULE, "ROOT", root), patch.object(
                MODULE, "WORKSPACE_MANIFEST", root / "native/Cargo.toml"
            ), patch.object(MODULE, "run", side_effect=calls.append):
                MODULE.cargo_build("native/image_transpose", "aarch64-linux-android")

            self.assertEqual(
                calls,
                [
                    [
                        "cargo",
                        "build",
                        "--locked",
                        "--release",
                        "--manifest-path",
                        str(root / "native/Cargo.toml"),
                        "-p",
                        "venera_transpose",
                        "--target",
                        "aarch64-linux-android",
                    ]
                ],
            )

    def test_artifact_resolves_under_native_workspace_target(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "native/image_transpose").mkdir(parents=True)
            (root / "native/image_transpose/Cargo.toml").write_text(
                '[package]\nname = "venera_transpose"\nversion.workspace = true\n',
                encoding="utf-8",
            )
            expected = (
                root
                / "native/target/aarch64-linux-android/release/libvenera_transpose.so"
            )
            expected.parent.mkdir(parents=True)
            expected.write_text("so", encoding="utf-8")

            with patch.object(MODULE, "ROOT", root):
                resolved = MODULE.artifact(
                    "native/image_transpose", "aarch64-linux-android", ".so"
                )
            self.assertEqual(resolved, expected)

    def test_artifact_resolves_host_build_under_native_workspace_target(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "native/jpg_encode").mkdir(parents=True)
            (root / "native/jpg_encode/Cargo.toml").write_text(
                '[package]\nname = "venera_jpg_encode"\nversion.workspace = true\n',
                encoding="utf-8",
            )
            expected = root / "native/target/release/venera_jpg_encode.dll"
            expected.parent.mkdir(parents=True)
            expected.write_text("dll", encoding="utf-8")

            with patch.object(MODULE, "ROOT", root):
                resolved = MODULE.artifact("native/jpg_encode", None, ".dll")
            self.assertEqual(resolved, expected)

    def test_android_stages_every_soname_the_dart_loaders_open(self):
        referenced = set()
        for path in (ROOT / "lib").rglob("*.dart"):
            referenced.update(
                re.findall(r"libvenera_[a-z0-9_]+\.so", path.read_text(encoding="utf-8"))
            )
        self.assertTrue(referenced, "no libvenera_*.so references found under lib/")
        crates = getattr(MODULE, "ANDROID_CRATES", MODULE.CRATES)
        staged = {"lib" + MODULE.lib_name(crate) + ".so" for crate in crates}
        self.assertEqual(
            sorted(referenced - staged),
            [],
            "Android staging misses crates the Dart loaders open",
        )

    def test_cmd_android_stages_every_crate_for_every_abi(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            ndk = root / "ndk"
            toolchain = ndk / "toolchains/llvm/prebuilt/linux-x86_64/bin"
            toolchain.mkdir(parents=True)
            for triple in MODULE.ANDROID_TARGETS:
                (toolchain / (triple + "21-clang")).touch()
                (toolchain / (triple.replace("armv7-", "armv7a-") + "21-clang")).touch()

            names = {crate: MODULE.lib_name(crate) for crate in MODULE.ANDROID_CRATES}

            def fake_artifact(crate, target, ext):
                path = root / ("lib" + names[crate] + ext)
                path.write_text("so", encoding="utf-8")
                return path

            with patch.multiple(
                MODULE,
                ROOT=root,
                find_ndk=lambda: ndk,
                cargo_build=lambda crate, target=None: None,
                artifact=fake_artifact,
            ):
                MODULE.cmd_android(None)

            for abi in MODULE.ANDROID_TARGETS.values():
                for crate in MODULE.ANDROID_CRATES:
                    staged = (
                        root
                        / "android/app/src/main/jniLibs"
                        / abi
                        / ("lib" + names[crate] + ".so")
                    )
                    self.assertTrue(staged.is_file(), staged)

    def test_build_android_stages_native_libraries_before_flutter_build(self):
        stage = self.job.find("build_venera_native.py android")
        build = self.job.find("flutter build apk")
        self.assertNotEqual(stage, -1, "Build_Android never runs build_venera_native.py android")
        self.assertNotEqual(build, -1, "Build_Android has no flutter build apk step")
        self.assertLess(stage, build, "native staging must run before the APK is built")

    def test_android_ndk_install_matches_gradle_ndk_version(self):
        gradle = (ROOT / "android/app/build.gradle").read_text(encoding="utf-8")
        match = re.search(r'ndkVersion\s+"([0-9.]+)"', gradle)
        self.assertIsNotNone(match, "ndkVersion not found in android/app/build.gradle")
        self.assertIn(
            "ndk;" + match.group(1),
            self.job,
            "Build_Android must install the NDK version pinned by build.gradle",
        )


if __name__ == "__main__":
    unittest.main()
