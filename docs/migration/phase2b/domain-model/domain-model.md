# 공통 도메인 모델 (B1 / 2B-01)

개념적·논리적 모델이다. 엔티티 명칭은 논리 설계 명칭이며 물리 테이블명이 아니다. 컬럼 타입, SQL constraint, lock, isolation, RLS policy, worker 구현은 후속 Task(B2~B9, Phase 3~6 슬라이스)에서 확정한다. 상태 이름은 생명주기 개요이며 전이 규칙의 확정은 B2(2B-02) 범위다.

## 0. 공통 식별자·소유권 규칙

- 모든 핵심 엔티티는 불투명 UUID 식별자를 가진다. 전화번호, 초대 토큰, 좌표, PASS 신원 정보는 식별자나 알림 페이로드·URL에 넣지 않는다 ([03 §4.1](../../03_TARGET_ARCHITECTURE.md) ID 스코핑 유지).
- 팀·라운드·그룹 컨텍스트가 필요한 조회와 알림은 `team_id` / `round_id` / `group_id`를 명시적으로 운반한다. 컨텍스트 없는 매칭·그룹 접근은 허용하지 않는다.
- 소유권은 "어느 도메인이 상태 전이를 결정하는가"를 뜻한다. 다른 도메인은 식별자 참조와 읽기 전용 투영만 사용하고, 상대 도메인의 상태를 직접 바꾸지 않는다.
- 개인 쌍 엔티티(Friendship, 동일 구성원 팀 쌍 판정)는 순서 없는 쌍으로 식별한다. 방향성 엔티티(Block, AffinitySignal, ContactBlock)는 방향을 보존한다.
- 멱등성이 필요한 부작용(팀 생성, 조건 승인·매칭 시작, 투표, 약속 동의·예치, 호감 표시)은 클라이언트 멱등 키와 도메인 dedupe 키를 함께 가진다. 구체 규약은 B4, 원장 dedupe는 B5 범위다.
- 삭제·익명화는 엔티티별 보존 정책(B9)이 확정하기 전까지 물리 삭제 전제를 두지 않는다. 계정 삭제 시 연쇄 범위는 `PENDING_DECISION`이다 (OD-14).

## 1. 도메인 지도

| 도메인 | 책임 | 핵심 엔티티 | 소유권 경계 |
|---|---|---|---|
| Identity | 가입, 인증 수단 연결, PASS·얼굴 확인, 매칭 자격 판정 입력 | UserAccount, AuthIdentity, Registration, IdentityVerification, FaceVerification | 자격 상태의 원천. 다른 도메인은 자격을 조회만 한다 |
| Consent | 정책 버전과 동의 기록, 공개 범위 동의 | PolicyVersion, ConsentRecord, DisclosurePreference | 동의 기록의 원천. 공개 범위 집행은 각 도메인 인가 |
| Profile | 프로필, 사진, 관심사, 활동지역 | Profile, MediaAsset, Interest, UserInterest | 개인 정보의 원천. 사진 접근 인가는 관계 도메인이 판정 |
| Invitation | 초대 배치·발송·수락·선택 대기 | InviteBatch, Invitation, InviteAcceptance | 팀 생성 전까지의 형성 시도. 팀 자체는 Team 도메인 소유 |
| Team | 2인 팀, 구성원, 팀 프로필 | Team, TeamMembership, TeamProfile | 활성 팀 산입과 구성원 쌍 유일성의 원천 |
| Condition | 팀 조건 초안 버전, 승인, 명시적 매칭 시작 | TeamConditionVersion, ConditionApproval, MatchingEntry | 라운드에 적용할 조건 버전의 원천 |
| Matching | 라운드, 후보 제시, 투표, 배정 | MatchingRound, RoundEntry, CandidatePair, Ballot, Assignment | 후보 관계와 배정 결과의 원천. 그룹 생성은 Group 도메인에 위임 |
| Group | 4인 그룹, 채팅, Moment·미디어 | Group, GroupMembership, ChatMessage, Moment, MediaAsset(공유) | 그룹 생명주기의 원천. Team/Friendship과 독립 |
| Appointment | 약속 제안·동의·성립, 참석 확인 | AppointmentVersion, AppointmentConsent, Appointment, AttendanceRecord | 약속 성립과 만남 확인의 원천 |
| Credit | 크레딧 계정, 원장, 예치 | CreditAccount, LedgerEntry, EscrowHold | 잔액과 예치 상태의 원천. 현금 결제 의존성 없음 |
| Affinity | 호감 표시, 친구 관계 | AffinitySignal, Friendship | 개인 쌍 관계의 원천. Group 종료와 독립 |
| Push | 설치 토큰, 알림, 발송 시도 | PushInstallation, Notification, DeliveryAttempt | 전달 상태의 원천. 도메인 사건 자체는 각 도메인 소유 |
| Safety | 신고, 차단, 지인 차단, 운영 조치 | Report, Block, ContactBlock, ModerationAction | 안전 관계의 원천. 전파 집행은 각 도메인 인가 |

