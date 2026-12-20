# 검증 공백 (NEW_REQUIRED) — Phase 2A Task 2A-08 / A10

기존 테스트로 검증되지 않거나 목표 시스템에서 신규 작성이 필요한 항목이다. 기계 판독 정본은 `test-disposition.json`의 `new_required` 배열이며, 본 문서는 그 요약과 위험도 판정 근거다.

## 집계

- NEW_REQUIRED 항목: **30건** (GAP-001~GAP-030)
- 규칙 커버리지 NONE 64건 + UNKNOWN 4건 전건이 아래 항목 중 하나 이상에 포함된다.
- disposition이 NEW_REQUIRED인 규칙 23건(AUTH 8·TEAM 3·CREDIT 1·SAFETY 7·PUSH 4) 전건이 포함된다.
- 위험도: P0 = 목표 시스템 핵심 불변식·보안·금전·개인정보라 해당 Phase 게이트 차단, P1 = 기능 완성도·회귀 보호, P2 = 보조.

## 항목 목록

| ID | 항목 | 규칙 | 계층 | Phase | 위험도 | OD |
|---|---|---|---|---|---|---|
| GAP-001 | 전화 OTP 발송·검증·만료·제한 | AUTH-013, AUTH-015 | DB, Edge/API, Swift unit | Phase 3 (3-2) | P0 | OD-03, OD-05 |
| GAP-002 | PASS 게이트 위치 (매칭 진입 강제) | AUTH-061, TEAM-029 | DB, E2E | Phase 5 (5-1) | P0 | OD-03, OD-05 |
| GAP-003 | PASS 번호 바인딩·만료·재검증 | AUTH-042, AUTH-048, AUTH-060, AUTH-062 | DB, Edge/API | Phase 3 (3-6) | P0 | OD-03, OD-05 |
| GAP-004 | PASS 공급자 구성 fail-closed·Origin 게이트 | AUTH-051, AUTH-055, AUTH-056 | Edge/API, Web | Phase 3 (3-6) | P0 | OD-03, OD-19 |
| GAP-005 | 최대 4개 활성 팀 원자 검사 | TEAM-028 | DB, Swift unit, E2E | Phase 4 (4-3/4-10) | P0 | OD-01, OD-02, OD-03, OD-09 |
| GAP-006 | 공유 팀원 매칭 금지 회귀 고정 | TEAM-026 | DB | Phase 5 (5-2) | P0 | OD-01, OD-02 |
| GAP-007 | 팀 소개·조건 수정 무효화 | TEAM-007, TEAM-012 | DB, Swift unit | Phase 4 | P1 | OD-01, OD-02, OD-09 |
| GAP-008 | 계정 삭제 실행·Apple revoke | AUTH-032, AUTH-074, SAFETY-058, PUSH-018 | DB, Edge/API | Phase 3 (3-7) | P0 | OD-14, OD-23 |
| GAP-009 | Edge JWT·익명 등급 경계 | AUTH-020, AUTH-034 | Edge/API, DB | Phase 3 (3-1) | P0 | — |
| GAP-010 | 동의 재동의·철회·얼굴 제출 동의 | AUTH-068, AUTH-073, AUTH-076, AUTH-077 | DB, Swift unit | Phase 3 (3-3) | P1 | OD-06, OD-12, OD-13, OD-14 |
| GAP-011 | Android Apple 브라우저 흐름 | AUTH-010 | E2E, Swift UI | Phase 3 (3-1) | P2 | OD-18 |
| GAP-012 | 크레딧 잔액 부족·동시 예치/반환/몰수 경합 | CREDIT-011, CREDIT-012, CREDIT-014, CREDIT-015 | DB | Phase 6 (원장 골격 2C) | P0 | OD-04, OD-10 |
| GAP-013 | 크레딧 만료·임의 조정 부재 고정 | CREDIT-017 | DB | Phase 6 | P1 | OD-04, OD-23 |
| GAP-014 | Swift 지갑·웹 지갑 가드 회귀 | CREDIT-018, CREDIT-019 | Swift unit, Web, DB | Phase 6 | P1 | — |
| GAP-015 | 모더레이션 큐 review_report | SAFETY-047 | DB | Phase 4 | P0 | OD-06 |
| GAP-016 | signed URL bearer 동작 | SAFETY-038 | Edge/API, DB | Phase 6 | P0 | OD-07, OD-13 |
| GAP-017 | 소개 게이트·시스템 메시지 부재·탈퇴 조회 차단 | SAFETY-003, SAFETY-008, SAFETY-055, SAFETY-056, SAFETY-057 | DB | Phase 6 | P1 | OD-02, OD-03, OD-06, OD-07, OD-14, OD-22 |
| GAP-018 | 복수 팀 스코프 격리 (채팅·Moment·알림) | SAFETY-074, PUSH-008 | DB, Worker, E2E | Phase 4~6 | P0 | OD-02 |
| GAP-019 | Swift 채팅·Moment·신고·차단 | SAFETY-073 | Swift unit, Swift UI | Phase 6 | P1 | — |
| GAP-020 | 보존 매트릭스·cleanup 실행 보장 | SAFETY-059, SAFETY-061, SAFETY-063, SAFETY-065, SAFETY-066, SAFETY-067, SAFETY-068, SAFETY-070, SAFETY-071, SAFETY-076 | DB, Worker | Phase 3/6 | P0 | OD-02, OD-06, OD-10, OD-13, OD-14 |
| GAP-021 | APNs 토큰 계약·410 폐기·.p8·HTTP/2 | PUSH-065, PUSH-066, PUSH-067, PUSH-068 | Worker, DB | 2C-07 / Phase 4 | P0 | OD-16, OD-18, OD-21 |
| GAP-022 | 중복 발송 창·at-least-once·transport 합성 | PUSH-028, PUSH-035, PUSH-042 | Worker, DB | 2C-07 / Phase 4 | P0 | — |
| GAP-023 | 푸시 운영 경로 (cron·worker 인증·metrics·retention·silent drop) | PUSH-025, PUSH-044, PUSH-059, PUSH-060, PUSH-062 | Worker, DB | 2C-07 / Phase 4 | P0 | OD-16, OD-21, OD-22 |
| GAP-024 | 푸시 목적지 재검증·허용목록 | PUSH-055, PUSH-056, PUSH-057, PUSH-058 | Worker, DB | Phase 4 | P1 | — |
| GAP-025 | 푸시 등록·수신 거부 경계 | PUSH-007, PUSH-012 | DB, Worker | Phase 4 | P1 | — |
| GAP-026 | 미결정·미확인 규칙 범위 확정 | SAFETY-044, SAFETY-077, PUSH-003, PUSH-069, PUSH-070 | DB, Worker | Phase 4~6 | P1 | OD-06, OD-12, OD-16, OD-21 |
| GAP-027 | Clean Baseline 재현성·부재 검증 | — | DB, Edge/API | 2C | P0 | OD-23 |
| GAP-028 | REQUIRED 기능 E2E 여정 (Swift+Web) | — | E2E, Swift UI, Web | Phase 3~7 | P1 | — |
| GAP-029 | Swift 실서버 계약 (OnboardingService 재설계) | AUTH-033 | Swift unit, Edge/API, E2E | Phase 3 (3-1) | P0 | OD-17 |
| GAP-030 | 동의 기록 저장·조회·복원 | AUTH-070 | DB, Swift unit | Phase 3 (3-3) | P1 | OD-17 |

