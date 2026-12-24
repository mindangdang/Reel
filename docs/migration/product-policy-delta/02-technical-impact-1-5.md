# P0-A 기술 영향 분석 1–5: 계정·팀·약속 모델·추천 탐색·예약 동시성

> 기준선: `105adf5` (작업 지시 제공). 본 문서는 레포 텍스트 정독만으로 작성한
> 영향 분석이며, 코드·스키마·계약을 변경하지 않는다. 실행·빌드·테스트 증거를
> 새로 만들지 않았으므로 아래 "구현됨"은 소스 존재와 기존 handoff 기록 기준이고,
> 실공급자·스테이징·기기 검증이 아니다.
>
> **새 정책(확정 입력)**: 친구와 이미 잡은 약속을 미팅으로 확장한다(자만추).
> 약속마다 이용하고, 일정 전체가 아닌 일부 활동+시간대만 공유하며, 날짜·지역·
> 시간이 비슷한 팀을 추천받아 스크롤로 탐색하고, 오프라인 만남을 성사시킨다.
> 현금 10,000원 노쇼 방지금, 사전 온라인 친밀감 강제 없음, 사진·취향 메타데이터
> 탐색과 궁금할 때 자발적으로 묻는 제한 N 질문, 만남 전 특정 시점부터 연락 채팅,
> 개인별 호감 확인과 애프터 요청을 둔다.
>
> **미결정(본 문서가 임의로 정하지 않음)**: 방지금 단위(개인/팀)·결제 시점·환불·
> 취소·부분 참석·노쇼 판정·피해 팀 분배, 팀 수락·철회·동시 신청·예약 확정 규칙,
> 성비/선호, 질문 N·단위·대상·시점·응답·공개, 채팅 개폐 시점, 호감 공개 방식.
>
> **후보(계약 아님)**: 지속 Team과 약속 단위 Plan의 분리, 자동 라운드 대신
> 추천·탐색·상호 수락, 가상 크레딧 대신 약속별 현금 결제·환불·정산, 일상
> 공유·미션·사전 상호작용 보상 MVP 제외, 인증·초대·팀·안전·outbox·journal 재사용.
> 아래에서 Plan·신청·상호 수락 같은 명칭은 이 후보를 기술적으로 검토하기 위한
> 작업 명칭이며 확정 엔티티·상태명이 아니다.

## 0. 판정 요약과 증거 등급

| 등급 | 범위 | 근거 |
|---|---|---|
| 구현됨(R1/R2 로컬) | 계정·프로필·사진·동의·capability, 초대·선택 대기·2인 팀·팀 프로필·TeamCondition 버전/승인, 차단·신고, inbox/outbox·receipt·클라이언트 journal, SwiftUI Formation 화면 | `infrastructure/foundation/supabase/migrations/202612200001`–`202612230016`, `ios/Reel/Networking/FormationAPI.swift`, `ios/Reel/Team/Server*.swift`, `infrastructure/foundation/tests/{formation,invitation,team,team-condition,safety}-*.mjs` |
| 설계만(R3/R4) | 크레딧 원장·Hold, Matching Round·후보 게시·투표·6시간 묵시 동의·seal·ASSIGN·일정 예약·Group/Appointment 자동 성립 | `docs/migration/r3-credit-implementation-handoff.md`, `docs/migration/r4-matching-implementation-handoff.md`, B1 `phase2b/domain-model/`, B2 `phase2b/state-concurrency/`, B4 `phase2b/api-contracts/` (FREEZE_PENDING) |
| 데모/미연결(iOS) | 후보·투표·방 화면의 가짜 진행 | `ios/Reel/Match/CandidateViews.swift`, `MeetService.swift`의 `UnconnectedMeetService`, `MeetDemoService.swift`의 `DemoMeetService` (Release fail-closed) |
| 레거시 Expo(동결 참조) | discover·people·direct-proposal 등 구 탐색/제안 화면과 구 Supabase 스키마 | `frontend/src/app/{discover,people,direct-proposal}.tsx`, `infrastructure/supabase/migrations/` — OD-17상 새 SwiftUI/서버 설계의 정본이 아니며 재사용 판정의 근거로 쓰지 않는다 |

핵심 결론 다섯 가지:

1. **영역 1·2는 대부분 유지·수정, 영역 3은 모델 대체, 영역 4·5는 신규 구현**이다.
   R3/R4는 코드가 없으므로 폐기 비용은 주로 문서 계약(R4 handoff, B1/B2/B4의
   Round/Candidate/Vote/Assignment 부분, R3의 크레딧 결합 지점)의 재작성이다.
2. **TeamCondition은 Plan으로 이름만 바꿔 쓸 수 없다.** 팀당 현재 버전 1개
   (`team_condition_state` 단일 행)인 가용 일정 집합이고, 약속 단위 개체·수명·
   공개·신청·예약 상태가 없다. 검증·정규화·양측 승인 패턴만 재사용 후보다.
3. **탐색은 후보 제시보다 공개 범위가 넓다.** R4 후보는 서버가 고른 ≤3팀에게만
   사진을 인가하는 모델이었다. 스크롤 탐색은 다수 팀이 서로의 사진·취향·약속
   시간대를 보는 모델이라, 공개 단계·동의·차단/공유 구성원 제외·열람 남용 방지를
   조회 경로 자체에 새로 설계해야 한다.
4. **6시간 묵시 동의·seal·ASSIGN은 상호 수락과 양립하지 않는다.** 침묵을 팀
   찬성으로 세는 Q11 계열과, 시스템이 배정하는 ASSIGN은 "탐색하고 명시적으로
   수락한다"는 새 흐름에서 폐기 후보이며, 그 위에 얹힌 PD-Q11-1~5 승인 기록도
   새 정책으로 대체됐음을 명시해야 한다.
5. **예약 동시성은 B2/R4 lock order를 골격으로 재사용할 수 있으나, 현금 결제가
   끼면 트랜잭션 경계가 달라진다.** 외부 PG 호출을 DB 잠금 안에 넣을 수 없으므로
   "예약 확정"과 "결제 완료"의 순서·만료·보상 전이는 방지금 정책 결정 없이는
   동결할 수 없다.

공통 재사용 기반(전 영역): 정렬된 account guard 잠금
(`reel_private.formation_lock_guards`, `.007`), receipt 멱등성
(`reel_private.receipt_lookup/receipt_store`, `.001`), durable outbox
(`reel_private.outbox_enqueue/claim/ack`, `.005`/`.006`), local inbox 투영
(`reel_private.local_inbox`, `.006`), 클라이언트 mutation journal
(`ios/Reel/Networking/MutationJournal.swift`, Owner Decision B), 차단 판정
(`reel_private.formation_pair_blocked`, `.007`/`.013`). 이 기반은 새 정책에서도
유효하며, 아래 각 영역에서 반복해 적지 않는다.

---

## 1. 계정·인증·프로필·사진

### 1.1 기존 자산 (구현됨, R1 로컬)

- **계정·capability**: `reel_private.user_account`(`pass_status`/`face_status`
  각각 `not_started|pending|verified|failed|expired`, `.002`),
  `auth_identity`, `revoked_session`, `account_guard`(`.001`).
  `reel_private.account_capability()`가 `formationAllowed`(가입 완료+정상+미철회,
  PASS/얼굴 불요)와 `matchingEligible`(여기에 PASS+얼굴+후보 사진 공개 ON+유효
  사진+필수 동의 최신성 추가)을 분리 투영한다(`.004`). RPC:
  `identity_ensure_account`, `identity_context`, `identity_end_session`,
  `account_status_get`, `account_deletion_prepare/request`,
  `policy_consent_get/record`, `registration_intent_get`, `registration_complete`.
  PASS/얼굴 **writer는 미구현**(읽기만, `r2-client-contract.md` §1.4 IDN-09~15
  NOT_IMPLEMENTED) — 실제 공급자는 R8 미검증이다.
