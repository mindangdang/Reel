# P0-B 09. Foundation Reuse and Migration Strategy

> 근거는 실제 코드다. 신규 foundation 스택은
> `infrastructure/foundation/supabase/` (migration `.001`–`.016`,
> Edge 2개) + `ios/` SwiftUI다. 레거시 스택
> (`infrastructure/supabase/` migration 169개 + `frontend/` Expo)은
> 참조 동결 대상이며 신규 기준이 아니다. `backend/`는 FastAPI AI
> 게이트웨이로 foundation 백엔드가 아니다.

## 1. 실제 코드 조사 요약 (`.001`–`.016`)

- migration 전수: `infrastructure/foundation/supabase/migrations/`
  `202612200001_foundation.sql` ~ `202612230016_formation_waiting_recovery.sql`,
  총 9,441행, forward-only. enum 타입 0건(상태는 text+CHECK),
  exclusion constraint 0건.
- 테이블 35개 전부 `reel_private` 스키마. 전부 RLS enable이나
  **CREATE POLICY 0건**이다. 즉 RLS 정책 술어가 아니라
  "RLS on + 정책 없음 + 스키마 revoke + SECURITY DEFINER RPC 인가"가
  실제 구조다. 직접 테이블 접근은 어떤 클라이언트 role에도 허용되지 않는다.
- 공개 RPC 47종 전부 SECURITY DEFINER, `search_path=''` 고정,
  jsonb envelope 반환. anon grant는 `invite_preview` 1종,
  service_role grant는 `profile_photo_attest` 1종뿐이다.
- 크레딧·매칭 라운드·후보·투표·홀드 코드는 실제로 없다.
  `matchingEligible` capability 게이트와 조건 모델만 존재한다.
  문서 주장(R1/R2 자산 재사용 가능)과 일치한다.
- canonical lock order가 코드 헤더에 명문화돼 있다
  (`.013`, `.015`, `.016`): live actor session → inviter advisory →
  정렬된 account guard set → capability 재검증 → domain rows →
  receipt/operation/outbox/inbox.
- outbox는 payload 없는 typed producer 구조이며, claim fence +
  커밋 시점 재인가 + ack 분리 + deadletter를 갖춘다. 단 실 provider
  발송·스케줄러·운영 재시도 정책은 없고 로컬 worker 전제다.
  worker 프리미티브에 service_role grant가 없어 실 provider worker는
  별도 DB 접속 권한 설계가 필요하다.
- 사진: 비공개 버킷 2종(`reel-profile-photos` PNG 전용,
  `reel-verification-originals`), storage 정책 0건, Edge
  `profile-photo`가 다중 재인가 + 바이트 동일성 검증으로 중계한다.
  `media_asset`은 계정당 active 사진 1개만 허용한다.
- 조건 모델: `team_condition_version/approval/state` (팀당 1행).
  일정 최소 요건(최소 1일+미래 slot)은 서버에 강제돼 있지 않다.
- 신고 taxonomy(rude/fake/unsafe/spam/other)는 서버에 강제돼 있지
  않고 reason_code 형식만 검사한다.
- receipt/operation에 만료·정리 정책이 없다 (RTD-02 미결 반영).
- `auth_identity.account_id`에 UNIQUE가 없어 계정당 Auth identity
  1개를 스키마가 보장하지 않는다.

문서와 코드의 불일치 전수는 §4에 기록했다.

## 2. 재사용 매트릭스

등급: `RETAIN_AS_IS` / `RETAIN_WITH_ADAPTER` / `MODIFY` /
`SUPERSEDE` / `DEFER`.

