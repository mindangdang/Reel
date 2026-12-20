# 알림 이벤트 카탈로그

kind 12종, 생산자 21행. AS-IS 전수이며 레거시 도메인(경험/프로그램/번개 등)의 TO-BE 유지 선별은 2A-09/2B 입력이다(본 문서에서 판정하지 않음). 규칙: PUSH-001~008, PUSH-064.

## 1. kind 분류 (12종)

`frontend/src/lib/push-contract.ts:25-34`: communication 3종 `direct_message, group_message, moment_reply` + ordinary 9종 `invite, matching, appointment, deposit, checkin, system, digest, reaction, moment_post` (PUSH-001).

- communication kind는 서버 생산 시점 확정: `direct_message`는 `app_private.push_private_content`(`202612170173_v173_push_delivery_authorization.sql:170-174`), `group_message/moment_reply`는 `app_private.v16_group_push_messages`(`202612170171_v173_communication_payload.sql:51-77`).
- `digest/reaction/moment_post`는 `push_live_message`가 job mode/이벤트 kind에서 도출(`…173…sql:199-205`).
- 나머지 ordinary는 **경로 문자열 휴리스틱** 사후 분류이며 구현이 2개로 서로 다르다(PUSH-002): claim 래퍼(`/deposit/%`→deposit, `/checkin/%`→checkin, `/meeting%`→appointment, `/group%`→invite, else system; `202612170170_v173_push_delivery.sql:271-276`) vs Edge `ordinaryKindForPath`(추가로 `/group-activity/`·`/my-group?activity=`→appointment, `/socialing`→matching, `/friend-*`·`/groups`→invite; `infrastructure/supabase/functions/_shared/push-delivery.ts:84-93`). ordinary 라이브 재구성 데이터에는 kind가 없어 실제로는 `buildExpoMessage`의 `ordinaryKindForPath` 폴백(`push-delivery.ts:119`)이 확정하고 claim 래퍼 kind는 materialize에서 버려진다. worker는 comm.kind ?? message.data.kind를 envelope에 강제 주입한다(`push-worker.ts:61-62`).
- `deposit/checkin` kind 생산자는 발견되지 않아 도달 불가 추정, 확정 아님(PUSH-003, UNKNOWN).

## 2. 공통 발송 게이트

경로 A claim(`202612020014_experience_maintenance.sql:51-79`) + 재인가(`…173…sql:263-281`):

- 수신자 `status='ACTIVE'` + `notifications_enabled`. 단 claim 선정 자체는 status를 보지 않아 비활성 수신자 행도 lease를 소모한다.
- `can_read_notice`: `새 그룹 메시지`는 발신자 존재+미차단, `번개약속 · %`는 `met()`+meetings 선호, 그 외 무조건 true(`202612040017_lightning_meetings.sql:83-89`).
- quiet hours: `experience_preferences.quiet_from/until`(기본 없음, `Asia/Seoul` 고정), `/deposit/%`·`/checkin/%` 우회(PUSH-064).
- 카테고리 선호: `/group/%`·`/groups`→groups, `/meeting/%`→meetings(기본 true), `experience_kind`별 saved_events/followups(기본 false)+대상 실존 재확인.
- 재인가 추가: 토큰 삼중 일치+`valid_until>now`, delivery 만료 전, `active(viewer)` 재확인, 알림 생성 24시간 이내, `chat_author` 있으면 읽음/차단 시 억제.
- dedup: 경로 A는 기본 없음(`notice()` 무조건 insert, PUSH-007). 기기 단위만 `unique(job_id,token)`.
- 페이로드는 저장되지 않고 발송 직전 라이브 재구성(PUSH-005). provider 수락 후·OS 표시 후 회수는 불가.

설정/opt-out: 전역 `notifications_enabled`(기본 true, 끄면 토큰 삭제+대기 억제 PUSH-017), 그룹별 `(room,person)` mode realtime/digest/off(변경 시 미종료 job 즉시 종료), 카테고리 선호+quiet hours, 미리보기 `preview_enabled`(기본 false). 그룹별 선호의 클라이언트 UI 존재 여부는 UNKNOWN.