- **프로필**: `reel_private.profile`(nickname/intro/region/optional jsonb/revision,
  `.003`), `interest` 카탈로그 + `user_interest`(최소 3개가 가입 완료 조건,
  R1 Q1-A/Q4-A), `profile_get/save`, `interest_catalog`.
  검증된 나이·성별은 `verified_age`/`verified_gender`로 PASS 완료 시에만
  존재하도록 제약돼 있다(`.004` `verified_demographics_require_pass`).
- **사진**: `media_asset`은 계정당 pending 1개·active 1개만 허용하는 단일
  프로필 사진 모델이다(`media_one_pending`/`media_one_active` 부분 유니크 인덱스,
  `.003`). 비공개 버킷 `reel-profile-photos`와 인증 원본용
  `reel-verification-originals`가 분리돼 있고 클라이언트 직접 접근 정책이 없다.
  RPC: `profile_photo_reserve/access/commit/delete`, service_role 전용
  `profile_photo_attest`, 관계 인가용 `formation_photo_access`(`.007`, 초대
  수락 대기/활성 팀 관계에서만 발급, 차단 시 거부).
  `candidate_photo_disclosure` 기본 ON, OFF면 `matchingEligible=false`
  (`candidate_photo_disclosure_set`, R1 Q3-A).
- **단계별 공개**: `reel_private.formation_profile_summary(viewer, subject, stage)`
  — preview는 닉네임만, waiting은 닉네임+사진+PASS 검증 나이/성별, terminal은
  닉네임만(`.011`에서 경화). 팀 단계는 `team_profile_summary`가 intro/region/
  interestIds를 추가한다. 자기신고 나이/성별은 공개하지 않는다(R2 Q7-B).
- **SwiftUI**: 온보딩 전 단계(`ios/Reel/Onboarding/*StepView.swift`,
  `InterestCatalog.swift`, `ProfileCard.swift`), `FoundationOnboardingAPI.swift`,
  `SessionFoundation.swift`. 테스트: `infrastructure/foundation/tests/
  {foundation,identity}.sql`, `profile-http.mjs`, `http-smoke.mjs`,
  `ios/ReelTests/{OnboardingModel,OnboardingService,SessionFoundation}Tests.swift`.

### 1.2 충돌하는 계약

- **공개 범위의 전제**: R1 Q2-A(공개 범위 필수 동의)·Q3-A(후보 사진 공개 기본
  ON, OFF면 매칭 시작 불가)와 B9 disclosure-matrix는 "서버가 인가한 후보 관계"
  안에서만 실제 사진을 여는 모델이다. 새 정책의 탐색은 상호 수락 **이전**에
  불특정 다수 팀이 사진·취향을 보는 것이므로, 기존 동의 문구·토글 의미가 이
  공개를 포괄하는지 재검토 없이는 그대로 쓸 수 없다. 특히 "후보 사진 공개 OFF
  = 매칭 시작 불가"는 탐색형에서는 "탐색 목록에 노출되지 않음/탐색 불가" 중
  무엇인지 새로 정해야 한다.
- **자격 게이트 시점**: OD-03/R4 §2.3은 양쪽 PASS+얼굴을 매칭 **시작(START)**
  가드로 둔다. 탐색형에는 START가 없으므로 게이트를 탐색 진입/신청/수락/예약
  확정 중 어디에 걸지가 미결정이다. 탐색만 PASS 전 허용하면 미인증 계정이
  타인 사진·취향을 대량 열람할 수 있고, 반대로 탐색부터 막으면 초대받아 온
  친구의 온보딩 마찰이 커진다.
- **성비/선호(미결정)와 성별 데이터**: `verified_gender`는 PASS 후에만 있고
  값 집합·수정 규칙도 잔여 미결정이다(R1 Q5-B). 성비 규칙이 생기면 자기신고
  성별을 쓸 수 없다는 기존 원칙(R2 Q7-B)과 충돌 없이 검증값만으로 판정해야
  하며, PASS 전 팀은 성비 판정 자체가 불가능하다는 제약이 따라온다.
- **취향 메타데이터의 깊이**: 현재 취향은 관심사 ID 목록+소개+지역뿐이다.
  "사진·취향 탐색"이 요구하는 수준(사진 여러 장, 취향 태그/답변 등)은
  `profile.optional` jsonb에 얹는 것으로는 공개 범위·검증·검색 인덱싱 계약이
  서지 않는다. 단일 active 사진 제약도 다중 사진 탐색과 충돌한다.
- **B1 도메인 경계**: B1은 DisclosurePreference를 "후보 검토 단계 사진 공개"
  로 정의하고 사진 접근 인가를 관계 도메인이 판정하게 한다
  (`phase2b/domain-model/domain-model.md` §2). 탐색 관계는 B1에 없는 새 관계
  종류다.

### 1.3 재사용 범위

- 유지: 계정/세션/capability 분리, 동의 버전·이력, 프로필 revision CAS,
  사진 비공개 버킷+Edge 재인가 패턴, 인증 원본 분리, 검증 나이/성별만 공개,
  제한 계정 처리(R1 Q6-B), 삭제 요청 경로.
- 수정: `account_capability` 투영에 탐색/신청/예약 자격을 어떻게 나눌지,
  `formation_profile_summary`의 stage 집합에 탐색 단계 추가(또는 별도 투영
  함수), `candidate_photo_disclosure` 토글의 의미 재정의.
- 대체 후보: 단일 사진 모델(다중 사진이 정책으로 확정될 경우), 관심사만으로
  구성된 취향 표현(취향 메타데이터 스키마 신설 시).

### 1.4 신규 구현 범위

- 탐색 단계 공개 투영: 어떤 필드(사진, 닉네임, 검증 나이/성별, 관심사, 소개,
  지역, 약속 활동/시간대)를 누구에게(같은 날짜·지역 추천 풀 안의 팀? 전체
  가입자?) 보여주는지의 서버 인가 함수와 사진 발급 경로 확장.
  `formation_photo_access`는 초대/팀 관계 전용이라 탐색 관계 인가를 추가하거나
  별도 RPC가 필요하다. 발급 시점마다 차단·자격·공개 설정을 재검사해야 한다.
- 열람 남용 방지: 탐색 목록·사진 발급의 rate limit(기존
  `formation_rate_bucket/config`, `.007` 패턴 재사용 가능), 페이지네이션 상한,
  스크래핑 탐지 입력이 되는 열람 로그의 보존 정책. 화면 캡처 자체는 막을 수
  없음을 전제로 공개 필드 최소화가 1차 방어다.
- 취향 메타데이터 모델(정책 확정 시): 필드 집합, 공개 범위 토글 단위,
  질문 N 기능이 참조할 대상 식별자(개인/팀/약속 중 무엇에 묻는지는 미결정).
- 자격 게이트 재설계: PASS/얼굴/사진 공개/동의 최신성을 탐색·신청·수락·예약
  단계별로 나눈 capability 투영과 거부 사유 코드(B4 오류 카탈로그 갱신 포함).

### 1.5 선행 결정 (OD/TD)

- OD: 탐색 공개 범위와 동의 문구 개정 필요 여부, 사진 공개 OFF의 효과,
  PASS/얼굴 게이트 시점, 성비 규칙과 검증 성별 사용 범위, 취향 메타데이터
  항목·다중 사진 여부, 질문 N의 대상 단위(영역 4와 공유).
