#!/usr/bin/env python3
"""Embed target entitlements into an unsigned .xcarchive before export and verify exported .ipa entitlements."""
import argparse
import os
import plistlib
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
APP_ID = "xyz.depollsoft.monkeykeyboard"
EXTENSION_ID = f"{APP_ID}.keyboard"
DEFAULT_TEAM_ID = "43AWMS3YJX"
APP_ENTITLEMENTS = ROOT / "App/MonkeyBoard.entitlements"
EXTENSION_ENTITLEMENTS = ROOT / "Extension/KeyboardExtension.entitlements"


def require(condition: bool, message: str) -> None:
    if not condition:
        sys.exit(message)


def expand_value(value, replacements: dict[str, str]):
    if isinstance(value, str):
        result = value
        for token, replacement in replacements.items():
            result = result.replace(token, replacement)
        return result
    if isinstance(value, list):
        return [expand_value(item, replacements) for item in value]
    if isinstance(value, dict):
        return {k: expand_value(v, replacements) for k, v in value.items()}
    return value


def expected_entitlements(source_plist: Path, bundle_id: str, team_id: str) -> dict:
    raw = plistlib.loads(source_plist.read_bytes())
    replacements = {
        "$(AppIdentifierPrefix)": f"{team_id}.",
        "$(CFBundleIdentifier)": bundle_id,
        "$(DEVELOPMENT_TEAM)": team_id,
    }
    expanded = expand_value(raw, replacements)
    expanded["application-identifier"] = f"{team_id}.{bundle_id}"
    expanded["com.apple.developer.team-identifier"] = team_id
    return expanded


def find_app_and_extension(applications_dir: Path) -> tuple[Path, Path]:
    candidates = [
        candidate
        for name in ("MonkeyBoard.app", "MonkeyKeyboard.app")
        if (candidate := applications_dir / name).is_dir()
    ]
    require(
        len(candidates) == 1,
        f"Expected exactly one app bundle (MonkeyBoard.app or MonkeyKeyboard.app) in {applications_dir}",
    )
    app = candidates[0]
    extension = app / "PlugIns/KeyboardExtension.appex"
    require(extension.is_dir(), f"Missing keyboard extension bundle at {extension}")
    return app, extension


def read_codesign_entitlements(bundle: Path) -> dict:
    proc = subprocess.run(
        ["codesign", "-d", "--entitlements", "-", "--xml", str(bundle)],
        capture_output=True,
    )
    require(
        proc.returncode == 0,
        f"Failed to read entitlements from {bundle}: {proc.stderr.decode('utf-8', errors='replace').strip()}",
    )
    require(bool(proc.stdout.strip()), f"Bundle has no embedded entitlements: {bundle}")
    return plistlib.loads(proc.stdout)


def verify_bundle_entitlements(bundle: Path, expected: dict, expected_bundle_id: str) -> dict:
    info = plistlib.loads((bundle / "Info.plist").read_bytes())
    require(
        info.get("CFBundleIdentifier") == expected_bundle_id,
        f"Unexpected CFBundleIdentifier in {bundle.name}: {info.get('CFBundleIdentifier')!r}",
    )
    actual = read_codesign_entitlements(bundle)
    for key, expected_val in expected.items():
        actual_val = actual.get(key)
        if key == "keychain-access-groups":
            require(
                isinstance(actual_val, list) and actual_val[:len(expected_val)] == expected_val,
                f"Entitlement mismatch in {bundle.name} for {key!r}: expected prefix {expected_val!r}, got {actual_val!r}",
            )
        else:
            require(
                actual_val == expected_val,
                f"Entitlement mismatch in {bundle.name} for {key!r}: expected {expected_val!r}, got {actual_val!r}",
            )
    return actual


def verify_shared_keychain_group(app_entitlements: dict, ext_entitlements: dict, team_id: str) -> None:
    expected_group = f"{team_id}.{APP_ID}"
    app_groups = app_entitlements.get("keychain-access-groups") or []
    ext_groups = ext_entitlements.get("keychain-access-groups") or []
    require(
        bool(app_groups) and app_groups[0] == expected_group,
        f"App keychain-access-groups must start with {expected_group!r}, got {app_groups!r}",
    )
    require(
        bool(ext_groups) and ext_groups[0] == expected_group,
        f"Keyboard extension keychain-access-groups must start with {expected_group!r}, got {ext_groups!r}",
    )