## 항목별 검증 목적

### GAP-001 전화 OTP 발송·검증·만료·제한 (P0)

6자리 Supabase Auth SMS OTP의 발송/검증/만료/시도 제한/계정 연결을 DB+Edge+Swift에서 검증한다(D-05).

- 규칙: AUTH-013, AUTH-015 / 계층: DB, Edge/API, Swift unit / Phase: Phase 3 (3-2) / OD: OD-03, OD-05

### GAP-002 PASS 게이트 위치 (매칭 진입 강제) (P0)

가입·Formation은 PASS 전 허용, 매칭 진입에서 양쪽 PASS를 서버가 강제하는지 한쪽만 PASS인 팀 차단 케이스 포함 검증한다(D-04).

- 규칙: AUTH-061, TEAM-029 / 계층: DB, E2E / Phase: Phase 5 (5-1) / OD: OD-03, OD-05

### GAP-003 PASS 번호 바인딩·만료·재검증 (P0)

가입 번호↔PASS 번호 불일치 거부, finish 시간 창, 시도 상태 조회, 만료·재검증·폐기를 검증한다.

- 규칙: AUTH-042, AUTH-048, AUTH-060, AUTH-062 / 계층: DB, Edge/API / Phase: Phase 3 (3-6) / OD: OD-03, OD-05