- TD: 탐색 투영 함수의 인가 모델(관계 행 기반 vs 풀 멤버십 기반), 사진 발급
  캐시/무효화(공개 OFF·차단 후 기존 발급분 잔존 창 — R1 handoff §4의 서명 URL
  잔존 위험이 탐색 규모에서 확대됨), 열람 로그 보존 기간(B9).

### 1.6 검증 항목

- 무관계 계정·차단 쌍·공개 OFF·제한 계정·PASS 미완료(게이트 결정에 따라)의
  탐색 투영/사진 발급 거부, 존재 비노출 오류 형태 유지.
- 공개 OFF 전환·차단·팀 해체 직후 신규 발급 0건, 기존 발급분 잔존 창의 상한
  명시.
- 자기신고 나이/성별이 어떤 투영에도 새지 않음, 인증·얼굴 원본 발급 경로 부재.
- rate limit 초과 시 균일 응답, 열람 로그에 전화번호·토큰 원문 부재.

---

## 2. 친구 초대·팀 구성·해체

### 2.1 기존 자산 (구현됨, R2 로컬)

- **초대**: `invite_batch`/`invitation`/`invite_acceptance`(`.007`),
  `invitation_token`(digest 저장, 단일 사용, 재발급 시 기존 무효화, `.005`),
  전달 의도·암호화 비밀(`invitation_delivery_intent/secret`, `.006`),
  rate limit(`formation_rate_bucket/config`). RPC: `invite_link_create`,
  `invite_send_phones`(≤5, 재전송 3분), `invite_preview`(anon, 닉네임만),
  `invite_respond`, `invite_respond_member`, `invite_withdraw`,
  `invite_batches`, `invite_acceptances`, `invite_wait_status`,
  `invite_my_waiting`(`.016`), `invite_manage`. 초대 7일 + 수락 후 선택 대기
  7일(R2 Q1-A), 링크는 URL fragment 운반, 전화 초대는 번호 일치 강제 없음.
  실제 SMS/APNs는 미연동(발송 의도까지만)이며 SAFE-R2D-08(차단 중 사전등록
  전화 초대 재사용 가능)이 실SMS 활성화 차단 P1로 남아 있다.
- **팀**: `team`(inviter/accepter 고정 쌍, `active|disbanded`, revision, `.009`),
  `formation_active_team_pair`(활성 쌍 유일성 레지스트리, `.009`/`.010`),
  `team_profile`(이름≤12자·소개≤30자, revision CAS, `.011`).
  RPC: `team_choose_teammate`(양쪽 상한 원자 검사), `my_teams`, `team_detail`,
  `team_profile_save`, `team_leave`. 활성 팀 최대 4개, 동일 구성원 활성 팀
  중복 금지, 해체 후 재구성 가능, 자동 만료 없음, 한 명 탈퇴 시 상대 동의 없이
  해체(`formation_team_dissolve_internal`).
- **안전**: `formation_block`, `safety_report`(`.013`/`.014`/`.015`),
  `safety_block/unblock/report_submit/blocks_reports/team_targets`.
  차단은 진행 중 초대·선택 대기를 종료하고 기존 2인 팀을 자동 해체한다
  (`safety_terminate_pair`). 신고 분류 rude/fake/unsafe/spam/other.
  지인 차단 해시 SAFETY-04는 미구현이다.
- **SwiftUI**: `ServerInviteViews.swift`, `ServerTeamViews.swift`,
  `ServerSafetyViews.swift`, `FormationFlowStore.swift`, `FormationHomeStore.swift`,
  `FormationAPI.swift`(25개 typed 메서드). 테스트:
  `invitation-{db,http}.mjs`, `team-{db,http}.mjs`, `safety-{db,http}.mjs`,
  `formation-{db,e2e-http}.mjs`, `ios/ReelTests/Formation*Tests.swift`.

### 2.2 충돌하는 계약

- **팀의 수명 전제**: 현행 Team은 자동 만료 없는 지속 개체이고(D-03/Q3),
  조건·라운드가 그 위에 얹힌다. 새 정책은 "이미 잡은 약속"이 출발점이라
  약속이 끝나면 팀이 남는지, 다음 약속에 같은 팀을 재사용하는지가 후보
  (Team/Plan 분리)의 핵심 미확정 지점이다. 팀을 약속마다 새로 만들면 초대
  플로우(7일+7일 대기)가 약속 단위 이용과 정면충돌하고, 지속 팀이면 해체·
  차단이 진행 중 약속·신청·예약·방지금에 미치는 cascade를 새로 정해야 한다.
- **최대 4팀 규칙 재검토 지점**: 현행 상한은 "활성 친구 쌍 ≤4"이며 생성 시점
  양쪽 원자 검사가 유일한 강제 지점이다(R2 §1.2). 약속 단위 이용에서는
  상한의 의미가 달라진다 — ① 친구 쌍 상한을 유지하면 약속이 많아도 팀은
  4개까지라 재사용이 강제되고, ② 약속(Plan) 수 상한으로 옮기면 팀 상한의
  근거(동시 매칭 남용 방지)가 사라져 신청·탐색 남용 방지를 별도로 설계해야
  하며, ③ 둘 다 두면 어느 검사가 어느 시점에 걸리는지(팀 생성 vs 약속 공개
  vs 신청) 계약이 필요하다. 동시 매칭 허용(Q1)도 "동시 신청 허용 범위"
  (미결정)로 번역해야 한다.
- **기존 친구 팀 구성 부재**: TEAM-13(연결된 친구 목록에서 팀 구성)은
  NOT_IMPLEMENTED이고 Friendship 생산자는 구 R6 전제였다. 약속마다 같은
  친구와 다시 팀을 짜는 흐름이 일상적 사용이라면, 초대 링크 재발급이 아닌
  재구성/재사용 경로가 사실상 필수인데 현행 자산에 없다.
- **해체·차단의 파급 범위**: 현행 해체는 조건 행을 감사 보존하고 inbox 투영을
  revoke하는 데서 끝난다(`.011` dissolve 내부 함수). R4 설계는 여기에 entry
  fence·미사용 예치 승인 무효화를 얹을 예정이었다(R4 §3.5, PD-02 미결정).
  새 모델에서는 공개 중 약속의 내림, 보낸/받은 신청 종료, 확정 예약과
  방지금 의무 유지 여부까지 cascade 범위가 넓어진다. "해체만으로 성립한
  Group·약속·예치금은 자동 무효화되지 않는다"는 Q3 원칙을 현금 방지금에도
  적용할지는 정책 결정이다.
- **초대 대상의 의미**: 현행 초대는 "팀원이 되어 달라"는 초대다. 약속 확장
  맥락에서는 초대가 특정 약속에 묶이는지(초대 수락 = 그 약속의 팀 확정인지,
  팀만 확정되고 약속 공개는 별도 승인인지)가 정해져 있지 않다.

### 2.3 재사용 범위

- 유지: 초대 토큰·전달 의도·rate limit, 선택 대기 상태 기계, 활성 쌍 유일성,
  팀 프로필, 탈퇴/차단 해체 writer, 신고, inbox 통지 패턴.
- 수정: 상한 검사의 위치·의미(결정에 따라), 해체/차단 cascade에 약속·신청·
  예약 fence 추가, 초대와 약속의 연결(결정에 따라 초대 컨텍스트에 약속 참조).
- 대체 후보: 없음(영역 2는 신규 정책과 가장 정합적이다). 단, 팀을 약속 단위
  일회성으로 정하면 선택 대기 7일 등 현행 수명 수치는 재검토 대상이 된다.

