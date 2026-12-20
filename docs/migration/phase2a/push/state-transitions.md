# 상태 전이 — delivery · job · 토큰

실제 구현에 있는 상태명만 기록한다. 최종 유효 정의 기준: 마이그레이션 170/172/173/174, `claim_push` 체인(170 래퍼→144판→014판), `finish_push` 체인(144판→005판). 규칙 ID는 `rules.json` 참조.

## 1. Delivery 상태 (9개)

`app_private.push_deliveries.state` check 제약(`202612170170_v173_push_delivery.sql:28-30`, PUSH-019):

`queued`, `retry`, `ticketed`, `receipt_ok`, `receipt_expired`, `suppressed`, `invalid_token`, `failed`, `config_error`

Terminal: `receipt_ok`, `receipt_expired`, `suppressed`, `invalid_token`, `failed`, `config_error` (retention 정리 집합과 동일, `202612170174_v173_push_operations.sql:71-73`). 구 170 materialize의 `waiting`은 반환 라벨일 뿐 DB 상태가 아니었고 173에서 사라졌다. 기기 표시·사용자 확인 상태는 없다(PUSH-028).

흐름: 이벤트 → job 행 → `claim_push` lease → `push_materialize_deliveries`(기기별 행) → `finish_push` → `push_claim_retries` lease+claim_id → `push_authorize_deliveries`(라이브 payload 재구성) → provider 발송 → `push_record_tickets` → `ticketed` → `push_claim_receipts` → provider receipt → `push_record_receipts` → terminal 또는 `retry`.

| # | 전이 | 실행 주체 | 선행 → 후속 | 조건 / fence | DB 쓰기 | 규칙 |
|---|---|---|---|---|---|---|
| T1 | enqueue(optional) | `messages`/`v16_moment_reactions` 트리거 | — → v16 job 미종료 | 멤버·active·safe-pair, mode≠`off`, 이벤트 미기록(`202612150144_v16_group_notifications.sql:105-110`); realtime due=다음 분·만료 +2시간, digest due=digest_hour·만료 +8시간(`:111-114`) | job upsert `(room,person,mode,due_at)`, event insert on conflict do nothing(`:113-120`). 그룹 채팅 인박스 행은 `push_processed_at` 선기록(`:156-167`) | PUSH-004, PUSH-006 |
| T2 | enqueue(non-optional) | `notifications` insert 생산자 | — → 미처리 | 스키마 기본값(attempts 0, lease null) | 행만 insert, dedup 키 없음 | PUSH-007 |
| T3 | job claim | worker `claim_push` | 미처리/미종료 → leased | §`delivery-reliability.md` claim 표 | attempts+1, lease 설정(양 tier) | PUSH-029 |
| T4 | materialize | worker | — → `queued` | batch ≤400; job fence `(jobId,attempt)`+미종료+lease 유효; 토큰 소유·`invalidated_at is null`·`valid_until>now`; deadline=min(job 만료 또는 생성+24h, token valid_until)>now (`202612170173_v173_push_delivery_authorization.sql:8-37`) | `queued` delivery insert, `on conflict(job_id,token) do nothing`, payload/badge 미저장 | PUSH-020, PUSH-021 |
| T5 | job finish | worker, materialize 직후 무조건 | leased → processed/finished | notifications: attempt 일치만(lease 미검사); v16: attempt+lease 유효 | `push_processed_at`/`finished_at` 기록. delivery 결과와 무관 | PUSH-022 |
| T6 | delivery claim | worker `push_claim_retries(25)` ≤4회 | `queued`/`retry` → 동일 상태 leased | 사전 sweep: 만료/attempts≥5+lease 만료 → `failed`/`expired`(`…173…sql:110-111`) | `lease_until=now+2분`, `claim_id` 재발급, **attempts claim 시점 +1**(`:119`) | PUSH-023, PUSH-030, PUSH-031 |
| T7 | 재인가 | worker `push_authorize_deliveries` | leased → 상태 변화 없음 | `(id,claim_id)`+상태+lease 유효; 토큰 삼중 일치·동의·만료·라이브 재구성(`:263-281`) | 없음(읽기 전용). 탈락 시 T8로 `suppressed`/`guard_recheck` | PUSH-005, PUSH-024 |
| T8 | ticket 기록 | worker, provider 발송 후 | `queued`/`retry` → `ticketed`/`retry`/`failed`/`suppressed`/`invalid_token`/`config_error` | fence `(id,claim_id)`+lease 유효+상태(`:55`) | `retry`+attempts≥5→`failed`; ticket_id/at, next_attempt_at=backoff, lease/claim/payload 제거; `invalid_token`이면 삼중 일치 토큰 삭제(`:49-59`) | PUSH-032, PUSH-039, PUSH-043 |
| T9 | receipt claim | worker `push_claim_receipts(1000)` | `ticketed` → `ticketed`(receipt-claimed); sweep → `receipt_expired` | sweep: ticket 후 24시간 경과 무조건 종결(`:66-67`); claim: ticket 후 15분+직전 claim 후 10분, SKIP LOCKED(`:70-74`) | `receipt_claimed_at=now`, `claim_id` 재발급 | PUSH-050, PUSH-051 |
| T10 | receipt 기록 | worker | `ticketed` → `receipt_ok`/`retry`/`failed`/`invalid_token`/`config_error` | fence `(id,claim_id,ticket_id)`+상태+claim 후 10분 이내(`:98-99`); receipt 부재 시 기록 없이 대기 | `retry`+attempts≥5→`failed`; retry는 ticket 폐기+backoff 후 전체 재발송; `invalid_token` 토큰 삭제(`:92-103`) | PUSH-033, PUSH-040 |
| T11 | 억제(측면 경로) | 사용자 설정/마이그레이션 | `queued`/`retry`(일부 `ticketed`) → `suppressed` | 알림 끄기 시 수신자 대기분 억제(`202612170170…sql:331-335`); 172 업그레이드 1회 억제(`202612170172…sql:19-20`) | payload 제거, last_error 기록; lease/claim_id는 지우지 않음(진행 중 행은 T8 fence에서 상태 불일치로 탈락) | PUSH-017 |
| T12 | retention 삭제 | cron cleanup | terminal → 삭제 | terminal+14일 경과(`202612170174…sql:71-73`) | delivery 삭제; 토큰/orphan installation 30일, v16 job 만료+14일(`:74-77`) | PUSH-025 |