도메인 간 의존 방향은 Identity/Consent/Profile → Invitation → Team → Condition → Matching → Group → Appointment → Credit/Affinity 순의 주 흐름에 Push/Safety가 횡단으로 붙는다. 역방향 상태 변경은 도메인 사건(예: 배정 확정 → 그룹 개설, 약속 성립 → 예치, 만남 확인 → 호감 자격)으로만 표현하고, 사건 전달 방식(동기 트랜잭션/비동기)은 B2/B6에서 확정한다.

## 2. Identity / User / Profile / Consent

### UserAccount
- 식별자: `user_id`. 가입 확정, 계정 상태(정상/제한/미성년/삭제 유예 등 분류는 B3/B9 확정), 생성·삭제 요청 시각을 가진다.
- 생명주기 개요: 인증됨(가입 미확정) → 가입 확정 → (제한/삭제 유예) → 삭제 확정. 가입 확정은 PASS 완료도 팀 형성도 아니다.
- 관계: AuthIdentity 1:N, Profile 1:1, ConsentRecord 1:N, TeamMembership 1:N(활성 팀 최대 4), CreditAccount 1:1.

### AuthIdentity
- Google/Apple/전화번호 등 인증 수단과 계정의 연결. 한 계정에 복수 수단 연결 가능(C-63). 전화번호 원문은 식별자로 노출하지 않는다.
- PASS 신원 다이제스트와의 바인딩·중복 계정 판정은 IdentityVerification이 담당한다. 중복·불일치 정책은 `PENDING_DECISION` (OD-03/OD-05).

### Registration
- 가입 의도(login/register) 바인딩과 진행 상태 재개 단위. 가입 확정 시 UserAccount 상태로 수렴한다. 중간 실패 시 부분 가입이 남지 않는 원자성은 B2/B4 검증 대상이다.

### IdentityVerification (PASS)
- PASS 시도와 결과. 상태 개요: 미시작/진행 중/완료/실패/만료. 완료 시 연령 보증과 신원 다이제스트 바인딩을 기록한다.
- 가입·프로필·초대·수락·팀 생성·조건 작성/승인은 PASS 이전에 허용된다 (OD-03). PASS는 매칭 참여 게이트의 한 축이다.

### FaceVerification
- 얼굴 확인 시도와 운영자 검토 결과. 상태 개요: 미시작/검토 중/완료/반려/만료.
- 매칭 참여 전 양쪽 팀원 모두 PASS와 얼굴 확인 완료가 필수다 (OD-03). 수행 시점, PASS와의 순서, 유효 기간, 사진 변경 재인증(F-16)과의 관계는 `PENDING_DECISION` (OD-03).

### MatchingEligibility (파생 상태)
- 가입 확정, PASS 완료, 얼굴 확인 완료, 계정 상태 제한 없음을 입력으로 하는 파생 판정이다. 별도 저장 엔티티로 확정하지 않으며, 판정 단일 출처는 C-50 capability다.
- 네 상태(가입/PASS/얼굴/자격)를 하나의 등급으로 합성하지 않는다. 거부 사유는 부족 항목으로 구분해 반환한다.