### 2.4 신규 구현 범위

- 팀 재사용 경로: 기존 팀으로 새 약속을 여는 흐름, 해체 후 같은 쌍 재구성의
  UX·API(TEAM-13 상당), 팀 목록에서 약속 상태 요약 투영.
- cascade 확장: 해체·차단·제한 전환 시 공개 약속·신청·예약·질문·채팅 접근의
  fence를 같은 트랜잭션에서 동기 처리하고, 방지금 정산 의무는 별도 durable
  job으로 분리할지 결정(R4 §3.5 S4 논의의 승계). 안전 이탈이 결제 오류로
  막히면 안 된다는 원칙과, fence 없는 비동기 처리가 만드는 사진 인가 잔존
  창을 함께 판단한다.
- SAFE-R2D-08 해소(실SMS 전 필수)는 새 정책과 무관하게 그대로 남는다.

### 2.5 선행 결정 (OD/TD)

- OD: Team 지속 vs 약속 단위, 최대 4팀 규칙의 존치·이전·병행, 동시 신청
  허용 범위, 해체·차단 시 확정 예약/방지금 의무 처리, 초대가 약속에 묶이는지.
- TD: cascade fence 동기/비동기 분리, 상한 검사의 잠금 집합(팀 생성 시 양쪽
  guard로 충분한지, 약속 공개 시점 검사가 추가되면 잠금 순서에 어디에 넣는지).

### 2.6 검증 항목

- 동시 팀 선택 경합에서 상한·쌍 유일성 유지(B2 C01/C02 승계), 해체와 약속
  공개/신청/수락의 경합에서 해체 선행 시 전부 거부·후행 시 fence 적용.
- 차단 후 초대·대기·팀·탐색 노출·사진 발급이 모두 끊기고 해제로 복원되지
  않음. SAFE-R2D-08 회귀 케이스 포함.
- 상한 규칙 변경 시 기존 4팀 보유 계정의 전이(grandfathering 여부) 명시.

---

## 3. TeamCondition 및 약속 단위 모델

### 3.1 기존 자산 (구현됨, R2-C 로컬)

- **스키마**: `team_condition_version`(불변 버전 행: `schedule` jsonb,
  `activities` jsonb ≤5, `region_code` 또는 `anywhere`, `timezone='Asia/Seoul'`
  고정, `.011`), `team_condition_approval`(버전×구성원 결정 행),
  `team_condition_state`(팀당 1행: current version 포인터와
  `awaiting_peer|approved|rejected`). 불변 트리거
  `team_condition_immutable`, 정합성 constraint trigger
  `team_condition_consistent`, 쓰기 가드 `team_condition_write_guard`가
  버전·승인·상태의 상호 정합을 DB에서 강제한다.
- **일정 형태**: `schedule = {timezone:"Asia/Seoul", days:[{date, hourSlots[0–23]}]}`
  — 날짜 최대 31개, 총 슬롯 최대 744개, 오늘~+366일, 지난 슬롯 저장 거부
  (`team_condition_schedule_canonical/assert_current`). 활동은 자유 입력
  최대 5개·각 20자·중복 불가(`team_condition_activities_canonical`), 지역은
  구·시·군 코드 또는 anywhere(`team_condition_region_canonical`). 빈 days·
  활동 0개 draft도 서버는 허용하고, 최소값(1일·미래 슬롯 1개)은 클라이언트
  제약이다(`FormationConditionValidation.isSubmittable`,
  `ios/Reel/Networking/FormationAPI.swift`).
- **승인 의미**: 저장 시 새 버전+작성자 자동 승인, 상대 명시 승인 시
  `approved`, 반려 시 그 버전 terminal. 수정은 새 버전을 만들고 구승인은
  새 버전에 적용되지 않는다. RPC: `team_condition_save`(expected base version
  CAS), `team_condition_get`(지난 슬롯 제거한 복사본 반환, `applied`는 항상
  null), `team_condition_decide`. 동일 버전 동일 terminal decision 반복은
  멱등 성공이다.
- **SwiftUI**: `ServerConditionViews.swift`, `TeamPlanViews.swift`(데모/디자인
  자산 포함), 조건 저장·승인·반려 흐름. 테스트: `team-condition-{db,http}.mjs`,
  `ios/ReelTests/FormationConditionSafetyTests.swift`.

### 3.2 충돌하는 계약 — TeamCondition → Plan 후보 모델 대조

| 차원 | 현행 TeamCondition | 약속 단위 Plan 후보가 요구하는 것 | 판정 |
|---|---|---|---|
| 소유 단위 | 팀당 현재 버전 1개(`team_condition_state` 단일 행) | 팀이 약속을 여러 개 가질 수 있는지부터 미결정. 가능하다면 팀당 N개 개체 | 스키마 대체 |
| 시간 의미 | 가능한 날짜·시간대 **집합**(가용성) | 이미 잡은 약속의 날짜+시간대(공유 부분) — 확정된 하나의 시간대이거나 좁은 범위 | 의미 대체. 집합 교집합 계산(Q13 자동 확정)이 불필요해지는 대신, 시간대 변경·협상 규칙이 새로 필요 |
| 활동 의미 | 하고 싶은 활동 목록(≤5, 희망) | 그 약속에서 할 활동(공유 부분) | 희망 목록과 확정 활동의 구분 신설 |
| 지역 | 구·시·군 또는 anywhere | 약속 지역(탐색 매칭 키) | anywhere가 탐색 추천에서 갖는 의미 재정의 필요 |
| 수명 | 만료 없음. 지난 슬롯은 조회에서만 제거 | 약속 시각 경과 시 자동 종료, 공개 중단 시점, 신청 마감 | 수명·만료 전이 신설 |
| 공개 | 팀 내부 전용(상대 팀에 보이지 않음) | 추천 풀에 공개되는 탐색 개체 | 공개 상태·동의·노출 범위 신설(영역 1·4) |
| 승인 | 양측 승인 = 매칭 시작 자격의 전제, 시작은 별도 명시 행위(R4 START) | 양측 승인이 곧 "이 약속을 공개한다"는 동의인지, 공개는 한 명이 할 수 있는지 미결정 | 승인 의미 재정의 |
| 신청·예약 연결 | 없음(`applied` 항상 null, COND-04/05/07 미구현) | 신청·상호 수락·예약·방지금이 붙는 앵커 개체 | 신설 |
| 스냅샷 | R4가 START 시 조건을 복사해 라운드에 고정할 설계(R4 §2.3) | 신청/수락 시점에 상대가 본 약속 내용의 고정본 | 복사 패턴은 재사용 가능, 시점 재정의 |

- **B1/B2/B4 계약**: B1 §4 Condition 도메인(TeamConditionVersion/
  ConditionApproval/MatchingEntry), B2 상태표의 Condition 행, B4 COND-01~07이
  모두 "조건 승인 → 명시적 시작 → 라운드 적용 버전 고정"을 전제한다. Plan
  모델에서는 COND-04(시작)·05(라운드)·07(예치 승인) 계열이 성립하지 않고,
  COND-01~03도 약속 단위 CRUD·공개 승인으로 재작성 대상이다.
- **개인 조건 금지 원칙**: D-01은 팀 단위 조건만 다루고 개인 조건(성별 선호
  등)을 연기했다. 성비/선호가 미결정으로 들어오면 이 원칙의 개정 여부를
  명시해야 하며, 약속 단위 선호인지 팀 단위 선호인지도 갈린다.
