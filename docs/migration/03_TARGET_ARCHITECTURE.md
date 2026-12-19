# 03. 목표 아키텍처

> 기준선: main `b28752f7cfd02a72382d5dc63666a383e630fe72` (PR #46 merge, 2026-12-20 00:45 KST).
> 이 문서군은 Expo → SwiftUI 전환 감사 산출물이다. 관측 사실 / 추론 / 설계 제안 / Owner Decision을 구분해 표기한다.
> ID 체계: 기능 `F-`, 계약 `C-`, 기술부채 `TD-`, 삭제 후보 `RM-`, 작업 `T-`, Owner Decision `OD-`.

## 1. 초기 가설 검증

| 가설 | 판정 | 근거 |
|---|---|---|
| SwiftUI가 유일한 정식 모바일 클라이언트 | **채택** (사용자 확정 방향) | Expo는 전환 완료까지 참조 구현으로 동결 |
| Supabase Auth가 인증·세션 | **채택** | Expo가 이미 PKCE+SecureStore로 사용 중. Swift는 Keychain 저장+계정 격리 규칙 포팅(TD-014) |
| PostgreSQL/RPC/RLS가 데이터·트랜잭션 중심 | **채택** | deny-by-default RLS 222테이블, definer RPC 129개, 돈 무결성 장치 실재([02 §5.2](02_CODEBASE_AUDIT.md)). 재작성 근거 없음 |
| Edge Functions는 서버 전용·외부 공급자 연동 | **채택** | PortOne/Apple/스토리지/푸시 워커가 이미 이 경계에 있음. 단 Origin 차단은 pilot-payments 브라우저 액션뿐이며 네이티브용으로 분리한다(TD-018, C-32) |
| FastAPI는 AI 추론·AI 관련 서비스 | **조건부 채택** | EP-04~EP-06만 실사용, 호출자는 보조면. OD-11 결정 전에는 확장 금지. 프로덕션 배포 경로 신설이 전제 |
| Expo 동결 참조 구현 | **채택** | dead code가 거의 없고 계약 정본(zod)이 Expo에 있음(TD-016). 제거 전제는 [04](04_REMOVAL_MANIFEST.md) RM-28 |

백엔드 전면 재작성이나 신규 프레임워크 도입은 제안하지 않는다. 필요성과 비용 대비 효과가 입증된 항목이 없고, 현 구조의 보안 자세(RLS deny-by-default, definer search_path 고정, mock 이중 게이트, 원장 dedupe)는 재작성으로 잃을 자산이다. 바꾸는 것은 계약의 타입 안전성, 네이티브 인증 경계, 푸시 전송 경로, Swift 서비스 계층이다.

## 2. 시스템 컴포넌트와 책임 경계

```text
SwiftUI 앱 (유일한 정식 모바일 클라이언트)
 ├─ Supabase Auth (PKCE, Keychain 세션)
 ├─ PostgREST RPC: public.* SECURITY DEFINER (타입 계약 층 경유)
 ├─ Realtime: invalidation 전용 구독 (messages id/group_id, revision 테이블)
 ├─ Edge Functions: 본인인증/결제/사진/교통 (Bearer 인증, Origin은 웹 전용)
 └─ FastAPI: AI 해석만 (OD-11 채택 시, Bearer 인증)
최소 웹 표면: auth-callback, payment-return, 초대 랜딩, association 파일, 약관/개인정보/지원 (OD-19)
PostgreSQL: app_private 스키마(사용 권한 회수) + 트리거 불변조건 + pg_cron 18
Edge 워커: push-dispatch(APNs), transit-refresh, 결제/사진 정리 (Vault secret + heartbeat)
외부 공급자: PortOne(본인인증/결제), Apple(로그인/알림/revoke), Google(로그인; Kakao는 2026-12-18 결정으로 제외, 기존 계정 이관은 OD-05), Kakao Map, APNs
Expo: 동결 참조 구현 (계약 정본, 회귀 테스트, 웹 표면 임시 호스트)
```

책임 경계 원칙:
- **비즈니스 규칙의 정본은 DB다.** 상태 전이, 정족수, 예치/반환, 연령 게이트는 RPC/트리거가 강제하고 클라이언트는 표시와 입력만 담당한다. Swift 로컬 플래그(미성년 기록 등)로 강제하지 않는다(TD-008).
- **클라이언트는 테이블을 직접 조회하지 않는다.** Expo의 패턴(RPC + invalidation 전용 realtime + 컬럼 grant)을 그대로 따른다. 새 직접 grant/정책을 임의로 추가하지 않는다.
- **서버 전용 작업과 공급자 비밀은 Edge에만 둔다.** service-role 키는 Edge `_shared/http.ts` 경계 밖으로 나가지 않는다. FastAPI는 사용자 JWT로만 동작하는 현 경계를 유지한다.
- **웹은 제품이 아니라 경계면이다.** 콜백/복귀/초대/법적 페이지만 담당하고 제품 기능을 웹에 중복 구현하지 않는다(OD-19에서 전체 웹 유지로 결정하면 이 원칙을 개정한다).

## 3. Swift 모듈 및 서비스 계층

현 `OnboardingService` 단일 프로토콜(23메서드, 동기 4개, 전체 모델 전달, 오류 6-case, 세션 없음)은 폐기하고 도메인별 서비스로 나눈다(TD-004). 화면(UI)은 유지·재사용하되 서비스 경계만 교체한다.

| 계층 | 구성 | 규칙 |
|---|---|---|
| App | `ReelApp`, 라우터(딥링크 전 phase 처리), 세션 복원 | phase 전이는 세션 상태의 파생값. 딥링크는 큐에 보관 후 적절한 phase에서 소비(TD-007) |
| Feature UI | 온보딩/팀/홈/채팅/프로필 등 화면 | 뷰는 서비스 프로토콜만 호출, 모델 전체를 서비스에 넘기지 않음 |
| Domain services | `AuthService`, `IdentityService`, `ProfileService`, `InviteService`, `TeamService`, `MatchingService`, `ChatService`, `CommitmentService`(약속/예치/체크인), `PushService`, `SafetyService` | 전부 `async throws`, DTO 입출력, 취소 전파 |
| Contract layer | RPC 액션별 Codable 요청/응답 + 검증 | Expo zod 스키마를 정본으로 포팅(TD-016). 액션 문자열은 계약 층 안에만 존재 |
| Transport | Supabase Swift 클라이언트 또는 REST 직접 호출, Edge/FastAPI HTTP | 토큰 주입, 재시도/백오프, 멱등 키, 타임아웃 일원화 |
| Session/cache | Keychain 세션, 계정 격리 캐시 | 쿼리 키 `[uid, scope, …]`, 계정 전환/차단/개인정보 리비전 시 전체 삭제(TD-014) |
| Demo | `Demo*Service` 구현체 일체 | `#if DEBUG \|\| REEL_DEMO` 격리 유지, 별도 bundle id, Release 배제 CI 검사 유지 |

오류 체계(제안): `AppError`를 인증 만료/권한/검증/충돌(상태 전이 불가)/rate-limit/네트워크/취소/서버로 분류하고, 화면 문구는 분류별로 분리한다. `CancellationError`는 오류로 표시하지 않는다(TD-010). 서버 오류 코드(RPC가 반환하는 구조화 코드)를 계약 층에서 이 체계로 매핑한다.

세션: Supabase Auth PKCE, refresh token은 Keychain, 앱 재시작 시 복원, 가입 진행 상태는 서버 상태(가입 의도 바인딩)에서 재개한다. bundle id 승계 시(OD-18 권장안) 기존 Expo 세션 승계 가능 여부를 실측하고, 불가능하면 재로그인 안내를 명시한다.

## 4. API Contract Matrix (C-01~C-49)

C-01~C-23은 현 `OnboardingService` 23메서드에 대응하고, C-24~C-49는 신규로 필요한 계약이다. REQUIRED 기능은 전부 대응 계약을 가지며(F-16→C-37, F-19→C-38, F-24→C-39, F-25→C-40, F-43→C-41, F-45→C-42, F-59→C-43, F-60→C-44), UNDECIDED 보조면(F-44/F-46/F-47/F-55/F-56)도 채택 시 계약 없이 시작하지 않도록 C-45~C-49를 미리 정의했다. Auth 표기: `anon`=비인증 허용, `user`=인증 사용자 JWT, `aal2`=2단계 인증, `worker`=워커 secret.

| Contract ID | Domain | Swift Method (목표) | Existing Endpoint/RPC | Target Contract | Auth | Gap | Action |
|---|---|---|---|---|---|---|---|
| C-01 | 인증 | `AuthService.signIn(provider)` | Supabase `signInWithIdToken` google/apple (Expo `oauth-native.ts:53,77`) | 동일 + 기존가입 여부/가입 의도 반환. Kakao 제외 결정(`OnboardingModel.swift:8`), 기존 Kakao/이메일 계정 이관은 OD-05 | anon→user | Bool 의미·세션 계약 없음 | 계약 정의 후 구현 (T-018a) |
| C-02 | 전화 OTP | `IdentityService.sendPhoneCode(phone)` | 없음 (이메일 OTP만) | 전화 경로는 REQUIRED(`OnboardingModel.swift:36-38`). Supabase SMS 최소 6자리와 UI 4자리 충돌 해소 선행: 6자리 UI 변경 또는 커스텀 OTP(시도/만료 제한) 중 OD-05에서 택1 | anon | 계약 부재, 자리수 충돌 | OD-05 설계 확정 후 구현 (T-018b) |
| C-03 | 전화 OTP | `IdentityService.checkPhoneCode(code)` | 없음 | 시도 제한/만료/재전송 간격 포함. 자기신고 생일과 결합해 19세 보증 방법(OD-03)을 서버가 강제 | anon | 계약 부재 | 동상 |
| C-04 | 본인인증 | `IdentityService.verifyIdentity()` | Edge `pilot-verification` + RPC `pilot_identity`, mock `mock_identity` | 서버 발급 검증 토큰 기반. 클라이언트 값(age/gender/phone) 신뢰 금지(TD-005) | user | 토큰 없는 `PassIdentity` | 계약 재설계 (T-018b) |
| C-05 | 얼굴 검증 | `IdentityService.checkFace(photo)` | `pilot_face_review` 운영자 검토, mock `mock_face` | 운영자 검토 상태 조회 계약이 기본안. 자동 판정은 결정된 바 없으므로 OD-03에서 채택 시에만 신설 | user/aal2(검토자) | 자동 판정 계약 부재 | OD-03 설계 확정 후 구현 (T-018b) |
| C-06 | 연락처 회원 조회 | `InviteService.lookupMembers(phones)` async | 없음 (지인 차단은 `contact_privacy`) | opt-in 회원만 반환(`OnboardingService.swift:52`), 해시 비교+rate-limit 전제. 동기→async | user | 열거 위험, 계약 부재 | 신설 (T-020b) |
| C-07 | 초대 발송 | `InviteService.sendInvites(targets)` | `v15_team_onboarding` invite (링크 토큰 방식) | 다중 초대 ≤5, 회원=Push/비회원=SMS 링크 분기, 3분 재전송 서버 강제(2026-12-18~19 결정) | user | 의미 상이 | 신설/확장 (T-020b) |
| C-08 | 초대 조회 | `InviteService.previewInvite(token)` async | anon `v15_team_invite_preview` (상태/만료만) | 동일 + 초대자 표시 정보 범위 확정. 동기→async | anon | 동기 메서드 | 계약 확장 (T-020a) |
| C-09 | AI 사진 | `ProfileService.makeAIPhotos(photo)` | 없음 | REQUIRED(2026-12-18 요청): 얼굴 불변 변환, 동일성 비교로 달라진 결과 폐기+폐기 수 보고, AI 표기, 원본 보존. 공급자/임계는 OD-07/OD-11 | user | 서버 파이프라인 부재 | 신설 (T-018c, 공급자 확정 선행) |
| C-10 | 관심사 통계 | `ProfileService.interestPeople(ids)` async | 없음 | 실수치 집계 계약 또는 표시 제거. 가짜 수 표시 금지. 관심사 178 카탈로그 서버 확장 포함(OD-07) | user | 계약 부재 | 신설 (T-018c) |
| C-11 | 프로필 저장 | `ProfileService.saveProfile(dto)` | `save_profile` + 위치 액션 (`app-contract.ts:48`) | DTO 분리(전체 모델 전달 금지), 선택정보/사진/지역 분리 저장. 선택정보 스키마·공개 범위는 OD-07 | user | 선택정보 저장소 없음 | 계약 확장 (T-018c) |
| C-12 | 가입 확정 | `AuthService.completeRegistration(dto)` | 없음 (terms/mock_identity/mock_face/save_profile/set_location 분리 액션) | 원자적 가입 확정 RPC 신설 또는 분리 액션 순서·멱등 계약 명문화 | user | 원자성 없음 | 설계 결정 후 구현 (T-014) |
| C-13 | 초대 수락 대기 | `InviteService.acceptances()` 스트림/폴링 | `v15_team_onboarding status` 5초 폴링 | invite id/상태 + 수락자 목록(초대자 선택 전제). 푸시+재연결 복원 포함 | user | 다중 수락자 의미 없음 | 신설/확장 (T-020b, T-021) |
| C-14 | 팀원 선택 | `TeamService.chooseTeammate(id)` | 없음 | 수락자 중 1명 선택(2026-12-19 결정), 미선택자 통지·만료·taken 경합 포함 | user | 계약 부재 | 신설 (T-021) |
| C-15 | 초대 응답 | `InviteService.answerInvite(token, accept)` | `v15_team_onboarding` accept/decline | 수락=선택 대기(바로 팀 아님), 거절/만료 상태 포함 | user | 의미 상이 | 확장 (T-020a) |
| C-16 | 선택 대기 | `InviteService.waitForChoice(token)` | 없음 | 초대자 선택 결과 대기, 타임아웃/미선택 통지 포함 | user | 계약 부재 | 신설 (T-021) |
| C-17 | 팀 프로필 | `TeamService.saveTeamProfile(dto)` | 없음 | 팀 이름/소개 저장. 저장소 신설 vs 흡수는 OD-09 | user | 저장소 없음 | OD-09 설계 후 구현 (T-022) |
| C-18 | 팀원 일정 | `TeamService.teammateDays()` | 일반 availability만 존재 | "팀원이 고른 날" 조회 계약 또는 plan 모델에 흡수 | user | 정확 계약 부재 | OD-01/OD-09 후 설계 |
| C-19 | AI 활동 추천 | `MatchingService.activityIdeas()` | 없음 | REQUIRED(2026-12-19 요청, 서버 구현): 두 사람 관심사 분석, 최우선 추천을 입력 예시로 재사용, 실패 시 기본 목록 폴백. 모델/데이터 범위는 OD-11 | user | 계약 부재 | 신설 (T-023) |
| C-20 | 팀 plan/매칭 신청 | `MatchingService.submitApplication(dto)` | `socialing` start_team/confirm/revise | 팀 plan 단일 제출(되는 날·활동·대략 장소, 수정 시 재제출). 각자 조건 제출(F-29)은 폐기 명세라 이 계약으로 흡수하지 않음 | user | 의미 상이 | 재설계 (T-023) |
| C-21 | 대기 추정 | `MatchingService.expectedWait()` | rematch waitHours (재추천 대기) | 매칭 ETA 계약: 추정 불가 시 nil 반환해 화면에서 숨김(2026-12-19 요청). 고정값 표시 금지 | user | 의미 상이 | 신설 (T-025) |
| C-22 | 팀원 프로필 | `TeamService.teammateProfile()` | 없음 (일반 프로필 조회는 존재) | 공개 범위 동의(F-12) 적용 조회 계약 | user | 전용 계약 부재 | T-021에서 기존 조회 재사용 검토 |
| C-23 | 계정 삭제 | `AuthService.deleteAccount()` async throws | `delete_request` (`app-contract.ts:43`) | 확인/유예/Apple revoke(TD-022) 포함 async 계약. 동기 no-op 폐기 | user | 동기·무오류 메서드 | 재설계 (T-019) |
| C-24 | 세션 복원 | `AuthService.restoreSession()` | Expo SecureStore 세션 | Keychain 세션 + 가입 의도 재개 + 계정 격리 캐시 초기화 | user | Swift 부재 | 신설 (T-017) |
| C-25 | 딥링크 라우팅 | 라우터 전 phase 처리 | app-links 9경로, 구버전 리다이렉트 8개 | 유니버설 링크 + 구버전 경로 호환 계층, welcome 외 소실 제거 | anon/user | Swift `reel://`만 | 신설 (T-017) |
| C-26 | 푸시 등록 | `PushService.register(apnsToken)` | `reconcile_push_installation`, `push_installations` | APNs 토큰 형식, revision fence, 목적지 허용목록 검증 유지 | user (사전 조정은 anon, TD-021 검토) | Expo 토큰 전제 | 재설계 (T-030) |
| C-27 | 매칭 탐색/배정 | `MatchingService.searchState/matchResult` | `socialing` 라운드 RPC군 | 불투명 탐색 상태(탐색 중/배정/만료), 배정 시 그룹+공통 날짜 개설, 결과 푸시. 상호 동의·사진 비공개 보장은 OD-01 설계대로 서버가 강제 | user | Swift 화면·계약 부재, 라운드 투표와 의미 상이 | 재설계 (T-024, T-025) |
| C-28 | 그룹 채팅/Moment | `ChatService` + Edge `group-moments` | `app_query('chat')`, `group_moments`, realtime invalidation | 동일 계약 재사용, 초안 영속·업로드 재개 포함 | user | Swift 부재 | 포팅 (T-027a, T-027b) |
| C-29 | 약속/동의 | `CommitmentService.propose/consent` | commitments RPC군 (마이그레이션 137, 142) | 최신 버전 4인 동의, 변경 시 동의 초기화 | user | Swift 부재 | 포팅 (T-028a) |
| C-30 | 크레딧 예치/반환 | `CommitmentService.deposit/dispute` | `friend_commitment`, `v15_escrow`, 원장 `friend_points` | 20C 예치/반환/몰수/이의, dedupe 멱등 | user | Swift 부재 | 포팅 (T-028b) |
| C-31 | GPS 체크인 | `CommitmentService.checkIn(location)` | checkin RPC, `checkin_challenges` | 창/반경/정확도 규칙 서버 강제 | user | Swift 부재 | 포팅 (T-028c) |
| C-32 | 네이티브 인증 경계 | 전 Edge/FastAPI 호출 | 웹 Origin 게이트 | 차단 지점은 FastAPI EP-02~06(`auth.py:25-27`)과 `pilot-payments` 브라우저 액션(`index.ts:53`)뿐이다. 이 둘을 Bearer 필수+Origin은 웹 전용으로 전환하고, 선택적 앱 증명은 OD-20 결정대로 한다. `pilot-verification`은 Origin 부재 시 이미 통과하므로(`index.ts:52`) 전환 대상이 아니라 `DONGNE_PILOT_WEB_ORIGIN` 미설정 시 전부 403이 되는 env 결합을 해소한다 | user | 네이티브 차단 2곳 + env 단일 장애점(TD-018) | 재설계 (T-010) |
| C-33 | 웹 콜백/복귀 | 최소 웹 표면 | `/auth-callback`, `/payment-return`, 초대 랜딩 | 앱 설치 시 앱으로, 미설치 시 웹 폴백. association 파일 유지 | anon | Expo 웹 종속 | 재설계 (T-034) |
| C-34 | 신고/차단 | `SafetyService.report/block` | 신고/차단 RPC군 | 차단 시 캐시 리셋 포함 | user | Swift 부재 | 포팅 (T-029) |
| C-35 | AI 해석 | FastAPI EP-04~EP-06 | 현 계약 유지 | Bearer 인증으로 전환(C-32), 로컬/원격 정책 OD-11 | user | Origin 게이트, 배포 경로 없음 | 조건부 유지 (T-032) |
| C-36 | 운영 콘솔 | 웹 유지 권장 | `/pilot-operations`, `/moderation` 등 | 네이티브 포함 여부 OD-06. 기본은 웹 표면에 잔류 | admin/aal2 | Swift 부재 | 결정 후 설계 |
| C-37 | 프로필 사진 업로드/재인증 (F-16) | `ProfileService.uploadPhoto(photo)`, `requestPhotoChange(photo)` | Edge `pilot-verification` photo-upload + RPC `pilot_profile_photo`, 버킷 `profile-photos` SELECT 정책 3개 | 업로드는 Edge 경유 서버 검증만(클라이언트 직접 업로드 정책 없음 유지), 변경 시 재인증 상태 전이, 서명 URL 60초 읽기 계약. AI 사진(C-09)과 원본 분리 저장 | user | Swift 업로드 계약 부재 | 포팅 (T-018c) |
| C-38 | 활동지역/GPS (F-19) | `ProfileService.saveRegion(region)`, `updateLocation(coord)` | `/activity-region`, 위치 액션, `user_locations`(geography) | 구·시·군 한 단어 검증(양쪽 일치), 지역명과 GPS 좌표 분리 저장, 좌표 업로드/보존/동의는 OD-08, 위치 삭제 규칙 포함 | user | Swift 저장 계약 부재 | 포팅 (T-018c) |
| C-39 | 지인 차단 (F-24) | `SafetyService.syncContactBlocks(hashes)` | RPC `contact_privacy`, `contact_blocks`(digest) | 연락처 해시만 전송, HMAC·마스킹, 차단 시 후보 제외를 서버가 강제. C-06 회원 조회와 opt-in 범위 분리 | user | Swift 부재 | 포팅 (T-029) |
| C-40 | 친구 목록 (F-25) | `InviteService.friends()` | `/friends`, RPC `v7_relationship` | 연결된 친구와 실제 만난 친구 구분 표시, 차단 상대 제외 | user | Swift 부재 | 포팅 (T-029) |
| C-41 | 크레딧 지갑 조회 (F-43) | `CommitmentService.wallet()` | RPC `friend_points`, `/friend-points` | 잔액·원장 조회 전용 DTO, dedupe 키 노출 범위 확정. 화면 가드 실측(T-007) 결과 반영 | user | Swift 부재, 가드 UNKNOWN | 포팅 (T-026) |
| C-42 | 공동참석 후속 (F-45) | `SafetyService.followUp(...)` 계열 | 검증 참석 전제 후속 RPC군 | 호감 메시지·공동 참여·직접 제안은 검증된 공동참석 관계에서만 허용, UUID 직접 제안(F-58 폐기) 재도입 금지 | user | Swift 부재 | 포팅 (T-031b) |
| C-43 | 홈 상태 (F-59) | `HomeService.state()` | 홈 상태 우선순위 규칙(Expo), `app_query` | 상태별 다음 행동 우선순위를 서버 상태 DTO로 제공, 클라이언트는 표시만 | user | Swift 홈 없음 | 포팅 (T-026) |
| C-44 | 설정/알림 설정 (F-60) | `SettingsService.load/save`, `PushService.setPreviewPreference` | `/settings`, `/notifications`, RPC `push_preview_preference` | 개인정보·고객지원 진입, 알림 미리보기 선호 저장, 계정 삭제(C-23) 진입 포함 | user | Swift 부재 | 포팅 (T-026) |
| C-45 | 장소 혜택 교환 (F-44, UNDECIDED) | `BenefitsService.redeem(...)` | RPC `socialing_benefits`, `/benefit-redemption` | OD-06 채택 시에만 구현. 교환 멱등 키와 잔액 차감 원자성 포함 | user | 채택 여부 미결정 | OD-06 결정 후 설계 (T-031b) |
| C-46 | 공개 활동·프로그램 (F-46, UNDECIDED) | `ProgramsService.catalog/apply` | RPC `experience_catalog` 등, `/experiences` | OD-06 채택 시에만 구현. 카탈로그 조회는 anon 허용 범위 확정 필요 | anon/user | 채택 여부 미결정 | OD-06 결정 후 설계 (T-031a) |
| C-47 | 공급자/파트너 운영 (F-47, UNDECIDED) | 웹 유지 권장 | RPC `experience_partner`, `/experience-operations`, `/experience-partners` | OD-06 채택 시에도 기본은 웹 표면 잔류, 네이티브는 조회만 검토 | admin/aal2 | 채택 여부 미결정 | OD-06 결정 후 설계 (T-031c) |
| C-48 | 사람 탐색 (F-55, UNDECIDED) | `DiscoveryService.people(scope)` | RPC `v82_people`, `/people` | OD-06 채택 시에만 구현. 범위 제한(프로그램/참석/커뮤니티/친구) 유지, 무작위 탐색(F-57 폐기) 재도입 금지 | user | 채택 여부 미결정 | OD-06 결정 후 설계 (T-031b) |
| C-49 | 기존 기록 조회 (F-56, UNDECIDED) | `RecordsService.legacyRecords()` | 기존 모집·번개·스토리 읽기 RPC군 | OD-06 채택 시 읽기/관리만, 신규 쓰기 폐기(F-57) 유지. 미채택 시 기록 접근 경로는 웹/운영으로 명시 | user | 채택 여부 미결정 | OD-06 결정 후 설계 (T-031b) |

주요 계약의 공통 조건:
- **요청/응답 타입**: 계약 층 Codable DTO가 정본이며, RPC `(action, body jsonb)` 디스패처는 액션별 DTO로 감싼다. 응답 검증 실패는 서버 오류와 구분해 로깅한다(Expo zod 검증과 동등).
- **오류**: 서버는 구조화 오류 코드(인증/권한/검증/충돌/rate-limit/폐기된 액션)를 반환하고, 클라이언트 오류 체계(§3)로 매핑한다. 폐기 액션 거부는 기존 wrapper 패턴(마이그레이션 152)을 따른다.
- **멱등성**: 돈·가입·초대·예치 등 부작용 계약은 클라이언트 생성 멱등 키 또는 서버 dedupe 키를 필수로 한다(크레딧 `(owner,dedupe)` 패턴 확장). 재시도는 같은 키로만 수행한다.
- **동시성**: 상태 전이는 서버에서 조건부 업데이트/잠금으로 직렬화한다(크레딧 `lock_state()` 패턴). 클라이언트 낙관적 업데이트는 Moment 반응 등 되돌릴 수 있는 경우만 허용하고 롤백을 구현한다.

## 5. 인증·인가·세션·오류 처리

- 인증: Supabase Auth(PKCE). Google/Apple 네이티브(Kakao·이메일 OTP는 제외 결정), 전화 OTP는 본인인증 대체 경로(자리수/커스텀 OTP는 OD-05). 운영자는 MFA(aal2) 유지.
- 인가: DB가 정본이다. RLS deny-by-default + definer RPC 내부 검사(`auth.uid()`, `is_admin`, 공개 범위 동의)를 클라이언트가 우회할 수 없어야 한다. anon RPC 11개는 rate-limit/열거 방어를 스테이징에서 검증한다(TD-020).
- 세션: Keychain 보관, 자동 갱신, 계정 전환 시 캐시·이미지 캐시 전체 삭제(TD-014). 가입 의도는 UID+세션 바인딩으로 재개한다.
- 오류: §3 오류 체계. 네트워크 재시도는 멱등 계약에만, 지수 백오프+상한. 취소는 오류 표시 없이 전파한다.
- 관측성: 현재 Swift 로깅 0건이다. PII를 제외한 구조화 로깅/크래시 수집을 도입하되, 전화번호·위치·토큰은 기록하지 않는다. 공급자(Sentry 등)는 OD-16.

## 6. 핵심 도메인 상태 전이와 무결성

서버가 강제하는 불변조건이며, Swift는 이 전이를 표시만 한다. 규칙 수치는 현행 문서/코드 기준이고 충돌 항목은 OD로 분리했다.

- **팀 형성** (결정됨): 다중 초대 ≤5(회원 Push/비회원 SMS)→수락/거절/만료→초대자가 수락자 중 1명 선택→미선택자 통지/해제. 현재 서버에는 다중 수락·선택 의미가 없어 신설이 필요하다(규칙 세부 OD-02).
- **매칭** (탐색 방식 결정됨): 팀 plan 제출→불투명 탐색→배정 시 그룹+공통 날짜 개설+푸시. 라운드 후보 투표(F-31)는 폐기 명세이며, 상호 동의·사진 비공개·안전 보장을 탐색 내부에서 어떻게 강제할지가 OD-01의 남은 설계다. 미배정 무료 대기·유료 재탐색(F-33) 유지 여부는 그 설계에 포함한다.
- **그룹 수명**: 48시간 + 24시간 연장(정족수 3 vs 4 충돌, OD-10), 종료/장기 전환. 채팅 정책 리비전과 차단 시 방 닫기 트리거가 안전 불변조건이다.
- **약속/예치**: 제안 버전이 바뀌면 기존 동의는 무효. 최신 버전 4인 동의 후에만 예치 가능. 예치 20C는 원장 dedupe로 중복 차감 방지, 반환/몰수는 체크인 판정과 이의제기 결과에 종속. 카드 보증금(OD-04)을 택하면 PortOne 웹훅/조회 확인 후에만 상태 확정한다.
- **체크인**: 시간 창·반경·위치 정확도는 서버가 판정한다. 클라이언트 GPS 값만으로 참석을 확정하지 않는다.
- **계정 삭제**: 삭제 요청→유예/확정→스토리지 객체 정리, 원장·결제 기록은 보존 의무와 삭제 의무의 경계를 OD-14로 확정한다. Apple revoke(TD-022) 포함.

## 7. Mock/Demo/Production 격리

- Demo 서비스는 `#if DEBUG || REEL_DEMO` 격리와 Release 배제 CI 검사를 유지한다. Demo bundle id를 분리하고 Demo 전용 스킴을 만든다(TD-009).
- 서버 mock은 이중 게이트(`runtime.mock` + 로컬 fixture 인가 행)를 유지하고, 운영 체크리스트에 mock=false·인가 행 부재 확인을 넣는다(TD-029).
- 설정 게이트: staging/production 미설정 fail-closed, 비밀 키 번들 차단을 Swift에도 포팅한다(Expo `lib/config.ts:15-58` 동등).
- Demo/테스트 fixture는 유효한 개발·검증 수단이므로 유지한다. 삭제 대상이 아니다([04](04_REMOVAL_MANIFEST.md) 원칙).

## 8. 테스트 계층과 배포

| 계층 | 대상 | 기존 자산 | 목표 |
|---|---|---|---|
| DB 통합/업그레이드 | 마이그레이션·RPC·트리거 | integration 56파일, CI DB 샤드 | 그대로 유지, 신규 계약마다 케이스 추가 |
| 계약 테스트 | RPC 액션 DTO/오류/멱등 | Expo zod 스키마, unit 규칙 | Swift 계약 층 테스트로 포팅, 액션 전수 대조 |
| Swift 단위 | 상태 전이·검증·캐시 격리 | Model 36 + Service 15 = 51개 (UI 4개는 아래 행, 합계 55개) | 미시험 영역(§02 Swift) 확장 |
| Swift UI | 핵심 여정 | UI 4개 | 가입→초대→팀→매칭→채팅→동의→예치→체크인 여정 |
| Edge/FastAPI | 웹훅·워커·AI | edge 테스트, pytest 37 | CI에서 실행, NOT_RUN 해소 |
| 실기기/공급자 | PASS/APNs/Apple/PortOne | CONFIG_REQUIRED | OD-16 게이트로 검증, mock 결과를 운영 검증으로 표기 금지 |

배포: 스토어 릴리스만(OTA 없음). CI 설계(fail-closed gate, 고위험 Full CI, Release 데모 배제)는 유지하고, Expo 종속 단계만 제거 Phase에서 교체한다. Branch Protection 설정(TD-002)이 배포 신뢰성의 전제다.

## 9. 재사용 vs 재설계

| 구분 | 항목 |
|---|---|
| 재사용 (KEEP) | DB 스키마/RPC/트리거/cron, Edge 7종(pilot-payments는 인증 경계 수정, pilot-verification은 env 결합 해소), 통신 알림 Swift 확장, Demo 격리 구조, CI planner/gate, integration 테스트 56, cleanup-legacy, app-links 생성 |
| 이전 (MIGRATE) | Expo feature 계약(zod→Codable), 계정 격리 캐시 규칙, 세션 저장 규칙, 푸시 fence 규칙, unit 규칙 테스트, e2e 여정, 디자인 토큰, 예시 자산 |
| 재설계 (REDESIGN) | Swift 서비스 프로토콜→도메인 서비스, 네이티브 인증 경계, APNs 푸시, 최소 웹 표면, 라우팅/딥링크 호환 계층, 루트 도구 체인(제거 Phase) |
| 결정 후 판단 | 보조면 기능(OD-06), AI 공급자/진실성(OD-11, 포함은 결정됨), 구세대 스키마(OD-12), 운영 콘솔 위치(OD-06) |
