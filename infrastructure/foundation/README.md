# Gate 2a — isolated local foundation

Owner approved Gate 2a after PR #76 (`050f561`). This is a separate workdir,
not the legacy `infrastructure/supabase` project. No remote CLI commands,
production data, product feature activation or provider integration.

## Run
Requires Node >=24, pinned Supabase CLI 3.5.0, local Docker context and psql.
From repository root:
```sh
npm exec --yes --package=supabase@3.5.0 -- supabase --version
bash infrastructure/foundation/local.sh start
bash infrastructure/foundation/local.sh reset
bash infrastructure/foundation/local.sh test
bash infrastructure/foundation/local.sh reset
bash infrastructure/foundation/local.sh test
bash infrastructure/foundation/local.sh stop
```
Only local ports 55321/55322; no linked project allowed. Reset destroys only
this disposable foundation. Tests create synthetic auth users via local
Auth admin and fixture SQL within a rollback transaction. Do not run against
another stack or set remote Docker context. Never copy local keys into git.
`local.sh start` creates a synthetic invitation Edge secret in the ignored
`supabase/functions/.env`; the DB stores only its digest verifier. R2-A
invitation implementation, lock order, R2-B consumption contract, and
unresolved issues are in [INVITATION_HANDOFF.md](INVITATION_HANDOFF.md).
Use `bash infrastructure/foundation/local.sh upgrade-r2a` for the immediate
`.006` to `.007` forward-upgrade check. R2-B team formation
(TEAM-07/09/10/12), its lock order, R2-C/R2-D consumption contracts and
unresolved issues are in [TEAM_FORMATION_HANDOFF.md](TEAM_FORMATION_HANDOFF.md);
use `bash infrastructure/foundation/local.sh upgrade-r2b` for the
`.008` to `.010` forward-upgrade check. R2-C team profile and matching
conditions (TEAM-11/COND), its revision/approval model, R2-D/R4
consumption contracts and unresolved issues are in
[TEAM_CONDITION_HANDOFF.md](TEAM_CONDITION_HANDOFF.md); use
`bash infrastructure/foundation/local.sh upgrade-r2c` for the `.010` to
latest forward-upgrade check with a pre-existing active Team. R2-D
block/report (SAFETY-01..03), its atomic cascade, lock order, R2-E/R2-F
consumption contracts and unresolved issues are in
[FORMATION_SAFETY_HANDOFF.md](FORMATION_SAFETY_HANDOFF.md); use
`bash infrastructure/foundation/local.sh upgrade-r2d` for the `.012` to
latest forward-upgrade check with a pre-existing approved condition.
R2-E-0b relation-authorized block, restricted-account safety/leave
capability and the minimal safety Team projection are in
[FORMATION_CLIENT_HARDENING_HANDOFF.md](FORMATION_CLIENT_HARDENING_HANDOFF.md);
use `bash infrastructure/foundation/local.sh upgrade-r2e0b` for the
`.014` to latest forward-upgrade check with pre-existing Teams, an
approved condition, a block row and a restricted member.
Accepter waiting recovery (`invite_my_waiting`, migration `.016`) is
covered by `tests/invitation-db.mjs` in `local.sh test`; use
`bash infrastructure/foundation/local.sh upgrade-waiting-recovery` for
the `.015` to latest forward-upgrade check with a pre-existing live
selection wait seeded before the upgrade.
Use `bash infrastructure/foundation/local.sh upgrade-formation-all` to run
every Formation direct upgrade in predecessor order, each asserting its
own step invariants, with the full `local.sh test` suite once after the
final step; the first failure stops the chain. CI runs this command in
the Backend foundation workflow.
`pgcrypto` is the sole added extension; verify its installed version with
`select extversion from pg_extension where extname='pgcrypto';` on the local DB.

## S4-B1 운영자 인가와 감사 (.038)

Foundation의 `reel_private`에만 적용한다. [운영 제안 §2.6~2.7](../../docs/migration/product-policy-delta/p0-b/19-sprint35-operations-contract-proposal.md)은 권한 범위의 상한으로 사용한다. `local.sh upgrade-sprint4-b1`은 .037의 기존 인증 연결을 유지하면서 운영자·권한·감사 초기 상태와 기존 심사 경로 차단을 확인한다.

**수동 등록과 회수** — 초기 상태는 운영자와 업무 권한 모두 비어 있다. 승인된 별도 운영자 Auth 계정만 DB 소유자가 `reel_private.operator_enroll(auth_user_id, registry_admin, idempotency_key)`로 등록한다. 두 번째 인자는 명시적 관리 권한 승인 여부다. 반환값은 사용자 계정과 별개인 운영자 UUID다. 수동 등록과 `operator_revoke_admin(operator_id, idempotency_key)`은 DB 로그인 주체를 기록한다. 관리자끼리의 권한 변경과 자기 권한 변경은 거부한다. 업무 역할 부여는 승인된 역할·행위 쌍을 후속 migration으로 등록한 뒤에만 가능하다.

**호출 계약** — 서버 전용 `operations.ts`는 동일 요청으로 먼저 사용자 JWT를 전달해 `operator_session_proof`를 발급받고, 이어서 `service_role`로 `ops_operator_change`를 호출한다. 토큰·증명·키는 로그에 남기지 않는다. 증명은 요청 해시, 세션, 운영자 revision에 묶이며 최대 30초 또는 JWT 만료까지 유효하다. 발급과 실행 모두 활성 상태, 실시간 세션, 확인된 MFA factor와 aal2, 역할을 검사한다. 실행 시 운영자와 대상을 UUID 순서로 잠근다.

