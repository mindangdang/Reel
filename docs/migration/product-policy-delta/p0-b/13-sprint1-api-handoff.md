# P0-B 13. Sprint 1 API 계약 handoff (B-1 산출, SwiftUI 병렬 구현용)

> B-2(Plan, .018)·B-3(Discovery, .019)·D-1(Application/Consent,
> .020)·D-2(Reservation, .021)가 구현할 RPC/DTO/상태/오류 계약을
> SwiftUI(S1-C/E)가 mock으로 병렬 착수할 수 있는 수준으로 고정한다.
> 정책 근거는 레지스트리 §0.3(SD-01/02, Sprint 1 결정 1~11).
> 계약 ID는 08의 PP-C-01~08을 따르고, 이 문서와 08이 충돌하면
> 이 문서의 Sprint 1 확정분이 우선한다. 구현 중 계약 변경이
> 필요하면 이 문서를 같은 PR에서 갱신하고 SwiftUI 담당에게 알린다.

## 1. 공통 규칙

- **Envelope**: 성공 `{"data": {...}}`, 실패는 PostgREST 오류
  (sqlstate PT4xx, message=상세 코드) 또는
  `{"error": {"code": ..., "message": ...}}`. PP-C 코드 매핑 정본은
  migration .017 `reel_private.error_taxonomy` / `pp_c_error_code()`.
  **.022 AUD-S1-05**: `application_create` /
  `application_consent_decide`는 rate bucket 소비 **이후**의
  비즈니스 오류(`INVALID_STATE`/`TERMS_CHANGED`/
  `QUOTA_EXCEEDED`/`RESOURCE_NOT_FOUND`/`ACCOUNT_RESTRICTED`/
  `RATE_LIMITED`)를 envelope로 반환한다(본문 subtransaction
  롤백, bucket 증가는 커밋되어 실패 시도도 durable하게 소모,
  `RATE_LIMITED`는 `retryAfterSeconds` 포함, HTTP status는
  `response.status` GUC로 taxonomy 값). 소비 **이전** 오류
  (검증·actor·replay 인가·create preliminary 자격/digest shed·
  decide 당사자 잠금)는 기존대로 PT sqlstate로 raise하고
  소모하지 않는다. **.023 AUD2-02**: bucket 소비는 상대
  guard/Team/Plan/application 잠금 **이전**이다(create는
  preliminary shed 이후, decide는 잠금 없는 당사자 확인
  이후). 제한된 시도는 상대 잠금에 대기하지 않고 즉시
  `RATE_LIMITED` envelope를 받으며, 존재 비공개(비당사자
  PT404 무소모)와 동시 같은-key replay 무소모는 그대로다.
  클라이언트는 이 두 RPC에서 두 transport를
  모두 처리해야 하며, envelope 오류는 그 시도의 확정된
  비즈니스 실패다(receipt 미저장, 같은 key 재시도는 새 시도로
  다시 소모; 성공 응답 유실 시에만 receipt replay가 무소모로
  복구). Swift `FoundationAPIClient`의 `knownCode`/
  `logicalStatus`에는 `TERMS_CHANGED`·`QUOTA_EXCEEDED`(409)가
  이미 등록돼 있고 `FormationFailure`도 각각 versionConflict/
  planLimitReached로 매핑하므로, envelope 오류는 확정 실패로
  journal이 정리된다(2026-12-26 main `c5ee824` 실측).
- **Idempotency**: 모든 쓰기 RPC는 `p_idempotency_key uuid` 필수.
  receipt scope는 `(principal_id, action, target_id, key)`. 같은
  key·다른 payload는 `PT422 IDEMPOTENCY_KEY_CONFLICT`
  (PP-C `IDEMPOTENCY_CONFLICT`). replay는 현재 인가를 통과할 때만
  envelope를 반환한다.
- **Client journal 슬롯** (action 이름 고정): `plan_create`,
  `plan_update`, `plan_publish`, `plan_approve`, `plan_pause`,
  `plan_close`, `application_create`, `application_consent_decide`,
  `application_withdraw`. unknown outcome은 같은 key·같은 payload로만
  재시도한다 (기존 journal 계약 승계).
- **시각**: 모든 기한 판정은 서버 `clock_timestamp()` 기준, 기한
  정각까지 유효하다 (결정 6). 클라이언트는 서버가 준 deadline
  문자열만 표시하고 자체 계산으로 상태를 바꾸지 않는다.
- **존재 비공개**: 인가 실패·차단·자격 미달 상대는
  `PT404 RESOURCE_NOT_FOUND`(PP-C `NOT_FOUND`)로 통일한다. 상대 개인
  동의 상태, 거절 사유, 차단 사실은 어떤 응답에도 포함하지 않는다.
