# Phase 2B B4(2B-03) API 계약 골격 — Muse 초안

- 기준선: `origin/main` `57ca09b` (PR #70 병합: B9 privacy PARTIAL/REVIEW + B3 security DRAFT; PR #69 Q1~Q10 반영, B1 MERGED/COMPLETE, Phase 2A COMPLETE/Gate 1 GO 조건부 이관 유지, OD-23 Strategy B 확정)
- 상태: **DRAFT**. Muse가 근거 조사·계약 명세·추적성·문서 검증을 담당한 초안이며, 공식 B4 COMPLETE가 아니다. 핵심 기술 설계 최종 검증은 Codex 담당이다([codex-review.md](codex-review.md)).
- 공식 인수 기준(05 2B-03, 06 로드맵 B4): 전 액션에 계약 자리와 오류 체계 존재, 상세 확정 시점이 슬라이스로 명시됨. 액션별 계약 상세는 각 슬라이스 첫 단계에서 확정한다.
- 범위: 문서만 포함한다. 제품 코드·SwiftUI·DB/SQL migration·CI·인프라 변경 없음. Phase 2A 역사 산출물 무수정. 정본(01~06, domain-model) 무수정 — 필요 변경은 [handoff.md](handoff.md)에 기록.

## 파일 안내

| 파일 | 내용 |
|---|---|
| [as-is-contract-evidence.json](as-is-contract-evidence.json) | AS-IS 계약 584행 정제 결과(별도 생성, 2A 인벤토리 무수정). 압축 표기+meta 키 범례 |
| [api-catalog.json](api-catalog.json) | TO-BE API 105건 기계 판독 정본(전 필드, REQUIRED 44 착지, Contract 71 처리 방향) |
| [api-contracts.md](api-contracts.md) | 도메인별 설계 근거·흐름, Owner Decision 반영 대조, PR #70 증분 절 |
| [common-conventions.md](common-conventions.md) | 공통 규약 15개 주제(확정/제안/의존 구분) |
| [error-catalog.md](error-catalog.md) | 오류 체계: 정본 33종+확장 43종(사용 73종), 필수 17상황 매핑, transport별 표현 |
| [idempotency-matrix.md](idempotency-matrix.md) | 멱등성·동시성 요구사항 IDEM-01~17+보조 6건 |
| [dependency-register.md](dependency-register.md) | B2/B5/B9/B3·PSD 의존 43건 상태 분류, Gate 1 이관 유지 |
| [traceability.json](traceability.json) | Feature→Contract→API→Entity→INV→Verification→Task 기계 검증용 연결 |
| [codex-review.md](codex-review.md) | Codex 핵심 기술 검증 패키지 REV-01~08 |
| [handoff.md](handoff.md) | 인수인계, 정본 변경 요청, 로드맵 변경 요청, 잔여 리스크 |

## 집계 요약

- AS-IS: 584행 전건 정제. `segment_overapprox` 448행 원인 분류(디스패처 action 세그먼트 448, 공유 가드 417, 위임 체인 391 등), 세그먼트 위치 확정 405/미확정 43. 응답 UNKNOWN 170행 중 해소 13/잔여 157(추측 확정 없음). 중복 0, 폐기 의존 57, 인증 불명확 116.
- TO-BE: API 105건(12개 도메인). 관계 NEW 46/MODIFY 35/REPLACE 12/KEEP 7/RETIRE 5. 확정 수준 CONFIRMED 8/PROPOSED 31/PENDING_DEPENDENCY 37/PENDING_DECISION 29.
- 착지: REQUIRED 44 전건 API 착지점(비API 본체 6건은 근거 병기), 유지 Contract 63 전건 처리 방향(폐기·보류 8 포함 전 71건 기록).
- 오류: 사용 코드 73종 전건이 [error-catalog.md](error-catalog.md)에 존재. 필수 17상황 전건 매핑.
- 멱등성: 최소 대상 전건 포함(IDEM-01~17), REQUIRED API 56건에 중복·키 충돌 오류 참조.
- 규칙 추적성 공백: TEAM 규칙 29건·CREDIT 규칙 17건은 B1 `domain_only`라 API 규칙 참조에 연결되지 않았고, 규칙 참조가 빈 API가 35건이다. 계약-규칙 대조는 슬라이스 단계에서 해소하며, 이 공백을 확정 근거로 승격하지 않는다.
- 의존: 43건(PROPOSED 3/PENDING_DEPENDENCY 24/PENDING_DECISION 16). 크레딧 독립 폐쇄(B5/B8/C4)와 Gate 1 운영 UNKNOWN 이관 유지.

## 표기 규칙

- 설계 확정 수준: `CONFIRMED`(정본·근거 확정) / `PROPOSED`(검토 가능한 초안) / `PENDING_DEPENDENCY`(병렬 Task 결과 필요) / `PENDING_DECISION`(Owner 결정 필요). 근거 없는 추정은 `UNKNOWN`/`PENDING`으로 표시한다.
- 대형 JSON은 압축 표기(짧은 키·스키마 문자열)를 쓰며 각 파일 meta에 범례를 둔다. 정보 손실은 없다.
- B9 PARTIAL/REVIEW·B3 DRAFT의 제안 항목은 확정 계약으로 승격하지 않았다. 미병합 B2/B5 산출물은 확정 기준으로 사용하지 않았다.
- `domain_only`/`segment_overapprox` 연결은 확정 근거로 승격하지 않았다. 새 API를 정의했다는 이유만으로 기존 의존성 폐쇄를 입증했다고 판정하지 않는다.
