# P0-B 10. Verification Architecture

> P0-B 작성 시점에는 실행한 테스트가 없어 아래 T-PP가 전부
> `NOT_RUN`이었다. 현재 상태는 §0(2027-01-01)을 따르며,
> §1 이하의 T-PP 정의는 추적 기준으로 보존한다.
> mock·CI 결과를 공급자·스테이징·실기기 검증으로 승격하지 않는다.
> 상태 분리 `LOCAL_COMPLETE / PROVIDER_INTEGRATED / OFFICIAL_GATE_PASS`를 유지한다.

## 0. 현재 검증 상태 (2027-01-01, main `ddd4701`)

로컬 도메인 구현은 Sprint 1~4까지 병합됐고, DB/HTTP 스위트와
upgrade 체인이 `infrastructure/foundation/local.sh`에 등록돼
CI에서 실행된다. 아래 표는 기능별 상태이며, 스위트 존재는
이 문서 작성 시점의 PASS 선언이 아니다. 최신 PASS 근거는 각
병합 PR의 check runs와 [06 §2.2](../../06_EXECUTION_ROADMAP.md)를
따른다.

| 기능 | Backend | SwiftUI | 통합 테스트 | 공급자 |
|---|---|---|---|---|
| 가입·세션·프로필 | 로컬 구현 | 로컬 연결, Release 차단 | 등록됨 | SMS·소셜 로그인 미연동 |
| PASS·얼굴 게이트 | 상태·자격 합성만 | 시연만 | 상태 전이만 | 미연동 |
| 초대·팀·조건 | 로컬 구현 | 서버 연결 | 등록됨 | 초대 SMS/Push fake |
| 차단·신고 | 로컬 구현 | 서버 연결 | 등록됨 | 해당 없음 |
| Plan·Discovery·사진 | 로컬 구현 | 서버 연결 | 등록됨 | 로컬 Storage만 |
| 신청·동의·예약 | 로컬 구현 | 서버 연결 | 등록됨 | 해당 없음 |
| 결제·환불 | 로컬 구현(fake) | 서버 연결 | 등록됨 | 실 PG 미연동, 지급 fail-closed |
| Meeting·질문·채팅·출석 | 로컬 구현 | 서버 연결 | 등록됨 | 해당 없음 |
| 호감·애프터·Friendship | 로컬 구현, Q29~Q31/Q40은 PR #158 미병합 | 서버 연결 | 등록됨 | 연락처 교환 제외(Q27 C) |
| Group·재만남·면제·재만남 결제 | 로컬 구현 | 서버 연결 | 등록됨 | 결제는 fake |
| 답변 미디어·Inbox | 로컬 구현 | 서버 연결 | 등록됨 | Push 발송 없음 |
| 정산·금융 운영 | 로컬 API | 콘솔 없음 | 등록됨 | 실 PG 대사 대상 없음 |
| 신고 심사·계정 제한 | 로컬 API | 제한 계정 Home만 | 등록됨 | 해당 없음 |
| Worker 운영 관찰 | 로컬 API | 콘솔 없음 | 등록됨 | 호스팅·스케줄러 미등록 |
| 운영자 인가·감사 | 로컬 API | 콘솔 없음 | 등록됨 | 권한 미시딩 |
| 웹 표면·AI | foundation 구현 없음 | 시연만 | 없음 | UNKNOWN |

공급자는 전 항목 `CONFIGURED_VERIFIED` 0건이다(Supabase
호스팅, SMS, PASS, 얼굴, APNs, PG, AI, 소셜 로그인).
Q1~Q40 단계 구분은 [04 §0.6](../04-owner-technical-decisions.md)이
정본이고, 출처·복구 등급은
[복구 레지스트리](../owner-decision-q1-q40-recovery.md)가 정본이다.
선택은 40/40 확정이나 질문·선택지 원문은 0/40 회수이며,
Q1~Q4는 묶음 추인, Q34·Q35·Q38·Q39는 번호 충돌 상태다.
정책 승인·구현 완료를 검증 완료나 운영 활성화로 읽지 않는다. Q10/Q27 C/Q29/Q30/Q31 B/Q40은 PR #158(미병합,
migration `.047`)에 구현됐고 로컬 DB 스위트는 통과했으나,
head `69579f3` CI는 17개 중 foundation 1개가 실패해 검증
완료가 아니다. Q6~Q9는 #155 병합으로 구현·검증됐으나 운영
활성화는 아니다. 로컬·CI 통과를 운영 검증으로 승격하지 않으며,
Production 인수 조건은 [06 §4.10.4](../../06_EXECUTION_ROADMAP.md)
체크리스트가 정본이다.

