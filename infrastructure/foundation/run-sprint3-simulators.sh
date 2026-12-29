#!/usr/bin/env bash
# Run against a clean, running local Foundation stack. Only disposable
# devices created by this invocation are removed.
set -euo pipefail
cd "$(dirname "$0")"
scratch=$(mktemp -d)
ids=()
remove_devices() {
  for id in "${ids[@]}"; do
    xcrun simctl shutdown "$id" 2>/dev/null || true
    xcrun simctl delete "$id" || true
  done
  ids=()
}
cleanup() {
  remove_devices
  rm -rf "$scratch"
}
trap cleanup EXIT

create_devices() {
  for slot in 1 2 3 4; do
    id=$(xcrun simctl create "Reel Sprint 3 $slot" com.apple.CoreSimulator.SimDeviceType.iPhone-17 \
      "${REEL_SIM_RUNTIME:-com.apple.CoreSimulator.SimRuntime.iOS-27-3}")
    ids+=("$id")
    xcrun simctl boot "$id"
  done
  export REEL_SPRINT3_DEVICES=$(IFS=,; echo "${ids[*]}")
}
create_devices
export REEL_SPRINT3_PRODUCTS="$scratch/Build/Products"
xcodebuild build-for-testing -project ../../ios/Reel.xcodeproj -scheme Reel \
  -destination "platform=iOS Simulator,id=${ids[0]}" -derivedDataPath "$scratch" \
  CODE_SIGNING_ALLOWED=YES CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY=- > "$scratch/build.log"
REEL_SPRINT3_SIMULATORS=1 node tests/sprint3-journey-http.mjs
# Start the cancellation journey on fresh devices. Within each journey
# the original device and its persisted journal survive the relaunch.
remove_devices
create_devices
REEL_SPRINT3_SIMULATORS=1 REEL_SPRINT3_CANCEL=1 node tests/sprint3-journey-http.mjs
