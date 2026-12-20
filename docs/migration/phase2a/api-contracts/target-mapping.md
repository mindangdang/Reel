# 기존 API → Feature(F-ID) → 목표 Contract(C-ID) 매핑

- 기준선: main `96614cc582c23dd8819d11a98f8444959a682ba3` (PR #50 병합 후), branch `phase2a/api-contract-inventory`
- 전체 계약 행 584개가 아래 표에 전부 등장한다(엔드포인트 단위 그룹, action 행 누락 없음).
- F-ID 근거: 소비자 호출부의 feature 연결(축 A) 우선, 소비자 없는 행은 01 Feature Matrix 기준 규칙 연결. C-ID 근거: 03 API Contract Matrix의 Existing Endpoint 열과 도메인 대응. 근거 부족 시 빈칸(UNMAPPED).
- status 판정 기준은 README 참조. 최종 삭제·신규 API 설계는 후속(Phase 2B) 작업이며 이 표는 인벤토리다.

## 목표 Contract 역방향 요약

- 기존 계약이 연결된 목표 Contract: 57/71
- 대응하는 기존 계약이 없는 목표 Contract(신설 필요): C-09, C-10, C-12, C-14, C-16, C-17, C-18, C-19, C-21, C-53, C-61, C-62, C-67, C-71
  - C-09 AI 사진 — `ProfileService.makeAIPhotos(photo)` (03:83, [무변경])
  - C-10 관심사 통계 — `ProfileService.interestPeople(ids)` async (03:84, [무변경])
  - C-12 가입 확정 — `AuthService.completeRegistration(dto)` (03:86, [변경])
  - C-14 팀원 선택 — `TeamService.chooseTeammate(id)` (03:88, [변경])
  - C-16 선택 대기 — `InviteService.waitForChoice(token)` (03:90, [변경])
  - C-17 팀 프로필 — `TeamService.saveTeamProfile(dto)` (03:91, [변경])
  - C-18 팀원 일정 — `TeamService.teammateDays()` (03:92, [폐기·보류])
  - C-19 AI 활동 추천 — `MatchingService.activityIdeas()` (03:93, [변경])
  - C-21 대기 추정 — `MatchingService.expectedWait()` (03:95, [변경])
  - C-53 매칭 — `MatchingService.approveConditions(teamID, version)` (03:127, [신규])
  - C-61 웹 — 웹 체험 세션 (03:135, [신규])
  - C-62 웹·인증 — 웹→앱 핸드오프 코드 (03:136, [신규])
  - C-67 개인정보 설정 — `SettingsService.contactOptIn/disclosureScope` (03:141, [신규])
  - C-71 계정 제한 — `SafetyService.restrictionStatus/appeal()` (03:145, [신규])

## F-ID/C-ID 미연결 행 설명

- F-ID 미연결 8행: `AUTH-admin.createUser`, `AUTH-admin.generateLink`, `RPC-universal_intent--delete`, `RPC-universal_intent--list`, `RPC-universal_intent--pause`, `RPC-universal_intent--reactivate`, `RPC-universal_intent--save`, `RPC-v16_departure_summary`. universal_intent 5행은 대응 Feature가 없는 구 의도(intent) 표면(save/reactivate는 차단돼 RETIRE_CANDIDATE, delete/list/pause는 차단 근거가 없어 UNMAPPED), v16_departure_summary 1행은 대응 Feature 근거 부족, AUTH admin 2행은 테스트 전용 호출이라 제품 Feature가 없다.
- C-ID 미연결 19행: `AUTH-admin.createUser`, `AUTH-admin.generateLink`, `RPC-app_command--clock`, `RPC-app_command--v16_signup_source`, `RPC-can_draft_experience`, `RPC-can_read_experience_photo`, `RPC-can_read_friend_group_photo`, `RPC-can_read_group_chat`, `RPC-can_read_group_message`, `RPC-can_read_group_message_at`, `RPC-can_read_meeting_revision`, `RPC-can_read_profile`, `RPC-can_read_v16_moment_message`, `RPC-universal_intent--delete`, `RPC-universal_intent--list`, `RPC-universal_intent--pause`, `RPC-universal_intent--reactivate`, `RPC-universal_intent--save`, `RPC-v16_departure_summary`. can_read_*/can_draft_experience 9행은 RLS 정책 헬퍼로 추정돼 목표 Contract 대응이 없고(정책 사용처 UNKNOWN), universal_intent 5행·v16_departure_summary 1행은 위와 같으며, app_command clock/v16_signup_source 2행과 AUTH admin 2행은 목표 계약 신설 대상이 아니다. 미연결이 곧 삭제 확정은 아니며 존폐는 Phase 2B 판정이다.

| C-ID | 도메인 | 03 판정 | 연결된 기존 계약 수 |
|---|---|---|---|
| C-01 | 인증 | 변경 | 5 |
| C-02 | 전화 OTP | 변경 | 2 |
| C-03 | 전화 OTP | 변경 | 2 |
| C-04 | 본인인증 | 변경 | 7 |
| C-05 | 얼굴 검증 | 무변경 | 8 |
| C-06 | 연락처 회원 조회 | 변경 | 1 |
| C-07 | 초대 발송 | 변경 | 6 |
| C-08 | 초대 조회 | 변경 | 2 |
| C-09 | AI 사진 | 무변경 | 0 |
| C-10 | 관심사 통계 | 무변경 | 0 |
| C-11 | 프로필 저장 | 변경 | 6 |
| C-12 | 가입 확정 | 변경 | 0 |
| C-13 | 초대 수락 대기 | 변경 | 2 |
| C-14 | 팀원 선택 | 변경 | 0 |
| C-15 | 초대 응답 | 변경 | 7 |
| C-16 | 선택 대기 | 변경 | 0 |
| C-17 | 팀 프로필 | 변경 | 0 |
| C-18 | 팀원 일정 | 폐기·보류 | 0 |
| C-19 | AI 활동 추천 | 변경 | 0 |
| C-20 | 팀 조건 draft / 라운드 진입 | 변경 | 6 |
| C-21 | 대기 추정 | 변경 | 0 |
| C-22 | 팀원 프로필 | 변경 | 1 |
| C-23 | 계정 삭제 | 변경 | 3 |
| C-24 | 세션 복원 | 변경 | 5 |
| C-25 | 딥링크 라우팅 | 변경 | 2 |
| C-26 | 푸시 등록 | 변경 | 4 |
| C-27 | 매칭 탐색/배정 | 변경 | 3 |
| C-28 | 그룹 채팅/Moment | 변경 | 38 |
| C-29 | 약속/동의 | 무변경 | 15 |
| C-30 | 크레딧 예치/반환 | 변경 | 23 |
| C-31 | GPS 체크인 | 무변경 | 7 |
| C-32 | 네이티브 인증 경계 | 변경 | 2 |
| C-33 | 웹 표면 | 변경 | 1 |
| C-34 | 신고/차단 | 무변경 | 12 |
| C-35 | AI 해석 | 폐기·보류 | 7 |
| C-36 | 운영 콘솔 | 변경 | 69 |
| C-37 | 프로필 사진 업로드/재인증 (F-16) | 무변경 | 7 |
| C-38 | 활동지역/GPS (F-19) | 변경 | 2 |
| C-39 | 지인 차단 (F-24) | 무변경 | 3 |
| C-40 | 친구 목록 (F-25) | 변경 | 5 |
| C-41 | 크레딧 지갑 조회 (F-43) | 무변경 | 3 |
| C-42 | 공동참석 후속 (F-45) | 무변경 | 44 |
| C-43 | 홈 상태 (F-59) | 변경 | 2 |
| C-44 | 설정/알림 설정 (F-60) | 무변경 | 3 |
| C-45 | 장소 혜택 교환 (F-44, UNDECIDED) | 폐기·보류 | 5 |
| C-46 | 공개 활동·프로그램 (F-46, UNDECIDED) | 폐기·보류 | 83 |
| C-47 | 공급자/파트너 운영 (F-47, UNDECIDED) | 폐기·보류 | 14 |
| C-48 | 사람 탐색 (F-55, UNDECIDED) | 폐기·보류 | 13 |
| C-49 | 기존 기록 조회 (F-56, UNDECIDED) | 폐기·보류 | 67 |
| C-50 | 인증·권한 | 신규 | 6 |
| C-51 | 팀 형성 | 신규 | 1 |
| C-52 | 팀 형성 | 신규 | 1 |
| C-53 | 매칭 | 신규 | 0 |
| C-54 | 매칭 | 신규 | 1 |
| C-55 | 매칭 | 신규 | 2 |
| C-56 | 매칭 | 신규 | 3 |
| C-57 | 매칭·크레딧 | 신규 | 6 |
| C-58 | 그룹 | 신규 | 20 |
| C-59 | 알림 | 신규 | 6 |
| C-60 | 알림(내부) | 신규 | 11 |
| C-61 | 웹 | 신규 | 0 |
| C-62 | 웹·인증 | 신규 | 0 |
| C-63 | 인증 | 신규 | 1 |
| C-64 | 본인인증 | 신규 | 3 |
| C-65 | 팀 형성 | 신규 | 2 |
| C-66 | 동의 | 신규 | 2 |
| C-67 | 개인정보 설정 | 신규 | 0 |
| C-68 | 크레딧(내부) | 신규 | 2 |
| C-69 | 교통 | 신규 | 8 |
| C-70 | 본인인증 | 신규 | 2 |
| C-71 | 계정 제한 | 신규 | 0 |

## 계약별 매핑

### auth `Supabase Auth JS SDK: auth.admin.createUser`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `AUTH-admin.createUser` | `admin.createUser` | — | — | UNMAPPED | — | 0 |

### auth `Supabase Auth JS SDK: auth.admin.generateLink`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `AUTH-admin.generateLink` | `admin.generateLink` | — | — | UNMAPPED | — | 0 |

### auth `Supabase Auth JS SDK: auth.exchangeCodeForSession`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `AUTH-exchangeCodeForSession` | `exchangeCodeForSession` | F-01 | C-01, C-33 | CHANGE_REQUIRED | D-09 | 2 |

### auth `Supabase Auth JS SDK: auth.getClaims`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `AUTH-getClaims` | `getClaims` | F-05 | C-32 | CHANGE_REQUIRED | — | 0 |

### auth `Supabase Auth JS SDK: auth.getSession`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `AUTH-getSession` | `getSession` | F-05 | C-24 | CHANGE_REQUIRED | D-09 | 8 |

### auth `Supabase Auth JS SDK: auth.getUser`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `AUTH-getUser` | `getUser` | F-05 | C-32 | CHANGE_REQUIRED | — | 0 |

### auth `Supabase Auth JS SDK: auth.getUserIdentities`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `AUTH-getUserIdentities` | `getUserIdentities` | F-01, F-60 | C-63 | CHANGE_REQUIRED | — | 1 |

### auth `Supabase Auth JS SDK: auth.mfa.challengeAndVerify`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `AUTH-mfa.challengeAndVerify` | `mfa.challengeAndVerify` | F-53 | C-36 | CHANGE_REQUIRED | — | 1 |

### auth `Supabase Auth JS SDK: auth.mfa.enroll`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `AUTH-mfa.enroll` | `mfa.enroll` | F-53 | C-36 | CHANGE_REQUIRED | — | 1 |

### auth `Supabase Auth JS SDK: auth.mfa.getAuthenticatorAssuranceLevel`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `AUTH-mfa.getAuthenticatorAssuranceLevel` | `mfa.getAuthenticatorAssuranceLevel` | F-53 | C-36 | CHANGE_REQUIRED | — | 1 |

### auth `Supabase Auth JS SDK: auth.mfa.listFactors`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `AUTH-mfa.listFactors` | `mfa.listFactors` | F-53 | C-36 | CHANGE_REQUIRED | — | 1 |

### auth `Supabase Auth JS SDK: auth.onAuthStateChange`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `AUTH-onAuthStateChange` | `onAuthStateChange` | F-05 | C-24 | CHANGE_REQUIRED | D-09 | 1 |

### auth `Supabase Auth JS SDK: auth.signInWithIdToken`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `AUTH-signInWithIdToken` | `signInWithIdToken` | F-01 | C-01 | CHANGE_REQUIRED | D-09 | 2 |

### auth `Supabase Auth JS SDK: auth.signInWithOAuth`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `AUTH-signInWithOAuth` | `signInWithOAuth` | F-01 | C-01 | CHANGE_REQUIRED | D-09 | 2 |

### auth `Supabase Auth JS SDK: auth.signInWithOtp`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `AUTH-signInWithOtp` | `signInWithOtp` | F-03, F-04 | C-02, C-03 | CHANGE_REQUIRED | D-05, D-09 | 1 |

### auth `Supabase Auth JS SDK: auth.signInWithPassword`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `AUTH-signInWithPassword` | `signInWithPassword` | F-01 | C-01 | CHANGE_REQUIRED | — | 2 |

### auth `Supabase Auth JS SDK: auth.signOut`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `AUTH-signOut` | `signOut` | F-05 | C-24 | CHANGE_REQUIRED | D-09 | 2 |

### auth `Supabase Auth JS SDK: auth.signUp`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `AUTH-signUp` | `signUp` | F-01 | C-01 | CHANGE_REQUIRED | — | 1 |

### auth `Supabase Auth JS SDK: auth.startAutoRefresh`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `AUTH-startAutoRefresh` | `startAutoRefresh` | F-05 | C-24 | CHANGE_REQUIRED | — | 1 |

### auth `Supabase Auth JS SDK: auth.stopAutoRefresh`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `AUTH-stopAutoRefresh` | `stopAutoRefresh` | F-05 | C-24 | CHANGE_REQUIRED | — | 1 |

### auth `Supabase Auth JS SDK: auth.updateUser`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `AUTH-updateUser` | `updateUser` | F-13 | C-11 | CHANGE_REQUIRED | — | 1 |

### auth `Supabase Auth JS SDK: auth.verifyOtp`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `AUTH-verifyOtp` | `verifyOtp` | F-03, F-04 | C-02, C-03 | CHANGE_REQUIRED | D-05, D-09 | 1 |

### edge `POST /functions/v1/content-ingest`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `EDGE-content-ingest` | — | F-53 | C-36 | CHANGE_REQUIRED | — | 0 |

### edge `POST /functions/v1/group-moments?action=cleanup`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `EDGE-group-moments--cleanup` | `cleanup` | F-36 | C-28 | CHANGE_REQUIRED | D-03 | 0 |

### edge `POST /functions/v1/group-moments?action=delete`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `EDGE-group-moments--delete` | `delete` | F-36 | C-28 | CHANGE_REQUIRED | D-03 | 1 |

### edge `POST /functions/v1/group-moments?action=discard`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `EDGE-group-moments--discard` | `discard` | F-36 | C-28 | CHANGE_REQUIRED | D-03 | 1 |

### edge `POST /functions/v1/group-moments?action=read`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `EDGE-group-moments--read` | `read` | F-36 | C-28 | CHANGE_REQUIRED | D-03 | 1 |

### edge `POST /functions/v1/group-moments?action=upload`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `EDGE-group-moments--upload` | `upload` | F-36 | C-28 | CHANGE_REQUIRED | D-03 | 1 |

### edge `POST /functions/v1/memory-photos?action=cleanup`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `EDGE-memory-photos--cleanup` | `cleanup` | F-36 | C-28 | CHANGE_REQUIRED | — | 0 |

### edge `POST /functions/v1/memory-photos?action=delete`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `EDGE-memory-photos--delete` | `delete` | F-36 | C-28 | CHANGE_REQUIRED | — | 2 |

### edge `POST /functions/v1/memory-photos?action=list`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `EDGE-memory-photos--list` | `list` | F-36 | C-28 | CHANGE_REQUIRED | — | 0 |

### edge `POST /functions/v1/memory-photos?action=read`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `EDGE-memory-photos--read` | `read` | F-36 | C-28 | CHANGE_REQUIRED | — | 3 |

### edge `POST /functions/v1/memory-photos?action=report`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `EDGE-memory-photos--report` | `report` | F-36 | C-28 | CHANGE_REQUIRED | — | 1 |

### edge `POST /functions/v1/memory-photos?action=restore`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `EDGE-memory-photos--restore` | `restore` | F-36 | C-28 | CHANGE_REQUIRED | — | 1 |

### edge `POST /functions/v1/memory-photos?action=upload`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `EDGE-memory-photos--upload` | `upload` | F-36 | C-28 | CHANGE_REQUIRED | — | 2 |

### edge `POST /functions/v1/memory-photos?action=withdraw`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `EDGE-memory-photos--withdraw` | `withdraw` | F-36 | C-28 | CHANGE_REQUIRED | — | 1 |

### edge `POST /functions/v1/pilot-apple-events`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `EDGE-pilot-apple-events` | — | F-07 | C-23 | CHANGE_REQUIRED | — | 0 |

### edge `POST /functions/v1/pilot-payments/available`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `EDGE-pilot-payments--available` | `available` | F-41 | C-30 | RETIRE_CANDIDATE | D-08 | 1 |

### edge `POST /functions/v1/pilot-payments/start`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `EDGE-pilot-payments--start` | `start` | F-41 | C-30 | RETIRE_CANDIDATE | D-08 | 1 |

### edge `POST /functions/v1/pilot-payments/verify`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `EDGE-pilot-payments--verify` | `verify` | F-41 | C-30 | RETIRE_CANDIDATE | D-08 | 1 |

### edge `POST /functions/v1/pilot-payments/webhook`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `EDGE-pilot-payments--webhook` | `webhook` | F-41 | C-30 | RETIRE_CANDIDATE | D-08 | 0 |

### edge `POST /functions/v1/pilot-payments/worker`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `EDGE-pilot-payments--worker` | `worker` | F-41 | C-30 | RETIRE_CANDIDATE | D-08 | 0 |

### edge `POST /functions/v1/pilot-verification?action=face-preview`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `EDGE-pilot-verification--face-preview` | `face-preview` | F-10 | C-70 | CHANGE_REQUIRED | D-11 | 1 |

### edge `POST /functions/v1/pilot-verification?action=identity-change-start`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `EDGE-pilot-verification--identity-change-start` | `identity-change-start` | F-08 | C-64 | CHANGE_REQUIRED | D-04, D-11 | 1 |

### edge `POST /functions/v1/pilot-verification?action=identity-change-status`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `EDGE-pilot-verification--identity-change-status` | `identity-change-status` | F-08 | C-64 | CHANGE_REQUIRED | D-04, D-11 | 1 |

### edge `POST /functions/v1/pilot-verification?action=identity-start`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `EDGE-pilot-verification--identity-start` | `identity-start` | F-08 | C-04 | CHANGE_REQUIRED | D-04, D-11 | 1 |

### edge `POST /functions/v1/pilot-verification?action=identity-verify`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `EDGE-pilot-verification--identity-verify` | `identity-verify` | F-08 | C-04 | CHANGE_REQUIRED | D-04, D-11 | 1 |

### edge `POST /functions/v1/pilot-verification?action=photo-cleanup`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `EDGE-pilot-verification--photo-cleanup` | `photo-cleanup` | F-16 | C-37 | CHANGE_REQUIRED | D-11 | 0 |

### edge `POST /functions/v1/pilot-verification?action=photo-status`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `EDGE-pilot-verification--photo-status` | `photo-status` | F-16 | C-37 | CHANGE_REQUIRED | D-11 | 1 |

### edge `POST /functions/v1/pilot-verification?action=photo-upload`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `EDGE-pilot-verification--photo-upload` | `photo-upload` | F-16 | C-37 | CHANGE_REQUIRED | D-11 | 1 |

### edge `POST /functions/v1/push-dispatch`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `EDGE-push-dispatch` | — | F-48 | C-60 | CHANGE_REQUIRED | D-12 | 0 |

### edge `POST /functions/v1/transit-refresh`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `EDGE-transit-refresh` | — | F-19 | C-69 | CHANGE_REQUIRED | — | 2 |

### edge `POST /functions/v1/verification-webhook/face`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `EDGE-verification-webhook--face` | `face` | F-10 | C-05 | CURRENT_MATCH | — | 0 |

### edge `POST /functions/v1/verification-webhook/identity`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `EDGE-verification-webhook--identity` | `identity` | F-08 | C-04 | CHANGE_REQUIRED | — | 0 |

### http `GET /api/v1/ai/status`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `FASTAPI-GET-/api/v1/ai/status` | — | F-50 | C-35 | CHANGE_REQUIRED | D-11 | 0 |

### http `GET /health`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `FASTAPI-GET-/health` | — | F-50 | C-35 | CHANGE_REQUIRED | — | 0 |

### http `POST /api/v1/ai/chat`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `FASTAPI-POST-/api/v1/ai/chat` | — | F-50 | C-35 | CHANGE_REQUIRED | D-11 | 0 |

### http `POST /api/v1/ai/intents/interpret`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `FASTAPI-POST-/api/v1/ai/intents/interpret` | — | F-50 | C-35 | CHANGE_REQUIRED | D-11 | 2 |

### http `POST /api/v1/ai/participants/interpret`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `FASTAPI-POST-/api/v1/ai/participants/interpret` | — | F-50 | C-35 | CHANGE_REQUIRED | D-11 | 1 |

### http `POST /api/v1/ai/programs/draft`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `FASTAPI-POST-/api/v1/ai/programs/draft` | — | F-50 | C-35 | CHANGE_REQUIRED | D-11 | 1 |

### realtime `public.chat_policy_revisions`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `REALTIME-chat_policy_revisions` | `postgres_changes *` | F-35, F-52 | C-28 | CHANGE_REQUIRED | — | 1 |

### realtime `public.discovery_revisions`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `REALTIME-discovery_revisions` | `postgres_changes *` | F-55 | C-48 | CHANGE_REQUIRED | — | 1 |

### realtime `public.meeting_revisions`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `REALTIME-meeting_revisions` | `postgres_changes *` | F-39 | C-29 | CHANGE_REQUIRED | — | 1 |

### realtime `public.messages + public.chat_policy_revisions`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `REALTIME-group-messages` | `postgres_changes INSERT/UPDATE/*` | F-35 | C-28 | CHANGE_REQUIRED | — | 1 |

### rpc `activity_card_facts`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-activity_card_facts` | — | F-46 | C-46 | CHANGE_REQUIRED | — | 1 |

### rpc `activity_connections`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-activity_connections--accept` | `accept` | F-45, F-46 | C-42 | CHANGE_REQUIRED | — | 1 |
| `RPC-activity_connections--appointment_peers` | `appointment_peers` | F-45, F-46 | C-42 | CHANGE_REQUIRED | — | 1 |
| `RPC-activity_connections--block` | `block` | F-45, F-46, F-52 | C-34 | CHANGE_REQUIRED | — | 2 |
| `RPC-activity_connections--block_post` | `block_post` | F-45, F-46, F-52 | C-34 | CHANGE_REQUIRED | — | 1 |
| `RPC-activity_connections--board` | `board` | F-45, F-46 | C-42 | CHANGE_REQUIRED | — | 1 |
| `RPC-activity_connections--conversation` | `conversation` | F-45, F-46 | C-42 | CHANGE_REQUIRED | — | 1 |
| `RPC-activity_connections--decline` | `decline` | F-45, F-46 | C-42 | CHANGE_REQUIRED | — | 1 |
| `RPC-activity_connections--inbox` | `inbox` | F-45, F-46 | C-42 | CHANGE_REQUIRED | — | 1 |
| `RPC-activity_connections--introduce` | `introduce` | F-45, F-46 | C-42 | CHANGE_REQUIRED | — | 1 |
| `RPC-activity_connections--matched_friends` | `matched_friends` | F-45, F-46 | C-42 | CHANGE_REQUIRED | — | 1 |
| `RPC-activity_connections--post` | `post` | F-45, F-46 | C-42 | CHANGE_REQUIRED | — | 1 |
| `RPC-activity_connections--private_chats` | `private_chats` | F-45, F-46 | C-42 | CHANGE_REQUIRED | — | 1 |
| `RPC-activity_connections--program_notices` | `program_notices` | F-45, F-46 | C-42 | CHANGE_REQUIRED | — | 1 |
| `RPC-activity_connections--report_evidence` | `report_evidence` | F-45, F-46 | C-42 | CHANGE_REQUIRED | — | 1 |
| `RPC-activity_connections--report_introduction` | `report_introduction` | F-45, F-46, F-52 | C-34 | CHANGE_REQUIRED | — | 1 |
| `RPC-activity_connections--report_post` | `report_post` | F-45, F-46, F-52 | C-34 | CHANGE_REQUIRED | — | 2 |
| `RPC-activity_connections--save` | `save` | F-45, F-46 | C-42 | CHANGE_REQUIRED | — | 1 |
| `RPC-activity_connections--set_settings` | `set_settings` | F-45, F-46 | C-42 | CHANGE_REQUIRED | — | 1 |
| `RPC-activity_connections--settings` | `settings` | F-45, F-46 | C-42 | CHANGE_REQUIRED | — | 1 |
| `RPC-activity_connections--withdraw` | `withdraw` | F-45, F-46 | C-42 | CHANGE_REQUIRED | — | 2 |

### rpc `activity_demand`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-activity_demand--mine` | `mine` | F-46 | C-46 | CHANGE_REQUIRED | — | 0 |
| `RPC-activity_demand--provider` | `provider` | F-46 | C-46 | CHANGE_REQUIRED | — | 0 |
| `RPC-activity_demand--save` | `save` | F-46 | C-46 | CHANGE_REQUIRED | — | 1 |
| `RPC-activity_demand--withdraw` | `withdraw` | F-46 | C-46 | CHANGE_REQUIRED | — | 1 |

### rpc `activity_list_context`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-activity_list_context` | — | F-46 | C-46 | CHANGE_REQUIRED | — | 1 |

### rpc `app_command`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-app_command--accept_invite` | `accept_invite` | F-21 | C-15 | CHANGE_REQUIRED | D-03, D-09 | 1 |
| `RPC-app_command--attend` | `attend` | F-42 | C-31 | CURRENT_MATCH | — | 0 |
| `RPC-app_command--block` | `block` | F-52 | C-34 | CURRENT_MATCH | — | 4 |
| `RPC-app_command--cancel_attendance` | `cancel_attendance` | F-39, F-42 | C-31 | CURRENT_MATCH | — | 1 |
| `RPC-app_command--cancel_meeting` | `cancel_meeting` | F-39 | C-29 | CURRENT_MATCH | — | 1 |
| `RPC-app_command--checkin` | `checkin` | F-42 | C-31 | CURRENT_MATCH | — | 1 |
| `RPC-app_command--checkin_challenge` | `checkin_challenge` | F-42 | C-31 | CURRENT_MATCH | — | 1 |
| `RPC-app_command--clock` | `clock` | F-53 | — | CHANGE_REQUIRED | — | 1 |
| `RPC-app_command--consent_and_pay` | `consent_and_pay` | F-41 | C-30 | RETIRE_CANDIDATE | D-08 | 1 |
| `RPC-app_command--decline_invite` | `decline_invite` | F-21 | C-15 | CHANGE_REQUIRED | D-03 | 1 |
| `RPC-app_command--delete_request` | `delete_request` | F-07 | C-23 | CHANGE_REQUIRED | D-08 | 1 |
| `RPC-app_command--dispute` | `dispute` | F-40 | C-30 | CHANGE_REQUIRED | — | 1 |
| `RPC-app_command--invitation_consent` | `invitation_consent` | F-11, F-21 | C-66 | CHANGE_REQUIRED | — | 1 |
| `RPC-app_command--invite` | `invite` | F-20 | C-07 | CHANGE_REQUIRED | D-03 | 1 |
| `RPC-app_command--leave_group` | `leave_group` | F-38 | C-58 | CHANGE_REQUIRED | D-03 | 3 |
| `RPC-app_command--mark_read` | `mark_read` | F-48 | C-59 | CHANGE_REQUIRED | D-03 | 0 |
| `RPC-app_command--mock_checkin` | `mock_checkin` | F-42 | C-31 | CHANGE_REQUIRED | — | 1 |
| `RPC-app_command--mock_face` | `mock_face` | F-10 | C-05 | CHANGE_REQUIRED | — | 1 |
| `RPC-app_command--mock_identity` | `mock_identity` | F-08 | C-04 | CHANGE_REQUIRED | D-04 | 1 |
| `RPC-app_command--notifications_settings` | `notifications_settings` | F-48, F-60 | C-44 | CURRENT_MATCH | — | 1 |
| `RPC-app_command--pay` | `pay` | F-41 | C-30 | RETIRE_CANDIDATE | D-08 | 0 |
| `RPC-app_command--propose_meeting` | `propose_meeting` | F-39 | C-29 | CURRENT_MATCH | — | 0 |
| `RPC-app_command--push_preview_settings` | `push_preview_settings` | F-48, F-60 | C-44 | CURRENT_MATCH | — | 1 |
| `RPC-app_command--read_notification` | `read_notification` | F-48 | C-59 | CHANGE_REQUIRED | D-03 | 1 |
| `RPC-app_command--register_push` | `register_push` | F-48 | C-26 | RETIRE_CANDIDATE | D-12 | 0 |
| `RPC-app_command--register_push_device` | `register_push_device` | F-48 | C-26 | RETIRE_CANDIDATE | D-12 | 0 |
| `RPC-app_command--report` | `report` | F-52 | C-34 | CURRENT_MATCH | — | 1 |
| `RPC-app_command--review_dispute` | `review_dispute` | F-53 | C-36 | CHANGE_REQUIRED | — | 2 |
| `RPC-app_command--review_no_show` | `review_no_show` | F-53 | C-36 | CHANGE_REQUIRED | — | 1 |
| `RPC-app_command--review_report` | `review_report` | F-53 | C-36 | CHANGE_REQUIRED | — | 3 |
| `RPC-app_command--revise_meeting` | `revise_meeting` | F-39 | C-29 | CURRENT_MATCH | — | 0 |
| `RPC-app_command--save_profile` | `save_profile` | F-13 | C-11 | CHANGE_REQUIRED | D-09 | 1 |
| `RPC-app_command--select_candidate` | `select_candidate` | F-39 | C-29 | CURRENT_MATCH | — | 1 |
| `RPC-app_command--send_message` | `send_message` | F-35 | C-28 | CHANGE_REQUIRED | D-03 | 1 |
| `RPC-app_command--set_location` | `set_location` | F-19 | C-38 | CHANGE_REQUIRED | D-01 | 2 |
| `RPC-app_command--terms` | `terms` | F-11 | C-66 | CHANGE_REQUIRED | D-09 | 1 |
| `RPC-app_command--unblock` | `unblock` | F-52 | C-34 | CURRENT_MATCH | — | 1 |
| `RPC-app_command--unregister_push` | `unregister_push` | F-48 | C-26 | CHANGE_REQUIRED | D-12 | 0 |
| `RPC-app_command--v16_signup_source` | `v16_signup_source` | F-53 | — | RETIRE_CANDIDATE | — | 0 |
| `RPC-app_command--vote` | `vote` | F-39 | C-29 | CURRENT_MATCH | — | 1 |

### rpc `app_query`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-app_query--blocks` | `blocks` | F-52 | C-34 | CURRENT_MATCH | — | 1 |
| `RPC-app_query--chat` | `chat` | F-35 | C-28 | CHANGE_REQUIRED | — | 1 |
| `RPC-app_query--deposits` | `deposits` | F-40 | C-30 | CHANGE_REQUIRED | — | 1 |
| `RPC-app_query--group` | `group` | F-34, F-35, F-38 | C-28, C-58 | CHANGE_REQUIRED | D-03 | 4 |
| `RPC-app_query--group_candidates` | `group_candidates` | F-31, F-34 | C-54 | CHANGE_REQUIRED | D-01, D-03, D-04 | 1 |
| `RPC-app_query--groups` | `groups` | F-34, F-59, F-62 | C-51 | CHANGE_REQUIRED | D-03 | 3 |
| `RPC-app_query--interests` | `interests` | F-13 | C-11 | CHANGE_REQUIRED | — | 0 |
| `RPC-app_query--invites` | `invites` | F-21 | C-13 | CHANGE_REQUIRED | D-03 | 1 |
| `RPC-app_query--meeting` | `meeting` | F-39 | C-29 | CURRENT_MATCH | — | 2 |
| `RPC-app_query--meetings` | `meetings` | F-39 | C-29 | CURRENT_MATCH | — | 2 |
| `RPC-app_query--moderation` | `moderation` | F-53 | C-36 | CHANGE_REQUIRED | — | 1 |
| `RPC-app_query--notifications` | `notifications` | F-48 | C-59 | CHANGE_REQUIRED | D-03 | 2 |
| `RPC-app_query--profile` | `profile` | F-13 | C-11 | CHANGE_REQUIRED | — | 1 |
| `RPC-app_query--self` | `self` | F-05, F-13 | C-50 | CHANGE_REQUIRED | D-04 | 36 |

### rpc `can_draft_experience`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-can_draft_experience` | — | F-46 | — | CHANGE_REQUIRED | — | 0 |

### rpc `can_read_experience_photo`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-can_read_experience_photo` | — | F-46 | — | CHANGE_REQUIRED | — | 0 |

### rpc `can_read_friend_group_photo`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-can_read_friend_group_photo` | — | F-36 | — | UNMAPPED | — | 0 |

### rpc `can_read_group_chat`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-can_read_group_chat` | — | F-35 | — | UNMAPPED | — | 0 |

### rpc `can_read_group_message`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-can_read_group_message` | — | F-35 | — | UNMAPPED | — | 0 |

### rpc `can_read_group_message_at`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-can_read_group_message_at` | — | F-35 | — | UNMAPPED | — | 0 |

### rpc `can_read_meeting_revision`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-can_read_meeting_revision` | — | F-39 | — | UNMAPPED | — | 0 |

### rpc `can_read_profile`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-can_read_profile` | — | F-13 | — | UNMAPPED | — | 0 |

### rpc `can_read_v16_moment_message`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-can_read_v16_moment_message` | — | F-36 | — | UNMAPPED | — | 0 |

### rpc `claim_content_jobs`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-claim_content_jobs` | — | F-53 | C-36 | CHANGE_REQUIRED | — | 0 |

### rpc `claim_kakao_routes`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-claim_kakao_routes` | — | F-19 | C-69 | CHANGE_REQUIRED | — | 0 |

### rpc `claim_push`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-claim_push` | — | F-48 | C-60 | CHANGE_REQUIRED | D-12 | 0 |

### rpc `claim_routes`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-claim_routes` | — | F-19 | C-69 | RETIRE_CANDIDATE | — | 0 |

### rpc `community_activity_summary`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-community_activity_summary` | — | F-55 | C-48 | CHANGE_REQUIRED | — | 1 |

### rpc `community_quality`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-community_quality` | — | F-46 | C-46 | CHANGE_REQUIRED | — | 1 |

### rpc `contact_privacy`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-contact_privacy--add` | `add` | F-24 | C-39 | CURRENT_MATCH | — | 1 |
| `RPC-contact_privacy--get` | `get` | F-24 | C-39 | CURRENT_MATCH | — | 1 |
| `RPC-contact_privacy--remove` | `remove` | F-24 | C-39 | CURRENT_MATCH | — | 1 |

### rpc `content_operation`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-content_operation--access` | `access` | F-53 | C-36 | CHANGE_REQUIRED | — | 1 |
| `RPC-content_operation--flags` | `flags` | F-53 | C-36 | CHANGE_REQUIRED | — | 1 |
| `RPC-content_operation--jobs` | `jobs` | F-53 | C-36 | CHANGE_REQUIRED | — | 1 |
| `RPC-content_operation--metrics` | `metrics` | F-53 | C-36 | CHANGE_REQUIRED | — | 1 |
| `RPC-content_operation--queue` | `queue` | F-53 | C-36 | CHANGE_REQUIRED | — | 1 |
| `RPC-content_operation--reports` | `reports` | F-53 | C-36 | CHANGE_REQUIRED | — | 1 |
| `RPC-content_operation--sources` | `sources` | F-53 | C-36 | CHANGE_REQUIRED | — | 1 |

### rpc `content_operation_item`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-content_operation_item` | — | F-53 | C-36 | CHANGE_REQUIRED | — | 1 |

### rpc `content_operation_write`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-content_operation_write--archive` | `archive` | F-53 | C-36 | CHANGE_REQUIRED | — | 1 |
| `RPC-content_operation_write--cancel` | `cancel` | F-53 | C-36 | CHANGE_REQUIRED | — | 1 |
| `RPC-content_operation_write--draft` | `draft` | F-53 | C-36 | CHANGE_REQUIRED | — | 1 |
| `RPC-content_operation_write--feature` | `feature` | F-53 | C-36 | CHANGE_REQUIRED | — | 1 |
| `RPC-content_operation_write--flag` | `flag` | F-53 | C-36 | CHANGE_REQUIRED | — | 1 |
| `RPC-content_operation_write--publish` | `publish` | F-53 | C-36 | CHANGE_REQUIRED | — | 1 |
| `RPC-content_operation_write--review` | `review` | F-53 | C-36 | CHANGE_REQUIRED | — | 1 |
| `RPC-content_operation_write--unfeature` | `unfeature` | F-53 | C-36 | CHANGE_REQUIRED | — | 1 |
| `RPC-content_operation_write--verify` | `verify` | F-53 | C-36 | CHANGE_REQUIRED | — | 1 |

### rpc `discovery_preferences`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-discovery_preferences--get` | `get` | F-29 | C-20 | CHANGE_REQUIRED | D-01 | 1 |
| `RPC-discovery_preferences--set` | `set` | F-29 | C-20 | CHANGE_REQUIRED | D-01 | 1 |

### rpc `discovery_preview`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-discovery_preview--get` | `get` | F-55 | C-48 | CHANGE_REQUIRED | D-01 | 1 |
| `RPC-discovery_preview--set` | `set` | F-55 | C-48 | CHANGE_REQUIRED | D-01 | 1 |
| `RPC-discovery_preview--status` | `status` | F-55 | C-48 | CHANGE_REQUIRED | — | 1 |

### rpc `experience_catalog`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-experience_catalog--candidates` | `candidates` | F-46 | C-46 | CHANGE_REQUIRED | — | 0 |
| `RPC-experience_catalog--detail` | `detail` | F-46 | C-46 | CHANGE_REQUIRED | — | 1 |
| `RPC-experience_catalog--feed` | `feed` | F-46 | C-46 | RETIRE_CANDIDATE | — | 0 |
| `RPC-experience_catalog--flags` | `flags` | F-46 | C-46 | CHANGE_REQUIRED | — | 1 |

### rpc `experience_catalog_write`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-experience_catalog_write--interest` | `interest` | F-46 | C-46 | CHANGE_REQUIRED | — | 1 |
| `RPC-experience_catalog_write--propose` | `propose` | F-46 | C-46 | CHANGE_REQUIRED | — | 1 |
| `RPC-experience_catalog_write--report` | `report` | F-46 | C-46 | CHANGE_REQUIRED | — | 1 |
| `RPC-experience_catalog_write--save` | `save` | F-46 | C-46 | CHANGE_REQUIRED | — | 2 |
| `RPC-experience_catalog_write--share` | `share` | F-46 | C-46 | CHANGE_REQUIRED | — | 1 |
| `RPC-experience_catalog_write--unsave` | `unsave` | F-46 | C-46 | CHANGE_REQUIRED | — | 1 |
| `RPC-experience_catalog_write--view` | `view` | F-46 | C-46 | CHANGE_REQUIRED | — | 0 |

### rpc `experience_command`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-experience_command--accept` | `accept` | F-46 | C-46 | CHANGE_REQUIRED | — | 1 |
| `RPC-experience_command--after_choice` | `after_choice` | F-46 | C-46 | CHANGE_REQUIRED | — | 1 |
| `RPC-experience_command--apply` | `apply` | F-46 | C-46 | CHANGE_REQUIRED | — | 1 |
| `RPC-experience_command--before_choice` | `before_choice` | F-46 | C-46 | CHANGE_REQUIRED | — | 0 |
| `RPC-experience_command--cancel` | `cancel` | F-46 | C-46 | CHANGE_REQUIRED | — | 0 |
| `RPC-experience_command--feedback` | `feedback` | F-46 | C-46 | CHANGE_REQUIRED | — | 1 |
| `RPC-experience_command--independent` | `independent` | F-46 | C-46 | CHANGE_REQUIRED | — | 0 |
| `RPC-experience_command--ops_announce` | `ops_announce` | F-46 | C-46 | CHANGE_REQUIRED | — | 1 |
| `RPC-experience_command--ops_approve` | `ops_approve` | F-46 | C-46 | CHANGE_REQUIRED | — | 0 |
| `RPC-experience_command--ops_attend` | `ops_attend` | F-46 | C-46 | CHANGE_REQUIRED | — | 0 |
| `RPC-experience_command--ops_cancel_cohort` | `ops_cancel_cohort` | F-46 | C-46 | CHANGE_REQUIRED | — | 0 |
| `RPC-experience_command--ops_cancel_member` | `ops_cancel_member` | F-46 | C-46 | CHANGE_REQUIRED | — | 0 |
| `RPC-experience_command--ops_close` | `ops_close` | F-46 | C-46 | CHANGE_REQUIRED | — | 0 |
| `RPC-experience_command--ops_complete` | `ops_complete` | F-46 | C-46 | CHANGE_REQUIRED | — | 1 |
| `RPC-experience_command--ops_create` | `ops_create` | F-46 | C-46 | CHANGE_REQUIRED | — | 1 |
| `RPC-experience_command--ops_expire` | `ops_expire` | F-46 | C-46 | CHANGE_REQUIRED | — | 0 |
| `RPC-experience_command--ops_invite` | `ops_invite` | F-46 | C-46 | CHANGE_REQUIRED | — | 0 |
| `RPC-experience_command--ops_offer` | `ops_offer` | F-46 | C-46 | CHANGE_REQUIRED | — | 1 |
| `RPC-experience_command--ops_payment` | `ops_payment` | F-41, F-47 | C-47 | RETIRE_CANDIDATE | D-08 | 0 |
| `RPC-experience_command--ops_publish` | `ops_publish` | F-46 | C-46 | CHANGE_REQUIRED | — | 1 |
| `RPC-experience_command--ops_refund` | `ops_refund` | F-41, F-47 | C-47 | RETIRE_CANDIDATE | D-08 | 0 |
| `RPC-experience_command--ops_reject` | `ops_reject` | F-46 | C-46 | CHANGE_REQUIRED | — | 0 |
| `RPC-experience_command--ops_session` | `ops_session` | F-46 | C-46 | CHANGE_REQUIRED | — | 1 |
| `RPC-experience_command--ops_unattend` | `ops_unattend` | F-46 | C-46 | CHANGE_REQUIRED | — | 0 |
| `RPC-experience_command--ops_update` | `ops_update` | F-46 | C-46 | CHANGE_REQUIRED | — | 1 |
| `RPC-experience_command--preference` | `preference` | F-46 | C-46 | CHANGE_REQUIRED | — | 1 |
| `RPC-experience_command--preview` | `preview` | F-46 | C-46 | CHANGE_REQUIRED | — | 0 |
| `RPC-experience_command--self_attendance` | `self_attendance` | F-46 | C-46 | CHANGE_REQUIRED | — | 2 |
| `RPC-experience_command--skip_preference` | `skip_preference` | F-46 | C-46 | CHANGE_REQUIRED | — | 1 |
| `RPC-experience_command--wish` | `wish` | F-46 | C-46 | CHANGE_REQUIRED | — | 0 |

### rpc `experience_connections`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-experience_connections--consent` | `consent` | F-46 | C-46 | CHANGE_REQUIRED | — | 1 |
| `RPC-experience_connections--delete_review` | `delete_review` | F-46 | C-46 | CHANGE_REQUIRED | — | 1 |
| `RPC-experience_connections--interest` | `interest` | F-46 | C-46 | CHANGE_REQUIRED | — | 1 |
| `RPC-experience_connections--mutual_peer` | `mutual_peer` | F-46 | C-46 | CHANGE_REQUIRED | — | 0 |
| `RPC-experience_connections--operator_quality` | `operator_quality` | F-46 | C-46 | CHANGE_REQUIRED | — | 0 |
| `RPC-experience_connections--recall` | `recall` | F-46 | C-46 | CHANGE_REQUIRED | — | 0 |
| `RPC-experience_connections--report_session` | `report_session` | F-46 | C-46 | CHANGE_REQUIRED | — | 1 |
| `RPC-experience_connections--report_targets` | `report_targets` | F-46 | C-46 | CHANGE_REQUIRED | — | 0 |
| `RPC-experience_connections--review` | `review` | F-46 | C-46 | CHANGE_REQUIRED | — | 1 |
| `RPC-experience_connections--status` | `status` | F-46 | C-46 | CHANGE_REQUIRED | — | 0 |

### rpc `experience_follow`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-experience_follow--mine` | `mine` | F-46 | C-46 | CHANGE_REQUIRED | — | 1 |
| `RPC-experience_follow--remove` | `remove` | F-46 | C-46 | CHANGE_REQUIRED | — | 1 |
| `RPC-experience_follow--repeat` | `repeat` | F-46 | C-46 | CHANGE_REQUIRED | — | 2 |
| `RPC-experience_follow--save` | `save` | F-46 | C-46 | CHANGE_REQUIRED | — | 2 |

### rpc `experience_partner`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-experience_partner--apply` | `apply` | F-47 | C-47 | CHANGE_REQUIRED | — | 1 |
| `RPC-experience_partner--list` | `list` | F-47 | C-47 | CHANGE_REQUIRED | — | 1 |
| `RPC-experience_partner--member` | `member` | F-47 | C-47 | CHANGE_REQUIRED | — | 2 |
| `RPC-experience_partner--profile` | `profile` | F-47 | C-47 | CHANGE_REQUIRED | — | 1 |
| `RPC-experience_partner--resubmit` | `resubmit` | F-47 | C-47 | CHANGE_REQUIRED | — | 1 |
| `RPC-experience_partner--review` | `review` | F-47 | C-47 | CHANGE_REQUIRED | — | 1 |

### rpc `experience_query`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-experience_query--after` | `after` | F-46 | C-46 | CHANGE_REQUIRED | — | 1 |
| `RPC-experience_query--catalog` | `catalog` | F-46 | C-46 | CHANGE_REQUIRED | — | 1 |
| `RPC-experience_query--detail` | `detail` | F-46 | C-46 | CHANGE_REQUIRED | — | 1 |
| `RPC-experience_query--mine` | `mine` | F-46 | C-46 | CHANGE_REQUIRED | — | 1 |
| `RPC-experience_query--ops_detail` | `ops_detail` | F-46 | C-46 | CHANGE_REQUIRED | — | 1 |
| `RPC-experience_query--ops_list` | `ops_list` | F-46 | C-46 | CHANGE_REQUIRED | — | 1 |

### rpc `experience_summary`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-experience_summary` | — | F-46 | C-46 | CHANGE_REQUIRED | — | 1 |

### rpc `finish_content_job`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-finish_content_job` | — | F-53 | C-36 | CHANGE_REQUIRED | — | 0 |

### rpc `finish_memory_photo_cleanup`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-finish_memory_photo_cleanup` | — | F-36 | C-28 | CHANGE_REQUIRED | — | 0 |

### rpc `finish_push`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-finish_push` | — | F-48 | C-60 | CHANGE_REQUIRED | D-12 | 0 |

### rpc `friend_activity`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-friend_activity--attend` | `attend` | F-37 | C-58 | CHANGE_REQUIRED | — | 2 |
| `RPC-friend_activity--attest` | `attest` | F-37 | C-58 | CHANGE_REQUIRED | — | 1 |
| `RPC-friend_activity--cancel` | `cancel` | F-37 | C-58 | CHANGE_REQUIRED | — | 1 |
| `RPC-friend_activity--confirm` | `confirm` | F-37 | C-58 | CHANGE_REQUIRED | — | 2 |
| `RPC-friend_activity--list` | `list` | F-37 | C-58 | CHANGE_REQUIRED | — | 1 |
| `RPC-friend_activity--propose` | `propose` | F-37 | C-58 | CHANGE_REQUIRED | — | 1 |
| `RPC-friend_activity--suggest` | `suggest` | F-37 | C-58 | CHANGE_REQUIRED | — | 1 |
| `RPC-friend_activity--vote` | `vote` | F-37 | C-58 | CHANGE_REQUIRED | — | 1 |
| `RPC-friend_activity--withdraw` | `withdraw` | F-37 | C-58 | CHANGE_REQUIRED | — | 1 |

### rpc `friend_commitment`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-friend_commitment--cancel` | `cancel` | F-39, F-40, F-42 | C-29 | CURRENT_MATCH | — | 2 |
| `RPC-friend_commitment--challenge` | `challenge` | F-39, F-40, F-42 | C-31 | CURRENT_MATCH | — | 1 |
| `RPC-friend_commitment--checkin` | `checkin` | F-39, F-40, F-42 | C-31 | CURRENT_MATCH | — | 2 |
| `RPC-friend_commitment--deposit` | `deposit` | F-39, F-40, F-42 | C-30 | CHANGE_REQUIRED | D-08 | 1 |
| `RPC-friend_commitment--dispute` | `dispute` | F-39, F-40, F-42 | C-30 | CHANGE_REQUIRED | D-08 | 1 |
| `RPC-friend_commitment--memory_note` | `memory_note` | F-36, F-39, F-40, F-42 | C-28 | CHANGE_REQUIRED | — | 1 |
| `RPC-friend_commitment--memory_photo_consent` | `memory_photo_consent` | F-36, F-39, F-40, F-42 | C-28 | CHANGE_REQUIRED | — | 1 |
| `RPC-friend_commitment--memory_remove` | `memory_remove` | F-36, F-39, F-40, F-42 | C-28 | CHANGE_REQUIRED | — | 1 |
| `RPC-friend_commitment--memory_status` | `memory_status` | F-36, F-39, F-40, F-42 | C-28 | CHANGE_REQUIRED | — | 4 |
| `RPC-friend_commitment--payment_queue` | `payment_queue` | F-39, F-40, F-41, F-42, F-53 | C-36 | CHANGE_REQUIRED | D-08 | 1 |
| `RPC-friend_commitment--payment_reconcile` | `payment_reconcile` | F-39, F-40, F-41, F-42, F-53 | C-36 | CHANGE_REQUIRED | D-08 | 1 |
| `RPC-friend_commitment--review` | `review` | F-39, F-40, F-42 | C-30 | CHANGE_REQUIRED | — | 1 |
| `RPC-friend_commitment--review_queue` | `review_queue` | F-39, F-40, F-42, F-53 | C-36 | CHANGE_REQUIRED | — | 1 |
| `RPC-friend_commitment--status` | `status` | F-39, F-40, F-42 | C-30 | CHANGE_REQUIRED | — | 3 |
| `RPC-friend_commitment--venues` | `venues` | F-39, F-40, F-42 | C-29 | CURRENT_MATCH | — | 1 |
| `RPC-friend_commitment--withdraw` | `withdraw` | F-39, F-40, F-42 | C-30 | CHANGE_REQUIRED | — | 1 |

### rpc `friend_group`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-friend_group--accept` | `accept` | F-31, F-34, F-38 | C-56 | CHANGE_REQUIRED | D-03 | 1 |
| `RPC-friend_group--activity_agreement` | `activity_agreement` | F-31, F-34, F-38, F-39 | C-29 | CHANGE_REQUIRED | D-03 | 1 |
| `RPC-friend_group--agree_activity` | `agree_activity` | F-31, F-34, F-38, F-39 | C-29 | CHANGE_REQUIRED | D-03 | 1 |
| `RPC-friend_group--chat_entered` | `chat_entered` | F-31, F-34, F-35, F-38 | C-28 | CHANGE_REQUIRED | D-03 | 1 |
| `RPC-friend_group--decline` | `decline` | F-31, F-34, F-38 | C-56 | CHANGE_REQUIRED | D-03 | 2 |
| `RPC-friend_group--extend` | `extend` | F-31, F-34, F-38 | C-58 | CHANGE_REQUIRED | D-03 | 1 |
| `RPC-friend_group--first_activity_seen` | `first_activity_seen` | F-31, F-34, F-35, F-38 | C-28 | CHANGE_REQUIRED | D-03 | 1 |
| `RPC-friend_group--privacy` | `privacy` | F-31, F-34, F-38 | C-58 | CHANGE_REQUIRED | D-03 | 3 |
| `RPC-friend_group--rematch` | `rematch` | F-31, F-33, F-34, F-38 | C-57 | CHANGE_REQUIRED | D-03 | 1 |
| `RPC-friend_group--review` | `review` | F-31, F-34, F-38 | C-58 | CHANGE_REQUIRED | D-03 | 1 |
| `RPC-friend_group--status` | `status` | F-31, F-34, F-38 | C-58 | CHANGE_REQUIRED | D-03 | 1 |
| `RPC-friend_group--team_accept` | `team_accept` | F-31, F-34, F-38 | C-56 | CHANGE_REQUIRED | D-03 | 1 |
| `RPC-friend_group--team_vote` | `team_vote` | F-31, F-34, F-38 | C-55 | CHANGE_REQUIRED | D-03 | 1 |

### rpc `friend_group_conversation`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-friend_group_conversation--dismiss` | `dismiss` | F-37 | C-58 | CHANGE_REQUIRED | — | 1 |
| `RPC-friend_group_conversation--rotate` | `rotate` | F-37 | C-58 | CHANGE_REQUIRED | — | 1 |
| `RPC-friend_group_conversation--status` | `status` | F-37 | C-58 | CHANGE_REQUIRED | — | 1 |

### rpc `friend_points`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-friend_points--interest` | `interest` | F-43 | C-41 | CURRENT_MATCH | — | 2 |
| `RPC-friend_points--program_cost` | `program_cost` | F-43 | C-41 | CURRENT_MATCH | — | 1 |
| `RPC-friend_points--return` | `return` | F-40, F-43 | C-30, C-68 | CHANGE_REQUIRED | — | 0 |
| `RPC-friend_points--revoke_reward` | `revoke_reward` | F-40, F-43 | C-30, C-68 | CHANGE_REQUIRED | — | 0 |
| `RPC-friend_points--wallet` | `wallet` | F-43 | C-41 | CURRENT_MATCH | — | 1 |

### rpc `friend_program`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-friend_program--list` | `list` | F-46 | C-46 | CHANGE_REQUIRED | — | 1 |
| `RPC-friend_program--operations` | `operations` | F-46 | C-46 | CHANGE_REQUIRED | — | 1 |
| `RPC-friend_program--recall_peers` | `recall_peers` | F-46 | C-46 | CHANGE_REQUIRED | — | 1 |
| `RPC-friend_program--recommend` | `recommend` | F-46 | C-46 | CHANGE_REQUIRED | — | 1 |
| `RPC-friend_program--rooms` | `rooms` | F-46 | C-46 | CHANGE_REQUIRED | — | 1 |
| `RPC-friend_program--select` | `select` | F-46 | C-46 | CHANGE_REQUIRED | — | 1 |
| `RPC-friend_program--share` | `share` | F-46 | C-46 | CHANGE_REQUIRED | — | 2 |
| `RPC-friend_program--unselect` | `unselect` | F-46 | C-46 | CHANGE_REQUIRED | — | 1 |

### rpc `group_experience_read`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-group_experience_read--availability` | `availability` | F-56 | C-49 | CHANGE_REQUIRED | — | 1 |
| `RPC-group_experience_read--available_friends` | `available_friends` | F-56 | C-49 | CHANGE_REQUIRED | — | 0 |
| `RPC-group_experience_read--followup` | `followup` | F-56 | C-49 | CHANGE_REQUIRED | — | 1 |
| `RPC-group_experience_read--overview` | `overview` | F-56 | C-49 | CHANGE_REQUIRED | — | 1 |
| `RPC-group_experience_read--planner` | `planner` | F-56 | C-49 | CHANGE_REQUIRED | — | 2 |
| `RPC-group_experience_read--preferences` | `preferences` | F-56 | C-49 | CHANGE_REQUIRED | — | 1 |
| `RPC-group_experience_read--quests` | `quests` | F-56 | C-49 | CHANGE_REQUIRED | — | 1 |
| `RPC-group_experience_read--suggestion` | `suggestion` | F-56 | C-49 | CHANGE_REQUIRED | — | 0 |

### rpc `group_experience_write`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-group_experience_write--availability_clear` | `availability_clear` | F-57 | C-49 | RETIRE_CANDIDATE | — | 1 |
| `RPC-group_experience_write--availability_set` | `availability_set` | F-57 | C-49 | RETIRE_CANDIDATE | — | 0 |
| `RPC-group_experience_write--followup` | `followup` | F-57 | C-49 | RETIRE_CANDIDATE | — | 1 |
| `RPC-group_experience_write--memory_delete` | `memory_delete` | F-57 | C-49 | RETIRE_CANDIDATE | — | 1 |
| `RPC-group_experience_write--memory_save` | `memory_save` | F-57 | C-49 | RETIRE_CANDIDATE | — | 1 |
| `RPC-group_experience_write--preferences` | `preferences` | F-57 | C-49 | RETIRE_CANDIDATE | — | 1 |
| `RPC-group_experience_write--quest_complete` | `quest_complete` | F-57 | C-49 | RETIRE_CANDIDATE | — | 1 |
| `RPC-group_experience_write--quest_start` | `quest_start` | F-57 | C-49 | RETIRE_CANDIDATE | — | 0 |
| `RPC-group_experience_write--role_claim` | `role_claim` | F-57 | C-49 | RETIRE_CANDIDATE | — | 0 |
| `RPC-group_experience_write--role_release` | `role_release` | F-57 | C-49 | RETIRE_CANDIDATE | — | 1 |

### rpc `group_journey_lightning`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-group_journey_lightning` | — | F-56 | C-49 | CHANGE_REQUIRED | — | 0 |

### rpc `group_moments`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-group_moments--config` | `config` | F-36 | C-28 | CHANGE_REQUIRED | — | 1 |
| `RPC-group_moments--react` | `react` | F-36 | C-28 | CHANGE_REQUIRED | — | 1 |
| `RPC-group_moments--reactions` | `reactions` | F-36 | C-28 | CHANGE_REQUIRED | — | 1 |
| `RPC-group_moments--status` | `status` | F-36 | C-28 | CHANGE_REQUIRED | — | 1 |

### rpc `group_notification_preferences`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-group_notification_preferences--get` | `get` | F-60 | C-59 | CHANGE_REQUIRED | D-03 | 1 |
| `RPC-group_notification_preferences--set` | `set` | F-60 | C-59 | CHANGE_REQUIRED | D-03 | 1 |

### rpc `group_preflight`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-group_preflight` | — | F-34 | C-27 | CHANGE_REQUIRED | — | 1 |

### rpc `group_recruitment`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-group_recruitment--apply` | `apply` | F-56 | C-49 | RETIRE_CANDIDATE | — | 0 |
| `RPC-group_recruitment--consent` | `consent` | F-56 | C-49 | CHANGE_REQUIRED | — | 1 |
| `RPC-group_recruitment--detail` | `detail` | F-56 | C-49 | CHANGE_REQUIRED | — | 1 |
| `RPC-group_recruitment--list` | `list` | F-56 | C-49 | RETIRE_CANDIDATE | — | 0 |
| `RPC-group_recruitment--manage` | `manage` | F-56 | C-49 | CHANGE_REQUIRED | — | 1 |
| `RPC-group_recruitment--mine` | `mine` | F-56 | C-49 | CHANGE_REQUIRED | — | 1 |
| `RPC-group_recruitment--refresh` | `refresh` | F-56 | C-49 | CHANGE_REQUIRED | — | 2 |
| `RPC-group_recruitment--review` | `review` | F-56 | C-49 | CHANGE_REQUIRED | — | 2 |
| `RPC-group_recruitment--settings` | `settings` | F-56 | C-49 | CHANGE_REQUIRED | — | 2 |
| `RPC-group_recruitment--summary` | `summary` | F-56 | C-49 | CHANGE_REQUIRED | — | 1 |
| `RPC-group_recruitment--withdraw` | `withdraw` | F-56 | C-49 | CHANGE_REQUIRED | — | 1 |

### rpc `group_recruitment_before_pilot`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-group_recruitment_before_pilot--consent` | `consent` | F-56 | C-49 | RETIRE_CANDIDATE | — | 0 |
| `RPC-group_recruitment_before_pilot--detail` | `detail` | F-56 | C-49 | RETIRE_CANDIDATE | — | 0 |
| `RPC-group_recruitment_before_pilot--manage` | `manage` | F-56 | C-49 | RETIRE_CANDIDATE | — | 0 |
| `RPC-group_recruitment_before_pilot--mine` | `mine` | F-56 | C-49 | RETIRE_CANDIDATE | — | 0 |
| `RPC-group_recruitment_before_pilot--refresh` | `refresh` | F-56 | C-49 | RETIRE_CANDIDATE | — | 0 |
| `RPC-group_recruitment_before_pilot--review` | `review` | F-56 | C-49 | RETIRE_CANDIDATE | — | 0 |
| `RPC-group_recruitment_before_pilot--settings` | `settings` | F-56 | C-49 | RETIRE_CANDIDATE | — | 0 |
| `RPC-group_recruitment_before_pilot--summary` | `summary` | F-56 | C-49 | RETIRE_CANDIDATE | — | 0 |
| `RPC-group_recruitment_before_pilot--withdraw` | `withdraw` | F-56 | C-49 | RETIRE_CANDIDATE | — | 0 |

### rpc `guard_v16_group_push`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-guard_v16_group_push` | — | F-48 | C-60 | CHANGE_REQUIRED | D-12 | 0 |

### rpc `intent_catalog`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-intent_catalog--list` | `list` | F-53 | C-36 | CHANGE_REQUIRED | — | 1 |
| `RPC-intent_catalog--manage` | `manage` | F-53 | C-36 | CHANGE_REQUIRED | — | 1 |
| `RPC-intent_catalog--save_activity` | `save_activity` | F-53 | C-36 | CHANGE_REQUIRED | — | 1 |
| `RPC-intent_catalog--save_alias` | `save_alias` | F-53 | C-36 | CHANGE_REQUIRED | — | 1 |
| `RPC-intent_catalog--save_preset` | `save_preset` | F-53 | C-36 | CHANGE_REQUIRED | — | 0 |

### rpc `invite_readiness`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-invite_readiness--refresh` | `refresh` | F-20 | C-07 | CHANGE_REQUIRED | D-03 | 1 |

### rpc `joint_experience`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-joint_experience--accept` | `accept` | F-45 | C-42 | CURRENT_MATCH | — | 1 |
| `RPC-joint_experience--decline` | `decline` | F-45 | C-42 | CURRENT_MATCH | — | 1 |
| `RPC-joint_experience--list` | `list` | F-45 | C-42 | CURRENT_MATCH | — | 1 |
| `RPC-joint_experience--recommend` | `recommend` | F-45 | C-42 | CURRENT_MATCH | — | 1 |
| `RPC-joint_experience--request` | `request` | F-45 | C-42 | CURRENT_MATCH | — | 1 |
| `RPC-joint_experience--withdraw` | `withdraw` | F-45 | C-42 | CURRENT_MATCH | — | 1 |

### rpc `kakao_route_current`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-kakao_route_current` | — | F-19 | C-69 | CHANGE_REQUIRED | — | 0 |

### rpc `lightning_read`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-lightning_read--candidates` | `candidates` | F-56 | C-49 | RETIRE_CANDIDATE | — | 0 |
| `RPC-lightning_read--detail` | `detail` | F-56 | C-49 | CHANGE_REQUIRED | — | 1 |
| `RPC-lightning_read--groups` | `groups` | F-56 | C-49 | RETIRE_CANDIDATE | — | 0 |
| `RPC-lightning_read--list` | `list` | F-56 | C-49 | CHANGE_REQUIRED | — | 1 |
| `RPC-lightning_read--venues` | `venues` | F-56 | C-49 | RETIRE_CANDIDATE | — | 0 |

### rpc `lightning_write`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-lightning_write--accept` | `accept` | F-56 | C-49 | CHANGE_REQUIRED | — | 1 |
| `RPC-lightning_write--cancel` | `cancel` | F-56 | C-49 | CHANGE_REQUIRED | — | 1 |
| `RPC-lightning_write--complete` | `complete` | F-56 | C-49 | CHANGE_REQUIRED | — | 1 |
| `RPC-lightning_write--create` | `create` | F-56 | C-49 | RETIRE_CANDIDATE | — | 0 |
| `RPC-lightning_write--decline` | `decline` | F-56 | C-49 | CHANGE_REQUIRED | — | 1 |
| `RPC-lightning_write--revise` | `revise` | F-56 | C-49 | RETIRE_CANDIDATE | — | 0 |
| `RPC-lightning_write--withdraw` | `withdraw` | F-56 | C-49 | CHANGE_REQUIRED | — | 1 |

### rpc `manage_memory_photo`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-manage_memory_photo` | — | F-36 | C-28 | CHANGE_REQUIRED | — | 0 |

### rpc `my_activity_facts`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-my_activity_facts--list` | `list` | F-59 | C-43 | CHANGE_REQUIRED | — | 1 |

### rpc `partner_business`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-partner_business--list` | `list` | F-47 | C-47 | CHANGE_REQUIRED | — | 1 |
| `RPC-partner_business--record` | `record` | F-47 | C-47 | CHANGE_REQUIRED | — | 1 |
| `RPC-partner_business--report` | `report` | F-47 | C-47 | CHANGE_REQUIRED | — | 1 |
| `RPC-partner_business--terms` | `terms` | F-47 | C-47 | CHANGE_REQUIRED | — | 1 |

### rpc `pending_memory_photo_cleanup`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-pending_memory_photo_cleanup` | — | F-36 | C-28 | CHANGE_REQUIRED | — | 0 |

### rpc `pilot_access`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-pilot_access--approve` | `approve` | F-08, F-10 | C-50 | CHANGE_REQUIRED | — | 1 |
| `RPC-pilot_access--consent` | `consent` | F-08, F-10 | C-50 | CHANGE_REQUIRED | — | 1 |
| `RPC-pilot_access--status` | `status` | F-08, F-10 | C-50 | CHANGE_REQUIRED | — | 1 |
| `RPC-pilot_access--switch` | `switch` | F-08, F-10 | C-50 | CHANGE_REQUIRED | — | 1 |
| `RPC-pilot_access--visit` | `visit` | F-08, F-10 | C-50 | CHANGE_REQUIRED | — | 1 |

### rpc `pilot_ai_reserve`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-pilot_ai_reserve` | — | F-50 | C-35 | CHANGE_REQUIRED | — | 0 |

### rpc `pilot_apple_event`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-pilot_apple_event` | — | F-07 | C-23 | CHANGE_REQUIRED | — | 0 |

### rpc `pilot_face_preview_for`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-pilot_face_preview_for` | — | F-10 | C-70 | CHANGE_REQUIRED | — | 0 |

### rpc `pilot_face_review`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-pilot_face_review--approve_in_person` | `approve_in_person` | F-10, F-53 | C-05 | CHANGE_REQUIRED | — | 1 |
| `RPC-pilot_face_review--approve_video` | `approve_video` | F-10, F-53 | C-05 | CHANGE_REQUIRED | — | 1 |
| `RPC-pilot_face_review--list` | `list` | F-10, F-53 | C-05 | CHANGE_REQUIRED | — | 1 |
| `RPC-pilot_face_review--retake` | `retake` | F-10, F-53 | C-05 | CHANGE_REQUIRED | — | 1 |

### rpc `pilot_health`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-pilot_health` | — | F-53 | C-36 | CHANGE_REQUIRED | — | 1 |

### rpc `pilot_identity`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-pilot_identity` | — | F-08 | C-04 | CHANGE_REQUIRED | D-04 | 0 |

### rpc `pilot_operations`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-pilot_operations--email_consent` | `email_consent` | F-53 | C-36 | CHANGE_REQUIRED | — | 1 |
| `RPC-pilot_operations--email_preference` | `email_preference` | F-53 | C-36 | CHANGE_REQUIRED | — | 1 |
| `RPC-pilot_operations--email_queue` | `email_queue` | F-53 | C-36 | CHANGE_REQUIRED | — | 1 |
| `RPC-pilot_operations--email_reserve` | `email_reserve` | F-53 | C-36 | CHANGE_REQUIRED | — | 1 |
| `RPC-pilot_operations--email_sent` | `email_sent` | F-53 | C-36 | CHANGE_REQUIRED | — | 1 |
| `RPC-pilot_operations--participant` | `participant` | F-53 | C-36 | CHANGE_REQUIRED | — | 1 |
| `RPC-pilot_operations--phone_change` | `phone_change` | F-04, F-53 | C-64 | CHANGE_REQUIRED | D-05 | 1 |
| `RPC-pilot_operations--status` | `status` | F-53 | C-36 | CHANGE_REQUIRED | — | 1 |

### rpc `pilot_payment_begin`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-pilot_payment_begin` | — | F-41 | C-30 | RETIRE_CANDIDATE | D-08 | 0 |

### rpc `pilot_payment_cancel_ready`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-pilot_payment_cancel_ready` | — | F-41 | C-30 | RETIRE_CANDIDATE | D-08 | 0 |

### rpc `pilot_payment_claim`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-pilot_payment_claim` | — | F-41 | C-30 | RETIRE_CANDIDATE | D-08 | 0 |

### rpc `pilot_payment_finish`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-pilot_payment_finish` | — | F-41 | C-30 | RETIRE_CANDIDATE | D-08 | 0 |

### rpc `pilot_payment_lookup`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-pilot_payment_lookup` | — | F-41 | C-30 | RETIRE_CANDIDATE | D-08 | 0 |

### rpc `pilot_payment_observe`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-pilot_payment_observe` | — | F-41 | C-30 | RETIRE_CANDIDATE | D-08 | 0 |

### rpc `pilot_photo_retention`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-pilot_photo_retention` | — | F-16 | C-37 | CURRENT_MATCH | — | 0 |

### rpc `pilot_profile_photo`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-pilot_profile_photo` | — | F-16 | C-37 | CURRENT_MATCH | — | 0 |

### rpc `pilot_profile_photo_readable`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-pilot_profile_photo_readable` | — | F-16 | C-37 | CURRENT_MATCH | — | 0 |

### rpc `product_observation`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-product_observation--detail` | `detail` | F-53 | C-36 | CHANGE_REQUIRED | — | 1 |
| `RPC-product_observation--interest_composer_opened` | `interest_composer_opened` | F-53 | C-36 | CHANGE_REQUIRED | — | 1 |
| `RPC-product_observation--interest_received` | `interest_received` | F-53 | C-36 | CHANGE_REQUIRED | — | 1 |
| `RPC-product_observation--joint_composer_opened` | `joint_composer_opened` | F-53 | C-36 | CHANGE_REQUIRED | — | 1 |
| `RPC-product_observation--post_activity_action_selected` | `post_activity_action_selected` | F-53 | C-36 | CHANGE_REQUIRED | — | 1 |
| `RPC-product_observation--search` | `search` | F-53 | C-36 | CHANGE_REQUIRED | — | 1 |

### rpc `program_exchange`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-program_exchange--read` | `read` | F-46 | C-46 | CHANGE_REQUIRED | — | 1 |
| `RPC-program_exchange--save` | `save` | F-46 | C-46 | CHANGE_REQUIRED | — | 1 |

### rpc `push_authorize_deliveries`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-push_authorize_deliveries` | — | F-48 | C-60 | CHANGE_REQUIRED | D-12 | 0 |

### rpc `push_claim_receipts`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-push_claim_receipts` | — | F-48 | C-60 | CHANGE_REQUIRED | D-12 | 0 |

### rpc `push_claim_retries`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-push_claim_retries` | — | F-48 | C-60 | CHANGE_REQUIRED | D-12 | 0 |

### rpc `push_delivery_metrics`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-push_delivery_metrics` | — | F-48 | C-60 | CHANGE_REQUIRED | D-12 | 0 |

### rpc `push_destination`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-push_destination` | — | F-48 | C-59 | CHANGE_REQUIRED | D-03 | 1 |

### rpc `push_materialize_deliveries`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-push_materialize_deliveries` | — | F-48 | C-60 | CHANGE_REQUIRED | D-12 | 0 |

### rpc `push_preview_preference`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-push_preview_preference` | — | F-48, F-60 | C-44 | CURRENT_MATCH | — | 1 |

### rpc `push_record_receipts`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-push_record_receipts` | — | F-48 | C-60 | CHANGE_REQUIRED | D-12 | 0 |

### rpc `push_record_tickets`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-push_record_tickets` | — | F-48 | C-60 | CHANGE_REQUIRED | D-12 | 0 |

### rpc `reconcile_push_installation`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-reconcile_push_installation` | — | F-48 | C-26 | CHANGE_REQUIRED | D-12 | 1 |

### rpc `record_face`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-record_face` | — | F-10 | C-05 | CURRENT_MATCH | — | 0 |

### rpc `record_face_before_pilot`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-record_face_before_pilot` | — | F-10 | C-05 | RETIRE_CANDIDATE | — | 0 |

### rpc `record_identity`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-record_identity` | — | F-08 | C-04 | CHANGE_REQUIRED | D-04 | 0 |

### rpc `record_identity_before_pilot`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-record_identity_before_pilot` | — | F-08 | C-04 | RETIRE_CANDIDATE | — | 0 |

### rpc `situation_home`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-situation_home--clear_recent` | `clear_recent` | F-46 | C-46 | CHANGE_REQUIRED | — | 0 |
| `RPC-situation_home--favorite` | `favorite` | F-46 | C-46 | CHANGE_REQUIRED | — | 0 |
| `RPC-situation_home--list` | `list` | F-46 | C-46 | CHANGE_REQUIRED | — | 0 |
| `RPC-situation_home--record` | `record` | F-46 | C-46 | CHANGE_REQUIRED | — | 0 |
| `RPC-situation_home--save_preset` | `save_preset` | F-46, F-53 | C-46 | CHANGE_REQUIRED | — | 1 |

### rpc `social_pods`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-social_pods--block_member` | `block_member` | F-45, F-46, F-52 | C-34 | CHANGE_REQUIRED | — | 1 |
| `RPC-social_pods--block_post` | `block_post` | F-52 | C-34 | CURRENT_MATCH | — | 0 |
| `RPC-social_pods--conversation` | `conversation` | F-45, F-46 | C-42 | CHANGE_REQUIRED | — | 0 |
| `RPC-social_pods--move` | `move` | F-45, F-46 | C-42 | CHANGE_REQUIRED | — | 1 |
| `RPC-social_pods--opt` | `opt` | F-45, F-46 | C-42 | CHANGE_REQUIRED | — | 1 |
| `RPC-social_pods--post` | `post` | F-45, F-46 | C-42 | CHANGE_REQUIRED | — | 0 |
| `RPC-social_pods--prefer` | `prefer` | F-45, F-46 | C-42 | CHANGE_REQUIRED | — | 2 |
| `RPC-social_pods--report_member` | `report_member` | F-45, F-46, F-52 | C-34 | CHANGE_REQUIRED | — | 1 |
| `RPC-social_pods--report_post` | `report_post` | F-52 | C-34 | CURRENT_MATCH | — | 0 |
| `RPC-social_pods--report_program` | `report_program` | F-46 | C-46 | CHANGE_REQUIRED | — | 1 |
| `RPC-social_pods--status` | `status` | F-46 | C-42 | CHANGE_REQUIRED | — | 1 |

### rpc `social_profile`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-social_profile--mine` | `mine` | F-13, F-25 | C-11 | CHANGE_REQUIRED | — | 1 |
| `RPC-social_profile--set_lifestyle` | `set_lifestyle` | F-13, F-25 | C-11 | CHANGE_REQUIRED | — | 1 |
| `RPC-social_profile--view` | `view` | F-13, F-25 | C-22 | CHANGE_REQUIRED | — | 1 |
| `RPC-social_profile--wishlist` | `wishlist` | F-13, F-25 | C-40 | CHANGE_REQUIRED | — | 1 |

### rpc `social_story`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-social_story--clear` | `clear` | F-56 | C-49 | CHANGE_REQUIRED | — | 1 |
| `RPC-social_story--clear_v7` | `clear_v7` | F-56 | C-49 | CHANGE_REQUIRED | — | 1 |
| `RPC-social_story--discover_v7` | `discover_v7` | F-56 | C-49 | CHANGE_REQUIRED | — | 0 |
| `RPC-social_story--get` | `get` | F-56 | C-49 | CHANGE_REQUIRED | — | 1 |
| `RPC-social_story--get_v7` | `get_v7` | F-56 | C-49 | CHANGE_REQUIRED | — | 1 |
| `RPC-social_story--photo_v7` | `photo_v7` | F-56 | C-49 | RETIRE_CANDIDATE | — | 1 |
| `RPC-social_story--report` | `report` | F-56 | C-49 | CHANGE_REQUIRED | — | 1 |
| `RPC-social_story--report_v7` | `report_v7` | F-56 | C-49 | CHANGE_REQUIRED | — | 1 |
| `RPC-social_story--set` | `set` | F-56 | C-49 | RETIRE_CANDIDATE | — | 0 |
| `RPC-social_story--set_v7` | `set_v7` | F-56 | C-49 | RETIRE_CANDIDATE | — | 0 |
| `RPC-social_story--view` | `view` | F-56 | C-49 | CHANGE_REQUIRED | — | 1 |
| `RPC-social_story--view_v7` | `view_v7` | F-56 | C-49 | CHANGE_REQUIRED | — | 1 |

### rpc `socialing`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-socialing--accept_link` | `accept_link` | F-21, F-29, F-30, F-31, F-33 | C-15 | CHANGE_REQUIRED | D-03 | 1 |
| `RPC-socialing--accept_peer` | `accept_peer` | F-21, F-29, F-30, F-31, F-33 | C-15 | CHANGE_REQUIRED | D-03 | 1 |
| `RPC-socialing--cancel` | `cancel` | F-20, F-29, F-30, F-31, F-33 | C-65 | CHANGE_REQUIRED | D-03 | 1 |
| `RPC-socialing--confirm` | `confirm` | F-29, F-30, F-31, F-33 | C-20 | CHANGE_REQUIRED | D-01, D-03, D-04 | 1 |
| `RPC-socialing--decline` | `decline` | F-21, F-29, F-30, F-31, F-33 | C-15 | CHANGE_REQUIRED | D-03 | 1 |
| `RPC-socialing--districts` | `districts` | F-19, F-29, F-30, F-31, F-33 | C-38 | CHANGE_REQUIRED | D-03 | 1 |
| `RPC-socialing--invite` | `invite` | F-20, F-29, F-30, F-31, F-33 | C-07 | CHANGE_REQUIRED | D-03 | 1 |
| `RPC-socialing--invite_peer` | `invite_peer` | F-20, F-23, F-29, F-30, F-31, F-33 | C-07 | CHANGE_REQUIRED | D-03 | 2 |
| `RPC-socialing--peers` | `peers` | F-23, F-29, F-30, F-31, F-33 | C-06 | CHANGE_REQUIRED | D-01, D-03 | 1 |
| `RPC-socialing--revise` | `revise` | F-29, F-30, F-31, F-33 | C-20 | CHANGE_REQUIRED | D-01, D-03 | 1 |
| `RPC-socialing--rotate_link` | `rotate_link` | F-20, F-29, F-30, F-31, F-33 | C-07 | CHANGE_REQUIRED | D-03 | 1 |
| `RPC-socialing--round_choices` | `round_choices` | F-29, F-30, F-31, F-33 | C-55 | CHANGE_REQUIRED | D-03, D-04 | 1 |
| `RPC-socialing--round_rematch` | `round_rematch` | F-29, F-30, F-31, F-33 | C-57 | CHANGE_REQUIRED | D-03 | 1 |
| `RPC-socialing--round_status` | `round_status` | F-29, F-30, F-31, F-33 | C-27 | CHANGE_REQUIRED | D-03 | 1 |
| `RPC-socialing--solo` | `solo` | F-29, F-30, F-31, F-33 | C-20 | CHANGE_REQUIRED | D-01, D-03 | 1 |
| `RPC-socialing--start_team` | `start_team` | F-29, F-30, F-31, F-33 | C-20 | CHANGE_REQUIRED | D-01, D-03, D-04 | 1 |
| `RPC-socialing--status` | `status` | F-29, F-30, F-31, F-33, F-59 | C-27, C-43 | CHANGE_REQUIRED | D-03 | 1 |

### rpc `socialing_activity_credit`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-socialing_activity_credit--status` | `status` | F-40 | C-57 | CHANGE_REQUIRED | — | 1 |
| `RPC-socialing_activity_credit--use` | `use` | F-40 | C-57 | CHANGE_REQUIRED | — | 1 |

### rpc `socialing_benefits`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-socialing_benefits--claim` | `claim` | F-44 | C-45 | CHANGE_REQUIRED | — | 1 |
| `RPC-socialing_benefits--create` | `create` | F-44 | C-45 | CHANGE_REQUIRED | — | 0 |
| `RPC-socialing_benefits--enable` | `enable` | F-44 | C-45 | CHANGE_REQUIRED | — | 0 |
| `RPC-socialing_benefits--list` | `list` | F-44 | C-45 | CHANGE_REQUIRED | — | 1 |
| `RPC-socialing_benefits--redeem` | `redeem` | F-44 | C-45 | CHANGE_REQUIRED | — | 1 |

### rpc `socialing_feedback`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-socialing_feedback--read` | `read` | F-45 | C-42 | CURRENT_MATCH | — | 1 |
| `RPC-socialing_feedback--save` | `save` | F-45 | C-42 | CURRENT_MATCH | — | 1 |

### rpc `socialing_hold`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-socialing_hold--hold` | `hold` | F-40 | C-57 | CHANGE_REQUIRED | — | 1 |
| `RPC-socialing_hold--status` | `status` | F-40 | C-57 | CHANGE_REQUIRED | — | 0 |

### rpc `socialing_invite_preview`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-socialing_invite_preview` | — | F-20 | C-08, C-25 | CHANGE_REQUIRED | D-03, D-09 | 1 |

### rpc `socialing_missions`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-socialing_missions--complete` | `complete` | F-37 | C-58 | CHANGE_REQUIRED | — | 1 |
| `RPC-socialing_missions--list` | `list` | F-37 | C-58 | CHANGE_REQUIRED | — | 1 |

### rpc `socialing_partner_chat`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-socialing_partner_chat--list` | `list` | F-47 | C-47 | CHANGE_REQUIRED | — | 2 |
| `RPC-socialing_partner_chat--send` | `send` | F-47 | C-47 | CHANGE_REQUIRED | — | 1 |

### rpc `socialing_photo`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-socialing_photo` | — | F-36 | C-28 | CHANGE_REQUIRED | — | 0 |

### rpc `socialing_pilot_metrics`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-socialing_pilot_metrics` | — | F-53 | C-36 | CHANGE_REQUIRED | — | 0 |

### rpc `socialing_plan`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-socialing_plan--availability` | `availability` | F-39 | C-29 | CURRENT_MATCH | — | 1 |
| `RPC-socialing_plan--choose` | `choose` | F-39 | C-29 | CURRENT_MATCH | — | 1 |
| `RPC-socialing_plan--list` | `list` | F-39 | C-29 | CURRENT_MATCH | — | 1 |

### rpc `socialing_shares`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-socialing_shares--list` | `list` | F-56 | C-49 | CHANGE_REQUIRED | — | 1 |
| `RPC-socialing_shares--post` | `post` | F-56 | C-49 | RETIRE_CANDIDATE | — | 0 |
| `RPC-socialing_shares--remove` | `remove` | F-56 | C-49 | CHANGE_REQUIRED | — | 1 |
| `RPC-socialing_shares--report` | `report` | F-56 | C-49 | CHANGE_REQUIRED | — | 2 |

### rpc `store_kakao_route`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-store_kakao_route` | — | F-19 | C-69 | CHANGE_REQUIRED | — | 0 |

### rpc `transit_consent`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-transit_consent--allow` | `allow` | F-19 | C-69 | CHANGE_REQUIRED | — | 0 |
| `RPC-transit_consent--get` | `get` | F-19 | C-69 | CHANGE_REQUIRED | — | 1 |
| `RPC-transit_consent--revoke` | `revoke` | F-19 | C-69 | CHANGE_REQUIRED | — | 0 |

### rpc `universal_intent`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-universal_intent--delete` | `delete` | — | — | UNMAPPED | — | 0 |
| `RPC-universal_intent--list` | `list` | — | — | UNMAPPED | — | 0 |
| `RPC-universal_intent--pause` | `pause` | — | — | UNMAPPED | — | 0 |
| `RPC-universal_intent--reactivate` | `reactivate` | — | — | RETIRE_CANDIDATE | — | 0 |
| `RPC-universal_intent--save` | `save` | — | — | RETIRE_CANDIDATE | — | 0 |

### rpc `v15_album_photo`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-v15_album_photo` | — | F-36 | C-28 | CHANGE_REQUIRED | — | 0 |

### rpc `v15_pilot_metrics`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-v15_pilot_metrics` | — | F-53 | C-36 | CHANGE_REQUIRED | — | 0 |

### rpc `v15_team_invite_preview`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-v15_team_invite_preview` | — | F-20 | C-08, C-25 | CHANGE_REQUIRED | D-03, D-09 | 1 |

### rpc `v15_team_onboarding`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-v15_team_onboarding--accept` | `accept` | F-20, F-21, F-27 | C-15 | CHANGE_REQUIRED | D-03, D-09 | 1 |
| `RPC-v15_team_onboarding--cancel` | `cancel` | F-20, F-21, F-27 | C-65 | CHANGE_REQUIRED | D-03 | 1 |
| `RPC-v15_team_onboarding--decline` | `decline` | F-20, F-21, F-27 | C-15 | CHANGE_REQUIRED | D-03, D-09 | 1 |
| `RPC-v15_team_onboarding--disconnect` | `disconnect` | F-20, F-21, F-25, F-27 | C-52 | CHANGE_REQUIRED | D-03 | 1 |
| `RPC-v15_team_onboarding--invite` | `invite` | F-20, F-21, F-27 | C-07 | CHANGE_REQUIRED | D-03 | 1 |
| `RPC-v15_team_onboarding--status` | `status` | F-20, F-21, F-27 | C-13 | CHANGE_REQUIRED | D-03 | 1 |

### rpc `v16_departure_summary`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-v16_departure_summary` | — | — | — | UNMAPPED | — | 0 |

### rpc `v16_moment_media`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-v16_moment_media` | — | F-36 | C-28 | CHANGE_REQUIRED | — | 0 |

### rpc `v16_pilot_metrics`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-v16_pilot_metrics` | — | F-53 | C-36 | CHANGE_REQUIRED | — | 0 |

### rpc `v5_product_metrics`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-v5_product_metrics` | — | F-53 | C-36 | CHANGE_REQUIRED | — | 0 |

### rpc `v7_discovery`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-v7_discovery--preferences` | `preferences` | F-55 | C-48 | CHANGE_REQUIRED | D-01 | 0 |
| `RPC-v7_discovery--profile` | `profile` | F-55 | C-48 | RETIRE_CANDIDATE | D-01 | 0 |
| `RPC-v7_discovery--search` | `search` | F-55 | C-48 | RETIRE_CANDIDATE | D-01 | 0 |
| `RPC-v7_discovery--settings` | `settings` | F-55 | C-48 | CHANGE_REQUIRED | D-01 | 0 |

### rpc `v7_market`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-v7_market--catalog` | `catalog` | F-53 | C-36 | CHANGE_REQUIRED | — | 0 |
| `RPC-v7_market--cohort` | `cohort` | F-53 | C-36 | CHANGE_REQUIRED | — | 1 |
| `RPC-v7_market--my_wait` | `my_wait` | F-53 | C-36 | CHANGE_REQUIRED | — | 0 |
| `RPC-v7_market--ops_access` | `ops_access` | F-53 | C-36 | CHANGE_REQUIRED | — | 1 |
| `RPC-v7_market--ops_campaign` | `ops_campaign` | F-53 | C-36 | CHANGE_REQUIRED | — | 1 |
| `RPC-v7_market--ops_catalog` | `ops_catalog` | F-53 | C-36 | CHANGE_REQUIRED | — | 1 |
| `RPC-v7_market--ops_experiment` | `ops_experiment` | F-53 | C-36 | CHANGE_REQUIRED | — | 1 |
| `RPC-v7_market--ops_review` | `ops_review` | F-53 | C-36 | CHANGE_REQUIRED | — | 1 |
| `RPC-v7_market--ops_supply` | `ops_supply` | F-53 | C-36 | CHANGE_REQUIRED | — | 1 |
| `RPC-v7_market--ops_unlist` | `ops_unlist` | F-53 | C-36 | CHANGE_REQUIRED | — | 1 |
| `RPC-v7_market--track` | `track` | F-53 | C-36 | CHANGE_REQUIRED | — | 1 |
| `RPC-v7_market--visit` | `visit` | F-53 | C-36 | CHANGE_REQUIRED | — | 0 |
| `RPC-v7_market--wait` | `wait` | F-53 | C-36 | RETIRE_CANDIDATE | — | 0 |
| `RPC-v7_market--withdraw` | `withdraw` | F-53 | C-36 | CHANGE_REQUIRED | — | 0 |

### rpc `v7_market_metrics`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-v7_market_metrics` | — | F-53 | C-36 | CHANGE_REQUIRED | — | 0 |

### rpc `v7_proposal`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-v7_proposal--accept` | `accept` | F-45 | C-42 | CURRENT_MATCH | — | 1 |
| `RPC-v7_proposal--cancel` | `cancel` | F-45 | C-42 | CURRENT_MATCH | — | 1 |
| `RPC-v7_proposal--challenge` | `challenge` | F-45 | C-42 | CURRENT_MATCH | — | 1 |
| `RPC-v7_proposal--chat` | `chat` | F-45 | C-28 | CHANGE_REQUIRED | — | 1 |
| `RPC-v7_proposal--checkin` | `checkin` | F-45 | C-42 | CURRENT_MATCH | — | 1 |
| `RPC-v7_proposal--consent` | `consent` | F-45 | C-42 | CURRENT_MATCH | — | 1 |
| `RPC-v7_proposal--create` | `create` | F-45 | C-42 | CURRENT_MATCH | — | 1 |
| `RPC-v7_proposal--detail` | `detail` | F-45 | C-42 | CURRENT_MATCH | — | 1 |
| `RPC-v7_proposal--edit` | `edit` | F-45 | C-42 | CURRENT_MATCH | — | 1 |
| `RPC-v7_proposal--freeze` | `freeze` | F-45 | C-42 | CURRENT_MATCH | — | 1 |
| `RPC-v7_proposal--join` | `join` | F-45 | C-42 | CURRENT_MATCH | — | 1 |
| `RPC-v7_proposal--list` | `list` | F-45 | C-42 | CURRENT_MATCH | — | 1 |
| `RPC-v7_proposal--mock_deposit` | `mock_deposit` | F-40, F-45 | C-30 | CHANGE_REQUIRED | — | 1 |
| `RPC-v7_proposal--search` | `search` | F-45 | C-42 | CURRENT_MATCH | — | 1 |
| `RPC-v7_proposal--send` | `send` | F-45 | C-42 | CURRENT_MATCH | — | 1 |
| `RPC-v7_proposal--withdraw` | `withdraw` | F-45 | C-42 | CURRENT_MATCH | — | 1 |

### rpc `v7_relationship`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-v7_relationship--group` | `group` | F-25 | C-40 | CHANGE_REQUIRED | — | 1 |
| `RPC-v7_relationship--group_interest` | `group_interest` | F-25 | C-40 | CHANGE_REQUIRED | — | 1 |
| `RPC-v7_relationship--interest` | `interest` | F-25 | C-40 | CHANGE_REQUIRED | — | 0 |
| `RPC-v7_relationship--list` | `list` | F-25 | C-40 | CHANGE_REQUIRED | — | 0 |

### rpc `v82_people`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `RPC-v82_people--save` | `save` | F-55 | C-48 | CHANGE_REQUIRED | — | 0 |
| `RPC-v82_people--save_settings` | `save_settings` | F-55 | C-48 | CHANGE_REQUIRED | — | 3 |
| `RPC-v82_people--search` | `search` | F-55 | C-48 | CHANGE_REQUIRED | — | 1 |
| `RPC-v82_people--settings` | `settings` | F-55 | C-48 | CHANGE_REQUIRED | — | 1 |

### storage `Supabase Storage bucket 'group-memories' (private)`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `STORAGE-group-memories` | — | F-36 | C-28 | CHANGE_REQUIRED | — | 0 |

### storage `Supabase Storage bucket 'group-moments' (private)`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `STORAGE-group-moments` | — | F-36 | C-28 | CHANGE_REQUIRED | — | 0 |

### storage `Supabase Storage bucket 'profile-photos' (private)`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `STORAGE-profile-photos` | — | F-16 | C-37 | CURRENT_MATCH | — | 1 |

### table `public.chat_policy_revisions`

| contract_id | action | F-ID | C-ID | status | D-영향 | 소비자 |
|---|---|---|---|---|---|---:|
| `TABLE-chat_policy_revisions--select` | `select('revision')` | F-35, F-50 | C-28 | CHANGE_REQUIRED | — | 1 |
