# Sprint 3.5 M3 운영 계약 제안 + M2 재만남 결제 계약 요구사항

> 상태: **제안(proposal)**. 이 문서는 계약 제안이며 구현·정책 확정이
> 아니다. 운영자 권한, DB 스키마, RPC는 이 문서로 생기지 않는다.
> 기준선: main `0b0dc6f` (migration `.001`~`.031`).
> 범위: M3 운영(신고 심사·계정 제한·출석 분쟁·환불 실패/대사·Worker
> 가시성·감사 로그·인가 모델) 계약 제안과, M2 재만남 유료 결제
> 계약 요구사항. 서버 구현 레인은 Codex이며, 이 문서는 Codex가
> 그대로 구현 착수할 수 있는 정밀도를 목표로 한다.
> 정본 관계: principal·멱등·오류 taxonomy 공통 규칙은
> [08-api-security-client-contracts.md](08-api-security-client-contracts.md)
> §1, PP-C-26(operator.adjudicate)·PP-C-27(worker)이 상위 계약이다.
> 미결정 정책은 §5 표에 의존성으로만 표시하고 여기서 확정하지 않는다
> ([11-open-decisions.md](11-open-decisions.md) §5 일정 준수).
>
> 구현 상태 (2026-12-30): §2.6~2.7 인가·감사는 S4-B1(`.038`),
> §2.3~2.4 금융 심사는 S4-B2(`.039~.040`), §2.1 신고 심사와
> §2.2 계정 제한·해제는 S4-B3(`.041~.043`)로 구현됐다. 확정 정책은
> OD-S4-04~09([04 레지스트리](../04-owner-technical-decisions.md)
> §0.5)이며, 이 제안과 충돌하면 승인된 최신 계약이 우선한다.
> 만료 자동 해제의 lifecycle Worker 연결은 B4 통합 단계다.

인용 표기: `.NNN:행`은
`infrastructure/foundation/supabase/migrations/`의 해당 번호
migration 파일 행이다. iOS 인용은 `ios/Reel/` 기준 상대 경로다.

## 1. 현황 감사 요약

### 1.1 공통 인가 자세 (검증됨)

- 도메인 테이블은 `reel_private` 스키마에 있고, 해당 스키마는
  `public`/`anon`/`authenticated`로부터 revoke-all이다. 클라이언트
  접근은 `public`의 SECURITY DEFINER RPC뿐이며, RPC 내부에서
  actor·관계·상태를 재인가한다.
- RLS는 deny-by-default로 켜져 있다(예: `safety_report`
  `.013:70`). 정책이 없는 테이블은 직접 조회가 불가능하고, RPC
  경유만 허용된다.
- `anon` grant는 `invite_preview(text)` 하나뿐이다(`.007:2339`,
  `anon, authenticated`). 그 외 모든 RPC는 `authenticated` 또는
  `service_role` 전용이다.
- iOS 앱에는 service-role 키도, 운영 RPC 호출도 없다. 앱이 보유한
  키는 `publicKey`뿐이다(`Networking/FoundationAPIClient.swift:5-15`,
  apikey 헤더 `:165`). `Networking/LocalAuthService.swift:14-33`도
  공개 키 기반 로컬 인증만 수행한다. 즉 **운영 표면은 사용자 앱에
  전혀 존재하지 않으며, 이 제안도 그 상태를 유지한다**(§2.7).

### 1.2 service-role 전용 표면 인벤토리

현재 `service_role`에만 grant된 RPC 전수다. 전부 "서버 전용
작업자/중계" 용도이며, 사람 운영자를 위한 표면은 하나도 없다.

| RPC | 용도 | grant 근거 |
|---|---|---|
| `profile_photo_attest` | 프로필 사진 검증 attestation | `.004:33` |
| `discovery_photo_resolve` | 탐색 사진 발급 재인가 | `.019:870`, `.020:1661` |
| `reservation_worker_*` | 예약 만료·승격 worker | `.021:917`, `.022:1202` |
| `payment_provider_event_ingest` | provider 이벤트 수신 | `.024:1709-1723` |
| `payment_refund_claim` | 환불 실행 claim | `.024:1709-1723` |
| `payment_reconciliation_open` | 대사 케이스 열린 목록 조회 | `.024:1709-1723` |
| `meeting_settlement_review` | 정산 심사 판정 | `.025:3740-3742` |
| `meeting_worker_run` | Meeting 수명주기 worker | `.025:3740-3742` |
| `lifecycle_worker_backlog` | worker backlog 조회 | `.026:1689` |
| `group_worker_run` | Group/재만남 worker | `.028:1603-1604` |
| `answer_media_attest` / `answer_media_resolve` | 답변 미디어 검증·발급 | `.029:1142-1144` |

### 1.3 핵심 공백

- **operator principal은 문서에만 있다.** 08 §1의 principal 목록과
  PP-C-26(operator, aal2)이 전부이며, 코드에는 운영자 레지스트리도,
  역할 검사도, 운영자 식별자 컬럼도 없다.