- 요청 필드는 `action`, `targetId`, `expectedRevision`, `idempotencyKey`, `role`, `reasonCode`다. `registry.grant/revoke`는 역할이 필수이고 `registry.suspend/activate`는 역할이 null이다. 정지는 역할을 보존하며 재활성화는 명시적으로 호출한다. 사유 코드는 접근 변경 이벤트에만 한정한다.
- 재시도는 새 증명으로 같은 요청을 전달한다. 인가 후 감사 행을 영수증으로 조회한다. 동일 범위에서 다른 요청은 `IDEMPOTENCY_CONFLICT`, 새로운 키의 revision 불일치는 `STATE_CONFLICT`다. 권한 부족과 대상 부재는 `FORBIDDEN`이다.
- 신규 RPC는 고정 action으로 `operator_authorize` → `operator_replay` → 대상 잠금·CAS → 변경 → `operator_audit`를 한 트랜잭션에서 호출한다. 감사 행은 원본 입력·본문·토큰 대신 제한된 코드, 불투명 ID, revision, 요청 해시, 결과만 저장한다. 민감 조회는 매번 새 키로 `viewed`를 기록해야 한다.

**후속 경계와 Owner Decision**

- B2(`.039`~`.040`, 병합 완료)는 `finance_reconciler`의 검증된 대사 해소와 `settlement_reviewer`의 판정을 분리한다. 환불 집행은 Worker 전용이다.
- B3(`.041`~`.043`, 병합 완료)는 `safety_reviewer`의 신고 심사와 `account_admin`의 제한·해제를 분리한다. 동일 사건의 심사자와 집행자를 대조하고, 증거 열람을 감사해야 한다.
- B4(`.044`~`.046`, 병합 완료)는 `ops_readonly`의 마스킹된 backlog 조회와 기계 전용 Worker 실행·claim을 분리한다. 기존 `lifecycle_worker_backlog`는 Worker 드라이버용이다. 운영자 도구에는 Worker 실행 RPC를 전달하지 않는다.
- 실제 권한 활성화와 부여 대상, 관리자 위임, 신고·제재 정책, 감사 파기, Worker 키 분리·호스팅·경보 기준은 별도 Owner Decision으로 남긴다.

## S4-B2 금융 대사와 출석·정산 심사 (.039~.040) — Muse 연동 계약

서버 전용 `financeOperation(config, token, request)`가 B1과 같은 사용자 JWT로 `operator_session_proof(p_request)`를 호출한 뒤 `ops_finance(p_proof, p_request)`에 같은 JSON을 전달한다. 콘솔은 서버에 사용자 세션과 요청만 전달한다. 증명과 서비스 키는 서버에서 처리한다. 실제 aal2 세션, 검증된 MFA, 활성 역할과 업무 권한을 실행 시 확인한다. 역할은 한 명당 하나다. 업무 권한은 기본적으로 비어 있으며, 테스트에서만 합성 계정에 임시 부여한다.

**Owner Decision (2026-12-30 확정)** — 운영자당 단일 역할, 귀책 판정 2인 확정(출석·면책은 1인 확정 유지), 운영자 직접 환불(수동 환불 기록) 금지·Worker 전담을 현 구현대로 확정했다. .038에서 복수 역할이나 `refund.record` 권한 행이 이미 있는 환경은 .040 preflight가 명시적으로 실패한다. 자동 삭제는 하지 않으며, Owner가 추가 역할을 회수하고 `refund.record` 권한 행을 제거한 뒤 migration을 다시 실행한다. 일반 역할은 레지스트리로 회수하지만, `registry_admin`과 다른 역할을 함께 가진 운영자는 레지스트리 관리 대상에서 제외되므로 Owner가 DB 소유자 SQL로 정리해야 하며(유일한 관리자라면 순서에 주의), `refund.record` 행 제거도 감사 기록 없는 직접 SQL이다. preflight와 제약 추가 사이의 동시 쓰기를 피하려면 upgrade 동안 운영자 쓰기를 멈춘다.

| 역할 | action | operation | reasonCode |
| --- | --- | --- | --- |
| finance_reconciler | reconciliation.view | list, detail | detail은 case_viewed |
| finance_reconciler | reconciliation.resolve | resolve | pg_match, 기한 초과 경보는 overdue_acknowledged |
| settlement_reviewer | settlement.view | list, detail | detail은 case_viewed |
| settlement_reviewer | settlement.review | acknowledge_overdue | overdue_acknowledged |
| settlement_reviewer | settlement.review | review | attendance_confirmed, excusing_evidence, fault_evidence |

**요청과 응답**

- 목록 요청은 `{action, operation:"list", afterId:null}`이다. 응답은 `{items, nextAfterId}`다. UUID 오름차순 최대 50건이며 다음 요청에 `nextAfterId`를 전달한다. null이면 마지막 페이지다. 각 항목은 `targetId, status, cause, createdAt, ageSeconds, revision, actions`와 정산의 `reviewDeadlineAt`을 담는다. 시간은 ISO 8601, 경과 시간은 초, 금액은 정수 KRW다. 조회 전용 권한의 actions는 빈 배열이다.
- 상세·처분 요청은 `{action, operation, targetId, expectedRevision, idempotencyKey, participantId, reasonCode}`다. ID와 키는 소문자 UUID다. `expectedRevision`은 목록 또는 최신 상세의 양의 정수 revision이다. `participantId`는 review에서만 상세의 사건별 식별자를 쓰고 나머지는 null이다. 추가 필드는 거절한다.
- 대사 상세는 목록 항목에 `obligationStatus`와 `payments[]`를 더한다. 결제는 `status, amountKrw, currency, refunds[]`, 환불은 `status, amountKrw`다. 거래 연결이 없는 경우 의무 상태는 null이고 결제 배열은 비어 있다.
- 정산 상세는 `disputeDeadlineAt, participants[]`를 더한다. 참여자는 `participantId, canReview, faultPending, canConfirmFault, amountKrw, obligationStatus, payments[], lines[], evidence[], adjudications[]`를 담는다. 정산 항목은 `kind, amountKrw`, 증거는 `kind, result, at`, 판정 이력은 `status, basis, provisional, at`다. 이의제기는 disputed 판정과 구조화된 증거로 표시한다. 진술 원문, 좌표, 계정 ID, 외부 참조 및 인증정보는 제외한다.
- 상세 조회마다 새 키를 써서 `viewed`를 감사한다. 처분 응답은 `{result:"applied"|"proposed", revision}`이다. 응답 유실 시 동일 요청과 키로 새 증명을 발급받아 재시도한다. 감사·판정·환불 예약은 한 트랜잭션이다. 동일 운영자·action·사건·키에 다른 요청 또는 상세 키 재사용은 409 `IDEMPOTENCY_CONFLICT`다. 409 `STATE_CONFLICT`는 최신 상태를 다시 조회한다. 403 `FORBIDDEN`은 세션·권한·대상·증명 오류, 422 `VALIDATION_FAILED`는 요청 형식 오류다. 서버는 전송 실패를 `OPERATOR_TRANSPORT_FAILED`, 기타 실패를 `OPERATOR_CHANGE_FAILED`로 반환한다.

