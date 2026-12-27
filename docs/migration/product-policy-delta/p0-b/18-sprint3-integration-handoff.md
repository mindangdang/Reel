# Sprint 3 S3-F Integration 핸드오프

## 통합 기준

PR #140의 검토 기준은 main `a07c920`과 `sprint3/media-inbox`
`787f060`이다. main에 #133, #137, #132, #134, #135가 병합됐다.
#136(그룹 UI)은 #139(통합)에, #138(미디어·인박스)은 #135와
#140에 반영됐다. #139의 통합 트리 `a785888`과 #140 검토 기준
head 및 테스트 병합 `8ca2ef8`의 트리가 일치한다.

Foundation 마이그레이션은 .001~.031이다. .026은 결제·Worker 보강,
.027은 관계 조회, .028은 그룹·재회, .029는 미디어·인박스,
.030은 관계 변경 영수증 재인가, .031은 그룹·미디어 영수증 재인가다.
main에 .028과 .030까지 포함됐고 #140이 .029와 .031을 추가한다.
번호는 파일명 기준이며 실제 적용 순서는 타임스탬프를 따른다.

## 통합 내용

- Networking은 장소·분쟁·호감·애프터·그룹·재회 오류를 매핑한다.
  `local.sh`는 신규 DB 스위트와 18단계 Formation 업그레이드를 등록한다.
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

## 답변 사진 인가와 무효화

화면 진입·재진입, 질문 목록 및 관계 갱신 시 사진을 다시 요청한다.
메모리 캐시의 바이트만으로 표시를 허용하지 않는다. GET은 로컬 HTTP
캐시를 우회하고 Edge는 바이트를 읽기 전후에 질문 당사자 권한을 확인한다.
갱신 중에는 기존 표시 데이터를 비운다. 현재 요청이 거절되거나 실패하면
해당 키의 캐시와 공유 캐시를 쓰는 모든 Store의 표시 데이터를 제거한다.

질문·답변 삭제 확정 시 목록 갱신 전에 해당 신청의 사진을 무효화한다.
차단 확인, 세션 제한 감지, 계정 전환·로그아웃에 따른 Home purge는
전체 캐시와 활성 Store를 동기적으로 비운다. 요청은 캐시 epoch, 키별
세대, Store의 현재 키와 요청 세대가 일치할 때만 저장·표시한다.

원격 변경은 다음 서버 조회나 로컬 무효화 이벤트에서 감지한다.
화면을 계속 열어 둔 채 갱신이 없으면 이미 표시된 사진은 남을 수 있다.
서버의 최종 확인 직후 발생한 변경도 다음 확인에서 반영된다.

## 검증

- `infrastructure/foundation/local.sh reset` 및 `test`는 .001~.031
  클린 설치와 DB·HTTP 회귀를 확인한다. `upgrade-formation-all`은
  18단계 업그레이드 후 전체 스위트를 실행한다.
- `relationship-db.mjs`는 .030, `group-reunion-db.mjs`와
  `media-inbox-db.mjs`는 .031의 동일 키 재시도와 권한 변경 경합을
  검증한다. `sprint3-journey-db.mjs`는 미팅부터 재회까지의 흐름과
  차단·제한 전파를 검증한다.
- iOS는 `MediaInboxTests`와 `FoundationAPIClientTests`에서 이전 epoch,
  같은 키의 재요청, 인가 거절, 활성 Store 무효화와 HTTP 캐시 우회를
  검증한다. Xcode 27.3의 iPhone 18 Pro 시뮬레이터에서 관련 5개
  스위트 65건이 통과했다. 최신 병합 커밋의 App checks, iOS app, Backend foundation
  실행 결과는 [PR #140](https://github.com/mindangdang/Reel/pull/140/checks)에서 확인한다.
- 실환경 Supabase·Edge 배포, 실제 push·PG는 NOT_RUN이다.
  연락처 실제 값은 정책 승인 전까지 숨긴다.
