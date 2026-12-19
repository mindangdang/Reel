# 01. 제품 명세 (복원본)

> 기준선: main `b28752f7cfd02a72382d5dc63666a383e630fe72` (PR #46 merge, 2026-12-20 00:45 KST).
> 이 문서군은 Expo → SwiftUI 전환 감사 산출물이다. 관측 사실 / 추론 / 설계 제안 / Owner Decision을 구분해 표기한다.
> ID 체계: 기능 `F-`, 계약 `C-`, 기술부채 `TD-`, 삭제 후보 `RM-`, 작업 `T-`, Owner Decision `OD-`.

## 1. 결론: 두 개의 서로 다른 제품이 공존한다 (관측 사실)

- **Expo 제품 (V15→V17.3)**: 친구 동반 2:2 소셜링 전체 — 초대/수락 → 각자 조건 제출 → 라운드 후보(≤3팀) 개별 투표 → 상호 선택 시 4인 그룹 → 48시간 그룹 채팅/Moment → 최신 약속 버전 4인 동의 → 각자 20C 예치 → GPS 체크인 → 반환·참석 기록 → 검증된 공동참석 기반 후속 요청(`docs/USER_WORKFLOW.md:9-20`). 공개 활동/프로그램·공동참여·혜택·운영 콘솔 등 보조면도 구현돼 있다. 단 실제 공급자(Google/Apple/Kakao/PASS/APNs/FCM/PortOne)는 전부 CONFIG_REQUIRED이고 실현금은 범위 외다(`docs/V17.3_OWNER_ACTIONS.md:16`). **운영 검증 완료(`PRODUCTION_VERIFIED`)로 판정할 기능은 없다.**
- **SwiftUI 제품 (`ios/`)**: 온보딩 + 팀 구성 UI만 있고 **서버 미연결**이다(`ios/README.md:3`). Release 서비스는 async 19개 전부 `.notConnected` throw, 동기 3개 nil, `deleteAccount` no-op(`ios/Reel/Onboarding/OnboardingService.swift:112-135`)이라 로그인 첫 탭에서 차단된다. `OnboardingService` 23메서드 중 기존 백엔드와 의미가 완전히 일치하는 것은 **0개**(부분 대응 11, 부재 12)다. 상세 매핑은 [02 §6](02_CODEBASE_AUDIT.md) 부록.
- Swift 쪽 제품 의미는 상당 부분 이미 결정돼 있다: `ios/` 코드에는 2026-12-18~19 날짜가 박힌 사용자 결정/요청 주석 77건이 있고(Kakao 제외, 동의 첫 화면, 전화 인증 대체 경로, 다중 초대 ≤5·SMS/Push 분기, 수락자 중 초대자 선택, AI 사진/활동 추천, 불투명 탐색+예상 대기 등), 본 문서는 이를 최신 명시 요구(`REQUIRED`/`RETIRED`)로 반영했다. 따라서 전환은 "Expo 기능을 Swift로 옮기는 작업"이 아니라, **결정된 Swift 의미를 서버 계약으로 구현하고, 남은 설계 문제(연령 보증, OTP 자리수, 미선택자 처리, 매칭 안전 보장 등)를 OD로 해소하는 작업**이다. Swift 화면에 없다는 이유만으로 기존 기능을 폐기로 판정하지 않았으며, 대체 메커니즘이 결정된 경우(F-26/F-29/F-31)만 '현행 명세대로는 폐기'로 표기하고 확정 확인을 OD-01/OD-02에 남겼다.

## 2. 복원된 제품 명세

### 2.1 가치와 대상

- 가치: "친구 한 명과 팀을 이루고 공통 활동을 할 다른 두 사람을 만나도록 돕는다"(`docs/V17.0_PRODUCT_SPEC.md:3`). 혼자 가입·매칭이 아니라 친구 동반 2:2가 핵심이며, 가입을 위해 초대한 친구와 실제로 같은 만남에 참석한 관계는 별도 관리한다.
- 대상(파일럿): 만 19세 이상, 16–24세 대학생 한 생활권, 초기 후보 KAIST·궁동·어은동, 4–6그룹(`docs/PILOT_RUNBOOK.md:7-8`). 일반 대중/10개 언어 확장은 어떤 제품 문서도 승인하지 않았다 — SwiftUI 로컬라이제이션(10개 언어, 652키)은 미승인 확장이다(OD-15).
- 수익화: **미결정.** "사용자 기능은 무료"(`docs/ARCHITECTURE.md`), 크레딧 유료 판매는 후속 범위(`docs/V15.0_CREDIT_ECONOMY.md:3`). 크레딧은 행동 설계 장치(획득: 초대 수락 100C, 첫 상호 답장 5C, 미션 5C, 검증 참석 30C; 지출: 자발적 재탐색 20C/40C+대기, 예치 20C)이며, 병행하는 5,000원 카드 보증금(PortOne)과 어느 쪽이 출시 시스템인지 미결정이다(OD-04).

### 2.2 사용자 흐름 A — Expo 2:2 흐름 (구현된 정본 후보)

1. 로그인/가입: Google·Apple 네이티브, Kakao·웹 PKCE, 이메일 OTP(`frontend/src/lib/auth-config.ts:12-15`). 가입 의도(login/register)는 UID+세션에 바인딩돼 재개된다.
2. 본인인증: PASS(Edge `pilot-verification` + PortOne, CONFIG_REQUIRED) 또는 mock; 얼굴은 운영자 검토(`pilot_face_review`, AAL2·감사·30일 만료). 동의(약관·개인정보·공개 범위)는 기록 저장.
3. 프로필: 닉네임·소개·관심사 10개, 사진(변경 시 재인증), 활동지역(구 단위) + GPS 거리 위치 분리.
4. 친구 초대: 1:1 초대 링크 생성/재발급/만료, 수신자는 로그인·인증 후 명시 수락. 연결된 친구 중 1명을 골라 팀 신청.
5. 매칭: 각자 조건(활동·시간·예산·관계 선호·공개 동의) 제출 → 라운드 후보 ≤3팀, 사진 비공개 상태로 개별 투표, 4인 상호 선택이 배정 조건. 미배정 시 무료 대기, 양측 동의 시 유료 재탐색(사전 비용 고지).
6. 그룹: 배정 시 4인 그룹+공통 날짜 개설, 48시간(+24시간 연장, 정족수 충돌 OD-10) 그룹 채팅·Moment 사진·소개 미션.
7. 약속: 장소·시간·비용 제안, 최신 버전 4인 동의(변경 시 동의 초기화), 각자 20C 예치, GPS 체크인(창 -30/+60분·100m·정확도 50m), 반환/몰수/이의제기.
8. 후속: 검증된 공동참석을 전제로 호감 메시지·공동 참여·직접 제안. 홈/채팅/프로필 3탭 + 상태별 다음 행동.
9. 보조면: 공개 활동·프로그램 카탈로그/신청, 공급자 운영, 장소 혜택, 사람 탐색(범위 제한), 기존 모집·번개·스토리 기록 조회, 운영 콘솔(파일럿·모더레이션·콘텐츠·마켓).

### 2.3 사용자 흐름 B — Swift 온보딩/팀 흐름 (UI만 존재)

1. 시작 화면(둘러보기 없음 — 2026-12-18 결정으로 제거 `OnboardingStartView.swift:3`) → 동의 첫 화면(2026-12-18 결정 `ConsentStepView.swift:3`) → Google/Apple 로그인(Demo만 동작, Kakao는 2026-12-18 사용자 결정으로 제외 `OnboardingModel.swift:8`) 또는 초대 링크 수신(welcome 단계에서만 처리, 이후 단계에서는 소실 — `ios/Reel/ReelApp.swift:27`).
2. PASS 본인인증이 기본 경로(24세 고정 mock)이고 전화번호·인증번호·성별 단계는 스위치로 꺼져 있다(2026-12-18 결정 `OnboardingModel.swift:30-32`). PASS가 성별을 여성·남성으로만 알려 줘서, 다른 성별 가입자를 위한 전화번호 SMS OTP + 자기신고 생일 대체 경로가 별도로 결정됐다(`OnboardingModel.swift:36-38`; UI 4자리이나 자리수 자체는 미결정). PASS 미성년 기록은 기기에 남아 전화 경로도 막는다(2026-12-18 결정 `OnboardingModel.swift:61-64`). 얼굴 확인은 자동 성공 mock(실서비스는 운영자 검토 전제).
3. 얼굴 → 활동지역(서버와 같은 구·시·군 한 단어 규칙 `RegionStepView.swift:6`, `OnboardingModel.swift:318-325`; GPS 좌표는 지역명과 분리 보관) → 프로필(관심사 178개·≥3개·인원 표시, 선택정보 키·MBTI·학교·직업·소셜 ID 등, AI 사진, 3D 프로필 카드).
4. 친구 초대(완성 카드 뒤 마지막, 2026-12-18 요청): 연락처에서 회원 조회(동기·가짜 판정, opt-in 회원만 반환하는 계약), 전화번호 다중 초대 ≤5명(회원=Push/비회원=SMS 분기, 3분 재전송), 수락해도 바로 팀이 되지 않고 초대자가 수락자 중 1명 선택(2026-12-19 결정 `OnboardingService.swift:75-76`). 미선택자 통지는 서버 의무로 명시됐으나 만료·재초대 규칙은 미결정.
5. 팀 프로필(이름·소개) → 팀 plan(되는 날·활동 직접 입력이 메인+AI 추천·대략 장소 단일 제출) → 불투명 탐색("AI가 살펴보고 있어요" 문구 순환, 2026-12-19 요청) + 예상 대기(가능하면 표시, 불가하면 숨김 — Demo 고정값 2일)에서 흐름 종료. 배정·채팅·약속·예치·체크인 화면 없음.

두 흐름의 의미 차이는 단순 UI 차이가 아니다: 매칭 모델, 친구/팀 형성, 로그인 제공자는 Swift 쪽 결정이 이미 내려졌고(OD-01/OD-02/OD-05는 결정 이행의 설계 문제로 재범위화), 본인인증 보증(OD-03)과 돈(OD-04)은 여전히 열려 있다.

## 3. Feature Matrix (F-01~F-60)

상태: `PRODUCTION_VERIFIED` 없음(운영 검증 증거 없음). `IMPLEMENTED`=실구현 존재·운영 미확인, `PARTIAL`, `MOCK_ONLY`=데모/모의만, `ABSENT`, `UNKNOWN`.
포함 여부: `REQUIRED`=최신 명시 요구, `PROPOSED`=제안·승인 필요, `RETIRED`=명시 폐기 근거, `UNDECIDED`=불명확/충돌.

| Feature ID | 기능 | Swift | Expo | Backend | 목표 포함 | 근거 |
|---|---|---|---|---|---|---|
| F-01 | OAuth 로그인/가입 (Google·Apple) | MOCK_ONLY | IMPLEMENTED | PARTIAL | REQUIRED | Swift `signIn:43` Demo만; Expo `oauth-native.ts:53,77`; 실공급자 CONFIG_REQUIRED `V17.3_OWNER_ACTIONS.md` Google/Apple 행 |
| F-02 | Kakao 로그인 | ABSENT | IMPLEMENTED | PARTIAL | RETIRED | **2026-12-18 사용자 결정으로 제외** `OnboardingModel.swift:8` "카카오는 뺐다". 서버에는 남아 있음. 잔여: 기존 Kakao 계정 이관/복구 설계(OD-05) |
| F-03 | 이메일 OTP 가입/확인 | ABSENT | IMPLEMENTED | IMPLEMENTED | RETIRED | Swift 제공자 집합이 Apple/Google로 완결(`OnboardingModel.swift:9-10`, `ios/README.md:243`)돼 앱 내 이메일 OTP는 폐기. 잔여: 기존 이메일 계정 복구/이관(OD-05), 웹 폴백은 OD-19 |
| F-04 | 전화번호 SMS OTP (대체 경로) | MOCK_ONLY | ABSENT | ABSENT | REQUIRED | **2026-12-18 사용자 요청** `OnboardingModel.swift:36-38`(PASS 성별 한계 대체 경로). UI 4자리(`PhoneStepView.swift:163`)이나 자리수는 미결정 — Supabase 최소 6자리와 충돌, 4자리 유지 시 커스텀 OTP 필요(OD-05) |
| F-05 | 세션 유지·계정 전환 캐시 격리 | ABSENT | IMPLEMENTED | IMPLEMENTED | REQUIRED | Expo `lib/api.ts:39-76`, `session-storage.ts`; Swift Keychain/세션 0 |
| F-06 | 가입 의도(login/register) 바인딩·재개 | PARTIAL | IMPLEMENTED | IMPLEMENTED | REQUIRED | Expo auth-intent 테스트; Swift 단계 재개는 메모리뿐, 재시작 소실 |
| F-07 | 계정 삭제 요청 | MOCK_ONLY | IMPLEMENTED | PARTIAL | REQUIRED | Swift `deleteAccount:107` 동기 no-op; Expo `delete_request` `app-contract.ts:43`; Apple revoke 미구현 게이트 |
| F-08 | PASS 본인인증 (19세+) | MOCK_ONLY | PARTIAL | PARTIAL | REQUIRED | Swift `verifyIdentity:49` 고정값; Expo `mock_identity`+Edge pilot-verification, PortOne 계약 CONFIG_REQUIRED |
| F-09 | 자기신고 생일 연령 폴백 | MOCK_ONLY | ABSENT | ABSENT | REQUIRED | 전화 경로의 일부로 결정(`OnboardingModel.swift:36-38`). 19세 보증 방법은 서버/운영 설계로 남음(OD-03, `ios/README.md:95`) |
| F-10 | 얼굴 확인 (운영자 검토) | MOCK_ONLY | IMPLEMENTED | IMPLEMENTED | REQUIRED | Expo `pilot_face_review`, AAL2·감사·30일 만료 `PROVIDER_SETUP.md:20-21`; Swift `checkFace:51` 자동 성공 mock |
| F-11 | 동의 (약관·개인정보·마케팅, 기록 저장) | PARTIAL | IMPLEMENTED | IMPLEMENTED | REQUIRED | 동의가 첫 화면(2026-12-18 결정 `ConsentStepView.swift:3`, `OnboardingModel.swift:21`). Swift는 게이트만, 기록·전문 없음; Expo terms 액션+정책 버전 등록 |
| F-12 | 공개 범위 동의 (기본정보·인증사진) | ABSENT | IMPLEMENTED | IMPLEMENTED | REQUIRED | `USER_WORKFLOW.md:14`; 사진은 상호 선택 후 공개 `:15` |
| F-13 | 프로필 (닉네임·소개·관심사 10개) | MOCK_ONLY | IMPLEMENTED | IMPLEMENTED | REQUIRED | Expo `save_profile`; Swift `saveProfile:67` 저장 안 함 |
| F-14 | 관심사 178개·≥3개·인원 표시 | MOCK_ONLY | ABSENT | ABSENT | REQUIRED | `InterestCatalog.swift:15-73`(기존 10개 id 보존 `:2`), `interestPeople:65` 가짜 수. 날짜 박힌 결정 주석은 없으나 흐름에 내장+`ios/README.md:237`이 서버 확장을 전제로 서술(근거 강도 B). 잔여: 서버 카탈로그/매핑, 인원 수 정의·개인정보(OD-07) |
| F-15 | 선택정보 (키·MBTI·학교·직업·성격·소셜 ID 등) | PARTIAL | PARTIAL | ABSENT | REQUIRED | 2026-12-18 요청으로 추가·건너뛰기 가능·프로필 탭에서 채움(`FinishStepViews.swift:4`, `OnboardingHost.swift:55`). Swift extras UI만, 저장소 없음. 잔여: 스키마, 항목별 공개 범위, 소셜 ID 소유 검증·공개 시점(OD-07) |
| F-16 | 프로필 사진·변경 시 재인증 | PARTIAL | IMPLEMENTED | IMPLEMENTED | REQUIRED | Expo `/photo-change`, profile-photos 서명 URL; Swift 촬영/선택 UI만 업로드 없음 |
| F-17 | AI 프로필 사진 (배경·조명 변환+동일성 판정) | MOCK_ONLY | ABSENT | ABSENT | REQUIRED | **2026-12-18 사용자 요청** `AIPhotoView.swift:4-9`(얼굴 불변, 원본 선택 가능, 동일성 비교로 달라진 결과 폐기, AI 표기). Swift `makeAIPhotos:63` 색보정. 잔여: 공급자/모델, 동일성 임계, 원본 보존(OD-07/OD-11) |
| F-18 | 프로필 카드 (3D·사람 오려내기) | PARTIAL | ABSENT | ABSENT | REQUIRED | 2026-12-18 요청으로 재디자인(`ProfileCard.swift:8,11`). Vision 오려내기는 실기기 미검증, 폴백은 단일 레이어 |
| F-19 | 활동지역 (구·시·군) + GPS 거리 위치 분리 | PARTIAL | IMPLEMENTED | IMPLEMENTED | REQUIRED | Swift도 서버와 같은 구·시·군 한 단어 규칙(`RegionStepView.swift:6`, `OnboardingModel.swift:318-325`)이라 계약 충돌 없음. 동 단위는 팀 plan 장소(F-30)라는 별도 필드. 잔여: 원본 GPS 업로드/보존/동의(OD-08) |
| F-20 | 친구 초대 링크 생성/재발급/만료 | ABSENT | IMPLEMENTED | IMPLEMENTED | REQUIRED | `v15_team_onboarding`, 오류 분류 `USER_WORKFLOW.md:12`; Swift 링크 수신만 |
| F-21 | 초대 수락 (로그인·인증 후 명시 수락, 재개) | MOCK_ONLY | IMPLEMENTED | IMPLEMENTED | REQUIRED | Swift `answerInvite:83` 의미 상이(선택 대기); Expo 초대 계정 바인딩 |
| F-22 | 전화번호 다중 초대 (≤5, SMS/Push 분기, 3분 재전송) | MOCK_ONLY | ABSENT | ABSENT | REQUIRED | ≤5 2026-12-18 결정(`FriendStepView.swift:7`), 회원 Push/비회원 SMS 분기(`OnboardingService.swift:54-56`), 재전송 3분(`:57-58`). 잔여: 스팸·열거, 미선택자 만료(OD-02) |
| F-23 | 연락처에서 회원 조회 | MOCK_ONLY | PARTIAL | ABSENT | REQUIRED | 가입한 친구 프로필 표시 2026-12-18 요청(`FriendStepView.swift:23`), opt-in 회원만 반환하는 계약(`OnboardingService.swift:52`). Swift `member:53` 동기·가짜. 잔여: 해시 비교+rate-limit 설계(OD-02) |
| F-24 | 지인 차단 (연락처 해시) | ABSENT | IMPLEMENTED | IMPLEMENTED | REQUIRED | `contact-privacy/ContactPrivacy.tsx`, HMAC·마스킹 |
| F-25 | 친구 목록 (연결된 친구 vs 실제 만난 친구) | ABSENT | IMPLEMENTED | IMPLEMENTED | REQUIRED | `/friends`, `v7_relationship` |
| F-26 | 팀 구성: 연결된 친구 1명 선택해 신청 | ABSENT | IMPLEMENTED | IMPLEMENTED | RETIRED | 현행 명세대로는 폐기 — 결정된 흐름(F-22/F-27)에 연결된 친구 목록에서 고르는 단계가 없다. 명시 폐기 주석은 없어 대체 추론(근거 강도 C)이며, 하이브리드 의도 없음 확정은 OD-02에서 확인 |
| F-27 | 팀 구성: 다중 수락자 중 초대자가 1명 선택 | MOCK_ONLY | ABSENT | ABSENT | REQUIRED | **2026-12-19 사용자 결정** `OnboardingService.swift:75-76` "수락해도 바로 팀이 되지 않는다". 미선택자 통지는 서버 의무(`:79`), 만료·재초대 규칙은 OD-02 |
| F-28 | 팀 프로필 (이름·소개) | MOCK_ONLY | ABSENT | ABSENT | REQUIRED | 결정된 팀 흐름 순서에 포함(`TeamFlowView.swift:3-5`), 이름 12자·소개 30자·상대 팀에 표시. Swift `saveTeam:87`. 잔여: 저장소 신설 vs 흡수(OD-09) |
| F-29 | 매칭 조건 (각자 활동·시간·예산·선호·동의) | ABSENT | IMPLEMENTED | IMPLEMENTED | RETIRED | 현행 명세대로는 폐기 — 결정된 팀 plan(F-30)에 예산·목적·성별 선호·비용 상한 필드가 없다. 대체 추론(근거 강도 C), 해당 차원의 의도적 제거 확정은 OD-01에서 확인 |
| F-30 | 팀 plan (되는 날·활동·대략 장소) 단일 제출 | MOCK_ONLY | PARTIAL | PARTIAL | REQUIRED | 활동 직접 입력이 메인(2026-12-19 요청 `TeamPlanViews.swift:133`), 대략 장소·주거지 주변 옵션(`:283`), 동네 자동완성(`:548`). Swift `savePlan:99`. 잔여: 저장 의미·만료·장소 좌표 개인정보(OD-09) |
| F-31 | 라운드 후보 검토 (≤3팀)·개별 투표·모두 거절 | ABSENT | IMPLEMENTED | IMPLEMENTED | RETIRED | 현행 명세대로는 폐기 — 결정된 탐색은 불투명(F-32)이고 상대 팀 방울 표시도 제거 결정(`TeamSearchViews.swift:83`). 대체 추론(근거 강도 C)이며 상호 선택·사진 비공개 보장의 대체 여부 확정은 OD-01에서 확인 |
| F-32 | 불투명 탐색+매칭 시 푸시+예상 대기 | MOCK_ONLY | ABSENT | ABSENT | REQUIRED | 탐색 화면·"AI가 살펴보고 있어요" 문구 순환 2026-12-19 요청(`TeamSearchViews.swift:4,276`), 예상 대기는 가능하면 표시·불가하면 숨김(`OnboardingService.swift:100-101`). 잔여: 매칭 알고리즘, 상호 동의/안전 보장, 문구 진실성(OD-01/OD-11) |
| F-33 | 미배정 무료 대기·유료 재탐색 (양측 동의·사전 비용 고지) | ABSENT | IMPLEMENTED | IMPLEMENTED | REQUIRED | `USER_WORKFLOW.md:16`, 20C/40C+대기 |
| F-34 | 배정 결과·공통 날짜·그룹 개설 | ABSENT | IMPLEMENTED | IMPLEMENTED | REQUIRED | Swift 흐름은 탐색 화면에서 종료 |
| F-35 | 그룹 채팅 (텍스트·실시간·정책 리비전) | ABSENT | IMPLEMENTED | IMPLEMENTED | REQUIRED | `chat/` 15파일, realtime 채널, `chat_policy_revisions` |
| F-36 | Moment 사진 공유·반응·인용 답장·업로드 재개 | ABSENT | IMPLEMENTED | IMPLEMENTED | REQUIRED | `group_moments` RPC+Edge, 초안 영속 |
| F-37 | 소개 미션·선택 미션·대화 개입 질문 | ABSENT | IMPLEMENTED | IMPLEMENTED | UNDECIDED | 보상 2C vs 5C 충돌(§4 X-05); 개입 상한 규칙 `SOCIAL_ENGAGEMENT_DESIGN.md` |
| F-38 | 그룹 수명 (48h+24h 연장·종료·장기 전환) | ABSENT | IMPLEMENTED | IMPLEMENTED | REQUIRED | 연장 정족수 3 vs 4 충돌(§4 X-02) — 포함은 REQUIRED, 규칙은 Owner Decision |
| F-39 | 약속 조율 (장소·시간·비용 제안, 최신 버전 4인 동의) | ABSENT | IMPLEMENTED | IMPLEMENTED | REQUIRED | `/group-appointment/[id]`, 변경 시 동의 초기화 |
| F-40 | 크레딧 예치 20C·반환·몰수·이의제기 | ABSENT | IMPLEMENTED | IMPLEMENTED | REQUIRED | `friend_commitment`, `/dispute`; 원장 보존 의무 |
| F-41 | 카드 보증금 5,000원 (PortOne) | ABSENT | IMPLEMENTED | PARTIAL | UNDECIDED | `pilot-payments` Edge, `/payment`; V17.3 실현금 범위 외와 충돌 |
| F-42 | GPS 체크인·참석 판정 | ABSENT | IMPLEMENTED | IMPLEMENTED | REQUIRED | `/checkin`, 창 -30/+60분·100m·정확도 50m(카드 경로 기준) |
| F-43 | 크레딧 지갑·원장 조회 | ABSENT | IMPLEMENTED | IMPLEMENTED | REQUIRED | `/friend-points`(가드 미선언 P1), `friend_points` RPC |
| F-44 | 장소 혜택 교환 | ABSENT | IMPLEMENTED | IMPLEMENTED | UNDECIDED | `/benefit-redemption`, `socialing_benefits`; 수익 조건 없음 |
| F-45 | 공동참석 후 후속 (호감 메시지·공동 참여·직접 제안) | ABSENT | IMPLEMENTED | IMPLEMENTED | REQUIRED | 검증 참석 전제, 수락 후 개인 대화. 단 UUID 직접 제안은 차단됨(F-58) |
| F-46 | 공개 활동·프로그램 카탈로그/신청/공지 | ABSENT | IMPLEMENTED | IMPLEMENTED | UNDECIDED | `/experiences`, experience-programs 27파일; 보조면 범위 결정 필요 |
| F-47 | 공급자/파트너 운영 | ABSENT | IMPLEMENTED | IMPLEMENTED | UNDECIDED | `/experience-operations`, `/experience-partners`, partner_business |
| F-48 | 푸시 알림 (인박스·Communication·설치 fence·목적지 검증) | PARTIAL | IMPLEMENTED | IMPLEMENTED | REQUIRED | Expo `lib/push.ts`+Swift 확장; Swift는 권한 요청만, 토큰·엔타이틀먼트 없음. 실기기 CONFIG_REQUIRED |
| F-49 | 딥링크·구버전 링크 호환 | PARTIAL | IMPLEMENTED | IMPLEMENTED | REQUIRED | Expo 구버전 표+app-links 9경로; Swift `reel://`만, welcome 외 소실 |
| F-50 | AI 자연어 의도 해석 (로컬 Gemma) | ABSENT | PARTIAL | PARTIAL | UNDECIDED | FastAPI 3경로, 로컬 게이트, 파일럿 AI off·프로덕션 미배포 |
| F-51 | AI 활동 추천 (두 사람 관심사 분석) | MOCK_ONLY | ABSENT | ABSENT | REQUIRED | **2026-12-19 사용자 요청, 서버에서 구현** `OnboardingService.swift:92-94`. Swift `activityIdeas:95` 고정 6개는 폴백. 잔여: 모델/규칙, 사용 데이터 범위, 비용(OD-11) |
| F-52 | 신고·차단 | ABSENT | IMPLEMENTED | IMPLEMENTED | REQUIRED | `/report` 인바운드 7, 차단 시 캐시 리셋 |
| F-53 | 운영 콘솔 (파일럿·모더레이션·콘텐츠·마켓) | ABSENT | IMPLEMENTED | IMPLEMENTED | UNDECIDED | `/pilot-operations`, `/moderation`, `/content-admin`, `/market-admin`; 네이티브 포함 여부 결정(웹 유지 권장) |
| F-54 | 가입 전 둘러보기 (예시 흐름) | PARTIAL | IMPLEMENTED | ABSENT | RETIRED | **2026-12-18 사용자 결정으로 제거** `OnboardingStartView.swift:3` "둘러보기(A04)는 뺐다". Expo `/reel-preview` 웹 잔류 여부는 OD-06/OD-19 |
| F-55 | 사람 탐색 (범위 제한: 프로그램/참석/커뮤니티/친구) | ABSENT | IMPLEMENTED | IMPLEMENTED | UNDECIDED | `/people`, `v82_people`; 무작위 탐색은 폐기(F-57) |
| F-56 | 기존 모집·번개·스토리 기록 조회/관리 | ABSENT | IMPLEMENTED | IMPLEMENTED | UNDECIDED | 신규 쓰기는 폐기(F-57), 기존 기록·주소 유지 계약 |
| F-57 | 폐기된 신규 쓰기: 무작위 사람 탐색, 자유 그룹 모집 신청/OPEN, 번개 생성, 스토리 작성, 독립 일상공유 작성, try-together/그룹경험/활동라이브러리, AI 채팅 UI | ABSENT | ABSENT | PARTIAL | RETIRED | V17.1 manifest A1/A2/A3/B1/B2/C1/D1/E1/F1-F3, 마이그레이션 152-155 쓰기 차단; 기록·읽기·삭제는 보존. Backend PARTIAL은 차단+보존 공존 |
| F-58 | UUID+낡은 opt-in 직접 제안 | ABSENT | PARTIAL | PARTIAL | RETIRED | V17.1 A4, 마이그레이션 154 차단; 만난 관계 기반 제안(F-45)은 유지 |
| F-59 | 홈·채팅·프로필 3탭 + 상태별 다음 행동 | ABSENT | IMPLEMENTED | IMPLEMENTED | REQUIRED | `(tabs)/_layout.tsx:13-17`; Swift 홈 없음 |
| F-60 | 설정·개인정보·고객지원·알림 설정 | ABSENT | IMPLEMENTED | IMPLEMENTED | REQUIRED | `/settings` 인바운드 24, `/notifications`, push_preview_preference |

집계(행 단위): REQUIRED 43, PROPOSED 0, UNDECIDED 9 (F-37, F-41, F-44, F-46, F-47, F-50, F-53, F-55, F-56), RETIRED 8 (F-02, F-03, F-26, F-29, F-31, F-54, F-57, F-58). PROPOSED가 0인 것은 기존 13개가 전부 날짜 박힌 사용자 결정/요청으로 REQUIRED가 됐기 때문이며, F-14는 근거 강도 B(결정 주석 없음), F-26/F-29/F-31 폐기는 근거 강도 C(대체 추론, OD-01/OD-02 확정 확인 필요)다. Swift IMPLEMENTED 0 / PARTIAL 9 / MOCK_ONLY 17 / ABSENT 34. Expo IMPLEMENTED 43 / PARTIAL 6 / ABSENT 11. Backend IMPLEMENTED 38 / PARTIAL 9 / ABSENT 13.

조사 도메인 커버리지: 인증·세션·계정삭제 F-01~F-07, 본인인증·동의 F-08~F-12, 프로필·사진·관심사·지역 F-13~F-19, 친구 검색·초대·수락 F-20~F-25, 팀 생성·선택·프로필 F-26~F-28, 매칭 F-29~F-34, 그룹·채팅·미디어 F-35~F-38, 활동·약속·체크인 F-39·F-42·F-45·F-46, 크레딧·예치·반환 F-40·F-41·F-43·F-44, 푸시·딥링크 F-48·F-49, AI F-17·F-50·F-51, 관리자·운영·안전·신고 F-52·F-53·F-60.

## 4. 문서·구현 충돌 (관측 사실)

| ID | 충돌 | 근거 | 처리 |
|---|---|---|---|
| X-01 | 탭 수: "네 개의 하단 탭" vs 3탭 | `docs/SOCIAL_ENGAGEMENT_DESIGN.md:11` vs `docs/USER_WORKFLOW.md`, 코드 `(tabs)/_layout.tsx:13-17` | 코드/V17이 정본, SOCIAL 문서가 낡음 |
| X-02 | 그룹 연장 정족수: 4명 vs 3명 | `docs/USER_WORKFLOW.md:104` vs `docs/SOCIAL_ENGAGEMENT_DESIGN.md:21,29` (둘 다 `AGENTS.md:3` 인용) | OD-10, 서버 테스트로 실측 필요 |
| X-03 | 그룹 형태: 3–6인·14일 읽기전용 vs 정확히 4인·48+24h | `docs/ARCHITECTURE.md` vs `docs/SOCIAL_ENGAGEMENT_DESIGN.md:27-33` | OD-10 |
| X-04 | 돈: 20C 예치 vs 5,000원 카드 vs 실현금 범위 외 | `USER_WORKFLOW.md:17`, `ARCHITECTURE.md`/`PILOT_RUNBOOK.md:17`, `V17.3_OWNER_ACTIONS.md:16` | OD-04 |
| X-05 | 미션 보상: 소개 미션 2C vs 5C | `SOCIAL_ENGAGEMENT_DESIGN.md:7` vs `V15.0_CREDIT_ECONOMY.md:8-9` | OD-10에 포함 |
| X-06 | 후보 공개: 무료 소개+파트너 채팅 vs 라운드 투표+사진 비공개 | `SOCIAL_ENGAGEMENT_DESIGN.md:7` vs `USER_WORKFLOW.md:15` | OD-01 |
| X-07 | 사진 보존: 30일 vs 영속 Moment vs 앨범 동의 | `SOCIAL_ENGAGEMENT_DESIGN.md:7`, `V17.0_PRODUCT_SPEC.md:9` | OD-13 |
| X-08 | AI 자세: 파일럿 AI off·로컬 Gemma만 vs Swift AI 추천/사진/탐색 문구가 사용자 요청으로 핵심 흐름에 포함 | `PILOT_RUNBOOK.md:7`, `DEPLOYMENT_RUNBOOK.md:7` vs `AIPhotoView.swift:4`, `OnboardingService.swift:92-94`, `TeamSearchViews.swift:276` | OD-11 (포함은 결정, 공급자/진실성은 미결정) |
| X-09 | 문서 인덱스 낡음: 현행/최신이 V17.1/V16.1에서 멈춤, V17.2/V17.3·REEL_DESIGN_SPEC·ios/README 미수록 | `docs/README.md:20-21,33-38`, `RELEASES.md` | OD-17, T-006 |
| X-10 | 루트 README가 삭제된 "Reel AI" 진입 안내, SwiftUI 전환 언급 전무 | `README.md`, `AGENTS.md`, `docs/DEVELOPMENT.md` (grep 무히트) | T-006, T-043 |
| X-11 | Swift vs 서버 계약: Kakao 제외(결정됨), 관심사 178 vs 10, 4자리 UI vs 6자리 OTP 하한, 선택정보/소셜/AI사진/plan 저장소 없음. 활동지역은 양쪽 모두 구·시·군 규칙으로 일치 | `ios/README.md` "서버를 붙일 때 정해야 할 것", `OnboardingModel.swift:8,318-325` | OD-01~OD-09 (결정 이행 설계) |
| X-12 | 디자인 정본: REEL_DESIGN_SPEC(2026-12-17) vs VISUAL_DESIGN_SPEC vs DESIGN_SYSTEM(V11.3 섹션 포함) | `docs/README.md:14`는 VISUAL만 색인 | OD-17 |
| X-13 | V17.0 라우트 인벤토리(76파일)에 `/reel-preview` 없음, 라우트 수 표기 76/78→68/69 혼재 | `docs/V17.0_ROUTE_INVENTORY.md` vs 현재 69파일 | 본 감사 §02 부록이 정본 |
| X-14 | 과거 "제거 가능 DB 함수 47개" manifest 미보존, 재감사 결과 미해결 4+안전 제거 1 | `docs/V17.3_*` 기록 | 오래된 제거 수 주장은 미증명으로 취급 |
| X-15 | 원격 LLM 모드 존재 vs "자연어 분석은 로컬 Gemma만" 문서 | `backend/app/core/settings.py:96-107` vs `docs/DEVELOPMENT.md` | OD-11 |
| X-16 | Branch Protection "확인 불가" 기록 vs 실제 없음 | PR #46 본문 vs 2026-12-20 Settings 직접 확인([02 §1](02_CODEBASE_AUDIT.md)) | 없음이 사실, T-002 |

V16.1–V17.3 제거 주장 표본 검증: 삭제 주장 경로 10개(`/ai`, `/try-together` 등)는 실제로 부재하고, 유지/호환 주장 경로 18개는 존재함을 baseline에서 대조했다. 서버 쓰기 차단 마이그레이션 152–155의 실행 재검증은 하지 않았다(정적 분석 한계).

## 5. Owner Decisions (OD-01~OD-22)

사용자 승인 없이 제품 기능의 유지·폐기를 확정하지 않는다. 아래 중 OD-01/02/03/05/07/08/09/11은 **포함 여부가 날짜 박힌 사용자 결정으로 이미 정해진 항목의 남은 설계 문제**로 재범위화했고, 나머지는 결정 필요 사항이다. 권장안은 감사 제안일 뿐이다. 각 OD의 결정 작업과 차단 관계는 [05 §3](05_MIGRATION_PLAN.md) OD 게이트 표에 연결돼 있다.

| ID | 결정 | 선택지 | 권장안 | 영향 | 차단 Phase |
|---|---|---|---|---|---|
| OD-01 | 매칭 안전 보장 (결정됨: 불투명 탐색 F-32) | 탐색 방식 자체는 2026-12-19 요청으로 결정. 남은 것: 매칭 알고리즘, 라운드 투표(F-31) 폐기 확정, 상호 동의·사진 비공개·신고/차단 보장을 탐색 내부에서 어떻게 제공할지, 미배정/만료/수정 중 탐색 규칙 | 상호 선택과 사진 비공개는 내부 보장으로 유지 권장. "AI" 문구는 실제 구현과 일치시킬 것 | 최대 범위 요인. F-29 조건 차원 제거 확정 포함 | Phase 5 |
| OD-02 | 친구/팀 형성 규칙 (결정됨: 다중 초대 ≤5+초대자 선택 F-22/F-27) | 방식은 2026-12-18~19 결정. 남은 것: 미선택자 만료/재초대, 초대 링크 수명, 스팸·열거 제한, 동시 팀 경합, F-26 폐기 확정 | 미선택자 자동 만료+통지, 번호별 rate-limit을 서버에서 강제 | 친구 그래프·알림·어뷰징 | Phase 4 |
| OD-03 | 본인인증 보증 (결정됨: PASS 기본+전화 대체 경로) | 남은 것: 전화 경로의 19세 보증 방법, 얼굴 운영자 검토 vs 자동 판정, 성별 저장 후 변경 잠금, PASS 계약 | 파일럿은 PASS+운영자 얼굴검토. 자기신고만으로는 19세 게이트 부적합하므로 대체 검증 설계 필수 | 법률/안전/스토어 | Phase 3 |
| OD-04 | 돈 시스템 (F-40/F-41) | (a) 크레딧만 (b) 5,000원 카드 (c) 병행 | 파일럿 (a). (b/c)는 PortOne 계약+환불/법률+런북 개정 선행 | 수익화(크레딧 판매·수수료·구독)는 별도 미결정 | Phase 6 |
| OD-05 | 로그인/OTP 설계 (결정됨: Kakao·이메일 제외, Apple/Google+전화 경로) | 남은 것: OTP 4자리 유지(커스텀 OTP+시도/만료 제한) vs 6자리 UI 변경, 기존 Kakao/이메일 계정 이관·복구·연결 | 6자리로 UI를 바꾸는 쪽이 단순·안전. 4자리 유지는 커스텀 OTP 보안 설계 비용을 명시하고 결정 | 가입 퍼널, 기존 계정 접근 | Phase 3 |
| OD-06 | SwiftUI 범위 (F-44~F-47, F-53~F-56) | (a) 2:2 핵심만 (b) +공개활동/공동/직접 (c) 전체 패리티 | 첫 출시 (a), 보조면 사용자·기록 계획 명시, 운영 콘솔은 웹 유지 | 기록/원장 보존 의무는 범위와 무관하게 잔존 | Phase 6 |
| OD-07 | 프로필 확장 설계 (결정됨: 선택정보/관심사 178/소셜 ID/AI 사진 포함) | 남은 것: 스키마, 항목별 공개 범위, 소셜 ID 소유 검증·공개 시점, AI 동일성 임계·표기, 관심사 카탈로그/인원 수 | 소셜 ID는 검증 전 비공개 또는 미검증 표기. AI 사진은 원본 보존·표기 규칙 확정 후 구현 | 개인정보 설계 | Phase 3 |
| OD-08 | 지역/GPS 개인정보 (결정됨: 구·시·군 서버 계약 유지) | 남은 것: 원본 GPS 좌표 업로드/보존/동의, MapKit 의존, 비한국 지역명 저장 | 지역명은 계약 유지, 원본 좌표는 거리 계산에 필요한 최소 범위로 제한 | 매칭 지역 계약, 위치 개인정보 | Phase 3 |
| OD-09 | 팀 프로필·plan 저장 설계 (결정됨: 포함 F-28/F-30) | 남은 것: 신규 저장소 신설 vs 기존 조건/매칭 스키마로 흡수, plan 만료·시간대, 장소 좌표 개인정보 | OD-01 보장 설계와 함께 확정. 흡수 가능하면 신설 최소화 | 스키마 신설 여부 | Phase 4~5 |
| OD-10 | 그룹 수명 규칙 (F-37/F-38, X-02/X-03/X-05) | 연장 정족수 3 vs 4, 48+24h 종료 vs 장기 전환, 미션 보상 2C vs 5C | 하나 선택, 진 문서 수정, 서버 테스트 인용 | 상태 전이 계약 | Phase 6 |
| OD-11 | AI 공급자·진실성 (결정됨: AI 사진/활동 추천/탐색 문구 포함) | 남은 것: 클라우드 vs 로컬 모델, 전송 데이터와 동의, 비용, 규칙 기반일 때 "AI" 표기 유지 여부, FastAPI 프로덕션 호스팅, 원격 LLM 정책. F-50(로컬 의도 해석)은 별도 미결정 | 실제 AI가 아니면 문구를 완화/제거. 얼굴 데이터 외부 전송은 동의·보존 규칙 선행 | 비용/개인정보/동의 | Phase 6 (AI 사진/추천은 Phase 3~5 구현 전 확정 필요) |
| OD-12 | 레거시 세대 존폐 (experience/lightning/v7/socialing-era/pods/recruitment) | 폐기 vs 유지 | OD-06과 함께 결정. 약 90개 테이블·FastAPI F4–F6·content-ingest 범위 결정 | 데이터 보존/삭제 범위 | Phase 8 |
| OD-13 | 사진 보존/동의 (F-36, X-07) | 30일 vs 영속 Moment vs 앨범 동의 | 미디어 유형별 보존표 1개로 통일 | 개인정보/스토리지 | Phase 6 |
| OD-14 | 데이터 보존 기간 (레거시 테이블/원장) | 보존 vs 삭제, 기간 | 법률 검토 후 결정. 크레딧 원장·결제·환불 기록은 보존 원칙 유지 | RM-14 등 삭제 전제 | Phase 8 |
| OD-15 | 출시 형태·언어 | 단일 생활권 19–24 파일럿 vs 일반 출시, 10개 언어 | 문서화된 파일럿. ko/en/ja 외는 원어민 검수 전 지원 주장 금지 | 타깃·번역 | Phase 6 |
| OD-16 | 공급자 프로비저닝 | Apple revoke 구현·PASS 계약·APNs·유니버설 링크·Sentry·스토어 라벨 투자 vs 출시 연기 | 출시 게이트로 취급. Apple 로그인 공개 전 revoke 검증 필수(`V17.3_OWNER_ACTIONS.md:14`) | 출시 가능 여부 | Phase 3/6 |
| OD-17 | 정본 문서·디자인 스펙 (X-09/X-12) | 인덱스/릴리스/README 갱신, 낡은 섹션 표시, 디자인 문서 우선순위 | Swift 서버 작업 시작 전 수행 | 구현자가 상충 문서를 받는 상태 해소 | Phase 1 |
| OD-18 | 앱 정체성 | bundle id `app.dongnefriend.mobile` 승계(업데이트·세션·푸시 연속) vs `app.reel.onboarding` 신규 앱 | 승계 권장. 신규면 기존 사용자 마이그레이션·스토어·딥링크 계획 별도 필요 | 세션/푸시/스토어 연속성 | Phase 3 |
| OD-19 | 웹 클라이언트·법적 페이지 | Expo 웹 전체 유지 vs 최소 웹 표면(인증 콜백·결제 복귀·초대 랜딩·association 파일·약관/개인정보/지원) | 최소 웹 표면 유지 전제. 약관/개인정보/지원 전용 웹 페이지 미발견 — App Store용 URL 존재 여부 확인 필요 | Expo 제거 전제, 스토어 심사 | Phase 7 |
| OD-20 | 네이티브 인증 계약 | Bearer만 vs Bearer+앱 증명(attestation), 딥링크 scheme `dongnefriend://` 교체 여부 | Bearer + 선택적 증명. Origin 게이트는 웹 전용으로 분리 | FastAPI/Edge 차단 해소 | Phase 2 |
| OD-21 | 푸시 전송 경로 | APNs 직접 vs Expo Push 릴레이 유지 | APNs 직접 권장(Expo 의존 제거). 릴레이는 임시안 | 토큰 형식·서버 계약 | Phase 6 |
| OD-22 | 운영 지표 RPC 권한 | authenticated+admin 게이트 유지 vs service_role 전용 | service_role 전용 검토. 단 운영자 사용 방식 확인 선행 | 보안 표면 | Phase 8 |

## 6. 이 문서의 한계

- 정적 분석만 수행했다. 빌드/테스트 실행, 실기기, 운영 DB, 공급자 상태는 확인하지 않았으므로 `PRODUCTION_VERIFIED` 판정은 없다.
- 백엔드 "존재"는 최종 유효 스키마 재구성([02 §5](02_CODEBASE_AUDIT.md)) 기준이며, 운영 DB 적용 여부는 확인 불가다.
- 라우트 도달성은 nav 리터럴+가드+푸시 허용목록 기준이며, 서버가 내려주는 경로/외부 링크 유입은 UNKNOWN으로 남겼다(`/social-action` 등).