### PolicyVersion / ConsentRecord / DisclosurePreference
- PolicyVersion: 약관·개인정보·공개 범위 정책의 버전과 전문 위치.
- ConsentRecord: 사용자 × 정책 버전 × 동의 항목의 기록. 버전 상향 시 재동의 게이트의 입력이다.
- DisclosurePreference: 공개 범위 토글. 후보 검토 단계 개인 사진 공개(OD-07)에 대한 동의 항목을 포함하도록 재정의한다. 연락처 회원 조회 opt-in은 F-23 폐기로 존재하지 않는다.
- 후보 단계에 공개되는 "개인 사진"의 종류(프로필/AI/인증사진)와 사진 외 항목의 공개 범위는 `PENDING_DECISION` (OD-07).

### Profile / MediaAsset / Interest
- Profile: 닉네임, 소개, 선택정보, 활동지역(구·시·군). 개인 활동지역은 팀 매칭 조건이 아니며 Condition과 분리한다 (D-01).
- MediaAsset: 프로필 사진, AI 사진, Moment 미디어 등 파일 자산의 논리 단위. 소유자, 종류, 원본/파생 관계, 접근 인가 근거를 가진다. 물리 버킷·서명 URL 방식은 B3/B9 범위다.
- Interest/UserInterest: 관심사 카탈로그와 사용자 선택. 인원 수 표시의 최소 집단 크기는 `PENDING_DECISION` (OD-07).
- 프로필 스키마 상세, 소셜 ID 검증·공개 시점, AI 동일성 임계는 `PENDING_DECISION` (OD-07/OD-11).

## 3. Invitation / Team / Membership / Team Profile

### InviteBatch
- 한 번의 다중 초대 단위(≤5, F-22). 초대자, 생성 시각, 만료, 상태를 가진다.
- 동일 배치에서 여러 수락자를 순차 선택해 복수 팀을 생성할 수 있다 (OD-02). 배치 상태와 잔여 수락자 처리 세부(만료·재초대·통지 시점)는 `PENDING_DECISION` (OD-02).

### Invitation
- 배치 내 개별 초대. 채널(링크/전화번호 직접 입력), 대상 식별 정보(회원 참조 또는 해시), 발송·재전송 이력, 만료를 가진다.
- 연락처 기반 회원 검색(F-23)은 폐기됐다. 전화번호 직접 입력 초대(F-22)와 지인 차단(F-24)은 유지된다 (OD-07).
- 초대·수락·선택 대기는 활성 팀 상한에 산입하지 않는다 (OD-02). 발송·수락 시점 검사는 점유 없는 사전 안내 검사다.

### InviteAcceptance
- 수락자의 선택 대기 상태. 수락은 팀 확정이 아니다. 초대자, 수락자, 배치 참조와 상태(대기/선택됨/미선택/만료/거절)를 가진다.
- 초대 링크 가입 시 자동 수락 여부는 `PENDING_DECISION` (OD-02).

### Team
- 실제 생성된 2인 팀. 식별자 `team_id`, 생성 경로(배치/초대 참조), 상태(활성/해체/만료 등 분류는 B2 확정)를 가진다.
- 활성 팀만 사용자별 최대 4팀 제한에 산입한다. 팀 생성 시 양쪽 구성원의 상한을 원자적으로 검사한다 (OD-02).
- 동일 구성원의 활성 팀 중복은 금지한다. 해체 후 같은 구성원으로 재구성할 수 있다 (OD-02).
- 4인 매칭 그룹이 종료되어도 기존 2인 팀은 유지된다 (OD-02/OD-10). 팀 해체·탈퇴·만료의 진행 중 라운드·그룹·예치·채팅 파급은 `PENDING_DECISION` (OD-02).

### TeamMembership
- Team × UserAccount 관계. 활성 팀은 정확히 2명의 구성원을 가진다. 가입·이탈 시각과 역할을 기록한다.
- 구성원 쌍의 순서 없는 조합이 활성 팀 유일성 판정 키다.

### TeamProfile
- 팀 이름·소개 등 상대 팀에 보이는 팀 단위 정보. 편집 권한(양쪽/생성자)은 `PENDING_DECISION` (OD-02). 개인 사진 공개와 팀 프로필 노출은 별개 인가다.

