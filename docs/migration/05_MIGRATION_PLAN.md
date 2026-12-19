# 05. Migration Plan

> 기준선: main `b28752f7cfd02a72382d5dc63666a383e630fe72` (PR #46 merge, 2026-12-20 00:45 KST).
> 이 문서군은 Expo → SwiftUI 전환 감사 산출물이다. 관측 사실 / 추론 / 설계 제안 / Owner Decision을 구분해 표기한다.
> ID 체계: 기능 `F-`, 계약 `C-`, 기술부채 `TD-`, 삭제 후보 `RM-`, 작업 `T-`, Owner Decision `OD-`.

## 1. 원칙과 Phase 구성

- 각 작업은 독립적으로 검증 가능한 PR 단위다. What(대상·목표 상태), How(구현 방식·계약 유지/변경 범위), Dependencies, Tests, Acceptance Criteria(PASS/FAIL 판정 가능), Rollback을 명시한다.
- Expo는 전환 완료까지 참조 구현으로 동결한다. Expo 기능 수정은 계약 정본 유지에 필요한 경우만 허용한다.
- DB 변경은 전진 마이그레이션으로만 한다. 적용된 마이그레이션은 수정하지 않는다.
- CI 설계(fail-closed gate, 고위험 Full CI, Release 데모 배제)는 유지한다. Expo 종속 단계 제거는 Phase 7에서만 한다.
- 각 OD의 결정 작업 게이트(§3)를 통과하지 못한 작업은 시작하지 않는다. 결정된 사항의 설계 확정도 같은 게이트로 취급한다.

| Phase | 내용 | 게이트 |
|---|---|---|
| 0 | 선행 조건·결정 | OD-01/02/03/05 결정 기록·설계 확정, OD-18/20/21 결정, main CI green, Branch Protection |
| 1 | 제품 명세·목표 아키텍처 확정 | 명세 동결, 계약 인벤토리 |
| 2 | 백엔드 계약 정리·선행 리팩토링 | 네이티브 인증 경계, 운영 하드닝 |
| 3 | Swift 인증·온보딩 실제 연동 | 실서버 가입 여정 |
| 4 | Swift 친구 초대·팀 구성 실제 연동 (+APNs 푸시, 친구·안전) | 초대→팀 여정, 푸시 수신, 차단/신고 |
| 5 | Swift 매칭 시스템 연동 | 신청→배정 여정 |
| 6 | 나머지 필수 제품 기능 | REQUIRED 43개 충족 또는 OD 폐기/연기 |
| 7 | Expo 폐기 | [04](04_REMOVAL_MANIFEST.md) Expo 제거 게이트 전부 |
| 8 | 잔여 백엔드·레거시 청산 | OD-12/OD-14 결정 |
| 9 | 최종 CI·개발 환경·문서 정리 | 릴리스 검증 |

## 2. 작업 목록 (T-001~T-054, 분할 포함 64개 작업)

| Task ID | Phase | Goal | Target Files/Symbols | Implementation Method | Dependencies | Tests | Acceptance Criteria | Rollback | Priority |
|---|---|---|---|---|---|---|---|---|---|
| T-001 | 0 | main push CI green 복구 (TD-001) | `scripts/ci-checks.mjs` result gate, `.github/workflows/checks.yml` | push 이벤트에서 planner 출력이 app 계약과 어긋나는 원인 수정. gate 약화 금지, 출력 계약 일치로 해결 | 없음 | `node --test scripts/ci-checks.test.mjs`, main push CI | main push App checks success, planner 테스트 11/11 이상 PASS | PR revert | P1 |
| T-002 | 0 | Branch Protection 설정 (TD-002) | GitHub Settings (코드 변경 없음) | required checks `app-checks`+`ios-app`, CODEOWNERS 리뷰 강제, 최신 base 요구 여부 결정 | T-001 | Settings 재확인, 시험 PR에서 gate 동작 확인 | 보호 규칙 존재, 필수 검사 미통과 시 병합 불가 확인 | 설정 해제 | P1 |
| T-003 | 0 | 운영 상태 확인 체크리스트 완료 (TD-040) | 운영 DB/Vault/웹훅/공급자 대시보드 | 배포 마이그레이션 버전, Vault secret 존재, PortOne/Apple 웹훅 등록, mock=false·fixture 인가 행 부재를 환경별로 기록 | 없음 | 체크리스트 문서화 | 전 항목 확인/미확인 사유 기록, 미확인은 UNKNOWN 유지 | 해당 없음 | P1 |
| T-004 | 0 | Owner Decision 1차 게이트 (결정 기록+설계 확정) | OD-01, OD-02, OD-03, OD-05, OD-18, OD-20, OD-21 | 결정된 사항(불투명 탐색, 다중 초대+초대자 선택, PASS 기본+전화 경로, Kakao/이메일 제외)은 결정 기록으로 확정하고, 남은 설계 문제(매칭 안전 보장·F-26/F-29/F-31 폐기 확정, 미선택자 규칙, 전화 경로 연령 보증, OTP 자리수, 기존 계정 이관)와 OD-18/20/21을 결정해 [01 §5](01_PRODUCT_SPEC.md)와 영향받는 F/C 항목에 반영 | 없음 | 결정 기록 검토 | 7개 OD 전부 결정 기록 또는 설계 확정, 미확정 시 차단 Phase와 소유자 명시 | 결정 번복 기록 | P0 |
| T-005 | 0 | 레거시 게이트 ios 스캔 추가 (TD-033) | `scripts/check-legacy.mjs:24`, `scripts/audit-db-functions.mjs:32` | 스캔 경로에 `ios/` 추가 | 없음 | `node scripts/check-legacy.mjs`, 폐기 식별자 주입 시 실패 확인 | ios 내 폐기 식별자 주입 시 FAIL, 정상 트리 PASS | PR revert | P2 |
| T-006 | 0 | 정본 문서 갱신 (TD-032, OD-17) | `docs/README.md`, `README.md`, `AGENTS.md`, `docs/DEVELOPMENT.md` | V17.2/V17.3/REEL_DESIGN_SPEC/ios README 색인, SwiftUI 전환 명시, 낡은 섹션 표시 | T-004 | docs fast-check, 링크 검사 | 인덱스에서 현행 문서 전부 도달 가능, 상충 섹션 표시 완료 | PR revert | P2 |
| T-007 | 0 | `/friend-points` 가드 실측 (TD-015) | `frontend/src/app/friend-points.tsx`, 루트 Stack 선언 | 비활성/미인증 계정으로 접근 실측 후 가드 확정·수정 | 없음 | 접근 시나리오 수동/자동 테스트 | 비활성 계정 접근 차단 확인 또는 가드 추가 | PR revert | P1 |
| T-008 | 1 | 제품 명세·아키텍처 동결 | `docs/USER_WORKFLOW.md`, `docs/SOCIAL_ENGAGEMENT_DESIGN.md`, `docs/ARCHITECTURE.md` | OD 결정 반영, 충돌 X-01~X-08 해소, 진 문서 수정 | T-004, T-006 | 문서 대조 검토 | 현행 문서 간 수치·규칙 충돌 0건 (정족수/보상/탭/돈) | PR revert | P1 |
| T-009 | 1 | 계약 인벤토리 생성 (TD-016) | Expo zod 스키마 전수, RPC 액션 목록 | 액션별 요청/응답/오류를 기계 판독 가능한 목록으로 추출, Swift 계약 층 입력으로 확정 | T-008 | 액션 수 대조 (RPC 71종) | 전 액션이 목록에 있고 누락 0, 각 액션에 zod 근거 위치 기록 | PR revert | P0 |
| T-010 | 2 | 네이티브 인증 경계 구현 (TD-018, C-32) | `backend/app/core/auth.py:25-27`, `pilot-payments/index.ts:53`, `pilot-verification/index.ts:52` | 차단 지점 2곳(FastAPI EP-02~06, pilot-payments 브라우저 액션)만 Bearer 필수+Origin 웹 전용으로 전환, 선택적 앱 증명은 OD-20 결정대로. pilot-verification은 Origin 부재 시 이미 통과하므로 전환하지 않고, `DONGNE_PILOT_WEB_ORIGIN` 미설정 시 워커 포함 전부 403이 되는 env 결합만 해소(워커 액션 분리 또는 기동 시 설정 검증+경보) | T-004 | pytest 무Origin Bearer 케이스, Edge 통합 테스트, 웹 Origin 케이스 회귀, env 미설정 시 워커 동작 테스트 | 네이티브 Bearer 요청이 FastAPI·결제 브라우저 액션에서 PASS, 웹 위조 Origin 거부 유지, pilot-verification 무Origin 통과 유지, env 미설정 시 경보 발생 | PR revert, 게이트 원복 | P1 |
| T-011a | 2 | cron heartbeat·경보 (TD-019, TD-029) | cron 4종, Vault secret, mock fixture 인가 행 | heartbeat/경보 추가, mock=false·fixture 인가 행 부재 운영 체크 쿼리 | T-003 | Vault 제거 환경 경보 테스트 | 무설정 시 경보 발생, mock 상태 확인 가능 | PR revert | P1 |
| T-011b | 2 | worker secret 분리·인증 통일 (TD-027) | `transit-refresh/index.ts:13-15`, `_shared/http.ts:5`, worker secret | secret 분리·회전, `authorizedWorker` 통일(평문 비교 제거), CORS 축소 | T-003 | 인증 테스트, 구 secret 거부 테스트 | 구 secret 무효 확인, 평문 비교 0건 | secret 원복, PR revert | P1 |
| T-012 | 2 | anon RPC 남용 방어 검증 (TD-020, TD-021) | anon RPC 11개, `reconcile_push_installation` | 스테이징 열거/남용 테스트, 필요 시 rate-limit 전진 마이그레이션 | T-003 | 스테이징 부하/열거 시나리오 | 열거 시도가 제한되고 정상 미리보기 동작 유지 | rate-limit 전진 마이그레이션은 원복 마이그레이션(제한 해제)으로 되돌리고, 적용 전 `pg_stat`/호출 로그 백업을 남긴다 | P1 |
| T-013 | 2 | RM-01 삭제 | `infrastructure/supabase/functions/_shared/providers.ts`, `docs/ARCHITECTURE.md:107` | 파일 삭제 + 문서 링크 제거를 한 PR로 | 없음 | grep 참조 0, Edge 타입검사 | 참조 0, 타입검사 PASS | PR revert | P3 |
| T-014 | 2 | 가입 확정 원자성 계약 (C-12) | 신규 RPC 또는 분리 액션 계약, `app-contract.ts:41-48` | 원자적 가입 확정 RPC 신설 또는 순서·멱등 계약 명문화 중 택1 구현 | T-008, T-009 | DB 통합 테스트, 중복 가입 시도 테스트 | 중간 실패 시 부분 가입 상태가 남지 않음 | 신규 RPC는 전진 마이그레이션으로 제거/비활성화하고, 부분 가입 데이터가 생겼으면 백업 지점에서 대상 행만 복원한다 | P1 |
| T-015 | 3 | Swift 서비스 계층 재설계 (TD-003, TD-004, TD-010, TD-011, TD-012) | `ios/Reel/Onboarding/OnboardingService.swift` → 도메인 서비스 ([03 §3](03_TARGET_ARCHITECTURE.md)) | async DTO 계약, 오류 체계, 취소 전파, Demo 구현체 분리 유지 | T-009 | Swift 단위 테스트, Release demo 부재 검사 | 동기 메서드 0, 전체 모델 전달 0, 취소가 오류로 표시되지 않음 | PR revert | P0 |
| T-016 | 3 | 앱 정체성·엔타이틀먼트 (TD-006, TD-009, TD-037) | `ios/Reel.xcodeproj/project.pbxproj`, Info.plist, 에셋 | OD-18 bundle id 적용, Demo bundle id 분리+전용 스킴, Apple/Push/Associated Domains, AppIcon, demoQuickStart 게이트(RM-02) | T-004 | 3구성 아카이브, 서명·엔타이틀먼트 확인 | Release/Demo 동시 설치 가능, 엔타이틀먼트 존재, Release demo 심볼 부재 | PR revert | P0 |
| T-017 | 3 | 세션·딥링크·계정 격리 캐시 (TD-007, TD-014, C-24, C-25) | `ReelApp.swift`, `OnboardingHost.swift`, 신규 세션/캐시 계층 | Keychain 세션 복원, 딥링크 큐 전 phase 처리, 쿼리 키 `[uid, scope]` + 전환 시 전체 삭제 | T-015, T-016 | 재시작 복원 UI 테스트, 계정 전환 오염 테스트, 딥링크 단계별 테스트 | 재시작 후 세션·가입 재개, 타 계정 데이터 노출 0 | PR revert | P0 |
| T-018a | 3 | 인증·동의 기록 실연동 (C-01, F-11, TD-005 일부) | Auth 서비스, 동의 기록 저장 | Google/Apple 로그인, 가입 의도 바인딩, 동의 기록·전문 버전 저장 | T-010, T-014, T-017 | 계약 테스트, 동의 기록 조회 테스트 | 실서버 로그인·동의 기록 PASS | PR revert | P0 |
| T-018b | 3 | 본인인증·얼굴·전화 경로 실연동 (C-02, C-03, C-04, C-05, TD-005, TD-008) | Identity 서비스, Edge `pilot-verification` | 서버 검증 토큰 기반 PASS, 연령 서버 강제(미성년 기록 서버 차단), 전화 OTP 대체 경로, 얼굴 운영자 검토 상태 | T-018a, T-053 | 위조 PASS 값 거부, 앱 삭제 후 미성년 재가입 차단, OTP 시도 제한 테스트 | 실서버 본인인증 여정 PASS, 클라이언트 값 위조 거부 | 기능 플래그로 Demo 복귀 불가 — PR revert | P0 |
| T-018c | 3 | 프로필·사진·지역·AI 사진 실연동 (C-09, C-10, C-11, C-37, C-38, TD-013) | Profile 서비스, Edge `pilot-verification` 사진 경로 | 프로필 DTO 저장, 선택정보 스키마, 사진 업로드/재인증, 활동지역/GPS 분리 저장, 관심사 카탈로그·인원 수, AI 사진 생성·동일성 판정 | T-018a, T-047, T-050 | 계약 테스트, 사진 변경 재인증, AI 동일성 폐기 테스트 | 실서버 프로필 저장·사진 여정 PASS, 가짜 인원 수 표시 0 | PR revert | P0 |
| T-019 | 3 | 계정 삭제·Apple revoke (C-23, TD-022, TD-039) | Auth 서비스, 삭제 RPC, Apple 연동 | async 삭제 계약, 유예/확정, 스토리지 정리, Apple outbound revoke | T-018a | 스테이징 삭제 테스트, 삭제 후 잔존물 조회 | 삭제 후 PII 잔존 0 (보존 의무 기록 제외), Apple 연결 해제 확인 | 삭제는 비가역 — 유예 기간 내 취소만 허용 | P0 |
| T-020a | 4 | 초대 링크 실연동 (C-08, C-15, F-20, F-21) | Invite 서비스, `v15_team_onboarding`, anon 미리보기 | 초대 링크 발급/재발급/만료, 미리보기, 수락=선택 대기 의미로 확장 | T-018b | 초대 발급→수락 여정, 만료/재발급/중복 수락 테스트 | 실서버 초대 링크 여정 PASS, 익명 핸드오프 1회 claim 유지 | PR revert | P0 |
| T-020b | 4 | 다중 초대·연락처 조회 실연동 (C-06, C-07, C-13, F-22, F-23) | Invite 서비스, SMS/Push 발송 경로 | 연락처 회원 조회(opt-in·해시·rate-limit), ≤5 다중 초대 회원 Push/비회원 SMS 분기, 3분 재전송 서버 강제 | T-020a, T-030 | 채널 분기, 재전송 간격, 열거 제한 테스트 | 회원/비회원 채널 분기 정확, 재전송 간격 서버 강제 | PR revert | P0 |
| T-021 | 4 | 팀 구성 실연동 (F-27, C-13, C-14, C-16, C-22) | Team 서비스, 팀 화면 상태머신 영속화 | 다중 수락자 중 초대자 선택, 미선택자 통지·만료, 선택 대기, 서버 상태 동기화·푸시/폴링 | T-020b | 상태 전이 테스트, 재시작 복원, taken 경합 테스트 | 팀 신청·선택 상태가 재시작·재연결 후 복원, 미선택자에게 통지 도달 | PR revert | P0 |
| T-022 | 4 | 팀 프로필·plan 저장 (C-17, C-18, C-20 일부) | Team/Matching 서비스 | OD-09 설계대로 저장소 신설 전진 마이그레이션 또는 기존 스키마 흡수 + 저장 계약 | T-021, T-048 | DB 통합 테스트, 저장/조회 여정 | 팀 프로필·plan 저장/복원 PASS | 신설 테이블은 전진 마이그레이션으로 제거하되 적용 전 행 수·백업을 기록하고, 흡수한 경우 추가 컬럼만 원복한다 | P2 |
| T-023 | 5 | 팀 plan 제출·AI 활동 추천 (C-19, C-20) | Matching 서비스, `socialing` RPC군 | 팀 plan 단일 제출(되는 날·활동·대략 장소)과 AI 활동 추천(실패 시 기본 목록 폴백) 계약 구현 | T-021, T-029, T-050 | 계약 테스트, plan 누락 거부, 추천 폴백 테스트 | plan 제출 후 탐색 진입 가능, 추천 실패 시에도 제출 가능 | PR revert | P0 |
| T-024 | 5 | 불투명 탐색·안전 보장 (C-27, OD-01) | Matching 서비스/화면 | 탐색 상태 전이(탐색 중/배정/만료/수정), 상호 동의·사진 비공개·차단 보장을 서버가 강제, 예상 대기 nil 처리(C-21) | T-023 | 탐색 상태/만료/차단 테스트, 사진 비공개 검증 | 배정 전 상대 사진·신원 비공개, 차단 상대와 배정 0건, 추정 불가 시 대기 문구 숨김 | PR revert | P0 |
| T-025 | 5 | 배정·그룹 개설·결과 통지 (F-34, C-21, C-27) | Matching/Chat 서비스 | 배정 시 그룹+공통 날짜 개설, 결과 푸시 통지(T-030 경로), 예상 대기 표시 종료 | T-024, T-030 | 배정 여정 테스트, 푸시 수신 테스트 | 배정 시에만 그룹 개설, 양 팀에 결과 통지 도달 | PR revert | P0 |
| T-026 | 6 | 홈·탭·설정·크레딧 지갑 (F-43, F-59, F-60, C-41, C-43, C-44) | 홈/채팅/프로필 탭, 설정 화면, 지갑 화면 | 상태별 다음 행동 우선순위 포팅, 알림 설정, 크레딧 잔액·원장 조회 | T-025 | 홈 상태 우선순위 테스트 이식, 지갑 조회 계약 테스트 | 상태별 다음 행동이 Expo 규칙과 일치, 지갑 잔액이 원장과 일치 | PR revert | P1 |
| T-027a | 6 | 그룹 채팅 실연동 (C-28 일부) | Chat 서비스, realtime | invalidation 구독, 텍스트 송수신, 차단 시 방 닫기, 정책 리비전 | T-025 | 채팅 여정, 차단 시 방 닫기 테스트 | 메시지 송수신, 차단 후 접근 불가 | PR revert | P0 |
| T-027b | 6 | Moment·미디어 실연동 (C-28 일부, F-36) | Chat 서비스, Edge `group-moments` | Moment 사진, 반응 낙관적 업데이트+롤백, 초안 영속, 업로드 재개, 보존 규칙(OD-13) | T-027a, T-049 | Moment 여정, 업로드 중단·재개 테스트 | Moment 송수신·반응, 업로드 재개 성공 | PR revert | P0 |
| T-028a | 6 | 약속 조율·동의 (C-29, F-39) | Commitment 서비스 | 장소·시간·비용 제안, 최신 버전 4인 동의, 변경 시 동의 초기화 | T-027a, T-049, T-054 | 동의 초기화 테스트 | 버전 변경 시 동의 무효, 최신 버전만 예치 가능 | PR revert | P0 |
| T-028b | 6 | 크레딧 예치·반환·이의 (C-30, F-40) | Commitment 서비스, 원장 `friend_points` | 20C 예치/반환/몰수/이의, dedupe 멱등, 카드 보증금 채택 시 PortOne 확인 후 상태 확정 | T-028a | 중복 예치 방지, 반환/몰수 판정 테스트 | 중복 차감 0, 판정 규칙 일치 | 원장 보정 전진 마이그레이션 (보정 전 잔액 스냅샷 기록) | P0 |
| T-028c | 6 | GPS 체크인·참석 판정 (C-31, F-42) | Commitment 서비스 | 시간 창·반경·정확도 서버 판정, 참석 기록 | T-028b | 체크인 창/반경/정확도 테스트 | 판정 규칙 일치, 클라이언트 값만으로 참석 확정 불가 | PR revert | P0 |
| T-029 | 4 | 친구·안전 (F-24, F-25, F-52, C-34, C-39, C-40) | 친구 목록, 지인 차단, 신고/차단 | 연락처 해시 차단, 친구 구분 표시, 차단 시 캐시 리셋. 매칭 라운드가 열리기 전에 완료한다 | T-018a | 차단/신고 여정, 캐시 리셋 테스트 | 차단 상대 노출 0, 신고 접수 확인 | PR revert | P1 |
| T-030 | 4 | APNs 푸시 전환 (C-26, TD-017, TD-021, RM-16) | Push 서비스, `push-dispatch`, `push_installations` | APNs 토큰 등록, fence 유지, 발송기 교체, 목적지 허용목록. 초대 수락·배정 통지(T-020b/T-025) 전에 가동한다 | T-016, T-017 | 실기기 푸시, 토큰 탈취 시나리오, receipts | 실기기 수신+탭 목적지 검증 PASS | Expo 발송 경로 병행 유지 후 전환, PR revert | P1 |
| T-031a | 6 | 공개 활동·프로그램 범위 구현 (F-46, C-46, OD-06) | experience-programs 채택분 | 채택 시 카탈로그/신청/공지 계약 포팅, 미채택 시 기록 접근 계획 명시 | T-046, T-026 | 기능별 여정 테스트 | 채택 기능 PASS 또는 미채택 기록 접근 경로 문서화 | PR revert | P2 |
| T-031b | 6 | 공동참여·후속·혜택·사람·기록 범위 구현 (F-44, F-45, F-55, F-56, C-42, C-45, C-48, C-49) | 후속/혜택/탐색/기록 채택분 | F-45 후속은 REQUIRED로 구현, 나머지는 OD-06 채택분만 계약 포팅 | T-046, T-026 | 기능별 여정 테스트 | F-45 PASS, 채택 기능 PASS, 미채택 기록 접근 경로 문서화 | PR revert | P2 |
| T-031c | 6 | 공급자·운영 콘솔 범위 구현 (F-47, F-53, C-36, C-47, OD-06) | 운영 콘솔/파트너 운영 채택분 | 기본은 웹 잔류, 네이티브 포함 범위만 구현 | T-046, T-026 | 운영 여정 테스트 | 운영 접근 경로 확정, 미채택 시 웹 잔류 명시 | PR revert | P2 |
| T-032 | 6 | AI 기능 결정 실행 (OD-11, RM-09, RM-26) | FastAPI EP-02~EP-06, Swift AI 화면 문구 | T-050 결정대로 유지 시 Bearer 전환+배포 경로, 폐기 시 제거. 규칙 기반이면 AI 문구 제거. AI 사진/추천 자체는 T-018c/T-023에서 구현 | T-010, T-050 | pytest, 문구 검토 | 결정과 구현 일치, 가짜 AI 표기 0 | PR revert | P2 |
| T-033 | 6 | 공급자 프로비저닝 검증 (OD-16) | PASS/APNs/Apple/PortOne/스토어 라벨 | 계약·등록·실기기 검증, CONFIG_REQUIRED 해소 기록 | T-018b, T-030, T-053 | 공급자별 실기기/실거래 검증 | 전 공급자 검증 기록, 미검증은 출시 게이트로 명시 | 해당 없음 | P0 |
| T-034 | 7 | 최소 웹 표면 구축 (C-33, RM-27, OD-19) | 콜백/복귀/초대 랜딩/association/법적 페이지 | Expo 웹에서 분리한 최소 표면 가동, app-links 생성 유지 | T-051 | 콜백/복귀/초대/association 검증, 법적 URL 접근 | 앱 미설치 폴백 동작, 법적 페이지 URL 유효 | Expo 웹 유지로 원복 | P1 |
| T-035 | 7 | Expo 제거 게이트 점검 | [04](04_REMOVAL_MANIFEST.md) 게이트 체크리스트 | 항목별 증거 수집, 미충족 시 Phase 7 중단. 선택 기능(T-031a/b/c, T-032)은 채택분이 완료됐거나 미채택 결정 기록과 기록 접근 계획이 있을 때 충족으로 본다 | T-019, T-021, T-025, T-026, T-027a, T-027b, T-028a, T-028b, T-028c, T-029, T-030, T-033, T-034 (선택: T-031a/T-031b/T-031c/T-032의 채택분 또는 미채택 결정 기록) | 게이트 체크리스트 검토 | 전 항목 충족 증거 존재 | 해당 없음 | P0 |
| T-036a | 7 | CI/planner Expo 종속 조건부 전환 (RM-20, RM-21 준비) | `.github/workflows/*`, `scripts/ci-checks.mjs` planner 출력 | Expo 종속 단계(quality expo-doctor/export, browser e2e, native-extension prebuild, static suite)를 frontend 존재 시에만 실행하도록 조건부 전환하고 planner 출력 계약 갱신. frontend가 있는 상태에서 green을 먼저 확인해 삭제 PR과 실패 원인을 분리한다 | T-035 | planner 테스트, Full CI (frontend 존재 상태) | CI green, planner 출력 계약 일치 | PR revert | P0 |
| T-036b | 7 | Expo 제거 (RM-28, RM-06, RM-07, RM-17, RM-20, RM-21) | `frontend/` 전체 437파일 | frontend 삭제. 계약 정본은 Swift 계약 층으로 이전 완료 상태, RM-08 가드는 웹 빌드와 함께 유지/정리 판단 | T-036a | Full CI, 계약 대조, 웹 표면 회귀 | CI green, 웹 표면 동작, 계약 누락 0 | PR revert (삭제 복원) | P0 |
| T-037 | 8 | 구세대 스키마 정리 (RM-14, TD-023) | v7/lightning/experience/socialing-era 객체 (UNKNOWN 테이블 90개) | 도메인별 전진 마이그레이션, 데이터 보존/삭제는 OD-14대로. 트리거 29개·cron 6개 연동 객체는 같은 마이그레이션에서 처리 | T-036b, T-052 | 업그레이드 테스트, 행 수 대조 | 대상 도메인 객체 제거, 보존 기록 무손실 | 삭제 데이터는 적용 전 백업에서만 복원 가능하므로 도메인별 백업 지점과 복원 절차를 마이그레이션 PR에 명시한다 | P1 |
| T-038 | 8 | 죽은 객체 정리 (RM-10~RM-13, RM-24, TD-024, TD-028, TD-030) | RPC 8, app_private 함수 2, 테이블 2, 뷰 3, grant 없는 함수 4 | 운영 사용 확인 후 전진 마이그레이션으로 제거/이동. `story_jpeg`와 내부 구현 RPC 3개는 제외 | T-003, T-037, T-052 | DB 테스트, 운영 확인 기록 | 확인된 무사용 객체만 제거 | 제거 전 객체 정의·행 수 백업을 남기고, 원복은 정의 재생성 전진 마이그레이션으로 한다 | P2 |
| T-039 | 8 | Edge/FastAPI 잔여 정리 (RM-15, RM-09, RM-26, TD-025, TD-026) | `content-ingest`, `verification-webhook`, EP-02/EP-03 | 등록 확인 후 제거, secret 회전 | T-003, T-032 | 대시보드 확인, pytest/Edge 테스트 | 외부 등록 없음 확인 후 제거 | PR revert, 등록 재개 | P2 |
| T-040 | 8 | 레거시 명칭 정리 (RM-25, TD-031) | config/secrets/scheme/프로젝트명 | secret 회전과 딥링크 호환을 동반한 개명 | T-036b | 링크 호환 테스트 | 구 링크 호환 유지 또는 명시 종료 | 설정 원복 | P3 |
| T-041 | 9 | 루트 도구 체인 재구성 (TD-035, TD-036, RM-22) | `package.json`, lockfile, `.gitignore`, `.vscode` | workspace/scripts를 Swift·백엔드·웹 표면 기준으로 재구성 | T-036b | `npm ci`, preflight, CI static | 루트 명령이 현 구성과 일치 | PR revert | P2 |
| T-042 | 9 | 최종 CI 정리 | workflows, planner, fast-checks | Expo 잔재 출력 제거, Swift/DB/Edge/AI 검사만으로 재확정, 설계 원칙 유지 | T-036b, T-041 | Full CI, planner 테스트 | 고위험 Full CI·fail-closed·데모 배제 유지 확인 | PR revert | P1 |
| T-043 | 9 | 최종 문서 정리 (RM-23, TD-038 포함) | README/AGENTS/DEVELOPMENT/ARCHITECTURE/TESTING | Swift 단일 클라이언트 기준 재작성, simulate 스크립트 아카이브 결정 | T-042 | docs fast-check, 링크 검사 | 문서가 현 구조와 일치, 상충 0 | PR revert | P2 |
| T-044 | 9 | 릴리스 검증 | 스토어 빌드, 운영 체크리스트 | 핵심 여정 실기기 검증, 공급자 검증 기록, Branch Protection 하 병합 | T-033, T-042, T-043 | 실기기 여정, Full CI | 출시 게이트 전 항목 PASS 또는 명시 연기 | 스토어 롤백/긴급 수정 | P0 |
| T-045 | 9 | 감사 문서 종결 | `docs/migration/` 5종 | 완료 상태와 잔여 UNKNOWN/OD를 갱신, 역사 기록으로 전환 | T-044 | 문서 대조 | 미완 항목이 전부 소유자와 기한을 가짐 | PR revert | P3 |
| T-046 | 1 | OD-06 범위 결정 | OD-06 (F-44, F-46, F-47, F-53, F-55, F-56) | 보조면 채택 범위와 미채택 기록 접근 계획을 결정 기록으로 확정 | T-004 | 결정 기록 검토 | 채택/미채택이 기능별로 명시됨 | 결정 번복 기록 | P1 |
| T-047 | 2 | OD-07/OD-08 설계 확정 | OD-07, OD-08 | 선택정보 스키마·공개 범위·소셜 검증, 관심사 카탈로그, GPS 보존 규칙 확정 | T-004 | 설계 기록 검토 | 스키마와 공개 범위가 항목별로 명시됨 | 결정 번복 기록 | P1 |
| T-048 | 4 | OD-09 저장 설계 확정 | OD-09 | 팀 프로필·plan 저장소 신설 vs 흡수, 만료·시간대 확정 | T-004 | 설계 기록 검토 | 저장 방식이 하나로 확정됨 | 결정 번복 기록 | P2 |
| T-049 | 5 | OD-10/OD-13 규칙 확정 | OD-10, OD-13 | 그룹 연장 정족수·수명·미션 보상, 미디어 보존표 확정, 진 문서 수정 목록 작성 | T-004 | 규칙 기록 검토, 서버 테스트 인용 | 수치 충돌 0건으로 확정됨 | 결정 번복 기록 | P1 |
| T-050 | 2 | OD-11/OD-15 AI·출시 확정 | OD-11, OD-15 | AI 공급자·전송 데이터·문구 진실성, 출시 형태·언어 범위 확정 (AI 사진/추천 구현 전에 필요) | T-004 | 결정 기록 검토 | 공급자와 데이터 범위가 명시됨 | 결정 번복 기록 | P1 |
| T-051 | 6 | OD-19 웹 표면 결정 | OD-19 | 최소 웹 표면 범위와 약관/개인정보/지원 URL 확보 방안 확정 | T-046 | 결정 기록 검토 | 웹 표면 범위가 확정됨 | 결정 번복 기록 | P1 |
| T-052 | 7 | OD-12/OD-14/OD-22 레거시·보존 결정 | OD-12, OD-14, OD-22 | 구세대 존폐, 데이터 보존 기간(법률 검토 포함), 지표 RPC 권한 확정 | T-003 | 결정 기록 검토 | 도메인별 존폐와 보존 기간이 명시됨 | 결정 번복 기록 | P1 |
| T-053 | 2 | OD-16 공급자 투자 결정 | OD-16 | Apple revoke·PASS 계약·APNs·유니버설 링크·Sentry·스토어 라벨 투자와 출시 게이트 확정 | T-004 | 결정 기록 검토 | 공급자별 투자/연기가 명시됨 | 결정 번복 기록 | P0 |
| T-054 | 5 | OD-04 돈 시스템 결정 | OD-04 | 크레딧만 vs 카드 보증금 vs 병행 확정, 수익화는 별도 결정으로 분리 | T-004 | 결정 기록 검토 | 예치 시스템이 하나로 확정됨 | 결정 번복 기록 | P1 |

## 3. OD 게이트 (모든 OD의 결정 작업과 차단 관계)

| OD | 결정 작업 | 차단 Phase | 이 결정 없이는 시작하지 않는 작업 |
|---|---|---|---|
| OD-01 | T-004 | Phase 5 | T-023, T-024 |
| OD-02 | T-004 | Phase 4 | T-020a, T-020b, T-021 |
| OD-03 | T-004 | Phase 3 | T-018b |
| OD-04 | T-054 | Phase 6 | T-028a, T-028b |
| OD-05 | T-004 | Phase 3 | T-018a, T-018b |
| OD-06 | T-046 | Phase 6 | T-031a, T-031b, T-031c |
| OD-07 | T-047 | Phase 3 | T-018c |
| OD-08 | T-047 | Phase 3 | T-018c |
| OD-09 | T-048 | Phase 4~5 | T-022 |
| OD-10 | T-049 | Phase 6 | T-027b, T-028a |
| OD-11 | T-050 | Phase 3~6 (AI 사진/추천 구현 전) | T-018c, T-023, T-032 |
| OD-12 | T-052 | Phase 8 | T-037 |
| OD-13 | T-049 | Phase 6 | T-027b |
| OD-14 | T-052 | Phase 8 | T-037, T-038 |
| OD-15 | T-050 | Phase 6 (릴리스 전) | T-044 |
| OD-16 | T-053 | Phase 3/6 | T-018b, T-033 |
| OD-17 | T-006 | Phase 1 | T-008 |
| OD-18 | T-004 | Phase 3 | T-016 |
| OD-19 | T-051 | Phase 7 | T-034 |
| OD-20 | T-004 | Phase 2 | T-010 |
| OD-21 | T-004 | Phase 4 | T-030 |
| OD-22 | T-052 | Phase 8 | T-038 |

## 4. 의존성 요약

- 임계 경로: T-004(결정 기록·설계) → T-008/T-009(명세·계약) → T-015~T-018c(Swift 연동) → T-020a/T-020b/T-021(초대·팀) → T-023~T-025(매칭) → T-027a/T-027b/T-028a~c(채팅·예치) → T-035/T-036a/T-036b(Expo 제거).
- 푸시(T-030)와 친구·안전(T-029)은 Phase 4로 앞당겼다: 초대 수락·배정 통지와 매칭 전 신고/차단이 각각 T-020b/T-025, T-023의 전제이기 때문이다.
- 병렬 가능: T-001/T-003/T-005/T-007(Phase 0), T-011a/T-011b/T-012/T-013(Phase 2, 파일 비중첩 확인 시), T-026/T-031a/T-031b/T-031c(Phase 6, 화면 비중첩 시).
- 결정된 다중 초대+초대자 선택과 불투명 탐색이 일정 최대 변수다: 신규 계약(C-06/C-07/C-13/C-14/C-16, C-27)이 필요하고, OD-01 안전 보장 설계가 T-024 범위를 정한다.
- Expo 제거는 T-036a(CI/planner 조건부 전환, frontend 존재 상태 green 확인)와 T-036b(frontend 삭제)로 분리해 실패 원인을 분리한다.

## 5. 종료 조건

- Phase 7 종료 = Expo 제거 게이트 전부 충족 + `frontend/` 제거 PR의 Full CI green.
- 전체 종료 = T-044 릴리스 검증 PASS + 잔여 UNKNOWN/OD에 소유자와 기한 기록(T-045).
- 미확인 항목을 PASS/READY로 기록하지 않는다. 운영 검증이 없는 기능은 `IMPLEMENTED`까지만 표기한다.
