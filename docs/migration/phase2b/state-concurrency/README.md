# B2 상태 전이와 동시성 설계

> **Q11~Q13 Delta (기준선 #75):** 공동 TX 및 RTD 수정안은 [B2 공동 경계](../state-concurrency/transaction-boundaries.md), [RTD](../api-contracts/remaining-technical-decisions.md), [검증 QV](../state-concurrency/concurrency-test-matrix.md). 충돌 이전 규칙/기계 집계는 역사 기록; B4 COMPLETE/B5 폐쇄/Gate 2 GO 아님.

> **상태 갱신(2026-12-20 저녁)**: Q11~Q13 Owner Decision으로 투표·예치·자동 성립 전이의 Delta 재설계가 필요하다(REQUIRES_UPDATE). 인수인계는 [../matching-policy-delta/b2-handoff.md](../matching-policy-delta/b2-handoff.md)를 따른다. 아래 설계 중 Q11~Q13과 충돌하는 전이·경합 부분은 현재 목표 계약으로 사용하지 않으며, 잠금 순서·account guard 등 재사용 범위는 인수인계에 명시했다.

기준선은 `origin/main` `d8bda4bceffea06e0ac3f444374df80979aab39f` (PR #71 병합)이다. Gate 1 GO의 이관 조건과 OD-23 Strategy B 채택을 전제로 한다. B1 COMPLETE(#68), Q1~Q10 반영(#69), B9 PARTIAL/REVIEW·B3 DRAFT(#70), B4 DRAFT_COMPLETE(#71)다. 작업 시작 시 원격 `phase2b/*` 브랜치와 열린 PR에서 B5 제출을 확인하지 못했다. B5 병렬 가능 상태이며 작업 진행 자체는 공개 근거가 없다.

범위는 [05 공식 2B-02](../../05_MIGRATION_PLAN.md)와 [06 B2](../../06_EXECUTION_ROADMAP.md)의 횡단 규칙이다. 제품 우선순위는 [01](../../01_PRODUCT_SPEC.md) §5.1 및 [Q1~Q10](../domain-model/decision-register.md), 기술 기준은 [03](../../03_TARGET_ARCHITECTURE.md)이다. 전이표 상태명과 구현 전략은 기술 설계 제안이며 미승인 제품 정책은 PD로 남긴다.

| 공식 인수 기준 또는 제출 검증 | 문서·근거 | 상태 |
| --- | --- | --- |
| 가입/PASS/얼굴과 매칭 자격 분리 | [전이표](transitions.json) TR-01~09, [상태 모델](state-machines.md), INV-05/06 | 설계 반영 |
| 수락/선택 분리, 팀 ≤4/쌍 유일, 팀 해체 수명 | TR-10~17, INV-01~04/12/26, C01~C04 | 설계 반영. 미선택·라운드 후처리 정책 별도 |
| 동일 승인 버전과 명시적 시작, 라운드 고정, 복수 팀 | TR-18~32, C04~C09 및 C17 | 설계 반영 |
| 72시간 성립/불성립, 4인 동의+예치, 일정 중복 방지 | TR-33~44, C10~C13, B5 공유 경계 | 설계 반영. B5 통합 및 일정 정의 확인 대기 |
| 체크인·호감·Friendship, 만남 후 유지/탈퇴 | TR-36~39/45~51, C14~C16 | 설계 반영. 부분 참석 등 Owner 결정 대기 |
| 불법 전이의 제약/함수 차단 가능성 | [INV-01~29](invariant-enforcement.md), [경계](transaction-boundaries.md), [경합](concurrency-design.md) | 설계 반영 |
| 사전 취소·재약속·부분 참석·이의/예외를 정책안으로 분리 | [PD-01~10](pending-decisions.md) | 제안 제출, 승인 대기 |
| 5-1/5-3/6-3 의존 및 후속 적용 | [인수인계](handoff.md), [테스트 매트릭스](concurrency-test-matrix.md) | 계약/구현·실행 테스트는 후속 |
| B4 REV-01~04 표적 검증, TEAM 추적성과 R-24 | [B4 결과](b4-review-results.md) | 수정안 제출, B4 동결 미판정 |

JSON은 전이의 단일 참조다. `boundary`가 공유 실행 규칙을 가리키며 모든 행의 API/오류/태스크가 구현 계약의 입력이다. 참조한 B4 오류 가운데 액션 오류에 추가가 필요한 경우 B4 표에 명시한다.
