"""Validate an iOS distribution profile and prepare an internal-only Xcode export."""
import datetime
import plistlib
import re
import sys
import uuid
from pathlib import Path


def internal_options(team):
    return {
        "method": "app-store-connect",
        "destination": "export",
        "teamID": team,
        "manageAppVersionAndBuildNumber": False,
        "testFlightInternalTestingOnly": True,
        "stripSwiftSymbols": True,
    }


def cloud_export_options(team):
    if not isinstance(team, str) or not re.fullmatch(r"[A-Z0-9]{10}", team):
        raise SystemExit("Cannot determine signing team for this App ID.")
    return {**internal_options(team), "signingStyle": "automatic"}


def export_options(profile, bundle_id):
    team = profile["TeamIdentifier"][0]
    entitlements = profile["Entitlements"]
    if (
        entitlements.get("application-identifier") != profile["ApplicationIdentifierPrefix"][0] + "." + bundle_id
        or entitlements.get("com.apple.developer.team-identifier") != team
        or entitlements.get("get-task-allow", False)
        or "ProvisionedDevices" in profile
        or profile.get("ProvisionsAllDevices", False)
        or "iOS" not in profile["Platform"]
        or profile["ExpirationDate"] <= datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None)
    ):
        raise ValueError("This profile cannot sign the requested iOS app for distribution.")
    profile_id = profile["UUID"]
    uuid.UUID(profile_id)
    return {
        **internal_options(team),
        "signingStyle": "manual",
        "signingCertificate": "Apple Distribution",
        "provisioningProfiles": {bundle_id: profile_id},
    }


def check_export(profile, info, settings, bundle, build):
    expected = export_options(profile, bundle)
    if (
        settings.get("teamID") != expected["teamID"]
        or settings.get("testFlightInternalTestingOnly") is not True
        or settings.get("method") != "app-store-connect"
        or settings.get("destination") != "export"
        or info.get("CFBundleIdentifier") != bundle
        or info.get("CFBundleVersion") != build
    ):
        raise ValueError("Unexpected distribution identity, app or build.")


if __name__ == "__main__":
    if sys.argv[1] == "check":
        _, _, profile, info, settings, bundle, build = sys.argv
        check_export(*(plistlib.loads(Path(path).read_bytes()) for path in (profile, info, settings)),
                     bundle, build)
        sys.exit(0)
    source, output, bundle = sys.argv[1:]
    try:
        settings = export_options(plistlib.loads(Path(source).read_bytes()), bundle)
    except (ValueError, KeyError, IndexError) as error:
        sys.exit(f"Skipping profile ({error})")
    Path(output).write_bytes(plistlib.dumps(settings))
