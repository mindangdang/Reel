# Phase 1.5 동결 게이트 재검증 (freeze-gate-closure)

- 판정일: 2026-12-20
- 기준선 SHA: main `9d7534dba6e41d0113b49ca7a8fd8a794b28d432`
- 브랜치: `phase1-5/freeze-gate-closure`
- 선행 판정: [phase1-5-gate.md](phase1-5-gate.md) (기준선 `96614cc`, Phase 2A 진입 BLOCKED). 이 문서가 후속 판정으로 대체한다.
- 디자인 자산 정리: [design-cleanup.md](design-cleanup.md)

## 1. 기준선 확인

| PR | 상태 | head | 병합 |
|---|---|---|---|
| #50 Phase 1.5 결정 반영 | merged | `b4fa397` | main `96614cc` |
| #51 Phase 1.5 게이트 판정 + RM-01 삭제 | merged | `9a13c71` | 2026-12-20 |
| #52 Phase 2A 웹·공급자 인벤토리 | merged | `f17e4a7` | 2026-12-20 |
| #53 Phase 2A API 계약 인벤토리 | merged | `05f6408` | 2026-12-20 |

최신 main `9d7534d`에서 분기했다. A1 DB 의존성 그래프 분석(Codex 별도 브랜치)은 기다리지 않았고, A1~A3 산출물(DB 그래프·API 계약·웹/공급자 인벤토리)은 수정하지 않았다.

## 2. OD 차단 Phase 표기 정합성

근본 원인은 두 문서가 서로 다른 정본을 선언한 것이었다(01 "차단 Phase는 이 표가 정본" vs 05 "01 역인덱스에 정정 반영"). 표기 규약을 통일했다: Phase 번호는 Phase 진입 차단, `작업:` 뒤 Task ID는 그 작업만 차단, 결정 시점과 차단 Phase를 구분한다. 01 §5.2와 05 §9는 동일 표기를 유지한다.

기존 불일치 11건 수정 전후 (`OD-ID | 기존 표기 (01 / 05) | 수정 표기 | 관련 Task | 수정 근거`):

| OD | 기존 표기 (01 / 05) | 수정 표기 | 관련 Task | 수정 근거 |
|---|---|---|---|---|
| OD-03 | 3, 4, 5 / 3, 5 | Phase 3, 5 (작업: 4-1) | 2B-04, 3-6, 4-1, 5-1 | Phase 4는 진입 차단이 아니라 4-1 작업 차단. Phase 표 진입 차단(3·5)과 일치 |
| OD-04 | 4, 6 / 6 | Phase 4, 6 (작업: 5-5, 6-4) | 5-5, 6-4 | 엄격한 쪽(01) 유지. 환영 크레딧 지급 Task 배치(Phase 4 vs 6-4)는 OWNER_ACTION이며 결정 전까지 완화하지 않음 |
| OD-05 | 3 / 7 | 작업: 3-2, 7-1 | 3-2, 7-1 | 01은 SMS 공급자 계약, 05는 웹 인증 잔여만 본 것. 둘 다 작업 차단 |
| OD-13 | 3, 6 / 6 | Phase 6 (작업: 3-5, 3-9, 6-2) | 2B-09, 3-5, 3-9, 6-2 | 프로필/AI 사진 기초는 Phase 3 전 결정, Moment 보존표는 Phase 6 |
| OD-14 | 3, 8 / 8 | Phase 8 (작업: 3-7, 8-4) | 3-7, 8-4 | 삭제 cascade는 Phase 3 전 결정, 운영 보존은 Phase 8 |
| OD-15 | 6, 7, 9 / 9 | 작업: 7-2, 9-3 (언어 범위 결정 마감 Phase 6 전) | 7-2, 9-3 | 결정 시점(6 전)과 차단(7-2, 9-3) 분리 |
| OD-16 | 3, 4, 9 / 3, 9 | Phase 3, 9 (작업: 2C-07, 4-5) | 2C-07, 3-6, 4-5, 9-3 | 01의 "4"는 4-5 작업, 05는 2C-07/4-5 누락 |
| OD-18 | 3, 4, 9 / 9 | 작업: 3-1, 4-5, 4-7, 9-3 | 3-1, 4-5, 4-7, 9-3 | 개발용 ID와 정식 ID 결정 분리. Phase 진입 차단 아님 |
| OD-19 | 7, 8 / 2B, 7, 8 | Phase 7, 8 | 2B-07(결정), 7-1~7-3 | 2B는 결정 수행 Phase이지 차단이 아님 |
| OD-20 | 9 / 4, 9 | 없음 (OD-18 이관: 작업 4-7, 9-3) | 4-7, 9-3 | OD-18과 이중 계상 제거. RESOLVED 전환은 OWNER_ACTION |
| OD-21 | 4 / 2C, 4 | 작업: 2C-07, 4-5 | 2C-07, 4-5 | 자격 결정과 실기기 검증 분리 |

