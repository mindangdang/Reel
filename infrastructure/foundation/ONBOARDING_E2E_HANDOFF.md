# R1-D → R1-E 실행 인수인계 (PARTIAL)

기준: main `3ef6fac99c9e4730d7c559ce0cb59f6e08e4726e` (#88 merge). Gate 2a 격리 로컬 전용. R1 LOCAL_COMPLETE 및 공식 Gate 판정 없음.

## 실행 결과

| 요구사항 | 검증 유형 | 이번 변경에서 결과 |
| --- | --- | --- |
| SwiftUI 로그인 → 동의 → 지역/닉네임/소개/관심사 → PhotosPicker → 가입 완료 | REAL_UI_E2E | NOT_RUN — opt-in UI 시험 추가 |
| 앱 종료·재실행, Keychain 복원, 계정 전환 | REAL_UI_E2E | NOT_RUN — 실제 프로세스 재실행 시험 추가 |
| 서버 가입/Formation/Matching/PASS/face 및 사진, 계정별 상태 일치 | REAL_HTTP_DB | NOT_RUN — 별도 real Auth/HTTP 검사 추가; 기존 controller 시험 assertion 강화 |
| Home | REAL_UI_E2E | NOT_RUN — 현재 R1-C는 `.ready` 가입 완료 요약에 도달하며 일반 Home은 미연동. R2 데모로 우회하지 않음 |
| 중단·복구(부분 동의, 사진 reserve/upload 중단, 불명 mutation, revision 충돌, JWT 만료, 네트워크 실패) | REAL_HTTP_DB / REAL_UI_E2E | NOT_RUN — 기존 R1-B/C HTTP·mock 검사는 유지, 각 중단점 실제 UI 증거 잔여 |
| 접근 격리, 제한/미성년/삭제대기, fresh reauthentication/탈퇴, 이전 세션 철회 | REAL_HTTP_DB / REAL_UI_E2E | NOT_RUN — 기존 테스트 유지 및 controller 탈퇴 경로 재사용, UI 제한/탈퇴 별도 증거 잔여 |
| iOS unit/UI 및 Debug/Release 격리 | MOCK_UNIT_UI / build | NOT_RUN — 기존 Actions 유지; live 시험은 별도 opt-in |
| Foundation clean install/forward upgrade, R1/R2-0 회귀 | REAL_HTTP_DB | NOT_RUN — 기존 Foundation CI 유지 |
| runner shell/Node syntax, Swift parse, whitespace diff | STATIC | PASS — 원격 변경 후보의 로컬 임시 사본 검사; 컴파일이나 실행 증거가 아님 |

실행 환경: macOS arm64, Xcode 27.3. 실제 프로젝트 체크아웃은
`83f239e` (#73) 및 미추적 파일 보유로 변경하지 않았다. GitHub DNS
실패, preflight에서 pinned CLI cache·home 쓰기·loopback 할당 실패,
simctl에서 CoreSimulatorService 연결/로그 접근 거부. 최신 main 파일은
GitHub API로 읽고 별도 원격 브랜치에 반영했다. 실제 통합 결함 재현
불가로 동작 수정은 하지 않았으며, 접근성 ID만 테스트 관측용으로 추가했다.

## 재현 명령 (격리된 신뢰 Mac, 실제 사용자 데이터 금지)

```sh
npm run test:preflight -- --probe
npm exec --yes --package=supabase@3.5.0 -- supabase --version
bash infrastructure/foundation/local.sh start
# 이 Foundation 스택이 disposable 합성 데이터 전용임을 확인한 경우에만:
bash infrastructure/foundation/local.sh reset
xcrun simctl list devicetypes
xcrun simctl list runtimes
bash infrastructure/foundation/run-onboarding-e2e.sh <device-type-id> <runtime-id>
bash infrastructure/foundation/local.sh test
# 동일 격리 스택에서 upgrade, upgrade-r1a, upgrade-r1b, upgrade-r2-foundation
# 각각 실행 후 local.sh test, 완료 후 local.sh stop.
```

runner는 기존 synthetic harness 3회, 자체 생성 simulator, 실제 Photos
Picker, 기존 live XCTest와 새 UI XCTest를 사용한다. 두 시험 모두 실제
PASS 및 independent HTTP checkpoint 성공을 요구한다. private temp
directory의 head.txt, xcode.txt, Live.xcresult, summary.json,
server-checkpoints.log를 증거로 확인한다. 로그/xcresult에 합성 로그인
입력이 포함될 수 있으므로 공개 업로드 금지; 공유 시 비밀을 제거한다.
일반 macOS CI에서는 스택이 없어 live XCTest가 opt-in skip된다.
실행기 자체의 xctestrun 전달, PhotosPicker 접근성, 한국어 입력은 실제
Mac 실행에서 확인해야 한다.

## CI / 잔여 blocker

- 기존 iOS Actions에서 신규 시험 컴파일 및 기존 mock/UI/Release guard
  실행; 기존 Linux Foundation workflow에서 clean/upgrade/R1/R2 회귀 및
  실행기 정적 검사. 두 job의 live UI 성공을 주장하지 않는다.
- PR head 및 run/job은 PR checks에서 확인; 제출 시 CI 미완료. 실제
  iOS+local Docker 동시 실행 가능한 신뢰 Mac runner가 필요하다.
  공개 PR을 self-hosted 개인 Mac에서 자동 실행하도록 설정하지 않았다.
- 실제 UI 실행 후 결함을 고치고 회귀 검증, 중단/보안/탈퇴 UI와 Home
  요구사항 잔여를 닫아야 한다. R1-E는 그 실행 증거로 판정한다.
