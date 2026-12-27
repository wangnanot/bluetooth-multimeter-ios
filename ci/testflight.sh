#!/usr/bin/env bash
# Run only in the isolated GitHub-hosted release job, never on a pull request.
set -euo pipefail
umask 077

fail() { printf '%s\n' "$1" >&2; exit 1; }
# Public Actions logs should not include certificate subjects, account details or upload responses.
private_step() {
  local stage="$1"
  shift
  echo "$stage"
  if ! "$@" > "$work/step.log" 2>&1; then
    fail "$stage failed. Check the matching stage in TESTFLIGHT.md."
  fi
}
[[ "${GITHUB_EVENT_NAME:-}" == workflow_dispatch && "${GITHUB_REF:-}" == refs/heads/main ]] ||
  fail "Use the manual iOS workflow on main."
for key in BUNDLE_ID APP_STORE_CONNECT_ISSUER_ID APP_STORE_CONNECT_KEY_IDENTIFIER \
           APP_STORE_CONNECT_PRIVATE_KEY CERTIFICATE_PRIVATE_KEY RUNNER_TEMP \
           GITHUB_RUN_NUMBER GITHUB_RUN_ATTEMPT; do
  [[ -n "${!key:-}" ]] || fail "Missing $key in the testflight environment."
done
[[ "$BUNDLE_ID" =~ ^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$ ]] || fail "Invalid Bundle ID."
[[ "${RUNNER_OS:-}" == macOS ]] || fail "A GitHub-hosted Mac is required."

work="$(mktemp -d "$RUNNER_TEMP/meter.XXXXXXXX")"
chain="$work/meter.keychain-db"
profile_path=''
cleanup() {
  if [[ -n "$profile_path" ]]; then rm -f "$profile_path"; fi
  if [[ -e "$chain" ]]; then security delete-keychain "$chain" >/dev/null; fi
  rm -rf "$work"
}
trap cleanup EXIT
mkdir "$work/profiles" "$work/certs"

# Read-only preflight. The App Store Connect app must already exist, even on the first upload.
app-store-connect apps list --json --log-stream stderr --bundle-id-identifier "$BUNDLE_ID" \
  --strict-match-identifier > "$work/apps.json" 2> "$work/step.log" ||
  fail "Unable to read the app. Check the App Store Connect team key and app access."
python3 - "$work/apps.json" <<'PY'
import json, sys
with open(sys.argv[1]) as f:
    apps = json.load(f)
if not isinstance(apps, list) or len(apps) != 1:
    sys.exit("Expected one App Store Connect record matching BUNDLE_ID. Check the app and API key access.")
PY

set -- fetch-signing-files "$BUNDLE_ID" --type IOS_APP_STORE --strict-match-identifier
if [[ "${CREATE_SIGNING:-false}" == true ]]; then set -- "$@" --create; fi
private_step "Signing files" app-store-connect "$@" --profiles-dir "$work/profiles" --certificates-dir "$work/certs"
unset CERTIFICATE_PRIVATE_KEY
# Hand off the upload key to altool by file. Do not pass it to the build.
mkdir -p "$work/private_keys"
[[ "$APP_STORE_CONNECT_KEY_IDENTIFIER" =~ ^[A-Za-z0-9]+$ ]] || fail "Invalid Key ID."
printf '%s\n' "$APP_STORE_CONNECT_PRIVATE_KEY" > "$work/private_keys/AuthKey_${APP_STORE_CONNECT_KEY_IDENTIFIER}.p8"
unset APP_STORE_CONNECT_PRIVATE_KEY
private_step "Keychain" keychain initialize --path "$chain"
private_step "Certificate import" keychain add-certificates --path "$chain" --certificate "$work/certs/"*.p12

# Only this app has to be signed. Xcode 16 and later use this directory.
profile_dir="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
mkdir -p "$profile_dir"
for profile in "$work/profiles/"*.mobileprovision; do
  [[ -f "$profile" ]] || fail "No App Store profile was returned."
  security cms -D -i "$profile" > "$work/profile.plist"
  if python3 ci/export_options.py "$work/profile.plist" "$work/export.plist" "$BUNDLE_ID"; then
    team=$(/usr/libexec/PlistBuddy -c 'Print :TeamIdentifier:0' "$work/profile.plist")
    uuid=$(/usr/libexec/PlistBuddy -c 'Print :UUID' "$work/profile.plist")
    destination="$profile_dir/$uuid.mobileprovision"
    [[ ! -e "$destination" ]] || fail "Provisioning profile already exists on runner."
    profile_path="$destination"
    cp "$profile" "$profile_path"
    break
  fi
done
[[ -n "$profile_path" ]] || fail "No valid App Store distribution profile matched this app."

# Increasing across workflow runs, including a retry of the same run.
build="$GITHUB_RUN_NUMBER.$GITHUB_RUN_ATTEMPT"
archive="$work/Multimeter.xcarchive"
private_step "Archive" xcodebuild -project Multimeter.xcodeproj -scheme Multimeter -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$archive" \
  -derivedDataPath "$work/DerivedData" PRODUCT_BUNDLE_IDENTIFIER="$BUNDLE_ID" \
  DEVELOPMENT_TEAM="$team" CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY='Apple Distribution' \
  PROVISIONING_PROFILE_SPECIFIER="$uuid" CURRENT_PROJECT_VERSION="$build" archive
private_step "IPA export" xcodebuild -exportArchive -archivePath "$archive" -exportPath "$work/out" \
  -exportOptionsPlist "$work/export.plist"
ipa="$work/out/Multimeter.ipa"
[[ -s "$ipa" ]] || fail "Missing signed IPA."
cd "$work"
private_step "TestFlight upload" xcrun altool --upload-app --type ios --file "$ipa" --apiKey "$APP_STORE_CONNECT_KEY_IDENTIFIER" \
  --apiIssuer "$APP_STORE_CONNECT_ISSUER_ID"
echo "Uploaded build $build. Check processing and internal testing in App Store Connect."