차단/탈퇴/제한: `socialing_safe_pair`(차단 없음+미기각 신고 없음)를 direct/group 생산·재인가·visible 전 단계에서 재확인. ordinary 행은 `chat_author` 있는 행만 차단 재확인을 받는다. 제한/삭제요청은 `active()`에서 억제, 삭제 요청 시 토큰 즉시 삭제, 완전 삭제 시 FK cascade(PUSH-018). 그룹 종료/탈퇴는 경로 B 게이트가 재확인하지만 경로 A ordinary 행은 path만 남는다(`destination-security.md`).

## 3. 생산자 카탈로그 (21행)

방법: 전체 마이그레이션을 순서대로 적용해 함수별 최종 정의 619개를 추출, `public.notifications` insert 또는 `notice()`/`friend_engagement_notice()`/`lightning_notice()`/`v16_enqueue_group_push()` 호출자를 열거했다. `notice(uid,heading,copy,url)`는 무조건 insert하는 얇은 헬퍼로 게이트는 호출자 책임(`202612020003_groups.sql:21-23`).

| # | 유형(kind) | 트리거/생산 함수 | 발신 주체 | 수신자 결정 | 운반 ID | 목적지 | dedup/특이 조건 |
|---|---|---|---|---|---|---|---|
| 1 | direct_message | `activity_conversation_posts` 트리거 `push_private_post()` (`…173…sql:133-147`) | 메시지 작성자 | introduction 상대 peer | private_post=post id, path에 introduction id | `/activity-conversation/<intro>?scope=private` | private_post unique로 post당 1행. ACCEPTED+당사자+safe_pair 생산, 발송 시 재확인+미읽음. 미리보기 opt-in 시 본문 160자 |
| 2 | group_message | `messages` 트리거→`v16_enqueue_group_push` (`202612150144…sql:100-139`) | 메시지 작성자 | 그룹 멤버 전원(작성자 제외, 탈퇴 제외) | job room/person, event actor/subject=message id | `/group/<room>` | event PK dedupe. realtime 다음 분 due·2시간 만료. 인박스 행 이중 발송 방지 |
| 3 | moment_reply | 위와 동일, reply가 MOMENT를 가리키면 category=reply (`:127-128`) | 답글 작성자 | 그룹 멤버 전원(**Moment 작성자로 한정 안 됨**) | 동일 | `/group/<room>` | communication 승격은 visible 이벤트 정확히 1개+kind∈(chat,reply)일 때만 |
| 4 | moment_post | MOMENT 메시지→category=photo (`:127`) | Moment 작성자 | 그룹 멤버 전원 | 동일 | `/group/<room>` | ordinary 유지, Moment 가시성 재확인 |
| 5 | reaction | `v16_moment_reactions` 트리거 (`:141-152`) | 반응한 사람 | Moment 작성자 1인 | subject=Moment message id | `/group/<room>` | PUBLISHED+가시성 시 enqueue. 읽어도 억제 안 됨 |
| 6 | digest | 같은 job, 선호 mode=digest | (집계) | 해당 그룹 멤버 | job room/person | `/group/<room>` | 선호 (room,person) 단위, 기본 realtime/19시. digest due·8시간 만료, off면 enqueue 차단 |
| 7 | invite(모임 초대) | `app_private.invite` notice (`202612130120…sql:1313`) | 초대자 | 초대 대상 1인 | **없음** | `/groups` | ⚠ MULTI-TEAM. 인박스는 제목으로 재해석 |
| 8 | invite(모집 신청) | `recruitment_notice` (`202612050036…sql:515` 부근) | 신청자/철회자 | 모임 작성자 | path에 group_id | `/group-recruitment-settings/<group>` | 허용목록 밖이라 탭 시 인박스 폴백 |
| 9 | matching(라운드 상대 팀) | `v15_open_round` (`202612150134…sql:343-344`) | 시스템 | edge 양쪽 각 1인 | **없음** | `/socialing` | ⚠ MULTI-TEAM: 어느 팀 라운드인지 없음 |
| 10 | matching(그룹 후보) | `socialing_match_batch_v14` (`202612150135…sql:129`) | 시스템 | 후보 uid | 없음 | `/my-group` | ⚠ MULTI-TEAM |
| 11 | matching(제안 종료/마감) | `socialing_review`, `maintain_socialing_offers`, `friend_match_ready` | 시스템 | 멤버/후보 | 없음 또는 `/group/<gid>` | `/socialing`,`/my-group`,`/group/<gid>` | ⚠ 식별자 없는 행은 MULTI-TEAM |
| 12 | matching(팀 소셜링 시작) | `public.socialing` notice (`202612150140…sql:327`) | 팀 상대 | peer 1인 | 없음 | `/socialing` | ⚠ MULTI-TEAM: 발신 팀 식별 불가 |
| 13 | 그룹 형성/첫 활동 | `friend_first_activity_seed`, `friend_conversation_notify_first` | 시스템 | queue 멤버/viewer | path에 room | `/group/<room>` | room 식별 가능 |
| 14 | appointment(그룹 활동) | `friend_engagement_notice(gid,…)` 경유 다수 | 시스템/멤버 | 그룹 멤버 중 active+동의 | activity id 또는 없음 | `/my-group?activity=<id>`, `/` | `/` 행은 ID 없음 ⚠. activity 행도 team_id 없음 |
| 15 | appointment(약속/리마인더) | `meetings_action`, `friend_commitment_tick`, `v12_remind` | 시스템 | 그룹 멤버/참가자 | meeting/activity id | `/meeting/<id>`,`/my-group?activity=<id>` | `v12_remind`는 기록 테이블 dedup |
| 16 | appointment(번개약속) | `lightning_notice` (`202612040017…sql:71-81`) | host/참가자 | 상대 참가자 | lightning id, chat_author | `/lightning/<id>` | `lightning_notices` dedup, `met_in_group`+선호, claim 시 `met()` 재확인 |
| 17 | deposit/checkin 계열(크레딧·보증금·체크인·심사) | `v15_credit_deposit`, `v12_checkin` 등 | 시스템/운영자 | 멤버/대상자 1인 | activity/proposal id | `/my-group?activity=<id>`,`/meeting-proposal/<id>` | kind는 appointment/system으로 분류(deposit/checkin 미도달). quiet-hours는 경로 패턴으로만 우회되어 걸릴 수 있음 |
| 18 | system(활동/프로그램) | activity 트리거들 (`202612090074…sql:7-57`) 등 | 시스템/운영자 | 멤버/희망·저장 사용자 | cohort id | `/experiences/<cohort>` | 허용목록 밖이라 탭 시 인박스 폴백 |
| 19 | system(안전/신고 결과) | `activity_report_review_notice` | 운영자 검토 | 신고자 | 없음 | `/settings?section=privacy` | 신고 OPEN→종결 전이 시 |
| 20 | system(공동 요청) | `joint_request_notice` | 요청자 | viewer | 없음 | `/joint-requests` | 허용목록 밖 폴백. 인박스는 다른 경로로 재해석 |
| 21 | experience_kind saved/followups | 구 `experience_maintenance` — 최종판에서 insert 제거됨 | — | — | — | `/activity/<id>`,`/meeting/<id>` | 생산 중단(정적 판독). claim 분기·선호 컬럼 잔존 |

