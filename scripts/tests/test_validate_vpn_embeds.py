"""Run on macOS: python3 -m unittest discover -s scripts/tests -p test_validate_vpn_embeds.py"""

import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]
VALIDATOR = ROOT / "scripts/validate-vpn-embeds.sh"
VARIANTS = ("ios", "macos", "macos-app-store")


class VPNEmbedValidationTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix="VPN embed tests ")
        self.addCleanup(temporary.cleanup)
        self.build_dir = Path(temporary.name) / "Build Products"
        self.env = dict(
            os.environ,
            TARGET_BUILD_DIR=str(self.build_dir),
            CONTENTS_FOLDER_PATH="Browser.app/Contents",
            PLUGINS_FOLDER_PATH="Browser.app/PlugIns",
            CONFIGURATION="Debug",
            AGENT_PRODUCT_NAME="DuckDuckGo VPN",
            SYSEX_BUNDLE_ID="com.duckduckgo.test.vpn.network-extension.debug",
        )

    def prepare(self, variant, configuration="Debug", plist_format=plistlib.FMT_XML):
        self.env["CONFIGURATION"] = configuration
        self.env["AGENT_PRODUCT_NAME"] = (
            "DuckDuckGo VPN App Store"
            if variant == "macos-app-store" and configuration != "Release"
            else "DuckDuckGo VPN"
        )
        suffix = {"Debug": ".debug", "CI": ".debug", "Review": ".review", "Alpha": ".alpha"}.get(
            configuration, ""
        )
        self.env["SYSEX_BUNDLE_ID"] = f"com.duckduckgo.test.vpn.network-extension{suffix}"
        if variant == "ios":
            bundles = [(self.build_dir / "Browser.app/PlugIns/PacketTunnelProvider.appex", "")]
        else:
            agent = self.build_dir / "Browser.app/Contents/Library/LoginItems" / (
                self.env["AGENT_PRODUCT_NAME"] + ".app"
            )
            extension = agent / "Contents/Library/SystemExtensions" / (
                self.env["SYSEX_BUNDLE_ID"] + ".systemextension"
            )
            bundles = [(agent, "Contents"), (extension, "Contents")]
            if variant == "macos-app-store":
                bundles += [
                    (agent / "Contents/PlugIns" / name, "Contents")
                    for name in ("NetworkProtectionAppExtension.appex", "VPNProxyExtension.appex")
                ]

        result = []
        for bundle, contents in bundles:
            plist = bundle / contents / "Info.plist"
            binary = bundle / "Contents/MacOS/VPN" if contents else bundle / "VPN"
            plist.parent.mkdir(parents=True, exist_ok=True)
            plist.write_bytes(plistlib.dumps({"CFBundleExecutable": "VPN"}, fmt=plist_format))
            binary.parent.mkdir(parents=True, exist_ok=True)
            binary.write_text("fixture binary")
            binary.chmod(0o755)
            result.append((bundle, plist, binary))
        return result

    def run_validator(self, variant):
        return subprocess.run(
            [str(VALIDATOR), variant], env=self.env, text=True, capture_output=True, timeout=10
        )

    def assert_rejected(self, variant, expected_path):
        result = self.run_validator(variant)
        self.assertNotEqual(result.returncode, 0, result.stdout)
        self.assertIn("error: VPN embed validation:", result.stderr)
        self.assertIn(str(expected_path), result.stderr)

    def test_valid_bundles_in_all_embedding_configurations(self):
        for variant in VARIANTS:
            configurations = (
                ("Debug", "Alpha Debug", "Alpha", "Release")
                if variant == "ios"
                else ("Debug", "CI", "Review", "Alpha", "Release")
            )
            for configuration in configurations:
                for plist_format in (plistlib.FMT_XML, plistlib.FMT_BINARY):
                    with self.subTest(variant=variant, configuration=configuration, format=plist_format):
                        self.prepare(variant, configuration, plist_format)
                        result = self.run_validator(variant)
                        self.assertEqual(result.returncode, 0, result.stderr)
                        self.assertIn("VPN embed validation passed", result.stdout)

    def test_each_required_bundle_must_be_embedded(self):
        for variant in VARIANTS:
            for index in range(len(self.prepare(variant))):
                with self.subTest(variant=variant, bundle=index):
                    bundle, _, _ = self.prepare(variant)[index]
                    # A built product outside the main app cannot satisfy the check.
                    products = self.build_dir / "Unembedded Products" / f"{variant}-{index}"
                    products.mkdir(parents=True)
                    shutil.move(str(bundle), str(products / bundle.name))
                    self.assert_rejected(variant, bundle)

    def test_incomplete_bundles_are_rejected(self):
        damage_cases = (
            "missing_plist", "invalid_plist", "missing_key", "empty_key", "missing_binary", "not_executable"
        )
        for variant in VARIANTS:
            for index in range(len(self.prepare(variant))):
                for damage in damage_cases:
                    with self.subTest(variant=variant, bundle=index, damage=damage):
                        _, plist, binary = self.prepare(variant)[index]
                        expected_path = plist
                        if damage == "missing_plist":
                            plist.unlink()
                        elif damage == "invalid_plist":
                            plist.write_text("not a plist")
                        elif damage == "missing_key":
                            plist.write_bytes(plistlib.dumps({}))
                        elif damage == "empty_key":
                            plist.write_bytes(plistlib.dumps({"CFBundleExecutable": ""}))
                        elif damage == "missing_binary":
                            binary.unlink()
                            expected_path = binary
                        else:
                            binary.chmod(0o644)
                            expected_path = binary
                        self.assert_rejected(variant, expected_path)

    def test_experimental_ios_does_not_require_the_vpn(self):
        self.env["CONFIGURATION"] = "Experimental"
        self.assertEqual(self.run_validator("ios").returncode, 0)

    def test_preview_flags_do_not_bypass_validation(self):
        self.env.update(ENABLE_PREVIEWS="YES", ENABLE_XOJIT_PREVIEWS="YES")
        for variant in VARIANTS:
            with self.subTest(variant=variant):
                self.assert_rejected(variant, self.build_dir)

    def test_unknown_variant_or_ios_configuration_fails(self):
        self.assertNotEqual(self.run_validator("unknown").returncode, 0)
        self.env["CONFIGURATION"] = "New Configuration"
        self.assertNotEqual(self.run_validator("ios").returncode, 0)

    def test_validator_is_the_final_phase_of_each_main_app_target(self):
        targets = {
            "iOS": {"DuckDuckGo": "ios"},
            "macOS": {
                "DuckDuckGo Privacy Browser": "macos",
                "DuckDuckGo Privacy Browser App Store": "macos-app-store",
            },
        }
        for platform, expected_targets in targets.items():
            project = ROOT / platform / f"DuckDuckGo-{platform}.xcodeproj/project.pbxproj"
            objects = json.loads(subprocess.check_output(
                ["plutil", "-convert", "json", "-o", "-", str(project)], timeout=10
            ))["objects"]
            for name, variant in expected_targets.items():
                with self.subTest(target=name):
                    target = next(value for value in objects.values()
                                  if value.get("isa") == "PBXNativeTarget" and value["name"] == name)
                    phase = objects[target["buildPhases"][-1]]
                    self.assertEqual(phase["name"], "Validate VPN Embeds")
                    self.assertEqual(phase["alwaysOutOfDate"], "1")
                    self.assertEqual(phase["shellScript"],
                                     f'"${{SRCROOT}}/../scripts/validate-vpn-embeds.sh" {variant}\n')


if __name__ == "__main__":
    unittest.main()
