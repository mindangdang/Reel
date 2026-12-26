# P0-B 01. 도메인 모델 — ERD, Entity 생명주기, 제약

> 정책 근거: 승인 50개([00 §4](00-design-overview.md), P0-C 갱신).
> 기존 Entity 분류의 코드 근거는 [09-foundation-reuse-migration.md](09-foundation-reuse-migration.md).
> 이 문서는 논리 모델이다. 물리 테이블명은 구현 단계(P2~P6)에서 확정하되,
> 제약·불변식은 이 문서가 계약이다. migration은 작성하지 않는다.

## 1. 설계 원칙

1. **상태 축 분리.** Application, Consent, Reservation, Payment, Meeting은
   각각의 상태 기계다. 하나의 거대 enum으로 합치지 않는다.
2. **Snapshot binding.** 신청·동의·결제는 그 시점의 Plan version과
   terms digest에 묶인다. 이후 Plan 변경이 진행 중 합의를 소급 변경하지 않는다.
3. **Append-only 금전·판정 기록.** 결제·환불·정산·판정은 수정이 아니라
   새 행(정정 행)으로 기록한다.
4. **삭제보다 종료 상태.** 도메인 행은 물리 삭제하지 않고 종료 상태와
   보존 정책으로 관리한다. 개인정보 삭제는 식별자 분리(pseudonymize)로
   수행하며 금전·안전 기록의 참조 무결성을 깨지 않는다.
5. **서버 시간 정본.** 모든 기한 판정은 DB 서버 시간 기준이며, 잠금 획득 후 `clock_timestamp()`로 재판정한다 (P0-D: `now()`는 TX 시작 시각이라 잠금 대기 후 경계를 넘는 커밋을 막지 못한다). 기간(7일·24시간 등)은 절대시간 duration이다.
   클라이언트 시간은 표시용이다.

## 2. 논리 ERD

```text
account 1─N profile_photo            account 1─1 verification
account N─M team (team_member)       team 1─N plan 1─N plan_version
plan 1─N application (신청 대상)     team 1─N application (신청 주체)
application 1─N application_consent (최대 4, 개인별)
application 1─0..1 meeting           meeting 1─4 participant_reservation
meeting 1─4 payment_obligation       payment_obligation 1─N payment_intent
payment_intent 1─0..1 provider_payment
payment_obligation 1─N refund        meeting 1─1 settlement_case 1─N settlement_line
meeting 1─N question                 question 1─0..1 answer 1─0..1 answer_media
meeting 1─1 chat_room 1─N chat_message
meeting 1─N attendance_evidence      meeting 1─4 attendance_adjudication
account N─M account (interest, meeting 범위)   interest 쌍 1─0..1 after_request
after_request 1─0..1 friendship      friendship 1─1 direct_chat
meeting 1─1 group 1─4 group_member   group 1─N reunion_proposal
reunion_proposal 1─0..1 meeting (재만남 회차)
account N─M account (block)          account 1─N report / restriction
전 도메인 ─ operation_receipt / outbox / inbox / audit_log (횡단)
```

Cardinality 핵심:

- account는 최대 4개 활성 team에 속한다 (PP-OD-12, 기존 D-03 유지).
- team은 동시 공개 plan 최대 3개 (PP-OD-12-S1).
- application은 신청 team의 plan 1개와 대상 team의 plan 1개를 참조한다.
  신청은 "내 Plan으로 상대 Plan에 신청"하는 행위다.
- meeting은 정확히 2개 team, 4명 participant로 구성된다.
- group은 meeting 1개에서 생성되고, reunion meeting은 같은 group에
  누적 연결된다 (group 1─N meeting, 최초 meeting 포함).

## 3. Entity 정의

표기: PK는 전부 `uuid`, 생성 시각 `created_at timestamptz`는 공통이라 생략.
`version bigint`는 낙관적 동시성(CAS)용 행 버전이다.

### 3.1 Identity / Profile / Verification