**상태와 처리**

- 대사 목록은 open만 반환한다. `resolve`는 동일 거래에 대한 기존 ingest 결과와 내부 상태가 일치할 때 사건만 resolved로 전환한다. 출처가 불명확한 거래(`unknown-refund:`·`unknown-approval:`·`confirm-after-start:`), 금액 불일치(`amount-mismatch:`), 환불 충돌(`refund-conflict:`), 영구 실패(`refund-permanent:`)는 종결 disposition이 없어 수동 검토 대기로 남으며 금전 이동은 없다. 후속 정책 결정이 필요하다. `settlement_review_overdue` 해소에는 기한 확인과 미판정 보류 건 해소가 모두 필요하다.
- 정산 목록은 held_external_review 사건과, 심사가 먼저 끝나 closed가 됐지만 기한 초과 경보가 아직 확인되지 않은 사건을 표시한다. 상태는 `dispute_window`, `pending_review`, `overdue`, `overdue_acknowledged`, `held_external_review`이며 상세는 closed도 반환할 수 있다. 기한 확인은 closed 이후에도 열린 기한 초과 대사 사건이 있는 동안 가능하고, 확인 후 closed 사건은 상태 `closed`로 목록에서 빠진다. 다만 기한 확인도 사건 revision을 올리므로, 제안 전에 확인하거나 확인 후 다시 제안해야 한다. 이의 기간 종료 후 보류 중인 미판정 참여자만 심사할 수 있다. 출석·면책은 1인이 확정하고 기존 환불 예약을 사용한다. 귀책은 첫 심사자가 proposed를 받고 다른 활성 심사자가 같은 참여자와 최신 revision으로 확정한다. 증거·금융 상태·사건 revision이 바뀌거나 제안자 권한(역할·정지·`settlement.review` 업무 권한)이 회수되면 새 제안이 필요하다. `settlement.review` 권한의 회수·재부여는 정책 epoch를 올려 기존 제안을 영구 무효화하므로, 권한을 다시 부여해도 옛 제안은 부활하지 않는다. 제안 자체에는 TTL이나 제안자 세션 연결이 없다. 귀책 금액은 보류되며 실제 몰수·지급은 차단된다.
- `lookupPaymentEvent`는 서버의 원래 intent 키와 거래 참조로 결과를 대조하고 기존 `payment_provider_event_ingest`에 사용할 이벤트만 생성한다. 환불 Worker는 원래 키와 거래 조건으로 결과를 조회하고 확인된 미집행 건만 같은 키로 요청한다. 불명·불일치·영구 실패의 임의 재집행, 수동 환불 기록, 재판정, 상각과 포기는 금지한다. 기존 증거와 감사 이력은 보존한다. 실제 PG는 별도 승인 대상이다.
- `local.sh upgrade-sprint4-b2`는 .038에서 금융 이력과 기본 비활성 권한을 검사한다. `local.sh test`는 결제·Meeting 합성 사건을 만든 뒤 실제 Auth, PostgREST 및 fake Worker로 운영자 경로를 검증한다.

## S4-B3 신고 심사와 계정 제한 (.041~.043) — Muse 연동 계약

서버 전용 `safetyOperation(config, token, request)`와
`accountOperation(config, token, request)`가 B1과 같은 사용자 JWT로
`operator_session_proof(p_request)`를 호출한 뒤 각각
`ops_safety(p_proof, p_request)`, `ops_account(p_proof, p_request)`에
같은 JSON을 전달한다. 실제 aal2 세션, 검증된 MFA, 활성 역할과 업무
권한을 실행 시 확인한다. 역할은 한 명당 하나다. 업무 권한은
기본적으로 비어 있으며, 테스트에서만 합성 계정에 임시 부여한다.
실제 권한 활성화는 별도 Owner Decision이다.

**Owner Decision (2026-12-30 확정)** — OD-S4-04 신고 심사와 계정
제한은 별도 운영자(같은 대상 계정에 대한 신고를 담당·재할당·
판정한 운영자는 신고 연결 여부와 무관하게 그 계정을 제한할 수
없고, 제한을 집행한 운영자는 그 계정에 대한 신고를 담당·판정할
수 없으며, 역할 변경으로도 우회 불가. 운영자 본인이 당사자인
사건·본인 계정 제한/해제도 불가), OD-S4-05 기간제·무기한 제한 모두 지원, OD-S4-06 제한
시 신규 매칭 차단·기존 약속과 환불 유지(확정 약속 이행·취소,
결제 조회·환불·정산·이의제기, 관련 inbox, 필수 안전 기능 유지), OD-S4-07 만료 자동 해제와 운영자 해제,
OD-S4-08 이의제기는 고객지원 채널 접수(앱 내부 이의제기 없음),
OD-S4-09 담당자 지정·재할당과 이력 보존(종결 사건 재개 없음).
레지스트리는
[04-owner-technical-decisions.md](../../docs/migration/product-policy-delta/04-owner-technical-decisions.md)
§0.5를 따른다.

| 역할 | action | operation | reasonCode |
| --- | --- | --- | --- |
| safety_reviewer | report.view | list, detail | detail은 report_viewed |
| safety_reviewer | report.review | assign | report_assignment |
| safety_reviewer | report.review | decide | 판정 사유 코드(형식 검사만) |
| account_admin | account.restrict | restrict | 제한 사유 코드(형식 검사만) |
| account_admin | account.lift | status, lift | status는 account_viewed, lift는 해제 사유 코드 |

