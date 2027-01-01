# 문서 안내

처음 읽을 문서는 아래 순서다. 버전 번호가 붙은 보고서는 해당 시점의 역사 기록이며,
현재 기준과 다르면 이 인덱스의 현행 문서를 따른다.

## 정본 체계 (2026-12-20 확정, 2027-01-01 현재 상태 반영)

| 영역 | 정본 |
|---|---|
| 제품 요구사항·정책 | [migration/01_PRODUCT_SPEC.md](migration/01_PRODUCT_SPEC.md) §0 (승인 50개 + Sprint 결정, 레지스트리는 [migration/product-policy-delta/04-owner-technical-decisions.md](migration/product-policy-delta/04-owner-technical-decisions.md)) |
| 실행 단계·진행 상태 | [migration/06_EXECUTION_ROADMAP.md](migration/06_EXECUTION_ROADMAP.md) §2.2 (현재 상태, main `96afe96` 기준) · §4.10 (P0~P8 정의) |
| 미결정 Owner Decision | [migration/product-policy-delta/p0-b/11-open-decisions.md](migration/product-policy-delta/p0-b/11-open-decisions.md) §6 (결정 순서 목록) |
| Foundation·운영자 계약 | [../infrastructure/foundation/README.md](../infrastructure/foundation/README.md) (migration `.001`~`.046`, Sprint 4 운영자 API) |
| 기술 아키텍처·계약 | [migration/03_TARGET_ARCHITECTURE.md](migration/03_TARGET_ARCHITECTURE.md) |
| UI/UX 디자인 | `../ios/` 내부 SwiftUI 디자인 체계 ([../ios/README.md](../ios/README.md)와 `../ios/Reel/` 구현). 그 외 기존 디자인 지침은 폐기되었으며 신규 구현의 참조 기준으로 사용하지 않는다 |
| 마이그레이션 계획·제거 | [migration/05_MIGRATION_PLAN.md](migration/05_MIGRATION_PLAN.md) · [migration/04_REMOVAL_MANIFEST.md](migration/04_REMOVAL_MANIFEST.md) · [migration/02_CODEBASE_AUDIT.md](migration/02_CODEBASE_AUDIT.md) (감사 기록) |

서로 다른 영역의 정본이 충돌하면 명시적으로 확정된 사용자 결정(D-01~D-13, OD 확정 기록)을 우선한다. 미확정 정책은 구현 편의에 따라 결정하지 않는다.

## 현행 기준 (AS-IS 참조 구현·운영)

아래 문서는 현재 Expo 참조 구현·웹 표면·서버의 AS-IS 서술이다. 확정 결정 D-01~D-13과 충돌하는 서술은 TO-BE 기준이 아니며, 각 문서 상단의 고지를 함께 읽는다.

| 문서 | 역할 |
|---|---|
| [../README.md](../README.md) | 프로젝트 개요와 빠른 시작 |
| [ARCHITECTURE.md](ARCHITECTURE.md) | 현재 아키텍처와 서버 규칙 (AS-IS) |
| [USER_WORKFLOW.md](USER_WORKFLOW.md) | 현재 사용자 흐름 (AS-IS) |
| [SOCIAL_ENGAGEMENT_DESIGN.md](SOCIAL_ENGAGEMENT_DESIGN.md) | 소셜링 제품 정책 (AS-IS, 미결정 항목은 OD 표 참조) |
| [DEVELOPMENT.md](DEVELOPMENT.md) | 개발 기준 |
| [PUSH_NOTIFICATIONS.md](PUSH_NOTIFICATIONS.md) | 푸시 발송 수명주기 (AS-IS Expo 경로, TO-BE는 APNs 직접 연동 D-12) |
| [TESTING.md](TESTING.md) | 검사 명령과 통과 기준 |
| [SCENARIOS.md](SCENARIOS.md) | 직접 체험 순서 (AS-IS 데모) |
| [RELEASES.md](RELEASES.md) | 릴리스 이력과 업그레이드 |
| [V17.3_REPORT.md](V17.3_REPORT.md) | V17.3 프로덕션 준비 보고서 |
| [V17.2_ACCEPTANCE_REPORT.md](V17.2_ACCEPTANCE_REPORT.md) | V17.2 인수 보고서 |
| [V17.1_REPORT.md](V17.1_REPORT.md) | V17.1 제품 레거시 제거와 검증 |
| [V17.0_REPORT.md](V17.0_REPORT.md) | V17 사용자 흐름 재설계와 검증 |

폐기된 디자인 문서(`REEL_DESIGN_SPEC.md`, `VISUAL_DESIGN_SPEC.md`)는 삭제됐고, `DESIGN_SYSTEM.md`는 역사 기록·출처 표기만 남긴 폐기 문서다. 경위와 자산 분류는 [migration/phase2a/preflight/design-cleanup.md](migration/phase2a/preflight/design-cleanup.md)를 본다.

## 운영·보안

[DEPLOYMENT_RUNBOOK.md](DEPLOYMENT_RUNBOOK.md) · [PROVIDER_SETUP.md](PROVIDER_SETUP.md) ·
[PILOT_RUNBOOK.md](PILOT_RUNBOOK.md) · [PILOT_OPERATIONS.md](PILOT_OPERATIONS.md) ·
[OBSERVABILITY_RUNBOOK.md](OBSERVABILITY_RUNBOOK.md) · [PARTNER_BENEFITS_RUNBOOK.md](PARTNER_BENEFITS_RUNBOOK.md) ·
[PRODUCTION_CHECKLIST.md](PRODUCTION_CHECKLIST.md) · [SECURITY_AUDIT.md](SECURITY_AUDIT.md)

## 최신 릴리스 기록

- V17.3: [보고서](V17.3_REPORT.md) · [코드베이스 감사](V17.3_CODEBASE_AUDIT.md) ·
  [소유자 조치](V17.3_OWNER_ACTIONS.md) · [릴리스 체크리스트](V17.3_RELEASE_CHECKLIST.md)
- V17.2: [인수 보고서](V17.2_ACCEPTANCE_REPORT.md)
- V16.1: [보고서](V16.1_REPORT.md) · [기준선 감사](V16.1_BASELINE_AUDIT.md) ·
  [삭제 원장](V16.1_REMOVAL_MANIFEST.md) · [아키텍처](V16.1_ARCHITECTURE_REFACTOR.md) ·
  [DB 감사](V16.1_DATABASE_AUDIT.md) · [품질 보고서](V16.1_QUALITY_REPORT.md)
- V16.0: [제품 사양](V16.0_PRODUCT_SPEC.md) · [개발 보고서](V16.0_REPORT.md) ·
  [미디어 파이프라인](V16.0_MEDIA_PIPELINE.md) · [매칭 정책](V16.0_MATCHING_POLICY.md)

## 역사 기록

`V6`~`V17` 접두사의 제품 사양, 개발 보고서, 워크플로우 감사, 파일럿 지표, 성능 문서는
당시 결정과 검증 증거를 보존하기 위한 기록이다. 현재 동작의 근거로 인용할 때는
현행 문서와 코드로 다시 확인한다. 기존 링크가 깨지지 않도록 파일은 이동하지 않는다.
