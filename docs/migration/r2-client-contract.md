# R2-E 클라이언트 소비 계약 (R2-E-0)

> 기준선: main `261a681` (PR #96 병합, 2026-12-22). R1·R2-0·R2-A/B/C/D
> `LOCAL_COMPLETE` 전제. 이 문서는 **R2-E local consumption contract**이며
> 공식 B4 전체 동결, 공식 B6 완료, Gate 2/3 GO, R2 전체 완료가 아니다.
> 실제 SwiftUI 구현은 R2-E-1이며 구현 순서는
> [r2-client-implementation-handoff.md](r2-client-implementation-handoff.md)를
> 따른다.
>
> 정본 우선순위: 최신 Owner Decision(D/Q/OD) >
> [01_PRODUCT_SPEC.md](01_PRODUCT_SPEC.md) ·
> [03_TARGET_ARCHITECTURE.md](03_TARGET_ARCHITECTURE.md) >
> [r2-implementation-handoff.md](r2-implementation-handoff.md) >
> 이 문서. 구현이 존재한다는 이유만으로 그 동작을 제품 정본으로 승격하지
> 않는다. R2-E Owner Decision Q1~Q7(2026-12-22 확정, 이하 "R2-E Q1~Q7" —
> 2026-12-20 Q1~Q13·R1 Q1~Q6·R2 Q1~Q7과 별개 집합)은 §6·§7에 확정
> 기록으로 반영했다. 정책 확정과 구현 완료는 구분한다: backend 수정이
> 필요한 Q5·Q6은 R2-E-0b 선행 Slice로 분리했고(구현 handoff §6), 완료
> 전까지 해당 동작은 현행 거부·현행 인가를 유지한다.

## 0. Preflight와 범위

- PR #96 병합 확인: merged, head `e82a6ed`, base `a5f1bd5`(PR #95 ios
  채팅방·팀 사진·끝난 초대·팀·알림함 포함), 병합 커밋 `261a681`.
  R2-D `LOCAL_COMPLETE`는 이 병합으로 성립하며, SAFE-R2D-08 P1 이관 수용이
  병합 조건이었다.
- R2-D 독립 검토: head `5c6ad21`에서 suppressed dispatch 오라클 P1을 찾아
  전진 migration `.014`로 수정, CI 집계 16/16(단 upgrade-r2d·safety-http
  직접 실행 증거는 SAFE-R2D-01로 NOT_RUN 이관), R2-D 소유 미해결 P0/P1 = 0
  (이관 P1 SAFE-R2D-08 제외). migration `.001`~`.014` 보존.
- 미해결 이관 전수: ID 체계 48건 중 최초 미해결 38건(INV-R2A 14,
  TEAM-R2B 6, COND-R2C 6, SAFE-R2D 12), RESOLVED/FIXED 10건. R2-E
  Q1~Q7 확정으로 4건이 RESOLVED로 닫혀 미해결은 34건이다(§7·§8.2).
  P1 3건(INV-R2A-01, INV-R2A-02, SAFE-R2D-08), 나머지 P2, P0 없음.
- 기존 SwiftUI: R2 관련 화면 28개가 있으나 전부 Demo/local이며 R2 backend
  RPC를 호출하는 Swift 코드는 없다. 실제 연동은 DEBUG 전용 로컬 온보딩(R1)
  뿐이고 표준 루트와 분리돼 있다. 화면 존재가 계약 준수를 뜻하지 않으며,
  불일치는 §2.3과 handoff 문서에 처분한다. `ios/` 디자인 정본(OD-17)은
  유지한다.

### 0.1 SAFE-R2D-08 (P1 이관, Gate blocker)

미가입 번호로 보낸 phone 초대(`target_account=null`)는 block cascade에
잡히지 않는다. 대상이 7일 토큰 수명 안에 그 번호로 가입한 뒤 차단하면,
차단 중에도 resend/reissue 또는 지연된 worker dispatch가 SMS를 보낼 수
있고(dispatch 검사가 `target_account` 존재를 전제), unblock 후 원래
토큰으로 respond가 성공해 초대가 부활한다. 이는 R2 Q5-B의 "해제해도
종료된 초대·대기·팀은 자동 복원하지 않는다"와 결과적으로 충돌하는 예외
경로다(종료된 적이 없으므로 복원이 아니라 존속).

- 근본 해소는 canonical verified phone identity(Gate 2/R8)이며
  INV-R2A-01(초대 secret 키 생산 보관·회전)·INV-R2A-02(canonical phone)와
  결합된다. secret-key 전화 재해석 부분 수정은 unblock 부활 경로를 남기고
  block 시점 종료용 새 safety Edge 표면이 필요해 R2-D에서 반쪽 구현하지
  않았다.
- **실 SMS 활성화와 Gate 2 주장을 차단한다. 해결 전 실제 provider 연결
  금지.** R2-E 로컬 구현 자체는 차단하지 않으나, 클라이언트 문구는 "차단하면
  모든 초대가 종료된다"고 무조건 보장하면 안 된다.
- 반영 위치: 이 절, [decision-register §12](phase2b/domain-model/decision-register.md),
  [06_EXECUTION_ROADMAP Gate 2](06_EXECUTION_ROADMAP.md),
  [provider-integration-inventory](provider-integration-inventory.md) 초대 SMS 행.

### 0.2 Suppressed invitation dispatch masking 잔여 위험

알려진 차단 회원 앞 phone 초대는 suppressed-open으로 저장되고 dispatch
투영이 정상 worker 지연을 흉내 낸다(5초간 `queued`, 이후 `sent`). 이는
**완전한 timing side-channel 제거가 아니다**: 실제 worker 커밋이 5초
창보다 유의미하게 빠르거나 느리면 초대자가 dispatch 전이 시점을 관측해
차단 여부를 추론할 수 있다. Gate 2/R8 검증 항목으로 유지하며, 실제 worker
지연 분포가 정해지는 R8에서 창 적정성을 재검토한다. 클라이언트는 dispatch
상태를 정밀 폴링해 전이 시점을 표시하지 않고 서버 투영 그대로 coarse하게
표시한다(§5).

## 1. API Contract Inventory

소비 표면 총 **48개** = RPC 표면 46개(R1 19 + Formation/Inbox 14 +
Team/Condition 8 + Safety 5; 이 중 TEAM-01/02는 Edge 전용이라 RPC 직접
호출 불가) + Edge 2개(invitation, profile-photo). `.015`의
`safety_team_targets`와 `.016`의 `invite_my_waiting`을 포함한다.
service_role 전용 `profile_photo_attest`는 클라이언트 소비 불가라 제외한다.
핵심 범위 TEAM-01~12·COND-01~03·SAFETY-01~03 중 완전 미구현 **0개**,
부분 구현 3개(§1.4). 근거는 migration `.001`~`.014` 최종 정의와
`infrastructure/foundation/tests/*-{db,http}.mjs` 대조다.

### 1.0 공통 규약