OD 23개 전수 재검사 결과: 상태는 23개 전부 01↔05 일치하고, 차단 Phase 열 불일치는 위 11건이 전부였다. 추가 발견과 조치:

| OD | 발견 | 조치 |
|---|---|---|
| OD-06 | 결정 시점 불일치 (01: Baseline 포함 여부 Phase 2B / 05: Phase 6 전만) | 05 결정 작업에 2B-08 추가. 6-3이 "Phase 2B 전"을 명시해 01이 실제 의존성과 일치 |
| OD-11 | 결정 시점 불일치 + Phase 4 진입 차단의 근거 Task 부재 (Phase 4 Task 중 AI 소비 Task 없음) | 표기 유지(완화 금지). 진입 차단 근거 재확인은 OWNER_ACTION |
| OD-10 | Phase 5 진입 차단 표기가 금지 작업(5-8, 6-9)보다 넓음 | 표기 유지(완화 금지). 재확인은 OWNER_ACTION |
| OD-17 | 사용자 확정으로 RESOLVED | 집계 RESOLVED 1 / PARTIALLY_RESOLVED 15 / OPEN 6 / DEFERRED 1로 갱신, Phase 2A 진입 차단 제거 |
| OD-22 | 결정 시점 경미 불일치 | 권한 모델 2B-04, 확정 2C 전으로 분리 표기 |
| OD-23 | 일치 | 결정 시점에 2A-11 명시. Phase 2A 진입을 차단하지 않고 Phase 2B·2C를 차단 |

부분 해결된 OD를 임의로 RESOLVED 처리하지 않았다. OD-20의 RESOLVED 전환과 OD-04 환영 지급 배치, OD-10/OD-11 진입 차단 재확인은 OWNER_ACTION으로 분리했다.

## 3. iOS 레거시 자동 검사 확장 (TD-033)

- 기존 검사: `scripts/check-legacy.mjs`의 폐기 식별자 정규식 2종, 스캔 경로에 ios 없음, 확장자 필터는 js/ts/sql/py/yml 계열뿐이라 경로만 추가하면 스캔 파일이 0개였다.
- 확장: 스캔 경로에 `ios` 추가, 확장자에 `swift|md|plist|pbxproj|xcstrings|xcscheme|json|svg|entitlements|xcconfig|strings` 추가, 생성물 디렉터리(`xcuserdata|DerivedData|.build|Pods`) 제외, ios Swift 스캔 파일 존재 assert 추가(경로가 지워지면 조용히 통과하지 않음). 금지 식별자 규칙은 완화하지 않았고, 기존 Expo 검사 범위와 예외 규칙은 유지했다. 확장자 필터가 전역이라 기존 경로에서 2파일(`frontend/tests/integration/push-avatar.swift`, `scripts/quality-baseline.json`)이 추가 스캔되며 위반 0건이다.
- `scripts/audit-db-functions.mjs`의 런타임 소비자 탐색에도 ios를 추가하되 Swift 파일만 소비자 후보로 취급한다(RPC 이름 문자열이 있을 곳). 소비자 추가는 삭제 후보를 줄이는 방향이라 안전하다. 실행은 로컬 DB·psql이 필요해 NOT_RUN이며 구문 검사만 수행했다.
- CI 적용: `.github/workflows/checks.yml`의 quality job이 항상 실행되고 `scripts/ci-checks.mjs`의 docs/static 스위트가 모두 `check-legacy.mjs`를 포함하므로, 워크플로 변경 없이 모든 App checks 실행에 iOS 스캔이 적용된다.
- 검증: 정상 iOS 소스(텍스트 45파일) PASS. 임시 fixture `ios/Reel/LegacyProbe.swift`(`social_mode`)와 `ios/Reel/probe.xcstrings`(`friend_discovery`) 삽입 시 FAIL이며 출력에 두 파일:행이 표시됨을 확인했다. fixture 제거 후 PASS, 작업 트리에 fixture 잔재 없음.
- 잔여 사각지대: `frontend/plugins/reel-communication-notifications/`의 Swift는 여전히 미스캔이다(TD-033 범위 밖, Expo 네이티브 확장). xcstrings UI 문자열에 `[EI] 모드` 패턴이 향후 카피로 들어오면 FAIL하며, 그 경우 예외 추가 여부는 owner가 판단한다.
- **TD-033 상태: 해결.** 실제 구현과 주입 검증 증거를 확보했다.

