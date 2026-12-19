# 04. Removal Manifest

> 기준선: main `b28752f7cfd02a72382d5dc63666a383e630fe72` (PR #46 merge, 2026-12-20 00:45 KST).
> 이 문서군은 Expo → SwiftUI 전환 감사 산출물이다. 관측 사실 / 추론 / 설계 제안 / Owner Decision을 구분해 표기한다.
> ID 체계: 기능 `F-`, 계약 `C-`, 기술부채 `TD-`, 삭제 후보 `RM-`, 작업 `T-`, Owner Decision `OD-`.

## 원칙

- 직접 참조가 없다는 사실만으로 삭제 가능하다고 판단하지 않는다. 운영자 SQL 사용, 외부 스케줄러/웹훅 등록, 서버가 내려주는 경로는 레포에서 보이지 않는다.
- 운영 DB 적용 여부를 확인하지 못한 마이그레이션은 삭제 대상으로 확정하지 않는다. **배포된 마이그레이션 파일은 삭제하지 않으며, 객체 제거는 신규 전진 마이그레이션으로만 한다.** DB baseline 통합(squash)은 운영 데이터·배포 이력 확인 후 별도 결정이다(OD-14).
- Expo 제거 전에 유효한 비즈니스 규칙, API 계약, 테스트, 에셋의 이전 조건을 명시한다(RM-28).
- Demo 서비스와 테스트 fixture는 유효한 개발·검증 수단이므로 유지한다.
- 웹 기반 인증 콜백, 약관, 지원 페이지, 초대 링크 등 모바일 앱 외부에서 필요한 웹 기능은 Expo와 함께 제거하지 않는다(RM-27, OD-19).
- 상태: `READY`=삭제 근거·의존성·데이터 영향·검증 조건 확인, `BLOCKED`=대체 구현/선행 작업 필요, `OWNER_APPROVAL`=제품·운영·데이터 결정 필요, `UNKNOWN`=안전한 삭제 여부 확인 불가.

**READY는 RM-01 1건뿐이다.** 나머지는 전부 선행 조건이 있다.

| Removal ID | Path/Object | Reason | Current Consumers | Replacement | Preconditions | Data Impact | Risk | Verification | Target Phase | Status |
|---|---|---|---|---|---|---|---|---|---|---|
| RM-01 | `infrastructure/supabase/functions/_shared/providers.ts` | 공급자 인터페이스 선언뿐, import하는 곳 없음 (레포 전체 재검증: 문서 링크 1건만) | `docs/ARCHITECTURE.md:107` 링크만 | 없음 | 문서 링크 제거/대체를 같은 PR에 포함 | 없음 | P3 | grep 참조 0 + Edge 타입검사 | Phase 2 | READY |
| RM-02 | `AppStore.demoQuickStart` (`ios/Reel/OnboardingHost.swift:30-34`) | 게이트 없이 Release 포함 | Demo 로그인 경로 | Demo 구성 전용 게이트 | 호출처 전수 확인 | 없음 | P1 | Release demo 문자열 부재 검사 | Phase 3 | BLOCKED |
| RM-03 | `deleteAccount` 동기 메서드 (`OnboardingService.swift:107`) | async 삭제 계약으로 교체 | `OnboardingModel.swift:341-345` | C-23 계약 | C-23 구현 | 계정 삭제 의미 변경 주의 | P0 | 삭제 여정 테스트 | Phase 3 | BLOCKED |
| RM-04 | Swift Gender 단계 비활성 코드 | 전화 흐름이 Phone/Code 재사용 | 전화 흐름 | OD-03 정책 확정 후 정리 | PASS/성별 정책 확정 | 없음 | P2 | 흐름 테스트 | Phase 3 | OWNER_APPROVAL |
| RM-05 | ios 스크린샷 05·06, `ReelLogo` 색상본 790KB | 구 화면, 참조 미발견 | `ios/README.md` | 갱신 스크린샷, 최적화 로고 | Image 참조·에셋 카탈로그 전수 확인 | 없음 | P3 | 에셋 경고 0 | Phase 3 | BLOCKED |
| RM-06 | `frontend/assets/generated/{icon,adaptive,splash}.png` | 이름 참조 0, 실제 아이콘은 `assets/reel/reel.png` | 없음 발견 | 없음 | 스토어/prebuild 자산 참조 재확인 | 없음 | P3 | 참조 grep 0 재확인 + export 빌드 | Phase 7 | BLOCKED |
| RM-07 | `expo-font`, `@portone/browser-sdk` 의존성 | 참조 0 / 웹은 CDN 로드 | 없음 | CDN 유지 | 웹·네이티브 빌드 확인 | 없음 | P3 | export 빌드 + 결제 여정 | Phase 7 | BLOCKED |
| RM-08 | `frontend/.env.example:15`의 `EXPO_PUBLIC_OAUTH_LINKING` 예시 항목만 (가드 자체는 유지) | 예시 항목이 설정 가능 값으로 오인될 수 있음. 단 변수 자체는 삭제 대상이 아니다: `scripts/build-pilot-web.mjs:52-53`이 값이 설정되면 빌드를 실패시키는 fail-closed 가드(수동 OAuth 연결 금지 강제)이고 `scripts/build-pilot-web.test.mjs:30`이 이를 테스트한다 | `scripts/build-pilot-web.mjs:52-53` 가드, 그 테스트 | 가드 유지, 예시 항목에 '설정 금지' 주석 또는 항목 제거 중 택1 | 웹 빌드 가드 유지 확인. 배포 환경에 값이 설정돼 있지 않은지 확인 | 없음 | P3 | `node --test scripts/build-pilot-web.test.mjs` PASS + 환경 변수 전수 대조 | Phase 7 | BLOCKED |
| RM-09 | FastAPI EP-02 `/status`, EP-03 `/chat` + `llm/service.py`, `llm/schemas.py` | 호출자 미발견 | 없음 발견 | 없음 또는 Swift 연동 | OD-11에서 AI 채팅 폐기 확정 | 없음 | P2 | 결정 기록 + pytest | Phase 6 이후 | OWNER_APPROVAL |
| RM-10 | 소비자 미발견 public RPC 8개 (`claim_routes`, `guard_v16_group_push`, 지표 6종 `socialing_pilot_metrics`/`v15_pilot_metrics`/`v16_pilot_metrics`/`v16_departure_summary`/`v5_product_metrics`/`v7_market_metrics`) | 외부·내부 호출자 미발견(부록 D 기준), 지표는 운영자 사용 가능. 내부 호출자가 있는 `push_delivery_metrics`/`record_identity_before_pilot`/`record_face_before_pilot`는 KEEP이라 제외 | 없음 발견 (운영자 사용 UNKNOWN) | 없음 | 운영 사용 확인(pg_stat 등), OD-22 | 없음 (함수) | P2 | 운영 확인 기록 + 전진 마이그레이션 + DB 테스트 | Phase 8 | UNKNOWN |
| RM-11 | 무참조 app_private 함수 2개 (`v123_engagement_pilot`, `v15_rematch_is_voluntary`). `story_jpeg`는 마이그레이션 153:718 주석상 의도적 보존이라 삭제 후보에서 제외 | 내부 참조 미발견 | 없음 발견 | 없음 | 동적 SQL 참조 배제 확인 | 없음 | P3 | 전진 마이그레이션 + DB 테스트 | Phase 8 | UNKNOWN |
| RM-12 | 무참조 테이블 2개 (`app_private.legacy_group_invites`, `app_private.lightning_venues`) | 함수 본문·클라이언트 참조 없음 | 없음 발견 | 없음 | 운영 행 수/보존 확인, OD-14 | 과거 행 가능 | P2 | 데이터 확인 + 전진 마이그레이션 | Phase 8 | UNKNOWN |
| RM-13 | 지표 뷰 3개 (`app_private.monthly_voluntary_reunions` 마이그레이션 060:49, `app_private.monthly_shared_participation` 061:53, `app_private.monthly_activity_connection_metrics` 064:2) | 소비자 미발견, security_invoker 없음, 권한 회수 상태 | 운영자/SQL 사용 가능 | 없음 또는 invoker 전환 | 운영 사용 확인 | 없음 | P3 | 운영 확인 기록 | Phase 8 | UNKNOWN |
| RM-14 | 구세대 스키마 (v7/lightning/experience/socialing-era 테이블·RPC 체인, 약 90테이블) | 대체된 제품 세대, 쓰기 일부 폐기·읽기 보존 설계 | 읽기/종료 경로, 기존 기록 | v15/v17 표면 | OD-06/OD-12/OD-14 + Expo 제거 + 법률 검토 | **높음** — 사용자 기록, 금융 기록 | P1 | 도메인별 전진 마이그레이션 + 업그레이드 테스트 | Phase 8 | OWNER_APPROVAL |
| RM-15 | Edge `content-ingest`, `verification-webhook` | 호출자 없음 / 레거시 중계 가능 | 외부 등록 UNKNOWN | `pilot-verification`(PortOne) | 공급자·스케줄러 등록 대시보드 확인 | 콘텐츠 작업 큐 | P2 | 등록 조회 기록 | Phase 8 | UNKNOWN |
| RM-16 | Expo Push 전송 경로 (`push-dispatch`의 `exp.host` 발송) | Swift/APNs 전환 | push-dispatch, push_installations | APNs 발송기 (C-26) | Swift 토큰 등록 가동, 기존 토큰 이관 | push_installations 토큰 | P1 | 실기기 푸시 + receipts | Phase 4 | BLOCKED |
| RM-17 | `JsonRpc` 유니온의 `universal_intent`, `v7_discovery` 타입 항목 | 호출 없음 | 없음 | 없음 | 서버 함수 존재/타입 생성 확인 | 없음 (클라이언트 타입만) | P2 | 타입 생성 대조 | Phase 7 | UNKNOWN |
| RM-18 | 구버전 리다이렉트 라우트 8개 | 외부 링크/알림/결제 복귀 유지 계약 | 외부 링크 유입 | 딥링크 호환 계층 (C-25) | 링크 유입 측정 + 제품 결정 | 기존 기록 접근성 | P1 | 유입 측정 기록 | Phase 7 이후 | OWNER_APPROVAL |
| RM-19 | `/social-action`, `/story`, lightning/market/content 운영면 | 인바운드 약함/운영 전용 | 운영자, 기존 기록 | OD-06 범위 결정 | 제품 결정 | 요청/스토리/운영 기록 보존 | P2 | 결정 기록 | Phase 6~8 | OWNER_APPROVAL |
| RM-20 | frontend 게이트 스크립트 6개 (check-imports/quality/design/native-text 등) | frontend 전용 검사 | CI static suite, package.json | Swift 품질 검사(별도 설계) | Expo 제거와 같은 PR에서 planner 동시 갱신 | 없음 | P2 | CI static green | Phase 7 | BLOCKED |
| RM-21 | communication-notifications `app.plugin.js` | prebuild 전용 | Expo prebuild, CI native-extension 잡 | Xcode 타깃 설정 | Swift 확장 타깃 이전 완료 | 없음 | P2 | prebuild 없는 빌드 + 실기기 알림 | Phase 7 | BLOCKED |
| RM-22 | root `.vscode/extensions.json` (Expo 확장 추천) | Expo 전용 | 개발 환경 | Swift 확장 추천 | Expo 제거 | 없음 | P3 | grep으로 Expo 확장 추천 부재 확인 + 개발 환경 열기 | Phase 9 | BLOCKED |
| RM-23 | `scripts/simulate-v16-credit.mjs` | V16 시뮬레이션, 현행 참조는 문서뿐 | TESTING.md V16 절 | 없음 (아카이브) | 소유자 확인 | 없음 | P3 | 결정 기록 | Phase 9 | OWNER_APPROVAL |
| RM-24 | public 스키마 grant 없는 함수 4개 (pre-pilot 본문 3 + `claim_routes`) | 스키마 위생, anon/authenticated 도달 불가 | 없음 | app_private 이동 | 전진 마이그레이션 작성 | 없음 | P3 | DB 테스트 | Phase 8 | BLOCKED |
| RM-25 | 레거시 명칭 (dongne-*, `dongnefriend://` scheme, `dongne-ai`) | 명명 정리 | config/secrets/딥링크/웹훅 | Reel 명칭 | secret 회전 + 딥링크 호환 계획, OD-20 | 세션/링크 호환 | P3 | 링크 호환 테스트 | Phase 8~9 | BLOCKED |
| RM-26 | FastAPI intents 5파일 + EP-04~EP-06 | 호출자가 보조면 기능뿐 | Expo experience-programs/meeting-intents | 없음 또는 Swift AI | OD-06/OD-11에서 해당 기능 폐기 확정 | 없음 | P2 | 결정 기록 + pytest | Phase 6 이후 | OWNER_APPROVAL |
| RM-27 | Expo 웹 전체 (SPA) | 최소 웹 표면으로 축소 | OAuth 콜백, 결제 복귀, 초대, 약관/지원 | 최소 웹 표면 (C-33) | OD-19 결정 + 최소 표면 가동 + 법적 페이지 확보 | 콜백/초대 접근성 | P1 | 콜백/복귀/초대/association 검증 | Phase 7 | BLOCKED |
| RM-28 | Expo 전체 (`frontend/` 437파일) | SwiftUI 단일 클라이언트 전환 완료 | 전 기능·웹·운영 | SwiftUI + 최소 웹 + 운영 웹 | 아래 Expo 제거 게이트 전부 충족 | 계정·원장·기록 접근 경로 | P0 | 게이트 체크리스트 (아래 Expo 제거 게이트 절) | Phase 7 | BLOCKED |

## Expo 제거 게이트 (RM-28 선행 조건)

전부 충족되기 전에는 `frontend/`를 제거하지 않는다.

- [ ] 신규 제품 명세 충족: REQUIRED 기능 43개가 Swift에서 구현되거나, 미구현 항목이 OD로 명시 폐기/연기 결정됨
- [ ] 실제 서버 연동: Swift가 운영 구성에서 인증·온보딩·초대·팀·매칭·채팅·약속·예치·체크인을 수행
- [ ] 핵심 사용자 흐름 검증: 가입→초대→팀→매칭→채팅→동의→예치→체크인 여정 실기기/스테이징 검증
- [ ] 유효한 테스트 이전: unit 규칙·e2e 여정이 Swift 테스트로 이식되고, integration 56은 유지 경로 확정
- [ ] 계약 정본 이전: zod 계약이 Swift 계약 층으로 전량 포팅되고 액션 전수 대조 완료
- [ ] 웹 표면 대체: 콜백/결제 복귀/초대/association/법적 페이지가 최소 웹 표면에서 동작 (RM-27)
- [ ] 운영·배포 의존성 해소: 운영 콘솔 위치 확정, 푸시 APNs 전환, 딥링크 호환, 스토어 업데이트 경로 확정
- [ ] 자산 이전: 아이콘/예시 사진/통신 알림 확장이 Xcode 타깃으로 이전
- [ ] CI 전환: Expo 종속 단계 제거와 planner 출력 계약 갱신이 같은 PR에서 검증됨

## 삭제하지 않는 것

- 마이그레이션 파일 169개: 적용 이력으로 보존(ARCHIVE). 객체 제거는 전진 마이그레이션으로만.
- 버전 보고서 99개 + docs 이미지 38개: 링크 안정성 정책상 제자리 보존(ARCHIVE).
- Demo 서비스/fixture, integration 테스트 56개: 유효한 검증 수단으로 유지.
- 크레딧 원장·결제·환불 기록: 보존 의무. 삭제는 OD-14 법률 검토 없이는 불가.