| 항목 | 계약 |
|---|---|
| RPC 전송 | `POST /rest/v1/rpc/<name>`, body는 `p_*` 파라미터명 JSON. GET RPC 없음 |
| 성공 envelope | 항상 `{"data": ...}` (객체 또는 배열) |
| Auth | `authenticated` 롤. anon은 `invite_preview`만. 세션 무효·폐기·ban·익명은 PT401 `UNAUTHENTICATED` |
| Formation 게이트 | 가입 완료 + `accountState=normal` + not revoked. **PASS/얼굴 불요**. 제한 PT403 `ACCOUNT_RESTRICTED`, 미완료 PT403 `REGISTRATION_INCOMPLETE`, revoked/계정 없음 PT404 `RESOURCE_NOT_FOUND`. 예외: 제한 계정의 block/report/team leave·목록·`safety_team_targets`는 R2-E Q6으로 허용되며 `.015`(R2-E-0b, PR #98)에서 구현됐다(§7) |
| Idempotency | 쓰기는 `p_idempotency_key: uuid` 필수(null이면 PT422). scope=(actor, action, target, key). 같은 키+다른 payload는 PT422 `IDEMPOTENCY_KEY_CONFLICT`. 같은 키+같은 payload 재시도는 저장 envelope 또는 **현재 상태 재투영** 반환(부작용 없음) |
| 오류 2형태 | ① raise형: SQLSTATE `PT4xx` + body `message`=오류코드, HTTP status는 PT 뒤 숫자. ② 반환형 envelope: `{"error":{"code","message"[,"retryAfterSeconds"]}}` + 지정 HTTP status. 반환형은 트랜잭션이 커밋돼 rate 소모 등 부작용이 유지된다 |
| 존재 비노출 | 비멤버·해체팀·차단 쌍·타인 배치는 PT404 `RESOURCE_NOT_FOUND` 통일. 차단 사실은 상대에게 확인 불가 |
| Rate limit | 로컬 기술값(정책 아님, PSD-07 미정). 초과 시 반환형 `RATE_LIMITED` 429 + `retryAfterSeconds≥1` |

### 1.1 Formation / Inbox API

전부 POST(Method 열 생략). Auth `formation`=Formation 게이트, `anon`=익명 가능.
Idem `필수`=`p_idempotency_key` 필수.

| API ID | Endpoint | Auth | Request | Response (data) | Nullability·State | Error | Idem | Source |
|---|---|---|---|---|---|---|---|---|
| TEAM-01 | Edge invitation `{action:"create_link",idempotencyKey}` | formation | 위 body만 | Invitation + `linkUrl,linkAvailable,reissueRequired,limitWarning?` | 신규 `linkUrl=<base>#invite_token=<64hex>`, 재시도 `linkUrl=null,linkAvailable=false,reissueRequired=true`. 만료 7일 | 401, PT403, 422, 429, 503 | 필수. RPC 직접 호출 불가(secret 주입), Edge 전용 | `.007` invite_link_create |
| TEAM-02 | Edge invitation `{action:"send_phones",targets:[{phone_e164}] (1–5개),idempotencyKey}` | formation | 국내 01x 또는 +E.164, 중복·본인 번호 거부 | `{inviteBatchId,results:Invitation[] (입력 순서),limitWarning?}` | results dispatch는 `queued`/attempt 1로 균일화(회원 여부·차단 구분 불가) | PT409 `DUPLICATE_REQUEST`(부분 성공 없음)/`INVALID_STATE`, PT422, 429, 503 | 필수, 재시도는 현재 상태 재투영 | `.007`/`.008` invite_send_phones |
| TEAM-03 | rpc/invite_preview | anon | `p_invite_token`(64hex) | `{inviterNickname,state:"valid"\|"expired",isTeamFormationInvite:true,expiresAt}` | 닉네임만 공개 | 반환형 404 `INVITE_INVALID`(무효·취소·소비·차단 통일), 429 | 없음 | `.008` |
| TEAM-04 | rpc/invite_respond | formation | `p_invite_token,p_action:"accept"\|"decline"\|"withdraw",p_idempotency_key` | Acceptance (+`duplicateWaiting?`,`limitWarning?`) | accept→`waiting`(선택 대기 7일), decline→`declined`(별도 기록+초대자 통지, 기존 waiting 유지 — R2-E Q3 확정), withdraw→`withdrawn` | 반환형 404 `INVITE_INVALID`, 410 `INVITE_EXPIRED`, 409 `INVITE_ALREADY_RESPONDED`/`INVALID_STATE`, 422, 429, PT403 | 필수, target=invitation | `.008` |
| TEAM-04 변형 | rpc/invite_respond_member | formation | `p_invitation_id,p_action:"accept"\|"decline",p_idempotency_key` | Acceptance | member_push 초대 전용(인박스 진입), withdraw 불가. decline 의미론은 TEAM-04와 동일(R2-E Q3: 기존 waiting 유지) | 위와 동일 | 필수 | `.008` |
| TEAM-04/08 | rpc/invite_withdraw | formation | `p_acceptance_id,p_idempotency_key` | Acceptance | `waiting`→`withdrawn`. 이미 withdrawn/expired면 성공 재투영 | PT404, 반환형 404, 409 `INVALID_STATE`, 429 | 필수 (respond와 receipt action 공유 — 키 공간 주의) | `.007` |
| TEAM-05 조회 | rpc/invite_batches | formation | `p_invite_batch_id?`(null=전체), `p_limit?` 기본 50·최대 100 clamp | `{batches:Batch[]}` createdAt desc | cursor 없음, 초과분 조회 수단 없음 | PT404, PT403 | 없음 | `.007` |
| TEAM-05 관리 | rpc/invite_manage (cancel 계열) / Edge `{action:"manage",manageAction:"resend"\|"reissue",batchId,invitationId,expectedRevision?,idempotencyKey}` | formation | `p_action:"cancel_invitation"\|"cancel_batch"\|"close_unselected"\|"resend"\|"reissue"`, batch/invitation id, `p_expected_revision?`(null이면 CAS 생략) | `{batches:[Batch],invitation?,linkUrl?,linkAvailable}` | resend/reissue는 secret 주입 때문에 **Edge 전용, RPC 직접 호출 불가**. resend 같은 토큰·3분 간격, reissue 토큰 회전(구 토큰 즉시 무효). 재시도 `linkUrl=null` | PT404, PT409 `VERSION_CONFLICT`/`INVALID_STATE`, 반환형 429 `RATE_LIMITED`/`INVITE_RESEND_TOO_SOON`, PT503 | 필수, canonical에 expectedRevision 포함 — 재시도 시 같은 값 필수 | `.014` 최종본 |
| TEAM-06 | rpc/invite_acceptances | formation | `p_invite_batch_id` | `{acceptances:Acceptance[]}` respondedAt 오름차순 | 상한·pagination 없음, terminal 포함 전체. 조회 시 만료 waiting 지연 전이+통지(부작용 있는 읽기) | PT404, PT403 | 없음 | `.007` |
| TEAM-08 | rpc/invite_wait_status | formation | `p_invite_batch_id` | Acceptance | 수락자 본인만. declined도 반환 | PT404, PT403 | 없음 | `.007` |
| TEAM-08 목록 | rpc/invite_my_waiting | formation | 없음 | `{acceptances:WaitingAcceptance[]}` respondedAt 내림차순 | 수락자 본인의 살아 있는 waiting만. terminal·차단 쌍·닫힌 batch 제외, 빈 목록은 성공(PT404 아님), 상한·pagination 없음. 조회 시 만료 waiting 지연 전이+통지(부작용 있는 읽기). 제한·미성년 계정은 Q6 안전 예외에 포함되지 않아 invite_wait_status/withdraw와 같은 formation 게이트 거부 | PT401, PT403, PT404(revoked) | 없음 | `.016` |
| 사진 | rpc/formation_photo_access | formation | `p_photo_id` | `{objectName}` | **직접 소비 금지** — 바이트는 Edge profile-photo 경유 | PT404 일괄, PT422 | 없음 | `.007` |
| PUSH-02 대체 | rpc/formation_inbox_list | formation | `p_limit?` 기본·최대 100 | `{events:[{eventId,eventType,destinationKind:"invitation"\|"invitation_batch"\|"team",destinationId,createdAt,readAt?}]}` | cursor·unread 필터 없음. 관계 소멸 relation 통지는 제외, termination 통지는 유지. payload 본문 없음 — destination 재조회 구조 | PT403/404 | 없음 | `.013` |
| PUSH-02 대체 | rpc/formation_inbox_mark_read | formation | `p_event_id` | `{read:true}` | 단건만. 이미 읽음이어도 성공 | PT404, 반환형 404(관계 소멸+revoke), PT422 | 없음(멱등) | `.013` |

Inbox eventType 전수: `formation.delivery.member_push`(invitation),
`formation.invitation.accepted|declined|withdrawn|not_selected|selected`
(invitation_batch),
`formation.team.disbanded|profile_updated|condition_saved|condition_approved|condition_rejected`
(team).

### 1.2 Team / Condition / Safety API

| API ID | Endpoint | Auth | Request | Response (data) | Nullability·State | Error | Idem | Source |
|---|---|---|---|---|---|---|---|---|
| TEAM-07 | rpc/team_choose_teammate | formation | `p_invite_batch_id,p_acceptance_id,p_idempotency_key` | `{team:Team,myActiveTeamCount}` | waiting→selected, 다른 waiting 유지(다중 팀). 재시도는 활성+관계 유효 시 Team, 해체·차단·제한 시 Minimal 강등 | PT404, PT409 `INVALID_STATE`(배치 종료·만료·차단·상대 상한 위장), `ALREADY_SELECTED`, `DUPLICATE_TEAM`, `TEAM_LIMIT_REACHED`(본인 4개), PT403 `FORBIDDEN`(상대 formation 불가) | 필수, target=본인 | `.009` |
| TEAM-09 | rpc/my_teams | formation | 없음 | `{teams:[{teamId,state:"active",stage:"active",revision,createdAt,partnerUserRef,partnerSummary,conditionState?,conditionVersion?}],activeCount,limit:4,waitingChoiceCount,waitingSelectionCount}` | 활성 팀만, 최대 4. 조건 미작성 팀은 conditionState/Version=null. `waitingSelectionCount`는 `invite_my_waiting` 목록 길이와 같은 술어(미만료·비차단·batch open)다 | PT403/404 | 없음 | `.011`/`.016` 최종본 |
| TEAM-10 | rpc/team_detail | formation | `p_team_id` | `{team:Team}` | 활성 멤버만. 해체·비멤버·차단은 PT404 | PT404, PT422 | 없음 | `.009` |
| TEAM-11 | rpc/team_profile_save | formation | `p_team_id,p_name(1–12 grapheme),p_intro?(≤30),p_expected_revision(미작성 0),p_idempotency_key` | `{team:Team}` | 양 멤버 편집, 상대에게 profile_updated 통지 | PT404, PT409 `VERSION_CONFLICT`, PT422 | 필수, 재시도는 현재 Team 재투영 | `.011` |
| TEAM-12 | rpc/team_leave | formation | `p_team_id,p_idempotency_key` | `{team:Minimal(disbanded),myActiveTeamCount,preserved:{groupIds:[],appointmentIds:[]}}` | 상대 동의 불요. 이미 해체된 팀 재호출도 성공. preserved 빈 배열은 보존 증거 아님(TEAM-R2B-05). 제한 계정 탈퇴 예외는 R2-E Q6 확정, `.015`에서 구현됨 | PT404 | 필수 | `.009`/`.015` |
| COND-01 | rpc/team_condition_save | formation | `p_team_id,p_expected_base_version(미작성 0),p_schedule{timezone:"Asia/Seoul",days:[{date,hourSlots[0–23]}]},p_activities[≤5·각≤20],p_region_code?,p_anywhere,p_idempotency_key` (days ≤31·총 슬롯 ≤744·오늘~+366일·지난 슬롯 불가·미지 필드 거부·활동 중복 불가·anywhere와 region_code 상호배타) | `{team:Team,condition:Draft,applied:null}` | 매 저장 새 불변 버전, 작성자 자동 승인, `awaiting_peer` 리셋. applied 항상 null(R4 전). 서버는 빈 days·활동 0개 draft도 허용한다(서버 불변조건 아님). UI 최소값(1일·미래 슬롯 1개)은 R2-E Q2 클라이언트 제약이며 작성·저장 화면 제출 전 강제한다. R4 매칭 시작 시 일정 유효성·승인 조건 서버 재검증 | PT404, PT409 `VERSION_CONFLICT`, PT422 | 필수, 재시도는 현재 투영 | `.011` |
| COND-02 | rpc/team_condition_get | formation | `p_team_id` | `{teamId,draft:Draft?,applied:null}` | 미작성 `draft=null`. 지난 슬롯은 반환 복사본에서만 제거 | PT404, PT422 | 없음 | `.011` |
| COND-03 | rpc/team_condition_decide | formation | `p_team_id,p_condition_version_id,p_version,p_decision:"approve"\|"reject",p_idempotency_key` | `{team:Team,condition:Draft,applied:null}` | 상대 승인→`approved`, 반려→`rejected`. 작성자 approve 멱등 성공, 작성자 reject PT409. 동일 version 동일 terminal decision 반복(새 키·같은 키)은 멱등 성공, approval evidence·notification·outbox 중복 없음(R2-E Q7 확정, COND-R2C-03 RESOLVED). 반대 결정 PT409 `INVALID_STATE`, stale version PT409 `VERSION_CONFLICT`(같은 키 replay는 현재 projection 반환으로 예외), 같은 키 다른 payload PT422 `IDEMPOTENCY_KEY_CONFLICT` | PT404, PT409 `VERSION_CONFLICT`/`INVALID_STATE`, PT422 | 필수 | `.011` |
| SAFETY-02 | rpc/safety_block | formation | `p_target_user_ref,p_idempotency_key` | `{block:Block}` | 방향성 차단, 같은 TX에서 쌍 waiting→not_selected, open 초대→cancelled, 활성 팀 해체. 중복 차단 멱등 성공. R2-E Q5 확정: 서버가 인가한 관계의 userRef만 허용하며 `.015`(R2-E-0b)에서 관계 게이트로 교체됐다(클라이언트 진입점도 관계 화면뿐) | PT404(대상 없음·비관계 대상 균일), PT422(본인), 반환형 429(신규 차단만) | 필수, target=상대. 재시도 시 cascade 재실행(heal) | `.013`/`.014` |
| SAFETY-02 | rpc/safety_unblock | formation | `p_target_user_ref,p_idempotency_key` | `{block:Block(unblocked)}` | 해제해도 종료된 초대·대기·팀·승인 복원 없음. `.015`부터 활성 본인 차단이 있을 때만 성공하고 그 외는 균일 PT404다. 단 같은 idempotency key replay는 현재 상태 projection을 반환한다(응답 유실 복원 보존, 존재 oracle 제거, §7.1) | PT404, PT422, 반환형 429(실제 해제 시만) | 필수 | `.014` |
| SAFETY-01 | rpc/safety_report_submit | formation | `p_target_user_ref,p_reason_code,p_context?({team_id}만),p_statement?(1–2000자),p_idempotency_key` | `{report:Report}` | 사유는 R2-E Q1 taxonomy 5종(`rude` 욕설 및 불쾌한 언행 / `fake` 허위 프로필 및 사칭 / `unsafe` 위협 및 안전 문제 / `spam` 광고 및 스팸 / `other` 기타) 중 1개 필수, 상세 설명 선택(`other`는 필수) — 클라이언트 검증 계약이다. **서버는 현재 형식(소문자 시작 1–64자)만 검증하며 taxonomy·other 상세 필수를 강제하지 않는다. 서버 강제는 별도 이관(R-36/B4)**. 신고만으로 차단·해체·제재·대상 통지 없음, 차단과 독립. 첨부·moderation 심사는 후속 범위. statement는 응답·receipt에 미포함 | PT404, PT422, 반환형 429 | 필수, 재시도는 같은 report 현재 상태 | `.013` |
| SAFETY-03 | rpc/safety_blocks_reports | formation | 없음 | `{blocks:[{targetUserRef,nickname?,blockedAt}] 최신 100, reports:Report[] 최신 100}` | 본인이 차단한 사용자의 닉네임 표시 허용(R2-E Q4 확정), 이 projection 한정이며 사진·기타 프로필 정보 없음. 닉네임 허용이 다른 프로필 접근 권한으로 확대되지 않는다. pagination 없음, 신고에 대상·사유·statement 없음 | PT403/404 | 없음 | `.013` |
| SAFETY-03 최소 팀 | rpc/safety_team_targets | formation | 없음 | `{teams:[{teamId,partnerUserRef,partnerNickname}]}` | 본인 활성 팀만, 정확히 3필드. 제한·미성년 계정도 Q6 예외로 조회 가능(일반 my_teams 복구 아님) | PT403/404 | 없음 | `.015` |

### 1.3 R1 소비 API (capability·profile·photo·account)

R2-E가 Home·게이트·사진에 소비하는 R1 API(RPC 19개 + Edge profile-photo 1개, 진단용 foundation_context 별도). 상세 DTO는
[r1-contract-handoff.md](r1-contract-handoff.md)와 migration `.002`~`.004`가
정본이며, 여기서는 R2-E 소비 경계만 고정한다.

| API | 용도 | R2-E 주의 |
|---|---|---|
| rpc/identity_ensure_account, rpc/identity_context | Capability 조회 (`capability_get` 없음) | `formationAllowed`가 Formation 게이트, `matchingEligible`로 게이트 금지. PASS/face는 매칭 게이트 |
| rpc/identity_end_session | 현재 세션 DB 폐기 | Auth 로그아웃은 클라이언트 별도. 이후 stale 응답 폐기(§5) |
| rpc/registration_intent_get, policy_consent_get/record, profile_get/save, interest_catalog, registration_complete | 가입·프로필 | profile revision CAS, PT409 `VERSION_CONFLICT`. 자기신고 age/gender는 타인에게 공개 금지 |
| rpc/candidate_photo_disclosure_set | 후보 사진 공개 설정(기본 ON) | 팀 형성 관계 사진 권한과 분리. OFF는 매칭 차단이지 Formation 차단 아님 |
| rpc/profile_photo_reserve/commit/delete, rpc/profile_photo_access | 본인 사진 생명주기 | `profile_photo_access`의 objectName 직접 소비 금지 |
| Edge profile-photo POST(?photoId=, PNG ≤5MiB) / GET | 사진 업로드·바이트 읽기 | GET은 본인 active 사진, 실패 시 관계 사진 폴백. `photoRef`를 그대로 photoId로 사용. `private, no-store` |
| rpc/account_status_get, account_deletion_prepare/request | 계정 상태·탈퇴 | 제한 계정 안내는 R1 Q6-B. 안전 기능 예외(block/report/team leave)는 R2-E Q6 확정, R2-E-0b 구현 전까지 현행 거부(§7) |
| rpc/foundation_context | 진단용 | 제품 소비 금지 |

### 1.4 NOT_IMPLEMENTED (구현된 것으로 표시 금지)

| ID | 상태 | 대체·비고 |
|---|---|---|
| TEAM-01 `invite_revoke` | 부분 구현 | `invite_manage cancel_invitation/cancel_batch`로 대체 |
| TEAM-10 `teammate_profile` | 부분 구현 | `team_detail` members/partnerProfileSummary로 대체 |
| TEAM-11 `team_profile_get` | 부분 구현 | `team_detail.teamProfile`로 조회 |
| TEAM-13 기존 친구 팀 구성 | NOT_IMPLEMENTED | Friendship 생산자가 R6. 화면 만들지 않음 |
| TEAM-14 연락처 회원 검색, COND-06 개인 조건 | 폐기·NOT_IMPLEMENTED | 호출 금지. 회원 사전 조회 UI 제거(§2.3) |
| IDN-18 AI 사진, IDN-19~21 공개범위·관심사 사람·활동지역 | NOT_IMPLEMENTED/부분 | OD-11 미정, candidate_photo_disclosure_set·interest_catalog로 부분 대체 |
| COND-04/05/07 매칭 시작·라운드·예치 | NOT_IMPLEMENTED | R3/R4. `applied` 항상 null인 이유 |
| SAFETY-04 지인 차단 해시 | NOT_IMPLEMENTED | R4 전 PSD-07 |
| IDN-08 capability_get, IDN-09~15 PASS/얼굴 writer | NOT_IMPLEMENTED | identity_context 대체, passStatus/faceStatus는 읽기만 |
| PUSH-01/03/04, PUSH-02 cursor/unread | NOT_IMPLEMENTED/부분 | formation_inbox가 부분 대체. APNs 등록 API 없음 |
| home_state, deeplink_resolve, settings 등 | NOT_IMPLEMENTED | Home은 my_teams+invite_batches+inbox 조합으로 구성 |

### 1.5 공유 DTO

- **Capability**: `{accountId,authTier,registrationComplete,passStatus,faceStatus,accountState,profileAllowed,formationAllowed,matchingEligible,missingItems[]}` 전 필드 non-null.
- **ProfileSummary 단계별**: preview=`{nickname}`만. waiting/팀 단계=`{nickname?,photoRef?}` + PASS verified일 때만 `age,gender` **키 추가**(미검증 시 null이 아니라 키 부재). terminal=`{nickname?,photoRef:null}`. 팀 단계는 intro/region/interestIds 추가. formation 불가·차단 상대는 필드 null 객체(`{nickname:null,photoRef:null}`)로 강등되며, preview만 전체 null→`INVITE_INVALID`다. 자기신고 age/gender는 타인 요약에 절대 미포함.
- **Invitation**: `{inviteBatchId,invitationId,kind:"link"|"phone",revision,state,targetRef?(link면 null, phone이면 불투명 ref),expiresAt,dispatchState:"queued"|"sent"|"failed",dispatchAttempt,resendAvailableAt?,acceptanceId?,createdAt,respondedAt?}`. state ∈ `open|accepted|declined|cancelled|expired|withdrawn|not_selected|selected`. 전화번호·channel·회원 여부는 미노출.
- **Batch**: `{inviteBatchId,kind,state,revision,invitations[],acceptancesCount,waitingAcceptancesCount(미만료 waiting만),expiresAt?,createdAt,closedAt?}`. state 투영 ∈ `open|closed|cancelled|expired`(DB는 open/closed/cancelled, 나머지는 조회 투영).
- **Acceptance**: `{acceptanceId,inviteBatchId,invitationId,state,revision,respondedAt,waitExpiresAt?,terminalAt?,teamId?,inviterProfileSummary,accepterProfileSummary,counterpartyProfileSummary}` + 조건부 `duplicateWaiting:true`. state ∈ `waiting|declined|withdrawn|expired|not_selected|selected`.
- **WaitingAcceptance** (`.016` 복원 최소 DTO): `{acceptanceId,inviteBatchId,state:"waiting",respondedAt,waitExpiresAt,counterpartyProfileSummary}` 정확히 6필드. counterparty 요약은 `invite_wait_status`의 waiting 단계 공개와 동일하며 invitationId·revision·terminal 필드·본인 요약·계정 ID·토큰·전화번호는 포함하지 않는다.
- **Team**: `{teamId,state:"active",revision,createdAt,sourceBatchId,sourceAcceptanceId,members[2],partnerProfileSummary,teamProfile?,teamCondition?}`. 미작성은 `teamProfile=null`, `teamCondition=null`. Minimal은 두 형태다: 해체 시 `{teamId,state:"disbanded",disbandedAt}`, 차단·제한으로 강등된 활성 팀 재시도 시 `{teamId,state:"active"}`(disbandedAt 없음). 디코더는 둘 다 수용한다.
- **ConditionSummary/Draft**: `{state:"awaiting_peer"|"approved"|"rejected",version,conditionVersionId,authorRef,myDecision,peerDecision}` + Draft는 schedule/activities/regionCode/anywhere/createdAt. 작성자 결정은 항상 approved, 상대 미결정은 null.
- **Safety**: Block=`{targetUserRef,state:"blocked"|"unblocked",blockedAt?}`, Report=`{reportId,state,createdAt}`(상태 전이 writer 없음, 제출 시 `submitted` 고정).
- **limitWarning**: `{limit:4,activeTeamCount}` — 본인 활성 팀 ≥4일 때만 **키 자체가 추가**되는 사전 안내(거부 아님).

## 2. DTO Reconciliation

분류: **ADOPT** 기존 기술 DTO를 local contract로 채택 / **TRANSLATE**
SwiftUI adapter에서 명시 변환 / **BACKEND_FIX_REQUIRED** backend 수정 필요 /
**OWNER_DECISION_REQUIRED** 제품 정책 결정 필요(§7 잔여) / **DEFERRED** 현재
Slice 밖. 불필요한 DTO 변환 계층을 만들지 않는다: backend camelCase DTO를
Swift Codable로 직접 디코딩하는 것이 기본이며, api-catalog의 snake_case
후보 계약은 채택하지 않는다. 공식 B4 동결 시 재검토 대상이다.

### 2.1 항목별 처분

| # | 항목 | 실제 DTO | 카탈로그 후보 | 처분 |
|---|---|---|---|---|
| D-01 | 필드 명명 전반 | camelCase 평탄 DTO | snake_case 래퍼 | ADOPT. 번역층 없음 |
| D-02 | acceptance 상태명 | `waiting` 하나뿐 | `waiting_choice` | ADOPT `waiting`. 카탈로그 명칭 폐기 |
| D-03 | waiting 카운트 | `waitingChoiceCount`(초대자 측 선택 차례) + `waitingSelectionCount`(수락자 측 대기) | waitingChoiceCount만 | ADOPT 둘 다. 둘 다 상한 4에 미산입 |
| D-04 | revision/version 분리 | team.revision(생애주기) / teamProfile.revision(CAS, 미작성 0) / condition.version+conditionVersionId(미작성 base 0) / profile·batch·invitation·acceptance revision 각각 독립 | 단일 revision 전제 | ADOPT 3종 분리. manage expectedRevision은 invitation 지정 시 invitation revision, 미지정 시 batch revision과 대조 |
| D-05 | optional/nullable | 미작성 `teamProfile=null,teamCondition=null,draft=null,applied=null(항상)`. 조건부 키: `limitWarning`(≥4), `duplicateWaiting`, summary age/gender | draft 필수, applied 객체 | ADOPT. Swift DTO는 Optional + 키 부재 허용으로 디코딩 |
| D-06 | verified age/gender null | 타인 요약: 미검증 시 **키 부재**. 본인 profile: 키 존재+null. 자기신고 값은 타인 요약 미포함 | bool/값 전제 | ADOPT. 없으면 숨김, 자기신고로 대체 표시 금지 |
| D-07 | team/condition 미작성 | null로 표현, `awaiting_peer`와 구분 | 미명시 | ADOPT. 미작성 화면과 승인 대기 화면 분리 |
| D-08 | terminal acceptance | `declined\|withdrawn\|expired\|not_selected`. selected는 팀 확정(해체 후 요약 terminal 강등) | waiting/declined 중심 | ADOPT 목록. 표시 정책은 §7 INV-R2A-13 |
| D-09 | active count/limit | my_teams `activeCount+limit:4`, choose/leave `myActiveTeamCount`, limitWarning 조건부 키 | limit_warning{limit} | ADOPT. 상한 판정 정본은 서버, 클라이언트 계산 금지 |
| D-10 | SAFETY projection | blocks `{targetUserRef,nickname?,blockedAt}` 사진 없음, reports `{reportId,state,createdAt}` 대상·사유 없음 | target_summary 전제 | ADOPT 형태. 본인 차단 목록 닉네임은 R2-E Q4로 확정(SAFETY-03 한정). 차단 대상 인가는 Q5 관계 게이트로 R2-E-0b 교체 |
| D-11 | 목록 제한·pagination | batches 기본50·최대100, inbox 최대100, safety 각100, acceptances 무제한, cursor 없음 | cursor 전제 | ADOPT 현행 상한을 화면 전제로 명시. cursor는 DEFERRED(INV-R2A-08, SAFE-R2D-02). 100건 초과 도달 불가 UI를 만들지 않음 |
| D-12 | 초대 발급 재시도 | `linkUrl=null,linkAvailable=false,reissueRequired=true`, 토큰 재노출 없음 | link_url 재반환 전제 | ADOPT. 재발급 UX는 §4·§7 INV-R2A-07 |
| D-13 | 조건 schedule/region | `schedule{timezone,days[{date,hourSlots}]}`, `regionCode+anywhere` 분리, `myDecision/peerDecision` | `dates/hour_slots`, region 객체, `approvals[]` | ADOPT 형태. 최소값·지역은 R2-E Q2 확정: UI 최소 1일·미래 슬롯 1개(Asia/Seoul), 활동 0~5개·각 20자, 지역은 프로필 지역 목록 재사용+anywhere 허용, 서버 상한·draft 정책 유지. 서버 region은 형식 검증만 하며 코드 목록이 없다 |
| D-14 | 오류 코드 붕괴 | `BLOCKED_RELATION/NOT_TEAM_MEMBER/ACCESS_REVOKED/INVITE_EXPIRED(preview)` 등은 `RESOURCE_NOT_FOUND/INVALID_STATE/INVITE_INVALID`로 통일 | 구분 코드 후보 | ADOPT 비노출 매핑(§3). 카탈로그 편차는 B4 동결 시 기록 |
| D-15 | RPC 명칭 | `team_condition_save/decide`, `safety_block`+`safety_unblock`, 단일 `safety_blocks_reports`, `invite_batches`+`invite_manage` 분리 | draft_save/approve, action enum | ADOPT 실제 명칭 |
| D-16 | inbox 투영 | eventType+destinationKind/Id+시각+readAt, 이름·사진 없음, 단건 읽음 | notification_inbox cursor/unread | ADOPT. 표시 문구는 destination 재조회로 합성. 일괄 읽음은 N회 호출 |
| D-17 | dispatch 상태 | phone results 균일화 `queued/1`, 실제 상태는 batch 조회. 억제 초대 5초 masking | dispatch_state | ADOPT. `sent`를 실제 SMS/Push 도달로 표시 금지(INV-R2A-11) |
| D-18 | 팀 사진 | backend 필드 없음 | — | DEFERRED. 기존 팀 사진 UI는 실연동 불가, 계약 확정 전 비활성 |
| D-19 | 날짜 디코딩 | timestamptz ISO8601 문자열, schedule date는 `YYYY-MM-DD`(Asia/Seoul) | — | TRANSLATE. Swift 디코더 날짜 전략을 명시 고정하고 계약 테스트로 pin |
| D-20 | report 상태 전이 | `submitted`만 생산, under_review 등 전이 writer 없음 | 상태 기계 전제 | DEFERRED. UI는 submitted 표시까지만, 전이 추정 금지 |

DTO 형태 자체에 BACKEND_FIX_REQUIRED는 없다: 현행 DTO로 R2-E 구현이
가능하다. 단 R2-E Q5(관계 기반 차단 인가)·Q6(제한 계정 안전 기능 예외)는
DTO가 아닌 인가·capability의 backend 수정을 요구하며, R2-E-0b 선행
Slice로 분리했다(구현 handoff §6). 그 외 서버 측 잔여(TEAM-R2B-06
point-in-time, SAFE-R2D-10/11 등)는 §8 이관으로 소비 측이 우회한다.

### 2.2 상태 명칭 전수

- Batch 투영 `open|closed|cancelled|expired`, Invitation
  `open|accepted|declined|cancelled|expired|withdrawn|not_selected|selected`,
  Acceptance `waiting|declined|withdrawn|expired|not_selected|selected`,
  Team `active|disbanded`, Condition `awaiting_peer|approved|rejected`(+미작성
  null), Block `blocked|unblocked`, Report
  `submitted|under_review|resolved|rejected`, Preview `valid|expired`,
  dispatch `queued|sent|failed`.
- 만료 전이는 지연(lazy) 방식이다: 조회 투영이 먼저 `expired`로 보일 수
  있고 일부 호출이 실제 전이+통지를 수행한다. 클라이언트는 저장 상태를
  추정하지 않고 매번 서버 투영을 표시한다.

### 2.3 기존 SwiftUI 화면과의 불일치 처분

기존 28개 화면은 전부 Demo/local이다. 계약과 어긋나는 지점은 R2-E-1에서
아래대로 처분하며, `ios/` 수정은 R2-E-1 범위다(이 문서는 수정하지 않음).

| 불일치 | 처분 |
|---|---|
| 식별자: 전화번호·토큰·기기 UUID로 사람·초대·팀 지칭 | batch/invitation/acceptance/team ID + userRef 체계로 교체. 전화번호·토큰 원문을 상태·로그에 보관 금지 |
| long-polling형 프로토콜(nextAcceptance 등) | pull RPC + inbox 신호 + 화면 복귀/foreground 재조회로 교체. 폴링 주기는 §4 |
| 회원 사전 조회 UI(member(forPhoneKey:) 사진·나이·지역 표시) | 제거. backend에 조회 API 없고 열거·프라이버시 위반 |
| 호스트/게스트 조건 모델, 승인 화면 부재 | 양쪽 작성·승인/반려 구조로 교체, 승인 대기·거절 상태 화면 신규 |
| 조건 좌표 포함(MeetingPlace 위경도), 시간 슬롯 없음 | regionCode/anywhere + hourSlots로 교체. GPS 전송 시 422 |
| savePlan 즉시 크레딧 예치·"찾는 중" 전이 | 제거. 조건 승인과 매칭 시작·예치는 분리(R3/R4) |
| 종료 사유 구체 단정 문구(6종), `taken` 등 구체 분기 | generic 문구로 교체. 차단·마감·취소 구분 표시 금지 |
| 종료 후 상대 사진 탈색 보존, 알림 사진 보존 | 캐시 무효화 규칙 적용(§5). 회수된 사진 표시 금지 |
| 나이 비옵셔널·내 값 복사 | 옵셔널 모델, 없으면 숨김 |
| inbox 이름·사진 탑재, 일괄 읽음, 회수 알림 보존 | destination 재조회 합성, 단건 읽음 N회, 회수 시 목록에서 제거 |
| 초대 토큰 draft 평문 UserDefaults 보관, path+query 파싱 | fragment 추출 + 본문 제출로 교체, 평문 장기 보관 금지 |
| 차단·신고 진입점이 채팅방(R5) 안에만 존재 | Formation 단계 진입점 신규. 신고 사유는 R2-E Q1 taxonomy 5종과 확정 라벨 사용(Demo 표시 문구는 교체). 차단 진입점은 관계 화면(활성 팀·차단 목록)에서만 제공(Q5) |
| 팀 상한 로컬 판정, 메모리 전용 상태 | 서버 activeCount 정본 + hydration으로 교체 |

## 3. Error and Retry Contract

실제 오류 코드 29종(401~503). 이 중 `PASS_REQUIRED`/`FACE_VERIFICATION_REQUIRED`/`CANDIDATE_PHOTO_DISCLOSURE_REQUIRED`/`CONSENT_REQUIRED`/`PHOTO_REQUIRED` 5종은 현재 공개 RPC에서 도달 경로가 없어(matching 게이트 전용) 표에서 개별 매핑하지 않고 allowlist에만 포함한다. `INTERNAL`은 Edge 내부 오류로 generic 처리한다. 클라이언트는 raise형 body `message`와 반환형
`error.code`를 같은 코드 공간으로 정규화한다. 서버 원문·PII는 화면·로그에
노출하지 않는다.

| Server error | UI state | User-visible message | Retryable | Refresh required | Navigation action |
|---|---|---|---|---|---|
| PT401 `UNAUTHENTICATED` | 세션 만료 | "로그인이 만료됐어요" | 재인증 후 1회 | capability 재조회 | 로그인/재인증으로 이동, stale 응답 폐기 |
| PT403 `ACCOUNT_RESTRICTED` | 제한 계정 안내 | 상태 안내 + 탈퇴 요청 경로(R1 Q6-B). 안전 기능(block/report/team leave) 예외는 R2-E Q6으로 `.015`에서 구현돼 이 오류는 일반 Formation에만 반환된다 | 아니오 | account_status 재조회 | 제한 안내 화면. 일반 Formation 진입 차단, 안전 기능 경로만 허용 |
| PT403 `REGISTRATION_INCOMPLETE` | 가입 미완료 | "가입을 먼저 마쳐주세요" | 아니오 | registration_intent 재조회 | 온보딩으로 이동 |
| PT403 `FORBIDDEN` | 상대 진행 불가(generic) | "지금은 진행할 수 없어요" | 아니오 | 관련 목록 재조회 | 현재 화면 유지, 상대 상태 단정 금지 |
| PT403 `PHOTO_REAUTH_REQUIRED`/`REAUTHENTICATION_REQUIRED` | 재인증 필요 | "본인 확인이 필요해요" | 재인증 후 | capability 재조회 | 재인증 흐름 |
| PT404 `RESOURCE_NOT_FOUND` | unavailable | "더 이상 이용할 수 없어요" | 아니오 | 목록·Home 재조회 | 해당 팀·배치 화면 종료 후 목록으로. **오류 화면 아님** |
| 반환형 404 `INVITE_INVALID` | 초대 무효(generic) | "유효하지 않은 초대예요" | 아니오 | 없음 | 미리보기 종료. 사유 구분 표시 금지 |
| 반환형 410 `INVITE_EXPIRED` | 초대 만료 | "초대가 만료됐어요" | 아니오 | 없음 | 새 초대 안내 |
| PT409 `VERSION_CONFLICT` | stale 충돌 | "최신 상태로 새로고침했어요" | 재조회 후 사용자 재시도 | **필수**: 해당 엔티티 재조회 | 화면 유지, 최신 revision으로 입력 재구성. 자동 덮어쓰기 금지 |
| PT409 `INVALID_STATE` | 상태 전이 불가 | "지금은 할 수 없어요" | 아니오(상태 변화 후 가능) | 관련 상태 재조회 | 현재 상태 화면으로 reconcile |
| PT409 `TEAM_LIMIT_REACHED` | 본인 상한 도달 | "팀은 최대 4개까지 만들 수 있어요" | 아니오 | my_teams 재조회 | Home/팀 목록 |
| PT409 `DUPLICATE_TEAM`/`ALREADY_SELECTED`/`DUPLICATE_REQUEST` | 중복 | "이미 진행 중이에요" | 아니오 | 목록 재조회 | 기존 항목으로 이동 가능 |
| 반환형 409 `INVITE_ALREADY_RESPONDED` | 응답 완료 | "이미 응답한 초대예요" | 아니오 | wait_status 재조회 | 현재 acceptance 상태 표시 |
| PT422 `VALIDATION_FAILED` | 입력 오류 | 필드별 안내(서버 원문 미노출) | 입력 수정 후 | 없음 | 화면 유지 |
| PT422 `IDEMPOTENCY_KEY_CONFLICT` | 키 충돌(클라이언트 버그 신호) | "다시 시도해주세요" | **같은 키 재사용 금지**, 새 의도로 재구성 후 새 키 | 상태 재조회로 실제 효과 확인 | 화면 유지. 로그에는 코드만 |
| 반환형 429 `RATE_LIMITED` | 속도 제한 | "잠시 후 다시 시도해주세요" | retryAfterSeconds 이후 사용자 재시도만 | 없음 | 화면 유지. **무한 자동 retry 금지** |
| 반환형 429 `INVITE_RESEND_TOO_SOON` | 재전송 간격 | 남은 시간 안내 | retryAfterSeconds 이후 | batch 재조회 | 화면 유지 |
| PT503/Edge 503 `PROVIDER_UNAVAILABLE` | 일시 불가 | "일시적으로 이용할 수 없어요" | 같은 키로 재시도 가능(unknown outcome 규율) | 상태 재조회 | 화면 유지 |
| 전송 오류·응답 유실(unknown outcome) | 결과 불명 | "결과를 확인 중이에요" | **같은 idempotency key로만** 재시도 | 재시도 응답 또는 조회로 확정 | 화면 유지, 중복 제출 차단 |
| PT409 `CONSENT_VERSION_STALE` | 정책 버전 변경 | 동의 화면 재안내 | 정책 재조회 후 | policy_consent_get | 동의 화면 |
| PT409 `DEMOGRAPHICS_CHANGE_PENDING` | 나이·성별 변경 제한 | "지금은 바꿀 수 없어요" | 아니오 | profile 재조회 | 화면 유지 |
| 그 외/미지 코드 | generic 실패 | "문제가 생겼어요" | 사용자 재시도 | 관련 상태 재조회 | 화면 유지. INTERNAL로 뭉개되 코드 allowlist에 R2 코드 전부 포함 |

필수 조건:

- **차단 여부 직접 노출 금지.** "차단당했어요" 상태·문구를 만들지 않는다.
  차단으로 인한 종료는 generic `not_selected`/`disbanded`/unavailable로만
  표시한다.
- **해체·차단 후 Team detail 404는 unavailable 상태**로 처리한다. 오류
  화면·재시도 버튼을 띄우지 않고 관련 화면을 종료한다.
- **응답 유실과 확정 실패를 구분한다.** 전송 오류·타임아웃·앱 종료는
  unknown outcome이며, 서버가 오류 코드를 반환한 경우만 확정 실패다.
- **Unknown outcome에서는 동일 idempotency key를 유지한다.** 새 키는
  새로운 사용자 의도에만 생성한다. 같은 의도의 재탭·재시도·앱 재실행
  복원은 같은 키를 쓴다(journal slot은 `rpc:entityId` 단위, entityId는
  API별 batch/invitation/acceptance/team/target ID). Owner Decision B
  (2026-12-23): 미확정 의도가 있는 slot에서 payload를 바꾼 재제출은
  새 의도가 아니다 — 원래 의도가 확정(동일 payload 명시 재시도의
  receipt replay, 또는 서버 계약으로 적용/미적용이 증명되는
  RPC별 조정)되기 전에는 새 키 발급과 dispatch를 모두 차단한다.
  재시도의 확정 거절은 원래 의도의 확정이 아니다: capability·
  상태·버전·검증 검사가 서버 receipt 조회보다 먼저 실행될 수
  있어 재시도 거절만으로 journal 항목을 제거하지 않는다(신규
  의도의 확정 거절만 그 의도를 종료한다).
  확정 결과 이후에만 journal 항목을 제거하고 바뀐 payload를 새 의도로
  허용한다. 사진 업로드는 키 없이 바이트 동일성으로 멱등하다.
- **Stale revision 충돌 시 최신 상태를 재조회**한 뒤 사용자 입력과 병합
  여부를 보여준다. 자동 재전송으로 상대 변경을 덮지 않는다.
- **RATE_LIMITED에 무한 자동 retry 금지.** retryAfterSeconds를 존중하고
  재시도는 사용자 행동으로만 한다.
- **인증 만료·계정 전환 시 stale request 결과를 폐기한다.** epoch/generation
  검사로 이전 계정·세션의 늦은 응답이 화면·캐시를 복원하지 못하게 한다.
- 초대 발급 응답 유실은 특수 계약이다: 같은 키 재시도가
  `linkUrl=null,reissueRequired=true`를 반환하면 "링크를 다시 발급해야
  해요" 안내와 명시적 reissue 행동을 제공한다. 토큰을 클라이언트에
  보관해 복원하려 하지 않는다(INV-R2A-07).

## 4. SwiftUI State Model

원칙: **서버 상태를 클라이언트에서 독립적으로 추정하지 않는다.** 화면 상태는
서버 투영의 표시이며, 전이는 mutation 응답 또는 재조회로만 확정한다.
재조회 트리거는 화면 진입, 앱 foreground, inbox 이벤트 수신, mutation
완료, pull-to-refresh다. 폴링이 필요한 대기 화면은 간격을 두고 재조회하되
dispatch 전이 시점을 정밀 표시하지 않는다(§0.2). 각 표의 Server source가
정본이다.

### 4.1 Home

구성 원본: `my_teams` + `invite_batches` + `invite_my_waiting` +
`formation_inbox_list` + `identity_context`. home_state API는 없으므로
클라이언트가 합성하되 각 조각은 서버 투영 그대로다.

| 상태 | 허용 action | 금지 action | Server source | Navigation |
|---|---|---|---|---|
| Loading(최초) | 없음(스켈레톤) | 추정 목록 표시 | 3개 조회 완료 전 | — |
| 활성 Team 없음·대기 없음(empty) | 초대 만들기(링크/전화), 받은 초대 확인 | 팀 화면 진입 | activeCount=0, waitingChoice/SelectionCount=0, open batch 없음 | 초대 생성 화면 |
| 활성 Team 1~4개 | 팀 선택·전환, 팀 상세, 새 초대(상한 미만 시) | 클라이언트 슬롯 생성 | my_teams.teams | 팀 상세 |
| 선택 대기 수락 존재(waitingChoiceCount>0) | 수락자 목록, 팀원 선택 | 자동 선택 | invite_acceptances | 배치 상세 |
| 선택 대기 중(waitingSelectionCount>0) | 대기 상태 확인, 철회 | 팀 확정 표시 | invite_my_waiting | 대기 화면 |

> **RESOLVED (`.016`, 2026-12-23)**: E1b 검증에서 발견한 수락자
> waiting 재발견 공백(`invite_wait_status`는 batchId 요구,
> `invite_batches`는 초대자 전용, `my_teams`는 개수만, 대기 중 inbox
> 이벤트 없음)은 `invite_my_waiting` 목록 projection으로 해소됐다.
> 재실행·재로그인·새 기기·캐시 유실 모두 로컬 캐시 없이 서버 목록이
> 복원의 권위 있는 출처이며, 성공한 빈 목록은 살아 있는 대기가
> 없음을 뜻한다. 클라이언트는 로컬 waiting 캐시를 쓰거나 읽지
> 않고(구버전 캐시 항목은 무시, 계정 삭제 시에만 정리), 목록 조회가
> 일시 실패하면 마지막 서버 투영과 실패·재시도를 표시할 뿐 빈
> 상태나 개수 간격을 만들지 않는다. 철회·선택·만료·차단으로 끝난
> 대기는 다음 성공 목록에서 사라진다. 이 해소가 R2 완료·B4/B6·
> Gate 주장의 근거는 아니다.
| 초대 batch 진행 중 | batch 상세, resend/reissue/cancel | 회원 여부 표시 | invite_batches | 배치 상세 |
| Team 상한 도달(activeCount=4) | 기존 팀 관리, 초대 조회 | 새 팀 선택 시도 유도(limitWarning 안내) | activeCount/limit | 상한 안내 |
| Error(부분 실패) | 재시도, 성공한 조각 표시 | 전체를 empty로 표시 | 조각별 오류 | 화면 유지 |
| Refresh | pull-to-refresh, foreground 재조회 | stale 목록으로 mutation | 재조회 결과로 교체 | 선택 팀은 teamId로 유지, 사라지면 목록으로 |

끝난 초대·팀 행은 my_teams에 없다. inbox termination 이벤트와 terminal
acceptance 조회로 구성하며, 로컬 tombstone만으로 사유를 단정하지 않는다.

### 4.2 Invitation

| 상태 | 허용 action | 금지 action | Server source | Navigation |
|---|---|---|---|---|
| Batch 생성 전 | 링크 발급, 전화 초대(≤5) | 연락처 회원 조회 표시 | — | 생성 화면 |
| Link 발급 완료 | 공유·복사, reissue, cancel | 토큰 평문 장기 보관 | create_link 응답 linkUrl(fragment) | 공유 시트 |
| 발급 응답 유실 | 같은 키 재시도 → reissue 안내 | 새 키로 중복 발급 | reissueRequired=true | 재발급 안내 |
| Phone 발송 중(dispatch queued) | batch 조회, cancel | 회원/비회원 구분 표시, 도달 단정 | invite_batches 투영 | 배치 상세 |
| 발송됨(sent 투영) | resend(3분 간격), reissue, cancel | 실제 SMS 도달 주장 | dispatchState | 배치 상세 |
| 발송 실패(failed) | resend/reissue, cancel | 자동 무한 재전송 | dispatchState | 배치 상세 |
| Invitation preview(valid) | 가입/로그인 후 명시 수락·거절 | 열람만으로 자동 수락 | invite_preview 닉네임만 | 수락 화면 |
| Preview(expired/invalid) | 종료 안내 | 사유 구분(취소·차단 등) | state expired / INVITE_INVALID | 종료 화면 |
| Accept 완료(waiting) | 대기 확인, 철회 | 팀 확정 표시 | invite_respond/invite_my_waiting | 대기 화면 |
| Decline 완료 | 종료 안내 | 같은 링크 재수락 | acceptance declined | 종료 화면 |
| Waiting 보유 중 다른 초대 Decline | 해당 초대만 거절, 기존 waiting 화면 유지 | 기존 waiting 종료로 표시, 대기 만료·선택 권한 변경 표시 | 새 declined 기록+초대자 통지, 기존 waiting 불변(R2-E Q3) | 거절한 초대 종료 안내 후 기존 대기 화면으로 복귀 |
| Waiting selection(초대자) | 수락자 목록·사진·검증 나이/성별 확인, 선택, batch 마감/취소 | 미선택자 사전 통지 표시 | invite_acceptances | 선택 화면 |
| Withdraw 완료 | 종료 안내 | 재수락(새 초대 필요) | acceptance withdrawn | 종료 화면 |
| Teammate 선택 완료 | 팀 상세 이동, 같은 batch에서 추가 선택 | batch 자동 종료 표시 | team_choose_teammate 응답 | 팀 상세 |
| Batch 종료·만료(closed/cancelled/expired) | 이력 조회, 새 초대 | resend/reissue/선택 | batch state 투영 | 이력 화면 |

개별 초대 취소와 이미 수락한 선택 대기 종료는 별도다: cancel_invitation은
open 초대만 취소하고, waiting 종료는 batch 마감·취소 또는 기한 만료로만
된다(Q2-B).

### 4.3 Team

| 상태 | 허용 action | 금지 action | Server source | Navigation |
|---|---|---|---|---|
| 팀 목록 | 전환, 상세 진입 | 로컬 순서·개수 추정 | my_teams | 팀 상세 |
| 팀 상세(활성) | 프로필·조건 조회/편집, 탈퇴, 차단·신고 진입 | 상대 정보 추정 표시 | team_detail | 하위 화면 |
| Team profile 미작성(null) | 최초 작성(name 필수 ≤12, intro ≤30) | 빈 프로필을 작성 완료로 표시 | teamProfile=null, expectedRevision=0 | 작성 화면 |
| Team profile 작성됨 | 수정(CAS revision) | 부분 수정 전송 | teamProfile.revision | 수정 화면 |
| Condition 미작성(draft=null) | 최초 작성 | 승인 대기 표시 | team_condition_get draft=null | 작성 화면 |
| Condition 작성·수정 | 저장(새 버전, 작성자 자동 승인). 제출 전 UI 검증: 최소 1일·미래 슬롯 1개(Asia/Seoul), 활동 0~5개·각 20자, 지역은 프로필 목록 또는 anywhere(R2-E Q2) | 기존 승인 유지 표시, 빈 일정 제출, GPS 전송 | team_condition_save 응답. 서버는 빈 draft도 허용하므로 최소값은 클라이언트 제약이다 | 승인 대기 상태 |
| 상대 승인 대기(awaiting_peer, 내가 작성자) | 수정(새 버전), 대기 표시 | 매칭 시작 표시 | myDecision=approved, peerDecision=null | 팀 상세 |
| 승인 요청 받음(awaiting_peer, 상대 작성) | 승인, 반려. 동일 결정 재탭·응답 유실 재시도는 멱등 성공으로 처리(R2-E Q7) | 승인 철회(개념 없음), 반대 결정으로 덮어쓰기 | peerDecision=approved, myDecision=null | 결정 화면 |
| 양측 승인 완료(approved) | 수정(새 버전으로 리셋) | 자동 매칭 시작·예치 표시(R4) | state=approved | 팀 상세 |
| 반려됨(rejected) | 새 버전 작성 | 같은 버전 재승인 시도 | state=rejected | 작성 화면 |
| Stale version(VERSION_CONFLICT) | 재조회 후 재입력 | 자동 덮어쓰기 | 재조회 투영 | 화면 유지 |
| Team leave 확인 | 탈퇴 실행(상대 동의 불요) | Group·예치 무효화 주장 | team_leave 응답 | Home |
| Unavailable(404) | 목록으로 이동 | 오류 화면·재시도 | team_detail PT404 | 관련 화면 종료, 캐시 정리(§5) |

### 4.4 Safety

| 상태 | 허용 action | 금지 action | Server source | Navigation |
|---|---|---|---|---|
| Block 확인 | 관계 화면(활성 팀 상세 등)에서 차단 실행, 취소 | 관계 없는 userRef 입력·검색으로 차단, 차단 후 복원 약속 | 서버가 제공한 partnerUserRef 등 관계 userRef만 사용(R2-E Q5, 0b 게이트) | 확인 시트 |
| Block 완료 | 관련 화면 종료, 목록 재조회 | 상대에게 차단 사실 표시되는 문구 | safety_block 응답 + 재조회 | Home/목록. 팀·대기·초대 화면 종료 |
| Unblock | 해제 실행 | 기존 팀·대기·조건 복원 표시 | safety_unblock 응답 | 차단 목록. 재형성은 새 초대부터 |
| Report 작성 | Q1 사유 5종 중 1개 필수 선택, 상세 설명 선택(`other`는 필수), team context 제출. 차단과 독립 토글로 묶지 않음 | 대상 통지·즉시 제재 주장, 사유 미선택 제출 | safety_report_submit. 서버 taxonomy 강제는 이관 상태 | 신고 시트 |
| Report 제출 완료 | 본인 상태 조회 | 상태 전이 추정 | report state=submitted | 완료 안내 |
| Own block/report list | 본인이 차단한 상대 닉네임으로 해제 대상 식별(Q4), 차단 해제, 신고 상태 확인 | 사진·기타 프로필 표시(계약에 없음), 100건 초과 조회 시도 | safety_blocks_reports | 목록 화면 |
| 제한 계정에서 진입 | 상태 안내+탈퇴 경로와 함께, 가입 완료 restricted/underage는 최소 projection(본인 활성 팀 teamId·partnerUserRef·partnerNickname)으로 block/report/목록/team leave만 개방(R2-E Q6, 0b `.015` 구현, E1c 연결). domain accountId는 `identity_context` capability로 바인딩하고 Auth UUID와 혼용하지 않는다. 삭제 대기·가입 미완료·철회 세션은 안전 Store를 만들지 않는다 | 일반 Formation 기능 허용, 철회된 세션으로 진입, 일반 Home Store 강제 생성 | `safety_team_targets`·safety RPC·`team_leave`만 성공, 일반 Formation은 PT403 유지 | 제한 안전 화면 / 제한 안내 |

### 4.5 R2-E-1c 소비 기록 (조건·안전, 2026-12-23)

E1c는 위 상태 모델을 실제 SwiftUI 진입점으로 연결한다: 팀 상세 →
조건 작성·조회·승인·반려(`ServerConditionView`), 팀 상대 →
차단·신고, 나 탭 → 차단 목록·해제·내 신고(`ServerSafetyListsView`),
제한 계정 화면 → 최소 안전 기능(`RestrictedSafetyView` +
`RestrictedSafetyStore`, 일반 Home Store 강제 생성 없음). 지역은
프로필 지역과 같은 구·시·군 코드 규칙(`.011`)을 재사용하고
anywhere를 명시 옵션으로 둔다. 신고 진입점은 서버 인가 관계(활성
팀 상대, 제한 안전 대상)로 한정하며 서버 신고 인가보다 넓히지
않는다. 문서·backend 불일치로 보고할 항목은 없었다: 제한 계정
domain accountId는 기존 `identity_context`가 반환하므로 backend
확장 없이 바인딩한다(삭제 대기·revoked는 반환 거부, 안전 기능도
거부 대상). BACKEND_FIX_REQUIRED 신규 없음.

RPC별 journal reconciliation (slot·canonical payload·성공 근거·
미확정 복구·확정 실패/재시도):

| RPC | Slot | Canonical payload | 성공 확인 근거 | 미확정 복구 | 확정 실패·재시도 |
|---|---|---|---|---|---|
| `team_condition_save` | `team_condition_save:<teamId>` | teamId, expectedBaseVersion(미작성 0), 정렬된 schedule, trim된 activities, regionCode/anywhere | 응답 draft(새 version, 작성자 자동 승인) | 동일 payload 재입력·동일 key 재시도(시간 경과로 차단 금지). digest로 식별한 base가 현재 version보다 낮으면 CAS 불가로 reload 조정 종료 | 신규 의도 확정 거절(VERSION_CONFLICT 포함)만 종료+최신 투영 재조회 표시. 재시도 거절은 journal 보존 |
| `team_condition_decide` | `team_condition_decide:<conditionVersionId>` | teamId, conditionVersionId, version, decision | 응답 draft 상태 전이. 동일 terminal decision 반복은 멱등 성공(Q7) | digest로 승인/반려 중 일치하는 결정만 동일 key 재시도. projection만으로 종료 금지 | 반대 결정 INVALID_STATE 등 신규 확정 거절만 종료. 재시도 거절 보존 |
| `safety_block` | `safety_block:<targetUserRef>` | targetUserRef | 응답 block projection + 관계 투영 전수 무효화·재조회 | 동일 key 재시도(replay는 현재 방향 상태만 반환, 관계 부활 없음) | 비인가 대상 균일 PT404 등 신규 확정 거절만 종료. 재시도 거절 보존 |
| `safety_unblock` | `safety_unblock:<targetUserRef>` | targetUserRef | 응답 unblocked projection. 기존 팀·초대·관계 복원 없음 | 동일 key 재시도(replay는 현재 상태 반환) | 본인 차단 없음 PT404 등 신규 확정 거절만 종료. 재시도 거절 보존 |
| `safety_report_submit` | `safety_report_submit:<targetUserRef>:<teamId|self>` | targetUserRef, reason(Q1 5종), teamId?, trim된 statement?(원문은 HMAC digest만 영속) | 응답 report(submitted) + 본인 목록 재조회. 차단과 독립, 자동 차단·통지·제재 없음 | 동일 사유·동일 상세 재입력·동일 key 재시도. 목록 투영으로 종료 금지 | 클라이언트 검증(other 상세 필수·2,000자)은 dispatch 전, 신규 의도만 종료. 재시도 거절 보존 |
| `team_leave`(제한 계정) | `team_leave:<teamId>` (일반 흐름과 동일 slot) | teamId | 응답 minimal team projection + targets 재조회 | 동일 key 재시도(replay 재투영). 일반/제한 상태가 바뀌어도 동일 slot·key | 비멤버 PT404 등 신규 확정 거절만 종료. 재시도 거절 보존 |

미확정 안전 의도(block/unblock/report/제한 leave)는 관계 행이
사라진 뒤에도 journal slot에서 재시도 진입점을 복원한다(적용 후
응답 유실 시 재시도 도달 불가·후속 신규 행동의 replay 무효 성공
방지). 조건 decide slot은 version 단위라 supersede된 미확정
결정이 현재 version 결정을 막지 않는다. SAFE-R2D-08,
INV-R2A-01/02, 신고 서버 taxonomy 강제(R-36/B4), waiting·종료
관계 차단 진입점·신고 관계 게이트(§7.2)는 그대로 이관이다.

### 4.6 R2-E 통합 검토 기록 (2026-12-23)

PR #98/#99/#101/#102/#104/#105/#106 통합 독립 검토(main
`281b1e8` 기준)에서 현재 범위 P0 0건, P1 5건을 찾아 최소
수정했다. backend·migration 변경은 없고 BACKEND_FIX_REQUIRED
신규도 없다.

