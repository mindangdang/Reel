# Phase 2A · Team Formation과 Team Matching

감사 기준선은 `77a5fef2bab954b7b66f54385bba0b6476e67ee0`이다. A1 그래프는 `066463895cd2b72727bcda9427504b68e09b0c8c`를 기준으로 생성됐으며 두 SHA 사이 Supabase 마이그레이션 변경은 0건이다. A1의 객체 ID와 직접·전이 간선을 탐색하고, 실제 분기·쓰기·권한은 기준선 SQL 및 호출부에서 확인했다. [A1 그래프](../db-graph/README.md) · [A2 계약](../api-contracts/README.md) · [제품 결정](../../01_PRODUCT_SPEC.md) · [기존 코드 감사](../../02_CODEBASE_AUDIT.md) · [이행 계획](../../05_MIGRATION_PLAN.md)

- Formation은 친구 연결과 매칭 신청을 분리한다. Expo의 초대 링크 수락은 연결을 만들고, 링크와 별개인 `start_team`이 선택한 2인 매칭 신청을 만든다. 영속 팀 프로필·다중 전화번호 발송·미선택자 처리는 Swift 서비스 인터페이스와 흐름에 표현되어 있고, 기준선의 해당 공개 RPC에서 독립 계약을 확인하지 못했다.
- Matching은 후보 발급 → 두 구성원의 제출·교집합 → 양 팀 교집합을 통과한 간선 → 컴포넌트별 배정 → 4인 방 순서다. `v15_pair_fit`은 공통 구성원이 있는 후보 쌍을 걸러낸다. `v15_choose_pairs`는 배정 수, 품질 합, 저장된 fairness 합 내림차순, 후보 UUID 배열 오름차순을 순서대로 비교한다.
- 현재 사용자별 신청 조회·큐·크레딧 한도·캐시와 팀별 후보·투표·결과가 섞여 있다. 개인 선호의 제거 범위와 안전·권한 적격성의 보존 범위를 각각 [요구사항 차이](target-gap.md)에 기록했다. 복수 팀의 활성 정의와 경쟁 시 정책은 [미결정 목록](unresolved.md)에 남겼다.

| 산출물 | 범위 |
| --- | --- |
| [규칙](rules.json) · [A1 연결](dependency-roots.json) | TEAM 규칙 29개, A1 ID를 규칙별로 매핑 |
| [상태 전이](state-transitions.md) | Formation 9개 상태·11개 전이, Matching 11개 상태·15개 전이 |
| [알고리즘](matching-algorithm.md) | 하드 필터, 기존 점수, 투표 및 4팀 할당 예시 |
| [단일 팀 가정](multi-team-gap.md) · [동시성](concurrency.md) | 영향 지점 14개, 위험 후보 5개 |
| [요구사항 차이](target-gap.md) · [미결정](unresolved.md) · [검증](test-mapping.md) | D-01/02/03/04/08, OD/UNKNOWN, 재현 및 테스트 공백 |

## 유효 정의와 이력

아래 번호는 마이그레이션 파일명의 순번이다. 하단 객체 목록은 실제 본문 또는 선언 위치를 링크하며, 후속 ACL과 이름 변경은 이력으로 분리했다.