**신고 심사** — 목록 요청은 `{action, operation:"list", state, afterId}`다.
`state`가 null이면 미종결 큐(submitted·under_review), 아니면 해당
상태만 반환한다. 응답은 `{items, nextAfterId}`이며 접수 시각·ID
순서 최대 50건, 다음 요청에 `nextAfterId`를 전달한다. 항목은
`targetId, revision, state, reasonCode, contextKind, createdAt,
ageSeconds, assigneeId, evidenceState, actions`만 담고 본문과
당사자 식별자는 제외한다. 상세·처분 요청은 `{action, operation,
targetId, expectedRevision, idempotencyKey, reasonCode}`에 assign의
`assigneeId`, decide의 `decision`(`resolved`|`rejected`)을 더한다.
상세는 본문·당사자 ID·맥락 앵커·판정 정보·담당자 이력을 담고
조회마다 새 키로 `viewed`를 감사한다. 맥락 원본(질문·채팅 본문)은
반환하지 않는다. 전이는 `submitted → under_review →
resolved|rejected`뿐이며 판정은 현재 담당자만 한다(인계는 재할당).
판정 시 증거 상태는 `held`에서 `released`가 되어 기존 채팅 purge
예외가 종료되지만, 신고 본문 자체의 보존 기간은 미확정이라 삭제는
하지 않는다. 신고자에게는 결과만 통지한다: 고정 이벤트
`safety.report.decided`와 신고 앵커만 inbox(`report` destination)에
들어가고 대상·제한 여부·판정 사유는 포함하지 않는다. 제한된 신고자는 기존 안전 표면
(`safety_blocks_reports`)에서 같은 결과를 확인한다.

**계정 제한** — restrict 요청은 `{action, operation:"restrict",
targetId, relatedReportId, expiresAt, idempotencyKey, reasonCode}`다.
`expiresAt`가 null이면 무기한, 시각이면 기간제다(상한은 미확정이라
강제하지 않는다). `relatedReportId`가 있으면 그 신고의 대상과
일치해야 하고 rejected로 종결된 사건은 연결할 수 없다. 정상 계정만 제한할 수
있고 이미 제한된 계정에 겹쳐 쌓거나 기간을 조용히 연장하지 않는다
(연장은 해제 후 재제한). underage·deletion_pending의 의미는 바꾸지
않는다. 제한은 guard epoch를 올려 stale 신규 형성 inbox/outbox
투영을 무효화하되(세션 종료는 아니다) 접근 자체는 회수하지
않는다. OD-S4-06 capability 계약(`.043`): 제한 계정은 확정
Meeting·재만남의 조회·장소·질문·답변(미디어 포함)·채팅·체크인·
출석 확인·취소(`payment_cancel`/`reunion_payment_cancel` 환불
경로), 결제 조회·정산·이의제기, 기존 약속·금융·신고 inbox
목록/읽음/투영, plan 조회, 확정 Meeting 상대 사진, 신청·재만남
거절/철회, 신고·차단·탈퇴를 유지한다. 제한·해제·만료 시 기존
약속·금융·신고 inbox 행은 새 epoch로 재앵커링해 가시성을
보존하고, 신규 형성 kind는 무효화를 유지한다. Discovery, plan
생성·수정·게시·승인·pause·close(미확정 신청 cascade 때문에 별도
결정 전까지 formation 게이트 유지), 신청 생성, 동의 수락, 결제 intent 생성
(일반·재만남), 재만남 제안·동의 수락, 호감·애프터, 친구 채팅·
연락처 동의, Group 유지 투표, 팀·초대 형성은 normal 전용 게이트를
유지하므로 제한 중 새 약속이 성립·확정되지 않는다(INV-PP-12).
capability 투영은 `existingAppointmentAllowed`/`inboxAllowed`를
추가로 제공한다. 확정 application은 `application_withdraw`나
동의 거절로 종료할 수 없고 `payment_cancel` 환불 경로로만
취소된다. underage/deletion_pending 의미는 바꾸지 않는다. status 요청은
`{action:"account.lift", operation:"status", targetId,
idempotencyKey, reasonCode:"account_viewed"}`로 현재 상태와 활성
제한을 반환하고 조회마다 감사한다. lift 요청은 `{action,
operation:"lift", targetId, restrictionId, expectedRevision,
idempotencyKey, reasonCode}`다. 해제 시 계정이 여전히 restricted일
때만 normal로 복원하고, 별도 상태(deletion_pending 등)가
대체한 경우에는 제한 기록만 닫고 계정을 되살리지 않는다. 제한·해제
이력은 `account_restriction`에 사유·시각·담당자·관련 신고와 함께
남는다. 처분 응답은 `{result:"applied", revision, restriction}`이며
응답 유실 후 동일 요청 재시도는 감사 영수증 `{result, revision}`만
반환하므로 제한 투영이 필요하면 status를 다시 조회한다. 동일
운영자·action·대상·키에 다른 요청 또는 상세/status 키 재사용은 409
`IDEMPOTENCY_CONFLICT`, revision·상태 불일치는 409 `STATE_CONFLICT`,
권한·분리 위반·대상 부재는 403 `FORBIDDEN`, 형식 오류는 422
`VALIDATION_FAILED`다.

**B4 연결 계약 (만료 자동 해제)** — B3는 기계 전용 RPC
`public.account_restriction_expire_due(p_limit)`를 정의하고
테스트한다. B4는 lifecycle Worker tick마다 service role로 이 RPC를
호출한다(`p_limit` 1~500, 다른 worker RPC와 같은 상한). 응답은
`{"data":{"expired":<이번 호출에서 해제한 수>}}`다. 멱등하고 동시
호출에 안전하다: 만료된 제한은 정확히 한 번만 해제되며 이력·감사
(`account.lift`/`restriction_expired`, 운영자 없음)가 같은
트랜잭션에 남는다. 운영자 콘솔에는 이 RPC를 전달하지 않는다(운영자
증명을 받지 않는다). Worker 실행 파일 변경은 B4 담당이다.