- **Fence 계약**: `fence_version`(guard와 분리된 `account_fence` 행)은
  차단/해제·사진 공개 토글·사진 상태 변경·동의 변경·자격 상태
  전이에서 전진하는 stale 신호다.
  자격 판정 자체는 항상 guard lock 하에서 재검증하며 fence 일치를
  자격 증거로 쓰지 않는다. 자격 writer는 배타 guard를 먼저 잡는다.
- **Inbox**: Sprint 1 kind(plan/application/consent/reservation/
  meeting) 알림은 `formation_inbox_list/mark_read` →
  `formation_inbox_relation` → `sprint1_inbox_relation` dispatch로
  판정한다. 소유 슬라이스(B-2/D-1/D-2)가 relation 본문을 배선하기
  전까지 목록에 뜨지 않는다(fail-closed).
- **Capability**: 탐색·신청·동의는 `discoveryEligible`(B-1 .017
  투영) 기준이다. `matchingEligible`은 deprecated이며 신규 화면은
  쓰지 않는다. 본인 자격 사유는 `discoveryMissingItems` reason code
  (`PASS_REQUIRED`, `FACE_VERIFICATION_REQUIRED`, `UNDERAGE`,
  `AGE_UNVERIFIED`, `PHOTO_DISCLOSURE_OFF`, `REAL_PHOTO_REQUIRED`,
  `ACCOUNT_RESTRICTED`, `REGISTRATION_INCOMPLETE`,
  `CONSENT_REQUIRED`, `GENDER_UNVERIFIED`, `PROFILE_INCOMPLETE`,
  `ACCESS_REVOKED`)로 표시한다.

## 2. Plan (PP-C-01/02, B-2)

### 상태

- `status`: `draft | published | paused | expired | closed`
- `publicationState` (투영): `draft | awaiting_teammate_approval |
  published | paused | expired | closed`. 양측 승인 전에는
  `published`가 되지 않는다 (결정 1).
- 조건 변경(새 version)은 공개 중 Plan을 즉시 `paused`로 내리고
  승인을 초기화한다. 재공개는 양측 재승인이 필요하다.
- `plan_pause`도 승인을 초기화한다(approval_round 전진). pause 후
  재공개는 양측 재승인+공개 의도가 다시 필요하다. 승인 자체에
  시간 만료는 없다.
- 구간이 지난 Plan은 `expired`로 투영되고 승인·공개가 거부된다.
  소유 팀원의 `plan_update`로 미래 구간을 주면 `draft`로 되살아나며
  승인은 초기화된다. `closed`만 종료 상태다.
- 공개 완성 시점에 활동 코드가 카탈로그에서 폐기됐으면 공개가
  거부된다(`PT409 INVALID_STATE`).

### RPC

| RPC | 입력 | 출력 data | 핵심 규칙 |
|---|---|---|---|
| `plan_create` | `p_team_id, p_activity_codes text[], p_starts_at, p_ends_at, p_region_code, p_anywhere boolean, p_gender_condition jsonb, p_idempotency_key` | Plan DTO | 팀원만. 활동은 카탈로그 코드만(최대 5개), 구간 최소 60분·미래 구간, 지역 필수 (결정 5) |
| `plan_update` | `p_plan_id, p_expected_revision, p_activity_codes, p_starts_at, p_ends_at, p_region_code, p_anywhere, p_gender_condition, p_idempotency_key` | Plan DTO | 새 version 생성, CAS revision 불일치 `PT409 VERSION_CONFLICT`. 공개 중이면 paused+승인 초기화, 진행 중 신청은 재동의 요구 전이 (결정 8, D-1) |
| `plan_publish` | `p_plan_id, p_version_id, p_idempotency_key` | Plan DTO | 요청자 승인+공개 의도(`publishRequestedBy`) 기록. 상대 승인 완료 상태면 이 TX에서 상한 검사 후 published |
| `plan_approve` | `p_plan_id, p_version_id, p_idempotency_key` | Plan DTO | 팀원 승인 기록. 양측 승인+공개 의도 충족 시 상한(팀당 동시 공개 3) 검사 후 published, 초과 `PT409 QUOTA_EXCEEDED`. 공개 의도 없이 양측 승인만으로는 published가 되지 않으며 `publicationState`는 `draft`(또는 `paused`)에 머문다. `awaiting_teammate_approval`은 공개 의도가 있고 양측 승인이 아직 완성되지 않은 상태다 |
| `plan_pause` / `plan_close` | `p_plan_id, p_idempotency_key` | Plan DTO | 팀원 누구나. pause는 노출 중단, close는 종료 |
| `plan_get` / `plan_list_mine` | `p_plan_id` / `p_team_id` | Plan DTO / `{plans: [Plan DTO]}` | 소속 팀원만. 타 팀 Plan 단건 조회는 Discovery 카드로만 |

