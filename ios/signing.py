#!/usr/bin/env python3
"""Checks and signing settings of the App Store build, for ios/build.sh
--archive and --ipa. Run from the root of the checkout:

  python3 -I ios/signing.py options
      Prints the team of ios/ExportOptions.plist, after checking that the
      export writes a file for App Store Connect with manual signing.
  python3 -I ios/signing.py profiles
      Checks that each App Store profile ios/ExportOptions.plist names is
      installed on this Mac, belongs to the team and bundle ID, and has not
      expired. Reads the profile folders only.
  python3 -I ios/signing.py manual PBXPROJ
      Sets manual signing with those profiles and the export options'
      certificate in the Release settings of each target they name.
      ios/build.sh runs it on the build's own copy of the project and puts
      the file back after the archive.
  python3 -I ios/signing.py version ARCHIVE NAME NUMBER
      Checks that the app and each extension in the archive have that
      version and build number, and were built with the Xcode a release
      needs or a later one (ios/xcode_pin.sh).
  python3 -I ios/signing.py entitlements IPA
      Checks that the app and each extension in the IPA are signed for the
      team and carry every entitlement their .entitlements file asks for.

Exits 1 with the reason on stderr when a check fails, 2 on wrong use.
Runs on the Python 3.9 macOS ships.
"""

from __future__ import annotations

import glob
import os
import plistlib
import re
import subprocess
import sys
import tempfile
import zipfile
from datetime import datetime, timezone

OPTIONS = "ios/ExportOptions.plist"
PBXPROJ = "ios/Runner.xcodeproj/project.pbxproj"
PROFILE_FOLDERS = [
    "~/Library/MobileDevice/Provisioning Profiles",
    "~/Library/Developer/Xcode/UserData/Provisioning Profiles",
]

# One build configuration named Release, and its build settings.
RELEASE = re.compile(
    r"\t\t[0-9A-F]{24} /\* Release \*/ = \{\n\t\t\tisa = XCBuildConfiguration;\n"
    r".*?\n\t\t\tname = Release;\n\t\t\};",
    re.S,
)
BUNDLE = re.compile(r"\n\t\t\t\tPRODUCT_BUNDLE_IDENTIFIER = \"?([^\";]+)\"?;")
ENTITLEMENTS = re.compile(r"\n\t\t\t\tCODE_SIGN_ENTITLEMENTS = \"?([^\";]+)\"?;")
# A plain build setting: a name without a condition, and one value.
SETTING = re.compile(r"\n\t\t\t\t([A-Za-z_][A-Za-z0-9_]*) = \"?([^\"\n;$()]*)\"?;")
# The settings manual() replaces, conditional forms included.
SIGNING = re.compile(
    r"^\t\t\t\t\"?(?:CODE_SIGN_STYLE|CODE_SIGN_IDENTITY|PROVISIONING_PROFILE"
    r"|PROVISIONING_PROFILE_SPECIFIER|DEVELOPMENT_TEAM)(?:\[[^\]]*\])?\"? = .*;\n",
    re.M,
)


def fail(message: str) -> None:
    print(f"signing.py: {message}", file=sys.stderr)
    sys.exit(1)


def load_options() -> dict:
    with open(OPTIONS, "rb") as f:
        options = plistlib.load(f)
    if options.get("destination") != "export":
        fail(f"{OPTIONS}: destination must be export; ios/build.sh never uploads")
    if options.get("method") != "app-store-connect":
        fail(f"{OPTIONS}: method must be app-store-connect")
    if options.get("signingStyle") != "manual":
        fail(f"{OPTIONS}: signingStyle must be manual")
    if not options.get("teamID") or not options.get("signingCertificate"):
        fail(f"{OPTIONS} must name the teamID and the signingCertificate")
    if not options.get("provisioningProfiles"):
        fail(f"{OPTIONS} names no provisioningProfiles")
    return options


def installed_profiles() -> list[dict]:
    found = []
    for folder in PROFILE_FOLDERS:
        for path in sorted(glob.glob(os.path.join(os.path.expanduser(folder), "*.mobileprovision"))):
            decoded = subprocess.run(
                ["security", "cms", "-D", "-i", path], capture_output=True, check=False
            ).stdout
            try:
                found.append(plistlib.loads(decoded))
            except Exception:  # pylint: disable=broad-except
                continue
    return found