def embed_archive(archive: Path, team_id: str) -> None:
    require(archive.is_dir(), f"Archive not found at {archive}")
    app, extension = find_app_and_extension(archive / "Products/Applications")
    app_expected = expected_entitlements(APP_ENTITLEMENTS, APP_ID, team_id)
    ext_expected = expected_entitlements(EXTENSION_ENTITLEMENTS, EXTENSION_ID, team_id)

    with tempfile.TemporaryDirectory(prefix="monkeyboard-entitlements-") as tmp:
        tmp_dir = Path(tmp)
        ext_plist = tmp_dir / "KeyboardExtension.entitlements.plist"
        app_plist = tmp_dir / "MonkeyBoard.entitlements.plist"
        ext_plist.write_bytes(plistlib.dumps(ext_expected, fmt=plistlib.FMT_XML))
        app_plist.write_bytes(plistlib.dumps(app_expected, fmt=plistlib.FMT_XML))

        # Sign nested extension before the host app so IDEDistribution reads
        # valid embedded entitlements from both bundles during -exportArchive.
        for bundle, entitlements_file in ((extension, ext_plist), (app, app_plist)):
            proc = subprocess.run(
                ["codesign", "--force", "--sign", "-", "--entitlements", str(entitlements_file), str(bundle)],
                capture_output=True,
                text=True,
            )
            require(
                proc.returncode == 0,
                f"Failed to embed entitlements on {bundle}: {proc.stderr.strip() or proc.stdout.strip()}",
            )

    app_actual = verify_bundle_entitlements(app, app_expected, APP_ID)
    ext_actual = verify_bundle_entitlements(extension, ext_expected, EXTENSION_ID)
    verify_shared_keychain_group(app_actual, ext_actual, team_id)
    print(f"Embedded shared Keychain entitlements ({team_id}.{APP_ID}) into {archive.name}.")


def verify_ipa(ipa: Path, team_id: str) -> None:
    require(ipa.is_file(), f"IPA not found at {ipa}")
    app_expected = expected_entitlements(APP_ENTITLEMENTS, APP_ID, team_id)
    ext_expected = expected_entitlements(EXTENSION_ENTITLEMENTS, EXTENSION_ID, team_id)

    with tempfile.TemporaryDirectory(prefix="monkeyboard-verify-ipa-") as tmp:
        tmp_dir = Path(tmp)
        proc = subprocess.run(
            ["ditto", "-x", "-k", str(ipa), str(tmp_dir)],
            capture_output=True,
            text=True,
        )
        require(
            proc.returncode == 0,
            f"Failed to extract IPA {ipa}: {proc.stderr.strip() or proc.stdout.strip()}",
        )
        app, extension = find_app_and_extension(tmp_dir / "Payload")
        app_actual = verify_bundle_entitlements(app, app_expected, APP_ID)
        ext_actual = verify_bundle_entitlements(extension, ext_expected, EXTENSION_ID)
        verify_shared_keychain_group(app_actual, ext_actual, team_id)
        print(f"Verified shared Keychain entitlements ({team_id}.{APP_ID}) in {ipa.name}.")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    subparsers = parser.add_subparsers(dest="command", required=True)

    embed_parser = subparsers.add_parser("embed", help="Ad-hoc sign an unsigned .xcarchive with target entitlements")
    embed_parser.add_argument("archive", type=Path)
    embed_parser.add_argument("--team-id", default=os.environ.get("DEVELOPMENT_TEAM", DEFAULT_TEAM_ID))

    verify_parser = subparsers.add_parser("verify-ipa", help="Verify entitlements embedded in an exported .ipa")
    verify_parser.add_argument("ipa", type=Path)
    verify_parser.add_argument("--team-id", default=os.environ.get("DEVELOPMENT_TEAM", DEFAULT_TEAM_ID))

    args = parser.parse_args()
    if args.command == "embed":
        embed_archive(args.archive, args.team_id)
    elif args.command == "verify-ipa":
        verify_ipa(args.ipa, args.team_id)


if __name__ == "__main__":
    main()
