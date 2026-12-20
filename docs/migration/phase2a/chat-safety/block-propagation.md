# 차단 전파 — 기능별 효과

기준선 `77a5fef`. "차단"은 사용자 차단+지인 차단(`discovery_blocked`)을 뜻하고, 신고 효과는 별도 표기한다. 판정: **서버** = RPC/RLS/trigger 강제, **UI** = 클라이언트만, **UNKNOWN** = 확인 못 함. 규칙 SAFETY-040/052 참조.

전파의 축은 술어 3종이다.

- `pair_blocked(a,b)`: `user_blocks` 어느 방향이든 존재 (`infrastructure/supabase/migrations/202612020008_chat_safety.sql:1-4`)
- `discovery_blocked(a,b)`: `pair_blocked` OR `contact_blocks` digest 일치 양방향 (`infrastructure/supabase/migrations/202612050025_discovery_privacy.sql:56-63`)
- `socialing_safe_pair(a,b)`: a≠b AND NOT `discovery_blocked` AND 양방향 미기각(`status<>'DISMISSED'`) `target_user` 신고 없음 (`infrastructure/supabase/migrations/202612120109_socialing.sql:68-73`)

즉 **미기각 신고 1건만으로** 초대·팀 연결·후보·그룹 생성·Moment·푸시가 서버에서 끊긴다. RESOLVED 신고도 단절을 유지하며 기각해야 복원된다(의도 UNKNOWN, [unresolved.md](unresolved.md)).

| # | 기능 | 판정 | 차단 효과 | 신고 효과 | 근거 |
|---|---|---|---|---|---|
| 1 | 친구 탐색·초대 | **서버** | 초대 preview/accept가 safe_pair 검사, 차단 시 `unavailable`로 은폐. 그룹 초대 `eligible`에 discovery_blocked 포함, 대기 초대 DECLINED | 미기각 신고도 동일하게 차단 | `202612160156_v172_friend_invite_lifecycle.sql:31-82`, `202612050025_discovery_privacy.sql:140-144`, 테스트 `frontend/tests/integration/team-onboarding.mjs:81-102` |
| 2 | Team Formation | **서버** | `v15_link_friends` safe_pair 아니면 예외, `v15_pair_linked`에 safe_pair 포함이라 차단 후 기존 링크도 팀 자격 상실, 친구 목록 제외. 링크 행 자체는 삭제 안 됨(해제 시 복원 가능) | 미기각 신고도 동일 | `202612150133_v15_team_onboarding.sql:37-55`, `202612120109_socialing.sql:260-272` |
| 3 | Team Matching 후보 탐색 | **서버** (간접) | 후보 쌍 점수가 `socialing_pair_ok`(safe_pair 포함)를 요구하고 4개 교차 쌍 전부 통과해야 후보 생성. 후보 카드에 사진 없음 | 미기각 신고·지인 차단 쌍도 후보 제외. 재고려 경로도 unsafe 쌍 명시 제외 | `202612120110_socialing_matching.sql:18-28`, `202612150134_v15_round_matching.sql:205-220`, 테스트 `frontend/tests/integration/v15-rounds.mjs:83-89` |
| 4 | 그룹 생성 | **서버** | `friend_match_ready`가 4인 전 쌍 safe_pair+pair_ok 아니면 그룹 개설 대신 매칭 CLOSED. 기존 v15 방은 차단/신고 insert trigger로 즉시 닫힘(예치 SAFETY 반환, 비가역) | target_user/target_group 신고도 방 종료. 메시지 신고만으로는 닫히지 않음 | `202612140127_experience_socialing_activation.sql:17-63`, `202612150137_v15_commitments.sql:304-344` |
| 5 | 채팅·Realtime | **서버** (읽기/알림), 전송은 부분 | 메시지 읽기·RLS·미리보기·unread·인용에서 차단 쌍 제외, 답장 불가, 알림 미발송, revision bump로 캐시 폐기. **같은 그룹 메시지 전송 자체는 차단으로 막히지 않음**. 레거시 그룹은 pair_blocked만 봐서 지인 차단 미적용 | 일반 TEXT 메시지는 신고만으로 숨겨지지 않음(Moment/공유 제외) | `202612090079_friend_group_matching.sql:363-392`, `202612150141_v16_group_moments.sql:308-333`, `202612020008_chat_safety.sql:12-37` |
| 6 | 프로필 조회 | **서버** | `can_read_profile`이 discovery_blocked면 본인 외 false, app_query profile null, social_profile 동일, 직접 select는 user_id만+RLS | 신고만으로는 프로필 조회가 막히지 않음(safe_pair 맥락 제외) | `202612070043_v7_relationships.sql:138-145`, 테스트 `frontend/tests/integration/social-privacy.sql:90-94` |
| 7 | Moment 조회 | **서버** | `v16_moment_visible` safe_pair + 반응 목록 safe_pair. 작성자 이탈/비활성 시 전원 비공개 | 본인 신고한 Moment는 신고자에게만 숨김, 양방향 미기각 신고는 safe_pair로 상호 비공개 | `202612150141_v16_group_moments.sql:48-83`, 테스트 `frontend/tests/integration/v16-moments.mjs:256-320` |
| 8 | 미디어 접근 | **서버** (경로별 상이) | 프로필 사진: 그룹 사진은 share_photo+friend_room_pair(discovery_blocked), 실환경 타인 직접 읽기는 맥락 밖 불가. memory read/report는 discovery_blocked면 거부. Moment는 7번과 동일 | 공유/Moment는 신고자 숨김, memory는 신고해도 비공개 안 됨 | `202612170173_v173_push_delivery_authorization.sql:220-253`, `202612160155_v171_memory_photo_management_only.sql:34-36`. 체험 사진 preview 내부 차단 검사는 UNKNOWN |
| 9 | 연락처 공개 | **서버** (공개 자체가 없음) | 전화번호 반환 RPC 부재, digest 서버 내부 전용, contact_privacy 응답은 suffix만. 차단이 공개를 막는 구조가 아니라 공개 경로 부재 | 동일 | `202612130126_retire_discovery_exposures.sql:35-37`, 테스트 `frontend/tests/integration/social-privacy.sql:81-89`. C-06/C-67은 신설 계약 |
| 10 | Push 알림 | **서버** | 발송 직전 `push_guard_deliveries` safe_pair 재검사, 그룹 푸시 생성도 safe_pair, 레거시 채팅 알림 필터. 단 sender 정보 없는 알림은 차단 검사 예외 | 미기각 신고도 발송 차단 | `202612170170_v173_push_delivery.sql:102-131`, `202612150144_v16_group_notifications.sql:106-172`, 테스트 `frontend/tests/integration/push-lifecycle.mjs:186-205` |

UI만인 항목: **없음** (10개 전부 서버 강제가 확인됐으나, 기능 8의 체험 사진 preview 내부 차단 검사는 UNKNOWN으로 남았다). 클라이언트 캐시 clear(`frontend/src/lib/api.ts:106`)와 revision 수신 시 화면 폐기는 서버 강제의 보완이며, 캐시에 남은 데이터의 즉시 소멸은 UI 의존이다. 지인 차단 변경 시 상대 revision bump가 없어 상대 캐시 잔존 기간은 UNKNOWN이다.

교차 참조: 친구 탐색·초대/Team Formation/후보/그룹 생성은 Formation·Matching 축(A6), 프로필은 프로필 축(A9), 푸시는 알림 축과 겹치는 규칙이라 해당 축 카탈로그와 함께 봐야 한다. 본 문서는 차단 전파 관점의 정본이다.
