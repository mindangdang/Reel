# Phase 2B B4(2B-03) 워크스트림 B — TO-BE API 계약 설계 근거

> **Q11~Q13 Delta (기준선 #75):** 이전 통합/제안의 충돌 항목은 역사 기록이며 현재 목표 계약은 [공동 경계](../state-concurrency/transaction-boundaries.md) 및 [RTD](../api-contracts/remaining-technical-decisions.md) 우선. 정책 미결정·실행 NOT_RUN·공식 Gate 유지.

- 기준선: main `83f239e` (PR #73 B5 병합; PR #72 B2, PR #71 B4 초안, PR #70 B9 privacy PARTIAL/REVIEW + B3 security DRAFT, Q1~Q10 반영). B2/B5 통합 내역은 [integration-patch-register.md](integration-patch-register.md), 잔여 기술 결정은 [remaining-technical-decisions.md](remaining-technical-decisions.md). 집계 재계산 확인: Feature 63(REQUIRED 44/UNDECIDED 9/RETIRED 10), Contract 71(변경 35/무변경 6/폐기·보류 8/신규 22, 유지 63) — `phase2b/domain-model/traceability.json` meta 및 01/03 정본과 일치.
- 기계 판독 정본은 같은 디렉터리의 `api-catalog.json`이다. 이 문서는 도메인별 설계 근거와 흐름만 설명하고 카탈로그를 중복 나열하지 않는다. API별 전 필드(호출 주체, transport/endpoint 후보, 요청/응답 스키마, 인증, 관계 인가, 선행/후행 상태, 부작용, 오류 코드, 멱등성, Feature/Contract/Rule/INV/OD 참조, 구현 Task, 확정 수준, 기존 API 관계)는 JSON에 있다.
- 상태: **INTEGRATED / CODEX_REVIEW_PENDING**. B2(상태·동시성)·B5(원장, PARTIAL) 병합 설계의 합의된 기술 결정을 통합했고, PR #70 B9/B3 제안 정책은 확정 계약으로 승격하지 않았다. 타 패키지 설계가 차단이면 `PENDING_DEPENDENCY`, Owner 정책이 스키마·전이를 좌우하면 `PENDING_DECISION`, B2/B5 통합 후 Codex 최종 검증만 남으면 `PROPOSED`로 표시했다. 공식 B4 COMPLETE가 아니다. endpoint/RPC 명칭은 전부 후보이며, 확정 수준 `CONFIRMED`도 정책·계약 의미의 확정일 뿐 명칭 확정이 아니다.
- 오류 코드는 `error-catalog.md`가 정본이다. 동의어 7종 41건을 정본 명칭으로 정규화했고 도메인 특화 43종은 확장 코드 표(PROPOSED/DEP-B4-01)에 등록했다. 사용 코드 전 목록(73종, 독립 검토 P1 반영 후)은 JSON `error_codes_used`에 있으며 전건이 오류 카탈로그에 존재함을 기계 검증했다(§6).

## 1. 횡단 설계 원칙 (03 확정 아키텍처 우선)

- **인증**: Supabase JWT Bearer + 서버 인가(D-11), App Attest 제외. 등급은 `anon → authenticated(가입 확정 전) → user(가입 확정) → user+eligible(가입확정+PASS+얼굴+제한없음)`이며, 가입·PASS·얼굴·자격 네 상태를 합성하지 않는다(INV-06). 게이트 판정의 단일 출처는 capability 조회(IDN-08, C-50)이고, 로그인·OTP·가입 확정 응답도 같은 capability를 반환해 웹·앱·재개 시점 판정이 갈라지지 않게 한다.
- **transport 선택 근거**: 비즈니스 규칙·트랜잭션·권한의 정본은 PostgreSQL이므로 상태 전이 API는 RPC 후보가 기본이다(클라이언트 테이블 직접 조회 금지, 03 §2). 공급자 비밀·서버 전용 작업(PASS, 사진, AI, APNs 발송)은 Edge Function, 인증 자체는 Supabase Auth, 실시간은 invalidation 전용 구독으로 두고 정본 조회는 RPC로 재조회한다. 크레딧 차감·획득·알림 생성처럼 클라이언트가 직접 호출하면 안 되는 전이는 `internal_event`로 분리했다(CREDIT-02/03/05/06, OPS-08). 직접 테이블 접근·anon 표면 확대는 채택하지 않았고, anon API는 초대 미리보기(TEAM-03)와 웹 체험/핸드오프(IDN-26)로 최소화했다.
- **ID 스코핑**: 팀·라운드·그룹·초대 배치는 불투명 UUID로만 운반한다. 복수 팀 동시 매칭(Q1) 때문에 팀 컨텍스트가 필요한 조회·알림은 `team_id`/`round_id`/`group_id`를 명시 인자로 받는다. 전화번호·초대 토큰·좌표는 알림 페이로드와 URL에 넣지 않는다.
- **멱등성**: 부작용 API는 클라이언트 멱등 키 또는 도메인 dedupe 키를 요구한다(03 §4.1의 C-07/C-12/C-14/C-20/C-23/C-30/C-55/C-57 목록을 각 API에 반영하고, 채팅 전송·호감·신고 등에도 확장 제안). 서버는 (계정, 액션, 키)로 결과 스냅샷을 보존하는 전제이며, 원장 dedupe의 구체 설계는 B5 의존이다.
- **오류**: envelope는 `{code, message, details?}`, 클라이언트는 `code`로만 분기한다. 자격 부족은 부족 항목을 구분하는 코드로 반환한다(예: `PASS_REQUIRED` vs `FACE_VERIFICATION_REQUIRED` vs `TEAMMATE_NOT_ELIGIBLE`). 정책이 미결정인 자리는 임의 전이를 만들지 않고 `POLICY_NOT_DECIDED` 제안 코드로 거부하는 계약 자리만 확보했다(APPT-06, AFFIN-04, PRIV-04, OPS-12 등).
- **기존 API 관계**: 2A 인벤토리(584행)의 디스패처 action 행은 세그먼트 과대근사이므로 필드 단위 근거로 승격하지 않았다. 관계 분류(KEEP/MODIFY/REPLACE/RETIRE/NEW)는 03 Contract Matrix의 판정과 목표 의미 기준으로 매겼고, 폐기 표면은 부재를 검증할 수 있도록 RETIRE 자리로 명시했다(IDN-28, TEAM-14, COND-06, CREDIT-07, OPS-13).

## 2. Owner Decision 반영 대조 (누락 점검용)

세부 정책은 정본(01 §5, decision-register §6 Q1~Q10)이 우선하며 아래는 API 착지점 대조일 뿐 정책 요약으로 정본을 대체하지 않는다.

| 확정 정책 | 착지 API |
|---|---|
| 활성 Team 최대 4(실제 생성 팀만 산입, 양쪽 원자 검사) | TEAM-07(검사 단일 지점), TEAM-01/02/04(사전 안내 검사), TEAM-09 |
| 동일 구성원 중복 Team 금지, 해체 후 재구성 가능 | TEAM-07, TEAM-12, TEAM-13 |
| 명시적 초대 수락(링크 열람·가입 자동 수락 금지) | TEAM-03, TEAM-04, IDN-05, IDN-26 |
| PASS 이전 Formation 허용(가입·프로필·초대·수락·팀 생성·조건 작성/승인) | IDN-07, TEAM-01/02/04/07, COND-01/03 (전부 `user` 등급) |
| 매칭 전 양쪽 PASS+얼굴 확인 | COND-04(진입 시점 검사), IDN-08/09/12 |
| 복수 Team 동시 매칭, 사용자/팀 제한 구분 | COND-04, MATCH-01/02, TEAM-09, IDN-22 |
| 동일 사용자 약속 시간 중복 방지 | APPT-01/02 (`SCHEDULE_CONFLICT`; 판정 범위는 PD-05, 직렬화는 B2 설계 통합) |
| 동일 사용자 포함 두 팀 간 매칭 금지(공유 구성원·차단·지인 차단 제외) | MATCH-02, SAFETY-02/04 |
| Team 자동 만료 없음, 한쪽 탈퇴 시 해체+Group/약속/예치 생명주기 분리 | TEAM-12, GROUP-01/07, OPS-09(만료 워커 대상에서 Team 제외) |
| 조건 작성자 자동 승인+상대 명시 승인+동일 버전+명시적 매칭 시작+진행 라운드 버전 불변 | COND-01/02/03/04 |
| 인가 후보에게만 실제 프로필 사진, 인증/얼굴 원본 비공개·저장소 분리 | MATCH-03, IDN-12/13/17/19, OPS-02 |
| 연락처 회원검색 폐기, 전화번호 직접 초대·지인 차단 유지 | TEAM-14(폐기 자리), TEAM-02, SAFETY-04 |
| 지역 단위 매칭만, 정확 GPS 매칭 입력·점수화 금지·원본 비영구 보존 | COND-01(좌표 필드 없음), IDN-21, APPT-04(체크인 검증 전용) |
| Group 생성 후 72시간 약속 성립 기한+최신 버전 4인 동의+예치 완료, 미성립 시 종료 | MATCH-05, GROUP-07, APPT-01/02/03, CREDIT-02, OPS-09 |
| 참석 반환/노쇼 몰수 | APPT-04/05, CREDIT-03 |
| 만남 확인 후 Group 자동 만료·연장 투표 없음, 탈퇴 가능 | GROUP-01/06/07 |
| 호감은 만남 확인 후, 상호 시에만 Friendship, 그룹 종료 후 유지 | AFFIN-01/02/03 |
| Group 종료 후 채팅·Moment 접근 차단, 보존 후 삭제(차단≠물리 삭제) | GROUP-02/03/04/05, OPS-09/10 |
| 계정 삭제 식별정보 삭제 기본, 필수 보존 분리 | PRIV-01/02, OPS-10/11 |
| 기존 친구와 새 팀 구성 가능, Friendship/Team 독립 | TEAM-13, AFFIN-03 |
| 크레딧 유지·실현금 결제 제외, PortOne은 PASS 전용 | CREDIT-01/07, IDN-09/10, OPS-11 |

미결정으로 남긴 것(임의 확정 금지): 사전 취소·부분 참석·재약속·이의·예외와 수치(APPT-06, CREDIT-04, OPS-06), AI 사진 후보 공개(IDN-18, MATCH-03 기본 미발급), 보존 기간·필수 보존 범위와 탈퇴 취소·유예(GROUP-02~05, PRIV-01/04, OPS-10), 얼굴 확인 시점·순서·유효기간과 PASS 중복·전화번호 불일치·미성년 세부 상태(IDN-10/12/14/15), 나이 저장 형태·성별 값 집합/수정 가능 여부·공개 범위와 관심사 최대 선택 수(IDN-16/20), 미선택자 처리와 기존 친구 팀 UX(TEAM-05/08/13), 일정 충돌 판정 세부(APPT-01/02), 웹 투표·체험 범위·구현 기술(IDN-26), AI 공급자·구현 위치(IDN-18/25, OPS-13), 교통 존폐(APPT-07), 운영 지표 권한(OPS-01/12, OD-22).

## 3. 도메인별 설계 근거와 흐름

### 3.1 Auth/User/Profile/Consent (IDN-01~28)

진입 경로는 OAuth(IDN-01)와 전화 OTP(IDN-02/03) 두 가지로 수렴하고, 어느 경로든 응답은 세션+capability다. 가입 의도(IDN-05)와 정책 동의(IDN-06)를 가입 확정(IDN-07)의 선행 상태로 분리해, 확정≠PASS≠얼굴≠자격≠팀 형성이 타입으로 드러나게 했다. PASS(IDN-09/10/11)와 얼굴 확인(IDN-12/13)은 매칭 게이트의 두 축으로 분리했고, 계정 연결(IDN-14)과 번호 변경·재바인딩(IDN-15)은 등급 우회 경로가 되지 않도록 충돌 시 병합 금지·심사 이관으로 설계했다. 프로필(IDN-16)은 웹 퍼널 부분 저장을 허용하되 공개 범위(IDN-19)와 사진(IDN-17)을 별도 계약으로 분리했고, 실제 프로필 사진과 인증 원본의 저장소·접근 분리를 전제로 했다. R1 Q1-A~Q6-B(2026-12-21) 확정 입력: 가입 확정(IDN-07) 집합은 필수 동의·닉네임·지역·소개·관심사 ≥3·일반 사진 ≥1장, 공개 범위 동의는 IDN-06의 독립 필수 항목, 후보 사진 공개 설정 기본값 ON·OFF 시 매칭 시작 불가(IDN-19/COND-04), 닉네임 1~24자·중복 허용·소개 5~100자·관심사 iOS 178개·≥3(IDN-16/20), 나이·성별 서버 모델 포함·클라이언트 입력과 검증 정보 구분·기타 선택정보 연기(IDN-16), 제한·미성년·삭제대기 안내·거부·안전한 탈퇴 요청 경로(IDN-24/PRIV-01/02). B4 상태는 승격하지 않는다. AI 사진(IDN-18)·AI 추천(IDN-25)은 기능 확정, 공급자·위치 미결정이라 transport를 후보로만 표기했다. 홈(IDN-22)은 전역 행동+팀별 상태 배열, 웹 표면(IDN-26)은 체험 실데이터 비노출과 1회성 핸드오프, 딥링크(IDN-27)는 ID 운반+서버 재조회로 설계했다. Kakao·이메일 OTP·생일 폴백은 RETIRE 자리(IDN-28)로 부재를 명시했다.

### 3.2 Invitation/Team/Membership (TEAM-01~14)

Formation 흐름은 초대 발송(TEAM-01/02) → 미리보기(TEAM-03, anon) → 명시 수락(TEAM-04) → 선택 대기(TEAM-06/08) → 선택·팀 확정(TEAM-07)이다. 상한 검사는 확정 지점 한 곳의 양쪽 원자 검사로 단일화하고 발송·수락 검사는 점유 없는 사전 안내로 구분했다(경합 직렬화는 B2 설계 통합, Codex 검증 대기). 동일 배치 순차 선택으로 복수 팀을 만들 수 있게 배치 관리(TEAM-05)와 수락자 목록을 배치 스코프로 분리했다. 팀 목록·상세·팀 프로필(TEAM-09/10/11)은 `team_id` 스코프이며, 탈퇴·해체(TEAM-12)는 성립 Group/약속/예치를 무효화하지 않는 전제로 응답에 보존 대상을 포함시켰다. 기존 친구 팀 구성(TEAM-13)은 Friendship과 독립된 경로로 자리만 확정하고 UX는 미결정으로 남겼다. 연락처 회원 검색은 RETIRE 자리(TEAM-14)다.

### 3.3 Team Condition/Approval (COND-01~06)

조건은 일정·활동·지역만 담는 버전 단위 초안(COND-01)이며 개인 조건 필드와 정확 좌표 필드를 스키마에서 제외했다. 작성자 자동 승인, 상대 명시 승인(COND-03), 동일 버전 바인딩, 승인≠자동 시작, 명시적 시작 시점의 양쪽 자격 검사(COND-04), 라운드 적용 버전과 초안의 분리(COND-02)가 핵심 전이다. 라운드 중 수정은 다음 라운드 초안으로만 저장된다. 대기 추정은 라운드 일정 조회(COND-05)로 교체했고 개인 일정 계약은 RETIRE 자리(COND-06)로 흡수 폐기를 명시했다.

### 3.4 Matching/Candidate/Vote/Assignment (MATCH-01~07)

불투명 탐색을 폐기하고 라운드 상태(MATCH-01)·후보 제시(MATCH-02)·후보 사진 인가(MATCH-03)·구성원별 투표(MATCH-04)·상호 선택 결과(MATCH-05)·철회(MATCH-06)·재탐색(MATCH-07)으로 분해했다. 후보 제외 규칙(공유 구성원, 차단·지인 차단, 동일 쌍 재제시)은 서버 강제로 후보 조회 계약에 명시했고, 사진은 후보 관계 인가 발급으로 분리해 비후보·관계 종료 후 접근을 거부하게 했다(서명 URL 잔존 처리는 B3 의존). 투표 집계는 현행 코드 도출 규칙(양 구성원 제출 집합 교집합)을 따르되 상한·공개 범위 변경은 OD-01로 남겼다. 재탐색은 사전 고지 quote와 양측 동의, 각자 차감으로 설계하고 수치는 계약에 박지 않았다.

### 3.5 Group/Chat/Moment (GROUP-01~07)

그룹은 배정 확정으로만 개설되며 모든 접근이 `group_id` 스코프+구성원 관계 인가다. 채팅 조회/전송(GROUP-02/03)과 Moment(GROUP-04/05)는 Group 종료 후 접근 차단을 공통 전제로 하고, 실시간은 invalidation으로만 쓴다. 생명주기 조회(GROUP-07)는 72시간 기한·종료 사유·만남 확인을 투영하고, 탈퇴(GROUP-06)는 만남 후 유지 그룹에서도 가능하되 잔여 최소 인원·최종 종료는 미결정이라 자동 종료 전이를 확정하지 않았다. 보존 기간과 종료 후 투영 범위는 B9 의존이다.

### 3.6 Appointment/Attendance (APPT-01~07)

약속 제안은 버전 단위(APPT-01)이고 변경 시 기존 동의가 무효화된다. 성립은 최신 버전 4인 동의와 예치 완료의 결합(APPT-02+CREDIT-02)이며, 72시간은 성립 기한일 뿐 만남 일시와 분리된다(APPT-03). 동일 사용자 시간 중복은 성립 단계에서 `SCHEDULE_CONFLICT`로 거부하되 판정 범위는 PD-05 잔여, 동시 확정 직렬화는 B2/B5 설계로 통합했다. 체크인(APPT-04)은 정확 위치를 검증에만 쓰고 원본을 영구 보존하지 않으며 결과와 분리한다. 취소·재약속·이의(APPT-06)와 교통(APPT-07)은 정책/존폐 미결정 자리다.

### 3.7 Credit/Ledger/Escrow (CREDIT-01~07)

지갑 조회(CREDIT-01)는 읽기 전용이고 구매·충전 계약은 만들지 않았다. 예치·정산·재탐색 차감·획득은 클라이언트 직접 호출이 아닌 내부 전이(CREDIT-02/03/05/06)로 분리해 dedupe와 원장 단일 원천을 강제할 수 있게 했고, 금액 수치는 정책 참조로만 표기해 OD-04 수치와 원장 구조를 분리했다. 부분 예치 방지·원자성·잔액 도출은 B5 의존이다. 카드 보증금·실결제는 RETIRE 자리(CREDIT-07)다.

### 3.8 Affinity/Friendship (AFFIN-01~04)

호감(AFFIN-01)은 만남 확인 후에만 기록되고 상호 성립 시에만 Friendship(AFFIN-02)이 생성되며 Group/Team 생명주기와 독립이다. 관계 목록(AFFIN-03)은 Friendship·팀 상대·초대 연결을 구분해 반환한다. 해제(AFFIN-04)는 정책 미결정 자리로, disconnect와 팀 탈퇴를 혼동하지 않게 분리했다.

### 3.9 Safety/Block/Report (SAFETY-01~04)

신고·차단·지인 차단은 안전 관계의 원천으로 두고 전파 집행은 각 도메인 인가(후보 제외, 그룹 접근 등)가 입력으로 받는 구조다. 단일 신고의 단절 범위 등 정책 의도가 미확정이므로 전파를 임의로 확대하지 않는다는 경계(INV-24)를 계약에 명시했고, 전파 매트릭스 확정은 B3 의존으로 표시했다. 지인 차단 해시는 역조회 경로 없이 동기화만 허용한다.

### 3.10 Push/Notification (PUSH-01~04)

토큰 등록(PUSH-01)은 APNs 직접 계약으로 교체하고 proof 없는 anon 등록을 제거했다. 인박스(PUSH-02)는 종류별 `team_id`/`round_id`/`group_id` 컨텍스트 운반을 계약으로 승격했고, 읽음·목적지 검증(PUSH-03)과 팀별 음소거(PUSH-04)를 분리했다. 웹 푸시는 하지 않으며 웹 알림은 인박스 조회로만 제공한다. 종류별 필수 컨텍스트 표와 발송 재시도·소실 방지 재설계는 B6 의존이다.

### 3.11 Account Deletion/Privacy (PRIV-01~04)

삭제 요청(PRIV-01)은 유예 상태 전이와 연쇄 효과(토큰 폐기, Apple revoke, 팀 해체 연동, 성립 Group/예치 비무효화)를 함께 반환하게 설계했고, 상태 조회·취소(PRIV-02), 개인정보 설정 투영(PRIV-03), 데이터 요청 자리(PRIV-04)를 분리했다. 기간·필수 보존 범위·cascade는 B9/출시 전 검토 의존이며 이 초안이 확정하지 않는다.

### 3.12 Operator/Internal Worker (OPS-01~13)

운영자는 MFA(aal2) 세션(OPS-01)을 전제로 PASS·얼굴 검토(OPS-02), 라운드 운영(OPS-03), 모더레이션(OPS-04), 제한 심사(OPS-05), 예치 이의 심사(OPS-06)를 수행하며 전 조치에 감사 기록을 남긴다. 결제/마켓 운영면은 없다. 내부 워커는 APNs 발송(OPS-07), 알림 생성(OPS-08), 생명주기 만료(OPS-09), 보존 후 삭제(OPS-10)로 나누고 claim fence와 멱등성을 요구했다. 공급자 웹훅(OPS-11)은 서명 검증+event dedupe, 운영 지표(OPS-12)는 OD-22 미결정 자리, AI 해석(OPS-13)은 조건부 폐기 자리다. 운영 권한 모델 최종 확정은 B3 의존이다.

## 4. 착지 검증 요약

- REQUIRED Feature 44건 전건이 하나 이상의 API 착지점을 가지며, 클라이언트 렌더링·정적 표면이 본체인 F-05/F-18/F-49/F-59/F-61/F-63은 비API 구현 근거를 JSON `feature_landing_required44[].non_api_basis`에 함께 기록했다.
- 유지 Contract 63건 전건에 처리 방향과 착지 API를 JSON `contract_coverage_all71`에 기록했고, 폐기·보류 8건(C-06/C-18/C-35/C-45~C-49)도 방향을 명시했다. C-35/C-69는 조건부 유지/폐기·보류 경계가 정본 표기대로이며 채택 결정 전 확정하지 않았다.
- 참조 ID 실존 검증: Feature/Contract/INV/OD/Rule 참조를 traceability.json 및 정본 ID 범위와 대조했고, `api_id` 유일성과 JSON 파싱을 확인했다(검증 스크립트 결과는 최종 보고 참조).
- Rule 참조는 Feature∩Contract 동시 연결로 도출한 후보 연결이다. `domain_only`/`segment_overapprox` 연결을 확정 근거로 승격하지 않았으며, 규칙 단위 확정 대조는 각 슬라이스 설계에서 수행해야 한다.

## 5. 남은 의존·미결정 (통합 시 처리)

- B2 설계 통합 완료: 전이표·동시성 직렬화. 잔여는 PD 정책과 Codex 최종 검증이다.
- B3 의존: PR #70 B3 DRAFT(위협 T-01~T-18, 권한 매트릭스 초안, PSD-01~12) 증분 반영 완료. RLS·RPC 보안 경계 최종 확정(PSD-01), 서명 URL 수명·철회 방식(PSD-04), 안전 전파 의도(PSD-09), 운영 권한 모델(OD-22/PSD-05)은 최종 설계·Owner 결정 대기다.
- B5 의존: 원장 구조·dedupe·부분 예치 방지·잔액 도출, 크레딧 독립 폐쇄 입증(Gate 1 이관).
- B6 의존: APNs 큐·재시도·소실 방지, 알림 종류별 필수 컨텍스트 표. B7 의존: 웹 구현 기술·웹 투표·체험 범위.
- B9 의존: PR #70 B9 PARTIAL/REVIEW(disclosure-matrix 등) 증분 반영 완료. 보존 기간·필수 보존 범위(PSD-11)·삭제 cascade, AI 사진·사진 외 공개 범위(PSD-10), GPS 일시 보존·증빙(PSD-08)은 미결정으로 남겼다.
- OD 정책 결정 필요: 취소·부분 참석·이의·예외와 수치(OD-10/04), AI 사진 공개(OD-07), AI 공급자·위치(OD-11), 교통 존폐(OD-06/12), 미선택자·친구 팀 UX(OD-02), 얼굴/PASS 세부(OD-03), 매칭 정책 세부(OD-01).

## 6. PR #70 증분 반영 (기준선 main `57ca09b`)

PR #70 병합 산출물 `phase2b/privacy/`(8파일, B9 PARTIAL/REVIEW)와 `phase2b/security/`(5파일, B3 DRAFT)를 증분 반영했다. PARTIAL/DRAFT/제안 표기를 존중하고 제안 정책을 확정 계약으로 승격하지 않았으며, 수치 미결정 항목(rate-limit PSD-07, 보존 기간 PSD-11, 체크인 정확도 PSD-08)은 계약에 수치를 박지 않았다. JSON `meta.pr70_incremental_reflection`에 기계 판독 기록을 남겼다.

### 6.1 오류 코드 정규화

- 동의어 7종 41건 치환: `DUPLICATE_TEAM_PAIR`→`DUPLICATE_TEAM`(2), `NOT_CANDIDATE_RELATION`→`CANDIDATE_RELATION_REQUIRED`(1), `APPOINTMENT_DEADLINE_EXPIRED`→`APPOINTMENT_DEADLINE_EXCEEDED`(3), `NOT_FOUND`→`RESOURCE_NOT_FOUND`(24), `GROUP_ACCESS_REVOKED`→`ACCESS_REVOKED`(9), `PHOTO_ACCESS_DENIED`→`ACCESS_REVOKED`(1), `INVITE_NOT_FOUND`→`INVITE_INVALID`(1).
- 도메인 특화 코드 43종을 `error-catalog.md` §6 확장 코드 표에 HTTP·재시도·의미·PROPOSED/DEP-B4-01 표기로 등록했다.
- 멱등성 `REQUIRED` API 56건 전건에 `DUPLICATE_REQUEST`·`IDEMPOTENCY_KEY_CONFLICT` 참조를 추가했고(112건), 조건 승인·매칭 시작 관련 API(COND-03, COND-04, APPT-02, MATCH-07, CREDIT-05)에 `APPROVAL_INCOMPLETE`를 추가했다.
- `error_codes_used`를 재계산했다: 73종(독립 검토 P1 반영: 병기 쌍 단일화·본문 코드 보완 후 재계산).

### 6.2 disclosure-matrix 관계별 제약 연결

관계 행(본인/무관계/초대 발신·수신/동일 Team/인가 후보/동일 Group/Group 탈퇴/종료 Group 기존 구성원/Friendship/차단·신고/운영자/worker)의 필드 반환·차단 제약을 관련 API 95건의 `relationship_authorization`에 연결하고, 필드 제외가 중요한 23건은 `response_schema`, 미결정 연결이 중요한 18건은 `basis_and_pending`에도 주석을 추가했다. 동일 Team 구성원 실제 사진 공개(B9 제안; 동일 Group 행은 매트릭스 ●)와 Group 탈퇴 후 채팅·Moment 차단은 B9 제안 표기를 유지했고, AI 사진·기본정보 항목별 범위·Friendship 공개 범위는 `PENDING_DECISION`으로 남겼다.

영향 계약(관계 인가 증분 반영 95건): AFFIN-01, AFFIN-02, AFFIN-03, AFFIN-04, APPT-01, APPT-02, APPT-03, APPT-04, APPT-05, APPT-06, COND-01, COND-02, COND-03, COND-04, CREDIT-01, CREDIT-02, CREDIT-03, CREDIT-04, CREDIT-05, CREDIT-06, GROUP-01, GROUP-02, GROUP-03, GROUP-04, GROUP-05, GROUP-06, GROUP-07, IDN-02, IDN-03, IDN-04, IDN-05, IDN-06, IDN-07, IDN-08, IDN-09, IDN-10, IDN-11, IDN-12, IDN-13, IDN-14, IDN-15, IDN-16, IDN-17, IDN-18, IDN-19, IDN-20, IDN-21, IDN-22, IDN-23, IDN-24, IDN-25, IDN-26, MATCH-01, MATCH-02, MATCH-03, MATCH-04, MATCH-05, MATCH-06, MATCH-07, OPS-01, OPS-02, OPS-03, OPS-04, OPS-05, OPS-06, OPS-07, OPS-08, OPS-09, OPS-10, OPS-11, OPS-12, PRIV-01, PRIV-02, PRIV-03, PRIV-04, PUSH-01, PUSH-02, PUSH-03, PUSH-04, SAFETY-01, SAFETY-02, SAFETY-03, SAFETY-04, TEAM-01, TEAM-02, TEAM-03, TEAM-04, TEAM-05, TEAM-06, TEAM-07, TEAM-08, TEAM-09, TEAM-10, TEAM-11, TEAM-13.

### 6.3 후보 사진·접근 철회·열거·삭제

- 후보 사진(MATCH-02/03, IDN-17/19): Q8 확정 범위(인가 후보에게 실제 사진만, 인증·얼굴 원본 비공개)와 부여 조건을 반영하고, 철회 조건은 제안으로 표기했다. signed URL 만료·재검사·무효화 방식은 PSD-04 `PENDING_DEPENDENCY`로 남기고 오류 표면(`CANDIDATE_RELATION_REQUIRED`/`ACCESS_REVOKED`/`RESOURCE_NOT_FOUND`)과 재발급 조건(인가 후보 관계가 현재 유효할 때만)까지만 고정했다.
- 접근 철회: 후보 관계 종료·Team 해체·Group 종료/탈퇴·차단/신고·계정 삭제 후 접근의 오류 응답과 존재 비노출 원칙을 계약별로 명시하고, 필요한 API 32건에 `ACCESS_REVOKED`/`RESOURCE_NOT_FOUND` 참조 46건을 추가했다. Team 해체의 성립 Group·약속·예치 비무효화(Q3)와 Group 종료의 Team/Friendship 독립(Q10)을 유지했다.
- 초대 열거(T-08)·OTP/초대 남용(T-10): IDN-02/03, TEAM-01~05, SAFETY-04에 응답 균일성·시도 제한 자리·오류 계약을 반영하고 rate-limit 수치는 PSD-07 `PENDING_DECISION`으로 남겼다.
- Group 종료·계정 삭제(Q10): GROUP-01~07, PRIV-01/02/04, OPS-10에 접근 제한을 명시하고 보존 기간 수치는 PSD-11 `PENDING_DECISION`이라 박지 않았다.
- 의존성: `dependency-register.md`에 DEP-PSD-01~12 연결 행을 추가했다(총 43건). B9 PARTIAL/REVIEW·B3 DRAFT 상태와 제안 비승격 원칙을 명시했다.

## B2/B5 통합 요약 (PR #72/#73)

- 패치 처리: 91건 중 APPLIED 75, ALREADY_SATISFIED 1, CONFLICT 3, PENDING_DEPENDENCY 4, PENDING_DECISION 5, OUT_OF_SCOPE 3. API 수는 105건 유지, 확정 수준은 CONFIRMED 7/PROPOSED 32/PENDING_DEPENDENCY 28/PENDING_DECISION 38로 재배치했다. 상세는 [integration-patch-register.md](integration-patch-register.md).
- 트랜잭션 경계: 상태 변경 쓰기 RPC 1회 = DB 트랜잭션 1개가 원칙이다. TEAM-07(수락 소비·양쪽 슬롯·Team 생성), OPS-09 배정(슬롯·Group·구성원·알림 intent), APPT-02 확정(마지막 동의 → 일정 충돌 검사·예약 → 4인 일괄 예치 → 기한 재검사 → 확정)이 대표적 단일 트랜잭션이다. 실패 시 해당 호출 효과 전체가 rollback되고 이전에 commit된 동의·수락은 유지된다.
- CREDIT-02/03/05/06은 클라이언트 mutation이 아닌 내부 batch/소비 계약이다. 클라이언트 멱등 키는 APPT-02·MATCH-07 등 진입 API가 소유하고, 내부 계약은 canonical operation(`hold_batch:{appointment_version_id}`, `settle:{hold_id}`, `rematch:{round_id}:{team_id}:{accepted_quote_id}`, grant identity)으로 dedupe한다.
- 원장: append-only `LedgerEntry`가 정본, Available/Held signed delta, `CreditAccount`는 같은 트랜잭션 동기 projection이다. 금액·source·actor·정책 버전은 서버가 도출하고 클라이언트가 주장할 수 없다. 반환·몰수는 Hold 최초 정산으로 상호 배타이며 정산과 보상 지급은 분리한다.
- 정책 자리 격리: APPT-02 decline(PD-06), COND-03 reject(PD-04), TEAM-05 close_unselected(PD-01), GROUP-06 자동 종료(PD-07), APPT-06/CREDIT-04 취소·이의(B5-PD-03~06)는 승인 전 전이로 활성화하지 않고 `POLICY_NOT_DECIDED`로 닫았다.
- 개인정보: 타인 잔액·예치 상세·일정·상대 팀 상한 상태는 응답과 오류 details에 노출하지 않는다. 초대 응답의 채널·회원 여부 단서를 제거하고, 초대 미리보기는 유효/만료만 구분한다.
- 규칙 연결: TEAM 29/29, CREDIT 001~017 중 16/17 연결(CREDIT-009 조건부 제외). 규칙 참조 빈 API 35→13건. 연결은 목표 계약 참조이며 증거 수준을 승격하지 않는다.
- 미합의 유지: 실패 receipt 저장·TTL·키 운반, 오류 우선순위 세부·HTTP status, 정수 직렬화, transport·worker 수치, signed URL 방식은 [remaining-technical-decisions.md](remaining-technical-decisions.md) RTD-01~10으로 Codex에 넘긴다. R-04/GAP-027/DEP-G1-01과 운영 UNKNOWN 5건 이관은 유지한다.

## Q11~Q13 현재 계약
카탈로그의 COND-07 본인 승인/철회/상태 및 COND-04 START/대기, MATCH-04 후보별 vote, MATCH-01/05 read 및 OPS-09 resolve/ASSIGN/END, CREDIT-02 2인 private batch, CREDIT-03 typed settlement, APPT-01 detail 조율 전용, APPT-02 RETIRED(호출 금지)가 정본이다. 이전 4인 동의와 72h, appointment-version hold key는 모두 superseded. APPT-03/GROUP-01/07 formed 및 detail/판정/몰수 가능 상태를 분리한다. 신규 계약의 정책 분기는 승인 전 비활성.
