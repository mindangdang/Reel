# 검증 매트릭스

**상태 표기:** 설계 검증 = 규칙/경합 사양의 일관성 대조; 아래 DB·API·운영 케이스는 NOT_RUN(구현·인프라 변경 금지). [A7 test-mapping](../../phase2a/credit-commitment/test-mapping.md), [B2 tests](../state-concurrency/concurrency-test-matrix.md), A12 R-04/GAP-027 및 R-46(OD-04, GAP-012/013). 실제 테스트는 격리 스택/CI 승인된 환경에서 실행.

| ID | 전제/실행 | 필수 관측·부정 단언 | Task / BL |
| --- | --- | --- | --- |
| V-01 | 0 opening→grant→spend→hold/return/forfeit/reversal vectors; SQL sum vs projection, INT bounds | A/H >=0, exact aggregate, hold sum, sequence/entry uniqueness, 0-vector/overflow rejected | C4/6-4 BL-01/02/04/05 |
| V-02 | TX-01/02 two sessions barrier, A30 spend20+spend20; grant20 concurrent spend | 1 success/1 fail, grant-before vs after; independent SUM, no partial writes | C4 BL-01/02 |
| V-03 | TX-03 duplicate event, distinct caller keys, stale policy, cap race multiple groups | exactly one entry per account/event; cap no-op durable, version reissue reject | C4/4/6-4 BL-03 |
| V-04 | TX-04 4 accounts one short, fail at 2nd/4th entry, then funded new request | zero batch hold/entry/reservation/formed/last consent on fail; retry success four holds/entries | 6-3/6-4 BL-04/06 |
| V-05 | TX-05/08 two Groups sharing user; overlapping slots and nonoverlap insufficient wallet, exclusion exception after lock | at most one overlapping formed, no orphan reservation/hold, no other Group details | 6-3/6-4 BL-01/06 B1 scenario1 |
| V-06 | TX-06 version change while blocked on account; change after formed | old version invalid/no effects, formed immutable; both event orderings | 6-3 BL-06 |
| V-07 | TX-07 clock before/equal/after deadline, final guard pause; expiry first or formed first | only one terminal B2 outcome, full rollback on expiry, actual meeting after 72h valid | 6-3/6-4 BL-06 B1 scenario4 |
| V-08 | TX-09 concurrent contradictory intents/current revision; stale and duplicate after terminal | unique terminal, exact original hold amount, no double A debit, stale cannot claim key | 6-4/6-5 BL-05 |
| V-09 | TX-10/12 lease expire, duplicate worker, kill before/after commit/ack, failed constraint | pending retry, one terminal intent/entry, no mismatched projection | 6-4/B6 BL-02/03/05 |
| V-10 | TX-11 loss after commit, same/diff payload, different key, expired receipt, policy rotation/new key, revoke-vs-replay 동시성 | successful replay permitted, 422 mismatch, durable dedupe across keys/TTL, no revoked result | C4/B4/6-4 BL-03/07 |
| V-11 | TX-13 concurrent delete vs confirm/settle, PII purge and repeated worker | no new obligations after revoke; existing one settles; others' entries unchanged; own unauthorized blocked; no cascade | 3-7/6-4 BL-09 B1 scenario7 |
| V-12 | TX-14 two quote members, one short, duplicate quote generation | 0 or both debited and admission same commit, no alternate quote double spend | 5-5 BL-01/03 |
| V-13 | TX-15 consumed grant reversal, concurrent spend, duplicate approved correction | no negative, blocked if short, original untouched, deterministic correction once | C4/6-4 BL-01/05 |
| V-14 | TX-16 dissolve Team, close Group, after-meeting retention | holds/ledger not destroyed, settlement proceeds, Group lifecycle separate from credit | 4-10/6-9/6-4 BL-09 B1 scenario2 |
| V-15 | malicious authenticated/anon/service-role paths, guessed IDs, forged event/amount/attendance, wrong epoch/worker secret | direct writer denied, own-only result, no PII in logs/receipts; B3 T-01/11/12/14~17 | C4/B3/6-4 BL-07 |
| V-16 | DB inventory and graph with no cash table/type/trigger/edge/RPC/cron/secrets, retain PASS shared | 10 incoming cuts and new graph reach cash=0, unknown explicit, no mock/prod fixtures, static body/runtime scan | B8/C4 BL-08 |
| V-17 | cash-free end-to-end grant/hold/return/forfeit/wallet/rematch + PASS identity flow, provider logs and network deny payment | no cash RPC/edge/provider, PASS succeeds, separate creds; GAP-027 actual evidence | C4 skeleton + 3-6/5-5/6-4/6-8 BL-08 |
| V-18 | paginated own wallet read while writer commits, reconciliation drift artificially injected by privileged test role | snapshot/watermark consistent, mismatch alerts/freeze, controlled rebuild from ledger; no silent clamp | C4/6-8 BL-02/07 |
| V-19 | checkin false GPS/nonce reuse/stale version, valid present but reward policy disabled | no unauthorized settlement; final decision intent only, valid return unaffected by grant no-op | 6-5/6-4 BL-03/05 |
| V-20 | forced lock deadlock/serialization/connection fault, reverse participant input order | lock sequence consistent; no lock upgrade; SQLSTATE handled whole retry; no duplicate op | C4/6-4 BL-01~06 |

C4 official 2C-04: table+invariant tests only (V-01/02/03/10/13/15/16/18/20 subset, no feature action implementation); actual escrow/concurrency/cash-free journey belongs slices. A7 previous PASS/regression used schema with cash objects, not new baseline proof. Test fixtures synthetic, DB transaction checks via independent SQL sums, count available/held/hold terminal, op uniqueness, reservation/consents, queue/notification count. Compare both interleavings and failure injection; verify no sensitive response. CI doc-only check does not imply any test above PASS.

## 설계 정적 검증

- JSON parse/unique node/edge/ref 및 목표 graph traversal, 10 incoming 원본 A11 ID 대조.
- 문서 상대 links/ID BL/TX/V, rules CREDIT-001~020, B4 API ID와 source refs 대조. whitespace 검사.
- 독립 리뷰 결과는 handoff/PR에 기록. 작성 시 미실행인 검증은 성공이라고 보고하지 않는다. 독립 기술 리뷰에서 5건(leg field/hold cardinality, guarded replay, canonical operation 우선 lookup, 취소별 판정 source, target graph PASS 범위)을 받아 문서 반영했다. 리뷰는 설계 문서 대상이며 독립 DB/운영 실행 아님.
