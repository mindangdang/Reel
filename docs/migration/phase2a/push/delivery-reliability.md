# 전달 신뢰성 — claim / fence / retry / Cron / 장애 복구

각 항목을 분리 분석한다. 규칙: PUSH-023, PUSH-029~044, PUSH-059~064. 의미론은 at-least-once이며 exactly-once를 주장하지 않는다(`202612170170_v173_push_delivery.sql:5`, PUSH-028).

## 1. Claim

| 큐 | 선택 조건 | 순서 | batch | lease | 소유권/fence |
|---|---|---|---|---|---|
| notifications (`202612020014…sql:52-63`) | 미처리, attempts<5, `can_read_notice`, lease 만료/null, quiet-hours(deposit/checkin 우회) | `created_at`(id tiebreak 없음) | 40, `FOR UPDATE SKIP LOCKED` | 2분, attempts claim 시 +1 | attempt 번호를 materialize/finish에 echo |
| v16 jobs (`202612150144…sql:223-232`) | 미종료, due 경과·미만료, attempts<5, lease 만료/null, quiet 아님 | `due_at,id` | 40, SKIP LOCKED | 2/4/8/16/32분(attempts 0→4), attempts+1 | attempt 번호 |
| deliveries (`202612170173…sql:112-120`) | queued/retry, attempts<5, due, 미만료, lease 만료/null | `next_attempt_at,id` FIFO, **우선순위 없음**(optional/required 무구분) | DB 상한 100, worker 25×≤4회=실행당 ≤100 | 2분, attempts+1 | `claim_id` uuid |
| receipts (`…173…sql:68-77`) | ticketed, ticket 후 15분, 직전 claim 후 10분 | `ticket_at,id` | 상한 1000, worker 1000 | lease 없음, 10분 재claim 창 | `claim_id` uuid |

- 동시 worker: 전부 SKIP LOCKED + 조건부 lease 갱신이 한 문장이라 같은 행을 같은 창에서 중복 claim하지 못하고 작업을 분할한다(잠금 의미론에서 추론). worker 신원은 기록되지 않는다.
- lease 만료 재획득: 다음 claim이 만료 행을 재선택하고 새 `claim_id`를 발급한다. attempts 재증가는 job/delivery claim만 해당하고 receipt claim은 attempts를 증가시키지 않는다. crash loop가 provider 호출 없이도 5회 예산을 소모한다(PUSH-031, PUSH-036).
- `claim_push`는 legacy+social 합산 최대 80 job 반환, wrapper가 badge+v1 envelope 부착. 토큰 0개 job도 claim+finish되어 조용히 버려진다(PUSH-044).
- notifications 큐에는 claim 만료가 없어 24시간 지난 행도 claim되지만 materialize가 비어 조용히 종료된다.

## 2. Fence

- 식별자 층위(PUSH-034): delivery send/receipt=`claim_id`(claim마다 재발급, 기록 시 제거), job=`attempts` 카운터, 토큰=`registration_id`, 설치=`generation` revision. 설계 의도는 173 머리 주석에 명시("unique lease claim fences send and receipt completions independently of the job's own lease", `…173…sql:1-2`).
- stale 완료 방지: ticket 기록은 `(id,claim_id)`+lease 유효+상태, receipt 기록은 `(id,claim_id,ticket_id)`+10분 창+ticketed를 요구한다. 재획득 후 구 worker 기록은 0행 no-op(오류 없음). 구 worker는 재등록 토큰 삭제도, superseded job attempt로 materialize도 할 수 없다.
- 비대칭: notifications `finish_push`는 lease 미검사(attempt만), v16 finish는 lease 검사. receipt 기록은 lease 대신 claim 창 검사. 만료 sweep은 fence 없이 상태+시간 조건만으로 동작한다(행 잠금으로 기록과 직렬화, 추론).

### 중복 발송 vs 중복 상태 변경 (PUSH-035)

- 중복 **상태 변경**: claim_id fence로 방지. 현재 claim 소유자 기록만 적용되고 terminal은 재claim되지 않는다.
- 중복 **외부 발송**: 가능. provider 요청은 DB 트랜잭션 밖, 재인가(T7)와 기록(T8) 사이에 있다. 장애 구간 = provider 접수 성공 후 worker crash / 기록 RPC 실패 / 2분 lease 만료 → 행이 queued/retry로 남아 재claim·재발송되고, 첫 worker의 늦은 기록은 fence-out되어 DB에는 한 결과만 남는다.
- job tier 창은 더 좁다: materialize `on conflict do nothing`이 중복 delivery 행을 막지만, claim 사이에 토큰 집합이 바뀌면 새 토큰 행이 추가 발송될 수 있다(추론).
- provider idempotency/dedupe 키는 보내지 않는다(payload `eventId`는 있으나 provider dedupe 여부는 UNKNOWN).
- transport 모호성은 명시적으로 재시도 대상: fetch throw/timeout(8초) → 전 건 `TransportError`→retry. 실제로 접수된 발송이 반복된다(PUSH-042).
- receipt 재claim은 provider 재조회(읽기 전용)라 무해하고 기록은 fence된다.

## 3. Retry

분류(`push-delivery.ts:163-187`, config 재매핑 `push-worker.ts:68-70,93`):