**미확정 정책** — 신고·제한 사유 taxonomy, 제한 기간 상한, 심사
SLA, 해제 추가 승인, 증거·이력 보존 기간, 고객지원 이의제기
절차는 확정하지 않았다. 사유 코드는 `.013`과 같은 형식 검사만
한다. 미확정 신청·결제 대기 예약·미확정 재만남·기존
Group/Friendship의 제한 중 세부 처리도 별도 결정 대상이며, 현재
구현은 기존 계약을 유지한다: 결제 확정 시점에 제한된 당사자가
있으면 확정 차단·환불 경로가 동작하고(INV-PP-12), 미확정 재만남은
구성원 제한 시 무효화되며, Group 유지 투표와 친구 채팅·연락처
동의는 제한 중 차단된다(조회·탈퇴·종료 출구는 유지). 삭제된 질문·답변·채팅 본문은 보존되지
않으므로 상세의 맥락 원본이 없을 수 있다. `local.sh
upgrade-sprint4-b3`는 .040의 기존 신고 행 보존과 기본 비활성 권한을
검사하고, `local.sh test`의 `safety-ops-db.mjs`가 심사·제한·만료·
동시성·감사 원자성을 검증한다.

## S4-B4 Worker 운영 관찰 (.044~.046) — 콘솔 연동 계약

기존 lifecycle/reservation Worker의 도메인 처리, cadence(30초/최대 60초), lease, timeout, 멱등 계약은 바꾸지 않는다. stdout 구조화 로그도 유지하고 `instanceId`·`heartbeatRecorded`만 추가한다.

**Heartbeat (.044)** — 드라이버가 tick마다 service-role 전용 `worker_heartbeat_begin(kind, instance_id, run_id)` → 단계 실행 → `worker_heartbeat_finish(...)`를 호출한다. `(worker_kind, instance_id)`당 최신 상태 1행: 마지막 시작·종료, 마지막 성공, 단계별 `{status, counts}`(status는 `succeeded|failed|timed_out|busy|deferred`), 실패 단계 목록, 소요시간. begin이 이전 실행을 supersede하고 finish는 현재 `run_id`일 때만 반영되므로 늦게 도착한 옛 실행 결과는 `recorded=false`로 fence된다. 같은 finish 재전송은 멱등하다. 단계 payload는 알려진 단계명·상태·상한 있는 정수 count만 허용해 개인정보·금융 payload가 들어갈 수 없다. 기록은 fail-open이다: heartbeat 실패가 예약·Meeting·Group·환불 결과나 exit code를 바꾸지 않고, 자체 2초 deadline으로 단계 예산을 잠식하지 않는다. 호스팅 프로세스는 `REEL_WORKER_INSTANCE_ID`(lifecycle) 또는 `--worker-id`(reservation)로 재시작에도 같은 instance id를 유지해야 한다. 실행 이력 테이블은 두지 않았다 — 보존 기간은 Owner Decision이며, 그 전까지 ephemeral instance 행은 누적된다.

**Backlog (.045)** — `lifecycle_worker_backlog()`의 기존 .033 키와 의미는 그대로이고 `areas`·`generatedAt`가 추가된다. 영역별 `waiting`/`overdue` 건수와 `oldestWaitingAgeSeconds`/`oldestOverdueAgeSeconds`를 제공한다. overdue는 기존 계약에 이미 있는 기한(동의·대기 상한, 결제 기한, Meeting 종료, 유지 투표·재만남 기한, 환불 lease 만료, 정산 심사 기한)이 지난 경우만 센다. 승인된 기한이 없는 큐(신고 심사, 금융 대사, 환불 미확정·영구 실패, 미처리 provider 이벤트)는 `overdue=null`이고 oldest age가 신호다 — SLA 수치를 임의로 만들지 않는다. 대기 age 기준은 영역별 진입 시각(생성, 동의 완료, 예약 획득, 수신, 상태 변경)이고 overdue age 기준은 놓친 기한이다. Group 합성 due 집합(`group_work_due`)은 단일 기한이 없어 `dueTotal`로 병기한다. 집계만 반환하며 계정·결제·provider 식별자와 payload는 포함하지 않는다.

**운영자 조회 (.046)** — 서버 전용 `workerStatus(config, token)`가 B1과 같은 proof 흐름으로 `ops_worker_status`를 호출한다. 요청은 `{action:"worker.backlog", operation:"status"}`뿐이다. 응답은 `{generatedAt, workers[], backlog:{areas}}`이며 workers는 kind별 `state`(`never_run|running|finished`), 기존 cadence 계약값, 최신 시작·종료·성공 시각과 age, instance별 최신 상태(최대 20개)를 담는다. 신선도 임계값은 넣지 않았다 — age와 cadence를 보고 콘솔·경보가 판단한다. 마스킹된 목록 조회라 감사 행을 쓰지 않는다(제안 §2.6). 오류는 `FORBIDDEN`(403, proof·역할·권한), `VALIDATION_FAILED`(422, 요청 형식), `OPERATOR_TRANSPORT_FAILED`, `OPERATOR_QUERY_FAILED`다. `ops_readonly`의 `worker.backlog` 권한 행은 시드하지 않으므로 활성화는 Owner Decision이다. Worker 실행·claim RPC는 운영자에게 전달하지 않는다.

**B3 연결 (OD-S4-07)** — lifecycle Worker가 tick마다 backlog 단계 전에 service role로 `account_restriction_expire_due(p_limit=20)`를 `account_restriction_expiry` 단계로 호출한다. 멱등하고 동시 tick에도 만료 제한은 정확히 한 번만 해제되며, 이력·감사(`system_worker`)는 B3 계약대로 같은 트랜잭션에 남고 inbox 재앵커링·capability 복원은 B3 내부 동작이다. 무기한 제한은 만료 대상이 아니다. 단계 결과는 heartbeat에 `{expired}` 집계만 기록한다. backlog `accountRestrictionExpiry` 영역은 `available:true`와 실제 값을 제공한다: `waiting`은 아직 기한이 오지 않은 활성 기간제 제한, `overdue`는 기한이 지났으나 아직 해제되지 않은 활성 제한이며, 무기한 제한은 제외한다. waiting age 기준은 `restricted_at`, overdue age 기준은 `expires_at`이다.

