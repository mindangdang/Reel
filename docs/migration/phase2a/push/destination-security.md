# 목적지 및 Deep Link 보안

서버 payload 검증과 앱 라우팅 검증을 구분한다. 현재 Expo UI 경로는 AS-IS 동작으로만 기록하며 신규 Swift 화면 디자인·라우팅을 확정하지 않는다. 규칙: PUSH-052~058.

## 1. Payload가 운반하는 것

최종 Expo 메시지 `data`: `{v:1, eventId, accountId, kind, path?, conversationId?, reelComm?}`(`frontend/src/lib/push-contract.ts:83-100`). worker가 `eventId=jobId`, `accountId=recipient`를 강제 주입한다(`push-worker.ts:61-62`). **탭 시 클라이언트는 path를 신뢰하지 않고 `(accountId,eventId)`만으로 서버에 목적지를 다시 묻는다**(PUSH-053). team_id/round_id는 운반되지 않는다(PUSH-008).

- reelComm(communication 전용): sender id/이름(≤40)/선택 서명 avatarUrl(https+만료), conversation id/type/groupName(≤60)/others(≤8), preview(≤160), path(≤200)(`push-contract.ts:45-80`). avatar https+만료 검사는 클라이언트 zod 전용이다. ordinary kind에 reelComm이 붙으면 계약 위반 거부(`:91-99`).
- 서버 검증: Edge `validateReelComm`가 UUID, kind-conversation type 일치, others 상한/중복, preview, path(`/` 시작+≤200)를 재검증하지만 **avatarUrl/avatarExpiresAt는 검사하지 않는다**(`push-delivery.ts:63-82`). 불합격 시 reelComm만 버리고 ordinary 강등(`:110-119`). **서버 검증은 path 허용목록을 검사하지 않는다**(PUSH-055).
- avatar: dispatch 시점 인가 재확인 후 단기 서명 URL 발급, 실패/미허용 시 avatar 없는 communication으로 강등(PUSH-052). 서명 유효기간은 worker 120초 연동과 171 주석 30분이 불일치하며 런타임 미검증이다.

## 2. 탭 처리 (클라이언트, AS-IS)

`frontend/src/features/notifications/usePushRuntime.ts:16-21,74-112`:

1. payload strict 파싱(`parsePushData`, 실패 시 null).
2. `(notificationId,eventId)` dedupe(최대 64개 집합).
3. 로그인 상태면 payload `accountId`가 현재 uid와 같을 때만 `push_destination(eventId)` RPC 호출, 아니면 목적지 null. 비로그인이면 `{accountId,eventId}`만 pending 저장 후 로그인+활성 시 1회성 소비(읽자마자 삭제).
4. 서버 응답 path를 `validatedDestination` 허용목록으로 재검증 후 이동. RPC 실패/null이면 `/notifications` 폴백.
5. 포그라운드 표시: accountId 일치 시에만 배너/사운드, 이미 해당 대화 화면이면 억제. 계정 불일치 알림은 목록에도 표시 안 함.

서버 `push_destination(event)`(authenticated 전용, `202612170173_v173_push_delivery_authorization.sql:285-292`): 현재 권한으로 재구성한 `data.path`만 반환.

- 존재하지 않는/타인 이벤트: null → 인박스.
- ordinary 인박스 행: `(id,user_id=auth.uid())`+24시간 이내+chat_author 차단/읽음 검사만 통과하면 **저장 path 그대로 반환**. 대상 그룹/활동의 현재 멤버십·존재 미재확인, 최종 방어는 화면 인가(PUSH-056).
- group job: 멤버십/가시성/선호/quiet-hours 전부 재확인 → 그룹 종료·탈퇴·차단 후 null → 인박스(PUSH-057).
- direct_message: introduction ACCEPTED+safe_pair+미읽음+quiet-hours 재확인(PUSH-057).

## 3. 허용목록 (AS-IS Expo 라우트)

`frontend/src/lib/push-contract.ts:113-130` (PUSH-054):

- 정적: `/notifications /groups /group-applications /conversations /friend-invites /friends /meetings /socialing /settings /my-group`
- 쿼리 고정형: `/friend-invites?kind=groups`, `/social?section=requests`, `/settings?section=privacy`, `/activity-history`
- `/activity-conversation/<uuid>?scope=private` (uuid 검증)
- `/my-group?activity=<uuid>` → `/group-activity/<uuid>` 변환
- 상세 패턴: `/(group|group-activity|group-appointment|meeting|meeting-proposal|activity|experience-session|lightning|group-applications|group-recruitment|profile|friend-team-invite)/<uuid>`
- 거부: 길이>200, `://` 포함, `//` 시작, 그 외 전부 → `/notifications`. **외부 URL은 어떤 경우에도 열지 않는다.**

## 4. 불일치와 잔여 위험

- 생산자 경로 `/experiences/<id>`, `/joint-requests`, `/group-recruitment-settings/<id>`, `/activities`, `/`는 허용목록에 없어 push 탭 시 인박스 폴백(PUSH-058). 인박스 화면 내부 재해석(`NotificationsScreen.tsx:11-29`)은 허용목록과 서로 달라 push 탭과 인박스 탭 목적지가 갈릴 수 있다.
- 인박스 화면은 제목 문자열로 목적지를 분기한다(`NotificationsScreen.tsx:13-21`) — 제목 변경에 취약, TO-BE C-59에서 kind/ID 기반으로 대체 필요.
- 허용목록 검증은 클라이언트 전용이다. C-59는 서버 계약 승격을 요구한다(`docs/migration/03_TARGET_ARCHITECTURE.md:133`, PUSH-055).
- 권한 없는 목적지: group/direct는 서버 재확인으로 차단되나 ordinary는 화면 인가가 최종 방어다. 탈퇴·차단·그룹 종료 후 ordinary path 반환 가능성은 PUSH-056에 기록.
- 인증 확인: 탭 시 accountId=현재 uid일 때만 목적지 조회, 비로그인은 pending 후 로그인 시 소비. payload 자체는 인증 수단이 아니다.