| Entity | 핵심 속성 | 생성·변경·종료 | 분류 |
|---|---|---|---|
| account | status(active/restricted/underage/deletion_pending/deleted), capability 파생값 | 가입 확정 시 생성. 제한·탈퇴는 상태 전이. 물리 삭제 없음 | RETAIN |
| profile | account_id FK UNIQUE, nickname, intro, interests, taste_metadata, region_code, photo_disclosure_consent | 가입·수정. 공개 범위 동의 버전 별도 기록 | MODIFY (취향 메타데이터 확장) |
| profile_photo | account_id, storage_path, photo_kind(REAL/AI_GENERATED), ai_label_required, sort_order, status(active/removed) | 업로드·교체·삭제. AI 표시는 행 속성으로 강제 (PP-OD-14-S2) | MODIFY |
| verification | account_id UNIQUE, identity_status, face_status, verified_age (만 나이 정수), verified_gender, verified_at | PASS·얼굴 확인 결과만 기록. 원본 사진은 별도 비공개 버킷, 이 행에서 발급 불가 | RETAIN |
| discovery_preference | account_id, gender_condition, updated_at | 개인 선호 초기값 저장. 실제 필터 조건은 plan_version snapshot이 정본 (02 §3.2, §6) | NEW |

나이·성별 공개값은 verification의 PASS 검증값만 사용한다.
자기신고값은 상대에게 공개하지 않는다 (기존 R2 Q7-B 유지).

### 3.2 Team / Plan

| Entity | 핵심 속성 | 생성·변경·종료 | 분류 |
|---|---|---|---|
| team | status(active/dissolved), name, intro, version | 초대·선택으로 생성(기존 Formation). 해체는 상태 전이, 진행 중 의무는 소멸하지 않음 | RETAIN |
| team_member | team_id, account_id, joined_at, left_at | UNIQUE(team_id, account_id) where left_at is null. 동일 쌍 활성 team 유일성은 기존 제약 유지 | RETAIN |
| plan | team_id FK, status(draft/published/paused/expired/closed), current_version_id, published_at, expires_at | 팀원이 생성. 공개 상한은 02 §2.2. 원래 친구 약속은 매칭 성패와 독립 유지 | NEW |
| plan_version | plan_id, version_no, activity_codes, starts_at, ends_at, region_code, share_scope, gender_condition_snapshot, digest | 불변 행. 수정은 새 version 생성. 신청·동의가 참조 | NEW (조건 버전 패턴 승계) |

Plan 공유 표현 모델 (PP-OD-16, 일부 공유):

- `starts_at`/`ends_at`: 공유하는 시간 구간 `[start, end)`, Asia/Seoul
  입력·UTC 저장. 전체 일정이 아니라 확장하려는 활동 구간만 담는다.
- `activity_codes`: 카탈로그 코드 배열 (필수). 자유 입력 활동은
  기존 조건 모델의 검증 규칙(최대 5개·각 20자)을 승계할지 P2에서 확정.
- `region_code`: 지역 코드 또는 anywhere (필수). 정확한 좌표 저장 금지.
- `share_scope`: 어떤 필드를 탐색에 노출하는지의 집합. 기본값은
  활동·시간대·지역이며, 상세 장소·메모는 신청 수락 이후 단계에서만 공개.
- 원래 약속의 비공유 부분(전후 일정, 동행 세부)은 Plan에 저장하지 않는다.

### 3.3 Discovery / Application / Consent

| Entity | 핵심 속성 | 생성·변경·종료 | 분류 |
|---|---|---|---|
| application | applicant_team_id, applicant_plan_version_id, target_team_id, target_plan_version_id, meeting_starts_at, meeting_ends_at, meeting_region_code, meeting_activity_codes, terms_digest, status, consent_deadline, payment_deadline, decided_at | 02 §4 상태 기계. 종료 상태는 불변 | NEW |
| application_consent | application_id, account_id, decision(consent/decline), terms_digest, decided_at | digest별 이력 행. UNIQUE(application_id, account_id, terms_digest). 유효 동의는 현재 digest 행만 계산 | NEW |
| discovery_impression | viewer_team_id, plan_id, shown_at, rank_score, query_epoch | 노출 기록. 랭킹 평가·공정성 분석용. 보존 기간은 11 문서 | NEW |