**Owner Decision으로 남긴 것** — 실제 Worker 호스팅·스케줄러 등록, 키 보관·교체, 장애 경보 임계값·수신자, heartbeat/이력 보존 기간, 장기 장애 대응 절차, `worker.backlog` 권한 활성화. `local.sh upgrade-sprint4-b4`는 .043에서 .044~.046 전진 업그레이드를 확인하고, `upgrade-sprint4-b3`는 .040에서 최신까지의 전진 업그레이드를 확인한다.

## P7 W1 Owner Decision 도메인 종결 (.047)

2027-01-01 Owner 확정 Q10/Q27/Q29/Q30/Q31/Q40과 OD-A12를 forward migration `.047`로 구현한다. 기존 병합 migration은 수정하지 않는다.

- **Q10 제한 계정 Plan 출구** — 제한 계정은 본인 기존 Plan의 `plan_pause`/`plan_close`만 허용된다(기존 신청 cascade·확정 Meeting/재만남 취소·환불·정산 권리 보존). create/update/publish/approve와 재공개(reactivate 경로 없음)는 신규 형성 차단이 유지되고, underage/deletion_pending 등 다른 계정 상태의 거부 계약은 바뀌지 않는다. Q6~Q9 현행 계약은 회귀 테스트로 추인한다.
- **Q27 C 연락처 교환 제외** — 가입 인증 전화번호·외부 연락처는 자동 공개되지 않고 회원 검색 서버 표면은 없다. `friendship_contact_consent`는 존재 은닉·sender gate 뒤 항상 `PT409 INVALID_STATE`로 거부한다. `friendship_dto`/`friendship_chat_list`의 `contactExchange`는 구 클라이언트 디코딩 호환을 위해 상수 `{myConsent:false, mutualConsent:false}`로 유지하고, 클라이언트 제거 후 별도 변경에서 키와 EXECUTE 권한을 제거한다. 기존 `contact_exchange_consent` 행과 mutation receipt는 삭제·활성화하지 않고 비활성 상태로 보존한다(관계 종료 시 기존 삭제 계약 유지). 실제 개인정보 파기는 W3 보존 처리 승인 후 별도로 활성화한다. Friendship 채팅·신고·차단·관계 종료는 정상 유지된다.
- **Q29/Q30 호감 철회·애프터** — 호감 철회는 상호 호감을 해제하고 같은 Meeting·같은 쌍의 미확정 애프터를 `withdrawn`으로 종료한다. 기한 내 재표시는 허용되나 `invalidated`(부재 확정) 호감은 부활하지 않는다. 애프터 수락은 잠금 후 현재 자격(취소되지 않은 Meeting, 상호 호감 유지, 기한)을 재검증하고, 이미 accepted된 Friendship은 철회로 자동 종료되지 않는다. 동일 Meeting·동일 쌍 재신청 금지와 종료 후 7일 기한은 유지된다.
- **Q31 B/Q40 A Friendship 비활성 만료** — 마지막 정상 개인 채팅 메시지 발송 시각, 메시지가 없으면 현재 관계 성립 시각(`current_period_started_at`)부터 90일 경과 시 종료한다. 화면 방문·단순 조회는 활동이 아니다. 재연결 시 성립 시각이 갱신되어 과거 관계 메시지가 새 관계 수명에 반영되지 않는다. lifecycle Worker가 backlog 단계 전에 service role로 `friendship_expire_due(p_limit=20)`를 `friendship_expiry` 단계로 호출한다(단계 실패 격리, heartbeat `{expired}` 집계만 기록). 종료 시 채팅 전송이 차단되고 연락처 동의 행이 제거되며 `ended_reason='inactivity'`가 기록된다. 물리 삭제는 W3 retention과 분리해 구현하지 않는다. backlog `friendshipExpiry` 영역은 `available:true`와 실제 waiting/overdue 값을 제공한다.
- **OD-A12 차단 시 Friendship 종료 (모든 진입점)** — `safety_block`(팀원/프로필 진입점), `friendship_block`, `meeting_block_counterpart` 모두 동일한 정책을 적용한다. 차단 행 삽입 자체에 `formation_block_relationship_cascade` 트리거로 cascade를 걸어 진입점이 늘어도 누락되지 않으며, .047 이전에 `safety_block`으로 차단됐으나 Friendship이 살아 있던 쌍은 migration backfill로 종료한다. 종료 시 개인 채팅 접근·송수신이 차단되고 연락처 동의 행이 제거되며 `ended_reason='blocked'`가 기록된다. 차단 해제 후 Friendship·채팅·동의는 자동 복원되지 않는다. 기존 확정 Meeting과 결제·환불 의무는 차단과 독립적으로 유지된다.

**PR #156 반영 계약** — 연락처 교환 카드·동의 버튼·관련 카피 제거, 회원 검색/소셜 ID 입력 UI 제거(서버 표면 없음), 호감 철회/재표시를 애프터 상태와 독립적으로 노출(철회 시 미확정 애프터 종료·accepted Friendship 유지 안내), 제한 계정 탭에 내 계획 pause/close 출구 제공. DTO `contactExchange` 키 제거는 클라이언트 제거 이후 순서로 진행한다.
## P7 W2 운영 정책 (.048, 병합 전)

2027-01-01 Owner 확정 OD-A3~A6·A11과 Q16·Q25를 forward migration `.048`로 구현한다(브랜치 `p7/w2-operating-policy`, 병합 전이며 검증은 최신 head CI 기준). 기존 운영자 API(B1~B4)·감사·금융 원장·lifecycle Worker를 재사용하고, 운영자 권한은 시드·활성화하지 않으며 실 PG·피해자 지급·데이터 삭제는 포함하지 않는다. 기존 병합 migration은 수정하지 않는다.

