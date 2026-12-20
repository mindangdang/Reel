# 테스트 매핑

기존 push 테스트 인벤토리와 지정 케이스 매핑, 격리 실행 결과. 실행하지 못한 테스트는 NOT_RUN과 사유를 기록한다. 규칙별 `test_refs`/`test_status`는 `rules.json` 참조(PASS 6 / NOT_RUN 34 / NO_TEST 30).

## 1. 인벤토리

| 파일 | 성격 | 실행 요건 |
|---|---|---|
| `infrastructure/supabase/functions/_shared/push-delivery.test.ts` (107행, 10케이스) | 순수 단위(node:test) | 의존성 없음, `node --test` 직접 실행 |
| `frontend/tests/unit/push-contract.test.ts` (112행) | Jest 단위(계약·목적지·억제·dedupe) | jest+frontend node_modules |
| `frontend/tests/unit/push-registration.test.ts` (65행, 2케이스) | Jest 단위(등록 fence, 전부 mock) | jest |
| `frontend/tests/integration/push-lifecycle.mjs` (267행) | DB 통합(실제 Postgres+통제 Expo transport) | 테스트 스택·psql·supabase-js |
| `frontend/tests/integration/v16-notifications.mjs` (124행) | DB 통합(digest/debounce/quiet/lease) | 테스트 스택 |
| `frontend/tests/integration/push-plugin.test.mjs` (39행, 4케이스) | node:test(플러그인·확장 정적 검사) | `expo/config-plugins` 모듈 |
| `frontend/tests/integration/push-avatar.swift` (23행) | Swift 단위(아바타 만료) | Swift 툴체인+확장 소스 |
| DB 전용 테스트 | 없음(`infrastructure/supabase/tests` 부재, db-graph/tests는 그래프 도구 테스트뿐) | — |

## 2. 케이스 매핑

| 케이스 | 테스트 근거 | 비고 | 규칙 |
|---|---|---|---|
| 정상 claim→발송→ticket | `push-lifecycle.mjs:87-99` | 통제 transport로 Expo 응답 합성 | PUSH-021, PUSH-030, PUSH-049 |
| 동시 claim | `push-lifecycle.mjs:87` (2개 dispatch 동시, 기기당 1회 단언 `:89`) | 중복 억제 동시 검증 | PUSH-063 |
| stale worker 결과 거부 | `push-lifecycle.mjs:154-163` | lease 만료 후 재claim, 구 claim 기록 무효. receipt stale은 NO_TEST | PUSH-031, PUSH-032, PUSH-033 |
| 재시도 가능 오류 | `push-lifecycle.mjs:83-84,100-104`; 분류 단위 `push-delivery.test.ts:87-94` | receipt retry DB 전이는 NO_TEST(분류기 단위만) | PUSH-037, PUSH-038, PUSH-040 |
| 영구 실패 | `push-delivery.test.ts:80-85`(MessageTooBig 단위); `push-lifecycle.mjs:238-245`(만료), `:231-236`(config_error) | MessageTooBig DB 종결은 NO_TEST | PUSH-023, PUSH-039, PUSH-041 |
| 무효 토큰 | `push-lifecycle.mjs:132-145`(receipt+새 등록 보호), `:163-164`(ticket); `push-delivery.test.ts:80-85,87-94` | — | PUSH-014, PUSH-043 |
| 중복 이벤트 억제 | `push-lifecycle.mjs:87-89`; `v16-notifications.mjs:52-53` | unique(job,token) 재materialize 직접 단언은 NO_TEST | PUSH-004, PUSH-006 |
| 잘못된 목적지 | `push-contract.test.ts:63-76`(허용목록 fallback); `push-lifecycle.mjs:72-73`(서버 인가) | — | PUSH-053, PUSH-054, PUSH-056 |
| worker 장애·재획득 | `push-lifecycle.mjs:154-160`; `v16-notifications.mjs:124` | "접수 후 crash→중복" 경로는 NO_TEST(문서 명시만) | PUSH-035, PUSH-036 |
| Cron 호출 | **NO_TEST** | `push_dispatch_tick`/cron 참조 테스트 0건, Vault/환경 게이트 no-op 미검증 | PUSH-059, PUSH-060 |
| receipt 정상 종결 | `push-lifecycle.mjs:105-110` | 24시간 receipt_expired 전이는 NO_TEST | PUSH-050, PUSH-051 |
| payload 계약/축소 | `push-delivery.test.ts:21-67`; `push-contract.test.ts:20-61` | — | PUSH-001, PUSH-002, PUSH-046, PUSH-047, PUSH-052 |
| 등록 fence/계정 전환 | `push-registration.test.ts:38`, `:51`; `push-lifecycle.mjs:38-60` | — | PUSH-009~016 |
| 확장/플러그인 정적 계약 | `push-plugin.test.mjs:9,18,24,36`; `push-avatar.swift:4-22` | — | PUSH-052 |

NO_TEST 추가: cron 호출 전체, receipt retry DB 전이, MessageTooBig DB 종결, receipt_expired 전이, 접수 후 crash 중복 경로, receipt stale claim, silent drop 기록 부재, 서버 허용목록 부재.

## 3. 실행 결과 (격리 환경, 의존성 설치 없음)

환경: Node v24.22.1, 루트·frontend 모두 `node_modules` 부재. 루트 `package.json` test 스크립트 포함 여부를 확인한 뒤 순수 단위만 개별 실행했다.

| 명령 | 결과 |
|---|---|
| `node --test infrastructure/supabase/functions/_shared/push-delivery.test.ts` | **PASS** — 10 tests, 10 pass, 0 fail (네트워크·자격증명 불필요) |
| `node --test frontend/tests/integration/push-plugin.test.mjs` | **FAIL(환경)** — `Cannot find module 'expo/config-plugins'` 로드 실패. 단언 실패가 아니라 의존성 미설치이며 설치하지 않았다 |
| Jest 단위 2종, DB 통합 2종, Swift | **NOT_RUN** — jest/테스트 스택 DB/Swift 툴체인·의존성 부재 |

PASS 규칙(6): PUSH-002, PUSH-039, PUSH-040, PUSH-046, PUSH-047, PUSH-052 — 실행한 단위 테스트가 직접 커버하는 분류·payload 규칙에만 부여했다. DB backoff(PUSH-037)는 dead code `retryDelaySeconds` 테스트만 있어 NO_TEST, APNs 매핑(PUSH-066)은 미구현이라 NO_TEST다. 나머지 근거 있는 규칙은 NOT_RUN, 근거 없는 규칙은 NO_TEST다. KEEP(재사용 후보)과 테스트 검증을 구분한다.