| 자산 | 등급 | 코드 근거 | 신규 정책 적합성·보안 영향 | migration 의존성·회귀 범위 |
|---|---|---|---|---|
| account_guard, epoch, access_revoked | MODIFY (P0-D) | `.001:9`, `.002` change_account_guard | epoch는 inbox/outbox 무효화 의미라 safety fence로 재사용 불가. 별도 fence_version 신설, 기존 증거 승계 범위 한정 | fence 분리 회귀 |
| capability 분리 (formation/matching) | MODIFY | `.002`, `.004` account_capability | 탐색 진입 게이트(PP-OD-13)로 재배치. discovery 자격 투영 신설 | forward migration. identity/profile 스위트 |
| identity/session/revoked_session | RETAIN_AS_IS | `.002` | PASS·얼굴 상태 분리 유지 | 없음 |
| profile/interest/consent | MODIFY | `.003`, `.004` | 취향 메타데이터 확장, 공개 범위 동의 문구 개정·재동의 검토 | forward. profile 스위트 |
| media_asset (active 1개) | MODIFY | `.003:29`, `.004` attest | 다중 사진·AI photo_kind 허용으로 부분 유니크 재설계 필요 | forward. 사진 스위트 + Edge |
| profile-photo Edge 재인가 패턴 | RETAIN_WITH_ADAPTER | `functions/profile-photo/` | 탐색 사진·답변 미디어 발급의 기준 패턴. PNG 전용 검증기는 JPEG 정책 결정 필요 | Edge 신규 함수. 사진 인가 테스트 |
| verification originals 분리 | MODIFY (P0-D) | `.003:36-38` 버킷만 존재 | 버킷만 RETAIN. 원본 기록·열람, operator(aal2) 인가, audit_log는 실체 없어 NEW로 신설 | 운영자 표면 신규 검증 |
| 초대 토큰·배치·선택 대기 | RETAIN_AS_IS | `.005`~`.008`, `.016` | Team 형성 흐름 유지. SAFE-R2D-08 잔여 유지 | 없음. invitation 스위트 |
| team 활성 쌍 유일성·최대 4팀 | RETAIN_AS_IS | `.009`, `.010` | PP-OD-12와 정합 | 없음. team 스위트 |
| team_profile revision | RETAIN_WITH_ADAPTER | `.011:179` | 탐색 팀 소개 공개 투영 추가 | forward |
| team_condition 단일 행 모델 | SUPERSEDE | `.011:193-229` | Plan 복수 개체 수용 불가 (AD-02). 검증·정규화·버전·CAS 패턴만 승계 | 신규 Plan 테이블. condition 스위트는 회귀 유지 후 처분 P0-C |
| 일정·활동·지역 검증 함수 | RETAIN_WITH_ADAPTER | `.011` | Plan 필드 검증으로 이식. 최소 요건 서버 강제 신설 필요 | forward |
| formation_block, safety_report | MODIFY | `.007:64`, `.013:49` | cascade를 탐색·신청·예약·결제·질문·채팅으로 확장. taxonomy 서버 강제 신설 | forward. safety 스위트 |
| restricted 안전 표면 | RETAIN_WITH_ADAPTER | `.015` | 제한 계정의 환불·이의·탈퇴 경로 확장 | forward |
| guard lock order | MODIFY | `.013/.015/.016` 헤더 | 신규 writer(Plan·신청·예약·결제·정산)를 03 §4.1 순서에 편입 | 전 도메인 회귀 |
| receipt/operation 멱등성 | RETAIN_WITH_ADAPTER | `.001:14-20`, receipt_lookup | 결제·질문 등 신규 mutation에 적용. 보존 정책은 RTD-02 | forward |
| outbox claim/fence/ack/deadletter | RETAIN_WITH_ADAPTER | `.001/.005/.006`, local-worker.ts | 알림·만료·정산·대사 생산자 추가. 실 provider·스케줄러·운영 정책 신규 | worker 권한 설계 필요 |
| local_inbox 투영 | MODIFY | `.006:36` | destination_kind 확장, 공개 필드 규칙(08 §4) 적용 | forward |
| rate limit bucket | RETAIN_WITH_ADAPTER | `.007:38-52` | 탐색 열람·질문 전송 제한에 적용. 시드값은 로컬 임시값이라 정책 승격 금지 | 수치 확정 필요 |
| Client MutationJournal | RETAIN_WITH_ADAPTER | `ios/Reel/Networking/MutationJournal.swift` | 신규 mutation 슬롯 추가. fail-closed·계정 네임스페이스 유지 | SwiftUI 테스트 |
| SessionFoundation epoch 펜싱 | RETAIN_AS_IS | `ios/Reel/Networking/SessionFoundation.swift` | stale response 차단과 정합 | 없음 |
| FormationAPI DTO·상태 enum 패턴 | RETAIN_WITH_ADAPTER | `ios/Reel/Networking/FormationAPI.swift` | 신규 도메인 DTO를 같은 패턴으로 신설 | SwiftUI 테스트 |
| ios 데모 화면 (후보·방·채팅·일상) | MODIFY | `ios/Reel/Match/`, `ios/Reel/Room/` | 디자인 자산 재사용, 흐름·서버 연결은 신규. Release notConnected 경계 유지 | Simulator 검증 NOT_RUN 유지 |
| 레거시 Moment 설계 | RETAIN_WITH_ADAPTER (설계 이식) | `202612150141_v16_group_moments.sql`, `functions/group-moments/` | 가시성 함수·reserve/publish·읽기 재인가를 질문 답변 인가로 재작성. 코드 이식 아님 | 신규 테이블·Edge |
| 레거시 JPEG 검증기 | RETAIN_WITH_ADAPTER | `functions/memory-photos/jpeg.ts` | 답변 미디어 검증에 이식 검토 | 의존성 확인 필요 |
| 레거시 채팅·호감 구현 | DEFER (참조만) | `frontend/src/features/chat/` 등 | Expo 동결 참조. 신규 기준 아님 | 없음 |
| Story/text share | SUPERSEDE | `202612050027` 등 | 넓은 audience가 당사자 전용과 비양립. 게시 이미 폐기 | 없음 |
| Round/Ballot/묵시 동의 설계 | SUPERSEDE | R4/B2 문서 (코드 없음) | PP-OD-06/15와 충돌 | 문서 처분 P0-C |
| Credit/Hold 설계 | SUPERSEDE | R3 문서 (코드 없음) | 패턴만 승계 (AD-04) | 문서 처분 P0-C |
| pilot-payments (레거시 PortOne) | DEFER (참조만) | `functions/pilot-payments/` | 웹 전용·고정 금액이라 신규 PG 계약 근거 아님. PASS 공유 자산은 보호 | 없음 |