- 따라서 현재 운영 행위는 곧 service-role 키 보유 행위다.
  **service-role 보유자 = 전권**이며, 누가·왜·언제 했는지의
  행위자 귀속(actor attribution)이 불가능하다. 판정 RPC인
  `meeting_settlement_review`조차 운영자·사유·멱등 키를 받지 않는다
  (§2.3).
- 큐를 "읽는" 표면은 일부 있으나(대사 open 목록, backlog) 큐를
  "닫는" writer가 없는 영역이 셋이다: 신고 심사(§2.1), 계정 제한
  (§2.2), 대사 해소(§2.4). 이 셋은 데이터가 쌓이기만 하고 해소
  경로가 없어, 출시 후 첫 사건에서 곧바로 수작업 SQL이 된다.
  수작업 SQL은 감사 기록도, CAS도, 멱등도 없다.

이 문서의 제안은 세 층이다. (1) 운영자 레지스트리 + 감사 로그라는
토대(§2.6, §2.7), (2) 기능별 큐/판정 계약(§2.1~§2.5), (3) M2
재만남 결제 계약 요구사항(§3). 우선순위는 §6.

## 2. 기능별 gap + 계약 제안

공통 규칙(모든 `ops_*` RPC에 적용):

- 호출자는 §2.7의 ops 백엔드(Edge/서버)뿐이다. RPC는
  `service_role` 전용 grant를 유지하고, 운영자 식별·역할 검사는
  RPC 내부에서 `operator_account` 레지스트리로 수행한다.
  service-role 키만으로는 판정이 불가능해야 한다(유효한 운영자
  행 + 역할 + aal2 세션 증거가 함께 필요).
- 모든 쓰기는 `(operator_id, action, target_id, idempotency_key)`
  scope의 receipt를 남기고, 같은 key·다른 digest는
  `IDEMPOTENCY_CONFLICT`다(08 §1 승계).
- 모든 상태 전이는 기대 revision/상태를 받는 CAS로 수행한다.
  불일치는 `STATE_CONFLICT`이며, 운영자는 재조회 후 재판단한다.
- 모든 판정·제한·해소에는 사유 코드(reason code)가 필수다.
  자유 텍스트 메모는 선택이며, 사유 코드 taxonomy 자체는 Owner
  결정 의존 항목이다(§5).
- 존재 비공개: 권한 없는 운영자·비운영자에게 대상 존재를 드러내지
  않는 오류를 반환한다(08 §1 `FORBIDDEN`/`NOT_FOUND` 동일 응답).
- 모든 쓰기와 민감 읽기는 §2.6 감사 로그에 같은 트랜잭션으로
  기록한다. 감사 기록 실패 시 본 전이도 실패한다.

### 2.1 신고 접수·심사

**있는 것**

- `safety_report` 테이블: reporter/target, `reason_code`,
  `statement`(≤2000자), `context_team_id`, 상태 어휘
  `submitted/under_review/resolved/rejected`(`.013:49-70`).
- 맥락 앵커 확장: `context_application_id`, `context_kind`
  (`question/answer/chat_message/meeting`), `context_ref_id`
  (`.025:116-123`).
- 접수 RPC 3종: 팀 맥락(`.015:272`), 신청 맥락(`.020:1534`),
  Meeting 맥락(`.025:3474`). 신고자 본인 조회(`.015:375`).

**없는 것**

- **상태 writer가 없다.** `under_review/resolved/rejected`로
  전이시키는 코드가 없어 모든 행이 `submitted`에 머문다.
  증거 보존·파기(purge) 재개 조건도 상태 전이에 묶여 있어 함께
  멈춰 있다.
- 큐 조회, 담당자(assignee), 판정(decision), 판정자·판정 시각
  컬럼이 없다.
- `reason_code` taxonomy가 미결정이다(R-36, §5). 현재는 형식
  검사(`^[a-z][a-z0-9_]*$`, ≤64자)만 있다.

**제안**

스키마 추가(전진 migration, 기존 행 무손상):

```text
safety_report += assignee_operator_id, decided_by_operator_id,
  decided_at, decision_code, decision_reason_code,
  revision bigint not null default 0
index: (state, created_at, id) where state in
  ('submitted','under_review')   -- 큐 스캔용
```

RPC:

