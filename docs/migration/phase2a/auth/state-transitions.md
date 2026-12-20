# 상태 전이 및 접근 권한표 (2A-02)

> 기준선 `77a5fef`. 규칙 ID는 [rules.json](rules.json) 참조. AS-IS는 실제 유효 구현,
> TO-BE는 확정 결정(D-04/D-05/D-11)과 03 권한 등급 기준이며 미결정은 OD에 연결했다.

## 1. 현행 상태 전이 (AS-IS)

계정 상태의 정본은 `public.private_user_data.status`
(`PENDING`/`ACTIVE`/`RESTRICTED`/`DELETION_REQUESTED`)와 완료 시각 필드
(`terms_at`/`identity_at`/`face_at`)의 조합이다. 목표 권한 등급
(`anon → authenticated → user → user+PASS`, 03 §2)에 대응하는 등급 개념은 현행 서버에 없고,
사실상 `authenticated`(가입 미확정) vs `active()` 단일 불리언의 이진 구조다(AUTH-019/057).

```text
비인증(anon)
  │  OAuth(Kakao/Apple/Google) · 이메일 OTP(로컬 전용) 인증 성공
  │  → Supabase auth user 생성 + 세션 발급 + 가입 의도 로컬 기록 (AUTH-002/014)
  ▼
인증·가입 미완료 (private_user_data 행 없음 또는 PENDING)
  │  terms 액션: 행 생성 + terms_at (AUTH-024) ── 파일럿은 버전 동의 별도 (AUTH-064)
  │  PASS: PENDING + identity_at null + 현 정책 버전 동의일 때만 시도 가능 (AUTH-038)
  │        완료 시 identity_at + identity_verifications 행 + 전화 다이제스트 (AUTH-044/045)
  │  얼굴: PASS 선행 강제, 운영자 검토 후 face_at (AUTH-050)
  │  save_profile: identity_at+face_at 필수, 성공 시 ACTIVE 전이 (AUTH-025/026/059)
  ▼
가입 완료·PASS 완료 (ACTIVE + active()=true)   ← 현행에서 가입 완료와 PASS 완료는 분리 불가
  │  신고 검토 RESTRICT 결정 또는 Apple 연결 해제(타 identity 없음) → RESTRICTED (AUTH-075)
  │  delete_request → DELETION_REQUESTED (삭제 실행·유예·취소 없음, AUTH-030/074)
  ▼
제한·정지·탈퇴 (active()=false, 해제 경로 없음)
```

흐름별 요지:

- **가입 의도**: login/register 이진, uid+session_id 바인딩 24시간 로컬 기록. 서버는 의도를 모르므로
  게이트는 클라이언트 UI 제한일 뿐 서버 강제가 아니다(AUTH-001~004). 재개는 서버 상태(self 조회)
  기준이라 기기 변경에도 유지되지만 의도는 재개되지 않는다(AUTH-023).
- **공급자 인증**: Google 네이티브 ID 토큰, Apple iOS nonce 쌍, Kakao/Android Apple 브라우저 PKCE,
  웹 PKCE+origin 허용목록. 이메일 OTP는 로컬 전용 노출. 전화 OTP는 부재(AUTH-005~013).
- **계정 생성·연결**: auth user는 첫 인증 시 생성(로그인 의도 포함), 앱 회원 레코드는 terms에서
  지연 생성. 수동 연결 금지·연결 UI 부재, 자동 연결 정책은 운영 UNKNOWN(AUTH-014/015).
- **세션**: 네이티브 SecureStore 청크 저장, 웹 브라우저 기본 저장소, autoRefresh+포그라운드 갱신,
  계정 전환 시 전 캐시 격리. 로그아웃은 현재 기기 세션만 종료(AUTH-016~018/029).