## 4. OD-17 결정 상태

RESOLVED (사용자 확정, 2026-12-20). 상세는 [design-cleanup.md](design-cleanup.md) 참조.

- `ios/` 내부 SwiftUI 디자인 명세·디자인 시스템·UI 컴포넌트·화면 구현이 유일한 UI/UX 정본이다. 정확한 경로는 `ios/README.md`(문서)와 `ios/Reel/`(토큰·컴포넌트·화면 구현)이며, 적용 범위는 온보딩·팀 형성 UI/UX다. Formation 이후 화면은 아직 기준이 없어 해당 Phase에서 `ios/` 내부에 신설한다.
- `ios/` 외부 디자인 지침은 폐기됐고, 레거시 디자인 전용 문서 2건(`REEL_DESIGN_SPEC.md`, `VISUAL_DESIGN_SPEC.md`)을 삭제했으며, `DESIGN_SYSTEM.md`는 역사·출처만 남겼다. 런타임 의존 디자인 자산은 정본 지위만 폐기하고 물리 삭제를 Phase 8(RM-38)로 이관했다.
- 제품 요구사항은 01, 기술 아키텍처는 03이 정본으로 유지된다. Swift 디자인은 확정된 제품 정책·보안 요구사항을 변경할 수 없고, Expo 구현은 비즈니스 로직 근거이지 목표 아키텍처·디자인의 정본이 아니다.
- iOS 내부 충돌 3건(없는 `APPLE_DESIGN.md` 참조, AccentColor 불일치, 4자리 인증 서술)은 기록만 하고 수정하지 않았다.

## 5. 정본 문서 충돌 해소

조사 대상: `README.md`, `AGENTS.md`, `docs/DEVELOPMENT.md`, `docs/ARCHITECTURE.md`, `docs/README.md`, `docs/USER_WORKFLOW.md`, `docs/SOCIAL_ENGAGEMENT_DESIGN.md`, `docs/PUSH_NOTIFICATIONS.md`, `docs/TESTING.md`, `docs/SCENARIOS.md`, `docs/RELEASES.md`, `docs/PILOT_RUNBOOK.md`, `docs/DEPLOYMENT_RUNBOOK.md`, 디자인 문서 3종, 마이그레이션 문서 01~05. `ios/README.md`는 ios 내부 정본이라 수정하지 않고 충돌만 기록했다.

전수 검토 78건: CONTRADICTION 27, OUTDATED 15, AMBIGUOUS 20, HISTORICAL 5, UNDECIDED 11 (복합 표기 포함). 처리 원칙:

- CONTRADICTION·OUTDATED·AMBIGUOUS: 확정 요구사항에 맞게 수정하거나, 현행 구현 서술인 경우 문서 상단 AS-IS 고지로 AS-IS와 TO-BE를 명시적으로 구분했다. AS-IS 고지는 어떤 확정 결정이 해당 서술보다 우선하는지 열거한다.
- HISTORICAL: 역사 기록으로 보존하고 필요한 경우 안내를 추가했다. 버전 보고서는 재작성하지 않았다.
- UNDECIDED: 관련 OD를 연결하고 OWNER_ACTION으로 기록했다. 문서가 미결정 정책을 확정 서술하지 않도록 고지에 명시했다.

문서별 조치 요약 (`파일 | 충돌 유형 | 정본 근거 | 조치 | 상태`):