| 경로 | 적용 순서와 현재 분기 |
| --- | --- |
| 친구 연결 | 133에서 링크·초대·기본 뷰를 도입하고, 기존 2인 신청의 연결을 이관했다. 기존 소셜링 초대를 수락할 때 살아 있는 133 트리거도 같은 링크를 기록한다. 156에서 공개 초대 RPC 및 preview를 교체했고, 161에서 완료 이력 backfill·trigger 및 뷰를 추가했다. |
| 신청·대기열 | 079에서 사용자별 그룹 큐와 cron을 만들었다. 109에서 신청·조건·V14 디스패처를 만들고, 114가 파트너 검토를 변경했다. 134가 109 디스패처를 `socialing_v14`로 옮겼다. 현재 공개 분기는 140이며, 위임된 V14도 160의 최종 record/view/availability를 호출한다. |
| 추천·마감 | 134의 ready·fit·open·unanimous·choose·create가 유효하다. 135는 구 유지보수를 `socialing_match_batch_v14`로 분리했다. 140의 submit/close/batch가 최종이며 140의 재고려 진입 함수는 162가 교체했다. |
| 결과·재탐색 | 140의 공개 라우터가 134의 뷰를 호출한다. 146에서 134 본문을 `v15_round_view_v16`로 이름 변경하고 현재 결과 래퍼를 추가했다. 136의 크레딧 기록과 146의 최종 견적 함수가 병행된다. |
| 방·후속 처리 | 079 이후 방 활성화 함수가 교체됐으며 최종 `friend_match_ready` 본문은 127이다. 134의 완료 경로가 이를 호출한다. 137은 V15 예치·참석·원장 후속 처리를 다룬다. 170–174의 푸시/가시성 변경은 알림 소비 경계다. |

A1의 방향은 `source_id → target_id`이다. 대표 경로는 공개 `socialing` → submit → close → choose/create → `friend_match_ready` → 큐/방이다. 배치 경로는 cron → `friend_group_job` → batch → 유지보수/open/close다. 그래프는 호출·읽기·쓰기·정책·객체 부속 간선 등을 함께 가지므로, 전이 도달 집합은 실제 단일 실행 경로보다 넓다. cron 상류 소비자가 수집되지 않은 A1 항목은 [규칙별 의존성](dependency-roots.json)과 [A1 미해결 목록](../db-graph/unresolved.json)에 남겨 두었다.

