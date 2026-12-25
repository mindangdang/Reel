# P0-B 08. API, Security and Client Contracts

> 정책 근거: 승인 50개 전체 (P0-C 갱신). 기존 C-01~C-71 계약과의 관계는
> PP-TD-14 처분(신규 ID 신설)을 따른다. 의미가 바뀐 계약은 새 ID를
> 부여하고 구 ID의 supersede 기록은 P0-C에서 확정한다.

## 1. 계약 공통 규칙

모든 PP-C 계약은 아래 공통 규칙을 따른다. 계약별 표는 차이만 기록한다.

- **Principal**: `anon` / `authenticated`(가입 미확정) / `user`(가입
  확정) / `user+eligible`(PASS+얼굴+제한 없음) / `operator`(aal2) /
  `worker`(서버 전용) / `provider-webhook`(서명 검증).
- **Idempotency**: 모든 쓰기 계약은 클라이언트 idempotency key를
  필수로 받는다. scope는 실제 receipt PK 기준
  `(principal_id, action, target_id, idempotency_key)`이며 (P0-D)
  operation_receipt에 request_digest와 결과 snapshot을 기록한다.
  같은 key·다른 digest는 `IDEMPOTENCY_CONFLICT` 오류다. replay는
  현재 인가 술어를 통과한 경우에만 envelope를 반환하고, 아니면
  존재 비공개 오류 또는 현재 투영으로 교체한다.
- **Transaction**: 계약별 TX 경계는 03 §4.3 표를 따르고, lock order는
  03 §7.1 통합 순서를 단일 정본으로 따른다 (P0-D: §4.1 인용 폐기).
  기한 판정은 잠금 획득 후 `clock_timestamp()`로 재판정한다.
- **Error taxonomy**: `UNAUTHENTICATED`, `FORBIDDEN`(존재 비공개와
  동일 응답), `NOT_FOUND`(존재 비공개), `VALIDATION`,
  `STATE_CONFLICT`(전이 불가), `RESERVATION_CONFLICT`,
  `QUOTA_EXCEEDED`, `RATE_LIMITED`, `IDEMPOTENCY_CONFLICT`,
  `POLICY_NOT_DECIDED`(미결정 분기 비활성), `PROVIDER_UNKNOWN`
  (결과 불명, 재조회 필요). 오류 응답에 상대 개인 정보·거절 사유·
  차단 사실을 포함하지 않는다. 기존 PT sqlstate/message 쌍과의
  매핑은 migration .017의 `reel_private.error_taxonomy` 테이블과
  `pp_c_error_code()`가 정본이며, 상세 코드(PASS_REQUIRED 등)는
  envelope message에 보존한다 (Sprint 1 B-1).
- **Retry**: `STATE_CONFLICT`·`RESERVATION_CONFLICT`는 상태 재조회 후
  판단한다. 네트워크 실패·timeout은 같은 idempotency key로 재시도한다.
  클라이언트 journal이 unknown outcome을 복구한다 (기존 패턴 승계).
- **Side effects**: 알림은 outbox 경유만 허용한다. push 실패가
  정책 기한에 영향을 주지 않는다. inbox commit과 push dispatch는
  분리된 사실이다.
- **Audit**: 금전·판정·안전 관련 전이는 audit_log에 기록한다.

## 2. 계약 카탈로그