### Plan DTO

```json
{
  "planId": "uuid", "teamId": "uuid",
  "status": "draft", "publicationState": "awaiting_teammate_approval",
  "revision": 3, "publishRequestedBy": null,
  "version": {
    "versionId": "uuid", "versionNo": 2,
    "activityCodes": ["coffee", "walk"],
    "startsAt": "2026-12-27T18:00:00+09:00",
    "endsAt": "2026-12-27T21:00:00+09:00",
    "regionCode": "마포구", "anywhere": false,
    "genderCondition": {"allowedCompositions": [["female", "female"], ["female", "male"]]},
    "digest": "hex"
  },
  "approvals": [{"accountId": "uuid", "approved": true, "isMe": true}],
  "publishedAt": null, "expiresAt": null
}
```

- `regionCode`는 기존 .011 규칙을 승계한다: `^[가-힣]{1,12}[구시군]$`,
  특별시/광역시 및 서울시 등 광역 코드는 거부하고, `anywhere=true`와
  상호배타다(anywhere면 `regionCode: null`). 지역 카탈로그 RPC는
  없으며 라벨은 코드 자체다.
- 활동 카탈로그는 서버 테이블 `activity_catalog`(.018 신설)가 정본이며
  카탈로그 RPC 없이 아래 목록을 클라이언트에 고정한다. active 코드만
  허용하고 추가·폐기는 운영자 migration으로만 한다.
  `meal` 식사, `coffee` 카페, `drinks` 술자리, `culture` 문화생활,
  `walk` 산책, `running` 러닝, `picnic` 피크닉, `boardgame` 보드게임,
  `photo` 사진, `performance` 공연, `exercise` 운동, `exhibition` 전시.
- `genderCondition: null` = 제한 없음. `allowedCompositions`는 상대
  팀 PASS 검증 성별 구성(정렬된 multiset, 값 `male|female|other`)의
  허용 집합이며 양측 조건을 모두 충족해야 한다 (결정 3).
- `approvals`는 소속 팀 내부 투영이다. 상대 팀에게는 노출하지 않는다.

## 3. Discovery (PP-C-03/04, B-3)

### RPC

| RPC | 입력 | 출력 data | 핵심 규칙 |
|---|---|---|---|
| `discovery_list` | `p_basis_plan_id, p_cursor text, p_limit int, p_filter jsonb` | `{cards: [...], nextCursor, eligibility}` | 기준 Plan 필수(소유 팀원만, 아니면 PT404). 하드 필터 전수 SQL 술어, 결정적 랭킹 `(score desc, startsAt asc, planId asc)`(score는 응답에 없음), keyset cursor는 서버 서명 opaque 문자열로 기준 Plan·기준 version·필터 해시에 결합된다. 필터·기준이 바뀌거나 cursor가 변조되면 PT422이므로 cursor를 버리고 epoch를 재시작한다. `p_limit` 기본 20, 최대 50으로 clamp, 1 미만 PT422. 선택 필터 `p_filter={activityCodes[], regionCodes[]}`는 hard narrowing(활동 교집합·지역 일치 또는 anywhere)이며 알 수 없는 키·코드·지역 형식은 PT422 |
| `discovery_photo_access` (Edge 경유) | `p_basis_plan_id, p_opponent_plan_id, p_photo_id` | `{photoId, photoKind, issueToken}` (Edge가 service-role 전용 `discovery_photo_resolve`로 토큰을 풀어 바이트+`x-photo-kind` 헤더로 변환) | 발급 시점 하드 필터 전수 재평가. 철회된 사진은 즉시 발급 중단 (결정 9). 인가 실패는 전부 동일 PT404. 저장 경로에는 상대 accountId가 포함되므로 클라이언트에 반환하지 않는다. 서명 URL 금지. Edge URL은 `profile-photo?photoId=&basisPlanId=&opponentPlanId=`이며 두 Plan id가 모두 있어야 탐색 경로다 |

하드 필터: 양 팀 전원 discovery 자격(B-1 투영: PASS+얼굴+19세+
사진공개 ON+실사진 ≥1+제한 제외), 양방향 차단 없음, 공유 구성원
없음, 자기 팀 제외, 확정 예약과 겹치는 Plan 제외(결정 10,
tentative는 제외 사유 아님; 예약 테이블은 D-2 .021이라 B-3은
술어 구조 `discovery_reservation_conflict` 연결점만 두고 D-2가
본문을 교체한다), 성별 양측 hard filter, 양쪽 published·미래,
지역 호환(동일 지역 또는 한쪽 anywhere), Meeting 교집합 미래
60분 이상, 폐기된 활동 코드 제외. 취향은 interests 공개만 하고
랭킹 입력에서 제외한다 (결정 10). 랭킹은 시간 겹침·지역 티어·
활동 교집합의 결정적 가중합이다.

