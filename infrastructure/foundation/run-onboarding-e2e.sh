#!/usr/bin/env bash
# Run on a trusted Mac with Xcode, a local Docker daemon, Node 24+, psql,
# and the disposable Foundation stack already started/reset by local.sh.
# Creates and deletes only its own simulator; never resets an existing DB.
set -euo pipefail
umask 077
cd "$(dirname "$0")"
[[ $# == 2 ]] || { echo "Usage: bash run-onboarding-e2e.sh <device-type-id> <runtime-id>" >&2; exit 2; }
[[ "$(uname -s)" == Darwin ]] || { echo "Requires a Mac with iOS Simulator" >&2; exit 1; }
root="$(cd ../.. && pwd)"
out="$(mktemp -d "${TMPDIR:-/tmp}/reel-r1d.XXXXXX")"
echo "Private execution evidence: $out"
device=""
cleanup() {
  rm -f "$out"/accounts*.json "$out"/derived/Build/Products/R1D-live.xctestrun
  if [[ -n "$device" ]]; then
    xcrun simctl shutdown "$device" >/dev/null 2>&1 || true
    xcrun simctl delete "$device" >/dev/null 2>&1 || true
  fi
}
trap cleanup EXIT
# Existing helper checks local Docker, DB marker, and loopback URL.
for n in controller ui; do
  node tests/create-onboarding-account.mjs > "$out/accounts-$n.json"
done
node tests/create-onboarding-account.mjs partial-consent > "$out/accounts-second.json"
node tests/create-onboarding-account.mjs underage > "$out/accounts-underage.json"
device="$(xcrun simctl create "Reel R1-D $(basename "$out")" "$1" "$2")"
xcrun simctl boot "$device"
xcrun simctl bootstatus "$device" -b
node --input-type=module - "$out/synthetic.png" <<'JS'
import {writeFileSync} from 'node:fs';
import {swiftPNG} from './tests/png-fixture.mjs';
writeFileSync(process.argv[2],swiftPNG());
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
# __TESTROOT__ paths are relative to the xctestrun's parent. Keep the patched
# plist beside the original and remove it immediately after the test.
source = sources[0]
dest = source.with_name("R1D-live.xctestrun")
accounts = {n: json.loads((out / f"accounts-{n}.json").read_text()) for n in ("controller", "ui", "second", "underage")}
assert len({a["publicKey"] for a in accounts.values()}) == 1
assert len({a["email"] for a in accounts.values()}) == len(accounts)
common = {"REEL_LOCAL_LIVE_REQUIRED": "1", "REEL_LOCAL_PUBLIC_KEY": accounts["ui"]["publicKey"]}
settings = {
    "ReelTests": common | {"REEL_LOCAL_TEST_EMAIL":accounts["controller"]["email"], "REEL_LOCAL_TEST_PASSWORD":accounts["controller"]["password"]},
    "ReelUITests": common | {
        f"REEL_LOCAL_UI{suffix}_{field.upper()}": accounts[account][field]
        for account, suffix in (("ui", ""), ("second", "_SECOND"), ("underage", "_UNDERAGE"))
        for field in ("email", "password")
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
        for k,v in obj.items(): visit(v,k)
    elif isinstance(obj,list):
        for v in obj: visit(v)
visit(data)
assert seen == set(settings), "both XCTest targets must receive fixture environment"
dest.write_bytes(plistlib.dumps(data))
PY
# Remove the credential-bearing xctestrun even if xcodebuild fails.
live="$out/derived/Build/Products/R1D-live.xctestrun"
test -f "$live"
set +e
xcodebuild test-without-building -xctestrun "$live" "${common[@]}" -parallel-testing-enabled NO \
  -only-testing:ReelTests/LocalOnboardingIntegrationTests/testLiveLocalVerticalSliceWhenConfigured \
  -only-testing:ReelUITests/OnboardingSmokeTests/testLiveOnboardingAndProcessRelaunchWhenConfigured \
  -only-testing:ReelUITests/OnboardingSmokeTests/testLiveUnderageWithdrawalWhenConfigured \
  -resultBundlePath "$out/Live.xcresult" > "$out/test.log" 2>&1
status=$?
set -e
rm -f "$live"
[[ "$status" == 0 ]] || { echo "Live tests failed; inspect private test.log" >&2; exit "$status"; }
xcrun xcresulttool get test-results summary --path "$out/Live.xcresult" > "$out/summary.json"
python3 - "$out/summary.json" <<'PY'
import json, sys
s=json.load(open(sys.argv[1]))
assert s["passedTests"] == 3 and s["failedTests"] == 0 and s["skippedTests"] == 0 and s["totalTestCount"] == 3, "All three live tests must actually execute and pass"
PY
node tests/verify-onboarding-ui.mjs "$out/accounts-ui.json" "$out/accounts-second.json" "$out/accounts-underage.json" > "$out/server-checkpoints.log"
echo "All live tests and independent HTTP checkpoints executed successfully. See private evidence at $out."
