# ERD 골격 (B1 / 2B-01)

논리 모델의 관계 골격이다. 속성 목록은 식별자와 핵심 참조만 표시하며 물리 스키마가 아니다. cardinality는 논리 관계 기준이고, 유일성·상한 등 강제 방식은 [invariants.md](invariants.md)의 강제 계층 후보와 B2/B3 설계를 따른다.

## 1. 전체 골격

```mermaid
erDiagram
    UserAccount ||--o{ AuthIdentity : "인증 수단 연결"
    UserAccount ||--|| Profile : "프로필"
    UserAccount ||--o{ ConsentRecord : "동의 기록"
    PolicyVersion ||--o{ ConsentRecord : "정책 버전"
    UserAccount ||--o{ IdentityVerification : "PASS 시도·결과"
    UserAccount ||--o{ FaceVerification : "얼굴 확인"
    UserAccount ||--o{ MediaAsset : "소유 미디어"
    UserAccount ||--o{ UserInterest : "관심사 선택"
    Interest ||--o{ UserInterest : "카탈로그"
    UserAccount ||--o{ InviteBatch : "초대 배치 발송"
    InviteBatch ||--o{ Invitation : "개별 초대"
    Invitation ||--o| InviteAcceptance : "수락·선택 대기"
    UserAccount ||--o{ InviteAcceptance : "수락자"
    Team ||--|{ TeamMembership : "구성원 정확히 2명"
    UserAccount ||--o{ TeamMembership : "활성 팀 최대 4"
    Team ||--|| TeamProfile : "팀 프로필"
    Team ||--o{ TeamConditionVersion : "조건 초안 버전"
    TeamConditionVersion ||--o{ ConditionApproval : "버전별 승인"
    UserAccount ||--o{ ConditionApproval : "승인자"
    Team ||--o{ MatchingEntry : "명시적 매칭 시작"
    MatchingRound ||--o{ RoundEntry : "라운드 참여"
    Team ||--o{ RoundEntry : "팀 참여"
    TeamConditionVersion ||--o{ RoundEntry : "라운드 적용 버전 고정"
    MatchingRound ||--o{ CandidatePair : "후보 쌍 제시"
    RoundEntry ||--o{ CandidatePair : "제시 대상"
    MatchingRound ||--o{ Ballot : "개인 투표"
    UserAccount ||--o{ Ballot : "투표자"
    CandidatePair ||--o| Assignment : "배정 확정"
    Assignment ||--|| Group : "그룹 개설"
    Team ||--o{ Group : "소속 팀 2개"
    Group ||--|{ GroupMembership : "구성원 4명"
    UserAccount ||--o{ GroupMembership : "그룹 참여"
    Group ||--o{ ChatMessage : "채팅"
    Group ||--o{ Moment : "Moment"
    Group ||--o{ AppointmentVersion : "약속 제안 버전"
    AppointmentVersion ||--o{ AppointmentConsent : "버전별 동의"
    UserAccount ||--o{ AppointmentConsent : "동의자"
    AppointmentVersion ||--o| Appointment : "약속 성립"
    Appointment ||--o{ AttendanceRecord : "참석 판정"
    UserAccount ||--o{ AttendanceRecord : "참석자"
    UserAccount ||--|| CreditAccount : "크레딧 계정"
    CreditAccount ||--o{ LedgerEntry : "원장 분개"
    Appointment ||--o{ EscrowHold : "노쇼방지금 예치"
    UserAccount ||--o{ EscrowHold : "예치자"
    EscrowHold ||--o{ LedgerEntry : "예치·반환·몰수 분개"
    UserAccount ||--o{ AffinitySignal : "호감 표시자"
    Group ||--o{ AffinitySignal : "만남 근거"
    UserAccount ||--o{ Friendship : "상호 호감 쌍"
    UserAccount ||--o{ PushInstallation : "설치 토큰"
    UserAccount ||--o{ Notification : "알림 수신"
    Notification ||--o{ DeliveryAttempt : "발송 시도"
    UserAccount ||--o{ Report : "신고"
    UserAccount ||--o{ Block : "차단"
    UserAccount ||--o{ ContactBlock : "지인 차단 해시"
```