- **동시 dispatch 배제**: 세션 전환으로 같은 계정의 새
  runner/store가 생겨도 계정+slot 단위 프로세스 registry가
  동일 의도의 동시 dispatch를 거부한다(온보딩 write 포함).
  첫 성공의 journal 종료 + 두 번째 응답 유실이 새 key 중복
  효과로 이어지는 경로를 닫는다.
- **차단·탈퇴 eviction 완전성**: pending-action 차단(teamId
  없음)은 partnerUserRef로 팀을 역추적해 evict하고, waiting
  행은 userRef가 없어 전체를 fail-closed로 비운 뒤 서버
  투영으로 복원한다. 일반 leave도 동일 eviction을 수행하고,
  차단·탈퇴 전 시작된 Home refresh의 늦은 snapshot은
  tombstone으로 팀·인박스 부활이 차단된다. acceptances·조건·
  사진 읽기도 관계 세대 가드로 늦은 부활을 막는다.
- **조건 재입력**: 미확정 조건 저장이 있는 동안 날짜 선택은
  과거·지평선 밖 날짜까지 열려 동일 payload 재입력이
  가능하다(신규 제출의 Q2 최소값은 그대로).
- **팀 상한 도달성**: 활성 팀 4개에서도 초대 만들기·받은
  링크 응답·미확정 create/send 재시도 진입점이 유지되고
  (서버 `limitWarning` 경로), 선택만 상한으로 게이트되며
  사유가 표시된다. 일반 계정 leave 미확정 재시도도 안전
  목록 pending 카드에서 도달 가능하다.