본인 측 자격 미달은 오류가 아니라 `eligibility` 투영으로 온다:
`{eligible, myReasons: [reason code], teammateEligible: bool,
basisReasons: [BASIS_PLAN_NOT_PUBLISHED|BASIS_PLAN_EXPIRED|
TEAM_NOT_ACTIVE]}`. 팀원 상세 사유는 투영하지 않는다. 탐색·사진
발급에는 actor rate limit(PT429 `RATE_LIMITED`)이 있으며 수치는
로컬 임시값으로 정책 승격 대상이 아니다. 사진 발급은 Edge가
최초·최종 재인가로 2회 호출하므로 실효 한도는 그 절반이다.
인가 실패한 사진 probing은 존재 오라클 방지를 위해 quota를
소모하지 않는다.

### 카드 DTO

```json
{
  "planId": "uuid", "planVersionId": "uuid", "teamId": "uuid",
  "activityCodes": ["coffee"], "startsAt": "...", "endsAt": "...",
  "regionCode": "마포구", "anywhere": false,
  "teamIntro": "string",
  "members": [{
    "nickname": "string", "verifiedAge": 23, "verifiedGender": "female",
    "interestIds": ["coffee", "film"],
    "photos": [{"photoId": "uuid", "photoKind": "REAL", "sortOrder": 0}]
  }],
  "termsPreview": {
    "meetingStartsAt": "...", "meetingEndsAt": "...",
    "regionCode": "마포구", "activityCodes": ["coffee"],
    "termsDigest": "hex"
  }
}
```

- `termsPreview`는 신청 확인 화면에 표시할 도출 조건(구간 교집합
  최소 60분, 지역, 활동 교집합; 교집합이 비면 신청 Plan 활동)과
  그 digest다. 신청 시 이 digest를 그대로 제출해야 신청자 명시
  동의로 인정된다 (결정 2). 도출 정본은 .019
  `reel_private.meeting_terms(신청 version, 상대 version)`이며
  D-1은 재도출하지 않고 이 함수를 호출해 snapshot을 저장한다.
- 카드에 상대 accountId, 개인 동의 상태, 차단 여부는 없다.
  `members[].photos`의 AI 사진은 `photoKind`로 반드시 표시한다.

## 4. Application / Consent / Reservation (PP-C-05~08, D-1/D-2)

D-1 (.020)·D-2 (.021) 구현 확정본이다. 전원 동의 완료 시 임시
예약을 원자적으로 획득해 `payment_pending`으로 전이하고, 획득
실패(자원 충돌·FIFO 대기·자격 상실·잔여 15분 미달) 시
`consent_complete` 대기에 머문다. 대기 중 `reservation`은
`null`이고 상대 투영은 `consent_in_progress`로, 충돌 사실과
상대는 공개하지 않는다.

### 상태

- 내부 상태: `applied → consenting → consent_complete →
  payment_pending` + 종료 `declined | withdrawn | expired |
  invalidated`, 재동의 요구는 `reconsent_required` (결정 8).
  `payment_failed`는 Sprint 2 결제 상태로 D-1에 없다.
- DTO `status` 투영: 종료·기한 경과는 사유·주체 없이 `ended`,
  `payment_pending`은 그대로, `reconsent_required`는 그대로
  (양 팀 모두 새 terms 재동의가 필요하므로 구분이 필요하다),
  그 외 `applied | consenting | consent_complete`(예약 대기
  포함)는 전부 `consenting`으로 보인다. applied/consenting
  구분과 예약 충돌 대기는 상대에게 드러나지 않는다 (결정 6).
- **상대 팀 투영** `projectionStatus`:
  `consent_in_progress | payment_pending | ended`.
  개인별 동의 여부는 상대에게 절대 노출하지 않는다.
- 자기 팀 투영은 자기 팀원 동의 진행이 정확하고, 상대 팀은
  집계(`opponentConsent: pending|complete`, 양쪽 모두 현재
  digest에 동의했을 때만 complete)만 보인다. 상대 accountId는
  DTO·알림 어디에도 없다.
- 동의 기한 `min(application_created_at + 24h, meetingStartsAt)`,
  정각 포함(서버 clock 기준). 기한 경과 신청은 조회·결정·동일
  pair 재신청 시점에 `expired`로 물질화되고, 목록에서는 논리
  투영으로 `ended`로 보인다. 나머지 물질화와 consent_complete
  대기 상한 만료는 D-2 worker 몫이다.