## 2. Identity·Consent·Profile

```mermaid
erDiagram
    UserAccount {
        uuid user_id PK
        string registration_state "가입 확정 여부"
        string account_state "정상·제한·미성년·삭제 유예 분류는 B3/B9"
    }
    AuthIdentity {
        uuid auth_identity_id PK
        uuid user_id FK
        string provider "google·apple·phone"
    }
    IdentityVerification {
        uuid verification_id PK
        uuid user_id FK
        string status "미시작·진행·완료·실패·만료 개요"
    }
    FaceVerification {
        uuid face_verification_id PK
        uuid user_id FK
        string status "미시작·검토·완료·반려·만료 개요"
    }
    Profile {
        uuid user_id PK, FK
        string nickname
        string activity_region "개인 지역, 팀 조건과 분리"
    }
    MediaAsset {
        uuid media_id PK
        uuid owner_user_id FK
        string kind "프로필·AI·Moment 등"
    }
    ConsentRecord {
        uuid consent_id PK
        uuid user_id FK
        uuid policy_version_id FK
    }
    UserAccount ||--o{ AuthIdentity : ""
    UserAccount ||--o{ IdentityVerification : ""
    UserAccount ||--o{ FaceVerification : ""
    UserAccount ||--|| Profile : ""
    UserAccount ||--o{ MediaAsset : ""
    UserAccount ||--o{ ConsentRecord : ""
```

매칭 자격은 저장 엔티티가 아니라 가입 확정, PASS 완료, 얼굴 확인 완료, 계정 상태의 파생 판정이다 (C-50). 네 상태를 하나의 등급으로 합성하지 않는다.

## 3. Invitation·Team·Condition

```mermaid
erDiagram
    InviteBatch {
        uuid invite_batch_id PK
        uuid inviter_user_id FK
        string status "진행·만료·종료 개요"
    }
    Invitation {
        uuid invitation_id PK
        uuid invite_batch_id FK
        string channel "링크·전화번호 직접 입력"
    }
    InviteAcceptance {
        uuid acceptance_id PK
        uuid invitation_id FK
        uuid accepter_user_id FK
        string status "대기·선택됨·미선택·만료·거절 개요"
    }
    Team {
        uuid team_id PK
        string status "활성·해체 개요, 자동 만료 없음 Q3"
    }
    TeamMembership {
        uuid team_id PK, FK
        uuid user_id PK, FK
    }
    TeamConditionVersion {
        uuid condition_version_id PK
        uuid team_id FK
        int version
        uuid author_user_id FK
    }
    ConditionApproval {
        uuid condition_version_id PK, FK
        uuid approver_user_id PK, FK
    }
    MatchingEntry {
        uuid matching_entry_id PK
        uuid team_id FK
        uuid condition_version_id FK
    }
    InviteBatch ||--o{ Invitation : ""
    Invitation ||--o| InviteAcceptance : ""
    Team ||--|{ TeamMembership : "활성 팀 구성원 2명"
    Team ||--o{ TeamConditionVersion : ""
    TeamConditionVersion ||--o{ ConditionApproval : "동일 버전 양쪽 승인"
    Team ||--o{ MatchingEntry : "승인 후 명시적 시작"
```

초대·수락·선택 대기는 활성 팀 상한에 산입하지 않는다. 초대 링크 가입·열람만으로 자동 수락하지 않고 명시적 수락이 필요하며 기존 친구와도 새 팀을 구성할 수 있다(Q2). 동일 배치에서 여러 수락자를 순차 선택해 복수 팀을 만들 수 있으며, 동일 구성원의 활성 팀은 하나만 존재한다. 활성 Team 자동 만료는 없고 일방 탈퇴 시 해체되며 성립 Group·약속·예치금은 자동 무효화되지 않는다(Q3). 작성·수정자 자동 승인과 상대 명시 승인을 구분한다(Q4).