| ID | 계약 | Principal | 핵심 입력 → 출력 | 인가 술어 / precondition | TX·lock |
|---|---|---|---|---|---|
| PP-C-01 | plan.create / plan.update | user (팀원) | team_id, 활동·구간·지역 → plan_version | 팀원 자격, 구간 미래 | plan 행 |
| PP-C-02 | plan.publish / pause / close | user+eligible (팀원) | plan_id → status | 공개 상한 3, 팀원 양쪽 공개 승인. 사진 동의 OFF는 탐색 제외 사유이지 공개 차단 사유가 아님 | team→plan (03 §5.1) |
| PP-C-03 | discovery.list | user+eligible | 기준 plan_id, cursor, 필터 → Plan 카드 목록 | §3.1 하드 필터 전부, 성별 hard filter 상호 조건 | 읽기 전용, epoch snapshot |
| PP-C-04 | discovery.photo_issue | user+eligible | 기준 plan_id, 상대 plan_id, photo_id → 사진 바이트 (Edge 중계, `x-photo-kind` 헤더) | 탐색 인가 관계 유효, 하드 필터 전수 재평가, AI 표시 메타데이터 포함 (P0-D) | Edge, 발급 기록 |
| PP-C-05 | application.create | user+eligible (팀원 1인) | 내 plan, 상대 plan → application | 신청 시점 재검증 전부 (02 §4.1) | team→plan→application |
| PP-C-06 | application.consent | user+eligible (당사자 4인) | application_id, terms_digest → 상태 | digest 일치, 기한 내, 차단 없음 | guard→team→plan→application→reservation (03 §7.1) |
| PP-C-07 | application.decline / withdraw | user (당사자, 제한 중에도 허용) | application_id → 종료 상태 | 당사자 자격. 사유 입력 없음. 확정 전 취소도 이 계약으로 수행 (P0-D) | guard→application |
| PP-C-08 | application.get | user (당사 팀원) | application_id → 팀 단위 투영 | 상대 개인 동의 상태 비공개 투영 | 읽기 전용 |
| PP-C-09 | payment.intent_create | user (obligation 본인) | obligation_id, idempotency key → providerRef | payment_pending, 기한 내, 본인 obligation, obligation status=due (P0-D) | application→obligation |
| PP-C-10 | payment.webhook | provider-webhook | 서명 검증 이벤트 → inbox 기록 | 서명·timestamp·event dedupe, 금액·통화 일치 | guard→application→obligation→inbox (03 §7.1) |
| PP-C-11 | payment.status | user (본인) | obligation_id → 상태 | 본인만. 타인에게는 결제 진행 중/완료의 이진 상태만 투영하고 인원수·개인 상태는 공개하지 않음 | 읽기 전용 |
| PP-C-12 | meeting.cancel | user (참가자) | meeting_id, 사유 코드 → 취소/심사 상태 | 확정 후 취소 규칙 (04 §5). 확정 전 취소는 PP-C-07 | application→meeting→reservation→obligation |
| PP-C-13 | question.send | user (참가자) | meeting_id, recipient_id, body, key → question | 확정 후, 상대 팀원 수신자, 쿼터<3, 차단 없음, 내용 제한 | guard→meeting→quota→question |
| PP-C-14 | question.answer | user (수신자) | question_id, kind, body/media → answer | 답변 1회, 당사자 전용. 미디어는 reserve(question_id+답변자+key 결합)→업로드→finalize 원자 결합, 발급은 당사자 재인가 Edge 중계만 (P0-D) | question→answer |
| PP-C-15 | question.list | user (당사자) | meeting_id → 내 질문·답변 | asker/recipient 본인만 | 읽기 전용 |
| PP-C-16 | chat.send / chat.list | user (참가자) | room_id, body → message | 서버 시간 open 구간, 차단·제한 없음 | chat_room |
| PP-C-17 | attendance.checkin | user (참가자) | meeting_id, 좌표(일시 처리) → 증거 결과 | 체크인 창, 원본 좌표 미저장 | evidence |
| PP-C-18 | attendance.confirm_counterpart | user (참가자) | meeting_id, 대상, 참석 여부 → 증거 | 상대 팀원 대상만 | evidence |
| PP-C-19 | interest.send / withdraw | user (참가자) | meeting_id, recipient_id → 상태 | 쌍 기준 활성화 시각 경과, Meeting 종료 후 7일(`interest_closes_at`) 이내 (OD-B5 A, 06 §3.1) | interest 쌍 잠금 |
| PP-C-20 | interest.list | user (수신자) | meeting_id → 나에게 온 호감 | 수신자 본인만, 제3자 비공개 | 읽기 전용 |
| PP-C-21 | after.request / accept / decline | user (상호 호감 쌍) | meeting_id, 상대 → 상태 | mutual 성립, 명시 수락만 성립 | after_request |
| PP-C-22 | friendship.contact_consent | user (friendship 당사자) | friendship_id → 동의 상태 | 양쪽 동의 시에만 연락처 공개 | friendship |
| PP-C-23 | group.retention_vote | user (구성원) | group_id, meeting_id(회차), retain/decline → 결과 | 투표 기한 내, 결과만 공개 (P0-D 회차 식별) | group |
| PP-C-24 | reunion.propose / consent | user (구성원) | group_id, snapshot, waiver 동의 → 상태 | 전원 동의, 예약 충돌 검사, 충돌 시 consent_complete 대기 (P0-D) | guard→group→reunion_proposal→reservation→obligation (03 §7.1) |
| PP-C-25 | safety.report / block | user | 대상, category → 접수 | 기존 taxonomy, 차단 cascade fence | safety fence |
| PP-C-26 | operator.adjudicate | operator (aal2) | case_id, 판정 → 확정 | 심사 권한, 감사 기록 필수 | settlement_case |
| PP-C-27 | worker.expire / settle / reconcile | worker | 대상 행 claim → 전이 | lease + precondition 재확인 | 03 §5.6 |

