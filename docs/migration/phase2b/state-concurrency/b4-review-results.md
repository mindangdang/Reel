# B4 표적 리뷰

대상은 [B4 카탈로그](../api-contracts/api-catalog.json), [REV 패키지](../api-contracts/codex-review.md), [멱등 표](../api-contracts/idempotency-matrix.md)와 [DEP](../api-contracts/dependency-register.md)다. 아래는 B4 담당자가 적용할 patch proposal이다. API 표의 상태·호출자·업무 오류는 [전이표](transitions.json), 공통 시각·키·실패 순서는 [트랜잭션 경계](transaction-boundaries.md)를 함께 적용한다.

| REV | 판정 | 검증 및 잔여 |
| --- | --- | --- |
| REV-01 | CHANGE_REQUIRED | 슬롯의 원자 카운트는 수락이 아닌 TEAM-07, 배정 슬롯 2개와 Group 개설은 같은 RPC, APPT-02의 확정과 CREDIT-02는 같은 DB 트랜잭션 요구. B5 함수 합의는 PENDING_DEPENDENCY |
| REV-02 | CHANGE_REQUIRED | B2 범위의 actor/action/target/key와 영속 불변식용 dedupe 구분 검증. IDEM-07의 상이 payload 같은 키 허용 여지를 제거. IDEM-06은 영속 dedupe를 동일 조건 버전에 고정하면 합법 재진입도 막음. B4 저장 기간·transport, B5 ledger 및 B6 worker key는 PENDING_DEPENDENCY |
| REV-03 | VERIFIED | B2 직렬화 지점 수준. C01~C18에 관측 순서·기대상태·오류를 기술했다. 일정 정책과 해체 UX 값은 PENDING_DECISION. 실행/회귀 증거는 구현 슬라이스 대상 |
| REV-04 | CHANGE_REQUIRED | 아래 patch의 선행/후행·식별자와 전이표 정합화가 필요. PD 항목과 R-24가 남아 계약 동결은 PENDING_DECISION/PENDING_DEPENDENCY |
| REV-05~08 | OUT_OF_SCOPE | B5 원장 내부, B3/B9 최종 인가·개인정보 및 B4 나머지 리뷰는 각 소유자에게 이관 |

## API 단위 수정 제안

