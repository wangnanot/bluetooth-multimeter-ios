"""Validate an iOS distribution profile and prepare an internal-only Xcode export."""
import datetime
import plistlib
import sys
import uuid
from pathlib import Path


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
        "method": "app-store-connect",
        "destination": "export",
        "teamID": team,
        "signingStyle": "manual",
        "signingCertificate": "Apple Distribution",
        "provisioningProfiles": {bundle_id: profile_id},
        "manageAppVersionAndBuildNumber": False,
        "testFlightInternalTestingOnly": True,
        "stripSwiftSymbols": True,
    }


if __name__ == "__main__":
    source, output, bundle = sys.argv[1:]
    try:
        settings = export_options(plistlib.loads(Path(source).read_bytes()), bundle)
    except (ValueError, KeyError, IndexError) as error:
        sys.exit(f"Skipping profile ({error})")
    Path(output).write_bytes(plistlib.dumps(settings))
