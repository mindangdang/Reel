# B4(2B-03) Codex 최종 기술 검증 패키지 — B2/B5 통합 후

> **Q11~Q13 Delta (기준선 #75):** 이전 통합/제안의 충돌 항목은 역사 기록이며 현재 목표 계약은 [공동 경계](../state-concurrency/transaction-boundaries.md) 및 [RTD](../api-contracts/remaining-technical-decisions.md) 우선. 정책 미결정·실행 NOT_RUN·공식 Gate 유지.

- 기준선: `origin/main` `83f239e` (PR #73 B5 병합; PR #72 B2, PR #71 B4 초안, PR #70 B9 PARTIAL/REVIEW + B3 DRAFT, PR #69 Q1~Q10, PR #68 B1 병합)
- 상태: **INTEGRATED / CODEX_REVIEW_PENDING**. B2/B5 설계 검토와 패치 반영을 마쳤으나 공식 B4 COMPLETE가 아니며 Gate 2 GO를 선언하지 않는다.
- 목적: 이미 해결된 문제를 재등록하지 않고, Codex가 결정해야 할 잔여 기술 쟁점만 압축한다. 패치 전수 기록은 [integration-patch-register.md](integration-patch-register.md), 잔여 결정 목록은 [remaining-technical-decisions.md](remaining-technical-decisions.md) RTD-01~10이다.
- 입력: [api-catalog.json](api-catalog.json)(API 105건), [as-is-contract-evidence.json](as-is-contract-evidence.json)(AS-IS 584행), [error-catalog.md](error-catalog.md), [idempotency-matrix.md](idempotency-matrix.md), [dependency-register.md](dependency-register.md), [traceability.json](traceability.json), [B2 전이표](../state-concurrency/transitions.json), [B5 원장 설계](../credit-ledger/README.md).

## 검토 항목

### REV-01 API와 DB 트랜잭션 경계 — PATCH_APPLIED

- 기존 문제: 초대 수락·Team 확정, 투표·Group 생성, 약속 동의·확정·예치의 원자성 단위 미확정.
- B2/B5 검증 결과: B2 CHANGE_REQUIRED(단일 쓰기 RPC = 단일 DB 트랜잭션, 외부 호출 분리), B5 CHANGE_REQUIRED(APPT-02/CREDIT-02 단일 트랜잭션, 내부 batch).
- 적용 패치: B2-P01~P21, B5-P00~P16. TEAM-07, OPS-09 배정, APPT-02 확정 경계를 카탈로그와 [common-conventions.md](common-conventions.md) §16에 반영했다.
- 현재 계약: 상태 변경 1회 = 트랜잭션 1개, 도메인 상태·관계·성공 결과·outbox intent 동시 commit, 실패 시 해당 호출 전체 rollback·이전 commit 유지.
- 잔여 쟁점: B3 객체별 RLS/RPC 경계에서 이 경계가 집행되는지, 공급자 연동 API의 보상 방식. RTD-05.
- 필요한 결정: transport·객체별 권한표 최종 확정(B3 최종과 공동).
- 근거·검증 기준: B2 C01~C18, B5 TX-01~16 케이스 대조. 실행 경합 테스트는 구현 단계 NOT_RUN.
- 후속 Task: B3 최종(2B-04), 슬라이스 구현 검증.

### REV-02 멱등성 키 scope와 충돌 처리 — NEEDS_CODEX_REVIEW

- 기존 문제: scope, payload hash 범위, 저장 구조·보존 기간 미확정.
- B2/B5 검증 결과: scope `(principal_id, api_action, target_id, idempotency_key)`와 canonical operation 분리는 합의. 실패 receipt 저장은 B2/B5 미합의(CONFLICT X-01).
- 적용 패치: B2-I01~I06, B5-I01~I05. IDEM-06 재진입, IDEM-07 투표 422, IDEM-11 client key 이동, IDEM-12/13 공통 정산 ID를 반영했다.
- 현재 계약: 동일 키·동일 payload는 현재 인가 재검사 후 성공 replay, 상이 payload는 422, TTL 후·새 키 중복은 canonical operation이 차단.
- 잔여 쟁점: 실패 receipt 저장, TTL, hash 정규화, 키 운반 방식, 진행 중 중복 응답, 전용 receipt 조회 endpoint 신설 여부. RTD-01/02.
- 필요한 결정: 위 6개 선택의 최종 확정.
- 근거·검증 기준: B5 V-10 케이스(충전 후 재시도, TTL 경과, 철회 후 replay)에서 결과가 하나로 결정됨.
- 후속 Task: B4 동결 전 Codex 결정, B6 worker 키와 정합.

### REV-03 동시성 직렬화 — DESIGN_REVIEWED

- 기존 문제: 팀 상한, 복수 Team 일정, 조건 승인, 투표 마감·배정의 직렬화 지점 미확정.
- B2/B5 검증 결과: B2/B5 모두 설계 수준 VERIFIED. account guard, 정렬된 잠금 순서, READ COMMITTED+명시 잠금, 조건부 갱신·constraint, 전체 재시도를 합의했다.
- 적용 패치: B2-P01~P21, B5-P00. 카탈로그 `b2_b5_integration.concurrency_refs`와 공통 규약 §16에 연결했다.
- 현재 계약: 잠금 순서와 재조회·기한 평가 시점까지 고정. 세부 설계는 B2/B5 정본 참조.
- 잔여 쟁점: 실제 contention·실패 주입 테스트, 일정 예약 구조(RTD-08), B3/B6 writer 봉인.
- 필요한 결정: exclusion constraint 가용성과 예약 구조 확정.
- 근거·검증 기준: B2 C01~C18, B5 TX-01~16을 구현 테스트로 실행. 현재 NOT_RUN.
- 후속 Task: C4/6-3/6-4 구현 검증.

### REV-04 상태 전이와 계약 정합 — PATCH_APPLIED

- 기존 문제: 카탈로그 선행/후행 상태와 전이표 대조 부재.
- B2 검증 결과: CHANGE_REQUIRED. TR-01~51 전건 대조로 actor·pre/postcondition·version·side effect·error·idempotency를 정합화했다.
- 적용 패치: B2-P01~P21, B2-R01~R12. TEAM 규칙 29/29 연결, 정책 자리 전이(decline/reject/close_unselected/자동 종료)는 `POLICY_NOT_DECIDED`로 격리했다.
- 현재 계약: 전이 참조와 INV 합집합이 카탈로그·traceability에 기계 판독 형태로 있다.
- 잔여 쟁점: PD-01~10 정책 결정 후 전이 활성화, R-24 AS-IS 증거 잔여(세그먼트 미확정 43, 응답 UNKNOWN 157).
- 필요한 결정: 정책 결정은 Owner, R-24 처리 방침은 RTD-10.
- 근거·검증 기준: 전이·규칙·INV 참조 무결성 기계 검증. AS-IS 추측 확정 없음.
- 후속 Task: 슬라이스별 R-24 해소, B4 동결 판정.

### REV-05 크레딧 원장과 정산 — PATCH_APPLIED (잔여 PENDING_DEPENDENCY)

- 기존 문제: 원장 구조, 예치 원자성, 반환·몰수 상호 배타, 크레딧 독립 폐쇄 미확정.
- B5 검증 결과: CHANGE_REQUIRED. append-only 원장, Available/Held signed delta, 동기 projection, 서버 도출 값, durable intent, 공통 정산 ID를 설계했다. B5 상태는 PARTIAL이다.
- 적용 패치: B5-P00~P16, B5-R01~R17. CREDIT 규칙 001~017 중 16/17 연결(CREDIT-009 조건부 제외), CREDIT-02/03/05/06 내부 계약화.
- 현재 계약: APPT-02 단일 트랜잭션 예치, 최초 정산 상호 배타, 정산·보상 분리, 종료 후 미정산 의무 유지.
- 잔여 쟁점: R-04/GAP-027/DEP-G1-01 실제 독립 폐쇄(B8/C4 증거), 금액·상한·귀속 정책(B5-PD/OD-04), 정수 직렬화(RTD-04).
- 필요한 결정: 정책 수치는 Owner, 직렬화는 Codex, 폐쇄 증거는 B8/C4.
- 근거·검증 기준: B5 V-01~20 실행. 현재 NOT_RUN이며 설계 검증으로 대체하지 않는다.
- 후속 Task: B8 baseline 선별, C4 골격 검증, 6-4/6-5.

### REV-06 개인정보·인가 경계 — NEEDS_CODEX_REVIEW (PENDING_DEPENDENCY/PENDING_DECISION 병행)

- 기존 문제: 관계별 공개 범위, 후보 사진 인가, signed URL, Group 종료·계정 삭제 후 접근의 기술 집행 미확정.
- B2/B5 결과: 접근 철회 전이와 타인 정보 비노출을 계약에 반영했다. B9는 PARTIAL/REVIEW, B3는 DRAFT로 제안 셀을 확정으로 승격하지 않았다.
- 적용 패치: B2-P18~P21, B5-P13~P15의 개인정보 부분. 초대 채널 단서 제거, 타인 잔액·일정·상한 비노출, 후보 사진 인가와 인증 원본 분리 유지.
- 현재 계약: 부여·철회 조건과 오류 표면까지 고정, 방식은 미확정.
- 잔여 쟁점: signed URL 만료·재검사·무효화(PSD-04), 존재 비노출 투영, 보존 기간·필수 범위(PSD-11), AI 사진(PSD-10), account guard tombstone. RTD-03/07.
- 필요한 결정: B3 최종 설계와 B9 기술 검토, Owner 정책 결정.
- 근거·검증 기준: 후보 관계 종료·Group 종료·계정 삭제 후 잔존 접근 거부 케이스.
- 후속 Task: B3 최종(2B-04), B9 후속, 2C-03.

### REV-07 Transport 선택 — NEEDS_CODEX_REVIEW

- 기존 문제: API별 RPC/Edge/internal 경계, anon 표면, PostgREST 오류 표현 미확정.
- B2/B5 결과: 상태 변경은 단일 쓰기 RPC, 공급자·비밀 작업은 Edge, 원장 내부 계약은 internal로 방향을 합의했다. 객체별 확정은 B3 소관이다.
- 적용 패치: CREDIT-02/03/05/06 internal 전환, 오류 transport 표현 유지(PROPOSED).
- 현재 계약: endpoint/RPC 명칭은 후보이며 확정 수준은 정책·계약 의미의 확정일 뿐 명칭 확정이 아니다.
- 잔여 쟁점: anon 허용 목록, RLS/RPC 권한표, SQLSTATE·HTTP status 매핑, 웹 계약 공유. RTD-03/05.
- 필요한 결정: B3 최종에서 객체별로 확정.
- 근거·검증 기준: 등급별 접근 케이스와 오류 표현 일관성 대조.
- 후속 Task: B3 최종(2B-04), B7 웹(2B-07).

### REV-08 Worker·비동기 계약 — NEEDS_CODEX_REVIEW (PENDING_DEPENDENCY 병행)

- 기존 문제: queue·lease·재시도·ack, 알림 컨텍스트, APNs fence 미확정.
- B2/B5 결과: claim/lease와 업무 CAS 분리, commit 후 ack, 중복·stale no-op 원칙을 합의했다. 수치는 B6 미확정이다.
- 적용 패치: B2-I06, B5-I06, OPS-09/10 job 계약 정합화.
- 현재 계약: durable intent 기반 소비, queue payload로 업무 방향을 결정하지 않음.
- 잔여 쟁점: lease·backoff·heartbeat·경보 수치, worker 인증(PSD-03), 알림 종류별 컨텍스트 표. RTD-06.
- 필요한 결정: B6 설계에서 확정.
- 근거·검증 기준: 중복 전달·ack 유실·lease 만료에서 효과 1회.
- 후속 Task: B6(2B-06), 2C-07.

## Q11~Q13 재검토 판정
| REV | 계약 설계 판정 / 잔여 |
|---|---|
|01|REVIEWED: START/ASSIGN/END/DETAIL 단일 TX 및 private ledger function; RTD-05 grants 잔여|
|02|REVIEWED: canonical key/receipt/retry; RTD-02 TTL/retention 잔여|
|03|REVIEWED: sorted guard/lock, DB clock, QV01~10; RTD-08 range 정책 및 실행 잔여|
|04|REVIEWED: TR-25/20/27 교체 및 TR-34/35/40~43 retired; R-24 freeze OPEN|
|05|REVIEWED: 2 Hold/entry, typed settlement, terminal unique, RTD-04; R-04 실제 검증 미완|
|06|PARTIAL: 현재 auth 전 replay/own-only, B3/B9 grants/retention/URL 잔여|
|07|PARTIAL: RPC/Edge/internal boundary, B3/B7 객체 권한·웹 결정 잔여|
|08|PARTIAL: durable outbox/worker CAS, B6 운영 수치·auth 및 실제 dispatch basis 잔여|
실행 테스트·provider/staging 검증 없음; B4 COMPLETE 아님.
