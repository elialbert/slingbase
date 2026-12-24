#!/usr/bin/env bash
# Everything CI checks, in order. GitHub Actions runs exactly this; on the Mac
# mini, heavy steps go through buildq (used only when it is on PATH).
#
#   scripts/ci.sh
# Optional isolation: SIM_NAME, SIM_TYPE, DERIVED_DATA_PATH, XCODE_JOBS, PARALLEL_TESTING_ENABLED
# (default NO: the one booted simulator is reused, no clone simulators are cold-booted).
#
# 1. SlingCore and CyclerCore tests (swift test, on macOS), and the sweep of
#    generated systems again optimised, over 2000 seeds (a debug build looks at 16).
# 2. The app's unit tests on a throwaway iPhone simulator, deleted afterwards.
# 3. A build for a real iPhone, unsigned, to catch device-only errors.
set -euo pipefail
cd "$(dirname "$0")/.."

DERIVED="${DERIVED_DATA_PATH:-$PWD/.derived}"
SIM_NAME="${SIM_NAME:-slingbase-ci-${GITHUB_RUN_ID:-local}-$$}"
JOBS="${XCODE_JOBS:-4}"

step() { printf '\n==> %s\n' "$*"; }

# Runs a command through buildq when available (the mini), directly otherwise.
queued() {
  if command -v buildq >/dev/null 2>&1; then buildq --short "$@"; else "$@"; fi
}

# The newest iPhone device type installed, unless SIM_TYPE is set.
pick_sim_type() {
  [ -n "${SIM_TYPE:-}" ] && { echo "$SIM_TYPE"; return; }
  xcrun simctl list devicetypes \
    | sed -n 's/^\(iPhone [0-9][0-9]*\( Pro\)\{0,1\}\) (com\.apple.*/\1/p' \
    | sort -t' ' -k2,2n -k3,3r | tail -1
}

step "Generate the Xcode project"
xcodegen generate --quiet

step "SlingCore and CyclerCore tests"
queued swift test --package-path SlingCore --scratch-path build/slingcore

step "Every seed gives a good system"
queued swift test -c release -Xswiftc -enable-testing --package-path SlingCore --scratch-path build/slingcore-release --filter SystemTests

SIM_TYPE="$(pick_sim_type)"
[ -n "$SIM_TYPE" ] || { echo "error: no iPhone simulator device type found" >&2; exit 1; }
step "App unit tests on a fresh $SIM_TYPE simulator"
UDID="$(xcrun simctl create "$SIM_NAME" "$SIM_TYPE")"
trap 'xcrun simctl shutdown "$UDID" >/dev/null 2>&1 || true; xcrun simctl delete "$UDID" >/dev/null 2>&1 || true' EXIT
queued xcodebuild test \
  -project Slingbase.xcodeproj -scheme Slingbase \
  -destination "platform=iOS Simulator,id=$UDID" \
  -derivedDataPath "$DERIVED" \
  -jobs "$JOBS" \
  -parallel-testing-enabled "${PARALLEL_TESTING_ENABLED:-NO}" \
  CODE_SIGNING_ALLOWED=NO

step "Unsigned build for iPhone"
queued xcodebuild build \
  -project Slingbase.xcodeproj -scheme Slingbase \
  -destination "generic/platform=iOS" \
  -derivedDataPath "$DERIVED" \
  -jobs "$JOBS" \
  CODE_SIGNING_ALLOWED=NO

step "All checks passed"
