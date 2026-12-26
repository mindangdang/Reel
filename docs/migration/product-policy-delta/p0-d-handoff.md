# P0-D Handoff — 독립 검증 입력

> P0-C 산출물 (2026-12-25). 기준선 main `04eae9a`
> (PR #114·#115·#116 병합). P0-D는 별도 대화 기록이나 정책
> 추측 없이 이 문서와 아래 정본만으로 전체 설계를 검증한다.
> 설계 동결 여부는 P0-D가 판단하며, P0-C는 이를 선결하지 않았다.
> R2 `LOCAL_COMPLETE` 미선언, PR #110 Draft 보존, Gate GO 선언 없음.

## 1. 공식 정본과 우선순위

충돌 시 아래 순서로 우선한다.

1. 승인 레지스트리: [04-owner-technical-decisions.md](04-owner-technical-decisions.md) §0~§0.2 (승인 50개)
2. 제품 정본: [../01_PRODUCT_SPEC.md](../01_PRODUCT_SPEC.md) §0
3. 아키텍처 정본: [../03_TARGET_ARCHITECTURE.md](../03_TARGET_ARCHITECTURE.md) §0
4. 기술 설계 세부: [p0-b/00-design-overview.md](p0-b/00-design-overview.md) 이하 13개 문서
5. 계약 대응: [06-contract-supersession.md](06-contract-supersession.md)
6. 실행 단계: [../06_EXECUTION_ROADMAP.md](../06_EXECUTION_ROADMAP.md) §4.10, migration 전략은 [../05_MIGRATION_PLAN.md](../05_MIGRATION_PLAN.md) §0
7. 결정 이력: [../phase2b/domain-model/decision-register.md](../phase2b/domain-model/decision-register.md) §16~§18

구정책 본문(01 §1~§6, 03 §1~§9, 05 §1~§13, 06 §1~§4.9)은 승인
이력이며 활성 정책이 아니다. `AGENTS.md`와 `docs/DEVELOPMENT.md`의
활성 지시는 P0-C에서 정합화했다.

## 2. 승인 50개 추적

- §0: P0-A.1 승인 36개. §0.1: P0-B 착수 추가 8개. §0.2:
  P0-C 착수 추가 6개(OD-B1~B6).
- 추적표: [p0-b/00](p0-b/00-design-overview.md) §4 (#1~50).
- PP-OD-05 피해팀 분배만 방향 승인 + EXTERNAL_REVIEW_PENDING.
- 신규 승인 6개 기술 번역: OD-B1 `grace_until` 캡, OD-B2 최소
  잔여 15분·기한 캡, OD-B3 실제 사진 ≥1·AI 표시 추가, OD-B4
  Plan 단위 성별 구성·양측 충족, OD-B5 호감 창 쌍 기준, OD-B6
  Group 투표 24시간. 경계 포함 여부 해석은 04 §0.2에 기록했고
  검증 대상이다.

## 3. 대체 관계·계약·불변식

- 기존 정책 대체: D-02·Q11·Q13 SUPERSEDE, D-08·Q12 SUPERSEDE,
  S1·S2 SUPERSEDE, S3~S7 MODIFY. 전체 대응은
  [06-contract-supersession.md](06-contract-supersession.md).
- Architecture Decision AD-01~12: [p0-b/00](p0-b/00-design-overview.md) §3.
- Technical Contract PP-C-01~34: [p0-b/08](p0-b/08-api-security-client-contracts.md).
  PP-C-28~34는 요약 계약이며 표 수준 보완이 구현 단계 착수 전 조건이다.
- Invariant INV-PP-01~18, Verification T-PP-01~52:
  [p0-b/10](p0-b/10-verification-matrix.md). 전부 NOT_RUN이다.
- Foundation 재사용 30행: [p0-b/09](p0-b/09-foundation-reuse-migration.md).

## 4. 단계 의존성과 미해결

- P0-A→P0-A.1→P0-B→P0-C→P0-D→P1→P2→P3→P4→P5→P6→P7→P8.
  단계별 정의는 06 §4.10.1. P3·P4는 계약 선행 확정과 구현
  순서를 구분한다. Gate 2 공식 판정은 P7 말미/P8 진입 전이다.
- 미해결 OD-B1~B25 전수 대조와 결정 일정:
  [p0-b/11](p0-b/11-open-decisions.md) §5.
- BLOCKING_NOW: OD-B7 지급 활성화(법률·PG), OD-B18
  SAFE-R2D-08·INV-R2A-01/02, OD-B25 btree_gist(P3 착수 전).
- 기존 Foundation blocker: SAFE-R2D-08, INV-R2A-01/02, RTD-02,
  R2 `LOCAL_COMPLETE` 미선언, PR #110 Draft, 공급자 전부 UNKNOWN.

## 5. P0-D 집중 검증 항목

1. 예약·결제 경쟁 조건 (임시 예약 획득, EXCLUDE, lock order)
2. 임시 예약 만료와 지연 PG 승인 (승인 시각 기준 유효성)
3. 중복 결제 및 환불 누락 (intent 유일성, webhook 멱등, 대사)
4. FIFO 공정성 및 lock ordering (barging, 교착 부재)
5. 사진·질문·호감·채팅 인가 (발급 재평가, 당사자 전용, 서버 시간)
6. 차단 cascade 및 정산 의무 보존 (epoch fence, 의무 접근 유지)
7. 신규 승인 6개와 상태머신의 정합성 (경계 포함 여부 포함)
8. 기존 계약 supersede의 정확성 (C-71 대응, 증거 승계 범위)
9. Foundation 재사용 판단의 타당성 (실제 코드 근거 대조)
10. P1~P8 구현 가능성 및 Gate 조건 (결정 선행조건, 순환 의존성)

검증 결과는 verdict와 P0/P1/P2 결함, 잔여 BLOCKING_NOW,
설계 동결 가능 여부를 명시한다. Gate 2 판정이 아니다.
