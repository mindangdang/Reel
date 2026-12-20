# 동시성 테스트 매트릭스

Phase 3~6의 실제 writer/RPC가 생긴 뒤 실행한다. 두 독립 DB 연결 A/B에서 A의 경계 락 획득 이후 테스트 배리어를 사용해 B의 락 대기를 확인한다. A commit/rollback 후 B의 응답, 새 연결 C의 DB·outbox·인가 관측을 확인한다. 각 행의 선후를 반대로 실행하고, 지정된 커밋 직후 응답 단절과 같은 키 replay도 추가한다. 브라우저 타이밍이나 sleep만으로 경합을 재현하지 않는다. 시계는 테스트 전용 서버 입력 또는 고정 기한 fixture로 조작하고 운영 RPC에서 클라이언트 기준 시간을 받지 않는다.

| 케이스 | 고정 입력·경쟁 제어 | 기대 DB/응답/사건 | 구현 Task |
| --- | --- | --- | --- |
| C01 | 사용자 U 활성 3팀, 서로 다른 수락 두 건. A 계정 락 동안 B 선택 | 4팀, 선택 소비 1건, 패자 409 계열 상한 오류. 별도 상대만 4팀인 fixture에서도 실패. 동일 배치 다중 선택 성공 검증 | 4-3 |
| C02 | 동일 쌍 정·역 역할, 다른 배치 두 건 | 활성 쌍 1건, 패자 중복. 해체 뒤 새 수락으로 새 team_id. 해체 전에는 원래 요청 replay로 같은 team_id, 인가 철회 뒤에는 옛 Team 페이로드 비노출 | 4-3,4-10 |
| C03 | 만료 직전 수락 vs 취소/만료 각 실행. 수락 B가 잠금 대기 중 기한 도달 | 명시 응답 1개, 만료 이후 수락 실패. 링크 착지/가입에서는 acceptance 0. PD-01 확정 후 accepted 상태 후속 케이스 추가 | 4-1,4-3 |
| C04 | 자격 완료 2인, 양 승인 v1. 해체와 시작. 기존 확정 Group/hold fixture | 해체 선행 엔트리 0, 시작 선행 후 새 배정 0, Group/hold 유지. 해체 rollback 뒤 시작 성공. 해체와 후보 게시 경합도 실행, 해체 선행이면 신규 후보 0. 라운드 표시 기대값은 PD-02 | 4-10,5-1 |
| C05 | A v2 수정 vs B v1 승인 | 승인 선행이면 v1 이력 유지/v2 승인 1개, 반대면 version 오류 | 5-1 |
| C06 | v1 양 승인, A v2 수정 vs B 명시 시작(v1) | 시작 선행 엔트리 v1 그대로, 수정 선행 mismatch. v2 시작에는 상대 승인 필요 | 5-1 |
| C07 | 같은 팀 두 호출 같은 라운드, 이어서 다른 라운드/다른 팀(공유 사용자) | 같은 팀 진행 엔트리 1개, 다른 팀 성공. 미완료 PASS 또는 얼굴을 각 팀원에 독립 적용하여 거부 | 5-1 |
| C08 | 마감 직전·정각·이후, A 투표 공유 잠금 vs B 봉인, stale ballot revision 및 빈 제출 | 봉인에 반영된 최신 득표만 집계, 지연 요청 거부, stale 편집 거부. 걸려 있던 트랜잭션의 시작 시각 무시 | 5-3 |
| C09 | 상호 간선 A–B, A–C 동시 배정/동일 간선 worker replay/Group insert 이후 강제 예외 | 공유 슬롯 1개, Group 1개·초기 4인·deadline 1개·통지 1세트. 예외 시 슬롯+Group+outbox 모두 0 | 5-4 |
| C10 | 두 Group 공통 U, 같은 시간/부분 겹침/경계 맞닿음/다른 사용자. 서로 다른 time zone 입력으로 동일 instant | 겹침 시 하나 확정·한 쪽 전원 예치, 패자 차감 0. 맞닿음 값은 PD-05 제안 기준 허용, 비공유 양쪽 가능 | 6-3,6-4 |
| C11 | v1 동의 3인, A v2 제안 vs B 마지막 v1 동의 | 수정 선행은 v2 동의 0 및 stale 오류. B 확정 선행은 수정 거부, 확정 v1·예약 유지 | 6-3 |
| C12 | 3인 동의 후 마지막 요청 vs 만료. B5 지연으로 최종 시각만 기한 경과. N번째 예치 실패·기한을 넘기며 잔액 부족을 반환·응답 단절 | deadline 미만 성공만 4인 동의·예약·전체 필요 차감. 그 외 해당 호출 쓰기 0, 기존 3인은 유지. 기한을 넘긴 잔액 부족은 deadline 오류. 기한 뒤 만남 허용. worker 지연에도 late 승인 0 | 6-3,6-4,6-9 |
| C13 | 읽기/쓰기/미디어 finalize/URL·구독 토큰 발급 직전 Group 종료. 이미 발급 URL로 종료 후 새 fetch | 종료 이후 새 권한 없음, 미완료 업로드 공개 0, push/realtime 원문 없음. 기존 URL까지 검증해야 통과. 네트워크로 앞서 전달된 바이트는 별도 | 6-1,6-2,6-9 |
| C14 | 동일 nonce 중복, 두 건의 다른 체크인, 참석과 노쇼 경합, 정산 worker crash 후 재claim | 허용된 증거·판정 한 세트, 정상 참석은 반환만, 노쇼 확정은 몰수만 반영, 정산 재시도 중 판정 유지, GPS 원본 DB·응답·로그·outbox에 미존재 | 6-4,6-5 |
| C15 | 같은 공동 참석 근거 양방향 동시 발신. 무근거/단방향 control | 유효한 신호 2·Friendship 1, 무근거 0, 단방향 상대 비노출. Group 종료 후 친구 유지 | 6-10 |
| C16 | 삭제/철회/집행과 start·동의·PASS callback·chat 각각 경쟁. 보류 정산 포함 | epoch 이전 검증 재사용 없음, 삭제 선행 mutation 거부, 공유 증거·타인 원장 보존. 정산은 계속 수행. 삭제 worker replay 중복 없음 | 3-7,6-4 |
| C17 | 수락 후 차단과 선택 / 후보 계획 생성 후 차단→게시 / 후보 게시 후 차단→배정 / 봉인 후 옛 세대 게시 재실행 | 차단 선행 시 Team 생성 0·수락 미소비, 차단 쌍 신규 노출·배정 0, 봉인 후 재게시 0, 공유 구성원 후보 0, 지역 단위 외 입력 거부 | 4-3,5-2,5-4 |
| C18 | 같은 키 동시 요청, 다른 의미 payload, 다른 대상·actor, 성공 replay 전 인가 철회; `40001/40P01` 주입 | 결과 재생 1세트, 422 충돌, scope 격리, 이전 페이로드 비노출. transient 전체 재시도에서 중복 효과 0 | 각 쓰기 Task |

