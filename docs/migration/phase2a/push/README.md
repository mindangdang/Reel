# Phase 2A Task 2A-06 — Push 알림·비동기 발송 규칙 추출

기존 Push 알림 및 비동기 발송 시스템의 비즈니스 규칙, 작업 상태 전이, 전달 신뢰성 및 실패 복구 규칙을 추출하고, 직접 APNs 연동으로 이식할 공급자 독립 규칙과 Expo Push 전용 폐기·대체 규칙을 분리한 문서다. **규칙 추출 작업이며 APNs 발송기·Queue·Worker·신규 API를 구현하지 않았다.** 외부 발송 성공이나 운영 설정 상태는 근거 없이 확정하지 않으며, 확인 근거가 없는 운영 사실은 UNKNOWN으로 기록한다.

## 기준선

- Repository: `mindangdang/Reel`, branch `phase2a/push-rules`
- Baseline: `77a5fef2bab954b7b66f54385bba0b6476e67ee0` (main, PR #55 병합 후)
- 결정 전제: D-12(Expo Push 대신 직접 APNs), D-03(사용자당 활성 팀 최대 4개), D-11(JWT Bearer + 서버 권한 검증), RM-33/RM-16(Expo Push 전용 의존성 폐기)
- 참조: `docs/migration/01_PRODUCT_SPEC.md`(F-48/F-49/F-60, OD-16/OD-18/OD-21), `03_TARGET_ARCHITECTURE.md`(C-25/C-26/C-44/C-59/C-60), `04_REMOVAL_MANIFEST.md`(RM-10/RM-16/RM-21/RM-33), `05_MIGRATION_PLAN.md`(2A-06 → 2B-06 → 2C-07), `phase2a/db-graph/`(A1), `phase2a/api-contracts/`, `phase2a/web-providers/`
- A1 주의: `db-graph/objects.json`의 `baseline_sha`는 `066463895cd2b72727bcda9427504b68e09b0c8c`로 본 baseline과 다르다. A1 객체 ID는 verbatim 인용하고(전수 존재 검증 완료), 행 번호는 baseline 체크아웃에서 직접 검증한 값을 쓴다. A1 `definition_source` 행은 일부 객체에서 실제 최종 정의 위치와 어긋난다.

## 산출물

| 파일 | 내용 |
|---|---|
| `README.md` | 분석 요약(이 문서) |
| `rules.json` | Push·비동기 전달 규칙 70개(PUSH-001~070), JSON 배열 |
| `state-transitions.md` | delivery·job·토큰 상태 전이 |
| `notification-events.md` | 알림 이벤트 카탈로그(kind 12종, 생산자 21행) |
| `delivery-reliability.md` | claim/fence/retry/장애 복구, 신뢰성 위험 후보 |
| `destination-security.md` | 목적지 허용목록·Deep Link 검증 |
| `apns-transition.md` | 보존·대체·폐기·신규 규칙 분리 |
| `dependency-roots.json` | 규칙별 A1 객체 ID 연결 |
| `target-gap.md` | 현행·목표 차이 |
| `test-mapping.md` | 테스트 근거와 실행 결과 |
| `unresolved.md` | UNKNOWN 및 OD |

## 추출 방법

세 축으로 병렬 정적 분석한 뒤 통합했다. 최종 유효 함수 정의는 마이그레이션 순서로 확정했다(마지막 마이그레이션 174, `push_*` RPC는 173판, `claim_push`는 170 래퍼→144판→014판 체인).

- **축 1 이벤트·토큰·목적지**: 전체 마이그레이션에서 함수별 최종 정의 619개를 추출해 알림 생산자를 열거하고, 토큰 생명주기(172/173)와 탭 목적지 재조회·허용목록을 추적했다.
- **축 2 DB 큐·신뢰성**: 마이그레이션 170/172/173/174와 144/014를 정독해 상태 머신, claim/fence/retry 수치, cron·복구 경로를 복원했다.
- **축 3 Expo 공급자·테스트**: `push-delivery.ts`/`push-worker.ts`/`push-dispatch`의 ticket/receipt·오류 분류를 분류하고 테스트를 매핑·일부 실행했다.

의미 구분(전 구간 공통): **provider 접수**(Expo ticket ok) ≠ **하위 provider 접수 주장**(Expo receipt ok) ≠ **기기 표시/사용자 확인**(코드에 상태 없음). Expo receipt의 의미를 APNs 응답과 동일하다고 가정하지 않는다.

## 핵심 요약

- **구조**: 2단 큐. job tier(`public.notifications` / `app_private.v16_group_push_jobs`, 상태 컬럼 없이 lease+attempts) → `claim_push` → 기기별 `push_deliveries` materialize(`unique(job_id,token)`) → `finish_push` 즉시 종료 → delivery tier가 독립 재시도. 페이로드는 저장되지 않고 발송 직전 라이브 행에서 재구성된다(PUSH-005).
- **알림 유형**: kind 12종(communication 3 + ordinary 9), 생산자 카탈로그 21행. deposit/checkin kind는 생산자 미발견으로 도달 불가 추정(PUSH-003). **team_id/round_id를 운반하는 알림이 하나도 없어** D-03 다중 팀에서 오라우팅 가능(PUSH-008).
- **상태**: delivery 9개(`queued, retry, ticketed, receipt_ok, receipt_expired, suppressed, invalid_token, failed, config_error`), terminal 6개. 구현에 없는 상태는 추가하지 않았다.
- **신뢰성**: at-least-once 명시(PUSH-028). claim_id fence가 중복 **상태 변경**은 막지만 provider 요청~기록 사이 장애 구간에서 중복 **외부 발송**은 가능하다(PUSH-035). attempts는 claim 시점 증가, 최대 5회, backoff 30/60/120/240초·jitter 없음. `config_error`는 terminal이라 자격 장애 구간 알림이 영구 소실된다(PUSH-041).
- **목적지**: 탭 시 payload path를 신뢰하지 않고 `(accountId,eventId)`로 서버 재조회 후 클라이언트 허용목록으로 재검증, 외부 URL은 열지 않는다. 단 서버 payload 검증은 허용목록을 검사하지 않고(클라이언트 전용), ordinary 행은 대상 멤버십을 재확인하지 않는다(PUSH-053~058).
- **APNs 분리**: 공급자 독립 규칙(claim/fence/retry/재인가/목적지 재조회/토큰 fence)은 보존, Expo 전용(exp.host, ticket/receipt 2단계, Expo 토큰 형식·오류 문자열)은 폐기, 필드·오류 매핑은 대체, APNs 토큰 계약·동기 오류 매핑·자격·배칭은 신규 요구로 분리했다(`apns-transition.md`).

## 집계

규칙 70개(PUSH-001~070).

| 구분 | 분포 |
|---|---|
| disposition | KEEP 43 / MODIFY 12 / RETIRE 6 / NEW_REQUIRED 4 / UNDECIDED 5 |
| evidence | STATIC 57 / INFERRED 3(NEW_REQUIRED 도출) / UNKNOWN 10 (VERIFIED 0 — 실행 검증은 test_status로 구분) |
| test_status | PASS 6 / NOT_RUN 34 / NO_TEST 30 (FAIL 0; 환경 실패 1건은 `test-mapping.md`) |

KEEP은 재사용 후보이며 테스트 검증과 구분한다. PASS는 격리 실행한 `push-delivery.test.ts`(10/10)가 직접 커버하는 규칙에만 부여했다.

공급자 구성요소 분류(21행, `apns-transition.md`): PROVIDER_INDEPENDENT 6 / SHARED_INFRA 2 / REPLACEMENT_REQUIRED 2 / EXPO_ONLY 8 / UNKNOWN 3. 규칙 단위 처분은 위 disposition 분포를 따른다.

## 신뢰성 위험 후보 (요약)

1. `config_error` terminal — 자격 장애 중 시도된 delivery 영구 소실, 신호는 503+heartbeat 생략뿐.
2. 중복 외부 발송 창 — provider 요청~`push_record_tickets` 사이 crash/lease 만료/transport 모호성.
3. attempts가 claim 시점 소모 — crash loop·재인가 억제가 5회 예산을 먹고, 5번째 ticketed+재시도 receipt는 `failed`.
4. 무기록 silent drop — 토큰 0개 job, 24시간 지난 notification, 만료 v16 job, attempts 소진 notification.
5. jitter 없음 + 분당 약 100건 drain + 24시간 만료 — 장애 후 backlog 일부 `failed`.
6. cron tick silent no-op(Vault/pg_net/env 부재) + pg_net fire-and-forget, 탐지는 heartbeat 신선도뿐, 알림 주체 UNKNOWN.
7. Expo receipt 모델(15분/24시간)은 APNs에 대응이 없어 상태 머신 재설계 필요(rename 아님).
8. `job_id` FK 없음, vestigial 컬럼(`payload`/`badge`/`invalidated_at`), dead code `retryDelaySeconds`, 운영 소비자 미발견 `guard_v16_group_push`(RM-10, 테스트 소비자는 존재).

## UNKNOWN (요약)

운영 환경 cron 등록·Vault secret·pg_cron/pg_net 활성화·Edge env·`EXPO_ACCESS_TOKEN`·APNs 자격(.p8/topic/Bundle ID)·실기기 표시 전부 UNKNOWN. Android(FCM) 존폐, badge 미전송 의도, deposit/checkin 도달성, `unregister_push`/`guard_v16_group_push` 외부 호출자도 UNKNOWN. 상세는 `unresolved.md`.