| RPC | 역할 | 입력 → 출력 | 규칙 |
|---|---|---|---|
| `ops_report_list` | `safety_reviewer` 이상 | 상태·기간·cursor → 큐 행 목록(본문 제외: id, reason_code, context_kind, 접수 시각, 담당자, revision) | 목록에서는 `statement`·신고자/대상 식별자를 노출하지 않는다(마스킹 DTO) |
| `ops_report_get` | `safety_reviewer` | report_id → 상세(본문·맥락 앵커·당사자 최소 식별) | **조회 자체를 감사 기록**(view auditing). 맥락 원본(질문/채팅 본문)은 이 RPC가 직접 반환하지 않고, 별도 재인가 발급 경로로만 연다 |
| `ops_report_claim` | `safety_reviewer` | report_id, 기대 revision, 멱등 키 → `under_review` + 담당자 지정 | CAS. 이미 담당자가 있으면 `STATE_CONFLICT` |
| `ops_report_decide` | `safety_reviewer` | report_id, 기대 revision, decision(`resolved`/`rejected`), decision_reason_code, 메모?, 멱등 키 → 최종 상태 | `under_review`에서만 전이. 판정과 동시에 증거 보존/파기 재개 조건을 확정한다(파기 실행 자체는 worker) |

전이표: `submitted → under_review → resolved|rejected`.
종결 상태에서의 재개(reopen)는 제안하지 않는다. 오판 정정은 새
신고 또는 §2.2 제한 해제로 다루며, 재개가 필요해지면 별도 계약으로
추가한다. 신고 판정이 곧바로 계정 제한을 만들지 않는다(§2.7 역할
분리). 판정 결과의 신고자 통지는 결과만(result-only)이며, 대상
제재 여부·사유를 포함하지 않는다.

### 2.2 계정 제한/해제

**있는 것**

- `account_state` 어휘 `normal/restricted/underage/deletion_pending`
  (`.002:10-11`).
- capability 차단: `restricted` 계정은 주요 행위 RPC에서
  `ACCOUNT_RESTRICTED`로 거부된다(`.002:85-105` 및 각 RPC의
  재검사). 제한 해제는 곧 capability 복구다.
- guard epoch(`.001:9-13`): epoch 증가로 기존 세션·journal의
  stale 응답을 무효화하는 장치가 이미 있다.
- safety fence(`.017:136-160`): 차단 관계의 cascade 차단 장치.

**없는 것**

- **`restricted`로 설정하는 writer가 없다**(테스트 fixture만
  존재). 즉 신고를 심사해도 제재를 집행할 계약이 없다.
- 제한 사유·만료·이의제기(appeal) 기록이 없다. 제한 이력 테이블이
  없다.
- 제한 시 진행 중 신청/예약/Meeting/Group에 대한 cascade 정책이
  미확정이다(§5 Owner 결정).

**제안**

```text
account_restriction (append-only 이력)
  id, account_id, action(restrict|lift), reason_code,
  decided_by_operator_id, related_report_id?,
  effective_from, expires_at?, lifted_at?, created_at
  -- 현재 상태의 정본은 user_account.account_state,
  -- 이 테이블은 "왜·누가·언제"의 정본
```

| RPC | 역할 | 규칙 |
|---|---|---|
| `ops_account_restrict` | `account_admin` | 사유 코드 필수, 만료 시각 선택(무기한은 명시 플래그). 전이는 CAS(기대 `account_state='normal'`). 같은 트랜잭션에서 guard epoch를 증가시켜 기존 세션을 무효화한다. 진행 중 자원에 대한 cascade는 Owner 결정(§5) 전까지 **신규 행위 차단만** 적용하고 기존 예약/Meeting을 임의 취소하지 않는다(fail-closed가 아닌 현상 유지 — 금전 영향이 있기 때문) |
| `ops_account_lift` | `account_admin` | 제한한 운영자와 다른 운영자만 해제할 수 있는 four-eyes 슬롯을 계약에 둔다(활성화 여부는 Owner 결정). 만료 도달 시 worker가 자동 해제하되, 그 전이도 이력·감사 기록을 남긴다 |

이의제기 접수 채널·심사 SLA·taxonomy·기간 상한은 전부 §5 의존
항목이다. 계약은 사유 코드와 만료를 받을 자리만 확정한다.

### 2.3 출석 분쟁 (정산 심사)

가장 완성된 영역이다. 그래도 운영 계약으로는 구멍이 있다.

**있는 것**

- 출석 증거(`.025:517-543`)와 판정 버전
  `attendance_adjudication`(`.025:544-566`).
- 정산 개시 `settlement_open`(`.025:2577-2680`, `.026:820-904`),
  분쟁 제기 `meeting_dispute_file`(`.025:2682-2762`), 심사
  `meeting_settlement_review`(`.026:906`, service-role 전용),
  기한 초과 에스컬레이션(`.026:1638-1658`, 대사 케이스
  `settlement_review_overdue`로 연결).

**없는 것**

- **분쟁 진술(statement)이 저장되지 않는다.** 접수 RPC는
  `p_statement`를 받지만 멱등 digest 계산에만 쓰고 버린다
  (`.025:2704-2712`). 심사자는 진술 없이 증거만으로 판정해야 한다.
- 심사 큐 DTO가 없다. 어떤 케이스가 심사 대기인지 열람할 계약이
  없어, 운영자는 대사 케이스나 DB 직접 조회에 의존해야 한다.
