# 동시성 설계

[잠금 순서·격리·재시도](transaction-boundaries.md)를 모든 행에 적용한다. 아래의 쓰기·상태 갱신은 성공 커밋된 경우의 선형화 지점이다. 각 경쟁의 양 방향 및 실패 주입은 [테스트 매트릭스](concurrency-test-matrix.md)에 있다.

| 경합 / 보호 INV | 위험한 순서 | 트랜잭션·잠금·선형화 | 충돌과 기대 최종 상태 |
| --- | --- | --- | --- |
| C01 복수 팀 선택 / 01,02,04 | A와 B가 같은 사용자의 3팀을 읽고 각각 추가 | formation, 양쪽 account 배타 → 초대/대기. 재조회 후 Team 생성과 수락 소비 | 정확히 4팀. 패자는 `TEAM_LIMIT_REACHED`, 수락은 선택 대기. 슬롯 해제 뒤 새 의도 가능 |
| C02 같은 구성원 쌍 / 03 | 서로 다른 수락/배치가 동시에 같은 활성 쌍 부재를 확인 | formation, 동일 양 계정 정렬 잠금 + 활성 canonical pair UNIQUE, 삽입 | 하나만 생성. 다른 초대는 `DUPLICATE_TEAM`, 동일 소비 키 재생은 기존 team_id |
| C03 수락·취소·만료 / 04,26 | 유효 조회 뒤 다른 트랜잭션이 닫고 수락이 덮음 | invite, 계정 → batch → invitation → acceptance, DB 시각 후 상태 CAS | 취소/만료 승리 시 수락 불가. 먼저 수락되면 open 전용 취소·만료가 덮지 않음. 선택 대기 취소는 PD-01 |
| C04 해체와 시작 / 05,08,12,26 | 시작이 활성 상태를 읽고 해체 이후 엔트리 생성 | team/entry, 양 계정 → Team → Round. 해체 상태 또는 엔트리 삽입으로 승자 결정 | 해체 선행이면 시작 거부. 시작 선행이면 새 배정 가드는 해체 상태로 거부, 기존 라운드 최종 표시는 PD-02. 이미 개설된 Group/예치 불변 |
| C05 수정과 승인 / 07 | 상대가 v1을 읽고 수정 후 v2를 오승인 | team, 계정 → Team. current version CAS와 명시 승인 UNIQUE | 수정 선행이면 `VERSION_CONFLICT`. 승인 선행이면 v1에만 남고 수정 v2는 작성자만 승인 |
| C06 수정과 시작 / 07,08 | 시작이 v1 승인을 읽고 v2를 적용 | entry/team, 양 계정 → Team → Round. current version 확인과 엔트리 삽입 | 시작 선행 v1 고정. 수정 선행 stale v1은 `CONDITION_VERSION_MISMATCH`, v2 미승인은 `APPROVAL_INCOMPLETE` |
| C07 중복 시작 / 08,25 | 양쪽 팀원이 각각 엔트리 생성 | entry, Team 또는 엔트리 유일 키로 직렬화. 라운드 팀 복합 UNIQUE 및 진행 엔트리 제약 | 팀당 하나. 동일 라운드·버전 요청은 기존 엔트리 반환 제안. 다른 라운드/버전의 동시 진행 요청은 충돌. 공유 사용자의 다른 Team은 진행 가능 |
| C08 투표와 마감 / 20 | 마감 스냅샷 뒤 마지막 투표가 수용됨 | vote/round, Round 공유 vs 배타 + ballot revision. 투표 수정 직전 시각 판정, seal 이후 상태 읽기 | 마감 전 선형화된 최신 투표만 집계. 패자는 `ROUND_CLOSED`. 키 재생은 봉인된 표를 변경하지 않음 |
| C09 동일 후보 중복 배정 / 09,20,21 | A–B와 A–C가 서로 상대 쌍 고유 검사를 통과 | assignment, 네 account 공유 → 두 Team 정렬 → Round 배타, 양 Team 슬롯 삽입 | 한 간선만 확정, 패자 배정·Group·통지 전부 롤백. Worker는 기존 확정 결과 확인 후 허용 그래프만 재계산 |
| C10 두 약속 일정 충돌 / 14,15,25 | 서로 다른 Group이 공통 사용자 시간 부재를 각각 확인 | commitment, 4인 account 배타 → Group → Appointment → 예약 → B5. 점유 insert가 경쟁 가드 | 한 약속만 확정/예치. 패자는 `SCHEDULE_CONFLICT`, 타 그룹/시간 상세 비노출. 인접 범위는 PD-05 |
| C11 제안 수정과 구버전 동의 / 14 | 수정 시 v2 포인터만 쓰고 v1 동의를 v2에 합산 | proposal/commitment, account → Group → Appointment. 포인터 CAS/버전별 동의 | 수정 선행이면 `APPOINTMENT_VERSION_MISMATCH`. 동의 선행이면 수정 전까지만 유효. 확정까지 선행하면 forming 수정 불가 |
| C12 마지막 동의·예치와 72h / 13,14,15 | worker가 만료한 뒤 지연 예치가 성립하거나 기한 후 부분 차감 노출 | commitment/group, Group 배타 공통. B5는 동기 함수. 늦은 DB clock 확인 후 확정 갱신, 만료는 동일 행 상태 CAS | 기한 내 확정 먼저면 worker no-op, 만남은 이후 가능. 시각 경과/만료 선행이면 `APPOINTMENT_DEADLINE_EXCEEDED`, 예치와 예약 0. 일시적 또는 잔액 실패는 전체 롤백 |
| C13 Group 종료와 채팅/Moment / 29 | 권한 검사 뒤 종료되고, 쓰기/URL 발급/실시간 전달 발생 | group, lifecycle 배타 vs publish·민감 발급의 공유 인가. 조회는 요청 스냅샷에서 lifecycle·멤버·deadline을 하나로 검증. 엄격한 부여 경계는 인가 RPC의 공유 잠금 사용 | 종료 후 새 요청·publish 거부. 선행 커밋 데이터는 보존 정책까지 비공개. 기존 URL의 콘텐츠 철회는 B3 의존. 알림은 원문 없는 invalidation |
| C14 체크인·참석 판정 중복 / 15,18,28 | 두 worker가 참석과 노쇼를 별개로 확정하고 양쪽 정산 실행 | attendance, account → Group → Appointment → 해당 기록, attempt 및 decision revision CAS. 최종 판정+정산 의도 갱신 | 유효 최종 판정 하나 및 그에 대한 정산 의도 하나. 늦은 증거는 정책 심사 대상, 경쟁 쓰기로 판정을 번복하지 않음 |
| C15 동시 상호 호감 / 18,19 | 각 요청이 상대 신호를 못 보고 커밋하거나 둘 다 친구 생성 | affinity, 양 계정 공유 → 증거 scope → pair 행 배타, 후속 SELECT로 역방향 확인, Friendship UNIQUE | 방향 신호 두 건, 활성 Friendship 정확히 하나. Group 종료 후 기존 Friendship 유지 |
| C16 삭제와 진행 중 작업 / 12,16,29 | JWT가 살아 있는 동안 늦은 callback/동의가 상태를 되살리거나 purge가 공유 기록까지 삭제 | account 배타 epoch 변경 vs 도메인의 account 공유/배타. purge 선점도 epoch CAS. 앞선 도메인 커밋의 공유 기록·정산 의무 보존 | 삭제 선행 시 사용자 작업/구 epoch callback은 인가 거부. 도메인 선행 시 보존 분류로 귀결. 임의 연쇄 종료 없음. 시스템 정산은 독립 |
| C17 팀 선택·후보·배정과 안전 변경 / 09,10,24 | 기존 수락으로 새 차단 이후 팀이 성립하거나, 오래된 후보 계획이 게시·배정 | 팀 선택은 양 account guard 배타와 현재 안전 검사. 후보 게시/배정 전 관련 account guard 공유 및 최신 안전 조건 확인, 차단 변경도 같은 계정 배타. 조회 시 재인가 | 차단이 선행하면 선택 거부(차단 사실 비노출), 후보/배정 제외, 후행 시 후보 재인가 거부. 이미 배정된 Group의 파급은 PD-08 |