- **JWT 검증**: RPC는 authenticated grant+`auth.uid()`+액션별 게이트. Edge는 전 함수
  `verify_jwt=false`로 함수 내 `getUser` 검증+익명 거부 후 service_role RPC에 actor를 넘긴다.
  FastAPI는 Origin+Bearer 검증. RLS는 직접 테이블 접근을 사실상 차단한다(AUTH-019~022/034).
- **PASS 시도**: 서버 발급·계정당 1행·15분 만료·멱등 재시작. 완료 확정은 서버 PortOne 룩업만
  신뢰하고 클라이언트 값은 읽지 않는다. 실패 시 시도 삭제, pending은 유지(AUTH-035~037/040~043/053).
- **동의**: 버전 단위 기록이 실운영 게이트, 레거시 terms는 무검증. 재동의 강제는 부분적(AUTH-063~069).

## 2. `active()` 권한 조건 분해

최종 정의: `infrastructure/supabase/migrations/202612020002_identity_discovery.sql:15-27`
(이후 재정의 없음, 전수 grep 확인). `exists(private_user_data u join profiles p)` 위의 AND 9조건이며,
PASS·얼굴·프로필 완성·연령·계정 상태를 하나의 불리언으로 뭉갠다(AUTH-027/057).
어느 조건이 부족한지 반환하지 않는다(AUTH-060).

| # | 조건 | 원천 데이터 | 분류 | D-04/C-50 대응 |
|---|---|---|---|---|
| 1 | `u.status='ACTIVE'` | private_user_data.status | 계정 상태 | 가입 확정(user 등급)+제한 플래그로 분리 필요. 현행 ACTIVE 전이 자체가 PASS+얼굴 뒤(AUTH-059) |
| 2 | `u.terms_at is not null` | 약관 동의 시각 | 동의 | 동의 버전 기록(C-66)과 별개 축. 정책 버전 동의는 `v12_allowed`가 추가 검사 |
| 3 | `u.identity_at is not null` | PASS 완료 시각 | PASS | user+PASS 등급 조건 |
| 4 | `u.face_at is not null` | 얼굴 확인 시각 | 얼굴 | OD-03: 등급 포함 여부 미결정 |
| 5 | 만 나이 >= `app_config.min_age`(기본 19) | birth_date, Asia/Seoul 오늘 | 연령 | PASS 생일 기반, 매 호출 재계산. birth_date null이면 거짓 |
| 6 | identity_verifications 행 존재 (verified_at=identity_at, mock은 mock 환경에서만) | identity_verifications | PASS 실공급자 | mock 신원 무효화. `v12_member`는 provider='portone_v2'까지 요구 |
| 7 | face_verifications 행 존재 (photo_path 일치, verified_at=face_at, mock 조건 동일) | face_verifications, profiles | 얼굴 실검토 | 사진 교체 시 자격 상실 |
| 8 | profiles 행 존재 (join) | profiles | 프로필 완성 | save_profile이 PASS+얼굴을 요구하므로 사실상 조건 3·4의 후행 |
| 9 | private_user_data 행 존재 | private_user_data | 가입 개시 | terms 액션에서 생성 |

상위 합성 게이트: `v12_member` = 파일럿 승인 + `active()` + 실 provider 쌍,
`v12_allowed(capability)` = 스위치 + `v12_member` + 현 정책 버전 동의(AUTH-058).
현행 매칭 자격은 PASS만이 아니라 파일럿 승인·얼굴·정책 동의·매칭 스위치까지 요구한다.

의존 호출자 (A1 edges 기준, STATIC): `function:app_private.active(uuid)` 직접 호출
**189 edge / 고유 호출자 157개**. 도메인별(복수 도메인 호출자는 중복 계상, 합계 185): Legacy 56, Unclassified 53,
Team Matching/Group 21, Credit/Commitment/Check-in 15, Team Formation/Invitation 8,
Web/Operations 8, Notification 8, Chat/Media 7, Profile/Privacy 6, Auth/Identity/Consent 3.
대표 호출자: Formation `rpc:public.v15_team_onboarding(text, jsonb)`,
Matching `rpc:public.socialing(text, jsonb)`, Chat `rpc:public.can_read_group_chat(uuid)`,
Profile `rpc:public.social_profile(text, jsonb)`, `function:app_private.v12_member(uuid)`.
`v12_member` 호출자 고유 7개, `v12_allowed` 호출자 고유 10개.
RLS 정책의 간접 의존 전수는 A1 function_call edges 범위 밖이라 UNKNOWN이다
([unresolved.md](unresolved.md)).

