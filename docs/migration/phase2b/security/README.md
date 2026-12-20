# Phase 2B B3(2B-04) — 보안 분석 초안

- 기준선: `origin/main` `46483d81abe62f6b3c7888de13aa9e4f559545d8` (PR #69 병합, Q1~Q10 정본 반영 완료; B1 MERGED/COMPLETE, Gate 1 GO 조건부 이관 유지, OD-23 Strategy B 확정)
- 상태: **B3(2B-04) 분석 DRAFT**. B4 API 계약 완료 전이므로 최종 설계·COMPLETE 판정을 하지 않는다. PR #69 병합 후 최신 main 기준으로 작성·제출했다.
- 담당: 분석 초안 Muse, 최종 기술 설계 Codex(B4 이후).
- 근거: [01](../../01_PRODUCT_SPEC.md), [03](../../03_TARGET_ARCHITECTURE.md) §2·§4.1·§5, [05](../../05_MIGRATION_PLAN.md) 2B-04, [domain-model](../domain-model/domain-model.md), [invariants](../domain-model/invariants.md), [decision-register](../domain-model/decision-register.md) §6, B9 개인정보 정책(`../privacy/`, PARTIAL/REVIEW), Phase 2A A5/A8/A9 분석(역사적 기준선).
- 표기: **확정**=Owner/D 결정, **제안**=초안 방어 원칙, **미결정**=`PENDING_DECISION`. 최종 RLS·SQL/RPC·JWT 계약·worker 인증은 확정하지 않는다.

## 범위와 제한

포함: 위협 모델, 권한 매트릭스 초안, 미결정 보안 결정, B4 이후 Codex 최종 설계 인수인계.
제외: 최종 RLS 정책 확정, SQL/RPC 구현, 최종 JWT 계약 확정, worker 인증 구현, B3 COMPLETE 판정, Gate 2 GO 선언.

## 확정 전제

- PASS 이전 가입·프로필·초대·수락·팀 생성·조건 작성/승인 허용, 매칭 참여 전 양쪽 PASS·얼굴 확인 필수(OD-03, INV-05/06).
- 실제 프로필 사진만 인가 후보에게 공개, 인증·얼굴 원본 비공개·분리(Q8). GPS 원본 비영구 보존·매칭 입력 금지(Q9). Group 종료 후 접근 차단(Q10).
- 네이티브 인증은 Supabase JWT Bearer + 서버 인가, App Attest 제외(D-11). OD-22 운영 지표 RPC 권한은 미결정이다.

| 파일 | 내용 |
|---|---|
| [threat-model.md](threat-model.md) | 위협별 공격 표면·영향·기존 방어 근거·목표 원칙·INV·담당·검증 |
| [authorization-matrix-draft.md](authorization-matrix-draft.md) | 인증 등급·계정 상태·관계 인가·객체 권한 분리 매트릭스 초안 |
| [pending-security-decisions.md](pending-security-decisions.md) | 미결정 보안 결정과 결정 시점 |
| [handoff.md](handoff.md) | B4 이후 Codex 최종 설계 인수인계 |