## 선택 근거

- 사용자 guard는 최대 4팀을 세는 두 사용자의 변동만 직렬화한다. 행 없는 COUNT나 단독 `CHECK`로 교차 행 상한을 표현할 수 없다. 고정 슬롯 1~4 유일성 방식은 강한 구조적 대안이며 활성 소속 동기화 비용이 생겨 여기서는 보호된 Team 쓰기와 카운트를 채택한다.
- 일정은 참여자별 UTC `tstzrange`와 `EXCLUDE USING gist (user_id WITH =, busy_span WITH &&)` 제안으로 방어한다. scalar equality opclass(`btree_gist` 등)는 Phase 2C pinned 환경에서 확인한다. 정책 함수는 확정 슬롯에서 최종 busy span을 계산하며 실제 장소·참석자 정보는 오류에 전달하지 않는다. 이동 시간처럼 인접 약속 간 비교가 필요하면 동일 사용자 잠금 아래 추가 검사한다. 범위 제약 도입이 막히면 guard 아래 일정 재검사와 전체 writer 봉인이 대안이다. [PostgreSQL 범위 제약](https://www.postgresql.org/docs/current/rangetypes.html#RANGETYPES-CONSTRAINT) · [btree_gist](https://www.postgresql.org/docs/current/btree-gist.html)
- 기본안은 전역 잠금 없이 짧은 대상별 락을 사용한다. 라운드 봉인/배정에서 동일 라운드만 공유하며, 후보 계산/성분 최적화는 트랜잭션 밖과 고정 입력에서 수행한다. 게시 시 대상 집합을 잠근 뒤 세대·정책·안전을 재확인하며 오래된 결과는 재계산한다. 장시간 CPU 작업과 공급자 호출을 락 안으로 들이면 마감·삭제·앱 요청이 같은 자원에서 대기한다. SERIALIZABLE 전체 적용은 재시도/비용을 늘리고 외부 작업과 보완 제약은 여전히 필요하다.
- 그룹 만료 worker가 지연되면 조회·쓰기 시 `forming && now >= deadline`을 비활성으로 평가한다. 네트워크에서 이미 수신·다운로드된 데이터 회수는 불가능하다. 저장소 직접 URL과 기존 구독에서 종료 뒤 새 데이터를 제공하는 문제는 B3가 인증 스트리밍이나 권한 재검사가 가능한 접근 경로로 해결한다.