### GAP-004 PASS 공급자 구성 fail-closed·Origin 게이트 (P0)

CONFIG_REQUIRED 시 fail-closed, Origin 게이트, PASS 공유 객체 보호 목록을 검증한다. 실 PortOne 왕복은 공급자 검증 별도.

- 규칙: AUTH-051, AUTH-055, AUTH-056 / 계층: Edge/API, Web / Phase: Phase 3 (3-6) / OD: OD-03, OD-19

### GAP-005 최대 4개 활성 팀 원자 검사 (P0)

5번째 팀 거부, 동시 생성 경합, 중복 쌍, 탈퇴·해체 시 카운트, 팀 단위 캐시/알림 분리를 검증한다(D-03).

- 규칙: TEAM-028 / 계층: DB, Swift unit, E2E / Phase: Phase 4 (4-3/4-10) / OD: OD-01, OD-02, OD-03, OD-09

### GAP-006 공유 팀원 매칭 금지 회귀 고정 (P0)

서로 다른 매칭 쌍 간 사용자 유일성을 커밋된 DB 회귀 테스트로 고정한다(현재 문서 재현 기록뿐).

- 규칙: TEAM-026 / 계층: DB / Phase: Phase 5 (5-2) / OD: OD-01, OD-02

### GAP-007 팀 소개·조건 수정 무효화 (P1)

팀 소개 설명 저장·길이, 조건 수정 시 기존 후보/신청 무효화를 검증한다.

- 규칙: TEAM-007, TEAM-012 / 계층: DB, Swift unit / Phase: Phase 4 / OD: OD-01, OD-02, OD-09

### GAP-008 계정 삭제 실행·Apple revoke (P0)

auth 삭제·세션 폐기·PII 파기/익명화·유예/취소·Apple 토큰 revoke·푸시 토큰 cascade·재로그인 차단을 검증한다.

- 규칙: AUTH-032, AUTH-074, SAFETY-058, PUSH-018 / 계층: DB, Edge/API / Phase: Phase 3 (3-7) / OD: OD-14, OD-23

### GAP-009 Edge JWT·익명 등급 경계 (P0)

Edge 진입점 JWT 검증과 익명 등급 경계(등급 모델 C-50)를 검증한다.

- 규칙: AUTH-020, AUTH-034 / 계층: Edge/API, DB / Phase: Phase 3 (3-1)

### GAP-010 동의 재동의·철회·얼굴 제출 동의 (P1)

약관 버전 재동의, 동의 철회 일반, 얼굴 제출 동의를 검증한다. 기대값은 OD-14 결정 후 확정한다.

- 규칙: AUTH-068, AUTH-073, AUTH-076, AUTH-077 / 계층: DB, Swift unit / Phase: Phase 3 (3-3) / OD: OD-06, OD-12, OD-13, OD-14

### GAP-011 Android Apple 브라우저 흐름 (P2)

Android에서 Apple 로그인 브라우저 흐름을 검증한다.

- 규칙: AUTH-010 / 계층: E2E, Swift UI / Phase: Phase 3 (3-1) / OD: OD-18

### GAP-012 크레딧 잔액 부족·동시 예치/반환/몰수 경합 (P0)

잔액 부족 예치 거부+무변경, 동일 사용자 동시 예치, 교차 세션 반환/몰수, 체크인/만료/취소 교차 경합, UNCERTAIN 72h 반환을 검증한다.

- 규칙: CREDIT-011, CREDIT-012, CREDIT-014, CREDIT-015 / 계층: DB / Phase: Phase 6 (원장 골격 2C) / OD: OD-04, OD-10

### GAP-013 크레딧 만료·임의 조정 부재 고정 (P1)

크레딧 만료·임의 조정이 없음을 정적 조사가 아닌 테스트로 고정한다.

- 규칙: CREDIT-017 / 계층: DB / Phase: Phase 6 / OD: OD-04, OD-23

### GAP-014 Swift 지갑·웹 지갑 가드 회귀 (P1)

Swift 지갑 잔액/원장 표시와 웹 지갑 소유자 가드를 레포 테스트로 고정한다(probe 잔존 없음).

