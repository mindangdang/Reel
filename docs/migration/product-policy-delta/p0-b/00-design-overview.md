# P0-B 00. 설계 개요 — 승인 정책 추적과 핵심 아키텍처 결정

> 단계: P0-B (기술 아키텍처·기술 계약 설계). 구현이 아니며 설계 동결,
> `LOCAL_COMPLETE`, Gate GO 선언이 아니다.
> 기준선: main `5561799` (PR #114·#115 병합 확인, 2026-12-25).
> 입력: P0-A.1 승인 36개([04 §0](../04-owner-technical-decisions.md)) +
> P0-B 착수 시 추가 승인 8개 + Owner 추가 지시(일상 공유의 질문 편입)
> = 총 44개 승인 선택. 추가 8개와 추가 지시는
> [04 §0.1](../04-owner-technical-decisions.md)에 레지스트리로 기록했다.
> P0-C 갱신: P0-C 착수 추가 승인 6개(OD-B1~B6)를 더해 총 50개이며
> [04 §0.2](../04-owner-technical-decisions.md)가 정본이다.
> PR #110은 Draft로 보존하며 이 설계는 R2 판정을 단정하지 않는다.
> 외부 공급자 실제 연동·원격 배포는 R8/P8 상당 승인 단계 전까지 금지한다.

## 1. 문서 구성과 읽는 순서

| 문서 | 내용 | 주로 답하는 질문 |
|---|---|---|
| [00-design-overview.md](00-design-overview.md) | 이 문서. 추적표, 아키텍처 결정과 대안 | 정책 50개가 어디에 반영됐는가 |
| [01-domain-model.md](01-domain-model.md) | 도메인 경계, ERD, Entity 생명주기, 제약 | 무엇을 저장하는가 |
| [02-plan-discovery-matching.md](02-plan-discovery-matching.md) | Plan·Discovery·Application/Consent 상태머신 | 어떻게 만나게 되는가 |
| [03-reservation-concurrency.md](03-reservation-concurrency.md) | 예약 불변식, lock order, interleaving | 동시성에서 무엇이 깨지지 않는가 |
| [04-payment-settlement.md](04-payment-settlement.md) | 현금 방지금·환불·정산·복구 | 돈이 어디서 어떻게 움직이는가 |
| [05-question-chat.md](05-question-chat.md) | 질문·일상 공유형 답변·임시 채팅 | 만남 전 교류의 경계는 무엇인가 |
| [06-attendance-interest-after.md](06-attendance-interest-after.md) | 참석 판정·호감·애프터 | 만남 이후 판정과 관계는 어떻게 이어지는가 |
| [07-group-reunion.md](07-group-reunion.md) | Group 유지·재만남·면제 | 4인 관계의 생명주기는 무엇인가 |
| [08-api-security-client-contracts.md](08-api-security-client-contracts.md) | API 계약 카탈로그, 보안, SwiftUI 계약 | 어떤 호출이 무엇을 보장하는가 |
| [09-foundation-reuse-migration.md](09-foundation-reuse-migration.md) | `.001`–`.016` 재사용 매트릭스, migration 전략 | 기존 자산을 어떻게 쓰는가 |
| [10-verification-matrix.md](10-verification-matrix.md) | 불변식→테스트→단계 추적 | 무엇으로 검증하는가 |
| [11-open-decisions.md](11-open-decisions.md) | 미해결 분류와 경계 조건 | 무엇이 아직 결정되지 않았는가 |
| [12-design-review.md](12-design-review.md) | 독립/자체 설계 검토와 결함 처분 | 설계가 스스로를 어떻게 비판했는가 |
| [../p0-c-handoff.md](../p0-c-handoff.md) | P0-C 정본 통합 handoff | 정본에 무엇을 어떻게 통합하는가 |

기존 [p0-b-handoff.md](../p0-b-handoff.md) §7의 파일명 기본안 대신
착수 명세의 `p0-b/00`~`12` + `p0-c-handoff.md` 구조를 채택했다.
handoff §4의 설계 범위와 §5 금지 사항, §6 분기 규칙은 그대로 따랐다.
handoff §2의 "기존 정본 수정 금지"에 대해, 착수 명세가 Owner Decision
레지스트리에 추가 승인 8개 반영을 명시했으므로 [04](../04-owner-technical-decisions.md)와
[README](../README.md)의 레지스트리·색인 갱신만 예외로 수행했다.
01·03·05·06 정본 통합은 P0-C 몫으로 남긴다.

## 2. 전체 아키텍처

논리적 도메인 분리는 배포 단위 분리가 아니다. 현재 PostgreSQL/Supabase
기반을 유지하는 모듈러 모놀리스를 기본안으로 한다. 추가 인프라는
필요성과 비용을 입증할 수 있을 때만 제안하며, 이 설계는 신규
마이크로서비스·메시지 브로커·별도 랭킹 서버를 제안하지 않는다.

```text
SwiftUI 앱 (유일한 정식 모바일 클라이언트, ios/ 디자인 정본)
  │  Supabase JWT Bearer
  ├─ RPC (PostgreSQL SECURITY DEFINER 함수): 모든 도메인 쓰기·인가 판정
  ├─ Edge Functions: 사진 발급, 결제 webhook 수신, 공급자 호출 어댑터
  └─ Realtime: invalidation 전용 (상태 정본은 RPC 재조회)
PostgreSQL (Supabase)
  ├─ 도메인 테이블 + UNIQUE/EXCLUDE/CHECK 제약 (불변식의 최종 방어선)
  ├─ RLS deny-by-default, 직접 테이블 접근 차단, RPC만 grant
  ├─ operation_receipt (멱등성), outbox/inbox (알림·외부 작업)
  └─ worker lease (만료·정산·대사 작업의 claim)
Worker (기존 골격 재사용): 만료 전이, outbox dispatch, 결제 대사, 정산 실행
외부 공급자: PASS/얼굴/SMS/APNs/PG 전부 UNKNOWN, P8 전 실제 연동 금지
  └─ PG는 provider-neutral 포트 + local fake로만 설계 (04 문서)
Web: 가입·체험·초대 범위만 (PP-OD-23). 핵심 서비스는 iOS.
Expo/RN: 동결 참조 구현. 신규 UI/UX 기준으로 사용하지 않는다.
```

### 2.1 도메인 경계와 의존 방향

| 도메인 | 소유 Entity (01 문서) | 의존하는 도메인 | 의존하면 안 되는 것 |
|---|---|---|---|
| Identity/Profile/Verification | account, profile, profile_photo, verification | — | Team 이후 전부 |
| Team/Plan | team, team_member, plan, plan_version | Identity | Discovery, Payment |
| Discovery/Application/Consent | discovery_preference, application, application_consent | Team/Plan, Safety(제외 판정) | Payment 내부 상태 |
| Reservation/Meeting | meeting, participant_reservation | Application, Team/Plan | Question, Interest |
| Payment/Commitment/Refund/Settlement | payment_obligation, payment_intent, provider_payment, refund, settlement_case/line, ledger_entry | Meeting, Attendance(판정 결과만) | Discovery, Chat |
| Question/Answer/Chat | question, answer, answer_media, chat_room, chat_message | Meeting(확정·시간), Safety | Payment 내부 |
| Attendance/Interest/After | attendance_evidence, attendance_adjudication, interest, after_request, friendship | Meeting, Safety | Payment 내부(판정 결과만 전달) |
| Group/Reunion | group, group_member, group_retention_vote, reunion_proposal | Meeting, Payment(면제 여부만) | Discovery |
| Safety/Moderation/Notification | block, report, restriction, inbox, outbox, audit_log | Identity (전 도메인이 참조) | — |

순환 의존 방지 규칙:

- Safety의 제외 판정(차단·제한)은 모든 도메인이 **읽기 술어**로만
  참조한다. Safety가 다른 도메인의 상태를 직접 전이시키지 않고,
  차단 cascade는 각 도메인의 전이 함수가 fence를 확인해 수행한다
  (03 §6, 08 §3).
- Payment는 Attendance의 **확정 판정 결과**만 입력으로 받는다.
  Attendance는 정산 상태를 모른다.
- Meeting은 Application의 확정 결과로 생성되며, 이후 Question/Chat/
  Attendance/Group은 meeting_id와 시간 창만 참조한다.

## 3. 핵심 아키텍처 결정과 대안 비교

| ID | 결정 | 대안 | 선택 근거 |
|---|---|---|---|
| AD-01 | 모듈러 모놀리스 유지: Postgres RPC가 쓰기 정본, Edge는 공급자·사진·webhook 경계, worker는 만료·대사 | 도메인별 마이크로서비스 분리 | 현재 규모·팀·검증 자산(RLS/guard/receipt/outbox)이 DB 중심. 분리 시 분산 TX로 예약·결제 불변식이 약해짐. 비용 입증 불가 |
| AD-02 | Plan은 신규 Entity. R2 `team_condition_state` 단일 행 모델은 대체하고 버전·CAS·검증 패턴만 승계 (PP-TD-02) | 조건 행을 Plan으로 재해석 | 팀당 복수 Plan(최대 3 공개)과 신청 snapshot binding을 단일 행으로 표현 불가. 09 문서 근거 |
| AD-03 | 전원 동의 완료 시점에 임시 예약(tentative reservation)을 원자 획득하고, 결제 완료 시 확정 예약으로 승격 | (a) 예약 없이 결제 완료 순서로 확정, (b) 신청 시점부터 예약 | (a)는 결제 후 충돌 시 환불 churn과 금전 분쟁 발생. (b)는 복수 신청 정책(PP-OD-07)과 충돌해 풀을 잠금. 동의 완료가 가장 이른 배타 지점 |
| AD-04 | 현금 결제는 신규 도메인. Credit/Hold의 단위·잔액 의미를 재사용하지 않고 append-only·dedupe·receipt·outbox 패턴만 승계 | 크레딧 원장 금액 단위 변경 | 착수 명세와 01 §0이 명시 금지. 실자금은 환불 실패·부분 실패·대사가 필요해 가상 잔액과 상태 기계가 다름 |
| AD-05 | PG 연동은 provider-neutral 포트 + local fake. 피해팀 지급·몰수 귀속은 외부 검토 전 fail-closed(지급 보류 상태로만 기록) | 특정 PG 전제 설계, 지급 자동화 | PP-OD-05 EXTERNAL_REVIEW_PENDING. 법률 허용성을 가정하지 않음 (04 §7) |
| AD-06 | 추천은 규칙 기반 하드 필터 + 결정적 유사도 랭킹. ML 모델 도입 안 함 | 학습 기반 랭킹 | 초기 데이터 없음. 평가 방법·기대 효과를 입증할 수 없음. 입력 경계와 로그만 설계해 후속 평가 가능하게 함 (02 §3.3) |
| AD-07 | 질문·답변·호감은 당사자 전용 인가를 DB 술어로 강제. 팀 내부 공개 원칙을 승계하지 않음 | 팀 단위 열람 | PP-OD-09-S3, 11-S2가 당사자 전용. 투영(projection) 규칙을 계약에 명시 (05, 06, 08) |
| AD-08 | 일상 공유는 독립 기능으로 복원하지 않고 질문 답변의 한 형태(answer_kind)로만 편입 | Moment/피드 부활, 편입 거부 | PP-OD-24-S1 영구 폐기 + Owner 추가 지시. 쿼터·1회 답변·당사자 전용을 그대로 적용 (05 §3) |
| AD-09 | AI 생성 프로필 사진은 표시 메타데이터와 함께 허용하되 인증·얼굴 확인 사진과 저장·인가를 분리. 실제 사진 최소 1장은 OD-B3 A로 확정 (P0-C) | AI 사진 금지, 무표시 허용 | PP-OD-14-S2 B. 표시 신뢰성과 최소 실제 사진은 11 문서 경계 조건 |
| AD-10 | 성별 조건은 hard filter로 적용하고 상호 조건(양쪽 모두 통과)을 요구 | 소프트 랭킹 신호, 단방향 필터 | PP-OD-08-S1 A. 단방향이면 조건을 건 팀이 원치 않는 상대에게 노출됨. 구성 단위는 Plan별 상대 팀 구성·양측 충족으로 OD-B4 A 확정 (P0-C) |
| AD-11 | 동시성은 READ COMMITTED + canonical lock order + UNIQUE/EXCLUDE 제약의 삼중 방어. SERIALIZABLE 전면 적용 안 함 | SERIALIZABLE 기본, 애플리케이션 락만 | 제약이 최종 방어선이면 격리 수준 상향 없이 불변식 유지 가능. 직렬화 실패 재시도 폭증 회피 (03 §4) |
| AD-12 | 기존 migration `.001`–`.016`은 수정하지 않고 forward migration으로만 확장. Clean Baseline 재선별은 P0-C/P1 경계 유지 | 기존 migration 수정, baseline 즉시 재구축 | AGENTS.md 규칙(적용된 migration 수정 금지)과 OD-23 승인 경계. 09 §5 |

## 4. 승인 정책 50개 추적표 (P0-B 44개 + P0-C 추가 6개)

상태 표기는 [04 §0](../04-owner-technical-decisions.md)의
`APPROVED` / `EXTERNAL_REVIEW_PENDING`을 따르고, 추가 8개는
[04 §0.1](../04-owner-technical-decisions.md)에 기록했다.
"설계 위치"는 이 문서군의 절이며, 계약 ID(PP-C-*)와 불변식 ID(INV-PP-*)는
08·10 문서에서 테스트까지 연결된다.

| # | ID | 선택 | 확정 정책 요지 | 설계 위치 |
|---|---|---|---|---|
| 1 | PP-OD-25 | A | 지속 Team과 개별 Plan 분리 | 01 §3, 02 §2 |
| 2 | PP-OD-12 | B | 최대 4 Team + 동시 공개 Plan 상한 설정 | 02 §2.2 |
| 3 | PP-OD-15 | B | 1인 신청 가능, 최종 성립 전원 명시 동의 | 02 §4 |
| 4 | PP-OD-06 | A | 한 팀 신청, 상대 팀 수락 | 02 §4 |
| 5 | PP-OD-07 | B | 복수 신청 허용, 겹치는 약속 하나만 확정 | 02 §4, 03 |
| 6 | PP-OD-16 | B+D | 활동·시간·지역 필수, 허위 약속 신고 | 02 §2.1, 08 §3 |
| 7 | PP-OD-01 | A | 개인당 현금 10,000원 | 04 §2 |
| 8 | PP-OD-02 | C | 전원 동의 후·확정 전 결제 | 02 §4, 04 §3 |
| 9 | PP-OD-02-S1 | B | 결제 기한 1시간 | 04 §3 |
| 10 | PP-OD-03 | B | 만남 6시간 전까지 전액 환불, 이후 귀책 심사 | 04 §5 |
| 11 | PP-OD-04 | A | 귀책 불참 개인만 몰수 | 04 §6, 06 §2 |
| 12 | PP-OD-05 | D | 피해팀 분배 목표, 법률·PG 검토 후 확정 | 04 §6–7 (EXTERNAL_REVIEW_PENDING) |
| 13 | PP-OD-19 | B | GPS 체크인+상대 확인, 분쟁 시 운영 심사 | 06 §2 |
| 14 | PP-OD-08 | B | 성비 강제 없음, 성별 선호 필터 제공 | 02 §3 |
| 15 | PP-OD-13 | A | 탐색 진입 전 본인 인증·얼굴 확인 | 02 §3.1 |
| 16 | PP-OD-14 | A | 닉네임·나이·성별·실제 사진·취향·팀 소개 공개 | 02 §3, 08 §3 |
| 17 | PP-OD-14-S1 | A | 사진 공개 거부 팀은 추천·탐색 제외 | 02 §3.1 |
| 18 | PP-OD-17 | A | 성립 전 변경 재동의/종료, 성립 후 전원 재동의, 안전 취소 별도 심사 | 02 §4.4, 04 §5 |
| 19 | PP-OD-18 | A | 만 19세 이상, 서울 대학생 생활권 초기 서비스 | 02 §3.1 |
| 20 | PP-OD-09-S1 | C | 결제·미팅 확정 이후 질문 가능 | 05 §2 |
| 21 | PP-OD-09-S2 | B | 개인당 Meeting별 질문 3개 | 05 §2 |
| 22 | PP-OD-09-S3 | B | 특정 개인에게 질문, 당사자만 열람 | 05 §2 |
| 23 | PP-OD-09-S4 | B | 자유 질문, 질문당 답변 1회 | 05 §2 |
| 24 | PP-OD-10-S1 | B | 만남 6시간 전 그룹 채팅 개방 | 05 §4 |
| 25 | PP-OD-10-S2 | A | 예정 종료 시점에 그룹 채팅 종료 | 05 §4 |
| 26 | PP-OD-21 | A | 연락처·외부 유도 제한, 신고·차단·전송 제한 | 05 §2, 08 §3 |
| 27 | PP-OD-11-S1 | B | 실제 만남 중간부터 호감 표시 가능 | 06 §3 (S4와 결합) |
| 28 | PP-OD-11-S2 | A | 수신자는 발신자를 즉시 확인 가능 | 06 §3 |
| 29 | PP-OD-11-S3 | A | 상호 호감 시에만 애프터 신청 가능 | 06 §4 |
| 30 | PP-OD-20 | A | 애프터 성립 후 개인 채팅·Friendship, 연락처 교환 상호 동의 | 06 §4 |
| 31 | PP-OD-26-S1 | B | 전원 유지 의사 표시 시에만 Group 유지 | 07 §2 |
| 32 | PP-OD-26-S2 | A | 1인 재만남 제안, 전원 명시 동의 성립 | 07 §3 |
| 33 | PP-OD-26-S3 | C | 전원 동의로 재만남 방지금 면제 가능 | 07 §3 |
| 34 | PP-OD-24 | A | 일상 공유·미션·교류 보상 MVP 제외 | 05 §3 |
| 35 | PP-OD-22 | A | 파일럿 별도 서비스 이용료 없음 | 04 §2 |
| 36 | PP-OD-23 | A | 웹은 가입·체험·초대 제한, 핵심은 iOS | 08 §5 |
| 37 | PP-OD-12-S1 | B | 팀당 동시 공개 Plan 최대 3개 | 02 §2.2 |
| 38 | PP-OD-03-S1 | B | 6시간 미만 확정 약속은 확정 후 30분 내 취소 전액 환불, 이후 귀책 심사 | 04 §5 |
| 39 | PP-OD-07-S1 | A | 철회·거절 시 상대 팀에 결과만 공개, 개인·사유 비공개 | 02 §4.3 |
| 40 | PP-OD-20-S1 | A | 상호 호감 후 1인 애프터 신청 + 상대 명시 수락 성립 | 06 §4 |
| 41 | PP-OD-11-S4 | B | 실제 참석 확인 후 30분 경과 시 호감 활성화 | 06 §3 |
| 42 | PP-OD-24-S1 | A | 독립 일상 공유 영구 폐기, 사전 질문으로 대체 | 05 §3 |
| 43 | PP-OD-14-S2 | B | AI 생성 프로필 사진 별도 표시 후 허용 | 02 §3.4, 08 §3.3 |
| 44 | PP-OD-08-S1 | A | 선택한 성별 조건을 필수 필터(hard filter)로 적용 | 02 §3.2 |

| 45 | OD-B1 | A | 환불 유예는 만남 시작까지만 (`grace_until` 캡) | 04 §5 |
| 46 | OD-B2 | A | 결제 최소 잔여 15분, 기한 캡 | 04 §3.2 |
| 47 | OD-B3 | A | 실제 사진 최소 1장, AI 표시 추가만, AI-only 금지 | 02 §3.4 |
| 48 | OD-B4 | A | Plan별 상대 팀 성별 구성, 양측 충족 hard filter | 02 §3.2 |
| 49 | OD-B5 | A | 호감 창 쌍 기준 +30분 ~ 종료 후 7일 | 06 §3.1 |
| 50 | OD-B6 | B | Group 유지 투표 종료 후 24시간, 전원 동의만 유지 | 07 §2 |

Owner 추가 지시(일상 공유의 질문 편입)는 승인 선택과 별도로
05 §3에 설계하고, 기존 코드 재사용 조사는 05 §3.3과 09 문서에 기록했다.
추가 지시와 기존 정책의 충돌은 발견되지 않았다. 단, 일상 공유형 답변의
미디어 보존·신고 증거 정책은 질문 정책과 동일하게 적용하며 별도
피드·미션·보상·지속 노출은 만들지 않는다.

## 5. 상태 기계 전체 지도 (요약)

상세 전이표는 각 문서에 있다. 핵심 흐름은 다음과 같다.

```text
Plan: DRAFT → PUBLISHED → (PAUSED | EXPIRED | CLOSED)
Application: APPLIED → CONSENTING → CONSENT_COMPLETE(임시 예약 획득)
             → PAYMENT_PENDING → CONFIRMED(Meeting 생성)
             └→ DECLINED / WITHDRAWN / EXPIRED / INVALIDATED (종료)
Meeting: CONFIRMED → IN_PROGRESS → COMPLETED
         └→ CANCELLED / CANCEL_REVIEW (귀책 심사)
PaymentObligation: DUE → PAID → (REFUND_PENDING → REFUNDED
                                | FORFEITED | SETTLED)
Question: SENT → ANSWERED (답변 1회) / EXPIRED / REMOVED(신고)
ChatRoom: SCHEDULED → OPEN → CLOSED (Group 생명주기와 분리)
Interest: (없음) → SENT → MUTUAL (쌍 성립 시) / WITHDRAWN
AfterRequest: REQUESTED → ACCEPTED / DECLINED / EXPIRED / WITHDRAWN
Group: FORMED → RETENTION_VOTING → RETAINED / DISSOLVED
ReunionProposal: PROPOSED → CONSENTING → CONFIRMED / DECLINED / EXPIRED
```

신청·동의·결제 대기·예약·Meeting 확정은 서로 다른 상태 축이다.
Application 상태, consent 집합, reservation 상태, payment 상태,
meeting 상태를 하나의 enum으로 합치지 않는다 (01 §4, 02 §4).

## 6. 검증과 미해결의 위치

- 핵심 불변식 INV-PP-01~18과 테스트 연결은 [10-verification-matrix.md](10-verification-matrix.md).
  이 단계에서 실행한 테스트는 없으며 전부 `NOT_RUN`이다.
- 미해결 사항은 [11-open-decisions.md](11-open-decisions.md)에
  `RESOLVED_TECHNICAL` / `OWNER_DECISION_REQUIRED` /
  `EXTERNAL_REVIEW_PENDING` / `BLOCKING_NOW` /
  `DEFERRED_WITH_BOUNDARY`로 분류했다. 임의로 APPROVED 처리한 항목은 없다.
- 설계 검토 결과와 P0/P1/P2 결함 처분은 [12-design-review.md](12-design-review.md).
