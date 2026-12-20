# 불변식 강제 방법

[B1 INV-01~29](../domain-model/invariants.md)를 그대로 재사용한다. 제약은 마지막 구조적 방어이며 여러 행·도메인·시간을 읽는 규칙은 쓰기 RPC와 잠금, 읽기 접근은 B3 정책으로 강제한다. 테스트 ID는 [동시성 매트릭스](concurrency-test-matrix.md)에 연결된다. 오류는 B4 카탈로그 표면을 기준으로 적고 조건 공개는 인가 뒤에만 허용한다.

| INV | 보호 대상과 우회 경로 | 제약·RPC·직렬화 설계 | 실패·검증 |
| --- | --- | --- | --- |
| INV-01 | 활성 상한, 동시 선택/해체 또는 직접 쓰기 | 교차 행 상한을 CHECK로 표현하지 않음. 양쪽 계정 배타 잠금 후 count, 유일 write RPC | TEAM_LIMIT_REACHED. C01 |
| INV-02 | 활성 Team의 정확히 2인, 직접 이탈 | 고정 순서 두 멤버 NOT NULL·distinct CHECK·FK. 활성 관계는 그 행 상태에서 파생. 생성·해체에서 변경 | INVALID_STATE/VALIDATION_FAILED. C01/C04, 단일·동일·세 번째 멤버 write 거부 |
| INV-03 | 활성 쌍 유일, 역순 초대 | canonical pair + 활성 partial UNIQUE. formation에서만 생성, 양 계정 guard | DUPLICATE_TEAM. C02 |
| INV-04 | 배치 다중 선택, 첫 성공에서 전체 닫힘 | acceptance별 팀 FK/소비 고유, batch/child 락. 성공 선택은 해당 acceptance만 닫음 | ALREADY_SELECTED/INVITE_EXPIRED. C01~C03 |
| INV-05 | 두 팀원 자격, 낡은 JWT/비동기 재인증 | capability 원천 상태를 매칭 시작 트랜잭션의 두 account guard 아래 조회, 직접 entry 쓰기 차단 | PASS_REQUIRED/ FACE_VERIFICATION_REQUIRED/ TEAMMATE_NOT_ELIGIBLE. C04/C07/C16 |
| INV-06 | 상태 독립, 가입/검증 통합 플래그 | 분리된 가입·시도/유효 자격 상태와 account epoch, 현재 시도 CAS, eligibility 파생 | 이유별 capability, 낡은 시도 무효. 가입/PASS/얼굴 조합과 계정 제한, 재생 검증 |
| INV-07 | 같은 버전 양측 승인, 구승인 혼합 | version FK + (version, actor) UNIQUE. Team 락 아래 current 포인터와 양측 교차 검사 | VERSION_CONFLICT/APPROVAL_INCOMPLETE. C05/C06 |
| INV-08 | 명시 시작·적용 버전, 자동 시작과 수정 전파 | 명시 entry RPC 외 엔트리 쓰기 금지. 엔트리-버전 복합 FK와 불변 쓰기. Team으로 수정/시작 직렬화 | CONDITION_VERSION_MISMATCH. C06/C07 |
| INV-09 | 공유 구성원 및 차단 제외, stale 그래프 | 후보 정렬 쌍 UNIQUE, Team snapshot·안전은 게시/조회/배정 가드, account 안전 writer 규약 필요 | BLOCKED_RELATION/인가 오류. C09/C17 |
| INV-10 | 실제 후보 사진 접근, 관계 없는 URL | B3/B9 인가·저장소 분리. B2는 후보 수명·epoch 제공, 재발급 시 상태 확인 | CANDIDATE_RELATION_REQUIRED/ACCESS_REVOKED. C17 및 종료·차단 후 URL 검증 |
| INV-11 | 연락처 회원 조회, 레거시 RPC 잔존 | B8 포함·제외 및 grants 검증. DB 행 잠금 대상 없음 | ACTION_RETIRED 또는 경로 없음. C-06 도달·공개 여부 검사 |
| INV-12 | 팀·그룹·친구 독립, cascade | 별도 상태와 보존 FK, lifecycle cascade 금지. Team/Group RPC write set 제한 | C04/C13/C15에서 각 독립 상태 비교 |
| INV-13 | 72h 성립 기한, 요청 시작 시각 오용 | deadline immutable, Group 락/시계 가드, 성립·만료 상호 배타 | APPOINTMENT_DEADLINE_EXCEEDED. C12 |
| INV-14 | 최신 버전 전원 동의·예치, 부분/구버전 확정 | (version,member) UNIQUE와 snapshot 소속 확인. 그룹 락 아래 전원 확인+예치+확정 RPC | APPOINTMENT_VERSION_MISMATCH/ESCROW_FAILED. C11/C12 |
| INV-15 | 한 번만 예치·정산, 확인 지연 중 중복 | B2 확정 작업 identity 및 판정-정산 intent 원자화. B5 영속 dedupe/상호 배타 정산, 원장 락. 정상 참석 반환·확정 노쇼 몰수만 허용 | INSUFFICIENT_CREDITS/ESCROW_ALREADY_SETTLED. C12/C14 및 B5 검증 |
| INV-16 | 원장 정합·음수 방지, 여러 차감 | B5 소유. 같은 트랜잭션의 B5 결과만 확정 근거. 직접 잔액 DML 없음 | B5 잔액·동시 소비 테스트, C12/C16 |
| INV-17 | 현금 경로 분리, 공유 객체 혼입 | B5/B8 object closure·grants 검증, 작업 시 원장만 호출. 락 대상 없음 | ACTION_RETIRED. 잔존 간선 0 B5/B8/C4 증거 |
| INV-18 | 확인된 만남 근거, 성립만 보고 호감 | 확정 버전 기반 공동 근거 FK와 인가, 근거 revision 확인. attendance 및 affinity 규약 | MEETING_NOT_CONFIRMED. C14/C15 |
| INV-19 | 상호만 Friendship, 동시에 양방향 | pair row lock, 방향별 unique + 활성 정렬 쌍 UNIQUE. 상호 판단 하나의 RPC | INVALID_STATE 또는 기존 결과. C15 |
| INV-20 | 팀당 라운드 배정 1회, 간선만 고유 검사 | (round,team) 슬롯 UNIQUE 두 개, 봉인 스냅샷의 상호 확인. atomic assignment | 재처리는 기존 결과/INVALID_STATE. C08/C09 |
| INV-21 | 개설 시 두 팀에서 4인, Team 변경 전파 | Group assignment FK UNIQUE, 멤버 (group,user) UNIQUE, 4인 수 검사는 개설 RPC에서, 이후 history 보존 | INVALID_STATE. C09에서 Group·초기 4인 일괄 롤백 |
| INV-22 | 올바른 알림 목적지, 컨텍스트 소실 | 관련 ID를 커밋 outbox에 필수 기록. 종류별 CHECK/스키마는 B6 | 누락 이벤트 발송 차단, C09 및 B6 재전송 검사 |
| INV-23 | 정책/항목 동의, 구버전 재사용 | (actor,policy_version,item) 고유 기록, 현재 요구 동의 서버 판정. 공개 정책 갱신 직렬화는 B3/B9 | CONSENT_VERSION_STALE. stale 가입/후보 공개 테스트 |
| INV-24 | 안전 관계, 무단 확대/오래된 값 | B3 관계 원천, B2 게시·배정·호감에서 승인 정책 재검사. 차단 writer도 동일 account guard | BLOCKED_RELATION. C17, 전파 범위 미정 PD-08 |
| INV-25 | 사용자별 일정 중복, 동시 확정 | 사용자 guard+범위 EXCLUDE. 진행 중 라운드는 팀 단위. 확정/취소 예약과 약속을 공통 RPC에서 변경 | SCHEDULE_CONFLICT. C07/C10/C12 |
| INV-26 | 자동 만료 금지/일방 해체/무암묵 수락 | Team 만료 writer 부재, 탈퇴 CAS, 초대 수락만 명시 RPC. 계정 및 Team으로 시작과 직렬화 | INVALID_STATE 등 인가 오류. C03/C04 |
| INV-27 | 만남 후 유지와 탈퇴, 타이머 전파 | met 또는 scheduled에서 72h 종료 predicate 불성립. Group과 멤버십 락. 최소 인원 정책 PD-07 | INVALID_STATE/POLICY_NOT_DECIDED. 기한 후 유지+탈퇴 |
| INV-28 | 위치 목적 분리, GPS 로그/입력 유입 | 매칭 allowlist 및 검증 결과와 원본 경계, 체크인 epoch/version. GPS raw 미보존 시험 B3/B9 | VALIDATION_FAILED/체크인 오류. C14/C17 |
| INV-29 | 접근 철회·삭제 분리, stale 인가 | Group/account epoch·deadline 가드와 B3 읽기/저장 측 권한 재검사. purge는 B9 보존 분류 기반 | ACCESS_REVOKED 또는 비노출. C13/C16, 보존/삭제 검증 |