- `meeting_settlement_review`에 운영자·사유·멱등 키가 없다.
  `absent_fault` 재판정은 횟수 제한 없이, 비대칭으로(특정 방향만)
  가능하다. 누가 몇 번 뒤집었는지 추적할 수 없다.
- 재만남 Meeting은 신청(application) 키 기반이라 심사 표면에
  도달할 수 없다(§3 앵커 일반화와 같은 문제).

**제안**

- 진술 저장: `settlement_dispute` 행(또는 `settlement_case` 확장)에
  `statement`, `filed_by`, `filed_at`을 저장한다. 기존 digest
  멱등 의미는 유지한다. 진술 열람은 view auditing 대상이다.
- `ops_settlement_queue`: `settlement_reviewer` 전용. 심사 대기·
  기한 임박·초과 케이스를 마감 순으로 반환(금액·당사자 식별은
  마스킹, 케이스 id·Meeting 시각·상태·revision만).
- `ops_settlement_case_get`: 증거 요약·판정 버전 이력·진술·
  obligation 상태를 한 DTO로. 조회 감사 기록.
- 심사 RPC 개정: `meeting_settlement_review`에
  `(operator_id, reason_code, idempotency_key, 기대 revision)`을
  추가하거나 `ops_settlement_decide`로 신설한다. 재판정은 기존
  판정을 덮어쓰지 않고 **supersede**하는 새 판정 버전을 만들며,
  방향 제한·횟수 상한을 계약에 명시한다(상한 수치는 Owner 결정
  슬롯). 판정 확정 후 금전 이동은 기존 정산 worker가 수행한다 —
  심사자는 판정만 하고 돈을 움직이지 않는다(§2.7).
- 앵커 일반화: 심사 표면의 키를 application에서
  reservation/meeting 앵커로 일반화해 재만남 Meeting도 같은 큐에
  들어오게 한다(§3.3 ingest 일반화와 동일 migration에서 처리 권장).
- 피해팀 지급은 현행대로 `held_external_review`에 머문다.
  법률·PG 검토(§5) 전까지 이 제안은 지급 활성화를 포함하지 않는다.

### 2.4 환불 실패·대사(reconciliation)

**있는 것**

- `payment_refund` 원장(`.024:242-282`), provider 이벤트 ingest
  (`.026:341-664`), 환불 claim(`.026:666-760`).
- `reconciliation_case` 6종 kind: `late_approval_disposition_pending`,
  `amount_mismatch`, `unknown_approval`, `confirm_after_start_pending`,
  `refund_unknown_escalation`(`.024:324-348`) +
  `settlement_review_overdue`(`.025:106-111`). 상태는
  `open/resolved`, dedupe_key 유일.
- 열린 케이스 조회 `payment_reconciliation_open`(`.024:1722-1723`).

**없는 것**

- **해소 writer가 없다.** 큐는 쌓이기만 한다. 더 나쁘게는, 열린
  대사 케이스가 있으면 환불 재시도가 차단되므로(`.026:691-693`)
  해소 경로 부재가 곧 **영구 환불 정지**다.
- 수동 처분(manual disposition) 어휘가 없다. 운영자가 "확인했고
  이렇게 처리했다"를 기록할 자리가 없다.
- `detail` jsonb가 조회 DTO에 그대로 노출될 수 있다(provider
  payload 파편 포함 가능).
- 환불 재시도 상한·backoff 정책이 계약에 없다.

**제안**

`ops_reconciliation_resolve(case_id, 기대 revision, disposition,
reason_code, 멱등 키)` — `finance_reconciler` 전용. disposition은
kind별 전이표로 제한한다. 표에 없는 (kind, disposition) 조합은
`INVALID_STATE`다.

| kind | 허용 disposition | 부수 효과 |
|---|---|---|
| `late_approval_disposition_pending` | `refund_issued` / `already_refunded` | 전액 환불 원장 확인 후 해소. Meeting 부활 금지(승인 결정 유지) |
| `amount_mismatch` | `refund_issued` / `provider_corrected` / `write_off_approved` | 금액 불일치 원본 이벤트는 보존, 차액 처분 기록 필수 |
| `unknown_approval` | `matched_to_obligation` / `refund_issued` / `not_ours` | obligation 연결 시 해당 결제의 확정 재판정을 worker에 위임 |
| `confirm_after_start_pending` | `refund_issued` / `meeting_voided` | 시작 후 확정 금지 원칙 유지 |
| `refund_unknown_escalation` | `refund_confirmed` / `refund_reissued` | provider 조회 결과 첨부 필수 |
| `settlement_review_overdue` | `review_completed` | §2.3 심사 완료가 선행 조건. 이 RPC 단독으로 해소 불가 |

