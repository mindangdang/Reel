# Phase 1.5 게이트 판정 (preflight)

> **후속 판정으로 대체됨 (2026-12-20):** 아래 판정은 기준선 `96614cc` 시점의 역사 기록이다. OD 표기 통일, TD-033 게이트 확장, OD-17 확정과 디자인 자산 정리, 정본 문서 충돌 해소를 거쳐 [freeze-gate-closure.md](freeze-gate-closure.md)에서 Phase 1.5 FROZEN, Phase 2A 진입 GO로 재판정했다.

- 판정일: 2026-12-20
- 기준선: main `96614cc582c23dd8819d11a98f8444959a682ba3` (PR #50 병합 커밋, head `b4fa397`)
- main CI: App checks run `50516301147` success (집계 `app-checks` success), iOS app run `50516301153` success (집계 `ios-app` success). PR #50 head 선택 CI도 `app-checks`/`ios-app` success.
- Phase 1.5 문서 5종 존재: `docs/migration/01_PRODUCT_SPEC.md` ~ `05_MIGRATION_PLAN.md`. 확정 결정 D-01~D-13은 01 §5.1에 기록됨.
- Branch Protection은 필수 게이트가 아니며(D-13), 추가 CI 성능 최적화는 보류한다. Clean Baseline 채택 여부는 OD-23에서 결정한다.

## 판정 요약

| Task | 상태 | 핵심 근거 | 잔여 / Owner Action |
|---|---|---|---|
| 1.5-1 운영 상태 축소 확인 | UNKNOWN | 운영 대시보드·공급자 등록 상태에 접근할 수 없어 실제 상태를 확인하지 못함. 미확인 항목을 아래 OD-23 판단 입력으로 정리함 | owner가 대시보드·등록 목록을 확인해 UNKNOWN 해소 (늦어도 2A-11 OD-23 결정 전) |
| 1.5-2 OD 게이트 기록 | COMPLETE | OD-01~OD-23 전부에 상태·결정 시점·차단 작업 존재. 집계 23 = RESOLVED 0 / PARTIALLY_RESOLVED 16 / OPEN 6 / DEFERRED 1로 01 §5.2와 05 §9 일치 | 없음 (단, 아래 01↔05 차단 Phase 표기 불일치 기록 참조) |
| 1.5-3 레거시 게이트 iOS 스캔 | INCOMPLETE | 기존 폐기 식별자 스캔을 ios/에 적용해 위반 0건 확인·기록 완료. 그러나 TD-033이 요구하는 게이트 자체의 스캔 경로 추가는 테스트 스크립트 변경이라 이번 PR 허용 범위 밖 | `check-legacy.mjs`·`audit-db-functions.mjs`에 ios 스캔 추가를 별도 PR로 수행 (확장자 필터 포함) |
| 1.5-4 정본 문서 갱신 | INCOMPLETE | 허용 파일(README/AGENTS/DEVELOPMENT)의 명백한 구형 설명은 이번 PR에서 수정. 그러나 허용 범위 밖 정본 문서와 OD 결정이 필요한 충돌이 남아 "D와 충돌 0건" 미달 | 범위 밖 문서 갱신 범위 승인 또는 충돌 0 기준 재정의, OD-17 디자인 정본 우선순위 결정 |
| 1.5-5 명세·아키텍처 동결 게이트 | INCOMPLETE | 선행 1.5-1 UNKNOWN, 1.5-3·1.5-4 INCOMPLETE이므로 동결 선언 불가 | 위 잔여 해소 또는 owner의 명시적 범위 재정의/waiver 후 동결 선언 |

**Phase 2A 진입 판정: BLOCKED.** 진입 조건은 1.5-5 게이트이며(05 Phase 표), 2A-01·2A-07이 1.5-5에 의존한다. 단 2A-10(RM-01 삭제)은 의존성 "없음 / 언제든"이라 예외적으로 이번 PR에서 수행했다. OD-23은 Phase 2A 진입을 막지 않는다. 결정 시점은 2A 종료 게이트 2A-11이고 차단 범위는 Phase 2B·2C 전체다.

## 1.5-1 운영 상태 축소 확인 — UNKNOWN

정의(05 §3): 구 환경 결제/환불 진행분, 외부 웹훅·스케줄러 등록, mock 상태, RM-15 외부 등록을 대시보드·등록 목록 조회 기록만으로 확인하고, 미확인 항목을 UNKNOWN으로 명시해 OD-23 판단 입력으로 정리한다.

이미 기록된 것 (읽기 전용 자료):

- 공급자 전부 CONFIG_REQUIRED, PRODUCTION_VERIFIED 기능 없음 (01).
- 운영 DB 적용 상태·Vault·웹훅 등록·공급자 상태 확인 불가 (02 TD-040), env 실설정값 확인 불가.
- RM-15(`content-ingest`, `verification-webhook`) 외부 등록 UNKNOWN, baseline EXCLUDE만 확정 (04). `pilot-apple-events` Apple 등록 확인 불가.
- mock 이중 게이트는 정적 확인됐으나 fixture 인가 행의 운영 반입 여부는 운영 체크 항목 (02 TD-029).
- `docs/V17.3_OWNER_ACTIONS.md`에 Supabase/Google/Apple/Expo·APNs·FCM/Push worker/Kakao/PortOne PASS/Sentry 등 프로비저닝 미완료가 기록돼 있으나 V17.3 시점 기록이며 현재 대시보드 상태의 증거가 아니다. Kakao 행은 D-08 이후 구형이다.

UNKNOWN으로 남는 항목 (OD-23 판단 입력):

| 항목 | 상태 | OD-23 판단과의 관계 |
|---|---|---|
| 진행 중 결제/환불 존재 여부 | UNKNOWN | 실현금 제외(D-08) 전제에서 구 환경 청산 범위 결정 입력 |
| PortOne 웹훅·스케줄러(cron/Vault/pg_net) 실제 등록 | UNKNOWN | PASS 공급자 유지 범위와 새 환경 프로비저닝 목록 입력 |
| `content-ingest`·`verification-webhook`·`pilot-apple-events` 외부 등록 | UNKNOWN | RM-15 EXCLUDE 확정과 별개로 구 환경 등록 해제 필요 여부 입력 |
| 운영 mock=false·fixture 부재 | UNKNOWN | 새 환경 검증 기준 입력 |
| 배포 마이그레이션 적용 범위 | UNKNOWN | Strategy A(전진 마이그레이션) 폴백 비용 산정 입력 |

새 환경 프로비저닝 목록 초안은 위 UNKNOWN 해소와 함께 owner 확인으로 확정한다. 이 환경에서는 운영 대시보드·공급자 상태에 접근할 수 없어 실제 확인을 수행하지 못했다.

## 1.5-2 OD 게이트 기록 — COMPLETE

- D-01~D-13 정본: 01 §5.1. OD 표: 01 §5.2(상태·근거 결정·남은 질문·결정 시점·차단 Phase/Task)와 05 §9(상태·결정 작업·차단 Phase·차단 작업).
- 재계산 결과 양쪽 모두 OD-01~OD-23, RESOLVED 0 / PARTIALLY_RESOLVED 16 / OPEN 6(OD-07/10/11/13/22/23) / DEFERRED 1(OD-15)로 집계 일치. 전 OD에 상태·결정 시점·차단 작업이 존재해 종료 조건 충족.
- 기록할 결함: 차단 Phase 표기가 01과 05에서 다른 OD가 11건 있다(OD-03/04/05/13/14/15/16/18/19/20/21). 01 §5.2는 "차단 Phase는 이 표가 정본"이라 선언하고, 05는 정정 반영을 주장해 문장만으로 어느 표가 최종인지 확정할 수 없다. 01~05는 이번 PR에서 직접 수정하지 않으므로 불일치로 기록만 한다.

## 1.5-3 레거시 게이트 iOS 스캔 — INCOMPLETE

정의가 두 곳에서 다르게 읽힌다. 05 §3은 "기존 스캔 그대로 수행, 결과 기록"이 종료 조건이고, 02 TD-033은 "`check-legacy.mjs` ios/ 미스캔, audit-db-functions ios 미스캔"에 대해 "스캔 경로 추가"를 조치로 요구한다. 후자는 테스트 스크립트 변경이라 이번 PR 허용 범위(테스트 설정 변경 금지) 밖이므로, 이번 PR에서는 스캔 수행·기록까지 하고 게이트 확장은 후속 조치로 분리한다.

수행 결과 (기준선 `96614cc`):

- 현행 게이트: `scripts/check-legacy.mjs` 폐기 식별자 정규식(socialMode/social_mode/social_preferences/SocialMode/friend_match_batch/meeting_intent(s)/friend_discovery/friend_group_before_pilot/friend_match_ready_legacy/dev_seed_email/dev_mock_enabled, `[EI] 모드`, legacy-friend-discovery, setup:local-fixtures, test:e2e:ai/pilot-web, discovery_exposure/notify_intent_revision, `"discovery_map"|"recommendations"|"create_group"|"needsConsent"`), 스캔 경로에 ios 없음, 확장자 필터는 js/ts/sql/py/yml 계열만이라 경로에 ios만 추가하면 스캔 파일이 0개가 된다.
- 동일 정규식을 ios 텍스트 파일 45개(swift 28, json 8, xcstrings 3, md/plist/pbxproj/xcscheme/svg 6)에 적용: **위반 0건**.
- 보조 확인: `legacy` 0건, `kakao` 0건, `dongne` 0건, `socialing` 0건, `friend_points` 0건. `demo` 61건은 Demo 구성/RM-02 영역으로 폐기 식별자가 아니다. `Expo` 4건은 xcstrings 문자열뿐이다.
- `node scripts/check-legacy.mjs` 현행 그대로 PASS.
- `audit-db-functions.mjs`의 runtime 소비자 탐색 경로도 frontend/src·functions·scripts뿐이다. ios Swift에 RPC 이름 문자열·Supabase 참조가 0건이라 지금 ios를 추가해도 DB 함수 소비자 판정은 변하지 않는다. 스크립트 자체는 로컬 DB가 필요해 이번 판정에서는 NOT_RUN이다.

후속 조치: 게이트 확장 시 swift/md/plist/pbxproj/xcstrings/json 확장자 포함이 필수이며, 폐기 식별자 주입 테스트로 검증한다(TD-033).

## 1.5-4 정본 문서 갱신 — INCOMPLETE

정의(05 §3): README/AGENTS/DEVELOPMENT와 디자인 문서 우선순위(OD-17)에 D를 반영하고, 종료 조건은 "정본 문서가 D와 충돌 0건"이다. `docs/README.md`가 정하는 현행 정본은 11개 이상이라, 이번 PR 허용 경로(README/AGENTS/DEVELOPMENT + ARCHITECTURE 링크 제거)만으로는 충돌 0건에 도달할 수 없다.

이번 PR에서 수정한 명백한 구형 설명 (허용 파일 내):

- `README.md`: SwiftUI 유일 정식 모바일 클라이언트·Expo 동결 참조 구현·웹 표면 유지 전환 고지와 migration 정본 링크 추가. 개인 일정·희망 활동·예산 등록 서술을 팀 단위 일정·활동·지역 조건(D-01)으로 수정. 삭제된 "모든 활동 보기 → Reel AI" 진입 안내 제거(프론트엔드에 해당 진입 없음 확인).
- `AGENTS.md`: D-01~D-13 정본(01 §5.1)이 기존 문서보다 우선함을 명시. 실현금 제외·크레딧 유지(D-08)와 OD-23 미결정 시 Strategy A 전제를 반영.
- `docs/DEVELOPMENT.md`: Expo 절 적용 범위를 참조 구현·웹 표면으로 한정하고 EAS 제출이 현재 출시 경로가 아님(D-10)을 명시. "보증금"을 크레딧 예치로, 금융 기록 보존 서술에 OD-23 전제와 D-08을 반영.

남은 충돌 (수정하지 않고 기록):

- 허용 범위 밖이나 명백한 구형 설명: `docs/README.md` 색인(VISUAL_DESIGN_SPEC만 수록, migration 01~05·REEL_DESIGN_SPEC 미수록, 최신 릴리스 V17.1에서 멈춤), `docs/ARCHITECTURE.md` 결제 처리·가입 시 본인인증 전제·개인 선호 조건·그룹 3~6명/보증금 서술, `docs/USER_WORKFLOW.md` 카카오·둘러보기·가입 단계 본인인증·개인 조건·결제 서술, `docs/SOCIAL_ENGAGEMENT_DESIGN.md` 상호 성별 조건·하단 탭 서술, `docs/PUSH_NOTIFICATIONS.md` Expo Push 전제(D-12 미반영), `docs/TESTING.md` Branch Protection 필수 서술(D-13 충돌), `docs/SCENARIOS.md` 개인 조건·둘러보기 서술, `ios/README.md` 4자리 인증(D-05)·PASS 가입 게이트(D-04)·자기신고 연령 서술.
- 제품 정책/OD 결정 필요: 디자인 정본 우선순위 OD-17(REEL_DESIGN_SPEC vs VISUAL_DESIGN_SPEC vs DESIGN_SYSTEM), 그룹 연장 정족수·미션 보상·사진 보존(OD-10/OD-13), 로컬 Gemma 전용 서술 vs 원격 LLM 모드(OD-11), 공개 활동·운영 콘솔 등 보조면(OD-06), PASS 전 Formation 허용 범위 세부(OD-03).
- 허용 파일 내 잔여: README의 V14~V16.1 중심 서술과 네이티브 미리보기(Expo 기준) 안내, DEVELOPMENT의 Swift 개발 기준 부재. Expo 지침 자체는 동결 참조 구현·웹 유지 기간에는 유효하므로 삭제가 아니라 적용 범위 한정이 맞는 수정이며, 그 한정은 이번 PR 고지로 반영했다.

## 1.5-5 동결 게이트 — INCOMPLETE

Phase 1.5 종료 조건은 "본 문서군 동결, D와 충돌 0건, 잔여 OD에 결정 시점·차단 작업 명시"다. OD 명시 조건은 충족(1.5-2 COMPLETE)했으나, 1.5-1 UNKNOWN, 1.5-3 게이트 확장 미완, 1.5-4 충돌 잔존으로 동결을 선언하지 않는다.

## 01~05 문서 자체의 불일치 (직접 수정하지 않고 기록)

1. 05의 "F-26/29/31 무효화"는 F-31이 REQUIRED 유지이므로 F-32의 오기로 보인다.
2. OD 차단 Phase 01↔05 불일치 11건 (1.5-2 참조).
3. 1.5-3 정의 불일치: 05는 실행+기록, 02 TD-033은 스캔 경로 추가.
4. 1.5-4 대상 범위(3개 문서)와 종료 조건 "정본 문서 충돌 0건"의 정본 집합(docs/README 기준 11개+)이 어긋난다.
5. 01~05 기준선 표기는 main `8d119cf`이나 현재 main은 PR #50 병합 `96614cc`다. 동결 선언 시 기준선 갱신 여부 결정이 필요하다.
6. 02의 "OD 게이트([05 §3])" 참조는 실제 OD 게이트 표인 05 §9와 어긋난다.

## Phase 2A 진입 판정

- **BLOCKED.** 진입 조건 1.5-5 게이트가 INCOMPLETE이고, 2A-01·2A-07이 1.5-5에 의존한다. OD-17도 Phase 2A 착수 전 문서 갱신을 요구한다.
- 예외: 2A-10의 RM-01 삭제 범위는 의존성이 없어 이번 PR에서 수행했다. 2A-10의 나머지 T-007 가드 규칙 확인은 이번 PR 범위 밖으로 남는다.
- OD-23은 2A 진입을 막지 않으며 2A 종료(2A-11)에서 결정한다. OD-23 결정 기록 없이는 Phase 2B 진입이 불가하다.
- 진입을 여는 최소 조건: (1) 1.5-1 UNKNOWN 항목의 owner 확인 기록, (2) 1.5-3 게이트 확장 수행 또는 후속 분리 합의 기록, (3) 1.5-4 범위 밖·정책 충돌에 대한 owner의 범위 재정의 또는 waiver(특히 OD-17), (4) 그 근거로 1.5-5 동결 선언 기록.
