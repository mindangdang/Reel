#!/bin/zsh
# 연결된 아이폰에 Reel을 빌드해서 설치하고 실행한다.
#
#   ./run-on-device.sh <애플 개발자 팀 ID> [번들 ID] [Debug|Demo] [기기 ID]
#
#   팀 ID    Xcode > Settings > Accounts 에서 로그인한 계정의 팀 ID(영문·숫자 10자). 무료 계정(Personal Team)도 된다.
#   번들 ID  생략하면 프로젝트 값(app.reel.onboarding)을 쓴다. "번들 ID를 쓸 수 없다"는 서명 오류가 나면
#            그 ID가 다른 팀에 이미 등록된 것이므로, 나만 쓰는 값(예: app.reel.onboarding.<내이름>)을 넣는다.
#   빌드     Debug(기본)는 확인용 실행 인자까지 다 되고, Demo는 출시와 같은 최적화에 시연 자료만 넣은 것이다.
#   기기 ID  생략하면 지금 연결된 첫 아이폰·아이패드를 쓴다. 여러 대면 `xcrun devicectl list devices`의 Identifier를 넣는다.
#
# 아이폰은 케이블(또는 같은 와이파이)로 연결하고 잠금을 풀어 둔다. 처음이면 아이폰에서 "이 컴퓨터를 신뢰"를 누르고,
# 설정 > 개인정보 보호 및 보안 > 개발자 모드를 켠다. 무료 계정으로 처음 깔았다면 설정 > 일반 > VPN 및 기기 관리에서
# 개발자를 신뢰해야 앱이 열린다. 팀 ID와 번들 ID는 명령줄로만 넘기고 프로젝트 파일에는 적지 않는다.
set -euo pipefail
cd "$(dirname "$0")"

team=${1:?"애플 개발자 팀 ID를 첫 번째 인자로 넣어 주세요. 예: ./run-on-device.sh ABCDE12345"}
bundle=${2:-}
config=${3:-Debug}
device=${4:-}
derived=${TMPDIR:-/tmp}/reel-device-build

if [[ -z "$device" ]]; then
  list=$(mktemp)
  xcrun devicectl list devices --json-output "$list" > /dev/null
  device=$(python3 -c '
import json, sys
for d in json.load(open(sys.argv[1]))["result"]["devices"]:
    kind = d["hardwareProperties"].get("deviceType")
    if kind in ("iPhone", "iPad") and d["connectionProperties"].get("transportType"):
        print(d["identifier"])
        break
' "$list")
  rm -f "$list"
  if [[ -z "$device" ]]; then
    echo "연결된 아이폰을 찾지 못했어요. 케이블을 연결하고 잠금을 푼 뒤 다시 실행해 주세요." >&2
    exit 1
  fi
fi

settings=(DEVELOPMENT_TEAM="$team" CODE_SIGN_STYLE=Automatic)
[[ -n "$bundle" ]] && settings+=(PRODUCT_BUNDLE_IDENTIFIER="$bundle")

echo "빌드하는 중 ($config) …"
xcodebuild -project Reel.xcodeproj -scheme Reel -configuration "$config" -destination 'generic/platform=iOS' \
  -derivedDataPath "$derived" -allowProvisioningUpdates "${settings[@]}" build > "$derived.log" 2>&1 || {
  grep -E " error: |error:" "$derived.log" | sort -u | head -20 >&2
  echo "빌드에 실패했어요. 전체 기록: $derived.log" >&2
  exit 1
}

app=$(find "$derived/Build/Products/$config-iphoneos" -maxdepth 1 -name '*.app' | head -1)
id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Info.plist")
echo "설치하는 중 ($id) …"
xcrun devicectl device install app --device "$device" "$app" > /dev/null
if xcrun devicectl device process launch --device "$device" "$id" > /dev/null 2>&1; then
  echo "아이폰에서 Reel을 실행했어요."
else
  # 아이폰이 잠겨 있으면 설치는 되지만 실행은 막힌다.
  echo "설치는 끝났어요. 아이폰 잠금을 풀고 홈 화면에서 Reel을 눌러 주세요."
fi
