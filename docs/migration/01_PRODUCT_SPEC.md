# 01. 제품 명세 (Phase 1.5 확정본)

> 기준선: 감사 main `b28752f` (PR #46 merge) → Phase 1.5 main `8d119cf` (PR #47·#48 병합, main CI green — [02 §1](02_CODEBASE_AUDIT.md)).
> 이 문서는 코드베이스 감사(PR #48)에 확정 Owner Decision D-01~D-13(§5)을 반영한 명세다. D-결정은 기존 문서의 제안·가설·OD보다 우선한다.
> 관측 사실 / 확정 결정 / 설계 제안 / 미결정을 구분해 표기한다. ID 체계: 기능 `F-`, 계약 `C-`, 기술부채 `TD-`, 삭제 후보 `RM-`, 작업 `T-`, Owner Decision `OD-`, 확정 결정 `D-`, 복수 팀 영향 `MT-`.

## 1. 결론: 두 도메인의 순차 연결 + 두 클라이언트 표면

**핵심 도메인 구분 (확정 결정 D-01/D-02).** 제품은 대체 관계가 아닌 **순차적으로 연결되는 두 독립 도메인**으로 구성된다.

- **Team Formation**: 친구 초대 → 수락자 중 팀원 선택 → 2인 팀 구성 → 팀 프로필 생성 → 팀 일정·활동·지역 등록. 한 사용자는 여러 2인 팀에 동시 참여할 수 있으며 최대 4개다(D-03). 복수 팀의 목록·전환·추가 형성·탈퇴·해체·만료 표시는 F-62가 담당한다. 최대 4 상한은 실제 생성된 활성 2인 팀만 산입하고 초대·수락·선택 대기는 제외하며, 4인 매칭 그룹이 종료되어도 기존 2인 팀은 유지된다(2026-12-20 OD-02 결정). 해체·탈퇴·만료의 세부 규칙과 파급은 OD-02 잔여 미결정이다.
- **Team Matching**: 구성된 2인 팀 → 팀 단위 조건(일정·활동·지역만, D-01) 기반 후보 팀 선정 → 후보 팀 제시 → **구성원 개별 투표** → 상호 선택 → 4인 그룹 형성(D-02). 팀 단위 조건을 쓴다는 결정은 개인별 투표를 폐기한다는 의미가 아니다.

기존 감사에서 팀 구성과 팀 간 매칭을 대체 관계로 해석한 부분(불투명 탐색이 라운드 투표를 대체한다는 서술 등)은 이 문서에서 전부 정정했다. 개인별 매칭 조건(F-29)은 영구 폐기가 아니라 **추후 알고리즘 고도화로 연기**된 것이고, 불투명 탐색(F-32)은 대체 메커니즘으로 폐기됐다. 탐색 중 상태·예상 대기 표시는 F-31/F-33 흐름의 상태 표시로 흡수한다.

**클라이언트 표면 (D-07/D-09).** SwiftUI가 유일한 정식 모바일 클라이언트이며, 최종 명세에서 유지하기로 결정한 모든 모바일 기능을 Swift로 구현·검증한 뒤에야 Expo 모바일 구현을 제거한다. 웹앱은 단순 인증 콜백·법적 페이지만 남기는 구조가 아니라 **사용자 유입, 서비스 소개, 가입, 설치 전 효용 확인(체험), 접근성 확보**를 담당하는 제품 표면으로 유지한다(F-63, 체험은 F-61). Expo 모바일 제거와 웹 유지·전환은 별도 트랙이다([04](04_REMOVAL_MANIFEST.md)).

**관측 사실 (감사 기준).** Expo는 2:2 소셜링 전체를 구현했으나 공급자가 전부 CONFIG_REQUIRED이고, SwiftUI는 온보딩+팀 구성 UI만 있으며 서버 미연결이다(Release async 19개 전부 `.notConnected`, `OnboardingService` 23메서드 실서버 호출 0). **운영 검증 완료(`PRODUCTION_VERIFIED`)로 판정할 기능은 없다.** 정식 출시 전이며 기존 사용자·테스트 계정·DB 데이터의 보존 의무가 없어 신규 DB Baseline과 신규 Supabase 환경 구축이 가능하다(D-06). Clean Baseline(Strategy B) 채택은 OD-23으로 승인·확정됐다(2026-12-20 Owner 결정, [phase2a/integration/strategy-comparison.md](phase2a/integration/strategy-comparison.md)). 단 신규 Supabase 프로비저닝 실행과 기존 환경 종료·데이터 삭제는 별도 승인 대상이며 아직 승인되지 않았다. 현재 원격 DB 삭제·초기화 승인도 아니다.

**인증·돈·푸시 (확정).** 전화번호 인증으로 가입할 수 있으나 매칭 참여 전 PASS 본인인증을 완료해야 하며 서버가 강제한다(D-04). Swift 전화 인증 UI는 6자리 OTP로 변경하고 Supabase Auth 기본 SMS OTP를 사용한다(D-05). 크레딧 시스템은 유지하고 실현금 결제는 제외하며, 기존 원장·예치·반환·몰수의 유효한 비즈니스 규칙은 재사용한다(D-08). iOS 푸시는 APNs 직접 연동이다(D-12). 네이티브 API 인증은 Supabase JWT Bearer + 서버 권한 검증이며 App Attest는 현 범위에서 제외한다(D-11). 권한 등급은 `anon → authenticated(가입 미확정) → user(가입 확정)`이며(정의 정본은 03), 제한/미성년/삭제 유예는 등급이 아닌 계정 상태 플래그로 표현한다. 가입·PASS·얼굴 확인·매칭 자격 상태는 분리하며, 매칭 참여 전 양쪽 팀원의 PASS 및 얼굴 확인 완료가 필수다(2026-12-20 OD-03 결정). PASS 이전에는 가입·프로필 작성·초대·수락·팀 생성·조건 작성/승인이 허용되며, 이 PASS 이전 권한 정책은 현행 설계 기준으로 적용하되 추후 재논의할 수 있다.

## 2. 복원된 제품 명세

### 2.1 가치와 대상

- 가치: "친구 한 명과 팀을 이루고 공통 활동을 할 다른 두 사람을 만나도록 돕는다"(`docs/V17.0_PRODUCT_SPEC.md:3`). 혼자 가입·매칭이 아니라 친구 동반 2:2가 핵심이며, 가입을 위해 초대한 친구와 실제로 같은 만남에 참석한 관계는 별도 관리한다.
- 대상(파일럿): 만 19세 이상, 16–24세 대학생 한 생활권, 초기 후보 KAIST·궁동·어은동, 4–6그룹(`docs/PILOT_RUNBOOK.md:7-8`). 일반 대중/10개 언어 확장은 어떤 제품 문서도 승인하지 않았다 — SwiftUI 로컬라이제이션(10개 언어, 652키)은 미승인 확장이다(OD-15).
- 수익화·돈: **크레딧 유지, 실현금 결제 제외로 확정(D-08).** 크레딧은 행동 설계 장치이며 획득 정책표 정본은 `v15_credit_policy`(`202612150136:18-20`, 금액/일일 상한: 환영 100C/1, 채팅 5C/2, 미션 5C/2, 검증 참석 30C/2, 메모리 10C/2, 반복 20C/1, 예치 20C/상한 없음)이고 지출은 자발적 재탐색 20C/40C+대기·예치 20C다. 수치 유지 여부는 OD-04(수치는 Phase 4 전) 미결정이며, 기존 원장·예치·반환·몰수 규칙을 재사용한다. 5,000원 카드 보증금(F-41)은 폐기 확정이고 PortOne은 PASS 공급자로만 남는다. 크레딧 판매 등 수익화 자체는 별도 미결정이다(OD-04).

### 2.2 사용자 흐름 — Team Formation (확정)

1. 가입: Google·Apple 또는 전화번호 SMS OTP 6자리(D-05)로 가입할 수 있다. 웹에서도 가입할 수 있다(D-09). Kakao·이메일 OTP는 모바일에서 제외됐다(F-02/F-03). 동의(약관·개인정보·공개 범위)는 기록 저장한다.
2. 프로필: 닉네임·소개·관심사·선택정보·사진·활동지역을 등록한다. PASS 이전 가입·프로필 작성·초대·수락·팀 생성·조건 작성/승인은 허용된다(2026-12-20 OD-03 결정, PASS 이전 권한 정책은 현행 설계 기준·추후 재논의 가능). 얼굴 확인(F-10)의 수행 시점과 PASS와의 순서, 미성년 판정 후 계정 상태는 미결정이다(OD-03 잔여, §6). 현행 코드는 정반대로 `active()`가 identity+face+프로필+연령을 모두 요구한다([02](02_CODEBASE_AUDIT.md) §12.3 골든 순서도 결정 전까지 가정이다).
3. 친구 초대: 초대 링크 또는 전화번호 다중 초대(≤5, 회원=Push/비회원=SMS, 3분 재전송)로 초대한다. 수락은 곧 팀 확정이 아니라 선택 대기다. 단 초대 링크 가입=자동 수락이라는 Swift 주석(`OnboardingService.swift:69`)과 F-21의 명시 수락이 충돌하며 어느 쪽이 정본인지는 OD-02 미결정이다. 최대 4 상한은 실제 생성된 활성 2인 팀만 산입하고 초대·수락·선택 대기는 제외한다. 상한 검사는 팀 생성(선택) 시점에 양쪽 구성원 모두에 대해 원자적으로 수행한다(2026-12-20 OD-02 결정). 발송·수락 시점 검사는 점유 없는 사전 안내다.
4. 팀원 선택: 초대자가 수락자 중 1명을 선택하면 2인 팀이 확정된다. 한 사용자는 최대 4개 팀에 동시 참여할 수 있다(D-03). 두 번째~네 번째 팀의 추가 형성(기존 친구와의 추가 팀 형성 경로 포함, 폐기된 F-26의 대체 여부), 팀 목록·전환·탈퇴·해체·만료 표시는 F-62이며 세부 규칙은 미결정이다(OD-02, §6). 동일 다중 초대 배치에서 여러 수락자를 순차 선택하여 복수 팀을 생성할 수 있다(2026-12-20 OD-02 결정). 동일 구성원의 활성 팀 중복은 금지하고 해체 후 재구성은 가능하다. 미선택자 통지 시점·문구(현행 주석 "다른 친구와 팀이 됐어요" `OnboardingService.swift:79`는 순차 선택 도입으로 그대로 적용할 수 없다), 팀 해체·탈퇴·친구 연결 해제(disconnect)의 진행 중 라운드·그룹·예치·채팅 파급, 팀 프로필 편집 권한(양쪽/생성자)은 OD-02 잔여 미결정이다.
5. 팀 프로필·조건: 팀 이름·소개를 만들고 팀 단위 일정·활동·지역 조건을 등록한다(D-01). 조건은 팀 단위이며 개인별 조건은 현 범위에 없다(F-29 연기). 양쪽 팀원이 조건을 작성·수정할 수 있고, 동일 버전에 양쪽 승인이 필수이며, 조건 수정 시 기존 승인은 무효가 된다. 승인 완료 후 명시적으로 매칭을 시작하고, 매칭 라운드에 적용된 조건 버전과 수정 가능한 초안은 분리한다(2026-12-20 OD-09 결정, 03 C-20/C-53). 현행 Swift `savePlan` 주석("올리면 상대 팀 찾기가 시작" `OnboardingService.swift:96`)은 이 결정으로 대체된다. 작성자 본인 승인의 자동 여부, 명시적 시작의 실행 주체, 라운드 중 수정·만료(현행 unit 7일) 규칙은 OD-01/OD-09 잔여 미결정이다.

### 2.3 사용자 흐름 — Team Matching (확정, 기존 흐름 유지 D-02)

1. 매칭 참여 게이트: 팀 양쪽 구성원이 PASS 본인인증과 얼굴 확인을 완료해야 매칭에 참여할 수 있으며 서버가 강제한다(D-04, 2026-12-20 OD-03 결정). 가입·PASS·얼굴 확인·매칭 자격 상태는 분리한다. PASS 이전 Formation 허용 범위는 위 §2.2대로 확정됐고, 얼굴 확인 수행 시점·순서 등 잔여는 OD-03에 남긴다(§6).
2. 후보 선정·제시: 팀 단위 조건으로 후보 팀을 선정해 제시한다. 후보 수 상한 ≤3은 정책 기본값이다(`v15_matching_policy.candidate_limit` 기본 3, 1~5 가변, `202612150134:5`). 개인 사진은 매칭 후보 검토 단계부터 공개하되, 사진 접근 범위는 서버가 인가한 매칭 후보 관계로 제한한다(2026-12-20 OD-07 결정). 후보 단계에 공개되는 사진의 종류와 사진 외 항목의 공개 범위는 OD-07 잔여 미결정이다.
3. 개별 투표와 집계(현행 코드에서 도출): 각 구성원이 후보를 개별 투표한다. 팀 단위 조건(D-01)은 투표 폐기가 아니다. **팀 선택 = 구성원 2인 모두 제출했고 두 제출 모두 해당 후보를 포함**한 경우다(`v15_unanimous`, `202612150134:350-356`, count=2). 한 명만 찬성하거나 한 명이 후보를 빼고 제출하면(명시적 거절 상태는 없고, 빈 선택 제출도 허용되며 제출 상한은 5개 `202612150140:258`) 팀 선택이 아니다. 재탐색(rematch) 제출은 찬성으로 세지 않는다(`not r.rematch`).
4. 상호 선택·배정·그룹: **상호 선택 = 양 팀 모두 전원 찬성**(`202612150134:473`)이다. 복수 상호 선택 간선이 동시 성립하면 `v15_choose_pairs` 최적화로 배정된 쌍만 4인 그룹을 개설한다(`202612150134:475`); 상호 선택했어도 배정되지 않은 쌍은 그룹이 되지 않는다. 미배정 팀은 무료 대기, 양측 동의 시 크레딧 재탐색(사전 비용 고지)이며, 상대 팀만 전원 찬성한 간선이 남으면 재고려(REVIEW_REQUIRED) 경로가 있다(`202612150140:45-48,105-175`). 마감까지 미제출이면 현행 코드는 NO_RESPONSE로 라운드를 닫고 WAITING unit을 EXPIRED로 전이한다(`202612150140:159-164`). 이 집계·거절·미배정·재탐색·미응답 semantics를 바꿀지는 OD-01 결정 대상이며, 코드에 없는 항목(예: 복수 팀 동시 라운드에서의 투표·재탐색 상호작용)은 Phase 2B 계약 동결 전에 OD-01에서 결정한다.
5. 그룹·약속·체크인: 2인 Team과 매칭된 4인 Group의 생명주기는 분리한다. 매칭 성립 후 72시간 내 오프라인 약속이 성립하지 않으면 Group을 종료하며, 72시간은 실제 만남 기한이 아닌 약속 성립 기한이다. 약속 성립 시 크레딧으로 노쇼방지금을 예치하고, 실제 오프라인 만남이 성립하면 Group을 유지한다. 실제 만남이 확인된 이후 개인별 호감 표시가 가능하고, 상호 호감이 성립한 사용자 간에만 Friendship을 생성하며 Friendship은 Group 종료 이후에도 유지된다(2026-12-20 OD-10 결정). 최신 약속 버전 4인 동의, GPS 체크인, 반환·몰수·이의제기의 기존 불변식은 유지한다. 실현금 결제는 없다(D-08). 약속 취소·노쇼·부분 참석·재약속·그룹 유지 기간 등 세부 정책은 OD-10 잔여 미결정이다.

**D-01 입력 분류 (경계).** 현행 후보 산정은 개인 조건 덩어리(`socialing_preferences`, 개인별 활동 교집합 `202612150134:150-156`, `socialing_fit`의 연령·GPS 거리·관심사·예산, unit purpose·district 일치와 venue 검사 `202612150134:160-171`)이므로, 무엇이 남는지를 아래로 구분한다. 확정되지 않은 행은 임의로 확정하지 않는다.

| 분류 | 입력 | 상태 |
|---|---|---|
| 하드 자격(안전 제외) | PASS 완료(D-04), 얼굴 확인 완료(OD-03 결정), 차단·지인 차단, 19세 이상 | 확정 방향. 세부 제외 규칙은 OD-01/OD-03 잔여 |
| 팀 조건 | 일정·활동·지역(D-01) | 확정 |
| 팀 조건 후보 | purpose(목적) — 팀 단위이나 D-01 열거에 없음 | 미결정 OD-01 (F-29 연기 범위에 포함되는지 포함해 결정) |
| 점수화 입력 | 관심사 겹침·거리·예산 등 개인 신호의 순위 반영 | 미결정 OD-01 (허용/금지 결정 전 사용 금지) |
| 개인 조건 | 개인별 일정·활동·예산·성별 선호·비용 상한(F-29) | 연기 확정(D-01), 재도입은 알고리즘 고도화 시 |

복수 팀의 동시 매칭·일정 충돌과 해체·탈퇴·만료의 파급 규칙은 임의로 확정하지 않으며 §6의 미결정 목록과 OD-01/OD-02 잔여에 결정 시점을 명시했다. 동일 구성원 활성 팀 중복 금지와 활성 팀 산정(실제 생성된 활성 팀만, 대기 제외)은 2026-12-20 OD-02 결정으로 확정됐다. 복수 팀 불변조건과 영향 분석은 [02 §11](02_CODEBASE_AUDIT.md) MT-01~MT-26을 따른다.

### 2.4 웹 표면 흐름 (D-09)

웹앱은 사용자 유입·서비스 소개·가입·설치 전 효용 확인(체험, F-61)·접근성·법적 페이지를 담당한다(F-63). 초대 랜딩, 인증 콜백, association 파일, 약관/개인정보/지원 페이지는 그 부분집합이다. 웹 가입자가 어디까지 진행하고(프로필·얼굴·PASS 완료 가능 여부 포함) 언제 앱으로 넘어가는지(핸드오프 지점), 웹 이메일 OTP 채택 여부(F-03은 모바일 폐기이며 웹 수단은 OD-19 하위 미결정), 웹 체험 범위, 구현 기술(기존 Expo Web 재사용 vs 독립 웹앱)은 미결정이며(OD-19), 비교 작업이 계획에 포함돼 있다([05](05_MIGRATION_PLAN.md) 2B-07). **웹 투표 허용은 D-09 범위를 넘는 별도 결정으로 OD-19 하위 항목이며 Phase 2B에 결정한다. 결정 전 기본값은 "웹은 가입·체험·초대까지, 매칭 본기능은 앱"이다.** 모바일 가입 전 둘러보기(F-54) 폐기와 웹 체험(F-61) 신설은 별개다.

### 2.5 관측된 기존 구현 (참조)

- Expo 구현 흐름(초대/수락→각자 조건→라운드 투표→그룹→동의→예치→체크인)과 Swift UI 흐름(동의→로그인/전화→PASS→얼굴→지역→프로필→초대→선택→팀 프로필→plan→탐색 화면)의 상세는 감사 기록([02](02_CODEBASE_AUDIT.md) §3·§4)이 정본이다. Swift 화면의 불투명 탐색·예상 대기 UI는 F-32 폐기에 따라 후보 제시·투표·상태 표시 UI로 재설계 대상이다.
- Swift 코드의 날짜 박힌 사용자 결정 주석 77건(세는 방법: `ios/Reel/**/*.swift`에서 `2026-12-18|19|20` 날짜 문자열이 있는 줄 수, 감사 원자료 기준 재현 가능)은 최신 명시 요구의 근거로 유지하되, D-01~D-13과 충돌하는 해석(불투명 탐색 등)은 D-결정이 우선한다.

## 3. Feature Matrix (F-01~F-63)

상태: `PRODUCTION_VERIFIED` 없음(운영 검증 증거 없음). `IMPLEMENTED`=실구현 존재·운영 미확인, `PARTIAL`, `MOCK_ONLY`=데모/모의만, `ABSENT`, `UNKNOWN`.
포함 여부: `REQUIRED`=최신 명시 요구, `PROPOSED`=제안·승인 필요(현재 0건이나 향후 제안 분류를 위해 정의를 유지한다), `RETIRED`=명시 폐기 근거, `UNDECIDED`=불명확/충돌. **구현 연기(deferral)와 영구 폐기(retirement)를 구분한다**: F-29는 연기라 `UNDECIDED`로 두고 재도입 조건을 명시했고, `RETIRED`는 현 명세에서 제거가 확정된 것만이다. 기존 `REQUIRED` 기능은 D-결정이 바꾼 경우에만 재분류했다. 범위 열은 모바일/웹 기능 범위를 분리한다(D-07/D-09).

| Feature ID | 기능 | Swift | Expo | Backend | 목표 포함 | 범위 | 근거 |
|---|---|---|---|---|---|---|---|
| F-01 | OAuth 로그인/가입 (Google·Apple) | MOCK_ONLY | IMPLEMENTED | PARTIAL | REQUIRED | 모바일+웹 | Swift `signIn:43` Demo만; Expo `oauth-native.ts:53,77`; 실공급자 CONFIG_REQUIRED `V17.3_OWNER_ACTIONS.md` Google/Apple 행 |
| F-02 | Kakao 로그인 | ABSENT | IMPLEMENTED | PARTIAL | RETIRED | — | **2026-12-18 사용자 결정으로 제외** `OnboardingModel.swift:8` "카카오는 뺐다". 서버 잔여는 Baseline 제외 대상이며 D-06으로 기존 계정 이관 의무도 없다 |
| F-03 | 이메일 OTP 가입/확인 | ABSENT | IMPLEMENTED | IMPLEMENTED | RETIRED | 모바일 | Swift 제공자 집합이 Apple/Google로 완결(`OnboardingModel.swift:9-10`, `ios/README.md:243`)돼 앱 내 이메일 OTP는 폐기. 웹 이메일 OTP 채택 여부는 F-03이 아니라 F-63 범위·OD-19 하위 미결정이다. D-06으로 기존 이메일 계정 복구 잔여는 없다 |
| F-04 | 전화번호 SMS OTP (대체 경로) | MOCK_ONLY | ABSENT | ABSENT | REQUIRED | 모바일+웹 | **2026-12-18 사용자 요청** `OnboardingModel.swift:36-38`(PASS 성별 한계 대체 경로). **D-04/D-05로 정식 가입 경로로 승격, 6자리 Supabase Auth SMS OTP 확정.** 기존 4자리 UI(`PhoneStepView.swift:163`)는 6자리로 변경한다. |
| F-05 | 세션 유지·계정 전환 캐시 격리 | ABSENT | IMPLEMENTED | IMPLEMENTED | REQUIRED | 모바일+웹 | Expo `lib/api.ts:39-76`, `session-storage.ts`; Swift Keychain/세션 0. 계정 복구·전화번호 변경은 이 행 범위에 포함하되 세부 규칙은 OD-05 미결정이다 |
| F-06 | 가입 의도(login/register) 바인딩·재개 | PARTIAL | IMPLEMENTED | IMPLEMENTED | REQUIRED | 모바일+웹 | Expo auth-intent 테스트; Swift 단계 재개는 메모리뿐, 재시작 소실 |
| F-07 | 계정 삭제 요청 | MOCK_ONLY | IMPLEMENTED | PARTIAL | REQUIRED | 모바일+웹 | Swift `deleteAccount:107` 동기 no-op; Expo `delete_request` `app-contract.ts:43`; Apple revoke 미구현 게이트 |
| F-08 | PASS 본인인증 (19세+, 매칭 참여 게이트) | MOCK_ONLY | PARTIAL | PARTIAL | REQUIRED | 모바일(웹 완료 가능 여부는 OD-19 미결정) | Swift `verifyIdentity:49` 고정값; Expo `mock_identity`+Edge pilot-verification, PortOne 계약 CONFIG_REQUIRED **D-04로 가입 게이트에서 매칭 참여 게이트로 이동.** 전화 가입자는 매칭 전 PASS 완료 필수, 서버 강제. 매칭 참여 전 양쪽 팀원의 PASS 및 얼굴 확인 완료 필수, PASS 이전 가입·프로필·초대·수락·팀 생성·조건 작성/승인 허용(2026-12-20 OD-03 결정, PASS 이전 권한 정책은 추후 재논의 가능). PASS 중복 계정 처리도 이 행 범위에 포함하되 규칙은 OD-03/OD-05 잔여 미결정이다 |
| F-09 | 자기신고 생일 연령 폴백 | MOCK_ONLY | ABSENT | ABSENT | RETIRED | — | **D-04로 연령 보증 수단으로 폐기.** 연령 보증은 PASS만 담당한다. 성별 자기신고는 프로필 항목으로 별도 검토한다(OD-03/OD-07) |
| F-10 | 얼굴 확인 (운영자 검토) | MOCK_ONLY | IMPLEMENTED | IMPLEMENTED | REQUIRED | 모바일 | Expo `pilot_face_review`, AAL2·감사·30일 만료 `PROVIDER_SETUP.md:20-21`; Swift `checkFace:51` 자동 성공 mock. 매칭 참여 전 완료 필수(2026-12-20 OD-03 결정). 수행 시점과 PASS와의 순서, 유효 기간은 OD-03 잔여 미결정 |
| F-11 | 동의 (약관·개인정보·마케팅, 기록 저장) | PARTIAL | IMPLEMENTED | IMPLEMENTED | REQUIRED | 모바일+웹 | 동의가 첫 화면(2026-12-18 결정 `ConsentStepView.swift:3`, `OnboardingModel.swift:21`). Swift는 게이트만, 기록·전문 없음; Expo terms 액션+정책 버전 등록 |
| F-12 | 공개 범위 동의 (기본정보·개인 사진) | ABSENT | IMPLEMENTED | IMPLEMENTED | REQUIRED | 모바일 | `USER_WORKFLOW.md:14`; 사진은 상호 선택 후 공개 `:15`라는 기존 서술은 2026-12-20 OD-07 결정으로 대체됐다 — 개인 사진은 매칭 후보 검토 단계부터 공개하고 접근은 서버 인가 후보 관계로 제한한다. 공개 범위 동의 항목은 새 기준으로 재정의하며 기존 동의와의 관계는 OD-07 잔여 미결정이다 |
| F-13 | 프로필 (닉네임·소개·관심사 10개) | MOCK_ONLY | IMPLEMENTED | IMPLEMENTED | REQUIRED | 모바일+웹 | Expo `save_profile`; Swift `saveProfile:67` 저장 안 함 |
| F-14 | 관심사 178개·≥3개·인원 표시 | MOCK_ONLY | ABSENT | ABSENT | REQUIRED | 모바일 | `InterestCatalog.swift:15-73`(기존 10개 id 보존 `:2`), `interestPeople:65` 가짜 수. 날짜 박힌 결정 주석은 없으나 흐름에 내장+`ios/README.md:237`이 서버 확장을 전제로 서술(근거 강도 B). REQUIRED 유지 근거는 근거 강도 B(날짜 박힌 결정 없음, 흐름 내장+README 전제)임을 명시한다. 잔여: 서버 카탈로그/매핑, 인원 수 정의·개인정보, 인원 수 표시의 최소 집단 크기 결정(OD-07) |
| F-15 | 선택정보 (키·MBTI·학교·직업·성격·소셜 ID 등) | PARTIAL | PARTIAL | ABSENT | REQUIRED | 모바일 | 2026-12-18 요청으로 추가·건너뛰기 가능·프로필 탭에서 채움(`FinishStepViews.swift:4`, `OnboardingHost.swift:55`). Swift extras UI만, 저장소 없음. 잔여: 스키마, 항목별 공개 범위, 소셜 ID 소유 검증·공개 시점(OD-07) |
| F-16 | 프로필 사진·변경 시 재인증 | PARTIAL | IMPLEMENTED | IMPLEMENTED | REQUIRED | 모바일 | Expo `/photo-change`, profile-photos 서명 URL; Swift 촬영/선택 UI만 업로드 없음. 사진 접근은 서버 인가 매칭 후보 관계로 제한한다(OD-07 결정). 후보 공개 대상 사진의 종류는 OD-07 잔여 미결정이다 |
| F-17 | AI 프로필 사진 (배경·조명 변환+동일성 판정) | MOCK_ONLY | ABSENT | ABSENT | REQUIRED | 모바일 | **2026-12-18 사용자 요청** `AIPhotoView.swift:4-9`(얼굴 불변, 원본 선택 가능, 동일성 비교로 달라진 결과 폐기, AI 표기). Swift `makeAIPhotos:63` 색보정. 잔여: 공급자/모델, 동일성 임계, 원본 보존(OD-07/OD-11) |
| F-18 | 프로필 카드 (3D·사람 오려내기) | PARTIAL | ABSENT | ABSENT | REQUIRED | 모바일 | 2026-12-18 요청으로 재디자인(`ProfileCard.swift:8,11`). Vision 오려내기는 실기기 미검증, 폴백은 단일 레이어 |
| F-19 | 활동지역 (구·시·군) + GPS 거리 위치 분리 | PARTIAL | IMPLEMENTED | IMPLEMENTED | REQUIRED | 모바일 | Swift도 서버와 같은 구·시·군 한 단어 규칙(`RegionStepView.swift:6`, `OnboardingModel.swift:318-325`)이라 계약 충돌 없음. 동 단위는 팀 plan 장소(F-30)라는 별도 필드. 잔여: 원본 GPS 업로드/보존/동의(OD-08) D-01: 지역은 팀 단위 매칭 조건이며 개인 활동지역은 프로필 정보로 분리한다. |
| F-20 | 친구 초대 링크 생성/재발급/만료 | ABSENT | IMPLEMENTED | IMPLEMENTED | REQUIRED | 웹 랜딩+모바일 | `v15_team_onboarding`, 오류 분류 `USER_WORKFLOW.md:12`; Swift 링크 수신만 D-03 복수 팀 전제: 링크가 어느 팀 형성 시도인지 식별해야 한다(MT-24). |
| F-21 | 초대 수락 (로그인·인증 후 명시 수락, 재개) | MOCK_ONLY | IMPLEMENTED | IMPLEMENTED | REQUIRED | 모바일 | Swift `answerInvite:83` 의미 상이(선택 대기); Expo 초대 계정 바인딩. D-03: 수락≠팀 확정, 선택 대기 유지. 초대 링크 가입=자동 수락 주석(`OnboardingService.swift:69`)과의 충돌은 OD-02 결정 전까지 미해결로 명시한다 |
| F-22 | 전화번호 다중 초대 (≤5, SMS/Push 분기, 3분 재전송) | MOCK_ONLY | ABSENT | ABSENT | REQUIRED | 모바일 | ≤5 2026-12-18 결정(`FriendStepView.swift:7`), 회원 Push/비회원 SMS 분기(`OnboardingService.swift:54-56`), 재전송 3분(`:57-58`). 잔여: 스팸·열거, 미선택자 만료·통지 시점(OD-02 잔여) D-03. 동일 배치에서 여러 수락자를 순차 선택해 복수 팀 생성 가능(2026-12-20 OD-02 결정). 전화번호 직접 입력 초대는 유지된다(OD-07 결정). |
| F-23 | 연락처에서 회원 조회 | MOCK_ONLY | PARTIAL | ABSENT | RETIRED | — | 가입한 친구 프로필 표시 2026-12-18 요청(`FriendStepView.swift:23`), opt-in 회원만 반환하는 계약(`OnboardingService.swift:52`)이라는 기존 근거는 역사 기록으로 남긴다. **2026-12-20 OD-07 결정으로 연락처 기반 회원 검색을 폐기한다.** 전화번호 직접 입력 초대(F-22)와 지인 차단(F-24)은 유지되며, 잔재 제거는 RM-39를 따른다 |
| F-24 | 지인 차단 (연락처 해시) | ABSENT | IMPLEMENTED | IMPLEMENTED | REQUIRED | 모바일 | `contact-privacy/ContactPrivacy.tsx`, HMAC·마스킹. **2026-12-20 OD-07 결정으로 유지 확정.** F-23 폐기와 분리되며 해시 비교 객체는 보호 대상이다(RM-39) |
| F-25 | 친구 목록 (Friendship·팀 상대·초대 연결 구분) | ABSENT | IMPLEMENTED | IMPLEMENTED | REQUIRED | 모바일 | `/friends`, `v7_relationship` D-03: 친구 목록과 팀 목록(최대 4, F-62)을 분리 표시한다. **Friendship은 실제 만남 확인 후 상호 호감이 성립한 사용자 간에만 생성되고 Group 종료 이후에도 유지된다(2026-12-20 OD-10 결정).** 현재 팀 상대·초대 연결 관계와 Friendship을 구분해 표시한다. 친구 연결 해제(disconnect)와 팀 탈퇴의 구분, Friendship 해제 정책은 OD-02/OD-10 잔여 미결정이다 |
| F-26 | 팀 구성: 연결된 친구 1명 선택해 신청 | ABSENT | IMPLEMENTED | IMPLEMENTED | RETIRED | — | 형성 정본은 초대→수락자 중 선택(F-22/F-27)이며 연결된 친구 목록에서 고르는 이 경로는 폐기한다. 기존 친구와의 추가 팀 형성 경로는 F-62 범위이며 세부 규칙은 OD-02 미결정이다 |
| F-27 | 팀 구성: 다중 수락자 중 초대자가 1명 선택 | MOCK_ONLY | ABSENT | ABSENT | REQUIRED | 모바일 | **2026-12-19 사용자 결정** `OnboardingService.swift:75-76` "수락해도 바로 팀이 되지 않는다". 미선택자 통지는 서버 의무(`:79`), 만료·재초대 규칙은 OD-02 D-03 복수 팀: 선택 1회=팀 1개 생성. 동일 배치에서 여러 수락자를 순차 선택해 복수 팀 생성 가능, 팀 생성 시 양쪽 상한 원자 검사, 동일 구성원 활성 팀 중복 금지·해체 후 재구성 가능(2026-12-20 OD-02 결정). 미선택자 통지 시점은 OD-02 잔여 미결정이다. |
| F-28 | 팀 프로필 (이름·소개) | MOCK_ONLY | ABSENT | ABSENT | REQUIRED | 모바일 | 결정된 팀 흐름 순서에 포함(`TeamFlowView.swift:3-5`), 이름 12자·소개 30자·상대 팀에 표시. Swift `saveTeam:87`. 잔여: 저장소 신설 vs 흡수(OD-09) D-03: 팀 단위로 복수 보유한다. |
| F-29 | 매칭 조건 (각자 활동·시간·예산·선호·동의) | ABSENT | IMPLEMENTED | IMPLEMENTED | UNDECIDED | —(연기) | **D-01로 영구 폐기가 아닌 연기(DEFERRED).** 현 범위에서는 팀 단위 일정·활동·지역만 반영하고 개인별 조건은 추후 알고리즘 고도화에서 재도입을 검토한다. purpose·점수화 입력의 경계는 §2.3 분류표와 OD-01을 따른다. 재도입 시 계약 확장 필요 |
| F-30 | 팀 조건 (일정·활동·지역) 버전·양쪽 승인·명시적 매칭 시작 | MOCK_ONLY | PARTIAL | PARTIAL | REQUIRED | 모바일 | 활동 직접 입력이 메인(2026-12-19 요청 `TeamPlanViews.swift:133`), 대략 장소·주거지 주변 옵션(`:283`), 동네 자동완성(`:548`). Swift `savePlan:99`. 양쪽 팀원 작성·수정 가능, 동일 버전 양쪽 승인 필수, 수정 시 기존 승인 무효, 승인 후 명시적 매칭 시작, 라운드 적용 버전과 초안 분리(2026-12-20 OD-09 결정). 잔여: 만료·시간대·장소 좌표 개인정보·라운드 중 수정(OD-09 잔여) **D-01: 팀 단위 일정·활동·지역 조건의 정본.** |
| F-31 | 라운드 후보 검토 (≤3팀, 정책 기본값)·개별 투표·모두 거절 | ABSENT | IMPLEMENTED | IMPLEMENTED | REQUIRED | 모바일 | **D-02로 유지 확정.** 후보 제시→구성원 개별 투표→상호 선택이 정본 흐름이다. 집계는 §2.3의 코드 도출 규칙(팀 선택=2인 모두 제출·포함, 상호 선택=양 팀 전원 찬성, 경합 시 `v15_choose_pairs` 배정 쌍만 그룹 개설)을 따른다. 후보 상한 ≤3은 정책 기본값(1~5 가변, `202612150134:5`)이다 |
| F-32 | 불투명 탐색+매칭 시 푸시+예상 대기 | MOCK_ONLY | ABSENT | ABSENT | RETIRED | — | **D-02로 대체 메커니즘으로 폐기.** 탐색 중 상태·예상 대기 표시는 F-31/F-33의 상태 표시로 흡수한다. "AI가 살펴보고 있어요" 문구는 폐기된 탐색 화면의 잔재이며 AI 포함 근거로 인용하지 않는다 |
| F-33 | 미배정 무료 대기·유료 재탐색 (양측 동의·사전 비용 고지) | ABSENT | IMPLEMENTED | IMPLEMENTED | REQUIRED | 모바일 | `USER_WORKFLOW.md:16`, 20C/40C+대기 D-02/D-08: 팀 단위로 적용, 재탐색 크레딧 비용 유지. |
| F-34 | 배정 결과·공통 날짜·그룹 개설 | ABSENT | IMPLEMENTED | IMPLEMENTED | REQUIRED | 모바일 | Swift 흐름은 탐색 화면에서 종료 D-02: 상호 선택 결과로 그룹을 개설한다. |
| F-35 | 그룹 채팅 (텍스트·실시간·정책 리비전) | ABSENT | IMPLEMENTED | IMPLEMENTED | REQUIRED | 모바일 | `chat/` 15파일, realtime 채널, `chat_policy_revisions` |
| F-36 | Moment 사진 공유·반응·인용 답장·업로드 재개 | ABSENT | IMPLEMENTED | IMPLEMENTED | REQUIRED | 모바일 | `group_moments` RPC+Edge, 초안 영속 |
| F-37 | 소개 미션·선택 미션·대화 개입 질문 | ABSENT | IMPLEMENTED | IMPLEMENTED | UNDECIDED | 모바일 | 보상 2C vs 5C 충돌(§4 X-05); 개입 상한 규칙 `SOCIAL_ENGAGEMENT_DESIGN.md` |
| F-38 | 그룹 수명 (72시간 약속 성립 기한·만남 후 유지) | ABSENT | IMPLEMENTED | IMPLEMENTED | REQUIRED | 모바일 | **매칭 성립 후 72시간 내 약속 미성립 시 Group 종료, 약속 성립 시 크레딧 노쇼방지금 예치, 실제 만남 성립 시 Group 유지, Team/Friendship과 생명주기 분리(2026-12-20 OD-10 결정).** 기존 48h+24h 연장 서술과 연장 정족수 3 vs 4 충돌(§4 X-02)은 이 결정으로 대체되며, 연장 투표·장기 전환의 존폐와 만남 후 유지 기간은 OD-10 잔여 미결정이다 |
| F-39 | 약속 조율 (장소·시간·비용 제안, 최신 버전 4인 동의) | ABSENT | IMPLEMENTED | IMPLEMENTED | REQUIRED | 모바일 | `/group-appointment/[id]`, 변경 시 동의 초기화. 약속 성립 기한은 매칭 성립 후 72시간이며 실제 만남 일시와 분리한다(OD-10 결정). 72시간 기산점과 성립 판정 시점은 OD-10 잔여 미결정이다 |
| F-40 | 크레딧 예치 20C·반환·몰수·이의제기 | ABSENT | IMPLEMENTED | IMPLEMENTED | REQUIRED | 모바일 | `friend_commitment`, `/dispute`; 원장 보존 의무 D-08 유지 확정. 약속 성립 시 크레딧으로 노쇼방지금을 예치한다(OD-10 결정). 기존 원장·예치·반환·몰수 불변식을 재사용하며, 취소·노쇼·부분 참석 시 처리와 수치 변경 여부는 OD-10/OD-04 잔여 미결정이다 |
| F-41 | 카드 보증금 5,000원 (PortOne) | ABSENT | IMPLEMENTED | PARTIAL | RETIRED | — | `pilot-payments` Edge, `/payment`; V17.3 실현금 범위 외와 충돌 **D-08 실현금 결제 제외로 폐기 확정.** PortOne은 PASS 공급자로만 분리 유지한다([04](04_REMOVAL_MANIFEST.md) RM-29~RM-32). |
| F-42 | GPS 체크인·참석 판정 | ABSENT | IMPLEMENTED | IMPLEMENTED | REQUIRED | 모바일 | `/checkin`, 창 -30/+60분·100m·정확도 50m. 기존 수치는 폐기된 카드 경로(F-41) 기준 기록이라 크레딧 경로 기준으로 재확인이 필요하다(OD-10 잔여). 검증된 만남 확인은 호감 표시 자격의 입력이다(OD-10 결정). 부분 참석 판정은 OD-10 잔여 미결정이다 |
| F-43 | 크레딧 지갑·원장 조회 | ABSENT | IMPLEMENTED | IMPLEMENTED | REQUIRED | 모바일 | `/friend-points`(가드 미선언 P1), `friend_points` RPC D-08 크레딧 유지. 구매/충전 계약은 신설하지 않는다. |
| F-44 | 장소 혜택 교환 | ABSENT | IMPLEMENTED | IMPLEMENTED | UNDECIDED | 모바일 | `/benefit-redemption`, `socialing_benefits`; 수익 조건 없음 |
| F-45 | 만남 확인 후 호감 표시·Friendship 생성 | ABSENT | IMPLEMENTED | IMPLEMENTED | REQUIRED | 모바일 | **실제 만남이 확인된 이후 개인별 호감 표시가 가능하고, 상호 호감이 성립한 사용자 간에만 Friendship을 생성하며 Group 종료 이후에도 유지된다(2026-12-20 OD-10 결정).** 기존 공동 참여·직접 제안·개인 대화의 존폐는 이 결정이 정하지 않았으므로 OD-10 잔여 미결정으로 남긴다. UUID 직접 제안은 차단됨(F-58) |
| F-46 | 공개 활동·프로그램 카탈로그/신청/공지 | ABSENT | IMPLEMENTED | IMPLEMENTED | UNDECIDED | 모바일/웹 미결정 | `/experiences`, experience-programs 27파일; 보조면 범위 결정 필요 웹 체험(F-61) 후보와 연동 검토(OD-06/OD-19). |
| F-47 | 공급자/파트너 운영 | ABSENT | IMPLEMENTED | IMPLEMENTED | UNDECIDED | 웹 후보 | `/experience-operations`, `/experience-partners`, partner_business |
| F-48 | 푸시 알림 (인박스·Communication·설치 fence·목적지 검증) | PARTIAL | IMPLEMENTED | IMPLEMENTED | REQUIRED | 모바일 | Expo `lib/push.ts`+Swift 확장; Swift는 권한 요청만, 토큰·엔타이틀먼트 없음. 실기기 CONFIG_REQUIRED **D-12 APNs 직접 전환.** 알림은 팀/매칭 ID로 식별한다(D-03). |
| F-49 | 딥링크·구버전 링크 호환 | PARTIAL | IMPLEMENTED | IMPLEMENTED | REQUIRED | 웹+모바일 | Expo 구버전 표+app-links 9경로; Swift `reel://`만, welcome 외 소실 D-09 웹 초대 랜딩 포함. scheme은 프로비저닝 단계에서 확정한다(D-10). |
| F-50 | AI 자연어 의도 해석 (로컬 Gemma) | ABSENT | PARTIAL | PARTIAL | UNDECIDED | 미결정 | FastAPI 3경로, 로컬 게이트, 파일럿 AI off·프로덕션 미배포 |
| F-51 | AI 활동 추천 (두 사람 관심사 분석) | MOCK_ONLY | ABSENT | ABSENT | REQUIRED | 모바일 | **2026-12-19 사용자 요청, 서버에서 구현** `OnboardingService.swift:92-94`. Swift `activityIdeas:95` 고정 6개는 폴백. 잔여: 모델/규칙, 사용 데이터 범위, 비용(OD-11) D-01: 팀 단위 추천으로 범위를 명시한다. 공급자는 OD-11 미결정. |
| F-52 | 신고·차단 | ABSENT | IMPLEMENTED | IMPLEMENTED | REQUIRED | 모바일 | `/report` 인바운드 7, 차단 시 캐시 리셋 |
| F-53 | 운영 콘솔 (파일럿·모더레이션·콘텐츠·마켓) | ABSENT | IMPLEMENTED | IMPLEMENTED | UNDECIDED | 웹 | `/pilot-operations`, `/moderation`, `/content-admin`, `/market-admin`; 네이티브 포함 여부 결정(웹 유지 권장) D-09 웹 유지 방향. 채택 여부는 OD-06. |
| F-54 | 가입 전 둘러보기 (예시 흐름) | PARTIAL | IMPLEMENTED | ABSENT | RETIRED | 모바일 제외 | **2026-12-18 사용자 결정으로 제거** `OnboardingStartView.swift:3` "둘러보기(A04)는 뺐다". 모바일 둘러보기 폐기 유지. 웹 체험은 F-61, 웹 표면 전체는 F-63으로 분리한다(D-09) |
| F-55 | 사람 탐색 (범위 제한: 프로그램/참석/커뮤니티/친구) | ABSENT | IMPLEMENTED | IMPLEMENTED | UNDECIDED | 모바일 | `/people`, `v82_people`; 무작위 탐색은 폐기(F-57) |
| F-56 | 기존 모집·번개·스토리 기록 조회/관리 | ABSENT | IMPLEMENTED | IMPLEMENTED | UNDECIDED | 미결정 | 신규 쓰기는 폐기(F-57). D-06으로 기존 데이터 보존 의무가 소멸해 기록 유지 근거가 약화됐으며, 유지하려면 신규 제품 근거가 필요하다(OD-06) |
| F-57 | 폐기된 신규 쓰기: 무작위 사람 탐색, 자유 그룹 모집 신청/OPEN, 번개 생성, 스토리 작성, 독립 일상공유 작성, try-together/그룹경험/활동라이브러리, AI 채팅 UI | ABSENT | ABSENT | PARTIAL | RETIRED | — | V17.1 manifest A1/A2/A3/B1/B2/C1/D1/E1/F1-F3, 마이그레이션 152-155 쓰기 차단. D-06으로 기록 보존 근거도 소멸했으며 Clean Baseline 채택 시(OD-23) 제외한다 |
| F-58 | UUID+낡은 opt-in 직접 제안 | ABSENT | PARTIAL | PARTIAL | RETIRED | — | V17.1 A4, 마이그레이션 154 차단; 만난 관계 기반 제안(F-45)은 유지 |
| F-59 | 홈·채팅·프로필 3탭 + 상태별 다음 행동 | ABSENT | IMPLEMENTED | IMPLEMENTED | REQUIRED | 모바일 | `(tabs)/_layout.tsx:13-17`; Swift 홈 없음 **D-03: 홈은 복수 팀(최대 4) 상태 표시로 재설계한다.** 팀 목록·전환·관리 자체는 F-62가 담당한다 |
| F-60 | 설정·개인정보·고객지원·알림 설정 | ABSENT | IMPLEMENTED | IMPLEMENTED | REQUIRED | 모바일+웹 | `/settings` 인바운드 24, `/notifications`, push_preview_preference D-09: 지원은 웹 표면과 공유한다. |
| F-61 | 웹 체험 (설치 전 효용 확인) | ABSENT | ABSENT | ABSENT | REQUIRED | 웹 | **D-09로 신설.** 모바일 둘러보기(F-54) 폐기와 별개로 웹에서 설치 전 효용 확인을 제공한다. Expo `/reel-preview`는 폐기된 둘러보기(F-54)의 참조 구현일 뿐 웹 체험 구현이 아니므로 Expo ABSENT로 표기한다. 체험 범위와 실사용자 데이터 비노출 규칙은 OD-19 미결정이며 계약은 C-61이다 |
| F-62 | 복수 팀 관리 (목록·전환·추가 형성·탈퇴·해체·만료 상태 표시) | ABSENT | ABSENT | ABSENT | REQUIRED | 모바일 | **D-03 근거로 신설.** 최대 4팀까지 도달하는 사용자 여정과 팀 생명주기 관리를 담당한다. 활성 산정은 실제 생성된 활성 팀만·대기 제외로 확정됐고 그룹 종료 후에도 팀은 유지된다(2026-12-20 OD-02 결정). 추가 형성 경로, 탈퇴·해체·만료 세부 규칙과 파급은 OD-02 잔여 미결정이다 |
| F-63 | 웹 표면 (소개·유입·가입·체험·접근성·법적 페이지) | ABSENT | PARTIAL | PARTIAL | REQUIRED | 웹 | **D-09 근거로 신설.** F-61(체험)만으로 웹 완성도를 판정할 수 없어 표면 전체를 행으로 둔다. 가입 도달 범위·앱 핸드오프·웹 인증 수단·웹 투표 허용 등 세부 범위는 OD-19 미결정이다 |

집계(행 단위, F-01~F-63): REQUIRED 44, PROPOSED 0, UNDECIDED 9 (F-29 연기, F-37, F-44, F-46, F-47, F-50, F-53, F-55, F-56), RETIRED 10 (F-02, F-03, F-09, F-23, F-26, F-32, F-41, F-54, F-57, F-58). 2026-12-20 B1 재분류: F-23 REQUIRED→RETIRED(OD-07 결정), F-25/F-38/F-45 재정의(OD-10 결정), F-30 재정의(OD-09 결정). Phase 1.5 재분류: F-31 RETIRED→REQUIRED(D-02), F-32 REQUIRED→RETIRED(D-02), F-29 RETIRED→UNDECIDED 연기(D-01), F-41 UNDECIDED→RETIRED(D-08), F-09 REQUIRED→RETIRED(D-04), F-03 모바일 범위로 한정(웹 이메일 OTP는 OD-19 하위), F-04/F-08 범위 재정의(D-04/D-05), F-61 웹 체험·F-62 복수 팀 관리·F-63 웹 표면 신설(D-09/D-03). 근거 열은 정정 후 상태만 남겼고 폐기 전 서술 이력은 이 집계 문단이 정본이다.

조사 도메인 커버리지: 인증·세션·계정삭제 F-01~F-07, 본인인증·동의 F-08~F-12, 프로필·사진·관심사·지역 F-13~F-19, 친구 초대·수락 F-20~F-25(F-23 폐기), 팀 생성·선택·프로필 F-26~F-28, 매칭 F-29~F-34, 그룹·채팅·미디어 F-35~F-38, 활동·약속·체크인 F-39·F-42·F-45·F-46, 크레딧·예치·반환 F-40·F-41·F-43·F-44, 푸시·딥링크 F-48·F-49, AI F-17·F-50·F-51, 관리자·운영·안전·신고 F-52·F-53·F-60, 웹 체험 F-61, 복수 팀 관리 F-62, 웹 표면 F-63.

## 4. 문서·구현 충돌 (관측 사실)

| ID | 충돌 | 근거 | 처리 |
|---|---|---|---|
| X-01 | 탭 수: "네 개의 하단 탭" vs 3탭 | `docs/SOCIAL_ENGAGEMENT_DESIGN.md:11` vs `docs/USER_WORKFLOW.md`, 코드 `(tabs)/_layout.tsx:13-17` | 코드/V17이 정본, SOCIAL 문서가 낡음 |
| X-02 | 그룹 연장 정족수: 4명 vs 3명 | `docs/USER_WORKFLOW.md:104` vs `docs/SOCIAL_ENGAGEMENT_DESIGN.md:21,29` (둘 다 `AGENTS.md:3` 인용) | 72시간 약속 성립 기한으로 대체됨(2026-12-20 OD-10 결정). 연장 투표 존폐·정족수는 OD-10 잔여 미결정 |
| X-03 | 그룹 형태: 3–6인·14일 읽기전용 vs 정확히 4인·48+24h | `docs/ARCHITECTURE.md` vs `docs/SOCIAL_ENGAGEMENT_DESIGN.md:27-33` | 4인 그룹·72시간 약속 기한·만남 후 유지로 확정(2026-12-20 OD-10 결정). 유지 기간·종료 후 열람은 OD-10 잔여 미결정 |
| X-04 | 돈: 20C 예치 vs 5,000원 카드 vs 실현금 범위 외 | `USER_WORKFLOW.md:17`, `ARCHITECTURE.md`/`PILOT_RUNBOOK.md:17`, `V17.3_OWNER_ACTIONS.md:16` | **D-08로 해소**: 크레딧만 유지, 카드 보증금 폐기. 진 문서 수정은 T-006 |
| X-05 | 미션 보상: 소개 미션 2C vs 5C | `SOCIAL_ENGAGEMENT_DESIGN.md:7` vs `V15.0_CREDIT_ECONOMY.md:8-9` | OD-10에 포함 |
| X-06 | 후보 공개: 무료 소개+파트너 채팅 vs 라운드 투표+사진 비공개 | `SOCIAL_ENGAGEMENT_DESIGN.md:7` vs `USER_WORKFLOW.md:15` | **D-02+OD-07 결정으로 해소**: 후보 제시·개별 투표·상호 선택이 정본이고, 개인 사진은 후보 검토 단계부터 서버 인가 후보 관계 안에서 공개한다 |
| X-07 | 사진 보존: 30일 vs 영속 Moment vs 앨범 동의 | `SOCIAL_ENGAGEMENT_DESIGN.md:7`, `V17.0_PRODUCT_SPEC.md:9` | OD-13 |
| X-08 | AI 자세: 파일럿 AI off·로컬 Gemma만 vs Swift AI 사진(F-17)/활동 추천(F-51)이 사용자 요청으로 핵심 흐름에 포함 | `PILOT_RUNBOOK.md:7`, `DEPLOYMENT_RUNBOOK.md:7` vs `AIPhotoView.swift:4`, `OnboardingService.swift:92-94` | OD-11 (포함은 결정, 공급자/진실성은 미결정). 폐기된 탐색 문구(F-32)는 AI 포함 근거로 인용하지 않는다 |
| X-09 | 문서 인덱스 낡음: 현행/최신이 V17.1/V16.1에서 멈춤, V17.2/V17.3·REEL_DESIGN_SPEC·ios/README 미수록 | `docs/README.md:20-21,33-38`, `RELEASES.md` | **OD-17 확정으로 해소 (2026-12-20)**: 인덱스 재편, V17.2/V17.3·ios/README 수록. 경위는 phase2a/preflight/design-cleanup.md |
| X-10 | 루트 README가 삭제된 "Reel AI" 진입 안내, SwiftUI 전환 언급 전무 | `README.md`, `AGENTS.md`, `docs/DEVELOPMENT.md` (grep 무히트) | T-006, T-043 |
| X-11 | Swift vs 서버 계약: Kakao 제외(결정됨), 관심사 178 vs 10, 4자리 UI는 D-05로 6자리 변경 확정, 선택정보/소셜/AI사진/plan 저장소 없음. 활동지역은 양쪽 모두 구·시·군 규칙으로 일치 | `ios/README.md` "서버를 붙일 때 정해야 할 것", `OnboardingModel.swift:8,318-325` | OD-01~OD-09 (결정 이행 설계) |
| X-12 | 디자인 정본: REEL_DESIGN_SPEC(2026-12-17) vs VISUAL_DESIGN_SPEC vs DESIGN_SYSTEM(V11.3 섹션 포함) | `docs/README.md:14`는 VISUAL만 색인 | **OD-17 확정으로 해소 (2026-12-20)**: `ios/` 내부 SwiftUI 디자인 체계가 유일한 UI/UX 정본, `ios/` 외부 디자인 지침 폐기·레거시 디자인 전용 문서 삭제 |
| X-13 | V17.0 라우트 인벤토리(76파일)에 `/reel-preview` 없음, 라우트 수 표기 76/78→68/69 혼재 | `docs/V17.0_ROUTE_INVENTORY.md` vs 현재 69파일 | 본 감사 §02 부록이 정본 |
| X-14 | 과거 "제거 가능 DB 함수 47개" manifest 미보존, 재감사 결과 미해결 4+안전 제거 1 | `docs/V17.3_*` 기록 | 오래된 제거 수 주장은 미증명으로 취급 |
| X-15 | 원격 LLM 모드 존재 vs "자연어 분석은 로컬 Gemma만" 문서 | `backend/app/core/settings.py:96-107` vs `docs/DEVELOPMENT.md` | OD-11 |
| X-16 | Branch Protection "확인 불가" 기록 vs 실제 없음 | PR #46 본문 vs 2026-12-20 Settings 직접 확인([02 §1](02_CODEBASE_AUDIT.md)) | 없음이 사실. **D-13으로 선택 사항이며 어떤 게이트에도 넣지 않는다** |

V16.1–V17.3 제거 주장 표본 검증: 삭제 주장 경로 10개(`/ai`, `/try-together` 등)는 실제로 부재하고, 유지/호환 주장 경로 18개는 존재함을 baseline에서 대조했다. 서버 쓰기 차단 마이그레이션 152–155의 실행 재검증은 하지 않았다(정적 분석 한계).

## 5. 확정 결정 기록 (D-01~D-13)과 Owner Decisions (OD-01~OD-23)

### 5.1 확정 결정 D-01~D-13 (기존 문서보다 우선)

| ID | 확정 요구사항 | 주요 반영 위치 |
|---|---|---|
| D-01 | 현재 매칭 알고리즘에는 팀 단위 일정·활동·지역 조건만 반영한다. 개인별 조건 반영은 추후 알고리즘 고도화 범위다 | F-29 연기, F-30, C-20/C-53, MT-07/MT-08 |
| D-02 | 기존 팀 간 매칭의 전체 흐름(후보 선정·제시·구성원 개별 투표·상호 선택·4인 그룹)을 유지한다. 세부 알고리즘·조건은 추후 개선할 수 있다 | F-31 REQUIRED, F-32 RETIRED, C-54~C-56. 후보 단계 사진 공개는 D-02가 아니라 2026-12-20 OD-07 결정이다 |
| D-03 | 한 사용자는 여러 2인 팀에 동시에 참여할 수 있으며 최대 4개 팀으로 제한한다 | F-20~F-28(F-23은 OD-07 결정으로 폐기), F-59, F-62, MT-01~MT-26, C-51 |
| D-04 | 전화번호 인증으로 가입할 수 있지만 매칭 참여 전 PASS 본인인증을 완료해야 한다. 서버에서 강제한다 | F-04/F-08/F-09, C-04/C-50. 얼굴 확인 게이트와 PASS 이전 허용 범위는 D-04가 아니라 2026-12-20 OD-03 결정이다 |
| D-05 | Swift 전화번호 인증 UI는 6자리 OTP로 변경하고 Supabase Auth 기본 SMS OTP를 사용한다 | F-04, C-02/C-03 |
| D-06 | 정식 출시 전이며 기존 사용자·테스트 계정·DB 데이터 보존 의무가 없다. 신규 DB Baseline 및 신규 Supabase 환경 구축이 가능하다. 현재 원격 DB 삭제·초기화 승인은 아니다. **채택은 OD-23으로 승인·확정됐다(2026-12-20). 신규 환경 프로비저닝과 기존 환경 종료·삭제는 별도 승인 대상이다** | [02 §12](02_CODEBASE_AUDIT.md), OD-23, RM-36, Phase 2A~2C |
| D-07 | 유지 결정한 모든 모바일 기능을 Swift로 구현·검증한 후 Expo 모바일 구현을 제거한다 | OD-06, RM-28 게이트, Phase 8(Expo 제거) |
| D-08 | 크레딧 시스템은 유지하고 실현금 결제는 제외한다. 기존 원장·예치·반환·몰수 규칙은 재사용한다 | F-40/F-41/F-43, RM-29~RM-32 |
| D-09 | 웹앱은 사용자 유입·서비스 소개·가입·설치 전 효용 확인·접근성을 담당하는 제품 표면으로 유지한다. 단순 콜백·법적 페이지만 남기는 구조는 채택하지 않는다 | F-61, F-63, C-33/C-61/C-62, RM-27, Phase 7(웹)/8(Expo 제거) |
| D-10 | Apple Developer·App Store 배포 설정을 아직 진행하지 않았다. 기존 Bundle ID 승계 의무가 없으며 정식 Bundle ID는 프로비저닝 단계에서 확정한다 | OD-16/OD-18, TD-006 재평가 |
| D-11 | 네이티브 API 인증은 Supabase JWT Bearer 및 서버 권한 검증을 사용한다. App Attest는 현 범위에서 제외한다 | OD-20, C-32 |
| D-12 | iOS 푸시 알림은 APNs 직접 연동으로 전환한다 | F-48, OD-21, C-26/C-60, RM-16/RM-33 |
| D-13 | Branch Protection은 선택 사항이며 마이그레이션 차단 조건에서 제외한다. CI 추가 성능 최적화는 아키텍처 전환 완료까지 보류한다 | TD-001/TD-002 재평가, T-002 REMOVE |

정본 체계 (OD-17 확정, 2026-12-20): 제품 요구사항·정책은 이 문서(01), 기술 아키텍처·계약은 [03_TARGET_ARCHITECTURE.md](03_TARGET_ARCHITECTURE.md), UI/UX 디자인은 `ios/` 경로 내부의 SwiftUI 디자인 명세·디자인 시스템·UI 컴포넌트 및 화면 구현([../../ios/README.md](../../ios/README.md)와 `ios/Reel/`)이 정본이다. `ios/` 외부의 기존 디자인 지침은 모두 효력이 폐기됐으며, 기존 Expo 디자인은 신규 SwiftUI 및 웹 디자인의 참조 기준으로 사용하지 않는다. 각 문서는 해당 영역의 정본으로 사용하고, Swift 디자인은 확정된 제품 정책이나 보안 요구사항을 변경할 수 없으며, 기존 Expo 구현은 보존 대상 비즈니스 로직의 근거이지 목표 아키텍처의 정본이 아니다. 서로 다른 영역의 정본이 충돌하면 명시적으로 확정된 사용자 결정을 우선하고, 미확정 정책은 구현 편의에 따라 결정하지 않는다.

### 5.2 OD-01~OD-23 상태 재평가

상태: `RESOLVED` / `PARTIALLY_RESOLVED` / `DEFERRED` / `OPEN`. 집계: RESOLVED 2 (OD-17, OD-23), PARTIALLY_RESOLVED 17 (OD-01~10, 12, 14, 16, 18~21), OPEN 3 (OD-11, 13, 22), DEFERRED 1 (OD-15). 2026-12-20 Owner Decision으로 OD-02/03/07/09/10의 핵심 정책이 확정됐으나 잔여 질문이 남아 다섯 건 모두 PARTIALLY_RESOLVED를 유지한다(OD-07·OD-10은 OPEN에서 이동). 결정 내용과 잔여는 각 OD 행과 [phase2b/domain-model/decision-register.md](phase2b/domain-model/decision-register.md)를 따른다. 방향이 확정됐어도 차단 요소가 남은 OD는 RESOLVED로 표기하지 않는다. "2B 입력/후속 추가" 열은 Baseline 동결(2B/2C) 전에 결정이 필요한지, 아니면 후속 전진 마이그레이션으로 추가 가능한지를 표시한다([02 §12.1](02_CODEBASE_AUDIT.md) 조건 ③). 차단 표기 규약: Phase 번호는 해당 Phase 진입 차단을, `작업:` 뒤 Task ID는 그 작업만 차단을 뜻하며, 결정 시점과 차단 Phase를 구분한다. 이 표와 [05](05_MIGRATION_PLAN.md) §9는 동일 표기를 유지하고, 결정 작업 연결은 05 §9를 따른다 (2026-12-20 동결 게이트 재검증에서 11건 불일치를 실제 Task 의존성 기준으로 통일).

| OD | 상태 | 근거 결정 | 남은 질문 | 결정 시점 | 차단 Phase/Task | 2B 입력/후속 추가 |
|---|---|---|---|---|---|---|
| OD-01 매칭 안전 보장 | PARTIALLY_RESOLVED | D-01 팀 단위 조건, D-02 기존 흐름 유지, 집계 규칙은 코드 도출(§2.3) | 세부 알고리즘, purpose·점수화 입력 경계(§2.3 분류표), 복수 팀 동시 매칭·일정 충돌, 동일 구성원 팀 간 매칭 금지 세부, 후보 상한 정책값 확정, 조건 수정·만료, 사용자 단위 제한(재탐색·재신청)의 팀 간 공유 | Phase 2B 계약 동결 전(집계·경합·경계), Phase 5 전(알고리즘) | Phase 5 | 2B 입력 필요(집계·경계), 알고리즘 세부만 후속 가능 |
| OD-02 친구/팀 형성 | PARTIALLY_RESOLVED | D-03 최대 4팀 + 2026-12-20 Owner Decision: 실제 생성된 활성 2인 팀만 상한 산입(초대·수락·선택 대기 제외), 팀 생성 시 양쪽 상한 원자 검사, 동일 구성원 활성 팀 중복 금지·해체 후 재구성 가능, 동일 다중 초대 배치에서 순차 선택으로 복수 팀 생성 가능, 그룹 종료 후에도 2인 팀 유지 | 초대 링크 자동 수락 여부, 미선택자 만료·재초대·통지 시점/문구, 기존 친구와의 추가 팀 형성 경로(F-26 대체, F-62), 친구 연결 해제와 팀 탈퇴의 구분, 팀 해체·탈퇴·만료의 진행 중 라운드·그룹·예치·채팅 파급과 활성 팀 만료 조건, 팀 프로필 편집 권한, 스팸·열거 제한 | Phase 4 전(초대 규칙), 해체 파급은 Phase 4~6 해당 슬라이스 전 | Phase 4 | 확정 불변조건은 2B 입력 완료([phase2b/domain-model/invariants.md](phase2b/domain-model/invariants.md) INV-01~04). 잔여는 후속 결정 |
| OD-03 본인인증 보증 | PARTIALLY_RESOLVED | D-04 전화 가입 + 매칭 전 PASS 서버 강제 + 2026-12-20 Owner Decision: PASS 이전 가입·프로필·초대·수락·팀 생성·조건 작성/승인 허용, 매칭 참여 전 양쪽 팀원 PASS 및 얼굴 확인 완료 필수, 가입·PASS·얼굴 확인·매칭 자격 상태 분리. PASS 이전 권한 정책은 현행 설계 기준이며 추후 재논의 가능 | 얼굴 확인 수행 시점·PASS와의 순서·유효 기간과 사진 변경 재인증(F-16)의 관계, 미성년 판정 후 계정 상태, PASS 중복 계정과 PASS↔계정 전화번호 불일치, 성별 저장·변경 잠금, 웹에서 PASS·얼굴 완료 가능 여부(OD-19) | Phase 3 전(계약), 얼굴 세부 Phase 3~5 | Phase 3, 5 | 권한 모델은 2B 입력 완료(INV-05/06). 잔여는 후속 결정 |
| OD-04 돈 시스템 | PARTIALLY_RESOLVED | D-08 크레딧 유지·실현금 제외 | 획득/지출 수치 유지 여부(환영·재탐색 비용 포함), 크레딧 일일 획득 상한 등 사용자 단위 제한의 복수 팀 공유(OD-01 연동), 크레딧 판매·수익화 여부 | 수치: Phase 4 전 / 수익화: Phase 6 전 (환영 크레딧 지급 Task 배치는 OWNER_ACTION, 아래 §6 참조) | Phase 4, 6 (작업: 5-5, 6-4) | 원장 스키마는 2B 입력, 수치는 후속 변경 가능 |
| OD-05 로그인/OTP | PARTIALLY_RESOLVED | D-05 6자리 Supabase SMS OTP, D-06 이관 의무 없음 | SMS 공급자 계약·비용·남용 제한, 전화번호 변경/계정 복구, 웹 가입 인증 수단(OD-19 하위) | SMS 공급자 Phase 3 전, 웹 인증 Phase 7 전 | 작업: 3-2, 7-1 | 계약 표면은 2B 입력, 공급자 계약은 후속 가능 |
| OD-06 SwiftUI 범위 | PARTIALLY_RESOLVED | D-07, D-09 | UNDECIDED 보조 기능(F-37/44/46/47/50/53/55/56) 유지 여부 | Baseline 포함 여부는 Phase 2B, 각 기능 Phase 진입 전, 늦어도 Phase 6 시작 전 | Phase 6, 8 | 포함 여부 목록은 2B 입력, 미포함분은 후속 전진 마이그레이션 추가 가능함을 명시할 것 |
| OD-07 프로필 확장 설계 | PARTIALLY_RESOLVED | 2026-12-20 Owner Decision: 매칭 후보 검토 단계부터 개인 사진 공개(접근은 서버 인가 후보 관계로 제한), 연락처 기반 회원 검색(F-23) 폐기, 전화번호 직접 입력 초대(F-22)·지인 차단(F-24) 유지 | 프로필 스키마, 후보 공개 사진의 종류(프로필/AI/인증사진)와 사진 외 항목별 공개 범위, 소셜 ID 검증·공개 시점, AI 동일성 임계, 관심사 카탈로그와 인원 표시 최소 집단 크기, 공개 범위 동의 재정의와 기존 동의의 관계 | Phase 3 전 | Phase 3 | 사진 공개·F-23 폐기는 2B 입력 완료(INV-10/11). 잔여는 후속 결정 |
| OD-08 지역/GPS | PARTIALLY_RESOLVED | D-01 지역은 팀 단위 조건 | 원본 GPS 업로드/보존/동의, 체크인 위치 처리, 비한국 지역명 | Phase 2B | Phase 3, 5, 6 | 2B 입력 필요 |
| OD-09 팀 프로필·plan 저장 | PARTIALLY_RESOLVED | D-01/D-03 팀 단위·복수 보유 + 2026-12-20 Owner Decision: 팀 단위 일정·활동·지역 조건 유지, 양쪽 팀원 작성·수정 가능, 동일 버전 양쪽 승인 필수, 수정 시 기존 승인 무효, 승인 후 명시적 매칭 시작, 라운드 적용 버전과 초안 분리 | 작성자 본인 승인의 자동 여부, 명시적 매칭 시작 실행 주체, 라운드 진행 중 조건 수정 허용 여부와 적용 방식, plan 만료·시간대, 장소 좌표 개인정보, 팀 프로필 저장소 형태 | Phase 4~5 | Phase 4, 5 | 조건 버전·승인 모델은 2B 입력 완료(INV-07/08). 잔여는 후속 결정 |
| OD-10 그룹 수명 규칙 | PARTIALLY_RESOLVED | 2026-12-20 Owner Decision: Team/Group 생명주기 분리, 매칭 성립 후 72시간 내 약속 미성립 시 Group 종료(72시간은 약속 성립 기한), 약속 성립 시 크레딧 노쇼방지금 예치, 기존 약속 동의·원장 불변식 유지, 실제 만남 성립 시 Group 유지, 만남 확인 후 개인별 호감 표시, 상호 호감 시에만 Friendship 생성·그룹 종료 후 유지 | 약속 취소·노쇼·부분 참석·재약속, 만남 후 그룹 유지 기간과 종료 조건, 연장 투표 존폐·정족수, 미션 보상 2C vs 5C, 체크인 창 수치 재확인, 72시간 기산점과 약속 성립 판정 시점, 그룹 종료 후 채팅·Moment 열람·보존(OD-13/14 연동), 호감 철회·차단·신고 상호작용, 공동 참여·직접 제안 존폐 | Phase 5 전(그룹 수명 세부), Phase 6 전(약속·호감 세부) | Phase 5, 6 | 생명주기·기한·Friendship 모델은 2B 입력 완료(INV-12~15, INV-18/19). 잔여는 후속 결정 |
| OD-11 AI 공급자·진실성 | OPEN | — | 공급자·모델·비용·개인정보, "AI" 표기 진실성, FastAPI 유지 여부, F-50 존폐 | AI 객체 Baseline 포함 여부는 Phase 2B, F-17/F-51 구현 전, 늦어도 Phase 6 | Phase 3, 4, 5, 6 | 포함 여부는 2B 입력, 미포함 시 후속 추가 가능 |
| OD-12 레거시 세대 존폐 | PARTIALLY_RESOLVED | D-06, D-07 | 어떤 레거시 도메인을 Baseline에 포함할지(OD-06·OD-23 연동) | Phase 2A~2B | Phase 2C, 8 | 2B 입력 필요 |
| OD-13 사진 보존/동의 | OPEN | — | 30일 vs 영속 Moment vs 앨범 동의, 유형별 보존표 | Phase 3 전(프로필/AI 사진 기초), Phase 6 전(Moment 보존표) | Phase 6 (작업: 3-5, 3-9, 6-2) | 보존 필드는 2B 입력, 기간 수치는 후속 가능 |
| OD-14 데이터 보존 기간 | PARTIALLY_RESOLVED | D-06 기존 데이터 보존 의무 없음 | 출시 후 운영 데이터·원장 보존 정책(법률), 계정 삭제 cascade 범위 | 삭제 정책 기초는 Phase 3 전, 운영 보존 확정은 Phase 8~9 전 | Phase 8 (작업: 3-7, 8-4) | 삭제 cascade는 2B 입력, 보존 기간은 후속 가능 |
| OD-15 출시 형태·언어 | DEFERRED | D-10 배포 설정 미진행 | 파일럿 vs 일반 출시, 언어 범위(Swift 문자열·웹 Phase 7에 영향) | 언어 범위 Phase 6 전, 출시 형태 Phase 9 전 | 작업: 7-2, 9-3 | 후속 추가 가능(문자열 범위만 Phase 6 전 확정) |
| OD-16 공급자 프로비저닝 | PARTIALLY_RESOLVED | D-10, D-12 | Apple Developer 등록 시점, APNs 키·topic·자격 프로비저닝, PASS 계약, Apple revoke, Sentry, 스토어 라벨 | Phase 3 전 일부, Phase 9 전 전부 | Phase 3, 9 (작업: 2C-07, 4-5) | 후속 가능(계약 표면은 2B에서 고정) |
| OD-17 정본 문서·디자인 | RESOLVED | 사용자 확정 (2026-12-20): `ios/` 내부 SwiftUI 디자인 체계가 유일한 UI/UX 정본, `ios/` 외부 디자인 지침 폐기·레거시 디자인 전용 문서 삭제, 제품=01·아키텍처=03 유지 | 없음 (문서 반영은 1.5-4, 자산 분류·삭제 경위는 phase2a/preflight/design-cleanup.md) | 2026-12-20 확정 (Phase 1.5) | 없음 | 해당 없음 |
| OD-18 앱 정체성 | PARTIALLY_RESOLVED | D-10 승계 의무 없음 | 정식 Bundle ID 자체(Apple 로그인·APNs topic·초대 유니버설 링크를 차단), 딥링크 scheme(OD-20에서 이관) | 개발용 ID Phase 3 착수 전, 정식 ID 프로비저닝 단계 | 작업: 3-1, 4-5, 4-7, 9-3 | 후속 가능(단 Phase 3 착수 전 확정) |
| OD-19 웹 클라이언트·법적 페이지 | PARTIALLY_RESOLVED | D-09 웹앱 표면 확정, F-63 신설 | 웹 표면 세부 범위, 웹 가입 도달 범위와 앱 핸드오프 지점, 웹 가입 인증 수단(이메일 OTP 포함), 웹 체험 범위, 웹 투표 허용 여부(하위 항목, 결정 전 기본값은 가입·체험·초대까지), 구현 기술(Expo Web 재사용 vs 독립 웹앱), 법적 페이지 URL | Phase 2B(공통 계약·웹 투표), Phase 7 전(범위·기술) | Phase 7, 8 | 공통 계약은 2B 입력, 표면 범위는 후속 가능 |
| OD-20 네이티브 인증 계약 | PARTIALLY_RESOLVED | D-11 JWT Bearer + 서버 검증, App Attest 제외 | 딥링크 scheme 교체는 OD-18로 이관해 그쪽에서 결정한다. 인증 계약 자체의 잔여는 없음 | scheme은 OD-18 일정(Phase 3 착수 전 개발용, 정식은 프로비저닝) | 없음 (OD-18 이관: 작업 4-7, 9-3) | 후속 가능 |
| OD-21 푸시 전송 경로 | PARTIALLY_RESOLVED | D-12 APNs 직접 | 방향은 확정, APNs 키·topic(=Bundle ID)·자격 프로비저닝은 OD-16에 남아 있다 | 자격 Phase 2C 전, 실기기 검증 Phase 4 전(OD-16 연동) | 작업: 2C-07, 4-5 | 후속 가능 |
| OD-22 운영 지표 RPC 권한 | OPEN | D-06 Baseline 재구축 시 권한 경계 재설계 | 운영자 사용 방식, service_role 전용 여부 | Phase 2B(권한 모델), Phase 2C 전 확정 | Phase 2C | 2B 입력 필요 |
| OD-23 Clean Baseline 채택 | RESOLVED | D-06 구축 가능 + Owner 채택 승인 (2026-12-20, A10·A11 작업 지시에서 명시, A12에서 정본 기록) | 없음 (채택 확정). 신규 Supabase 프로비저닝 실행과 기존 환경 종료·데이터 삭제는 별도 승인 대상이며 미승인 | 2026-12-20 확정 (2A-11 Gate 1) | 없음 (프로비저닝은 2C-01, 종료·삭제는 8-4 차단) | Strategy B가 2B 전제. 프로비저닝·종료는 각각 별도 승인 전 착수 금지 |

## 6. 임의 확정 금지 목록 (미결정 유지)

아래는 해당 도메인 구현 전 결정 사항으로 남긴다. 결정 전까지 관련 Task를 시작하지 않는다([05](05_MIGRATION_PLAN.md) OD 게이트).

| 항목 | 도메인 | 결정 시점 | 차단 Phase |
|---|---|---|---|
| 신규 Supabase 환경 프로비저닝 실행, 기존 환경 종료·데이터 삭제 (OD-23 채택은 확정, 실행 승인은 별도) | Architecture | 프로비저닝은 2C-01 착수 전, 종료·삭제는 8-4 전 | 2C-01, 8-4 |
| 얼굴 확인 수행 시점·PASS와의 순서·유효 기간, 미성년 판정 후 계정 상태, PASS 중복 계정 (OD-03 잔여. PASS 이전 허용 범위와 매칭 자격은 2026-12-20 결정으로 확정, PASS 이전 권한 정책은 추후 재논의 가능) | Identity/Formation | Phase 3 전 | 3, 5 |
| 미선택 초대 처리(만료·재초대·통지 시점) (OD-02 잔여. 동일 배치 순차 선택으로 복수 팀 생성은 2026-12-20 결정으로 확정) | Team Formation | Phase 4 전 | 4 |
| 기존 친구와의 추가 팀 형성 경로(F-62), 친구 연결 해제와 팀 탈퇴의 구분, 팀 해체·탈퇴의 라운드·그룹·예치·채팅 파급 | Team Formation | Phase 2B~4 전 | 4 |
| 초대 링크 자동 수락 여부, 스팸·열거 제한 (OD-02 잔여. 상한 산입·검사 시점은 2026-12-20 결정으로 확정) | Team Formation | Phase 4 전 | 4 |
| PASS↔계정 전화번호 불일치, 성별 저장·변경 잠금 (OD-03 잔여. 양쪽 PASS·얼굴 필수와 상태 분리는 2026-12-20 결정으로 확정) | Identity/Matching | Phase 3 전 | 3, 5 |
| 복수 팀 동시 매칭·일정 충돌 처리, 사용자 단위 제한(재탐색·재신청·일일 상한)의 팀 간 공유 | Team Matching | Phase 2B(계약), 5 전(정책) | 5 |
| purpose·점수화 입력의 D-01 경계, 작성자 승인 자동 여부·명시적 시작 실행 주체·라운드 중 조건 수정·만료 (OD-01/OD-09 잔여. 양쪽 작성·동일 버전 승인·명시적 시작·버전 분리는 2026-12-20 결정으로 확정) | Team Matching | Phase 4~5 | 4, 5 |
| 팀 해체·탈퇴·만료의 진행 중 라운드·그룹·예치·채팅 파급과 활성 팀 만료 조건 (OD-02 잔여. 동일 구성원 활성 팀 중복 금지는 2026-12-20 결정으로 확정) | Team Formation | Phase 4~6 해당 슬라이스 전 | 4, 5, 6 |
| 후보 공개 사진의 종류와 사진 외 항목별 공개 범위, 프로필 스키마 (OD-07 잔여. 후보 단계 사진 공개와 F-23 폐기는 2026-12-20 결정으로 확정) | Profile | Phase 3 전 | 3 |
| 크레딧 수치(Phase 4 전)와 수익화(Phase 6 전). 환영 크레딧 지급을 Phase 4 Task에 넣을지 6-4로 미룰지는 OWNER_ACTION (결정 전까지 Phase 4 차단을 유지) | Credit | Phase 4 전 / 6 전 | 4, 6 |
| AI 공급자·모델·비용·개인정보 정책 | AI | F-17/F-51 구현 전 | 3, 4, 5, 6 |
| 약속 취소·노쇼·부분 참석·재약속, 그룹 유지 기간·연장 존폐·미션 보상, 72시간 기산점·성립 판정 시점, 호감 철회·공동 참여 존폐 (OD-10 잔여. 72시간 약속 기한·예치·만남 후 유지·Friendship은 2026-12-20 결정으로 확정) | Group | Phase 5 전(수명 세부), 6 전(약속·호감 세부) | 5, 6 |
| 웹 가입 도달 범위·앱 핸드오프, 웹 투표 허용(결정 전 기본값: 가입·체험·초대까지) | Web | Phase 2B(투표), 7 전(범위) | 7 |
| 웹 체험 기능의 구체적인 범위 및 구현 기술 | Web | Phase 7 전 (공통 계약은 2B) | 7 |
| 기존 UNDECIDED 보조 기능의 유지 여부 (F-37/44/46/47/50/53/55/56) | Product | Phase 2B(포함 여부), 6 시작 전(최종) | 6, 8 |

## 7. 이 문서의 한계

- 정적 분석만 수행했다. 빌드/테스트 실행, 실기기, 운영 DB, 공급자 상태는 확인하지 않았으므로 `PRODUCTION_VERIFIED` 판정은 없다.
- 백엔드 "존재"는 최종 유효 스키마 재구성([02 §5](02_CODEBASE_AUDIT.md)) 기준이며, 운영 DB 적용 여부는 확인 불가다.
- 라우트 도달성은 nav 리터럴+가드+푸시 허용목록 기준이며, 서버가 내려주는 경로/외부 링크 유입은 UNKNOWN으로 남겼다(`/social-action` 등).
- [02 §12.2](02_CODEBASE_AUDIT.md) 재사용 분류 수치는 객체별 목록이 문서에 없어 Phase 2A 객체 목록 검증 전까지 잠정이다. app_private 함수 565개는 미분류 상태다.
