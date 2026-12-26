# Sprint 3 S3-E Media + Inbox 핸드오프 (.029)

기준: main `af3a2505`, S3-C PR #135(`sprint3/group-reunion-backend`,
`.028`) 위에 스택. 마이그레이션 배정 `.026` Codex / `.027` S3-B /
`.028` S3-C / `.029` S3-E. 캐논: PP-C-14, p0-b/05 §3, p0-b/08 §4.

## 1. 일상 공유 답변 미디어

- 계약 유지: `meeting_answer.media_ref`가 정본 참조다. 이제
  `daily_share`의 `media_ref`는 그 질문에 대해 답변자 본인이
  예약·attest한 `reel_private.answer_media.id`(UUID 문자열)여야
  한다. 임의 문자열·타인 미디어·다른 질문의 미디어는 거부된다.
- 흐름: `public.answer_media_reserve(applicationId, questionId,
  idempotencyKey)`(질문 수신자만, 멱등; 재예약 시 이전 live 예약
  revoke) → Edge `answer-media` POST 업로드(PNG 디코딩 검증,
  5MiB, EXIF 포함 메타데이터 청크 거부) → service-role
  `public.answer_media_attest` → `meeting_answer_send`가 원자 결합
  (state `pending → uploaded → committed`, 취소 시 `revoked`).
- 저장소: private 버킷 `reel-answer-media`(PNG만, 5MiB), 클라이언트
  storage 정책 없음. 객체명은 소유자 계정 id를 포함하므로
  클라이언트에는 발급 토큰만 나가고, Edge가 service-role
  `public.answer_media_resolve`로 해석한다(탐색 사진 패턴 승계).
- 인가: `public.answer_media_access(applicationId, questionId,
  mediaId, 'upload'|'read')`. 읽기는 그 질문의 질문자·답변자만.
  답변/질문 삭제(트리거로 `revoked` 물질화), 쌍 차단, 미팅 취소,
  어느 쪽이든 계정 제한·접근 취소 시 즉시 거부되며, Edge가 바이트
  이동 전후로 재인가하므로 진행 중 응답도 중단된다. 모든 실패는
  동일한 `PT404 RESOURCE_NOT_FOUND`(존재 오라클 없음).
- .025 버그 수정 포함: `daily_share` 답변은 삭제 시 `media_ref`를
  null로 만드는 삭제 RPC와 체크 제약이 충돌해 삭제가 불가능했다.
  `.029`가 제약을 tombstone 허용 형태로 교체한다.
- 클라이언트: `ios/Reel/Media/`(관계별 메모리 캐시, 세대 기반
  stale 응답 방어, 디스크 저장 없음). **S3-A/통합 훅**: 답변 DTO의
  `mediaRef`+`applicationId`+`questionId`로 `AnswerMediaKey`를
  만들어 `AnswerMediaView`를 답변 안에 넣고, 답변 삭제·차단·제한
  통지 시 `AnswerMediaStore.invalidate(key)`, 로그아웃·계정 전환
  시 `AnswerMediaCache.clearAll()`을 호출한다. 업로드 UI는
  reserve → Edge POST(`?applicationId&questionId&mediaId`) →
  `meeting_answer_send(mediaRef)` 순서다. Meeting/** 파일은 이
  패키지에서 수정하지 않았다.
- 일상 공유 피드·미션·보상·답변자 선행 공유 경로는 만들지 않았다.

## 2. 인박스

- 기존 outbox + `local_inbox` 투영 재사용. payload는
  `(eventType, destinationKind, destinationId, createdAt, readAt)`
  뿐이며 질문·채팅 본문, 연락처, PII가 없다.
- 새 destination kind: `question`, `venue`, `interest`, `after`,
  `payment`, `settlement`, `group`, `reunion`. 관계 검사는
  `sprint1_inbox_relation`의 종류별 분기가 담당하고, 종료 결과
  알림(`group.dissolved`, `reunion.decided`, `after.decided`)은
  차단 뒤에도 결과만 목록에 남는다.
- 생산자:
  - 기존: `reservation.acquired`(결제 필요), `meeting.confirmed/
    cancelled`, S3-C `group.*`/`reunion.*`(이전에 fail-closed로
    투영되지 못한 기존 outbox 행은 `.029`가 backfill).
  - 신규 트리거(.025 테이블, 본문 수정 없음): `question.received`,
    `answer.received`, `venue.change_requested`, `venue.changed`,
    `interest.received`(발신자는 앱 내 조회만), `after.requested`,
    `after.decided`.
  - **생산자 공백(Codex 경계)**: `payment.needed/expired/failed`,
    `settlement.updated/decided`, `dispute.filed/resolved`,
    `refund.completed`는 인박스 측 매핑·관계 검사만 wired 상태다.
    결제/정산/Worker writer가 `formation_notify(recipient, event,
    applicationId, revision, 'payment'|'settlement',
    applicationId)`로 발행하면 추가 인박스 변경 없이 투영·목록된다.
- 클라이언트: `ios/Reel/Inbox/`(목록·읽음·미읽음 수, 모르는 종류는
  unknown 보존). **통합 훅**: `InboxView(service:onSelect:)`의
  `onSelect`에서 `destinationKind/destinationId`로 이동을 붙이고,
  `InboxService`에 `formation_inbox_list/mark_read` 전송을 주입한다.
  공통 내비게이션·FormationHomeStore는 수정하지 않았다.
- 실제 push provider는 활성화하지 않았다. inbox commit과 push
  dispatch는 분리된 사실이다(p0-b/08).

## 3. 검증 상태

- 로컬 PG16 스텁(역할·auth·storage 스텁 위에 `.001`~`.025`,
  `.028`, `.029` 클린 적용): `media-inbox-db` 15 checks,
  회귀 `payment-db` 12, `meeting-db` 15, `group-reunion-db` 14.
  `answer-media-auth.test.ts` 5 tests.
- NOT_RUN: Swift 컴파일/Simulator, Edge 런타임 배포·실행,
  Supabase 실환경, 실제 push. CI는 PR에서 관찰되는 대로만 보고한다.
- `meeting-db.mjs`의 daily-share 픽스처 1곳을 새 reserve/attest
  흐름으로 최소 수정했다(임의 `media_ref` 사용처).
- `local.sh` 등록 2줄(테스트 스위트 1줄 + 단위 테스트 목록) —
  형제 브랜치와 충돌 가능 지점으로 표시한다.