## 4. Condition Version / Approval

### TeamConditionVersion
- 팀 단위 일정·활동·지역 조건의 버전 단위 초안 (D-01). 작성자, 버전 번호, 내용, 생성 시각을 가진다.
- 양쪽 팀원이 작성·수정할 수 있다. 수정은 새 버전을 만들며 기존 승인을 무효화한다 (OD-09).
- 개인별 조건(예산·성별 선호·관계 목적 등)은 포함하지 않는다 (F-29 연기). purpose·점수화 입력 경계는 `PENDING_DECISION` (OD-01).
- 만료, 시간대, 장소 좌표 개인정보, 라운드 진행 중 수정 허용 여부는 `PENDING_DECISION` (OD-09/OD-08).

### ConditionApproval
- 팀원 × 조건 버전의 승인 기록. 동일 버전에 양쪽 승인이 모두 있어야 매칭 시작 자격이 생긴다 (OD-09).
- PASS·얼굴 확인 이전에도 조건 작성과 승인은 허용된다 (OD-03). 작성자 본인 승인의 자동 처리 여부는 `PENDING_DECISION` (OD-09).

### MatchingEntry
- 승인 완료 후 명시적으로 매칭을 시작하는 행위와 그 결과 상태. 등록·승인 자체는 매칭 진입이 아니다 (OD-09).
- 진입 시점에 양쪽 팀원의 PASS·얼굴 확인 완료를 검사한다 (OD-03). 실행 주체(한 명/양쪽)는 `PENDING_DECISION` (OD-09).
- 라운드에 적용된 조건 버전은 RoundEntry에 고정되며, 이후 초안 수정과 분리된다 (OD-09).

## 5. Matching Round / Candidate / Vote / Assignment

### MatchingRound
- 후보 제시·투표·배정의 시간 단위. 제시 마감, 투표 마감 등 일정과 상태를 가진다. 라운드 개설 방식(자동/운영자)은 B2/Phase 5에서 확정한다.

### RoundEntry
- Team × MatchingRound 참여 단위. 적용 조건 버전 참조, 진입 자격 검사 결과, 상태(대기/후보 제시/투표 중/배정/미배정/철회/만료 등)를 가진다.
- 복수 팀 동시 라운드 참여와 일정 충돌 정책은 `PENDING_DECISION` (OD-01).

### CandidatePair
- 라운드 안에서 서로에게 제시된 두 팀의 쌍과 제시 상태. 후보 검토 단계부터 개인 사진을 공개하되, 사진 접근은 서버가 인가한 후보 관계로 제한한다 (OD-07).
- 제외 규칙: 공유 구성원이 있는 팀 쌍, 차단·지인 차단 쌍은 후보가 될 수 없다. 그 외 제외·재제시 규칙 세부는 B2/OD-01 범위다.
- 후보 상한은 정책 기본값 ≤3이며 정책값 확정은 OD-01 잔여다.

### Ballot
- 구성원 개인의 후보 선택 제출. 팀 선택은 구성원 2인 모두 제출했고 두 제출 모두 해당 후보를 포함한 경우다 (현행 코드 도출 규칙, [01 §2.3](../../01_PRODUCT_SPEC.md)). 집계·거절·미응답 semantics 변경 여부는 OD-01 잔여다.
- 투표는 팀 단위 조건과 별개로 개인별로 수행한다 (D-02).

### Assignment
- 상호 선택(양 팀 모두 팀 선택 성립) 간선 중 배정 확정된 쌍. 배정되지 않은 상호 선택 쌍은 그룹이 되지 않는다.
- 배정 확정 시 Group을 개설하고 72시간 약속 성립 기한의 기산 사건을 기록한다. 기산점의 정확한 정의(배정 확정/그룹 개설/통지)는 `PENDING_DECISION` (OD-10).
- 재탐색·철회·재고려 상태는 RoundEntry 상태로 표현하며, 비용 수치는 OD-04 잔여다.

## 6. Group / Chat / Media