- Expo가 PostgREST로 친구 상태·초대·preview와 신청·투표·재탐색을 호출한다. 초대 링크 전달은 사용자가 공유하며, 라운드 리뷰와 결과 쿼리의 캐시는 계정 범위를 사용한다. [친구 API](../../../../frontend/src/features/social-profile/api.ts#L26) · [초대 화면](../../../../frontend/src/features/social-profile/FriendTeam.tsx) · [라운드 API](../../../../frontend/src/features/socialing/api.ts#L61) · [라운드 화면](../../../../frontend/src/features/socialing/RoundReview.tsx)
- Swift는 다중 초대, 수락자 선택, 프로필과 조건 저장을 서비스 인터페이스에 정의한다. 해당 서버 작업은 미연결 구현에서 오류를 반환한다. 백엔드 FastAPI 경로에서 위 추천·투표 RPC의 직접 소비는 확인되지 않았다. [Swift 서비스](../../../../ios/Reel/Onboarding/OnboardingService.swift#L59) · [FastAPI 소스](../../../../backend)
- 인접 Edge는 PASS 인증, 푸시 전달, 구 결제 경로를 맡는다. DB 함수가 라운드 후보 선택과 배정을 수행한다. [PASS](../../../../infrastructure/supabase/functions/pilot-verification/index.ts) · [푸시](../../../../infrastructure/supabase/functions/push-dispatch/index.ts) · [구 결제](../../../../infrastructure/supabase/functions/pilot-payments/index.ts)

### 규칙 시작 객체

DB 객체의 시그니처는 A1 객체 ID에서 가져왔다. 함수 본문과 제약 선언을 우선 연결했다.

규칙별 고유 시작 객체는 70개다. A1 전체 방향 간선을 따라 시작 객체를 제외한 1단계 객체 467개와 2단계 이상에서만 도달한 객체 4100개를 탐색했다.

| A1 객체 ID | 위치 |
| --- | --- |
| `constraint:app_private.friend_group_queue.friend_group_queue_pkey` | [079 4–14](../../../../infrastructure/supabase/migrations/202612090079_friend_group_matching.sql#L4-L14) |
| `constraint:app_private.v15_responses.v15_responses_pkey` | [134 85–94](../../../../infrastructure/supabase/migrations/202612150134_v15_round_matching.sql#L85-L94) |
| `constraint:app_private.v15_team_onboarding_invites.v15_team_onboarding_invites_token_hash_key` | [133 13–22](../../../../infrastructure/supabase/migrations/202612150133_v15_team_onboarding.sql#L13-L22) |
| `constraint:public.group_members.group_members_pkey` | [001 89–94](../../../../infrastructure/supabase/migrations/202612020001_schema.sql#L89-L94) |
| `cron:dongne-friend-group-match` | [079 174](../../../../infrastructure/supabase/migrations/202612090079_friend_group_matching.sql#L174) |
| `edge:pilot-payments` | [pilot-payments 1–157](../../../../infrastructure/supabase/functions/pilot-payments/index.ts#L1-L157) |
| `edge:pilot-verification` | [pilot-verification 1–160](../../../../infrastructure/supabase/functions/pilot-verification/index.ts#L1-L160) |
| `function:app_private.active(uuid)` | [002 15–27](../../../../infrastructure/supabase/migrations/202612020002_identity_discovery.sql#L15-L27) |
| `function:app_private.discovery_blocked(uuid, uuid)` | [025 57–63](../../../../infrastructure/supabase/migrations/202612050025_discovery_privacy.sql#L57-L63) |
| `function:app_private.friend_group_job()` | [121 36–56](../../../../infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql#L36-L56) |
| `function:app_private.friend_match_fit(app_private.friend_group_queue, app_private.friend_group_queue, integer, integer, double precision, integer, boolean)` | [079 46–60](../../../../infrastructure/supabase/migrations/202612090079_friend_group_matching.sql#L46-L60) |
| `function:app_private.friend_match_ready(uuid)` | [127 8–62](../../../../infrastructure/supabase/migrations/202612140127_experience_socialing_activation.sql#L8-L62) |
| `function:app_private.lock_state()` | [002 9–11](../../../../infrastructure/supabase/migrations/202612020002_identity_discovery.sql#L9-L11) |
| `function:app_private.socialing_available(uuid)` | [160 6–10](../../../../infrastructure/supabase/migrations/202612170160_v172_matching_location_and_preference_review.sql#L6-L10) |
| `function:app_private.socialing_common(tstzmultirange, integer, timestamp with time zone)` | [109 113–116](../../../../infrastructure/supabase/migrations/202612120109_socialing.sql#L113-L116) |
| `function:app_private.socialing_fit(app_private.socialing_preferences, app_private.socialing_preferences, text)` | [110 19–28](../../../../infrastructure/supabase/migrations/202612120110_socialing_matching.sql#L19-L28) |
| `function:app_private.socialing_match_batch()` | [140 391–409](../../../../infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql#L391-L409) |
| `function:app_private.socialing_match_batch_v14()` | [135 82–137](../../../../infrastructure/supabase/migrations/202612150135_v15_round_maintenance.sql#L82-L137) |
| `function:app_private.socialing_open(uuid, uuid)` | [109 57–61](../../../../infrastructure/supabase/migrations/202612120109_socialing.sql#L57-L61) |
| `function:app_private.socialing_pair_ok(app_private.socialing_preferences, app_private.socialing_preferences)` | [114 63–68](../../../../infrastructure/supabase/migrations/202612130114_socialing_partner_review.sql#L63-L68) |
| `function:app_private.socialing_record(uuid, app_private.socialing_units, jsonb)` | [160 32–61](../../../../infrastructure/supabase/migrations/202612170160_v172_matching_location_and_preference_review.sql#L32-L61) |
| `function:app_private.socialing_safe_pair(uuid, uuid)` | [109 69–73](../../../../infrastructure/supabase/migrations/202612120109_socialing.sql#L69-L73) |
| `function:app_private.socialing_v14(text, jsonb)` | [109 173–294](../../../../infrastructure/supabase/migrations/202612120109_socialing.sql#L173-L294) |
| `function:app_private.socialing_view(uuid, app_private.socialing_units)` | [160 65–84](../../../../infrastructure/supabase/migrations/202612170160_v172_matching_location_and_preference_review.sql#L65-L84) |
| `function:app_private.socialing_windows(jsonb)` | [109 90–110](../../../../infrastructure/supabase/migrations/202612120109_socialing.sql#L90-L110) |
| `function:app_private.v15_choose_pairs(uuid[], uuid[], uuid[], uuid[], numeric[], numeric[])` | [134 235–254](../../../../infrastructure/supabase/migrations/202612150134_v15_round_matching.sql#L235-L254) |
| `function:app_private.v15_close_round(uuid, timestamp with time zone)` | [140 106–175](../../../../infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql#L106-L175) |
| `function:app_private.v15_create_match(app_private.v15_candidates, timestamp with time zone)` | [134 368–408](../../../../infrastructure/supabase/migrations/202612150134_v15_round_matching.sql#L368-L408) |
| `function:app_private.v15_credit_record(uuid, text, text, integer, uuid, uuid)` | [136 28–58](../../../../infrastructure/supabase/migrations/202612150136_v15_credit_ledger.sql#L28-L58) |
| `function:app_private.v15_day_windows(tstzmultirange, integer, timestamp with time zone)` | [134 175–182](../../../../infrastructure/supabase/migrations/202612150134_v15_round_matching.sql#L175-L182) |
| `function:app_private.v15_link_accepted_socialing()` | [133 71–79](../../../../infrastructure/supabase/migrations/202612150133_v15_team_onboarding.sql#L71-L79) |
| `function:app_private.v15_link_friends(uuid, uuid)` | [133 50–68](../../../../infrastructure/supabase/migrations/202612150133_v15_team_onboarding.sql#L50-L68) |
| `function:app_private.v15_live_windows(app_private.v15_candidates, timestamp with time zone)` | [134 225–229](../../../../infrastructure/supabase/migrations/202612150134_v15_round_matching.sql#L225-L229) |
| `function:app_private.v15_open_round(timestamp with time zone)` | [134 257–348](../../../../infrastructure/supabase/migrations/202612150134_v15_round_matching.sql#L257-L348) |
| `function:app_private.v15_pair_fit(uuid, uuid, timestamp with time zone)` | [134 185–222](../../../../infrastructure/supabase/migrations/202612150134_v15_round_matching.sql#L185-L222) |
| `function:app_private.v15_pair_linked(uuid, uuid)` | [133 37–41](../../../../infrastructure/supabase/migrations/202612150133_v15_team_onboarding.sql#L37-L41) |
| `function:app_private.v15_rematch_quote(app_private.socialing_units, timestamp with time zone)` | [146 21–34](../../../../infrastructure/supabase/migrations/202612160146_v17_match_result.sql#L21-L34) |
| `function:app_private.v15_round_view(uuid, app_private.socialing_units)` | [146 4–16](../../../../infrastructure/supabase/migrations/202612160146_v17_match_result.sql#L4-L16) |
| `function:app_private.v15_round_view_v16(uuid, app_private.socialing_units)` | [134 501–549](../../../../infrastructure/supabase/migrations/202612150134_v15_round_matching.sql#L501-L549) |
| `function:app_private.v15_search_ready(uuid, timestamp with time zone)` | [134 161–171](../../../../infrastructure/supabase/migrations/202612150134_v15_round_matching.sql#L161-L171) |
| `function:app_private.v15_submit_round(uuid, app_private.socialing_units, text, jsonb)` | [140 243–276](../../../../infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql#L243-L276) |
| `function:app_private.v15_team_eligible(uuid)` | [133 44–47](../../../../infrastructure/supabase/migrations/202612150133_v15_team_onboarding.sql#L44-L47) |
| `function:app_private.v15_team_onboarding_view(uuid)` | [161 26–44](../../../../infrastructure/supabase/migrations/202612170161_v172_preserve_friend_setup.sql#L26-L44) |
| `function:app_private.v15_unanimous(uuid, uuid, uuid)` | [134 351–355](../../../../infrastructure/supabase/migrations/202612150134_v15_round_matching.sql#L351-L355) |
| `function:app_private.v16_consent_to_reconsider(uuid, app_private.socialing_units, jsonb, timestamp with time zone)` | [162 55–108](../../../../infrastructure/supabase/migrations/202612170162_v172_independent_matching_location.sql#L55-L108) |
| `function:app_private.v16_reconsider_edges(uuid, uuid, timestamp with time zone)` | [140 28–51](../../../../infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql#L28-L51) |
| `function:app_private.v16_reconsider_live(app_private.v15_round_teams, timestamp with time zone)` | [140 61–76](../../../../infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql#L61-L76) |
| `function:app_private.v16_release_reconsideration(uuid, uuid)` | [140 97–103](../../../../infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql#L97-L103) |
| `function:app_private.v16_save_reconsideration(uuid, uuid, timestamp with time zone)` | [140 79–94](../../../../infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql#L79-L94) |
| `function:app_private.v172_mark_team_setup()` | [161 14–19](../../../../infrastructure/supabase/migrations/202612170161_v172_preserve_friend_setup.sql#L14-L19) |
| `index:app_private.v15_team_one_pending_invite` | [133 23](../../../../infrastructure/supabase/migrations/202612150133_v15_team_onboarding.sql#L23) |
| `rpc:public.socialing(text, jsonb)` | [140 279–388](../../../../infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql#L279-L388) |
| `rpc:public.v15_team_invite_preview(text)` | [156 12–36](../../../../infrastructure/supabase/migrations/202612160156_v172_friend_invite_lifecycle.sql#L12-L36) |
| `rpc:public.v15_team_onboarding(text, jsonb)` | [156 39–98](../../../../infrastructure/supabase/migrations/202612160156_v172_friend_invite_lifecycle.sql#L39-L98) |
| `table:app_private.friend_group_matches` | [079 2](../../../../infrastructure/supabase/migrations/202612090079_friend_group_matching.sql#L2) |
| `table:app_private.friend_group_queue` | [079 9](../../../../infrastructure/supabase/migrations/202612090079_friend_group_matching.sql#L9) |
| `table:app_private.socialing_preferences` | [109 22](../../../../infrastructure/supabase/migrations/202612120109_socialing.sql#L22) |
| `table:app_private.socialing_units` | [109 2](../../../../infrastructure/supabase/migrations/202612120109_socialing.sql#L2) |
| `table:app_private.v15_activity_choices` | [134 30](../../../../infrastructure/supabase/migrations/202612150134_v15_round_matching.sql#L30) |
| `table:app_private.v15_candidates` | [134 65](../../../../infrastructure/supabase/migrations/202612150134_v15_round_matching.sql#L65) |
| `table:app_private.v15_rematches` | [134 95](../../../../infrastructure/supabase/migrations/202612150134_v15_round_matching.sql#L95) |
| `table:app_private.v15_responses` | [134 85](../../../../infrastructure/supabase/migrations/202612150134_v15_round_matching.sql#L85) |
| `table:app_private.v15_round_teams` | [134 53](../../../../infrastructure/supabase/migrations/202612150134_v15_round_matching.sql#L53) |
| `table:app_private.v15_searches` | [134 24](../../../../infrastructure/supabase/migrations/202612150134_v15_round_matching.sql#L24) |
| `table:app_private.v15_team_onboarding_invites` | [133 13](../../../../infrastructure/supabase/migrations/202612150133_v15_team_onboarding.sql#L13) |
| `table:app_private.v15_team_onboarding_links` | [133 2](../../../../infrastructure/supabase/migrations/202612150133_v15_team_onboarding.sql#L2) |
| `table:app_private.v172_team_setup` | [161 2](../../../../infrastructure/supabase/migrations/202612170161_v172_preserve_friend_setup.sql#L2) |
| `table:public.group_members` | [001 89–94](../../../../infrastructure/supabase/migrations/202612020001_schema.sql#L89-L94) |
| `trigger:app_private.socialing_units.v15_link_accepted_socialing` | [133 80–82](../../../../infrastructure/supabase/migrations/202612150133_v15_team_onboarding.sql#L80-L82) |
| `trigger:app_private.v15_team_onboarding_links.v172_mark_team_setup` | [161 22–23](../../../../infrastructure/supabase/migrations/202612170161_v172_preserve_friend_setup.sql#L22-L23) |
