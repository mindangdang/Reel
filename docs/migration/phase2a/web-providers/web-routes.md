# 웹 라우트 인벤토리 (Phase 2A-07)

> 기준선: main `96614cc582c23dd8819d11a98f8444959a682ba3` (PR #50 병합 확인).
> 방법: `frontend/src/app/` 정적 전수 조사. 라우트 파일 69개 = 레이아웃 2개 + 라우트 67개.
> 웹 기능의 구체적인 유지 범위는 OD-19에서 결정하므로, 아래 분류는 확정 범위가 아니라 2B-07 결정 입력이다.

## 1. 집계

| 구분 | 개수 | 비고 |
|---|---:|---|
| 라우트 전체 | 67 | 동적 라우트 17개 (`[id]` 15, `[token]` 2), 정적 50개 |
| 레이아웃 | 2 | `frontend/src/app/_layout.tsx`, `frontend/src/app/(tabs)/_layout.tsx` |
| PUB (무보호 선언) | 11 | 내부 분기가 있는 라우트 포함 (§3) |
| TAB (탭 레이아웃 가드) | 4 | `/`, `/social`, `/me`, `/activities`(숨은 탭) |
| ACT (active 보호) | 50 | `/moderation`은 admin 중첩 보호 추가 |
| PILOT (운영자 보호) | 1 | `/pilot-operations` |
| NONE (가드 미선언) | 1 | `/friend-points` — 유일한 미선언 라우트 |

웹 목표 역할별 집계 (라우트당 주 역할 1개):

| 웹 목표 역할 | 개수 | 해당 라우트 |
|---|---:|---|
| ACQUISITION | 0 | 전용 라우트 없음. `/socialing-welcome`이 소개와 유입을 겸한다 |
| INTRODUCTION | 1 | `/socialing-welcome` |
| SIGNUP | 1 | `/onboarding` |
| EXPERIENCE | 5 | `/experiences`, `/experiences/[id]`, `/activities`, `/activity/[id]`, `/reel-preview`(폐기 참조) |
| INVITATION | 3 | `/friend-team-invite/[token]`, `/socialing-invite/[token]`, `/friend-invites` |
| CALLBACK | 2 | `/auth-callback`, `/payment-return`(폐기 후보) |
| LEGAL_SUPPORT | 1 | `/settings`(부분). **약관·개인정보·지원 전용 웹 페이지는 미발견** |
| OPERATIONS | 7 | `/pilot-operations`, `/moderation`, `/content-admin`, `/market-admin`, `/experience-operations`, `/experience-operations/[id]`, `/experience-partners` |
| MOBILE_ONLY | 36 | 매칭 본기능·채팅·프로필 등 (웹 투표 허용은 OD-19 하위, 기본값은 앱) |
| UNKNOWN | 11 | 레거시 Redirect 8개 + `/socialing-group/[id]`, `/direct-proposal`, `/availability` |
| 합계 | 67 | |

유지·전환·폐기 검토 상태별 집계:

| 상태 | 개수 | 의미 |
|---|---:|---|
| KEEP_WEB | 2 | D-09 범위에서 웹 유지가 확정된 표면 (세부 범위는 OD-19) |
| TRANSITION | 4 | 존재하지만 재설계·전환 필요 |
| RETIRE_CANDIDATE | 3 | D-08/F-41/F-54 근거 폐기 후보 |
| MOBILE_ONLY_KEEP | 21 | Swift 모바일로 유지 (웹에서는 제거 검토) |
| UNDECIDED | 29 | OD-06(보조면)/OD-19(웹 범위) 결정 전 임의 확정 금지 |
| LEGACY_REDIRECT_REVIEW | 8 | 구버전 링크 호환 계층으로 분리 검토 (RM-18의 8개와 일치) |
| 합계 | 67 | |

## 2. 레이아웃 가드·Redirect·Callback 구조

중첩 Layout 2개가 전체 라우트의 가드 구조를 결정한다. 라우트 67개와 합쳐 `frontend/src/app/` 파일 69개 전수가 본 문서에 기록된다.

| Layout | 파일 경로 | 역할 | 하위 범위 |
|---|---|---|---|
| 루트 Stack | `frontend/src/app/_layout.tsx` | 세션·active·역할 판정, PUB/ACT/PILOT 선언, Realtime·푸시 부수효과, ErrorBoundary | 전체 67개 중 선언 66개 (`/friend-points` 미선언) |
| 탭 Layout | `frontend/src/app/(tabs)/_layout.tsx` | 탭 3개 + 숨은 탭 1개, 미로그인/active Redirect | `/`, `/social`, `/me`, `/activities` |

### 루트 레이아웃 `frontend/src/app/_layout.tsx`

- 세션 관찰(`observeSession`, Supabase `auth.onAuthStateChange`)과 `useData('self')`로 `active`/`admin`/`contentOperator`/`supplierOperator`를 판정한다. `active`의 서버 정의와 각 RPC의 서버 권한 강제는 라우트 층에서 확인 불가 — UNKNOWN.
- 전 라우트 공통 부수효과: Realtime `discovery_revisions` 구독, `pilot_access` RPC, 푸시 런타임(웹에서는 비활성, 목적지는 `push_destination` RPC 검증 후 이동), active 시 `privacy:{uid}` Realtime 채널로 `chat_policy_revisions` 변경 시 캐시 초기화.
- PUB 11개는 `Stack.Protected` 밖에 선언된다. `/pilot-operations`는 `pilotOrigin` 설정 + 운영 역할이 모두 필요하고(미설정 시 운영자도 진입 불가), ACT 50개는 세션 확인이 끝나고 `active`가 아니면 `/onboarding`으로 redirect되며(확인 중에는 Protected 화면 렌더를 허용해 깜빡임을 막는다), `/moderation`은 추가로 `admin`이 아니면 `/me`로 redirect된다.
- **`/friend-points`만 루트 레이아웃에 선언이 없다.** 파일 라우팅상 URL은 존재하나 Protected 가드가 없어, 화면 내부 RPC(`friend_points`)의 서버 권한에만 의존한다. F-43의 "가드 미선언 P1"과 일치하는 기록이며, 본 인벤토리는 이를 수정하지 않는다.

### 탭 레이아웃 `frontend/src/app/(tabs)/_layout.tsx`

- 탭 3개(홈·채팅·프로필) + `href: null` 숨은 탭 `/activities`(URL 직접 접근 가능).
- 미로그인 시 `/socialing-welcome`, active가 아니면 `/onboarding`으로 `<Redirect>`한다.

### Callback·초대·Redirect 공통

- 수동 딥링크 파싱(`Linking.getInitialURL` 등)은 없다. Expo Router 파일 경로가 곧 URL/딥링크이며, 구버전 호환은 레거시 Redirect 라우트로 구현돼 있다.
- OAuth 복귀: 웹은 `<PILOT_ORIGIN>/auth-callback`, 네이티브 브라우저 경로는 `dongnefriend://auth-callback`. 초대 링크는 `<origin>/friend-team-invite/<token>` 형태로 생성된다.
- PASS 복귀 전용 라우트는 없다. `/onboarding`(전화번호 변경 시 `/settings?section=phone`)에서 서버 상태 재조회로 재개한다. 결제 복귀만 `/payment-return?checkout=<id>` 전용 라우트를 가진다.
- 레거시 Redirect 전용 라우트 8개: `/discover`, `/discover-search`, `/activity-search`, `/connections`, `/conversations`, `/meetings`, `/joint-experience`, `/joint-requests` (RM-18의 8개와 일치). `/my-group`은 param 분기 Redirect 외에 홈 manage 화면을 직접 렌더링하는 기능 화면이라 Redirect 전용으로 분류하지 않는다. 조건부 Redirect: `/social?section=notices`, `/groups?view=invites`.

### 접근 권한 층위 주의

- 운영 라우트 7개의 권한 층위가 균일하지 않다. `/pilot-operations`(루트 역할 가드)와 `/moderation`(루트 admin 가드)만 라우트 층에서 막히고, `/content-admin`·`/market-admin`·`/experience-operations*`·`/experience-partners`는 루트에서는 ACT뿐이라 화면 내부 검사와 서버 RPC가 실질 게이트다. 서버 강제 여부는 UNKNOWN.
- PUB 라우트도 내부 분기가 있다: 초대 2종은 preview 공개 + 수락 시 active 요구, `/payment-return`은 uid + 웹 origin 일치 요구, experiences 2종은 비로그인 열람 시 데이터 노출 범위가 서버 정책에 달려 있어 UNKNOWN.
- 웹 전용 실질 동작은 `/content-admin`(명시 차단), `/payment-return`(웹 origin 조건), OAuth 웹 PKCE, PortOne 웹 CDN 로드뿐이다. 그 외 라우트 파일 자체의 플랫폼 분기는 없고, 분기는 feature/lib 내부에 있다. 즉 현행 웹은 모바일과 같은 67개 라우트 전체를 SPA로 서빙한다.

## 3. 라우트 전수 표

API 열은 라우트 파일과 직접 import 대상에서 전이 도달 가능한 대표 RPC·Edge Function·공급자다. 도달 가능이 마운트 시 전부 실행됨을 뜻하지 않는다. 모든 RPC는 Supabase 경유다.

| Route URL | 파일 경로 | 주요 기능 | 접근 권한 | 호출 API·외부 공급자 | 웹/모바일/공통 | Feature ID | 웹 목표 역할 | 유지·전환·폐기 검토 상태 |
|---|---|---|---|---|---|---|---|---|
| `/experiences` | `frontend/src/app/experiences/index.tsx` | 공개 체험 카탈로그 | PUB(무보호 선언, 내부 self 조회) | Supabase RPC experience_query/command 등, app_query:self | 공통 | F-46 | EXPERIENCE | UNDECIDED (OD-06/OD-19) |
| `/experiences/[id]` | `frontend/src/app/experiences/[id].tsx` | 프로그램 상세·신청·저장·공유 | PUB | Supabase RPC experience_*, program_exchange; Google Maps 외부 링크 | 공통 | F-46 | EXPERIENCE | UNDECIDED (OD-06/OD-19) |
| `/discover-search` | `frontend/src/app/discover-search.tsx` | 레거시 검색 Redirect 전용 | PUB(내부 active 분기) | app_query:self | 공통 | F-49 | UNKNOWN | LEGACY_REDIRECT_REVIEW |
| `/discover` | `frontend/src/app/discover.tsx` | discover-search 재export Redirect | PUB | app_query:self | 공통 | F-49 | UNKNOWN | LEGACY_REDIRECT_REVIEW |
| `/auth-callback` | `frontend/src/app/auth-callback.tsx` | OAuth 복귀 처리 → /onboarding | PUB | Supabase Auth exchangeCodeForSession; Google/Apple/Kakao(현행) | 공통(웹 PKCE/네이티브 코드) | F-01, F-06, F-49 | CALLBACK | KEEP_WEB (Kakao 분기는 RM-34 제거 후보) |
| `/socialing-welcome` | `frontend/src/app/socialing-welcome.tsx` | 비로그인 랜딩·소개, 로그인/가입 진입 | PUB | Supabase RPC socialing, socialing_invite_preview, app_query:self | 공통 | F-63 | INTRODUCTION | TRANSITION (유입 표면으로 재설계, OD-19) |
| `/reel-preview` | `frontend/src/app/reel-preview.tsx` | 가입 전 예시 둘러보기 4단계(정적) | PUB | 없음(로컬 asset) | 공통 | F-54 (RETIRED 참조) | EXPERIENCE | RETIRE_CANDIDATE (F-61 웹 체험과 별개) |
| `/socialing-invite/[token]` | `frontend/src/app/socialing-invite/[token].tsx` | 소셜링 팀 초대 랜딩·수락 | PUB(내부 active 분기) | Supabase RPC socialing(accept_link), socialing_invite_preview | 공통 | F-20, F-21, F-49 | INVITATION | TRANSITION (초대 계약 확정 후, OD-02/OD-19) |
| `/friend-team-invite/[token]` | `frontend/src/app/friend-team-invite/[token].tsx` | 친구 팀 초대 랜딩·수락, 계정 전환 감지 | PUB(내부 uid/active 분기) | Supabase RPC v15_team_invite_preview, v15_team_onboarding | 공통 | F-20, F-21, F-49 | INVITATION | KEEP_WEB (범위 OD-19) |
| `/payment-return` | `frontend/src/app/payment-return.tsx` | PortOne 결제 복귀 검증·폴링 | PUB(내부 uid+웹 origin 요구) | Edge pilot-payments; PortOne | 웹 전용(실질) | F-41 (RETIRED) | CALLBACK | RETIRE_CANDIDATE (D-08, RM-29) |
| `/onboarding` | `frontend/src/app/onboarding.tsx` | 가입/로그인 전체(OAuth·이메일 OTP·PASS·프로필·동의·초대 재개) | PUB | Supabase Auth, RPC pilot_access/social_profile/v15_team_*; Edge pilot-verification; PortOne PASS | 공통 | F-01~F-13, F-16, F-19~F-21 | SIGNUP | TRANSITION (전화 SMS OTP 신설·Kakao 제거·PASS 게이트 이동, 웹 이메일 OTP 채택과 범위 OD-19) |
| `/` | `frontend/src/app/(tabs)/index.tsx` | 홈(팀 상태·다음 행동) | TAB(!uid→welcome, !active→onboarding) | Supabase RPC friend_group/socialing/v15_team_*; Edge pilot-payments 도달 가능 | 공통→모바일 | F-59 | MOBILE_ONLY | MOBILE_ONLY_KEEP (Swift, 복수 팀 재설계) |
| `/social` | `frontend/src/app/(tabs)/social.tsx` | 채팅 목록·공동참여 요청 | TAB | Supabase RPC friend_group, joint_experience | 공통→모바일 | F-35, F-45, F-59 | MOBILE_ONLY | MOBILE_ONLY_KEEP |
| `/me` | `frontend/src/app/(tabs)/me.tsx` | 내 프로필·크레딧·이력, 운영 메뉴 진입 | TAB | Supabase RPC social_profile, friend_group, v15_team_* | 공통→모바일 | F-13, F-43, F-59 | MOBILE_ONLY | MOBILE_ONLY_KEEP |
| `/activities` | `frontend/src/app/(tabs)/activities.tsx` | 체험 카탈로그/공동참여(숨은 탭) | TAB | Supabase RPC experience_*, joint_experience | 공통 | F-45, F-46 | EXPERIENCE | UNDECIDED (OD-06/OD-19) |
| `/pilot-operations` | `frontend/src/app/pilot-operations.tsx` | 운영자 인증·도구 허브 | PILOT(pilotOrigin+운영 역할) | Supabase Auth MFA, RPC pilot_access/face_review/health/operations | 공통(웹 전제) | F-53, F-10 | OPERATIONS | UNDECIDED (OD-06, 웹 유지 후보) |
| `/moderation` | `frontend/src/app/moderation.tsx` | 관리자 검토(신고·이의·노쇼·결제 대사) | ACT+admin 중첩 | Supabase RPC app_query:moderation, app_command; Edge pilot-payments 도달 | 공통 | F-52, F-53 | OPERATIONS | UNDECIDED (OD-06) |
| `/content-admin` | `frontend/src/app/content-admin.tsx` | 콘텐츠 운영 데스크 | ACT+내부 서버 access RPC | Supabase RPC content_operation* | 웹 전용(명시 차단) | F-53 | OPERATIONS | UNDECIDED (OD-06) |
| `/market-admin` | `frontend/src/app/market-admin.tsx` | 마켓 실험 운영 | ACT+내부 access | Supabase RPC v7_market | 공통 | F-53 | OPERATIONS | UNDECIDED (OD-06) |
| `/experience-operations` | `frontend/src/app/experience-operations/index.tsx` | 프로그램 운영 목록 | ACT+내부 admin/partner 분기 | Supabase RPC experience_*, partner_business | 공통 | F-47, F-53 | OPERATIONS | UNDECIDED (OD-06) |
| `/experience-operations/[id]` | `frontend/src/app/experience-operations/[id].tsx` | 프로그램 운영 상세 | ACT+내부 분기 | Supabase RPC experience_*, partner_business | 공통 | F-47, F-53 | OPERATIONS | UNDECIDED (OD-06) |
| `/experience-partners` | `frontend/src/app/experience-partners.tsx` | 공급자 신청·운영, 권한 관리 | ACT+내부 role 분기 | Supabase RPC experience_partner, partner_business | 공통 | F-47 | OPERATIONS | UNDECIDED (OD-06) |
| `/friend-points` | `frontend/src/app/friend-points.tsx` | 크레딧 지갑·원장 | NONE(루트 미선언, 가드 없음) | Supabase RPC friend_points 등 | 공통→모바일 | F-43 | MOBILE_ONLY | MOBILE_ONLY_KEEP (가드 미선언 P1 기록) |
| `/socialing` | `frontend/src/app/socialing.tsx` | 팀 만들기·라운드 후보·투표 본화면 | ACT(active) | Supabase RPC socialing, v15_team_*, friend_group | 공통→모바일 | F-27~F-34 | MOBILE_ONLY | MOBILE_ONLY_KEEP (웹 투표는 OD-19 하위, 기본값 앱) |
| `/socialing-group/[id]` | `frontend/src/app/socialing-group/[id].tsx` | 소셜링 그룹 일상공유 조회 | ACT | Supabase RPC socialing_shares | 공통 | F-36/F-56 인접 | UNKNOWN | UNDECIDED (OD-06) |
| `/my-group` | `frontend/src/app/my-group.tsx` | 레거시 그룹 진입(param 분기 Redirect + 홈 manage 화면 직접 렌더링) | ACT | Supabase RPC friend_group/socialing/v15_team_*; Edge pilot-payments 도달 | 공통→모바일 | F-49, F-59 | MOBILE_ONLY | UNDECIDED (레거시 진입점 정리, RM-18 8개와 별개) |
| `/group/[id]` | `frontend/src/app/group/[id].tsx` | 4인 그룹 채팅·Moment·설정 | ACT | Supabase RPC group_moments 등, Realtime 채널 | 공통→모바일 | F-34~F-39 | MOBILE_ONLY | MOBILE_ONLY_KEEP |
| `/group-activity/[id]` | `frontend/src/app/group-activity/[id].tsx` | 그룹 약속 상세·피드백·크레딧 | ACT | Supabase RPC friend_commitment 등; Edge pilot-payments | 공통→모바일 | F-39, F-40 | MOBILE_ONLY | MOBILE_ONLY_KEEP (결제 분기 제거) |
| `/group-appointment/[id]` | `frontend/src/app/group-appointment/[id].tsx` | 약속 조율(장소·시간·동의) | ACT | Supabase RPC socialing_plan 등; Edge pilot-payments | 공통→모바일 | F-39, F-40 | MOBILE_ONLY | MOBILE_ONLY_KEEP (결제 분기 제거) |
| `/benefit-redemption` | `frontend/src/app/benefit-redemption.tsx` | 장소 혜택 교환 | ACT | Supabase RPC socialing_benefits | 공통 | F-44 | MOBILE_ONLY | UNDECIDED (OD-06) |
| `/friends` | `frontend/src/app/friends.tsx` | 친구 목록 | ACT | Supabase RPC activity 계열(matched friends) | 공통→모바일 | F-25 | MOBILE_ONLY | MOBILE_ONLY_KEEP |
| `/connections` | `frontend/src/app/connections.tsx` | 레거시 → /friends Redirect | ACT | 없음 | 공통 | F-49 | UNKNOWN | LEGACY_REDIRECT_REVIEW |
| `/friend-invites` | `frontend/src/app/friend-invites.tsx` | 받은 그룹 초대/번개 목록 | ACT | Supabase RPC app_query:invites, lightning_*; Edge transit-refresh | 공통 | F-21 인접, F-56 | INVITATION | UNDECIDED (OD-06) |
| `/conversations` | `frontend/src/app/conversations.tsx` | 레거시 → /social Redirect | ACT | 없음 | 공통 | F-49 | UNKNOWN | LEGACY_REDIRECT_REVIEW |
| `/activity-conversation/[id]` | `frontend/src/app/activity-conversation/[id].tsx` | 활동 기반 1:1 대화·약속 폼 | ACT | Supabase RPC friend_group, activity 계열 | 공통→모바일 | F-35, F-45 | MOBILE_ONLY | MOBILE_ONLY_KEEP |
| `/activity/[id]` | `frontend/src/app/activity/[id].tsx` | 활동 상세 | ACT | Supabase RPC experience_catalog | 공통 | F-46 | EXPERIENCE | UNDECIDED (OD-06/OD-19) |
| `/activity-search` | `frontend/src/app/activity-search.tsx` | discover-search 재export Redirect(ACT 하위) | ACT | app_query:self | 공통 | F-49 | UNKNOWN | LEGACY_REDIRECT_REVIEW |
| `/activity-history` | `frontend/src/app/activity-history.tsx` | 활동 이력 | ACT | Supabase RPC experience_*, lightning_*; Edge pilot-payments 도달 | 공통 | F-46, F-56 | MOBILE_ONLY | UNDECIDED (OD-06) |
| `/my-applications` | `frontend/src/app/my-applications.tsx` | 내 신청 상황 | ACT | Supabase RPC experience_*, lightning_*; Edge pilot-payments 도달 | 공통 | F-46, F-56 | MOBILE_ONLY | UNDECIDED (OD-06) |
| `/meetings` | `frontend/src/app/meetings.tsx` | 레거시 Redirect | ACT | 없음 | 공통 | F-49 | UNKNOWN | LEGACY_REDIRECT_REVIEW |
| `/meeting/[id]` | `frontend/src/app/meeting/[id].tsx` | 약속 상세 | ACT | Supabase app_query/app_command, Realtime | 공통→모바일 | F-39 | MOBILE_ONLY | MOBILE_ONLY_KEEP |
| `/meeting-proposal/[id]` | `frontend/src/app/meeting-proposal/[id].tsx` | 2인 제안 상세·예치 | ACT | Supabase RPC v7_proposal, friend_commitment; Edge pilot-payments | 공통→모바일 | F-40, F-45 | MOBILE_ONLY | MOBILE_ONLY_KEEP (결제 분기 제거) |
| `/propose` | `frontend/src/app/propose.tsx` | 약속 제안 작성(modal) | ACT | Supabase app_query/app_command | 공통→모바일 | F-39, F-45 | MOBILE_ONLY | MOBILE_ONLY_KEEP |
| `/direct-proposal` | `frontend/src/app/direct-proposal.tsx` | 1:1 직접 제안 | ACT | Supabase RPC v82_people, v7_proposal; Edge pilot-payments 도달 | 공통 | F-45/F-58 경계 UNKNOWN | UNKNOWN | UNDECIDED (OD-06) |
| `/joint-experience` | `frontend/src/app/joint-experience.tsx` | 레거시 → /activities Redirect | ACT | 없음(param 변환만) | 공통 | F-49 | UNKNOWN | LEGACY_REDIRECT_REVIEW |
| `/joint-requests` | `frontend/src/app/joint-requests.tsx` | 레거시 → /social Redirect | ACT | 없음 | 공통 | F-49 | UNKNOWN | LEGACY_REDIRECT_REVIEW |
| `/experience-session/[id]` | `frontend/src/app/experience-session/[id].tsx` | 체험 세션 후속 | ACT | Supabase RPC experience_*, friend_group | 공통 | F-45, F-46 | MOBILE_ONLY | UNDECIDED (OD-06) |
| `/availability` | `frontend/src/app/availability.tsx` | 만날 수 있는 시간 공유 | ACT | Supabase RPC experience_catalog 등 | 공통 | F-29/F-30 인접 UNKNOWN | UNKNOWN | UNDECIDED (OD-01/OD-06) |
| `/checkin` | `frontend/src/app/checkin.tsx` | GPS 체크인(modal) | ACT | Supabase app_query/app_command; expo-location | 공통→모바일 | F-42 | MOBILE_ONLY | MOBILE_ONLY_KEEP |
| `/payment` | `frontend/src/app/payment.tsx` | 참석 보증금 결제 화면(modal) | ACT | Supabase app_query/app_command; PortOne 도달 | 공통 | F-41 (RETIRED) | MOBILE_ONLY | RETIRE_CANDIDATE (D-08, RM-29) |
| `/dispute` | `frontend/src/app/dispute.tsx` | 보증금 이의제기 제출 | ACT | Supabase app_command:dispute | 공통→모바일 | F-40 | MOBILE_ONLY | MOBILE_ONLY_KEEP |
| `/lightning/[id]` | `frontend/src/app/lightning/[id].tsx` | 번개약속 상세 | ACT | Supabase RPC lightning_read/write | 공통 | F-56 | MOBILE_ONLY | UNDECIDED (OD-06) |
| `/groups` | `frontend/src/app/groups.tsx` | 내 그룹 목록 | ACT | Supabase RPC group_recruitment; Edge transit-refresh 도달 | 공통 | F-56 | MOBILE_ONLY | UNDECIDED (OD-06) |
| `/group-applications` | `frontend/src/app/group-applications.tsx` | 그룹 가입 신청 관리 | ACT | Supabase RPC group_recruitment | 공통 | F-56 | MOBILE_ONLY | UNDECIDED (OD-06) |
| `/group-recruitment/[id]` | `frontend/src/app/group-recruitment/[id].tsx` | 그룹 모집 상세 | ACT | Supabase RPC group_recruitment 등 | 공통 | F-56 | MOBILE_ONLY | UNDECIDED (OD-06) |
| `/group-recruitment-settings/[id]` | `frontend/src/app/group-recruitment-settings/[id].tsx` | 모집 설정·신청 검토 | ACT | Supabase RPC group_recruitment | 공통 | F-56 | MOBILE_ONLY | UNDECIDED (OD-06) |
| `/people` | `frontend/src/app/people.tsx` | 사람 탐색(범위 제한) | ACT | Supabase RPC v82_people, Realtime | 공통 | F-55 | MOBILE_ONLY | UNDECIDED (OD-06) |
| `/people-settings` | `frontend/src/app/people-settings.tsx` | 1:1 제안·공개 설정 | ACT | Supabase RPC v82_people, discovery_preferences | 공통 | F-12, F-55 | MOBILE_ONLY | UNDECIDED (OD-06) |
| `/social-action` | `frontend/src/app/social-action.tsx` | 호감 메시지/공동참여 상대 선택 | ACT(내부 자격 검사) | Supabase RPC friend_group, activity 계열 | 공통 | F-37, F-45 | MOBILE_ONLY | UNDECIDED (OD-06) |
| `/story` | `frontend/src/app/story.tsx` | 내 스토리 조회·삭제 | ACT | Supabase RPC social_story | 공통 | F-56 | MOBILE_ONLY | UNDECIDED (OD-06) |
| `/profile/[id]` | `frontend/src/app/profile/[id].tsx` | 타인 프로필·차단·신고 진입 | ACT | Supabase RPC social_profile; Storage profile-photos signed URL | 공통→모바일 | F-12, F-13, F-52 | MOBILE_ONLY | MOBILE_ONLY_KEEP |
| `/profile-edit` | `frontend/src/app/profile-edit.tsx` | 프로필 수정 | ACT | Supabase app_query/app_command, pilot_access 도달 | 공통→모바일 | F-13, F-15 | MOBILE_ONLY | MOBILE_ONLY_KEEP |
| `/photo-change` | `frontend/src/app/photo-change.tsx` | 사진 변경 | ACT | Supabase app_query/app_command, pilot_access 도달 | 공통→모바일 | F-16 | MOBILE_ONLY | MOBILE_ONLY_KEEP |
| `/activity-region` | `frontend/src/app/activity-region.tsx` | 활동지역 설정 | ACT | Supabase app_query/app_command; 위치 API | 공통→모바일 | F-19 | MOBILE_ONLY | MOBILE_ONLY_KEEP |
| `/notifications` | `frontend/src/app/notifications.tsx` | 알림 인박스·프로그램 공지 | ACT | Supabase app_query:notifications | 공통→모바일 | F-48, F-60 | MOBILE_ONLY | MOBILE_ONLY_KEEP |
| `/settings` | `frontend/src/app/settings.tsx` | 개인정보·안전·알림·계정 삭제·연락처 설정 | ACT | Supabase RPC contact_privacy, push_preview_preference 등; Auth/PASS 도달 | 공통 | F-07, F-24, F-48, F-60 | LEGAL_SUPPORT | TRANSITION (지원 표면 웹 공유 범위는 OD-19, 본기능은 모바일) |
| `/report` | `frontend/src/app/report.tsx` | 신고 제출 | ACT | Supabase app_command:report | 공통→모바일 | F-52 | MOBILE_ONLY | MOBILE_ONLY_KEEP |

## 4. 웹 목표 표면과의 간극 (2B-07 입력)

- **있는 것**: 소개/유입 랜딩 1개, 가입 1개, 초대 랜딩 2개, OAuth 콜백 1개, 운영 7개. D-09 표면의 골격은 존재하나 전부 Expo SPA 안의 공통 코드다.
- **없는 것**: ACQUISITION 전용 페이지, 약관·개인정보·지원 전용 페이지(LEGAL_SUPPORT), F-61 웹 체험(현행 `/reel-preview`는 폐기된 F-54의 참조 구현이며 실데이터 격리 계약 C-61이 없음), 전화 SMS OTP 가입 경로(F-04, 현행 Expo에 없음), 앱 핸드오프 전용 경로(C-62).
- **제거 후보가 섞인 것**: `/payment-return`·`/payment`(D-08), `/onboarding` 안의 Kakao 로그인(F-02)·이메일 OTP(F-03) 분기, `/reel-preview`(F-54).
- **분류 기준 주의**: UNDECIDED 보조면 라우트에 MOBILE_ONLY 역할을 붙인 것은 현행 기본값(매칭 본기능은 앱) 표기이며, OD-06에서 유지가 결정되면 웹 잔류 여부를 다시 열어야 한다. KEEP_WEB은 D-09 표면에 직접 속하고 현행 구현이 그 역할과 대체로 일치하는 라우트, TRANSITION은 역할은 확정됐으나 인증 수단·계약·표면 재설계가 필요한 라우트다.
- **결정 전 확정 금지**: EXPERIENCE 5개와 OPERATIONS 7개, UNDECIDED 29개의 웹 잔류 여부는 OD-06/OD-19 결정 사항이다. 웹 투표 허용도 OD-19 하위 항목이며 결정 전 기본값은 "웹은 가입·체험·초대까지, 매칭 본기능은 앱"이다.
- 레거시 Redirect 8개는 웹 유입 링크와 구버전 앱 링크를 분리해 RM-18 기준으로 검토해야 하며, 본 인벤토리는 어느 쪽인지 확정하지 않는다. `/my-group`은 association 경로에 포함된 기능 화면이라 링크 검토 시 Redirect로 취급하면 안 된다.
