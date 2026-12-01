#!/usr/bin/env bash
# ios-build-check.sh: the iOS build gate (Spec #248, ruling D16; WI #250).
#
# Usage:
#   scripts/ci/ios-build-check.sh
#
# Builds the iOS app for the simulator, debug and unsigned, with
#   cd app && flutter build ios --simulator --debug --no-codesign
# and then checks that the build left app/ios as committed: app/ios is kept
# in its after-build state (SwiftPM integrated, Package.resolved tracked), so
# a build that rewrites or adds a file there means the commit is stale.
# Changes outside app/ios (app/build, lib/, macos/) never fail the check.
#
# It finds app/ from its own location, so it runs from any directory. It
# needs Xcode with an iOS simulator SDK, and network on a cold build (SwiftPM
# fetches the plugins' packages).
#
# Exit codes:
#   0  the build passed and app/ios is clean
#   1  the build failed (whatever code flutter exited with); app/ios is not
#      checked
#   2  the build passed but left app/ios dirty: git status lists modified or
#      untracked files under app/ios, printed on stderr
set -uo pipefail

script_dir="$(cd "$(dirname "$0")" && pwd -P)"
app_dir="$(cd "$script_dir/../../app" && pwd -P)" || {
  echo "ios-build-check: app/ not found next to scripts/" >&2
  exit 1
}
cd "$app_dir" || exit 1

if ! flutter build ios --simulator --debug --no-codesign; then
  echo "ios-build-check: flutter build ios failed" >&2
  exit 1
fi

if ! status="$(git status --porcelain -- ios)"; then
  echo "ios-build-check: git status failed, so app/ios cannot be checked" >&2
  exit 2
fi

if [ -n "$status" ]; then
  {
    echo "ios-build-check: the build left app/ios dirty; commit app/ios in its after-build state:"
    printf '%s\n' "$status"
  } >&2
  exit 2
fi

echo "ios-build-check: the build passed and app/ios is clean"
exit 0
