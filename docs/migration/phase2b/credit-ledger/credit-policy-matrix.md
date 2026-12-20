# 정책·원장 분리 (C-68)

[A7 rules](../../phase2a/credit-commitment/rules.json), [A7 invariants](../../phase2a/credit-commitment/ledger-invariants.md), [B1 decision](../domain-model/decision-register.md) Q5/Q7, [01 OD-04](../../01_PRODUCT_SPEC.md). 수치 아래 모두 AS-IS, 신규 값 아님. 승인된 policy version이 없으면 지급/차감 이벤트 disable 또는 POLICY_NOT_DECIDED, 0C 자동 대체 금지. 이벤트 신뢰원은 DB 도메인 transition/outbox(클라이언트가 사용자·금액·사유 주장 불가). immutable event ID, server event time, account, reason, version, occurrence/cap bucket 명시; worker 지연은 원래 사건/date 사용, 정책 버전 고정. 일일 상한이 적용되는 사용자 단위 정책은 C-68에 따라 팀 간 합산; 이벤트별 수치·상한 적용 범위/시간창은 OD-01/04 승인 대상. KST는 AS-IS 후보, 정책의 timezone 고정. 지급 no-op cap result도 업무 dedupe. cap counter는 account lock 내부에 원장과 동기 반영, 정정이 cap을 복구할지는 PENDING_DECISION.

| 사건/조건·대상 | operation identity / 효과 | 현행 수치·한도 | 결정/추적 (Feature, Contract, A7 rule) |
| --- | --- | --- | --- |
| 가입/환영; 실제 가입 보상은 신규 시점 미확정. 현행 첫 유효 친구 연결 양쪽, 초대 링크 열람만 아님 | welcome:account 생애 1회, + | 각 100C, 1회 | PENDING_DECISION 시점/수치 OWNER_ACTION Phase4 vs 6-4, F-20/43 C-68 CREDIT-002 |
| 레거시 그룹 첫 활성·첫 발화/재개/답장/교류·제안/투표/확정/참석/미션 | owner+event kind+room/message/peer-date/proposal version; +; legacy/V15 교차 적용 금지 | 10/5/3/1/2/3/1/5/5/2C, legacy 일 20C, 답장 5건/상호교류 2건 | PENDING_DECISION OD-04/12, F-35/39/43 C-68 CREDIT-003; 이식 여부 별도 |
| V15 실제 첫 상호 문자 답장(최근 7일), 해당 양쪽 | chat:room+account (첫 상호교류 event), + | 5C×2/일 | PENDING_DECISION OD-04, F-35/43 C-68 CREDIT-004 |
| 유효 미션 완료(사진 정상 게시 포함), 수행자 | mission:mission_id+account, + | 5C×2/일; legacy 2C | PENDING_DECISION OD-04/10/06, F-37/43 C-68 CREDIT-005 |
| 검증된 참석, 대상 검증 참가자(단순 체크인 아님) | attendance:stable confirmed appointment/version+account, 최초 승인 1회; + | 30C×2/일 | PENDING_DECISION OD-04/10, F-42/43 C-31/68 CREDIT-006 |
| Moment/공동 추억 유효 기록 이벤트, 기록자 | memory:validated memory/proposal ref+account, +; Moment 일반 게시 보상으로 확대 금지 | 10C×2/일 | PENDING_DECISION OD-04/06, F-36/43 C-68 CREDIT-007 |
| 검증된 반복 만남, 해당 참석자 | repeat:stable milestone/appointment ref+account, + | 20C×1/일 | PENDING_DECISION OD-04/10, F-42/43 C-31/68 CREDIT-006 |
| 재탐색; 같은 quote에 양쪽 동의/유효 상태 | rematch:round/team/consumed quote; 각 A -n, 함께 커밋·중복 quote 방지 | 7일 첫 20C/24h, 둘째 40C/72h | 기능 유지, 수치/상한/기회 세대 PENDING_DECISION OD-01/04 F-33 C-57/68 CREDIT-008 |
| 모의 활동·무료 후속(현행 별도), 참여자 | activity_credit:proposal/version+account, - 또는 no-op; reversal original | 2C/0C | UNDECIDED OD-06/12, F-46/43 C-68 CREDIT-009; 신규 baseline으로 자동 이식 금지 |
| 4인 최신 동의+일정 유효+예치 가능 | hold_batch:version, 각 HOLD(-n,+n) | 기존 개인 20C | Q5 원자성 확정, 수치 PENDING_DECISION OD-04 F-39/40 C-29/30 CREDIT-010/011 |
| 정상 참석 최종 판정, 본인 hold | settle:hold, RETURN(+n,-n) | stored amount | Q7 확정, 판정 세부 OD-10 F-40/42 C-30/31 CREDIT-013 |
| 노쇼 확정, 본인 hold | 같은 settle:hold, FORFEIT(0,-n), 최초 종결 유일 | 추가 A 차감 0, hold 원액 | Q7 확정, 귀속·판정 OD-04/10 F-40/42 C-30/31 CREDIT-014 |
| 취소/만료/안전, 이의/정정·운영 승인 | approved decision → 동일 settle 또는 correction:original entry, +/− vector | 원액 반환; legacy 조건부 72h·7일 이의, 운영 reversal | PENDING_DECISION OD-04/10/22 F-40/43 C-30/41 CREDIT-012/015/016 |
| 시간 만료/임의 조정 | 신규 자동 TTL 없음; 정책 채택 전 no-op; 읽기 창 ≠ TTL | 20건/신뢰 표시 180일 | PENDING_DECISION OD-04/13/14, F-43 C-41/68 CREDIT-017 |

CREDIT-001/018/019는 산출·조회·인가 규칙, CREDIT-020 폐기(D-08)이며 보상 사건이 아님. 정책 version 변경이 이전 hold 금액/분개를 변경하지 않는다. 지급 이벤트와 출석/반환 정산은 별 operation(지급 미승인/실패로 반환 실패시키지 않음), durable event retry로 처리. 실제 분개·정책 SQL 미작성.