잔여 P2와 기존 이관(SAFE-R2D-08, INV-R2A-01/02, R-36/B4,
RTD-02, §7.2)은 그대로다. 이 기록은 R2 LOCAL_COMPLETE,
B4/B6 완료, Gate GO 선언이 아니며 F-01~F-23 실제 스택
판정은 R2-F에서 수행한다.

## 5. Client Privacy and Lifecycle

- **관계별 사진 조회·표시 범위**는 Q3-B+를 따른다: 링크 미리보기는
  닉네임만, 수락자 목록·선택 대기는 닉네임·실제 프로필 사진·검증
  나이/성별, 팀 형성 후 소개·지역·관심사 추가. 사진 바이트는 Edge
  profile-photo 재인가로만 받고, `photoRef`가 없으면 표시하지 않는다.
  후보 사진 공개 설정과 팀 형성 관계 권한은 분리한다.
- **Verified demographic 정보만 표시한다.** age/gender 키가 없으면 숨기고
  자기신고 값·추정값으로 대체하지 않는다.
- **차단·해체 후 화면·메모리·이미지 캐시 정리**: unavailable(404) 또는
  block 완료 시 해당 관계 화면을 종료하고 상대 사진·프로필 캐시와 로컬
  투영을 폐기한다. 종료된 관계의 사진을 탈색 등으로 계속 표시하지 않는다.