Application status: `applied → consenting → consent_complete →
payment_pending → confirmed` 및 종료 `declined / withdrawn / expired /
invalidated / payment_failed`. `consent_complete`와 `payment_pending`의
분리는 임시 예약 획득 실패 시 대기를 표현하기 위함이다 (03 §3).

### 3.4 Reservation / Meeting

| Entity | 핵심 속성 | 생성·변경·종료 | 분류 |
|---|---|---|---|
| meeting | application_id UNIQUE NULL(재만남은 reunion_proposal_id UNIQUE), group_id, starts_at, ends_at, region_code, status(confirmed/in_progress/completed/cancelled/cancel_review), confirmed_at, cancel_reason_code | 전원 결제 완료 TX에서 생성. 일정 변경은 meeting_version 이력 + 전원 재동의 | NEW |
| meeting_version | meeting_id, version_no, starts_at, ends_at, region_code, venue_id, terms_digest | 불변 이력. 현재 version만 예약·채팅 시각에 반영 | NEW |
| meeting_venue | meeting_id UNIQUE, place_name, address_text, latitude, longitude, set_by, coords_deleted_at | 확정 후 참가자가 설정. 좌표는 참가자 전용, 정산 종료 후 삭제. 변경은 전원 재동의 대상 | NEW |
| meeting_participant | meeting_id, account_id, team_id, role | UNIQUE(meeting_id, account_id). 정확히 4행 | NEW |
| participant_reservation | account_id, meeting_id 또는 application_id, during tstzrange, status(tentative/confirmed/released), expires_at | 03 문서. EXCLUDE 제약 대상 | NEW (`[start,end)` 의미 승계) |

### 3.5 Payment / Commitment / Refund / Settlement

상세는 [04-payment-settlement.md](04-payment-settlement.md).

| Entity | 핵심 속성 | 분류 |
|---|---|---|
| payment_obligation | application_id 또는 reunion_proposal_id, meeting_id NULL, account_id, amount_krw=10000, status(due/paid/held/refund_pending/refunded/forfeited/settled/waived/expired), due_at | NEW |
| payment_intent | obligation_id, idempotency_key UNIQUE, status(created/processing/succeeded/failed/expired/unknown), provider_ref. obligation당 활성(created/processing/unknown) intent 최대 1개 부분 UNIQUE | NEW |
| provider_payment | intent_id, provider, provider_payment_id UNIQUE, amount, status, raw_event_digest | NEW |
| provider_event_inbox | provider, event_id UNIQUE, received_at, processed_at, payload_ciphertext, payload_digest | 원본은 암호화 보존해 재처리 가능하게 한다 | NEW (inbox 패턴 승계) |
| refund | obligation_id, amount, reason_code, status(requested/processing/succeeded/failed/unknown), idempotency_key UNIQUE | NEW |
| settlement_case | meeting_id UNIQUE, status(open/adjudicating/ready/executing/closed/held_external_review) | NEW |
| settlement_line | case_id, account_id, kind(refund/forfeit), amount, status. UNIQUE(case_id, account_id, kind). 피해팀 지급 line은 외부 검토로 금액·수령자가 확정되기 전에는 만들지 않는다 | NEW |
| ledger_entry | account_ref, direction, amount, source_type, source_id, created_at. append-only, UNIQUE(source_type, source_id, account_ref, direction) | NEW (원장 패턴만 승계) |

`waived`는 재만남 면제(PP-OD-26-S3) 전용 상태다. 면제된 obligation은
결제 intent를 만들지 않는다.

### 3.6 Question / Answer / Chat

상세는 [05-question-chat.md](05-question-chat.md).