기존 계약과의 관계 요지: Formation·인증·안전 계약(C-01~C-26 중
해당분)은 유지, 조건·라운드·투표·크레딧 계약(C-20, C-27, C-30,
C-54~C-57 등)은 PP-C 계약으로 대체됐고 확정 대응표는 [../06-contract-supersession.md](../06-contract-supersession.md)다.

## 3. 인가 설계

### 3.1 RLS, grants, SECURITY DEFINER

- 모든 도메인 테이블 RLS 활성화, 정책은 deny-by-default.
  클라이언트 역할(anon/authenticated)에 테이블 직접 SELECT/INSERT/
  UPDATE/DELETE grant를 주지 않는다.
- 실제 foundation 구조는 RLS enable + CREATE POLICY 0건 +
  스키마 revoke + SECURITY DEFINER RPC 인가다 (09 §1).
  신규 테이블도 RLS 정책 술어에 의존하지 않고 같은 구조를 따른다.
  FORCE ROW LEVEL SECURITY 부재로 소유자 role이 우회한다는 점은
  worker 권한 설계 시 명시한다.
- 쓰기·읽기 모두 SECURITY DEFINER RPC를 경유한다. 함수는
  `search_path`를 고정하고, 소유자 권한 남용을 막기 위해 함수 내부에서
  `auth.uid()` 기반 술어를 명시 검사한다.
- service_role은 Edge/worker 전용이며 클라이언트에 노출하지 않는다.
- Realtime은 invalidation 신호만 보내고 행 데이터를 싣지 않는다.

### 3.2 IDOR/BOLA와 존재 비공개

- 모든 계약은 객체 ID와 함께 호출자 자격을 검사한다. 자격 없는
  객체 접근은 `NOT_FOUND`와 동일한 응답을 반환해 존재 여부를
  숨긴다.
- 목록 계약은 호출자 범위(내 팀, 내 Meeting, 내 질문)로만 조회한다.
  전체 열거가 가능한 계약을 만들지 않는다.
- 탐색 목록은 하드 필터를 통과한 Plan만 반환하므로 열거로 차단
  상대·자격 미달 팀을 알아낼 수 없다.

### 3.3 사진 인가 분리

| 사진 종류 | 저장 | 발급 조건 |
|---|---|---|
| 인증·얼굴 확인 원본 | 비공개 버킷, 별도 경로 | 어떤 사용자 관계에도 발급 금지. 운영 심사(aal2)만 |
| 실제 프로필 사진 | 비공개 버킷 | 본인, 팀 형성 관계, 탐색 인가 관계, Meeting 참가자 |
| AI 생성 프로필 사진 | 비공개 버킷, photo_kind 표시 | 위와 동일 + 표시 메타데이터 필수 동반 |
| 일상 공유형 답변 미디어 | 비공개 버킷, 별도 경로 | 질문 당사자만 (05 §3.2) |

- 기본 발급 방식은 기존 `profile-photo` Edge의 바이트 중계 +
  다중 재인가다. 클라이언트에 storage URL을 발급하지 않는다.
  서명 URL 방식은 발급 후 철회가 불가능해 당사자 전용 인가와
  양립하지 않으므로 채택하지 않는다. 중계가 불가능한 표면에서만
  짧은 수명(제안 5분)의 서명 URL을 예외로 검토하고, 만료까지
  잔존함을 계약에 명시한다.
- 차단 발생 시 상대 사진 발급을 즉시 중단한다. 클라이언트 캐시는
  차단·계정 전환 시 전체 삭제한다 (기존 TD-014 승계).

### 3.4 도메인별 인가 요지