- **로그·analytics 금지 항목**: invite token, 전화번호, report statement,
  사진 바이트, 서버 오류 원문을 기록하지 않는다. 오류 코드는 allowlist
  코드만 남긴다.
- **URL fragment invite token 처리**: 토큰은 fragment(`#invite_token=`)로만
  받고 추출 후 보호된 요청 본문으로만 제출한다. **query parameter로
  이동하지 않으며** path·알림 페이로드·referrer·로그에 남기지 않는다.
  딥링크·인박스 진입은 불투명 ID로 서버 상태를 재조회한다.
- **Account switch/logout 이후 이전 계정 데이터 폐기** (Owner Decision B,
  2026-12-23로 journal 조항 개정): 인증 토큰·팀·초대·인박스·사진
  캐시·딥링크 큐·화면 상태는 전환 시 비운다. 단 결과 불명 mutation의
  idempotency key와 HMAC digest는 인증 세션과 수명을 분리해 계정별
  namespace로 보존한다 — 동일 계정 재로그인·앱 재실행 시 미확정 의도를
  복구하고, 다른 계정은 조회·재사용·재실행할 수 없으며, 자동 재실행은
  금지하고 동일 의도의 명시적 재시도만 기존 key+동일 canonical
  payload를 쓴다. 민감 payload 원문은 영속 저장하지 않는다. journal
  보존 기간은 서버 receipt 보존 정책(RTD-02)과 연계하며, TTL 미확정
  상태에서 임의 만료 후 새 key로 재실행하지 않는다. 확정 결과 확인
  후 항목을 제거하고, 계정 삭제 확정 시에만 journal과 HMAC 키를
  함께 지운다.
