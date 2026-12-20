# 계약 불일치 목록 (클라이언트 Zod/호출 vs 서버 구현 vs 목표 Contract)

- 기준선: main `96614cc582c23dd8819d11a98f8444959a682ba3` (PR #50 병합 후)
- 대조 축: A 클라이언트 Zod·요청 리터럴(축 A) vs B SQL·Edge·FastAPI 서버 구현(축 B/C) vs C 목표 Contract C-01~C-71(03 문서).
- 단위: 계약+유형으로 그룹핑하고 필드 목록을 나열한다. 필드 단위 항목은 정적 추출 한계(디스패처 세그먼트 과대근사, 중첩 객체 평탄화, 응답 키 추출 누락) 때문에 **후보**이며, Phase 2B 동결 전 실행 캡처/본문 정독으로 확정해야 한다.
- 심각도: P0 = Phase 2B 계약 동결 전 결정·설계 없으면 목표 흐름 성립 불가. P1 = 보안/정합성 위험 또는 대규모 재작업. P2 = 그 외 후보·정리 항목.
- **거짓 양성 주의(표본 기반)**: 필드 단위 항목 450건(TYPE/REQUIRED/NULLABILITY/RESPONSE + CLIENT_ONLY request-field)은 정적 추출 아티팩트를 상당 비율 포함할 수 있다. 독립 검수 표본에서 확인된 거짓 양성 3건(social_pods--status TYPE: 중첩 people 배열 평탄화, discovery_preview--get REQUIRED: 클라이언트 요청 스키마 열거 불가라 미전송 증거 없음, group_preflight CLIENT_ONLY body: RPC 인자 봉투 이름을 payload 필드로 오인)은 아래 표에 ⚠추출 아티팩트로 표시하고 집계에서 제외했다. 확인된 3건 외의 아티팩트 비율은 전수 재검증 전에는 미측정이며, 필드 단위 항목을 확정 판정으로 쓰면 안 된다.
- REQUIRED_MISMATCH 중 클라이언트 근거가 빈 항목이 20건 있다(아티팩트 제외 후 기준). 클라이언트 요청 스키마를 열거할 수 없어 미전송을 입증하지 못한 항목이므로 표에서 `(클라이언트 근거 없음)`으로 표시하며, 서버 필수 판정 자체도 세그먼트 과대근사일 수 있다.
- **세그먼트 과대근사**: RPC action 행 448행의 요청 필드·auth checks·오류는 action 세그먼트 과대근사다(contracts.json `segment_overapprox` 플래그). 공유 구간의 필드/검사가 다른 action 행에 혼입될 수 있다(표본: friend_points--wallet, app_command--attend, activity_connections--accept). 특히 `active()` 게이트 검사는 450행에 기록돼 있으나 이는 과대근사를 포함한 상한이고, decision_impacts D-04 12행은 PASS 게이트를 직접 재설계해야 하는 계약의 하한이다. PASS 게이트 영향 범위의 정본으로 어느 숫자도 단독 사용하면 안 되며, 실제 범위는 그 사이에서 Phase 2B 본문 정독으로 확정한다.

## 집계

| 유형 | 정의 | 항목 | P0 | P1 | P2 |
|---|---|---|---|---|---|
| TYPE_MISMATCH | 클라이언트 타입과 서버 타입의 계열이 다름 | 3 | 0 | 1 | 2 |
| REQUIRED_MISMATCH | 필수/선택 판정이 클라이언트와 서버(또는 목표 계약)에서 다름 | 138 | 1 | 0 | 137 |
| NULLABILITY_MISMATCH | nullable 판정이 다름 | 5 | 0 | 0 | 5 |
| RESPONSE_MISMATCH | 응답 필드 집합이 클라이언트 Zod 가정과 서버 추출에서 다름 | 275 | 0 | 1 | 274 |
| ERROR_MISMATCH | 오류 코드·본문 형식이 클라이언트 처리와 서버 구현에서 다름 | 6 | 0 | 1 | 5 |
| AUTH_MISMATCH | 인증·인가 경계가 클라이언트/목표 등급 모델과 서버 구현에서 다름 | 44 | 2 | 3 | 39 |
| CLIENT_ONLY | 클라이언트에만 존재(서버 계약/필드 없음) | 36 | 1 | 6 | 29 |
| SERVER_ONLY | 서버에만 존재(클라이언트 소비자 없음) | 169 | 0 | 0 | 169 |
| UNKNOWN | 정적 추출로 확정 불가. 클라이언트 가정을 서버 사실로 대체하지 않음 | 427 | 0 | 10 | 417 |
| **합계** | 확인된 추출 아티팩트 3건 제외(표에는 ⚠ 표시로 남김) | **1103** | **4** | **22** | **1077** |

## P0/P1 하이라이트

### P0 AUTH_MISMATCH / pass-gate-position — `EDGE-pilot-verification--identity-start`

- 영향: 전화 가입 후 PASS 미완료 상태(user 등급)가 현행 계약에 없음. Formation 허용 범위(OD-03) 결정 전에는 C-12/C-50 등급 모델을 동결할 수 없음
- 클라이언트/목표 근거: `docs/migration/01_PRODUCT_SPEC.md:174 (D-04: 매칭 참여 전 PASS, 서버 강제)`
- 서버 근거: `현행: app_private.active()가 identity+face+프로필+연령을 모두 요구(가입 게이트) — rpc-contracts auth.checks 전수`
- 후속: Phase 2B: OD-03 결정 후 등급별 게이트 표 확정

### P0 AUTH_MISMATCH / phone-otp-absent — `AUTH-signInWithOtp`

- 영향: 목표 가입 경로(C-02/C-03)에 대응하는 기존 계약 부재. SMS 공급자·rate-limit·번호 형식 정책 미정
- 클라이언트/목표 근거: `docs/migration/01_PRODUCT_SPEC.md:175 (D-05: 6자리 Supabase SMS OTP)`
- 서버 근거: `현행 signInWithOtp/verifyOtp는 이메일 OTP(F-03 모바일 RETIRED). 전화 OTP 호출 전수 없음(축 C)`
- 후속: Phase 2B: C-02/C-03 계약 신설, OD-05 공급자 결정

### P0 REQUIRED_MISMATCH / team-id-scope-absent — `RPC-v15_team_onboarding--invite`

- 영향: 최대 4팀(D-03)에서 초대 배치·수락·선택·조건·투표·알림이 어느 팀인지 식별 불가. C-14(팀원 선택+상한 원자 검사)/C-51(내 팀 목록)/C-65(배치 관리)는 기존 계약 부재
- 클라이언트/목표 근거: `docs/migration/03_TARGET_ARCHITECTURE.md:71 (모든 팀·매칭 계약은 team_id 명시 인자)`
- 서버 근거: `현행 v15_team_onboarding/socialing/friend_group 요청 필드에 team_id 없음(단수 팀 가정)`
- 후속: Phase 2B: team_id 스코프 + C-14/C-51/C-52/C-65 신설 설계

### P0 CLIENT_ONLY / teammate-choice-absent — `RPC-v15_team_onboarding--status`

- 영향: Team Formation 핵심 전이(선택→팀 확정)가 서버 계약에 없음. 미선택자 통지 의무도 계약 부재
- 클라이언트/목표 근거: `docs/migration/01_PRODUCT_SPEC.md:100 (F-27 수락자 중 1명 선택 REQUIRED)`
- 서버 근거: `서버에 선택 액션 없음. Swift Demo/Unconnected 서비스만 존재(실호출 0건)`
- 후속: Phase 2B: C-14 신설

### P1 RESPONSE_MISMATCH / capability-absent — `RPC-app_query--self`

- 영향: 게이트 거부 사유를 클라이언트가 구분 불가. PASS_REQUIRED 등 구조화 오류 부재
- 클라이언트/목표 근거: `docs/migration/03_TARGET_ARCHITECTURE.md:124 (C-50 capability)`
- 서버 근거: `현행 self/profile 응답에 등급·PASS·제한 상태 필드 없음(추출 기준)`
- 후속: Phase 2B: C-50 신설 + 오류 taxonomy

### P1 TYPE_MISMATCH / expo-push-token — `EDGE-push-dispatch`

- 영향: APNs 디바이스 토큰·topic·환경 구분 계약(C-26/C-60) 부재. 토큰 생명주기 재설계 필요
- 클라이언트/목표 근거: `docs/migration/01_PRODUCT_SPEC.md:182 (D-12 APNs 직접)`
- 서버 근거: `현행 push-dispatch는 Expo Push(exp.host) 발송, 등록 토큰도 Expo 형식`
- 후속: Phase 2B: C-26/C-60 설계, OD-16/OD-21 프로비저닝

### P1 AUTH_MISMATCH / anon-push-reconcile — `RPC-reconcile_push_installation`

- 영향: 토큰 탈취/오등록 표면
- 클라이언트/목표 근거: `docs/migration/03_TARGET_ARCHITECTURE.md:100 (C-26: proof 없는 anon 등록 불가)`
- 서버 근거: `anon EXECUTE 가능. 서버 발급 proof 없이 사전 조정 가능(TD-021)`
- 후속: Phase 2B: proof 챌린지 또는 anon 경로 제거

### P1 AUTH_MISMATCH / origin-gate-native — `EDGE-pilot-verification--identity-start`

- 영향: 네이티브(Swift) 호출 경계가 계약마다 다름. env 단일 장애점
- 클라이언트/목표 근거: `docs/migration/03_TARGET_ARCHITECTURE.md:106 (C-32 Bearer + 서버 인가)`
- 서버 근거: `pilot-verification은 Origin 게이트(부재 통과, env 미설정 시 워커 포함 전면 403). pilot-payments는 Origin 정확 일치, FastAPI는 allowlist 정확히 1개로 서로 다름`
- 후속: Phase 2B: C-32로 통일

### P1 AUTH_MISMATCH / worker-secret-plaintext — `EDGE-transit-refresh`

- 영향: 워커 secret 비교가 다른 워커(SHA-256 digest, ≥32자 fail-closed)와 다름. 사용자 JWT와도 혼재
- 클라이언트/목표 근거: —
- 서버 근거: `transit-refresh/index.ts:13-19 평문 !== 비교, 최소 길이 없음(축 C)`
- 후속: Phase 2B: 워커 인증 통일(C-69 처분과 연동)

### P1 ERROR_MISMATCH / error-format-heterogeneity — `EDGE-pilot-payments--start`

- 영향: 클라이언트가 코드로 분기 불가. 03 §4.1 구조화 오류와 불일치
- 클라이언트/목표 근거: —
- 서버 근거: `함수별 오류 본문 상이: 코드 문자열/영문 메시지/한국어 메시지/{ok:false} 무코드/빈 본문/FastAPI {detail} (축 C 요약)`
- 후속: Phase 2B: 오류 taxonomy 전 계약 적용

### P1 CLIENT_ONLY / web-surface-absent — `RPC-v15_team_invite_preview`

- 영향: 웹 가입·체험·핸드오프 흐름을 기존 계약으로 구성 불가
- 클라이언트/목표 근거: `docs/migration/01_PRODUCT_SPEC.md:179 (D-09 웹 표면)`; `docs/migration/01_PRODUCT_SPEC.md:134 (F-61 웹 체험 REQUIRED)`
- 서버 근거: `웹 체험(C-61)·웹→앱 핸드오프(C-62) 계약 부재. 초대 미리보기는 상태/만료만 반환`
- 후속: Phase 2B: C-33/C-61/C-62, OD-19 결정

### P1 CLIENT_ONLY / direct-access — 테이블·Realtime 직접 접근 5건

- 영향: 서버 계약 없이 테이블/Realtime에 직접 접근한다. 03 §2는 테이블 직접 조회 금지와 invalidation 전용 realtime을 규정하므로 RPC 조회 + invalidation 구독으로 교체해야 한다. RLS·publication 설정은 UNKNOWN.
- `REALTIME-chat_policy_revisions` — 소비자 근거 `frontend/src/app/_layout.tsx:42`
- `REALTIME-discovery_revisions` — 소비자 근거 `frontend/src/features/discovery/api.ts:47`
- `REALTIME-meeting_revisions` — 소비자 근거 `frontend/src/features/meetings/api.ts:23`
- `REALTIME-group-messages` — 소비자 근거 `frontend/src/features/chat/useGroupChat.ts:64`
- `TABLE-chat_policy_revisions--select` — 소비자 근거 `frontend/src/features/chat/useGroupChat.ts:23`

### P1 UNKNOWN / response-schema — 핵심 도메인 응답 스키마 UNKNOWN 10건

- 영향: 형성/매칭/홈 핵심 계약의 서버 응답을 확정할 수 없어 클라이언트 Zod가 사실상 정본인 상태다. Phase 2B 동결 전 응답 캡처가 필요하다. 전체 UNKNOWN 응답 행은 아래 UNKNOWN 절 참조.
- `RPC-app_query--groups` — 클라이언트 가정 필드 `activatedAt`, `canChat`, `creator`, `deadline`, `declinedCount`, `description`, `friendGroup`, `id` 외 10개; 근거 `frontend/src/lib/app-contract.ts:77`
- `RPC-app_query--meetings` — 클라이언트 가정 필드 `activeMembers`, `address`, `amount`, `canCheckIn`, `cancelUntil`, `candidates`, `checkinClosesAt`, `checkinOpensAt` 외 12개; 근거 `frontend/src/lib/app-contract.ts:77`
- `RPC-app_query--moderation` — 클라이언트 가정 필드 `disputes`, `noShows`, `reports`; 근거 `frontend/src/lib/app-contract.ts:77`
- `RPC-app_query--notifications` — 클라이언트 가정 필드 `body`, `created_at`, `id`, `path`, `read_at`, `title`; 근거 `frontend/src/lib/app-contract.ts:77`
- `RPC-socialing--accept_link` — 클라이언트 가정 필드 `activity`, `confirmed`, `district`, `expiresAt`, `id`, `linkInvite`, `myConditions`, `owner` 외 10개; 근거 `frontend/src/features/socialing/contract.ts:39`
- `RPC-socialing--accept_peer` — 클라이언트 가정 필드 `activity`, `confirmed`, `district`, `expiresAt`, `id`, `linkInvite`, `myConditions`, `owner` 외 10개; 근거 `frontend/src/features/socialing/contract.ts:39`
- `RPC-socialing--decline` — 클라이언트 가정 필드 `activity`, `confirmed`, `district`, `expiresAt`, `id`, `linkInvite`, `myConditions`, `owner` 외 10개; 근거 `frontend/src/features/socialing/contract.ts:39`
- `RPC-socialing--districts` — 클라이언트 가정 필드 `(root)`; 근거 `frontend/src/features/socialing/api.ts:31`
- `RPC-socialing--peers` — 클라이언트 가정 필드 `id`, `name`; 근거 `frontend/src/features/socialing/api.ts:24`
- `RPC-socialing--round_rematch` — 클라이언트 가정 필드 `activities`, `assignment`, `availableAt`, `candidates`, `deadline`, `eligible`, `enabled`, `myRematch` 외 9개; 근거 `frontend/src/features/socialing/contract.ts:95`

## TYPE_MISMATCH

클라이언트 타입과 서버 타입의 계열이 다름.

### field-type (2건 + ⚠추출 아티팩트 1건 집계 제외)

필드 타입 계열 불일치(union 평탄화 등 추출 아티팩트 가능성 포함).

| contract_id | 심각도 | 필드 | 클라이언트/목표 근거 | 서버 근거 |
|---|---|---|---|---|
| `EDGE-pilot-payments--start` | P2 | `response.totalAmount: client=string server=number` | `frontend/src/lib/pilot-payment.ts:60`; `frontend/src/lib/pilot-payment.ts:60` | `infrastructure/supabase/functions/pilot-payments/index.ts:43`; `infrastructure/supabase/functions/pilot-payments/portone.ts:71` 외 1건 |
| `FASTAPI-POST-/api/v1/ai/intents/interpret` | P2 | `response.draft: client=array server=IntentDraft` | `frontend/src/features/experience-programs/recall.ts:65`; `frontend/src/features/meeting-intents/InterpretDraft.tsx:22` 외 1건 | `backend/app/api/routes.py:108`; `backend/app/intents/service.py:201` |
| `RPC-social_pods--status` ⚠추출 아티팩트(집계 제외) | P2 | `response.people: client=boolean server=string` — 아티팩트 사유: 서버 response.people=string은 중첩 people 배열(jsonb_agg)의 세그먼트 평탄화 아티팩트이며 클라이언트 z.array(z.object(...))와 실제 충돌 근거 없음 | `frontend/src/features/activity-connections/api.ts:184`; `frontend/src/features/activity-connections/api.ts:178` | `infrastructure/supabase/migrations/202612090066_social_pods.sql:325` |

- 후속 Task 제안: Phase 2B: 타입 확정

### expo-push-token (1건)

현행 Expo Push 토큰/발송 형식과 목표 APNs 직접 연동(D-12)의 불일치.

| contract_id | 심각도 | 필드 | 클라이언트/목표 근거 | 서버 근거 |
|---|---|---|---|---|
| `EDGE-push-dispatch` | P1 | `Expo push token` | `docs/migration/01_PRODUCT_SPEC.md:182 (D-12 APNs 직접)` | `현행 push-dispatch는 Expo Push(exp.host) 발송, 등록 토큰도 Expo 형식` |

- 후속 Task 제안: Phase 2B: C-26/C-60 설계, OD-16/OD-21 프로비저닝

## REQUIRED_MISMATCH

필수/선택 판정이 클라이언트와 서버(또는 목표 계약)에서 다름.

### server-required-not-sent (103건 + ⚠추출 아티팩트 1건 집계 제외)

서버 필수 필드를 클라이언트가 미전송/일부만 전송. 세그먼트 과대근사(공유 구간 가드) 가능성이 있어 실행 캡처 확인 전에는 후보로 취급한다.

| contract_id | 심각도 | 필드 | 클라이언트/목표 근거 | 서버 근거 |
|---|---|---|---|---|
| `EDGE-pilot-verification--photo-upload` | P2 | `consent` | `frontend/src/features/social-profile/PilotSignup.tsx:187` | `infrastructure/supabase/functions/pilot-verification/identity.ts:27`; `infrastructure/supabase/functions/pilot-verification/index.ts:43` |
| `RPC-activity_demand--save` | P2 | `groupRoom` | `frontend/src/features/experience-programs/ActivityDemand.tsx:83` | `infrastructure/supabase/migrations/202612090081_friend_group_activities.sql:133`; `infrastructure/supabase/migrations/202612090081_friend_group_activities.sql:137` |
| `RPC-activity_demand--withdraw` | P2 | `groupRoom` | `frontend/src/features/experience-programs/ActivityDemand.tsx:89` | `infrastructure/supabase/migrations/202612090081_friend_group_activities.sql:133`; `infrastructure/supabase/migrations/202612090081_friend_group_activities.sql:137` |
| `RPC-app_command--checkin` | P2 | `accuracy`, `measuredAt` | `frontend/src/features/checkin/Checkin.tsx:36` | `infrastructure/supabase/migrations/202612020007_meeting_workflow.sql:103`; `infrastructure/supabase/migrations/202612050038_notification_read.sql:13` 외 2건 |
| `RPC-app_command--checkin_challenge` | P2 | `measuredAt` | `frontend/src/features/meetings/api.ts:60` | `infrastructure/supabase/migrations/202612050038_notification_read.sql:13`; `infrastructure/supabase/migrations/202612110107_v123_group_conversation.sql:332` 외 2건 |
| `RPC-app_command--save_profile` | P2 | `gender` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612050038_notification_read.sql:13`; `infrastructure/supabase/migrations/202612110107_v123_group_conversation.sql:332` 외 2건 |
| `RPC-discovery_preview--get` ⚠추출 아티팩트(집계 제외) | P2 | `id`, `scope` — 아티팩트 사유: 클라이언트 request_schema를 호출 지점에서 열거 불가(body 변수)라 미전송 증거 자체가 없음. 클라이언트 근거 빈 항목의 대표 사례 | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612160154_v171_close_discovery_bypasses.sql:53`; `infrastructure/supabase/migrations/202612160154_v171_close_discovery_bypasses.sql:59` |
| `RPC-discovery_preview--set` | P2 | `id`, `scope` | `frontend/src/features/people-discovery/DiscoveryPreview.tsx:20` | `infrastructure/supabase/migrations/202612160154_v171_close_discovery_bypasses.sql:53`; `infrastructure/supabase/migrations/202612160154_v171_close_discovery_bypasses.sql:59` |
| `RPC-discovery_preview--status` | P2 | `id`, `scope` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612160154_v171_close_discovery_bypasses.sql:53`; `infrastructure/supabase/migrations/202612160154_v171_close_discovery_bypasses.sql:59` |
| `RPC-experience_catalog_write--interest` | P2 | `groupId` | `frontend/src/features/activities/ActivityDetail.tsx:36` | `infrastructure/supabase/migrations/202612050030_wishlist_visibility.sql:19`; `infrastructure/supabase/migrations/202612050030_wishlist_visibility.sql:5` |
| `RPC-experience_catalog_write--report` | P2 | `groupId` | `frontend/src/features/activities/ActivityDetail.tsx:36` | `infrastructure/supabase/migrations/202612050030_wishlist_visibility.sql:19`; `infrastructure/supabase/migrations/202612050030_wishlist_visibility.sql:5` |
| `RPC-experience_catalog_write--save` | P2 | `groupId` | `frontend/src/features/activities/ActivityDetail.tsx:36` | `infrastructure/supabase/migrations/202612050030_wishlist_visibility.sql:14`; `infrastructure/supabase/migrations/202612050030_wishlist_visibility.sql:19` 외 1건 |
| `RPC-experience_catalog_write--share` | P2 | `groupId` | `frontend/src/features/activities/ActivityDetail.tsx:36` | `infrastructure/supabase/migrations/202612050030_wishlist_visibility.sql:19`; `infrastructure/supabase/migrations/202612050030_wishlist_visibility.sql:5` |
| `RPC-experience_catalog_write--unsave` | P2 | `groupId` | `frontend/src/features/activities/ActivityDetail.tsx:36` | `infrastructure/supabase/migrations/202612050030_wishlist_visibility.sql:19`; `infrastructure/supabase/migrations/202612050030_wishlist_visibility.sql:5` |
| `RPC-experience_command--accept` | P2 | `session` | `frontend/src/features/experience-programs/ProgramDetail.tsx:52` | `infrastructure/supabase/migrations/202612090078_activity_planning.sql:192`; `infrastructure/supabase/migrations/202612090078_activity_planning.sql:210` 외 1건 |
| `RPC-experience_command--after_choice` | P2 | `session` | `frontend/src/features/experience-programs/PostExperience.tsx:67` | `infrastructure/supabase/migrations/202612090078_activity_planning.sql:192`; `infrastructure/supabase/migrations/202612090078_activity_planning.sql:210` 외 1건 |
| `RPC-experience_command--apply` | P2 | `session` | `frontend/src/features/experience-programs/ProgramDetail.tsx:52` | `infrastructure/supabase/migrations/202612090078_activity_planning.sql:192`; `infrastructure/supabase/migrations/202612090078_activity_planning.sql:210` 외 1건 |
| `RPC-experience_command--feedback` | P2 | `session` | `frontend/src/features/experience-programs/PostExperience.tsx:99` | `infrastructure/supabase/migrations/202612090078_activity_planning.sql:192`; `infrastructure/supabase/migrations/202612090078_activity_planning.sql:210` 외 1건 |
| `RPC-experience_command--ops_announce` | P2 | `session` | `frontend/src/features/experience-programs/ProgramOperations.tsx:62` | `infrastructure/supabase/migrations/202612090078_activity_planning.sql:192`; `infrastructure/supabase/migrations/202612090078_activity_planning.sql:210` 외 1건 |
| `RPC-experience_command--ops_complete` | P2 | `session` | `frontend/src/features/experience-programs/ProgramOperations.tsx:62` | `infrastructure/supabase/migrations/202612090078_activity_planning.sql:192`; `infrastructure/supabase/migrations/202612090078_activity_planning.sql:210` 외 1건 |
| `RPC-experience_command--ops_create` | P2 | `session` | `frontend/src/features/experience-programs/ProgramEditor.tsx:58` | `infrastructure/supabase/migrations/202612090078_activity_planning.sql:192`; `infrastructure/supabase/migrations/202612090078_activity_planning.sql:206` 외 2건 |
| `RPC-experience_command--ops_offer` | P2 | `session` | `frontend/src/features/experience-programs/ProgramOperations.tsx:62` | `infrastructure/supabase/migrations/202612090078_activity_planning.sql:192`; `infrastructure/supabase/migrations/202612090078_activity_planning.sql:210` 외 1건 |
| `RPC-experience_command--ops_publish` | P2 | `session` | `frontend/src/features/experience-programs/ProgramOperations.tsx:62` | `infrastructure/supabase/migrations/202612090078_activity_planning.sql:192`; `infrastructure/supabase/migrations/202612090078_activity_planning.sql:210` 외 1건 |
| `RPC-experience_command--ops_update` | P2 | `session` | `frontend/src/features/experience-programs/ProgramEditor.tsx:58` | `infrastructure/supabase/migrations/202612090078_activity_planning.sql:192`; `infrastructure/supabase/migrations/202612090078_activity_planning.sql:206` 외 2건 |
| `RPC-experience_command--preference` | P2 | `session` | `frontend/src/features/experience-programs/PostExperience.tsx:86` | `infrastructure/supabase/migrations/202612090078_activity_planning.sql:192`; `infrastructure/supabase/migrations/202612090078_activity_planning.sql:210` 외 1건 |
| `RPC-experience_command--self_attendance` | P2 | `session` | `frontend/src/features/experience-programs/ProgramDetail.tsx:199`; `frontend/src/features/experience-programs/ProgramDetailSections.tsx:95` | `infrastructure/supabase/migrations/202612090078_activity_planning.sql:192`; `infrastructure/supabase/migrations/202612090078_activity_planning.sql:210` 외 1건 |
| `RPC-experience_command--skip_preference` | P2 | `session` | `frontend/src/features/experience-programs/PostExperience.tsx:89` | `infrastructure/supabase/migrations/202612090078_activity_planning.sql:192`; `infrastructure/supabase/migrations/202612090078_activity_planning.sql:210` 외 1건 |
| `RPC-experience_connections--consent` | P2 | `peer` | `frontend/src/features/experience-programs/ExperienceConnections.tsx:97` | `infrastructure/supabase/migrations/202612090069_live_attendee_recall_and_reporting.sql:87` |
| `RPC-experience_connections--delete_review` | P2 | `peer` | `frontend/src/features/experience-programs/ExperienceConnections.tsx:166` | `infrastructure/supabase/migrations/202612090069_live_attendee_recall_and_reporting.sql:87` |
| `RPC-experience_connections--review` | P2 | `peer` | `frontend/src/features/experience-programs/ExperienceConnections.tsx:163` | `infrastructure/supabase/migrations/202612090069_live_attendee_recall_and_reporting.sql:87` |
| `RPC-experience_follow--repeat` | P2 | `session` | `frontend/src/features/experience-programs/ProgramEditor.tsx:58` | `infrastructure/supabase/migrations/202612090073_saved_experiences.sql:16`; `infrastructure/supabase/migrations/202612090073_saved_experiences.sql:54` 외 2건 |
| `RPC-experience_partner--apply` | P2 | `user` | `frontend/src/features/experience-programs/Partners.tsx:58` | `infrastructure/supabase/migrations/202612080052_experience_partners.sql:88` |
| `RPC-experience_partner--list` | P2 | `user` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612080052_experience_partners.sql:88` |
| `RPC-experience_partner--profile` | P2 | `user` | `frontend/src/features/experience-programs/Partners.tsx:122` | `infrastructure/supabase/migrations/202612080052_experience_partners.sql:88` |
| `RPC-experience_partner--resubmit` | P2 | `user` | `frontend/src/features/experience-programs/Partners.tsx:58` | `infrastructure/supabase/migrations/202612080052_experience_partners.sql:88` |
| `RPC-experience_partner--review` | P2 | `user` | `frontend/src/features/experience-programs/Partners.tsx:103` | `infrastructure/supabase/migrations/202612080052_experience_partners.sql:88` |
| `RPC-friend_activity--confirm` | P2 | `activityFee` | `frontend/src/features/friend-groups/ActivityCard.tsx:29`; `frontend/src/features/friend-groups/ActivityCommitment.tsx:59` | `infrastructure/supabase/migrations/202612100090_friend_group_first_activity.sql:125`; `infrastructure/supabase/migrations/202612130118_socialing_activity_fee.sql:26` 외 2건 |
| `RPC-friend_activity--suggest` | P2 | `id` | `frontend/src/features/friend-groups/api.ts:105` | `infrastructure/supabase/migrations/202612100090_friend_group_first_activity.sql:120`; `infrastructure/supabase/migrations/202612130118_socialing_activity_fee.sql:4` 외 1건 |
| `RPC-friend_activity--vote` | P2 | `activityFee` | `frontend/src/features/friend-groups/ActivityCard.tsx:29` | `infrastructure/supabase/migrations/202612100090_friend_group_first_activity.sql:125`; `infrastructure/supabase/migrations/202612100090_friend_group_first_activity.sql:164` 외 2건 |
| `RPC-friend_commitment--review` | P2 | `decision` | `frontend/src/features/friend-groups/commitment-api.ts:120` | `infrastructure/supabase/migrations/202612100094_pilot_payment_activity.sql:164`; `infrastructure/supabase/migrations/202612100094_pilot_payment_activity.sql:210` 외 2건 |
| `RPC-friend_group_conversation--dismiss` | P2 | `prompt` | `frontend/src/features/friend-groups/GroupConversationPrompt.tsx:37` | `infrastructure/supabase/migrations/202612110107_v123_group_conversation.sql:147` |
| `RPC-friend_group_conversation--rotate` | P2 | `prompt` | `frontend/src/features/friend-groups/GroupConversationPrompt.tsx:35` | `infrastructure/supabase/migrations/202612110107_v123_group_conversation.sql:147` |
| `RPC-friend_group_conversation--status` | P2 | `prompt` | `frontend/src/features/friend-groups/conversation-api.ts:30` | `infrastructure/supabase/migrations/202612110107_v123_group_conversation.sql:147` |
| `RPC-group_experience_read--followup` | P2 | `groupId` | `frontend/src/features/experiences/Followup.tsx:10` | `infrastructure/supabase/migrations/202612020011_group_experiences.sql:128` |
| `RPC-group_experience_read--preferences` | P2 | `groupId` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612020011_group_experiences.sql:128` |
| `RPC-group_experience_write--followup` | P2 | `groupId` | `frontend/src/features/experiences/Followup.tsx:22` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:145`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:157` |
| `RPC-group_experience_write--memory_delete` | P2 | `groupId` | `frontend/src/features/experiences/LegacyObligations.tsx:89` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:145`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:157` |
| `RPC-group_experience_write--memory_save` | P2 | `groupId` | `frontend/src/features/experiences/LegacyObligations.tsx:77` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:145`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:157` |
| `RPC-group_experience_write--preferences` | P2 | `groupId` | `frontend/src/features/experiences/Preferences.tsx:31` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:145`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:157` |
| `RPC-group_notification_preferences--get` | P2 | `mode` | `frontend/src/features/groups/ChatGroupSettings.tsx:45` | `infrastructure/supabase/migrations/202612150144_v16_group_notifications.sql:50` |
| `RPC-group_notification_preferences--set` | P2 | `mode` | `frontend/src/features/groups/ChatGroupSettings.tsx:50` | `infrastructure/supabase/migrations/202612150144_v16_group_notifications.sql:50` |
| `RPC-group_recruitment--consent` | P2 | `applicationId`, `decision` | `frontend/src/features/recruitment/contract.ts:33` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:73`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:88` |
| `RPC-group_recruitment--detail` | P2 | `applicationId`, `decision` | `frontend/src/features/recruitment/contract.ts:11` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:73`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:88` |
| `RPC-group_recruitment--manage` | P2 | `applicationId`, `decision` | `frontend/src/features/recruitment/contract.ts:11` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:73`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:88` |
| `RPC-group_recruitment--mine` | P2 | `applicationId`, `decision`, `groupId` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:73`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:88` |
| `RPC-group_recruitment--refresh` | P2 | `applicationId(일부 호출에서만 전송)`, `decision` | `frontend/src/features/recruitment/contract.ts:33` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:73`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:88` |
| `RPC-group_recruitment--review` | P2 | `groupId` | `frontend/src/features/recruitment/contract.ts:33` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:73`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:88` |
| `RPC-group_recruitment--settings` | P2 | `applicationId`, `decision` | `frontend/src/features/recruitment/contract.ts:33` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:73`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:88` |
| `RPC-group_recruitment--summary` | P2 | `applicationId`, `decision`, `groupId` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:73`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:88` |
| `RPC-group_recruitment--withdraw` | P2 | `groupId` | `frontend/src/features/recruitment/contract.ts:12` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:73`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:88` |
| `RPC-intent_catalog--list` | P2 | `id` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612050031_intent_catalog.sql:201` |
| `RPC-intent_catalog--manage` | P2 | `id` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612050031_intent_catalog.sql:201` |
| `RPC-joint_experience--accept` | P2 | `cohort`, `mode` | `frontend/src/features/joint-experiences/JointRequestCards.tsx:30` | `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:80`; `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:84` |
| `RPC-joint_experience--decline` | P2 | `cohort`, `mode` | `frontend/src/features/joint-experiences/JointRequestCards.tsx:30` | `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:80`; `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:84` |
| `RPC-joint_experience--list` | P2 | `cohort`, `mode` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:80`; `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:84` |
| `RPC-joint_experience--recommend` | P2 | `cohort`, `mode` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612080063_joint_existing_participant.sql:89`; `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:80` 외 1건 |
| `RPC-joint_experience--withdraw` | P2 | `cohort`, `mode` | `frontend/src/features/joint-experiences/JointRequestCards.tsx:30` | `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:80`; `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:84` |
| `RPC-partner_business--list` | P2 | `cohort` | `frontend/src/features/experience-programs/business-api.ts:27` | `infrastructure/supabase/migrations/202612080056_partner_business.sql:69` |
| `RPC-partner_business--record` | P2 | `cohort` | `frontend/src/features/experience-programs/PartnerBusiness.tsx:91` | `infrastructure/supabase/migrations/202612080056_partner_business.sql:69` |
| `RPC-partner_business--terms` | P2 | `cohort` | `frontend/src/features/experience-programs/PartnerBusiness.tsx:45` | `infrastructure/supabase/migrations/202612080056_partner_business.sql:69` |
| `RPC-social_pods--move` | P2 | `peer` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612090066_social_pods.sql:325` |
| `RPC-social_pods--opt` | P2 | `peer` | `frontend/src/features/activity-connections/SocialPod.tsx:19` | `infrastructure/supabase/migrations/202612090066_social_pods.sql:325` |
| `RPC-social_pods--status` | P2 | `peer` | `frontend/src/features/activity-connections/api.ts:184` | `infrastructure/supabase/migrations/202612090066_social_pods.sql:325` |
| `RPC-social_profile--mine` | P2 | `id`, `key`, `value` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612050026_social_profiles.sql:62` |
| `RPC-social_profile--set_lifestyle` | P2 | `id` | `frontend/src/features/social-profile/api.ts:73` | `infrastructure/supabase/migrations/202612050026_social_profiles.sql:62` |
| `RPC-social_profile--view` | P2 | `key`, `value` | `frontend/src/features/social-profile/api.ts:83` | `infrastructure/supabase/migrations/202612050026_social_profiles.sql:62` |
| `RPC-social_profile--wishlist` | P2 | `key`, `value` | `frontend/src/features/social-profile/api.ts:94` | `infrastructure/supabase/migrations/202612050026_social_profiles.sql:62` |
| `RPC-social_story--clear` | P2 | `expectedStoryId`, `expectedVersion` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:124`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:131` |
| `RPC-social_story--clear_v7` | P2 | `expectedStoryId`, `expectedVersion` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:124`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:131` |
| `RPC-social_story--get` | P2 | `expectedStoryId`, `expectedVersion` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:124`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:131` |
| `RPC-social_story--get_v7` | P2 | `expectedStoryId`, `expectedVersion` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:124`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:131` |
| `RPC-social_story--photo_v7` | P2 | `expectedStoryId`, `expectedVersion` | `frontend/src/features/social-stories/api.ts:43` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:124`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:131` |
| `RPC-social_story--report` | P2 | `expectedStoryId`, `expectedVersion` | `frontend/src/features/social-stories/api.ts:47` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:124`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:131` |
| `RPC-social_story--report_v7` | P2 | `expectedStoryId`, `expectedVersion` | `frontend/src/features/social-stories/api.ts:47` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:124`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:131` |
| `RPC-social_story--view` | P2 | `expectedStoryId`, `expectedVersion` | `frontend/src/features/social-stories/api.ts:35` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:124`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:131` |
| `RPC-social_story--view_v7` | P2 | `expectedStoryId`, `expectedVersion` | `frontend/src/features/social-stories/api.ts:35` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:124`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:131` |
| `RPC-socialing--confirm` | P2 | `budget` | `frontend/src/features/socialing/PartnerStatus.tsx:168` | `infrastructure/supabase/migrations/202612120109_socialing.sql:261`; `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:278` 외 2건 |
| `RPC-socialing--invite` | P2 | `purpose` | `frontend/src/features/socialing/SocialingScreen.tsx:93` | `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:278`; `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:381` |
| `RPC-socialing--invite_peer` | P2 | `purpose` | `frontend/src/features/socialing/SocialingScreen.tsx:93` | `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:278`; `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:381` |
| `RPC-socialing--revise` | P2 | `purpose` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:278`; `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:381` |
| `RPC-socialing--solo` | P2 | `budget`, `purpose` | `frontend/src/features/socialing/SocialingScreen.tsx:116` | `infrastructure/supabase/migrations/202612120109_socialing.sql:222`; `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:278` 외 1건 |
| `RPC-socialing_partner_chat--send` | P2 | `beforeAt`, `beforeId` | `frontend/src/features/socialing/PartnerChat.tsx:26` | `infrastructure/supabase/migrations/202612130114_socialing_partner_review.sql:81` |
| `RPC-v7_market--cohort` | P2 | `region`, `slot` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:167`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:173` |
| `RPC-v7_market--ops_access` | P2 | `region`, `slot` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:167`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:173` |
| `RPC-v7_market--ops_campaign` | P2 | `region`, `slot` | `frontend/src/features/market-experiments/MarketAdmin.tsx:54` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:167`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:173` |
| `RPC-v7_market--ops_catalog` | P2 | `region`, `slot` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:167`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:173` |
| `RPC-v7_market--ops_experiment` | P2 | `region`, `slot` | `frontend/src/features/market-experiments/MarketAdmin.tsx:86` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:167`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:173` |
| `RPC-v7_market--ops_review` | P2 | `region`, `slot` | `frontend/src/features/market-experiments/MarketAdmin.tsx:78` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:167`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:173` |
| `RPC-v7_market--ops_supply` | P2 | `region`, `slot` | `frontend/src/features/market-experiments/MarketAdmin.tsx:65` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:167`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:173` |
| `RPC-v7_market--ops_unlist` | P2 | `region`, `slot` | `frontend/src/features/market-experiments/MarketAdmin.tsx:67` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:167`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:173` |
| `RPC-v7_market--track` | P2 | `region`, `slot` | `frontend/src/features/market-experiments/api.ts:27` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:167`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:173` |
| `RPC-v7_proposal--create` | P2 | `budget`, `endsAt`, `startsAt`, `story` | `frontend/src/features/people-discovery/DirectProposal.tsx:56` | `infrastructure/supabase/migrations/202612080051_direct_proposals.sql:220`; `infrastructure/supabase/migrations/202612100089_friend_group_commitment.sql:392` 외 2건 |
| `RPC-v7_proposal--edit` | P2 | `budget`, `endsAt`, `startsAt` | `frontend/src/features/meeting-proposals/ProposalDetail.tsx:127` | `infrastructure/supabase/migrations/202612080051_direct_proposals.sql:279`; `infrastructure/supabase/migrations/202612100089_friend_group_commitment.sql:392` 외 2건 |
| `RPC-v7_proposal--search` | P2 | `person` | `frontend/src/features/meeting-proposals/api.ts:31` | `infrastructure/supabase/migrations/202612100089_friend_group_commitment.sql:392`; `infrastructure/supabase/migrations/202612100094_pilot_payment_activity.sql:250` 외 2건 |

- 후속 Task 제안: Phase 2B: 필수 여부 확정

### client-stricter-than-server (34건)

클라이언트 리터럴에서는 항상 존재하나 서버는 기본값/선택을 허용한다. 계약 필수로 굳히면 과잉 제약이 된다.

| contract_id | 심각도 | 필드 | 클라이언트/목표 근거 | 서버 근거 |
|---|---|---|---|---|
| `EDGE-group-moments--upload` | P2 | `mission` | `frontend/src/features/chat/moment-api.ts:79` | `infrastructure/supabase/functions/group-moments/index.ts:50` |
| `EDGE-memory-photos--delete` | P2 | `meeting`, `scope` | `frontend/src/features/experiences/LegacyObligations.tsx:149`; `frontend/src/features/friend-groups/GroupMemory.tsx:111` | `infrastructure/supabase/functions/memory-photos/index.ts:27`; `infrastructure/supabase/functions/memory-photos/jpeg.ts:3` |
| `EDGE-memory-photos--upload` | P2 | `appointment`, `consent`, `scope` | `frontend/src/features/chat/LegacyPhotoComposer.tsx:16`; `frontend/src/features/friend-groups/GroupMemory.tsx:99` | `infrastructure/supabase/functions/memory-photos/index.ts:27`; `infrastructure/supabase/functions/memory-photos/jpeg.ts:3` |
| `FASTAPI-POST-/api/v1/ai/intents/interpret` | P2 | `timezone` | `frontend/src/features/experience-programs/recall.ts:65`; `frontend/src/features/meeting-intents/InterpretDraft.tsx:22` | `backend/app/api/routes.py:108`; `backend/app/intents/service.py:201` |
| `RPC-activity_connections--board` | P2 | `filter`, `offset` | `frontend/src/features/activity-connections/api.ts:115` | `infrastructure/supabase/migrations/202612110103_v122_social_workflow.sql:159`; `infrastructure/supabase/migrations/202612110106_expired_group_requests.sql:21` 외 2건 |
| `RPC-app_command--accept_invite` | P2 | `groupId` | `frontend/src/features/groups/InviteCard.tsx:35` | `infrastructure/supabase/migrations/202612050036_group_recruitment.sql:611`; `infrastructure/supabase/migrations/202612050036_group_recruitment.sql:617` 외 2건 |
| `RPC-app_command--clock` | P2 | `meetingId` | `frontend/src/features/meetings/MeetingDetail.tsx:27` | `infrastructure/supabase/migrations/202612050038_notification_read.sql:13`; `infrastructure/supabase/migrations/202612110107_v123_group_conversation.sql:332` 외 2건 |
| `RPC-app_command--consent_and_pay` | P2 | `fail` | `frontend/src/features/deposits/Payment.tsx:32` | `infrastructure/supabase/migrations/202612020010_experience_catalog.sql:47`; `infrastructure/supabase/migrations/202612020010_experience_catalog.sql:52` 외 2건 |
| `RPC-app_command--decline_invite` | P2 | `groupId` | `frontend/src/features/groups/InviteCard.tsx:84` | `infrastructure/supabase/migrations/202612050036_group_recruitment.sql:617`; `infrastructure/supabase/migrations/202612050038_notification_read.sql:13` 외 2건 |
| `RPC-app_command--leave_group` | P2 | `groupId` | `frontend/src/features/friend-groups/IntroSafety.tsx:34`; `frontend/src/features/friend-groups/group-home-sections.tsx:163` 외 1건 | `infrastructure/supabase/migrations/202612050036_group_recruitment.sql:617`; `infrastructure/supabase/migrations/202612050038_notification_read.sql:13` 외 2건 |
| `RPC-app_command--report` | P2 | `groupId`, `messageId` | `frontend/src/app/report.tsx:27` | `infrastructure/supabase/migrations/202612050038_notification_read.sql:13`; `infrastructure/supabase/migrations/202612110107_v123_group_conversation.sql:332` 외 2건 |
| `RPC-app_command--send_message` | P2 | `clientId`, `groupId`, `promptId`, `replyId` | `frontend/src/features/chat/GroupDetail.tsx:169` | `infrastructure/supabase/migrations/202612050036_group_recruitment.sql:617`; `infrastructure/supabase/migrations/202612050038_notification_read.sql:13` 외 2건 |
| `RPC-app_command--vote` | P2 | `remove` | `frontend/src/features/meetings/MeetingDetail.tsx:82` | `infrastructure/supabase/migrations/202612020007_meeting_workflow.sql:16`; `infrastructure/supabase/migrations/202612020010_experience_catalog.sql:38` 외 2건 |
| `RPC-app_query--group_candidates` | P2 | `offset` | `frontend/src/features/groups/ChatGroupSettings.tsx:81` | `infrastructure/supabase/migrations/202612050028_invitation_refresh.sql:77`; `infrastructure/supabase/migrations/202612050033_intent_discovery.sql:166` 외 2건 |
| `RPC-content_operation--queue` | P2 | `offset` | `frontend/src/features/content-operations/ContentDesk.tsx:27` | `infrastructure/supabase/migrations/202612020013_experience_operations.sql:37` |
| `RPC-experience_command--ops_create` | P2 | `additionalCosts` | `frontend/src/features/experience-programs/ProgramEditor.tsx:58` | `infrastructure/supabase/migrations/202612090078_activity_planning.sql:192`; `infrastructure/supabase/migrations/202612090078_activity_planning.sql:206` 외 2건 |
| `RPC-experience_command--ops_update` | P2 | `additionalCosts` | `frontend/src/features/experience-programs/ProgramEditor.tsx:58` | `infrastructure/supabase/migrations/202612090078_activity_planning.sql:192`; `infrastructure/supabase/migrations/202612090078_activity_planning.sql:206` 외 2건 |
| `RPC-experience_follow--repeat` | P2 | `additionalCosts` | `frontend/src/features/experience-programs/ProgramEditor.tsx:58` | `infrastructure/supabase/migrations/202612090073_saved_experiences.sql:16`; `infrastructure/supabase/migrations/202612090073_saved_experiences.sql:54` 외 2건 |
| `RPC-experience_follow--save` | P2 | `notify` | `frontend/src/features/experience-programs/ProgramDetailSections.tsx:187`; `frontend/src/features/experience-programs/ProgramDetailSections.tsx:189` | `infrastructure/supabase/migrations/202612090073_saved_experiences.sql:16` |
| `RPC-experience_partner--member` | P2 | `role` | `frontend/src/features/experience-programs/Partners.tsx:156`; `frontend/src/features/experience-programs/Partners.tsx:163` | `infrastructure/supabase/migrations/202612080052_experience_partners.sql:88` |
| `RPC-friend_activity--propose` | P2 | `peer` | `frontend/src/features/friend-groups/ActivityForm.tsx:38` | `infrastructure/supabase/migrations/202612100090_friend_group_first_activity.sql:120`; `infrastructure/supabase/migrations/202612130118_socialing_activity_fee.sql:4` 외 1건 |
| `RPC-friend_points--interest` | P2 | `message` | `frontend/src/features/activity-connections/InterestMessageComposer.tsx:44`; `frontend/src/features/experience-programs/ExperienceConnections.tsx:132` | `infrastructure/supabase/migrations/202612110103_v122_social_workflow.sql:159`; `infrastructure/supabase/migrations/202612110106_expired_group_requests.sql:21` 외 2건 |
| `RPC-group_experience_read--planner` | P2 | `activityId` | `frontend/src/features/experiences/LegacyObligations.tsx:22`; `frontend/src/features/experiences/api.ts:55` | `infrastructure/supabase/migrations/202612020011_group_experiences.sql:128` |
| `RPC-group_experience_write--followup` | P2 | `meetingId` | `frontend/src/features/experiences/Followup.tsx:22` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:145`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:157` |
| `RPC-group_experience_write--memory_delete` | P2 | `meetingId` | `frontend/src/features/experiences/LegacyObligations.tsx:89` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:145`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:157` |
| `RPC-group_experience_write--memory_save` | P2 | `meetingId` | `frontend/src/features/experiences/LegacyObligations.tsx:77` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:145`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:157` |
| `RPC-intent_catalog--save_activity` | P2 | `createOnly` | `frontend/src/features/content-operations/CatalogActivityEditor.tsx:26` | `infrastructure/supabase/migrations/202612050031_intent_catalog.sql:201` |
| `RPC-pilot_face_review--approve_in_person` | P2 | `target` | `frontend/src/features/social-profile/PilotOperations.tsx:215` | `infrastructure/supabase/migrations/202612100095_v12_verification.sql:214` |
| `RPC-pilot_face_review--approve_video` | P2 | `target` | `frontend/src/features/social-profile/PilotOperations.tsx:217` | `infrastructure/supabase/migrations/202612100095_v12_verification.sql:214` |
| `RPC-pilot_face_review--retake` | P2 | `target` | `frontend/src/features/social-profile/PilotOperations.tsx:219` | `infrastructure/supabase/migrations/202612100095_v12_verification.sql:214` |
| `RPC-reconcile_push_installation` | P2 | `account`, `device_platform`, `expo_token`, `version` | `frontend/src/lib/push.ts:44` | `infrastructure/supabase/migrations/202612170172_v173_push_installations.sql:22` |
| `RPC-situation_home--save_preset` | P2 | `situation` | `frontend/src/features/content-operations/CatalogPresetEditor.tsx:58` | `infrastructure/supabase/migrations/202612130120_remove_social_modes.sql:784` |
| `RPC-social_profile--wishlist` | P2 | `offset` | `frontend/src/features/social-profile/api.ts:94` | `infrastructure/supabase/migrations/202612050026_social_profiles.sql:62` |
| `RPC-socialing_plan--availability` | P2 | `preferredActivity` | `frontend/src/features/friend-groups/ExperiencePlan.tsx:197` | `infrastructure/supabase/migrations/202612150142_v16_direct_appointment.sql:129`; `infrastructure/supabase/migrations/202612150142_v16_direct_appointment.sql:133` |

- 후속 Task 제안: Phase 2B: 선택 필드로 명시할지 결정

### team-id-scope-absent (1건)

목표 계약은 team_id 명시 인자를 요구하나 기존 형성/매칭 계약에 없음(단수 팀 가정).

| contract_id | 심각도 | 필드 | 클라이언트/목표 근거 | 서버 근거 |
|---|---|---|---|---|
| `RPC-v15_team_onboarding--invite` | P0 | `team_id`, `invite_batch_id` | `docs/migration/03_TARGET_ARCHITECTURE.md:71 (모든 팀·매칭 계약은 team_id 명시 인자)` | `현행 v15_team_onboarding/socialing/friend_group 요청 필드에 team_id 없음(단수 팀 가정)` |

- 후속 Task 제안: Phase 2B: team_id 스코프 + C-14/C-51/C-52/C-65 신설 설계

## NULLABILITY_MISMATCH

nullable 판정이 다름.

### field-nullable (5건)

필드 nullable 판정 불일치.

| contract_id | 심각도 | 필드 | 클라이언트/목표 근거 | 서버 근거 |
|---|---|---|---|---|
| `EDGE-group-moments--delete` | P2 | `response.messageId: client nullable, server non-null` | `frontend/src/features/chat/moment-api.ts:90`; `frontend/src/features/chat/moment-contract.ts:13` | `infrastructure/supabase/functions/group-moments/index.ts:50` |
| `EDGE-group-moments--discard` | P2 | `response.messageId: client nullable, server non-null` | `frontend/src/features/chat/moment-api.ts:90`; `frontend/src/features/chat/moment-contract.ts:13` | `infrastructure/supabase/functions/group-moments/index.ts:50` |
| `EDGE-group-moments--upload` | P2 | `response.messageId: client nullable, server non-null` | `frontend/src/features/chat/moment-api.ts:79`; `frontend/src/features/chat/moment-contract.ts:13` | `infrastructure/supabase/functions/group-moments/index.ts:50` |
| `FASTAPI-POST-/api/v1/ai/intents/interpret` | P2 | `response.draft: client nullable, server non-null` | `frontend/src/features/experience-programs/recall.ts:65`; `frontend/src/features/meeting-intents/InterpretDraft.tsx:22` 외 1건 | `backend/app/api/routes.py:108`; `backend/app/intents/service.py:201` |
| `FASTAPI-POST-/api/v1/ai/participants/interpret` | P2 | `response.nickname: server nullable, client non-null` | `frontend/src/features/experience-programs/recall.ts:42`; `frontend/src/features/experience-programs/connections-api.ts:20` | `backend/app/api/routes.py:139`; `backend/app/intents/recall.py:30` |

- 후속 Task 제안: Phase 2B: nullable 확정

## RESPONSE_MISMATCH

응답 필드 집합이 클라이언트 Zod 가정과 서버 추출에서 다름.

### server-emits-undeclared (125건)

서버가 내보내나 클라이언트 Zod에 미선언(zod 기본 동작은 미선언 키 제거). Swift Codable 전환 시 정책 결정 필요.

| contract_id | 심각도 | 필드 | 클라이언트/목표 근거 | 서버 근거 |
|---|---|---|---|---|
| `FASTAPI-POST-/api/v1/ai/intents/interpret` | P2 | `draft.activities`, `draft.availability`, `draft.clarification`, `draft.combination`, `draft.durationMinutes`, `draft.frequency`, `draft.method`, `draft.purpose`, `draft.region`, `draft.timezone` | `frontend/src/features/meeting-intents/contract.ts:54` | `backend/app/api/routes.py:108`; `backend/app/intents/service.py:201` |
| `RPC-app_command--accept_invite` | P2 | `delta`, `reason` | `frontend/src/lib/app-contract.ts:114` | `infrastructure/supabase/migrations/202612050036_group_recruitment.sql:611`; `infrastructure/supabase/migrations/202612050036_group_recruitment.sql:617` 외 2건 |
| `RPC-app_command--cancel_attendance` | P2 | `ok` | `frontend/src/infrastructure/supabase/contracts.ts:9` | `infrastructure/supabase/migrations/202612020007_meeting_workflow.sql:16`; `infrastructure/supabase/migrations/202612020010_experience_catalog.sql:38` 외 2건 |
| `RPC-app_command--cancel_meeting` | P2 | `ok` | `frontend/src/infrastructure/supabase/contracts.ts:9` | `infrastructure/supabase/migrations/202612020007_meeting_workflow.sql:16`; `infrastructure/supabase/migrations/202612020010_experience_catalog.sql:38` 외 2건 |
| `RPC-app_command--checkin` | P2 | `measuredAt`, `ok` | `frontend/src/infrastructure/supabase/contracts.ts:9` | `infrastructure/supabase/migrations/202612020007_meeting_workflow.sql:103`; `infrastructure/supabase/migrations/202612050038_notification_read.sql:13` 외 2건 |
| `RPC-app_command--checkin_challenge` | P2 | `id`, `measuredAt`, `message`, `ok`, `status` | `frontend/src/features/meetings/contract.ts:32` | `infrastructure/supabase/migrations/202612050038_notification_read.sql:13`; `infrastructure/supabase/migrations/202612110107_v123_group_conversation.sql:332` 외 2건 |
| `RPC-app_command--clock` | P2 | `ok` | `frontend/src/features/meetings/api.ts:27` | `infrastructure/supabase/migrations/202612050038_notification_read.sql:13`; `infrastructure/supabase/migrations/202612110107_v123_group_conversation.sql:332` 외 2건 |
| `RPC-app_command--consent_and_pay` | P2 | `ok` | `frontend/src/infrastructure/supabase/contracts.ts:9` | `infrastructure/supabase/migrations/202612020010_experience_catalog.sql:47`; `infrastructure/supabase/migrations/202612020010_experience_catalog.sql:52` 외 2건 |
| `RPC-app_command--decline_invite` | P2 | `delta`, `reason` | `frontend/src/lib/app-contract.ts:114` | `infrastructure/supabase/migrations/202612050036_group_recruitment.sql:617`; `infrastructure/supabase/migrations/202612050038_notification_read.sql:13` 외 2건 |
| `RPC-app_command--invite` | P2 | `delta`, `reason` | `frontend/src/lib/app-contract.ts:114` | `infrastructure/supabase/migrations/202612050036_group_recruitment.sql:617`; `infrastructure/supabase/migrations/202612050038_notification_read.sql:13` 외 2건 |
| `RPC-app_command--leave_group` | P2 | `delta`, `reason` | `frontend/src/lib/app-contract.ts:114` | `infrastructure/supabase/migrations/202612050036_group_recruitment.sql:617`; `infrastructure/supabase/migrations/202612050038_notification_read.sql:13` 외 2건 |
| `RPC-app_command--mock_checkin` | P2 | `ok` | `frontend/src/infrastructure/supabase/contracts.ts:9` | `infrastructure/supabase/migrations/202612050038_notification_read.sql:13`; `infrastructure/supabase/migrations/202612110107_v123_group_conversation.sql:332` 외 2건 |
| `RPC-app_command--select_candidate` | P2 | `ok` | `frontend/src/infrastructure/supabase/contracts.ts:9` | `infrastructure/supabase/migrations/202612020007_meeting_workflow.sql:16`; `infrastructure/supabase/migrations/202612020010_experience_catalog.sql:38` 외 2건 |
| `RPC-app_command--send_message` | P2 | `delta`, `reason` | `frontend/src/lib/app-contract.ts:114` | `infrastructure/supabase/migrations/202612050036_group_recruitment.sql:617`; `infrastructure/supabase/migrations/202612050038_notification_read.sql:13` 외 2건 |
| `RPC-app_command--vote` | P2 | `ok` | `frontend/src/infrastructure/supabase/contracts.ts:9` | `infrastructure/supabase/migrations/202612020007_meeting_workflow.sql:16`; `infrastructure/supabase/migrations/202612020010_experience_catalog.sql:38` 외 2건 |
| `RPC-app_query--blocks` | P2 | `intents`, `storyEvidence` | `frontend/src/lib/app-contract.ts:77` | `infrastructure/supabase/migrations/202612050028_invitation_refresh.sql:77`; `infrastructure/supabase/migrations/202612050033_intent_discovery.sql:166` 외 2건 |
| `RPC-app_query--chat` | P2 | `intents`, `storyEvidence` | `frontend/src/features/chat/api.ts:24` | `infrastructure/supabase/migrations/202612050028_invitation_refresh.sql:77`; `infrastructure/supabase/migrations/202612050033_intent_discovery.sql:166` 외 2건 |
| `RPC-app_query--deposits` | P2 | `intents`, `storyEvidence` | `frontend/src/lib/app-contract.ts:77` | `infrastructure/supabase/migrations/202612050028_invitation_refresh.sql:77`; `infrastructure/supabase/migrations/202612050033_intent_discovery.sql:166` 외 2건 |
| `RPC-app_query--group` | P2 | `intents`, `storyEvidence` | `frontend/src/lib/app-contract.ts:77` | `infrastructure/supabase/migrations/202612050028_invitation_refresh.sql:77`; `infrastructure/supabase/migrations/202612050033_intent_discovery.sql:166` 외 2건 |
| `RPC-app_query--group_candidates` | P2 | `intents`, `storyEvidence` | `frontend/src/lib/app-contract.ts:77` | `infrastructure/supabase/migrations/202612050028_invitation_refresh.sql:77`; `infrastructure/supabase/migrations/202612050033_intent_discovery.sql:166` 외 2건 |
| `RPC-app_query--invites` | P2 | `intents`, `nickname`, `storyEvidence` | `frontend/src/lib/app-contract.ts:77` | `infrastructure/supabase/migrations/202612050028_invitation_refresh.sql:77`; `infrastructure/supabase/migrations/202612050033_intent_discovery.sql:166` 외 2건 |
| `RPC-app_query--meeting` | P2 | `intents`, `storyEvidence` | `frontend/src/features/meetings/api.ts:14`; `frontend/src/lib/app-contract.ts:77` | `infrastructure/supabase/migrations/202612050028_invitation_refresh.sql:77`; `infrastructure/supabase/migrations/202612050033_intent_discovery.sql:166` 외 2건 |
| `RPC-app_query--profile` | P2 | `storyEvidence` | `frontend/src/lib/app-contract.ts:77` | `infrastructure/supabase/migrations/202612050028_invitation_refresh.sql:77`; `infrastructure/supabase/migrations/202612050033_intent_discovery.sql:166` 외 2건 |
| `RPC-app_query--self` | P2 | `intents`, `storyEvidence` | `frontend/src/lib/app-contract.ts:77` | `infrastructure/supabase/migrations/202612050028_invitation_refresh.sql:77`; `infrastructure/supabase/migrations/202612050033_intent_discovery.sql:166` 외 2건 |
| `RPC-community_activity_summary` | P2 | `ageDistribution`, `count`, `genderDistribution`, `label` | `frontend/src/features/people-discovery/DiscoveryPreview.tsx:87` | `infrastructure/supabase/migrations/202612080059_composition_ranges.sql:54` |
| `RPC-contact_privacy--add` | P2 | `id`, `suffix` | `frontend/src/features/contact-privacy/ContactPrivacy.tsx:11` | `infrastructure/supabase/migrations/202612130126_retire_discovery_exposures.sql:3` |
| `RPC-contact_privacy--get` | P2 | `id`, `suffix` | `frontend/src/features/contact-privacy/ContactPrivacy.tsx:11` | `infrastructure/supabase/migrations/202612130126_retire_discovery_exposures.sql:3` |
| `RPC-contact_privacy--remove` | P2 | `id`, `suffix` | `frontend/src/features/contact-privacy/ContactPrivacy.tsx:11` | `infrastructure/supabase/migrations/202612130126_retire_discovery_exposures.sql:3` |
| `RPC-experience_catalog_write--propose` | P2 | `address`, `candidates`, `groupId`, `lat`, `lon`, `place`, `title` | `frontend/src/features/activities/api.ts:40` | `infrastructure/supabase/migrations/202612050030_wishlist_visibility.sql:19`; `infrastructure/supabase/migrations/202612050030_wishlist_visibility.sql:5` |
| `RPC-experience_catalog_write--save` | P2 | `enabled` | `frontend/src/features/activities/api.ts:40` | `infrastructure/supabase/migrations/202612050030_wishlist_visibility.sql:14`; `infrastructure/supabase/migrations/202612050030_wishlist_visibility.sql:19` 외 1건 |
| `RPC-experience_command--accept` | P2 | `agenda`, `agreed`, `attendance`, `bio`, `checkInOpen`, `dependency`, `ended`, `endsAt`, `holdUntil`, `nickname`, `payment`, `photo`, `preview`, `programId` 외 4개 | `frontend/src/features/experience-programs/api.ts:52` | `infrastructure/supabase/migrations/202612090078_activity_planning.sql:192`; `infrastructure/supabase/migrations/202612090078_activity_planning.sql:210` 외 1건 |
| `RPC-experience_command--apply` | P2 | `agenda`, `agreed`, `attendance`, `bio`, `checkInOpen`, `dependency`, `ended`, `endsAt`, `holdUntil`, `nickname`, `payment`, `photo`, `preview`, `programId` 외 4개 | `frontend/src/features/experience-programs/api.ts:52` | `infrastructure/supabase/migrations/202612090078_activity_planning.sql:192`; `infrastructure/supabase/migrations/202612090078_activity_planning.sql:210` 외 1건 |
| `RPC-experience_command--ops_announce` | P2 | `agenda`, `agreed`, `attendance`, `bio`, `checkInOpen`, `dependency`, `ended`, `endsAt`, `holdUntil`, `nickname`, `payment`, `photo`, `preview`, `programId` 외 4개 | `frontend/src/features/experience-programs/api.ts:62` | `infrastructure/supabase/migrations/202612090078_activity_planning.sql:192`; `infrastructure/supabase/migrations/202612090078_activity_planning.sql:210` 외 1건 |
| `RPC-experience_command--ops_complete` | P2 | `agenda`, `agreed`, `attendance`, `bio`, `checkInOpen`, `dependency`, `ended`, `endsAt`, `holdUntil`, `nickname`, `payment`, `photo`, `preview`, `programId` 외 4개 | `frontend/src/features/experience-programs/api.ts:62` | `infrastructure/supabase/migrations/202612090078_activity_planning.sql:192`; `infrastructure/supabase/migrations/202612090078_activity_planning.sql:210` 외 1건 |
| `RPC-experience_command--ops_offer` | P2 | `agenda`, `agreed`, `attendance`, `bio`, `checkInOpen`, `dependency`, `ended`, `endsAt`, `holdUntil`, `nickname`, `payment`, `photo`, `preview`, `programId` 외 4개 | `frontend/src/features/experience-programs/api.ts:62` | `infrastructure/supabase/migrations/202612090078_activity_planning.sql:192`; `infrastructure/supabase/migrations/202612090078_activity_planning.sql:210` 외 1건 |
| `RPC-experience_command--ops_publish` | P2 | `agenda`, `agreed`, `attendance`, `bio`, `checkInOpen`, `dependency`, `ended`, `endsAt`, `holdUntil`, `nickname`, `payment`, `photo`, `preview`, `programId` 외 4개 | `frontend/src/features/experience-programs/api.ts:62` | `infrastructure/supabase/migrations/202612090078_activity_planning.sql:192`; `infrastructure/supabase/migrations/202612090078_activity_planning.sql:210` 외 1건 |
| `RPC-experience_command--ops_session` | P2 | `agenda`, `agreed`, `attendance`, `bio`, `checkInOpen`, `dependency`, `ended`, `endsAt`, `holdUntil`, `nickname`, `payment`, `photo`, `preview`, `programId` 외 4개 | `frontend/src/features/experience-programs/api.ts:22` | `infrastructure/supabase/migrations/202612090078_activity_planning.sql:192`; `infrastructure/supabase/migrations/202612090078_activity_planning.sql:210` 외 1건 |
| `RPC-experience_command--self_attendance` | P2 | `agenda`, `agreed`, `attendance`, `bio`, `checkInOpen`, `dependency`, `ended`, `endsAt`, `holdUntil`, `nickname`, `payment`, `photo`, `preview`, `programId` 외 4개 | `frontend/src/features/experience-programs/api.ts:199`; `frontend/src/features/experience-programs/api.ts:95` | `infrastructure/supabase/migrations/202612090078_activity_planning.sql:192`; `infrastructure/supabase/migrations/202612090078_activity_planning.sql:210` 외 1건 |
| `RPC-experience_follow--repeat` | P2 | `partner` | `frontend/src/features/experience-programs/contract.ts:57` | `infrastructure/supabase/migrations/202612090073_saved_experiences.sql:16`; `infrastructure/supabase/migrations/202612090073_saved_experiences.sql:54` 외 2건 |
| `RPC-experience_partner--apply` | P2 | `nickname` | `frontend/src/features/experience-programs/partner-api.ts:10` | `infrastructure/supabase/migrations/202612080052_experience_partners.sql:88` |
| `RPC-experience_partner--member` | P2 | `nickname` | `frontend/src/features/experience-programs/partner-api.ts:10` | `infrastructure/supabase/migrations/202612080052_experience_partners.sql:88` |
| `RPC-experience_partner--profile` | P2 | `nickname` | `frontend/src/features/experience-programs/partner-api.ts:10` | `infrastructure/supabase/migrations/202612080052_experience_partners.sql:88` |
| `RPC-experience_partner--resubmit` | P2 | `nickname` | `frontend/src/features/experience-programs/partner-api.ts:10` | `infrastructure/supabase/migrations/202612080052_experience_partners.sql:88` |
| `RPC-experience_partner--review` | P2 | `nickname` | `frontend/src/features/experience-programs/partner-api.ts:10` | `infrastructure/supabase/migrations/202612080052_experience_partners.sql:88` |
| `RPC-experience_query--detail` | P2 | `agenda`, `agreed`, `attendance`, `bio`, `checkInOpen`, `cost`, `dependency`, `ended`, `endsAt`, `experiment`, `holdUntil`, `mutual`, `nickname`, `payment` 외 7개 | `frontend/src/features/experience-programs/api.ts:27` | `infrastructure/supabase/migrations/202612080052_experience_partners.sql:670` |
| `RPC-experience_query--ops_detail` | P2 | `attendance`, `nickname`, `payment`, `state` | `frontend/src/features/experience-programs/api.ts:31` | `infrastructure/supabase/migrations/202612080052_experience_partners.sql:670` |
| `RPC-friend_commitment--memory_note` | P2 | `id`, `mine` | `frontend/src/features/friend-groups/GroupMemory.tsx:10` | `infrastructure/supabase/migrations/202612150138_v15_relationship_milestones.sql:244`; `infrastructure/supabase/migrations/202612150138_v15_relationship_milestones.sql:248` |
| `RPC-friend_commitment--memory_photo_consent` | P2 | `id`, `mine` | `frontend/src/features/friend-groups/GroupMemory.tsx:10` | `infrastructure/supabase/migrations/202612150138_v15_relationship_milestones.sql:244`; `infrastructure/supabase/migrations/202612150138_v15_relationship_milestones.sql:248` |
| `RPC-friend_commitment--memory_remove` | P2 | `id`, `mine` | `frontend/src/features/friend-groups/GroupMemory.tsx:10` | `infrastructure/supabase/migrations/202612150138_v15_relationship_milestones.sql:244`; `infrastructure/supabase/migrations/202612150138_v15_relationship_milestones.sql:248` |
| `RPC-friend_commitment--memory_status` | P2 | `id`, `mine` | `frontend/src/features/friend-groups/GroupMemory.tsx:10` | `infrastructure/supabase/migrations/202612150138_v15_relationship_milestones.sql:244`; `infrastructure/supabase/migrations/202612150138_v15_relationship_milestones.sql:248` |
| `RPC-friend_group--accept` | P2 | `activity`, `budget`, `composition`, `district`, `end`, `experienceFlow`, `match`, `minutes`, `quorum`, `start`, `windows` | `frontend/src/features/friend-groups/api.ts:38` | `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:204`; `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:229` 외 2건 |
| `RPC-friend_group--activity_agreement` | P2 | `activity`, `budget`, `composition`, `district`, `end`, `experienceFlow`, `match`, `minutes`, `quorum`, `socialing`, `start`, `windows` | `frontend/src/features/friend-groups/api.ts:54` | `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:229`; `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:251` 외 1건 |
| `RPC-friend_group--agree_activity` | P2 | `activity`, `budget`, `composition`, `district`, `end`, `experienceFlow`, `match`, `minutes`, `quorum`, `socialing`, `start`, `windows` | `frontend/src/features/friend-groups/api.ts:54` | `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:229`; `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:251` 외 1건 |
| `RPC-friend_group--chat_entered` | P2 | `activity`, `budget`, `composition`, `district`, `end`, `experienceFlow`, `match`, `minutes`, `quorum`, `socialing`, `start`, `windows` | `frontend/src/features/friend-groups/api.ts:119` | `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:204`; `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:229` 외 2건 |
| `RPC-friend_group--decline` | P2 | `activity`, `budget`, `composition`, `district`, `end`, `experienceFlow`, `match`, `minutes`, `quorum`, `start`, `windows` | `frontend/src/features/friend-groups/api.ts:38` | `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:204`; `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:229` 외 2건 |
| `RPC-friend_group--extend` | P2 | `activity`, `budget`, `composition`, `district`, `end`, `experienceFlow`, `match`, `minutes`, `quorum`, `start`, `windows` | `frontend/src/features/friend-groups/api.ts:38` | `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:229`; `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:251` 외 1건 |
| `RPC-friend_group--first_activity_seen` | P2 | `activity`, `budget`, `composition`, `district`, `end`, `experienceFlow`, `match`, `minutes`, `quorum`, `socialing`, `start`, `windows` | `frontend/src/features/friend-groups/api.ts:123` | `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:204`; `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:229` 외 2건 |
| `RPC-friend_group--privacy` | P2 | `activity`, `budget`, `composition`, `district`, `end`, `experienceFlow`, `groupId`, `match`, `minutes`, `quorum`, `start`, `windows` | `frontend/src/features/friend-groups/api.ts:38` | `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:204`; `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:229` 외 2건 |
| `RPC-friend_group--rematch` | P2 | `activity`, `budget`, `composition`, `district`, `end`, `experienceFlow`, `match`, `minutes`, `quorum`, `start`, `windows` | `frontend/src/features/friend-groups/api.ts:38` | `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:204`; `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:229` 외 2건 |
| `RPC-friend_group--review` | P2 | `activity`, `budget`, `composition`, `district`, `end`, `experienceFlow`, `match`, `minutes`, `quorum`, `start`, `windows` | `frontend/src/features/friend-groups/api.ts:38` | `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:204`; `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:229` 외 2건 |
| `RPC-friend_group--status` | P2 | `activity`, `budget`, `composition`, `district`, `end`, `experienceFlow`, `match`, `minutes`, `quorum`, `start`, `windows` | `frontend/src/features/friend-groups/api.ts:38` | `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:229`; `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:251` 외 1건 |
| `RPC-friend_group--team_accept` | P2 | `activity`, `budget`, `composition`, `district`, `end`, `experienceFlow`, `match`, `minutes`, `quorum`, `start`, `windows` | `frontend/src/features/friend-groups/api.ts:38` | `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:204`; `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:229` 외 2건 |
| `RPC-friend_group--team_vote` | P2 | `activity`, `budget`, `composition`, `district`, `end`, `experienceFlow`, `match`, `minutes`, `quorum`, `start`, `windows` | `frontend/src/features/friend-groups/api.ts:38` | `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:204`; `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:229` 외 2건 |
| `RPC-friend_group_conversation--dismiss` | P2 | `id`, `kind`, `theme`, `variant` | `frontend/src/features/friend-groups/conversation-api.ts:15` | `infrastructure/supabase/migrations/202612110107_v123_group_conversation.sql:147` |
| `RPC-friend_group_conversation--rotate` | P2 | `id`, `kind`, `theme`, `variant` | `frontend/src/features/friend-groups/conversation-api.ts:15` | `infrastructure/supabase/migrations/202612110107_v123_group_conversation.sql:147` |
| `RPC-friend_group_conversation--status` | P2 | `id`, `kind`, `theme`, `variant` | `frontend/src/features/friend-groups/conversation-api.ts:15` | `infrastructure/supabase/migrations/202612110107_v123_group_conversation.sql:147` |
| `RPC-group_experience_read--availability` | P2 | `now` | `frontend/src/features/experiences/api.ts:16` | `infrastructure/supabase/migrations/202612020011_group_experiences.sql:128` |
| `RPC-group_experience_read--overview` | P2 | `activatedAt`, `activeDays`, `activities`, `activity`, `address`, `attendees`, `available`, `bio`, `canWrite`, `commonInterests`, `createdAt`, `description`, `finishedQuests`, `id` 외 19개 | `frontend/src/features/experiences/api.ts:16` | `infrastructure/supabase/migrations/202612020011_group_experiences.sql:128` |
| `RPC-group_experience_read--planner` | P2 | `mine`, `name`, `role` | `frontend/src/features/experiences/api.ts:11` | `infrastructure/supabase/migrations/202612020011_group_experiences.sql:128` |
| `RPC-group_moments--config` | P2 | `reactions` | `frontend/src/features/chat/moment-api.ts:11` | `infrastructure/supabase/migrations/202612160150_v17_photo_transition.sql:38`; `infrastructure/supabase/migrations/202612160150_v17_photo_transition.sql:42` |
| `RPC-group_moments--status` | P2 | `reactions` | `frontend/src/features/chat/moment-contract.ts:13` | `infrastructure/supabase/migrations/202612160150_v17_photo_transition.sql:38`; `infrastructure/supabase/migrations/202612160150_v17_photo_transition.sql:42` |
| `RPC-group_recruitment--consent` | P2 | `groupId`, `userId` | `frontend/src/features/recruitment/contract.ts:40` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:73`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:88` |
| `RPC-group_recruitment--detail` | P2 | `groupId`, `userId` | `frontend/src/features/recruitment/contract.ts:40` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:73`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:88` |
| `RPC-group_recruitment--manage` | P2 | `activityIds`, `area`, `consentCount`, `frequency`, `groupId`, `memberCount`, `userId` | `frontend/src/features/recruitment/contract.ts:40` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:73`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:88` |
| `RPC-group_recruitment--refresh` | P2 | `groupId`, `userId` | `frontend/src/features/recruitment/contract.ts:40` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:73`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:88` |
| `RPC-group_recruitment--review` | P2 | `userId` | `frontend/src/features/recruitment/contract.ts:24` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:73`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:88` |
| `RPC-group_recruitment--settings` | P2 | `groupId`, `userId` | `frontend/src/features/recruitment/contract.ts:40` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:73`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:88` |
| `RPC-group_recruitment--summary` | P2 | `groupId`, `userId` | `frontend/src/features/recruitment/contract.ts:40` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:73`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:88` |
| `RPC-intent_catalog--list` | P2 | `ok` | `frontend/src/features/meeting-intents/contract.ts:46` | `infrastructure/supabase/migrations/202612050031_intent_catalog.sql:201` |
| `RPC-intent_catalog--manage` | P2 | `ok` | `frontend/src/features/content-operations/catalogApi.ts:18` | `infrastructure/supabase/migrations/202612050031_intent_catalog.sql:201` |
| `RPC-lightning_read--detail` | P2 | `nickname` | `frontend/src/features/lightning-meetings/api.ts:32` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:109`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:115` |
| `RPC-lightning_write--accept` | P2 | `nickname` | `frontend/src/features/lightning-meetings/api.ts:12` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:102`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:96` |
| `RPC-lightning_write--cancel` | P2 | `nickname` | `frontend/src/features/lightning-meetings/api.ts:12` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:102`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:96` |
| `RPC-lightning_write--complete` | P2 | `nickname` | `frontend/src/features/lightning-meetings/api.ts:12` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:102`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:96` |
| `RPC-lightning_write--decline` | P2 | `nickname` | `frontend/src/features/lightning-meetings/api.ts:12` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:102`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:96` |
| `RPC-lightning_write--withdraw` | P2 | `nickname` | `frontend/src/features/lightning-meetings/api.ts:12` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:102`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:96` |
| `RPC-pilot_access--status` | P2 | `ok` | `frontend/src/features/social-profile/pilot-api.ts:10` | `infrastructure/supabase/migrations/202612100092_v12_pilot_controls.sql:66` |
| `RPC-pilot_health` | P2 | `enabled`, `environment`, `healthy`, `paymentRecheckDue`, `paymentReview`, `push`, `refundDelayed`, `refundFailed`, `succeededAt` | `frontend/src/features/social-profile/PilotOperations.tsx:16` | `infrastructure/supabase/migrations/202612170174_v173_push_operations.sql:4` |
| `RPC-pilot_operations--email_reserve` | P2 | `ok` | `frontend/src/features/social-profile/PilotOperations.tsx:231` | `infrastructure/supabase/migrations/202612130125_retire_friend_queue_waiting.sql:125` |
| `RPC-social_pods--block_member` | P2 | `eligible`, `enabled`, `people`, `room`, `selected` | `frontend/src/features/activity-connections/api.ts:38` | `infrastructure/supabase/migrations/202612090066_social_pods.sql:325` |
| `RPC-social_pods--move` | P2 | `eligible`, `enabled`, `people`, `room`, `selected` | `frontend/src/features/activity-connections/api.ts:33` | `infrastructure/supabase/migrations/202612090066_social_pods.sql:325` |
| `RPC-social_pods--opt` | P2 | `eligible`, `enabled`, `people`, `room`, `selected` | `frontend/src/features/activity-connections/api.ts:19` | `infrastructure/supabase/migrations/202612090066_social_pods.sql:325` |
| `RPC-social_pods--prefer` | P2 | `eligible`, `enabled`, `people`, `room`, `selected` | `frontend/src/features/activity-connections/api.ts:23`; `frontend/src/features/activity-connections/api.ts:54` | `infrastructure/supabase/migrations/202612090066_social_pods.sql:325` |
| `RPC-social_pods--report_member` | P2 | `eligible`, `enabled`, `people`, `room`, `selected` | `frontend/src/features/activity-connections/api.ts:41` | `infrastructure/supabase/migrations/202612090066_social_pods.sql:325`; `infrastructure/supabase/migrations/202612090066_social_pods.sql:392` |
| `RPC-social_pods--report_program` | P2 | `eligible`, `enabled`, `people`, `room`, `selected` | `frontend/src/features/activity-connections/api.ts:14` | `infrastructure/supabase/migrations/202612090066_social_pods.sql:325`; `infrastructure/supabase/migrations/202612090066_social_pods.sql:410` |
| `RPC-social_pods--status` | P2 | `id`, `nickname`, `selected` | `frontend/src/features/activity-connections/api.ts:178` | `infrastructure/supabase/migrations/202612090066_social_pods.sql:325` |
| `RPC-social_story--clear` | P2 | `canPost`, `now`, `savedScope`, `savedVersion`, `scope`, `version` | `frontend/src/features/social-stories/api.ts:8` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:124`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:131` |
| `RPC-social_story--clear_v7` | P2 | `canPost`, `now`, `savedScope`, `savedVersion`, `scope`, `version` | `frontend/src/features/social-stories/api.ts:8` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:124`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:131` |
| `RPC-social_story--get` | P2 | `canPost`, `now`, `savedScope`, `savedVersion`, `scope`, `version` | `frontend/src/features/social-stories/api.ts:8` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:124`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:131` |
| `RPC-social_story--get_v7` | P2 | `canPost`, `now`, `savedScope`, `savedVersion`, `scope`, `version` | `frontend/src/features/social-stories/api.ts:8` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:124`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:131` |
| `RPC-social_story--report` | P2 | `canPost`, `now`, `savedScope`, `savedVersion`, `scope`, `story`, `v7Active`, `version` | `frontend/src/features/social-stories/api.ts:47` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:124`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:131` |
| `RPC-social_story--report_v7` | P2 | `canPost`, `now`, `savedScope`, `savedVersion`, `scope`, `story`, `v7Active`, `version` | `frontend/src/features/social-stories/api.ts:47` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:124`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:131` |
| `RPC-social_story--view` | P2 | `canPost`, `now`, `savedScope`, `savedVersion`, `scope`, `story`, `v7Active` | `frontend/src/features/social-stories/api.ts:35` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:124`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:131` |
| `RPC-social_story--view_v7` | P2 | `canPost`, `now`, `savedScope`, `savedVersion`, `scope`, `story`, `v7Active` | `frontend/src/features/social-stories/api.ts:35` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:124`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:131` |
| `RPC-socialing--confirm` | P2 | `formats` | `frontend/src/features/socialing/contract.ts:39` | `infrastructure/supabase/migrations/202612120109_socialing.sql:261`; `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:278` 외 2건 |
| `RPC-socialing--round_choices` | P2 | `v15` | `frontend/src/features/socialing/contract.ts:95` | `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:278`; `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:337` |
| `RPC-socialing--round_status` | P2 | `match`, `teammate` | `frontend/src/features/socialing/contract.ts:95` | `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:278` |
| `RPC-socialing_hold--hold` | P2 | `amount`, `deadline`, `funded`, `mine`, `mock`, `state` | `frontend/src/features/friend-groups/TeamOffer.tsx:67` | `infrastructure/supabase/migrations/202612130116_socialing_holds.sql:141` |
| `RPC-socialing_missions--complete` | P2 | `groupId`, `text` | `frontend/src/features/friend-groups/SocialingMissions.tsx:11` | `infrastructure/supabase/migrations/202612150138_v15_relationship_milestones.sql:17`; `infrastructure/supabase/migrations/202612150138_v15_relationship_milestones.sql:29` |
| `RPC-socialing_plan--availability` | P2 | `activity`, `address`, `appointment`, `availabilityCount`, `benefitExpiresAt`, `benefitId`, `benefitMinimum`, `benefitTerms`, `benefitTitle`, `bookingRequired`, `canAddAvailability`, `canChoose`, `commonInterests`, `endsAt` 외 11개 | `frontend/src/features/friend-groups/ExperiencePlan.tsx:197` | `infrastructure/supabase/migrations/202612150142_v16_direct_appointment.sql:129`; `infrastructure/supabase/migrations/202612150142_v16_direct_appointment.sql:133` |
| `RPC-socialing_plan--list` | P2 | `activity`, `address`, `benefitExpiresAt`, `benefitId`, `benefitMinimum`, `benefitTerms`, `benefitTitle`, `bookingRequired`, `endsAt`, `finalPrice`, `fixture`, `label`, `minutes`, `normalPrice` 외 3개 | `frontend/src/features/friend-groups/experience-plan-api.ts:14` | `infrastructure/supabase/migrations/202612150142_v16_direct_appointment.sql:129`; `infrastructure/supabase/migrations/202612150142_v16_direct_appointment.sql:133` |
| `RPC-v7_market--ops_catalog` | P2 | `activity`, `canReview`, `id`, `label`, `region`, `slot`, `status` | `frontend/src/features/market-experiments/contract.ts:20` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:167`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:173` |
| `RPC-v7_proposal--accept` | P2 | `nickname` | `frontend/src/features/meeting-proposals/api.ts:13` | `infrastructure/supabase/migrations/202612100089_friend_group_commitment.sql:392`; `infrastructure/supabase/migrations/202612100094_pilot_payment_activity.sql:250` 외 2건 |
| `RPC-v7_proposal--cancel` | P2 | `nickname` | `frontend/src/features/meeting-proposals/api.ts:13` | `infrastructure/supabase/migrations/202612100089_friend_group_commitment.sql:392`; `infrastructure/supabase/migrations/202612100094_pilot_payment_activity.sql:250` 외 2건 |
| `RPC-v7_proposal--challenge` | P2 | `expiresAt`, `message`, `status` | `frontend/src/features/meeting-proposals/api.ts:79` | `infrastructure/supabase/migrations/202612080051_direct_proposals.sql:256`; `infrastructure/supabase/migrations/202612100089_friend_group_commitment.sql:392` 외 2건 |
| `RPC-v7_proposal--consent` | P2 | `nickname` | `frontend/src/features/meeting-proposals/api.ts:13` | `infrastructure/supabase/migrations/202612100089_friend_group_commitment.sql:392`; `infrastructure/supabase/migrations/202612100094_pilot_payment_activity.sql:250` 외 2건 |
| `RPC-v7_proposal--create` | P2 | `nickname` | `frontend/src/features/meeting-proposals/api.ts:13` | `infrastructure/supabase/migrations/202612080051_direct_proposals.sql:220`; `infrastructure/supabase/migrations/202612100089_friend_group_commitment.sql:392` 외 2건 |
| `RPC-v7_proposal--detail` | P2 | `nickname` | `frontend/src/features/meeting-proposals/api.ts:56` | `infrastructure/supabase/migrations/202612100089_friend_group_commitment.sql:392`; `infrastructure/supabase/migrations/202612100094_pilot_payment_activity.sql:250` 외 2건 |
| `RPC-v7_proposal--edit` | P2 | `nickname` | `frontend/src/features/meeting-proposals/api.ts:13` | `infrastructure/supabase/migrations/202612080051_direct_proposals.sql:279`; `infrastructure/supabase/migrations/202612100089_friend_group_commitment.sql:392` 외 2건 |
| `RPC-v7_proposal--freeze` | P2 | `nickname` | `frontend/src/features/meeting-proposals/api.ts:13` | `infrastructure/supabase/migrations/202612100089_friend_group_commitment.sql:392`; `infrastructure/supabase/migrations/202612100094_pilot_payment_activity.sql:250` 외 2건 |
| `RPC-v7_proposal--join` | P2 | `nickname` | `frontend/src/features/meeting-proposals/api.ts:13` | `infrastructure/supabase/migrations/202612100089_friend_group_commitment.sql:392`; `infrastructure/supabase/migrations/202612100094_pilot_payment_activity.sql:250` 외 2건 |
| `RPC-v7_proposal--mock_deposit` | P2 | `nickname` | `frontend/src/features/meeting-proposals/api.ts:13` | `infrastructure/supabase/migrations/202612100089_friend_group_commitment.sql:392`; `infrastructure/supabase/migrations/202612100094_pilot_payment_activity.sql:250` 외 2건 |
| `RPC-v7_proposal--search` | P2 | `address`, `area`, `id`, `label` | `frontend/src/features/meeting-proposals/api.ts:28` | `infrastructure/supabase/migrations/202612100089_friend_group_commitment.sql:392`; `infrastructure/supabase/migrations/202612100094_pilot_payment_activity.sql:250` 외 2건 |
| `RPC-v7_proposal--send` | P2 | `nickname` | `frontend/src/features/meeting-proposals/api.ts:13` | `infrastructure/supabase/migrations/202612100089_friend_group_commitment.sql:392`; `infrastructure/supabase/migrations/202612100094_pilot_payment_activity.sql:250` 외 2건 |
| `RPC-v7_proposal--withdraw` | P2 | `nickname` | `frontend/src/features/meeting-proposals/api.ts:13` | `infrastructure/supabase/migrations/202612100089_friend_group_commitment.sql:392`; `infrastructure/supabase/migrations/202612100094_pilot_payment_activity.sql:250` 외 2건 |

- 후속 Task 제안: Phase 2B: 응답 필드 전수 선언

### client-optional-missing (98건)

클라이언트가 선택 필드로 기대하나 서버 응답 키 추출에 없음(죽은 필드 후보).

| contract_id | 심각도 | 필드 | 클라이언트/목표 근거 | 서버 근거 |
|---|---|---|---|---|
| `FASTAPI-POST-/api/v1/ai/participants/interpret` | P2 | `maxAge`, `minAge`, `samePod` | `frontend/src/features/experience-programs/connections-api.ts:20` | `backend/app/api/routes.py:139`; `backend/app/intents/recall.py:30` |
| `RPC-app_command--accept_invite` | P2 | `status`, `version` | `frontend/src/lib/app-contract.ts:114` | `infrastructure/supabase/migrations/202612050036_group_recruitment.sql:611`; `infrastructure/supabase/migrations/202612050036_group_recruitment.sql:617` 외 2건 |
| `RPC-app_command--block` | P2 | `id`, `rewards`, `status`, `version` | `frontend/src/lib/app-contract.ts:114` | `infrastructure/supabase/migrations/202612050038_notification_read.sql:13`; `infrastructure/supabase/migrations/202612110107_v123_group_conversation.sql:332` 외 2건 |
| `RPC-app_command--cancel_attendance` | P2 | `message` | `frontend/src/infrastructure/supabase/contracts.ts:9` | `infrastructure/supabase/migrations/202612020007_meeting_workflow.sql:16`; `infrastructure/supabase/migrations/202612020010_experience_catalog.sql:38` 외 2건 |
| `RPC-app_command--cancel_meeting` | P2 | `message` | `frontend/src/infrastructure/supabase/contracts.ts:9` | `infrastructure/supabase/migrations/202612020007_meeting_workflow.sql:16`; `infrastructure/supabase/migrations/202612020010_experience_catalog.sql:38` 외 2건 |
| `RPC-app_command--clock` | P2 | `id`, `message`, `status` | `frontend/src/features/meetings/api.ts:27` | `infrastructure/supabase/migrations/202612050038_notification_read.sql:13`; `infrastructure/supabase/migrations/202612110107_v123_group_conversation.sql:332` 외 2건 |
| `RPC-app_command--consent_and_pay` | P2 | `message` | `frontend/src/infrastructure/supabase/contracts.ts:9` | `infrastructure/supabase/migrations/202612020010_experience_catalog.sql:47`; `infrastructure/supabase/migrations/202612020010_experience_catalog.sql:52` 외 2건 |
| `RPC-app_command--decline_invite` | P2 | `status`, `version` | `frontend/src/lib/app-contract.ts:114` | `infrastructure/supabase/migrations/202612050036_group_recruitment.sql:617`; `infrastructure/supabase/migrations/202612050038_notification_read.sql:13` 외 2건 |
| `RPC-app_command--delete_request` | P2 | `id`, `rewards`, `status`, `version` | `frontend/src/lib/app-contract.ts:114` | `infrastructure/supabase/migrations/202612050038_notification_read.sql:13`; `infrastructure/supabase/migrations/202612110107_v123_group_conversation.sql:332` 외 2건 |
| `RPC-app_command--dispute` | P2 | `rewards`, `version` | `frontend/src/lib/app-contract.ts:114` | `infrastructure/supabase/migrations/202612020007_meeting_workflow.sql:16`; `infrastructure/supabase/migrations/202612020010_experience_catalog.sql:38` 외 2건 |
| `RPC-app_command--invitation_consent` | P2 | `id`, `rewards`, `status`, `version` | `frontend/src/lib/app-contract.ts:114` | `infrastructure/supabase/migrations/202612050038_notification_read.sql:13`; `infrastructure/supabase/migrations/202612110107_v123_group_conversation.sql:332` 외 2건 |
| `RPC-app_command--invite` | P2 | `status`, `version` | `frontend/src/lib/app-contract.ts:114` | `infrastructure/supabase/migrations/202612050036_group_recruitment.sql:617`; `infrastructure/supabase/migrations/202612050038_notification_read.sql:13` 외 2건 |
| `RPC-app_command--leave_group` | P2 | `status`, `version` | `frontend/src/lib/app-contract.ts:114` | `infrastructure/supabase/migrations/202612050036_group_recruitment.sql:617`; `infrastructure/supabase/migrations/202612050038_notification_read.sql:13` 외 2건 |
| `RPC-app_command--mock_checkin` | P2 | `message`, `status` | `frontend/src/infrastructure/supabase/contracts.ts:9` | `infrastructure/supabase/migrations/202612050038_notification_read.sql:13`; `infrastructure/supabase/migrations/202612110107_v123_group_conversation.sql:332` 외 2건 |
| `RPC-app_command--mock_face` | P2 | `id`, `rewards`, `status`, `version` | `frontend/src/lib/app-contract.ts:114` | `infrastructure/supabase/migrations/202612050038_notification_read.sql:13`; `infrastructure/supabase/migrations/202612110107_v123_group_conversation.sql:332` 외 2건 |
| `RPC-app_command--mock_identity` | P2 | `id`, `rewards`, `status`, `version` | `frontend/src/lib/app-contract.ts:114` | `infrastructure/supabase/migrations/202612050038_notification_read.sql:13`; `infrastructure/supabase/migrations/202612110107_v123_group_conversation.sql:332` 외 2건 |
| `RPC-app_command--notifications_settings` | P2 | `id`, `rewards`, `status`, `version` | `frontend/src/lib/app-contract.ts:114` | `infrastructure/supabase/migrations/202612050038_notification_read.sql:13`; `infrastructure/supabase/migrations/202612110107_v123_group_conversation.sql:332` 외 2건 |
| `RPC-app_command--push_preview_settings` | P2 | `id`, `rewards`, `status`, `version` | `frontend/src/lib/app-contract.ts:114` | `infrastructure/supabase/migrations/202612170172_v173_push_installations.sql:85`; `infrastructure/supabase/migrations/202612170172_v173_push_installations.sql:91` |
| `RPC-app_command--read_notification` | P2 | `id`, `rewards`, `status`, `version` | `frontend/src/lib/app-contract.ts:114` | `infrastructure/supabase/migrations/202612110107_v123_group_conversation.sql:332`; `infrastructure/supabase/migrations/202612160159_v172_remove_signup_attribution_collection.sql:24` 외 2건 |
| `RPC-app_command--report` | P2 | `id`, `rewards`, `status`, `version` | `frontend/src/lib/app-contract.ts:114` | `infrastructure/supabase/migrations/202612050038_notification_read.sql:13`; `infrastructure/supabase/migrations/202612110107_v123_group_conversation.sql:332` 외 2건 |
| `RPC-app_command--review_dispute` | P2 | `id`, `rewards`, `status`, `version` | `frontend/src/lib/app-contract.ts:114` | `infrastructure/supabase/migrations/202612050038_notification_read.sql:13`; `infrastructure/supabase/migrations/202612110107_v123_group_conversation.sql:332` 외 2건 |
| `RPC-app_command--review_no_show` | P2 | `id`, `rewards`, `status`, `version` | `frontend/src/lib/app-contract.ts:114` | `infrastructure/supabase/migrations/202612050038_notification_read.sql:13`; `infrastructure/supabase/migrations/202612110107_v123_group_conversation.sql:332` 외 2건 |
| `RPC-app_command--review_report` | P2 | `id`, `rewards`, `status`, `version` | `frontend/src/lib/app-contract.ts:114` | `infrastructure/supabase/migrations/202612050038_notification_read.sql:13`; `infrastructure/supabase/migrations/202612110107_v123_group_conversation.sql:332` 외 2건 |
| `RPC-app_command--save_profile` | P2 | `id`, `rewards`, `status`, `version` | `frontend/src/lib/app-contract.ts:114` | `infrastructure/supabase/migrations/202612050038_notification_read.sql:13`; `infrastructure/supabase/migrations/202612110107_v123_group_conversation.sql:332` 외 2건 |
| `RPC-app_command--select_candidate` | P2 | `message` | `frontend/src/infrastructure/supabase/contracts.ts:9` | `infrastructure/supabase/migrations/202612020007_meeting_workflow.sql:16`; `infrastructure/supabase/migrations/202612020010_experience_catalog.sql:38` 외 2건 |
| `RPC-app_command--send_message` | P2 | `status`, `version` | `frontend/src/lib/app-contract.ts:114` | `infrastructure/supabase/migrations/202612050036_group_recruitment.sql:617`; `infrastructure/supabase/migrations/202612050038_notification_read.sql:13` 외 2건 |
| `RPC-app_command--set_location` | P2 | `id`, `rewards`, `status`, `version` | `frontend/src/lib/app-contract.ts:114` | `infrastructure/supabase/migrations/202612050038_notification_read.sql:13`; `infrastructure/supabase/migrations/202612110107_v123_group_conversation.sql:332` 외 2건 |
| `RPC-app_command--terms` | P2 | `id`, `rewards`, `status`, `version` | `frontend/src/lib/app-contract.ts:114` | `infrastructure/supabase/migrations/202612050038_notification_read.sql:13`; `infrastructure/supabase/migrations/202612110107_v123_group_conversation.sql:332` 외 2건 |
| `RPC-app_command--unblock` | P2 | `id`, `rewards`, `status`, `version` | `frontend/src/lib/app-contract.ts:114` | `infrastructure/supabase/migrations/202612050038_notification_read.sql:13`; `infrastructure/supabase/migrations/202612110107_v123_group_conversation.sql:332` 외 2건 |
| `RPC-app_command--vote` | P2 | `message` | `frontend/src/infrastructure/supabase/contracts.ts:9` | `infrastructure/supabase/migrations/202612020007_meeting_workflow.sql:16`; `infrastructure/supabase/migrations/202612020010_experience_catalog.sql:38` 외 2건 |
| `RPC-app_query--group` | P2 | `friendGroup`, `intentTitle`, `introRequired` | `frontend/src/lib/app-contract.ts:77` | `infrastructure/supabase/migrations/202612050028_invitation_refresh.sql:77`; `infrastructure/supabase/migrations/202612050033_intent_discovery.sql:166` 외 2건 |
| `RPC-app_query--self` | P2 | `contentOperator`, `hasMatchingLocation`, `supplierOperator` | `frontend/src/lib/app-contract.ts:77` | `infrastructure/supabase/migrations/202612050028_invitation_refresh.sql:77`; `infrastructure/supabase/migrations/202612050033_intent_discovery.sql:166` 외 2건 |
| `RPC-experience_catalog_write--interest` | P2 | `id` | `frontend/src/features/activities/api.ts:40` | `infrastructure/supabase/migrations/202612050030_wishlist_visibility.sql:19`; `infrastructure/supabase/migrations/202612050030_wishlist_visibility.sql:5` |
| `RPC-experience_catalog_write--propose` | P2 | `id` | `frontend/src/features/activities/api.ts:40` | `infrastructure/supabase/migrations/202612050030_wishlist_visibility.sql:19`; `infrastructure/supabase/migrations/202612050030_wishlist_visibility.sql:5` |
| `RPC-experience_catalog_write--report` | P2 | `id` | `frontend/src/features/activities/api.ts:40` | `infrastructure/supabase/migrations/202612050030_wishlist_visibility.sql:19`; `infrastructure/supabase/migrations/202612050030_wishlist_visibility.sql:5` |
| `RPC-experience_catalog_write--share` | P2 | `id` | `frontend/src/features/activities/api.ts:40` | `infrastructure/supabase/migrations/202612050030_wishlist_visibility.sql:19`; `infrastructure/supabase/migrations/202612050030_wishlist_visibility.sql:5` |
| `RPC-experience_catalog_write--unsave` | P2 | `id` | `frontend/src/features/activities/api.ts:40` | `infrastructure/supabase/migrations/202612050030_wishlist_visibility.sql:19`; `infrastructure/supabase/migrations/202612050030_wishlist_visibility.sql:5` |
| `RPC-experience_command--accept` | P2 | `activity`, `additionalCosts`, `admission`, `available`, `beginner`, `closesAt`, `feedback`, `fixture`, `format`, `kind`, `nextEndsAt`, `nextStartsAt`, `opensAt`, `partnerId` 외 8개 | `frontend/src/features/experience-programs/api.ts:52` | `infrastructure/supabase/migrations/202612090078_activity_planning.sql:192`; `infrastructure/supabase/migrations/202612090078_activity_planning.sql:210` 외 1건 |
| `RPC-experience_command--after_choice` | P2 | `activity`, `additionalCosts`, `admission`, `announcement`, `audit`, `available`, `beginner`, `capacity`, `closesAt`, `cost`, `demand`, `description`, `difficulty`, `experiment` 외 35개 | `frontend/src/features/experience-programs/api.ts:67` | `infrastructure/supabase/migrations/202612090078_activity_planning.sql:192`; `infrastructure/supabase/migrations/202612090078_activity_planning.sql:210` 외 1건 |
| `RPC-experience_command--apply` | P2 | `activity`, `additionalCosts`, `admission`, `available`, `beginner`, `closesAt`, `feedback`, `fixture`, `format`, `kind`, `nextEndsAt`, `nextStartsAt`, `opensAt`, `partnerId` 외 8개 | `frontend/src/features/experience-programs/api.ts:52` | `infrastructure/supabase/migrations/202612090078_activity_planning.sql:192`; `infrastructure/supabase/migrations/202612090078_activity_planning.sql:210` 외 1건 |
| `RPC-experience_command--ops_announce` | P2 | `activity`, `additionalCosts`, `admission`, `available`, `beginner`, `closesAt`, `feedback`, `fixture`, `format`, `kind`, `nextEndsAt`, `nextStartsAt`, `opensAt`, `partnerId` 외 8개 | `frontend/src/features/experience-programs/api.ts:62` | `infrastructure/supabase/migrations/202612090078_activity_planning.sql:192`; `infrastructure/supabase/migrations/202612090078_activity_planning.sql:210` 외 1건 |
| `RPC-experience_command--ops_complete` | P2 | `activity`, `additionalCosts`, `admission`, `available`, `beginner`, `closesAt`, `feedback`, `fixture`, `format`, `kind`, `nextEndsAt`, `nextStartsAt`, `opensAt`, `partnerId` 외 8개 | `frontend/src/features/experience-programs/api.ts:62` | `infrastructure/supabase/migrations/202612090078_activity_planning.sql:192`; `infrastructure/supabase/migrations/202612090078_activity_planning.sql:210` 외 1건 |
| `RPC-experience_command--ops_create` | P2 | `activity`, `admission`, `announcement`, `audit`, `available`, `beginner`, `capacity`, `closesAt`, `cost`, `demand`, `description`, `difficulty`, `experiment`, `feedback` 외 35개 | `frontend/src/features/experience-programs/api.ts:58` | `infrastructure/supabase/migrations/202612090078_activity_planning.sql:192`; `infrastructure/supabase/migrations/202612090078_activity_planning.sql:206` 외 2건 |
| `RPC-experience_command--ops_offer` | P2 | `activity`, `additionalCosts`, `admission`, `available`, `beginner`, `closesAt`, `feedback`, `fixture`, `format`, `kind`, `nextEndsAt`, `nextStartsAt`, `opensAt`, `partnerId` 외 8개 | `frontend/src/features/experience-programs/api.ts:62` | `infrastructure/supabase/migrations/202612090078_activity_planning.sql:192`; `infrastructure/supabase/migrations/202612090078_activity_planning.sql:210` 외 1건 |
| `RPC-experience_command--ops_publish` | P2 | `activity`, `additionalCosts`, `admission`, `available`, `beginner`, `closesAt`, `feedback`, `fixture`, `format`, `kind`, `nextEndsAt`, `nextStartsAt`, `opensAt`, `partnerId` 외 8개 | `frontend/src/features/experience-programs/api.ts:62` | `infrastructure/supabase/migrations/202612090078_activity_planning.sql:192`; `infrastructure/supabase/migrations/202612090078_activity_planning.sql:210` 외 1건 |
| `RPC-experience_command--ops_session` | P2 | `activity`, `additionalCosts`, `admission`, `available`, `beginner`, `closesAt`, `feedback`, `fixture`, `format`, `kind`, `nextEndsAt`, `nextStartsAt`, `opensAt`, `partnerId` 외 8개 | `frontend/src/features/experience-programs/api.ts:22` | `infrastructure/supabase/migrations/202612090078_activity_planning.sql:192`; `infrastructure/supabase/migrations/202612090078_activity_planning.sql:210` 외 1건 |
| `RPC-experience_command--ops_update` | P2 | `activity`, `admission`, `announcement`, `audit`, `available`, `beginner`, `capacity`, `closesAt`, `cost`, `demand`, `description`, `difficulty`, `experiment`, `feedback` 외 35개 | `frontend/src/features/experience-programs/api.ts:58` | `infrastructure/supabase/migrations/202612090078_activity_planning.sql:192`; `infrastructure/supabase/migrations/202612090078_activity_planning.sql:206` 외 2건 |
| `RPC-experience_command--self_attendance` | P2 | `activity`, `additionalCosts`, `admission`, `available`, `beginner`, `closesAt`, `feedback`, `fixture`, `format`, `kind`, `nextEndsAt`, `nextStartsAt`, `opensAt`, `partnerId` 외 8개 | `frontend/src/features/experience-programs/api.ts:199`; `frontend/src/features/experience-programs/api.ts:95` | `infrastructure/supabase/migrations/202612090078_activity_planning.sql:192`; `infrastructure/supabase/migrations/202612090078_activity_planning.sql:210` 외 1건 |
| `RPC-experience_follow--mine` | P2 | `additionalCosts`, `beginner`, `nextEndsAt`, `nextStartsAt`, `partnerKind`, `sessionCount` | `frontend/src/features/experience-programs/api.ts:38` | `infrastructure/supabase/migrations/202612090073_saved_experiences.sql:16` |
| `RPC-experience_follow--repeat` | P2 | `beginner`, `nextEndsAt`, `nextStartsAt`, `partnerKind`, `sessionCount`, `sessions` | `frontend/src/features/experience-programs/contract.ts:57` | `infrastructure/supabase/migrations/202612090073_saved_experiences.sql:16`; `infrastructure/supabase/migrations/202612090073_saved_experiences.sql:54` 외 2건 |
| `RPC-experience_query--detail` | P2 | `additionalCosts`, `beginner`, `nextEndsAt`, `nextStartsAt`, `partnerKind`, `sessionCount` | `frontend/src/features/experience-programs/api.ts:27` | `infrastructure/supabase/migrations/202612080052_experience_partners.sql:670` |
| `RPC-experience_query--mine` | P2 | `additionalCosts`, `beginner`, `nextEndsAt`, `nextStartsAt`, `partnerKind`, `sessionCount` | `frontend/src/features/experience-programs/api.ts:28` | `infrastructure/supabase/migrations/202612080052_experience_partners.sql:670` |
| `RPC-experience_query--ops_detail` | P2 | `additionalCosts`, `beginner`, `nextEndsAt`, `nextStartsAt`, `partnerKind`, `sessionCount`, `sessions` | `frontend/src/features/experience-programs/api.ts:31` | `infrastructure/supabase/migrations/202612080052_experience_partners.sql:670` |
| `RPC-experience_summary` | P2 | `ageDistribution`, `genderDistribution` | `frontend/src/features/experience-programs/api.ts:56` | `infrastructure/supabase/migrations/202612080057_activity_summary.sql:2` |
| `RPC-friend_group--accept` | P2 | `engagement`, `identity`, `introRequired`, `members`, `profileReady`, `replacements`, `v113` | `frontend/src/features/friend-groups/api.ts:38` | `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:204`; `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:229` 외 2건 |
| `RPC-friend_group--decline` | P2 | `engagement`, `identity`, `introRequired`, `members`, `profileReady`, `replacements`, `v113` | `frontend/src/features/friend-groups/api.ts:38` | `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:204`; `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:229` 외 2건 |
| `RPC-friend_group--extend` | P2 | `engagement`, `identity`, `introRequired`, `members`, `profileReady`, `replacements`, `v113` | `frontend/src/features/friend-groups/api.ts:38` | `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:229`; `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:251` 외 1건 |
| `RPC-friend_group--privacy` | P2 | `engagement`, `identity`, `introRequired`, `members`, `profileReady`, `replacements`, `v113` | `frontend/src/features/friend-groups/api.ts:38` | `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:204`; `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:229` 외 2건 |
| `RPC-friend_group--rematch` | P2 | `engagement`, `identity`, `introRequired`, `members`, `profileReady`, `replacements`, `v113` | `frontend/src/features/friend-groups/api.ts:38` | `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:204`; `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:229` 외 2건 |
| `RPC-friend_group--review` | P2 | `engagement`, `identity`, `introRequired`, `members`, `profileReady`, `replacements`, `v113` | `frontend/src/features/friend-groups/api.ts:38` | `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:204`; `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:229` 외 2건 |
| `RPC-friend_group--status` | P2 | `engagement`, `identity`, `introRequired`, `members`, `profileReady`, `replacements`, `v113` | `frontend/src/features/friend-groups/api.ts:38` | `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:229`; `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:251` 외 1건 |
| `RPC-friend_group--team_accept` | P2 | `engagement`, `identity`, `introRequired`, `members`, `profileReady`, `replacements`, `v113` | `frontend/src/features/friend-groups/api.ts:38` | `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:204`; `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:229` 외 2건 |
| `RPC-friend_group--team_vote` | P2 | `engagement`, `identity`, `introRequired`, `members`, `profileReady`, `replacements`, `v113` | `frontend/src/features/friend-groups/api.ts:38` | `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:204`; `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:229` 외 2건 |
| `RPC-group_experience_write--availability_clear` | P2 | `id` | `frontend/src/features/activities/api.ts:40` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:145`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:157` |
| `RPC-group_experience_write--followup` | P2 | `id` | `frontend/src/features/activities/api.ts:40` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:145`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:157` |
| `RPC-group_experience_write--memory_delete` | P2 | `id` | `frontend/src/features/activities/api.ts:40` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:145`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:157` |
| `RPC-group_experience_write--memory_save` | P2 | `id` | `frontend/src/features/activities/api.ts:40` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:145`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:157` |
| `RPC-group_experience_write--preferences` | P2 | `id` | `frontend/src/features/activities/api.ts:40` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:145`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:157` |
| `RPC-group_experience_write--quest_complete` | P2 | `id` | `frontend/src/features/activities/api.ts:40` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:145`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:157` |
| `RPC-group_experience_write--role_release` | P2 | `id` | `frontend/src/features/activities/api.ts:40` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:145`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:157` |
| `RPC-group_recruitment--review` | P2 | `intents`, `lifestyle`, `trust`, `wishlist` | `frontend/src/features/recruitment/contract.ts:24` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:73`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:88` |
| `RPC-intent_catalog--list` | P2 | `nearbyActivityIds`, `personalizedActivityIds`, `presets`, `recentActivityIds`, `timelyActivityIds`, `wishlistActivityIds` | `frontend/src/features/meeting-intents/contract.ts:46` | `infrastructure/supabase/migrations/202612050031_intent_catalog.sql:201` |
| `RPC-joint_experience--accept` | P2 | `photo`, `startsAt`, `venue` | `frontend/src/features/joint-experiences/api.ts:9` | `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:80`; `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:84` |
| `RPC-joint_experience--withdraw` | P2 | `photo`, `startsAt`, `venue` | `frontend/src/features/joint-experiences/api.ts:9` | `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:80`; `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:84` |
| `RPC-social_pods--block_member` | P2 | `activity`, `body`, `context`, `createdAt`, `incoming`, `jointAllowed`, `pairAllowed`, `peer`, `photo`, `scope`, `state` | `frontend/src/features/activity-connections/api.ts:38` | `infrastructure/supabase/migrations/202612090066_social_pods.sql:325` |
| `RPC-social_pods--move` | P2 | `activity`, `body`, `context`, `createdAt`, `incoming`, `jointAllowed`, `pairAllowed`, `peer`, `photo`, `scope`, `state` | `frontend/src/features/activity-connections/api.ts:33` | `infrastructure/supabase/migrations/202612090066_social_pods.sql:325` |
| `RPC-social_pods--opt` | P2 | `activity`, `body`, `context`, `createdAt`, `incoming`, `jointAllowed`, `pairAllowed`, `peer`, `photo`, `scope`, `state` | `frontend/src/features/activity-connections/api.ts:19` | `infrastructure/supabase/migrations/202612090066_social_pods.sql:325` |
| `RPC-social_pods--prefer` | P2 | `activity`, `body`, `context`, `createdAt`, `incoming`, `jointAllowed`, `pairAllowed`, `peer`, `photo`, `scope`, `state` | `frontend/src/features/activity-connections/api.ts:23`; `frontend/src/features/activity-connections/api.ts:54` | `infrastructure/supabase/migrations/202612090066_social_pods.sql:325` |
| `RPC-social_pods--report_member` | P2 | `activity`, `body`, `context`, `createdAt`, `incoming`, `jointAllowed`, `pairAllowed`, `peer`, `photo`, `scope`, `state` | `frontend/src/features/activity-connections/api.ts:41` | `infrastructure/supabase/migrations/202612090066_social_pods.sql:325`; `infrastructure/supabase/migrations/202612090066_social_pods.sql:392` |
| `RPC-social_pods--report_program` | P2 | `activity`, `body`, `context`, `createdAt`, `incoming`, `jointAllowed`, `pairAllowed`, `peer`, `photo`, `scope`, `state` | `frontend/src/features/activity-connections/api.ts:14` | `infrastructure/supabase/migrations/202612090066_social_pods.sql:325`; `infrastructure/supabase/migrations/202612090066_social_pods.sql:410` |
| `RPC-social_story--view` | P2 | `acceptsProposals`, `activity`, `availableAt`, `budgetMax`, `durationMinutes`, `hasPhoto`, `intensity`, `kind`, `purpose`, `v7` | `frontend/src/features/social-stories/api.ts:35` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:124`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:131` |
| `RPC-social_story--view_v7` | P2 | `acceptsProposals`, `activity`, `availableAt`, `budgetMax`, `durationMinutes`, `hasPhoto`, `intensity`, `kind`, `purpose`, `v7` | `frontend/src/features/social-stories/api.ts:35` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:124`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:131` |
| `RPC-socialing--cancel` | P2 | `myConditions`, `rematching`, `teamCanMatch`, `teamFriend`, `token` | `frontend/src/features/socialing/contract.ts:39` | `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:278`; `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:369` 외 1건 |
| `RPC-socialing--confirm` | P2 | `myConditions`, `rematching`, `teamCanMatch`, `teamFriend`, `token` | `frontend/src/features/socialing/contract.ts:39` | `infrastructure/supabase/migrations/202612120109_socialing.sql:261`; `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:278` 외 2건 |
| `RPC-socialing--invite` | P2 | `myConditions`, `rematching`, `teamCanMatch`, `teamFriend`, `v15` | `frontend/src/features/socialing/contract.ts:39` | `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:278`; `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:381` |
| `RPC-socialing--invite_peer` | P2 | `myConditions`, `rematching`, `teamCanMatch`, `teamFriend`, `v15` | `frontend/src/features/socialing/contract.ts:39` | `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:278`; `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:381` |
| `RPC-socialing--revise` | P2 | `myConditions`, `rematching`, `teamCanMatch`, `teamFriend`, `token` | `frontend/src/features/socialing/contract.ts:39` | `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:278`; `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:381` |
| `RPC-socialing--rotate_link` | P2 | `myConditions`, `rematching`, `teamCanMatch`, `teamFriend`, `v15` | `frontend/src/features/socialing/contract.ts:39` | `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:278`; `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:381` |
| `RPC-socialing--round_choices` | P2 | `assignment`, `rematch` | `frontend/src/features/socialing/contract.ts:95` | `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:278`; `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:337` |
| `RPC-socialing--solo` | P2 | `myConditions`, `rematching`, `teamCanMatch`, `teamFriend`, `v15` | `frontend/src/features/socialing/contract.ts:39` | `infrastructure/supabase/migrations/202612120109_socialing.sql:222`; `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:278` 외 1건 |
| `RPC-socialing--start_team` | P2 | `myConditions`, `rematching`, `teamCanMatch`, `teamFriend`, `token` | `frontend/src/features/socialing/contract.ts:39` | `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:278` |
| `RPC-socialing--status` | P2 | `myConditions`, `rematching`, `teamCanMatch`, `teamFriend`, `token` | `frontend/src/features/socialing/api.ts:15` | `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:278`; `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:381` |
| `RPC-v15_team_onboarding--accept` | P2 | `setupFinished` | `frontend/src/features/social-profile/api.ts:18` | `infrastructure/supabase/migrations/202612160156_v172_friend_invite_lifecycle.sql:38` |
| `RPC-v15_team_onboarding--cancel` | P2 | `setupFinished` | `frontend/src/features/social-profile/api.ts:18` | `infrastructure/supabase/migrations/202612160156_v172_friend_invite_lifecycle.sql:38` |
| `RPC-v15_team_onboarding--decline` | P2 | `setupFinished` | `frontend/src/features/social-profile/api.ts:18` | `infrastructure/supabase/migrations/202612160156_v172_friend_invite_lifecycle.sql:38` |
| `RPC-v15_team_onboarding--disconnect` | P2 | `setupFinished` | `frontend/src/features/social-profile/api.ts:18` | `infrastructure/supabase/migrations/202612160156_v172_friend_invite_lifecycle.sql:38` |
| `RPC-v15_team_onboarding--invite` | P2 | `setupFinished` | `frontend/src/features/social-profile/api.ts:18` | `infrastructure/supabase/migrations/202612160156_v172_friend_invite_lifecycle.sql:38` |
| `RPC-v15_team_onboarding--status` | P2 | `setupFinished` | `frontend/src/features/social-profile/api.ts:18` | `infrastructure/supabase/migrations/202612160156_v172_friend_invite_lifecycle.sql:38` |

- 후속 Task 제안: Phase 2B: 필드 제거 여부 결정

### client-expects-missing (51건)

클라이언트 Zod가 필수로 기대하나 서버 응답 키 추출에 없음. 중첩 객체 평탄화·추출 누락 가능성이 있어 후보로 취급한다.

| contract_id | 심각도 | 필드 | 클라이언트/목표 근거 | 서버 근거 |
|---|---|---|---|---|
| `RPC-activity_card_facts` | P2 | `active30`, `confirmed`, `id`, `nextConfirmed`, `publicCount`, `repeat`, `sessions`, `upcoming` | `frontend/src/features/activity-connections/api.ts:85` | `infrastructure/supabase/migrations/202612090072_activity_recommendation_signals.sql:21` |
| `RPC-app_command--mock_checkin` | P2 | `id` | `frontend/src/infrastructure/supabase/contracts.ts:9` | `infrastructure/supabase/migrations/202612050038_notification_read.sql:13`; `infrastructure/supabase/migrations/202612110107_v123_group_conversation.sql:332` 외 2건 |
| `RPC-app_query--group` | P2 | `activatedAt`, `canChat`, `creator`, `deadline`, `declinedCount`, `description`, `id`, `latestAt`, `latestMessage`, `memberCount`, `members`, `name`, `pendingCount`, `status` 외 1개 | `frontend/src/lib/app-contract.ts:77` | `infrastructure/supabase/migrations/202612050028_invitation_refresh.sql:77`; `infrastructure/supabase/migrations/202612050033_intent_discovery.sql:166` 외 2건 |
| `RPC-app_query--group_candidates` | P2 | `age`, `bio`, `commonInterests`, `id`, `interests`, `minutes`, `nickname`, `photo`, `region`, `verified` | `frontend/src/lib/app-contract.ts:77` | `infrastructure/supabase/migrations/202612050028_invitation_refresh.sql:77`; `infrastructure/supabase/migrations/202612050033_intent_discovery.sql:166` 외 2건 |
| `RPC-app_query--meeting` | P2 | `activeMembers`, `address`, `amount`, `canCheckIn`, `cancelUntil`, `candidates`, `checkinClosesAt`, `checkinOpensAt`, `closedAt`, `fundingOpen`, `groupId`, `groupName`, `heldCount`, `id` 외 14개 | `frontend/src/features/meetings/api.ts:14`; `frontend/src/lib/app-contract.ts:77` | `infrastructure/supabase/migrations/202612050028_invitation_refresh.sql:77`; `infrastructure/supabase/migrations/202612050033_intent_discovery.sql:166` 외 2건 |
| `RPC-app_query--profile` | P2 | `age`, `bio`, `commonInterests`, `id`, `interests`, `minutes`, `nickname`, `photo`, `region`, `verified` | `frontend/src/lib/app-contract.ts:77` | `infrastructure/supabase/migrations/202612050028_invitation_refresh.sql:77`; `infrastructure/supabase/migrations/202612050033_intent_discovery.sql:166` 외 2건 |
| `RPC-app_query--self` | P2 | `acceptingInvites`, `active`, `admin`, `age`, `bio`, `face`, `gender`, `id`, `identity`, `interests`, `nickname`, `notificationsEnabled`, `now`, `photo` 외 3개 | `frontend/src/lib/app-contract.ts:77` | `infrastructure/supabase/migrations/202612050028_invitation_refresh.sql:77`; `infrastructure/supabase/migrations/202612050033_intent_discovery.sql:166` 외 2건 |
| `RPC-content_operation_item` | P2 | `address`, `alternative`, `bookingUrl`, `category`, `costMax`, `costMin`, `duration`, `endsAt`, `featured`, `firstMeetingTip`, `fixture`, `hasPublicPlace`, `hours`, `id` 외 22개 | `frontend/src/features/content-operations/api.ts:18` | `infrastructure/supabase/migrations/202612020013_experience_operations.sql:166` |
| `RPC-experience_follow--mine` | P2 | `activity`, `admission`, `available`, `closesAt`, `fixture`, `format`, `id`, `kind`, `opensAt`, `partnerId`, `partnerName`, `price`, `region`, `startsAt` 외 2개 | `frontend/src/features/experience-programs/api.ts:38` | `infrastructure/supabase/migrations/202612090073_saved_experiences.sql:16` |
| `RPC-experience_follow--repeat` | P2 | `activity`, `admission`, `announcement`, `audit`, `available`, `capacity`, `closesAt`, `cost`, `demand`, `description`, `difficulty`, `experiment`, `format`, `host` 외 25개 | `frontend/src/features/experience-programs/contract.ts:57` | `infrastructure/supabase/migrations/202612090073_saved_experiences.sql:16`; `infrastructure/supabase/migrations/202612090073_saved_experiences.sql:54` 외 2건 |
| `RPC-experience_query--detail` | P2 | `activity`, `admission`, `available`, `closesAt`, `fixture`, `format`, `kind`, `opensAt`, `partnerId`, `partnerName`, `price`, `region`, `status`, `title` | `frontend/src/features/experience-programs/api.ts:27` | `infrastructure/supabase/migrations/202612080052_experience_partners.sql:670` |
| `RPC-experience_query--mine` | P2 | `activity`, `admission`, `available`, `closesAt`, `fixture`, `format`, `id`, `kind`, `opensAt`, `partnerId`, `partnerName`, `price`, `region`, `startsAt` 외 2개 | `frontend/src/features/experience-programs/api.ts:28` | `infrastructure/supabase/migrations/202612080052_experience_partners.sql:670` |
| `RPC-experience_query--ops_detail` | P2 | `activity`, `admission`, `announcement`, `available`, `capacity`, `closesAt`, `cost`, `description`, `difficulty`, `experiment`, `fixture`, `format`, `host`, `instructor` 외 20개 | `frontend/src/features/experience-programs/api.ts:31` | `infrastructure/supabase/migrations/202612080052_experience_partners.sql:670` |
| `RPC-experience_summary` | P2 | `active30`, `applicants`, `attended`, `confirmed`, `currentMembers` | `frontend/src/features/experience-programs/api.ts:56` | `infrastructure/supabase/migrations/202612080057_activity_summary.sql:2` |
| `RPC-friend_group--accept` | P2 | `accepted`, `expiresAt`, `inactive`, `intro`, `lastMessageAt`, `offer`, `offered`, `prefs`, `room`, `state` | `frontend/src/features/friend-groups/api.ts:38` | `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:204`; `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:229` 외 2건 |
| `RPC-friend_group--activity_agreement` | P2 | `agreed`, `canAgree`, `count`, `required`, `version` | `frontend/src/features/friend-groups/api.ts:54` | `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:229`; `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:251` 외 1건 |
| `RPC-friend_group--agree_activity` | P2 | `agreed`, `canAgree`, `count`, `required`, `version` | `frontend/src/features/friend-groups/api.ts:54` | `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:229`; `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:251` 외 1건 |
| `RPC-friend_group--decline` | P2 | `accepted`, `expiresAt`, `inactive`, `intro`, `lastMessageAt`, `offer`, `offered`, `prefs`, `room`, `state` | `frontend/src/features/friend-groups/api.ts:38` | `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:204`; `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:229` 외 2건 |
| `RPC-friend_group--extend` | P2 | `accepted`, `expiresAt`, `inactive`, `intro`, `lastMessageAt`, `offer`, `offered`, `prefs`, `room`, `state` | `frontend/src/features/friend-groups/api.ts:38` | `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:229`; `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:251` 외 1건 |
| `RPC-friend_group--privacy` | P2 | `accepted`, `expiresAt`, `inactive`, `intro`, `lastMessageAt`, `offer`, `offered`, `prefs`, `room`, `state` | `frontend/src/features/friend-groups/api.ts:38` | `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:204`; `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:229` 외 2건 |
| `RPC-friend_group--rematch` | P2 | `accepted`, `expiresAt`, `inactive`, `intro`, `lastMessageAt`, `offer`, `offered`, `prefs`, `room`, `state` | `frontend/src/features/friend-groups/api.ts:38` | `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:204`; `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:229` 외 2건 |
| `RPC-friend_group--review` | P2 | `accepted`, `expiresAt`, `inactive`, `intro`, `lastMessageAt`, `offer`, `offered`, `prefs`, `room`, `state` | `frontend/src/features/friend-groups/api.ts:38` | `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:204`; `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:229` 외 2건 |
| `RPC-friend_group--status` | P2 | `accepted`, `expiresAt`, `inactive`, `intro`, `lastMessageAt`, `offer`, `offered`, `prefs`, `room`, `state` | `frontend/src/features/friend-groups/api.ts:38` | `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:229`; `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:251` 외 1건 |
| `RPC-friend_group--team_accept` | P2 | `accepted`, `expiresAt`, `inactive`, `intro`, `lastMessageAt`, `offer`, `offered`, `prefs`, `room`, `state` | `frontend/src/features/friend-groups/api.ts:38` | `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:204`; `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:229` 외 2건 |
| `RPC-friend_group--team_vote` | P2 | `accepted`, `expiresAt`, `inactive`, `intro`, `lastMessageAt`, `offer`, `offered`, `prefs`, `room`, `state` | `frontend/src/features/friend-groups/api.ts:38` | `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:204`; `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:229` 외 2건 |
| `RPC-group_recruitment--review` | P2 | `applicant`, `createdAt`, `expiresAt`, `groupName`, `id`, `inviteId`, `message`, `qualification`, `status` | `frontend/src/features/recruitment/contract.ts:24` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:73`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:88` |
| `RPC-intent_catalog--list` | P2 | `activities`, `categories` | `frontend/src/features/meeting-intents/contract.ts:46` | `infrastructure/supabase/migrations/202612050031_intent_catalog.sql:201` |
| `RPC-intent_catalog--manage` | P2 | `activities`, `categories`, `presets` | `frontend/src/features/content-operations/catalogApi.ts:18` | `infrastructure/supabase/migrations/202612050031_intent_catalog.sql:201` |
| `RPC-joint_experience--accept` | P2 | `cohort`, `incoming`, `mode`, `peer`, `price`, `state`, `title` | `frontend/src/features/joint-experiences/api.ts:9` | `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:80`; `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:84` |
| `RPC-joint_experience--withdraw` | P2 | `cohort`, `incoming`, `mode`, `peer`, `price`, `state`, `title`, `version` | `frontend/src/features/joint-experiences/api.ts:9` | `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:80`; `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:84` |
| `RPC-social_story--view` | P2 | `expiresAt`, `id`, `text` | `frontend/src/features/social-stories/api.ts:35` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:124`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:131` |
| `RPC-social_story--view_v7` | P2 | `expiresAt`, `id`, `text` | `frontend/src/features/social-stories/api.ts:35` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:124`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:131` |
| `RPC-socialing--cancel` | P2 | `activity`, `confirmed`, `district`, `expiresAt`, `id`, `linkInvite`, `owner`, `paired`, `peerConfirmed`, `purpose`, `state`, `version` | `frontend/src/features/socialing/contract.ts:39` | `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:278`; `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:369` 외 1건 |
| `RPC-socialing--confirm` | P2 | `activity`, `confirmed`, `district`, `expiresAt`, `id`, `linkInvite`, `owner`, `paired`, `peerConfirmed`, `purpose`, `state`, `version` | `frontend/src/features/socialing/contract.ts:39` | `infrastructure/supabase/migrations/202612120109_socialing.sql:261`; `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:278` 외 2건 |
| `RPC-socialing--invite` | P2 | `activity`, `confirmed`, `district`, `expiresAt`, `id`, `linkInvite`, `owner`, `paired`, `peerConfirmed`, `purpose`, `state`, `version` | `frontend/src/features/socialing/contract.ts:39` | `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:278`; `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:381` |
| `RPC-socialing--invite_peer` | P2 | `activity`, `confirmed`, `district`, `expiresAt`, `id`, `linkInvite`, `owner`, `paired`, `peerConfirmed`, `purpose`, `state`, `version` | `frontend/src/features/socialing/contract.ts:39` | `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:278`; `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:381` |
| `RPC-socialing--revise` | P2 | `activity`, `confirmed`, `district`, `expiresAt`, `id`, `linkInvite`, `owner`, `paired`, `peerConfirmed`, `purpose`, `state`, `version` | `frontend/src/features/socialing/contract.ts:39` | `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:278`; `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:381` |
| `RPC-socialing--rotate_link` | P2 | `activity`, `confirmed`, `district`, `expiresAt`, `id`, `linkInvite`, `owner`, `paired`, `peerConfirmed`, `purpose`, `state`, `version` | `frontend/src/features/socialing/contract.ts:39` | `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:278`; `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:381` |
| `RPC-socialing--round_choices` | P2 | `activities`, `availableAt`, `candidates`, `deadline`, `eligible`, `enabled`, `myRematch`, `outcome`, `partnerRematch`, `partnerSelected`, `partnerSubmitted`, `round`, `selected`, `submitted` 외 1개 | `frontend/src/features/socialing/contract.ts:95` | `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:278`; `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:337` |
| `RPC-socialing--round_status` | P2 | `activities`, `availableAt`, `candidates`, `deadline`, `eligible`, `enabled`, `myRematch`, `outcome`, `partnerRematch`, `partnerSelected`, `partnerSubmitted`, `round`, `selected`, `submitted` 외 1개 | `frontend/src/features/socialing/contract.ts:95` | `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:278` |
| `RPC-socialing--solo` | P2 | `activity`, `confirmed`, `district`, `expiresAt`, `id`, `linkInvite`, `owner`, `paired`, `peerConfirmed`, `purpose`, `state`, `version` | `frontend/src/features/socialing/contract.ts:39` | `infrastructure/supabase/migrations/202612120109_socialing.sql:222`; `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:278` 외 1건 |
| `RPC-socialing--start_team` | P2 | `activity`, `confirmed`, `district`, `expiresAt`, `id`, `linkInvite`, `owner`, `paired`, `peerConfirmed`, `purpose`, `state`, `version` | `frontend/src/features/socialing/contract.ts:39` | `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:278` |
| `RPC-socialing--status` | P2 | `activity`, `confirmed`, `district`, `expiresAt`, `id`, `linkInvite`, `owner`, `paired`, `peerConfirmed`, `purpose`, `state`, `version` | `frontend/src/features/socialing/api.ts:15` | `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:278`; `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:381` |
| `RPC-socialing_missions--complete` | P2 | `hint`, `id`, `title` | `frontend/src/features/friend-groups/SocialingMissions.tsx:11` | `infrastructure/supabase/migrations/202612150138_v15_relationship_milestones.sql:17`; `infrastructure/supabase/migrations/202612150138_v15_relationship_milestones.sql:29` |
| `RPC-socialing_missions--list` | P2 | `hint`, `id`, `title` | `frontend/src/features/friend-groups/SocialingMissions.tsx:11` | `infrastructure/supabase/migrations/202612150138_v15_relationship_milestones.sql:17`; `infrastructure/supabase/migrations/202612150138_v15_relationship_milestones.sql:29` |
| `RPC-v15_team_onboarding--accept` | P2 | `complete`, `enabled`, `friends`, `invites` | `frontend/src/features/social-profile/api.ts:18` | `infrastructure/supabase/migrations/202612160156_v172_friend_invite_lifecycle.sql:38` |
| `RPC-v15_team_onboarding--cancel` | P2 | `complete`, `enabled`, `friends`, `invites` | `frontend/src/features/social-profile/api.ts:18` | `infrastructure/supabase/migrations/202612160156_v172_friend_invite_lifecycle.sql:38` |
| `RPC-v15_team_onboarding--decline` | P2 | `complete`, `enabled`, `friends`, `invites` | `frontend/src/features/social-profile/api.ts:18` | `infrastructure/supabase/migrations/202612160156_v172_friend_invite_lifecycle.sql:38` |
| `RPC-v15_team_onboarding--disconnect` | P2 | `complete`, `enabled`, `friends`, `invites` | `frontend/src/features/social-profile/api.ts:18` | `infrastructure/supabase/migrations/202612160156_v172_friend_invite_lifecycle.sql:38` |
| `RPC-v15_team_onboarding--invite` | P2 | `complete`, `enabled`, `friends`, `invites` | `frontend/src/features/social-profile/api.ts:18` | `infrastructure/supabase/migrations/202612160156_v172_friend_invite_lifecycle.sql:38` |
| `RPC-v15_team_onboarding--status` | P2 | `complete`, `enabled`, `friends`, `invites` | `frontend/src/features/social-profile/api.ts:18` | `infrastructure/supabase/migrations/202612160156_v172_friend_invite_lifecycle.sql:38` |

- 후속 Task 제안: Phase 2B: 실제 응답 캡처로 확인

### capability-absent (1건)

목표 C-50 capability 응답 필드가 기존 계약에 없음.

| contract_id | 심각도 | 필드 | 클라이언트/목표 근거 | 서버 근거 |
|---|---|---|---|---|
| `RPC-app_query--self` | P1 | `authTier`, `accountState`, `matchingEligible` | `docs/migration/03_TARGET_ARCHITECTURE.md:124 (C-50 capability)` | `현행 self/profile 응답에 등급·PASS·제한 상태 필드 없음(추출 기준)` |

- 후속 Task 제안: Phase 2B: C-50 신설 + 오류 taxonomy

## ERROR_MISMATCH

오류 코드·본문 형식이 클라이언트 처리와 서버 구현에서 다름.

### non-p0001-swallowed (5건)

클라이언트 래퍼(rpc.ts:21-37)는 P0001만 서버 메시지를 노출하고 그 외 코드는 폴백 문구로 대체한다.

| contract_id | 심각도 | 필드 | 클라이언트/목표 근거 | 서버 근거 |
|---|---|---|---|---|
| `RPC-intent_catalog--list` | P2 | `42501 x2` | `frontend/src/infrastructure/supabase/rpc.ts:21-37` | `infrastructure/supabase/migrations/202612050031_intent_catalog.sql:201` |
| `RPC-intent_catalog--manage` | P2 | `42501 x2` | `frontend/src/infrastructure/supabase/rpc.ts:21-37` | `infrastructure/supabase/migrations/202612050031_intent_catalog.sql:201` |
| `RPC-intent_catalog--save_activity` | P2 | `42501 x2` | `frontend/src/infrastructure/supabase/rpc.ts:21-37` | `infrastructure/supabase/migrations/202612050031_intent_catalog.sql:201` |
| `RPC-intent_catalog--save_alias` | P2 | `42501 x2` | `frontend/src/infrastructure/supabase/rpc.ts:21-37` | `infrastructure/supabase/migrations/202612050031_intent_catalog.sql:201` |
| `RPC-situation_home--save_preset` | P2 | `42501 x4` | `frontend/src/infrastructure/supabase/rpc.ts:21-37` | `infrastructure/supabase/migrations/202612130120_remove_social_modes.sql:784` |

- 후속 Task 제안: Phase 2B: 오류 taxonomy 도입

### error-format-heterogeneity (1건)

Edge/FastAPI 오류 본문 형식이 함수마다 다름(코드 문자열/영문/한국어/{ok:false} 무코드/빈 본문/{detail}).

| contract_id | 심각도 | 필드 | 클라이언트/목표 근거 | 서버 근거 |
|---|---|---|---|---|
| `EDGE-pilot-payments--start` | P1 | — | (클라이언트 근거 없음) | `함수별 오류 본문 상이: 코드 문자열/영문 메시지/한국어 메시지/{ok:false} 무코드/빈 본문/FastAPI {detail} (축 C 요약)` |

- 후속 Task 제안: Phase 2B: 오류 taxonomy 전 계약 적용

## AUTH_MISMATCH

인증·인가 경계가 클라이언트/목표 등급 모델과 서버 구현에서 다름.

### anon-surface (38건)

anon EXECUTE 가능하고 게이트는 함수 내부 검사에만 의존. rate-limit/열거 방어는 UNKNOWN(TD-020). 소비자 유무와 무관하게 전수 기록하며, 소비자 없는 행은 SERVER_ONLY와 이중 분류된다.

| 엔드포인트 | contract_id | 필드/검사 | 근거 |
|---|---|---|---|
| rpc `activity_card_facts` | `RPC-activity_card_facts` | `app_private.active()`, `app_private.member()`, `app_private.v7_verified_attendee()`, `auth.uid()` | `infrastructure/supabase/migrations/202612090072_activity_recommendation_signals.sql:21` |
| rpc `community_quality` | `RPC-community_quality` | `app_private.active()` | `infrastructure/supabase/migrations/202612090067_experience_connections.sql:201` |
| rpc `experience_query` | `RPC-experience_query--after`, `RPC-experience_query--catalog`, `RPC-experience_query--detail`, `RPC-experience_query--mine`, `RPC-experience_query--ops_detail`, `RPC-experience_query--ops_list` | `app_private.active()`, `app_private.is_admin()`, `auth.jwt()`, `auth.uid()` | `infrastructure/supabase/migrations/202612080052_experience_partners.sql:670` |
| rpc `experience_summary` | `RPC-experience_summary` | `app_private.active()` | `infrastructure/supabase/migrations/202612080057_activity_summary.sql:2` |
| rpc `pilot_access` | `RPC-pilot_access--approve`, `RPC-pilot_access--consent`, `RPC-pilot_access--status`, `RPC-pilot_access--switch`, `RPC-pilot_access--visit` | `app_private.active()`, `app_private.is_admin()`, `app_private.v12_admin()`, `app_private.v12_member()`, `app_private.v12_pilot_members()`, `auth.jwt()`, `auth.uid()` | `infrastructure/supabase/migrations/202612100092_v12_pilot_controls.sql:66` |
| rpc `product_observation` | `RPC-product_observation--detail`, `RPC-product_observation--interest_composer_opened`, `RPC-product_observation--interest_received`, `RPC-product_observation--joint_composer_opened`, `RPC-product_observation--post_activity_action_selected`, `RPC-product_observation--search` | `app_private.active()`, `app_private.activity_person_visible()`, `app_private.friend_activity_visible()`, `app_private.friend_expired_appointment_member()`, `app_private.member()`, `app_private.v12_member()`, `app_private.v12_payment_eligible()`, `app_private.v7_can_join()`, `app_private.verified_contact_digest()`, `auth.uid()` | `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:95`; `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:99` |
| rpc `program_exchange` | `RPC-program_exchange--read`, `RPC-program_exchange--save` | `app_private.active()`, `app_private.is_admin()`, `auth.jwt()`, `auth.uid()` | `infrastructure/supabase/migrations/202612090086_program_exchange_plan.sql:10` |
| rpc `reconcile_push_installation` | `RPC-reconcile_push_installation` | `app_private.active()`, `auth.uid()` | `infrastructure/supabase/migrations/202612170172_v173_push_installations.sql:22` |
| rpc `socialing_invite_preview` | `RPC-socialing_invite_preview` | `app_private.active()` | `infrastructure/supabase/migrations/202612120109_socialing.sql:164` |
| rpc `v15_team_invite_preview` | `RPC-v15_team_invite_preview` | `app_private.active()`, `app_private.verified_contact_digest()`, `auth.uid()` | `infrastructure/supabase/migrations/202612160156_v172_friend_invite_lifecycle.sql:11` |
| rpc `v7_market` | `RPC-v7_market--catalog`, `RPC-v7_market--cohort`, `RPC-v7_market--my_wait`, `RPC-v7_market--ops_access`, `RPC-v7_market--ops_campaign`, `RPC-v7_market--ops_catalog`, `RPC-v7_market--ops_experiment`, `RPC-v7_market--ops_review`, `RPC-v7_market--ops_supply`, `RPC-v7_market--ops_unlist`, `RPC-v7_market--track`, `RPC-v7_market--visit`, `RPC-v7_market--withdraw` | `app_private.active()`, `app_private.can_discover()`, `app_private.can_operate_content()`, `app_private.is_admin()`, `app_private.member()`, `app_private.member_count()`, `app_private.v7_market_can_review()`, `auth.jwt()`, `auth.uid()` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:167`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:173` |

- 후속 Task 제안: Phase 2B: anon 허용 액션만 분리하고 제한 검증

### phone-otp-absent (1건)


| contract_id | 심각도 | 필드 | 클라이언트/목표 근거 | 서버 근거 |
|---|---|---|---|---|
| `AUTH-signInWithOtp` | P0 | — | `docs/migration/01_PRODUCT_SPEC.md:175 (D-05: 6자리 Supabase SMS OTP)` | `현행 signInWithOtp/verifyOtp는 이메일 OTP(F-03 모바일 RETIRED). 전화 OTP 호출 전수 없음(축 C)` |

- 후속 Task 제안: Phase 2B: C-02/C-03 계약 신설, OD-05 공급자 결정

### origin-gate-native (1건)


| contract_id | 심각도 | 필드 | 클라이언트/목표 근거 | 서버 근거 |
|---|---|---|---|---|
| `EDGE-pilot-verification--identity-start` | P1 | — | `docs/migration/03_TARGET_ARCHITECTURE.md:106 (C-32 Bearer + 서버 인가)` | `pilot-verification은 Origin 게이트(부재 통과, env 미설정 시 워커 포함 전면 403). pilot-payments는 Origin 정확 일치, FastAPI는 allowlist 정확히 1개로 서로 다름` |

- 후속 Task 제안: Phase 2B: C-32로 통일

### anon-no-check (1건)

anon EXECUTE 가능하고 본문 인증 검사 추출 0건. 무조건 raise로 차단된 액션은 실위험이 낮아 P2로 기록한다.

| contract_id | 심각도 | 필드 | 클라이언트/목표 근거 | 서버 근거 |
|---|---|---|---|---|
| `RPC-v7_market--wait` | P2 | — | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:167` |

- 후속 Task 제안: Phase 2B: anon grant 제거 확인

### pass-gate-position (1건)


| contract_id | 심각도 | 필드 | 클라이언트/목표 근거 | 서버 근거 |
|---|---|---|---|---|
| `EDGE-pilot-verification--identity-start` | P0 | — | `docs/migration/01_PRODUCT_SPEC.md:174 (D-04: 매칭 참여 전 PASS, 서버 강제)` | `현행: app_private.active()가 identity+face+프로필+연령을 모두 요구(가입 게이트) — rpc-contracts auth.checks 전수` |

- 후속 Task 제안: Phase 2B: OD-03 결정 후 등급별 게이트 표 확정

### worker-secret-plaintext (1건)


| contract_id | 심각도 | 필드 | 클라이언트/목표 근거 | 서버 근거 |
|---|---|---|---|---|
| `EDGE-transit-refresh` | P1 | — | (클라이언트 근거 없음) | `transit-refresh/index.ts:13-19 평문 !== 비교, 최소 길이 없음(축 C)` |

- 후속 Task 제안: Phase 2B: 워커 인증 통일(C-69 처분과 연동)

### anon-push-reconcile (1건)


| contract_id | 심각도 | 필드 | 클라이언트/목표 근거 | 서버 근거 |
|---|---|---|---|---|
| `RPC-reconcile_push_installation` | P1 | — | `docs/migration/03_TARGET_ARCHITECTURE.md:100 (C-26: proof 없는 anon 등록 불가)` | `anon EXECUTE 가능. 서버 발급 proof 없이 사전 조정 가능(TD-021)` |

- 후속 Task 제안: Phase 2B: proof 챌린지 또는 anon 경로 제거

## CLIENT_ONLY

클라이언트에만 존재(서버 계약/필드 없음).

### request-field (29건 + ⚠추출 아티팩트 1건 집계 제외)

클라이언트가 보내지만 서버 본문이 읽는 근거가 없는 필드(무시되거나 별칭/세그먼트 추출 누락 가능).

| contract_id | 심각도 | 필드 | 클라이언트/목표 근거 | 서버 근거 |
|---|---|---|---|---|
| `EDGE-memory-photos--delete` | P2 | `appointment`, `consent` | `frontend/src/features/experiences/LegacyObligations.tsx:149`; `frontend/src/features/friend-groups/GroupMemory.tsx:111` | `infrastructure/supabase/functions/memory-photos/index.ts:27`; `infrastructure/supabase/functions/memory-photos/jpeg.ts:3` |
| `EDGE-memory-photos--upload` | P2 | `photo` | `frontend/src/features/chat/LegacyPhotoComposer.tsx:16`; `frontend/src/features/friend-groups/GroupMemory.tsx:99` | `infrastructure/supabase/functions/memory-photos/index.ts:27`; `infrastructure/supabase/functions/memory-photos/jpeg.ts:3` |
| `RPC-activity_connections--introduce` | P2 | `source` | `frontend/src/features/activity-connections/InterestMessageComposer.tsx:46` | `infrastructure/supabase/migrations/202612110103_v122_social_workflow.sql:159`; `infrastructure/supabase/migrations/202612110106_expired_group_requests.sql:21` 외 2건 |
| `RPC-content_operation_write--archive` | P2 | `enabled`, `name` | `frontend/src/features/content-operations/ContentDesk.tsx:38` | `infrastructure/supabase/migrations/202612020013_experience_operations.sql:83` |
| `RPC-content_operation_write--cancel` | P2 | `enabled`, `name` | `frontend/src/features/content-operations/ContentDesk.tsx:38` | `infrastructure/supabase/migrations/202612020013_experience_operations.sql:83` |
| `RPC-content_operation_write--feature` | P2 | `enabled`, `name` | `frontend/src/features/content-operations/ContentDesk.tsx:38` | `infrastructure/supabase/migrations/202612020013_experience_operations.sql:83` |
| `RPC-content_operation_write--publish` | P2 | `enabled`, `name` | `frontend/src/features/content-operations/ContentDesk.tsx:38` | `infrastructure/supabase/migrations/202612020013_experience_operations.sql:83` |
| `RPC-content_operation_write--review` | P2 | `enabled`, `name` | `frontend/src/features/content-operations/ContentDesk.tsx:38` | `infrastructure/supabase/migrations/202612020013_experience_operations.sql:83` |
| `RPC-content_operation_write--unfeature` | P2 | `enabled`, `name` | `frontend/src/features/content-operations/ContentDesk.tsx:38` | `infrastructure/supabase/migrations/202612020013_experience_operations.sql:83` |
| `RPC-content_operation_write--verify` | P2 | `enabled`, `name` | `frontend/src/features/content-operations/ContentDesk.tsx:38` | `infrastructure/supabase/migrations/202612020013_experience_operations.sql:83` |
| `RPC-experience_command--ops_update` | P2 | `activity` | `frontend/src/features/experience-programs/ProgramEditor.tsx:58` | `infrastructure/supabase/migrations/202612090078_activity_planning.sql:192`; `infrastructure/supabase/migrations/202612090078_activity_planning.sql:206` 외 2건 |
| `RPC-experience_partner--resubmit` | P2 | `kind` | `frontend/src/features/experience-programs/Partners.tsx:58` | `infrastructure/supabase/migrations/202612080052_experience_partners.sql:88` |
| `RPC-friend_commitment--deposit` | P2 | `creditMode`, `mock` | `frontend/src/features/friend-groups/commitment-sections.tsx:76` | `infrastructure/supabase/migrations/202612100094_pilot_payment_activity.sql:164`; `infrastructure/supabase/migrations/202612120110_socialing_matching.sql:305` 외 2건 |
| `RPC-friend_commitment--memory_note` | P2 | `agreed` | `frontend/src/features/friend-groups/GroupMemory.tsx:86` | `infrastructure/supabase/migrations/202612150138_v15_relationship_milestones.sql:244`; `infrastructure/supabase/migrations/202612150138_v15_relationship_milestones.sql:248` |
| `RPC-friend_commitment--memory_remove` | P2 | `agreed` | `frontend/src/features/friend-groups/GroupMemory.tsx:89` | `infrastructure/supabase/migrations/202612150138_v15_relationship_milestones.sql:244`; `infrastructure/supabase/migrations/202612150138_v15_relationship_milestones.sql:248` |
| `RPC-friend_group_conversation--dismiss` | P2 | `id` | `frontend/src/features/friend-groups/GroupConversationPrompt.tsx:37` | `infrastructure/supabase/migrations/202612110107_v123_group_conversation.sql:147` |
| `RPC-friend_group_conversation--rotate` | P2 | `id` | `frontend/src/features/friend-groups/GroupConversationPrompt.tsx:35` | `infrastructure/supabase/migrations/202612110107_v123_group_conversation.sql:147` |
| `RPC-friend_points--interest` | P2 | `source` | `frontend/src/features/activity-connections/InterestMessageComposer.tsx:44`; `frontend/src/features/experience-programs/ExperienceConnections.tsx:132` | `infrastructure/supabase/migrations/202612110103_v122_social_workflow.sql:159`; `infrastructure/supabase/migrations/202612110106_expired_group_requests.sql:21` 외 2건 |
| `RPC-group_preflight` ⚠추출 아티팩트(집계 제외) | P2 | `body` — 아티팩트 사유: 클라이언트 필드 'body'는 RPC 인자 봉투 이름이며 서버는 body.groupId/body.invitees로 읽음. payload 필드 불일치가 아님 | `frontend/src/features/groups/preflight.tsx:28` | `infrastructure/supabase/migrations/202612130124_retire_browsing_and_group_creation.sql:404`; `infrastructure/supabase/migrations/202612130124_retire_browsing_and_group_creation.sql:414` |
| `RPC-product_observation--joint_composer_opened` | P2 | `choice` | `frontend/src/features/joint-experiences/JointExperience.tsx:41` | `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:95` |
| `RPC-product_observation--post_activity_action_selected` | P2 | `entry` | `frontend/src/features/friend-groups/PostActivityActions.tsx:16` | `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:95` |
| `RPC-situation_home--save_preset` | P2 | `active`, `activityIds`, `combination`, `createOnly`, `eventId`, `frequency`, `title` | `frontend/src/features/content-operations/CatalogPresetEditor.tsx:58` | `infrastructure/supabase/migrations/202612130120_remove_social_modes.sql:784` |
| `RPC-social_pods--prefer` | P2 | `scope` | `frontend/src/features/activity-connections/ParticipantCandidates.tsx:54`; `frontend/src/features/activity-connections/SocialPod.tsx:23` | `infrastructure/supabase/migrations/202612090066_social_pods.sql:325` |
| `RPC-socialing_plan--choose` | P2 | `direct`, `startsAt`, `venue`, `version` | `frontend/src/features/friend-groups/ExperiencePlan.tsx:114` | `infrastructure/supabase/migrations/202612150142_v16_direct_appointment.sql:129`; `infrastructure/supabase/migrations/202612150142_v16_direct_appointment.sql:133` |
| `RPC-v7_proposal--cancel` | P2 | `agreed` | `frontend/src/features/meeting-proposals/ProposalDetail.tsx:37` | `infrastructure/supabase/migrations/202612100089_friend_group_commitment.sql:392`; `infrastructure/supabase/migrations/202612100094_pilot_payment_activity.sql:250` 외 2건 |
| `RPC-v7_proposal--freeze` | P2 | `agreed` | `frontend/src/features/meeting-proposals/ProposalDetail.tsx:37` | `infrastructure/supabase/migrations/202612100089_friend_group_commitment.sql:392`; `infrastructure/supabase/migrations/202612100094_pilot_payment_activity.sql:250` 외 2건 |
| `RPC-v7_proposal--join` | P2 | `agreed` | `frontend/src/features/meeting-proposals/ProposalDetail.tsx:37` | `infrastructure/supabase/migrations/202612100089_friend_group_commitment.sql:392`; `infrastructure/supabase/migrations/202612100094_pilot_payment_activity.sql:250` 외 2건 |
| `RPC-v7_proposal--withdraw` | P2 | `agreed` | `frontend/src/features/meeting-proposals/ProposalDetail.tsx:37` | `infrastructure/supabase/migrations/202612100089_friend_group_commitment.sql:392`; `infrastructure/supabase/migrations/202612100094_pilot_payment_activity.sql:250` 외 2건 |
| `RPC-v7_relationship--group_interest` | P2 | `enabled` | `frontend/src/features/relationships/MeetingGroup.tsx:16` | `infrastructure/supabase/migrations/202612100089_friend_group_commitment.sql:398` |
| `RPC-v82_people--save_settings` | P2 | `[key]: !current[key]` | `frontend/src/features/people-discovery/People.tsx:191`; `frontend/src/features/people-discovery/People.tsx:199` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:18`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:28` |

- 후속 Task 제안: Phase 2B: 필드 존폐 확인 후 계약에서 제거 또는 서버 반영

### direct-access (5건)

서버 계약 행 없이 테이블/Realtime에 직접 접근. RLS·publication 설정이 계약 밖에 있다.

| contract_id | 심각도 | 필드 | 클라이언트/목표 근거 | 서버 근거 |
|---|---|---|---|---|
| `REALTIME-chat_policy_revisions` | P1 | — | `frontend/src/app/_layout.tsx:42` | — |
| `REALTIME-discovery_revisions` | P1 | — | `frontend/src/features/discovery/api.ts:47` | — |
| `REALTIME-group-messages` | P1 | — | `frontend/src/features/chat/useGroupChat.ts:64` | — |
| `REALTIME-meeting_revisions` | P1 | — | `frontend/src/features/meetings/api.ts:23` | — |
| `TABLE-chat_policy_revisions--select` | P1 | — | `frontend/src/features/chat/useGroupChat.ts:23` | — |

- 후속 Task 제안: Phase 2B: RPC 조회 + invalidation 전용 구독으로 교체 설계(C-28)

### web-surface-absent (1건)

웹 체험/핸드오프 목표 계약에 대응하는 기존 계약 부재.

| contract_id | 심각도 | 필드 | 클라이언트/목표 근거 | 서버 근거 |
|---|---|---|---|---|
| `RPC-v15_team_invite_preview` | P1 | — | `docs/migration/01_PRODUCT_SPEC.md:179 (D-09 웹 표면)`; `docs/migration/01_PRODUCT_SPEC.md:134 (F-61 웹 체험 REQUIRED)` | `웹 체험(C-61)·웹→앱 핸드오프(C-62) 계약 부재. 초대 미리보기는 상태/만료만 반환` |

- 후속 Task 제안: Phase 2B: C-33/C-61/C-62, OD-19 결정

### teammate-choice-absent (1건)

목표 핵심 전이(수락자 중 선택→팀 확정)에 대응하는 서버 계약 부재.

| contract_id | 심각도 | 필드 | 클라이언트/목표 근거 | 서버 근거 |
|---|---|---|---|---|
| `RPC-v15_team_onboarding--status` | P0 | — | `docs/migration/01_PRODUCT_SPEC.md:100 (F-27 수락자 중 1명 선택 REQUIRED)` | `서버에 선택 액션 없음. Swift Demo/Unconnected 서비스만 존재(실호출 0건)` |

- 후속 Task 제안: Phase 2B: C-14 신설

## SERVER_ONLY

서버에만 존재(클라이언트 소비자 없음).

### unused-candidate (102건)

클라이언트 호출 가능하나 Expo/Swift 소비자가 없는 미사용 후보. 운영 사용 여부는 UNKNOWN.

| 엔드포인트 | contract_id | 필드/검사 | 근거 |
|---|---|---|---|
| edge `POST /functions/v1/pilot-apple-events` | `EDGE-pilot-apple-events` | — | `infrastructure/supabase/functions/pilot-apple-events/index.ts:9` |
| rpc `activity_demand` | `RPC-activity_demand--mine`, `RPC-activity_demand--provider` | — | `infrastructure/supabase/migrations/202612090081_friend_group_activities.sql:133`; `infrastructure/supabase/migrations/202612090081_friend_group_activities.sql:137` |
| rpc `app_command` | `RPC-app_command--attend`, `RPC-app_command--mark_read`, `RPC-app_command--pay`, `RPC-app_command--propose_meeting`, `RPC-app_command--register_push`, `RPC-app_command--register_push_device`, `RPC-app_command--revise_meeting`, `RPC-app_command--unregister_push`, `RPC-app_command--v16_signup_source` | — | `infrastructure/supabase/migrations/202612020007_meeting_workflow.sql:16`; `infrastructure/supabase/migrations/202612020010_experience_catalog.sql:31` 외 11건 |
| rpc `app_query` | `RPC-app_query--interests` | — | `infrastructure/supabase/migrations/202612050028_invitation_refresh.sql:77`; `infrastructure/supabase/migrations/202612050033_intent_discovery.sql:166` 외 2건 |
| rpc `can_draft_experience` | `RPC-can_draft_experience` | — | `infrastructure/supabase/migrations/202612090075_program_copy_permission.sql:1` |
| rpc `can_read_experience_photo` | `RPC-can_read_experience_photo` | — | `infrastructure/supabase/migrations/202612170173_v173_push_delivery_authorization.sql:247` |
| rpc `can_read_friend_group_photo` | `RPC-can_read_friend_group_photo` | — | `infrastructure/supabase/migrations/202612170173_v173_push_delivery_authorization.sql:233` |
| rpc `can_read_group_chat` | `RPC-can_read_group_chat` | — | `infrastructure/supabase/migrations/202612110105_group_engagement.sql:101` |
| rpc `can_read_group_message` | `RPC-can_read_group_message` | — | `infrastructure/supabase/migrations/202612090079_friend_group_matching.sql:377` |
| rpc `can_read_group_message_at` | `RPC-can_read_group_message_at` | — | `infrastructure/supabase/migrations/202612090079_friend_group_matching.sql:371` |
| rpc `can_read_meeting_revision` | `RPC-can_read_meeting_revision` | — | `infrastructure/supabase/migrations/202612020007_meeting_workflow.sql:276` |
| rpc `can_read_profile` | `RPC-can_read_profile` | — | `infrastructure/supabase/migrations/202612070043_v7_relationships.sql:138` |
| rpc `can_read_v16_moment_message` | `RPC-can_read_v16_moment_message` | — | `infrastructure/supabase/migrations/202612150141_v16_group_moments.sql:65` |
| rpc `experience_catalog` | `RPC-experience_catalog--candidates`, `RPC-experience_catalog--feed` | — | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:197`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:203` |
| rpc `experience_catalog_write` | `RPC-experience_catalog_write--view` | — | `infrastructure/supabase/migrations/202612050030_wishlist_visibility.sql:19`; `infrastructure/supabase/migrations/202612050030_wishlist_visibility.sql:5` |
| rpc `experience_command` | `RPC-experience_command--before_choice`, `RPC-experience_command--cancel`, `RPC-experience_command--independent`, `RPC-experience_command--ops_approve`, `RPC-experience_command--ops_attend`, `RPC-experience_command--ops_cancel_cohort`, `RPC-experience_command--ops_cancel_member`, `RPC-experience_command--ops_close`, `RPC-experience_command--ops_expire`, `RPC-experience_command--ops_invite`, `RPC-experience_command--ops_payment`, `RPC-experience_command--ops_refund`, `RPC-experience_command--ops_reject`, `RPC-experience_command--ops_unattend`, `RPC-experience_command--preview`, `RPC-experience_command--wish` | — | `infrastructure/supabase/migrations/202612090078_activity_planning.sql:192`; `infrastructure/supabase/migrations/202612090078_activity_planning.sql:210` 외 1건 |
| rpc `experience_connections` | `RPC-experience_connections--mutual_peer`, `RPC-experience_connections--operator_quality`, `RPC-experience_connections--recall`, `RPC-experience_connections--report_targets`, `RPC-experience_connections--status` | — | `infrastructure/supabase/migrations/202612090069_live_attendee_recall_and_reporting.sql:87` |
| rpc `friend_points` | `RPC-friend_points--return`, `RPC-friend_points--revoke_reward` | — | `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:78`; `infrastructure/supabase/migrations/202612150138_v15_relationship_milestones.sql:256` 외 1건 |
| rpc `group_experience_read` | `RPC-group_experience_read--available_friends`, `RPC-group_experience_read--suggestion` | — | `infrastructure/supabase/migrations/202612020011_group_experiences.sql:128` |
| rpc `group_experience_write` | `RPC-group_experience_write--availability_set`, `RPC-group_experience_write--quest_start`, `RPC-group_experience_write--role_claim` | — | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:145` |
| rpc `group_journey_lightning` | `RPC-group_journey_lightning` | — | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:182` |
| rpc `group_recruitment` | `RPC-group_recruitment--apply`, `RPC-group_recruitment--list` | — | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:73` |
| rpc `intent_catalog` | `RPC-intent_catalog--save_preset` | — | `infrastructure/supabase/migrations/202612050031_intent_catalog.sql:201` |
| rpc `lightning_read` | `RPC-lightning_read--candidates`, `RPC-lightning_read--groups`, `RPC-lightning_read--venues` | — | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:109` |
| rpc `lightning_write` | `RPC-lightning_write--create`, `RPC-lightning_write--revise` | — | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:96` |
| rpc `pilot_ai_reserve` | `RPC-pilot_ai_reserve` | — | `infrastructure/supabase/migrations/202612100102_v121_ai_budget.sql:11` |
| rpc `pilot_profile_photo_readable` | `RPC-pilot_profile_photo_readable` | — | `infrastructure/supabase/migrations/202612100095_v12_verification.sql:138` |
| rpc `situation_home` | `RPC-situation_home--clear_recent`, `RPC-situation_home--favorite`, `RPC-situation_home--list`, `RPC-situation_home--record` | — | `infrastructure/supabase/migrations/202612130120_remove_social_modes.sql:784` |
| rpc `social_pods` | `RPC-social_pods--block_post`, `RPC-social_pods--conversation`, `RPC-social_pods--post`, `RPC-social_pods--report_post` | — | `infrastructure/supabase/migrations/202612090066_social_pods.sql:325` |
| rpc `social_story` | `RPC-social_story--discover_v7`, `RPC-social_story--set`, `RPC-social_story--set_v7` | — | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:124`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:131` |
| rpc `socialing_benefits` | `RPC-socialing_benefits--create`, `RPC-socialing_benefits--enable` | — | `infrastructure/supabase/migrations/202612120111_socialing_benefits.sql:60` |
| rpc `socialing_hold` | `RPC-socialing_hold--status` | — | `infrastructure/supabase/migrations/202612130116_socialing_holds.sql:141` |
| rpc `socialing_pilot_metrics` | `RPC-socialing_pilot_metrics` | — | `infrastructure/supabase/migrations/202612140132_experience_pilot_metrics.sql:52` |
| rpc `socialing_shares` | `RPC-socialing_shares--post` | — | `infrastructure/supabase/migrations/202612160147_v17_legacy_shares_read_only.sql:2` |
| rpc `transit_consent` | `RPC-transit_consent--allow`, `RPC-transit_consent--revoke` | — | `infrastructure/supabase/migrations/202612040018_kakao_transit.sql:27` |
| rpc `universal_intent` | `RPC-universal_intent--delete`, `RPC-universal_intent--list`, `RPC-universal_intent--pause`, `RPC-universal_intent--reactivate`, `RPC-universal_intent--save` | — | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:37`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:43` |
| rpc `v15_pilot_metrics` | `RPC-v15_pilot_metrics` | — | `infrastructure/supabase/migrations/202612150139_v15_pilot_metrics.sql:2` |
| rpc `v16_departure_summary` | `RPC-v16_departure_summary` | — | `infrastructure/supabase/migrations/202612150143_v16_pilot_funnel.sql:185` |
| rpc `v16_pilot_metrics` | `RPC-v16_pilot_metrics` | — | `infrastructure/supabase/migrations/202612150143_v16_pilot_funnel.sql:69`; `infrastructure/supabase/migrations/202612150143_v16_pilot_funnel.sql:71` |
| rpc `v7_discovery` | `RPC-v7_discovery--preferences`, `RPC-v7_discovery--profile`, `RPC-v7_discovery--search`, `RPC-v7_discovery--settings` | — | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:52`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:61` |
| rpc `v7_market` | `RPC-v7_market--catalog`, `RPC-v7_market--my_wait`, `RPC-v7_market--visit`, `RPC-v7_market--wait`, `RPC-v7_market--withdraw` | — | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:167`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:173` |
| rpc `v7_relationship` | `RPC-v7_relationship--interest`, `RPC-v7_relationship--list` | — | `infrastructure/supabase/migrations/202612100089_friend_group_commitment.sql:398`; `infrastructure/supabase/migrations/202612100089_friend_group_commitment.sql:403` |
| rpc `v82_people` | `RPC-v82_people--save` | — | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:18`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:28` |

- 후속 Task 제안: Phase 2B: 존폐 판정(운영 사용 확인은 UNKNOWN)

### internal (67건)

service_role 전용/cron/웹훅/워커/서버·테스트 전용 등 내부 호출 근거가 있는 서버 전용 계약.

| 엔드포인트 | contract_id | 필드/검사 | 근거 |
|---|---|---|---|
| auth `Supabase Auth JS SDK: auth.admin.createUser` | `AUTH-admin.createUser` | — | `frontend/tests/integration/social-groups.test.mjs:294` |
| auth `Supabase Auth JS SDK: auth.admin.generateLink` | `AUTH-admin.generateLink` | — | `frontend/tests/integration/social-groups.test.mjs:80` |
| auth `Supabase Auth JS SDK: auth.getClaims` | `AUTH-getClaims` | — | `infrastructure/supabase/functions/pilot-verification/index.ts:111` |
| auth `Supabase Auth JS SDK: auth.getUser` | `AUTH-getUser` | — | `backend/app/core/auth.py:40`; `infrastructure/supabase/functions/group-moments/index.ts:83` 외 2건 |
| edge `POST /functions/v1/content-ingest` | `EDGE-content-ingest` | — | `infrastructure/supabase/functions/content-ingest/index.ts:26` |
| edge `POST /functions/v1/group-moments?action=cleanup` | `EDGE-group-moments--cleanup` | — | `infrastructure/supabase/functions/group-moments/index.ts:50` |
| edge `POST /functions/v1/memory-photos?action=cleanup` | `EDGE-memory-photos--cleanup` | — | `infrastructure/supabase/functions/memory-photos/index.ts:27`; `infrastructure/supabase/functions/memory-photos/jpeg.ts:3` |
| edge `POST /functions/v1/memory-photos?action=list` | `EDGE-memory-photos--list` | — | `infrastructure/supabase/functions/memory-photos/index.ts:27`; `infrastructure/supabase/functions/memory-photos/jpeg.ts:3` |
| edge `POST /functions/v1/pilot-payments/webhook` | `EDGE-pilot-payments--webhook` | — | `infrastructure/supabase/functions/pilot-payments/index.ts:43`; `infrastructure/supabase/functions/pilot-payments/portone.ts:71` 외 1건 |
| edge `POST /functions/v1/pilot-payments/worker` | `EDGE-pilot-payments--worker` | — | `infrastructure/supabase/functions/pilot-payments/index.ts:43`; `infrastructure/supabase/functions/pilot-payments/portone.ts:71` 외 1건 |
| edge `POST /functions/v1/pilot-verification?action=photo-cleanup` | `EDGE-pilot-verification--photo-cleanup` | — | `infrastructure/supabase/functions/pilot-verification/identity.ts:27`; `infrastructure/supabase/functions/pilot-verification/index.ts:43` |
| edge `POST /functions/v1/push-dispatch` | `EDGE-push-dispatch` | — | `infrastructure/supabase/functions/_shared/push-worker.ts:113`; `infrastructure/supabase/functions/push-dispatch/index.ts:5` 외 1건 |
| edge `POST /functions/v1/verification-webhook/face` | `EDGE-verification-webhook--face` | — | `infrastructure/supabase/functions/_shared/webhook.ts:4`; `infrastructure/supabase/functions/verification-webhook/index.ts:6` |
| edge `POST /functions/v1/verification-webhook/identity` | `EDGE-verification-webhook--identity` | — | `infrastructure/supabase/functions/_shared/webhook.ts:4`; `infrastructure/supabase/functions/verification-webhook/index.ts:6` |
| http `GET /api/v1/ai/status` | `FASTAPI-GET-/api/v1/ai/status` | — | `backend/app/api/routes.py:38` |
| http `GET /health` | `FASTAPI-GET-/health` | — | `backend/app/api/routes.py:27` |
| http `POST /api/v1/ai/chat` | `FASTAPI-POST-/api/v1/ai/chat` | — | `backend/app/api/routes.py:82`; `backend/app/llm/service.py:26` |
| rpc `claim_content_jobs` | `RPC-claim_content_jobs` | — | `infrastructure/supabase/migrations/202612020013_experience_operations.sql:178` |
| rpc `claim_kakao_routes` | `RPC-claim_kakao_routes` | — | `infrastructure/supabase/migrations/202612050028_invitation_refresh.sql:132` |
| rpc `claim_push` | `RPC-claim_push` | — | `infrastructure/supabase/migrations/202612170170_v173_push_delivery.sql:260` |
| rpc `claim_routes` | `RPC-claim_routes` | — | `infrastructure/supabase/migrations/202612020009_discovery_runtime.sql:168` |
| rpc `finish_content_job` | `RPC-finish_content_job` | — | `infrastructure/supabase/migrations/202612020013_experience_operations.sql:201` |
| rpc `finish_memory_photo_cleanup` | `RPC-finish_memory_photo_cleanup` | — | `infrastructure/supabase/migrations/202612020015_memory_photos.sql:77` |
| rpc `finish_push` | `RPC-finish_push` | — | `infrastructure/supabase/migrations/202612150144_v16_group_notifications.sql:252`; `infrastructure/supabase/migrations/202612150144_v16_group_notifications.sql:256` |
| rpc `group_recruitment_before_pilot` | `RPC-group_recruitment_before_pilot--consent`, `RPC-group_recruitment_before_pilot--detail`, `RPC-group_recruitment_before_pilot--manage`, `RPC-group_recruitment_before_pilot--mine`, `RPC-group_recruitment_before_pilot--refresh`, `RPC-group_recruitment_before_pilot--review`, `RPC-group_recruitment_before_pilot--settings`, `RPC-group_recruitment_before_pilot--summary`, `RPC-group_recruitment_before_pilot--withdraw` | — | `infrastructure/supabase/migrations/202612160153_v171_remove_retired_product_bodies.sql:537` |
| rpc `guard_v16_group_push` | `RPC-guard_v16_group_push` | — | `infrastructure/supabase/migrations/202612150144_v16_group_notifications.sql:240` |
| rpc `kakao_route_current` | `RPC-kakao_route_current` | — | `infrastructure/supabase/migrations/202612040022_transit_worker.sql:100` |
| rpc `manage_memory_photo` | `RPC-manage_memory_photo` | — | `infrastructure/supabase/migrations/202612160155_v171_memory_photo_management_only.sql:9` |
| rpc `pending_memory_photo_cleanup` | `RPC-pending_memory_photo_cleanup` | — | `infrastructure/supabase/migrations/202612020015_memory_photos.sql:69` |
| rpc `pilot_apple_event` | `RPC-pilot_apple_event` | — | `infrastructure/supabase/migrations/202612100096_v12_pilot_operations.sql:217` |
| rpc `pilot_face_preview_for` | `RPC-pilot_face_preview_for` | — | `infrastructure/supabase/migrations/202612100098_v121_release_permissions.sql:111` |
| rpc `pilot_identity` | `RPC-pilot_identity` | — | `infrastructure/supabase/migrations/202612100095_v12_verification.sql:33` |
| rpc `pilot_payment_begin` | `RPC-pilot_payment_begin` | — | `infrastructure/supabase/migrations/202612100093_pilot_payment_ledger.sql:124` |
| rpc `pilot_payment_cancel_ready` | `RPC-pilot_payment_cancel_ready` | — | `infrastructure/supabase/migrations/202612100099_v121_payment_integrity.sql:113` |
| rpc `pilot_payment_claim` | `RPC-pilot_payment_claim` | — | `infrastructure/supabase/migrations/202612100099_v121_payment_integrity.sql:100` |
| rpc `pilot_payment_finish` | `RPC-pilot_payment_finish` | — | `infrastructure/supabase/migrations/202612100099_v121_payment_integrity.sql:126` |
| rpc `pilot_payment_lookup` | `RPC-pilot_payment_lookup` | — | `infrastructure/supabase/migrations/202612100099_v121_payment_integrity.sql:9` |
| rpc `pilot_payment_observe` | `RPC-pilot_payment_observe` | — | `infrastructure/supabase/migrations/202612100099_v121_payment_integrity.sql:25` |
| rpc `pilot_photo_retention` | `RPC-pilot_photo_retention` | — | `infrastructure/supabase/migrations/202612170164_v173_photo_retention.sql:16` |
| rpc `pilot_profile_photo` | `RPC-pilot_profile_photo` | — | `infrastructure/supabase/migrations/202612100095_v12_verification.sql:167` |
| rpc `push_authorize_deliveries` | `RPC-push_authorize_deliveries` | — | `infrastructure/supabase/migrations/202612170173_v173_push_delivery_authorization.sql:263` |
| rpc `push_claim_receipts` | `RPC-push_claim_receipts` | — | `infrastructure/supabase/migrations/202612170173_v173_push_delivery_authorization.sql:62` |
| rpc `push_claim_retries` | `RPC-push_claim_retries` | — | `infrastructure/supabase/migrations/202612170173_v173_push_delivery_authorization.sql:106` |
| rpc `push_delivery_metrics` | `RPC-push_delivery_metrics` | — | `infrastructure/supabase/migrations/202612170170_v173_push_delivery.sql:232` |
| rpc `push_materialize_deliveries` | `RPC-push_materialize_deliveries` | — | `infrastructure/supabase/migrations/202612170173_v173_push_delivery_authorization.sql:8` |
| rpc `push_record_receipts` | `RPC-push_record_receipts` | — | `infrastructure/supabase/migrations/202612170173_v173_push_delivery_authorization.sql:83` |
| rpc `push_record_tickets` | `RPC-push_record_tickets` | — | `infrastructure/supabase/migrations/202612170173_v173_push_delivery_authorization.sql:39` |
| rpc `record_face` | `RPC-record_face` | — | `infrastructure/supabase/migrations/202612100095_v12_verification.sql:126` |
| rpc `record_face_before_pilot` | `RPC-record_face_before_pilot` | — | `infrastructure/supabase/migrations/202612020002_identity_discovery.sql:109` |
| rpc `record_identity` | `RPC-record_identity` | — | `infrastructure/supabase/migrations/202612100095_v12_verification.sql:116` |
| rpc `record_identity_before_pilot` | `RPC-record_identity_before_pilot` | — | `infrastructure/supabase/migrations/202612020002_identity_discovery.sql:94` |
| rpc `socialing_photo` | `RPC-socialing_photo` | — | `infrastructure/supabase/migrations/202612160150_v17_photo_transition.sql:10` |
| rpc `store_kakao_route` | `RPC-store_kakao_route` | — | `infrastructure/supabase/migrations/202612040022_transit_worker.sql:109` |
| rpc `v15_album_photo` | `RPC-v15_album_photo` | — | `infrastructure/supabase/migrations/202612160147_v17_legacy_shares_read_only.sql:51` |
| rpc `v16_moment_media` | `RPC-v16_moment_media` | — | `infrastructure/supabase/migrations/202612150141_v16_group_moments.sql:129` |
| rpc `v5_product_metrics` | `RPC-v5_product_metrics` | — | `infrastructure/supabase/migrations/202612130126_retire_discovery_exposures.sql:70` |
| rpc `v7_market_metrics` | `RPC-v7_market_metrics` | — | `infrastructure/supabase/migrations/202612070045_v7_market.sql:296` |
| storage `Supabase Storage bucket 'group-memories' (private)` | `STORAGE-group-memories` | — | `infrastructure/supabase/functions/memory-photos/index.ts:39`; `infrastructure/supabase/migrations/202612020015_memory_photos.sql:2` |
| storage `Supabase Storage bucket 'group-moments' (private)` | `STORAGE-group-moments` | — | `infrastructure/supabase/functions/group-moments/index.ts:58`; `infrastructure/supabase/migrations/202612150141_v16_group_moments.sql:2` |

- 후속 Task 제안: Phase 2B: 내부 계약으로 명시하거나 Baseline 제외 판정

## UNKNOWN

정적 추출로 확정 불가. 클라이언트 가정을 서버 사실로 대체하지 않음.

### request-required (215건)

서버가 읽는 필드의 필수/nullable 근거가 없어 UNKNOWN.

| contract_id | 심각도 | 필드 | 클라이언트/목표 근거 | 서버 근거 |
|---|---|---|---|---|
| `RPC-activity_connections--accept` | P2 | `context`, `peer`, `scope`, `text` | `frontend/src/features/activity-connections/Conversations.tsx:71` | `infrastructure/supabase/migrations/202612110103_v122_social_workflow.sql:159`; `infrastructure/supabase/migrations/202612110106_expired_group_requests.sql:21` 외 2건 |
| `RPC-activity_connections--block` | P2 | `context`, `peer`, `scope`, `text` | `frontend/src/features/activity-connections/ConversationCards.tsx:23`; `frontend/src/features/activity-connections/Conversations.tsx:82` | `infrastructure/supabase/migrations/202612110103_v122_social_workflow.sql:159`; `infrastructure/supabase/migrations/202612110106_expired_group_requests.sql:21` 외 2건 |
| `RPC-activity_connections--block_post` | P2 | `context`, `peer`, `scope`, `text` | `frontend/src/features/activity-connections/ConversationCards.tsx:61` | `infrastructure/supabase/migrations/202612110103_v122_social_workflow.sql:159`; `infrastructure/supabase/migrations/202612110106_expired_group_requests.sql:21` 외 2건 |
| `RPC-activity_connections--board` | P2 | `id`, `maxAge`, `minAge`, `peer`, `text` | `frontend/src/features/activity-connections/api.ts:115` | `infrastructure/supabase/migrations/202612110103_v122_social_workflow.sql:159`; `infrastructure/supabase/migrations/202612110106_expired_group_requests.sql:21` 외 2건 |
| `RPC-activity_connections--conversation` | P2 | `id`, `peer`, `text` | `frontend/src/features/activity-connections/api.ts:144` | `infrastructure/supabase/migrations/202612110103_v122_social_workflow.sql:159`; `infrastructure/supabase/migrations/202612110106_expired_group_requests.sql:21` 외 2건 |
| `RPC-activity_connections--decline` | P2 | `context`, `peer`, `scope`, `text` | `frontend/src/features/activity-connections/Conversations.tsx:73` | `infrastructure/supabase/migrations/202612110103_v122_social_workflow.sql:159`; `infrastructure/supabase/migrations/202612110106_expired_group_requests.sql:21` 외 2건 |
| `RPC-activity_connections--inbox` | P2 | `context`, `id`, `scope` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:72`; `infrastructure/supabase/migrations/202612130119_socialing_program_board.sql:13` 외 2건 |
| `RPC-activity_connections--introduce` | P2 | `id` | `frontend/src/features/activity-connections/InterestMessageComposer.tsx:46` | `infrastructure/supabase/migrations/202612110103_v122_social_workflow.sql:159`; `infrastructure/supabase/migrations/202612110106_expired_group_requests.sql:21` 외 2건 |
| `RPC-activity_connections--matched_friends` | P2 | `context`, `id`, `scope` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612110106_expired_group_requests.sql:21`; `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:72` 외 2건 |
| `RPC-activity_connections--post` | P2 | `context`, `id`, `peer`, `scope` | `frontend/src/features/activity-connections/Conversations.tsx:191` | `infrastructure/supabase/migrations/202612110103_v122_social_workflow.sql:159`; `infrastructure/supabase/migrations/202612110106_expired_group_requests.sql:21` 외 2건 |
| `RPC-activity_connections--private_chats` | P2 | `context`, `id`, `scope` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612110106_expired_group_requests.sql:21`; `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:72` 외 2건 |
| `RPC-activity_connections--program_notices` | P2 | `context`, `id`, `scope` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612110106_expired_group_requests.sql:21`; `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:72` 외 2건 |
| `RPC-activity_connections--report_evidence` | P2 | `context`, `peer`, `scope`, `text` | `frontend/src/features/activity-connections/api.ts:152` | `infrastructure/supabase/migrations/202612110103_v122_social_workflow.sql:159`; `infrastructure/supabase/migrations/202612110106_expired_group_requests.sql:21` 외 2건 |
| `RPC-activity_connections--report_introduction` | P2 | `context`, `peer`, `scope` | `frontend/src/features/activity-connections/Conversations.tsx:85` | `infrastructure/supabase/migrations/202612110103_v122_social_workflow.sql:159`; `infrastructure/supabase/migrations/202612110106_expired_group_requests.sql:21` 외 2건 |
| `RPC-activity_connections--report_post` | P2 | `context`, `peer`, `scope` | `frontend/src/features/activity-connections/ConversationCards.tsx:65`; `frontend/src/features/activity-connections/ConversationCards.tsx:68` | `infrastructure/supabase/migrations/202612110103_v122_social_workflow.sql:159`; `infrastructure/supabase/migrations/202612110106_expired_group_requests.sql:21` 외 2건 |
| `RPC-activity_connections--save` | P2 | `context`, `id`, `peer`, `scope`, `text` | `frontend/src/features/activity-connections/ParticipantCandidates.tsx:45` | `infrastructure/supabase/migrations/202612110103_v122_social_workflow.sql:159`; `infrastructure/supabase/migrations/202612110106_expired_group_requests.sql:21` 외 2건 |
| `RPC-activity_connections--set_settings` | P2 | `context`, `id`, `peer`, `scope`, `text` | `frontend/src/features/activity-connections/Conversations.tsx:154` | `infrastructure/supabase/migrations/202612110103_v122_social_workflow.sql:159`; `infrastructure/supabase/migrations/202612110106_expired_group_requests.sql:21` 외 2건 |
| `RPC-activity_connections--settings` | P2 | `context`, `id`, `peer`, `scope`, `text` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612110103_v122_social_workflow.sql:159`; `infrastructure/supabase/migrations/202612110106_expired_group_requests.sql:21` 외 2건 |
| `RPC-activity_connections--withdraw` | P2 | `context`, `peer`, `scope`, `text` | `frontend/src/features/activity-connections/ConversationCards.tsx:23`; `frontend/src/features/activity-connections/Conversations.tsx:76` | `infrastructure/supabase/migrations/202612110103_v122_social_workflow.sql:159`; `infrastructure/supabase/migrations/202612110106_expired_group_requests.sql:21` 외 2건 |
| `RPC-app_command--accept_invite` | P2 | `id`, `reason` | `frontend/src/features/groups/InviteCard.tsx:35` | `infrastructure/supabase/migrations/202612050036_group_recruitment.sql:611`; `infrastructure/supabase/migrations/202612050036_group_recruitment.sql:617` 외 2건 |
| `RPC-app_command--block` | P2 | `id`, `reason` | `frontend/src/app/profile/[id].tsx:27`; `frontend/src/features/friend-groups/BlockMember.tsx:13` 외 2건 | `infrastructure/supabase/migrations/202612050038_notification_read.sql:13`; `infrastructure/supabase/migrations/202612110107_v123_group_conversation.sql:332` 외 2건 |
| `RPC-app_command--cancel_attendance` | P2 | `candidateId`, `candidates`, `groupId`, `id`, `reason` | `frontend/src/features/meetings/MeetingDetail.tsx:27` | `infrastructure/supabase/migrations/202612020007_meeting_workflow.sql:16`; `infrastructure/supabase/migrations/202612020010_experience_catalog.sql:38` 외 2건 |
| `RPC-app_command--cancel_meeting` | P2 | `candidateId`, `candidates`, `groupId`, `id`, `reason` | `frontend/src/features/meetings/MeetingDetail.tsx:27` | `infrastructure/supabase/migrations/202612020007_meeting_workflow.sql:16`; `infrastructure/supabase/migrations/202612020010_experience_catalog.sql:38` 외 2건 |
| `RPC-app_command--checkin` | P2 | `candidateId`, `candidates`, `groupId`, `id`, `lat`, `lon`, `reason` | `frontend/src/features/checkin/Checkin.tsx:36` | `infrastructure/supabase/migrations/202612020007_meeting_workflow.sql:103`; `infrastructure/supabase/migrations/202612050038_notification_read.sql:13` 외 2건 |
| `RPC-app_command--checkin_challenge` | P2 | `accuracy`, `id`, `lat`, `lon`, `nonce`, `reason` | `frontend/src/features/meetings/api.ts:60` | `infrastructure/supabase/migrations/202612050038_notification_read.sql:13`; `infrastructure/supabase/migrations/202612110107_v123_group_conversation.sql:332` 외 2건 |
| `RPC-app_command--clock` | P2 | `id`, `minutes`, `reason` | `frontend/src/features/meetings/MeetingDetail.tsx:27` | `infrastructure/supabase/migrations/202612050038_notification_read.sql:13`; `infrastructure/supabase/migrations/202612110107_v123_group_conversation.sql:332` 외 2건 |
| `RPC-app_command--consent_and_pay` | P2 | `candidateId`, `candidates`, `groupId`, `id`, `reason` | `frontend/src/features/deposits/Payment.tsx:32` | `infrastructure/supabase/migrations/202612020010_experience_catalog.sql:47`; `infrastructure/supabase/migrations/202612020010_experience_catalog.sql:52` 외 2건 |
| `RPC-app_command--decline_invite` | P2 | `id`, `reason` | `frontend/src/features/groups/InviteCard.tsx:84` | `infrastructure/supabase/migrations/202612050036_group_recruitment.sql:617`; `infrastructure/supabase/migrations/202612050038_notification_read.sql:13` 외 2건 |
| `RPC-app_command--delete_request` | P2 | `id` | `frontend/src/features/social-profile/SettingsScreen.tsx:96` | `infrastructure/supabase/migrations/202612050038_notification_read.sql:13`; `infrastructure/supabase/migrations/202612110107_v123_group_conversation.sql:332` 외 2건 |
| `RPC-app_command--dispute` | P2 | `candidateId`, `candidates`, `groupId`, `id` | `frontend/src/app/dispute.tsx:17` | `infrastructure/supabase/migrations/202612020007_meeting_workflow.sql:16`; `infrastructure/supabase/migrations/202612020010_experience_catalog.sql:38` 외 2건 |
| `RPC-app_command--invitation_consent` | P2 | `id`, `reason` | `frontend/src/features/social-profile/SettingsScreen.tsx:56` | `infrastructure/supabase/migrations/202612050038_notification_read.sql:13`; `infrastructure/supabase/migrations/202612110107_v123_group_conversation.sql:332` 외 2건 |
| `RPC-app_command--invite` | P2 | `id`, `reason` | `frontend/src/features/groups/ChatGroupSettings.tsx:123` | `infrastructure/supabase/migrations/202612050036_group_recruitment.sql:617`; `infrastructure/supabase/migrations/202612050038_notification_read.sql:13` 외 2건 |
| `RPC-app_command--leave_group` | P2 | `id`, `reason` | `frontend/src/features/friend-groups/IntroSafety.tsx:34`; `frontend/src/features/friend-groups/group-home-sections.tsx:163` 외 1건 | `infrastructure/supabase/migrations/202612050036_group_recruitment.sql:617`; `infrastructure/supabase/migrations/202612050038_notification_read.sql:13` 외 2건 |
| `RPC-app_command--mock_checkin` | P2 | `id`, `reason` | `frontend/src/features/checkin/Checkin.tsx:60` | `infrastructure/supabase/migrations/202612050038_notification_read.sql:13`; `infrastructure/supabase/migrations/202612110107_v123_group_conversation.sql:332` 외 2건 |
| `RPC-app_command--mock_face` | P2 | `id`, `reason` | `frontend/src/features/social-profile/ProfileForms.tsx:104` | `infrastructure/supabase/migrations/202612050038_notification_read.sql:13`; `infrastructure/supabase/migrations/202612110107_v123_group_conversation.sql:332` 외 2건 |
| `RPC-app_command--mock_identity` | P2 | `id`, `reason` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612050038_notification_read.sql:13`; `infrastructure/supabase/migrations/202612110107_v123_group_conversation.sql:332` 외 2건 |
| `RPC-app_command--notifications_settings` | P2 | `id`, `reason` | `frontend/src/features/social-profile/PushSettings.tsx:41` | `infrastructure/supabase/migrations/202612050038_notification_read.sql:13`; `infrastructure/supabase/migrations/202612110107_v123_group_conversation.sql:332` 외 2건 |
| `RPC-app_command--read_notification` | P2 | `reason` | `frontend/src/features/notifications/NotificationsScreen.tsx:56` | `infrastructure/supabase/migrations/202612110107_v123_group_conversation.sql:332`; `infrastructure/supabase/migrations/202612160159_v172_remove_signup_attribution_collection.sql:24` 외 2건 |
| `RPC-app_command--report` | P2 | `id` | `frontend/src/app/report.tsx:27` | `infrastructure/supabase/migrations/202612050038_notification_read.sql:13`; `infrastructure/supabase/migrations/202612110107_v123_group_conversation.sql:332` 외 2건 |
| `RPC-app_command--review_dispute` | P2 | `reason` | `frontend/src/app/moderation.tsx:15` | `infrastructure/supabase/migrations/202612050038_notification_read.sql:13`; `infrastructure/supabase/migrations/202612110107_v123_group_conversation.sql:332` 외 2건 |
| `RPC-app_command--review_no_show` | P2 | `reason` | `frontend/src/app/moderation.tsx:15` | `infrastructure/supabase/migrations/202612050038_notification_read.sql:13`; `infrastructure/supabase/migrations/202612110107_v123_group_conversation.sql:332` 외 2건 |
| `RPC-app_command--review_report` | P2 | `reason` | `frontend/src/app/moderation.tsx:15` | `infrastructure/supabase/migrations/202612050038_notification_read.sql:13`; `infrastructure/supabase/migrations/202612110107_v123_group_conversation.sql:332` 외 2건 |
| `RPC-app_command--save_profile` | P2 | `bio`, `id`, `interests`, `lat`, `lon`, `nickname`, `reason`, `region` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612050038_notification_read.sql:13`; `infrastructure/supabase/migrations/202612110107_v123_group_conversation.sql:332` 외 2건 |
| `RPC-app_command--select_candidate` | P2 | `candidates`, `groupId`, `id`, `reason` | `frontend/src/features/meetings/MeetingDetail.tsx:86` | `infrastructure/supabase/migrations/202612020007_meeting_workflow.sql:16`; `infrastructure/supabase/migrations/202612020010_experience_catalog.sql:38` 외 2건 |
| `RPC-app_command--send_message` | P2 | `id`, `reason` | `frontend/src/features/chat/GroupDetail.tsx:169` | `infrastructure/supabase/migrations/202612050036_group_recruitment.sql:617`; `infrastructure/supabase/migrations/202612050038_notification_read.sql:13` 외 2건 |
| `RPC-app_command--set_location` | P2 | `id`, `keepCurrentPosition`, `lat`, `lon`, `reason`, `region` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612050038_notification_read.sql:13`; `infrastructure/supabase/migrations/202612110107_v123_group_conversation.sql:332` 외 2건 |
| `RPC-app_command--terms` | P2 | `id`, `reason` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612050038_notification_read.sql:13`; `infrastructure/supabase/migrations/202612110107_v123_group_conversation.sql:332` 외 2건 |
| `RPC-app_command--unblock` | P2 | `id`, `reason` | `frontend/src/features/social-profile/SettingsScreen.tsx:84` | `infrastructure/supabase/migrations/202612050038_notification_read.sql:13`; `infrastructure/supabase/migrations/202612110107_v123_group_conversation.sql:332` 외 2건 |
| `RPC-app_command--vote` | P2 | `candidates`, `groupId`, `id`, `reason` | `frontend/src/features/meetings/MeetingDetail.tsx:82` | `infrastructure/supabase/migrations/202612020007_meeting_workflow.sql:16`; `infrastructure/supabase/migrations/202612020010_experience_catalog.sql:38` 외 2건 |
| `RPC-app_query--blocks` | P2 | `id` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612050028_invitation_refresh.sql:77`; `infrastructure/supabase/migrations/202612050033_intent_discovery.sql:166` 외 2건 |
| `RPC-app_query--deposits` | P2 | `id` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612050028_invitation_refresh.sql:77`; `infrastructure/supabase/migrations/202612050033_intent_discovery.sql:166` 외 2건 |
| `RPC-app_query--group_candidates` | P2 | `tag` | `frontend/src/features/groups/ChatGroupSettings.tsx:81` | `infrastructure/supabase/migrations/202612050028_invitation_refresh.sql:77`; `infrastructure/supabase/migrations/202612050033_intent_discovery.sql:166` 외 2건 |
| `RPC-app_query--groups` | P2 | `id` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612050028_invitation_refresh.sql:77`; `infrastructure/supabase/migrations/202612050033_intent_discovery.sql:166` 외 2건 |
| `RPC-app_query--invites` | P2 | `id` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612050028_invitation_refresh.sql:77`; `infrastructure/supabase/migrations/202612050033_intent_discovery.sql:166` 외 2건 |
| `RPC-app_query--meetings` | P2 | `id` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612050028_invitation_refresh.sql:77`; `infrastructure/supabase/migrations/202612050033_intent_discovery.sql:166` 외 2건 |
| `RPC-app_query--moderation` | P2 | `id` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612050028_invitation_refresh.sql:100`; `infrastructure/supabase/migrations/202612050028_invitation_refresh.sql:77` 외 2건 |
| `RPC-app_query--notifications` | P2 | `id` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612050028_invitation_refresh.sql:77`; `infrastructure/supabase/migrations/202612050033_intent_discovery.sql:166` 외 2건 |
| `RPC-app_query--self` | P2 | `id` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612050028_invitation_refresh.sql:77`; `infrastructure/supabase/migrations/202612050033_intent_discovery.sql:166` 외 2건 |
| `RPC-content_operation--queue` | P2 | `status` | `frontend/src/features/content-operations/ContentDesk.tsx:27` | `infrastructure/supabase/migrations/202612020013_experience_operations.sql:37` |
| `RPC-content_operation_write--draft` | P2 | `activity.address`, `activity.alternative`, `activity.bookingUrl`, `activity.category`, `activity.endsAt`, `activity.firstMeetingTip`, `activity.hours`, `activity.image`, `activity.kind`, `activity.lat`, `activity.lon`, `activity.place`, `activity.region`, `activity.safety` 외 5개 | `frontend/src/features/content-operations/ContentDesk.tsx:124` | `infrastructure/supabase/migrations/202612020013_experience_operations.sql:83` |
| `RPC-discovery_preferences--set` | P2 | `maxTravelMinutes` | `frontend/src/features/discovery/api.ts:25` | `infrastructure/supabase/migrations/202612050025_discovery_privacy.sql:119` |
| `RPC-experience_catalog--flags` | P2 | `id` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:197`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:203` |
| `RPC-experience_catalog_write--interest` | P2 | `enabled` | `frontend/src/features/activities/ActivityDetail.tsx:36` | `infrastructure/supabase/migrations/202612050030_wishlist_visibility.sql:19`; `infrastructure/supabase/migrations/202612050030_wishlist_visibility.sql:5` |
| `RPC-experience_catalog_write--report` | P2 | `reason` | `frontend/src/features/activities/ActivityDetail.tsx:36` | `infrastructure/supabase/migrations/202612050030_wishlist_visibility.sql:19`; `infrastructure/supabase/migrations/202612050030_wishlist_visibility.sql:5` |
| `RPC-experience_catalog_write--unsave` | P2 | `reason` | `frontend/src/features/activities/ActivityDetail.tsx:36` | `infrastructure/supabase/migrations/202612050030_wishlist_visibility.sql:19`; `infrastructure/supabase/migrations/202612050030_wishlist_visibility.sql:5` |
| `RPC-experience_command--accept` | P2 | `format`, `mode`, `partner`, `peer`, `user` | `frontend/src/features/experience-programs/ProgramDetail.tsx:52` | `infrastructure/supabase/migrations/202612090078_activity_planning.sql:192`; `infrastructure/supabase/migrations/202612090078_activity_planning.sql:210` 외 1건 |
| `RPC-experience_command--after_choice` | P2 | `format`, `mode`, `partner`, `user`, `version` | `frontend/src/features/experience-programs/PostExperience.tsx:67` | `infrastructure/supabase/migrations/202612090078_activity_planning.sql:192`; `infrastructure/supabase/migrations/202612090078_activity_planning.sql:210` 외 1건 |
| `RPC-experience_command--apply` | P2 | `format`, `mode`, `partner`, `peer`, `user` | `frontend/src/features/experience-programs/ProgramDetail.tsx:52` | `infrastructure/supabase/migrations/202612090078_activity_planning.sql:192`; `infrastructure/supabase/migrations/202612090078_activity_planning.sql:210` 외 1건 |
| `RPC-experience_command--feedback` | P2 | `format`, `mode`, `partner`, `peer`, `user`, `version` | `frontend/src/features/experience-programs/PostExperience.tsx:99` | `infrastructure/supabase/migrations/202612090078_activity_planning.sql:192`; `infrastructure/supabase/migrations/202612090078_activity_planning.sql:210` 외 1건 |
| `RPC-experience_command--ops_announce` | P2 | `announcement`, `format`, `mode`, `partner`, `peer`, `user` | `frontend/src/features/experience-programs/ProgramOperations.tsx:62` | `infrastructure/supabase/migrations/202612090078_activity_planning.sql:192`; `infrastructure/supabase/migrations/202612090078_activity_planning.sql:210` 외 1건 |
| `RPC-experience_command--ops_complete` | P2 | `format`, `mode`, `partner`, `peer`, `user` | `frontend/src/features/experience-programs/ProgramOperations.tsx:62` | `infrastructure/supabase/migrations/202612090078_activity_planning.sql:192`; `infrastructure/supabase/migrations/202612090078_activity_planning.sql:210` 외 1건 |
| `RPC-experience_command--ops_create` | P2 | `admission`, `description`, `difficulty`, `format`, `host`, `id`, `instructor`, `mode`, `partner`, `peer`, `policy`, `region`, `requirements`, `safety` 외 5개 | `frontend/src/features/experience-programs/ProgramEditor.tsx:58` | `infrastructure/supabase/migrations/202612090078_activity_planning.sql:192`; `infrastructure/supabase/migrations/202612090078_activity_planning.sql:206` 외 2건 |
| `RPC-experience_command--ops_offer` | P2 | `format`, `mode`, `partner`, `peer`, `user`, `users` | `frontend/src/features/experience-programs/ProgramOperations.tsx:62` | `infrastructure/supabase/migrations/202612090078_activity_planning.sql:192`; `infrastructure/supabase/migrations/202612090078_activity_planning.sql:210` 외 1건 |
| `RPC-experience_command--ops_publish` | P2 | `format`, `mode`, `partner`, `peer`, `user` | `frontend/src/features/experience-programs/ProgramOperations.tsx:62` | `infrastructure/supabase/migrations/202612090078_activity_planning.sql:192`; `infrastructure/supabase/migrations/202612090078_activity_planning.sql:210` 외 1건 |
| `RPC-experience_command--ops_session` | P2 | `format`, `mode`, `partner`, `peer`, `user` | `frontend/src/features/experience-programs/ProgramScheduleEditor.tsx:22` | `infrastructure/supabase/migrations/202612090078_activity_planning.sql:192`; `infrastructure/supabase/migrations/202612090078_activity_planning.sql:210` 외 1건 |
| `RPC-experience_command--ops_update` | P2 | `description`, `difficulty`, `format`, `host`, `id`, `instructor`, `mode`, `partner`, `peer`, `policy`, `region`, `requirements`, `safety`, `title` 외 3개 | `frontend/src/features/experience-programs/ProgramEditor.tsx:58` | `infrastructure/supabase/migrations/202612090078_activity_planning.sql:192`; `infrastructure/supabase/migrations/202612090078_activity_planning.sql:206` 외 2건 |
| `RPC-experience_command--preference` | P2 | `format`, `partner`, `user`, `version` | `frontend/src/features/experience-programs/PostExperience.tsx:86` | `infrastructure/supabase/migrations/202612090078_activity_planning.sql:192`; `infrastructure/supabase/migrations/202612090078_activity_planning.sql:210` 외 1건 |
| `RPC-experience_command--self_attendance` | P2 | `format`, `mode`, `partner`, `peer`, `user`, `version` | `frontend/src/features/experience-programs/ProgramDetail.tsx:199`; `frontend/src/features/experience-programs/ProgramDetailSections.tsx:95` | `infrastructure/supabase/migrations/202612090078_activity_planning.sql:192`; `infrastructure/supabase/migrations/202612090078_activity_planning.sql:210` 외 1건 |
| `RPC-experience_command--skip_preference` | P2 | `format`, `mode`, `partner`, `peer`, `user`, `version` | `frontend/src/features/experience-programs/PostExperience.tsx:89` | `infrastructure/supabase/migrations/202612090078_activity_planning.sql:192`; `infrastructure/supabase/migrations/202612090078_activity_planning.sql:210` 외 1건 |
| `RPC-experience_connections--report_session` | P2 | `block`, `protect`, `text` | `frontend/src/features/experience-programs/ExperienceConnections.tsx:55` | `infrastructure/supabase/migrations/202612090069_live_attendee_recall_and_reporting.sql:135`; `infrastructure/supabase/migrations/202612090069_live_attendee_recall_and_reporting.sql:87` |
| `RPC-experience_connections--review` | P2 | `exchange`, `fun`, `host`, `repeat`, `welcome` | `frontend/src/features/experience-programs/ExperienceConnections.tsx:163` | `infrastructure/supabase/migrations/202612090069_live_attendee_recall_and_reporting.sql:87` |
| `RPC-experience_follow--mine` | P2 | `id` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612090073_saved_experiences.sql:16` |
| `RPC-experience_follow--repeat` | P2 | `admission`, `description`, `difficulty`, `format`, `host`, `id`, `instructor`, `mode`, `partner`, `peer`, `policy`, `region`, `requirements`, `safety` 외 5개 | `frontend/src/features/experience-programs/ProgramEditor.tsx:58` | `infrastructure/supabase/migrations/202612090073_saved_experiences.sql:16`; `infrastructure/supabase/migrations/202612090073_saved_experiences.sql:54` 외 2건 |
| `RPC-experience_partner--apply` | P2 | `status` | `frontend/src/features/experience-programs/Partners.tsx:58` | `infrastructure/supabase/migrations/202612080052_experience_partners.sql:88` |
| `RPC-experience_partner--list` | P2 | `id`, `status` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612080052_experience_partners.sql:88` |
| `RPC-experience_partner--member` | P2 | `status` | `frontend/src/features/experience-programs/Partners.tsx:156`; `frontend/src/features/experience-programs/Partners.tsx:163` | `infrastructure/supabase/migrations/202612080052_experience_partners.sql:88` |
| `RPC-experience_partner--profile` | P2 | `status` | `frontend/src/features/experience-programs/Partners.tsx:122` | `infrastructure/supabase/migrations/202612080052_experience_partners.sql:88` |
| `RPC-experience_partner--resubmit` | P2 | `status` | `frontend/src/features/experience-programs/Partners.tsx:58` | `infrastructure/supabase/migrations/202612080052_experience_partners.sql:88` |
| `RPC-experience_query--after` | P2 | `id` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612080052_experience_partners.sql:670` |
| `RPC-experience_query--catalog` | P2 | `id` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612080052_experience_partners.sql:670` |
| `RPC-experience_query--detail` | P2 | `id` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612080052_experience_partners.sql:670` |
| `RPC-experience_query--mine` | P2 | `id` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612080052_experience_partners.sql:670` |
| `RPC-experience_query--ops_detail` | P2 | `id` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612080052_experience_partners.sql:670` |
| `RPC-experience_query--ops_list` | P2 | `id` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612080052_experience_partners.sql:670` |
| `RPC-friend_activity--attend` | P2 | `option`, `twoPerson`, `venueId` | `frontend/src/features/friend-groups/ActivityCard.tsx:29` | `infrastructure/supabase/migrations/202612100090_friend_group_first_activity.sql:120`; `infrastructure/supabase/migrations/202612130118_socialing_activity_fee.sql:4` 외 1건 |
| `RPC-friend_activity--attest` | P2 | `option`, `peers`, `twoPerson`, `venueId` | `frontend/src/features/friend-groups/ActivityCard.tsx:29` | `infrastructure/supabase/migrations/202612100090_friend_group_first_activity.sql:120`; `infrastructure/supabase/migrations/202612130118_socialing_activity_fee.sql:4` 외 1건 |
| `RPC-friend_activity--cancel` | P2 | `option`, `twoPerson`, `venueId` | `frontend/src/features/friend-groups/ActivityCard.tsx:29` | `infrastructure/supabase/migrations/202612100090_friend_group_first_activity.sql:125`; `infrastructure/supabase/migrations/202612100090_friend_group_first_activity.sql:164` 외 2건 |
| `RPC-friend_activity--list` | P2 | `id`, `option`, `twoPerson`, `venueId` | `frontend/src/features/friend-groups/api.ts:103` | `infrastructure/supabase/migrations/202612130118_socialing_activity_fee.sql:4`; `infrastructure/supabase/migrations/202612130118_socialing_activity_fee.sql:86` |
| `RPC-friend_activity--propose` | P2 | `option`, `twoPerson`, `venueId` | `frontend/src/features/friend-groups/ActivityForm.tsx:38` | `infrastructure/supabase/migrations/202612100090_friend_group_first_activity.sql:120`; `infrastructure/supabase/migrations/202612130118_socialing_activity_fee.sql:4` 외 1건 |
| `RPC-friend_activity--suggest` | P2 | `option`, `twoPerson`, `venueId` | `frontend/src/features/friend-groups/api.ts:105` | `infrastructure/supabase/migrations/202612100090_friend_group_first_activity.sql:120`; `infrastructure/supabase/migrations/202612130118_socialing_activity_fee.sql:4` 외 1건 |
| `RPC-friend_activity--vote` | P2 | `choices`, `option`, `twoPerson`, `venueId` | `frontend/src/features/friend-groups/ActivityCard.tsx:29` | `infrastructure/supabase/migrations/202612100090_friend_group_first_activity.sql:125`; `infrastructure/supabase/migrations/202612100090_friend_group_first_activity.sql:164` 외 2건 |
| `RPC-friend_activity--withdraw` | P2 | `option`, `twoPerson`, `venueId` | `frontend/src/features/friend-groups/ActivityCard.tsx:29` | `infrastructure/supabase/migrations/202612100090_friend_group_first_activity.sql:125`; `infrastructure/supabase/migrations/202612100090_friend_group_first_activity.sql:164` 외 2건 |
| `RPC-friend_commitment--cancel` | P2 | `id`, `room` | `frontend/src/features/friend-groups/commitment-sections.tsx:164`; `frontend/src/features/friend-groups/commitment-sections.tsx:176` | `infrastructure/supabase/migrations/202612100089_friend_group_commitment.sql:392`; `infrastructure/supabase/migrations/202612100094_pilot_payment_activity.sql:164` 외 2건 |
| `RPC-friend_commitment--challenge` | P2 | `accuracy`, `lat`, `lon`, `measuredAt`, `nonce`, `room`, `version` | `frontend/src/features/friend-groups/commitment-api.ts:69` | `infrastructure/supabase/migrations/202612100089_friend_group_commitment.sql:344`; `infrastructure/supabase/migrations/202612100094_pilot_payment_activity.sql:164` 외 2건 |
| `RPC-friend_commitment--checkin` | P2 | `accuracy`, `id`, `lat`, `lon`, `measuredAt`, `room` | `frontend/src/features/friend-groups/commitment-api.ts:72`; `frontend/src/features/friend-groups/commitment-sections.tsx:125` | `infrastructure/supabase/migrations/202612100089_friend_group_commitment.sql:344`; `infrastructure/supabase/migrations/202612100094_pilot_payment_activity.sql:164` 외 2건 |
| `RPC-friend_commitment--deposit` | P2 | `id`, `room` | `frontend/src/features/friend-groups/commitment-sections.tsx:76` | `infrastructure/supabase/migrations/202612100094_pilot_payment_activity.sql:164`; `infrastructure/supabase/migrations/202612120110_socialing_matching.sql:305` 외 2건 |
| `RPC-friend_commitment--dispute` | P2 | `id`, `room` | `frontend/src/features/friend-groups/commitment-sections.tsx:145` | `infrastructure/supabase/migrations/202612100094_pilot_payment_activity.sql:164`; `infrastructure/supabase/migrations/202612100094_pilot_payment_activity.sql:225` 외 2건 |
| `RPC-friend_commitment--memory_status` | P2 | `note` | `frontend/src/features/friend-groups/GroupMemory.tsx:37`; `frontend/src/features/friend-groups/GroupMemory.tsx:53` 외 2건 | `infrastructure/supabase/migrations/202612150138_v15_relationship_milestones.sql:244`; `infrastructure/supabase/migrations/202612150138_v15_relationship_milestones.sql:248` |
| `RPC-friend_commitment--payment_queue` | P2 | `id`, `room`, `version` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612100094_pilot_payment_activity.sql:164`; `infrastructure/supabase/migrations/202612120110_socialing_matching.sql:305` 외 2건 |
| `RPC-friend_commitment--payment_reconcile` | P2 | `room`, `version` | `frontend/src/features/friend-groups/commitment-api.ts:141` | `infrastructure/supabase/migrations/202612100094_pilot_payment_activity.sql:164`; `infrastructure/supabase/migrations/202612120110_socialing_matching.sql:305` 외 2건 |
| `RPC-friend_commitment--review` | P2 | `evidence`, `person`, `room`, `version` | `frontend/src/features/friend-groups/commitment-api.ts:120` | `infrastructure/supabase/migrations/202612100094_pilot_payment_activity.sql:164`; `infrastructure/supabase/migrations/202612100094_pilot_payment_activity.sql:210` 외 2건 |
| `RPC-friend_commitment--review_queue` | P2 | `id`, `room`, `version` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612100094_pilot_payment_activity.sql:164`; `infrastructure/supabase/migrations/202612120110_socialing_matching.sql:305` 외 2건 |
| `RPC-friend_commitment--status` | P2 | `room`, `version` | `frontend/src/features/friend-groups/commitment-api.ts:54`; `frontend/src/features/friend-groups/commitment-api.ts:76` 외 1건 | `infrastructure/supabase/migrations/202612100094_pilot_payment_activity.sql:164`; `infrastructure/supabase/migrations/202612120110_socialing_matching.sql:305` 외 2건 |
| `RPC-friend_commitment--venues` | P2 | `id`, `version` | `frontend/src/features/friend-groups/commitment-api.ts:62` | `infrastructure/supabase/migrations/202612100094_pilot_payment_activity.sql:164`; `infrastructure/supabase/migrations/202612120110_socialing_matching.sql:305` 외 2건 |
| `RPC-friend_commitment--withdraw` | P2 | `id`, `room` | `frontend/src/features/friend-groups/commitment-sections.tsx:159` | `infrastructure/supabase/migrations/202612100089_friend_group_commitment.sql:392`; `infrastructure/supabase/migrations/202612100094_pilot_payment_activity.sql:164` 외 2건 |
| `RPC-friend_group_conversation--dismiss` | P2 | `room` | `frontend/src/features/friend-groups/GroupConversationPrompt.tsx:37` | `infrastructure/supabase/migrations/202612110107_v123_group_conversation.sql:147` |
| `RPC-friend_group_conversation--rotate` | P2 | `room` | `frontend/src/features/friend-groups/GroupConversationPrompt.tsx:35` | `infrastructure/supabase/migrations/202612110107_v123_group_conversation.sql:147` |
| `RPC-friend_points--interest` | P2 | `context`, `text` | `frontend/src/features/activity-connections/InterestMessageComposer.tsx:44`; `frontend/src/features/experience-programs/ExperienceConnections.tsx:132` | `infrastructure/supabase/migrations/202612110103_v122_social_workflow.sql:159`; `infrastructure/supabase/migrations/202612110106_expired_group_requests.sql:21` 외 2건 |
| `RPC-friend_points--program_cost` | P2 | `scope` | `frontend/src/features/friend-groups/api.ts:101` | `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:78`; `infrastructure/supabase/migrations/202612150138_v15_relationship_milestones.sql:256` 외 1건 |
| `RPC-friend_points--wallet` | P2 | `id`, `peer`, `scope` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:78`; `infrastructure/supabase/migrations/202612150138_v15_relationship_milestones.sql:256` 외 1건 |
| `RPC-friend_program--list` | P2 | `id` | `frontend/src/features/friend-groups/api.ts:108` | `infrastructure/supabase/migrations/202612100090_friend_group_first_activity.sql:187`; `infrastructure/supabase/migrations/202612100090_friend_group_first_activity.sql:199` |
| `RPC-friend_program--operations` | P2 | `room` | `frontend/src/features/friend-groups/api.ts:111` | `infrastructure/supabase/migrations/202612100090_friend_group_first_activity.sql:187`; `infrastructure/supabase/migrations/202612100090_friend_group_first_activity.sql:199` |
| `RPC-friend_program--recall_peers` | P2 | `room` | `frontend/src/features/friend-groups/api.ts:113` | `infrastructure/supabase/migrations/202612100090_friend_group_first_activity.sql:187`; `infrastructure/supabase/migrations/202612100090_friend_group_first_activity.sql:199` |
| `RPC-friend_program--recommend` | P2 | `id` | `frontend/src/features/friend-groups/api.ts:109` | `infrastructure/supabase/migrations/202612100090_friend_group_first_activity.sql:187`; `infrastructure/supabase/migrations/202612100090_friend_group_first_activity.sql:199` |
| `RPC-friend_program--rooms` | P2 | `room` | `frontend/src/features/friend-groups/api.ts:110` | `infrastructure/supabase/migrations/202612100090_friend_group_first_activity.sql:187`; `infrastructure/supabase/migrations/202612100090_friend_group_first_activity.sql:192` |
| `RPC-group_experience_read--availability` | P2 | `meetingId` | `frontend/src/features/experiences/Availability.tsx:10` | `infrastructure/supabase/migrations/202612020011_group_experiences.sql:128` |
| `RPC-group_experience_read--overview` | P2 | `meetingId` | `frontend/src/features/experiences/LegacyObligations.tsx:60` | `infrastructure/supabase/migrations/202612020011_group_experiences.sql:128` |
| `RPC-group_experience_read--planner` | P2 | `meetingId` | `frontend/src/features/experiences/LegacyObligations.tsx:22`; `frontend/src/features/experiences/api.ts:55` | `infrastructure/supabase/migrations/202612020011_group_experiences.sql:128` |
| `RPC-group_experience_read--preferences` | P2 | `meetingId` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612020011_group_experiences.sql:128` |
| `RPC-group_experience_read--quests` | P2 | `meetingId` | `frontend/src/features/experiences/LegacyObligations.tsx:21` | `infrastructure/supabase/migrations/202612020011_group_experiences.sql:128` |
| `RPC-group_experience_write--availability_clear` | P2 | `activityId` | `frontend/src/features/experiences/Availability.tsx:22` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:145`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:157` |
| `RPC-group_experience_write--followup` | P2 | `activityId` | `frontend/src/features/experiences/Followup.tsx:22` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:145`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:157` |
| `RPC-group_experience_write--memory_delete` | P2 | `activityId` | `frontend/src/features/experiences/LegacyObligations.tsx:89` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:145`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:157` |
| `RPC-group_experience_write--memory_save` | P2 | `activityId` | `frontend/src/features/experiences/LegacyObligations.tsx:77` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:145`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:157` |
| `RPC-group_experience_write--preferences` | P2 | `activityId`, `followups`, `groups`, `meetings`, `quests`, `saved_events`, `trends` | `frontend/src/features/experiences/Preferences.tsx:31` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:145`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:157` |
| `RPC-group_experience_write--quest_complete` | P2 | `activityId` | `frontend/src/features/experiences/LegacyObligations.tsx:43` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:145`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:157` |
| `RPC-group_moments--config` | P2 | `emoji`, `id` | `frontend/src/features/chat/moment-api.ts:19` | `infrastructure/supabase/migrations/202612160150_v17_photo_transition.sql:38`; `infrastructure/supabase/migrations/202612160150_v17_photo_transition.sql:42` |
| `RPC-group_moments--reactions` | P2 | `emoji` | `frontend/src/features/chat/moment-api.ts:35` | `infrastructure/supabase/migrations/202612160150_v17_photo_transition.sql:38`; `infrastructure/supabase/migrations/202612160150_v17_photo_transition.sql:42` |
| `RPC-group_moments--status` | P2 | `emoji` | `frontend/src/features/chat/moment-api.ts:30` | `infrastructure/supabase/migrations/202612160150_v17_photo_transition.sql:38`; `infrastructure/supabase/migrations/202612160150_v17_photo_transition.sql:42` |
| `RPC-group_preflight` | P2 | `groupId`, `invitees` | `frontend/src/features/groups/preflight.tsx:28` | `infrastructure/supabase/migrations/202612130124_retire_browsing_and_group_creation.sql:404`; `infrastructure/supabase/migrations/202612130124_retire_browsing_and_group_creation.sql:414` |
| `RPC-group_recruitment--consent` | P2 | `criteria`, `intentId` | `frontend/src/features/recruitment/contract.ts:33` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:73`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:88` |
| `RPC-group_recruitment--detail` | P2 | `criteria`, `intentId` | `frontend/src/features/recruitment/contract.ts:11` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:73`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:88` |
| `RPC-group_recruitment--manage` | P2 | `criteria`, `intentId` | `frontend/src/features/recruitment/contract.ts:11` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:73`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:88` |
| `RPC-group_recruitment--mine` | P2 | `criteria`, `intentId` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:73`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:88` |
| `RPC-group_recruitment--refresh` | P2 | `criteria`, `intentId` | `frontend/src/features/recruitment/contract.ts:33` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:73`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:88` |
| `RPC-group_recruitment--review` | P2 | `criteria`, `intentId` | `frontend/src/features/recruitment/contract.ts:33` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:73`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:88` |
| `RPC-group_recruitment--settings` | P2 | `criteria`, `intentId` | `frontend/src/features/recruitment/contract.ts:33` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:73`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:88` |
| `RPC-group_recruitment--summary` | P2 | `criteria`, `intentId` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:73`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:88` |
| `RPC-group_recruitment--withdraw` | P2 | `criteria`, `intentId` | `frontend/src/features/recruitment/contract.ts:12` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:73`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:88` |
| `RPC-intent_catalog--list` | P2 | `active`, `label`, `previousLabel` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612050031_intent_catalog.sql:201` |
| `RPC-intent_catalog--manage` | P2 | `active`, `label`, `previousLabel` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612050031_intent_catalog.sql:201` |
| `RPC-intent_catalog--save_activity` | P2 | `previousLabel` | `frontend/src/features/content-operations/CatalogActivityEditor.tsx:26` | `infrastructure/supabase/migrations/202612050031_intent_catalog.sql:201` |
| `RPC-joint_experience--accept` | P2 | `peer`, `scopeId`, `version` | `frontend/src/features/joint-experiences/JointRequestCards.tsx:30` | `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:80`; `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:84` |
| `RPC-joint_experience--decline` | P2 | `peer`, `scopeId`, `version` | `frontend/src/features/joint-experiences/JointRequestCards.tsx:30` | `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:80`; `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:84` |
| `RPC-joint_experience--list` | P2 | `id`, `peer`, `scopeId`, `version` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:80`; `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:84` |
| `RPC-joint_experience--recommend` | P2 | `activity`, `budget`, `from`, `id`, `peer`, `preferNew`, `region`, `scopeId`, `to`, `version` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612080063_joint_existing_participant.sql:89`; `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:80` 외 1건 |
| `RPC-joint_experience--request` | P2 | `id`, `peer`, `scopeId` | `frontend/src/features/joint-experiences/JointExperience.tsx:60` | `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:80`; `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:84` |
| `RPC-joint_experience--withdraw` | P2 | `peer`, `scopeId`, `version` | `frontend/src/features/joint-experiences/JointRequestCards.tsx:30` | `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:80`; `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:84` |
| `RPC-lightning_read--detail` | P2 | `groupId`, `target` | `frontend/src/features/lightning-meetings/api.ts:32` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:109`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:115` |
| `RPC-lightning_read--list` | P2 | `groupId`, `target` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:109`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:115` |
| `RPC-partner_business--list` | P2 | `amount`, `basisPoints`, `event`, `evidence`, `id`, `user` | `frontend/src/features/experience-programs/business-api.ts:27` | `infrastructure/supabase/migrations/202612080056_partner_business.sql:69` |
| `RPC-partner_business--record` | P2 | `basisPoints`, `partner`, `user` | `frontend/src/features/experience-programs/PartnerBusiness.tsx:91` | `infrastructure/supabase/migrations/202612080056_partner_business.sql:69` |
| `RPC-partner_business--report` | P2 | `amount`, `basisPoints`, `event`, `id`, `partner` | `frontend/src/features/experience-programs/PartnerBusiness.tsx:110` | `infrastructure/supabase/migrations/202612080056_partner_business.sql:69` |
| `RPC-partner_business--terms` | P2 | `amount`, `event`, `id`, `partner`, `user` | `frontend/src/features/experience-programs/PartnerBusiness.tsx:45` | `infrastructure/supabase/migrations/202612080056_partner_business.sql:69` |
| `RPC-product_observation--interest_received` | P2 | `source` | `frontend/src/lib/product-observation.ts:28` | `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:95` |
| `RPC-product_observation--search` | P2 | `source` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:95`; `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:99` |
| `RPC-program_exchange--save` | P2 | `methods`, `multipleGroups`, `together` | `frontend/src/features/experience-programs/ProgramExchange.tsx:36` | `infrastructure/supabase/migrations/202612090086_program_exchange_plan.sql:10` |
| `RPC-situation_home--save_preset` | P2 | `kind` | `frontend/src/features/content-operations/CatalogPresetEditor.tsx:58` | `infrastructure/supabase/migrations/202612130120_remove_social_modes.sql:784` |
| `RPC-social_pods--block_member` | P2 | `cohort`, `context`, `id`, `text` | `frontend/src/features/activity-connections/SocialPod.tsx:38` | `infrastructure/supabase/migrations/202612090066_social_pods.sql:325` |
| `RPC-social_pods--move` | P2 | `cohort`, `context`, `id`, `text` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612090066_social_pods.sql:325` |
| `RPC-social_pods--opt` | P2 | `cohort`, `context`, `id`, `text` | `frontend/src/features/activity-connections/SocialPod.tsx:19` | `infrastructure/supabase/migrations/202612090066_social_pods.sql:325` |
| `RPC-social_pods--prefer` | P2 | `context`, `id`, `text` | `frontend/src/features/activity-connections/ParticipantCandidates.tsx:54`; `frontend/src/features/activity-connections/SocialPod.tsx:23` | `infrastructure/supabase/migrations/202612090066_social_pods.sql:325` |
| `RPC-social_pods--report_member` | P2 | `block`, `cohort`, `context`, `id`, `protect`, `text` | `frontend/src/features/activity-connections/SocialPod.tsx:41` | `infrastructure/supabase/migrations/202612090066_social_pods.sql:325`; `infrastructure/supabase/migrations/202612090066_social_pods.sql:392` |
| `RPC-social_pods--report_program` | P2 | `block`, `context`, `id`, `protect`, `text` | `frontend/src/features/activity-connections/ProgramReport.tsx:14` | `infrastructure/supabase/migrations/202612090066_social_pods.sql:325`; `infrastructure/supabase/migrations/202612090066_social_pods.sql:410` |
| `RPC-social_pods--status` | P2 | `context`, `id`, `text` | `frontend/src/features/activity-connections/api.ts:184` | `infrastructure/supabase/migrations/202612090066_social_pods.sql:325` |
| `RPC-social_profile--mine` | P2 | `full` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612050026_social_profiles.sql:62` |
| `RPC-social_profile--set_lifestyle` | P2 | `full` | `frontend/src/features/social-profile/api.ts:73` | `infrastructure/supabase/migrations/202612050026_social_profiles.sql:62` |
| `RPC-social_profile--view` | P2 | `full` | `frontend/src/features/social-profile/api.ts:83` | `infrastructure/supabase/migrations/202612050026_social_profiles.sql:62` |
| `RPC-socialing--accept_peer` | P2 | `id` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:278`; `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:381` |
| `RPC-socialing--cancel` | P2 | `id` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:278`; `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:369` 외 1건 |
| `RPC-socialing--confirm` | P2 | `activities`, `consent`, `formats`, `genders`, `openToNew`, `windows` | `frontend/src/features/socialing/PartnerStatus.tsx:168` | `infrastructure/supabase/migrations/202612120109_socialing.sql:261`; `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:278` 외 2건 |
| `RPC-socialing--decline` | P2 | `id` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:278`; `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:381` |
| `RPC-socialing--districts` | P2 | `id` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:278`; `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:381` |
| `RPC-socialing--invite` | P2 | `activity`, `district`, `id` | `frontend/src/features/socialing/SocialingScreen.tsx:93` | `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:278`; `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:381` |
| `RPC-socialing--invite_peer` | P2 | `activity`, `district`, `id` | `frontend/src/features/socialing/SocialingScreen.tsx:93` | `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:278`; `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:381` |
| `RPC-socialing--peers` | P2 | `id` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:278`; `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:381` |
| `RPC-socialing--revise` | P2 | `activity`, `district`, `id`, `version` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:278`; `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:381` |
| `RPC-socialing--solo` | P2 | `activity`, `consent`, `district`, `formats`, `genders`, `id`, `windows` | `frontend/src/features/socialing/SocialingScreen.tsx:116` | `infrastructure/supabase/migrations/202612120109_socialing.sql:222`; `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:278` 외 1건 |
| `RPC-socialing--start_team` | P2 | `activity`, `district`, `purpose` | `frontend/src/features/socialing/SocialingScreen.tsx:88` | `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:278` |
| `RPC-socialing--status` | P2 | `id` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:278`; `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:381` |
| `RPC-socialing_benefits--list` | P2 | `id`, `proposal` | `frontend/src/features/socialing/Benefits.tsx:20` | `infrastructure/supabase/migrations/202612120111_socialing_benefits.sql:60` |
| `RPC-socialing_benefits--redeem` | P2 | `id`, `proposal`, `room` | `frontend/src/features/socialing/Benefits.tsx:56` | `infrastructure/supabase/migrations/202612120111_socialing_benefits.sql:60` |
| `RPC-socialing_plan--availability` | P2 | `activity` | `frontend/src/features/friend-groups/ExperiencePlan.tsx:197` | `infrastructure/supabase/migrations/202612150142_v16_direct_appointment.sql:129`; `infrastructure/supabase/migrations/202612150142_v16_direct_appointment.sql:133` |
| `RPC-socialing_shares--list` | P2 | `id` | `frontend/src/features/socialing/SocialingGroup.tsx:33` | `infrastructure/supabase/migrations/202612160147_v17_legacy_shares_read_only.sql:2` |
| `RPC-socialing_shares--remove` | P2 | `room` | `frontend/src/features/socialing/SocialingGroup.tsx:75` | `infrastructure/supabase/migrations/202612160147_v17_legacy_shares_read_only.sql:2` |
| `RPC-v7_market--cohort` | P2 | `activity`, `event` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:167`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:173` |
| `RPC-v7_market--ops_access` | P2 | `activity`, `event` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:167`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:173` |
| `RPC-v7_market--ops_campaign` | P2 | `activity`, `event` | `frontend/src/features/market-experiments/MarketAdmin.tsx:54` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:167`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:173` |
| `RPC-v7_market--ops_catalog` | P2 | `activity`, `event` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:167`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:173` |
| `RPC-v7_market--ops_experiment` | P2 | `activity`, `event` | `frontend/src/features/market-experiments/MarketAdmin.tsx:86` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:167`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:173` |
| `RPC-v7_market--ops_review` | P2 | `activity`, `event` | `frontend/src/features/market-experiments/MarketAdmin.tsx:78` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:167`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:173` |
| `RPC-v7_market--ops_supply` | P2 | `activity`, `event` | `frontend/src/features/market-experiments/MarketAdmin.tsx:65` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:167`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:173` |
| `RPC-v7_market--ops_unlist` | P2 | `activity`, `event` | `frontend/src/features/market-experiments/MarketAdmin.tsx:67` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:167`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:173` |
| `RPC-v7_market--track` | P2 | `activity` | `frontend/src/features/market-experiments/api.ts:27` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:167`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:173` |
| `RPC-v7_proposal--challenge` | P2 | `accuracy`, `id`, `lat`, `lon`, `measuredAt`, `nonce`, `version` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612080051_direct_proposals.sql:256`; `infrastructure/supabase/migrations/202612100089_friend_group_commitment.sql:392` 외 2건 |
| `RPC-v7_proposal--chat` | P2 | `version` | `frontend/src/features/meeting-proposals/api.ts:62` | `infrastructure/supabase/migrations/202612100089_friend_group_commitment.sql:392`; `infrastructure/supabase/migrations/202612100094_pilot_payment_activity.sql:250` 외 2건 |
| `RPC-v7_proposal--checkin` | P2 | `accuracy`, `id`, `lat`, `lon`, `measuredAt`, `version` | `frontend/src/features/meeting-proposals/api.ts:80` | `infrastructure/supabase/migrations/202612080051_direct_proposals.sql:256`; `infrastructure/supabase/migrations/202612100089_friend_group_commitment.sql:392` 외 2건 |
| `RPC-v7_proposal--create` | P2 | `id`, `venueId`, `version` | `frontend/src/features/people-discovery/DirectProposal.tsx:56` | `infrastructure/supabase/migrations/202612080051_direct_proposals.sql:220`; `infrastructure/supabase/migrations/202612100089_friend_group_commitment.sql:392` 외 2건 |
| `RPC-v7_proposal--detail` | P2 | `version` | `frontend/src/features/meeting-proposals/api.ts:56` | `infrastructure/supabase/migrations/202612100089_friend_group_commitment.sql:392`; `infrastructure/supabase/migrations/202612100094_pilot_payment_activity.sql:250` 외 2건 |
| `RPC-v7_proposal--edit` | P2 | `venueId` | `frontend/src/features/meeting-proposals/ProposalDetail.tsx:127` | `infrastructure/supabase/migrations/202612080051_direct_proposals.sql:279`; `infrastructure/supabase/migrations/202612100089_friend_group_commitment.sql:392` 외 2건 |
| `RPC-v7_proposal--list` | P2 | `id`, `version` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612100094_pilot_payment_activity.sql:250`; `infrastructure/supabase/migrations/202612100094_pilot_payment_activity.sql:302` 외 2건 |
| `RPC-v7_proposal--search` | P2 | `id`, `purpose`, `scope`, `scopeId`, `version` | `frontend/src/features/meeting-proposals/api.ts:31` | `infrastructure/supabase/migrations/202612100089_friend_group_commitment.sql:392`; `infrastructure/supabase/migrations/202612100094_pilot_payment_activity.sql:250` 외 2건 |
| `RPC-v82_people--save_settings` | P2 | `activeOnly`, `aggregateAge`, `aggregateGender`, `maxAge`, `minAge`, `person`, `query`, `region`, `scopeId`, `showAge` | `frontend/src/features/people-discovery/People.tsx:191`; `frontend/src/features/people-discovery/People.tsx:199` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:18`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:28` |
| `RPC-v82_people--search` | P2 | `activeOnly`, `maxAge`, `minAge`, `person`, `query`, `region`, `scopeId` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:18`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:28` |
| `RPC-v82_people--settings` | P2 | `activeOnly`, `maxAge`, `minAge`, `person`, `query`, `region`, `scopeId` | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:18`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:28` |

- 후속 Task 제안: Phase 2B: 본문 가드 정독으로 필수 여부 확정

### response-schema (165건)

서버 응답 스키마를 정적 추출로 확정 불가(to_jsonb/변수 반환 등). 클라이언트 Zod와 대조 불가.

| 엔드포인트 | contract_id | 필드/검사 | 근거 |
|---|---|---|---|
| rpc `activity_connections` | `RPC-activity_connections--accept`, `RPC-activity_connections--block`, `RPC-activity_connections--block_post`, `RPC-activity_connections--board`, `RPC-activity_connections--conversation`, `RPC-activity_connections--decline`, `RPC-activity_connections--inbox`, `RPC-activity_connections--introduce`, `RPC-activity_connections--matched_friends`, `RPC-activity_connections--post`, `RPC-activity_connections--private_chats`, `RPC-activity_connections--program_notices`, `RPC-activity_connections--report_evidence`, `RPC-activity_connections--report_introduction`, `RPC-activity_connections--report_post`, `RPC-activity_connections--save`, `RPC-activity_connections--set_settings`, `RPC-activity_connections--settings`, `RPC-activity_connections--withdraw` | `(root)`, `activity`, `announcement`, `body`, `chatId`, `context`, `createdAt`, `demoComposition`, `facts`, `id` 외 22개 | `infrastructure/supabase/migrations/202612110103_v122_social_workflow.sql:159`; `infrastructure/supabase/migrations/202612110106_expired_group_requests.sql:21` 외 6건 |
| rpc `activity_demand` | `RPC-activity_demand--mine`, `RPC-activity_demand--save`, `RPC-activity_demand--withdraw` | `(root)` | `infrastructure/supabase/migrations/202612090081_friend_group_activities.sql:133`; `infrastructure/supabase/migrations/202612090081_friend_group_activities.sql:137` |
| rpc `app_command` | `RPC-app_command--register_push`, `RPC-app_command--register_push_device`, `RPC-app_command--v16_signup_source` | — | `infrastructure/supabase/migrations/202612170170_v173_push_delivery.sql:330`; `infrastructure/supabase/migrations/202612170172_v173_push_installations.sql:85` 외 1건 |
| rpc `app_query` | `RPC-app_query--groups`, `RPC-app_query--interests`, `RPC-app_query--meetings`, `RPC-app_query--moderation`, `RPC-app_query--notifications` | `activatedAt`, `activeMembers`, `address`, `amount`, `body`, `canChat`, `canCheckIn`, `cancelUntil`, `candidates`, `checkinClosesAt` 외 35개 | `infrastructure/supabase/migrations/202612050028_invitation_refresh.sql:100`; `infrastructure/supabase/migrations/202612050028_invitation_refresh.sql:77` 외 3건 |
| rpc `content_operation` | `RPC-content_operation--flags`, `RPC-content_operation--jobs`, `RPC-content_operation--queue` | `(root)`, `address`, `alternative`, `attempt`, `bookingUrl`, `category`, `costMax`, `costMin`, `duration`, `endsAt` 외 17개 | `infrastructure/supabase/migrations/202612020013_experience_operations.sql:37` |
| rpc `discovery_preview` | `RPC-discovery_preview--get`, `RPC-discovery_preview--set`, `RPC-discovery_preview--status` | `(root)` | `infrastructure/supabase/migrations/202612160154_v171_close_discovery_bypasses.sql:53`; `infrastructure/supabase/migrations/202612160154_v171_close_discovery_bypasses.sql:59` |
| rpc `experience_catalog` | `RPC-experience_catalog--candidates`, `RPC-experience_catalog--feed`, `RPC-experience_catalog--flags` | `(root)` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:197`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:203` |
| rpc `experience_command` | `RPC-experience_command--feedback`, `RPC-experience_command--preference`, `RPC-experience_command--skip_preference` | `(root)`, `activity`, `additionalCosts`, `admission`, `announcement`, `audit`, `available`, `beginner`, `capacity`, `closesAt` 외 10개 | `infrastructure/supabase/migrations/202612090078_activity_planning.sql:192`; `infrastructure/supabase/migrations/202612090078_activity_planning.sql:210` 외 1건 |
| rpc `experience_connections` | `RPC-experience_connections--consent`, `RPC-experience_connections--delete_review`, `RPC-experience_connections--interest`, `RPC-experience_connections--report_session`, `RPC-experience_connections--review`, `RPC-experience_connections--status` | `(root)` | `infrastructure/supabase/migrations/202612090069_live_attendee_recall_and_reporting.sql:135`; `infrastructure/supabase/migrations/202612090069_live_attendee_recall_and_reporting.sql:87` |
| rpc `experience_follow` | `RPC-experience_follow--remove`, `RPC-experience_follow--save` | `(root)` | `infrastructure/supabase/migrations/202612090073_saved_experiences.sql:16` |
| rpc `experience_partner` | `RPC-experience_partner--list` | `contact`, `id`, `introduction`, `kind`, `members`, `name`, `region`, `reviewNote`, `role`, `status` | `infrastructure/supabase/migrations/202612080052_experience_partners.sql:88` |
| rpc `experience_query` | `RPC-experience_query--after`, `RPC-experience_query--catalog`, `RPC-experience_query--ops_list` | `activity`, `additionalCosts`, `admission`, `available`, `beginner`, `closesAt`, `feedback`, `fixture`, `format`, `id` 외 13개 | `infrastructure/supabase/migrations/202612080052_experience_partners.sql:670` |
| rpc `friend_activity` | `RPC-friend_activity--attend`, `RPC-friend_activity--attest`, `RPC-friend_activity--cancel`, `RPC-friend_activity--confirm`, `RPC-friend_activity--list`, `RPC-friend_activity--propose`, `RPC-friend_activity--vote`, `RPC-friend_activity--withdraw` | `(root)`, `attendance`, `attendancePeers`, `attended`, `budget`, `choices`, `chosen`, `commitmentStarted`, `confirmed`, `confirmedCount` 외 11개 | `infrastructure/supabase/migrations/202612100090_friend_group_first_activity.sql:120`; `infrastructure/supabase/migrations/202612100090_friend_group_first_activity.sql:125` 외 5건 |
| rpc `friend_commitment` | `RPC-friend_commitment--cancel`, `RPC-friend_commitment--challenge`, `RPC-friend_commitment--checkin`, `RPC-friend_commitment--deposit`, `RPC-friend_commitment--dispute`, `RPC-friend_commitment--payment_queue`, `RPC-friend_commitment--payment_reconcile`, `RPC-friend_commitment--review`, `RPC-friend_commitment--review_queue`, `RPC-friend_commitment--status`, `RPC-friend_commitment--venues`, `RPC-friend_commitment--withdraw` | `(root)`, `activity`, `address`, `amount`, `area`, `attendance`, `balance`, `canCancel`, `canCheckIn`, `canDeposit` 외 26개 | `infrastructure/supabase/migrations/202612100089_friend_group_commitment.sql:344`; `infrastructure/supabase/migrations/202612100089_friend_group_commitment.sql:392` 외 12건 |
| rpc `friend_points` | `RPC-friend_points--interest`, `RPC-friend_points--program_cost`, `RPC-friend_points--return`, `RPC-friend_points--revoke_reward`, `RPC-friend_points--wallet` | `(root)`, `balance`, `cost`, `dailyCap`, `debt`, `earnedToday`, `entries`, `reliability` | `infrastructure/supabase/migrations/202612110103_v122_social_workflow.sql:159`; `infrastructure/supabase/migrations/202612110106_expired_group_requests.sql:21` 외 5건 |
| rpc `friend_program` | `RPC-friend_program--recall_peers`, `RPC-friend_program--rooms`, `RPC-friend_program--select`, `RPC-friend_program--share`, `RPC-friend_program--unselect` | `(root)`, `confirmed`, `room`, `selected` | `infrastructure/supabase/migrations/202612100090_friend_group_first_activity.sql:187`; `infrastructure/supabase/migrations/202612100090_friend_group_first_activity.sql:192` 외 1건 |
| rpc `group_experience_read` | `RPC-group_experience_read--available_friends`, `RPC-group_experience_read--preferences` | `followups`, `groups`, `meetings`, `quests`, `quiet_from`, `quiet_until`, `saved_events`, `trends` | `infrastructure/supabase/migrations/202612020011_group_experiences.sql:128` |
| rpc `group_experience_write` | `RPC-group_experience_write--availability_set`, `RPC-group_experience_write--quest_start`, `RPC-group_experience_write--role_claim` | — | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:145` |
| rpc `group_recruitment` | `RPC-group_recruitment--apply`, `RPC-group_recruitment--list`, `RPC-group_recruitment--mine`, `RPC-group_recruitment--withdraw` | `applicant`, `createdAt`, `expiresAt`, `groupId`, `groupName`, `id`, `intents`, `inviteId`, `lifestyle`, `message` 외 4개 | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:73`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:88` |
| rpc `group_recruitment_before_pilot` | `RPC-group_recruitment_before_pilot--mine`, `RPC-group_recruitment_before_pilot--withdraw` | — | `infrastructure/supabase/migrations/202612160153_v171_remove_retired_product_bodies.sql:537` |
| rpc `joint_experience` | `RPC-joint_experience--list` | `cohort`, `id`, `incoming`, `mode`, `peer`, `photo`, `price`, `startsAt`, `state`, `title` 외 2개 | `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:80`; `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:84` |
| rpc `lightning_read` | `RPC-lightning_read--candidates`, `RPC-lightning_read--groups`, `RPC-lightning_read--list`, `RPC-lightning_read--venues` | `activity`, `address`, `affirmed`, `cost`, `host`, `hostName`, `id`, `invitees`, `myStatus`, `note` 외 8개 | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:109`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:115` |
| rpc `lightning_write` | `RPC-lightning_write--create`, `RPC-lightning_write--revise` | — | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:96` |
| rpc `my_activity_facts` | `RPC-my_activity_facts--list` | `appointments`, `legacy`, `programs` | `infrastructure/supabase/migrations/202612110104_v122_my_activity.sql:4` |
| rpc `partner_business` | `RPC-partner_business--list`, `RPC-partner_business--record`, `RPC-partner_business--report`, `RPC-partner_business--terms` | `(root)`, `basisPoints`, `records`, `summary` | `infrastructure/supabase/migrations/202612080056_partner_business.sql:69` |
| rpc `pilot_face_review` | `RPC-pilot_face_review--approve_in_person`, `RPC-pilot_face_review--approve_video`, `RPC-pilot_face_review--list`, `RPC-pilot_face_review--retake` | `(root)`, `consented_at`, `uid` | `infrastructure/supabase/migrations/202612100095_v12_verification.sql:214` |
| rpc `pilot_operations` | `RPC-pilot_operations--email_queue` | `created_at`, `id`, `title` | `infrastructure/supabase/migrations/202612130125_retire_friend_queue_waiting.sql:125` |
| rpc `product_observation` | `RPC-product_observation--detail`, `RPC-product_observation--interest_composer_opened`, `RPC-product_observation--interest_received`, `RPC-product_observation--joint_composer_opened`, `RPC-product_observation--post_activity_action_selected`, `RPC-product_observation--search` | — | `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:95`; `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:99` |
| rpc `push_materialize_deliveries` | `RPC-push_materialize_deliveries` | — | `infrastructure/supabase/migrations/202612170173_v173_push_delivery_authorization.sql:8` |
| rpc `social_profile` | `RPC-social_profile--mine`, `RPC-social_profile--set_lifestyle`, `RPC-social_profile--view`, `RPC-social_profile--wishlist` | `items`, `lifestyle`, `nextOffset`, `trust` | `infrastructure/supabase/migrations/202612050026_social_profiles.sql:62` |
| rpc `social_story` | `RPC-social_story--photo_v7`, `RPC-social_story--set`, `RPC-social_story--set_v7` | `(root)` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:124`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:131` |
| rpc `socialing` | `RPC-socialing--accept_link`, `RPC-socialing--accept_peer`, `RPC-socialing--decline`, `RPC-socialing--districts`, `RPC-socialing--peers`, `RPC-socialing--round_rematch` | `(root)`, `activities`, `activity`, `assignment`, `availableAt`, `candidates`, `confirmed`, `deadline`, `district`, `eligible` 외 27개 | `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:247`; `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:278` 외 2건 |
| rpc `socialing_benefits` | `RPC-socialing_benefits--create`, `RPC-socialing_benefits--enable` | — | `infrastructure/supabase/migrations/202612120111_socialing_benefits.sql:60` |
| rpc `socialing_pilot_metrics` | `RPC-socialing_pilot_metrics` | — | `infrastructure/supabase/migrations/202612140132_experience_pilot_metrics.sql:52` |
| rpc `socialing_plan` | `RPC-socialing_plan--choose` | `(root)` | `infrastructure/supabase/migrations/202612150142_v16_direct_appointment.sql:129`; `infrastructure/supabase/migrations/202612150142_v16_direct_appointment.sql:133` |
| rpc `socialing_shares` | `RPC-socialing_shares--list`, `RPC-socialing_shares--post`, `RPC-socialing_shares--remove`, `RPC-socialing_shares--report` | `(root)`, `activity`, `items` | `infrastructure/supabase/migrations/202612160147_v17_legacy_shares_read_only.sql:2` |
| rpc `transit_consent` | `RPC-transit_consent--allow`, `RPC-transit_consent--get`, `RPC-transit_consent--revoke` | `(root)` | `infrastructure/supabase/migrations/202612040018_kakao_transit.sql:27` |
| rpc `universal_intent` | `RPC-universal_intent--reactivate`, `RPC-universal_intent--save` | — | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:37` |
| rpc `v16_departure_summary` | `RPC-v16_departure_summary` | — | `infrastructure/supabase/migrations/202612150143_v16_pilot_funnel.sql:185` |
| rpc `v7_discovery` | `RPC-v7_discovery--profile`, `RPC-v7_discovery--search` | — | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:52` |
| rpc `v7_market` | `RPC-v7_market--ops_access`, `RPC-v7_market--ops_campaign`, `RPC-v7_market--ops_experiment`, `RPC-v7_market--ops_review`, `RPC-v7_market--ops_supply`, `RPC-v7_market--ops_unlist`, `RPC-v7_market--track`, `RPC-v7_market--visit`, `RPC-v7_market--wait`, `RPC-v7_market--withdraw` | `(root)` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:167`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:173` |
| rpc `v7_proposal` | `RPC-v7_proposal--list` | `activity`, `activityLabel`, `address`, `area`, `budget`, `canChat`, `canCheckIn`, `canJoin`, `checkedIn`, `depositAmount` 외 10개 | `infrastructure/supabase/migrations/202612100094_pilot_payment_activity.sql:250`; `infrastructure/supabase/migrations/202612100094_pilot_payment_activity.sql:302` 외 2건 |
| rpc `v7_relationship` | `RPC-v7_relationship--group`, `RPC-v7_relationship--group_interest` | `groupId`, `myInterest` | `infrastructure/supabase/migrations/202612100089_friend_group_commitment.sql:398` |
| rpc `v82_people` | `RPC-v82_people--save`, `RPC-v82_people--save_settings`, `RPC-v82_people--search`, `RPC-v82_people--settings` | `age`, `aggregateAge`, `aggregateGender`, `bio`, `common`, `direct`, `id`, `interests`, `lifestyle`, `met` 외 5개 | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:18`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:28` |

- 후속 Task 제안: Phase 2B: 계약 동결 전 응답 스키마 확정(실행 캡처 또는 본문 정독) / Phase 2B: 응답 스키마를 서버 기준으로 확정

### client-schema-missing (31건)

클라이언트 요청/응답 스키마를 호출 지점에서 열거 불가(body 변수·SDK 반환 등).

| contract_id | 심각도 | 필드 | 클라이언트/목표 근거 | 서버 근거 |
|---|---|---|---|---|
| `EDGE-group-moments--read` | P2 | `response_schema 없음 1건` | `frontend/src/features/chat/moment-api.ts:98` | `infrastructure/supabase/functions/group-moments/index.ts:50` |
| `EDGE-memory-photos--delete` | P2 | `response_schema 없음 2건` | `frontend/src/features/experiences/LegacyObligations.tsx:149`; `frontend/src/features/friend-groups/GroupMemory.tsx:111` | `infrastructure/supabase/functions/memory-photos/index.ts:27`; `infrastructure/supabase/functions/memory-photos/jpeg.ts:3` |
| `EDGE-memory-photos--read` | P2 | `response_schema 없음 3건` | `frontend/src/features/experiences/LegacyObligations.tsx:118`; `frontend/src/features/friend-groups/GroupMemory.tsx:42` 외 1건 | `infrastructure/supabase/functions/memory-photos/index.ts:27`; `infrastructure/supabase/functions/memory-photos/jpeg.ts:3` |
| `EDGE-memory-photos--report` | P2 | `response_schema 없음 1건` | `frontend/src/features/experiences/LegacyObligations.tsx:155` | `infrastructure/supabase/functions/memory-photos/index.ts:27`; `infrastructure/supabase/functions/memory-photos/jpeg.ts:3` |
| `EDGE-memory-photos--restore` | P2 | `response_schema 없음 1건` | `frontend/src/features/experiences/LegacyObligations.tsx:153` | `infrastructure/supabase/functions/memory-photos/index.ts:27`; `infrastructure/supabase/functions/memory-photos/jpeg.ts:3` |
| `EDGE-memory-photos--upload` | P2 | `response_schema 없음 2건` | `frontend/src/features/chat/LegacyPhotoComposer.tsx:16`; `frontend/src/features/friend-groups/GroupMemory.tsx:99` | `infrastructure/supabase/functions/memory-photos/index.ts:27`; `infrastructure/supabase/functions/memory-photos/jpeg.ts:3` |
| `EDGE-memory-photos--withdraw` | P2 | `response_schema 없음 1건` | `frontend/src/features/experiences/LegacyObligations.tsx:151` | `infrastructure/supabase/functions/memory-photos/index.ts:27`; `infrastructure/supabase/functions/memory-photos/jpeg.ts:3` |
| `EDGE-transit-refresh` | P2 | `response_schema 없음 2건` | `frontend/src/features/groups/InviteCard.tsx:23`; `frontend/src/features/recruitment/api.ts:33` | `infrastructure/supabase/config.toml:44`; `infrastructure/supabase/functions/_shared/kakao-transit.ts:3` 외 2건 |
| `RPC-app_command--save_profile` | P2 | `request_schema 없음 1건` | `frontend/src/features/social-profile/ProfileForms.tsx:47` | `infrastructure/supabase/migrations/202612050038_notification_read.sql:13`; `infrastructure/supabase/migrations/202612110107_v123_group_conversation.sql:332` 외 2건 |
| `RPC-app_command--set_location` | P2 | `request_schema 없음 2건` | `frontend/src/features/social-profile/ProfileManagement.tsx:38`; `frontend/src/features/social-profile/onboarding-sections.tsx:170` | `infrastructure/supabase/migrations/202612050038_notification_read.sql:13`; `infrastructure/supabase/migrations/202612110107_v123_group_conversation.sql:332` 외 2건 |
| `RPC-discovery_preview--get` | P2 | `request_schema 없음 1건` | `frontend/src/features/people-discovery/DiscoveryPreview.tsx:13` | `infrastructure/supabase/migrations/202612160154_v171_close_discovery_bypasses.sql:53`; `infrastructure/supabase/migrations/202612160154_v171_close_discovery_bypasses.sql:59` |
| `RPC-discovery_preview--status` | P2 | `request_schema 없음 1건` | `frontend/src/features/people-discovery/DiscoveryPreview.tsx:17` | `infrastructure/supabase/migrations/202612160154_v171_close_discovery_bypasses.sql:53`; `infrastructure/supabase/migrations/202612160154_v171_close_discovery_bypasses.sql:59` |
| `RPC-experience_follow--repeat` | P2 | `request_schema 없음 1건` | `frontend/src/features/experience-programs/ProgramEditor.tsx:58`; `frontend/src/features/experience-programs/api.ts:66` | `infrastructure/supabase/migrations/202612090073_saved_experiences.sql:16`; `infrastructure/supabase/migrations/202612090073_saved_experiences.sql:54` 외 2건 |
| `RPC-friend_group--privacy` | P2 | `request_schema 없음 1건` | `frontend/src/features/friend-groups/GroupWorkspace.tsx:68`; `frontend/src/features/friend-groups/GroupWorkspace.tsx:71` 외 1건 | `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:204`; `infrastructure/supabase/migrations/202612130121_remove_independent_group_matching.sql:229` 외 2건 |
| `RPC-joint_experience--recommend` | P2 | `request_schema 없음 1건` | `frontend/src/features/joint-experiences/api.ts:22` | `infrastructure/supabase/migrations/202612080063_joint_existing_participant.sql:89`; `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:80` 외 1건 |
| `RPC-product_observation--detail` | P2 | `response_schema 없음 1건` | `frontend/src/lib/product-observation.ts:11` | `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:95`; `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:99` |
| `RPC-product_observation--interest_composer_opened` | P2 | `response_schema 없음 1건` | `frontend/src/features/activity-connections/InterestMessageComposer.tsx:38` | `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:95` |
| `RPC-product_observation--interest_received` | P2 | `response_schema 없음 1건` | `frontend/src/lib/product-observation.ts:28` | `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:95` |
| `RPC-product_observation--joint_composer_opened` | P2 | `response_schema 없음 1건` | `frontend/src/features/joint-experiences/JointExperience.tsx:41` | `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:95` |
| `RPC-product_observation--post_activity_action_selected` | P2 | `response_schema 없음 1건` | `frontend/src/features/friend-groups/PostActivityActions.tsx:16` | `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:95` |
| `RPC-product_observation--search` | P2 | `response_schema 없음 1건` | `frontend/src/lib/product-observation.ts:7` | `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:95`; `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:99` |
| `RPC-social_pods--move` | P2 | `request_schema 없음 1건` | `frontend/src/features/activity-connections/SocialPod.tsx:33` | `infrastructure/supabase/migrations/202612090066_social_pods.sql:325` |
| `RPC-social_story--clear` | P2 | `request_schema 없음 1건` | `frontend/src/features/social-stories/api.ts:21` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:124`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:131` |
| `RPC-social_story--clear_v7` | P2 | `request_schema 없음 1건` | `frontend/src/features/social-stories/api.ts:21` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:124`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:131` |
| `RPC-socialing--accept_peer` | P2 | `request_schema 없음 1건` | `frontend/src/features/socialing/PartnerStatus.tsx:143` | `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:278`; `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:381` |
| `RPC-socialing--cancel` | P2 | `request_schema 없음 1건` | `frontend/src/features/socialing/PartnerStatus.tsx:60` | `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:278`; `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:369` 외 1건 |
| `RPC-socialing--decline` | P2 | `request_schema 없음 1건` | `frontend/src/features/socialing/PartnerStatus.tsx:144` | `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:278`; `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:381` |
| `RPC-socialing--revise` | P2 | `request_schema 없음 1건` | `frontend/src/features/socialing/PartnerStatus.tsx:58` | `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:278`; `infrastructure/supabase/migrations/202612150140_v16_reconsideration.sql:381` |
| `RPC-v7_proposal--challenge` | P2 | `request_schema 없음 1건` | `frontend/src/features/meeting-proposals/api.ts:79` | `infrastructure/supabase/migrations/202612080051_direct_proposals.sql:256`; `infrastructure/supabase/migrations/202612100089_friend_group_commitment.sql:392` 외 2건 |
| `RPC-v82_people--save_settings` | P2 | `request_schema 없음 1건` | `frontend/src/features/people-discovery/People.tsx:191`; `frontend/src/features/people-discovery/People.tsx:199` 외 1건 | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:18`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:28` |
| `RPC-v82_people--search` | P2 | `request_schema 없음 1건` | `frontend/src/features/people-discovery/api.ts:34` | `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:18`; `infrastructure/supabase/migrations/202612160152_v171_retire_legacy_product_writes.sql:28` |

- 후속 Task 제안: Phase 2B: 계약 패키지 스키마로 대체

### error-contract (14건)

서버 raise 추출 0건. DB 제약 위반 등 오류 조건 UNKNOWN.

| contract_id | 심각도 | 필드 | 클라이언트/목표 근거 | 서버 근거 |
|---|---|---|---|---|
| `RPC-community_activity_summary` | P2 | — | `frontend/src/features/people-discovery/DiscoveryPreview.tsx:87` | `infrastructure/supabase/migrations/202612080059_composition_ranges.sql:54` |
| `RPC-experience_summary` | P2 | — | `frontend/src/features/experience-programs/api.ts:56` | `infrastructure/supabase/migrations/202612080057_activity_summary.sql:2` |
| `RPC-friend_commitment--memory_status` | P2 | — | `frontend/src/features/friend-groups/GroupMemory.tsx:37`; `frontend/src/features/friend-groups/GroupMemory.tsx:53` 외 2건 | `infrastructure/supabase/migrations/202612150138_v15_relationship_milestones.sql:244`; `infrastructure/supabase/migrations/202612150138_v15_relationship_milestones.sql:248` |
| `RPC-pilot_health` | P2 | — | `frontend/src/features/social-profile/PilotOperations.tsx:109` | `infrastructure/supabase/migrations/202612170174_v173_push_operations.sql:4` |
| `RPC-product_observation--detail` | P2 | — | `frontend/src/lib/product-observation.ts:11` | `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:95`; `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:99` |
| `RPC-product_observation--interest_composer_opened` | P2 | — | `frontend/src/features/activity-connections/InterestMessageComposer.tsx:38` | `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:95` |
| `RPC-product_observation--interest_received` | P2 | — | `frontend/src/lib/product-observation.ts:28` | `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:95` |
| `RPC-product_observation--joint_composer_opened` | P2 | — | `frontend/src/features/joint-experiences/JointExperience.tsx:41` | `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:95` |
| `RPC-product_observation--post_activity_action_selected` | P2 | — | `frontend/src/features/friend-groups/PostActivityActions.tsx:16` | `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:95` |
| `RPC-product_observation--search` | P2 | — | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:95`; `infrastructure/supabase/migrations/202612110108_v123_engagement_metrics.sql:99` |
| `RPC-push_destination` | P2 | — | `frontend/src/features/notifications/usePushRuntime.ts:18` | `infrastructure/supabase/migrations/202612170173_v173_push_delivery_authorization.sql:285` |
| `RPC-push_preview_preference` | P2 | — | (클라이언트 근거 없음) | `infrastructure/supabase/migrations/202612170172_v173_push_installations.sql:97` |
| `RPC-socialing_invite_preview` | P2 | — | `frontend/src/features/socialing/api.ts:38` | `infrastructure/supabase/migrations/202612120109_socialing.sql:164` |
| `RPC-v15_team_invite_preview` | P2 | — | `frontend/src/features/social-profile/api.ts:60` | `infrastructure/supabase/migrations/202612160156_v172_friend_invite_lifecycle.sql:11` |

- 후속 Task 제안: Phase 2B: 오류 조건 확정

### extraction-artifact (1건)


| contract_id | 심각도 | 필드 | 클라이언트/목표 근거 | 서버 근거 |
|---|---|---|---|---|
| `RPC-socialing--invite_peer` | P2 | `known` | `frontend/src/features/socialing/SocialingScreen.tsx:93` | — |

- 후속 Task 제안: 집계 시 제외. 추출 스크립트 보정은 후속

### wrapper-routing (1건)


| contract_id | 심각도 | 필드 | 클라이언트/목표 근거 | 서버 근거 |
|---|---|---|---|---|
| `RPC-social_pods--opt` | P2 | `scope=pod` | `frontend/src/features/activity-connections/api.ts:164` | — |

- 후속 Task 제안: Phase 2B: 디스패처 경계 명시(스코프별 계약 분리)