D-04 충돌 지점:

1. 가입 단계: PASS 자격이 PENDING+미인증으로 제한(AUTH-038)되고 ACTIVE 전이가 PASS+얼굴+프로필
   뒤(AUTH-059)라 "전화 가입 확정 후 매칭 전 PASS" 순서가 현행 전이로 표현 불가.
2. Formation 단계: `active()` false면 팀 생성/초대/수락 RPC가 차단되어 PASS 전 Formation 허용
   (OD-03 결정 대상)이 현행 게이트로는 불가능. 조건 초안(draft) 개념도 없음.
3. 매칭 단계: 라운드 진입 시점의 양쪽 PASS 검사가 없고, 가입 시점 완료+파일럿 승인+얼굴+스위치가
   합성 강제(AUTH-058/061). 목표 게이트보다 넓고 위치가 다름.

## 3. 상태×기능 접근 권한표

판정 방법과 한계: AS-IS는 도메인 대표 진입점 1~2개의 최종 유효 정의로 판정했다. 전수 RPC
(수백 액션) 검사는 하지 않았으므로 대표 진입점과 다른 게이트를 쓰는 하위 액션이 있을 수 있다.
클라이언트 게이트(Expo는 active+파일럿 동의가 아니면 온보딩 화면 유지, Swift는 서버 미연동)는
서버 판정과 별개다. TO-BE 등급은 `anon → authenticated → user → user+PASS`이며
제한/삭제유예는 accountState 플래그(C-50)다.

### AS-IS (서버 강제 기준, 대표 진입점)

| 기능 (대표 진입점) | 비인증 | 인증·가입미완료 | 가입완료·PASS미완료 | 가입완료·PASS완료 | 제한·정지·탈퇴 |
|---|---|---|---|---|---|
| 프로필 (save_profile / can_read_profile) | 불가 (RPC authenticated 전용) | 부분 가능: identity+face 완료 후에만 저장 가능; 본인 조회는 인증만으로 가능 | 상태 자체가 없음 — PASS 없이는 저장·ACTIVE 전이 불가 | 가능 (active) | 저장 불가 (상태 검사 PENDING/ACTIVE만); 본인 조회는 상태와 무관하게 가능 |
| 친구 초대 (v15_team_onboarding / preview) | 미리보기만 가능 (anon grant, 상태/만료만) | 불가 (active 요구) | 불가 | 가능 | 불가 (발신자 제한 시 미리보기도 unavailable) |
| Team Formation (v15_team_onboarding accept / socialing start_team) | 불가 | 불가 | 불가 | 가능 (start_team은 v12_allowed matching까지 요구) | 불가 |
| Team Matching (socialing round_choices / friend_group) | 불가 | 불가 | 불가 | 조건부 가능: active + v12_allowed(파일럿 승인+현재 버전 동의+스위치) | 불가 |
| 채팅 (app_command send_message / friend_room) | 불가 | 불가 (active 게이트) | 불가 | 가능 (그룹 멤버 등 추가 조건) | 불가 |
| 지갑·크레딧 (friend_points) | 불가 | 불가 | 불가 | 가능 (잔액 조회 포함 전부 active) | 불가 — 잔액 조회도 차단 |
| 미디어 (group_moments) | 불가 | 불가 (config 조회는 enabled=false) | 불가 | 가능 (그룹 가시성 추가 조건) | 불가 |
| 계정 관리 (delete_request / pilot_access consent) | status 조회만 (정책 버전·URL) | 가능: 동의, 탈퇴 요청, 이메일 수신 철회 | 가능 (동의·탈퇴) | 가능 | 부분: 탈퇴 요청 재호출 가능, 동의는 거부, 제한 해제 수단 없음 |

