# Sprint 2 S2-C/D Meeting Lifecycle 핸드오프 (.025)

> 기준: PR #129 `sprint2/payment-meeting` head `ec7727b`
> (main `0ec50ef` + `.024`). 이 문서는 그 위에 stacked된
> 구현 PR의 계약이다. migration `.001`~`.024` 무수정,
> forward migration `.025_sprint2_meeting_lifecycle.sql`만
> 추가. 실제 PG 연동·피해팀 지급 활성화는 법률·PG 검토와
> 별도 승인 전까지 금지(P8 게이트). provider 코드는
> 여전히 `fake`뿐이다.
>
> Owner 결정 7건(2026-12-26)은 레지스트리
> [04 문서 §0.4](../04-owner-technical-decisions.md)에 기록.

## 1. 결정 7건의 구현 위치

| # | 결정 | 구현 |
|---|---|---|
| 1 | 지연 승인 유효/초과 환불 | `payment_provider_event_ingest` 교체: `approved_at <= deadline` 유효(늦은 webhook 포함), 초과·종료 후 승인은 `late_approval` 전액 환불 행 생성, 확정 부활 없음. `.024`의 held+대사 처분 폐기 |
| 2 | 개인취소→전체취소, 귀책 개인만 | `payment_cancel` 교체: 창 밖 취소 시 Meeting `cancelled`, 취소자 obligation만 `held`, 나머지 `cancellation_refund` 전액 환불, settlement `personal_cancellation`+`fault_account_id`+심사 기한 7일. 시작 이후 취소는 `INVALID_STATE`(출석 판정 영역) |
| 3 | 출석 창/반경/정확도, venue | `meeting_checkin`: −30~+30분, 200m, 정확도 >100m 또는 venue 없음 = `inconclusive`. 좌표는 TX 내 거리 계산 후 폐기, evidence에는 결과·정확도·거리 구간만. `meeting_venue_set/decide`: 최초 즉시 활성, 변경은 전원 명시 동의 시 활성, 거절 시 기존 유지 |
| 4 | 이의 48h/심사 7일/미응답≠동의 | `settlement_open`(worker, 종료 시): 참석·면책 즉시 환불, 판정 보류·귀책 후보 held, `dispute_deadline_at=+48h`, `review_deadline_at=+7d`. `meeting_dispute_file` 48h 내 본인 이의. `meeting_settlement_review`(service-role)만 최종 귀책/면책 확정. 심사 기한 초과는 자동 처분 없이 `settlement_review_overdue` 대사 에스컬레이션 |
| 5 | 질문 삭제 quota 미복원·답변 수정 불가·tombstone | quota 카운터 행 잠금 차감, 삭제 시 본문 null+status `deleted`, quota 불변. 답변 `UNIQUE(question_id)`, 수정 RPC 없음 |
| 6 | 채팅 7일 열람/90일 삭제·신고증거 보존 | `meeting_chat_list` 종료+7일까지, worker가 종료+90일 본문 purge. 미해결 신고(`safety_report.context_*`) 참조 행은 purge 제외 |
| 7 | 피해자 보상 held·균등 사전결정·지급 line 미생성 | settlement_case `held_external_review` + `victim_distribution='equal_split_victim_team'` + `victim_team_id` 기록만. `settlement_line.kind`에 지급 값 자체가 없음(fail-closed 유지) |

## 2. 스키마 (.025)

- `meeting`: 확정 application의 라이프사이클 투영.
  확정 TX에서 생성(`meeting_ensure`), `.024` 확정분 backfill.
  `chat_opens_at = max(confirmed_at, starts_at−6h)`,
  `chat_closes_at = ends_at`. application 상태 `completed`
  추가(worker가 종료 시 전이, DTO 투영 포함).
- `meeting_participant`: 팀 소속 스냅샷 + `attended_at`
  (잠정 참석 확정 시각, 1회 기록).
- `meeting_venue`/`meeting_venue_consent`: 버전 단위
  active/pending_consent, 활성·대기 각 최대 1개.
- `meeting_question_quota`(≤3 CHECK)/`meeting_question`/
  `meeting_answer`: 당사자 전용, 답변 kind
  `text|daily_share`(일상 공유는 답변 유형으로만,
  PP-OD-24-S1), 미디어는 불투명 `media_ref`만 저장하고
  바이트 발급 경로는 후속 슬라이스.
