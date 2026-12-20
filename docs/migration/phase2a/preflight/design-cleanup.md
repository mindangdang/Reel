# OD-17 디자인 정본 단일화와 레거시 디자인 자산 정리

- 판정일: 2026-12-20
- 기준선: main `9d7534dba6e41d0113b49ca7a8fd8a794b28d432` (PR #50~#53 병합)
- 브랜치: `phase1-5/freeze-gate-closure`

## OD-17 최종 상태: RESOLVED

사용자 확정 결정 (2026-12-20):

- `ios/` 경로 내 SwiftUI 디자인 명세, 디자인 시스템, UI 컴포넌트 및 화면 구현을 유일한 UI/UX 정본으로 지정한다.
- `ios/` 외부의 기존 디자인 지침은 모두 효력을 폐기한다.
- 기존 Expo 디자인은 신규 SwiftUI 및 웹 디자인의 참조 기준으로 사용하지 않는다.
- 제품 요구사항과 기술 아키텍처는 각각 [01_PRODUCT_SPEC.md](../../01_PRODUCT_SPEC.md)와 [03_TARGET_ARCHITECTURE.md](../../03_TARGET_ARCHITECTURE.md)를 정본으로 유지한다.
- 레거시 디자인 전용 문서와 불필요한 디자인 자산은 이번 PR에서 제거하고, 현행 Expo·웹 실행에 필요한 파일은 정본 지위만 폐기한 채 물리적 삭제를 Phase 8로 이관한다.
- `ios/` 내부 디자인 파일이나 SwiftUI 구현은 수정·삭제하지 않는다. 디자인 자체를 변경하는 작업은 수행하지 않았다.

정본 원칙 문장 (활성 지침 문서에 명시):

> Reel의 UI/UX 디자인 정본은 `ios/` 경로 내부의 SwiftUI 디자인 체계로 단일화한다. 그 외 기존 디자인 지침은 폐기되었으며 신규 구현의 참조 기준으로 사용하지 않는다.

## iOS 디자인 정본 파일 목록 (IOS_CANONICAL, 전부 보존·무수정)

| Path | 역할 |
|---|---|
| `ios/README.md` | 유일한 SwiftUI 전용 문서. 온보딩 전 단계와 가입 뒤 팀 흐름의 화면 순서·모션·접근성 확인 기록·시연/미구현 구분. 토큰 값 자체는 정의하지 않음 |
| `ios/Reel/Onboarding/OnboardingKit.swift` | 디자인 토큰·공통 컴포넌트 실체 (`ReelBrand` 색상, 화면 틀·버튼·칩·EdgeFade). 날짜 박힌 사용자 결정 주석 포함 |
| `ios/Reel/Onboarding/OnboardingFeedback.swift` | 피드백·모션 부품 |
| `ios/Reel/Onboarding/ProfileCard.swift`, `ReelLogoHero.swift` | 완성 카드·로고 그리기 디자인 구현 |
| `ios/Reel/Onboarding/*StepView.swift`, `ConsentStepView.swift`, `FaceStepView.swift`, `AIPhotoView.swift`, `FriendStepView.swift`, `RegionStepView.swift`, `InterestsStepView.swift`, `FinishStepViews.swift`, `OnboardingStartView.swift`, `OnboardingFlowView.swift`, `PhoneStepView.swift` | 온보딩 화면 구현 |
| `ios/Reel/Team/TeamFlowView.swift`, `TeamWaitingViews.swift`, `TeamPlanViews.swift`, `TeamSearchViews.swift` | 팀 형성 화면 구현 |
| `ios/Reel/Assets.xcassets/*` | ReelLogo·DefaultProfile·GoogleMark·AccentColor·AppIcon 에셋 |
| `ios/docs/screenshots/01~09.jpg` | SwiftUI 화면 캡처 (`ios/README.md`가 참조). 05·06은 구 화면으로 RM-05 대상이나 ios 내부라 이번 작업에서 수정하지 않음 |

적용 범위와 한계: 정본이 현재 덮는 영역은 온보딩과 팀 형성 UI/UX다. 홈·매칭 후보/투표·그룹 채팅·프로필·탭 바 등 Formation 이후 화면은 아직 SwiftUI 구현이 없어 `ios/` 내부에 디자인 기준이 존재하지 않는다. `ios/` 외부 지침 폐기 후 이 영역은 기준 부재 상태이며, 해당 화면을 구현하는 Phase에서 `ios/` 내부에 기준을 신설해야 한다. 폐기된 Expo 디자인을 그 공백의 참조로 되살리지 않는다.

### iOS 내부 충돌 (기록만, 수정하지 않음)

| 항목 | 내용 | 상태 |
|---|---|---|
| `OnboardingKit.swift:5` | 주석이 `APPLE_DESIGN.md`를 참조하나 해당 파일이 레포에 없음 | 기록. ios 수정 금지라 이번 PR에서 고치지 않음 |
| `AccentColor.colorset` vs `ReelBrand.accent` | 시스템 accent(라이트 검정/다크 흰색)와 코드 accent(파랑, 2026-12-18 결정)가 다름 | 기록 |
| `ios/README.md` 4자리 인증 서술 | 문자 인증번호 4자리 서술이 D-05(6자리 SMS OTP)와 충돌. PASS 가입 게이트 서술도 D-04(PASS는 매칭 게이트)와 충돌 | 기록. 제품 요구사항은 01이 정본이며, Swift 구현 변경은 해당 Phase 작업 |

## 레거시 디자인 자산 전수 조사 결과

형식: `Path | Classification | References | Action | Evidence | Status`

| Path | Classification | References | Action | Evidence | Status |
|---|---|---|---|---|---|
| `docs/REEL_DESIGN_SPEC.md` | LEGACY_DESIGN_ONLY | 문서 6건 (01, 02, preflight 게이트). 코드·CI 참조 0 | 삭제. 비디자인 사실 2건은 아래에 이관 기록 | 레포 전체 grep, import 0 | 삭제 완료 (RM-37) |
| `docs/VISUAL_DESIGN_SPEC.md` | LEGACY_DESIGN_ONLY | 활성 문서 2건 (`docs/README.md`, `docs/DESIGN_SYSTEM.md`), 역사 문서 3건, 마이그레이션 문서. 코드·CI 참조 0 | 삭제 + 활성 링크 제거. 역사 문서 링크는 문장을 유지한 채 링크만 제거해 깨진 참조 0건 유지 | 레포 전체 grep, import 0 | 삭제 완료 (RM-37) |
| `docs/DESIGN_SYSTEM.md` | MIXED_CONTENT | 활성 문서 2건 (`docs/DEVELOPMENT.md`, `docs/README.md`), 역사 문서 2건, 마이그레이션 문서 | 디자인 지침 부분(V17 공통 기준·색과 상태·화면과 조작·발견/기능별 기준) 제거. 역사 섹션(V11.3, V9.3~V11.1)과 서울 지도 경계 데이터 출처 표기만 폐기 배너와 함께 보존 | 섹션 구조 확인. geoBoundaries 출처 표기는 레포 내 유일 | 부분 수정 완료 |
| `docs/V17.0_DESIGN_HANDOFF.md`, `docs/V17_VISUAL_IMPLEMENTATION_REPORT.md`, `docs/V17.0_SCREEN_SPEC.md` | HISTORICAL_RECORD | V17.0 계열 역사 문서 상호 링크 | 보존. 삭제된 VISUAL 문서로의 링크만 제거 | grep | 보존 |
| `docs/SOCIAL_ENGAGEMENT_DESIGN.md` | MIXED_CONTENT (제품 정책 문서) | 활성 문서 2건, 01이 정책 충돌 근거로 인용 | 삭제 금지. 이름에 DESIGN이 있으나 내용은 매칭·미션·사진 보존 등 제품 정책. AS-IS 고지 추가, 디자인 기준 아님을 명시 | 본문 확인 | 보존 |
| `docs/USER_WORKFLOW.md` | MIXED_CONTENT (제품 흐름) | 활성 문서 3건, 01 다수 인용 | 삭제 금지. AS-IS 고지 추가 | 본문 확인 | 보존 |
| `frontend/src/design/tokens.ts`, `theme.tsx`, `global.css`, `styles.d.ts` | RUNTIME_DEPENDENCY | `@/design` import 다수, `global.css`는 앱 레이아웃이 import, `scripts/check-design.mjs`가 직접 읽음 | 정본 지위 폐기, 물리 삭제 Phase 8 이관 (RM-38) | import grep | 삭제 보류 |
| `frontend/src/components/ui.tsx`, `ui/*`, `glass.tsx`, `photos.tsx` | RUNTIME_DEPENDENCY | 컴포넌트 참조 다수, `check-design.mjs` 검사 대상 | 정본 지위 폐기, 물리 삭제 Phase 8 이관 (RM-38) | import grep | 삭제 보류 |
| `scripts/check-design.mjs` | RUNTIME_DEPENDENCY (CI 게이트) | `package.json` test:design, CI static suite. 디자인 문서는 읽지 않음 | 보류. RM-20에 이미 포함. 문서 삭제로 깨지지 않음 | 본문 확인 | 삭제 보류 (RM-20) |
| `frontend/assets/reel/reel.png`, `meeting.jpeg` | RUNTIME_DEPENDENCY | app.json 아이콘·스플래시·파비콘, 화면 컴포넌트 참조 | 보류. 브랜드 자산이라 Phase 8에서도 재사용 후보 | grep | 삭제 보류 |
| `frontend/assets/generated/*` 유지분 | RUNTIME_DEPENDENCY | 예시 사진 카탈로그 require | 보류 Phase 8 (RM-38) | grep | 삭제 보류 |
| `frontend/assets/generated/{icon,adaptive,splash}.png` | LEGACY_DESIGN_ONLY 후보 | 이름 참조 0 (CI 분류 테스트 픽스처 문자열 제외) | 이번 PR에서 삭제하지 않음. RM-06의 기존 전제(스토어/prebuild/웹 참조 재확인 + export 빌드)를 OD-17로 앞당길 근거 없음 | RM-06 기존 판정 | 삭제 보류 (RM-06) |
| `docs/images/**` 38개 | HISTORICAL_RECORD | 버전 보고서가 직접 임베드하거나 캡처 목록과 대응 | 보존. 감사 증거 이미지 | grep | 보존 |
| 목업 HTML·프로토타입 | 해당 없음 | 레포 내 `.html` 0건 | — | find | — |
| 루트 디자인 문서 | 해당 없음 | 루트에 디자인 문서 없음 | 정본 원칙 문장만 추가 | grep | — |

### 삭제 전 이관한 비디자인 사실

`docs/REEL_DESIGN_SPEC.md` 삭제 전에 아래 두 사실을 이 문서로 이관한다.

1. 스토어용 고해상도 로고 원본은 별도 확인이 필요하다. 현재 앱 아이콘·스플래시·파비콘은 `frontend/assets/reel/reel.png`(168×168 복합 로고)를 사용한다.
2. 호환성 유지 대상: slug(`dongne-friend`), scheme(`dongnefriend`), iOS bundle ID/Android package(`app.dongnefriend.mobile`)는 딥링크·스토어·OAuth 콜백 호환을 위해 바꾸지 않았다. 단 D-10으로 Bundle ID 승계 의무는 없으며 정식 ID는 프로비저닝 단계에서 확정하고, scheme 교체는 OD-18에서 결정한다. 실제 값은 `frontend/app.json`과 `docs/PROVIDER_SETUP.md`에 보존돼 있다.

## 정본 문서 참조 변경 내역

| 파일 | 변경 |
|---|---|
| `README.md` | 전환 고지에 정본 체계(제품 01·아키텍처 03·UI/UX ios) 명시 |
| `AGENTS.md` | 정본 체계 문장 추가, `ios/` 외부 디자인 지침 폐기 명시 |
| `docs/DEVELOPMENT.md` | 디자인 기준 링크(DESIGN_SYSTEM) 제거, ios 정본으로 교체. Swift 기준 포인터 추가 |
| `docs/README.md` | 정본 체계 표 신설, DESIGN_SYSTEM·VISUAL 행 제거, ios 정본·migration 01~05 수록, 폐기 문서 경위 링크 |
| `docs/ARCHITECTURE.md` | AS-IS 고지에 Expo 디자인 자산이 디자인 기준이 아님을 명시 |
| `docs/SOCIAL_ENGAGEMENT_DESIGN.md` | 디자인 문서가 아닌 제품 정책 AS-IS 서술임을 명시 |
| `docs/migration/01_PRODUCT_SPEC.md` | 정본 체계 문단 신설, X-09/X-12 해소 기록, OD-17 RESOLVED |
| `docs/migration/02_CODEBASE_AUDIT.md` | TD-032 후속 판정 주석 (감사 원문 보존) |
| `docs/migration/03_TARGET_ARCHITECTURE.md` | Expo 디자인 토큰 이전 항목 제거, OD-17 폐기 명시 |
| `docs/migration/04_REMOVAL_MANIFEST.md` | RM-37(삭제 완료)·RM-38(Phase 8 보류) 추가, 지침 폐기와 물리 삭제 구분 기록 |
| `docs/migration/05_MIGRATION_PLAN.md` | OD-17 RESOLVED 반영, RM 착지표에 RM-37/38 추가 |
| `docs/V17.0_DESIGN_HANDOFF.md`, `docs/V17.0_REPORT.md`, `docs/V17_VISUAL_IMPLEMENTATION_REPORT.md` | 삭제된 VISUAL 문서 링크만 제거, 문장 유지 |

## 삭제 보류 목록과 후속 Phase

| 대상 | 후속 Phase | 근거 |
|---|---|---|
| Expo 디자인 런타임 자산 (`frontend/src/design/*`, 컴포넌트, generated 예시 자산) | Phase 8 (RM-38, RM-28 부분집합) | 현행 Expo·웹 실행과 CI 의존. 정본 지위는 OD-17로 이미 폐기 |
| `scripts/check-design.mjs` 등 frontend 게이트 스크립트 | Phase 8 (RM-20) | CI static suite 의존 |
| `frontend/assets/generated/{icon,adaptive,splash}.png` | Phase 8 (RM-06) | 스토어/prebuild/웹 참조 재확인 전제 유지 |
| 브랜드 자산 (`frontend/assets/reel/reel.png` 등) | Phase 8에서 재사용 여부 판정 | 아이콘·스플래시·웹 OG 재사용 후보 |

활성 레거시 디자인 지침은 0건이다. 삭제 파일에 대한 깨진 참조는 링크 검사로 0건을 확인한다 (마이그레이션·closure 문서의 역사적 언급 제외).
