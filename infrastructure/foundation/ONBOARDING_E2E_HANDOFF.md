# R1-D → R1-E 실행 인수인계 (PARTIAL)

> **R1-E 판정 메모 (2026-12-22):** 아래 실행 기록은 그대로 유지한다.
> PARTIAL 항목(일반 Home 미연동, 중단·응답 유실 등 실제 UI 검증
> NOT_RUN)은 Owner 승인으로 R2-E/R2-F에 이관됐고, R1 판정은
> `docs/migration/06_EXECUTION_ROADMAP.md` §4.9.1을 따른다(이
> R1-E PR 병합 시 R1 `LOCAL_COMPLETE`). 이관 항목은 PASS가 아니다.

PR #89, main 기준 `3ef6fac99c9e4730d7c559ce0cb59f6e08e4726e` (#88).
Owner Mac(macOS arm64)에서 Docker Engine 29.10.2, Supabase CLI 3.5.0, Xcode 27.3
(`27C47`), iPhone 17 Simulator 및 iOS 27.3 (`24C64`)을 사용했다.

## 실행 결과

| 요구사항 | 검증 유형 | 결과 |
| --- | --- | --- |
| SwiftUI 로그인 → 동의 → 지역/닉네임/소개/관심사 → PhotosPicker → 가입 완료 | 실제 iOS / HTTP | PASS |
| 앱 종료·재실행, Keychain 복원, 다른 계정의 부분 동의와 데이터 격리 | 실제 iOS / HTTP | PASS · 가입 전후 화면 복원, 두 번째 계정에 약관 동의만 유지 |
| 가입 상태, Formation 허용, Matching/PASS/face 제한, 저장된 합성 사진 | 실제 HTTP / Storage | PASS · 저장된 PNG 2×2 및 계정별 상태 대조 |
| 미성년 계정, 새 세션으로 탈퇴 요청, 재로그인 후 삭제 대기 | 실제 iOS / HTTP | PASS · 접수 안내 및 일반 가입 API 거부 확인 |
| 비인가 접근과 이전 세션 철회, 멱등·중복 확정, JWT 만료와 refresh, revision 충돌 | 실제 HTTP / SQL | PASS · Foundation clean suite |
| 일반 Home | 실제 iOS | R1-C의 가입 완료 화면 `.ready`까지 연결되어 있으며 일반 Home 경로는 미연동 |
| 사진 reserve/upload 중단, mutation 응답 유실과 네트워크 오류 | 실제 HTTP / XCTest | 서버 사진 재시도·접근 철회와 XCTest의 전송 오류 처리 통과. 사진 예약·전송 중 앱 종료, mutation 응답 유실, revision 충돌, JWT 만료, 네트워크 연결 끊김의 실제 UI 검증은 남아 있다. |
| Debug/Release 격리와 iOS 단위/UI 회귀 | XCTest / Release 빌드 | PASS · 76건 통과, 실패 0건, 옵트인 3건 제외. Release 빌드와 Debug 전용 코드의 Release 바이너리 제외 확인. |
| Foundation clean install, 순방향 업그레이드, R1/R2-0 회귀 | 실제 HTTP / SQL | PASS · clean 및 `upgrade`, `upgrade-r1a`, `upgrade-r1b`, `upgrade-r2-foundation` 각각 전체 스위트 통과. |
| 실행기 shell/Node 구문 및 diff whitespace | 정적 검사 | PASS |

실제 E2E 실행 커밋은 `89162a76fc8634704b38caee96e89949869fea02`다.
`Live.xcresult`에 controller 1건과 SwiftUI 2건의 통과(실패 0건,
건너뜀 0건)가 기록됐으며, 별도 HTTP 검사도 성공했다. 실행 증거는
Owner Mac 비공개 디렉터리 `reel-r1d.4L3qxk`에 있다.

첫 실제 실행에서 iOS 27의 PhotosPicker가 사진을 `Image`로 노출해
`Cell` 검색이 실패했다. 실제 선택기에서 이미지와 이전 런타임의 셀을
찾으며, 저장된 PNG가 2×2인지 별도 HTTP 검사에서 확인해 합성 픽스처를
식별한다. 필수 동의와 재인증 확인은 버튼을 실제로 누른 뒤 현재 화면이
유지되는지 검증한다.

## 재현 명령

아래 명령은 합성 데이터 전용 Foundation 스택에 실행한다. 스택 ID는
`reel-gate2a-foundation`, HTTP와 PostgreSQL 포트는 각각 55321, 55322다.
Docker 소켓, PostgreSQL 공유 메모리 또는 CoreSimulator를 샌드박스가
차단하면 해당 로컬 명령에 실행 승인을 받아 재시도한다.

```sh
npm exec --yes --package=supabase@3.5.0 -- supabase --version
npm run test:preflight -- --probe
bash infrastructure/foundation/local.sh start
# 전용 합성 스택을 확인한 후
bash infrastructure/foundation/local.sh reset
xcrun simctl list devicetypes
xcrun simctl list runtimes
bash infrastructure/foundation/run-onboarding-e2e.sh \
  com.apple.CoreSimulator.SimDeviceType.iPhone-17 com.apple.CoreSimulator.SimRuntime.iOS-27-3
bash infrastructure/foundation/local.sh test
for phase in upgrade upgrade-r1a upgrade-r1b upgrade-r2-foundation; do
  bash infrastructure/foundation/local.sh "$phase" || exit
  bash infrastructure/foundation/local.sh test || exit
done
bash infrastructure/foundation/local.sh stop
```

실행기는 합성 계정 네 개와 전용 Simulator를 생성한다. 실제 controller
XCTest 1개와 UI XCTest 2개가 모두 실행되어 통과하고, 뒤이어 독립
Auth/PostgREST/Storage 검사가 성공해야 실행기가 성공한다. 테스트가
끝나면 계정 파일, 수정한 xctestrun과 전용 Simulator를 정리한다.
`head.txt`, `xcode.txt`, `Live.xcresult`, `summary.json`,
`server-checkpoints.log`는 Mac의 비공개 임시 디렉터리에서 확인할 수
있다. 로그인 입력이 들어갈 수 있는 로그와 xcresult는 공개 업로드에서
제외한다.

GitHub의 일반 iOS 워크플로는 스택 없이 실행되므로 실제 E2E 3개는
옵트인으로 남는다. R1-D 증거는 R1-E 정합화 입력이다. R1의
`LOCAL_COMPLETE`는 R1-E 정합화 이후에 판단한다.
