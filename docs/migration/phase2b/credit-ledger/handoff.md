# 인수인계 / 개인정보 기술 경계

> **Q11~Q13 Delta (기준선 #75):** 이전 통합/제안의 충돌 항목은 역사 기록이며 현재 목표 계약은 [공동 경계](../state-concurrency/transaction-boundaries.md) 및 [RTD](../api-contracts/remaining-technical-decisions.md) 우선. 정책 미결정·실행 NOT_RUN·공식 Gate 유지.

## 개인정보·삭제 (B9 기술 검토 제안)

[B9 retention](../privacy/retention-policy.md), [account deletion](../privacy/account-deletion-policy.md), [B3 threat model](../security/threat-model.md): Q10 식별정보 삭제 기본/법적·회계적·안전상 필수 보존 별도; 범위·기간 미확정. 원장은 opaque credit_subject_id, account/operation/entry/hold IDs, version, amount, reason_code, timestamp, minimal outcome 및 policy ref만; user_id/phone/auth id/name/GPS/photo/채팅/이의 원문을 원장/로그/metric/error/idempotency snapshot에 저장하지 않음. 원천 event stable ref는 필요한 범위의 비식별 참조, Group/APPT/Attendance의 공유 감사 ref와 콘텐츠·개인 식별 매핑 분리. Pseudonym은 재식별 가능성이 있으므로 익명화 완료로 단정 금지. 이의 원문은 별 접근제한 저장소, 참조만 남김. access/retention 승인 전 기간 지정 금지.

삭제 요청: B2 sorted account guard 배타 lock에서 epoch 증가·신규 hold/spend/grant 차단, session 및 개인 조회 권한 철회; 이미 생긴 hold+intent는 tombstone/opaque account 기준으로 시스템 정산 가능. 삭제가 확정 먼저면 새 확정 실패; 성립 먼저면 hold 보존, purge 전에 미정산 확인 및 제한 보존/복구 큐. System settlement가 closed account에 반환 기록할 때도 유저 접근/재가입 재연결/소비를 자동 허용하지 않음. 미정산 강제 몰수/반환·balance 소멸 금지. 삭제 완료 이후 지갑 접근/이의 방안·잔여 크레딧 처리·재가입 dedupe는 Owner/B9 미결정(B5-PD-09). 승인된 필수기록의 account/hold 참조는 RESTRICT 또는 안정적 비식별 surrogate; PII map/auth/profile purge가 other accounts, Group evidence, entry를 cascade 삭제하지 않음. 보존 기간 만료 파기는 별 approved retention workflow, 원장/operation dedupe와 다른 사용자 audit 손상 검증; 계정 단위 개인정보 mapping 제거와 business evidence 파기를 분리. 백업/캐시/삭제 증명 B9 승인.
권한: 클라이언트 own-only read via DTO, 운영자는 scoped hold review 최소 정보·감사(OD-22), worker only durable intent; 서비스 role direct DML 금지, B3 role/RLS/SECURITY DEFINER 최종화 필요. 로그 only event/operation opaque refs and status, no JWT/secret/raw user/location/statement. T-11/12: dedupe/lock; T-01/07: own-only cache; T-14/15/17: least privilege, auditable approval; T-16: epoch/revoke; T-13: server checkin, raw GPS 비영구. 삭제 전후 다른 사용자 sum/hold/settlement 보존 V-11. B9 PARTIAL/REVIEW 유지, 본 기술 제안이 법적 보존 정책 승인 아님.

## 담당별 반환 증거

| 담당 | 입력/필요 반환 |
| --- | --- |
| B2 | #72 boundary 수락: guard→Group/APPT/예약→B5 account/hold lock, last consent rollback, deadline final DB clock, durable intent. PD-05/06/10, guard tombstone, final revision & error priority 합의; C10/C12/C14/C16 ↔ TX-04~09/13/16 |
| B3 | T-01/07/11/12/13/14/15/16/17, role/grants/private writer 및 service_role 오용 방지, security definer search_path, epoch/tombstone, ops review auth; B4 동결 뒤 최종 |
| B4 | [API patch](b4-review-results.md), REV-01/02/03/05, IDEM-09~14/16/17, DEP-B5-01~05/G1-01, CREDIT-001~020 trace refs, own error projection/timeout receipt. R-24/B3/B9 및 정책 미해결은 B4 완료와 별도 |
| B6 | durable internal event/settlement identity + lease/backoff/ack/heartbeat, bounded retries and backlog alert. claim TX 분리, repeated commit no-op, sanitized logs/outbox |
| B8 | [independent closure](independent-closure.md): A11 10 incoming cut, target graph vs actual inventory; no cash-only object/secret, PASS protection intersection 0; unresolved/dynamic/seed/RLS explicit. 신규 환경/구 환경 종료 승인 별도 |
| B9 | 위 schema/FK/삭제 guard 기술 검토, PSD-11 기간/범위 및 재가입·미정산·own dispute 접근 Owner 승인, purge proof |
| C4 (2C-04) | account/append-only entries/operation/dedupe/projection skeleton, C-68 자리, invariant DDL+tests 전용, no feature actions. actual independent closure graph and absent cash object proof; full golden slice 후 R-04/GAP-027 closure. R-46 수치 정책(Phase4/6) 및 GAP-012/013 기대값 동결 후 회귀 |
| Phase 4 | 4-10/11 Team 해체 보호, 환영 grant placement OWNER_ACTION 및 수치 승인; C-68 이벤트 only once, 자동 가입 지급 없음 |
| Phase 5 / 5-5 | quote policy/dedupe + two-party debit/admission single TX; 5-4/5-8 Group deadline/IDs contract, B2 lock order |
| Phase 6 / 6-3~6-5 / 6-8 / 6-9 | range reservation/final-time atomics; 4x holds Q5; attendance server verified intent; return/forfeit Q7; disputes after approved policies; wallet read snapshot & no purchase; Group independent; run V-04~17 and cash-free PASS regression |
| B10/Phase8 | Gate 2 separate review, B3 DRAFT + B9 PARTIAL prevents GO; RM-29~32 actual removal/old pending cash/refund and external registration confirmation/owner approval; no old env deletion now |

## 공통 정본 patch proposal (미적용)

- 03 C-29/C-30/C-41/C-57/C-68 & §4.1: available/held vector, append-only+sync projection, in-transaction batch, version/intent key, read DTO, no cash.
- 05 2B-05/2C-04/6-4 및 06 B5: B2 merged, B5 PARTIAL 설계 제출; C4 skeleton vs Phase6 actual closure 증거; R-04/GAP-027 open. B1 INV-14~17/29는 유지, BL 구현 사양 연결 제안. B4 patch 별도 적용.
- Phase 2A A7/A11/A12는 역사적 증거로 보존, 수정 없음. No automatic merge, infra/provider call/CI or product implementation 없음.

## 현재 인수인계 (#75 이후 Delta)
B2/B5 공동 경계와 B4 RTD 설계 반영; B5 PARTIAL, B4 REVIEW_PENDING(공식 COMPLETE 아님). B3: 모든 writer/guard·grants, 투표/예치 승인 인가, 현재 auth replay·worker 인증. B6: durable candidate notice/dispatch basis·lease/fence/ACK; B9: vote audience/approval/hold/예약 데이터 보존·PII 없는 tombstone. B8/C4: 새 entry Hold 및 END/ASSIGN/settlement roots 포함/제외·현금 경로 독립 폐쇄 실제 근거. [PD 준비 분류](../matching-policy-delta/pending-decisions.md), [QV](../state-concurrency/concurrency-test-matrix.md); Gate 1 DEP-G1-01/02, R-24 및 Gate 2 유지.