| Entity | 핵심 속성 | 분류 |
|---|---|---|
| question | meeting_id, asker_id, recipient_id, body, status(sent/answered/expired/removed), idempotency_key UNIQUE(asker_id, idempotency_key) | NEW |
| question_quota | meeting_id, asker_id, used_count. UNIQUE(meeting_id, asker_id), CHECK used_count<=3 | NEW |
| answer | question_id UNIQUE, answerer_id, answer_kind(text/daily_share), body, created_at | NEW |
| answer_media | answer_id UNIQUE, storage_path, media_kind, validation_status | NEW (일상 공유 코드 재사용 검토 대상) |
| chat_room | meeting_id UNIQUE, opens_at, closes_at, status(scheduled/open/closed) | NEW (기존 그룹 채팅 인프라 재사용 검토) |
| chat_message | room_id, sender_id, body, sent_at, removed_at | MODIFY 후보 |
| direct_chat / direct_message | friendship_id, 참여자 2명 | NEW |

### 3.7 Attendance / Interest / After

상세는 [06-attendance-interest-after.md](06-attendance-interest-after.md).

| Entity | 핵심 속성 | 분류 |
|---|---|---|
| attendance_evidence | meeting_id, account_id, kind(gps_checkin/counterpart_confirm/self_report), result, accuracy_m, distance_bucket, captured_at | NEW. 원본 좌표 미저장 |
| attendance_adjudication | meeting_id, account_id, status(pending/attended/absent_excused/absent_fault/disputed), attendance_confirmed_at, decided_by, decided_at, version | NEW. 정정은 새 version |
| interest | meeting_id, sender_id, recipient_id, status(sent/withdrawn), sent_at. UNIQUE(meeting_id, sender_id, recipient_id) | NEW |
| after_request | meeting_id, requester_id, recipient_id, status(requested/accepted/declined/expired/withdrawn) | NEW |
| friendship | account_a, account_b (정렬 쌍 UNIQUE), status(active/ended), source_meeting_id | MODIFY (생성 조건 변경) |
| contact_exchange_consent | friendship_id, account_id, consented_at | NEW |

### 3.8 Group / Reunion

상세는 [07-group-reunion.md](07-group-reunion.md).

| Entity | 핵심 속성 | 분류 |
|---|---|---|
| group | origin_meeting_id UNIQUE, status(formed/retention_voting/retained/dissolved) | MODIFY (생성 시점·유지 조건 변경) |
| group_member | group_id, account_id, left_at | MODIFY |
| group_retention_vote | group_id, meeting_id(회차), account_id, decision(retain/decline), decided_at, deadline, UNIQUE(group_id, meeting_id, account_id) (P0-D) | NEW |
| reunion_proposal | group_id, proposer_id, starts_at, ends_at, region_code, activity_codes, waiver_requested, status, terms_digest | NEW |
| reunion_consent | proposal_id, account_id, consent_meeting, consent_waiver, decided_at | NEW |

### 3.9 Safety / Moderation / Notification (횡단)

| Entity | 핵심 속성 | 분류 |
|---|---|---|
| block | blocker_id, blocked_id, created_at. UNIQUE 쌍 | RETAIN |
| report | reporter_id, target_type, target_id, category, detail, status | RETAIN (taxonomy 유지) |
| restriction | account_id, kind, starts_at, ends_at, reason_code | RETAIN |
| inbox_item | account_id, kind, payload(공개 필드만), read_at | RETAIN_WITH_ADAPTER |
| outbox_event | kind, aggregate_id, payload, status, lease_until, attempts | RETAIN |
| operation_receipt | actor_id, operation, idempotency_key, request_digest, result_snapshot, status. UNIQUE(actor_id, operation, idempotency_key) | RETAIN |
| audit_log | actor, action, target, before/after digest, created_at | RETAIN |

## 4. 핵심 제약 (DB 수준)