- **신고·제재 taxonomy(Q11/OD-A3, Q12/OD-A4)** — 신고는 rude/fake/unsafe/spam/other(other 상세 필수), 제재 사유는 harassment/impersonation/safety_violation/spam_abuse/meeting_abuse/service_abuse/other(other 상세 필수)다. 제재 수준은 경고·24시간·7일·30일·무기한이며 기간제 상한은 30일이다. 신고만으로, 또는 신고 횟수만으로 자동 제재하지 않는다.
- **역할 행렬(Q13/OD-A5)** — `safety_reviewer`가 신고를 심사하고, `account_admin` 1인이 경고·기간제 제한을, 서로 다른 `account_admin` 2인이 무기한 제한과 수동 해제·단축을 집행한다. 만료 자동 해제는 Worker가 수행하고, 이의제기 심사는 사건 심사자·집행자와 독립적이다. 권한 행은 시드하지 않아 활성화는 별도 Owner Decision이다.
- **신고 SLA(Q14/OD-A6)** — 접수 즉시, 긴급 24시간·일반 72시간 이내 최초 검토, 최종 7일 목표를 주말·공휴일 포함 경과 시간으로 계산한다. 긴급도는 운영자 triage이며 최초 검토는 담당 지정·상세 열람 중 먼저 발생한 시점이다. 초과는 경보·감사 상태일 뿐 자동 승인·기각·해제를 하지 않는다. W3 소비 계약은 `safety_report_sla()`와 backlog `reportReview`의 `overdue`/`firstReviewOverdue`/`finalOverdue`/`urgentWaiting`이며, B4 절의 신고 심사 `overdue=null` 서술을 대체한다.
- **이의제기·재판정(Q16, Q25)** — 제한 이의제기는 고객지원 접수, 통지 후 30일(중대한 오류·새 증거 예외), 7일 심사 목표, 독립 심사, 유지·단축·해제, 자동 해제 없음이며 단축·해제 실행도 2인 확인을 거친다. backlog `restrictionAppeal` 영역이 대기·초과를 제공한다. 귀책 재판정은 최대 1회, 새 증거·명백한 오류만, 전 방향 2인 확인이며 완료된 금전 이동을 직접 변경하지 않는다. 환불 완료 후 귀책 전환은 `redetermination_clawback` 대사 케이스로 처리한다.
- **결제 실패 안내(Q26/OD-A11)** — 실패 코드 6종(provider_declined/insufficient_funds/payment_expired/authentication_failed/provider_unavailable/unknown_failure)에 고정 한국어 안내를 붙인다. 결과 불명은 별개 상태로 재결제를 유도하거나 신규 결제를 생성하지 않고, 공급자 원본 오류는 노출하지 않으며 일반·재만남 DTO를 정합하게 유지한다.


## Reservation worker

Sprint 1 expiry/promotion materialization is driven by
`reservation-worker.ts` (port + `runOnce`/`loop`) through the
service-role RPCs `reservation_worker_candidates` /
`reservation_worker_process` (migrations `.021` + `.022`/
`.023` hardening). Execution budget (AUD2-04): one run
drains claim chunks up to a drain deadline (`--max-drain-ms`,
default 45s for `--once`, the interval for `--loop`) checked
before every claim and every process call; each claim is
sized to the remaining budget at the per-application budget
(`--per-application-budget-ms`, default 250ms, so about
180 applications per default run) and one RPC is bounded by
`--rpc-timeout-ms` (default 15s), so a run's wall time is at
most max-drain + rpc-timeout instead of chunk-size times a
slow RPC. Claimed rows unattempted at the deadline are
reported `deferred` and stay leased to the driver (the loop
reclaims them next iteration; a restart recovers them at
lease expiry), and timed-out process calls are reported
`timedOut` within `failed`. The claim chunk must also fit
its lease at the per-application budget or the driver
refuses the combination. Server claims reserve a fair
per-phase quota (payment expiry / wait-cap expiry / consent
expiry / promote: `floor(limit/4)` each plus rotating
remainder slots, AUD2-03) and rotate promote attempts
behind unattempted waiters (`last_worker_attempt_at`
ordering), so neither a waiting head nor an expiry flood
starves the other phases at any batch size; FIFO
acquisition among conflicting waiters is unchanged. The
executable entry point is `reservation-worker-run.mjs`:

```sh
SUPABASE_URL=http://127.0.0.1:55321 \
SUPABASE_SERVICE_ROLE_KEY=<local service role key> \
node infrastructure/foundation/reservation-worker-run.mjs --once
node infrastructure/foundation/reservation-worker-run.mjs --loop
```

No scheduler is registered by this repository. The connection
point for operations is exactly one of: invoke `--once` from an
external scheduler (cron, pg_cron `net.http_post`, hosted
scheduler) or run `--loop` as a long-lived process. Either way
the cadence must be at most 60 seconds (the loop refuses longer
intervals and schedules start-to-start: sleep is
`max(0, interval - elapsed)`, never a full interval stacked on
the run duration): until the worker runs, a due application keeps its
last projection and an unreleased expired tentative keeps
blocking conflicting acquisition. Duplicate drivers are safe —
the server lease/advisory protocol turns overlapping work into
`skipped`/`noop` — and a crashed driver recovers through lease
expiry with no local state. The script refuses non-loopback URLs
unless `REEL_RESERVATION_WORKER_ALLOW_REMOTE=1` is set (and then
requires HTTPS); the service-role key is injected only through
the environment and never logged. Hosted scheduling, key custody
for a deployed worker, and alerting on the structured JSON run
log remain separate operations decisions; Sprint 2 payment must
keep the same cadence premise against the payment deadline
(handoff 13 section 4).

## Payment foundation (Sprint 2 S2-A, migration `.024`)

Provider-neutral cash deposit domain; no real PG is selected,
configured or called (P8 gate). The schema accepts only provider
`fake`; `payment-provider.ts` is the port plus the deterministic
fault-injectable fake, and `payment-refund-worker.ts` drives
`payment_refund_claim` -> provider refund -> event ingest with
provider idempotency on reclaim. Domain transitions live in SQL:
obligations (KRW 10,000 per person, server-derived) are created
with the tentative reservation, `payment_intent_create` enforces
one active intent per obligation, `payment_provider_event_ingest`
(service-role) dedupes by `(provider, event_id)` and confirms the
meeting only when all four obligations are paid, and
`payment_cancel` applies the 6-hour / 30-minute-grace full-refund
windows. Amount mismatches and unknown refunds go to
`reconciliation_case` with no automated money movement, and
`settlement_line` has no victim-payout kind. Contract and
blocked items: `docs/migration/product-policy-delta/p0-b/14-sprint2-payment-handoff.md`.
Verify with `node tests/payment-db.mjs` in `local.sh test` and
`bash infrastructure/foundation/local.sh upgrade-sprint2-payment`
for the `.023` to latest forward-upgrade check.

