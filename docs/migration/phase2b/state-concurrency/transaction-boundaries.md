# 트랜잭션 경계

## 공통 계약

**한 상태 변경은 PostgREST POST write RPC 한 트랜잭션**으로 처리한다. 같은 DB의 내부 함수는 이 트랜잭션에 참여한다. 도메인 상태·관련 관계·성공 결과·필요한 outbox를 함께 커밋한다. PASS/파일/푸시 등 외부 요청은 잠금 밖에서 실행하고, DB 반영은 시도·대상 revision·계정 epoch가 일치할 때만 처리한다. 원격 호출 재시도는 외부 operation 결과를 조회할 수 있어야 하며 외부 전송 자체의 정확히 한 번 전달은 보장하지 않는다.

기본 격리는 **READ COMMITTED**. 변경 가능한 집합의 빈 조회에는 행 잠금 효과가 없으므로 항상 존재하는 소유자 행 또는 고유한 관계 행을 잠근다. 잠금 획득 이후 별도 SQL 문에서 최신 상태를 읽는다. PostgREST write RPC는 VOLATILE로 두고 한 SQL 문에서 대기 전 읽은 집계·인가 결과를 재사용하지 않는다. 앱 사전 검사는 UX 안내에 사용한다. [PostgREST 트랜잭션](https://docs.postgrest.org/en/stable/references/transactions.html) · [PostgreSQL 격리](https://www.postgresql.org/docs/current/transaction-iso.html) · [행 잠금](https://www.postgresql.org/docs/current/explicit-locking.html)

### 잠금 순서

1. 대상 **account guard**를 user_id 오름차순. 상태 또는 epoch 조회가 필요한 RPC는 공유 `FOR SHARE`, 가입·삭제·자격 변경·Team 슬롯 증감·일정 변경은 해당 사용자를 처음부터 `FOR UPDATE`. 배정·약속·관계는 관련 구성원 모두 포함한다. 행동 주체만 확인해서 대상 계정 삭제를 통과시키지 않는다.
2. 필요한 경우 초대 batch → invitation → acceptance, 종류별 ID 오름차순.
3. Team 대상 행을 team_id 오름차순 → 라운드 → 해당 엔트리/후보/투표. 팀 조건 포인터는 Team 잠금에서 변경한다. 투표는 라운드 공유 잠금으로 마감과 충돌시키고, 동일 ballot만 단독 직렬화한다. 첫 제출은 revision 0 기반의 조건부 삽입과 고유키로 경쟁시키고, 이미 삽입된 경우 수정으로 승격하지 않는다.
4. Group → Appointment → 동의/참석/예약. Group lifecycle과 멤버 권한을 Group 잠금 아래 변경한다. 여러 Group이 필요한 후속 정책은 ID 순서 및 한 트랜잭션의 영향 범위를 별도 정의한다.
5. 필요시 정렬 사용자 쌍 잠금 → B5 원장 잠금. B5가 가장 나중에 잡는 원장 잠금의 내부 순서를 정의한다. B5 경로가 도메인 행을 역순으로 획득하는 호출을 금지한다. 같은 사용자 쌍의 동시 호감은 쌍 행으로 직렬화하며, 양측의 신호/evidence는 이 잠금 후 재조회한다.

모든 경로는 잠금 집합을 먼저 파악하고, 중간에 더 앞선 잠금이 필요하면 트랜잭션을 중단해 다시 시작한다. 사전 읽은 대상 집합은 잠금 후 revision·멤버십으로 확인한다. 차단·지인 차단은 관련 account guard를 배타 잠그도록 B3에 제안한다. 변경 경로가 이 규약에 참여하지 않으면 게시·배정의 안전 가드와 선형화할 수 없다. 배치 마감 시 라운드 행만 먼저 잡은 뒤 Team을 역순으로 잠그는 로직을 두지 않는다.

### 기한과 오류

기한은 DB UTC 시각을 기준으로 한다. 허용 구간은 기한 미만, 만료는 이상으로 제안한다. `transaction_timestamp()` 또는 요청 시작 시각은 잠금 대기를 포함하지 않으므로 사용하지 않는다. 잠금 후 전이 직전 `clock_timestamp()`로 평가한다. 특히 약속은 B5 원장 작업이 끝난 후 최종 확정 갱신 직전에 다시 읽고 그 시각을 `confirmed_at`으로 사용한다. 커밋된 전이의 판정 시각은 이 최종 갱신 시각이며 응답 도착 시각과 구별한다. 트랜잭션 실패 시 그 갱신도 사라진다. [PostgreSQL 시각 함수](https://www.postgresql.org/docs/current/functions-datetime.html#FUNCTIONS-DATETIME-CURRENT)

제안 순서는 **형식·인증 → 잠금 후 현재 관계 인가 → 같은 키 비교 및 허용된 성공 재생 → 시간/종료 → 버전 → 상태·정책 → 업무 제약**이다. 예를 들어 만료가 먼저 선형화되면 구버전 동의도 deadline 오류다(그 호출에 종료 상태를 공개할 인가가 있을 때). 권한 철회 후 과거 페이로드를 반환하지 않는다. 유일/배제 제약 위반은 constraint 이름으로 분기하고 DB 상세값은 숨긴다. 명시적인 대상 충돌은 최신 상태를 확인한 후 새 의도로 요청한다. `40001`, `40P01`, 일시적 잠금 timeout, 결과 불명 연결 단절은 같은 키로 전체 트랜잭션을 제한적으로 재시도한다. Worker는 시도 횟수와 lease를 사용하고 상태 predicate가 이미 소진된 작업은 성공한 no-op으로 처리한다.

### 키와 재시도

요청 scope는 `(principal_id, api_action, target_id, idempotency_key)`. 생성은 부모 컨텍스트나 계정으로 scope를 잡고 신규 ID와 응답을 저장한다. 정규화한 의미 payload에 대상 ID, 기반 버전/세대, 선택 집합 등 동작을 바꾸는 필드를 포함한다. 세션 토큰, GPS 원본, 민감한 초대 원문은 재생 레코드에 넣지 않는다. 체크인은 서버 발급 시도 ID를 payload에 포함하고, 동일 시도에 다른 증거를 덮어쓰지 않는다. 성공 재생과 별도로 영속 도메인 키/조건부 상태 갱신을 둬 키 보존기간 이후나 다른 키에서도 중복 효과를 막는다. 보존 기간, 오류 transport, 진행 중 대기 상한은 B4 결정을 따른다. 같은 scope·같은 키의 payload 변경은 422 `IDEMPOTENCY_KEY_CONFLICT`. 변경 제출은 새 키와 최신 revision을 사용한다.

## 쓰기 경계

| 이름 | 원자적 쓰기 및 선형화 지점 | 키 또는 방어 |
| --- | --- | --- |
| account, attempt | 가입/자격/삭제 상태·시도 결과·epoch 변경과 사건 기록. 공급자 응답이나 검토는 현재 시도 ID·epoch 기대값으로 조건부 반영 | user_id + attempt generation, provider event dedupe; 삭제 request_id + epoch |
| invite | 명시적 응답·취소·만료는 같은 invite/acceptance 잠금 아래 현재 상태 조건부 갱신. 읽기/가입 링크 착지는 상태 변화 없음 | invite_id + 응답자, 상태 CAS. 취소는 하위 수락 세대를 다시 검증 |
| formation | 양쪽 account 배타 잠금 후 quota·pair·현재 허용 안전 관계를 확인하고, 수락 소비 및 Team 생성. 선택 상태 전이가 커밋될 때만 Team 노출 | acceptance_id 단일 소비; 활성 정렬 쌍 partial UNIQUE |
| team | 해체·조건 포인터 변경·승인은 Team 행으로 직렬화. 해체시 사용자 배타 잠금으로 슬롯 재사용과 직렬화 | 상태 CAS, 조건 (team_id, version), 승인 (version_id, user_id) UNIQUE |
| entry, round, vote | 시작은 팀과 대상 round를 잠그고 엔트리 삽입. 후보 공개는 TR-22/23/28을 한 번에 처리하고 관련 account→Team→Round를 잠가 현재 세대와 활성 상태를 다시 검증한다. 후보별 독립 publish는 허용하지 않는다. 공개/마감은 round revision을 갱신한다. 투표는 공유 라운드 잠금과 ballot revision 갱신. 공개 후보 변경 및 봉인은 round 배타 잠금 | (round_id,team_id) UNIQUE, 팀 단위 진행 엔트리 partial UNIQUE 제안. 발행한 스냅샷 세대 고정 |
| assignment | 양측 Team→Round 잠금, 스냅샷과 안전 관계 재검사, 양측 배정 슬롯+Group+4인 초기 멤버십+통지 사건 동시 커밋 | (round_id,team_id) UNIQUE 슬롯 두 건, assignment당 Group 1건. 정확한 목적함수를 요구하면 동일 성분 전체를 잠그고 한 번에 커밋하는 대안은 PD-04 |
| group, proposal | Group lifecycle 변경 및 권한 epoch 갱신, 또는 forming의 약속 포인터 갱신. 채팅·Moment publish는 Group 공유 잠금 아래 인가하고 쓰며 종료는 배타 잠금. 업로드 단계의 미공개 객체는 publish와 별개 | group_id, lifecycle revision, 현재 proposal version, 고유 이전 작업 키 |
| commitment | 4인 동의, 일정 점유, B5 일괄 예치, 최종 기한 검사, Appointment 확정과 Group transition. 확정 성공 시 하나로 커밋 | group_id + appointment version + operation_id, 사용자별 일정 배제 제약 |
| attendance, settlement | attendance 결과 변경, 최종 판정 revision 및 정산 의도를 함께 커밋. 이후 B5 소비가 동일 의도를 처리 | (확정 버전, user_id) 기록, 별도 검증 attempt, 판정 revision과 정산 operation 고유 |
| affinity | 공동 만남 근거와 양 계정 재확인 → 정렬 쌍 잠금 → 방향 신호 추가 → 상호 평가 및 Friendship 삽입 | 방향별 근거 dedupe, 정렬 쌍 active UNIQUE. 근거를 정정할 수 있게 되면 변경 경로도 동일 잠금 순서 사용 |

## B5 협업 계약

- B2의 확정 RPC가 최신 버전 및 네 참여자를 잠근 다음 **B5 동기 내부 함수**에 `operation_id, appointment_version_id, participants, policy_version`을 전달한다. 승인이 필요한 금액은 서버 정책 버전에서 정한다. 필요한 전원 예치 커밋과 appointment 확정은 같은 PostgreSQL 트랜잭션을 사용한다. B5는 전체 성공 또는 실패를 반환하며 호출자가 부분 성공을 공개하지 않는다. CREDIT-02는 공개 개별 차감 경로로 노출하지 않는 제안이다.
- 마지막 동의를 넣는 호출에서 즉시 확정 시도. 이미 커밋된 동의는 유지하지만, 확정 시도 실패 시 해당 호출의 마지막 동의·예약·차감·확정 상태는 함께 롤백한다. 유효 기간 내 업무 실패를 해결한 뒤 **새 의도/키**로 다시 동의하고, 커밋 여부를 모르는 전송 실패는 **같은 키**로 재시도한다. 이 설계에서는 지속적 부분 예치나 성공 동의로 보이는 실패 응답이 없다. 조건부 재시도 오류를 결과 레코드에 영구 캐시하지 않는다.
- `tstzrange` 점유를 참여자별로 기록하고 모든 점유를 예치 전에 확인·삽입한다. 기한이 작업 중에 지났으면 최종 시각 가드가 예치와 점유까지 롤백한다. B5가 통제 가능한 업무 실패를 반환하면 시각을 다시 검사해 기한 초과를 먼저 매핑하고, 그 전이면 해당 원장 오류를 반환한다. DB 연결 실패와 교착은 전체 재시도 범주를 적용한다. 독립 예치 completion callback을 확정 신호로 쓰지 않는다. B5가 외부 비동기 예치를 필요로 하면 여기에 합의할 수 없으므로 Gate 2 전에 공동 재설계한다.
- 참석 판정과 durable 정산 의도는 같은 DB 트랜잭션. 의도는 대상 예치와 최종 판정 revision·정상 참석(`present`)이면 반환, 노쇼 확정(`no_show`)이면 몰수로 고정한다(Q7). 반대 방향은 가드에서 거부한다. Worker 지연/실패에는 `pending`, 재처리 성공 후 `settled`. 기존 판정을 되돌리거나 deadline을 재개하지 않는다. 증거 정정 또는 이의에 대한 원장 처리 순서는 PD-06과 B5에 남긴다.
- Team/Group 종료는 정산을 취소하지 않는다. 삭제·권한 철회 후에도 작업은 시스템 권한으로 이미 생긴 의무를 이행한다. 원장 계정·잔액 일관성·분개·dedupe 세부·정산의 금액 처리·독립 폐쇄는 B5 소유다.