- `ops_refund_retry(refund_id, 멱등 키)` / `ops_refund_abandon`:
  재시도는 상한·backoff를 계약 상수로 명시하고(수치는 운영 결정
  슬롯), abandon은 사유 코드 + four-eyes 슬롯을 둔다. 열린 대사
  케이스가 환불을 막는 현행 가드는 유지하되, 해소 RPC가 그
  잠금을 푸는 유일한 경로임을 명시한다.
- 조회 DTO 마스킹: `detail` 원본을 반환하지 않는다. kind별 허용
  필드 allowlist로 투영하고, 원본 열람은 별도 view-audited 경로로
  분리한다.
- 금전 이동은 여전히 worker claim 경로만 수행한다. 운영자 RPC는
  처분을 기록하고 worker가 집행한다(판정/집행 분리, §2.7).

### 2.5 Worker backlog / heartbeat

**있는 것**

- worker RPC군(§1.2)과 `lifecycle_worker_backlog`
  (`.026:1664-1689`, grant `.026:1689`).
- 드라이버 `infrastructure/foundation/lifecycle-worker-run.mjs`:
  30초 루프(`intervalMs = 30000`), stdout heartbeat
  (`lifecycle_heartbeat` 이벤트), `meeting_worker_run`·
  `payment_refund_claim` 단계 실행.

**없는 것**

- **스케줄러가 등록되어 있지 않다.** 드라이버를 누가, 어디서,
  어떤 키 보관 방식으로 상시 실행하는지가 미정이다.
- 드라이버에 `group_worker_run` 단계가 없다. Group 유지 투표
  만료·재만남 만료·재만남 확정 승격이 상시 실행되지 않는다.
- heartbeat가 stdout에만 있어 영속화되지 않고, 신선도(freshness)
  경보가 없다. 드라이버가 죽어도 아무도 모른다.
- backlog 조회에 가장 오래된 항목의 나이(oldest-age)가 없고,
  Group/재만남, 신고 큐, 대사 큐, 멈춘 provider 이벤트가
  포함되지 않는다. "건수"만으로는 SLA 위반을 판단할 수 없다.

**제안**

- 드라이버에 group 단계 추가: `group_worker_run`을 기존 단계와
  같은 claim/멱등 규약으로 실행하고, 단계별 결과(처리 건수·오류)를
  heartbeat에 포함한다.
- `lifecycle_worker_backlog` 확장: 항목별
  `{count, oldestAgeSeconds}`를 반환하고, 대상에 group/reunion
  만료, `safety_report` 심사 대기, `reconciliation_case` open,
  미처리 provider 이벤트를 추가한다. 임계값 초과 판정은 호출자
  (경보 시스템) 몫으로 두고, RPC는 사실만 반환한다.
- heartbeat 영속화: `worker_heartbeat(worker_kind, instance_id,
  last_seen_at, last_result jsonb)` 테이블에 드라이버가 주기적으로
  upsert하는 service-role RPC `worker_heartbeat_report`를 둔다.
  신선도 경보(예: 마지막 heartbeat 후 N분)는 이 테이블을 읽는
  외부 경보가 담당한다.
- 운영 결정 슬롯(§5): 호스팅 위치, service-role 키 보관·교체,
  실행 주기, 경보 임계값·수신자. 계약은 인터페이스만 확정한다.

### 2.6 감사 로그

**있는 것 (부분 대체물)**

- operation receipt(`.001:20-28`): 사용자 쓰기의 멱등·결과 기록.
- operation/outbox, `provider_event_inbox`: 이벤트·알림 이력.
- `attendance_adjudication` 버전: 판정 이력.

**없는 것**

- **`audit_log` 테이블이 없다.** 08 §1은 "금전·판정·안전 관련
  전이는 audit_log에 기록한다"고 선언하지만 구현이 없다.
  운영 행위(§2.1~§2.4)는 물론, service-role 직접 행위의 귀속도
  불가능하다.

**제안**

```text
audit_log (append-only: update/delete grant 없음, 트리거로 차단)
  id, occurred_at, operator_id, role_at_action,
  action, target_kind, target_id,
  reason_code?, idempotency_key?,
  before_revision?, after_revision?,
  detail jsonb  -- allowlist 투영만. 원본 PII·본문 금지
  index: (target_kind, target_id, occurred_at),
         (operator_id, occurred_at)
```

- **같은 트랜잭션 강제**: 모든 `ops_*` 쓰기는 본 전이와 감사
  기록을 한 트랜잭션에서 수행한다. 감사 insert 실패 시 전이도
  롤백된다. 애플리케이션 규약이 아니라 RPC 내부 구현으로 강제한다.
- **view auditing**: 민감 상세 조회(신고 본문, 분쟁 진술, 대사
  원본, 계정 상세)는 `action='*.view'`로 기록한다. 목록 조회는
  기록하지 않는다(마스킹 DTO 전제).
- `ops_audit_list`: `ops_readonly` 이상, 대상/운영자/기간 필터,
  cursor 페이지네이션. 감사 로그 자체의 조회는 기록하지 않되,
  export 경로는 만들지 않는다.