### Group
- 배정된 두 팀의 4인 그룹. 식별자 `group_id`, 소속 팀 2개, 개설 시각, 약속 성립 기한(개설 후 72시간), 상태를 가진다.
- 매칭 성립 후 72시간 내 오프라인 약속이 성립하지 않으면 Group을 종료한다. 72시간은 실제 만남 기한이 아니라 약속 성립 기한이다 (OD-10).
- 실제 오프라인 만남이 성립하면 Group을 유지한다. 만남 후 유지 기간, 연장 투표 존폐·정족수, 장기 전환은 `PENDING_DECISION` (OD-10).
- Group 종료는 Team 해체를 유발하지 않고 Friendship을 종료시키지 않는다 (OD-02/OD-10).

### GroupMembership
- Group × UserAccount 관계. 개설 시점 두 팀의 구성원 4명으로 구성되며, 소속 팀 참조를 보존한다. 부분 참석·이탈 처리 세부 정책은 `PENDING_DECISION` (OD-10).

### ChatMessage / Moment
- 그룹 채팅 메시지와 Moment 사진 공유 단위. 작성자, 그룹 참조, 정책 리비전, 반응·인용 관계를 가진다.
- 접근은 그룹 구성원 관계로 제한한다. 차단·신고 전파의 세부 정책 의도는 `PENDING_DECISION` (OD-06/OD-10, R-36).
- 그룹 종료 후 채팅·Moment 열람과 보존 기간은 `PENDING_DECISION` (OD-10/OD-13/OD-14).

## 7. Appointment / Attendance

### AppointmentVersion / AppointmentConsent
- 약속 제안(장소·시간·비용 등)의 버전 단위와 구성원별 동의 기록. 제안이 바뀌면 새 버전이 되고 기존 동의는 무효화된다 (기존 약속 동의 불변식 유지, OD-10).
- 최신 버전에 대한 4인 동의가 약속 성립의 전제다.

### Appointment
- 성립한 오프라인 약속. 그룹 참조, 확정 버전, 실제 만남 일시, 성립 시각을 가진다.
- 약속 성립 기한(Group의 72시간)과 실제 만남 일시는 분리한다 (OD-10).
- 약속 성립 시 크레딧으로 노쇼방지금을 예치한다 (OD-10). 성립 판정 시점(4인 동의 완료와 예치 완료 중 무엇인지)은 `PENDING_DECISION` (OD-10).
- 취소·노쇼·부분 참석·재약속 정책은 `PENDING_DECISION` (OD-10).

### AttendanceRecord
- 체크인 기반 참석 판정 기록. 시간 창·반경·정확도 서버 판정 입력과 결과를 가진다. 수치 재확인은 OD-10 잔여, 위치 개인정보는 OD-08 잔여다.
- 검증된 만남 확인은 AffinitySignal 자격의 입력이다. 부분 참석 시 자격 범위는 `PENDING_DECISION` (OD-10).

## 8. Credit Account / Ledger / Escrow

### CreditAccount
- 사용자별 크레딧 계정. 잔액은 원장 분개의 합으로 도출하며 독립 저장 잔액이 원장과 어긋나지 않아야 한다. 도출 방식 확정은 B5 범위다.

### LedgerEntry
- 획득·예치·반환·몰수·재탐색 차감 등 모든 크레딧 변동의 분개. 사유, 금액, dedupe 키, 관련 도메인 사건 참조(그룹/약속/라운드)를 가진다.
- 현금 결제 객체에 의존하지 않는다 (D-08). 크레딧 독립 폐쇄 입증은 B5/B8/C4 이관 상태다 (R-04).
- 수치 정책(환영·예치·재탐색 금액, 일일 상한, 수익화)은 `PENDING_DECISION` (OD-04). 기존 수치의 변경 여부는 신규 결정이 정하지 않았다.

### EscrowHold
- 약속 성립 시 노쇼방지금 예치 상태. 사용자, 약속, 금액, 상태(예치 중/반환/몰수/이의 중 등), 원장 분개 참조를 가진다.
- 중복 차감 방지와 반환·몰수 판정 연결은 B5 범위다. 노쇼·취소 시 처리 정책은 `PENDING_DECISION` (OD-10).

