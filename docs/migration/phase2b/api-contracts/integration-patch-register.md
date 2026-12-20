# B4(2B-03) B2/B5 통합 패치 레지스터

- 기준선: `origin/main` `83f239e13935ee7e1f35c47f7fff6e8676a90cb5` (PR #73 B5 병합; PR #72 B2, PR #71 B4, PR #70 B9/B3, PR #69 Q1~Q10, PR #68 B1 병합)
- 상태: **INTEGRATED / CODEX_REVIEW_PENDING**. 공식 B4 COMPLETE가 아니며 Gate 2 GO를 선언하지 않는다.
- 입력: [B2 b4-review-results](../state-concurrency/b4-review-results.md), [B2 transaction-boundaries](../state-concurrency/transaction-boundaries.md), [B2 transitions.json](../state-concurrency/transitions.json), [B5 b4-review-results](../credit-ledger/b4-review-results.md), [B5 transaction-concurrency](../credit-ledger/transaction-concurrency.md), [B5 ledger-schema](../credit-ledger/ledger-schema.md), [B9 disclosure-matrix](../privacy/disclosure-matrix.md), [B3 pending-security-decisions](../security/pending-security-decisions.md).
- 집계 방식: 91건은 원본 행 수가 아니라 통합 측 그룹핑이다. B5 IDEM 문단은 7건으로 분할했고, CONFLICT 3건(B2-V02/B5-I07/B5-V02)은 동일 RTD-01 사안의 출처별 기록이며, OUT_OF_SCOPE 중 B2-V05/B5-V05는 REV 범위 기록이다. APPLIED는 합의된 계약 반영을 뜻하고 잔여 의존성은 별도 열에 있다.
- 상태 의미: `APPLIED`=합의된 기술 결정을 계약에 반영함(잔여 의존성은 별도 열에 기록), `ALREADY_SATISFIED`=기존 계약이 이미 충족, `CONFLICT`=B2/B5 또는 기존 계약과 미합의 충돌로 Codex 결정 분리, `PENDING_DEPENDENCY`=타 패키지 설계 대기, `PENDING_DECISION`=Owner/정책 결정 대기, `OUT_OF_SCOPE`=이번 통합 범위 밖으로 소유자 이관 유지.
- 집계: 전체 91건 (B2 45건, B5 46건) — APPLIED 75, ALREADY_SATISFIED 1, CONFLICT 3, PENDING_DEPENDENCY 4, PENDING_DECISION 5, OUT_OF_SCOPE 3.
- API별 patch 연결은 [api-catalog.json](api-catalog.json) 각 API의 `b2_b5_integration.patch_ids`와 [traceability.json](traceability.json)에 기계 판독 형태로 기록했다.

## B2↔B5 충돌 식별 (반영 전 대조)

| # | 충돌·쟁점 | B2 | B5 | 통합 처리 |
|---|---|---|---|---|
| X-01 | 실패 receipt 저장 | 조건부 재시도 오류를 결과 레코드에 영구 캐시하지 않음 | definitive error 제한 저장·transient 미저장 통일 제안(B4/B2 합의 필요 명시) | **CONFLICT**. 저장 정책을 확정하지 않고 [remaining-technical-decisions.md](remaining-technical-decisions.md) RTD-01로 분리. 기존 멱등 표의 '도메인 오류 동일 키 반환' 서술은 미확정으로 표시 |
| X-02 | 오류 우선순위 | 형식·인증 → 인가 → replay/hash → 시간/종료 → 버전 → 상태·정책 → 업무 제약 제안 | 동일 순서, 최종 clock 가드는 모든 잠금 후 | 합의로 반영. 세부 동순위·HTTP status는 RTD-03 |
| X-03 | 성공 replay와 기한 | 권한 철회 후 과거 payload 반환 금지, 인가 후 성공 재생 | 유효한 이전 성공 조회는 deadline보다 앞서지만 현재 인가 이후 | 합의로 반영: 현재 인가 재검사 → 성공 replay → deadline/state 검사 |
| X-04 | IDEM-06 dedupe | 동일 조건 버전 고정 dedupe는 합법 재진입도 막음 | canonical operation은 업무 단위 dedupe | 진행 엔트리 상태 기준 dedupe로 반영, 새 라운드 같은 조건 재사용 허용 |
| X-05 | IDEM-07 투표 수정 | 동일 키 상이 집합 422, expected ballot revision | 동일 key payload 충돌 422 일반 원칙 | 합의로 반영. 기존 표의 upsert 허용 여지 제거 |
| X-06 | CREDIT-02 client key | 단독 공개 예치 쓰기 제거 제안 | IDEM-11 client key를 APPT-02로 이동, 내부 batch | 합의로 반영. CREDIT-02는 내부 batch 계약 |
| X-07 | 정산 key | 반환·몰수 공통 terminal CAS | settle:hold 공통, 방향을 key에 넣지 않음 | 합의로 반영. 이유별 key 폐기 |
| X-08 | APPT-02 decline | decline semantics PD-06, 허용 전이에서 제외 | 취소·이의는 별도 정책(B5-PD-03~06) | decline을 정책 자리로 격리해 POLICY_NOT_DECIDED, 동의 전이만 활성화 |
| X-09 | 일정 범위 | 반개구간 `[start,end)` 제안, PD-05 승인 필요 | B2 제안을 schema 후보로 수락, B5-PD-08 | 후보로만 기록하고 확정하지 않음. ends_at/지속시간 정책은 PENDING_DECISION |
| X-10 | 정수 직렬화 | 명시 없음 | signed bigint, 2^53-1 초과 시 decimal string은 B4 확정으로 이관 | 확정하지 않고 RTD-04로 분리. 계약은 논리 정수 타입 유지 |
| X-11 | account guard tombstone | epoch·guard 직렬화 | 삭제 후 durable tombstone, B3/B9 합의 전 PENDING_DEPENDENCY | 의존성으로 유지(DEP-B3-01/DEP-B9-03 공동) |
| X-12 | worker claim/lease | claim/lease와 business CAS 분리 | claim TX 분리, commit 후 ack, lease는 B6 | 원칙만 반영, lease/backoff 수치는 B6 의존 |

## B2 패치 (PR #72)

| Patch ID | Source·근거 | 대상 API/Contract/Rule/INV | 기존 계약 | 변경 내용 | 관련 REV | 반영 상태 | 잔여 의존성 |
|---|---|---|---|---|---|---|---|
| B2-P01 | PR #72 b4-review-results API표 | IDN-05, IDN-06, IDN-07, IDN-08 | 가입 의도·동의·확정 분리, capability 반환 | invite_ref는 의도 재개에만 바인딩; 필수 정책 버전 재검사와 가입 커밋 원자성, 네 상태 capability 유지 명시 | REV-04 | APPLIED | 정책 버전 게시·재동의 세부 B3/슬라이스 |
| B2-P02 | PR #72 b4-review-results API표 | IDN-09, IDN-10, IDN-11, OPS-11 | PASS 시도·결과·상태 조회 | provider correlation·attempt_id·account epoch 서버 바인딩; 외부 검증과 DB 반영 분리, 늦은 시도 덮어쓰기 금지 | REV-01/04 | APPLIED | OD-03 세부, 공급자 운영 UNKNOWN |
| B2-P03 | PR #72 b4-review-results API표 | IDN-12, IDN-13, OPS-02, IDN-15, IDN-17, OPS-05 | 얼굴 제출·조회·검토, 전화 변경, 사진 변경, 제한 심사 | 기대 attempt/revision과 account guard; 인증 원본 인가와 공개 사진 분리 | REV-04/06 | APPLIED | PD-09 사진·전화 변경과 재검증/강등 순서 |
| B2-P04 | PR #72 b4-review-results API표 | TEAM-01, TEAM-02, TEAM-03, TEAM-05 | 초대 발급·발송·미리보기·배치 관리 | 링크·발송 상태 변경과 preview 분리; 배치·초대 revision, 만료 사전 확인, 발송 의도 DB 커밋 후 비동기 처리; 미선택 종료 자리 TEAM-05에 POLICY_NOT_DECIDED | REV-04 | APPLIED | PD-01 발급/재발급·미선택, B3 열거 방어·PSD-07 |
| B2-P05 | PR #72 b4-review-results API표 | TEAM-04 | 명시 수락/거절, 상한 사전 안내 | 수락은 acceptance_id만 생성하고 활성 슬롯 미점유; invite generation·invitee·상태·서버 시각 잠금 후 검증 | REV-01/04 | APPLIED | 구 링크 오류 상세 B3 조율 |
| B2-P06 | PR #72 b4-review-results API표 | TEAM-06, TEAM-08, TEAM-09, TEAM-10 | 수락자·대기·팀 목록/상세 조회 | 승인 스코프 조회, 선택 대기와 활성 Team 수 분리 표기 | REV-04 | APPLIED | PD-01 미선택 통지 |
| B2-P07 | PR #72 b4-review-results API표 | TEAM-07 | 수락자 선택, 양쪽 상한 원자 검사 | acceptance_id·batch 확인, 양쪽 슬롯 잠금·중복 쌍·선택 소비·Team 원자화; 성공 재생 team_id; 배치 전체를 닫지 않음 | REV-01/03/04 | APPLIED | 구현 경합 테스트 후속 |
| B2-P08 | PR #72 b4-review-results API표 | TEAM-11, TEAM-12, TEAM-13 | 팀 프로필·해체·기존 친구 팀 구성 | team_id·필요 revision; 해체는 membership+quota 변경, 기존 Group 참조 보존; FRIEND 경로도 명시 수락/선택과 TEAM-07 원자성 공통 | REV-04 | APPLIED | PD-01/02 라운드 후처리·친구 UX |
| B2-P09 | PR #72 b4-review-results API표 | COND-01, COND-02, COND-03 | 조건 초안·조회·승인/반려 | 기반 버전·현재 초안·적용 버전 DTO 분리; 새 버전+작성자 승인 원자, 승인 버전 명시; 반려 후행 상태는 PD-04 정책 자리 | REV-03/04 | APPLIED | PD-04 반려 semantics |
| B2-P10 | PR #72 b4-review-results API표 | COND-04, COND-05 | 매칭 시작·라운드 일정 조회 | 두 사람 capability, expected condition version, 목표 round/서버 진입 세대; 동일 진행 엔트리는 기존 결과 반환, 새 라운드 같은 조건 재사용; 다른 진행 엔트리 충돌 INVALID_STATE | REV-03/04 | APPLIED | PD-04 라운드 정책·진입 세대 |
| B2-P11 | PR #72 b4-review-results API표 | MATCH-01, MATCH-02, MATCH-03, MATCH-05 | 라운드·후보·사진·결과 조회 | team/round/candidate 스코프와 후보 세대/수명 인가; 마감 후 신규 사진 발급 금지; MATCH-05 조회 유지, 개설은 OPS-09/내부 워커 | REV-04/06 | APPLIED | PSD-04 signed URL 방식, PD-04 후보 정책 |
| B2-P12 | PR #72 b4-review-results API표 | MATCH-04, MATCH-06, MATCH-07, CREDIT-05 | 투표·철회·재탐색·차감 | 투표 expected ballot revision과 선택 집합, VERSION_CONFLICT 추가; 동일 키 상이 집합 422, 마감 후 수정 불가 | REV-02/03/04 | APPLIED | PD-04 철회/재탐색·quote, B5 차감 원자성은 B5-P05와 공동 |
| B2-P13 | PR #72 b4-review-results API표 | OPS-03, OPS-09 | 라운드 운영·생명주기 워커 | 마감·배정·만료 액션 분리, round/group/invite ID+세대/기한 dedupe; 미선택 종료 미결정 시 worker 작업 미생성; 배정 팀별 slot 2건 | REV-01/03/08 | APPLIED | B3/PD-04 강제 마감 범위, B6 lease |
| B2-P14 | PR #72 b4-review-results API표 | GROUP-01~GROUP-07 | Group 조회·채팅·Moment·탈퇴·생명주기 | lifecycle/멤버십 권한과 epoch, publish 단계 재검사; 종료 시 채팅·Moment 차단; 자동 최종 종료 자리에 GROUP-06 POLICY_NOT_DECIDED, 종료 권한 미부여; 작업별 action/target 키 분리 | REV-04/06 | APPLIED | B3/B9/PD-03/07 메타·탈퇴 후 공개 범위 |
| B2-P15 | PR #72 b4-review-results API표 | APPT-01 | 약속 제안/수정 | expected_version 조건부 변경, forming·기한 가드; 일정 사전 확인은 안내로 한정, 하드 충돌은 APPT-02 최종 쓰기 판정 | REV-03/04 | APPLIED | PD-05 일정 범위 |
| B2-P16 | PR #72 b4-review-results API표 | APPT-02, APPT-03, CREDIT-02 | 약속 동의·조회·예치 | appointment_version_id·operation ID; decline semantics PD-06로 허용 전이에서 제외; 일반 동의 중간 상태, 네 번째는 B5와 최종 확정, 실패 시 해당 동의·예약·전원 예치 rollback; 단독 공개 예치 쓰기 제거; 기한·만남·확정 시각 분리 | REV-01/04/05 | APPLIED | PD-06 decline, B5-P02/P09와 공동 |
| B2-P17 | PR #72 b4-review-results API표 | APPT-04, APPT-05, CREDIT-03 | 체크인·참석 조회·정산 | 체크인 attempt/확정 버전·판정 revision; 내부 판정 이벤트 명세 연결; 결과 없으면 pending, 정산 pending/settled 분리; 위치 raw 재생값 제외 | REV-04/05 | APPLIED | PD-06/09 판정·증빙 |
| B2-P18 | PR #72 b4-review-results API표 | APPT-06, CREDIT-04 | 취소·재약속·이의 정책 자리 | 정책 slot 유지, 식별자 정합화만 적용; 취소·재약속·이의와 판정 권한·예약·정산 파급은 미확정 | REV-04/05 | PENDING_DECISION | PD-06, B5-PD-03~06 |
| B2-P19 | PR #72 b4-review-results API표 | AFFIN-01~AFFIN-04 | 호감·Friendship·관계 조회·해제 | 공동 만남 근거 ID와 대상, 순서 없는 쌍 직렬화; 호감 방향 비공개; 기존 관계 조회는 Group 종료와 독립 | REV-04 | APPLIED | PD-08 해제·차단 |
| B2-P20 | PR #72 b4-review-results API표 | PRIV-01, PRIV-02, OPS-10 | 삭제 요청·상태/취소·삭제 워커 | 삭제 request_id·epoch; 접수/철회/집행 조건부 갱신, 물리 작업 독립 | REV-04/06 | APPLIED | PD-10 유예·노출, PSD-11 |
| B2-P21 | PR #72 b4-review-results API표 | SAFETY-01, SAFETY-04 | 신고·지인 차단 | 쓰기 스코프와 account guard 규약 연결; 재시도 결과에 상대 관계·일치 대상 비노출 | REV-06 | PENDING_DEPENDENCY | B3 공동 확정, PSD-09 전파 의도 |
| B2-I01 | PR #72 IDEM scope표 | IDEM-01/02/03 (TEAM-04/07/12) | (계정,액션,키) 후보 | target invitation/acceptance/team; 도메인 보호 키 초대·응답자, 소비 acceptance_id, 해체 상태 CAS | REV-02 | APPLIED | receipt TTL·transport RTD |
| B2-I02 | PR #72 IDEM scope표 | IDEM-04/05/06 (COND-01/03/04) | (계정,액션,키) 후보 | target team; 기반 버전, (버전,승인자), (round,team)과 현재 엔트리 상태; 기대 버전은 payload 포함; IDEM-06 동일 조건 버전 고정 dedupe로 합법 재진입 차단 금지 | REV-02 | APPLIED | receipt TTL RTD |
| B2-I03 | PR #72 IDEM scope표 | IDEM-07/08 (MATCH-04, OPS-09) | 투표 upsert·배정 dedupe | (round,team) ballot revision, 내부 (round,정렬 쌍) 두 (round,team) 점유 슬롯; 동일 키 상이 집합 허용 여지 제거 | REV-02 | APPLIED | — |
| B2-I04 | PR #72 IDEM scope표 | IDEM-09/10/11 (APPT-02, CREDIT-02) | 동의·성립·예치 dedupe | group/내부 (group,version)/내부 operation ID; B5 영속 예치 키와 연결 | REV-01/02 | APPLIED | B5-P02와 공동 |
| B2-I05 | PR #72 IDEM scope표 | IDEM-12/13/14 (CREDIT-03, APPT-04) | 반환/몰수 사유별 dedupe 후보 | 정산 intent 공통 terminal CAS·판정 revision, 체크인 attempt ID | REV-02/05 | APPLIED | B5 settle:hold와 공동 |
| B2-I06 | PR #72 IDEM scope표 | IDEM-15/16/17 (AFFIN-01, PRIV-01, OPS 워커) | 쌍·계정·작업 dedupe | 대상+근거 활성 쌍 UNIQUE, 삭제 epoch, 작업 claim과 비즈니스 CAS 분리 | REV-02/08 | APPLIED | B6 lease/backoff |
| B2-R01 | PR #72 TEAM 규칙표 | TEAM-001, TEAM-002 → AFFIN-03/TEAM-13, TEAM-01/02 | 규칙 참조 없음 | 관계 유형 분리, 단일 링크 가정을 배치에 적용하지 않음; 규칙 참조 연결 | REV-04 | APPLIED | domain_only 증거 수준 보존 |
| B2-R02 | PR #72 TEAM 규칙표 | TEAM-003~005 → TEAM-03/04/05 | 규칙 참조 없음 | 유효 기간·명시 응답 유지, 수락의 연결/Team 자동 생성 제거 | REV-04 | APPLIED | PD-01 |
| B2-R03 | PR #72 TEAM 규칙표 | TEAM-006~008 → TEAM-07/13, TEAM-11, TEAM-12/AFFIN-04 | 규칙 참조 없음 | 팀 선택·프로필·독립 생명주기 연결 | REV-04 | APPLIED | PD-02/08 |
| B2-R04 | PR #72 TEAM 규칙표 | TEAM-009, TEAM-010 → MATCH-02, COND-01 | 규칙 참조 없음 | 안전과 조건 분리, 개인 조건·정확 GPS 배제 | REV-04 | APPLIED | PD-04 점수 정책 |
| B2-R05 | PR #72 TEAM 규칙표 | TEAM-011, TEAM-012 → COND-01/03/04 | 규칙 참조 없음 | 승인과 진입 분리, 새 버전 무효화·라운드 스냅샷 유지 | REV-04 | APPLIED | — |
| B2-R06 | PR #72 TEAM 규칙표 | TEAM-013, TEAM-014 → MATCH-01/02, OPS-03 | 규칙 참조 없음 | 준비/후보 필터 연결 | REV-04 | APPLIED | PD-04 상한·성분·큐 |
| B2-R07 | PR #72 TEAM 규칙표 | TEAM-015~017 → MATCH-04/05, OPS-09 | 규칙 참조 없음 | 교체·교집합·상호 선택·중복 배정 차단 연결 | REV-04 | APPLIED | PD-04 최적화 |
| B2-R08 | PR #72 TEAM 규칙표 | TEAM-018~020 → OPS-09/MATCH-05/07 | 규칙 참조 없음 | 개설 원자화 연결 | REV-04 | APPLIED | PD-04 미배정·재고려 분류 |
| B2-R09 | PR #72 TEAM 규칙표 | TEAM-021~023 → MATCH-07/CREDIT-05, MATCH-06/OPS-09 | 규칙 참조 없음 | quote·수명 연결 | REV-04/05 | APPLIED | PD-04/B5 비용·재신청 정책 |
| B2-R10 | PR #72 TEAM 규칙표 | TEAM-024~026 → MATCH-01/02/03/05, TEAM-07/COND-04/OPS-09 | 규칙 참조 없음 | team scope·데이터 잠금, 공유 구성원 제외 연결 | REV-04 | APPLIED | — |
| B2-R11 | PR #72 TEAM 규칙표 | TEAM-027 → CREDIT-07 | 규칙 참조 없음 | RETIRE, 현금 경로 재현 제외 연결 | REV-05 | APPLIED | R-04 실제 폐쇄와 구분 |
| B2-R12 | PR #72 TEAM 규칙표 | TEAM-028, TEAM-029 → TEAM-07/12, COND-04/IDN-08 | 규칙 참조 없음 | 상한/해체, 양쪽 PASS·얼굴 연결 | REV-04 | APPLIED | — |
| B2-V01 | PR #72 REV표 | REV-01 | 트랜잭션 경계 미확정 | 슬롯 원자 카운트는 TEAM-07, 배정 슬롯 2개와 Group 개설 동일 RPC, APPT-02 확정과 CREDIT-02 동일 DB 트랜잭션 요구 반영 | REV-01 | APPLIED | B3/구현 검증 PENDING_DEPENDENCY |
| B2-V02 | PR #72 REV표 | REV-02 | 멱등 scope·충돌 미확정 | actor/action/target/key와 영속 dedupe 구분, IDEM-07 상이 payload 허용 제거, IDEM-06 재진입 보호 반영; 실패 receipt 저장은 B5와 미합의 | REV-02 | CONFLICT | RTD-01 실패 receipt, TTL·transport·B6 key |
| B2-V03 | PR #72 REV표 | REV-03 | 직렬화 지점 미확정 | C01~C18 관측 순서·기대상태·오류를 계약에 연결 | REV-03 | APPLIED | 일정 정책·해체 UX PENDING_DECISION, 실행 증거 후속 |
| B2-V04 | PR #72 REV표 | REV-04 | 전이 정합성 미확정 | API 선행/후행·식별자와 전이표 TR-01~51 대조 반영 | REV-04 | APPLIED | PD 항목·R-24로 계약 동결 불가 |
| B2-V05 | PR #72 REV표 | REV-05~08 | B5/B3/B9/B4 나머지 | B2 범위 밖으로 각 소유자 이관 유지 | REV-05~08 | OUT_OF_SCOPE | B5·B3/B9·Codex |
| B2-V06 | PR #72 R-24 절 | AS-IS 584행, segment_overapprox 448 | 위치 확정 405/미확정 43, 응답 UNKNOWN 157 | 목표 전이와 AS-IS 공백 구분; friend_group/friend_commitment 등 세그먼트 근거를 DTO 확정으로 승격하지 않음 | REV-04 | PENDING_DEPENDENCY | R-24 동결 조건 열림, 담당 슬라이스 증거 연결 |

## B5 패치 (PR #73)

| Patch ID | Source·근거 | 대상 API/Contract/Rule/INV | 기존 계약 | 변경 내용 | 관련 REV | 반영 상태 | 잔여 의존성 |
|---|---|---|---|---|---|---|---|
| B5-P00 | PR #73 b4-review-results 공통 | CREDIT/APPT/MATCH/OPS/PRIV 공통 | 서버 도출·replay·오류 details 원칙 부분 명시 | 서버 도출 actor/amount/source/IDs, version+opaque operation ref, timeout 동일 키 replay와 현재 인가, 다른 key 동일 논리 event durable dedupe, 타인 잔액·증거·원장 PK 비노출, INSUFFICIENT_CREDITS 본인 required/available만 | REV-02/05/06 | APPLIED | 전용 receipt 조회 endpoint 신설 여부는 RTD, 기존 상태 조회로 대체 |
| B5-P01 | PR #73 API표 | CREDIT-01 | wallet{balance,escrow_held}, entries amount | available/held/total/ledger_revision, signed delta_available/delta_held, reason, redacted ref, seq/cursor, 동일 snapshot·페이지 watermark | REV-05 | APPLIED | 정수 직렬화 RTD, 보존 PSD-11 |
| B5-P02 | PR #73 API표 | CREDIT-02 | per-user 예치 요청/응답 | 내부 batch appointment_id/appointment_version_id/participants[4]/policy_version_id/batch_operation_id, 서버 금액, all_held or failure, 성공 4 entries/holds·부분 0, APPT-02 원자, own-only escrow read; IDEM-11 client key APPT-02로 이동 | REV-01/02/05 | APPLIED | 정책 수치 OD-04 |
| B5-P03 | PR #73 API표 | CREDIT-03 | escrow_id+outcome 클라이언트성 요청 | intent_id만 입력, version/revision/hold/판정 서버 reload; settlement operation_ref/state/settled_at 내부, pending/blocked status; RETURN/FORFEIT 공통 key, 추가 available debit 없음; 상충 시 ESCROW_ALREADY_SETTLED, 같은 결과 replay, stale no-op | REV-02/05 | APPLIED | 판정 정책 PD-06 |
| B5-P04 | PR #73 API표 | CREDIT-04 | 이의 제출 자리 | submit/state 분리, 제출 idempotency_key 필수·조회 없음, hold_id+version/review revision+request_ref, statement 제한 저장·로그 금지, 승인 전 POLICY_NOT_DECIDED, 본인 상태/결론만 | REV-05 | PENDING_DECISION | B5-PD-06 이의 정책 |
| B5-P05 | PR #73 API표 | CREDIT-05, MATCH-07 | quote·동의·차감 혼합 | quote 조회 read와 consent write 분리; write quote+team+round+generation+key, 동일 terms 양쪽 동의, 내부 batch 원자 차감+재진입, generation당 consumed quote 1건, cost+policy_version+expires, 자기 결과만 | REV-02/05 | APPLIED | 수치·세대 OD-01/04, CREDIT-009 조건부 제외 |
| B5-P06 | PR #73 API표 | CREDIT-06 | user supplied reason/source/amount 가능 | immutable internal event, policy snapshot, account, cap bucket, event time 서버 도출; granted/cap_reached/not_enabled, no-op entry_ref 없음; 정책 version은 key 아님, 계정별 cap 합산 | REV-05 | APPLIED | OD-04/06/10/12 이벤트 채택·수치 |
| B5-P07 | PR #73 API표 | CREDIT-07 | RETIRED 자리 | cash endpoint/PortOne 결제 분기 부재 검증 자리 유지, legacy retired 표면만 ACTION_RETIRED, PASS 공유는 별 신원 API | REV-05 | ALREADY_SATISFIED | 실제 객체 폐쇄 B8/C4, R-04 |
| B5-P08 | PR #73 API표 | APPT-01 | 제안 버전·동의 초기화 | appointment_id/version_id+base_version, end/range/approved duration 자리, consent reset, formed 수정 금지·교체 별 policy | REV-05 | APPLIED | OD-01/PD-05 범위·지속시간 |
| B5-P09 | PR #73 API표 | APPT-02 | 동의+예치 성립 | version_id+version+group_id+key, 마지막 동의 atomic batch, formed only with all holds, 실패 시 last consent 포함 rollback·기존 동의 유지, own hold/operation ref+group formed state, 타인 escrow 비노출, ACCESS_REVOKED/INVALID_STATE 보강 | REV-01/05 | APPLIED | PD-05/06 |
| B5-P10 | PR #73 API표 | APPT-03 | 약속 상태 조회 | version_id/deadline/formed+actor-only escrow summary/receipt status, 타인 hold 없음, Group 종료 후 일반 접근 제한·own wallet receipt 별 권한 | REV-05/06 | APPLIED | B9 종료 후 본인 범위 |
| B5-P11 | PR #73 API표 | APPT-04 | 체크인 제출 | version_id, server checkin attempt_id/nonce binding, GPS transient only, checked_in≠final attended, 판정+intent 동일 transaction·별 settle worker, version mismatch/state conflict 보강 | REV-05 | APPLIED | PSD-08 수치·PD-09 |
| B5-P12 | PR #73 API표 | APPT-05 | 참석·만남 조회 | meeting_confirmed 독립, actor settlement pending/applied, 판정 revision 내부 only, 반환/몰수 방향 클라이언트 결정 불가 | REV-05 | APPLIED | 부분 참석 PD-06 |
| B5-P13 | PR #73 API표 | APPT-06, CREDIT-04 | 취소·이의 자리 | appointment/version/hold/request identity와 cancel/reschedule vs dispute scope 구분, 신청≠승인, 정책 전 자동 전이 금지 | REV-05 | PENDING_DECISION | B5-PD-03~06 |
| B5-P14 | PR #73 API표 | APPT-07 | 교통 조건부 계약 | C-69 범위 밖, 신규 Credit posting과 분리 유지 | REV-05 | OUT_OF_SCOPE | OD-06/12 채택 여부 |
| B5-P15 | PR #73 API표 | OPS-06 | 이의 심사 | dispute/hold/version/decision revision, actor scoped reviewed authorization, idempotency key, approved code+reason ref, correction original entry unique, arbitrary mint/partial 정책 전 금지, stale reject, raw evidence 비노출 | REV-05/06 | PENDING_DECISION | OD-10/04/22 정정 정책·권한 |
| B5-P16 | PR #73 API표 | PRIV-01, PRIV-02 | 삭제 요청·상태 | delete epoch, 신규 posting revoke, 미정산 obligation 상태만 disclosure, 원장/타인 보존 | REV-05/06 | APPLIED | 기간·재가입 B9/PSD-11, INV-29 |
| B5-I01 | PR #73 IDEM 문단 | IDEM-09/10 (APPT-02) | 동의·성립 dedupe | last consent key와 batch identity 구분 | REV-02 | APPLIED | — |
| B5-I02 | PR #73 IDEM 문단 | IDEM-11 (CREDIT-02) | 예치 client key | batch+per hold UNIQUE, client key는 APPT-02 | REV-02 | APPLIED | — |
| B5-I03 | PR #73 IDEM 문단 | IDEM-12/13 (CREDIT-03) | 이유별 정산 key | 같은 first settlement key settle:hold, stale revision no-op, correction 별 승인 identity | REV-02 | APPLIED | — |
| B5-I04 | PR #73 IDEM 문단 | IDEM-14 (APPT-04) | 체크인 dedupe | 체크인 attempt와 판정 intent 분리 | REV-02 | APPLIED | — |
| B5-I05 | PR #73 IDEM 문단 | IDEM-16 (PRIV-01) | 삭제 dedupe | deletion guard epoch | REV-02 | APPLIED | — |
| B5-I06 | PR #73 IDEM 문단 | IDEM-17 (워커) | worker dedupe | worker lease와 terminal CAS 분리 | REV-02/08 | PENDING_DEPENDENCY | B6 lease/backoff/ack |
| B5-I07 | PR #73 IDEM 문단 | 실패 receipt·TTL·payload 충돌 | 잔액부족 영구 캐시와 조건부 retry 금지 충돌 | definitive error 제한 저장·transient 미저장·새 의도 새 key 통일 제안, 동일 key 상이 payload 422, TTL 후 operation fingerprint 일치 요구까지만 기록하고 저장 정책은 미확정 | REV-02 | CONFLICT | RTD-01/02 Codex 결정 |
| B5-R01 | PR #73 CREDIT 규칙표 | CREDIT-001 → CREDIT-01/02/03/05/06 | 규칙 참조 없음 | 단일 계정·합·dedupe·nonnegative, legacy debt 미승계 연결 | REV-05 | APPLIED | BL-01~03 |
| B5-R02 | PR #73 CREDIT 규칙표 | CREDIT-002 → CREDIT-06, TEAM formation event | 규칙 참조 없음 | 환영 생애 1회 연결 | REV-05 | APPLIED | 지급 시점 PENDING_DECISION |
| B5-R03 | PR #73 CREDIT 규칙표 | CREDIT-003 → CREDIT-06 | 규칙 참조 없음 | legacy 보상 연결 | REV-05 | APPLIED | 유지 범위 OD-12 |
| B5-R04 | PR #73 CREDIT 규칙표 | CREDIT-004 → CREDIT-06 | 규칙 참조 없음 | 첫 상호교류 cap 연결 | REV-05 | APPLIED | cap policy OD-04 |
| B5-R05 | PR #73 CREDIT 규칙표 | CREDIT-005 → CREDIT-06 | 규칙 참조 없음 | mission id 연결 | REV-05 | APPLIED | 보상/채택 OD-06/04/10 |
| B5-R06 | PR #73 CREDIT 규칙표 | CREDIT-006 → APPT-04/05, CREDIT-06 | 규칙 참조 없음 | verified attendance/repeat 연결 | REV-05 | APPLIED | cap policy |
| B5-R07 | PR #73 CREDIT 규칙표 | CREDIT-007 → CREDIT-06 | 규칙 참조 없음 | memory event 연결, Moment 확대 금지 | REV-05 | APPLIED | 채택 OD-06/04 |
| B5-R08 | PR #73 CREDIT 규칙표 | CREDIT-008 → MATCH-07/CREDIT-05 | 규칙 참조 없음 | same quote pair atomic 연결 | REV-05 | APPLIED | 수치 OD-04 |
| B5-R09 | PR #73 CREDIT 규칙표 | CREDIT-009 → CREDIT-05/06 conditional only | 규칙 참조 없음 | 모의 활동 지출은 신규 재탐색과 동일하지 않아 조건부 범위에서 제외, 규칙 참조 미연결 유지 | REV-05 | PENDING_DECISION | 별 채택/API 필요 OD-06/12 |
| B5-R10 | PR #73 CREDIT 규칙표 | CREDIT-010 → APPT-01/02, CREDIT-02 | 규칙 참조 없음 | version/consent 연결 | REV-05 | APPLIED | — |
| B5-R11 | PR #73 CREDIT 규칙표 | CREDIT-011 → APPT-02/03, CREDIT-02 | 규칙 참조 없음 | batch atomic, Q5가 per-user partial 대체 | REV-05 | APPLIED | — |
| B5-R12 | PR #73 CREDIT 규칙표 | CREDIT-012 → APPT-06/03, CREDIT-03 | 규칙 참조 없음 | cancellation/expiry 연결 | REV-05 | APPLIED | 정책 PENDING_DECISION |
| B5-R13 | PR #73 CREDIT 규칙표 | CREDIT-013 → APPT-04/05, CREDIT-03/06 | 규칙 참조 없음 | server judgment/return과 grant 분리 연결 | REV-05 | APPLIED | — |
| B5-R14 | PR #73 CREDIT 규칙표 | CREDIT-014 → CREDIT-03, OPS-06 | 규칙 참조 없음 | final no show+settle 연결 | REV-05 | APPLIED | 귀속 OD-04 |
| B5-R15 | PR #73 CREDIT 규칙표 | CREDIT-015 → CREDIT-04/03, OPS-06, APPT-06 | 규칙 참조 없음 | dispute/review/correction 연결 | REV-05 | APPLIED | 정책 PENDING_DECISION |
| B5-R16 | PR #73 CREDIT 규칙표 | CREDIT-016 → OPS-06, CREDIT-01 | 규칙 참조 없음 | approved reversal, negative guard 연결 | REV-05 | APPLIED | — |
| B5-R17 | PR #73 CREDIT 규칙표 | CREDIT-017 → CREDIT-01/06, PRIV-01 | 규칙 참조 없음 | observed no TTL 연결 | REV-05 | APPLIED | retention·event policy pending |
| B5-V01 | PR #73 REV표 | REV-01 | 예치 경계 미확정 | APPT-02/CREDIT-02 batch 단일 DB transaction, 일정 먼저·마지막 동의 rollback, 독립 CREDIT-02 mutation 없음 반영 | REV-01 | APPLIED | B3/구현 PENDING_DEPENDENCY |
| B5-V02 | PR #73 REV표 | REV-02 | 정산 key·receipt 미확정 | IDEM-10/11 내부 batch, IDEM-12/13 settle:hold 공통+unique hold/판정 revision, receipt hash/TTL 독립까지 반영 | REV-02 | CONFLICT | 실패 cache/TTL RTD, B6 lease |
| B5-V03 | PR #73 REV표 | REV-03 | 경합·오류 우선순위 미확정 | TX-01~16 직렬화·error precedence·rollback/retry 연결 | REV-03 | APPLIED | 실제 경합/장애 테스트 C4/6-4, 정책 PENDING_DECISION |
| B5-V04 | PR #73 REV표 | REV-05 | 원장 계약 정합성 미확정 | CREDIT-01~07 DTO·권한·operation 정합화, BL-01~09 연결 | REV-05 | PENDING_DEPENDENCY | R-04/DEP-G1-01, 귀속·OD-04/10 |
| B5-V05 | PR #73 REV표 | REV-04/06~08 | B2/B3/B9/B6 범위 | 관련 edge만 이관, 전체 B4 동결 미판정 유지 | REV-04/06~08 | OUT_OF_SCOPE | 각 소유자 |

## 집계 대조

| 항목 | 통합 전 | 통합 후 | 비고 |
|---|---:|---:|---|
| TO-BE API | 105 | 105 | 추가·통합·폐기 없음. CREDIT-02는 공개 mutation에서 내부 batch로 성격 변경, 전용 receipt 조회 endpoint는 신설하지 않음(RTD) |
| design_status CONFIRMED/PROPOSED/PENDING_DEPENDENCY/PENDING_DECISION | 8/31/37/29 | 7/32/28/38 | B2/B5가 유일 차단이던 9건을 재배치: CREDIT-02→PROPOSED, TEAM-12·COND-04·MATCH-05·MATCH-06·APPT-01·APPT-02·CREDIT-03·CREDIT-05→PENDING_DECISION(정책 잔여가 지배적 차단), COND-03 CONFIRMED→PENDING_DECISION(반려 전이 PD-04) |
| TEAM 규칙 API 연결 | 0/29 | 29/29 | B2 연결 제안 반영. 증거 수준(domain_only)은 승격하지 않음 |
| CREDIT 규칙 001~017 API 연결 | 0/17 | 16/17 | CREDIT-009는 조건부 제외로 미연결 유지(PENDING_DECISION). CREDIT-018/019 기존 연결 유지, CREDIT-020은 CREDIT-07에 연결 |
| 규칙 참조 빈 API | 35 | 13 | 잔여: IDN-18/20/21/25/28, TEAM-06/08, COND-02/05/06, APPT-07, AFFIN-01/02 |
| 오류 코드 정의/사용 | 76/73 | 76/73 | 신규 코드 없음. CONDITION_NOT_BOTH_APPROVED·VOTE_DEADLINE_PASSED는 동의어 alias로 사용 금지 표시, FORBIDDEN은 정의만 있고 미사용(B3 존재 비노출 정책 대기) |
| AS-IS 계약 | 584 | 584 | 무수정. segment_overapprox 448(위치 확정 405/미확정 43), 응답 UNKNOWN 잔여 157 유지 |
| REQUIRED Feature 착지 | 44/44 | 44/44 | 유지 |
| 유지 Contract 처리 방향 | 63/63 (전체 71) | 63/63 (전체 71) | 유지 |

설계 검증과 구현 검증을 구분한다. B2 C01~C18·B5 TX-01~16/V-01~20은 설계 사양이며 실행 테스트는 NOT_RUN이다. R-04/GAP-027/DEP-G1-01과 Gate 1 운영 UNKNOWN 5건 이관은 유지한다.