| ID | 제약 | 강제 지점 |
|---|---|---|
| INV-PP-01 | 활성 team ≤4 (사용자당) | 기존 Formation TX + 카운트 검사 (09 근거) |
| INV-PP-02 | 동시 공개 plan ≤3 (팀당) | plan publish TX에서 team 행 잠금 후 카운트 (02 §2.2) |
| INV-PP-03 | 동일 사용자 겹치는 tentative/confirmed 예약 금지 | EXCLUDE USING gist (account_id WITH =, during WITH &&) WHERE status in (tentative, confirmed) |
| INV-PP-04 | application당 meeting 최대 1 | meeting.application_id UNIQUE |
| INV-PP-05 | consent는 terms_digest 일치 시에만 유효 | consent 행 digest = application.terms_digest CHECK/트리거 |
| INV-PP-06 | 질문 쿼터 ≤3, 답변 1회 | question_quota CHECK + answer.question_id UNIQUE |
| INV-PP-07 | obligation 금액은 10,000원 고정, 서버 도출 | CHECK amount_krw=10000, 클라이언트 금액 입력 금지 |
| INV-PP-08 | 결제·환불 idempotency 중복 실행 금지 | intent/refund idempotency_key UNIQUE + receipt |
| INV-PP-09 | 호감·질문 당사자 외 열람 금지 | RPC 인가 술어 + RLS deny-by-default (08) |
| INV-PP-10 | 채팅 전송은 open 구간·서버 시간 내에만 | chat_message insert RPC 술어 (05 §4) |

전체 불변식 목록과 테스트 연결은 [10-verification-matrix.md](10-verification-matrix.md).

인덱스 설계 요지:

- discovery: `plan(status, starts_at, region_code)` 부분 인덱스
  (published만), 랭킹 정렬 키 포함.
- application: `(target_team_id, status)`, `(applicant_team_id, status)`,
  만료 worker용 `(status, consent_deadline)`, `(status, payment_deadline)`.
- reservation: GiST `(account_id, during)` (EXCLUDE가 생성).
- outbox/inbox: `(status, lease_until)`, `(account_id, read_at)`.
- question/interest: `(meeting_id, recipient_id)` (수신자 조회).

## 5. 삭제·탈퇴·차단·비활성화 시 보존 정책

| 사건 | 처리 | 보존 |
|---|---|---|
| 계정 탈퇴 요청 | status=deletion_pending, 신규 행위 차단, 진행 중 의무(결제·정산·신고 심사)는 종료까지 유지 | 식별정보 삭제 시점·범위는 B9/법률 검토 후 확정 (11 문서). 금전 기록은 pseudonym 참조로 보존 |
| 팀 해체 | team status=dissolved, 공개 plan 자동 closed, 진행 중 application invalidated, 확정 meeting·obligation은 유지 (기존 Q3 원칙 승계) | meeting·정산 기록 보존 |
| 차단 | 상호 탐색 제외, 진행 중 application invalidated, 확정 meeting은 안전 심사 경로로 (02 §4.4, 04 §5) | 차단 행은 해제 후에도 이력 보존, 자동 복원 없음 |
| 계정 제한 | 신규 신청·탐색·질문·채팅 전송 차단. 기존 정산·이의제기·탈퇴 경로는 허용 (기존 restricted 정책 승계) | 제한 이력 보존 |
| 사진 삭제 | profile_photo status=removed, Edge 중계 재인가로 즉시 차단됨을 명시 (08 §3.3) | 인증 원본은 별도 보존 정책 |
| 채팅·질문 종료 | 접근 차단과 물리 삭제를 구분. 보존 기간은 Owner 결정 (11 문서) | 신고 증거는 심사 종료까지 보존 |

## 6. 기존 Entity 분류 요약

RETAIN: account, verification, team, team_member, restriction, audit_log.
MODIFY/ADAPTER 등급은 09 매트릭스가 정본이며 block, report, outbox,
operation_receipt는 그쪽 등급을 따른다.
MODIFY: profile, profile_photo, inbox_item.
NEW이나 기존 개념 승계: friendship, group, group_member, chat_message
(foundation에 실구현이 없어 MODIFY가 아니라 NEW다. 09 매트릭스와 일치).
SUPERSEDE: team_condition_state(단일 행 모델), Round/CandidatePair/Ballot,
Credit/Hold 잔액 모델, balance_wait, Moment/일상 공유 피드.
NEW: plan, plan_version, application, application_consent, meeting,
participant_reservation, 결제·정산 일체, question/answer, interest,
after_request, group_retention_vote, reunion_proposal.

행 단위 근거와 재사용 등급(RETAIN_AS_IS 등)은 09 문서 매트릭스가 정본이다.