- `payment_pending`은 임시 예약 획득 상태이며 최종 확정 표현을
  금지한다. Sprint 1 종점이고 Sprint 2 결제 인계 상태다.

### RPC

| RPC | 입력 | 출력 data | 핵심 규칙 |
|---|---|---|---|
| `application_create` | `p_my_plan_id, p_opponent_plan_id, p_terms_digest, p_idempotency_key` | Application DTO | 팀원 1인 신청 가능, 신청 행위=신청자 명시 동의 행 동시 기록. 신청 시점 `discovery_pair_eligible` 재검증, 자격 실패는 전부 동일 `RESOURCE_NOT_FOUND`(stale 카드·차단·사진 공개 철회 구분 불가; preliminary shed는 PT404 raise, 잠금 후 재검증 실패는 .022 envelope). digest 불일치 `TERMS_CHANGED`(preliminary는 PT409 raise, 잠금 후는 envelope). 팀당 활성 발신 최대 10(수신·종료·기한 경과 제외, 잠금 TX 보장), 초과 envelope `QUOTA_EXCEEDED` (결정 7). 대칭·동방향 중복은 후순위 envelope `INVALID_STATE` (결정 8) |
| `application_consent_decide` | `p_application_id, p_decision consent\|decline\|withdraw, p_terms_digest, p_idempotency_key` | Application DTO | 당사자 4인 개인 동의. consent는 현재 digest만 유효, 구 digest envelope `TERMS_CHANGED`. decline/withdraw는 종료 행위라 digest를 강제하지 않는다. 4명 도달 시 `consent_complete` 전이 + D-2 예약 hook 호출(대기 투영은 consent_in_progress). 결제 대기 진입 후 철회 불가 envelope `INVALID_STATE`. 제한 계정은 consent 불가(envelope `ACCOUNT_RESTRICTED`)·decline/withdraw 가능 |
| `application_withdraw` | `p_application_id, p_idempotency_key` | Application DTO | 신청 팀원 누구나 (결정 8), 상대 팀은 `PT403`(거절은 decide의 decline). 이미 철회된 신청 재호출은 멱등 성공 |
| `application_get` / `application_list_mine` | `p_application_id` / `p_direction outgoing\|incoming` | Application DTO / `{applications: [...]}` 최신순 최대 100 | 당사 팀원만, 그 외 존재 숨김 `PT404`, 투영 규칙 적용 |
| `application_photo_access` | `p_application_id, p_photo_id` | `{photoId, photoKind, issueToken}` | 상대 팀원 사진만. 활성 신청 + 사진 공개 ON + 차단 없음 재평가, 실패는 전부 동일 `PT404`. profile-photo Edge `?photoId=&applicationId=` 중계 전용, storage 경로는 클라이언트에 노출되지 않는다 |
| `application_safety_block` / `application_safety_report` | `p_application_id, p_slot a\|b, p_idempotency_key` / `+ p_reason_code, p_statement` | safety DTO | DTO `opponentMembers[].slot`로 상대를 지목한다. accountId는 서버 내부에서만 변환되고 클라이언트에 노출되지 않는다. 차단 시 진행 중 신청은 `invalidated`로 종료된다 |

### Application DTO

```json
{
  "applicationId": "uuid",
  "direction": "outgoing",
  "status": "consenting",
  "projectionStatus": "consent_in_progress",
  "myPlanId": "uuid",
  "opponentPlanId": "uuid",
  "terms": {
    "meetingStartsAt": "...", "meetingEndsAt": "...",
    "regionCode": "마포구", "activityCodes": ["coffee"],
    "termsDigest": "hex"
  },
  "consentDeadline": "...",
  "myTeamConsent": [{"accountId": "uuid", "isMe": true, "decision": "consent"}],
  "opponentMembers": [{"slot": "a", "nickname": "...", "verifiedAge": 25,
    "verifiedGender": "female",
    "photos": [{"photoId": "uuid", "photoKind": "REAL", "sortOrder": 0}]}],
  "opponentConsent": "pending",
  "reservation": null,
  "revision": 1,
  "createdAt": "..."
}
```

- 예약 획득 시 `reservation: {"state": "tentative",
  "acquiredAt": "...", "paymentDeadline": "..."}`.
  `paymentDeadline = min(acquiredAt + 1시간, meetingStartsAt)`이며
  획득 시 잔여 15분 미달이면 획득하지 않는다 (결정 4).
- consent_complete 대기 상한은
  `min(consentCompletedAt + 24시간, meetingStartsAt - 15분)`이고
  초과 시 종료된다 (결정 7). 대기 중 결제 시계는 시작되지 않는다.