| 단계 | 재시도 가능 | 영구 실패/종결 |
|---|---|---|
| ticket | ticket 누락, 미지 오류, transport 오류 | `DeviceNotRegistered`→invalid_token, `MessageTooBig`→failed, config 집합→config_error |
| receipt | `MessageRateExceeded`→retry(전체 재발송), receipt 부재→대기 | `DeviceNotRegistered`→invalid_token, config 집합→config_error, **미지 오류→failed**(ticket과 비대칭) |

- `config_error`는 terminal(PUSH-041): claim 경로가 선택하지 않고 14일 정리만 제거. 자격 장애 중 시도분 영구 소실, 신호는 503+heartbeat 생략.
- backoff 정본은 DB `push_backoff(attempt)=min(30*2^(attempt-1),3600)`초(`202612170170…sql:133-136`). attempts가 claim 시 증가하므로 실제 지연 30/60/120/240초, 3600 상한은 도달 불가(추론), **jitter 없음**. TS `retryDelaySeconds`(jitter 포함)는 미사용 dead code(PUSH-037).
- 최대 5 claim(PUSH-038). receipt 재시도에 새 예산 없음: 5번째 ticketed+재시도 receipt=`failed`.
- 만료: delivery `expires_at`=min(job 만료, token valid_until) ≤24시간. 만료 queued/retry는 다음 `push_claim_retries` sweep에서 `failed`/`expired`(독립 sweeper 없음). v16 job 만료는 claim만 멈추고 실패 기록 없이 14일 정리까지 잔존.
- 장애 후 복구: 매분 cron이 재호출, due retry가 실행당 ≤100 발송+≤1000 receipt로 FIFO drain. 큰 backlog는 분당 약 100건씩 줄고 그 사이 만료분은 `failed`가 된다(산술 추론). circuit breaker/backpressure는 batch 상한 외 없음.

## 4. Cron 및 장애 복구

- dispatch cron: `cron.schedule('dongne-push-dispatch','* * * * *', push_dispatch_tick)`(`202612170174…sql:67`, A1 `cron:dongne-push-dispatch`). 로컬 재생 사실이며 **운영 등록 상태는 UNKNOWN**(PUSH-059, PUSH-070).
- tick no-op 조건: mock, `vault.decrypted_secrets` 부재, `net.http_post` 부재, 환경이 staging/production 아님, endpoint 형식 불일치, secret 길이<32 — 전부 조용히 종료(`:53-64`). pg_net은 비동기라 tick 성공≠worker 실행.
- worker 진입: POST+`PUSH_WORKER_SECRET` 인증(실패 401), 한 실행=materialize 1회→delivery claim ≤4회→receipt ≤1000. config_error 시 503+heartbeat 생략, 성공 시 `pilot_health` heartbeat upsert(PUSH-060). RPC/provider throw 시 503, 부분 진행은 RPC 단위 커밋(교차 RPC 원자성 없음).
- 스케줄러 중복: 상태 안전(SKIP LOCKED+claim_id), 중복 발송은 lease 만료 창에서만 가능(PUSH-063).
- worker 중단 복구: job lease 2분/2~32분, delivery lease 2분, receipt claim 10분 만료 후 재claim. dead-letter 큐 없음: 영구 실패는 terminal 행으로 14일 보존 후 삭제, terminal→queued 재큐 RPC 없음(PUSH-044).
- 실패 누적: terminal 행은 일일 retention(`23 4 * * *`)까지 누적, v16 retention `17 4 * * *`. attempts 소진 notifications는 어떤 정리도 닿지 않아 무기한 잔존(추론).
- 모니터링: `push_delivery_metrics()` 24시간 상태별 건수·invalid/config·pending·awaiting(`202612170170…sql:232-245`), `pilot_health`가 cron 성공·heartbeat 5분 신선도 포함(`202612170174…sql:22-45`). 알림/에스컬레이션 코드 없음, 폴링 주체 UNKNOWN(PUSH-062). byState는 생성 시각 기준이라 24시간 지난 stuck retry는 byState에서 사라지지만 pendingRetries에는 남는다(추론).

## 5. 신뢰성 위험 후보

1. `config_error` terminal — 자격/설정 장애 구간 delivery 영구 소실. APNs 전환 시 재결정 필요(PUSH-041, PUSH-066).
2. 중복 외부 발송 창 — provider 요청~기록 사이 crash/lease 만료/transport 모호성, dedupe 키 없음(PUSH-035).
3. attempts claim 시점 소모 — crash loop·억제가 예산 소진, 5번째 ticketed+재시도 receipt 종결(PUSH-031).
4. 무기록 silent drop — 토큰 0개 job, 24시간 지난 notification, 만료 v16 job, attempts 소진 notification(PUSH-044).
5. jitter 없음 + 분당 약 100 drain + 24시간 만료 — 장애 후 backlog 일부 `failed`(PUSH-037, PUSH-063).
6. cron silent no-op + pg_net fire-and-forget — 탐지는 heartbeat 신선도뿐, 알림 UNKNOWN(PUSH-059, PUSH-062).
7. receipt 미지 오류→영구 failed vs ticket 미지 오류→retry 비대칭. Expo receipt 모델(15분/24시간)은 APNs 대응이 없어 재설계 필요(PUSH-040, PUSH-050, PUSH-051).
8. `job_id` FK 없음, vestigial 컬럼, dead code, 운영 소비자 미발견 `guard_v16_group_push`(RM-10, 테스트 소비자는 존재)(PUSH-026, PUSH-027).