남은 fail-closed 갭: 운영자 콘솔 부재, 업무 권한 미시딩,
피해자 지급 fail-closed, SAFE-R2D-08·INV-R2A-01/02,
Release 빌드 차단. orphaned media reservation cleanup과
채팅 이력 cursor는 실제 결함·운영 필요성이 확인되지 않아
독립 작업으로 배정하지 않으며, 확인되면 기존 작업에 통합한다. 재만남 venue/question/chat 도달성과
payment/settlement inbox producer는 각각 `.034`, `.035`로
해소됐다. 4인 화면 여정은 하네스 구현 완료·라이브 실행
NOT_RUN이며, 라이브 실행 전에는 SCREEN_PASS가 아니다.

## 1. 테스트 계층

| 계층 | 대상 | 기존 자산 |
|---|---|---|
| Domain/state-machine | 상태 전이표 전수, 종료 상태 불변 | 신규 작성 (전이표는 02·05·06·07) |
| DB invariant | UNIQUE/EXCLUDE/CHECK 위반 시도 | 기존 DB 스위트 패턴 승계 |
| Concurrent transaction | 03 §5 interleaving 재현 | 기존 동시성 테스트 패턴 승계 |
| RLS/grant/authorization | 직접 테이블 접근 거부, IDOR, 존재 비공개 | 기존 인가 테스트 패턴 승계 |
| API contract | PP-C 계약 schema·오류 taxonomy·멱등 replay | 신규 |
| Fake PG fault-injection | 04 §4 F1~F16 | local fake provider (04 §8) |
| Worker crash/recovery | lease 만료, stale worker, outbox 재처리 | 기존 worker 테스트 패턴 승계 |
| Migration/upgrade | forward migration clean/upgrade | 기존 upgrade 스위트 패턴 승계 |
| SwiftUI integration | 화면·상태·journal 복구 | PR #110 검증 잔여와 분리 (P1) |
| Local real-stack E2E | 전 여정 로컬 스택 | 기존 formation E2E harness 패턴 승계 |

기존 테스트 자산의 실제 경로와 재사용 판단은
[09-foundation-reuse-migration.md](09-foundation-reuse-migration.md)에 기록했다.

## 2. 추적 매트릭스 (Owner Decision → Contract → Invariant → Test → Phase)

