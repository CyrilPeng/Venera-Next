import importlib.util
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import textwrap
import unittest
from unittest.mock import patch
import xml.etree.ElementTree as ET
import zipfile


SPEC = importlib.util.spec_from_file_location(
    "android_tv_build", Path(__file__).resolve().parents[1] / "android_tv_build.py"
)
MODULE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(MODULE)
PUBSPEC = "name: venera_next\nversion: 1.18.2-rc.1+237\n"
ENV = {
    "GITHUB_SHA": "a" * 40,
    "GITHUB_REF": "refs/heads/main",
    "GITHUB_EVENT_NAME": "workflow_dispatch",
    "GITHUB_RUN_NUMBER": "12",
    "GITHUB_RUN_ATTEMPT": "2",
}


def manifest(metadata, abi="universal"):
    tv = metadata["flavor"] == "tv"
    label = "VeneraNext"
    if metadata.get("subtitle_test"):
        label += " Subtitle Test"
    if tv:
        label += " TV"
    features = (
        '<uses-feature android:name="android.hardware.touchscreen" android:required="false"/>'
        '<uses-feature android:name="android.software.leanback" android:required="false"/>'
        if tv else ""
    )
    banner = 'android:banner="@drawable/tv_banner"' if tv else ""
    orientation = 'android:screenOrientation="landscape"' if tv else ""
    intent = (
        '<intent-filter><action android:name="android.intent.action.MAIN"/>'
        '<category android:name="android.intent.category.LEANBACK_LAUNCHER"/></intent-filter>'
        if tv else ""
    )
    code = metadata["build_number"] * 10 + MODULE.ABI_CODES[abi]
    return (
        '<manifest xmlns:android="http://schemas.android.com/apk/res/android" '
        f'package="{metadata["package"]}" android:versionName="{metadata["base_version"]}" '
        f'android:versionCode="{code}">{features}'
        f'<application android:label="{label}" {banner}>'
        f'<provider android:authorities="{metadata["package"]}.flutter.share_provider"/>'
        f'<provider android:authorities="{metadata["package"]}.application_updates"/>'
        f'<activity android:name="{MODULE.PACKAGE}.MainActivity" android:exported="true" '
        f'android:launchMode="singleTask" {orientation}>'
        f'{intent}</activity></application></manifest>'
    )


def write_apk(path, abi="universal", pubspec=PUBSPEC):
    with zipfile.ZipFile(path, "w") as archive:
        archive.writestr("assets/flutter_assets/pubspec.yaml", pubspec)
        abis = set(MODULE.ABI_CODES) - {"universal"} if abi == "universal" else {abi}
        for item in abis:
            archive.writestr(f"lib/{item}/libapp.so", b"test fixture, not an APK")