| API ID | 확인 및 수정 제안 |
| --- | --- |
| IDN-05, IDN-06, IDN-07, IDN-08 | 가입 의도·동의와 가입 확정 분리. invite_ref는 의도 재개에만 바인딩. 필수 정책 버전과 가입 커밋 원자성, 네 개 상태 capability 반환 |
| IDN-09, IDN-10, IDN-11, OPS-11 | provider correlation, attempt_id, account epoch 연결. 외부 결과 검증과 DB 반영 분리, 늦은 시도는 최신 상태를 덮어쓰지 않음 |
| IDN-12, IDN-13, OPS-02, IDN-15, IDN-17, OPS-05 | 얼굴 검토·자격 변경에 기대 attempt/revision, account guard. 사진·전화 변경과 재검증/강등 순서는 PD-09. 인증 원본 인가를 공개 사진과 분리 |
| TEAM-01, TEAM-02, TEAM-03, TEAM-05 | 링크·발송의 상태 변경과 preview 분리. 배치 및 초대 revision 사용, 만료 사전 확인, DB 발송 의도를 커밋하고 비동기 처리. 발급/재발급·열거 방어는 PD-01/B3. 미선택 종료 액션을 정책 자리로 공개한다면 `POLICY_NOT_DECIDED` 추가 제안 |
| TEAM-04 | 명시 수락은 acceptance_id만 생성. 상한은 안내, 활성 슬롯 미점유. invite generation, invitee, 상태 및 서버 시각을 잠금 후 검증. 구 링크 오류 상세는 B3와 조율 |
| TEAM-06, TEAM-08, TEAM-09, TEAM-10 | 승인된 대상 스코프에 맞춰 현재 대기/팀 상태를 조회. 선택 대기와 활성 Team 수 분리 |
| TEAM-07 | acceptance_id와 batch 확인, 양쪽 슬롯 잠금·중복 쌍·선택 소비·Team을 원자화. 성공 재생은 team_id. 초대 한 건 선택으로 배치 전체를 닫지 않음 |
| TEAM-11, TEAM-12, TEAM-13 | 프로필/해체는 team_id 및 필요 revision; 해체는 membership+quota를 변경하고 기존 Group 참조 보존. FRIEND 경로도 명시 수락/선택과 공통 TEAM-07 원자성. 라운드 후처리와 친구 UX는 PD-01/02 |
| COND-01, COND-02, COND-03 | 기반 버전·현재 초안과 적용 버전 DTO 분리. 새 버전+작성자 승인 원자, 승인 버전 명시. 카탈로그의 반려 후행 상태는 승인 정책과 구분해 PD-04에 남김 |
| COND-04, COND-05 | 두 사람 capability, expected condition version, 목표 round 또는 서버 확정된 진입 세대. 동일 진행 엔트리는 조회 가능한 결과로 반환, 새 라운드에 같은 조건 재사용 가능. 다른 진행 엔트리 충돌에는 `INVALID_STATE` 추가 제안 |
| MATCH-01, MATCH-02, MATCH-03, MATCH-05 | team/round/candidate 스코프 및 후보 세대/수명으로 인가. 마감 후 신규 사진 발급 금지. MATCH-05는 조회로 유지하고 개설 작업은 OPS-09나 내부 워커에 위치 |
| MATCH-04, MATCH-06, MATCH-07, CREDIT-05 | 투표는 expected ballot revision과 선택 집합, `VERSION_CONFLICT` 추가. 동일 키 상이 집합 422, 마감 후 새 수정 불가. 철회/재탐색·quote 재사용과 차감 atomicity는 PD-04/B5 |
| OPS-03, OPS-09 | 마감·배정·만료 액션을 분리하고 round/group/invite ID+세대/기한으로 작업 dedupe. 강제 마감 범위는 B3/PD-04. 미선택 종료의 결정 미정 시 worker 작업을 생성하지 않는다. 배정은 팀별 slot 2건 제약 추가 |
| GROUP-01, GROUP-02, GROUP-03, GROUP-04, GROUP-05, GROUP-06, GROUP-07 | lifecycle/멤버십 권한 검사와 epoch, publish 단계 재검사. 종료 시 채팅·Moment 차단, 메타/탈퇴 후 공개 범위는 B3/B9/PD-03. 자동 최종 종료 정책 자리에 `POLICY_NOT_DECIDED`가 필요하면 GROUP-06 상세 계약에 추가하고 종료 권한을 부여하지 않는다. 전송·반응과 파일 publish의 작업별 action/target 키 분리 |
| APPT-01 | `expected_version` 조건부 변경, forming·기한 가드. 일정 사전 확인은 안내로 한정. 하드 충돌 오류는 APPT-02 최종 쓰기에서 판정 |
| APPT-02, APPT-03, CREDIT-02 | `appointment_version_id` 및 operation ID. `decline`의 동의 철회·거절 semantics는 PD-06에 남기고 이 설계의 허용 전이에서 제외. 일반 동의 성공은 중간 상태 표시, 네 번째는 B5와 함께 최종 확정. 실패 시 해당 동의·예약·전원 예치 롤백. 단독 공개 예치 쓰기 제거 제안. 미성립 기한·실제 만남·확정 시각 분리 |
| APPT-04, APPT-05, CREDIT-03 | 체크인 attempt/확정 버전 및 판정 revision. 실제 만남/참석의 내부 판정 이벤트 명세가 필요. 결과가 아직 없으면 pending, 이후 정산은 별도 pending/settled. 위치 raw 재생값 제외 |
| APPT-06, CREDIT-04 | 정책 slot만 유지. 취소·재약속·이의 요청과 판정 권한, 예약 및 B5 정산 파급은 PD-06 |
| AFFIN-01~04 | 공동 만남 근거 ID와 대상 사용자, 순서 없는 쌍 직렬화. 호감 방향 레코드 비공개. 기존 관계 조회는 Group 종료와 독립, 해제·차단은 PD-08 |
| PRIV-01, PRIV-02, OPS-10 | 삭제 request_id와 epoch. 접수/철회/집행을 조건부 갱신하고 물리 작업은 독립. 유예와 자료 노출은 PD-10 |
| SAFETY-01, SAFETY-04 | 차단·지인 차단의 쓰기 스코프와 account guard 규약을 B3와 공동 확정. 작업의 재시도 결과는 상대 관계나 일치 대상 비노출 |

멱등 scope의 적용 단위는 다음과 같다.