- **In-flight response가 종료된 관계 화면을 복원하지 않는다.** epoch 검사와
  엔티티 존재 재확인 후에만 응답을 적용한다.
- **Unblock 이후 기존 Team/acceptance/condition 복원 금지.** 재형성은 새
  초대 절차로만 가능하며 UI도 그렇게 안내한다.
- **차단 목록 닉네임은 SAFETY-03 projection 한정이다(R2-E Q4).** 본인이
  차단한 상대의 닉네임만 해제 식별용으로 표시하며, 사진·소개·지역·검증
  정보 등 다른 프로필 접근으로 확대하지 않는다. 관계 사진·민감정보
  비노출 정책은 그대로다.
- **차단 대상은 서버가 인가한 관계의 userRef만 사용한다(R2-E Q5).**
  클라이언트 필터링으로 인가를 대체하지 않으며, 임의 UUID 입력·검색
  차단 UI를 만들지 않는다.
- **이미 전달된 사진 바이트의 회수 불가능성**을 명시한다(SAFE-R2D-06):
  서버 재인가와 `private, no-store`로 신규 발급은 중단되지만 기기에 이미
  전달된 바이트는 회수할 수 없다. 클라이언트 캐시 purge는 위 정리 규칙으로
  수행하되 완전 회수를 보장한다고 표시하지 않는다.