- 규칙: CREDIT-018, CREDIT-019 / 계층: Swift unit, Web, DB / Phase: Phase 6

### GAP-015 모더레이션 큐 review_report (P0)

신고 상태 전이·RESTRICT 연쇄·비관리자 거부를 검증한다(현재 테스트 전무).

- 규칙: SAFETY-047 / 계층: DB / Phase: Phase 4 / OD: OD-06

### GAP-016 signed URL bearer 동작 (P0)

발급·만료·소지자 재사용·차단/탈퇴/삭제 후 무효화를 검증한다.

- 규칙: SAFETY-038 / 계층: Edge/API, DB / Phase: Phase 6 / OD: OD-07, OD-13

### GAP-017 소개 게이트·시스템 메시지 부재·탈퇴 조회 차단 (P1)

소개 확인 게이트, 시스템 메시지 부재, 탈퇴 본인 조회 차단을 검증한다.

- 규칙: SAFETY-003, SAFETY-008, SAFETY-055, SAFETY-056, SAFETY-057 / 계층: DB / Phase: Phase 6 / OD: OD-02, OD-03, OD-06, OD-07, OD-14, OD-22

### GAP-018 복수 팀 스코프 격리 (채팅·Moment·알림) (P0)

team_id 스코프로 복수 팀 간 채팅·Moment·알림 오라우팅이 없음을 검증한다(D-03).

- 규칙: SAFETY-074, PUSH-008 / 계층: DB, Worker, E2E / Phase: Phase 4~6 / OD: OD-02

### GAP-019 Swift 채팅·Moment·신고·차단 (P1)

Swift 클라이언트 채팅·Moment·신고·차단 입력/상태/접근성을 검증한다(현재 전무).

- 규칙: SAFETY-073 / 계층: Swift unit, Swift UI / Phase: Phase 6

### GAP-020 보존 매트릭스·cleanup 실행 보장 (P0)

채널별 보존 기간, 그룹 종료 후 물리 잔존, cleanup 스케줄러 연결·파일 삭제 실패, 익명화·FK cascade를 검증한다. 기대값은 OD-13/14 결정 후 확정한다.

- 규칙: SAFETY-059, SAFETY-061, SAFETY-063, SAFETY-065, SAFETY-066, SAFETY-067, SAFETY-068, SAFETY-070, SAFETY-071, SAFETY-076 / 계층: DB, Worker / Phase: Phase 3/6 / OD: OD-02, OD-06, OD-10, OD-13, OD-14

### GAP-021 APNs 토큰 계약·410 폐기·.p8·HTTP/2 (P0)

APNs 환경/topic 토큰 계약, 410 Unregistered·BadDeviceToken 폐기 매핑, .p8 자격·회전, HTTP/2 배칭·429 backoff·collapse/thread team_id를 검증한다(D-12).

- 규칙: PUSH-065, PUSH-066, PUSH-067, PUSH-068 / 계층: Worker, DB / Phase: 2C-07 / Phase 4 / OD: OD-16, OD-18, OD-21

### GAP-022 중복 발송 창·at-least-once·transport 합성 (P0)

provider 접수 후 crash/lease 만료 시 재발송 의미론과 transport 예외 합성을 고정한다.

- 규칙: PUSH-028, PUSH-035, PUSH-042 / 계층: Worker, DB / Phase: 2C-07 / Phase 4

### GAP-023 푸시 운영 경로 (cron·worker 인증·metrics·retention·silent drop) (P0)

dispatch cron tick·Vault 게이트, worker secret 인증, metrics/heartbeat, retention, silent drop 기록을 검증한다. 운영 사실은 UNKNOWN이라 프로비저닝 후 확정한다.

- 규칙: PUSH-025, PUSH-044, PUSH-059, PUSH-060, PUSH-062 / 계층: Worker, DB / Phase: 2C-07 / Phase 4 / OD: OD-16, OD-21, OD-22

### GAP-024 푸시 목적지 재검증·허용목록 (P1)

ordinary/group/direct destination 재확인과 서버 허용목록을 검증한다.

- 규칙: PUSH-055, PUSH-056, PUSH-057, PUSH-058 / 계층: Worker, DB / Phase: Phase 4

### GAP-025 푸시 등록·수신 거부 경계 (P1)