- **정확한 장소·시각**: 현행 조건에는 정확한 GPS·장소가 없고(Q9), 정확한
  약속 시간은 매칭 이후 결정이었다(Q13). 새 정책은 이미 잡은 약속이므로
  시간대가 처음부터 존재하지만, 정확한 장소·시각을 탐색 단계에 어디까지
  보여줄지는 개인정보 결정이다(스토킹·안전). 채팅 개시 시점(미결정)과 묶인다.

### 3.3 재사용 범위

- 유지: 일정·활동·지역 정규화/검증 함수와 그 테스트, 불변 버전+승인 행
  패턴, expected-version CAS, 멱등 결정 반복 처리, 지난 슬롯 제거 투영,
  Asia/Seoul 고정과 1시간 단위 슬롯 표현(시간대 표현이 유지될 경우).
- 수정: 승인 행의 바인딩 대상(조건 버전 → 약속 버전), 클라이언트 최소값
  검증의 의미(가용성 최소값 → 약속 공개 가능 조건).
- 대체: `team_condition_state` 단일 행 모델, `applied`/draft 분리 설계(R4
  S5), 가용성 집합으로서의 schedule 의미.

### 3.4 신규 구현 범위

- Plan 후보 엔티티: 팀 참조, 날짜·시간대, 활동, 지역, 공개 상태, 수명
  (공개/신청 마감/종료/취소 전이), 버전·양측 공개 승인(정책에 따라),
  신청·예약·방지금·채팅·호감의 앵커 키. 팀당 동시 공개 약속 수 상한은
  영역 2의 상한 재검토와 한 결정으로 묶인다.
- 약속 수정 규칙: 공개 후 시간·활동·지역 변경 시 기존 신청·질문의 효력,
  재승인 필요 여부, 상대에게 통지 범위. 현행 "수정=새 버전+승인 리셋"을
  그대로 옮기면 신청이 전부 무효화되는지부터 정해야 한다.
- 만료 worker: 약속 시각 경과·신청 마감 도래 시 공개 중단과 미결 신청 종료를
  outbox 패턴으로 처리. 조회 시점 lazy 평가(`now >= deadline`이면 비활성)와
  병행해 worker 지연이 노출을 연장하지 않게 한다(B2 선택 근거 승계).
- 기존 TeamCondition 데이터의 처분: 로컬 전용 데이터라 마이그레이션 의무는
  없으나, Clean Baseline 전제에서 구 테이블을 남길지·폐기할지는 B8 입력이다.
  `ios/` 조건 화면은 디자인 정본이므로 화면 재사용 여부는 OD-17 절차를 따른다.

### 3.5 선행 결정 (OD/TD)

- OD: 팀당 동시 약속 수, 공개 승인 주체(한 명/양쪽), 약속 수정 시 신청 효력,
  정확한 장소·시각 공개 범위, anywhere 존치, 개인 선호(성비) 도입과 D-01 개정.
- TD: Plan 버전/스냅샷 방식, 만료 판정의 DB clock 기준과 lazy 평가 범위,
  탐색 인덱스 키(날짜·지역·시간대) 설계(영역 4와 공유).

### 3.6 검증 항목

- 약속 공개·수정·만료와 신청·수락의 경합에서 stale 버전 수락 거부,
  만료 후 탐색 노출 0건(worker 지연 포함).
- 양측 승인 전 공개 불가(정책 확정 시), 승인 없는 구성원의 약속이 탐색에
  새지 않음.
- 정규화 경계값(날짜·슬롯·활동·지역) 기존 테스트의 Plan 형태 이식.

---

## 4. 팀 추천·탐색·상호 수락

### 4.1 기존 자산

- **구현됨**: 없음. 후보 제시·투표·배정 서버 코드는 존재하지 않는다.
  재사용 가능한 부품은 차단 판정(`formation_pair_blocked`), 공유 구성원
  판정 재료(`formation_active_team_pair`, 팀 구성원 쌍), 단계별 프로필 투영
  (`formation_profile_summary`), 사진 인가 패턴(`formation_photo_access`),
  inbox/outbox, receipt/journal뿐이다.
- **설계만(R4/B1/B2/B4)**: Matching Round(`planned→admitting→voting→sealed→
  complete`), RoundEntry, CandidatePair(후보 상한 ≤3 정책값), 개인 Vote와
  TeamVoteResolution(1인 yes+6시간 무반대 = 팀 찬성, PD-Q11-1~5 승인 기록),
  seal, ASSIGN(양팀 찬성 간선 중 시스템 배정), 후보 게시 시 공유 구성원·
  차단·지인 차단 제외와 사진 인가 근거 생성. 미결정으로 남아 있던 것:
  PD-04a(목적함수·후보 수·tie-break), PD-04b(라운드 수명·철회·재탐색),
  PD-08(차단 파급·후보 제외 범위), 재찬성 상한 수치 등.
- **데모(iOS)**: `CandidateViews.swift`(후보 3팀·투표 UI), `MeetService.swift`의
  `CandidateRound.limit = 3`, `VoteStatusView` 등. `DemoMeetService` 가짜
  진행이며 Release에서는 `UnconnectedMeetService`가 막는다. 화면 자산은
  OD-17 디자인 정본의 일부이나 흐름 전제(라운드·투표·마감)는 새 정책과 다르다.
- **레거시 Expo**: `frontend/src/app/discover.tsx`, `people.tsx`,
  `direct-proposal.tsx`, `frontend/src/features/discovery/` 등 구 탐색/제안
  구현이 있으나 동결 참조이며, 구 스키마(`infrastructure/supabase/`)의
  discovery 계열 마이그레이션도 새 서버의 근거가 아니다.

### 4.2 충돌하는 계약 — 자동 라운드/START/6h/ASSIGN vs 탐색·상호 수락

| 구 계약 | 새 정책과의 충돌 |
|---|---|
| START: 양측 조건/예치 승인+자격 검사 후 entry 생성, 잔액 부족 시 `balance_wait`(Q12, R4 §3.3) | 탐색 진입 행위가 없고, 방지금은 현금이라 잔액 대기 개념이 성립하지 않는다. 자격 검사의 시점 자체를 재배치해야 한다(영역 1) |
| 라운드: 전역 배치, admitting/voting/sealed 단계, 후보 일괄 게시 | 스크롤 탐색은 상시·개별 조회다. 배치 마감·봉인 개념이 없고, 대신 노출 신선도·정렬·페이지네이션이 계약이 된다 |
| 후보 ≤3 제시 | 탐색은 다수 열람이 전제다. 상한이 있다면 노출 상한·신청 상한으로 번역해야 하며 PD-04a는 폐기/재작성 대상이다 |
| 6시간 묵시 동의(Q11, PD-Q11-1~5): 1인 yes+무반대=팀 찬성, inbox commit 기산 | "사전 친밀감 강제 없음, 명시적 탐색·수락"과 정면충돌한다. 침묵을 찬성으로 세는 전이, 기산점, 재찬성 연장 규칙 전부 폐기 후보이며 승인 기록의 대체를 명시해야 한다 |
| 개인 투표 공개 범위(PD-Q11-4: 팀 내부 공개, 상대는 팀 단위만) | 신청·수락 주체가 개인인지 팀인지 미결정이라 공개 범위도 재정의 대상이다. 다만 "상대에게 개인 의사 표시를 노출하지 않는다"는 원칙 자체는 승계 검토 가치가 있다 |
| ASSIGN: 양팀 찬성 간선 중 시스템이 배정, 시간대 자동 확정(PD-Q13-1) | 상호 수락이 곧 확정이라면 배정 단계가 없다. 시간대는 약속에 이미 있으므로 교집합 자동 확정도 불필요하다. 남는 것은 동시 수락 경합의 직렬화(영역 5)뿐이다 |
| 후보 사진 인가: 게시된 후보 관계에서만 발급(INV-10) | 탐색 열람자 전체가 인가 대상이 된다. 인가 근거가 "후보 게시"에서 "탐색 풀 멤버십+공개 설정"으로 바뀐다(영역 1) |
| 재탐색 비용·라운드 재진입(PD-04b, F-33) | 라운드가 없으므로 탐색 지속 기간·재노출 규칙으로 번역해야 한다 |