- Release 빌드에 Demo/fake 성공 경로를 두지 않는다. 로컬 fake dispatch
  성공을 실제 발송으로 표시하지 않는다.

## 6. 확정 정책 요약 (재질문 대상 아님)

- 초대 7일 + 수락 시 별도 선택 대기 7일. 첫 팀 형성 시 타 수락자 미선택
  통지 없음, 배치 마감·만료·취소 종료 시 1회 통지. 재초대는 새 세대(Q1-A).
- 전화 초대도 bearer link 소지자 수락 가능, 전화 인증 일치 강제 없음.
  개별 단일 사용 링크, 재발급 시 구 링크 즉시 무효, 수락 시 계정 바인딩.
  철회 가능, 거절 후 재수락은 새 초대만. 동일 초대자→상대 활성 중복 금지,
  자기·동일 팀 초대는 생성·수락·선택 시점 재검사(Q2-B).
- 토큰 운반 A: URL fragment 전용, 본문 제출, 명시 수락은 인증 요청.
- 단계별 공개 Q3-B+, 검증 나이·성별만 Q7-B, 인증·얼굴 원본 전 단계
  비공개, AI 사진 정책 미결정(연결 금지).
- 팀 프로필 양쪽 편집+revision 충돌 검사, 이름 ≤12자·소개 ≤30자. 조건은
  날짜+1시간 단위 구간·Asia/Seoul, 활동 직접 입력 ≤5개·각 20자, 지역 코드
  또는 anywhere, GPS·목적 필드 제외. 승인/반려 구분, 반려 후 새 버전,
  승인 철회 없음, 수정 시 기존 승인 무효(Q4-A/Q6-B).
- 차단 시 신규 초대·수락·선택 거부, 진행 중 초대·선택 대기 종료, 기존
  2인 팀 자동 해체, 상대 프로필·사진 차단, 해제 시 비복원. 신고만으로
  Formation 제재 없음. 차단 비노출 균일 응답(Q5-B). 단 미가입 번호 초대
  예외는 §0.1 SAFE-R2D-08.
- PASS·얼굴은 매칭 게이트이지 가입·Formation 게이트가 아니다(OD-03).
  후보 사진 공개 기본 ON, OFF면 매칭 시작 불가(R1 Q3-A).
- 활성 팀 최대 4개, 실제 생성 팀만 산입, 동일 구성원 중복 금지·해체 후
  재구성 가능, 자동 만료 없음, 일방 탈퇴 해체, 그룹 종료가 팀을 해체하지
  않음(D-03/Q3).
- 전화 초대 ≤5, 재전송 3분 서버 강제, 연락처 회원 조회 폐기(F-22/F-23).
- 제한·미성년·삭제대기 계정은 상태 안내+일반 기능 거부+탈퇴 요청 경로
  (R1 Q6-B). 단 R2-E Q6으로 제한 계정의 block/report/기존 Team 탈퇴
  예외가 확정돼 R1 Q6-B를 부분 supersede한다(구현은 R2-E-0b, §7).
- R2-E Q1~Q7 확정 요약(2026-12-22, 상세 §7): Q1 신고 taxonomy 5종
  (서버 강제 이관), Q2 조건 UI 최소값·지역 목록, Q3 waiting 중 다른
  초대 거절 시 기존 waiting 유지, Q4 차단 목록 닉네임 허용, Q5 관계
  인가 userRef만 차단 허용(0b), Q6 제한 계정 안전 기능 예외(0b),
  Q7 동일 terminal decision 반복 멱등 성공.

## 7. Owner Decision Closure (R2-E Q1~Q7 확정 기록)

R2-E Owner Decision Q1~Q7은 2026-12-22 확정됐다. 아래 표는 확정 정책과
구현 상태를 구분해 기록한다. 상태 분류: **RESOLVED**(확정 정책과 현재 backend 동작 일치, 클라이언트
연결은 R2-E-1 범위) / **DECISION_RESOLVED_IMPLEMENTATION_PENDING**
(정책 확정, backend 또는 클라이언트 검증 구현 필요) /
**DEFERRED**(후속 Slice) / **OWNER_DECISION_REQUIRED**(추가 결정
필요). 정책 확정만으로 구현 완료를 주장하지 않는다.