| Owner Decision | Contract | Invariant | Test ID (NOT_RUN) | Phase |
|---|---|---|---|---|
| PP-OD-25, 12, 12-S1 | PP-C-01, 02 | INV-PP-01, 02 | T-PP-01 동시 publish 상한, T-PP-02 팀 상한 | P2 |
| PP-OD-16 | PP-C-01, 25 | — | T-PP-03 필수 입력·허위 신고 | P2 |
| PP-OD-13, 14, 14-S1, 18 | PP-C-03, 04 | INV-PP-09 | T-PP-04 자격·사진 동의 필터, T-PP-05 비인가 사진 발급 거부 | P2 |
| PP-OD-08, 08-S1 | PP-C-03 | — | T-PP-06 성별 hard filter 상호 조건 | P2 |
| PP-OD-14-S2 | PP-C-04 | — | T-PP-07 AI 표시 메타데이터 강제, 인증 사진 발급 거부 | P2 |
| PP-OD-06, 15, 07 | PP-C-05, 06 | INV-PP-03, 04, 11 | T-PP-08 전원 동의 전 확정 불가, T-PP-09 복수 신청·겹침 유일 확정 | P3 |
| PP-OD-07-S1 | PP-C-07, 08 | — | T-PP-10 철회·거절 결과만 투영, 개인·사유 비공개 | P3 |
| PP-OD-17 | PP-C-06, 12 | INV-PP-11, 12 | T-PP-11 Plan 변경 재동의, T-PP-12 차단 후 확정 불가 | P3 |
| PP-OD-01, 02, 02-S1 | PP-C-09, 10 | INV-PP-07, 08, 13 | T-PP-13 금액 서버 도출, T-PP-14 중복 intent·webhook, T-PP-15 기한 만료 부분 결제 환불 | P4 |
| PP-OD-03, 03-S1 | PP-C-12 | INV-PP-14 | T-PP-16 6시간 전 환불, T-PP-17 30분 유예 경계, T-PP-18 이중 환불 불가 | P4 |
| PP-OD-04, 05 | PP-C-26, 27 | INV-PP-15 | T-PP-19 귀책 개인만 몰수, T-PP-20 payout 보류 fail-closed | P4/P6 |
| PP-OD-09-S1~S4, 21, 24-S1 | PP-C-13, 14, 15 | INV-PP-06, 09 | T-PP-21 쿼터 동시 차감, T-PP-22 답변 1회, T-PP-23 당사자 외 열람 거부, T-PP-24 일상 공유형 답변 인가 | P5 |
| PP-OD-10-S1, 10-S2 | PP-C-16 | INV-PP-10 | T-PP-25 개폐 경계 서버 시간 판정, T-PP-26 종료 후 전송 거부 | P5 |
| PP-OD-19 | PP-C-17, 18, 26 | INV-PP-16 | T-PP-27 GPS 원본 미저장, T-PP-28 GPS 단독 자동 몰수 불가, T-PP-29 판정 불일치 심사 | P6 |
| PP-OD-11-S1, S2, S4 | PP-C-19, 20 | INV-PP-09 | T-PP-30 활성화 시각 쌍 기준, T-PP-31 수신자 전용 공개, T-PP-32 동시 상호 성립 1회 | P6 |
| PP-OD-11-S3, 20, 20-S1 | PP-C-21, 22 | — | T-PP-33 상호 호감 전 애프터 불가, T-PP-34 명시 수락 성립, T-PP-35 연락처 상호 동의 | P6 |
| PP-OD-26-S1 | PP-C-23 | — | T-PP-36 전원 유지 동의, 미응답 해소, 거절자 비공개 | P6 |
| PP-OD-26-S2, S3 | PP-C-24 | INV-PP-03 | T-PP-37 재만남 전원 동의, T-PP-38 면제 원자 확정, T-PP-39 일정 충돌 거부 | P6 |
| PP-OD-22, 23 | PP-C-09, 웹 표면 | — | T-PP-40 이용료 부재, 웹 핵심 계약 비노출 | P4/P7 |

## 3. 필수 시나리오 범주

각 Phase 구현 PR은 happy path 외에 아래를 포함해야 한다.

- timeout: 결제 기한, 동의 기한, 투표 기한 경계값 (서버 시간 기준).
- 중복 요청: 같은 idempotency key 재전송, 중복 webhook, 중복 답변.
- 경쟁 조건: 03 §5 interleaving 전수.
- stale snapshot: Plan 변경 후 구 digest 동의, 오래된 탐색 결과 신청.
- 부분 실패: 부분 결제, 환불 unknown, worker crash, PG 승인 후 반영 실패.
- 안전 cascade: 차단·제한·해체·탈퇴가 진행 중 신청·확정·정산에
  미치는 영향과 의무 보존.
- 인가 거부: IDOR, 존재 비공개, 당사자 전용 정보의 제3자 접근,
  종료 후 채팅 전송, 인증 원본 발급 시도.

## 4. 단계별 검증 게이트

| Phase | 완료 증거 | 비고 |
|---|---|---|
| P1 | PR #110 Simulator 여정·시각 검수, R2 판정 근거 | 필수 항목 NOT_RUN이면 LOCAL_COMPLETE 선언 보류 |
| P2 | Plan·탐색 로컬 여정, 비인가 사진 거부 | 정확 GPS 입력 0건 확인 |
| P3 | 동시 수락·철회·만료 경합 이중 확정 0건 | receipt replay 포함 |
| P4 | fake PG fault-injection F1~F16 | 실제 PG는 P8 |
| P5 | 쿼터 우회·비인가 접근·종료 후 접근 차단 | 일상 공유형 답변 포함 |
| P6 | 판정→정산 연쇄 멱등성, 호감 공개 규칙 | 자동 몰수 부재 확인 |
| P7 | 전 여정 로컬 E2E PASS/NOT_RUN 표 | Gate 2 판정 입력, GO 선언 아님 |
| P8 | 공급자별 PROVIDER_INTEGRATED 증거 | Gate 2 공식 판정 이후 |

## 5. 설계 검토 반영 추가 테스트 (전부 NOT_RUN)