## Meeting lifecycle (Sprint 2 S2-C/D, migration `.025`)

Local worker (.026): use the local stack's service role in the process
environment with `SUPABASE_URL=http://127.0.0.1:55321`. Run
`node infrastructure/foundation/lifecycle-worker-run.mjs --once` or
`--loop` (30 seconds, SIGTERM/SIGINT to stop). Each heartbeat reports
reservation, meeting, Group, fake refund and backlog counts. Group
work uses a transaction-scoped lease. A competing tick reports busy.
The next tick can retry after rollback or disconnect. A failed stage
does not suppress subsequent stages. Refund leases last 60 seconds.
Unknown outcomes stay in reconciliation. Review deadlines generate
alerts only. No remote scheduling or external payment provider is used.

Stacked on the payment foundation; Owner decisions 1-7
(2026-12-26, registry section 0.4) replace the `.024`
fail-closed dispositions: a delayed approval inside the
deadline is valid however late the webhook arrives, past the
deadline (or after termination) it refunds in full without
reviving confirmation, and one person's outside-window
cancellation cancels the whole meeting with only the
canceller held. The confirmed application gains a `meeting`
projection (venue with unanimous-consent changes, questions
with a 3-per-person quota and daily-share answer kind, group
chat open 6h before start to the scheduled end with 7-day
read / 90-day purge, GPS check-in evidence without raw
coordinates, versioned attendance adjudication, settlement
with 48h disputes and 7-day operator review, interest /
after / friendship). Attendees refund at settlement; the
fault candidate stays held under `held_external_review` with
the pre-decided equal-split victim distribution recorded
only -- no payout line exists before legal/PG review.
Contract: `docs/migration/product-policy-delta/p0-b/15-sprint2-meeting-handoff.md`.
Verify with `node tests/meeting-db.mjs` in `local.sh test`
and `bash infrastructure/foundation/local.sh
upgrade-sprint2-meeting` for the `.024` to latest
forward-upgrade check.

## Boundaries
- PostgREST verifies Bearer token signature/expiry; actor uses auth.uid/role,
  rejects anonymous/privileged users. Diagnostic RPC returns only boolean.
  No product registration endpoint. Shared TS actor requires a trusted verifier.
- Private schema, no client DML or internal RPC execution including service_role.
  No RLS allow policies. Slice writers must lock the complete sorted account
  guard set (SHARE versus UPDATE) before domain locks and current authorization
  before receipt lookup. Account epoch and revoke flag are distinct from purge.
- Trusted typed writers call receipt lookup then store in the same transaction;
  hash canonical UTF-8 input (TS NFC helper; SQL fixture uses fixed compact typed
  fields). No generic public write. Receipt scoped by actor/action/target/key;
  operation identity and outbox unique identity are independent of receipt.
  Business rejection rolls back effects in a subtransaction and commits safe
  rejection receipt; auth/validation/transient failures are not persisted.
  No TTL, purge, dispatch, lease or queue provider is enabled.
- Swift client is additive and not wired to demo/onboarding. Inject environment
  URL/public key and validated user token; no logs, no redirects, no automatic
  retries. For unknown write outcomes caller keeps original UUID.
- A11 KEEP/MODIFY/UNKNOWN and PASS shared protection remain intact in legacy.
  No copied legacy migration or deleted object. B8 final inventory and R-04 /
  GAP-027 real closure evidence remain open.

## Verification / next slice
Local Node shared tests, Swift typecheck and standalone mocked Swift RPC smoke passed. Local CLI cache missing;
sandbox rejects loopback listens and PostgreSQL shared memory, and simulator
service is unavailable. DB reset, verified JWT HTTP smoke and iOS XCTest
require CI or unrestricted local runtime; not yet PASS. Existing Expo source
was not edited (local older #73 checkout: unit 92 passed; aggregate npm test
blocked by loopback test). CI baseline workflow resets twice and tests.

GLOBAL_BLOCKER (before production/Gate 2): B3 final role grants and writer
review; B9 retention/TTL/tombstones, B6 queue/lease/fence/auth, B8 full baseline
inventory, DEP-G1-01/02, R-04/GAP-027 and separate provisioning approval.
SLICE_BLOCKER: OTP/session, approved PASS sandbox provider integration, face
verification, profile/photo storage split, action RLS and disclosure rules,
onboarding service wiring and actual iPhone test; no live provider without approval.
DEFERRED: APNs/provider queue, matching Q11–Q13 unresolved branches,
credit ledger, physical deletion and remote environment shutdown; no policy
numbers chosen. Gate 2/3 not GO; the legacy Phase 2B packages B3 DRAFT,
B4 FREEZE_PENDING, B5 PARTIAL remain (not Sprint 4 S4-B3/S4-B4, which are
merged). Current status: docs/migration/06_EXECUTION_ROADMAP.md §2.2
(main `4588482`, migrations `.001`~`.047`; P7 W2 `.048` implemented
on branch `p7/w2-operating-policy`, not yet merged).

## OD-M01~M18 계약 동결 (문서 전용, 미구현)

3×3 Rolling Matching Pool과 구조화된 일정 조율의 API·DB·Worker
계약은 `docs/migration/product-policy-delta/07-od-m01-m18-matching-negotiation-contract.md`가
정본이다. 이 절은 구현 완료를 뜻하지 않는다. migration 할당은
#163 `.049`·`.050`, Codex A 풀 `.051`, Codex C 조율 `.052`,
통합 `.053` 예약이며 병합 순서는 07 §8을 따른다. 신규 오류
코드를 만들지 않고 기존 taxonomy·receipt·inbox 패턴을 재사용한다.