## 4. Matching·Group·Appointment·Credit·Affinity

```mermaid
erDiagram
    MatchingRound {
        uuid round_id PK
        string status "제시·투표·마감 개요"
    }
    RoundEntry {
        uuid round_entry_id PK
        uuid round_id FK
        uuid team_id FK
        uuid applied_condition_version_id FK "초안과 분리 고정"
    }
    CandidatePair {
        uuid candidate_pair_id PK
        uuid round_id FK
        uuid round_entry_a_id FK
        uuid round_entry_b_id FK
    }
    Ballot {
        uuid ballot_id PK
        uuid round_id FK
        uuid voter_user_id FK
        uuid team_id FK
    }
    Assignment {
        uuid assignment_id PK
        uuid candidate_pair_id FK
    }
    Group {
        uuid group_id PK
        uuid assignment_id FK
        datetime appointment_deadline "Group 생성부터 72시간 약속 성립 기한 Q5"
        string status "진행·종료·유지 개요"
    }
    Appointment {
        uuid appointment_id PK
        uuid group_id FK
        datetime meeting_at "실제 만남 일시, 기한과 분리"
    }
    EscrowHold {
        uuid escrow_id PK
        uuid appointment_id FK
        uuid user_id FK
        string status "예치·반환·몰수·이의 개요"
    }
    AffinitySignal {
        uuid affinity_id PK
        uuid from_user_id FK
        uuid to_user_id FK
        uuid group_id FK "만남 확인 근거"
    }
    Friendship {
        uuid friendship_id PK
        uuid user_a_id FK "순서 없는 쌍"
        uuid user_b_id FK
    }
    MatchingRound ||--o{ RoundEntry : ""
    MatchingRound ||--o{ CandidatePair : ""
    CandidatePair ||--o| Assignment : ""
    Assignment ||--|| Group : ""
    Group ||--o{ Appointment : ""
    Appointment ||--o{ EscrowHold : "성립 시 예치"
    Group ||--o{ AffinitySignal : "만남 확인 후"
    AffinitySignal }o--|| Friendship : "상호 성립 시에만 생성"
```

후보 쌍 관계가 실제 프로필 사진 접근 인가의 근거이며 본인인증·얼굴 확인 원본은 후보 공개 대상이 아니고 저장소·접근을 논리 분리한다(Q8). Group 생성부터 72시간 약속 성립 기한을 계산하고(Q5), 만남 확인 후 Group은 자동 만료·연장 투표 없이 유지되며(Q6), 그룹 종료는 팀과 Friendship을 종료시키지 않고 종료 후 채팅·Moment 접근은 차단한다(Q10). 정확한 GPS 원본은 영구 보존 엔티티로 두지 않고 체크인 검증 결과와 분리한다(Q9).

## 5. Push·Safety

```mermaid
erDiagram
    PushInstallation {
        uuid installation_id PK
        uuid user_id FK
        string environment "sandbox·production"
    }
    Notification {
        uuid notification_id PK
        uuid recipient_user_id FK
        uuid team_id FK "필요한 종류는 필수 컨텍스트"
        uuid round_id FK
        uuid group_id FK
    }
    DeliveryAttempt {
        uuid delivery_attempt_id PK
        uuid notification_id FK
        string status "대기·발송·실패 개요"
    }
    Report {
        uuid report_id PK
        uuid reporter_user_id FK
        uuid target_user_id FK
    }
    Block {
        uuid blocker_user_id PK, FK
        uuid blocked_user_id PK, FK
    }
    ContactBlock {
        uuid user_id PK, FK
        string contact_digest PK "해시, 원문 아님"
    }
    Notification ||--o{ DeliveryAttempt : ""
```

연락처 회원 조회 엔티티는 존재하지 않는다 (F-23 폐기). ContactBlock은 지인 차단(F-24) 전용이다.
