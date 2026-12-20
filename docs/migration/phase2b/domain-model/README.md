# Phase 2B B1(2B-01) — 공통 도메인 모델·ERD 골격

- 기준선: `origin/main` `08c033bd349bd6e0ee6f77d1c36933d49d2317b3` (PR #67 병합 커밋, 2026-12-20 조회)
- 브랜치: `phase2b/domain-model`
- 전제: PR #67 MERGED, Gate 1 GO(조건부 — 2A-04 부분 충족과 1.5-1 운영 UNKNOWN 5항목의 후속 이관을 Owner가 병합으로 수용), OD-23 Strategy B(Clean Baseline) 채택 확정. 신규 Supabase 프로비저닝과 기존 환경 종료·삭제는 별도 승인 대상이며 미승인이다.
- 담당: Muse (06 로드맵의 B1 담당을 Codex에서 변경. 근거와 경계는 [06 §7 배분 원칙](../../06_EXECUTION_ROADMAP.md)과 [handoff.md](handoff.md) 참조 — B1은 개념·논리 모델과 문서 정합까지이며, 상세 DB·트랜잭션·보안 아키텍처는 B2~B9의 Codex 작업으로 이관한다.)

## 설계 범위

이 패키지는 [05 §5](../../05_MIGRATION_PLAN.md)의 2B-01 인수 기준 — "전 REQUIRED 규칙이 모델에 자리 있음, 도메인 상세는 슬라이스로 명시 이관" — 을 충족하기 위한 **개념적·논리적 데이터 모델**이다.

포함한다:

- 신규 Owner Decision(OD-02/03/07/09/10)의 정본 01~06 반영과 집계 재계산 ([decision-register.md](decision-register.md))
- 도메인 경계, 핵심 엔티티, 식별자, cardinality, 소유권, 생명주기 개요, 도메인 간 의존성 ([domain-model.md](domain-model.md))
- Mermaid ERD 골격 ([erd.md](erd.md))
- 횡단 불변식, 강제 계층 후보, 위반 사례, 검증 기준 ([invariants.md](invariants.md))
- Feature/Rule/Contract → 모델/Task traceability ([traceability.json](traceability.json))
- B2~B9 설계 입력·잔여 OD·차단 조건·검증 기준 ([handoff.md](handoff.md))

포함하지 않는다 (후속 Task 이관):

- 구체적인 SQL constraint, lock, isolation level, RLS policy, 트랜잭션·worker 구현 설계 (B2 상태머신·동시성, B3 보안 경계, B5 원장, B6 APNs/queue)
- 액션별 API 계약 상세 (B4 계약 골격, 이후 Phase 3~6 슬라이스 첫 단계)
- Clean Baseline 포함/제외 객체의 최종 확정 (B8), 개인정보 보존 기간 수치 (B9)
- 제품 코드·DB·SQL migration·CI·운영 환경 변경, 실제 객체 삭제, 프로비저닝

## 결과 요약

- **Feature**: 총 63건 유지, REQUIRED 45 → **44**, UNDECIDED 9, RETIRED 9 → **10** (F-23 연락처 회원 조회 폐기, OD-07). F-25/F-38/F-45는 신규 Friendship·Group 생명주기 결정으로 재정의했다.
- **Contract**: 총 71건(C-01~C-71) 유지. C-06(연락처 회원 조회) 폐기로 폐기·보류 7 → **8**, 유지 계약 64 → **63** (조건부 C-35/C-69 포함). C-54 사진 공개 시점, C-58 그룹 수명, C-42 호감·친구, C-20/C-53 조건 승인, C-50 자격 상태 분리 등 영향 계약을 갱신했다.
- **OD**: 총 23건, RESOLVED 2 / PARTIALLY_RESOLVED 15 → **17** (OD-07·OD-10이 OPEN에서 부분 결정으로 이동) / OPEN 5 → **3** (OD-11/13/22) / DEFERRED 1. 부분 결정된 OD는 RESOLVED로 올리지 않았다.
- **Removal**: RM-39(연락처 회원 조회 잔재, F-23/C-06 폐기) 신설로 총 38 → **39**건.
- **모델 핵심**: Team(2인)·Group(4인)·Friendship(개인 쌍)의 생명주기를 분리하고, 가입·PASS·얼굴 확인·매칭 자격을 독립 상태로 분리했으며, 조건 초안 버전과 라운드 적용 버전을 분리했다. 활성 팀 상한 4는 실제 생성된 활성 팀만 산입한다.
- **불변식**: INV-01~INV-24. 각 항목에 요구사항, 강제 계층 후보, 위반 사례, 검증 기준, 담당 후속 Task를 지정했다. 강제 계층은 후보이며 확정 설계가 아니다.

## 입력과 근거 표기

- 정본: [01 제품 명세](../../01_PRODUCT_SPEC.md), [03 목표 아키텍처](../../03_TARGET_ARCHITECTURE.md), [04 Removal](../../04_REMOVAL_MANIFEST.md), [05 Migration Plan](../../05_MIGRATION_PLAN.md), [06 실행 로드맵](../../06_EXECUTION_ROADMAP.md). 제품 정책은 01, 기술 계약은 03, 공식 Task·Gate는 05가 정본이다.
- Phase 2A 산출물(A1~A11)과 A12 통합([phase2a/integration/](../../phase2a/integration/README.md))은 역사적 분석 기준선으로 보존한다. 신규 결정으로 달라진 규칙 관계는 [decision-register.md](decision-register.md)에 별도 기록하며, 2A 산출물을 소급 수정하지 않는다.
- A12 traceability의 `domain_only`(기능 20건)와 `segment_overapprox`(계약 448행) 연결은 확정 근거로 승격하지 않는다. [traceability.json](traceability.json)은 연결 근거(`link_basis`)를 그대로 보존한다.
- 미결정 정책은 `PENDING_DECISION`으로 표기하고 해결 조건과 담당 Task를 연결한다. 미검증 결과를 PASS로 표기하지 않는다. 실공급자·실기기·운영 검증은 0건이다.

## 산출물 인덱스

| 파일 | 내용 |
|---|---|
| [domain-model.md](domain-model.md) | 도메인·엔티티·관계·소유권·생명주기 |
| [erd.md](erd.md) | Mermaid ERD (전체 골격 + 도메인별 부분도) |
| [invariants.md](invariants.md) | 횡단 불변식·강제 계층 후보·검증 기준 |
| [traceability.json](traceability.json) | Feature/Rule/Contract → 모델/Task |
| [decision-register.md](decision-register.md) | 신규 결정·정본 변경·잔여 OD |
| [handoff.md](handoff.md) | B2~B9 설계 입력·차단 조건 |