- FIFO는 예약 자원이 충돌하는 신청 사이에서만 엄격하다. 독립
  예약은 전역 FIFO로 차단하지 않는다 (결정 11).
- venue는 Sprint 1 동의 대상이 아니며 terms에 포함하지 않는다
  (결정 11).
- Plan 조건 변경 시 진행 중 신청은 새 terms 재도출 후
  `reconsent_required`로 전이하고 기존 동의는 무효다. 동일
  조건으로 되돌려 digest가 같아져도 consent generation이
  올라가 전원 재동의가 필요하다. 원래 동의 기한은 유지(새
  시작 시각으로 상한)된다. 동의는 양 Plan이 snapshot version
  으로 공개 중이고 성별 hard filter를 만족할 때만 기록된다.
  조건 변경으로 미공개 상태인 동안 동의는 `PT409`이며, 재공개
  후 기한 내 재동의로 유지된다.
- DTO `revision`은 공개 전이(생성·재동의 요구·종료·D-2
  payment_pending)에서만 증가한다. 개인 동의로는 증가하지
  않으므로 동의 타이밍이 새지 않는다. `opponentMembers`의
  사진 참조는 사진 공개 OFF 즉시 사라진다.
- Plan pause/close, 팀 해체, 당사자 간 차단은 진행 중 신청을
  `invalidated`로 종료한다. 차단 해제는 복원하지 않는다.
- **.022 P2-2 종료/차단 DTO 축소**: 종료·동의 기한 경과·당사자
  차단·팀 해체 상태의 DTO는 결과 전용이다 — 필드 집합은
  유지하되 `opponentMembers: []`, `myTeamConsent: []`,
  `terms: null`, `opponentPlanId: null`,
  `opponentConsent: null`, `consentDeadline: null`,
  `reservation: null`이고 `status`/`projectionStatus`는
  `ended`다. 클라이언트 DTO 타입은 이 필드들의 null/빈 값을
  허용해야 한다. idempotency replay도 현재 인가(신청 잠금 +
  계정 상태)를 재검사하고 축소된 현재 투영을 반환한다.
- 사진 공개 동의는 미팅 상대에 대한 프로필 사진 공개 동의다
  (결정 9 명확화 2026-12-25). OFF 즉시 Discovery/Application
  사진 인가가 회수되고 신규 신청이 차단되지만, 진행 중 신청은
  유지되며 동의도 계속할 수 있다. Formation 관계(유효 초대·
  현재 팀원) 사진 인가는 OFF와 무관하게 유지되고, 중첩 관계는
  유효한 독립 인가로 접근할 수 있으나 차단·계정 안전 제한이
  우선한다. verification originals는 어떤 관계에서도 비공개다.
  SwiftUI 설정 라벨은 ‘미팅 상대에게 프로필 사진 공개’다.
- 알림 kind는 `application`(received/created/decided),
  `consent`(consent_complete/reconsent_required),
  `reservation`(reservation.acquired)이며 전부 결과만 담는다.
  acquired 알림은 신청이 활성인 동안만 목록에 뜨고 종료·차단·
  해체 시 회수되며, 종료는 decided 결과만 남는다. 상대 팀원이
  제한 계정이면 동의 완료 자체는 막지 않지만, 예약 획득에서
  제한·차단·Plan 공개/버전·자격(사진 공개 OFF 제외, 결정 9
  명확화)을 재판정해 실패하면 대기한다.

### 오류 enum (상세 코드)

`VALIDATION_FAILED`, `RESOURCE_NOT_FOUND`, `INVALID_STATE`,
`VERSION_CONFLICT`, `TERMS_CHANGED`, `QUOTA_EXCEEDED`,
`RESERVATION_CONFLICT`, `RATE_LIMITED`, `IDEMPOTENCY_KEY_CONFLICT`,
`PASS_REQUIRED`, `FACE_VERIFICATION_REQUIRED`, `PHOTO_REQUIRED`,
`ACCOUNT_RESTRICTED`, `REGISTRATION_INCOMPLETE`, `UNAUTHENTICATED`.
PP-C 코드 변환은 .017 taxonomy가 정본이다.

### D-2 확정 계약 (Reservation/worker, .021)