def profiles() -> None:
    options = load_options()
    team = options["teamID"]
    now = datetime.now(timezone.utc)
    installed = installed_profiles()
    for bundle, name in options["provisioningProfiles"].items():
        usable = [
            p for p in installed
            if p.get("Name") == name
            and team in p.get("TeamIdentifier", [])
            and p.get("Entitlements", {}).get("application-identifier") == f"{team}.{bundle}"
            # App Store: neither a development nor an ad hoc profile.
            and not p.get("Entitlements", {}).get("get-task-allow")
            and not p.get("ProvisionedDevices")
            and not p.get("ProvisionsAllDevices")
            and p.get("ExpirationDate", now).replace(tzinfo=timezone.utc) > now
        ]
        if not usable:
            fail(
                f"no App Store profile named \"{name}\" for {bundle} of team {team} is "
                "installed and valid. Download it from the developer account (Certificates, "
                "Identifiers & Profiles, or Xcode, Settings, Accounts, Download Manual "
                "Profiles) and open it, then run this again."
            )


def releases(text: str) -> list[tuple[re.Match, str | None]]:
    """Each Release configuration of the project, with its bundle ID."""
    found = []
    for match in RELEASE.finditer(text):
        bundle = BUNDLE.search(match.group(0))
        found.append((match, bundle.group(1) if bundle else None))
    return found


def manual(pbxproj: str) -> None:
    options = load_options()
    wanted = options["provisioningProfiles"]
    with open(pbxproj, encoding="utf-8") as f:
        text = f.read()
    blocks = releases(text)
    for bundle in wanted:
        count = sum(1 for _, b in blocks if b == bundle)
        if count != 1:
            fail(f"{pbxproj}: {count} Release configurations for {bundle}, not 1")
    out, last = [], 0
    for match, bundle in blocks:
        if bundle not in wanted:
            continue
        block = SIGNING.sub("", match.group(0))
        settings = (
            f"\t\t\t\t\"CODE_SIGN_IDENTITY[sdk=iphoneos*]\" = \"{options['signingCertificate']}\";\n"
            "\t\t\t\tCODE_SIGN_STYLE = Manual;\n"
            f"\t\t\t\tDEVELOPMENT_TEAM = {options['teamID']};\n"
            f"\t\t\t\tPROVISIONING_PROFILE_SPECIFIER = \"{wanted[bundle]}\";\n"
        )
        head = "\t\t\tbuildSettings = {\n"
        if head not in block:
            fail(f"{pbxproj}: the Release configuration of {bundle} has no build settings")
        out += [text[last:match.start()], block.replace(head, head + settings, 1)]
        last = match.end()
    out.append(text[last:])
    with open(pbxproj, "w", encoding="utf-8") as f:
        f.write("".join(out))


def lowest_xcode() -> tuple[str, int]:
    """The lowest Xcode a release is built with, as ios/xcode_pin.sh names
    it and as an Info.plist writes it (DTXcode)."""
    out = []
    for flag in ([], ["--dtxcode"]):
        result = subprocess.run(["bash", "ios/xcode_pin.sh", *flag], capture_output=True, text=True)
        if result.returncode != 0 or not result.stdout.strip():
            fail("ios/xcode_pin.sh did not name the lowest Xcode")
        out.append(result.stdout.strip())
    return out[0], int(out[1])


def version(archive: str, name: str, number: str) -> None:
    apps = glob.glob(os.path.join(archive, "Products/Applications/*.app"))
    if len(apps) != 1:
        fail(f"{archive} holds {len(apps)} apps, not 1")
    lowest, lowest_dtxcode = lowest_xcode()
    for bundle in [apps[0], *sorted(glob.glob(os.path.join(apps[0], "PlugIns/*.appex")))]:
        with open(os.path.join(bundle, "Info.plist"), "rb") as f:
            info = plistlib.load(f)
        found = (info.get("CFBundleShortVersionString"), info.get("CFBundleVersion"))
        if found != (name, number):
            fail(
                f"{os.path.relpath(bundle, archive)} has version {found[0]} ({found[1]}), "
                f"pubspec.yaml {name} ({number})"
            )
        # Xcode writes its own version into each bundle it builds: 2720 for
        # 27.2. A bundle built with an older one has the older SDK too.
        built_with = str(info.get("DTXcode") or "")
        if not built_with.isdigit() or int(built_with) < lowest_dtxcode:
            fail(
                f"{os.path.relpath(bundle, archive)} was built with Xcode {built_with or 'unknown'} (DTXcode), "
                f"SDK {info.get('DTSDKName') or 'unknown'}; a release is built with Xcode {lowest} "
                f"({lowest_dtxcode}) or later (ios/xcode_pin.sh)"
            )