| R2-E Q | ID | 확정 정책 | 현재 구현 대조 | 상태 |
|---|---|---|---|---|
| Q1 | SAFE-R2D-03 | 신고 사유 5종(`rude` 욕설 및 불쾌한 언행, `fake` 허위 프로필 및 사칭, `unsafe` 위협 및 안전 문제, `spam` 광고 및 스팸, `other` 기타) 중 1개 필수, 상세 설명 선택(`other` 필수). 신고·차단 독립, 자동 차단·해체·제재 없음. 첨부·moderation 후속 | 서버는 reason 형식만 검증하고 taxonomy·other 상세 필수를 강제하지 않음(`.013` safety_report_submit). 클라이언트 검증으로 계약을 구현하고 서버 allowlist 강제는 R-36/B4로 이관 | DECISION_RESOLVED_IMPLEMENTATION_PENDING (E1-7 클라이언트, 서버 강제 DEFERRED) |
| Q2 | COND-R2C-09 | UI 최소 1일·미래 시간 슬롯 1개(Asia/Seoul), 활동 0~5개·각 최대 20자, 프로필 지역 목록 재사용, anywhere 허용. 서버 상한·validation·draft 정책 유지, R4 시작 시 서버 재검증 | 서버 경계(days ≤31·슬롯 ≤744·+366일·활동 ≤5)와 일치. 빈 days·활동 0개 저장은 서버가 허용하므로 최소값은 UI 제약이며 서버 불변조건이 아님을 명시 | RESOLVED |
| Q3 | INV-R2A-15 | waiting 보유 중 다른 초대 거절 시 별도 declined 기록+초대자 통지, 기존 waiting·만료·선택 권한 불변 | 현행 `formation_respond_internal` decline 경로가 기존 waiting을 조회·변경하지 않음. 확정안과 일치 | RESOLVED |
| Q4 | SAFE-R2D-07 | 본인이 차단한 사용자 닉네임 표시 허용, SAFETY-03 projection 한정, 타 프로필 정보로 확대 금지 | 현행 blocks가 `{targetUserRef,nickname?,blockedAt}`만 반환. 확정안과 일치 | RESOLVED |
| Q5 | SAFE-R2D-09 | 임의 UUID 지식만으로 차단 불가. 서버가 인가한 관계에 근거해 제공한 userRef만 차단 허용. 클라이언트 필터링으로 인가 대체 금지, 존재·닉네임 oracle 방지, 기존 차단 조회·해제와 중복 block/replay 안전성 보존, cascade·비복원 유지 | `.015`(PR #98) 관계 게이트로 교체: 활성 팀 상대·기존 본인 차단·같은 key replay만 허용, 그 외 균일 PT404. waiting·종료 관계 진입점과 신고 관계 게이트는 §7.2 잔여 | RESOLVED (핵심 범위, 잔여 §7.2) |
| Q6 | SAFE-R2D-04, TEAM-R2B-02 | 제한 계정도 block/report/기존 Team 탈퇴 허용. 일반 Formation capability 복구 아님(새 초대·수락·팀 생성·조건 수정·매칭 금지), live session·본인 actor·관계 인가·privacy 유지, 철회 세션 재허용 금지 | `.015`(PR #98) `formation_require_safety` + `safety_team_targets`로 구현, E1c 클라이언트 연결 완료 | RESOLVED |
| Q7 | COND-R2C-03 | 동일 condition version 동일 terminal decision 반복은 멱등 성공. approval evidence·notification·outbox 중복 금지, stale version은 `VERSION_CONFLICT`, 반대 decision은 별개, 같은 키 다른 payload는 conflict, 현재 관계·capability 기반 replay 인가 유지 | 현행 decide와 일치: 동일 결정 반복 멱등 성공, approval 행·outbox 중복 없음, 반대 결정 `INVALID_STATE`, stale `VERSION_CONFLICT`, 같은 키 다른 payload `IDEMPOTENCY_KEY_CONFLICT`. 단서: 새 키 중복 성공 시 receipt/operation 감사 행은 새로 기록되며(approval evidence 아님), 같은 키 replay는 현재 projection을 반환하고 stale 검사를 우회한다. 작성자 reject는 자동 승인과 반대 결정이라 PT409로 유지 | RESOLVED |

### 7.1 R2-E-0b 선행 조건과 관계 인가 범위 (Q5·Q6)

Q5·Q6 구현은 R2-E-1 이전 별도 backend Slice **R2-E-0b**로 분리한다.
상세 구현 계약(항목별 표·acceptance tests)은
[r2-client-implementation-handoff.md](r2-client-implementation-handoff.md)
§6이 정본이며, 핵심 경계는 다음과 같다.

- 차단 가능 관계 predicate는 현재 서버가 userRef를 제공하는 관계로
  한정한다: **활성 Team 상대**(`partnerUserRef`/`members[].userRef`)와
  **활성 본인 차단 상대**(중복 block·cascade heal·멱등성 보존), 그리고
  같은 idempotency key receipt replay(현재 상태 재투영만, 새 차단 실행
  없음). 없는 계정·관계 없는 계정·역방향 차단만 있는 상대는 균일
  `PT404 RESOURCE_NOT_FOUND`로 응답해 존재·차단 여부를 구분할 수 없게
  한다. unblock도 활성 본인 차단이 있을 때만 성공하고 그 외는 균일
  PT404이며, 같은 key replay만 현재 상태 projection을 반환한다.
  새 key 중복 unblock은 PT404 unavailable로 처리하고, unblock 후
  재차단은 새 인가 관계(활성 Team 등)가 있을 때만 허용한다(해제 이력
  자체는 자격이 아니다). 이 범위 한정은 확정 정책의 구현 경계이며,
  확장은 아래 잔여 Owner 결정을 거친다.
- waiting 수락자/초대자, open 초대 상대, 종료된 관계(declined·withdrawn·
  not_selected·expired acceptance, 해체 팀)에서의 차단 진입점은 현재
  userRef가 제공되지 않으므로 R2-E-1 범위에 넣지 않는다. 해당 단계
  차단 수요를 허용할지, 허용한다면 userRef 공개 범위를 넓힐지 관계 ID
  기반 진입점으로 받을지는 **OWNER_DECISION_REQUIRED** 잔여로 분리한다
  (§7.2). R2-E-0b 핵심 predicate와 E1-7 활성 팀·차단 목록 진입점은 이
  잔여 결정 없이 구현 가능하다.
- 신고 대상(`safety_report_submit`)의 관계 게이트는 Q5 범위가 아니다.
  임의 UUID 신고로 존재 oracle이 남을 수 있으나 닉네임은 노출되지
  않는다. 신고 관계 범위(초대 단계 신고 허용 여부 포함)는 B4/R4 전
  별도 결정으로 이관한다(§7.2).
- Q6 예외 적용 범위는 live session이 있고 access가 철회되지 않았으며
  가입이 완료된 `restricted`/`underage` 계정이다. `deletion_pending`은
  실제 삭제 요청 경로가 전 세션을 폐기하므로 예외 도달 경로가 없고,
  철회 세션 재허용 금지가 우선한다. 가입 미완료 계정은 예외 대상이
  아니며 `REGISTRATION_INCOMPLETE`를 유지한다. 기존 차단 조회·해제
  (SAFETY-03·unblock)는 Q5의 "기존 차단 관계 조회·해제 권한 보존"에
  따라 안전 기능 예외에 포함한다. 제한 부과 writer와 revoked·세션 폐기
  동반 여부는 운영/R8 영역으로 UNKNOWN이며, 예외 predicate는 도달
  가능한 세션 상태 기준으로 정의한다.
- 제한 계정이 안전 기능을 실행하려면 대상 식별자(teamId·
  partnerUserRef)가 필요하므로, R2-E-0b는 제한 계정용 최소 읽기
  projection을 함께 제공한다: 본인 활성 팀 `{teamId, partnerUserRef,
  partnerNickname}`만 반환하고 프로필·사진·조건·초대 정보는 포함하지
  않는다. 이는 일반 Formation capability 복구가 아니며, 캐시된 ID에만
  의존하는 경로는 계정 전환·캐시 purge 규칙과 충돌하므로 허용하지
  않는다.
- R2-E-0b 완료 전까지 클라이언트는 제한 계정 안전 기능을 현행 거부로
  안내하고, 차단 진입점은 관계 화면에서만 제공한다. 0b 완료가 관련
  SwiftUI 기능 연결(E1-6 탈퇴 예외, E1-7 차단·신고)의 선행 조건이다.

### 7.2 잔여 Owner 결정 (R2-E-1 비차단)

| ID | 쟁점 | 현재 상태 | 차단 범위 |
|---|---|---|---|
| COND-R2C-06 | 공통 Unicode 텍스트 정책(NBSP/ZWSP-only, bidi 제어문자) | 기존 이관 유지. 클라이언트·서버 공유 정책 확정 후 양쪽 적용, R2-C 단독 분기 금지 | 입력 검증 확정 전 결정. R2-E-1 착수 비차단 |
| SAFE-R2D-09 잔여 | waiting·open 초대·종료 관계에서의 차단 허용 여부와 진입점 형태(userRef 공개 확장 vs 관계 ID), 신고 대상 관계 게이트 범위 | §7.1대로 R2-E-1 범위 제외, 현행 userRef 미제공 유지 | 해당 단계 차단·신고 진입점 확정 전 결정. 0b 핵심·E1-7 비차단 |
| INV-R2A-07 | 발급 응답 유실 후 재발급 UX | local contract 채택(§3)으로 닫음, B4 재검토 유지 | 비차단 |
| INV-R2A-13 | terminal acceptance 표시 | local contract 채택(클라이언트 필터)으로 닫음, B4 재검토 유지 | 비차단 |

미래 운영 정책(신고 moderation·보존·첨부, rate 수치 PSD-07 등)은 §8로
이관한다. 이미 확정된 결정은 §6에 있으며 다시 질문하지 않는다.

## 8. Deferred Issues and Gate Blockers

### 8.1 Gate blocker (활성화·주장 차단)

| ID | 내용 | 차단 대상 |
|---|---|---|
| SAFE-R2D-08 (P1) | 미가입 번호 초대 block 미종료, 차단 중 SMS, unblock 부활 (§0.1) | **실 SMS 활성화, Gate 2 주장**. 해결 전 provider 연결 금지 |
| INV-R2A-01 (P1) | 초대 secret 키 생산 보관·프로비저닝·회전 미정의 | 실번호 수집·실발송·키 회전·Gate 주장 |
| INV-R2A-02 (P1) | canonical verified phone identity 미결정 | 전화 분기 확정, provider 연결, SAFE-R2D-08 해소 |
| §0.2 masking | suppressed dispatch 5초 창 timing side-channel 잔여 | Gate 2/R8 검증 항목. R8 worker 지연 분포로 재검토 |
| INV-R2A-05/14 | 공개 endpoint rate source·PSD-07 수치, 남용 차감 부분 해소 | 공개·공급자 노출 |
| INV-R2A-11 | 실 SMS/APNs 결과·unknown reconciliation 미정의 | 실발송 주장. fake `sent`는 전달 증거 아님 |
| B3/B4/B9 | B3 DRAFT, B4 FREEZE_PENDING, B9 PARTIAL/REVIEW | Gate 2 GO. 이 문서는 B4 동결이 아님 |
| DEP-G1-01/02 | 크레딧 폐쇄 미증명, 운영 UNKNOWN 5항목 | Gate 2 판정 입력, R8 |

### 8.2 이관 처분 (미해결 34건, 최초 38건에서 R2-E Q 확정으로 4건 해소)

- **R2-E-1 로컬 소비 계약으로 채택(이관 유지)**: INV-R2A-07(재발급 UX),
  INV-R2A-13(클라이언트 필터), TEAM-R2B-04·COND-R2C-02·SAFE-R2D-02(DTO
  ADOPT+계약 테스트), COND-R2C-01(오류 매핑 §3+계약 테스트, 단 HTTP 매핑
  CI 검증은 별도), SAFE-R2D-06(캐시 purge §5, 바이트 회수 불가 명시),
  INV-R2A-08(100건 상한 전제 화면). 로컬 채택은 B4 동결이나 cursor 부재
  해소를 닫지 않으며, B4 동결 시 재검토 대상으로 이관을 유지한다.
- **R2-E Q1~Q7 확정으로 RESOLVED (4건)**: SAFE-R2D-07(Q4),
  COND-R2C-09(Q2), INV-R2A-15(Q3), COND-R2C-03(Q7). 미해결 이관은
  38건에서 34건으로 줄었다.
- **DECISION_RESOLVED_IMPLEMENTATION_PENDING**: SAFE-R2D-09(Q5),
  SAFE-R2D-04+TEAM-R2B-02(Q6)는 R2-E-0b backend Slice 책임이며
  완료 전까지 RESOLVED로 표시하지 않는다. SAFE-R2D-03(Q1)은
  클라이언트 taxonomy 계약이 확정됐고 서버 taxonomy·other 상세 강제와
  moderation·첨부는 R-36/B4로 이관한다.
- **OWNER_DECISION_REQUIRED 잔여**: COND-R2C-06(기존 이관 유지),
  SAFE-R2D-09 잔여(waiting·종료 관계 차단 진입점, 신고 관계 게이트).
  §7.2 참조. R2-E-1 착수와 R2-E-0b 핵심 구현은 차단하지 않는다.
- **서버·CI·운영 이관 (R2-E 비차단)**: INV-R2A-09/10/12/16, TEAM-R2B-03/05/
  06/09, COND-R2C-07, SAFE-R2D-01/05/10/11/12. R2-F 검증 항목으로 승계.
- **미래 Slice 이관**: TEAM-13(R6 이후), SAFETY-04(R4 전), 계정 삭제 연쇄
  (4-11), 해체 시 라운드·Group·예치 연결(R4~R6), 후보 제외·후보 사진
  인가(R4), 신고 서버 taxonomy 강제·moderation·첨부·운영 워크플로
  (R-36, 클라이언트 사유 목록은 R2-E Q1로 확정),
  웹 랜딩(R7), INV-R2A-06 universal link·Bundle ID·APNs·실 SMS(R8), AI 추천·AI 사진
  (OD-11, R8 전), rate·보존·TTL 수치(Gate 2/R8), 팀 프로필 후보 노출(R4 전).
- 기존 RESOLVED 10건(INV-R2A-03/04, TEAM-R2B-01/07/08,
  COND-R2C-04/05/08/10/11)과 R2-E Q 확정으로 닫힌 4건은 재개하지
  않는다. 단 INV-R2A-03의 미가입 번호 경로는 SAFE-R2D-08로
  재이관된 상태다.
- R1 이관 4건(일반 Home, 사진 중단 복원, 응답 유실·네트워크 끊김, revision
  충돌·JWT 만료 UI 검증)은 R2-E-1 구현 + R2-F 검증으로 승계한다. NOT_RUN을
  PASS로 기록하지 않는다.
- api-catalog.json의 SAFETY-01~03·COND-03·TEAM-12 후보 계약은 R2-E
  Q1~Q7 확정을 아직 반영하지 않았다. 이 문서는 카탈로그를 직접 고치지
  않으며, 공식 B4 동결 시 Q 확정 반영을 재검토 대상으로 유지한다.