인박스 전용: 그룹 채팅 인박스 행(`새 그룹 메시지`)은 push 큐에서 제외되고 경로 B가 기기 전달을 담당한다. 차단 시 행 자체를 버리는 트리거도 있다.

## 4. MULTI-TEAM IMPACT (D-03)

현행 식별자는 `user_id` + (그룹 경로만) `room`이다. **team_id/round_id를 운반하는 알림은 하나도 없다**(PUSH-008). F-48은 "알림은 팀/매칭 ID로 식별한다(D-03)"를 TO-BE 요구로 명시한다(`docs/migration/01_PRODUCT_SPEC.md:121`).

- ⚠ 식별자 없는 팀 맥락 알림: #7 모임 초대, #9 라운드 상대 팀, #10 그룹 후보, #11 제안 종료/마감, #12 팀 소셜링 시작, #14 연장/종료(`/`). 4팀 동시 소속 시 payload·인박스 어디에도 팀 정보가 없어 오라우팅/오인 가능.
- ⚠ 배지/인박스 unread는 user 합산(`202612170170…sql:264-265`), 팀별 음소거 없음(room 단위만, C-59 요구).
- ⚠ collapse/thread는 conversation/event 기반(`push-delivery.ts:134-138`), C-60은 team_id 기반 요구(PUSH-068).
- room ID 운반 알림(#2~6,13,14 일부)은 그룹 식별 가능하나 그룹↔팀 매핑이 payload에 없어 팀 컨텍스트 복원에 추가 조회 필요.
- 토큰/설치 fence는 계정 단위라 다중 팀과 무관하게 유지 가능.