## 2. Job tier (상태 컬럼 없음)

- `public.notifications`: `push_processed_at is null` + `push_lease_until` + `push_attempts`. attempts 5회 소진·24시간 경과 행은 실패 상태 없이 잔존/조용히 종료된다(PUSH-044).
- `app_private.v16_group_push_jobs`: `finished_at is null` + `lease_until` + `attempts` + `due_at`/`expires_at`. 만료된 미종료 job은 14일 정리까지 실패 기록 없이 남는다.
- job 완료는 delivery 결과를 기다리지 않으며 delivery가 독립 재시도한다(PUSH-020, PUSH-022).

## 3. 토큰 상태 전이 (상태 컬럼 없음)

존재 여부 + `valid_until`/`invalidated_at`/`registration_id`/`installation`으로 표현된다(PUSH-009~018).

| 전이 | 조건 | 결과 |
|---|---|---|
| 등록/갱신 | capability 해시, generation<revision, account=auth.uid(), active+동의 (`202612170172…sql:22-75`) | 토큰 upsert, `valid_until=now+24h`, registration_id 유지/재발급 |
| stale 등록 거부 | revision ≤ generation | `registered:false`, 쓰기 없음 |
| 소유권 충돌 거부 | 타 installation+타 계정 토큰이 아직 유효 | 예외, 이전 등록 만료 대기 |
| 해제 | 무계정 reconcile 또는 허용 조건 불충족 | installation 토큰 행 삭제 |
| 알림 끄기/계정 삭제 | 설정 변경/삭제 요청 | 토큰 전부/즉시 삭제 + 대기 delivery 억제 |
| 무효 토큰 삭제 | `invalid_token` + 삼중 일치 | device_tokens 행 삭제 |
| 만료 | `valid_until` 경과 | materialize/authorize 제외, delivery 만료 상한; 30일 후 정리 삭제 |

`invalidated_at`을 set하는 코드는 최종 구현에서 발견되지 않았다(삭제 방식만 사용, PUSH-027). 토큰 만료 자체는 delivery를 전이시키지 않고 T4/T7을 막은 뒤 T6 sweep에서 `failed`/`expired`가 된다.

## 4. 객체 인벤토리 (A1 ID verbatim)

| 객체 | A1 ID | 핵심 컬럼/제약 |
|---|---|---|
| push_deliveries | `table:app_private.push_deliveries` | state 9값, attempts, claim_id, lease_until, next_attempt_at, expires_at, ticket_id/at, receipt_claimed_at, `unique(job_id,token)`, job_id FK 없음, RLS+권한 회수 |
| notifications | `table:public.notifications` | push_processed_at/lease/attempts, private_post unique |
| v16_group_push_jobs | `table:app_private.v16_group_push_jobs` | mode realtime/digest, due/expires, attempts, lease, finished_at, `unique(room,person,mode,due_at)` |
| v16_group_push_events | `table:app_private.v16_group_push_events` | PK `(person,actor,subject,kind)` dedupe |
| device_tokens | `table:public.device_tokens` | PK token, installation FK, registration_id, valid_until, invalidated_at(vestigial) |
| push_installations | `table:app_private.push_installations` | PK capability 해시, generation |
| push_preferences | `table:app_private.push_preferences` | preview_enabled 기본 false |
| v16_group_notification_preferences | `table:app_private.v16_group_notification_preferences` | PK `(room,person)`, mode realtime/digest/off |
| pilot_worker_health | `table:app_private.pilot_worker_health` | worker heartbeat |

함수 최종 정의: `rpc:public.claim_push()`(170:260-285), `function:app_private.claim_push_before_v173()`(144:218-238), `function:app_private.claim_push_before_v16_social()`(014:51-79), `rpc:public.finish_push(jsonb)`(144:252-260), `rpc:public.push_materialize_deliveries(jsonb)`(173:8-37), `rpc:public.push_authorize_deliveries(jsonb)`(173:263-281), `rpc:public.push_record_tickets(jsonb)`(173:39-60), `rpc:public.push_claim_retries(integer)`(173:106-126), `rpc:public.push_claim_receipts(integer)`(173:62-81), `rpc:public.push_record_receipts(jsonb)`(173:83-104), `function:app_private.push_backoff(integer)`(170:133-136), `rpc:public.reconcile_push_installation(text, bigint, uuid, text, text, text)`(172:22-77), `function:app_private.push_dispatch_tick()`(174:49-65), `function:app_private.push_delivery_cleanup()`(174:69-78). 전체 연결은 `dependency-roots.json` 참조.