- `meeting_chat_message`: 방 단위, 서버 시간 인가.
- `attendance_evidence`(GPS/상대확인/자기보고, 원본 좌표
  없음)/`attendance_adjudication`(버전 append-only).
  GPS 단독 몰수 전이는 없고 `absent_fault`는 운영 심사
  또는 개인취소 기록으로만 생긴다.
- `meeting_interest`(쌍 UNIQUE)/`after_request`/
  `friendship`/`direct_chat_message`/
  `contact_exchange_consent`(동의 상태만, 연락처 값
  미저장).
- `safety_report`에 meeting 컨텍스트 컬럼 추가
  (`context_application_id/kind/ref_id`).
- 상대 계정 id는 클라이언트에 노출하지 않는다. 표면은
  opponent slot `a|b`로 주소 지정하고 응답 ref는
  `me|teammate|opponent_a|opponent_b`다.

## 3. RPC

인증(authenticated): `meeting_status`,
`meeting_venue_set/decide`, `meeting_question_send/list/
delete`, `meeting_answer_send/delete`,
`meeting_chat_send/list/delete`,
`meeting_attendance_status`, `meeting_checkin`,
`meeting_attendance_confirm`, `meeting_dispute_file`,
`meeting_interest_send/withdraw/list`,
`meeting_after_request/decide/list`,
`friendship_chat_send/list`,
`friendship_contact_consent`, `friendship_end`,
`meeting_report`. 전부 idempotency receipt replay,
비참가자는 존재 비공개 `PT404`.

서비스 롤 전용: `meeting_worker_run(limit)`(완료·정산
개시·질문/애프터 만료·채팅 purge·venue 좌표 소거·심사
기한 에스컬레이션), `meeting_settlement_review(
applicationId, accountId, verdict)`.

안전 연동: 확정/완료 상대도 차단·신고 인가 관계로 확장
(`safety_block_authorized`/`safety_context_authorized`).
참가자 쌍 중 어느 방향이든 차단이면 그룹 채팅 전송·열람
전체가 닫히고 쌍 표면(질문·호감·애프터)도 닫힌다.
제한 계정은 모든 전송 표면에서 `ACCOUNT_RESTRICTED`.
연락처·외부 유도 패턴(전화번호/URL/메신저)은 질문·답변·
채팅 전송 시 서버에서 거부한다(PP-OD-21). 신고는 자동
차단·제재를 만들지 않는다.

## 4. fail-closed / 잔여

1. **피해자 지급**: 지급 line kind 부재 유지. 균등 분배는
   기록만 하며 법률·PG 검토 후 전진 마이그레이션으로 연다.
2. **몰수 귀속**: 귀책 obligation은 `held` +
   `forfeit_record` 기록까지만. `forfeited` 확정 전이는
   외부 검토 전 비활성.
3. **일상 공유 미디어 바이트**: `media_ref` 계약만.
   업로드 검증·당사자 재인가 Edge 발급은 후속 슬라이스.
4. **연락처 값 교환**: 상호 동의 상태까지만. 값 저장·공개
   표면은 별도 결정 후.
5. **Group 유지/재만남**(OD-B6, PP-OD-26): 이번 슬라이스
   범위 밖. 채팅 종료와 Group 생명주기는 분리 유지.
6. 알림 payload에 질문·채팅 본문을 넣지 않는 규칙은
   inbox 이벤트를 새로 만들지 않는 것으로 지킨다(존재
   알림 슬라이스는 후속).

## 5. 검증

- `tests/meeting-db.mjs` (local.sh test, payment-db 뒤):
  투영·비참가자 은닉, venue 전원 동의, 질문 quota/당사자
  전용/답변 1회/일상 공유/tombstone, 채팅 개폐·연락처
  게이트, 출석 창·반경·정확도·상대 확인, 호감 창·상호·
  애프터·Friendship·연락처 동의, worker 완료·정산,
  이의 48h·운영 심사·지급 line 부재, 채팅 purge·신고
  보존, 차단·제한, 동시성(quota race, 중복 webhook race,
  채팅 마감 race), 만료 후 지연 승인 환불, 권한.
- `tests/payment-db.mjs`: 결정 1·2 동작으로 갱신.
- `local.sh upgrade-sprint2-meeting`: `.024`→최신 전진
  업그레이드. `upgrade-formation-all` 체인에 포함.
- 미검증: 실제 PG, Supabase 호스팅 환경, SwiftUI 화면,
  미디어 바이트 발급, Group 유지/재만남.