### 4.3 재사용 범위

- 유지: 차단·공유 구성원 제외 **원칙**과 판정 재료, 단계별 투영·사진 인가
  패턴, inbox 통지(신청 도착·수락·철회), receipt/journal 멱등성,
  "팀 찬성 ≠ 확정"처럼 단계를 구분하던 사고방식(신청 ≠ 수락 ≠ 예약 확정).
- 수정: 제외 판정의 적용 지점(게시 시 1회 → 조회·신청·수락 각 시점 재검사),
  사진 인가 근거의 종류.
- 폐기 후보: Round/RoundEntry/CandidatePair/Ballot 상태 기계, 6시간 묵시
  동의 전이, seal, ASSIGN, `balance_wait`, 후보 상한 ≤3, R4 §2·§3.3·§3.4의
  해당 부분과 B4 MATCH 계열 계약. R4 handoff 전체가 아니라 이 부분들이
  대체 대상이며, lock order·멱등성·cascade 논의는 영역 5에서 승계한다.

### 4.4 신규 구현 범위

- **추천·탐색 조회**: 날짜·지역·시간대 유사도 정렬, 커서 페이지네이션
  (현행 inbox에도 cursor가 없어 신규 패턴), 노출 중복·이미 본 팀 처리,
  약속 만료·공개 중단의 즉시 반영, 정렬 결정성(같은 입력에 같은 순서 —
  페이지 경계 누락/중복 방지). 추천 품질 지표·노출 로그는 개인정보 보존
  정책(B9)과 함께 설계한다.
- **제외 규칙의 조회 경로 집행** (핵심):
  - 공유 구성원: 내 팀 구성원 중 한 명이라도 상대 팀에 속하면 제외.
    한 사용자가 최대 4팀에 속하므로 "내 모든 팀" 기준인지 "탐색 중인 약속의
    팀" 기준인지 결정이 필요하고, 후자라도 상대 팀 구성원이 내 다른 팀의
    팀원인 경우의 노출(아는 사람에게 약속이 보임)을 정책으로 정해야 한다.
  - 차단: 양방향 차단 쌍은 탐색·신청·사진·질문 전 경로에서 제외하고,
    차단 사실 자체는 상대에게 확인해 주지 않는다(균일 응답). 지인 차단
    SAFETY-04가 미구현이므로, 아는 사람 제외를 약속하려면 해시 동기화부터
    신설해야 한다 — MVP 포함 여부가 결정 사항이다.
  - 자격·공개 설정: PASS/얼굴 게이트, 사진 공개 OFF, 제한 계정, 약속 공개
    승인 상태가 조회 필터와 신청/수락 재검사에 모두 걸려야 한다. 조회 후
    차단·공개 중단이 일어난 경우 신청 시점 재검사가 최종 방어선이다.
  - 개인정보 추론: 약속 시간대+지역+활동+사진의 조합은 개인 일정 추론
    재료다. "일부만 공유" 원칙을 필드 단위로 고정하고, 탐색 풀 범위
    (지역·날짜 근접 팀만인지 전체인지)가 곧 공개 범위가 됨을 명시한다.
- **신청·상호 수락 상태 기계**(규칙 미결정, 구조만 제시): 신청 주체(개인/
  팀), 팀 내부 동의 방식(한 명 신청+상대 구성원 확인 등), 철회, 동시 신청
  상한, 상대의 수락이 예약 확정인지 방지금 결제 완료가 확정인지(영역 5),
  수락 후 다른 신청들의 자동 종료/유지. 각 전이는 receipt+journal slot이
  필요하고, 상대에게 보이는 상태 투영(개인 의사 비노출 원칙 포함)을
  B4 계약으로 고정해야 한다.
- **질문 N과의 접점**: 질문 대상 단위·시점·공개가 미결정이므로, 탐색 투영에
  질문 가능 여부만 자리로 확보하고 본체 설계는 결정 후로 미룬다. 질문이
  사전 친밀감 강제로 변하지 않도록 상한·거부권이 계약에 들어가야 한다.
- **SwiftUI**: 스크롤 탐색 화면, 신청/수락 흐름, 상태 투영. 기존
  `CandidateViews.swift`의 카드·사진 표현은 디자인 자산으로 검토하되
  라운드/마감/투표 전제는 제거한다(OD-17 절차).

### 4.5 선행 결정 (OD/TD)

- OD: 수락·철회·동시 신청·예약 확정 규칙(전부 미결정으로 주어짐), 신청
  주체와 팀 내부 동의, 탐색 풀 범위, 공유 구성원 제외의 기준 팀, 지인 차단
  MVP 포함 여부, 성비/선호의 추천 반영 여부, 질문 N 세부.
- TD: 정렬·커서 방식, 노출 로그 보존, 제외 필터의 인덱스 설계(차단 쌍·
  구성원 쌍 조인을 조회마다 수행하는 비용), 신청 상태 기계의 dedupe 키
  (같은 약속 쌍의 중복 신청 방지).

### 4.6 검증 항목

- 차단·공유 구성원·공개 OFF·만료 약속이 탐색·사진·신청 전 경로에서
  제외되고, 조회 후 상태 변경이 신청/수락 재검사에서 잡힘.
- 페이지네이션 경계에서 중복·누락 없음, 정렬 결정성, 약속 공개 중단의
  즉시 반영.
- 동시 신청·수락·철회 경합에서 상태 기계 불법 전이 0건, 멱등 재생이
  부수효과(통지·예약)를 중복시키지 않음.
- 차단 사실·상대 상한 도달 등 상대 상태가 오류·빈 결과 형태로 새지 않음.

---

## 5. 일정 예약 및 동시성

### 5.1 기존 자산

- **구현됨**: 예약·Group·Appointment 서버 코드는 없다. 재사용 부품은 정렬
  guard 잠금(`formation_lock_guards`), receipt, outbox claim/lease/fence
  (`outbox_claim`의 `FOR UPDATE SKIP LOCKED` 패턴, `.005`), inbox 투영,
  journal이다. 팀 생성의 양쪽 상한 원자 검사(`team_choose_teammate`)가
  "관계자 전원 guard → 도메인 행 → receipt" 순서의 실구현 예다.
- **설계만(B2/R4)**: 통합 lock order(R4 §3.2), ASSIGN 한 commit에 Assignment+
  예약 4건+Group+Appointment+Hold 승계+outbox, 전체 시간대 `[start,end)`
  예약·인접 허용·버퍼 없음(PD-Q13-3), 사용자별 `tstzrange` exclusion 제약
  제안(`btree_gist` 가용성 미확인, B2 선택 근거), 경합 표 C09(중복 배정)·
  C10(일정 충돌)·C17(안전 변경), worker lease·poison 처리 논의(R4 §3.6),
  3층 멱등성(journal/receipt/canonical operation, R4 §3.7).
- **현금 결제 자산**: foundation에 결제 코드는 없다. 레거시
  `infrastructure/supabase/functions/pilot-payments/`(PortOne)는 동결 참조이며
  새 방지금의 근거가 아니다. R3 크레딧 원장 설계는 가상 크레딧 전제라
  현금 결제·환불·정산으로 그대로 옮길 수 없고, 원장 불변식(중복 차감 방지,
  음수 방지, 정산 1회)의 사고방식만 승계 후보다.