| Test ID | 시나리오 | Phase |
|---|---|---|
| T-PP-41 | 두 Plan 교집합 도출, 지역 불일치 신청 거부, 최소 길이 미만 거부 | P3 |
| T-PP-42 | 다른 idempotency key 중복 intent 차단, 중복 승인 자동 환불 | P4 |
| T-PP-43 | waived Meeting 정산·취소에서 금전 line 부재 | P6 |
| T-PP-44 | 취소·전원 불참 Meeting의 Group 투표 미개시·해소 | P6 |
| T-PP-45 | EXCLUDE 위반 시 동의 행 보존, 만료 tentative 해제 후 획득 | P3 |
| T-PP-46 | FIFO barging 방지, 확정 시 겹침 신청 cascade | P3 |
| T-PP-47 | 대칭 중복 신청 dedupe | P3 |
| T-PP-48 | 사진 발급 시 하드 필터 재평가, 동의 철회 후 재발급 중단 | P2 |
| T-PP-49 | 차단 시 채팅 방 전체 전송 차단, 질문·호감 수신자 술어 | P5/P6 |
| T-PP-50 | 재동의 상태 전이, 구 digest 동의 무효 | P3 |
| T-PP-51 | lock order 교착 부재 (차단 TX vs 동의 완료 TX 동시 실행) | P3 |
| T-PP-52 | 투영 누출 부재 (동의 진행, 결제 이진 상태, Realtime 채널) | P3/P5 |

단계 경계 정정: 이중 확정 0건 게이트는 확정 전이가 일어나는
P4에서 검증하고, P3 게이트는 동의·예약 경합까지로 한정한다.
P2 게이트의 OD-B3(AI 사진 최소 요구)과 OD-B4(성별 필터 단위)는
P0-C 추가 승인으로 확정됐으므로 확정 정책을 검증 기준으로 쓴다.
잔여 세부(허위 표시 제재, 구성 표현 방식)는 P2 착수 전 확정한다.
AI-only 노출 제외는 확정 정책으로 검증한다.

## 6. P0-D 보완 (전부 NOT_RUN)

INV-PP-14~18 정의: 14 동일 provider_payment에 대한 활성 환불은
1개 이하이며 obligation당 누적 유출은 10,000원 이하. 15 몰수는
귀책 개인 obligation에만 귀속되고 참석자·면책자는 전액 환불
대상이다. 16 GPS 증거만으로 몰수 전이가 발생하지 않는다.
17 waived obligation에는 금전 line이 존재하지 않는다. 18 피해팀
지급 line은 외부 검토 전 존재하지 않으며 지급 총액은 몰수 총액을
초과하지 않는다.

| Test ID | 시나리오 | Phase |
|---|---|---|
| T-PP-53 | 기한 내 승인·지연 webhook·만료 worker 경합의 결정성 | P4 |
| T-PP-54 | 만료 tentative 기회적 해제 부재, 신청 단위 만료 원자성 | P3 |
| T-PP-55 | refund·settlement line 이중 유출 상한 위반 시도 거부 | P4 |
| T-PP-56 | paid 이후 새 intent 생성 거부, lease 재claim 외부 호출 dedupe | P4 |
| T-PP-57 | 차단 후 webhook 확정 거부, 읽기 계약 차단 술어 | P3/P5 |
| T-PP-58 | Plan 변경 race에서 구 digest 확정 거부 | P3 |
| T-PP-59 | 미커밋 대기자 FIFO 역전 부재, 삽입 순서 교착 부재 | P3 |
| T-PP-60 | OD-B1 캡·OD-B2 15분·OD-B3 AI-only·OD-B6 24시간 경계 직전/동일/직후 | P2/P4/P6 |
| T-PP-61 | Group 투표 2회차 분리, 과거 decline 무영향 | P6 |
| T-PP-62 | 동시 확정 Meeting 유일성, digest 직접 삽입 거부, 지급 상한 | P3/P4 |

동시성 테스트는 결정적 interleaving 하네스(배리어)를 요구하며
단순 병렬 실행으로 대체하지 않는다. 각 T-PP는 계층·경계값 쌍·
oracle을 구현 PR에서 명시한다. 미결정 기본안을 기대값으로 박은
기존 테스트(T-PP-44·46·49)는 해당 Owner 결정 전까지
POLICY_NOT_DECIDED로 취급한다.
