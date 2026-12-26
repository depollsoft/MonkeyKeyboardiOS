#!/usr/bin/env python3
"""Tests for Scripts/archive-entitlements.py."""
import importlib.util
import plistlib
import platform
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location("archive_entitlements", ROOT / "Scripts/archive-entitlements.py")
MOD = importlib.util.module_from_spec(SPEC)
assert SPEC.loader is not None
SPEC.loader.exec_module(MOD)


def make_synthetic_macho(path: Path) -> None:
    """Copy a tiny real Mach-O binary so codesign can embed real entitlements on macOS."""
    source = Path("/usr/bin/true")
    shutil.copyfile(source, path)
    path.chmod(0o755)


def write_bundle_plists(app: Path, ext: Path, app_name: str = "MonkeyBoard") -> None:
    (app / "Info.plist").write_bytes(plistlib.dumps({
        "CFBundleIdentifier": MOD.APP_ID,
        "CFBundleExecutable": app_name,
        "CFBundleShortVersionString": "1.0",
        "CFBundleVersion": "100",
    }, fmt=plistlib.FMT_BINARY))
    (ext / "Info.plist").write_bytes(plistlib.dumps({
        "CFBundleIdentifier": MOD.EXTENSION_ID,
        "CFBundleExecutable": "KeyboardExtension",
        "CFBundleShortVersionString": "1.0",
        "CFBundleVersion": "100",
        "NSExtension": {"NSExtensionPointIdentifier": "com.apple.keyboard-service"},
    }, fmt=plistlib.FMT_BINARY))


class ArchiveEntitlementsTests(unittest.TestCase):
    def test_expected_entitlements_expand_prefix_for_both_targets(self) -> None:
        app = MOD.expected_entitlements(MOD.APP_ENTITLEMENTS, MOD.APP_ID, "43AWMS3YJX")
        ext = MOD.expected_entitlements(MOD.EXTENSION_ENTITLEMENTS, MOD.EXTENSION_ID, "43AWMS3YJX")
        self.assertEqual(app["application-identifier"], "43AWMS3YJX.xyz.depollsoft.monkeykeyboard")
        self.assertEqual(ext["application-identifier"], "43AWMS3YJX.xyz.depollsoft.monkeykeyboard.keyboard")
        self.assertEqual(app["com.apple.developer.team-identifier"], "43AWMS3YJX")
        self.assertEqual(ext["com.apple.developer.team-identifier"], "43AWMS3YJX")
        self.assertEqual(app["keychain-access-groups"], ["43AWMS3YJX.xyz.depollsoft.monkeykeyboard"])
        self.assertEqual(ext["keychain-access-groups"], ["43AWMS3YJX.xyz.depollsoft.monkeykeyboard"])

    @unittest.skipUnless(platform.system() == "Darwin", "codesign is macOS-only")
    def test_embed_and_verify_ipa_roundtrip_and_rejects_missing_group(self) -> None:
        with tempfile.TemporaryDirectory(prefix="monkeyboard-entitlements-test-") as tmp:
            tmp_dir = Path(tmp)
            archive = tmp_dir / "MonkeyBoard.xcarchive"
            app = archive / "Products/Applications/MonkeyBoard.app"
            ext = app / "PlugIns/KeyboardExtension.appex"
            ext.mkdir(parents=True)
            make_synthetic_macho(app / "MonkeyBoard")
            make_synthetic_macho(ext / "KeyboardExtension")
            write_bundle_plists(app, ext)

            MOD.embed_archive(archive, "43AWMS3YJX")

            app_ent = MOD.read_codesign_entitlements(app)
            ext_ent = MOD.read_codesign_entitlements(ext)
            self.assertEqual(app_ent["keychain-access-groups"], ["43AWMS3YJX.xyz.depollsoft.monkeykeyboard"])
            self.assertEqual(ext_ent["keychain-access-groups"], ["43AWMS3YJX.xyz.depollsoft.monkeykeyboard"])

            # Build an .ipa from the entitled bundles and verify verify_ipa passes.
            payload_root = tmp_dir / "ipa-src"
            (payload_root / "Payload").mkdir(parents=True)
            subprocess.run(["ditto", str(app), str(payload_root / "Payload/MonkeyBoard.app")], check=True)
            ipa = tmp_dir / "MonkeyBoard.ipa"
            subprocess.run(["ditto", "-c", "-k", "--keepParent", str(payload_root / "Payload"), str(ipa)], check=True)
            MOD.verify_ipa(ipa, "43AWMS3YJX")

            # Re-sign the extension WITHOUT keychain-access-groups (simulating the old
            # CODE_SIGNING_ALLOWED=NO -> exportArchive failure) and assert verify_ipa fails.
            broken_ext = payload_root / "Payload/MonkeyBoard.app/PlugIns/KeyboardExtension.appex"
            broken_plist = tmp_dir / "broken-ext.plist"
            broken_plist.write_bytes(plistlib.dumps({
                "application-identifier": "43AWMS3YJX.xyz.depollsoft.monkeykeyboard.keyboard",
                "com.apple.developer.team-identifier": "43AWMS3YJX",
            }, fmt=plistlib.FMT_XML))
            subprocess.run(
                ["codesign", "--force", "--sign", "-", "--entitlements", str(broken_plist), str(broken_ext)],
                check=True,
                capture_output=True,
            )
            broken_ipa = tmp_dir / "MonkeyBoard-broken.ipa"
            subprocess.run(["ditto", "-c", "-k", "--keepParent", str(payload_root / "Payload"), str(broken_ipa)], check=True)
            with self.assertRaises(SystemExit) as ctx:
                MOD.verify_ipa(broken_ipa, "43AWMS3YJX")
            self.assertIn("keychain-access-groups", str(ctx.exception))


if __name__ == "__main__":
    unittest.main()