- 보존 기간은 개인정보 처리방침 결정(§5)에 연동한다. 계약은
  "파기 시에도 해시 체인/요약은 남긴다"는 선택지를 슬롯으로 둔다.

### 2.7 인가 모델

**제안 구조**

```text
운영자 브라우저/도구
  → ops 백엔드 (Edge/서버, aal2 세션 필수)
      service-role 키는 여기만 보관
  → ops_* RPC (service_role grant + RPC 내부 운영자/역할 검사)
  → reel_private 테이블 + audit_log (같은 TX)
```

- `operator_account` 레지스트리: 운영자 신원(auth principal 연결),
  상태(active/suspended), 부여 역할, 부여/회수 이력. 역할 부여
  자체도 감사 기록 대상이며, 최초 운영자 등록은 수작업 절차로
  문서화한다(부트스트랩 문제).
- 역할 어휘와 분리 원칙:

| 역할 | 가능 | 불가 |
|---|---|---|
| `ops_readonly` | 마스킹 큐·backlog·감사 조회 | 상세 본문 열람, 모든 쓰기 |
| `safety_reviewer` | 신고 큐·상세·판정(§2.1) | 계정 제한 집행, 금전 |
| `account_admin` | 제한/해제(§2.2) | 신고 판정(자기 심사 건 제재 금지), 금전 |
| `settlement_reviewer` | 분쟁 큐·판정(§2.3) | 금전 이동 집행, 계정 제한 |
| `finance_reconciler` | 대사 해소·환불 처분 기록(§2.4) | 출석 판정, 계정 제한 |

  핵심 분리 둘: **판정 vs 금전 이동**(판정은 운영자, 집행은
  worker), **신고 심사 vs 제한 집행**(심사자가 곧바로 제재하지
  않는다). 한 사람이 복수 역할을 가질 수는 있으나, 같은 사건에서
  분리 원칙을 위반하는 조합은 RPC가 거부한다(예: 해당 신고의
  심사자가 같은 대상을 제한).
- aal2: ops 백엔드는 2단계 인증 세션(aal2) 없이는 service-role
  호출을 하지 않는다(PP-C-26의 operator(aal2) 승계). RPC는
  운영자 행의 상태와 역할을 매 호출 재검사한다(회수 즉시 반영).
- 멱등 + CAS + 사유 코드는 §2 공통 규칙대로다. 존재 비공개도
  동일하게 적용한다.
- **사용자 앱에는 아무것도 넣지 않는다.** 운영 화면·RPC·키는
  사용자 앱 바이너리와 분리된 표면에만 존재한다(§1.1 현 상태 유지).

## 3. M2 재만남 결제 계약 요구사항 (Codex)

유료(면제 아님) 재만남은 현재 구조적으로 결제 완료에 도달할 수
없다. 이 절은 그 경로를 여는 계약 요구사항이며, 구현은 Codex
레인이다. 금액·기한·환불 의미는 기존 Meeting 결제(Sprint 2 승인
결정)를 동형으로 승계하고, 재만남 고유 전이만 표시한다.

### 3.1 현재 상태 (검증됨)

- 앵커 XOR 일반화 완료: `application_reservation` /
  `participant_reservation` / `payment_obligation` / `meeting`이
  `reunion_proposal_id`를 갖고 `application_id`와 상호 배타다
  (`.028:220-272`).
- `reunion_try_acquire`가 예약 획득과 결제 기한
  `min(acquired_at + 1h, starts_at)`를 정한다(`.028:580-670`).
  면제(waived)면 obligation 4행이 `waived`로 생성되고 provider
  행은 0개다. 유료면 obligation이 `due` 상태로 남는다.
- `reunion_maybe_confirm_paid`(`.028:672-707`): 전원 paid를
  읽으면 확정을 승격한다. 즉 "읽는 쪽"은 준비돼 있다.
- 만료 처분(`.028:813-826`): 기한 내 미결제 시 제안은
  `payment_failed`로 종결된다.
- ProposalDTO의 `myObligation`(`.028:907-954`):
  `{status, amountKrw, paymentDeadline}` 수준의 최소 투영만 있다.
- iOS는 fail-closed다: 유료 재만남에서 결제 진입 UI를 열지 않는다
  (`Group/ReunionViews.swift:542-575`).

### 3.2 정확한 부재

- 결제 RPC 3종이 전부 application 키다: `payment_status`
  (`.024:852`), `payment_intent_create`(`.026:109`),
  `payment_cancel`(`.026:190`). 재만남 obligation으로 intent를
  만들 경로가 없어 **유료 재만남은 확정 도달이 구조적으로
  불가능하고, 항상 `payment_failed`로 끝난다.**
