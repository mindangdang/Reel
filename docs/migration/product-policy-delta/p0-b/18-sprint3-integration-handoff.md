# Sprint 3 S3-F Integration 핸드오프

기준: main `af3a2505`, 브랜치 `sprint3/integration`
(base `sprint3/media-inbox`). 마이그레이션 없음(.030 미사용).
병합 순서: #132 → #134 → #135 → #136 → #138 → 이 PR.
선행 브랜치는 절대 삭제하지 않는다(자식 PR 자동 종료).

## 통합 내용

- #132(S3-A Meeting), #134(S3-B Relationship+.027),
  #136(S3-D Group UI) 파일 내용을 이 브랜치에 가져와
  #135(.028)+#138(.029) 위에 합쳤다. 겹침 조정:
  Networking 오류 코드 union(VENUE_CHANGE_CONSENT_REQUIRED,
  DISPUTE_WINDOW_CLOSED, INTEREST_NOT_OPEN,
  AFTER_NOT_ELIGIBLE, GROUP_RETENTION_CLOSED,
  REUNION_NOT_ELIGIBLE — 전부 .025/.028 PT409 확인),
  local.sh 테스트 등록·업그레이드 단계 union
  (.027 단계 포함, formation upgrades 16/16).
- 핸드오프 번호: 17이 S3-A와 S3-E에 중복 사용됐다.
  파일명은 서로 달라 충돌은 없으며, 이 문서는 18이다.
  번호 정리는 선행 PR에서 하는 편이 안전하다(통합
  브랜치에서 renumber하면 병합 후 중복 파일이 생긴다).
- FormationHomeStore: relationshipFlow/groupFlow 자식
  스토어 + purge, answerMediaCache(clearAll on purge,
  차단 확정 시 clearAll), inboxService/answerMediaService.
- 내비게이션: Home → 친구(FriendshipListEntryView),
  우리 그룹(ServerGroupListView), 알림 벨 →
  InboxView(service:onSelect:) 라우팅(group →
  ServerGroupInboxView, reunion → ServerReunionInboxView,
  interest/after → RelationshipInterestEntryView,
  question/venue/payment/settlement/meeting →
  ServerApplicationInboxView). Meeting interactionCard →
  호감과 애프터, 우리 그룹(resolve).
- daily_share: AnswerMediaView 렌더(캐시 공유) +
  PhotosPicker 작성(reserve → Edge POST →
  meeting_answer_send(mediaRef)), 답변 삭제 시 캐시 revoke.
- InboxDestinationKind에 .029 종류 추가; ServerInboxService가
  formation_inbox_list/mark_read를 주입한다.

## 검증

- 로컬 PG16 스텁 클린 적용 .001–.025+.027+.028+.029:
  payment-db 12, meeting-db 15, relationship-db 5,
  group-reunion-db 14, media-inbox-db 15,
  sprint3-journey-db 10 checks.
- journey: 확정 → 장소 → 일상공유 미디어 → 출석 →
  호감 창 강제 → 상호 호감 → 애프터 → 친구 → 직접 채팅
  → 연락처 동의(값 숨김) → 그룹 유지 전원 동의 →
  재회 면제 확정(가짜 결제 행 0), 친구/그룹 독립성,
  차단·제한 캐스케이드.
- NOT_RUN: Swift 컴파일/Simulator(VM에 툴체인 없음),
  Edge 배포/실행, Supabase 실환경, 실제 push/PG.
  CI는 PR에서 관찰되는 대로만 보고한다.

## 잔여 갭

- Codex 레인 #133(.026)+#137이 열려 있다. 이 통합은
  .026 없이 검증됐고 결제/정산/Worker 코어는 건드리지
  않았다. Codex 병합 후 최신 main 기준 재검증 필요
  (특히 local.sh, meeting-db/payment-db 픽스처).
- payment/settlement/dispute/refund 인박스 생산자는
  Codex 경계 그대로다(인박스 측 매핑만 wired).
- 연락처 실제 값은 정책 승인 전까지 숨김 유지.