| 파일 | 주요 충돌 | 정본 근거 | 조치 | 상태 |
|---|---|---|---|---|
| `README.md` | Formation/Matching·최대 4팀 미언급, 공개 활동·Gemma 서술, V14~V16.1 중심 링크, Expo 네이티브 안내 | D-02/D-03, OD-06, OD-11, OD-17 | 개요 보완, 보조면·AI 미결정 표기, AS-IS 라벨, 정본·V17.2/V17.3 링크 추가 | 해소 (OD-06/11 결정은 OWNER_ACTION) |
| `AGENTS.md` | 디자인·아키텍처 정본 미명시, Expo 규칙 전역 서술 | OD-17, D-07 | 정본 체계 문장 추가, `frontend/` 적용 범위 한정 | 해소 |
| `docs/DEVELOPMENT.md` | DESIGN_SYSTEM 링크, EAS 안내, Gemma 전용 서술, Swift 기준 부재 | OD-17, D-10, OD-11, OD-06 | ios 정본으로 교체, 출시 경로 아님 표기, 임시 기준·미결정 표기, Swift 포인터 추가 | 해소 (OD-06/11은 OWNER_ACTION) |
| `docs/README.md` | migration·ios 미수록, 디자인 문서 색인, V17.1에서 멈춤 | OD-17, X-09 | 정본 체계 표 신설, 인덱스 재편, AS-IS 구분, V17.2/V17.3 수록 | 해소 |
| `docs/ARCHITECTURE.md` | 결제·보증금, 개인 선호 조건, 가입 본인인증, 그룹 3~6명, Expo 전용 구조 | D-08, D-01, D-04, OD-10, OD-06, OD-11 | AS-IS 고지 + TO-BE 정본(03) 링크, 우선 결정 열거 | 해소 (OD-06/10/11은 OWNER_ACTION) |
| `docs/USER_WORKFLOW.md` | 카카오·둘러보기, 가입 PASS, 개인 조건, 결제 서술, 연장 정족수 | D-04/D-05, D-01, D-08, OD-10, OD-06, OD-19 | AS-IS 고지 + 우선 결정 열거 | 해소 (OD-06/10/19는 OWNER_ACTION) |
| `docs/SOCIAL_ENGAGEMENT_DESIGN.md` | 상호 성별 조건, 팀 수락 방식, 하단 탭, 결제 서술, 연장 정족수·미션·사진 보존 | D-01, D-02, D-08, OD-10, OD-13 | 정책 문서임을 명시한 AS-IS 고지 | 해소 (OD-10/13은 OWNER_ACTION) |
| `docs/PUSH_NOTIFICATIONS.md` | Expo Push 전제, `EXPO_ACCESS_TOKEN`, expo prebuild 안내 | D-12, D-07 | AS-IS 고지, TO-BE APNs 직접 연동 명시 | 해소 |
| `docs/TESTING.md` | Branch Protection 필수 서술 | D-13 | 선택 사항·현재 미설정으로 교체. 디자인 검사는 Expo 실행 검사로 라벨링 | 해소 |
| `docs/SCENARIOS.md` | 개인 조건·둘러보기 체험 서술 | D-01, D-04/D-05 | AS-IS 데모 고지 | 해소 |
| `docs/RELEASES.md` | 최신이 V17.1 | X-09 | V17.3·V17.2 기록 추가 | 해소 |
| `docs/PILOT_RUNBOOK.md`, `docs/DEPLOYMENT_RUNBOOK.md` | 테스트 결제·5,000원·PG, 가입 PASS, AI off, EAS 제출 | D-08, D-04, OD-11, D-10, OD-19, OD-23 | AS-IS 고지 + 우선 결정·미결정 열거 | 해소 (OD-11/19는 OWNER_ACTION) |
| 디자인 문서 3종 | 정본 경합 | OD-17 | 2건 삭제, 1건 역사·출처만 보존 (design-cleanup.md) | 해소 |
| `ios/README.md` | 4자리 인증, PASS 가입 게이트, 자기신고 연령, 최대 4팀 미반영 | D-05, D-04, D-03, OD-02/03/11/13 | 수정하지 않고 충돌 기록 (ios 내부 정본 보호) | 기록 (구현 변경은 해당 Phase) |
| 마이그레이션 01~05 | OD 표기 불일치, OD-17 미해결, TD-032/033, 디자인 토큰 이전, RM-01 상태 | §2~§4 참조 | 표기 통일, RESOLVED 반영, 후속 판정 주석, RM-37/38 추가 | 해소 |