- 질문·답변: 당사자 전용 (05 §2.4). 팀원 열람 금지.
- 호감: 수신자 전용 공개 (06 §3.2). 발신 사실의 제3자 공개 금지.
- 채팅: 서버 시간 기반 개폐 (05 §4.2). UI 숨김 계약 금지.
- 결제 webhook: 서명 검증 + timestamp + event dedupe (04 §8).
  검증 실패 이벤트는 상태 전이에 사용하지 않는다.
- 차단 이후 stale response: fence_version 확인(03 §6)과 캐시 삭제로
  차단 전 스냅샷의 재사용을 막는다.

### 3.5 개인정보 최소 수집·보존

- 정확한 GPS 원본 미저장, 지역 코드만 저장 (탐색·Plan).
- 전화번호·정확 위치·질문 본문을 로그·분석 이벤트에 넣지 않는다.
- 보존 기간 수치는 OD-B8 결정 후 설정값으로 적용한다.

## 4. 알림 종류와 공개 필드 (PP-TD-11)

| 종류 | 수신자 | payload 공개 필드 |
|---|---|---|
| application_received | 상대 팀 전원 | 팀 소개, Plan 요약 (개인 동의 상태 없음) |
| application_decided | 양 팀 전원 | 결과만 (거절자·사유 없음) |
| payment_deadline | 미결제 본인 | 기한 시각 |
| meeting_confirmed | 참가자 4인 | 시간·지역 |
| question_received | 수신자 본인 | 존재 알림만 (본문 없음) |
| chat_opened | 참가자 4인 | 개방 사실 |
| interest_received | 수신자 본인 | 존재 알림만 (발신자는 앱 내 조회) |
| after_requested / decided | 상대 본인 | 결과 |
| group_retention | 구성원 4인 | 투표 요청·결과만 |
| settlement_decided | 본인 | 본인 정산 결과 |

## 5. SwiftUI 클라이언트 계약

디자인 정본은 `ios/` SwiftUI 구현이다. Expo/RN 디자인을 신규 기준으로
사용하지 않는다. 아래는 화면·상태 구조의 재사용 구분이며, 실제
코드 근거는 09 문서 조사 결과를 따른다.

실제 코드 조사 결과:

- 서버 연결분: 온보딩·팀 형성은 foundation RPC 실연결
  (`ios/Reel/Networking/FoundationOnboardingAPI.swift`,
  `FormationAPI.swift` 1,244줄, `FoundationAPIClient.swift`).
  DTO는 `Decodable, Sendable`, 상태 enum은 미지 값 처리 패턴
  (`FormationStateEnum`)을 쓴다. 신규 도메인 DTO는 같은 패턴으로 신설한다.
- 데모분: 후보·투표·방·채팅·일상은 `MeetService` 프로토콜
  (`ios/Reel/Match/MeetService.swift`) 뒤에 있으며 구현체는 데모와
  미연결(Release `notConnected`)뿐이다. 채팅 UI(`ios/Reel/Room/`,
  ChatComposer/ChatMedia/ChatOutbox/ChatTheme)는 디자인 자산으로
  재사용하되 서버 연결·DTO·journal 연동은 신규다.
- journal: `MutationJournal.swift`의 슬롯 규약, 계정 네임스페이스,
  HMAC 다이제스트, fail-closed, dispatch registry를 신규 mutation에
  확장한다. 클라이언트 TTL 없음(RTD-02 연동).
- 세션: `SessionFoundation.swift`의 Keychain 저장, refresh
  single-flight, generation 펜싱을 유지한다.
- 디자인: 토큰·컴포넌트는 `OnboardingKit.swift`와 `ChatTheme.swift`에
  분산돼 있다. 신규 화면은 이 둘을 기준으로 하며 `ios/` 외부 디자인
  지침을 참조하지 않는다.

- 신규 화면·상태: Plan 등록·공개 관리, 탐색 목록·상세, 신청·동의
  진행, 결제 대기·결제, 질문 작성·답변(일상 공유형 포함), 임시 채팅,
  참석 체크인, 호감·애프터, Group 유지 투표·재만남 제안.
- 클라이언트 상태 원칙: 서버 상태가 정본이며, mutation은 journal에
  기록해 unknown outcome을 복구한다. 동의·결제·호감 같은 당사자
  전용 정보는 계정 전환·차단 시 캐시를 삭제한다.