def required_entitlements(bundle_id: str, team: str) -> dict:
    """The .entitlements file of the target with that bundle ID, with the
    team's prefix and the project's plain Release settings filled in."""
    with open(PBXPROJ, encoding="utf-8") as f:
        text = f.read()
    blocks = releases(text)
    settings = {"AppIdentifierPrefix": f"{team}."}
    for match, bundle in blocks:
        if bundle is None:  # the project's own Release settings
            settings.update(SETTING.findall(match.group(0)))
    for match, bundle in blocks:
        if bundle == bundle_id:
            settings.update(SETTING.findall(match.group(0)))
            path = ENTITLEMENTS.search(match.group(0))
            if not path:
                return {}
            with open(os.path.join("ios", path.group(1)), "rb") as f:
                return expand(plistlib.load(f), settings)
    fail(f"{PBXPROJ} has no Release configuration for {bundle_id}")
    return {}


def expand(value, settings: dict):
    """[value] with each $(NAME) of a plain setting filled in. Other
    references stay, and the check skips what still holds one."""
    if isinstance(value, str):
        return re.sub(r"\$\((\w+)\)", lambda m: settings.get(m.group(1), m.group(0)), value)
    if isinstance(value, list):
        return [expand(v, settings) for v in value]
    if isinstance(value, dict):
        return {k: expand(v, settings) for k, v in value.items()}
    return value


def entitlements(ipa: str) -> None:
    team = load_options()["teamID"]
    with tempfile.TemporaryDirectory() as unpacked:
        with zipfile.ZipFile(ipa) as z:
            z.extractall(unpacked)
        apps = glob.glob(os.path.join(unpacked, "Payload/*.app"))
        if len(apps) != 1:
            fail(f"{ipa} holds {len(apps)} apps, not 1")
        for bundle in [apps[0], *sorted(glob.glob(os.path.join(apps[0], "PlugIns/*.appex")))]:
            short = os.path.relpath(bundle, unpacked)
            with open(os.path.join(bundle, "Info.plist"), "rb") as f:
                bundle_id = plistlib.load(f)["CFBundleIdentifier"]
            signed = subprocess.run(
                ["codesign", "-d", "--entitlements", "-", "--xml", bundle],
                capture_output=True, check=False,
            )
            try:
                have = plistlib.loads(signed.stdout)
            except Exception:  # pylint: disable=broad-except
                fail(f"{short} has no entitlements: it is not signed")
            if have.get("com.apple.developer.team-identifier") != team:
                fail(f"{short} is not signed for team {team}")
            missing = []
            for key, value in required_entitlements(bundle_id, team).items():
                if key not in have:
                    missing.append(key)
                elif isinstance(value, list):
                    missing += [f"{key} {v}" for v in value
                                if "$(" not in v and v not in have[key]]
                elif isinstance(value, str) and "$(" not in value and have[key] != value:
                    missing.append(f"{key} {value}")
            if missing:
                fail(f"{short} lacks entitlements its target asks for: {', '.join(missing)}")


def main(args: list[str]) -> None:
    commands = {
        ("options", 0): lambda: print(load_options()["teamID"]),
        ("profiles", 0): profiles,
        ("manual", 1): lambda: manual(args[1]),
        ("version", 3): lambda: version(*args[1:]),
        ("entitlements", 1): lambda: entitlements(args[1]),
    }
    command = commands.get((args[0], len(args) - 1)) if args else None
    if command is None:
        print(__doc__, file=sys.stderr)
        sys.exit(2)
    command()


if __name__ == "__main__":
    main(sys.argv[1:])
