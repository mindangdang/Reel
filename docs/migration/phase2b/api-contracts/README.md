# Phase 2B B4(2B-03) API 계약 — B2/B5 통합본

> **Q11~Q13 Delta (기준선 #75):** 공동 TX 및 RTD 수정안은 [B2 공동 경계](../state-concurrency/transaction-boundaries.md), [RTD](../api-contracts/remaining-technical-decisions.md), [검증 QV](../state-concurrency/concurrency-test-matrix.md). 충돌 이전 규칙/기계 집계는 역사 기록; B4 COMPLETE/B5 폐쇄/Gate 2 GO 아님.

> **상태 갱신(2026-12-20 저녁)**: 통합본은 PR #74로 병합됐으나 Q11~Q13 Owner Decision으로 B2/B5 Delta 후 재통합이 필요하고 최종 기술 검증은 그 뒤로 보류한다(INTEGRATED / CODEX_REVIEW_PENDING 유지, B4 COMPLETE 아님). 인수인계는 [../matching-policy-delta/b4-handoff.md](../matching-policy-delta/b4-handoff.md)를 따른다. 아래 계약 중 Q11~Q13과 충돌하는 부분은 현재 목표 계약으로 사용하지 않는다.

- 기준선: `origin/main` `83f239e` (PR #73 B5 병합; PR #72 B2, PR #71 B4 초안, PR #70 B9 PARTIAL/REVIEW + B3 DRAFT, PR #69 Q1~Q10, PR #68 B1 MERGED/COMPLETE, Gate 1 GO 조건부 이관 유지, OD-23 Strategy B 확정)
- 상태: **INTEGRATED / CODEX_REVIEW_PENDING**. B2 상태·동시성 설계와 B5 원장 설계(PARTIAL)를 통합했으나 공식 B4 COMPLETE가 아니다. 최종 기술 검증은 Codex 담당이다([codex-review.md](codex-review.md), [remaining-technical-decisions.md](remaining-technical-decisions.md)).
- 공식 인수 기준(05 2B-03, 06 로드맵 B4): 전 액션에 계약 자리와 오류 체계 존재, 상세 확정 시점이 슬라이스로 명시됨. 액션별 계약 상세는 각 슬라이스 첫 단계에서 확정한다.
- 범위: 문서만 포함한다. 제품 코드·SwiftUI·DB/SQL migration·CI·인프라 변경 없음. Phase 2A 역사 산출물과 01 무수정. 공통 정본은 필요한 범위만 03/05/06과 B1 handoff 연결을 갱신했다.

## 파일 안내

| 파일 | 내용 |
|---|---|
| [as-is-contract-evidence.json](as-is-contract-evidence.json) | AS-IS 계약 584행 정제 결과(별도 생성, 2A 인벤토리 무수정). 압축 표기+meta 키 범례 |
| [api-catalog.json](api-catalog.json) | TO-BE API 105건 기계 판독 정본(전 필드, REQUIRED 44 착지, Contract 71 처리 방향) |
| [api-contracts.md](api-contracts.md) | 도메인별 설계 근거·흐름, Owner Decision 반영 대조, PR #70 증분 절 |
| [common-conventions.md](common-conventions.md) | 공통 규약 16개 주제(확정/제안/의존 구분) |
| [error-catalog.md](error-catalog.md) | 오류 체계: 정본 33종+확장 43종(사용 73종), 필수 17상황 매핑, transport별 표현 |
| [idempotency-matrix.md](idempotency-matrix.md) | 멱등성·동시성 요구사항 IDEM-01~17+보조 6건 |
| [dependency-register.md](dependency-register.md) | B2/B5/B9/B3·PSD 의존 43건 상태 분류, Gate 1 이관 유지 |
| [traceability.json](traceability.json) | Feature→Contract→API→Entity→INV→Verification→Task 기계 검증용 연결 |
| [codex-review.md](codex-review.md) | Codex 핵심 기술 검증 패키지 REV-01~08 |
| [integration-patch-register.md](integration-patch-register.md) | B2/B5 patch proposal 91건 처리 상태, B2↔B5 충돌, 전후 집계 |
| [remaining-technical-decisions.md](remaining-technical-decisions.md) | Codex가 결정할 잔여 기술 쟁점 RTD-01~10 |
| [handoff.md](handoff.md) | 인수인계, 잔여 리스크, 다음 담당자별 의무 |

## 집계 요약

- AS-IS: 584행 전건 정제. `segment_overapprox` 448행 원인 분류(디스패처 action 세그먼트 448, 공유 가드 417, 위임 체인 391 등), 세그먼트 위치 확정 405/미확정 43. 응답 UNKNOWN 170행 중 해소 13/잔여 157(추측 확정 없음). 중복 0, 폐기 의존 57, 인증 불명확 116.
- TO-BE: API 105건(12개 도메인, 통합 전후 동일). 관계 NEW 46/MODIFY 35/REPLACE 12/KEEP 7/RETIRE 5. 확정 수준 CONFIRMED 7/PROPOSED 32/PENDING_DEPENDENCY 28/PENDING_DECISION 38. CREDIT-02는 공개 mutation에서 APPT-02 단일 트랜잭션 내부 batch로 성격이 바뀌었다.
- 착지: REQUIRED 44 전건 API 착지점(비API 본체 6건은 근거 병기), 유지 Contract 63 전건 처리 방향(폐기·보류 8 포함 전 71건 기록).
- 오류: 사용 코드 73종 전건이 [error-catalog.md](error-catalog.md)에 존재. 필수 17상황 전건 매핑.
- 멱등성: 최소 대상 전건 포함(IDEM-01~17), REQUIRED API 56건에 중복·키 충돌 오류 참조.
- 규칙 추적성: TEAM 규칙 29/29, CREDIT 규칙 001~017 중 16/17을 B2/B5 연결 제안으로 API에 연결했다(CREDIT-009는 조건부 제외로 미연결). 규칙 참조가 빈 API는 35건에서 13건으로 줄었다. 연결은 목표 계약 참조이며 `domain_only` 증거 수준을 확정 근거로 승격하지 않는다.
- 의존: B2/B5 설계 의존은 통합으로 해소·재분류했고, 잔여는 정책 결정·B3/B6/B9·Codex 기술 결정으로 분리했다([dependency-register.md](dependency-register.md)). 크레딧 독립 폐쇄(R-04/GAP-027, B8/C4)와 Gate 1 운영 UNKNOWN 5건 이관은 유지한다.
- 패치: B2/B5 patch proposal 91건 — APPLIED 75, ALREADY_SATISFIED 1, CONFLICT 3, PENDING_DEPENDENCY 4, PENDING_DECISION 5, OUT_OF_SCOPE 3([integration-patch-register.md](integration-patch-register.md)).

## 표기 규칙

- 설계 확정 수준: `CONFIRMED`(정본·근거 확정) / `PROPOSED`(검토 가능한 초안) / `PENDING_DEPENDENCY`(병렬 Task 결과 필요) / `PENDING_DECISION`(Owner 결정 필요). 근거 없는 추정은 `UNKNOWN`/`PENDING`으로 표시한다.
- 대형 JSON은 압축 표기(짧은 키·스키마 문자열)를 쓰며 각 파일 meta에 범례를 둔다. 정보 손실은 없다.
- B9 PARTIAL/REVIEW·B3 DRAFT의 제안 항목은 확정 계약으로 승격하지 않았다. B2/B5 병합 설계 중 합의된 기술 결정만 반영하고, 실패 receipt·TTL·HTTP status·정수 직렬화 등 미합의 선택은 RTD로 분리했다.
- `domain_only`/`segment_overapprox` 연결은 확정 근거로 승격하지 않았다. 새 API를 정의했다는 이유만으로 기존 의존성 폐쇄를 입증했다고 판정하지 않는다.