집계: RETAIN_AS_IS 6 / RETAIN_WITH_ADAPTER 11 / MODIFY 7 /
SUPERSEDE 4 / DEFER 2. (행 단위 판정은 위 표가 정본이다.)

## 3. PR #110과 R2 상태

PR #110은 Draft로 보존 중이며 이 설계는 R2 `LOCAL_COMPLETE`를
선언하지 않는다. SwiftUI Simulator 실스택 여정·시각 검수·Release
binary 검증은 NOT_RUN으로 남아 P1 산출물이다. P2 본격 구현은
P1 판정 이후 착수한다.

## 4. 문서-코드 불일치 기록

| # | 불일치 | 처분 |
|---|---|---|
| 1 | AGENTS.md 정책 전환 서술이 P0-A.1 이전 상태 (Team/Plan 분리·상호 수락을 후보로 표기, D-08 잔존) | P0-C 정합화 (p0-c-handoff §1) |
| 2 | OD-19 웹 범위 상태 표기가 handoff(잔여)와 05(확정)에서 다름 | PP-OD-23 A 확정으로 읽고 P0-C에서 정리 |
| 3 | delta 문서 기준선 표기(105adf5/7abfbf1)와 현재 main(5561799) 차이 | 이 설계가 기준선을 명시 |
| 4 | 05 §7 순서도에 P0-A.1 생략 | P0-C 정합화 |
| 5 | planner 주석 "Swift client makes no server calls yet" 노후화, foundation 경로 미분류로 App full 선택 | P0-C/CI 정합화 후보. fail-closed 방향이라 안전하나 비용 구조 |
| 6 | 03 §8 테스트 수치 노후화 | P0-C 정합화 |
| 7 | formation-e2e-http는 F 부분집합이며 CI green이 F 전수 PASS가 아님 | 증거 등급 구분 유지 (10 문서) |
| 8 | condition 최소 요건·report taxonomy 서버 미강제 | 신규 설계에서 강제 신설 (02, 08) |
| 9 | RLS 정책 술어 부재 (정책 0건) | 08 §3.1에 실제 구조로 기록 |
| 10 | worker service_role grant 부재 | 실 provider worker 권한 설계 필요 (P8 전) |

## 5. Migration 전략

- 기존 `.001`–`.016`은 수정하지 않는다. 신규 도메인은 `.017` 이후
  forward migration으로 추가한다 (번호 예약 아님).
- 현금 결제 테이블은 크레딧 설계와 operation 공간을 공유하지 않는다.
- exclusion constraint 도입 시 `btree_gist` 확장 가용성을 먼저
  확인한다. 현재 foundation에 exclusion 사용례가 없어 미확인 상태다.
  가용하지 않으면 예약 배타성을 guard 잠금 + 구간 검사로 구현하는
  fallback을 P3 착수 전 확정한다.
- Clean Baseline(OD-23) 재선별: 현금 결제 도입으로 RM-29~32
  (결제 제거 전제)의 처분을 재분류해야 한다. 신규 환경
  프로비저닝과 기존 환경 종료·삭제는 별도 승인 경계를 유지한다.
- 검증: clean 설치 + upgrade chain(기존 `upgrade-formation-all`
  패턴 확장) + Release isolation 마커 확장을 각 Phase에서 수행한다.
  이 단계에서는 실행하지 않았으므로 전부 NOT_RUN이다.

매트릭스 보완 행 (설계 검토 반영):

| 자산 | 등급 | 근거·처분 |
|---|---|---|
| group / group_member | NEW | foundation에 실구현 없음. 레거시 그룹은 참조만 |
| friendship | NEW | foundation에 실구현 없음. 애프터 성립 조건으로 신설 |
| chat_room / chat_message | NEW | foundation에 실구현 없음. ios 데모 UI만 MODIFY 재사용 |
| team_condition_state 기존 데이터 | SUPERSEDE | Plan으로 이관하지 않는다. 기존 조건 writer 경로는 P2에서 차단하고, 데이터 처분(보존 후 삭제)은 P0-C에서 확정 |
| auth_identity.account_id UNIQUE 부재 | MODIFY | 계정당 identity 연결 정책을 정한 뒤 제약 추가 여부 결정 (OD-B24) |
| 지인 차단 해시 | DEFER | 기존 F-24/C-39 정책은 유지되나 foundation 구현 근거가 없다. 해시 수집의 개인정보 설계를 갖춘 뒤 도입하며, 그 전까지 탐색 하드 필터에서 제외한다 |

운영·인프라 슬라이스: 운영자 표면(취소 심사·판정·신고·대사)은
P4 착수 전 최소 구현이 필요하고, 만료·환불·대사 worker의
스케줄러와 DB 권한 설계는 P3 착수 전 확정한다. P8로 미루지 않는다.