확정 요구사항(D-01~D-13, OD-17)과 직접 충돌하는 활성 서술은 0건이다. 남은 것은 미결정 정책 서술이며, 전부 OD에 연결돼 결정 시점·차단 작업이 명시돼 있다: OD-02(다중 팀 세부), OD-03(PASS 전 Formation 범위·미성년·법률), OD-06(보조면), OD-10(그룹 수명·연장·미션), OD-11(AI 공급자), OD-13(사진 보존), OD-19(웹 체험 범위). 이는 문서 충돌이 아니라 OD 게이트가 관리하는 미결정 사항이다.

## 6. 운영 상태 UNKNOWN 재평가 (1.5-1)

읽기 전용 레포 근거만 재검토했다. PR #52/#53 인벤토리가 증거를 추가했지만 운영 상태를 해소하지 못했고, `CONFIGURED_VERIFIED` 0건을 명시해 UNKNOWN 판정을 강화했다.

| 항목 | 상태 | 근거 요약 | 후속 확인 시점 |
|---|---|---|---|
| 진행 중 결제/환불 존재 여부 | UNKNOWN | 결제 테이블·웹훅 코드와 CONFIG_REQUIRED 기록만 있고 거래 내역 없음 | OD-23 결정 전 (2A-11), 청산은 RM-29~32/8-4 전 |
| PortOne 웹훅·스케줄러(cron/Vault/pg_net) 실제 등록 | UNKNOWN | SQL 정의는 "적용되면 등록됨"까지만 증명. 콘솔 등록·Vault 값·확장 활성화는 레포 밖 | 2A-11 전 |
| `content-ingest`·`verification-webhook`·`pilot-apple-events` 외부 등록 | UNKNOWN | 수신 엔드포인트 코드와 로컬 설정 의도만 증명 | 2A-11 전, 등록 해제는 8-4 |
| 운영 mock=false·fixture 부재 | UNKNOWN | 기본값·가드는 설계 의도이며 호스팅 행 값 확인 불가 | 2A-11 전 |
| 배포 마이그레이션 적용 범위 | UNKNOWN | 레포 169개 정적 재생은 의도/설계만 증명 | 2A-11 전 |

판정: 05의 1.5-1 인수 조건은 "미확인 항목이 UNKNOWN으로 명시되고 OD-23 판단 입력으로 정리됨"이며, 이는 preflight 게이트 문서와 이 문서로 충족됐다. 따라서 운영 UNKNOWN 자체는 Phase 1.5 동결도 Phase 2A 진입도 차단하지 않고, 해소(대시보드·등록 목록 조회)는 2A-11 OD-23 결정 입력으로 명시 이연돼 있다. 기존 게이트 문서의 더 엄격한 해석(UNKNOWN → 동결 불가)은 05 인수 조건 문면보다 강한 요구였음을 기록한다. 게이트를 임의로 완화한 것이 아니라 05 종료 조건 원문을 적용한 판정이며, 5항목의 UNKNOWN 상태와 2A-11 전 owner 조회 의무는 변하지 않는다.

## 7. Phase 1.5 동결 게이트 재검증

