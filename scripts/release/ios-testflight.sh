#!/usr/bin/env bash
# ios-testflight.sh: builds the Open Memex iOS release and uploads it to
# TestFlight from this Mac (Spec #248, ruling D17; WI #257).
#
# Usage:
#   scripts/release/ios-testflight.sh [--help]
#
# Run it at staging, from this Mac, after the one-time TestFlight setup in
# docs/releasing.md. It does two things:
#   1 build   cd app && flutter build ipa --release --build-name <name>
#             --build-number <number>
#             <name>   the pubspec.yaml `version:` before the `+` (the whole
#                      value when there is no `+`)
#             <number> the UTC clock of the run, `date -u +%Y%m%d.%H%M%S`
#             pubspec.yaml is only read, never edited: the build number is a
#             flag, so the committed file stays as it is.
#   2 upload  xcrun altool --upload-app --type ios --file <ipa>
#             --apiKey <key id> --apiIssuer <issuer id>
#
# The script has no CI counterpart: release.yml has no iOS job and no
# workflow reads an iOS secret. The signing and upload pieces live on this Mac.
#
# Pieces. Each of the four is read from an environment variable; when that
# variable is unset or empty, from the login keychain with
#   security find-generic-password -a open-memex -s <service> -w
# Surrounding whitespace is stripped. A variable wins over the keychain. A
# missing piece stops the script (exit 1) before any build or upload, and
# names the variable on stderr.
#
#   environment variable             keychain service
#   MEMEX_TESTFLIGHT_TEAM_ID         open-memex-testflight-team-id
#   MEMEX_TESTFLIGHT_KEY_ID          open-memex-testflight-key-id
#   MEMEX_TESTFLIGHT_ISSUER_ID       open-memex-testflight-issuer-id
#   MEMEX_TESTFLIGHT_KEY_P8_BASE64   open-memex-testflight-key-p8-base64
#
# The keychain account is always open-memex. The team id is the Apple
# Developer team. The key id and the issuer id belong to an App Store Connect
# API key (role App Manager). The .p8 piece is the base64 of the downloaded
# AuthKey .p8 file: a keychain password cannot hold its newlines reliably.
#
# Add the pieces once, from this Mac (replace the values in angle brackets):
#   security add-generic-password -a open-memex -s open-memex-testflight-team-id -w '<team id>'
#   security add-generic-password -a open-memex -s open-memex-testflight-key-id -w '<key id>'
#   security add-generic-password -a open-memex -s open-memex-testflight-issuer-id -w '<issuer id>'
#   security add-generic-password -a open-memex -s open-memex-testflight-key-p8-base64 -w "$(base64 < <the AuthKey .p8 file> | tr -d '\n')"
#
# The .p8 is decoded into a mode 0600 AuthKey_<key id>.p8 file in a temp
# directory that API_PRIVATE_KEYS_DIR names (where altool looks). An EXIT
# trap removes that directory when the script ends: after a successful
# upload, after a failed upload and after a failed build. No key material is
# printed, and the only secrets-adjacent values on a command line are the key
# id and the issuer id (the team id reaches the build too).
#
# Exit codes:
#   0  built and uploaded
#   1  a piece is missing, the pubspec has no version, the build failed or the
#      upload failed
#   2  usage error (an unknown option)
#
# Tools (found on PATH): flutter, xcrun (Xcode), security, base64, date.
set -u -o pipefail

script_name="ios-testflight"

usage() {
  # Prints the header comment above, from the title to the tools line.
  sed -n '2,/^# Tools (found on PATH)/p' "$0" | sed 's/^# \{0,1\}//'
}

die() {
  echo "$script_name: $*" >&2
  exit 1
}

while [ $# -gt 0 ]; do
  case "$1" in
    -h | --help)
      usage
      exit 0
      ;;
    *)
      echo "$script_name: unknown option: $1 (see --help)" >&2
      exit 2
      ;;
  esac
done

script_dir="$(cd "$(dirname "$0")" && pwd -P)"
app_dir="$(cd "$script_dir/../../app" 2>/dev/null && pwd -P)" ||
  die "app/ not found next to scripts/"

# The pubspec version, read only: the column-0 `version:` key, before the `+`.
pubspec="$app_dir/pubspec.yaml"
[ -f "$pubspec" ] || die "$pubspec not found"
full_version="$(sed -n 's/^version:[[:space:]]*\([^[:space:]#]*\).*$/\1/p' "$pubspec" | head -n 1 | tr -d "\"'")"
[ -n "$full_version" ] || die "no top-level version: line in the pubspec ($pubspec)"
build_name="${full_version%%+*}"
[ -n "$build_name" ] || die "the pubspec version $full_version has no name before the +"

