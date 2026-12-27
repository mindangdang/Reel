# Sprint 3 S3-A Meeting 연결 핸드오프

> 기준: main `af3a250508de9473bfd33d57a740cb5dd527c038`
> (PR #110/#129/#131/#130 병합 후). 브랜치
> `sprint3/meeting-connection`, base main.
> 마이그레이션 없음 — `.026`은 Codex 예약. 백엔드
> payment/settlement/Worker 코어는 건드리지 않았고,
> .025 RPC/DTO를 소비만 한다. `ios/`가 유일 UI 정본이며
> 기존 FormationScreen/formationCard/PlanStatusPill
> 디자인을 그대로 쓴다(재디자인 없음).

## 1. 연결한 .025 RPC

| 기능 | RPC | 클라이언트 |
|---|---|---|
| 장소 설정/변경 제안 | `meeting_venue_set(p_application_id,p_label,p_latitude,p_longitude)` + key | 첫 장소는 즉시 활성, 변경은 `pendingVenue`로 열림. 라벨 + 현재 위치(1회 캡처, 저장 안 함) |
| 장소 변경 동의/거절 | `meeting_venue_decide(p_application_id,p_venue_id,p_decision=consent/reject)` + key | 네 명 전원 명시 동의 시에만 활성(제안자 포함, 자동 동의 없음), 한 명 거절 시 기존 장소 유지. 동의 수 `consentCount/4`와 내 결정 표시 |
| 장소/참가자 조회 | `meeting_status` | `MeetingDetail`(venue/pendingVenue/participants/revision/chatState). 닉네임 축소용 helper와 달리 실패를 그대로 표면화 |
| 정산 상태 | `meeting_attendance_status.settlement` | status/reasonCode/disputeDeadlineAt/reviewDeadlineAt/victimDistribution/faultRef/myObligationStatus 소비. 미팅 상세 + 출석 화면 표시 |
| 이의 제기 | `meeting_dispute_file(p_application_id,p_statement?)` + key | 48시간 창·내 obligation held·held_external_review일 때만 UI 게이팅, 판정은 서버(`DISPUTE_WINDOW_CLOSED`). 돈 이동 없음 |
| 답변 종류 | `meeting_answer_send(p_answer_kind=text/daily_share,p_body?,p_media_ref?)` | 종류 모델/와이어/수신 렌더링 연결. **daily_share 작성은 fail-closed**: .025에 media_ref 발급 RPC가 없어 mediaRef 없이는 dispatch하지 않음. 수신 daily_share는 placeholder만(가짜 이미지 없음, fetch 계약 없음) |
| 질문/답변 삭제 | `meeting_question_delete`(기존) / `meeting_answer_delete(p_answer_id)` + key | 답변 tombstone, 재답변 불가 안내. quota 미복원 유지 |
| 채팅 삭제 | `meeting_chat_delete(p_message_id)` + key | 내 메시지만, tombstone 표시. `purged`도 삭제 상태로 투영 |
| 미팅 맥락 신고 | `meeting_report(p_target_slot,p_reason_code,p_context_kind,p_context_ref_id,p_statement?)` + key | context=question/answer/chat_message/meeting, 상대 slot으로만 지목, `other`는 상세 필수. 진입점: 미팅 상세/질문/답변/채팅 |

`meeting_settlement_review`는 .025에서 service-role
전용(운영자 심사)이라 클라이언트에서 호출하지 않는다.
피해자 지급은 `held_external_review` 유지(법무/PG 검토
대기, Owner 결정 7) — 클라이언트는 상태만 표시한다.

## 2. 오류/권한/상태 투영

- .025 신규 코드 `VENUE_CHANGE_CONSENT_REQUIRED`,
  `DISPUTE_WINDOW_CLOSED`가 공용 allowlist에 없어
  `INTERNAL`/generic으로 떨어지고 journal intent가 풀리지
  않던 문제를 고쳤다. **Networking 최소·가산 수정 2파일**
  (`FoundationAPIClient` knownCode/logicalStatus 409,
  `FormationAPI` → `.invalidState`): 확정 거절 +
  requiresRefresh로 분류돼 같은 payload 재시도 강제가
  풀리고 최신 상태로 새로고침한다. 병렬 S3-B와 겹치면
  이 3곳만 조정하면 된다.
- 섹션 실패 화면이 권한/상태 실패(제한 계정·forbidden·
  없음)를 연결 문제로 뭉개지 않고 `userMessage`를 그대로
  보인다. transport/unknown만 연결 안내.
- 모든 신규 mutation은 기존 journal runner 경유:
  슬롯 분리(venue_set/venue_decide/answer_delete/
  chat_delete/settlement_dispute/meeting_report),
  canonical payload, unknown-outcome 시 같은 key·같은
  payload 명시 재시도만. 장소 제안 좌표/라벨은 체크인과
  같은 규율로 세션 메모리에만 보관하고 journal에는
  digest만 남는다. IdPayload 신규 필드는 optional이라
  기존 intent digest가 바뀌지 않는다(텍스트 답변 payload도
  동일 유지).
- 알 수 없는 enum(AnswerKind/VenueDecision/MeetingState/
  ChatState/settlement status)은 fail-closed로 "확인 중"
  표시하고 액션을 열지 않는다.

## 3. 잔여 갭 (백엔드/타 패키지)

1. daily_share media_ref 발급·조회 계약 없음 → 작성
   fail-closed, 수신 placeholder. 미디어 슬라이스(S3-E?)
   계약이 생기면 compose만 열면 된다.
2. 장소 좌표 입력은 현재 위치 캡처만 있다. 지도/장소
   검색 UI 정본이 ios에 없어 임의로 만들지 않았다.
3. `myIntent`/`myConfirmation`/채팅 cursor 미투영은
   기존 축소 표시 유지.
4. 정산 심사 결과 통지/피해자 지급은 운영자·법무/PG
   게이트 뒤 — 클라이언트 범위 밖.

## 4. 검증

- `MeetingFlowTests` 확장: Demo 장소 설정→변경 제안→
  동의/거절, 답변·채팅 삭제, 이의 제기, 신고(other
  상세 필수), 답변 종류 검증 fail-closed, venue/
  delete/dispute/report wire 매핑과 key 전달, settlement
  투영 디코딩, daily_share 수신 디코딩, 신규 오류 코드
  확정 거절 분류.
- NOT_RUN: Swift 컴파일/Simulator/실기기(이 VM에 Xcode
  없음), 실제 백엔드 실연동, 위치 권한 실제 흐름.
  CI ios-build 결과가 컴파일 증거다.