### 5.2 충돌하는 계약

- **예약 확정 시점**: R4는 ASSIGN commit이 곧 예약 확정이고 Hold 승계까지
  같은 트랜잭션이었다. 현금 방지금은 외부 PG를 거치므로 같은 원자성을
  만들 수 없다. 수락=예약 확정+결제 의무 발생인지, 결제 완료=확정인지,
  결제 대기 중 슬롯을 점유하는지(점유하면 만료·악용 방지, 안 하면 결제
  완료 경합 패자 처리)가 방지금 정책(미결정)과 한 몸이다.
- **시간대 확정 방식**: PD-Q13-1(교집합에서 결정적 자동 확정)은 약속
  시간대가 이미 있는 새 모델에서 불필요하다. 대신 두 약속의 시간대가
  어긋날 때(부분 겹침) 만남 시각을 어떻게 정하는지가 새 문제다 — 겹치는
  구간이 곧 예약 구간인지, 한쪽 약속 시각으로 고정인지 결정이 필요하다.
- **일정 중복의 범위**: 구 계약은 "사용자 단위 약속 시간 중복 금지"를
  ASSIGN 예약에서만 강제하고 그 전 단계 병행은 허용했다(R4 §2.4). 탐색·
  신청 단계 병행 허용 범위가 미결정이므로, 중복 검사를 신청 시점에도
  걸지(조기 거부 vs 확정 시점 거부) 정해야 한다. 조기 검사는 상대 일정
  추론 통로가 될 수 있어 오류 투영을 균일화해야 한다.
- **취소·해체·차단과 예약**: Q-D(취소 정산)는 R5/R6 연기로 writer가
  비활성 설계였다. 새 정책에서는 취소·환불이 핵심 흐름이라 연기할 수 없고,
  해체/차단 시 확정 예약의 존속(Q3 원칙 승계 여부)과 방지금 의무가
  예약 상태 기계에 처음부터 들어가야 한다.

### 5.3 재사용 가능성 — lock order 승계안 (후보)

B2/R4 통합 순서를 새 개체명으로 번역하면 골격은 그대로 쓸 수 있다:

```text
session
→ advisory(개체별 단일 canonical 키: 약속/신청 쌍 기준)
→ 정렬 guard UPDATE(관계자 전원: 확정 전이는 4인, 신청/철회는 자기 팀 2인+상대 약속 행)
→ Team(team_id 정렬) → 약속(Plan) → 신청/수락 행
→ Group → Appointment → 예약(사용자별 구간)
→ 결제 의도/정산 행(외부 호출은 잠금 밖, 상태 전이만 잠금 안)
→ operation/receipt → outbox enqueue
```

- 유지되는 원칙: 한 상태 변경 = write RPC 한 트랜잭션, READ COMMITTED,
  잠금 후 최신 상태 재조회, DB clock 판정, lock upgrade 금지, 외부 호출
  잠금 밖, inbox 투영은 worker, canonical operation으로 업무 효과 1회.
- 달라지는 점: Round 공유/배타 잠금이 사라지고 약속 행 잠금이 그 자리를
  대신한다. 투표 resolution 잠금은 신청/수락 행 잠금으로 번역된다.
  크레딧 계정/Hold 단계는 결제 의도·정산 행으로 교체되며, PG 웹훅은
  별도 트랜잭션에서 같은 순서를 따라야 한다(웹훅 중복·순서 역전·늦은
  도착을 canonical operation으로 흡수).
- 예약 구간 방어선: guard UPDATE 전수 writer 봉인이 성립하면 구간 재검사만
  으로도 가능하고, exclusion 제약(`btree_gist`)은 방어선으로 병행 검토한다.
  가용성은 여전히 미확인이라 TD로 남긴다. writer 전수 목록(수락 확정,
  취소, 만료 worker, 해체/차단 cascade, 약속 수정, 결제 웹훅)이 설계
  산출물이어야 한다는 R4 §3.2 요구는 그대로 유효하다.
- 결제 대기 점유를 도입하면 만료 worker와 결제 완료 웹훅의 경합이 새
  선형화 지점이 된다. R4 `balance_wait`의 "요청 결과 기록과 도메인 상태
  분리" 논의(§3.7)는 결제 대기 결과 재생에도 같은 구조로 적용할 수 있다.

### 5.4 신규 구현 범위

- 예약 엔티티와 상태 기계: 확정 구간, 참여자 4인, 약속 쌍 참조, 취소·
  만료·노쇼 판정 연결(판정 규칙 미결정), Group/채팅 개설 트리거(채팅
  개시 시점 미결정과 연결).
- 확정 트랜잭션: 4인 guard, 약속 쌍 상태 CAS, 사용자별 구간 중복 검사·삽입,
  나머지 신청들의 처분(정책에 따라), outbox 통지, receipt — 한 commit.
  패자는 상대 일정 상세를 받지 않는 균일 오류.
- 결제 연동 경계: 결제 의도 생성, PG 호출(잠금 밖), 웹훅 수신·검증·멱등
  적용, 환불·분배 정산 job. 금액 10,000원의 단위·시점·환불 규칙은
  미결정이므로 상태 자리만 설계하고 활성화는 결정 후로 미룬다.
- 만료·정리 worker: 신청 마감, 결제 대기 만료, 약속 시각 경과 처리.
  claim/lease/fence는 기존 outbox 패턴 재사용.

### 5.5 선행 결정 (OD/TD)

- OD: 방지금 단위·결제 시점·환불·취소·부분 참석·노쇼 판정·피해 팀 분배
  (전부 미결정), 예약 확정 정의(수락 vs 결제 완료), 시간대 어긋남 처리,
  신청 단계 일정 중복 조기 검사 여부, 해체/차단 시 예약 존속.
- TD: `btree_gist` 가용성, advisory canonical 키 설계, 웹훅 멱등 키와
  canonical operation 명명, 결제 대기 점유 시 만료 수치(정책 수치와 분리해
  기술 상한으로 둘 수 있는지).

### 5.6 검증 항목

- 동시 수락 경합(같은 약속에 두 팀, 같은 사용자의 겹치는 두 약속)에서
  확정 1건만 성립하고 패자 전량 롤백, 인접 구간 허용, 타인 일정 비노출.
- 수락 vs 철회/만료/해체/차단 경합의 양방향 선형화, 확정 후 cascade가
  정산 의무를 지우지 않음.
- 결제 웹훅 중복·역순·만료 후 도착에서 이중 확정·이중 환불 0건,
  journal unknown outcome 재시도가 새 결제를 만들지 않음.
- writer 전수 목록의 각 경로가 guard 순서를 따르는지 정적 점검, FK/trigger
  숨은 잠금 확인(R4 §3.2 승계).

---

## 6. 재사용 매트릭스 (영역 1–5)

판정: **유지**(그대로 사용) / **수정**(자산 위에 변경) / **대체**(새 모델로
교체, 기존은 폐기) / **폐기후보**(새 정책과 양립 불가, 명시적 폐기 결정 필요).