class AndroidTvBuildTest(unittest.TestCase):
    def metadata(self, flavor="tv", env=None, *, subtitle_test=False):
        return MODULE.build_metadata(flavor, PUBSPEC, ENV if env is None else env, subtitle_test=subtitle_test)

    def test_tv_identity_is_independent_but_keeps_source_base_version(self):
        metadata = self.metadata()
        self.assertEqual(metadata["package"], MODULE.PACKAGE + ".tv")
        self.assertEqual(metadata["build_number"], 200237)
        self.assertEqual(metadata["build_label"], "build.237")
        self.assertEqual(metadata["base_version"], "1.18.2-rc.1")
        self.assertEqual(metadata["base_build_number"], 237)

    def test_mobile_keeps_original_package_build_number_and_tag_support(self):
        env = dict(ENV, GITHUB_REF="refs/tags/v1.18.2", GITHUB_EVENT_NAME="workflow_call")
        metadata = self.metadata("mobile", env)
        self.assertEqual(metadata["package"], MODULE.PACKAGE)
        self.assertEqual(metadata["build_number"], 237)

    def test_tv_supports_main_pr_and_tag_builds_without_run_number_version_drift(self):
        for ref, event in (
            ("refs/heads/main", "workflow_dispatch"),
            ("refs/tags/v1.18.2-rc.1", "push"),
            ("refs/pull/131/merge", "pull_request"),
        ):
            env = dict(ENV, GITHUB_REF=ref, GITHUB_EVENT_NAME=event)
            env.pop("GITHUB_RUN_NUMBER")
            env.pop("GITHUB_RUN_ATTEMPT")
            with self.subTest(ref=ref):
                self.assertEqual(self.metadata(env=env)["build_number"], 200237)
        self.assertEqual(self.metadata(env=dict(ENV, GITHUB_RUN_NUMBER="99999"))["build_number"], 200237)

    def test_identity_and_version_code_bounds_are_checked(self):
        with self.assertRaises(ValueError):
            self.metadata(env=dict(ENV, GITHUB_SHA="abc123"))
        with self.assertRaises(ValueError):
            self.metadata("other")
        for build in (0, 210000000, 999999999):
            with self.subTest(build=build), self.assertRaises(ValueError):
                MODULE.build_metadata("tv", PUBSPEC.replace("+237", f"+{build}"), ENV)

    def test_tv_versioning_upgrades_existing_alpha_across_all_abis(self):
        old_maximum = (100000 + 19) * 10 + 3
        current = self.metadata()
        next_build = MODULE.build_metadata("tv", PUBSPEC.replace("+237", "+238"), ENV)
        for abi in MODULE.ABI_CODES:
            code = current["build_number"] * 10 + MODULE.ABI_CODES[abi]
            self.assertGreater(code, old_maximum)
            self.assertGreater(next_build["build_number"] * 10, code)
        gradle = (Path(__file__).resolve().parents[3] / "android/app/build.gradle").read_text()
        self.assertIn(f'versionCode = flutterVersionCode.toInteger() + {MODULE.TV_BUILD_OFFSET}', gradle)

    def test_actual_manifest_contract_for_all_flavors_and_abis(self):
        for flavor in ("mobile", "tv"):
            metadata = self.metadata(flavor)
            for abi in MODULE.ABI_CODES:
                with self.subTest(flavor=flavor, abi=abi):
                    MODULE.validate_manifest(manifest(metadata, abi), metadata, abi)

    def test_subtitle_packages_and_sharing_providers_are_separate_from_stable(self):
        for flavor, suffix in (("mobile", ""), ("tv", ".tv")):
            with self.subTest(flavor=flavor):
                stable = self.metadata(flavor)
                trial = self.metadata(flavor, subtitle_test=True)
                self.assertEqual(trial["package"], MODULE.PACKAGE + ".subtitles" + suffix)
                self.assertEqual(trial["build_number"], stable["build_number"])
                for abi in MODULE.ABI_CODES:
                    self.assertTrue(MODULE.apk_filename(trial, abi).startswith("VeneraNext-SubtitleTest-"))
                    MODULE.validate_manifest(manifest(trial, abi), trial, abi)
                with self.assertRaisesRegex(ValueError, "Unexpected APK package"):
                    MODULE.validate_manifest(manifest(stable), trial, "universal")
                xml = manifest(trial)
                with self.assertRaisesRegex(ValueError, "launcher label"):
                    MODULE.validate_manifest(xml.replace(" Subtitle Test", ""), trial, "universal")
                with self.assertRaisesRegex(ValueError, "isolated sharing provider"):
                    stable_provider = stable["package"] + ".flutter.share_provider"
                    trial_provider = trial["package"] + ".flutter.share_provider"
                    MODULE.validate_manifest(xml.replace(trial_provider, stable_provider), trial, "universal")
                with self.assertRaisesRegex(ValueError, "isolated update provider"):
                    stable_provider = stable["package"] + ".application_updates"
                    trial_provider = trial["package"] + ".application_updates"
                    MODULE.validate_manifest(xml.replace(trial_provider, stable_provider), trial, "universal")

    def test_tv_manifest_rejects_isolation_and_launcher_regressions(self):
        metadata = self.metadata()
        xml = manifest(metadata)
        mutations = [
            (metadata["package"] + '"', MODULE.PACKAGE + '"'),
            ('versionCode="2002370"', 'versionCode="2370"'),
            ('versionName="1.18.2-rc.1"', 'versionName="1.18.1"'),
            ('android:exported="true"', 'android:exported="false"'),
            (MODULE.PACKAGE + ".MainActivity", MODULE.PACKAGE + ".tv.MainActivity"),
            ('android:required="false"', 'android:required="true"'),
            ("LEANBACK_LAUNCHER", "LAUNCHER"),
            ("android.intent.action.MAIN", "android.intent.action.VIEW"),
            ('android:banner="@drawable/tv_banner"', ""),
            ("VeneraNext TV", "VeneraNext"),
            ('android:screenOrientation="landscape"', ""),
            ("<application ", '<application android:debuggable="true" '),
        ]
        for old, new in mutations:
            with self.subTest(old=old), self.assertRaises(ValueError):
                MODULE.validate_manifest(xml.replace(old, new), metadata, "universal")

    def test_compiled_landscape_enum_is_accepted_but_other_values_are_rejected(self):
        metadata = self.metadata()
        xml = manifest(metadata)
        for value in ("0", "0x0"):
            MODULE.validate_manifest(xml.replace('screenOrientation="landscape"', f'screenOrientation="{value}"'), metadata, "universal")
        for value in ("1", "portrait", "-1", "sensorLandscape"):
            with self.subTest(value=value), self.assertRaises(ValueError):
                MODULE.validate_manifest(xml.replace('screenOrientation="landscape"', f'screenOrientation="{value}"'), metadata, "universal")

    def test_single_task_launch_mode_is_enforced_for_mobile_and_tv(self):
        for flavor in ("mobile", "tv"):
            metadata = self.metadata(flavor)
            xml = manifest(metadata)
            for value in ("singleTask", "2", "0x2"):
                with self.subTest(flavor=flavor, accepted=value):
                    MODULE.validate_manifest(
                        xml.replace('android:launchMode="singleTask"', f'android:launchMode="{value}"'),
                        metadata,
                        "universal",
                    )
            for value in ("singleTop", "standard", "singleInstance", "0", "1", "3"):
                with self.subTest(flavor=flavor, rejected=value), self.assertRaises(ValueError):
                    MODULE.validate_manifest(
                        xml.replace('android:launchMode="singleTask"', f'android:launchMode="{value}"'),
                        metadata,
                        "universal",
                    )
            with self.subTest(flavor=flavor, rejected="missing"), self.assertRaises(ValueError):
                MODULE.validate_manifest(
                    xml.replace('android:launchMode="singleTask"', ""),
                    metadata,
                    "universal",
                )

    def test_source_manifest_declares_single_task_and_disables_flutter_deeplinking(self):
        source = Path(__file__).resolve().parents[3] / "android/app/src/main/AndroidManifest.xml"
        root = ET.fromstring(source.read_text(encoding="utf-8"))
        application = root.find("application")
        self.assertIsNotNone(application)
        main = next(
            (
                activity
                for activity in application.findall("activity")
                if activity.get(MODULE.ANDROID + "name") in (".MainActivity", MODULE.PACKAGE + ".MainActivity")
            ),
            None,
        )
        self.assertIsNotNone(main)
        self.assertEqual(main.get(MODULE.ANDROID + "launchMode"), "singleTask")
        self.assertEqual(main.get(MODULE.ANDROID + "taskAffinity"), "")
        metadata = {
            item.get(MODULE.ANDROID + "name"): item.get(MODULE.ANDROID + "value")
            for item in main.findall("meta-data")
        }
        self.assertEqual(metadata.get("flutter_deeplinking_enabled"), "false")

    def test_mobile_manifest_rejects_tv_launcher_and_banner(self):
        metadata = self.metadata("mobile")
        tv = self.metadata()
        tv["package"] = metadata["package"]
        tv["build_number"] = metadata["build_number"]
        with self.assertRaises(ValueError):
            MODULE.validate_manifest(manifest(tv), metadata, "universal")

    def test_bundled_version_and_abis_are_checked(self):
        with tempfile.TemporaryDirectory() as directory:
            apk = Path(directory) / "fixture.apk"
            write_apk(apk)
            MODULE.validate_contents(apk, self.metadata(), "universal")
            with self.assertRaises(ValueError):
                MODULE.validate_contents(apk, self.metadata(), "arm64-v8a")
            write_apk(apk, pubspec=PUBSPEC.replace("+237", "+100012"))
            with self.assertRaises(ValueError):
                MODULE.validate_contents(apk, self.metadata(), "universal")

    def test_old_and_current_sdk_certificate_formats_are_checked(self):
        fingerprint = "b" * 64
        for prefix in ("Signer #1", "V2 Signer:", "V3 Signer:", "V3.1 Signer:"):
            with self.subTest(prefix=prefix):
                self.assertEqual(
                    MODULE.signer_fingerprints(f"{prefix} certificate SHA-256 digest: {fingerprint}\n"),
                    [fingerprint],
                )
        for output in (
            "Verifies\n",
            f"Source Stamp Signer certificate SHA-256 digest: {fingerprint}\n",
            f"Signer #1 public key SHA-256 digest: {fingerprint}\n",
            "Signer #1 certificate SHA-256 digest: abcd\n",
        ):
            with self.subTest(output=output), self.assertRaises(ValueError):
                MODULE.signer_fingerprints(output)

    def verify_fixture(self, flavor="tv", fail_last=False, fingerprint=None):
        metadata = self.metadata(flavor)
        directory = Path(f"build/app/outputs/apk/{flavor}/release")
        directory.mkdir(parents=True)
        platform = "android-tv" if flavor == "tv" else "android"
        abis = {}
        for abi in MODULE.ABI_CODES:
            path = directory / f"VeneraNext-{metadata['base_version']}-{platform}{'' if abi == 'universal' else '-' + abi}.apk"
            write_apk(path, abi)
            abis[str(path)] = abi

        def run_tool(tool, *arguments):
            abi = abis[arguments[-1]]
            if tool == "apkanalyzer":
                return manifest(metadata, abi)
            if fail_last and abi == "universal":
                raise ValueError("Invalid signature fixture")
            return "Signer #1 certificate SHA-256 digest: " + (fingerprint or MODULE.SIGNER_SHA256)

        with patch.object(MODULE, "find_tool", side_effect=lambda name, _: name), patch.object(MODULE, "run_tool", side_effect=run_tool), patch("builtins.print"):
            MODULE.verify_apks(metadata, Path("sdk"), "github-output")
        return metadata

    def test_verified_tv_artifacts_have_isolated_names_and_hash_manifest(self):
        with tempfile.TemporaryDirectory() as directory:
            original = Path.cwd()
            try:
                os.chdir(directory)
                metadata = self.verify_fixture()
                artifacts = Path("build/app/outputs/apk/tv/release")
                catalog = json.loads(Path("build/android-tv-manifest.json").read_text())
                self.assertEqual(catalog["revision"], metadata["revision"])
                self.assertEqual(len(catalog["apks"]), 4)
                for apk in catalog["apks"]:
                    self.assertTrue(apk["file"].startswith("VeneraNext-1.18.2-rc.1-android-tv"))
                    self.assertNotIn("alpha", apk["file"])
                    self.assertEqual(len(apk["sha256"]), 64)
                    self.assertEqual(apk["signer_sha256"], [MODULE.SIGNER_SHA256])
                    self.assertTrue((artifacts / apk["file"]).is_file())
                self.assertIn("apk_arm64_v8a=build/app/outputs/apk/tv/release/", Path("github-output").read_text())
            finally:
                os.chdir(original)

    def test_failed_verification_never_publishes_partial_tv_bundle(self):
        with tempfile.TemporaryDirectory() as directory:
            original = Path.cwd()
            try:
                os.chdir(directory)
                with self.assertRaises(ValueError):
                    self.verify_fixture(fail_last=True)
                self.assertFalse(Path("build/android-tv-manifest.json").exists())
                self.assertFalse(Path("github-output").exists())
            finally:
                os.chdir(original)

    def test_mobile_outputs_keep_release_collector_paths(self):
        with tempfile.TemporaryDirectory() as directory:
            original = Path.cwd()
            try:
                os.chdir(directory)
                self.verify_fixture("mobile")
                self.assertFalse(Path("build/android-tv").exists())
                output = Path("github-output").read_text()
                self.assertIn("apk_universal=build/app/outputs/apk/mobile/release/", output)
            finally:
                os.chdir(original)

    def test_different_signer_cannot_replace_existing_installations(self):
        with tempfile.TemporaryDirectory() as directory:
            original = Path.cwd()
            try:
                os.chdir(directory)
                with self.assertRaisesRegex(ValueError, "signing certificate differs"):
                    self.verify_fixture(fingerprint="b" * 64)
                self.assertFalse(Path("github-output").exists())
                self.assertFalse(Path("build/android-tv-manifest.json").exists())
            finally:
                os.chdir(original)

    def release_fixture(self):
        output = Path("outputs")
        output.mkdir()
        for flavor in ("mobile", "tv"):
            self.verify_fixture(flavor)
            shutil.copyfile(f"build/android-{flavor}-manifest.json", output / f"android-{flavor}-manifest.json")
            for apk in Path(f"build/app/outputs/apk/{flavor}/release").glob("*.apk"):
                shutil.copyfile(apk, output / apk.name)
        return output

    def test_release_requires_both_complete_flavors_and_verified_provenance(self):
        for mutation in ("none", "missing-tv", "missing-mobile", "extra", "changed-bytes", "wrong-commit", "wrong-signer", "duplicate-abi"):
            with self.subTest(mutation=mutation), tempfile.TemporaryDirectory() as directory:
                original = Path.cwd()
                try:
                    os.chdir(directory)
                    output = self.release_fixture()
                    tv = output / "VeneraNext-1.18.2-rc.1-android-tv.apk"
                    if mutation == "missing-tv":
                        tv.unlink()
                    elif mutation == "missing-mobile":
                        (output / "VeneraNext-1.18.2-rc.1-android.apk").unlink()
                    elif mutation == "extra":
                        (output / "unexpected.apk").write_bytes(b"unexpected")
                    elif mutation == "changed-bytes":
                        tv.write_bytes(b"changed")
                    elif mutation in ("wrong-commit", "wrong-signer", "duplicate-abi"):
                        path = output / "android-tv-manifest.json"
                        catalog = json.loads(path.read_text())
                        if mutation == "wrong-commit":
                            catalog["revision"] = "c" * 40
                        elif mutation == "wrong-signer":
                            catalog["apks"][0]["signer_sha256"] = ["c" * 64]
                        else:
                            catalog["apks"][0] = catalog["apks"][1]
                        path.write_text(json.dumps(catalog))
                    if mutation == "none":
                        with patch("builtins.print"):
                            MODULE.verify_release(output, PUBSPEC, ENV)
                    else:
                        with self.assertRaises((ValueError, OSError)):
                            MODULE.verify_release(output, PUBSPEC, ENV)
                finally:
                    os.chdir(original)


    @unittest.skipIf(os.name == "nt", "Linux CI executes Bash workflow gates.")
    def test_smoke_gate_requires_changed_platforms_and_rejects_failures(self):
        root = Path(__file__).resolve().parents[3]
        script = root / ".github/scripts/pr_platform_gate.sh"
        passed = {
            "CHANGES_RESULT": "success", "ANDROID_RESULT": "success",
            "WINDOWS_RESULT": "success", "DESKTOP_RESULT": "success",
            "PLATFORM_REQUIRED": "true", "DESKTOP_REQUIRED": "true",
        }
        skipped = {
            "ANDROID_RESULT": "skipped", "WINDOWS_RESULT": "skipped",
            "DESKTOP_RESULT": "skipped", "PLATFORM_REQUIRED": "false",
            "DESKTOP_REQUIRED": "false",
        }
        cases = [
            ("all required builds passed", {}, True),
            ("required desktop skipped", {"DESKTOP_RESULT": "skipped"}, False),
            ("desktop failed", {"DESKTOP_RESULT": "failure"}, False),
            ("desktop cancelled", {"DESKTOP_RESULT": "cancelled"}, False),
            ("required Android skipped", {"ANDROID_RESULT": "skipped"}, False),
            ("documentation skips builds", skipped, True),
            ("mobile only", {"DESKTOP_REQUIRED": "false", "DESKTOP_RESULT": "skipped"}, True),
            ("change detection failed", {**skipped, "CHANGES_RESULT": "failure"}, False),
            ("unexpected failure", {**skipped, "DESKTOP_RESULT": "failure"}, False),
        ]
        for name, overrides, accepted in cases:
            with self.subTest(name=name):
                result = subprocess.run(
                    ["bash", str(script)],
                    env={**os.environ, **passed, **overrides},
                    capture_output=True, text=True, encoding="utf-8", timeout=10,
                )
                self.assertEqual(result.returncode == 0, accepted, result.stdout)


if __name__ == "__main__":
    unittest.main()