# One piece: the env var named by $1, else the keychain service $2.
trim() { tr -d '[:space:]'; }
piece() {
  local var="$1" service="$2" value
  value="$(printf '%s' "${!var-}" | trim)"
  if [ -z "$value" ]; then
    value="$(security find-generic-password -a open-memex -s "$service" -w 2>/dev/null | trim)"
  fi
  printf '%s' "$value"
}

team_id="$(piece MEMEX_TESTFLIGHT_TEAM_ID open-memex-testflight-team-id)"
key_id="$(piece MEMEX_TESTFLIGHT_KEY_ID open-memex-testflight-key-id)"
issuer_id="$(piece MEMEX_TESTFLIGHT_ISSUER_ID open-memex-testflight-issuer-id)"
p8_base64="$(piece MEMEX_TESTFLIGHT_KEY_P8_BASE64 open-memex-testflight-key-p8-base64)"

# The values are held in shell variables from here. Take the four out of the
# environment so flutter, xcodebuild, pod and plugin build phases, and xcrun
# never inherit the key (xcodebuild turns environment into build settings).
unset MEMEX_TESTFLIGHT_TEAM_ID MEMEX_TESTFLIGHT_KEY_ID \
  MEMEX_TESTFLIGHT_ISSUER_ID MEMEX_TESTFLIGHT_KEY_P8_BASE64

missing=0
for pair in \
  "MEMEX_TESTFLIGHT_TEAM_ID:$team_id" \
  "MEMEX_TESTFLIGHT_KEY_ID:$key_id" \
  "MEMEX_TESTFLIGHT_ISSUER_ID:$issuer_id" \
  "MEMEX_TESTFLIGHT_KEY_P8_BASE64:$p8_base64"; do
  if [ -z "${pair#*:}" ]; then
    echo "$script_name: missing ${pair%%:*}: set it, or add the keychain item (see --help)" >&2
    missing=1
  fi
done
[ "$missing" = 0 ] || exit 1

work_dir=""
cleanup() {
  if [ -n "$work_dir" ]; then rm -rf "$work_dir"; fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

work_dir="$(mktemp -d "${TMPDIR:-/tmp}/ios-testflight.XXXXXX")" ||
  die "cannot make a temp directory"
chmod 700 "$work_dir"

# The key file: decoded base64, mode 0600 from the start.
keys_dir="$work_dir/keys"
mkdir "$keys_dir" || die "cannot make the key directory"
key_file="$keys_dir/AuthKey_${key_id}.p8"
(
  umask 077
  printf '%s' "$p8_base64" | base64 -d >"$key_file" 2>/dev/null ||
    printf '%s' "$p8_base64" | base64 -D >"$key_file" 2>/dev/null
) || true
chmod 600 "$key_file" 2>/dev/null
if [ ! -s "$key_file" ]; then
  die "MEMEX_TESTFLIGHT_KEY_P8_BASE64 is not base64 of a .p8 file"
fi
p8_base64=""

# The team id reaches the build as an export options plist (the upload
# method and the team) and as Flutter's signing build setting.
export_plist="$work_dir/ExportOptions.plist"
cat >"$export_plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key>
  <string>app-store-connect</string>
  <key>teamID</key>
  <string>$team_id</string>
  <key>signingStyle</key>
  <string>automatic</string>
  <key>destination</key>
  <string>export</string>
</dict>
</plist>
PLIST

build_number="$(date -u +%Y%m%d.%H%M%S)"

cd "$app_dir" || die "cannot enter $app_dir"
rm -f build/ios/ipa/*.ipa

echo "$script_name: building $build_name ($build_number)"
if ! FLUTTER_XCODE_DEVELOPMENT_TEAM="$team_id" DEVELOPMENT_TEAM="$team_id" \
  flutter build ipa --release \
  --build-name "$build_name" \
  --build-number "$build_number" \
  --export-options-plist "$export_plist"; then
  die "flutter build ipa failed"
fi

ipa=""
for candidate in build/ios/ipa/*.ipa; do
  if [ -f "$candidate" ]; then
    ipa="$app_dir/$candidate"
    break
  fi
done
[ -n "$ipa" ] || die "flutter build ipa left no .ipa in app/build/ios/ipa"

echo "$script_name: uploading $(basename "$ipa") to TestFlight"
if ! API_PRIVATE_KEYS_DIR="$keys_dir" xcrun altool --upload-app --type ios \
  --file "$ipa" --apiKey "$key_id" --apiIssuer "$issuer_id"; then
  die "the TestFlight upload failed"
fi

echo "$script_name: uploaded $build_name ($build_number); it appears in TestFlight once Apple finishes processing"