| 영역 | 자산 | 판정 | 근거 |
|---|---|---|---|
| 1 | 계정·세션·capability 분리 (`.001`/`.002`/`.004`) | 유지 | 가입/PASS/얼굴/자격 분리 원칙은 새 정책에서도 유효. 게이트 시점만 재배치 |
| 1 | 동의 버전·이력 (`policy_consent_*`) | 수정 | 탐색 공개를 포괄하는지 문구 재검토 후 재동의 게이트 판단 필요 |
| 1 | 프로필·관심사 (`profile`, `user_interest`, `.003`) | 수정 | 취향 메타데이터 확장 시 스키마·공개 범위 추가 |
| 1 | 단일 active 사진 (`media_asset` 부분 유니크) | 대체(조건부) | 다중 사진 탐색이 확정될 경우. 단일 유지 시 수정으로 강등 |
| 1 | 사진 비공개 버킷+Edge 재인가, 인증 원본 분리 | 유지 | 공개 범위가 넓어질수록 필요한 패턴 |
| 1 | `formation_photo_access` 관계 인가 (`.007`) | 수정 | 탐색 관계 인가 추가 또는 별도 RPC |
| 1 | `candidate_photo_disclosure` 기본 ON·OFF 시 시작 불가 (R1 Q3-A) | 수정 | 탐색형에서 OFF의 효과 재정의 필요 |
| 1 | 단계별 투영 `formation_profile_summary` (`.011`) | 수정 | 탐색 단계 추가, 검증 나이/성별만 공개 원칙 유지 |
| 1 | PASS/얼굴 writer 부재, 공급자 미검증 | 유지(상태) | 새 정책과 무관하게 R8 잔여. 게이트 시점 결정이 선행 |
| 2 | 초대 토큰·전달 의도·rate limit (`.005`–`.007`) | 유지 | 친구 초대 흐름 자체는 새 정책의 출발점과 정합 |
| 2 | 선택 대기 상태 기계, 7일+7일 수명 (R2 Q1-A) | 유지(수치 재검토 가능) | 팀 지속 전제에서는 유효. 일회성 팀으로 정하면 수치 재검토 |
| 2 | 팀·활성 쌍 유일성·팀 프로필 (`.009`–`.011`) | 유지 | Team/Plan 분리 후보의 Team 쪽 실체 |
| 2 | 최대 4팀 상한·생성 시점 양쪽 원자 검사 | 수정 | 상한의 의미(친구 쌍/약속/병행) 결정에 따라 검사 위치 이동 |
| 2 | 탈퇴·차단 해체 writer, 신고 (`.013`–`.015`) | 수정 | 약속·신청·예약 fence로 cascade 확장 |
| 2 | TEAM-13 기존 친구 팀 구성 (미구현) | 대체(신설) | 팀 재사용 경로로 사실상 필수화. 구 Friendship 전제는 폐기 |
| 2 | SAFE-R2D-08 잔여 | 유지(상태) | 실SMS 활성화 차단 P1, 새 정책과 무관하게 해소 필요 |
| 3 | 일정·활동·지역 정규화/검증 함수 (`.011`) | 유지 | Plan 필드 검증으로 이식 가능, 테스트 포함 |
| 3 | 불변 버전+승인 행+CAS 패턴 | 수정 | 바인딩 대상을 약속 버전으로 교체 |
| 3 | `team_condition_state` 팀당 단일 행 모델 | 대체 | 약속 단위 N개 개체·수명·공개 상태를 담을 수 없음 |
| 3 | 가용성 집합 schedule 의미, `applied`/draft 분리 (R4 S5) | 폐기후보 | 이미 잡은 약속의 시간대 공유와 의미가 다름 |
| 3 | COND-01~03 계약 (B4) | 수정 | 약속 CRUD·공개 승인 계약으로 재작성 |
| 3 | COND-04/05/07 시작·라운드·예치 계약 | 폐기후보 | START·라운드·크레딧 예치가 새 흐름에 없음 |
| 4 | 차단·공유 구성원 제외 원칙과 판정 재료 | 유지 | 적용 지점만 조회·신청·수락으로 확대 |
| 4 | SAFETY-04 지인 차단 (미구현) | 수정(신설 판단) | 아는 사람 제외를 약속할 경우에만 신설. MVP 포함 여부 결정 필요 |
| 4 | Round/RoundEntry/CandidatePair/Ballot 상태 기계 (B1/B2/R4) | 폐기후보 | 상시 탐색·상호 수락과 양립 불가. 코드 없음, 문서 재작성 비용만 발생 |
| 4 | 6시간 묵시 동의·seal (Q11, PD-Q11-1~5) | 폐기후보 | 침묵=찬성은 명시적 수락 정책과 충돌. 승인 기록 대체 명시 필요 |
| 4 | 후보 상한 ≤3, PD-04a 목적함수 | 폐기후보 | 노출·신청 상한으로 번역할 경우에만 일부 승계 |
| 4 | 개인 의사 비노출 원칙 (PD-Q11-4의 상대 투영) | 수정 | 신청/수락 투영 규칙으로 재정의해 승계 검토 |
| 4 | `CandidateViews`/`MeetService` 데모 흐름 | 수정 | 카드·사진 표현은 디자인 자산, 라운드/투표/마감 전제 제거 (OD-17) |
| 4 | 레거시 Expo discover/people/direct-proposal | 폐기후보 | 동결 참조. 새 설계 근거로 사용하지 않음 |
| 5 | 정렬 guard·receipt·outbox·inbox·journal 기반 | 유지 | 전 영역 공통 기반, 새 전이에도 그대로 적용 |
| 5 | B2/R4 통합 lock order 골격 (R4 §3.2) | 수정 | Round 단계를 약속/신청 행으로 번역, 결제 단계 교체 |
| 5 | `[start,end)` 예약·인접 허용 (PD-Q13-3) | 유지 | 구간 예약 의미 자체는 새 모델에서도 유효 |
| 5 | 시간대 교집합 자동 확정 (PD-Q13-1) | 폐기후보 | 약속 시간대가 사전 존재. 어긋남 처리 규칙으로 대체 |
| 5 | ASSIGN 원자 commit 설계 (R4 §3.4) | 수정 | 상호 수락 확정 트랜잭션으로 번역, Hold 승계는 결제 의도로 교체 |
| 5 | `balance_wait` 상태·재시작 규칙 (Q-B 계열) | 폐기후보 | 현금 결제에는 잔액 대기가 없음. 요청 결과/도메인 상태 분리 구조만 결제 대기에 승계 검토 |
| 5 | R3 크레딧 원장·Hold 설계 | 폐기후보 | 가상 크레딧 전제. 중복 방지·정산 1회 불변식의 사고방식만 승계 |
| 5 | exclusion 제약 제안 (`btree_gist`) | 수정 | 가용성 확인 후 방어선으로 채택 여부 결정 (TD) |
| 5 | 레거시 pilot-payments (PortOne) | 폐기후보 | 동결 참조. 방지금 결제 경계는 신규 설계 |

## 7. 문서 정합화 시 함께 처리할 것 (본 문서 범위 밖, 기록만)

- `AGENTS.md`와 D-08 계열의 "실현금 결제 제외·크레딧 원장 유지" 서술은
  현금 방지금 정책과 충돌하므로, 정책 확정 문서에서 대체 관계를 명시해야
  한다. 본 분석은 그 결정을 대신하지 않는다.
- R4 handoff의 PD-Q11-1~5·PD-Q13-1 승인 기록, R3 handoff의 Q-A/Q-B 승인
  기록은 새 정책으로 대체되는 범위를 각 문서에 표시해야 하며, 표시 전까지
  구현 근거로 인용하지 않는다.
- B1 도메인 지도(Condition/Matching/Credit 도메인), B2 상태표·경합 표,
  B4 COND/MATCH/CREDIT 계약군은 Plan·탐색·신청·예약·결제 도메인으로
  재작성 대상이다. B4는 FREEZE_PENDING 상태라 동결 전 재작성이 가능하다.