현재 증거 범위는 설계 문서와 참조 검증이다. PostgreSQL/RPC 경쟁 결과는 구현 인수 증거로 별도 제출한다.

## Q11~Q13 executable acceptance specification (NOT_RUN)

기존 C04/07/08/09/10/14/16/17의 충돌 부분 및 C11/12(폐기)는 아래로 대체한다. 실제 구현 시 isolated PostgreSQL 두 connection, deterministic barrier(락 획득 전/후/commit 전), DB test clock/deadline fixture, 순서 양방향 및 반복, 별도 reader로 commit 후 상태·분개·projection·outbox 확인. 테스트 전 고정 synthetic policy version(실제품 정책 아님), four distinct users A/B/C/D, teams AB/CD, 동일 조건/candidate generation, 각 A=100,H=0, Hold 60 가정. 실패 주입은 test-only transaction exception, 외부 provider fake; 실서비스 DB 금지.

| ID/invariant | 입력/경합 | 기대 결과 및 assertion | slice |
|---|---|---|---|
| QV01 INV-30 | A yes; notice intent 존재, dispatch 없음→clock+6h; qualifying fact 후 deadline-1ms B no 경합 및 deadline worker; 역순, exact deadline | intent만으로 승인 0; t < deadline B no 먼저면 blocked; t >= deadline predicate 충족이면 worker 지연/요청 순서와 무관하게 immutable approved 및 변경 거부, 무단 단축 없음. stale generation/round seal rejected | 5-3/B6 |
| QV02 INV-30 | A/B yes 동시에 동일 후보, duplicate worker/keys; A withdraw vs B yes | 두 yes 먼저 approved 1, 이후 철회 거부; withdraw 먼저면 두 yes 확정 금지. 팀 승인 outbox dedupe 1, Group 0 | 5-3 |
| QV03 INV-31 | 두 escrow approvals, A withdraw vs START | 철회 먼저면 0 Hold, START 먼저면 2 Hold(철회는 END 별도); approval만으로 분개 0 | 5-1 |
| QV04 INV-31/BL-06 | A=100 B=59; start; B grant→100, 승인된 retry new key | balance_wait 0 hold/ledger, 같은 key 대기 replay; new key 2 holds, A/B=40,H=60; fail between legs rollback | 5-1/C4 |
| QV05 INV-31/BL-02 | A in AB, AC; both hold 60, A=100; reverse participant order | 1 queued/1 wait, A=40/H=60, other losing partner unchanged; no deadlock unhandled/negative. A=120 variant both succeed different entry | 5-1/C4 |
| QV06 INV-32 | two held entries, mutual approvals; ASSIGN vs END AB simultaneous | END first AB two RETURN and no assignment; ASSIGN first four holds inherited, END zero; hold amounts/settlement unique | 5-4/5-5 |
| QV07 INV-25/33 | two four-person assignments sharing A only (7 distinct users) across separate Round; A>=120, all 4 entries each 2 Holds already committed (8 Hold rows); intersecting ranges, reverse locks; adjacent range case | max one overlapping reservation, loser no group/appointment, existing Hold remain until actual END; adjacent allowed for fixture policy | 5-4 |
| QV08 INV-32/33 | ASSIGN inject failures after slots, after 2 reservations, after group/appointment, after hold transfer, after outbox | before commit no assignment/slot/reservations/group/appointment/outbox; 4 original holds unchanged; retry succeeds once | 5-4 |
| QV09 BL-03/INV-31/33 | disconnect after START/ASSIGN/END commit; same key and same payload; different key same canonical, changed payload | same authorized result; no duplicate effects even different key/TTL; hash conflict 422; revoked actor no replay. definitive error new key after recovery vs transient same key | C2/C4/5-1/5-4 |
| QV10 INV-32/BL-05 | same Hold cancel vs attendance 서로 다른 source id/revision의 RETURN/FORFEIT workers, stale obligation pointer/revision, duplicate delivery, ack loss; re-run after terminal | only authorized latest direction, 1 terminal settlement/ledger, H=0; A delta exactly original if return; no-op duplicate, correction separate | 6-4/C4 |
| QV11 INV-29/32 | Group close or deleted account before pending settlement worker, also Team disband before ASSIGN | closed media denied, pending obligation retained and system settles; preassignment END refund; no new posting after revoke | 6-4/B3/B9 |
| QV12 INV-05/18/29 | nonmember guesses ID, revoked candidate/photo relation, altered JWT, partner insufficient/schedule collision, stale receipt after revoke | indistinguishable missing/unauthorized; no raw balance/schedule/vote/photo/receipt leak; new URL denied; logs/outbox no PII; existing URL policy test | B3/B9/5-2/5-4 |
| QV13 INV-33 | assignment details pending, advance 72h, check-in/no-show request, detail change collides | formed persists, no auto forfeiture; only policy-authorized eligibility; conflict keeps old reservations & details | 6-3/6-5 |
| QV14 BL-01/02 | 2^53±1, Int64 bounds / overflow, negative A, malformed decimal incl leading zero; Swift/Web roundtrip | decimal-string exact, malformed/range errors, ledger/projection rollback, no float truncation | C4 |
| QV15 INV-22/30 | outbox duplicate claim, expired lease/fence, provider unknown send/ack loss, relation revoke | business event 1; provider duplicates possible but dedupe recipient event, stale completion no dispatch fact, unresolved basis cannot start silence clock | B6/5-3 |

모든 시나리오 NOT_RUN. 기존 unaffected 행은 유지. 실제 DDL/fixture/CI는 해당 slice 구현에서 연결한다.