| Task ID | 종료 조건 | 검증 근거 | 상태 | 잔여 작업 | 차단 여부 |
|---|---|---|---|---|---|
| 1.5-1 | 미확인 항목 UNKNOWN 명시 + OD-23 판단 입력 정리 | §6 표, preflight 게이트 §1.5-1 | UNKNOWN (인수 조건 충족) | owner 대시보드 조회 5항목 | 차단 아님. 해소는 2A-11 전 |
| 1.5-2 | 전 OD에 상태·결정 시점·차단 작업 존재 | §2 표, 01 §5.2와 05 §9 동일 표기, 집계 23 = 1/15/6/1 | COMPLETE | OWNER_ACTION 4건(OD-04 배치, OD-10/11 진입 차단 재확인, OD-20 전환) | 차단 아님 |
| 1.5-3 | iOS 레거시 자동 검사 적용·PASS (TD-033) | §3 검증 (정상 PASS, 주입 FAIL, 제거 후 PASS) | COMPLETE | audit-db-functions 실행 NOT_RUN (로컬 DB 필요) | 차단 아님 |
| 1.5-4 | 정본 문서가 D와 충돌 0건 | §5 표, OD-17 RESOLVED, 디자인 자산 정리 | COMPLETE | 미결정 정책은 OD 연결 OWNER_ACTION으로 기록 | 차단 아님 |
| 1.5-5 | 문서군 동결, 잔여 OD 전부에 결정 시점·차단 작업 명시 | 1.5-1~1.5-4 산출물 종합, 이 문서 | COMPLETE | 아래 Owner Action | Phase 2A 진입 게이트 통과 |

동결 조건 대조:

- D-01~D-13 반영 완료: 예 (01 §5.1, 정본 문서 AS-IS 고지).
- OD 23개 상태 및 차단 관계 정합: 예 (§2, 불일치 11건 통일, 전수 재검사 완료).
- iOS 레거시 자동 검사 적용 및 PASS: 예 (§3).
- 정본 문서의 확정 요구사항 충돌 해소: 예 (§5, 활성 충돌 0건).
- OD-17 처리 완료: 예 (RESOLVED, §4).
- 운영 UNKNOWN의 후속 확인 시점 명시: 예 (§6, 2A-11 전).
- 기존 필수 동결 조건 충족: 예 (05 Phase 1.5 종료 조건 "본 문서군 동결, D와 충돌 0건, 잔여 OD에 결정 시점·차단 작업 명시").

**Phase 1.5 FROZEN: YES. Phase 2A Entry: GO.**

단, 동결은 문서군과 결정 기록의 동결이며 미결정 정책의 확정이 아니다. Phase 2B·2C 진입은 여전히 OD-23 결정(2A-11)에 차단되고, 각 OD의 차단 작업은 결정 전까지 시작하지 않는다.

## Owner Action

| 항목 | 내용 | 결정 시점 |
|---|---|---|
| 운영 UNKNOWN 조회 | 결제/환불, PortOne 웹훅·스케줄러, RM-15 외부 등록, 운영 mock, 마이그레이션 적용 범위 5항목 대시보드 조회 | 2A-11 OD-23 결정 전 |
| OD-04 환영 크레딧 배치 | 환영 지급을 Phase 4 Task에 넣을지 6-4로 미룰지 | Phase 4 전 (결정 전까지 Phase 4 차단 유지) |
| OD-10/OD-11 진입 차단 재확인 | Phase 5/Phase 4 진입 차단 표기의 근거 확인 또는 작업 차단으로 조정 승인 | 해당 Phase 진입 전 |
| OD-20 RESOLVED 전환 | 잔여가 OD-18 이관뿐인 OD-20의 상태 전환 확인 | 임의 시점 |
| 미결정 정책 OD | OD-02/03/06/10/11/13/19 등 각 OD 결정 시점 표 참조 | 01 §5.2 / 05 §9 |

## 검증

| 검사 | 결과 |
|---|---|
| `node scripts/check-legacy.mjs` | PASS (ios 45파일 포함). 주입 fixture FAIL, 제거 후 PASS 확인 |
| `npm run test:structure` | PASS (311 source files) |
| `npm run test:quality` | PASS (baseline-increase 검사는 base SHA 미지정으로 skip 경고) |
| `npm run test:preflight` | PASS (임시 디렉터리 여유 공간 WARN 1건) |
| `node --check scripts/audit-db-functions.mjs` | PASS. 실행은 로컬 DB·psql 필요로 NOT_RUN |
| 문서 링크 검사 | PASS (변경 문서 25개 상대 링크 전수, 깨진 링크 0건. 삭제 파일 참조는 마이그레이션·closure 역사 기록에만 존재) |
| ID·Task 참조 정합성 | OD 23개 01↔05 대조, RM-37/38 착지표 대조 |
| `git diff --check` | PASS |
| PR CI | PR 본문에 기록. 로컬 결과는 운영·실기기 검증이 아니다 |
