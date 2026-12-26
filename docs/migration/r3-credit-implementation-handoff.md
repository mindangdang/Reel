# R3 Credit Ledger 구현 Handoff

> **2026-12-24 제품 정책 전환 (P0-A):** 친구 약속 확장·추천/탐색·현금
> 10,000원 방지금 정책이 확정됐다(상호 수락·Team/Plan 분리는 재설계 후보)([01 §0](01_PRODUCT_SPEC.md),
> [product-policy-delta/](product-policy-delta/README.md)). 이 문서의 자동 라운드·
> 크레딧 예치·ASSIGN 관련 계약은 신규 정책과 충돌하는 범위에서 **P0-B 재설계 필요**
> 상태이며, 재설계 전까지 신규 구현의 목표 계약으로 사용하지 않는다. 기존 서술은
> 승인 이력·재사용 패턴 근거로 보존한다.


> 이 문서는 R3 구현 입력의 준비 상태를 판정하고 Codex/Muse가 추가 사전 설계 없이
> 착수할 수 있게 하는 handoff다. 기존 B5 설계([phase2b/credit-ledger/](phase2b/credit-ledger/README.md))와
> Q11~Q13 Delta([phase2b/matching-policy-delta/](phase2b/matching-policy-delta/README.md))를 재사용하며
> 원장을 재설계하지 않는다. 정책 정본은 [01_PRODUCT_SPEC.md](01_PRODUCT_SPEC.md) D-08·Q7·Q12,
> 기술 정본은 [03_TARGET_ARCHITECTURE.md](03_TARGET_ARCHITECTURE.md) C-30/C-41/C-57/C-68,
> 공식 Task는 [05_MIGRATION_PLAN.md](05_MIGRATION_PLAN.md) 2C-04·5-1·5-5·6-4의 원장 부분이다.
> **READY는 구현 입력 준비만을 뜻한다.** R3 착수 게이트 충족, R3 `LOCAL_COMPLETE`,
> R-04/GAP-027 폐쇄, Gate 2/3 GO를 선언하지 않는다. 미실행 검증은 전부 `NOT_RUN`이다.

## 1. Baseline / Readiness Verdict