- **획득 TX**: 전원 동의 완료 TX 안에서 4인 guard 정렬 잠금 →
  Team → Plan → application 순서로, 제한 계정·차단·팀 해체·Plan
  공개/버전·성별 hard filter·활동 카탈로그·자격(PASS/얼굴/19세/
  실사진/동의, 사진 공개 OFF는 제외)을 재판정한 뒤 FIFO와 구간
  겹침을 검사하고 `application_reservation` 1행 +
  `participant_reservation` 4행(account_id 순) +
  `payment_pending` 전이(revision 증가) + reservation 알림을
  원자적으로 기록한다. 실패는 오류가 아니라
  `consent_complete` 대기다. 동일 사용자 구간은 `[start, end)`
  EXCLUDE(btree_gist) 제약이 최종 방어선이며, 인접 구간은
  겹치지 않는다. hosted Supabase btree_gist 가용성은
  NOT_VERIFIED이고, 확장 불가 시 fallback은 전 writer가 같은
  guard 잠금+구간 검사 프로토콜을 따르는 것이다(.021 주석).
- **FIFO**: 자원 충돌(당사자 교집합 + 구간 겹침)하는 선행
  `consent_complete` 대기자(`consent_complete_at, id` 순)가
  있으면 획득하지 않는다. 독립 신청은 전역 FIFO로 차단하지
  않는다. 대기 상한을 이미 지난 대기자는 논리 만료로 FIFO를
  막지 않으며, 자격 상실로 대기 중인 선행자도 대기 상한까지는
  FIFO 순서를 유지한다.
- **기한**: `paymentDeadline = min(acquiredAt + 1시간,
  meetingStartsAt)`, 획득 시 잔여 15분 이상을 재판정한다(미달이면
  대기). 대기 상한은 `min(consentCompletedAt + 24시간,
  meetingStartsAt - 15분)`이며 상한 정각은 아직 획득 가능하고
  초과 시 worker가 `expired`로 종료한다. 결제 기한 정각도
  유효하고 초과 시 worker가 예약 해제와 함께 종료한다. 모든
  종료는 사유·주체 없이 `ended`/decided 결과만 공개한다.
- **해제 cascade**: 철회·거절(결제 대기 진입 전), Plan 변경
  재동의 요구, Plan pause/close, 차단, 팀 해체, worker 만료는
  같은 TX에서 tentative 예약을 해제한다(멱등). 만료됐으나
  worker가 아직 해제하지 않은 tentative는 타 신청이 기회적으로
  해제할 수 없고 충돌로 대기한다.
- **Discovery**: 확정(confirmed) 예약과 겹치는 Plan만 제외하고
  tentative는 제외 사유가 아니다(결정 10).
- **Worker** (service-role 전용, 클라이언트 호출 불가):
  `reservation_worker_candidates(limit, workerId, leaseSeconds)`
  가 lease를 claim하고, `reservation_worker_process(
  applicationId, workerId)`가 신청 단위 TX로 만료(동의 기한·
  대기 상한·결제 기한) 또는 FIFO 승격을 수행한다.
  `reservation_worker_run(limit, workerId)`는 단일 TX 배치
  편의 함수다. 중복 worker·stale lease·재호출은 precondition
  재확인으로 no-op이며, 만료 처리가 승격보다 먼저다. 운영
  전제는 짧은 주기(1분 이하 권장) 실행이다. worker가 돌기
  전까지 기한 경과 신청은 직전 투영을 유지한다.
- **오류**: 획득 실패는 사용자 오류로 노출하지 않는다. worker
  입력 검증은 `PT422 VALIDATION_FAILED`, 없는 신청은
  `PT404 RESOURCE_NOT_FOUND`이며, `PT409 RESERVATION_CONFLICT`
  taxonomy 행은 예약 충돌을 표면화하는 후속 계약용으로 유지한다.

### Sprint 2 결제 인계 계약

- **진입 조건**: `payment_pending` + tentative 예약 1건(당사자
  4인 구간 동일) + `paymentDeadline`이 결제 창의 유일한
  기한이다. 결제 시점에 제한 계정·차단을 다시 판정한다(획득 후
  제한은 Sprint 1 worker가 해제하지 않는다). Sprint 2는 이 상태에서 개인별 obligation을 만들고,
  전원 결제 완료 TX에서 같은 예약 행을 confirmed로 승격한다
  (새 행 금지, 구간 동일성 유지).
- **tentative ≠ confirmed**: `payment_pending`과
  `reservation.state='tentative'`를 최종 확정으로 표현하지
  않는다. confirmed 전이는 Sprint 2 결제 완료만 만든다.
- **지연 PG 승인 처분은 미해결이다.** `paymentDeadline` 경과 후
  도착한 PG 승인의 처분(확정/환불/심사)은 Owner 결정 전이며,
  Sprint 1 worker는 기한 경과 시 신청을 종료하고 예약을
  해제한다. Sprint 2는 이 미해결 분기를 임의 확정하지 말고,
  결정이 나기 전에는 기한 후 승인분을 확정으로 승격하지
  않는다.
