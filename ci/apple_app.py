"""Register an explicit iOS identifier or verify the app before distribution."""
import json
import os
import plistlib
import re
import subprocess
import sys
from pathlib import Path

from export_options import cloud_export_options


PROJECT = Path(__file__).resolve().parents[1] / "Multimeter.xcodeproj/project.pbxproj"


def validate_target(env, project):
    if env.get("GITHUB_EVENT_NAME") != "workflow_dispatch" or env.get("GITHUB_REF") != "refs/heads/main":
        raise SystemExit("Use the manual iOS workflow on main.")
    for name in ("BUNDLE_ID", "APP_STORE_CONNECT_ISSUER_ID", "APP_STORE_CONNECT_KEY_IDENTIFIER",
                 "APP_STORE_CONNECT_PRIVATE_KEY"):
        if not env.get(name, "").strip():
            raise SystemExit(f"Missing {name} in the testflight environment.")
    bundle = env["BUNDLE_ID"]
    identifiers = re.findall(r"^\s*PRODUCT_BUNDLE_IDENTIFIER\s*=\s*([^;]+);", project, re.M)
    if not re.fullmatch(r"[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+", bundle) or set(identifiers) != {bundle}:
        raise SystemExit("BUNDLE_ID must match the explicit Xcode Bundle Identifier in every configuration.")
    return bundle


def apple(group, action, *args):
    # Never echo the CLI response, team metadata, private keys or API diagnostics in public logs.
    result = subprocess.run(
        ["app-store-connect", group, action, *args, "--json", "--log-stream", "stderr", "--disable-jwt-cache"],
        capture_output=True, env={k: v for k, v in os.environ.items() if k != "CERTIFICATE_PRIVATE_KEY"},
    )
    if result.returncode:
        raise SystemExit(f"Apple {group} {action} failed. Check the team key, permissions and identifier availability.")
    try:
        return json.loads(result.stdout)
    except (ValueError, UnicodeError):
        raise SystemExit(f"Invalid Apple response for {group} {action}.") from None


def lookup(group, bundle):
    rows = apple(group, "list", "--bundle-id-identifier", bundle, "--strict-match-identifier")
    if not isinstance(rows, list) or len(rows) > 1:
        raise SystemExit("Could not verify a unique Apple resource. No changes made.")
    if not rows:
        return None
    row = rows[0]
    attrs = row.get("attributes") if isinstance(row, dict) else None
    key = "identifier" if group == "bundle-ids" else "bundleId"
    if not isinstance(attrs, dict) or attrs.get(key) != bundle or not row.get("id"):
        raise SystemExit("Apple returned a different identifier or incomplete record.")
    if group == "bundle-ids" and attrs.get("platform") not in ("IOS", "UNIVERSAL"):
        raise SystemExit("The requested identifier does not support iOS.")
    return row


def prepare_signing(env, bundle, options_path):
    """Require an App Store record for every upload. An export check never uploads."""
    mode = (env.get("UPLOAD_TESTFLIGHT"), env.get("CHECK_SIGNING"))
    if mode not in (("true", "false"), ("false", "true")):
        raise SystemExit("Choose exactly one of signing check and TestFlight upload.")
    record = lookup("bundle-ids", bundle)
    if record is None:
        raise SystemExit("Register the exact iOS App ID before signing.")
    if mode[0] == "true":
        run("verify", bundle)
    elif lookup("apps", bundle):
        print("Verified the App Store Connect record.")
    else:
        print("No matching App Store Connect record is visible. Only checking the signed export.")
    if not env.get("CERTIFICATE_PRIVATE_KEY"):
        if env.get("CREATE_SIGNING") != "true":
            raise SystemExit("Cloud signing requires permission to create signing assets.")
        # For a newly registered identifier the default App ID prefix is the Team ID.
        # Xcode must authorize the team and we check it again in the exported profile.
        options = cloud_export_options(record["attributes"].get("seedId"))
        options_path.write_bytes(plistlib.dumps(options))


def run(action, bundle):
    if action == "register":
        if lookup("bundle-ids", bundle) is None:
            apple("bundle-ids", "create", bundle, "--platform", "IOS", "--name", "Bluetooth Multimeter iOS")
            if lookup("bundle-ids", bundle) is None:
                raise SystemExit("Apple has not confirmed the new identifier. Check Identifiers before retrying.")
        print("Verified the iOS App ID.", flush=True)
        if lookup("apps", bundle) is None:
            print("No matching App Store Connect record is visible. Create it or verify access before upload.")
        else:
            print("Verified the App Store Connect record.")
    elif action == "verify":
        if lookup("apps", bundle) is None:
            raise SystemExit("Create the matching iOS app in App Store Connect before signing.")
        print("Verified the App Store Connect record.")
    else:
        raise SystemExit("Expected register or verify.")


if __name__ == "__main__":
    target = validate_target(os.environ, PROJECT.read_text())
    if len(sys.argv) == 3 and sys.argv[1] == "prepare":
        prepare_signing(os.environ, target, Path(sys.argv[2]))
    elif len(sys.argv) == 2:
        run(sys.argv[1], target)
    else:
        raise SystemExit("Expected register, verify or prepare.")