| IDEM | B2 scope의 target 및 도메인 보호 키 |
| --- | --- |
| IDEM-01/02/03 | invitation / acceptance / team. 각각 초대·응답자, 소비 acceptance_id, 해체 상태 CAS |
| IDEM-04/05/06 | team / team / team. 각각 기반 버전, (버전, 승인자), (round,team)과 현재 엔트리 상태. 기대 버전은 payload에 포함 |
| IDEM-07/08 | (round,team) / 내부 (round,정렬 쌍). 전자 사용자별 ballot revision, 후자 두 (round,team) 점유 슬롯 |
| IDEM-09/10/11 | group / 내부 (group,version) / 내부 operation ID. B2 version/member와 확정 작업 구분, B5 영속 예치 키 |
| IDEM-12/13/14 | 정산 intent / 정산 intent / (appointment,member). 반환·몰수 공통 terminal CAS 및 판정 revision, 체크인 attempt ID |
| IDEM-15/16/17 | 대상 사용자+근거 / account / 작업 종류·대상·세대. 활성 쌍 UNIQUE, 삭제 epoch, 작업 claim과 비즈니스 CAS 분리 |

## TEAM 규칙 29건 추적성

Phase 2A rule ID에 대한 목표 계약 연결 제안이다. KEEP/MODIFY 원래 분류는 역사 기록에 남긴다. 수정된 목표 정책의 근거는 D/Q와 B1이다.

| TEAM 규칙 | B2 적용 및 API 참조 제안 |
| --- | --- |
| TEAM-001, TEAM-002 | AFFIN-03/TEAM-13, TEAM-01/02. 관계 유형을 분리하고 단일 링크 가정을 배치에 적용하지 않음 |
| TEAM-003, TEAM-004, TEAM-005 | TEAM-03/04/05. 유효 기간과 명시 응답 유지, 수락의 연결/Team 자동 생성 제거 |
| TEAM-006, TEAM-007, TEAM-008 | TEAM-07/13, TEAM-11, TEAM-12/AFFIN-04. 팀 선택·프로필·독립 생명주기 |
| TEAM-009, TEAM-010 | MATCH-02, COND-01. 안전과 조건을 분리. 개인 조건 및 정확한 GPS 배제, 점수 정책 PD-04 |
| TEAM-011, TEAM-012 | COND-01/03/04. 승인과 진입 분리, 새 버전 무효화·라운드 스냅샷 유지 |
| TEAM-013, TEAM-014 | MATCH-01/02, OPS-03. 준비/후보 필터·상한·성분 및 큐 정책 PD-04 |
| TEAM-015, TEAM-016, TEAM-017 | MATCH-04/05, OPS-09. 교체·교집합·상호 선택·중복 배정 차단. 최적화 PD-04 |
| TEAM-018, TEAM-019, TEAM-020 | OPS-09/MATCH-05/07. 개설 원자화, 미배정·재고려 분류는 PD-04 |
| TEAM-021, TEAM-022, TEAM-023 | MATCH-07/CREDIT-05, MATCH-06/OPS-09. quote·수명·비용/재신청 정책 PD-04/B5 |
| TEAM-024, TEAM-025, TEAM-026 | MATCH-01/02/03/05, TEAM-07/COND-04/OPS-09. team scope와 데이터 잠금, 공유 구성원 제외 |
| TEAM-027 | CREDIT-07. RETIRE, 현금 경로 재현 제외 |
| TEAM-028, TEAM-029 | TEAM-07/12, COND-04/IDN-08. 상한/해체, 양쪽 PASS 및 얼굴 |

## R-24 근거 처리

B4의 448개 `seg` 플래그 중 위치 확인 405(직접 248·위임 157), 위치 미확인 43, 응답 UNKNOWN 잔여 157이다. 위치 확인은 런타임 동작이나 DTO 확정과 동치가 아니다. B2는 목표 전이와 AS-IS 공백을 구분한다.

- `friend_group.team_vote/team_accept`는 PARTIAL인 직접 분기 근거다. MATCH-04/내부 배정의 세대·슬롯·Group 원자성은 목표 계약 제안이며, 과거 RPC 응답 필드 승계를 입증하지 않는다.
- `friend_commitment.checkin/deposit/cancel`과 `activity_connections.accept`는 표적 행에서 action 본문 미확인 및 응답 UNKNOWN이다. APPT-02/04/06·CREDIT-02·AFFIN-01에 기존 엔드포인트 공통 가드나 성공 응답을 복사하지 않는다. B4/담당 슬라이스가 위임 함수 최종 정의·접근 제한·소비자와 응답 검증을 각각 증거로 연결한다.
- `friend_group.extend`는 레거시 보존/폐기 매핑의 근거이며 새 Group의 연장 투표 계약으로 옮기지 않는다. B4/B8은 caller와 route/DB entrypoint 단절을 검증한다.

R-24의 `segment_overapprox` 잔존 0 동결 조건은 열린 상태다. B2에서 잔여를 닫았다고 기록하지 않는다.
