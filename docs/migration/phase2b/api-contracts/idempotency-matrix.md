# B4(2B-03) 워크스트림 C — 멱등성 매트릭스

> **Q11~Q13 Delta (기준선 #75):** 이전 통합/제안의 충돌 항목은 역사 기록이며 현재 목표 계약은 [공동 경계](../state-concurrency/transaction-boundaries.md) 및 [RTD](../api-contracts/remaining-technical-decisions.md) 우선. 정책 미결정·실행 NOT_RUN·공식 Gate 유지.

- 기준선: main `83f239e` (PR #73 B5 병합; PR #72 B2 통합). 상태 INTEGRATED / CODEX_REVIEW_PENDING. 공통 규약은 [common-conventions.md](common-conventions.md) §11·§14, 오류 코드는 [error-catalog.md](error-catalog.md), 의존성은 [dependency-register.md](dependency-register.md)를 따른다.
- **[확정]** 부작용 계약은 클라이언트 생성 멱등 키(UUID) 필수이며 요청 scope는 `(principal_id, api_action, target_id, idempotency_key)`다. 생성 API는 부모 컨텍스트를 target으로 삼고 새 ID와 응답을 저장한다. 크레딧 `(owner, dedupe)` 패턴을 유지·확장한다([03 §4.1](../../03_TARGET_ARCHITECTURE.md)). 멱등성이 필요한 부작용은 클라이언트 멱등 키와 도메인 dedupe 키를 함께 가진다(B1 도메인 모델 §0).
- 잠금 순서·격리 수준·canonical operation은 B2/B5 병합 설계를 통합했다([common-conventions.md](common-conventions.md) §16). receipt 저장 구조의 미합의 부분(실패 receipt, TTL, 키 운반)은 RTD-01/02로 분리한다.

## 1. 공통 규칙

- **[제안]** 동일 키·동일 payload 재시도는 최초 실행 결과(성공 DTO 또는 오류 코드)를 그대로 반환하고 부작용을 재실행하지 않는다. 최초 실행이 진행 중이면 완료를 기다리거나 `DUPLICATE_REQUEST`로 응답해 클라이언트가 결과 재조회로 복원하게 한다. 어느 방식을 쓸지는 액션별로 슬라이스에서 확정한다.
- **[제안]** 동일 키·상이 payload는 `IDEMPOTENCY_KEY_CONFLICT`(422)로 거부하고 어느 쪽도 실행하지 않는다. payload 동일성 판정은 정규화된 요청 본문 기준이며, `request_id`·타임스탬프 같은 시도 단위 메타데이터는 비교에서 제외한다.
- **[제안]** timeout·연결 단절처럼 결과 불명인 경우 클라이언트는 **같은 멱등 키**로 재시도한다. 새 키로 재시도하면 서버가 별도 작업으로 처리하므로, 클라이언트 transport는 논리 작업 단위로 키를 생성·보존하고 사용자 재탭에서도 같은 키를 재사용한다.
- **[B2/B5 통합 설계]** 멱등 키 scope는 `(principal_id, api_action, target_id, idempotency_key)`이며, 아래 표의 (계정, 액션, 키) 표기는 이 scope의 약칭이다. 영속 dedupe는 canonical operation이 담당한다(§5). 키 보존 기간(TTL)은 RTD-02로 미확정이다.
- **[미합의 RTD-01]** 멱등성은 상태 충돌 오류를 숨기지 않는다. 도메인 오류의 동일 키 재시도 결과(저장된 오류 재생 vs 재판정)는 B2/B5 미합의로 확정하지 않는다. 조건이 바뀐 뒤의 새 의도는 새 키를 쓴다.

## 2. 대상 분류 (표 A: 중복 가능성과 필요 여부)

| ID | 대상 (계약) | 중복 발생 가능성 | 중복 실행 부작용 | 멱등성 필요 | 키 scope 후보 |
|---|---|---|---|---|---|
| IDEM-01 | 초대 수락 (C-15) | 재탭, 웹 수락 후 앱 재진입, timeout 재시도 | 선택 대기 중복 등록, 배치 상태 오염 | 필요 | (계정, 액션, 키) + 도메인 dedupe: 초대 토큰+수락자 |
| IDEM-02 | Team 생성·팀원 선택 (C-14) | 재탭, 동시 선택, timeout 재시도 | 활성 팀 중복 생성, 상한 우회, 동일 구성원 중복 팀 | 필요 | (계정, 액션, 키) + 도메인 dedupe: 순서 없는 구성원 쌍(INV-03) |
| IDEM-03 | Team 해체·탈퇴 (C-52) | 재탭, 양쪽 동시 해체, timeout 재시도 | 해체 통지 중복, 라운드·Group 파급 이중 실행 | 필요 | (계정, 액션, 키) + 대상 `team_id` 상태 전이 자체의 멱등성 |
| IDEM-04 | 조건 수정·초안 저장 (C-20 draft) | 자동 저장 재시도, 양쪽 동시 수정 | 버전 폭증, 승인 무효화 반복, 상대 승인 소실 | 필요 | (계정, 액션, 키) + `team_id`+기반 버전 |
| IDEM-05 | 조건 승인 (C-53) | 재탭, timeout 재시도 | 승인 기록 중복(무해에 가까움), 구버전 승인 재활성화 위험 | 필요 | (계정, 액션, 키) + 진행 중 엔트리 상태(조건 버전 고정 아님, §5)+승인자 |
| IDEM-06 | 매칭 시작 (C-20 enterRound) | 양쪽 동시 시작, 재탭, timeout 재시도 | 라운드 중복 진입, 후보 중복 제시 | 필요 | (계정, 액션, 키) + 진행 중 엔트리 상태(조건 버전 고정 아님, §5) |
| IDEM-07 | 투표 제출 (C-55) | 마감 전 수정 제출(새 키+최신 ballot revision), 재탭, timeout 재시도. 동일 키 상이 집합은 422 | 제출 집합 오염, 마감 후 제출 수용 위험 | 필요 | (계정, 액션, 키) + `round_id`+`team_id`+구성원 |
| IDEM-08 | Group 생성·배정 확정 (C-56) | 마감 처리 재실행, 워커 재시도, 동시 마감 | 그룹 중복 개설, 72시간 기한 이중 기산 | 필요 (서버 내부) | 도메인 dedupe: `round_id`+팀 쌍 유일성(INV-20/21) |
| IDEM-09 | 약속 동의 (C-29) | 재탭, 버전 변경 직후 재시도 | 구버전 동의 잔존, 동의 수 이중 집계 | 필요 | (계정, 액션, 키) + `group_id`+약속 버전+동의자 |
| IDEM-10 | 약속 확정·성립 (C-29/C-30) | 마지막 동의·예치 동시 완료, 만료 처리와 경합 | 성립 이중 확정, 예치와 성립 상태 불일치 | 필요 | 도메인 dedupe: `group_id`+약속 버전 단위 성립 전이 1회 |
| IDEM-11 | 크레딧 예치 (C-30) | 재시도, 동시 요청, 성립 재처리 | 이중 차감, 부분 예치 | 필요 | APPT-02 client key + canonical `hold_batch:{appointment_version_id}` (§5) |
| IDEM-12 | 크레딧 반환 (C-30) | 참석 확정 재처리, 워커 재시도 | 이중 반환(잔액 부풀림) | 필요 | 원장 dedupe: 예치 건+반환 사유 |
| IDEM-13 | 크레딧 몰수 (C-30) | 노쇼 확정 재처리, 이의 처리와 경합 | 이중 몰수, 반환과 몰수 동시 실행 | 필요 | 원장 dedupe: 예치 건+몰수 사유. 반환/몰수는 상호 배타 |
| IDEM-14 | 체크인·참석 확정 (C-31) | 재탭, 위치 재전송, 운영자 확정과 경합 | 참석 판정 중복·번복, 호감 자격 오부여 | 필요 | (계정, 액션, 키) + 약속+사용자 참석 기록 |
| IDEM-15 | 호감 표시·Friendship 생성 (C-42) | 재탭, 양쪽 동시 호감, timeout 재시도 | Friendship 중복 생성, 단방향 호감 노출 | 필요 | (계정, 액션, 키) + 순서 없는 사용자 쌍(INV-19) |
| IDEM-16 | 계정 삭제 (C-23) | 재탭, 유예 중 재요청, 워커 재실행 | 삭제 절차 중복 실행, 타인 데이터 훼손 | 필요 | (계정, 액션, 키) + 계정 상태 전이 자체의 멱등성 |
| IDEM-17 | Worker 재시도 (C-60 발송, 만료·정리 워커) | claim 후 crash, heartbeat 소실, 중복 스케줄 | 푸시 중복 발송, 만료 처리 이중 실행, 정리 작업 중복 삭제 | 필요 | 작업 단위 dedupe 키(알림 ID, 만료 대상 ID 등). 전달 보장은 at-least-once 전제 |

보조 대상(표 외): 가입 확정(C-12), 초대 발송(C-07), 재탐색 신청(C-57), 크레딧 획득 내부 이벤트(C-68), 신고·차단(C-34), 푸시 토큰 등록(C-26)도 같은 공통 규칙을 적용한다. C-68은 서버 내부 이벤트로 dedupe 키와 일일 상한 합산이 계약 요구이며 수치 확정은 OD-04다.

## 3. 기대 결과와 검증 필요 항목 (표 B)

| ID | 동일 키·동일 payload | 동일 키·상이 payload | timeout 후 재시도 | 트랜잭션 원자성 요구 | 예상 경합 | B2/B5 검증 필요 |
|---|---|---|---|---|---|---|
| IDEM-01 | 최초 수락 결과(선택 대기 상태) 반환 | `IDEMPOTENCY_KEY_CONFLICT` | 같은 키 재시도로 결과 확정. 명시적 수락만 유효하고 링크 열람은 수락이 아님(Q2) | 수락 기록과 배치 상태 갱신 원자적 | 초대 만료·철회와 수락 동시 발생 | B2: 만료 경합 판정, 미선택자 처리(OD-02 잔여) |
| IDEM-02 | 생성된 `team_id` 반환, 팀 추가 생성 없음 | `IDEMPOTENCY_KEY_CONFLICT` | 같은 키 재시도. 결과 불명 상태에서 새 키 선택 금지 | 양쪽 상한 검사+쌍 유일성+팀 생성이 단일 원자 단위(INV-01/03) | 상한-1에서 동시 확정 2건 중 1건만 성공, 동일 쌍 동시 생성 | B2: 직렬화 지점·lock 순서. 상한 검사는 C-14 한 지점 원칙 유지 |
| IDEM-03 | 해체 완료 상태 반환 | `IDEMPOTENCY_KEY_CONFLICT` | 같은 키 재시도. 이미 해체된 팀 재해체는 성공으로 응답 | 해체 전이와 라운드 종료 등 파급의 원자성 범위는 B2 확정 | 양쪽 동시 해체, 해체와 매칭 시작·투표 동시 발생 | B2: 해체 파급 전이(라운드 종료, 기존 Group 접근), 성립 Group·예치 비무효화(INV-12/26) 보장 방식 |
| IDEM-04 | 생성된 버전 반환, 새 버전 추가 없음 | `IDEMPOTENCY_KEY_CONFLICT` | 같은 키 재시도. 기반 버전이 바뀌었으면 `VERSION_CONFLICT` | 새 버전 생성+기존 승인 무효화+작성자 자동 승인 원자적(Q4) | 양쪽 동시 수정, 수정과 승인·시작 동시 발생 | B2: 버전 충돌 판정과 직렬화 |
| IDEM-05 | 승인 완료 상태 반환 | `IDEMPOTENCY_KEY_CONFLICT` | 같은 키 재시도. 버전이 바뀌었으면 `VERSION_CONFLICT`로 거부하고 구승인 재사용 금지(INV-07) | 승인 기록과 버전 바인딩 원자적 | 수정(승인 무효화)과 승인 동시 발생 | B2: 무효화와 승인의 순서 보장 |
| IDEM-06 | 진입한 라운드 참조 반환, 중복 진입 없음 | `IDEMPOTENCY_KEY_CONFLICT` | 같은 키 재시도. 이미 진입했으면 현재 라운드 상태 반환 | 자격 검사(양쪽 PASS·얼굴)+승인 확인+라운드 진입 원자적(INV-05/07/08) | 양쪽 동시 시작, 시작과 조건 수정 동시 발생 | B2: 시작 경합 직렬화, 라운드 적용 버전 고정 보장 |
| IDEM-07 | 제출 집합 그대로 반환 | 마감 전이면 수정 제출로 수용할지, 키 충돌로 거부할지 슬라이스에서 확정. 마감 후는 `ROUND_CLOSED` | 같은 키 재시도. 마감 경계에서는 서버 시각 판정이 우선 | 제출 집합 교체 원자적. 집계는 양 구성원 집합 교집합(C-55) | 마감 시각 경계 제출, 양 구성원 동시 제출 | B2: 마감 판정과 집계·배정 연결 |
| IDEM-08 | 기존 그룹 반환, 추가 개설 없음 | 해당 없음(서버 내부 전이) | 마감 처리 재실행 시 기존 배정 결과 재사용 | 배정 확정+그룹 개설+72시간 기한 기산 단일 원자 단위(INV-13/20/21) | 복수 상호 선택 간선 경합에서 팀당 한 쌍만 배정 | B2: 배정 알고리즘 경합과 유일성 강제 방식 |
| IDEM-09 | 동의 완료 상태 반환 | `IDEMPOTENCY_KEY_CONFLICT` | 같은 키 재시도. 버전이 바뀌었으면 `VERSION_CONFLICT`, 구버전 동의 무효(INV-14) | 동의 기록과 버전 바인딩 원자적 | 제안 변경과 동의 동시 발생, 마지막 동의와 기한 만료 경합 | B2: 동의·만료 경합 판정 |
| IDEM-10 | 성립 확정 결과 반환 | 해당 없음(서버 내부 전이) | 성립 처리 재실행 시 기존 확정 결과 재사용 | 4인 동의 확인+예치 완료 확인+성립 전이가 원자적. 부분 예치로 성립 불가(INV-14/15) | 72시간 만료와 마지막 예치 경합, 일정 충돌 동시 확정(INV-25) | B2/B5 공동: 만료·예치 경합의 원자적 확정, 일정 충돌 직렬화 |
| IDEM-11 | 최초 차감 결과 반환, 추가 차감 없음 | `IDEMPOTENCY_KEY_CONFLICT` | 같은 키 재시도. 잔액 부족 오류도 스냅샷으로 반환 | 차감 분개+예치 상태 전이 원자적. 음수 잔액 불가(INV-16) | 동시 차감으로 잔액 부족 경합, 예치와 만료 경합 | B5: 원장 dedupe·부분 예치 방지·잔액 도출 방식 |
| IDEM-12 | 최초 반환 결과 반환 | 해당 없음(서버 내부 전이) | 반환 처리 재실행 시 기존 분개 재사용 | 반환 분개+예치 상태 전이 원자적 | 반환과 몰수 동시 판정, 이의제기와 반환 경합 | B5: 반환/몰수 상호 배타와 이의 처리 순서(OD-10 잔여) |
| IDEM-13 | 최초 몰수 결과 반환 | 해당 없음(서버 내부 전이) | 몰수 처리 재실행 시 기존 분개 재사용 | 몰수 분개+예치 상태 전이 원자적 | 노쇼 확정과 체크인·이의 경합 | B5: 몰수 판정 연결, 몰수금 귀속은 OD-04/10 잔여 |
| IDEM-14 | 참석 판정 결과 반환 | `IDEMPOTENCY_KEY_CONFLICT` | 같은 키 재시도. 판정 번복은 별도 운영 절차로만 | 참석 기록과 호감 자격 부여 연결 원자적(INV-18) | 체크인 창 경계, 부분 참석 판정 | B2: 참석 판정 전이와 부분 참석 정책(OD-10 잔여) |
| IDEM-15 | 호감 기록·Friendship 참조 반환 | `IDEMPOTENCY_KEY_CONFLICT` | 같은 키 재시도. 상호 성립 시 Friendship 1건만 생성(INV-19) | 호감 기록+상호 판정+Friendship 생성 원자적 | 양쪽 동시 호감으로 중복 생성 경합 | B2: 쌍 유일성 강제, 호감 철회·차단 상호작용(OD-10 잔여) |
| IDEM-16 | 삭제 접수·유예 상태 반환 | `IDEMPOTENCY_KEY_CONFLICT` | 같은 키 재시도. 삭제 완료 후 재요청은 계정 상태로 응답 | 삭제 요청 기록과 토큰 폐기·팀 파급의 원자성 범위는 B2/B9 확정 | 삭제와 진행 중 라운드·그룹·예치 경합 | B2/B9: 소속 팀·그룹 처리, 식별정보 삭제와 필수 보존 분리(INV-29). 타인 원장 훼손 금지 |
| IDEM-17 | 작업 단위 dedupe로 중복 실행 무효화 | 해당 없음 | claim 만료 후 재claim 시 dedupe 키로 중복 부작용 차단 | claim과 부작용 기록의 원자성 범위는 B6 확정 | 워커 중복 기동, 공급자 응답 유실 후 재발송 | B6: 발송 재시도 상한·중복 방지. APNs 전달 자체는 at-least-once이며 중복 표시 가능성은 클라이언트 collapse 정책과 함께 검토 |

## 4. 분류 요약

- 멱등 키 필수(클라이언트 생성): IDEM-01~07, IDEM-09, IDEM-11, IDEM-14~16.
- 도메인 dedupe 중심(서버 내부 전이): IDEM-08, IDEM-10, IDEM-12, IDEM-13, IDEM-17. 클라이언트 키가 없어도 재실행 안전성을 서버가 보장해야 한다.
- 자연 멱등에 가깝지만 키를 요구하는 대상(IDEM-03 해체, IDEM-05 승인, IDEM-16 삭제)은 결과 스냅샷 반환과 감사 추적을 위해 키를 유지한다.
- 조회 계약은 멱등 키를 요구하지 않는다. 단, 조회가 상태를 바꾸는 계약(읽음 처리 등)은 상태 변경으로 분류해 이 매트릭스의 공통 규칙을 적용한다.

## 5. B2/B5 통합 규칙

- **요청 키와 canonical operation 분리**: 요청 receipt는 응답 재생용이고, 영속 업무 dedupe는 canonical operation이 담당한다. receipt TTL이 지나도, 새 키로 재실행해도 업무 효과는 1회만 발생한다. 대표 canonical operation: `hold_batch:{appointment_version_id}`, `settle:{hold_id}`(반환·몰수 공통, 방향을 키에 넣지 않음), `rematch:{round_id}:{team_id}:{accepted_quote_id}`, grant identity, 수락 소비·쌍 UNIQUE, 라운드/Team 엔트리 UNIQUE.
- **동일 키·동일 payload**: 현재 인가를 재검사한 뒤 저장된 성공 결과를 반환한다. 성공 replay는 기한·상태 검사보다 앞서지만 현재 인가보다 앞설 수 없으며, 권한 철회 후 과거 payload를 반환하지 않는다.
- **동일 키·상이 payload**: `422 IDEMPOTENCY_KEY_CONFLICT`. 투표 집합 변경도 예외 없이 422이며, 수정은 새 키와 최신 ballot revision으로 한다(IDEM-07). 의미 payload에는 대상 ID, 기준 버전·generation, 선택 집합 등 동작을 바꾸는 필드가 포함된다. 세션 토큰·원본 GPS·초대 원문은 replay 레코드에 저장하지 않는다.
- **응답 유실·결과 불명**: 같은 키로 재시도해 저장된 결과를 받는다. 업무 실패가 확정돼 조건이 바뀐 뒤의 재시도는 새 의도·새 키를 쓴다.
- **IDEM-06 정정**: dedupe 기준은 동일 조건 버전이 아니라 진행 중 엔트리 상태다. 같은 조건 버전으로 새 라운드에 합법적으로 재진입할 수 있다.
- **IDEM-11 정정**: 예치 client key는 APPT-02가 소유한다. CREDIT-02는 내부 batch이며 별도 client key가 없다.
- **IDEM-12/13 정정**: 반환·몰수는 이유별 키가 아니라 `settle:{hold_id}` 공통 업무 ID와 Hold 최초 정산 상호 배타로 dedupe한다.
- **worker**: claim/lease와 업무 CAS를 분리하고 commit 후 ack한다. 중복 전달은 원래 결과를 재생하고 stale intent는 canonical operation을 선점하지 않는 no-op이다(IDEM-17, lease 수치는 B6 의존).
- **미합의**: 실패 receipt 저장 정책(B2 영구 캐시 금지 vs B5 definitive 제한 저장), TTL, payload hash 정규화, 키 운반 방식, 진행 중 중복 응답은 RTD-01/02로 확정하지 않았다.

## 현재 Q11~Q13 경계 (충돌 IDEM 행 대체)
| IDEM | scope target / canonical operation |
|---|---|
|06|entry generation / hold_batch:entry; 대기 receipt 성공, batch 미소비|
|07|candidate pair+entry+generation / actor vote revision; resolution 승인 CAS|
|08|round+sorted team pair / assignment slots 양쪽 unique, group/appointment unique|
|09|RETIRED (4인 동의)|
|10|ASSIGN 자동 성립만, DETAIL expected revision 별도|
|11|entry/account Hold unique; settle:hold_id 방향 공통|
|03/12/13/14/17|typed source/revision, entry generation 및 권한 철회 fence; 기존 scope 유지|
신규 COND-07 target=entry generation+actor, 승인 revision/quote hash. RTD-01/02의 receipt/retry 규칙 전 API 공통.
