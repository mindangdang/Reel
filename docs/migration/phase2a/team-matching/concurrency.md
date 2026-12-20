# 트랜잭션과 동시성

[정의 목록](README.md#유효-정의와-이력)의 002 lock_state()는 단일 전역 advisory transaction lock을 획득한다. 사용자·팀별 row lock이 아니다. v15_team_onboarding의 쓰기, 최종 socialing의 시작/쓰기, 레거시 쓰기 디스패처, open/close/batch와 friend_group_job이 같은 키를 쓴다. RPC 쓰기, 알림 DB 기록, 감사 이벤트, 크레딧, 매치·멤버 저장은 호출의 트랜잭션에 함께 있다. status/preview는 읽기 전용이고 결과는 뒤의 쓰기를 예약하지 않는다.

| 사례 | 현재 보호와 원자성 | 관측 경계 |
| --- | --- | --- |
| 동시에 팀 생성 | 잠금 획득 후 두 사용자의 socialing_open 및 큐 상태를 검사하고 unit+search를 삽입한다. 순차 또는 정상 RPC 동시 요청에서 공통 구성원으로 두 활성 신청을 열지 못한다. TEAM-006 | open 검사에는 partial unique가 없다. 공통 lock을 따르는 경로에 한정하며 다중 팀 ≤4에는 별도 검증이 필요하다. R1 |
| 동시에 초대 발행·수락 | 발신 PENDING partial unique, 토큰 식별 유일, 링크 정렬 쌍 unique/upsert. 잠금 아래 발행 교체와 응답 판정. 동일 응답자/액션 재생은 view, 서로 다른 수락자 중 한 명만 성공 | 같은 친구에 대한 주소별 중복 제약 없음. 링크는 수신자 미지정이고 A/B 발급은 별개의 초대다. 공유 UI 순서와 발송 멱등성은 별개. TEAM-002/004 |
| 동일 팀의 라운드 참가 | 전체 배치, open_round가 동일 잠금. released_at IS NULL의 unit partial unique, (round,unit) PK, (round,a,b) unique 및 끝점 FK. 정책 last_round_at도 같은 트랜잭션 | 보호 단위는 unit이다. 여러 팀에 속한 동일 사람을 여러 후보 성분에 배치하는 경우는 기존 open gate 밖이다. TEAM-013/014, R1 |
| 동시 투표·수정 | RPC 잠금 뒤 멤버·round·마감·후보 검증, (round,unit,uid) upsert, 이어 close. 다른 두 사람은 각 행 보존. 동일 사람 재제출은 직렬화된 마지막 제출, 먼저 정산되면 이후 호출 거부 | 전송 idempotency key 부재, 이벤트 반복 가능. 순서에 따라 조기 종료 전 편집 창이 닫힌다. TEAM-015/016 |
| 중복 배정 | close lock 및 closed_at 미설정 검사. 서로 겹치지 않는 unit 최적화, 한 간선별 match FK 유일, 성공 시 후보 match/양 팀 release/마감 같은 트랜잭션 | 후보의 match UNIQUE는 서로 다른 match로 같은 후보를 갱신하는 것 자체를 막는 제약이 아니다. 직접 private helper 동시 실행까지의 안전은 증명되지 않았다. TEAM-017/018, R2 |
| 중복 그룹 | friend_match_ready의 PROPOSED 조건, 활성 큐 자격 및 4인 roster, 매치 ACTIVE 전이, group_members PK. 그룹 생성 실패 시 전체 caller rollback | 그룹의 동일 논리 시도별 전역 unique가 확인되지 않았다. 현재 함수 호출 lock과 상태에 의존한다. 후보 쌍 공통 구성원 제외는 서로 다른 두 배정 간 중복 사용자까지 막지 않는다. 독립 unit이 같은 사용자를 공유하면 먼저 생성한 방의 큐 점유가 후속 간선 search_ready에 영향을 주고 재최적화하지 않는다. R1/R2 |
| 만료 틱 vs 사용자 요청 | 같은 lock의 batch/close와 쓰기 RPC, 기한 비교 후 전이. 마감 시각은 쓰기 판정에 포함되고 EXPIRED 상태 기록은 주기 작업에서 따라온다 | clock은 기본 statement_timestamp, RPC는 잠금 전에 확보하는 시각도 있다. 잠금 대기 중 기한 경과의 벽시계 선형화와 경계 테스트 결여. R3 |
| 연결 해제·신청 철회 vs 매칭 | disconnect/cancel/close 공유 lock. 먼저 해제하면 ready=false; 먼저 배정하면 disconnect는 링크만 변경. cancel은 열린 참가 WITHDRAWN 후 정산, MATCHED 취소 거부 | 다중 팀 탈퇴/해체와 기존 방·예치·채팅 연쇄 정책 없음. 외부 상태 쓰기 전부가 같은 잠금에 참가하는지 검증하지 않았다. R4 |
| 재탐색 중복 차감 | 잠금 아래 동일 quote 동의 두 행·잔액 검사, 사용자별 원장 dedupe 키 및 (round,unit,uid) 이력 PK, 이미 REMATCH인 agree 단락 | 다른 지출 경로·다중 팀 간 공용 한도 경쟁은 후속 경합 검증 필요. R5 |

R1–R5의 재현 공백은 [미해결 항목](unresolved.md)과 [테스트 매핑](test-mapping.md)에 있다. 현재 경로의 직렬화 증거를 새 저장 모델의 불변식으로 간주할 수 없다.