- ingest가 application 앵커를 전제한다. 재만남 obligation에 대한
  provider 이벤트는 `PT404`로 롤백되며, 이벤트 자체가 유실된다
  (`.026:405,567`, inbox 기록 규약 `.021:206-216`). 이는 단순
  미구현이 아니라 **계약 위반 상태**다: provider 이벤트는 어떤
  경우에도 기록 후 처분되어야 하며, 롤백으로 사라져서는 안 된다.
- 확정 분기 `payment_maybe_confirm`도 application 전용이다
  (`.026:540-543`). 재만남 쪽 확정은 worker의
  `reunion_maybe_confirm_paid` 폴링에만 의존한다.

### 3.3 요구사항

**RPC 3종 신설 (또는 앵커 일반화)**

`reunion_payment_status(p_proposal_id)`,
`reunion_payment_intent_create(p_proposal_id, p_idempotency_key)`,
`reunion_payment_cancel(p_proposal_id, p_idempotency_key)`를
신설하거나, 기존 3종을 앵커 일반화한다. 어느 쪽이든:

- receipt scope는 기존 규약 `(principal, action, target,
  idempotency_key)`를 유지하고, action 어휘는 재만남용으로
  구분한다(기존 application receipt와 충돌 금지).
- 인가: 제안의 당사자(구성원)만, 본인 obligation에 대해서만.
  비구성원·부재는 존재 비공개 `PT404`.
- 면제 제안에서 intent 생성 시도는 `INVALID_STATE`로 거부한다
  (제안 — waived obligation에 provider 행이 생기면 안 된다).

**DTO: `payment_dto`(`.026:47-107`)와 필드 동형**

기존 Meeting 결제 UI·클라이언트 타입
(`Meeting/MeetingService.swift:33-186`)을 재사용할 수 있도록
아래 필드를 같은 이름·같은 의미로 반환한다.

```text
{ proposalId, proposalStatus, reservationState, waiverRequested,
  amountKrw: 10000, currency,
  myObligation: { obligationId, status, paidAt, refundedAt } | null,
  myIntent: { status, failureCode } | null,
  paidCount, totalCount,
  paymentDeadline, confirmedAt, graceUntil, fullRefundUntil,
  meetingId, meetingStartsAt, meetingEndsAt }
```

- `paidCount/totalCount`는 인원수 투영이다. 기존 PP-C-11은 타인
  결제 상태를 이진으로만 투영하라고 정하므로, 인원수 노출이
  재만남(전원 합의가 전제인 관계)에서도 같은 기준인지 확인이
  필요하다. 이 요구사항은 필드 존재를 요구하되, 노출 범위는
  PP-C-11과의 정합 검토를 Codex/Owner 확인 항목으로 남긴다.
- `graceUntil`/`fullRefundUntil`은 OD-B1 환불 유예 의미를
  승계한다. 재만남에서 유예 기준점이 확정 시각인지 제안 시각인지는
  §5 의존 항목으로 표시한다.

**상태 → UI 매핑**

| 상태 | 조건 | UI |
|---|---|---|
| 면제 확정 | waiver 전원 동의, obligation `waived` | 결제 UI 없음, 확정 표시 |
| 유료 대기 | `payment_pending`, 내 obligation `due`, 기한 내 | 결제 진입 + 기한 카운트다운 + paidCount |
| 결제 실패 | 내 intent `failed` (failureCode 있음) | 사유 표시 + 재시도(기한 내) |
| unknown | intent 결과 불명 | 재조회 유도, 중복 결제 진입 차단(기존 Meeting 패턴 승계) |
| 만료 | 기한 경과, 제안 `payment_failed` | 종결 표시, 재제안 안내 |
| 환불 중/완료 | obligation `refund_pending`/`refunded` | 환불 상태·완료 시각 표시 |
| held | 정산 보류(`held_external_review` 등) | 보류 사실만 표시, 사유·상대 정보 비공개 |

**의미 규칙**

- 기한은 포함(inclusive) 경계다. 승인 유효 조건은
  `approved_at <= paymentDeadline`이며, 기한 후 승인은 부활 없이
  전액 환불한다(Sprint 2 승인 결정 동형).
- obligation당 활성 intent는 1개다. unknown 상태에서는 provider
  조회로 해소하기 전 새 intent를 만들지 않는다.
- provider는 fake만 사용한다. 실제 PG·웹훅은 P8 승인 전까지
  금지(§5).
- **ingest 앵커 일반화 필수**: provider 이벤트는 application/
  재만남 어느 앵커든 inbox에 먼저 기록되고, 처분 불가 이벤트는
  대사 케이스로 남는다. `PT404` 롤백으로 이벤트가 사라지는
  현재 동작(§3.2)은 계약 위반으로 수정 대상이다. 확정 분기도
  앵커를 따라 `reunion_maybe_confirm_paid`를 같은 트랜잭션에서
  호출해야 하며, worker 폴링은 백스톱으로 남는다.