- 웹 표면은 가입·체험·초대 범위로 제한한다 (PP-OD-23).
  탐색·신청·결제 계약을 웹에 열지 않는다.

## 6. 투영·발급·cascade 세부 계약

- **신청 투영**: 상대 팀에게는 applied와 consenting을 구분하지 않고
  "동의 진행 중"으로만 투영한다. 상대 팀원 1명 이상의 동의 사실이
  드러나지 않는다. 거절과 만료는 결과만 통지하되, 통지 시점으로
  구분될 수 있음을 계약에 명시한다. 정책(PP-OD-07-S1)은 개인·사유
  비공개이며 시점 구분까지 막는다고 주장하지 않는다.
- **사진 발급 술어**: PP-C-04는 발급 시점에 하드 필터 전부
  (자격, 사진 동의, 차단, 공유 구성원, 성별 상호 조건, Plan 공개
  상태)를 재평가한다. 필터 미통과 팀의 사진은 plan_id/photo_id를
  알아도 발급되지 않는다. 사진 동의 철회·Plan 종료 시 재발급을
  중단하고, 클라이언트는 동의 철회 통지를 받으면 캐시를 삭제한다.
  탐색 열람과 사진 발급에는 rate limit을 적용한다(수치는 P2 확정).
- **Realtime 인가**: invalidation 채널은 사용자별 inbox 채널만
  구독할 수 있다. Meeting 단위 broadcast 채널로 질문·호감 발생
  시점을 전파하지 않는다.
- **Safety cascade 실행 모델**: (P0-D) safety fence는 account_guard
  epoch와 분리한 별도 fence_version으로 둔다. epoch 증가는 기존
  inbox/outbox 인가를 무효화하므로 fence로 재사용하지 않는다.
  차단 TX는 fence_version 증가와 cascade 작업 outbox 기록까지만
  원자적으로 수행한다. 차단·신고 진입 인가는 FK-backed 관계 집합
  (활성 application 상대, Meeting 참가자, 질문 당사자, Group
  구성원, Friendship 상대, 기존 팀 파트너)으로 판정해 존재
  오라클 없이 신규 관계를 수용한다. 모든 읽기 계약
  (question.list, interest.list, chat.list 포함) 술어에 차단 검사를
  명시해 cascade 완료 전 열람 공백을 없앤다. 신청
  무효화, Group 해소, Friendship 종료, 채팅·질문 차단은 각 도메인
  전이 함수가 worker로 멱등하게 실행하며, 부분 실패는 재시도로
  복구한다. cascade 완료 전에도 인가 술어(차단 검사)가 신규 행위를
  즉시 막으므로 안전 공백은 없다.
- **제한·탈퇴·해체 후 접근**: Meeting 참가자 자격을 기준으로
  obligation·환불 상태·이의제기·정산 결과에 접근한다. 팀 해체나
  계정 제한이 이 접근을 막지 않는다. 제한 계정이 동의·결제 단계에
  있으면 신청은 만료로 종료하고 상대에게 결과만 통지하며,
  제한 자체를 귀책으로 취급하지 않는다.
- **추가 계약**: PP-C-28 meeting.venue_set, PP-C-29
  settlement.appeal(이의제기 접수), PP-C-30 refund.status,
  PP-C-31 direct_chat.send/list, PP-C-32 group.get /
  reunion.decline·withdraw, PP-C-33 safety.unblock,
  PP-C-34 account.deletion·restriction appeal 경로.
  (P0-D 판정) A 동결 차단: PP-C-28(venue 동의 범위), PP-C-29
  (이의 기간 상태머신), PP-C-32 중 reunion.decline·withdraw.
  B 단계 착수 전 상세화(entry condition): PP-C-31(P6 전),
  PP-C-33(P3 전), PP-C-34(P1 종료 전). C 구현 시 결정:
  PP-C-30(공개 필드는 B 수준 고정), PP-C-32 중 group.get.
  PP-C-28·33·34의 Phase 배정은 06 §4.10.1에 명시한다.
  운영자 계약 PP-C-26은 취소 심사, 참석 판정 확정, 신고 처분,
  대사 해소를 포함한다.
- **알림 종류 추가**: payment_failed, cancel_review_decided,
  adjudication_provisional, appeal_decided, refund_completed,
  group_dissolved, reunion_proposed.
