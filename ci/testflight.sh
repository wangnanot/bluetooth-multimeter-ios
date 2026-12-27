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
    # Only fixed diagnostic messages are safe for a public repository.
    if grep -Eiq 'cloud signing permission|cloud.managed.*denied|not permitted to sign' "$work/step.log"; then
      echo "Cloud signing permission denied."
    elif grep -Eiq 'not registered|no team found|unable to find.*team|no accounts|unable to log in' "$work/step.log"; then
      echo "Xcode could not access the signing team."
    elif grep -Eiq 'no signing certificate|no .*distribution.* certificate|certificate.*private key' "$work/step.log"; then
      echo "No usable distribution certificate."
    elif grep -Eiq 'requires a provisioning profile|no profiles for|no provisioning profiles' "$work/step.log"; then
      echo "No matching distribution profile."
    elif grep -Eiq 'agreement|contract is missing' "$work/step.log"; then
      echo "Apple agreement requires attention."
    fi
    fail "$stage failed. Check the matching stage in TESTFLIGHT.md."
  fi
}
[[ "${GITHUB_EVENT_NAME:-}" == workflow_dispatch && "${GITHUB_REF:-}" == refs/heads/main ]] ||
  fail "Use the manual iOS workflow on main."
for key in BUNDLE_ID APP_STORE_CONNECT_ISSUER_ID APP_STORE_CONNECT_KEY_IDENTIFIER \
           APP_STORE_CONNECT_PRIVATE_KEY CHECK_SIGNING UPLOAD_TESTFLIGHT RUNNER_TEMP \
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

# Preflight verifies the exact registered identifier and the release operation.
# It also verifies the App Store Connect app before any upload-mode signing.
python3 ci/apple_app.py prepare "$work/export.plist"
export_args=(-exportOptionsPlist "$work/export.plist")
key_dir="$work/private_keys"
[[ "$APP_STORE_CONNECT_KEY_IDENTIFIER" =~ ^[A-Za-z0-9]+$ ]] || fail "Invalid Key ID."
key_path="$key_dir/AuthKey_${APP_STORE_CONNECT_KEY_IDENTIFIER}.p8"
if [[ -z "${CERTIFICATE_PRIVATE_KEY:-}" ]]; then
  [[ "${CREATE_SIGNING:-false}" == true ]] || fail "Cloud signing was not enabled."
  echo "Using Xcode automatic distribution signing."
  # The build does not require a local development certificate or registered devices.
  # Xcode signs at export using the authenticated team and its cloud-managed certificate.
  archive_args=(CODE_SIGN_STYLE=Automatic CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO)
  export_args+=(-allowProvisioningUpdates -authenticationKeyPath "$key_path"
    -authenticationKeyID "$APP_STORE_CONNECT_KEY_IDENTIFIER" -authenticationKeyIssuerID "$APP_STORE_CONNECT_ISSUER_ID")
else
  set -- fetch-signing-files "$BUNDLE_ID" --type IOS_APP_STORE --strict-match-identifier --disable-jwt-cache
  if [[ "${CREATE_SIGNING:-false}" == true ]]; then set -- "$@" --create; fi
  private_step "Signing files" app-store-connect "$@" --profiles-dir "$work/profiles" --certificates-dir "$work/certs"
  private_step "Keychain" keychain initialize --path "$chain"
  private_step "Certificate import" keychain add-certificates --path "$chain" --certificate "$work/certs/"*.p12

  profile_dir="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
  mkdir -p "$profile_dir"
  for profile in "$work/profiles/"*.mobileprovision; do
    [[ -f "$profile" ]] || fail "No App Store profile was returned."
    security cms -D -i "$profile" > "$work/profile.plist"
    if python3 ci/export_options.py "$work/profile.plist" "$work/export.plist" "$BUNDLE_ID"; then
      uuid=$(/usr/libexec/PlistBuddy -c 'Print :UUID' "$work/profile.plist")
      destination="$profile_dir/$uuid.mobileprovision"
      [[ ! -e "$destination" ]] || fail "Provisioning profile already exists on runner."
      profile_path="$destination"
      cp "$profile" "$profile_path"
      break
    fi
  done
  [[ -n "$profile_path" ]] || fail "No valid App Store distribution profile matched this app."
  archive_args=(CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY='Apple Distribution' PROVISIONING_PROFILE_SPECIFIER="$uuid")
fi

# Keep credentials out of the archive build's environment and off the public logs.
mkdir -p "$key_dir"
printf '%s\n' "$APP_STORE_CONNECT_PRIVATE_KEY" > "$key_path"
unset CERTIFICATE_PRIVATE_KEY APP_STORE_CONNECT_PRIVATE_KEY
team=$(/usr/libexec/PlistBuddy -c 'Print :teamID' "$work/export.plist")
build="$GITHUB_RUN_NUMBER.$GITHUB_RUN_ATTEMPT"
archive="$work/Multimeter.xcarchive"
private_step "Archive" xcodebuild -project Multimeter.xcodeproj -scheme Multimeter -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$archive" \
  -derivedDataPath "$work/DerivedData" PRODUCT_BUNDLE_IDENTIFIER="$BUNDLE_ID" \
  DEVELOPMENT_TEAM="$team" "${archive_args[@]}" CURRENT_PROJECT_VERSION="$build" archive
private_step "IPA export" xcodebuild -exportArchive -archivePath "$archive" -exportPath "$work/out" \
  "${export_args[@]}"
ipa="$work/out/Multimeter.ipa"
[[ -s "$ipa" ]] || fail "Missing signed IPA."
private_step "IPA extraction" ditto -x -k "$ipa" "$work/extracted"
app="$work/extracted/Payload/Multimeter.app"
private_step "Code signature" codesign --verify --deep --strict "$app"
security cms -D -i "$app/embedded.mobileprovision" > "$work/signed.plist" 2>/dev/null ||
  fail "Could not read the signed distribution profile."
private_step "Signed profile" python3 ci/export_options.py check "$work/signed.plist" \
  "$app/Info.plist" "$work/export.plist" "$BUNDLE_ID" "$build"
echo "Verified the signed internal iPhone build."
if [[ "$CHECK_SIGNING" == true && "$UPLOAD_TESTFLIGHT" == false ]]; then
  echo "Signing check complete. Nothing uploaded."
  exit 0
fi
[[ "$UPLOAD_TESTFLIGHT" == true && "$CHECK_SIGNING" == false ]] || fail "Upload not enabled."
cd "$work"
private_step "TestFlight upload" xcrun altool --upload-app --type ios --file "$ipa" --apiKey "$APP_STORE_CONNECT_KEY_IDENTIFIER" \
  --apiIssuer "$APP_STORE_CONNECT_ISSUER_ID"
echo "Uploaded build $build. Check processing and internal testing in App Store Connect."