## 9. Affinity / Friendship

### AffinitySignal
- 실제 만남이 확인된 이후 개인이 상대에게 표시하는 방향성 호감. 표시자, 대상, 근거 만남(그룹/약속 참조), 시각을 가진다.
- 만남 확인 전에는 표시할 수 없다 (OD-10). 철회, 차단·신고와의 상호작용, 표시 사실의 상대 공개 범위는 `PENDING_DECISION` (OD-10).

### Friendship
- 상호 호감이 성립한 두 사용자 사이의 순서 없는 쌍 관계. 성립 근거(양방향 AffinitySignal, 만남 참조)와 성립 시각을 가진다.
- 상호 호감이 성립한 사용자 간에만 생성된다. Group 종료 이후에도 유지된다 (OD-10).
- 친구 목록(F-25)은 Friendship과 현재 팀 상대, 초대 연결 관계를 구분해 표시한다. 연결 해제(disconnect)와 팀 탈퇴의 구분, Friendship 해제 정책은 `PENDING_DECISION` (OD-02/OD-10).
- 공동 참여·직접 제안·개인 대화(F-45 기존 범위)의 존폐는 신규 결정이 정하지 않았으므로 `PENDING_DECISION`으로 남긴다.

## 10. Push / Safety / Moderation

### PushInstallation
- 사용자·설치 단위 APNs 토큰 등록. 환경(sandbox/production), topic, 권한 상태, revision fence를 가진다. 해제 조건(로그아웃·계정 전환·삭제)은 C-26 계약을 따른다.

### Notification / DeliveryAttempt
- Notification: 도메인 사건에서 생성된 알림 단위. 종류, 수신자, `team_id`/`round_id`/`group_id` 등 목적지 컨텍스트, 읽음 상태를 가진다. 컨텍스트가 필요한 종류에 식별자가 없으면 발송하지 않는다.
- DeliveryAttempt: 발송 시도와 결과. 재시도·소실·중복 방지 정책 재설계는 B6 범위다 (R-29). Expo Push 전용 규칙은 이식 대상이 아니다 (D-12).

### Report / Block / ContactBlock
- Report: 신고자와 대상, 사유 분류, 처리 상태. 단일 신고의 단절 범위 등 정책 의도는 `PENDING_DECISION` (R-36).
- Block: 방향성 사용자 차단. 후보 제외 등 전파 집행은 각 도메인 인가가 담당한다.
- ContactBlock: 연락처 해시 기반 지인 차단 (F-24 유지). 회원 조회(F-23) 폐기와 분리되며, 해시 비교 객체는 보호 대상이다 (RM-39 참조).

### ModerationAction
- 운영자 조치 기록. 대상, 조치 종류, 근거, 감사 정보를 가진다. 운영 지표·RPC 권한은 `PENDING_DECISION` (OD-22), 운영 콘솔 범위는 OD-06 잔여다.

## 11. 생명주기 독립성 요약

| 관계 | 독립성 규칙 |
|---|---|
| Team ↔ Group | 그룹 종료가 팀을 해체하지 않는다. 팀 해체의 그룹 파급은 `PENDING_DECISION` (OD-02) |
| Team ↔ Friendship | 팀 구성과 친구 관계는 별개다. 팀 상대가 곧 Friendship은 아니다 |
| Group ↔ Friendship | 그룹 종료 후에도 Friendship은 유지된다. Friendship은 상호 호감으로만 생성된다 |
| 가입 ↔ PASS ↔ 얼굴 ↔ 자격 | 네 상태를 분리한다. 자격은 파생 판정이며 단일 등급으로 합성하지 않는다 |
| 조건 초안 ↔ 라운드 적용 버전 | 초안 수정이 진행 중 라운드의 적용 버전을 바꾸지 않는다 |
| 약속 기한 ↔ 만남 일시 | 72시간은 약속 성립 기한이며 실제 만남 일시와 분리한다 |
| 초대·수락·대기 ↔ 활성 팀 | 대기 상태는 상한 산입과 팀 실체를 만들지 않는다 |
