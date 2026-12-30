#!/usr/bin/env bash
# S4-A follow-up: 4-person full journey by screen operation.
# Owner Mac only (Xcode + local Docker + Node 24+ + psql), against a
# disposable Foundation stack already started/reset:
#   bash infrastructure/foundation/local.sh start
#   bash infrastructure/foundation/local.sh reset
#   bash infrastructure/foundation/run-screen-journey.sh <device-type-id> <runtime-id>
# Creates/deletes only its own 4 simulators and synthetic accounts;
# never resets a DB, never touches a linked/remote project.
#
# Four devices run ScreenJourneyTests (roles A/B/C/D) synchronized
# by tests/screen-journey-server.mjs: each stage opens only after
# all four arrived and the harness asserted real server state.
# Fixture-only steps (invite-link creation, PASS/face state, fake
# provider approval, clock shifts, worker, mutual interest) are
# documented in the server file and the PR matrix. Evidence
# (xcresult bundles with keepAlways screenshots, logs, head SHA)
# is preserved in the printed private directory; credentials and
# xctestrun env files are removed on exit.
set -euo pipefail
umask 077
cd "$(dirname "$0")"
[[ $# == 2 ]] || { echo "Usage: bash run-screen-journey.sh <device-type-id> <runtime-id>" >&2; exit 2; }
[[ "$(uname -s)" == Darwin ]] || { echo "Requires a Mac with iOS Simulator" >&2; exit 1; }
command -v xcodebuild >/dev/null || { echo "Requires Xcode" >&2; exit 1; }
command -v node >/dev/null || { echo "Requires Node 24+" >&2; exit 1; }
root="$(cd ../.. && pwd)"
out="$(mktemp -d "${TMPDIR:-/tmp}/reel-s4-journey.XXXXXX")"
echo "Private execution evidence: $out"
devices=()
server_pid=""
cleanup() {
  rm -f "$out"/account-*.json "$out"/accounts.json \
    "$out"/derived/Build/Products/S4-journey-*.xctestrun
  [[ -n "$server_pid" ]] && kill "$server_pid" >/dev/null 2>&1 || true
  for device in "${devices[@]}"; do
    xcrun simctl shutdown "$device" >/dev/null 2>&1 || true
    xcrun simctl delete "$device" >/dev/null 2>&1 || true
  done
}
trap cleanup EXIT

# Synthetic accounts A/B/C/D (auth users only; registration itself
# is a screen operation). The helper refuses non-local stacks.
for role in A B C D; do
  node tests/create-onboarding-account.mjs > "$out/account-$role.json"
done
python3 - "$out" <<'PY'
import json, sys
from pathlib import Path
out = Path(sys.argv[1])
accounts = {role: json.loads((out / f"account-{role}.json").read_text())
            for role in "ABCD"}
(out / "accounts.json").write_text(json.dumps(accounts))
PY

# Checkpoint + fixture server; prints its port on stdout.
node tests/screen-journey-server.mjs "$out/accounts.json" \
  > "$out/server.log" 2>&1 &
server_pid=$!
port=""
for _ in $(seq 1 100); do
  port="$(sed -n 's/^REEL_JOURNEY_PORT=//p' "$out/server.log" | head -1)"
  [[ -n "$port" ]] && break
  sleep 0.2
done
[[ -n "$port" ]] || { echo "Checkpoint server failed; inspect $out/server.log" >&2; exit 1; }
checkpoint="http://127.0.0.1:$port"

node --input-type=module - "$out/synthetic.png" <<'JS'
import {writeFileSync} from 'node:fs';
import {swiftPNG} from './tests/png-fixture.mjs';
writeFileSync(process.argv[2], swiftPNG());
JS
for role in A B C D; do
  device="$(xcrun simctl create "Reel S4 Journey $role $(basename "$out")" "$1" "$2")"
  devices+=("$device")
  xcrun simctl boot "$device"
  xcrun simctl bootstatus "$device" -b
  xcrun simctl addmedia "$device" "$out/synthetic.png"
  # Venue/check-in GPS: Hongdae station area, same for all roles.
  xcrun simctl location "$device" set 37.557527,126.924191 || true
done

git -C "$root" rev-parse HEAD > "$out/head.txt"
xcodebuild -version > "$out/xcode.txt"
common=(CODE_SIGNING_ALLOWED=YES CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY=-)
xcodebuild build-for-testing -project "$root/ios/Reel.xcodeproj" -scheme Reel \
  -configuration Debug -derivedDataPath "$out/derived" \
  -destination "platform=iOS Simulator,id=${devices[0]}" "${common[@]}" \
  > "$out/build.log" 2>&1

python3 - "$out" "$checkpoint" <<'PY'
import json, plistlib, sys
from pathlib import Path
out, checkpoint = Path(sys.argv[1]), sys.argv[2]
sources = [p for p in (out / "derived/Build/Products").glob("*.xctestrun")
           if not p.name.startswith("S4-journey-")]
assert len(sources) == 1, "expected exactly one Debug xctestrun"
accounts = json.loads((out / "accounts.json").read_text())
for role in "ABCD":
    data = plistlib.loads(sources[0].read_bytes())
    settings = {
        "REEL_LOCAL_LIVE_REQUIRED": "1",
        "REEL_LOCAL_PUBLIC_KEY": accounts[role]["publicKey"],
        "REEL_LOCAL_UI_EMAIL": accounts[role]["email"],
        "REEL_LOCAL_UI_PASSWORD": accounts[role]["password"],
        "REEL_JOURNEY_ROLE": role,
        "REEL_LOCAL_CHECKPOINT_BASE": checkpoint,
    }
    seen = set()
    def visit(obj, name=None):
        if isinstance(obj, dict):
            target = obj.get("BlueprintName") or obj.get("TestTargetName") or name
            if target == "ReelUITests" and ("TestBundlePath" in obj or "TestHostPath" in obj):
                assert target not in seen, "ambiguous test target"
                obj.setdefault("EnvironmentVariables", {}).update(settings)
                seen.add(target)
            for k, v in obj.items():
                visit(v, k)
        elif isinstance(obj, list):
            for v in obj:
                visit(v)
    visit(data)
    assert seen == {"ReelUITests"}, "ReelUITests must receive journey environment"
    dest = sources[0].with_name(f"S4-journey-{role}.xctestrun")
    dest.write_bytes(plistlib.dumps(data))
PY

pids=()
index=0
for role in A B C D; do
  xcodebuild test-without-building \
    -xctestrun "$out/derived/Build/Products/S4-journey-$role.xctestrun" \
    -destination "platform=iOS Simulator,id=${devices[$index]}" \
    -parallel-testing-enabled NO \
    -only-testing:ReelUITests/ScreenJourneyTests/testLiveFourPersonScreenJourneyWhenConfigured \
    -resultBundlePath "$out/Journey-$role.xcresult" "${common[@]}" \
    > "$out/test-$role.log" 2>&1 &
  pids+=($!)
  index=$((index + 1))
done
status=0
for pid in "${pids[@]}"; do
  wait "$pid" || status=1
done
rm -f "$out"/derived/Build/Products/S4-journey-*.xctestrun
[[ "$status" == 0 ]] || { echo "Journey failed; inspect private test-*.log and server.log in $out" >&2; exit 1; }
for role in A B C D; do
  xcrun xcresulttool get test-results summary \
    --path "$out/Journey-$role.xcresult" > "$out/summary-$role.json"
  python3 - "$out/summary-$role.json" "$role" <<'PY'
import json, sys
s = json.load(open(sys.argv[1]))
assert s["passedTests"] == 1 and s["failedTests"] == 0 \
    and s["skippedTests"] == 0 and s["totalTestCount"] == 1, \
    f"role {sys.argv[2]} journey must actually execute and pass (no skip)"
PY
done
grep -q "PASS screen-journey server checkpoints" "$out/server.log" \
  || { echo "Server checkpoints did not all pass; inspect $out/server.log" >&2; exit 1; }
echo "4-person screen journey passed on all devices. Evidence (xcresult + screenshots): $out"