| 항목 | 확인 결과 (2026-12-24 KST 조회, 최종 정리) |
|---|---|
| Baseline | `origin/main` `4179d0ad56014b24849a2fac24bda3fff3657c22` (PR #109 병합 커밋). 최초 handoff(PR #100) baseline `54a3ade`에서 갱신 |
| 관련 PR | #100 R3 handoff 병합, #107 R2-E 통합 검토 병합, #108 R2-F 서버 실스택 병합, #109 CI upgrade 6종 chain·Release isolation 병합. 열린 PR은 #110 R2-F 클라이언트 검증 Draft 1건(최종 검증 대기, 이 문서가 건드리지 않음) |
| Foundation | `infrastructure/foundation/` migration `.001`~`.016`(`.016`=`invite_my_waiting()`). 크레딧 테이블/RPC/DTO 없음(주석 언급만) |
| B5 상태 | `PARTIAL + DELTA_DESIGN_SUBMITTED` (PR #73, Delta PR #76). 코어 설계는 Delta 반영, 일부 문서에 구본 잔존(§2) |
| B4 상태 | `INTEGRATED / CODEX_REVIEW_PENDING`, FREEZE_PENDING. CREDIT-01/02 PROPOSED, CREDIT-03~06·COND-04/07 `PENDING_DECISION`, CREDIT-07 RETIRED. 본문 일부 구본 |
| 병렬 작업 | R2-E-1a/b/c 병합 완료. R2-F 클라이언트 검증이 PR #110 Draft로 진행 중이며 이 문서는 그 파일·브랜치를 건드리지 않는다 |
| R3 착수 게이트 | **미충족.** R2 `LOCAL_COMPLETE`가 아직 선언되지 않았다(R2-F 최종 클라이언트 검증 잔여, PR #110 Draft). 본격 구현은 그 판정 이후다 |

**Verdict: `READY` (구현 입력 기준, 착수 게이트 미충족).** 원장 코어의 schema·transaction·invariant를 바꾸는
미결정 정책은 없다(§5). 2026-12-24 Owner Decision으로 Q-A(예치 승인 튜플 바인딩 C안)와
Q-B(잔액 대기 명시적 재시작 B안)가 승인됐고, Q-C(수치·welcome grant)는 `PENDING`,
Q-D(배정 후 취소 기한)는 R5/R6 약속 정책 설계 시점으로 `DEFERRED`다(§5.2).
수치·취소 기한 같은 미결정은 비활성 정책 분기와
R4 도메인 결합 경계로 분리할 수 있어, [06_EXECUTION_ROADMAP.md](06_EXECUTION_ROADMAP.md) §4.9의
R3 진입 조건("OD-04 수치 **또는 비활성 정책 분기**")을 충족한다. 단, 아래 선행 조건이
갖춰지기 전에는 실제 구현 PR을 시작하지 않는다. 로드맵은 R3 계약 준비의 병렬 진행을
허용하지만, 본격 구현 착수는 R2 완료 이후라는 전제를 이 handoff가 우선한다.
계약 준비와 구현 착수를 구분하므로 READY와 착수 게이트 미충족은 모순이 아니다.
Baseline·PR 상태는 2026-12-24 KST GitHub 조회 결과다. 로드맵 문서의 기준선 표기와
R2 행 서술은 stale 상태로 남아 있다(§9). 이번 최종 정리는 계약 부록(§2.3~§2.5),
§5.2 확장, 단계별 입출력·병합 기준(§7.5), Codex 구현 프롬프트(§10)를 보완한 것이며
기존 preflight 판정과 구조를 재작성하지 않는다.

### R3 구현 선행 조건

1. R2 `LOCAL_COMPLETE` 판정과 그 시점의 최신 main 재확인. migration 번호는 그때의
   다음 순번을 쓴다(현재 기준 후보 `.017`이며 예약된 번호가 아니다. `.016`은
   waiting recovery가 이미 사용했다).
2. R3-C 착수 시점의 최신 main 기준 `ios/` 파일 소유권 재확인. R2-E 클라이언트
   세션·mutation journal 인프라를 재사용하는 방식(§2.3)을 그때의 실제 코드로 확정한다.
3. 정책 수치는 승인 전까지 비활성 분기로 둔다. AS-IS 수치(환영 100C·예치 20C 등,
   `v15_credit_policy`)를 승인된 정책 seed로 넣지 않는다. 테스트 fixture 수치와 제품 정책을 구분한다.
4. 활성화(R4 예치 결합) 전 Owner Decision은 §5.2에 분리했다. Q-A/Q-B 승인으로
   PD-Q12-1~4의 핵심 정책은 해소됐으나(잔여 하위 질문은 §5.2), PD-Q12-7(Q-C 수치)의
   5-1 `SLICE_BLOCKER`와 B5-PD-02 `OWNER_ACTION`은 유지되며 5-1 완료와 실사용
   활성화를 막는다. Q-D는 R5/R6로 연기돼 R3·R4 착수를 막지 않는다.

### 경계 원칙 (전 Slice 공통)

- **원장 primitive와 도메인 writer를 분리한다.** R3는 `reel_private` 내부 함수
  (grant/spend/hold_batch/end_return/assign_succession/settle)와 본인 지갑 조회 RPC만 만든다.
  예치 승인 기록(COND-07), 잔액 대기 상태(COND-04), 후보·투표·배정(R4), 참석 판정·취소 정책(R6)은
  각 도메인 writer가 소유하고, 원장 primitive를 **자기 트랜잭션 안에서** 호출한다.
  primitive는 자율 commit을 하지 않으며 receipt·outbox·도메인 상태는 호출자 트랜잭션이 함께 commit/rollback한다.
- 클라이언트가 금액·사유·대상·정책 버전을 주장할 수 없다. 전부 서버가 도출한다(C-68).
- 실제 결제·충전·PortOne 결제 경로를 만들지 않는다(D-08, CREDIT-07 RETIRED).
  PASS 공유 PortOne 자산은 보호 대상이며 크레딧 코드가 호출하지 않는다(§4).
- 기존 migration `.001`~`.016`을 수정하지 않는다. forward migration만 추가한다.

## 2. 정책·설계·코드 정합성

최신 정책: 두 팀원 각각 명시적 예치 승인(승인≠실행) 후 매칭 시작 시 라운드별 2인 원자 예치,
잔액 부족 시 0 Hold로 대기, 배정 전 실패·취소 시 전액 반환, 배정 시 Hold 의무 승계와
Group·Appointment 자동 성립(Q13), 정상 참석 반환·노쇼 확정 몰수(Q7), 매칭 후 취소는
기한 내 반환·이후 몰수 원칙(기한 수치는 Q-D로 R5/R6 연기). 구 4인 동의 시 예치와 72시간 성립 규칙은 superseded다.

| 항목 | 최신 정책 | 기존 설계 근거 | 현행 코드 존재 여부 | 구현 필요사항 | 상태 |
|---|---|---|---|---|---|
| Credit account·append-only ledger·balance projection | 원장 보존, 잔액=분개 합(D-08) | B5 `ledger-architecture.md` BL-01/02/07, `ledger-schema.md` CreditAccount/LedgerEntry | 없음. foundation에 크레딧 객체 0건 | 테이블·CHECK·append-only 강제·동기 projection 신설(R3-A) | `READY` |
| Available/Held 잔액·signed delta | A만 지출, 예치는 A→H 이동, 몰수는 H만 제거 | BL-01/02/05, vector 표(GRANT/SPEND/HOLD/RETURN/FORFEIT/REVERSE/CORRECT) | 없음. Swift 로컬 `credits/heldCredits`는 화면용 데모 상태 | bigint 정수, zero vector 금지, entry_kind별 부호 CHECK | `READY` |
| entry·operation·Hold·SettlementIntent 참조 | 중복 차감·이중 정산 구조적 불가 | `ledger-schema.md` UNIQUE 집합, canonical key `grant:/hold_batch:{entry_id}/settle:{hold_id}` | foundation `operation`은 (action,target,key)뿐이라 fingerprint·결과 없음 | B5 CreditOperation을 `reel_private.credit_operation`으로 신설. foundation `operation`과 이중 dedupe하지 않는다 | `READY` |
| 팀원별 예치 승인과 실행 분리 | 승인≠실행, 조건 승인(C-53)과 별개(Q12) | B4 COND-07(승인), CREDIT-02(내부 hold_batch), `escrow-settlement.md` "승인 자체는 분개 없음" | 없음. EscrowApproval 엔티티는 B5 schema에 없음 | 승인 기록·수명은 R4 writer 소유. R3는 hold_batch 계약만 고정한다(§2.2, §2.5). 입력 형식은 R3-A 동결 전 구조 결정 대상이다: 현행 서술은 EscrowApproval 바인딩 튜플(team·applied condition version·quote identity·승인 revision 2건)을 직접 받으나, R4 handoff §3.3은 R4가 계산한 불투명 `context_digest`+버전만 받는 결합도 최소화안을 제안한다. 채택 시 본 문서 §2.2/§2.4를 그 형식으로 정정한다. entry generation은 START 실행 시점에 이 튜플을 승계·기록하는 쪽이며 승인 바인딩 대상이 아니다. 실스키마는 R4가 Q-A 승인 계약대로 구현한다. 해체·차단·제한 시 미사용 승인 무효화는 Q-A-S1 승인 완료(2026-12-24 §15), 자격 상실 처분은 잔여 미결정(§5.2) | `APPROVED` (Q-A C안, 2026-12-24. PD-Q12-1/2 핵심 해소) |
| 매칭 시작 시 양쪽 예치 원자성 | 부분 예치 금지, 부족 시 대기·0 Hold | BL-06, TX-04/05, B2 공동 경계 START | 없음 | 정렬 guard→credit account lock 후 양쪽 재검증, 부족 시 무쓰기 `balance_wait` 결과 반환 | `READY` |
| 라운드별 독립 예치·중복 방지 | 복수 팀 동시 매칭, 라운드별 독립(Q1/Q12) | `UNIQUE(entry_id,account_id)`, BL-04 Held=live Hold 합 | 없음 | entry(round 진입 세대) 단위 unique. 서로 다른 라운드는 같은 account lock으로 잔액 경쟁 | `READY` |
| 시작 실패·취소·종료·미배정 반환 | 배정 전 전액 반환(Q12) | TX-08 END, SettlementIntent source `round_end`는 RETURN만 | 없음 | end_return primitive: 같은 entry 두 Hold 전액 RETURN, ASSIGN과 상호 배타 | `READY` |
| 배정 시 의무 승계 | 재차 차감 없음, Group·Appointment 자동 성립(Q13) | BL-04/06, TX-05/08, INV-32/33 | 없음. Group/Appointment 테이블 자체가 아직 없음(R4/R5) | assign_succession은 Hold의 owner_kind·assignment/appointment 참조만 CAS 갱신, 분개 없음. 참조 대상 테이블은 R4가 만들며 R3는 opaque UUID 참조+revision CAS로 선행 구현 가능 | `PENDING_DEPENDENCY` (R4 테이블, primitive는 선행 가능) |
| 참석·노쇼·취소 정산 | 참석 반환·노쇼 몰수(Q7), 취소 기한 원칙(Q12) | BL-05, TX-09, intent source `cancellation/attendance` | 없음 | settle primitive와 intent 큐는 R3, 판정·기한·주체는 R6 정책 비활성 분기. 전액 정산·정산 배타성 invariant는 유지한다 | 참석/노쇼는 R6 writer, 취소 기한만 `DEFERRED` (Q-D, R5/R6 확정. PD-Q12-5/6) |
| Hold 최초 terminal settlement 배타성 | RETURN/FORFEIT 중 최초 1개 | BL-05, Settlement hold_id UNIQUE, `settle:{hold_id}` 방향 미포함 | 없음 | HELD CAS + terminal unique + stale intent의 operation 선점 금지 | `READY` |
| 정산과 사후 보상 분리 | 참석 보상 지급 실패가 반환을 막지 않음 | `credit-policy-matrix.md` 말미, CREDIT-03/06 별 operation | 없음 | grant와 settle를 별 operation·별 트랜잭션으로 유지. correction은 승인 정책 전 비활성 | `READY` |
| 제한·탈퇴·팀 해체 후 의무 보존 | 해체·삭제가 성립 예치·미정산 의무를 소멸시키지 않음(Q3/Q10) | BL-09, TX-13/16, `handoff.md` tombstone/opaque subject | guard epoch/revoke와 restricted capability는 있음(`account_guard`, `.015` safety capability). 크레딧 규칙은 없음 | §2.1 계약으로 고정: 신규 grant/hold/spend 차단, 기존 Hold 시스템 정산은 진행, 반환 기록이 접근을 복원하지 않음. purge 미구현 | `READY` (보존 기간·범위는 B5-PD-09, B9/Gate 2) |
| 획득·환영 지급 | 서버 내부 이벤트만, 중복 지급 0(C-68) | CREDIT-06, B5-PD-02, canonical `grant:` | 없음 | grant primitive+cap 합산, 정책 비활성. 환영 identity는 트리거 무관 고정(§2.1) | `PENDING_DECISION` (Q-C, 지급 시점·수치, 활성화 전) |
| 재탐색 차감 | 양쪽 동의·동일 quote, 각자 차감, 사전 비용 고지(F-33) | CREDIT-05, TX-14, `rematch:{round_id}:{team_id}:{accepted_quote_id}` | 없음 | 2인 일괄 spend primitive. 한 명 부족 시 전체 rollback. quote·동의는 R4 | `PENDING_DECISION` (수치·재승인 관계, R4 전) |
| 지갑 조회 | 본인 잔액·내역만, 구매·충전 없음(C-41) | CREDIT-01 PROPOSED | Swift 로컬 표시만 | `public.credit_wallet` own-only RPC | `READY` |
| 이의·정정 | 원분개 참조 정정, 임의 조정 금지 | CREDIT-04, OPS-06, B5-PD-06 | 없음 | schema 자리만, writer 비활성 | `PENDING_DECISION` (권한·절차, R6 전) |
| 몰수금 귀속 | 사용자 Held 제거만 확정(Q7) | B5-PD-07 attribution pending | 없음 | 비지출 pending 기록, 분배 없음 | `PENDING_DECISION` (R6 전) |
| 정책 version·cap | 수치와 구조 분리, 계정 단위 상한 합산 | CreditPolicyVersion/PolicyUsage, B5-PD-01 | 없음 | immutable version, 승인 전 disabled seed | `PENDING_DECISION` (수치·timezone, 활성화 전) |
| Idempotency·canonical operation·receipt·transaction·lock·outbox | 중복 효과 0, replay는 현재 인가 후 | BL-03, `transaction-concurrency.md` G→L lock 순서, RTD-01/02 | receipt_lookup/store, 정렬 guard, outbox lease/fence 있음(§3) | 크레딧 action·canonical 문자열 신설. receipt TTL 없음 현행 유지(B9 미결정). 알림 inbox 확장은 R4/R6 | `READY` |

### 2.1 구현 계약으로 고정하는 세부 (재질문하지 않음)

- **단위·타입**: C는 최소 정수 단위. DB `bigint`, API JSON decimal string, Swift `Int64`(RTD-04).
  KRW·소수·환율·결제 provider 식별자 없음. 합산은 범위 검사 후 캐스팅하고 overflow는 rollback.
- **음수·중복·상한**: A/H 음수 금지(BL-01). 동일 canonical operation 중복 효과 금지(BL-03).
  예치 금액은 `> 0`이며 0C 예치는 만들지 않는다. 정책이 꺼진 상태는 0C가 아니라 비활성 분기다.
  일일 획득 상한은 계정 단위 팀 간 합산(C-68), cap bucket은 policy version이 고정한다.
- **계정 생성**: lazy 생성. 첫 grant/hold 시 정렬 guard UPDATE 아래 identity map과
  CreditAccount를 원자 생성한다. 지갑 조회는 쓰기 없이, 계정이 없으면 0/0·빈 내역을 반환한다.
  R1 가입 writer를 수정하지 않는다.
- **제한·탈퇴 계정 (보수적 임시 계약)**: `account_state != normal`이거나 guard revoked면
  신규 grant/hold/spend와 지갑 조회를 거부한다(`ACCOUNT_RESTRICTED`). own-hold 조회 범위는
  B5-PD-10 미결정 대상이므로 B3/B9·Gate 2 종합에서 재확인하며, 그 전까지 새 권리를
  부여하지 않는 방향으로 고정한다. 이미 생긴 Hold의 반환·몰수 정산은 시스템
  writer가 계속 수행하고, 반환으로 늘어난 Available을 제한 계정이 사용할 수는 없다.
  `.015`의 `formation_require_safety`는 안전 표면 전용이므로 크레딧 게이트로 재사용하지 않는다.
- **부분 정산 없음**: terminal settlement는 Hold 원액 전액 RETURN 또는 전액 FORFEIT다.
  Swift 데모 문구의 "48시간 전 전액·24시간 전 절반"(`ios/Reel/Home/MeView.swift` CreditsView footer,
  `MeetPlan.refund`)은 승인된 정책이 아니며 R3-C에서 제거·교정한다. 부분 반환을 도입하려면
  별도 Owner Decision과 전진 migration이 필요하다. Q-D는 R5/R6로 연기됐고
  부분 반환(구 선택지 C)은 승인되지 않았으므로 이 invariant를 유지한다.
- **참석 보상과 예치금 반환의 구분 (Q-C `PENDING`)**: 예치금 반환은 Hold 원액의
  전액 `RETURN` 정산(settle)이고, 참석 보상은 그와 별개의 grant operation이다.
  보상 수치·존재·지급 조건은 Q-C 미확정이며, 보상 지급 실패가 반환 정산을
  막지 않는다. 보상을 전제로 한 seed·UI 문구를 만들지 않는다.
- **운영자 조정**: 임의 mint 금지. 정정은 원분개를 참조하는 reversal/correction만 허용하고,
  승인 권한·절차(OPS-06, B5-PD-06) 확정 전 correction writer는 비활성이다.
- **환영 지급 identity**: 지급 트리거(Q-C)가 가입 완료든 최초 팀 형성이든 canonical key는
  `grant:welcome:{credit_account_id}`로 고정한다. 트리거 event id를 key에 넣으면
  정책 변경 시 생애 1회 dedupe가 깨진다. source event 참조는 fingerprint·감사 필드에만 남긴다.
- **구본 잔존 문서 처리**: `verification-matrix.md` V-04~V-07, `credit-policy-matrix.md`의
  4인 동의 행, `pending-decisions.md` B5-PD-03/05/08 프레이밍, `handoff.md` 담당표의
  "4x holds Q5" 등, `closure-target.json`의 `expiry_worker` root, B4 본문의
  `hold_batch:{appointment_version_id}` 서술은 superseded 역사 기록이다. 구현은 Delta와
  이 문서 §2·§8의 재매핑을 따르며, 구본을 현재 계약으로 인용하지 않는다.
  B5 문서 자체의 전면 재작성은 이 handoff 범위가 아니다.

### 2.2 원장 primitive 계약 (R3-B 구현 입력)

전부 `reel_private` 내부 함수이며 호출자 트랜잭션 안에서만 동작한다. 클라이언트 직접 호출 금지.
호출자(R4/R6 writer)가 도메인 상태·승인·자격·receipt·outbox를 검증·기록하고,
primitive는 잠금 후 잔액·Hold 상태·canonical operation만 재검증한다.
오류는 PT4xx sqlstate+코드 메시지 관례를 따르고, 업무 거절의 receipt 저장은 호출자 책임이다.

| Primitive | 입력 (서버 도출) | Canonical key / fingerprint | 결과·오류 | 잠금 집합 |
|---|---|---|---|---|
| `credit_grant` | account, event_kind, immutable event_id, policy_version | `grant:{event_kind}:{event_id}:{account}` (환영은 §2.1 고정 key). fingerprint: kind·event·금액·정책 | granted / cap_reached / not_enabled. 동일 key 상이 fingerprint는 conflict | 정렬 guard UPDATE→credit account UPDATE→usage (§2.4) |
| `credit_spend_batch` | round, team, quote, generation, 참가자 2인, policy_version | `rematch:{round_id}:{team_id}:{accepted_quote_id}` + generation consumed unique | 양쪽 차감 또는 전체 rollback. 한 명 부족 시 `INSUFFICIENT_CREDITS`, 타인 잔액 비공개 | pair advisory→정렬 guard UPDATE→credit account 2건 정렬 UPDATE |
| `credit_hold_batch` | entry_id(세대마다 신규), 참가자 2인, 금액, 승인 맥락(현행: team·condition version·quote identity·승인 revision 2건 / 제안: 불투명 context_digest+버전, §2.4) | `hold_batch:{entry_id}`. fingerprint: 참가자·금액·승인 맥락(직접 튜플 또는 digest) (§2.4) | all_held(Hold 2건) / balance_wait(무쓰기, canonical operation 미소비). 승인 검증은 호출자, primitive는 맥락 동등성과 잔액만 재검증 | inviter advisory→정렬 guard UPDATE→도메인 행(호출자)→credit account 2건 정렬 UPDATE→Hold |
| `credit_end_return` | entry_id, terminal decision revision | 호출자 operation `end:{entry_id}`, 분개는 Hold별 `settle:{hold_id}` (§2.4) | 두 Hold 전액 RETURN 또는 already_applied. 승계 후면 거부 | hold_batch와 동일 순서 + Hold 정렬 UPDATE |
| `credit_assign_succession` | entry 2건, assignment_id, appointment_id, obligation_revision | operation 없음. Hold별 HELD+obligation_revision CAS | 4 Hold owner 승계, 분개 0. CAS 실패 시 전체 rollback | 4 guard UPDATE 정렬→도메인 행(호출자)→credit account 4건→Hold 4건 정렬 |
| `credit_settle_intent` 생성·apply | hold_id, source_type(round_end/cancellation/attendance), source_id, decision_revision, outcome | `settle:{hold_id}` 방향 미포함. intent unique는 B5 schema | applied / already_applied / stale_noop(구 intent 무효) / blocked (§2.4). round_end는 RETURN만 | guard→도메인 행(호출자)→credit account→Hold→intent/settlement. worker claim은 별 트랜잭션, fence 일치 시에만 apply |
| `public.credit_wallet` | cursor?, limit? (본인만) | 해당 없음(읽기) | available/held/total/ledger_revision, entries, own_holds. 제한 계정은 §2.1 임시 계약 | guard SHARE, snapshot 조회 |

### 2.3 R2 실구현과의 연동 경계 (2026-12-24 최종 정리)

R2-E-1a/b/c와 통합 검토(PR #107), 서버 실스택(PR #108)까지의 실제 구현을 기준으로 한다.

- **Identity 체인**: auth UUID → 도메인 계정(`user_account`) → `account_guard` principal
  → `credit_identity_map`(principal→credit_subject_id) → `credit_account`.
  여기서 principal은 도메인 계정 id이며 guard 정렬 키와 같다. primitive 입력의
  참가자·계정은 전부 principal UUID로 받고, credit account 정렬 키(account_id)와
  guard 정렬 키(principal)가 다름을 잠금 순서에서 구분한다(§2.4). journal namespace는
  도메인 계정 단위, 지갑 캐시 purge 키도 도메인 계정 단위로 통일한다.
  환영 지급 dedupe는 계정 생애 1회까지만 보장되며, 탈퇴 후 재가입의 사람 단위
  dedupe는 B5-PD-09(Gate 2 전) 결정에 의존한다.
- **Session·capability**: 지갑 조회 인가는 본인 + `account_state == normal`이다.
  가입 미완료·`formationAllowed == false`·PASS/얼굴 미완료는 매칭 게이트일 뿐
  지갑 조회와 무관하다는 것도 §2.1 보수적 임시 계약의 일부이며 B3/B9 재확인 대상이다. restricted/underage/탈퇴를 전부 `ACCOUNT_RESTRICTED`로
  뭉개지 않고, 클라이언트 문구용 구분 코드를 함께 반환한다. Home gate
  (`registrationComplete && formationAllowed && accountState == "normal"`) 때문에
  제한 계정은 MeView/CreditsView에 도달할 수 없으므로, R3-C의 제한 상태 표시는
  서버 거부에 대한 방어선으로만 두고 gate 밖에 새 진입점을 만들지 않는다.
  제한 계정의 own-hold 가시성은 B5-PD-10 미결정으로, B3/B9·Gate 2 종합에서
  재확인 시점과 소유자를 병합 기준에 연결한다(§7.5).
- **Mutation journal (Owner Decision B)**: 지갑 조회는 읽기이므로 journal에 기록하지
  않고 잔액을 journal namespace에 캐시하지 않는다. 자유 재시도 가능하다.
  미래 R4 예치 승인·START는 mutation이므로 journal이 적용된다: unknown outcome의
  key+HMAC digest는 로그아웃 후에도 계정별로 남고, 자동 재실행 금지, 명시적 재시도는
  동일 key+동일 canonical payload, 확정 거절은 fresh intent만 종료한다.
  승인 payload digest에는 바인딩 튜플(team·condition version·quote·승인 revision)이
  들어가며 원문 payload는 저장하지 않는다. 예치 승인 intent와 START intent는
  별도 journal slot으로 분리하고 Formation 기존 slot과 공유하지 않는다.
  **`balance_wait`는 개별 START 요청의 확정 종료 결과이며, 도메인 대기 상태와
  분리한다**(R4 handoff §3.7). 도메인 대기 상태(COND-04)는 취소·종료·재시작으로
  전이하지만, 요청 scope `(principal, api_action, target_id, idempotency_key)`의
  outcome 기록(payload 해시·결과 snapshot)은 대기 종료와 무관하게 보존한다
  (보존 기간은 RTD-02 미결정, 결정 전 무기한 유지). 같은 key replay는 기록된
  결과를 재생할 뿐 재실행하지 않고 신규 Hold를 만들지 않으며, 잔액 충족 후
  재시작(Q-B 승인 B안)은 새 START intent·새 key로 수행하고 조건·승인·잔액을
  재검증한다. 자동 START·자동 예치는 금지한다. 금지되는 것은 canonical
  `hold_batch` operation/도메인 terminal로 저장해 새 key 재시작까지 막는
  구현이며, 요청 outcome 기록 자체는 필수다(§2.5).
- **계정 전환·로그아웃 캐시**: 지갑 캐시(잔액·내역·own_holds)는 session-generation에
  바인딩하고 로그아웃/계정 전환/세션 철회/제한 전이 시 purge한다. journal은
  의도적으로 남지만 지갑 캐시는 남으면 안 된다. 이전 세대·이전 계정의 in-flight
  응답은 전환 후 화면에 반영되지 않는다.
- **제한 계정과 기존 의무**: 신규 grant/hold/spend와 지갑 조회는 거부하되(§2.1),
  이미 성립한 Hold의 반환·몰수 정산은 시스템 writer가 계속 수행한다.
  제한 계정의 팀 탈퇴·차단으로 팀이 해체될 때 진행 중 entry의 Hold·대기 종료
  트리거는 R4 소유이며, R3 primitive만으로 이 경계가 닫히지 않음을 이관으로 명시한다.

### 2.4 Primitive 계약 부록 (R3-A에서 시그니처 동결)

§2.2 개념 표를 Codex가 임의 확정 없이 구현할 수 있게 다음을 고정한다.
함수 시그니처·반환형·오류 코드는 R3-A PR에서 이 부록대로 동결하고 R3-B는 이를 따른다.

- **입력 식별자**: 전부 principal UUID. credit account는 guard UPDATE 아래
  resolve-or-create한 뒤 canonical key를 도출한다(환영 key의 account_id 순환 해소).
- **Guard 모드**: 모든 writer primitive(grant 포함)는 처음부터 정렬 guard UPDATE를
  잡는다. SHARE→UPDATE upgrade 금지. 지갑 조회만 guard SHARE + 단일 snapshot 쿼리.
- **Replay 우선순위**: canonical operation 층위(primitive)에서는 기존 operation이
  있으면 잔액·cap·제한·승인 revision을 재검증하지 않고 저장된 결과를 반환한다.
  receipt 층위(호출자 클라이언트 진입점)에서는 현재 인가를 먼저 검사해 revoke·제한
  전환 후에는 replay 자체를 거부할 수 있다. 두 층위를 혼동하지 않는다. 정책 교체 후 재시도가 fingerprint
  conflict가 되면 안 된다(V-03). fingerprint conflict는 같은 key에 구조적으로
  다른 입력(참가자·entry·event identity 상이)일 때만 발생한다.
- **Operation 소비 규칙**: `not_enabled`(정책 비활성) grant는 canonical key를
  소비하지 않는다(활성화 후 같은 이벤트 지급 가능). `cap_reached`의 key 소비
  여부와 cap window·정책 변경 후 재생 규칙은 영구 미지급 가능성을 좌우하는
  정책성 결정이라 Q-C 하위 질문으로 올리고, 결정 전까지 cap 분기는 비활성이다.
- **Entry 세대**: `entry_id`는 START 세대마다 새로 발급되며 재사용하지 않는다.
  fingerprint의 승인 맥락 형식은 R3-A 동결 전 확정한다: (현행) team_id와
  참가자 대응이 고정된 승인 revision 2건을 principal 정렬로 포함, 또는
  (제안, R4 handoff §3.3) R4가 canonicalize한 불투명 `context_digest`+
  `context_digest_version`만 포함하고 R3는 해석 없이 동등 비교만 한다.
  제안 채택 시 승인 스키마 변경이 R3 시그니처에 전파되지 않는다.
- **`credit_end_return`**: `round_end` intent 2건을 만들어 같은 트랜잭션에서 동기
  apply한다. RETURN 분개는 Hold별 `settle:{hold_id}` operation에 붙고,
  `end:{entry_id}`는 호출자 도메인 operation이다. Hold 0건(balance_wait 후 종료)은
  무쓰기 성공, 이미 RETURN terminal이면 `already_applied`, FORFEIT terminal이
  섞이면 conflict 오류다.
- **`credit_assign_succession`**: Hold별 expected obligation_revision 맵을 입력받고,
  승계 시 obligation_revision을 bump하고 `current_intent_id`를 clear해 승계 전
  `round_end` intent를 stale로 만든다. 동일 assignment/appointment 재시도는
  `already_applied`를 반환한다(commit-unknown 구분).
- **`credit_settle_intent`**: 입력에 hold_id·obligation_revision·source_type·
  source_id·decision_revision·outcome·actor_kind(caller/system)를 포함한다.
  source와 owner_kind 정합(`round_end`=entry owner만, cancellation/attendance=
  assignment owner만)을 검증한다. 이미 terminal이면 기존 outcome과 함께
  `already_applied`를 반환하고, `blocked`는 정정 reversal의 A 부족처럼
  음수 없이 진행 불가한 경우에만 쓴다. intent 생성과 apply는 별도 함수로 분리한다.
- **`credit_spend_batch`**: generation consumed unique를 담는 저장소를 R3-A schema에
  포함하고 canonical key에 generation을 포함한다. fingerprint를 §2.2 표 수준으로 명시한다.
- **오류 코드**: `INSUFFICIENT_CREDITS`(부족한 쪽은 내부 전용, 클라이언트에는
  "팀 잔액 부족" 수준만 노출), `ACCOUNT_RESTRICTED`, `OPERATION_CONFLICT`,
  `STALE_REVISION`, `INVALID_PARTICIPANTS`(중복·동일 계정), `ACCOUNT_UNDERAGE`,
  `ACCOUNT_WITHDRAWN`(제한 구분 코드, §2.3),
  `AMOUNT_OVERFLOW`를 고정하고, 결과 반환(balance_wait/cap_reached/not_enabled/
  already_applied)과 예외(위 오류)의 구분을 R3-A 동결 산출물인 호출자 receipt 매핑 표로 남긴다.
  spend 부족이 예외이고 hold 부족이 결과인 비대칭은, spend는 동의된 quote의 확정 차감이라
  거절이 종결이고 hold는 대기 전이가 있기 때문이다.
  batch 한쪽이 제한 계정이면 상대에게 제한 사실을 노출하지 않는 generic 거절로 매핑한다.
- **R3-A schema 세부**: CreditAccount state와 `account_state` 대응, drift 시 쓰기
  중단 상태와 복구 writer 범위, policy version 단위(event_kind별 행), 승인 버전
  중복 방지 partial unique, cap bucket window(timezone은 Q-C 결정 전 비활성),
  Hold의 entry/team/participant 참조의 opaque 여부와 orphan 검증 대상(entry 포함)을
  R3-A PR에서 명시한다. disabled 정책 seed의 행 구성(event_kind 목록)과
  upgrade seed fixture 기준 상태(착수 시점 직전 migration 시점의 formation 데이터)도 함께 고정한다.
- **지갑 DTO**: `available/held/total`(decimal string), `ledger_revision`(정수),
  `entries[]`(entry id, entry_kind enum, Available/Held delta 각각, created_at UTC,
  상대·팀 참조와 예치 사유는 비노출), `own_holds[]`(hold id, 금액, 상태, 생성 시각),
  opaque cursor + limit 기본값·상한 + `has_more`. 잔액과 첫 페이지는 같은
  snapshot이며 cursor는 watermark를 고정해 페이지 중 삽입에도 중복·누락이 없다.
  미래 entry_kind는 클라이언트가 중립 라벨로 표시하고 오류로 처리하지 않는다.
  CREDIT-01은 PROPOSED·B4 FREEZE_PENDING이라 DTO 변경 가능성을 이관으로 표시한다.

### 2.5 R4 Matching 결합 경계 (transaction·lock·Hold 수명)

- **R4 TX 템플릿**: session → advisory(primitive별 단일: hold는 inviter, spend는 pair, 그 외 없음) → 정렬 guard UPDATE → 승인·도메인 행
  재조회·FOR UPDATE → credit account(account_id 정렬) → Hold(hold_id 정렬) →
  intent/settlement/usage → operation/receipt → outbox enqueue.
  호출자가 entry 행을 먼저 잠그고 primitive가 guard를 나중에 잡는 순서는 금지한다.
  승인 행은 primitive 호출부터 commit까지 FOR UPDATE로 보유해 철회 race를 닫는다.
  알림 inbox 투영은 도메인 TX에서 하지 않고 outbox enqueue만 하며 투영은 worker가 한다.
  settlement worker의 claim과 apply는 별도 트랜잭션으로 분리한다(intent→hold 순서 역전 방지).
- **ASSIGN vs END 배타성**: Hold CAS만으로 부족하다. entry 상태 전이(assigned/ended)를
  같은 TX에서 CAS하고, 일정 예약 exclusion 위반 시 ASSIGN 전체 rollback 후
  obligation_revision이 변하지 않아 다른 후보로 재시도 가능해야 한다.
- **Hold 수명**: `HELD(entry owner)` → 승계 → `HELD(assignment owner)` →
  `RETURNED` | `FORFEITED`(terminal, 최초 1개). intent pending/blocked는 Hold 상태가
  아니라 intent 상태다. 승계 후 END 반환은 거부하고 취소/참석 intent만 허용한다.
- **`balance_wait` 계약 (Q-B 승인 B안)**: 원장 무쓰기 결과이며 부족한 쪽 식별은
  내부 전용이다. 도메인 대기 상태는 COND-04가 소유하고, 개별 START 요청의
  outcome 기록은 요청 scope로 별도 보존한다(위 §2.3, R4 handoff §3.7).
  canonical operation은 소비하지 않는다. 같은 key replay는 기록된 결과를
  재생하고, 잔액 충족 후
  재시작은 명시적 행동으로만 하며 새 intent·새 key로 조건·승인·잔액을
  재검증한다. 자동 START·자동 예치는 금지한다. 유효 일정 슬롯 소진 시 자동
  종료·알림(Q-B-S2)과 양쪽 취소권을 적용하고, 취소 시 기존 승인을 무효화해
  재승인이 필요하다(Q-B-S1). 알림 공개 필드·접근 인가는 세부 미결정이다.
  대기 중 팀 해체·차단·조건 변경 시 대기 종료는 Q-B-S4 승인 완료이며 전이는 R4가 소유하고, 승인 철회·제한 전환 시 대기 종료 전이는 별도 확정 대상이며,
  제한 계정은 대기가 아니라 generic 거절로 처리한다.
- **승인 바인딩 (Q-A 승인 C안)**: START 이전 예치 승인은
  `(team_id, condition_version_id, quote_id)`에 바인딩하고 양쪽 팀원의 명시적
  승인이 필요하다. 바인딩 대상이 변경되면 기존 승인은 자동 무효화되며, START
  이전 승인 철회를 허용한다. START 트랜잭션에서 승인 유효성(양쪽 승인 존재·
  바인딩 튜플 일치)을 재검증한다. primitive 입력 계약의 승인 snapshot은 이
  튜플(team, applied condition version, quote(amount·policy version))과 같다.
  승인은 잔액을 예약하지 않으며 START 시점에 잔액을 재확인한다. 해체·차단·
  제한 시 미사용 승인을 무효화하고 기존 정산 의무를 유지한다(Q-A-S1).
  철회 시 즉시 Inbox 알림을 보내고 쿨다운은 없다(Q-A-S2). 자격 상실 처분과
  알림 공개 필드·접근 인가는 잔여 미결정이다(§5.2).

## 3. Code Reuse Inventory

근거는 최초 baseline `54a3ade` 트리이며, R3 착수 시점 최신 main(`4179d0a` 이후)에서 재검증한다. 특히 Swift 행은 R2-E 병합 후 파일 상태를 다시 확인한다. foundation에 크레딧 원장 코드는 없으므로
원장 객체는 전부 `NEW`이고, 재사용 대상은 계정·멱등·잠금·아웃박스 프리미티브다.

| 요소 | 실제 근거 | 분류 | R3 사용 방식 |
|---|---|---|---|
| account guard·epoch·revoke | `infrastructure/foundation/supabase/migrations/202612200001_foundation.sql` `reel_private.account_guard` | `REUSE` | 모든 크레딧 writer의 직렬화 뿌리. identity map이 principal을 참조 |
| 도메인 계정·상태 | `.002` `reel_private.user_account/auth_identity/revoked_session`, `actor()/live_subject()/lock_actor()` | `REUSE` | auth UUID와 도메인 계정 분리 유지 |
| capability resolver | `.004` `reel_private.account_capability()` 최신본, `require_capability()` | `EXTEND` | 크레딧 게이트는 별도 `credit_require_*`로 추가. `matchingEligible` 검사는 R4 START가 수행하고 원장은 재검사하지 않는다 |
| restricted 안전 capability | `.015` `formation_require_safety()`, `public.safety_team_targets()` | `EXCLUDE` | 안전 표면 전용. 크레딧 조회·예치 게이트로 쓰지 않는다(§2.1) |
| 정렬 guard lock | `.007` `formation_lock_guards(uuid[], exclusive)`, `formation_advisory_inviter()`, `.013` `safety_pair_advisories(a,b)` | `REUSE` | 이름과 달리 범용. 팀 writer와 직렬화하려면 inviter advisory를, 양 계정 전이는 pair advisory를 같은 순서로 잡는다 |
| canonical lock order | `.013`/`.015` 헤더 계약, B5 `transaction-concurrency.md` G→L | `REUSE` | session→advisory→정렬 guard→capability/관계→도메인 행→credit account(account_id 정렬)→Hold(hold_id 정렬)→intent/settlement/usage→operation/receipt→outbox enqueue(inbox 투영은 worker, §2.5). lock upgrade 금지, 잠금 후 재조회 |
| receipt·idempotency | `.001` `reel_private.receipt`, `receipt_lookup()/receipt_store()` advisory 직렬화·해시 충돌 422 | `REUSE` | 클라이언트 진입점(R4 COND-04 등)이 소유. 내부 primitive는 canonical operation으로 dedupe. TTL 없음 현행 유지 |
| foundation operation | `.001` `reel_private.operation(action,target_id,operation_id)`, `.007` `formation_operation_record()` | `REFERENCE_ONLY` | fingerprint·결과·정책 버전이 없어 B5 CreditOperation을 대체하지 못한다. 크레딧은 `credit_operation` 신설, 이중 기록 금지 |
| outbox·lease·fencing·retry | `.001`+`.005`+`.006` `reel_private.outbox`, `outbox_enqueue/claim/reauthorize/commit_local/commit_with_policy/ack`, `local-worker.ts` LocalWorkerPort | `REUSE` (알림) / `EXTEND` (intent) | 크레딧 알림 이벤트는 호출자 트랜잭션에서 enqueue. SettlementIntent 큐는 recipient 개념이 달라 같은 lease/fence 패턴으로 별도 claim 컬럼을 둔다. `outbox_reauthorize`의 profileAllowed 조건 때문에 제한 계정 알림은 종결됨을 R4/R6에서 결정 |
| inbox 투영 | `.006` `local_inbox`, destination_kind check `('invitation','invitation_batch','team')`, `.007` `formation_notify()` | `EXTEND` | 크레딧 알림을 inbox에 넣으려면 destination_kind와 관계 재검증 분기 확장 필요. R3 범위 밖(R4/R6) |
| rate limit | `.007` `formation_rate_config/bucket/consume()` | `EXTEND` | 필요 시 credit scope 행 추가. 수치는 local 기술 bound이며 정책 아님 |
| grants/RLS 관례 | `.001` reel_private revoke all, RLS enable+정책 없음, public RPC만 security definer+authenticated grant | `REUSE` | 크레딧 테이블·내부 함수는 client/service_role 직접 실행 금지. 지갑 조회 RPC만 공개 |
| 불변성 트리거 선례 | `.011`/`.012` team_condition immutable·deferred consistency trigger | `REFERENCE_ONLY` | append-only UPDATE/DELETE 차단, hold-entry 정합 deferred trigger 설계 선례 |
| seed·fixture | `supabase/config.toml` seed 비활성, migration 내장 config seed 관례, 테스트별 `makeAccount()` 복제 | `EXTEND` | 정책 version은 draft/disabled seed만. 승인 수치 seed 금지. 크레딧 fixture 헬퍼 신설 |
| DB/HTTP 테스트 하니스 | `infrastructure/foundation/local.sh` test/upgrade-*, `tests/*-db.mjs` 다중 연결 lock barrier, `tests/*-http.mjs` | `REUSE` | `tests/credit-db.mjs`·`credit-http.mjs` 추가, local.sh test에 순서 근거 주석과 함께 삽입. upgrade 케이스 추가(§8) |
| SwiftUI 크레딧 화면 | `ios/Reel/Home/MeView.swift` CreditsView, `ios/Reel/OnboardingHost.swift` AppStore 로컬 credits/creditLog/hold·release, `ios/Reel/Match/MeetService.swift` CreditEntry·MeetPlan | `REUSE` (화면) / `REFERENCE_ONLY` (로컬 상태) | 화면 구조는 OD-17 정본으로 유지하고 데이터 소스만 서버 DTO로 교체(R3-C). 로컬 welcome(100은 DEBUG/DEMO 전용, 출시 빌드 0)/deposit 상수는 정책 근거가 아니다 |
| Swift API client | `ios/Reel/Networking/FoundationAPIClient.swift` envelope·재시도 계약, `FoundationOnboardingAPI.swift` read/mutate 패턴 | `REUSE` | `FoundationCreditAPI` 신설. decimal string→Int64 변환, unknown 결과 시 원 key 유지 |
| 레거시 크레딧 원장 | `infrastructure/supabase/migrations/202612090080_*` `friend_points`, `202612150136_*` `v15_credit_policy/record`, `202612150137_*` `v15_escrow` | `REFERENCE_ONLY` | dedupe 키·정책표·상태명 참고만. 전역 `lock_state()` 직렬화와 혼합 wrapper는 이식 금지 |
| 레거시 결제 | `v12_payments`, `pilot_payment_*` RPC, `infrastructure/supabase/functions/pilot-payments/`, cron `dongne-pilot-payments`, Expo `lib/pilot-payment.ts` | `EXCLUDE` | 신규 원장에 포함 금지(D-08, RM-29~32). PASS 공유 자산과 분리해 보호(§4) |
| 크레딧 테이블·primitive·지갑 RPC | 없음 (foundation grep 크레딧 객체 0건) | `NEW` | R3-A schema, R3-B §2.2 primitive와 `public.credit_wallet` |
| Swift 크레딧 DTO·client | 없음. CreditEntry는 Codable 아닌 로컬 타입 | `NEW` | R3-C `FoundationCreditAPI`, decimal string→Int64 |
| Expo 지갑 UI | `frontend/src/features/friend-groups/PointWallet.tsx`, `/friend-points` | `REFERENCE_ONLY` | reason 라벨·표시 참고만. 웹 표면은 R7 |

## 4. R-04/GAP-027 독립 폐쇄 검증 계획

현재 상태: **OPEN / PENDING_DEPENDENCY.** A11 그래프(객체 10,454·간선 22,311)에서
`table:app_private.v12_payments`가 유지 폐쇄 K 안에 MODIFY로 남아 있고 유지 객체
incoming이 10건이다([phase2a/dependency-closure/baseline-exclude.json](phase2a/dependency-closure/baseline-exclude.json)
`exclude_after_decoupling`). B5 목표 그래프([phase2b/credit-ledger/closure-target.json](phase2b/credit-ledger/closure-target.json))의
유지→현금 경로 0은 hypothetical allowlist의 기계 확인일 뿐 실제 폐쇄 증거가 아니다.
절단 경로는 CL-01~CL-11([phase2b/credit-ledger/independent-closure.md](phase2b/credit-ledger/independent-closure.md))을 따른다.

보호 대상(PASS 공유, 삭제·차단 금지): `PORTONE_API_SECRET`, `PORTONE_STORE_ID`,
`PORTONE_IDENTITY_CHANNEL_KEY`, `DONGNE_PILOT_WEB_ORIGIN`, Edge `pilot-verification` 전체,
`loadPortOne`·`@portone/react-native-sdk`, `pilot_identity`·`v12_identity_attempts`·
`identity_verifications`·`verified_contact_phones`·`v12_settings` identity flag,
`PassNative`/`PilotSignup`/`pass-attempt` 복귀 경로, shared http/monitoring,
auth/storage/RLS/realtime, iamport CSP 호스트(필요 여부 UNKNOWN이라 실여정 검증 전 보호). 제외 후보는 결제 전용 env/Vault, `pilot-payments` Edge,
`dongne-pilot-payments` cron, `pilot_payment_*` RPC, `v12_payment_maintenance/admit_payment`,
현금 UI·checkout CSP다. 운영 상태는 UNKNOWN이며 이 문서로 확정하지 않는다.

| 검증 | 방법 | R3에서 확보 | 이후 종합 |
|---|---|---|---|
| Clean install | 격리 foundation reset 후 `.001`~최신 적용, 크레딧 객체 인벤토리 대조 | R3-A/D: 현금 테이블·RPC·Edge·cron·secret 부재를 catalog 조회로 증명 | B8 최종 인벤토리(R7), Gate 2 판정 입력 |
| Forward upgrade | 직전 버전 seed(활성 팀·승인 조건·제한 계정) 후 migration up, 기존 행 보존 확인 | R3-A/D: `local.sh upgrade-r3` 케이스. PR #109 이후 formation upgrade 6종은 CI chain에서 실행되며, `upgrade-r3`는 별도 명령 + Owner workflow step 적용으로 CI에 편입한다(§9) | R7 회귀 종합 |
| DB reference | `pg_depend`·`pg_trigger`·`pg_proc` 본문·RLS/grant 스캔으로 크레딧 객체→현금 객체 간선 0 확인 | R3-D: 정적 스캔 테스트로 고정, UNKNOWN 간선은 별도 보고 | B8 그래프 재생성, 10 incoming 절단 diff |
| Runtime call/import | grant/hold/return/forfeit/wallet 여정을 현금 객체 없는 격리 DB에서 실행, 네트워크·Edge 호출 0 확인 | R3-D: V-16/V-17의 원장 부분. PASS 실여정은 포함하지 않음 | R4 예치 결합·R6 정산·R7 전 여정, PASS 회귀는 R8/R9 |
| 실행 의존성 | seed/demo 분리, 합성 fixture만 사용, 운영 mock 0. 운영 secret·webhook 등록 상태는 로컬에서 확인 불가라 UNKNOWN으로 보고(값 노출 금지) | R3-A: disabled 정책 seed와 fixture 정책 분리 | DEP-G1-02 운영 UNKNOWN 조회(C1 전), 구 환경 종료는 별도 승인 |
| 증거 종합 | 위 증거를 B5/B8/C4 요구와 대조 | R3는 증거 축적까지. **폐쇄 선언 금지** | R7 종합 → Gate 2(2B-10) 판정. 미폐쇄 시 관련 R8 크레딧 활성화 차단 |

CL 경로별 wave: CL-01/02/03/04/05/06(원장·plan·wrapper·환불 트리거·체크인·지갑 조회)은
R3-D 정적 스캔과 R4/R6 여정에서, CL-07(cron)은 R6 정산 worker에서, CL-08(클라이언트·Edge)은
R3-C/R7에서, CL-09(env/Vault)는 DEP-G1-02 운영 조회에서, CL-10(seed)은 R3-A에서,
CL-11(PASS 공유)은 R8/R9 PASS 회귀에서 각각 증거를 만든다.

주의: foundation은 이미 레거시 `infrastructure/supabase`와 분리된 격리 baseline이라
크레딧 코드가 현금 객체를 참조하지 않는 것은 구조적으로 확인 가능하다. 그러나 그것만으로
R-04가 닫히지 않는다. 레거시 repo 삭제(RM-29~32)는 R10, 구 환경 결제·환불 종료 확인은
DEP-G1-02로 별도다.

## 5. BLOCKING_NOW Owner Decisions

**없음 (R3 primitive 범위 한정).** Q-A/Q-B 승인(2026-12-24)으로 PD-Q12-1~4의
핵심 정책은 해소됐으나, PD-Q12-7(Q-C)의 5-1 `SLICE_BLOCKER` 지위와
B5-PD-02의 `OWNER_ACTION`은 유지되며 해소된 것이 아니다.
아래 검토 대상 전부를 기준으로 판정했다. "결정되지 않으면 schema·transaction·
invariant가 달라지는가"가 기준이며, 수치·문구·활성화 시점은 해당하지 않는다.

| 검토 대상 | 판정 | 근거 |
|---|---|---|
| 크레딧 단위·정수 저장 계약 | 결정됨 | BL-01, RTD-04. bigint·decimal string·Int64(§2.1) |
| 초기 지급·지급 source·운영자 조정 | `DEFERRED_SAFE` | grant primitive는 event_kind/event_id generic, 정책 비활성으로 착수 가능. 임의 mint 금지·correction 비활성은 §2.1 고정. 활성화 결정은 §5.2 Q-C |
| 예치 금액·금액 결정 주체 | `DEFERRED_SAFE` | 금액은 policy version snapshot. schema는 amount>0 generic. 수치 결정은 §5.2 Q-C |
| 예치 승인 유효기간·철회 | 승인됨 (Q-A C안) | 튜플 바인딩·자동 무효화·START 전 철회·START 재검증 확정. 승인 기록은 R4 writer 소유, 하위 질문 잔여(§5.2 Q-A) |
| 잔액 부족 대기·재시작 의미 | 승인됨 (Q-B B안) | 명시적 재시작·자동 START 금지·새 key 재검증·일정 경과 자동 종료와 양쪽 취소권 확정. 대기 상태는 R4 COND-04 소유, 하위 세부 잔여(§5.2 Q-B) |
| 음수 잔액·중복 지급·예치 상한 | 결정됨 | BL-01/03/04. 음수 금지, canonical dedupe, 라운드별 unique |
| 취소 기한·부분 참석·재약속·예약 범위 | `DEFERRED` (Q-D) | 취소 기한은 R5/R6 약속 정책 설계 시 확정. PD-Q12-5/6, B5-PD-03/04/05/08 실정책 미결정, 판정 writer는 R6 소유. 전액 정산·배타성 invariant 유지 |
| B3/B6/B9/B8 공통 기반 | `PENDING_DEPENDENCY` | grant·worker 인증·tombstone·baseline 최종화는 Gate 2 전 GLOBAL_BLOCKER. R3는 현행 foundation 계약 안에서 구현하고 공식 완료를 주장하지 않는다 |
| 원장·정산 의무 보존 범위 | `DEFERRED_SAFE` | opaque subject·RESTRICT FK·purge 미구현으로 어떤 보존 기간 결정과도 양립. 기간·범위는 B5-PD-09(B9/법적 검토, Gate 2 전) |

### 5.2 활성화 전 결정 (Q-A/Q-B 승인, Q-C PENDING, Q-D DEFERRED)

2026-12-24 Owner Decision: **Q-A는 C안, Q-B는 B안이 승인**됐고 **Q-C는
`PENDING`, Q-D는 R5/R6로 `DEFERRED`**다. 승인 범위를 임의로 확대하지 않으며,
각 Q 하위 질문 중 승인 문구에 없는 항목은 잔여 미결정으로 남긴다. Q-C가
미확정인 동안 disabled seed와 활성화 차단을 유지하므로 잔액은 0에서 늘지 않고
R4 매칭 시작은 실사용 불가하다(§9). 즉 Q-A/Q-B 승인은 R4 승인·대기 계약을
확정할 뿐 활성화 자체를 승인하지 않는다. B5-PD-01/02의 "Phase 4 전" 표기는
R2 진행으로 이미 지난 시점이라, 실질 기준은 Q-C 결정 시점(R4 결합·5-1 완료 전)이다.
기한이 지났다는 이유로 해소된 것으로 읽지 않는다.

| Q | 결정 필요 이유 | 선택지 A/B/C(/D) | 승인 결과 / 추천안 | 선택에 따른 구현 영향 | 근거 |
|---|---|---|---|---|---|
| Q-A 예치 승인 수명·철회·무효화 | COND-07 승인 기록 schema와 START 자격 판정이 달라진다 | A 무기한·철회 가능·내용 변경 시 무효 / B 고정 만료(예 7일)·철회 가능 / C START 이전 튜플(team·condition version·quote) 바인딩·철회 가능·튜플 변경 시 자동 무효 | **APPROVED: C안 (2026-12-24).** `(team_id, condition_version_id, quote_id)` 바인딩, 양쪽 명시 승인, 바인딩 변경 시 자동 무효화, START 전 철회 허용, START 트랜잭션 재검증 | R4 승인 테이블·상태 전이. 원장 primitive 영향 없음 | PD-Q12-1/2, QV03 |
| Q-B 잔액 대기 해소 | 대기 상태 전이와 알림 종류가 달라진다 | A 충족 시 자동 시작 / B 명시적 재시작(어느 팀원이든) / C 자동 시작+사전 알림+취소 창. 만료는 별도 하위 선택: (i) 만료 없음+양쪽 취소권 (ii) 조건 일정 경과 시 자동 종료 (iii) 고정 TTL | **APPROVED: B안 (2026-12-24).** 명시적 재시작, 자동 START·자동 예치 금지, 새 idempotency key로 조건·승인·잔액 재검증, 조건 일정 경과 시 자동 종료와 양쪽 취소권 | R4 COND-04 전이·알림. 원장은 `balance_wait` 반환으로 동일 | PD-Q12-3/4, Q12 |
| Q-C 예치·환영 수치와 지급 시점 | 정책 version seed와 grant source event가 달라진다 | A AS-IS 수치를 항목 열거해 채택 / B 수치 조정 / C 비활성 유지 후 파일럿 결정. 지급 시점은 가입 완료 vs 최초 활성 팀 형성 | **PENDING.** 추천안은 미승인 제안으로 유지한다: A를 파일럿 초기값으로 검토하되 채택 항목을 열거해 한정(환영·예치·참석 보상 등), 지급은 최초 활성 팀 형성 시 양쪽·계정 생애 1회. 참석 보상과 예치금 반환은 별개 operation으로 구분한다(§2.1) | policy version 행과 grant 호출 지점(R2/R4)만 변경. 원장 schema 영향 없음 | PD-Q12-7, B5-PD-01/02, OD-04, `v15_credit_policy` |
| Q-D 매칭 후 취소 기한·부분 정산 | settlement intent 판정 규칙이 달라진다 | A 약속 시각 기준 단일 기한·전액 반환/몰수 / B 배정 후 경과 시간 기준 / C 단계별 부분 반환 / D A 원칙 + B 상한 결합(먼저 도래하는 쪽) | **DEFERRED (R5/R6 약속 정책 설계 시 확정).** D 추천안은 미승인 제안으로만 유지한다. 전액 정산·정산 배타성 invariant를 유지하고 미승인 취소 정산 writer는 비활성이다 | R6 판정 writer만 변경. R3 settle primitive 영향 없음. 취소 상태 전이의 자리(상태명·intent source)는 R4/R5 설계 시 비활성 분기로 고정 | PD-Q12-5/6, B5-PD-03/04/07 |

각 Q의 사용자 영향·기술 영향·현재 상태와 잔여 하위 질문은 다음과 같다. 잔여
하위 질문은 R4 계약 확정 전까지 확정해야 하며, 확정 전까지 해당 분기는 비활성이다.

- **Q-A** (**APPROVED C안, 2026-12-24.** PD-Q12-1/2 핵심 해소. R4 EscrowApproval 스키마·COND-07 계약은 이 승인대로 확정한다).
  사용자 영향: C는 승인 내용과 실행 내용이 항상 일치하지만 조건을 조금만 고쳐도
  재승인이 필요하다. B는 최근 동의를 보장하나 재승인 알림 피로가 있다.
  기술 영향: C는 타이머가 없고 hold_batch fingerprint와 같은 튜플을 쓴다.
  잔여 하위 질문: 철회 세부(상대 승인 전/후 구분, 잔액 대기 중 철회 처리. START 전 철회 허용 자체는 승인됨),
  자격 상실 시 승인 처분. 철회 즉시 Inbox 알림·쿨다운 없음(Q-A-S2)과
  팀 해체·차단·제한 시 미사용 승인 무효화·기존 정산 의무 유지(Q-A-S1)는
  2026-12-24 승인 완료이며, 알림 공개 필드·접근 인가는 세부 미결정이다.
  승인이 잔액을 예약하지 않는다는 사실(§2.5, Hold 미생성)의 화면 고지 문구·표시
  방식(최대 4팀 동시 승인 시 총 승인액이 잔액을 넘을 수 있음), 조건 일정이
  전부 과거가 된 승인의 표시.
  승인 후 상태: 승인 writer·START 자격 판정은 R4에서 이 계약대로 구현할 수
  있으나, Q-C 미확정으로 quote 금액·잔액이 비활성이라 매칭 시작 실사용은
  여전히 불가하다. 원장 primitive는 fixture 승인 revision으로 테스트 가능하다.
- **Q-B** (**APPROVED B안, 2026-12-24.** PD-Q12-3/4 핵심 해소. R4 COND-04 전이·알림 계약은 이 승인대로 확정한다).
  사용자 영향: B는 실행 시점 의사를 재확인하지만 아무도 누르지 않으면 무기한
  대기할 수 있어 일정 경과 자동 종료를 함께 승인했다. 자동 실행은 낡은 조건 실행 위험이 있어 금지한다.
  기술 영향: A는 grant posting마다 대기 재평가와 복수 대기 팀 간 공정성 문제가 있고,
  B는 전이가 단순하며 재시작은 새 START intent·새 key다(§2.3).
  잔여 하위 질문: 부족 주체 비공개 원칙(§2.4·§2.5 기존 계약)의 화면 문구·표시 세부,
  현금 충전이 없어 충족 경로가 grant뿐이므로 Q-C 획득 경로와 묶어 해소 불가능한
  대기의 안내·종료 경로, 제한 전환 시 generic 거절(§2.5)과 대기 종료 전이 세부.
  대기 취소 시 승인 무효화·재승인(Q-B-S1), 유효 일정 슬롯 소진 시 자동 종료·
  알림(Q-B-S2), 대기 중 해체·차단·조건 변경 시 대기 종료(Q-B-S4)는
  2026-12-24 승인 완료이며, 알림 공개 필드·접근 인가는 세부 미결정이다.
  승인 후 상태: 대기 상태와 명시적 재시작 전이는 R4에서 구현할 수 있으나,
  Q-C 미확정으로 잔액 충족 경로(grant)가 비활성이라 대기 해소 실사용은
  활성화 전까지 불가하다. 자동 START·자동 예치는 어떤 경우에도 금지한다.
- **Q-C** (**PENDING.** 결정 시점: PD-Q12-7 기준 Phase 5 전, 즉 R4 예치 결합·5-1 완료 전).
  사용자 영향: 수치 규모감이 예치 억제력과 획득 속도를 정한다.
  기술 영향: policy version seed와 grant 호출 지점만 바뀐다.
  결정 전 수치 정합성 확인: 환영 100 = 예치 20×5회분, 최대 4팀 동시 예치 시
  80이 묶인다. 참석 보상 30 > 예치 20이고 정상 참석 시 전액 반환되므로 만남당
  순증이 생겨, 지출처가 재탐색·몰수뿐이면 잔액이 단조 증가한다. 일일 cap 수치와
  cap timezone(Asia/Seoul 추정), 정책 변경 시점·사전 고지도 같은 결정에 포함한다.
  하위 질문: "활성 팀"의 정의(형성 완료/조건 승인/양쪽 PASS·얼굴)와 지급 자격에
  PASS를 요구할지(pre-PASS 팀 형성 허용 상태에서 가짜 계정 farming 방지),
  재가입 dedupe(B5-PD-09 전까지 계정 생애 1회만 보장), 활성화 전 기존 팀
  형성자에 대한 소급 지급, 트리거 시점 제한 계정의 지급 유예/소멸.
  미결정 시: disabled policy seed 유지, grant `not_enabled`, 잔액 0이라 START는
  상시 `balance_wait`다. R3-C 지갑 화면은 수치 없이 표시 가능하다.
- **Q-D** (**DEFERRED.** 구체적 기한은 R5/R6 약속 정책 설계 시 확정한다.
  PD-Q12-5/6, 6-4/6-5 `SLICE_BLOCKER`이며 R3·R4 착수는 막지 않는다).
  사용자 영향: 기한 기준이 상대 피해(대체 일정 확보)와 연동되는지가 핵심이다.
  기술 영향: R6 판정 writer만 바뀌고 settle primitive는 outcome 입력으로 수용한다.
  하위 질문: 취소 주체와 파급 범위(4인 중 1인의 취소가 약속 전체를 종료시키는지,
  취소자만 몰수하고 나머지는 반환받는지, 무고한 상대 팀 보상·우선 재매칭),
  기한 후 취소와 노쇼의 구분(둘 다 전액 몰수면 늦게라도 알릴 유인이 없음),
  부분 참석(PD-Q12-6), 무료 취소 남용 방지(횟수 제한·쿨다운),
  취소 시 Group·채팅·일정 예약·재매칭 경계, 차단·안전 사유 이탈은 취소 정책과
  분리해 미결정 상태에서도 막지 않음, 기한 경계 timezone과 판정 revision 고정.
  미결정 시: 자발적 취소 정산 writer 비활성, Hold는 참석 정산까지 HELD로 남는다.
  취소 방법이 없다는 UX 공백과 안전 이탈 시 Hold 처분을 명시해야 한다.

**비활성 상태의 사용자 표면**: Q-A/Q-B 계약은 확정됐으나 Q-C 미확정으로
활성화가 차단된 동안 보이는 화면의 원칙만 고정하고 문구·표시는 Owner 검토 대상이다. 지갑은 0/0·빈 내역
empty 상태(정책 비활성과 활동 후 잔액 0을 구분), START는 비활성 또는 거절
문구로 표시해 버그로 읽히지 않게 하고, 취소 버튼은 Q-D 확정·writer 활성화
전까지 노출하지 않는다.

## 6. Deferred/Technical/Future Decisions

### DEFERRED_SAFE (원장 구조를 안전하게 구현 가능)

- 수치 전반(Q-C `PENDING`): 예치·환영·재탐색·보상 금액, 일일 상한 수치와 cap timezone 확정(B5-PD-01, PD-Q12-7).
  policy version으로 분리하고 승인 전 비활성. 참석 보상과 예치금 반환은 구분한다(§2.1).
- 배정 후 취소 기한(Q-D `DEFERRED`): R5/R6 약속 정책 설계 시 확정. 전액 정산·
  정산 배타성 invariant와 취소 정산 writer 비활성을 유지한다.
- 몰수금 귀속(소각/pool/분배, B5-PD-07): attribution pending 비지출 기록으로 수용.
  분배 채택 시 승인 operation 추가.
- 이의·정정 권한·시한·횟수(B5-PD-06, OPS-06): correction writer 비활성으로 수용.
- 보존 기간·필수 보존 범위·재가입 dedupe·잔여 크레딧 처리(B5-PD-09, PSD-11):
  purge 미구현·opaque subject로 수용. B9/법적 검토 후 Gate 2 전 확정.
- receipt TTL·만료 키 tombstone(B5-PD-10): RTD-02가 GLOBAL_BLOCKER로 명시한 항목이다.
  R3는 현행 무기한 receipt를 유지해 착수할 수 있으나, TTL 확정 없이는 B4 동결·Gate 2를
  통과할 수 없다. canonical operation dedupe는 TTL과 독립.
- 레거시 보조면 채택 여부(B5-PD-11, OD-06/12): 신규 baseline에 자동 이식 금지로 수용.

### TECHNICAL (Codex가 기존 아키텍처 근거로 결정)

- 테이블·함수 명명(`reel_private.credit_*`), 인덱스, deferred trigger vs writer 검증 분담.
  단, 직접 SQL 우회로 invariant 위반 상태가 commit되면 안 된다(§8).
- projection drift 대조 방식: 원장 SUM 재계산과 비교, drift 시 해당 계정 쓰기 중단·재생 복구.
  자동 조정 분개 금지(B5 architecture).
- SettlementIntent claim 컬럼(fence/lease/attempts) 형태와 로컬 worker 어댑터 구조.
  foundation outbox 패턴을 따르되 recipient 개념을 끌어오지 않는다.
- canonical 문자열 구성: typed 필드 compact JSON, 민감값·GPS·토큰·시도 시각 제외(RTD-02).
- 지갑 조회 페이지네이션 cursor·watermark 표현(CREDIT-01 계약 범위 내).

### FUTURE_WAVE

- R4: EscrowApproval 기록·COND-04/07 writer, 잔액 대기 상태, START/ASSIGN/END 도메인 트랜잭션,
  재탐색 quote·차감 결합(CREDIT-05, 5-5), 크레딧 알림 inbox 확장.
- R5: Group/Appointment 테이블과 Hold 승계 참조 FK 연결, 차단 시 기존 Group·예치 영향.
- R6: 참석 판정·취소 기한·부분 참석·이의 정산 writer, 지갑 화면 완성(6-8),
  계정 삭제·보존 연쇄.
- R7: 전 여정 E2E와 B3~B9 증거 종합, B8 최종 baseline 인벤토리.
- R8: 실제 공급자. 크레딧은 공급자가 없으며 PASS PortOne 연동과 분리 유지.
  R-04 미폐쇄 시 크레딧 활성화 차단.

## 7. 구현 Task 분할·담당·병렬 경계

공식 Task ID를 보존한다: R3-A=2C-04 골격, R3-B=5-1·5-5·6-4의 원장 primitive 부분,
R3-C=C-41/CREDIT-01 클라이언트 연동(지갑 완성 6-8은 R6), R3-D=검증·독립성 증거.
제안 분할을 그대로 채택하되, R3-C는 매칭 흐름 예치 UI(R4)를 포함하지 않는 것으로 범위를 좁혔다.
각 Slice는 독립 PR로 검토·병합 가능해야 하고, 병합은 Owner가 한다.

### R3-A 원장 schema·DB invariant·projection (2C-04)

- Objective: 계정·분개·operation·Hold·intent·settlement·policy version 테이블과
  DB invariant를 만들고, 액션 미구현 상태를 명시한다.
- Dependencies: R2 `LOCAL_COMPLETE` 후 최신 main. B5 schema 후보와 §2.1 계약.
- Files/Ownership: `infrastructure/foundation/supabase/migrations/<next>_credit_ledger.sql`,
  `infrastructure/foundation/tests/credit-db.mjs`(schema 부분), `local.sh` upgrade 케이스,
  `infrastructure/foundation/CREDIT_LEDGER_HANDOFF.md` 신설, README 갱신. Codex 소유.
- Existing primitives: account_guard, grants/RLS 관례, 정렬 guard lock, 불변성 트리거 선례.
- Implementation scope: `credit_account/credit_identity_map/credit_operation/ledger_entry/
  escrow_hold/settlement_intent/settlement/credit_policy_version/policy_usage`와
  CHECK·UNIQUE·partial unique·FK RESTRICT, append-only 차단, projection 동기 유지 구조,
  disabled 정책 seed. identity map은 principal→credit_subject_id 매핑이며 원장 FK는
  subject/account만 참조한다(auth/profile cascade 없음). 삭제 시 map은 B9 결정 전까지
  tombstone으로 보존하고 purge하지 않는다. Hold의 assignment/appointment 참조는
  R4/R5 테이블이 없어 opaque UUID로 두되 obligation_revision CAS를 포함하고,
  FK 연결 시 orphan 0 검증 쿼리를 먼저 통과해야 한다(B5 FK RESTRICT invariant의 단계적 적용).
- Out of scope: grant/hold/settle writer, 공개 RPC, 수치 seed, purge, 레거시 데이터 이관.
- Acceptance criteria: 중복 분개 0, 잔액=분개 합, A/H 음수·zero vector·overflow 거부,
  직접 DML 우회 거부, clean install과 forward upgrade 통과. R3-A 단독으로 2C-04
  완료를 주장하지 않는다. 공식 2C-04 인수 subset(V-01/02/03/10/13/15/16/18/20) 중
  액션 의존 항목은 R3-B 증거와 종합해 판정한다.
- Required tests: V-01(정수 경계 포함), V-15(schema 부분), V-16(인벤토리 부분), V-18(projection 부분). writer 없는 단계의 중복 차단은 직접 INSERT fixture로 검증하고, table owner 우회와 authenticated 우회를 구분한다.
- Assigned agent: Codex.

### R3-B 지급·조회·예치·반환·정산 primitive (5-1·5-5·6-4 원장 부분)

- Objective: 도메인 writer 없이 호출 가능한 내부 primitive와 본인 지갑 조회를 구현한다.
- Dependencies: R3-A 병합. 정책 수치는 비활성 분기 유지.
- Files/Ownership: 다음 forward migration 1개, `tests/credit-db.mjs` 확장,
  `tests/credit-http.mjs`, settlement 로컬 worker 어댑터, handoff 갱신. Codex 소유.
- Existing primitives: receipt_lookup/store(호출자 소유), account_capability 확장 지점,
  outbox enqueue(호출자 트랜잭션), lease/fence 패턴.
- Implementation scope: `credit_grant`(정책 비활성 시 no-op 결과. cap 합산은 Q-C 결정 전 비활성 분기),
  `credit_spend_batch`(재탐색 2인 일괄 차감, 정책 비활성), `credit_hold_batch`(2인 원자,
  부족 시 무쓰기 `balance_wait`), `credit_end_return`(entry 두 Hold 전액 반환),
  `credit_assign_succession`(분개 없는 의무 승계 CAS), `credit_settle_intent` 생성·claim·apply,
  `public.credit_wallet` 본인 조회(available/held/total/entries/own_holds, decimal string).
  모든 primitive는 호출자 트랜잭션 안에서 동작하고 자율 commit·외부 호출을 하지 않는다.
- Out of scope: EscrowApproval·대기 상태·후보/배정(R4), 참석 판정·취소 정책(R6),
  correction writer 활성화, 알림 inbox 확장, 클라이언트 공개 grant/hold RPC.
- Acceptance criteria: §8의 원장 시나리오가 primitive 수준에서 성립하고,
  제한·탈퇴 계정 규칙(§2.1)과 own-only 조회가 강제된다. 경합 테스트를 R3-D로
  미루지 않고 이 Slice 안에서 실행 증거를 남긴다.
- Required tests: V-02, V-03, V-04(재매핑), V-08, V-10, V-11(primitive 부분), V-12, V-13, V-18, QV04, QV05.
- Assigned agent: Codex.

### R3-C API 계약·SwiftUI 크레딧 화면 연동 (C-41/CREDIT-01)

- Objective: CreditsView 데이터 소스를 서버 지갑 조회로 교체하고 DTO 계약을 고정한다.
  공식 지갑 완성(6-8, R6)의 선행 구현이며, 담당 배분은 클라이언트 연동을 Muse로
  두는 원칙을 따른다. 정책 문구 교정은 디자인 변경이 아니라 미승인 정책 표기의
  제거이며 PR 검토에서 Owner가 확인한다.
- Dependencies: R3-B 지갑 RPC 계약(§2.4 DTO) 확정, 착수 시점 최신 main 기준 ios 소유권 재확인.
- Files/Ownership: `ios/Reel/Networking/FoundationCreditAPI.swift` 신설,
  `ios/Reel/Home/MeView.swift` CreditsView 연동, `ios/ReelTests/` 크레딧 DTO 테스트,
  그리고 미승인 정책 문구·데모 상태 제거 완결성을 위해 `MeetService.swift`의
  `MeetPlan.refund`와 AppStore 로컬 credits 상태 파일까지 포함한다.
  Muse 소유. `ios/` 디자인 정본(OD-17) 화면 구조는 바꾸지 않는다.
- Existing primitives: FoundationAPIClient envelope·재시도 계약, CreditsView 화면,
  FoundationOnboardingAPI read 패턴.
- Implementation scope: available/held/total·entries·own_holds 표시, decimal string→Int64
  (malformed·범위 초과·잔액 음수 거부, total=available+held 대조),
  로딩·empty(계정 없음=0/0 성공, 정책 비활성과 활동 후 0 구분)·오류(초기/새로고침/
  페이지네이션 구분)·제한 계정 상태 표시, 새로고침 트리거(화면 진입·foreground 복귀,
  크레딧 알림 inbox가 없어 반환·몰수 후 갱신은 재진입뿐임을 명시),
  미승인 정책 문구(48h/24h 절반 반환) 제거, 지갑 캐시 purge·세대 바인딩(§2.3).
  로컬 데모 credits 상태와 서버 잔액을 혼합 표시하지 않는다. 신규 상태 UI는
  OD-17 정본에 없던 화면이므로 Owner 검토 대상으로 분리한다.
- Out of scope: 매칭 시작 예치 승인 UI(R4), 지갑 기능 완성·이의 UI(R6), 웹 표면(R7).
- Acceptance criteria: 서버 잔액·내역이 화면 정본이고, 타인 데이터·정책 수치가
  클라이언트 상수로 표시되지 않으며, 기존 ios 테스트가 깨지지 않는다.
- Required tests: DTO 디코딩·경계값(2^53·Int64·malformed string)·오류 envelope 단위 테스트, empty/restricted/오류 상태, 계정 전환 purge·세대 바인딩, 데모 상태 비혼합, V-15(클라이언트 부분), PR #109 Release isolation checker 통과(크레딧 DEBUG fixture marker 등록 여부 포함).
- Assigned agent: Muse.

### R3-D 멱등성·경합·rollback·독립성 통합 검증

- Objective: 실제 DB 경합·실패 주입·독립성 증거를 만들어 R3 로컬 인수와
  R-04 증거 축적을 판정 가능하게 한다.
- Dependencies: R3-B 병합. R3-C와 병렬 가능(파일 소유권 분리).
- Files/Ownership: `tests/credit-db.mjs` 경합·실패 주입 확장, 독립성 스캔 테스트,
  `local.sh` upgrade 케이스 완성, handoff 검증 절 갱신. Codex 소유.
  CI workflow 편입이 필요하면 Owner 수동 적용용 diff를 별도 제시한다(직접 push 불가).
- Existing primitives: 다중 연결 lock barrier 하니스, upgrade 케이스 관례,
  backend-foundation CI(local.sh test 자동 실행).
- Implementation scope: §8 R3 소유 행의 경합·실패 주입 심화 실행(R3-B 기본 증거 위에 추가하고
  B 증거를 재실행해 행별 PASS/NOT_RUN/이관 표를 산출물로 고정), 교차 primitive
  잠금 순서 행렬(hold/spend/assign/end/settle/wallet 쌍별 동시 실행, advisory 충돌 포함),
  실패 주입 지점 열거(commit 전 kill, 예외 rollback, receipt/outbox 저장 실패,
  worker claim 후 ack loss, lease 만료 후 stale fence, projection drift 주입 방법),
  catalog·함수 본문·grant 스캔(주장이 DB 내부로 한정됨을 명시, Swift import·URL·env
  스캔은 R3-C/R7 소유), clean/upgrade 반복, drift 주입·복구 검증.
  경합 하니스 기준(반복 횟수, barrier 결정성, lock timeout, deadlock 재시도 상한)을 명시한다.
- Out of scope: R4/R6 도메인 여정 E2E, PASS 실여정, 운영 환경 조회, R-04 폐쇄 선언.
- Acceptance criteria: §8 중 R3 소유 행(R4/R6/R7 이관 행 제외)의 실패 판정 조건을
  통과하고, 행별 PASS/NOT_RUN/이관 표가 제출되며, 독립성 스캔에서 크레딧→현금
  간선 0과 UNKNOWN 목록이 보고된다. correction writer 비활성 상태의 V-13은
  fixture 상태 구성 방법을 명시하거나 NOT_RUN으로 표기한다.
- Required tests: §8 전체.
- Assigned agent: Codex.

### 병렬 경계

- R3-A → R3-B는 순차다(같은 foundation migration 영역, Codex 단일 소유).
- R3-B 계약 확정 후 R3-C(ios, Muse)와 R3-D(foundation tests, Codex)는 병렬 가능하다.
- R4 계약 준비(승인·대기 상태 설계)는 Q-A/Q-B 승인 계약대로 R3와 병렬 가능하지만
  예치 결합 실사용 활성화는 R3-B primitive와 Q-C 결정 이후다.
- R2-F(PR #110)와는 파일이 겹치지 않는다. R3-C만 ios를 건드리므로 착수 시점 소유권을 재확인한다.

### 7.5 단계별 입력·출력·선행 조건·병합 기준 요약

| 단계 | 입력 | 출력 | 선행 조건 | 병합 기준 |
|---|---|---|---|---|
| R3-A | B5 schema 후보, §2.1, §2.4 부록 | schema migration, invariant 테스트, `CREDIT_LEDGER_HANDOFF.md`, §2.2 시그니처 동결 | R2 `LOCAL_COMPLETE` + 최신 main | clean/upgrade 통과, 직접 DML 우회 거부, disabled seed만 존재, 독립 리뷰 P0/P1 0. 2C-04 완료 주장 금지 |
| R3-B | R3-A 병합, 동결된 시그니처 | primitive·지갑 RPC migration, credit-db/http 테스트, settlement worker 어댑터 | 정책 수치 비활성 유지. 테스트용 정책 활성화는 fixture INSERT로만 하고 seed와 분리 보장 | §8 원장 행 primitive 수준 통과(경합 증거 포함, R3-D로 미루지 않음), 제한·own-only 강제, 실행 role 규정(owner 직접 SQL로 grants 검사 무력화 금지) |
| R3-C | R3-B 지갑 DTO(§2.4), 최신 ios 소유권. own-hold 가시성(B5-PD-10) 재확인 시점·소유자(B3/B9, Gate 2 종합)를 PR에 명시 | FoundationCreditAPI, CreditsView 서버 연동, DTO·상태·purge 테스트 | R3-B 계약 확정. 제한 계정 도달 경로는 §2.3대로 gate 밖 진입점 없음 | 서버 잔액이 정본, 상태(empty/오류/제한) 판정 가능, 문구 제거 완결(MeetPlan 포함), 데모 비혼합, 기존 ios 테스트 무파손, Release isolation 통과 |
| R3-D | R3-B 병합, B 기본 증거 | 경합·실패 주입 테스트, 독립성 스캔, 행별 PASS/NOT_RUN/이관 표 | R3-C와 병렬 가능. CI workflow 편입은 Owner 수동 적용 전제 명시 | §8 R3 소유 행 통과, NOT_RUN·UNKNOWN 명시, 간선 0 보고. R4/R6 이관 행을 R3 완료로 소급 금지 |

R3 `LOCAL_COMPLETE` 정의는 R3-A~D 증거가 모두 병합되고 §8 R3 소유 행이 실행
증거로 통과한 시점으로 하며, 활성화(Q-C 결정·R4 결합)와 R-04 폐쇄는 별개다.

## 8. 필수 테스트 및 인수 기준

기존 B5 검증 ID(V-01~V-20)와 B2 경합 ID(QV01~QV15)를 재사용한다. 새 ID를 중복 등록하지 않는다.
Delta 재매핑: V-04는 4인 batch에서 **2인 START 잔액 부족 대기**로, V-05는 복수 라운드
예치 경합으로 시나리오를 교체한다(ID 유지, [matching-policy-delta/b5-handoff.md](phase2b/matching-policy-delta/b5-handoff.md) 지시).
V-06/V-07은 SUPERSEDED라 실행하지 않으며 대체 검증은 QV03(승인 철회 vs START, R4)과
QV06(ASSIGN vs END, R4)이다. 아래는 전부 설계·대조이며 실행 결과는 `NOT_RUN`이다.

| Scenario | Required invariant | 기존 ID | Slice | 계층 | 실패 판정 조건 |
|---|---|---|---|---|---|
| 중복 지급 | 동일 source/operation 중복 지급 없음. 상이 caller key·정책 버전 변경에도 1회. cap no-op durable은 Q-C 결정 전 `NOT_RUN`/이관(cap 분기 비활성) | V-03, TX-03 | R3-B/D | DB 동시성 | entry 2건 이상 또는 cap 우회 시 실패 |
| 동시 예치·차감 | Available 초과 사용·음수 잔액 없음 | V-02, TX-01/02 | R3-B/D | DB 동시성 | 성공 2건, 음수, 부분 쓰기 중 하나라도 있으면 실패 |
| 팀원 한 명 잔액 부족 | 부분 예치·부분 매칭 시작 없음. 0 Hold·0 분개로 `balance_wait` | V-04(재매핑), TX-04 | R3-B/D | DB | Hold/entry/projection 변화가 하나라도 있으면 실패 |
| 트랜잭션 도중 실패 | Hold·ledger·projection·receipt·outbox 원자 rollback | V-09, TX-12, QV08(도메인 부분 R4) | R3-D | DB 실패 주입 | commit 전 kill 후 잔존 행이 있거나, commit 후 재시도가 중복 효과를 만들면 실패 |
| 동일 요청 재시도 | 중복 entry·예치 없음. 상이 payload 422, receipt 만료 후에도 canonical dedupe, receipt 층위 revoke 후 replay 거부(primitive 층위 재생과 구분, §2.4). balance_wait 같은 key replay(대기 상태 기록 재생)와 새 key 재시도 구분(receipt 층위는 R4) | V-10, TX-11, QV04, QV09 | R3-B/D(primitive 부분), R4(receipt 부분) | DB/HTTP | 중복 효과 또는 타인 결과 재생 시 실패 |
| 서로 다른 라운드 | 예치 scope 분리, 공유 계정은 잔액 경쟁만 | V-05(재매핑), TX-05, QV05 | R3-D | DB 동시성 | 한 라운드 반환이 다른 라운드 Hold를 건드리면 실패 |
| 미배정·취소 반환 | 동일 Hold 중복 반환 없음, 두 Hold 전액 반환 | TX-08, QV06(R4 결합) | R3-B/D | DB | RETURN entry 중복 또는 원액 불일치 시 실패 |
| 동시 반환·몰수 | 최초 terminal settlement 최대 1개, stale intent 무효, worker 중복 전달·ack loss에도 1회 | V-08, V-09, TX-09, TX-10, QV10 | R3-B/D | DB 동시성 | settlement 2건, 이중 A 차감, stale 선점 중 하나라도 있으면 실패 |
| 배정·의무 승계 | 재차 차감 없음, 원 entry·금액·정책 불변, END와 상호 배타 | TX-05/08, QV06 | R3-B/D | DB | 승계 시 분개 발생 또는 승계 후 END 반환 성공 시 실패 |
| 제한·탈퇴·팀 해체 | 기존 정산 의무·원장 보존, 신규 의무 차단, 타인 원장 불변 | V-11, V-14, TX-13/16, QV11 | R3-B/D | DB | cascade 삭제, revoke 후 신규 posting, 의무 소멸 중 하나라도 있으면 실패 |
| 직접 SQL 우회 | DB invariant 위반 상태 commit 불가. anon/authenticated/service_role 직접 writer 거부 | V-15 | R3-A/D | DB 권한 | 우회 쓰기 성공 또는 PII 노출 시 실패 |
| 원장 projection | ledger 재계산과 잔액 일치, drift 감지·쓰기 중단·재생 복구, silent clamp 금지. 2^53·Int64 경계 decimal string 왕복 | V-01, V-18, QV14 | R3-A/B/D | DB | SUM 불일치가 탐지 없이 통과하면 실패 |
| 인가·개인정보 | 타인 잔액·원장·예치 사유 비노출, own-only 조회, 로그·receipt에 PII 없음 | V-15, CREDIT-01 | R3-B/C/D | HTTP/DB | 타인 DTO 필드 또는 부족 사유 상세 노출 시 실패 |
| 독립성 | 결제 공급자·레거시 결제 객체 없이 동작, PASS 보호 자산 무변경 | V-16, V-17(원장 부분) | R3-D | catalog 스캔+DB | 현금 객체 참조·호출 1건이라도 있으면 실패. UNKNOWN은 실패가 아니라 명시 보고 |
| Migration | clean install과 forward upgrade, 기존 행 보존 | V-16, local.sh upgrade 관례 | R3-A/D | CI/로컬 | reset·upgrade 중 하나라도 실패하거나 기존 데이터가 변하면 실패 |
| 재탐색 차감 | 양쪽 차감 또는 전체 rollback, 중복 quote 차감 없음, 타인 잔액 비공개 | V-12, TX-14 | R3-B/D | DB 동시성 | 한쪽만 차감되거나 quote 재사용 시 실패 |
| 보상 분리 | 지급 정책 비활성·실패가 반환 정산을 막지 않음 | V-19(원장 부분), CREDIT-03/06 | R3-B/D | DB | grant 실패로 settle가 rollback되면 실패 |
| 정정 경합 | reversal 중복 없음, A 부족 시 음수 없이 blocked | V-13, TX-15 | R3-D | DB 동시성 | 음수 잔액 또는 원본 수정 시 실패 |
| 잠금 순서 | 입력 순서 역전에도 deadlock 없이 직렬화, whole retry 시 중복 없음 | V-20 | R3-D | DB 동시성 | lock upgrade, 중복 operation, 무한 재시도 시 실패 |
| lazy 계정 생성 경합 | 첫 grant/hold/wallet 동시 실행에도 map·account 1건, 지갑 0/0과 생성 경합 정합 | V-03 | R3-B/D | DB 동시성 | account 중복 또는 welcome key 중복 지급 시 실패 |
| 비활성→활성화 지급 | `not_enabled` grant는 key 미소비, 활성화 후 같은 이벤트 1회 지급. cap window 경과 후 재생 규칙은 Q-C 결정 전 `NOT_RUN`/이관 | V-03 | R3-B/D | DB | 비활성 시점 소비로 영구 미지급이면 실패 |
| 제한 전환 후 replay | 제한·잔액 감소 후 hold/grant 재시도는 저장 결과 재생, 신규 posting은 거부 | V-10, V-11 | R3-B/D | DB | 재검증으로 결과가 바뀌거나 신규 posting이 성공하면 실패 |
| 승계 vs pending intent | 승계 후 구 `round_end` intent apply 불가, 동일 assignment 승계 재생은 already_applied | TX-08 | R3-B/D | DB 동시성 | 승계 후 RETURN 성공 또는 재시도 오류 구분 불가 시 실패 |
| 지갑 페이지네이션 | cursor watermark 고정, 조회 중 삽입에도 중복·누락 없음, 잔액과 첫 페이지 동일 snapshot | CREDIT-01 | R3-B/C/D | DB/HTTP | 중복·누락 또는 snapshot 불일치 시 실패 |
| 교차 primitive 잠금 | hold/spend/assign/end/settle/wallet 쌍별 동시 실행에서 deadlock·순서 역전 없음 | V-20 | R3-D | DB 동시성 | deadlock 또는 lock upgrade 발생 시 실패 |
| 승인 무효화·철회 vs START | 바인딩 튜플 변경 시 기존 승인 자동 무효, START 전 철회 후 START 거부, START TX 재검증으로 무효 승인 차감 0 (Q-A 승인) | QV03 | R4 | DB 동시성 | 무효·철회된 승인으로 Hold가 생기면 실패 |
| 잔액 대기 재시작 | 자동 START·자동 예치 없음, 명시적 재시작은 새 key로 조건·승인·잔액 재검증, 일정 경과 자동 종료·양쪽 취소 (Q-B 승인) | V-04(재매핑) | R4 | DB/HTTP | 잔액 충족만으로 START가 실행되거나 구 key 재사용이 허용되면 실패 |

인수 기준 요약: R3 로컬 완료는 위 표의 R3 소유 행이 실제 실행 증거로 통과하고,
NOT_RUN·UNKNOWN·이관 항목이 handoff에 명시될 때만 판정한다. 도메인 결합 행
(QV03/QV06/QV08의 R4 부분, V-12의 quote·동의 결합 부분, V-17 PASS 부분)은 R4/R6/R7에서 닫으며
R3 완료로 소급하지 않는다.

## 9. 잔여 위험

- **정책 활성화 공백**: Q-A/Q-B가 승인됐어도 Q-C 수치가 비활성인 동안 잔액은
  0에서 늘지 않으므로 R4 예치 결합은 실사용이 불가능하다. R3 완료·Q-A/Q-B
  승인과 활성화 가능을 혼동하면 안 된다.
- **승인·대기 실스키마 부재**: EscrowApproval 바인딩과 잔액 대기 정책은
  Q-A/Q-B로 확정됐으나 실스키마와 상태 전이는 아직 없다.
  R4 착수 시 COND-04/07 계약을 승인 내용대로 실스키마로 확정해야 하며, 그때
  hold_batch 입력 계약이 바뀌면 R3-B primitive의 전진 수정이 필요할 수 있다.
  승인·대기 하위 세부 중 Q-A-S1/S2·Q-B-S1/S2/S4는 승인 완료이고, 알림 공개 필드·접근 인가 등 잔여 세부는
  R4 계약 확정 전까지 잔여 미결정이다.
- **제한 계정 규칙의 근거 수준**: §2.1 제한·탈퇴 규칙은 B5 tombstone 설계와 R2 Q6의
  보수적 확장이지 Owner가 크레딧에 대해 직접 결정한 정책이 아니다. B3/B9 검토와
  Gate 2 종합에서 재확인해야 한다.
- **구본 문서 잔존**: B5/B4 일부 문서의 4인·72시간 서술이 남아 있어, 구현자가 구본을
  인용하면 잘못된 계약을 만들 수 있다. 이 문서 §2.1의 superseded 목록을 기준으로 삼는다.
- **R-04 증거 경계**: 격리 foundation에서의 독립성은 구조적으로 확보되지만 레거시
  그래프의 10 incoming과 운영 UNKNOWN은 그대로다. Gate 2 판정 전까지 폐쇄 주장은 금지다.
- **CI upgrade 편입**: PR #109로 formation upgrade 6종은 `upgrade-formation-all`
  chain으로 CI에서 실행된다. `upgrade-r3`는 formation chain에 섞지 않고 별도
  명령으로 추가한 뒤 Owner가 workflow step을 수동 적용해야 CI에서 실행되며
  (foundation timeout 여유 확인 포함), 그 전까지 CI 증거는 clean install+test
  범위로 한정해 보고해야 한다. drift 테스트가 chain·workflow 커버리지를 단언하는
  기존 패턴을 `upgrade-r3`에도 적용한다.
- **로드맵 문서 stale**: 06 기준선·R2 행이 PR #109/#110까지 반영하지 못한 상태다.
  이 정리는 R3/R4 행 참조만 최소 수정하며, 전체 정합화는 별도 작업이다.
- **Swift 데모 상태와 서버 잔액의 이중화**: R3-C 이후에도 매칭 데모 흐름은 로컬
  credits(welcome 100은 DEBUG/DEMO 전용)를 쓸 수 있다. 화면 정본이 서버라는 표시와 데모 전용 경로의 분리를
  R4 결합 시점에 정리해야 한다.

## 10. Codex 단계별 구현 프롬프트

아래 프롬프트는 그대로 붙여넣어 사용할 수 있다. 공통 전제: **R2 `LOCAL_COMPLETE`
판정 전에는 어느 단계도 시작하지 않는다.** 착수 시점 최신 main SHA를 먼저 확인하고,
기존 migration을 수정하지 않으며, 정책 수치는 Q-C 승인 전까지 비활성 분기로 둔다.
Q-A(C안 튜플 바인딩)·Q-B(B안 명시적 재시작)는 승인된 계약으로 따르고,
Q-D 취소 기한은 R5/R6 연기 상태로 취소 정산 writer를 비활성으로 둔다.
실제 결제·PortOne 경로를 만들지 않고, 자동 병합하지 않는다. 미실행 검증은
`NOT_RUN`으로 보고하고 mock/CI 결과를 실스택 증거로 주장하지 않는다.

### 10.1 R3-A 프롬프트

```text
Goal: Reel R3-A Credit Ledger schema·DB invariant·balance projection을 구현한다 (2C-04 골격).
Context: Repository mindangdang/Reel. 착수 조건은 R2 LOCAL_COMPLETE 판정 완료이며,
판정 전이면 시작하지 말고 그 사실을 보고한다. 최신 main SHA를 확인해 baseline으로 기록한다.
Branch: phase5/credit-ledger-schema (최신 main 기준)
입력 문서: docs/migration/r3-credit-implementation-handoff.md §2.1, §2.4, §7 R3-A,
docs/migration/phase2b/credit-ledger/ B5 schema 후보.
Scope: 다음 forward migration 1개로 credit_account/credit_identity_map/
credit_operation/ledger_entry/escrow_hold/settlement_intent/settlement/
credit_policy_version/policy_usage와 spend generation consumed 저장소를 만들고,
CHECK·UNIQUE·partial unique·FK RESTRICT, append-only 차단, 동기 projection,
disabled 정책 seed를 구현한다. §2.2 primitive 시그니처·반환형·오류 코드를
§2.4 부록대로 동결해 CREDIT_LEDGER_HANDOFF.md에 기록한다.
Constraints: 기존 migration 수정 금지. 수치 seed 금지(disabled만). grant/hold/settle
writer와 공개 RPC 구현 금지. R4/R6 도메인 writer 선행 구현 금지. ios/ 수정 금지.
Acceptance: 중복 분개 0, 잔액=분개 합, A/H 음수·zero vector·overflow 거부,
직접 DML 우회 거부(owner/authenticated 구분), clean install과 forward upgrade
(upgrade-r3 케이스, 착수 시점 직전 migration 기준 formation seed) 통과. V-01/V-15/V-16/V-18 해당 부분 실행.
Report: verdict, baseline/head SHA, 변경 파일, 테스트 실행 결과와 NOT_RUN,
독립 리뷰 결과, PR URL과 mergeability. 자동 병합 금지.
```

### 10.2 R3-B 프롬프트

```text
Goal: Reel R3-B 원장 primitive와 본인 지갑 조회를 구현한다 (5-1·5-5·6-4 원장 부분).
Context: R2 LOCAL_COMPLETE 판정과 R3-A 병합이 선행 조건이다. 최신 main SHA를 확인한다.
Branch: phase5/credit-ledger-primitives
입력 문서: r3-credit-implementation-handoff.md §2.2, §2.4, §2.5, §7 R3-B, §8.
Scope: credit_grant(비활성 시 not_enabled·key 미소비. cap 합산은 Q-C 결정 전 비활성),
credit_spend_batch(2인 일괄, 전체 rollback), credit_hold_batch(2인 원자,
부족 시 무쓰기 balance_wait), credit_end_return(round_end intent 동기 apply),
credit_assign_succession(분개 없는 CAS, intent stale화), credit_settle_intent
생성·claim·apply 분리, public.credit_wallet(§2.4 DTO, own-only, 제한 거부).
전부 호출자 트랜잭션 안에서 동작하고 자율 commit·외부 호출을 하지 않는다.
Constraints: EscrowApproval·대기 상태·후보/배정(R4), 참석 판정·취소 정책(R6),
correction 활성화, 클라이언트 공개 grant/hold RPC 금지. 정책 수치 seed 금지.
테스트용 정책 활성화는 fixture로만 하고 실행 role을 규정한다.
Acceptance: §8 원장 행이 primitive 수준에서 통과하고 경합 증거를 이 Slice 안에서
남긴다. replay 우선순위, 제한·own-only, balance_wait 무쓰기를 테스트로 증명한다.
Report: verdict, baseline/head SHA, 변경 파일, 테스트 결과와 NOT_RUN,
독립 리뷰 결과, PR URL과 mergeability. 자동 병합 금지.
```

### 10.3 R3-C 프롬프트 (Muse 담당, Codex 병렬 시 동일 계약)

```text
Goal: Reel R3-C SwiftUI CreditsView를 서버 지갑 조회로 연동한다 (C-41/CREDIT-01).
Context: R2 LOCAL_COMPLETE 판정, R3-B 지갑 RPC 계약 확정, 착수 시점 ios 소유권 재확인이 선행 조건이다. 최신 main SHA를 baseline으로 기록한다.
Branch: phase5/credit-wallet-client
입력 문서: r3-credit-implementation-handoff.md §2.3, §2.4 DTO, §7 R3-C.
Scope: FoundationCreditAPI 신설, CreditsView 서버 연동, decimal string→Int64
(malformed·범위 초과 거부), 로딩·empty·오류·제한 상태, 지갑 캐시 purge·세대
바인딩, 미승인 48h/24h 문구 제거(MeetPlan.refund 포함), 데모 상태 비혼합.
읽기는 journal에 기록하지 않는다. ios/ 디자인 정본(OD-17) 구조를 바꾸지 않으며
신규 상태 UI는 Owner 검토 대상으로 분리해 보고한다.
Constraints: 매칭 시작 예치 승인 UI(R4), 지갑 완성·이의 UI(R6), 웹 표면(R7) 금지.
정책 수치를 클라이언트 상수로 표시 금지. gate 밖에 제한 계정 진입점 신설 금지.
Acceptance: 서버 잔액이 화면 정본, DTO 경계값·상태·purge 테스트 통과,
기존 ios 테스트 무파손, Release isolation checker 통과.
Report: verdict, baseline/head SHA, 변경 파일, 테스트 결과와 NOT_RUN
(Simulator 시각 검수 포함 여부 명시), 독립 리뷰 결과, PR URL과 mergeability. 자동 병합 금지.
```

### 10.4 R3-D 프롬프트

```text
Goal: Reel R3-D 멱등성·경합·rollback·독립성 통합 검증을 수행한다.
Context: R2 LOCAL_COMPLETE 판정과 R3-B 병합이 선행 조건이며 R3-C와 병렬 가능하다.
Branch: phase5/credit-ledger-verification
입력 문서: r3-credit-implementation-handoff.md §4, §7 R3-D, §8.
Scope: §8 R3 소유 행의 경합·실패 주입 심화 실행(R3-B 증거 재실행 포함),
교차 primitive 잠금 행렬, 실패 주입 지점(commit 전 kill, receipt/outbox 실패,
worker ack loss, stale fence, drift 주입), catalog·함수 본문·grant 독립성 스캔,
clean/upgrade 반복. 행별 PASS/NOT_RUN/이관 표를 산출물로 제출한다.
Constraints: R4/R6 도메인 E2E, PASS 실여정, 운영 조회, R-04 폐쇄 선언 금지.
테스트 삭제·assertion 약화·CI 우회 금지. workflow 편입이 필요하면 Owner 수동
적용용 diff를 분리 제시한다.
Acceptance: §8 R3 소유 행 실패 판정 조건 통과, NOT_RUN·UNKNOWN 명시,
크레딧→현금 간선 0 보고(DB 내부 한정 명시).
Report: verdict, baseline/head SHA, 행별 결과 표, NOT_RUN/이관 목록,
독립 리뷰 결과, PR URL과 mergeability. 자동 병합 금지.
```