토큰 등록 경계와 수신 거부 시 발송 억제를 검증한다.

- 규칙: PUSH-007, PUSH-012 / 계층: DB, Worker / Phase: Phase 4

### GAP-026 미결정·미확인 규칙 범위 확정 (P1)

범위·운영 사실이 미결정/미확인인 규칙은 OD 결정·운영 확인 후 기대값을 확정해 테스트를 신설한다. 결정 전 기대값 고정 금지.

- 규칙: SAFETY-044, SAFETY-077, PUSH-003, PUSH-069, PUSH-070 / 계층: DB, Worker / Phase: Phase 4~6 / OD: OD-06, OD-12, OD-16, OD-21

### GAP-027 Clean Baseline 재현성·부재 검증 (P0)

클린 설치+객체 인벤토리 대조+제외 객체(현금·Kakao·이메일 OTP·Expo Push) 부재, PASS 공유 env 존재/결제 전용 env 부재 쌍 검증, seed/demo 분리·운영 mock 0, RLS 역할별 스모크를 검증한다(OD-23 Strategy B).

- 규칙: 기능 단위 (REQUIRED 45) / 계층: DB, Edge/API / Phase: 2C / OD: OD-23

### GAP-028 REQUIRED 기능 E2E 여정 (Swift+Web) (P1)

REQUIRED 45기능의 핵심 사용자 여정을 Swift UI/E2E와 Web 가입·체험·초대 여정으로 검증한다. 기능별 수단은 target-test-strategy.md 참조.

- 규칙: 기능 단위 (REQUIRED 45) / 계층: E2E, Swift UI, Web / Phase: Phase 3~7

### GAP-029 Swift 실서버 계약 (OnboardingService 재설계) (P0)

로그인/세션/의도/계정 격리/재개와 deleteAccount async 계약을 실서버 계약 테스트로 검증한다. 현행 Demo 특성화는 목표 검증이 아니다.

- 규칙: AUTH-033 / 계층: Swift unit, Edge/API, E2E / Phase: Phase 3 (3-1) / OD: OD-17

### GAP-030 동의 기록 저장·조회·복원 (P1)

필수/선택 마케팅 판정, 서버 동의 기록 저장·조회, 앱 종료 후 복원을 검증한다.

- 규칙: AUTH-070 / 계층: DB, Swift unit / Phase: Phase 3 (3-3) / OD: OD-17

## PARTIAL 규칙의 잔여 공백

PARTIAL 186건은 핵심 흐름 assertion은 있으나 경계·거부·권한·동시성 조합 중 일부가 비어 있다. 규칙별 `missing_cases`가 `rule-coverage.json`에 기록돼 있으며, 이식(KEEP/PORT/REPLACE) 시 해당 케이스를 보강하는 것이 원칙이다. 특히 다음은 PARTIAL이지만 P0 성격이라 이식 시 우선 보강한다.

- 전원 동의·상호 선택(TEAM-011/015/016/017/018): rematch 제외, 투표 상한·중복·교체·마감 후 편집 거부, fairness/UUID 동점, 방 생성 실패 롤백.
- 크레딧(CREDIT-001~016): 음수 부채 표시, 일일 상한·재만남 보상, GPS 시간·거리 경계, 재이의 7일 경계.
- 차단·신고(SAFETY-041~046): 신고 대상 정확히 1개, 중복 누적, 사유 길이, 채널별 상한·분류.
- 푸시 재시도(PUSH-013/014/023/037/038/041): 인수·registration_id 유지, backoff 정확값, claim 5회 상한, config_error 신호 경로(503·heartbeat 생략·재claim 불가).
- PASS 주변(AUTH-027/036/044/057): `active()` 조건 조합, 서버 만료, 연령 경계값(만 19세 당일).

## 작성 원칙

- 미결정 정책(OD 연결 항목)의 기대값은 확정하지 않는다. 케이스 설계와 OD 연결까지만 기록하고, 결정 후 기대값을 고정한다.
- 테스트 존재는 실행 성공이 아니다. 신규 테스트는 해당 Phase에서 실행 증거와 함께 게이트를 통과해야 한다.
- 현금 결제 assertion은 승계하지 않는다. 대신 현금 객체 부재 + 크레딧 + PASS 회귀를 현금 없는 스키마에서 검증한다(GAP-027).