- **worker 운영 전제**: 결제 도입 시에도 만료 worker 주기와
  PG webhook 경합(결제 완료 vs 만료)은 application 행 잠금이
  승자를 정하고, 확정되지 않은 결제분은 환불 경로로 보낸다
  (INV-PP-13). 실제 PG 연동·피해팀 지급은 법률·PG 검토와 별도
  승인 전까지 금지다.

## 5. Mock fixture 케이스 (SwiftUI 병렬 구현용)

각 케이스는 위 DTO 형태 그대로의 JSON fixture로 만든다.

1. Plan draft → awaiting_teammate_approval → published 전이
2. 공개 상한 초과 `QUOTA_EXCEEDED`
3. Discovery 카드 3종: REAL만 / REAL+AI 표시 / 성별 조건 있음
4. Discovery 빈 결과, cursor 다음 페이지, stale 카드 신청 시
   `RESOURCE_NOT_FOUND`
5. 신청 확인 termsPreview → create 성공 / digest 불일치
   `TERMS_CHANGED`
6. 동의 진행: 자기 팀 1/2, 상대 pending → 전원 동의 →
   payment_pending(tentative, paymentDeadline 표시)
7. 예약 충돌 대기: projectionStatus는 consent_in_progress 유지
8. 상대 거절/만료: `ended` 결과만, 사유 없음
9. Plan 변경 재동의 요구: reconsent_required, 새 terms 표시
10. 자격 미달: discoveryMissingItems 사유별 안내

## 6. 로컬 스택 연결

- `bash infrastructure/foundation/local.sh start` 후
  `bash infrastructure/foundation/local.sh reset`,
  검증은 `bash infrastructure/foundation/local.sh test`
  (B-1/B-2/B-3/D-1/D-2 스위트 `tests/sprint1-b1-db.mjs`,
  `tests/plan-db.mjs`, `tests/discovery-db.mjs`,
  `tests/application-db.mjs`, `tests/reservation-db.mjs`,
  `tests/hardening-db.mjs`(.022/.023), `tests/sprint1-journey-db.mjs`,
  실스택 HTTP 여정
  `tests/sprint1-http.mjs`(HTTP 스위트 구간, journey-db보다 앞),
  worker 드라이버 단위 테스트 `tests/reservation-worker.test.mjs`
  포함)와
  `bash infrastructure/foundation/local.sh upgrade-sprint1-d2`
  (.020→.021),
  `bash infrastructure/foundation/local.sh upgrade-sprint1-hardening`
  (.021→.022),
  `bash infrastructure/foundation/local.sh upgrade-sprint1-aud2`
  (.022→.023).
- RPC는 PostgREST `/rest/v1/rpc/<name>`에 authenticated JWT로
  호출한다. 사진은 profile-photo Edge 중계만 허용한다
  (Discovery `?photoId=&basisPlanId=&opponentPlanId=`,
  Application `?photoId=&applicationId=`, 관계 혼합 금지).
- Reservation worker 드라이버는
  `infrastructure/foundation/reservation-worker.ts`(포트 +
  runOnce/loop), 실행 진입점은
  `reservation-worker-run.mjs --once|--loop`(env로 URL/service-role
  키 주입, 구조화 JSON 로그)다. 한 run은 claim chunk를 총
  시간 상한(`--max-drain-ms`)까지 drain하고, loop 주기는
  start-to-start deadline scheduling
  (`sleep = max(0, interval - elapsed)`)이며, claim chunk는
  신청당 예산(`--per-application-budget-ms`, 기본 250ms) 기준
  lease 안에 들어야 한다. .023 AUD2-04부터 상한은 claim/
  process 호출마다 검사하는 deadline이고 chunk는 남은
  예산으로 크기를 정하며 RPC 1건은 `--rpc-timeout-ms`
  (기본 15s)로 제한되어 run 벽시계는 최대
  max-drain + rpc-timeout이다. deadline에 걸린 미시도 claim은
  `deferred`로 보고되고 같은 workerId의 다음 run이 lease를
  회수한다. 서버 claim은 phase별 quota(결제 만료/대기 상한
  만료/동의 만료/promote 각 `floor(limit/4)` + 회전 remainder
  slot 후 phase 순서 backfill, AUD2-03)와 promote 시도
  회전(`last_worker_attempt_at` 정렬)으로 starvation을 막고,
  충돌 신청 간 strict FIFO 획득 규칙은 그대로다. 외부
  스케줄러 등록은 이 저장소 범위 밖이며 연결 지점과 60초 이하
  주기 전제는 `infrastructure/foundation/README.md`
  "Reservation worker" 절이 정본이다.
- B-2 병합 시점에 Plan DTO·오류 enum·mock fixture를 확정본으로
  교체하고, D-1/D-2 병합 시점에 Application/Reservation 계약을
  확정본으로 교체한다.