근거 경로: save_profile `202612170162:12-13,45-47`, can_read_profile `202612070043:138-144`,
초대 `202612160156:43,80`·preview `:11-36`·anon grant `202612150133:178`,
start_team `202612150140:283,300-304`·`202612170160:5-9`,
round_choices `202612150140:283,335-340`, friend_group `202612100092:152-161`,
send_message `202612130124:152-160`, friend_points `202612110103:198`,
group_moments `202612150141:85-110`·래퍼 `202612160150:38-50`,
delete_request `202612130124:152-157`, consent `202612100092:93-100`
(마이그레이션 파일명은 `infrastructure/supabase/migrations/` 아래 날짜 접두사로 특정된다).

### TO-BE (확정 요구 기준; 미결정은 '미결정' 표기)

| 기능 | 비인증(anon) | 인증·가입미완료(authenticated) | 가입완료·PASS미완료(user) | 가입완료·PASS완료(user+PASS) | 제한·정지·탈퇴(accountState) |
|---|---|---|---|---|---|
| 프로필 | 불가 | 부분 가능 (가입 확정 전 부분 저장, C-11) | 가능 | 가능 | 조회/수정 범위 미결정 (C-71) |
| 친구 초대 | 미리보기 가능 (C-08 anon) | 미결정 (OD-03) | 미결정 (OD-03) | 가능 | 불가 (추정 — C-50/C-71 확정 필요) |
| Team Formation | 불가 | 미결정 (OD-03) | 미결정 (OD-03; 단 팀 조건 draft·승인은 user로 확정, C-20/C-53) | 가능 | 불가 (추정) |
| Team Matching | 불가 | 불가 | 불가 — 라운드 진입 시 양쪽 PASS 서버 강제 (D-04, C-20 enterRound) | 가능 | 불가 |
| 채팅 | 불가 | 불가 (그룹 전제) | 그룹 도달 불가하므로 사실상 불가; 계약 등급 user (C-28) | 가능 | 미결정 (기존 그룹 접근 범위 C-71) |
| 지갑·크레딧 | 불가 | 불가 | 가능 (C-41 user, 잔액·원장 조회) | 가능 | 미결정 (잔액 조회 허용 여부 — 현행은 차단) |
| 미디어 | 불가 | 불가 | 그룹 전제라 사실상 불가; 계약 등급 user | 가능 | 미결정 |
| 계정 관리 | 불가 (정책 조회 C-66은 authenticated/user) | 가능 (동의 C-66, 가입 확정 C-12) | 가능 (삭제 C-23, 제한 조회 C-71) | 가능 | 가능해야 함 (이의제기 C-71, 삭제 상태 조회) — 세부 미결정 |

PASS 이전 Formation 허용 범위(프로필/초대/수락/선택/팀 조건 초안 각각), 얼굴 게이트의 등급
포함 여부와 PASS 순서, 미성년 판정 후 계정 상태는 OD-03에서 Phase 2B에 결정한다.
임의로 확정하지 않았다.

### 현행 제한·정지·탈퇴 구현 존재 여부

- 계정 상태 플래그: 있음 (status 4종, AUTH-075).
- 제재: 신고 검토 RESTRICT 전이만 있음. 기간·사유 분류·해제·이의제기 없음.
- 삭제 유예: 없음. DELETION_REQUESTED는 즉시 차단 플래그이며 유예·취소·실행 워커 없음(AUTH-074).
- 세션 폐기: Apple 연결 해제 시에만 auth.sessions 삭제. 제한/탈퇴 요청 시 세션 유지.
- 운영자 자격도 제한/탈퇴 상태면 상실한다.
