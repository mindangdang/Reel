# P0-C Handoff — 정본 통합 입력 (소비 완료, 역사 기록)

> P0-C에서 이 handoff를 소비해 정본 통합을 수행했다. 추가 승인
> 6개(OD-B1~B6)를 더한 총 50개 기준이며, 다음 단계 입력은
> [p0-d-handoff.md](p0-d-handoff.md)다.

> P0-B 산출물: [p0-b/00-design-overview.md](p0-b/00-design-overview.md) 이하 13개 문서.
> 기준선: main `5561799` (PR #114·#115 병합). P0-B는 설계 문서이며
> 설계 동결, `LOCAL_COMPLETE`, Gate GO 선언이 아니다.
> P0-C는 이 handoff만으로 별도 추측 없이 정본 통합을 진행할 수 있어야 한다.
> 통합 중 정책 판단이 필요해지면 [p0-b/11-open-decisions.md](p0-b/11-open-decisions.md)의
> Owner 결정 항목으로 되돌리고 임의 확정하지 않는다.

## 1. 통합 대상 정본과 작업

| 정본 | 통합 작업 | 근거 |
|---|---|---|
| `01_PRODUCT_SPEC.md` §0 | 승인 44개 반영(추가 8개 포함), 용어 확정(신청/동의/동의 완료/결제 대기/확정) 기록, 일상 공유 질문 편입 명시 | p0-b/00 §4, 02 §1, 05 §3 |
| `01_PRODUCT_SPEC.md` 본문 | D-02/Q11/Q12/Q13/D-08 충돌 서술의 supersede 범위 명시. 기존 기록 삭제 금지 | 04 §5, p0-b/09 |
| `03_TARGET_ARCHITECTURE.md` | 모듈러 모놀리스, 도메인 경계, PP-C 계약 카탈로그, lock order, 결제 포트 반영. 라운드·크레딧 계약의 대체 표기 | p0-b/00 §2–3, 03, 04, 08 |
| `05_MIGRATION_PLAN.md` | 공식 Task 인수 기준 개정안 (Phase 5·6 중심). 개정 전 기존 기준 유효 원칙 유지 | 05 §4, p0-b/10 §4 |
| `06_EXECUTION_ROADMAP.md` | P0~P8 단계와 P0-B 설계 입력 연결, 잔여 BLOCKING_NOW 표기 | 05 §2, p0-b/11 |
| `phase2b/domain-model/decision-register.md` | §18 신설: 승인 44개, AD-01~12, PP-TD 처분, 기존 결정 재매핑 | p0-b/00, 11 §3 |
| `AGENTS.md` | 정책 전환 서술 갱신 (현재 P0-A.1 이전 상태로 stale). 상호 수락·Team/Plan 분리 승인, 현금 방지금 반영 | 조사 슬라이스 A 불일치 #1 |
| `product-policy-delta/README.md` | P0-B 산출물 색인, 승인 44개 상태 | p0-b/00 |
| `04-owner-technical-decisions.md` | §4 미해결 쟁점 중 추가 승인 8개로 해소된 항목 상태 갱신 | 아래 §2 |

## 2. 추가 승인 8개로 해소된 기존 쟁점

| 기존 쟁점 (04 §4) | 해소 승인 | 남은 것 |
|---|---|---|
| 동시 공개 Plan 상한 수치 | PP-OD-12-S1 B (3개) | 없음 |
| 6시간 미만 당일 약속 취소·환불 | PP-OD-03-S1 B | 경계 해석 OD-B1 기록 |
| 신청 철회·거절 노출 | PP-OD-07-S1 A | 거절·만료 구분 여부 OD-B9 |
| 애프터 수락 규칙 | PP-OD-20-S1 A | 재신청·만료 수치 OD-B14 |
| 만남 중간 정의 | PP-OD-11-S4 B | 기준 단위 OD-B5 |
| 일상 공유 영구 폐기 | PP-OD-24-S1 A + 추가 지시 | 재사용 조사 결과 반영 (p0-b/05 §3.3) |
| AI 사진 공개 | PP-OD-14-S2 B | 실제 사진 최소 요구 OD-B3 |
| 성별 필터 하드/소프트 | PP-OD-08-S1 A (hard) | 구성 단위 OD-B4 |

## 3. 기존 결정 재매핑 입력

- SUPERSEDE 후보 확정 대상: D-02, D-08, Q11, Q12, Q13, PD-Q11~Q13 잔여,
  S1·S2, balance_wait, Round/Ballot, Credit/Hold 잔액 모델,
  team_condition_state 단일 행 모델, Moment/일상 공유 피드.
- MODIFY 재작성 대상: S3~S7, lock order, ASSIGN 원자 commit의
  확정 TX 번역, disclosure matrix, B4 api-catalog (PP-C 신설).
- 유지: 계정·세션·capability, 초대·선택 대기, 차단·신고 taxonomy,
  guard·receipt·outbox·inbox·journal, `[start,end)` 예약,
  사진 Edge 재인가, GPS 지역 원칙, `ios/` 디자인 정본.
- 명제 재정의안 (폐쇄 선언 아님): R-04/GAP-027은 "레거시 결제 경로와
  신규 PG 경로의 분리 및 정산 기록 정합성"으로 재정의 제안.
  Owner 승인 전 증거 기준 확정 금지.
- blocker 지위 유지: SAFE-R2D-08, INV-R2A-01/02, RTD-02.
  R2 `LOCAL_COMPLETE` 미선언, PR #110 Draft 보존.

## 4. P0-C 완료 기준 제안

1. 정본 간 상충 0건. 충돌 서술은 supersede 범위가 명시됨.
2. 승인 44개가 01·decision-register·04에서 동일하게 추적됨.
3. PP-C 계약과 기존 C- 계약의 대응표가 확정됨.
4. OD-B 항목 중 P0-C에서 닫을 수 있는 것과 Owner 결정이 필요한 것이
   분리됨. 임의 확정 0건.
5. Gate GO, LOCAL_COMPLETE, 설계 동결 선언 없음.
6. 다음 단계 P0-D 독립 검증 입력 목록이 명시됨.

## 5. P1~P8 슬라이스 입력 (요약)

단계 정의와 완료 기준은 [05-roadmap-mapping.md](05-roadmap-mapping.md) §2와
[p0-b/10-verification-matrix.md](p0-b/10-verification-matrix.md) §4를 따른다.
P2 본격 구현은 P1 판정 이후, 실제 PG 연동은 Gate 2 공식 판정 이후
P8에서만 가능하다. 미결정 분기는 비활성으로 구현하거나 해당 OD
확정 후로 미룬다.
