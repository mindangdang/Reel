#!/usr/bin/env bash
# S4-A screen-operation live E2E (protagonist segment).
# Run on a trusted Mac with Xcode, a local Docker daemon, Node 24+,
# psql, and the disposable Foundation stack already started/reset:
#   bash infrastructure/foundation/local.sh start
#   bash infrastructure/foundation/local.sh reset
#   bash infrastructure/foundation/run-screen-e2e.sh <device-type-id> <runtime-id>
# Device/runtime ids: `xcrun simctl list devicetypes` / `list runtimes`.
# Creates and deletes only its own simulator; never resets a DB,
# never touches a linked/remote project (create-onboarding-account
# refuses non-local stacks). Synthetic account only.
#
# Scope: login -> consent/profile -> home -> inbox -> invite-link
# creation -> relaunch -> sent-invite re-entry -> sign out, all by
# screen operation, then independent HTTP checkpoints
# (verify-screen-ui.mjs). Discovery/apply/payment/meeting/group/
# reunion steps need a multi-user fixture (B/C/D + fake provider +
# clock) and are NOT_RUN by this script; see the PR matrix. The
# checkpoint contract for those steps is documented in
# ios/ReelUITests/UITestHelpers.swift (REEL_LOCAL_CHECKPOINT_BASE).
set -euo pipefail
umask 077
cd "$(dirname "$0")"
[[ $# == 2 ]] || { echo "Usage: bash run-screen-e2e.sh <device-type-id> <runtime-id>" >&2; exit 2; }
[[ "$(uname -s)" == Darwin ]] || { echo "Requires a Mac with iOS Simulator" >&2; exit 1; }
command -v xcodebuild >/dev/null || { echo "Requires Xcode" >&2; exit 1; }
command -v node >/dev/null || { echo "Requires Node 24+" >&2; exit 1; }
root="$(cd ../.. && pwd)"
out="$(mktemp -d "${TMPDIR:-/tmp}/reel-s4-screen.XXXXXX")"
echo "Private execution evidence: $out"
device=""
cleanup() {
  rm -f "$out"/accounts*.json "$out"/derived/Build/Products/S4-screen-live.xctestrun
  if [[ -n "$device" ]]; then
    xcrun simctl shutdown "$device" >/dev/null 2>&1 || true
    xcrun simctl delete "$device" >/dev/null 2>&1 || true
  fi
}
trap cleanup EXIT
# Local-stack prerequisite + synthetic protagonist account. The
# helper refuses linked projects, non-local Docker and a missing
# Foundation marker, so a wrong stack fails before any UI runs.
node tests/create-onboarding-account.mjs > "$out/accounts-ui.json"
device="$(xcrun simctl create "Reel S4 Screen $(basename "$out")" "$1" "$2")"
xcrun simctl boot "$device"
xcrun simctl bootstatus "$device" -b
node --input-type=module - "$out/synthetic.png" <<'JS'
import {writeFileSync} from 'node:fs';
import {swiftPNG} from './tests/png-fixture.mjs';
writeFileSync(process.argv[2], swiftPNG());
JS
xcrun simctl addmedia "$device" "$out/synthetic.png"
common=(-destination "platform=iOS Simulator,id=$device" CODE_SIGNING_ALLOWED=YES CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY=-)
git -C "$root" rev-parse HEAD > "$out/head.txt"
xcodebuild -version > "$out/xcode.txt"
# Keep logs and result bundles private: XCTest may log synthetic login input.
xcodebuild build-for-testing -project "$root/ios/Reel.xcodeproj" -scheme Reel -configuration Debug -derivedDataPath "$out/derived" "${common[@]}" > "$out/build.log" 2>&1
python3 - "$out" <<'PY'
import json, plistlib, sys
from pathlib import Path
out = Path(sys.argv[1])
sources = list((out / "derived/Build/Products").glob("*.xctestrun"))
assert len(sources) == 1, "expected exactly one Debug xctestrun"
source = sources[0]
dest = source.with_name("S4-screen-live.xctestrun")
account = json.loads((out / "accounts-ui.json").read_text())
settings = {
    "ReelUITests": {
        "REEL_LOCAL_LIVE_REQUIRED": "1",
        "REEL_LOCAL_PUBLIC_KEY": account["publicKey"],
        "REEL_LOCAL_UI_EMAIL": account["email"],
        "REEL_LOCAL_UI_PASSWORD": account["password"],
    },
}
data = plistlib.loads(source.read_bytes())
seen = set()
def visit(obj, name=None):
    if isinstance(obj, dict):
        target = obj.get("BlueprintName") or obj.get("TestTargetName") or name
        if target in settings and ("TestBundlePath" in obj or "TestHostPath" in obj):
            assert target not in seen, "ambiguous test target"
            obj.setdefault("EnvironmentVariables", {}).update(settings[target])
            seen.add(target)
        for k, v in obj.items():
            visit(v, k)
    elif isinstance(obj, list):
        for v in obj:
            visit(v)
visit(data)
assert seen == set(settings), "ReelUITests must receive fixture environment"
dest.write_bytes(plistlib.dumps(data))
PY
live="$out/derived/Build/Products/S4-screen-live.xctestrun"
test -f "$live"
set +e
xcodebuild test-without-building -xctestrun "$live" "${common[@]}" -parallel-testing-enabled NO \
  -only-testing:ReelUITests/ScreenOperationTests/testLiveScreenJourneyToInviteLinkAndRelaunchWhenConfigured \
  -resultBundlePath "$out/Live.xcresult" > "$out/test.log" 2>&1
status=$?
set -e
rm -f "$live"
[[ "$status" == 0 ]] || { echo "Live screen test failed; inspect private test.log" >&2; exit "$status"; }
xcrun xcresulttool get test-results summary --path "$out/Live.xcresult" > "$out/summary.json"
python3 - "$out/summary.json" <<'PY'
import json, sys
s = json.load(open(sys.argv[1]))
assert s["passedTests"] == 1 and s["failedTests"] == 0 \
    and s["skippedTests"] == 0 and s["totalTestCount"] == 1, \
    "The live screen test must actually execute and pass (no skip)"
PY
node tests/verify-screen-ui.mjs "$out/accounts-ui.json" > "$out/server-checkpoints.log"
echo "Live screen journey and independent HTTP checkpoints passed. See private evidence at $out."