- 취소(`reunion_payment_cancel`)는 Sprint 2 결정 2(개인 취소 =
  전체 취소, 귀책은 취소 개인)와 동형으로 하되, 재만남 고유
  전이는 별도 표시한다: 확정 전 취소 시 제안 종결 상태 어휘,
  Group 유지 여부, 면제 제안의 취소 경로. 이 셋은 §5 의존
  항목이며, 확정 전까지 fail-closed(취소 불가 또는 제안 철회로만
  처리)를 유지한다.
- 클라이언트 journal 슬롯: `reunion_payment_intent_create:<proposalId>`,
  `reunion_payment_cancel:<proposalId>`로 기존 journal 복구 패턴을
  승계한다.
- 오류 코드 재사용: `PT404` 존재 비공개, `PT403`
  `ACCOUNT_RESTRICTED`, `PT409` `INVALID_STATE`/`TERMS_CHANGED`,
  `PT422` `VALIDATION_FAILED`, 멱등 충돌은 기존 어휘 그대로.
  새 오류 코드를 만들지 않는다.

## 4. 검증 방법 제안 (구현 시)

- 운영 RPC: 역할별 허용/거부 매트릭스, CAS 충돌, 멱등 replay,
  감사 기록 동시성(감사 실패 시 롤백), view auditing 기록,
  존재 비공개 응답 동일성을 계약 테스트로 고정한다.
- 대사 해소: kind × disposition 전이표 전수, 표 밖 조합 거부,
  해소 후 환불 재시도 재개(.026:691-693 가드 해제)를 검증한다.
- 재만남 결제: 면제/유료/실패/unknown/만료/환불/held 상태 전이,
  기한 경계(포함), 지연 승인 전액 환불·무부활, ingest 이벤트
  무유실(재만남 앵커 포함), journal 복구를 검증한다.
- 이 문서 자체는 docs-only이며, 위 검증은 구현 PR의 몫이다.

## 5. 미결 Owner 결정 의존 표

아래는 이 제안이 의존하지만 **여기서 확정하지 않는** 항목이다.
결정 전 관련 분기는 fail-closed 또는 현상 유지를 유지한다.

| 항목 | 의존하는 제안 부분 | 결정 전 상태 |
|---|---|---|
| 재만남 동의 기한(F1: min(+24h, starts-15m)) | §3 기한 계산 전제 | 현행 fail-closed 값 유지 |
| 면제 빈도 상한(F2) | §3 면제 경로 | 상한 없음 + 전원 동의 유지 |
| 차단 → Group 해체 시점(F3) | §2.2 cascade, §3 취소 | lazy 해체 유지 |
| retained 자격(F5: 팀당 참석 ≥1) | Group/재만남 자격 | 현행 유지 |
| 피해팀 지급 법률·PG 검토 | §2.3, §2.4 처분 | `held_external_review` 유지, 지급 비활성 |
| 연락처 실값 공개 정책 | 관계 표면 전반 | 실값 차단 유지 |
| 신고 taxonomy·보존 기간(R-36) | §2.1 reason/decision 코드, 증거 파기 | 형식 검사만, 파기 재개 보류 |
| 제한 taxonomy·기간·이의제기 | §2.2 사유 코드·만료·appeal | 계약 슬롯만, 집행 보류 |
| 실제 PG·웹훅(P8) | §3 결제, §2.4 대사 | fake provider만 |
| 환불 유예 기준점(재만남) | §3 `graceUntil` | OD-B1 동형 가정, 확인 필요 |
| paidCount 노출 범위(PP-C-11 정합) | §3 DTO | 필드 요구, 노출 범위 확인 필요 |
| 재만남 취소 고유 전이 | §3 cancel | fail-closed 유지 |
| worker 호스팅·키 보관·경보 임계값 | §2.5 | 드라이버 수동 실행 |
| 감사 로그 보존 기간 | §2.6 | 무기한 보존(파기 없음)이 기본값 |
| four-eyes 활성화 여부 | §2.2 해제, §2.4 abandon | 슬롯만, 비활성 |

## 6. 우선순위

1. **운영자 레지스트리 + 감사 로그**(§2.6, §2.7) — 나머지 전부의
   전제. 이것 없이 판정 RPC를 만들면 귀속 없는 전권이 재생산된다.
2. **대사 해소 + 분쟁 진술 저장/심사 큐**(§2.4, §2.3) — 영구
   환불 정지와 진술 없는 판정은 출시 직후 실피해로 이어진다.
3. **신고 심사 + 계정 제한 writer**(§2.1, §2.2) — taxonomy 결정
   (§5)과 병행 가능. 계약 슬롯 먼저, 어휘는 결정 후 채운다.
4. **M2 재만남 결제 3종 + ingest 일반화**(§3) — 유료 재만남을
   도달 가능하게 하고 이벤트 유실을 막는다.
5. **Worker 가시성**(§2.5) — group 단계 추가는 즉시, heartbeat
   영속화·경보는 호스팅 결정과 함께.
