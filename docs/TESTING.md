# 테스트 실행과 결과 확인

Node.js 24, npm과 PostgreSQL 클라이언트 `psql`을 준비합니다. 브라우저 검사와 DB 검사는 Supabase CLI 3.5.0의 네이티브 런타임으로 별도 로컬 스택을 만들고 종료 시 정리합니다.

## 공통 및 출시 확인

| 명령 | 검증 범위 |
| --- | --- |
| `npm run lint`, `npm run typecheck`, `npm test` | 앱 정적 검사, 단위 테스트, 결제 웹훅과 클라이언트 보안 계약 |
| `npm run test:structure` | 기능 경계, 순환 의존성, 앱 도달 가능성, 미사용 export, allowlist 실효성 |
| `npm run test:quality` | 복잡도·대형 파일·억제 주석 ratchet(`scripts/quality-baseline.json` 이하 유지) |
| `npm run test:legacy` | 단일 데모·E2E, 폐기 코드와 활성 DB 카탈로그, 인증된 RPC 거부, 합성 데이터 삭제·복구 |
| `npm run test:design` | Expo 참조 구현 화면의 디자인 토큰과 정적 자산 (현행 실행 검사이며 디자인 정본은 `../ios/` SwiftUI 체계) |
| `npm run test:ai-gateway` | Gateway 권한, 비공개 정보 처리 및 모델 장애. 실제 모델은 `npm run test:ai:live`로 별도 검사 |
| `npm run test:security:web` | 합성 HTTPS 경로에서 CSP, 운영 로그인 설정, 개발 인증 비노출, 텔레메트리 제한과 소스맵 제외 |
| `cd frontend && npx expo export --platform all` | Web·iOS·Android 번들 생성. 네이티브 서명 빌드는 해당 SDK와 빌드 호스트를 사용 |

Edge Function 검사는 [CI](../.github/workflows/checks.yml)와 동일한 Deno 버전에서 타입, 서명, 오류 이벤트의 민감 정보 제외를 확인합니다.

## 원격 선택 검사

로컬 검증 전 `npm run test:preflight`로 Node, npm, psql, 잠긴 Supabase CLI의 실행 여부, 로컬 쓰기 및 루프백 포트를 확인합니다. CLI가 캐시에 없으면 출력된 명령으로 준비합니다. `npm run test:preflight -- --probe`는 frozen Native Runtime을 설치·기동하고 `test-stack-isolation`을 수행한 뒤 자체 스택을 삭제합니다. 로컬 DB 검사에는 Docker가 필요하지 않습니다.

Fast checks는 지정한 브랜치의 카탈로그에서 대상을 확인합니다. `database`, `upgrade`, `e2e`에는 대상이 하나 이상 필요하며 쉼표나 공백으로 구분합니다. 중복 이름은 한 번만 실행합니다. `docs`, `static`, `web-security`, `ai-gateway`, `legacy`는 대상 입력을 비웁니다. `docs`는 구조와 레거시 정적 검사를, `static`은 lint, typecheck, unit·빠른 계약 검사, 디자인 정적 검사, 레거시 구조 검사와 quality ratchet을 실행합니다.

| 변경 | 먼저 실행할 로컬 검사 | 원격 Fast checks |
| --- | --- | --- |
| 문서 | `npm run test:structure`와 `node scripts/check-legacy.mjs` | `docs` |
| 일반 Python | `FAST_CHECK_SUITE=ai-gateway node scripts/ci-checks.mjs run` | `ai-gateway` |
| 프론트엔드 UI | `npm run lint`, `npm run typecheck`, 관련 단위 검사 | `static`, `e2e / socialing` |
| 일반 Swift | [iOS workflow](../.github/workflows/ios-app.yml)의 Debug와 관련 XCTest | PR의 iOS app |
| SQL 또는 DB | `npm run test:db -- 이름`, `node scripts/test-suites.mjs upgrade 버전` | `database / 이름`, `upgrade / 버전` |

```bash
npm run test:db -- --list
node scripts/test-suites.mjs upgrade --list
npm run test:e2e -- --list

sha=$(git rev-parse HEAD)
gh workflow run fast-checks.yml --ref BRANCH -f suite=database -f targets=social-groups,meeting-proposals -f expected_sha="$sha"
gh run list --workflow fast-checks.yml --branch BRANCH --commit "$sha" --event workflow_dispatch --json databaseId,headSha,status,conclusion,url
gh run watch RUN_ID --exit-status
gh run view RUN_ID --json headSha,conclusion,jobs,url
gh run view --job JOB_ID --log-failed
gh run rerun RUN_ID --failed
```

- **로컬 DB 가능** · `npm run test:db -- social-groups` 또는 `node scripts/test-suites.mjs upgrade v16.1`을 실행합니다.
- **Actions 실행 권한 있음** · CLI 또는 `POST /repos/mindangdang/Reel/actions/workflows/fast-checks.yml/dispatches`에 `{"ref":"BRANCH","inputs":{"suite":"database","targets":"social-groups"}}`를 보냅니다. GitHub App 또는 fine-grained 자격 증명은 이 저장소의 **Actions: write** 권한이 필요합니다. 실행 ID와 실제 checkout SHA를 비교합니다. 같은 ref·suite·targets의 Fast checks를 다시 dispatch하면 이전 실행은 취소됩니다. [GitHub dispatch API](https://docs.github.com/en/rest/actions/workflows#create-a-workflow-dispatch-event)
- **Actions 실행 권한 없음** · 저장소 쓰기 권한이 있는 사용자가 Actions → Fast checks → Run workflow에서 대상 브랜치, suite 및 targets를 선택합니다. Muse의 App 설치 권한은 대상 환경에서 확인해야 합니다. [GitHub 수동 실행](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/manually-run-a-workflow)

### PR 자동 선택과 Full 실행

Fast 검사 Summary의 실행 ID, attempt 및 checkout SHA를 요청 값과 대조합니다. 실패 Job의 스위트명, SQLSTATE 또는 종료 코드와 재현 명령으로 해당 검사부터 재현합니다. 같은 SHA의 실패 Job만 다시 실행할 때는 `--failed` 또는 `--job JOB_ID`를 사용합니다. 수정 커밋을 검증할 때는 새 SHA와 실패 범위로 dispatch합니다. [GitHub 실패 작업 재실행](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/re-run-workflows-and-jobs)

PR에서는 공통 조상부터 PR head까지의 전체 diff로 범위를 정하고 GitHub의 테스트 병합 커밋을 검사합니다. 이동은 두 경로를 검사합니다. 계획 Job이 checkout SHA와 병합의 두 부모를 확인하고 실행 ID, 테스트 병합 SHA, PR head 및 base를 기록합니다. 이벤트에 포함된 base가 공통 조상보다 앞서면 Full로 실행하되, diff 전체가 문서 전용이면 예외로 가벼운 검사만 실행합니다. 문서 전용은 `.github/` 밖의 Markdown, 최상위 또는 한 단계 아래 `docs/` 디렉터리의 문서 자산(`md`·`txt`·`json`·`csv`·이미지 등)만으로 이뤄진 diff를 말하며, `docs/` 아래 실행 파일과 `docs/` 밖 JSON 설정은 문서가 아닙니다. 문서 전용 PR에서는 계획 Job의 선택 규칙 테스트, Quality의 구조·레거시 정적 검사와 자격 증명 검사, 집계 Job만 실행하고 제품·DB·E2E·macOS Job은 계획상 생략합니다. [선택 범위 표](CI_OPTIMIZATION_REPORT.md#pr-선택-규칙)

- PR의 `app-checks`와 `ios-app`은 planner 출력 계약이 완전하고, 직접 의존하는 모든 Job 결과가 계획과 정확히 일치할 때만 통과합니다. 출력 누락·형식 오류, 예상하지 않은 실행이나 생략, 실패·취소, 결과 누락 및 계획 실패는 집계를 실패시킵니다. 두 계획 Job 모두 문서 PR에서도 선택 규칙 회귀 테스트를 실행합니다.
- 집계 Job은 종료 시점의 PR base 브랜치가 검사 시작 시점의 base SHA와 같은지 확인합니다. CI 도중 base가 이동하면 검사한 테스트 병합이 실제 병합과 달라지므로 집계를 실패시키고, 브랜치를 갱신한 뒤 새 테스트 병합으로 다시 검사해야 합니다.
- Full은 App 검사 전체와 DB·업그레이드 매트릭스를 뜻합니다. macOS Job은 입력이 바뀔 때만 따로 선택합니다. iOS Job은 `ios/` 비문서 경로와 `ios-app.yml` 변경에서만, native-extension은 통신 알림 플러그인·Expo 앱 설정·lockfile·`checks.yml` 변경에서만 실행합니다. 인증·결제·개인정보·동의·토큰·관리자 App 경로와 공통 API 계약은 App Full로, 같은 성격의 iOS 제품 코드는 iOS Job만 실행합니다(Swift 클라이언트는 아직 서버 호출이 없어 App 검사가 그 계약을 검증하지 못합니다). 일반 SwiftUI 제품 변경은 Debug·UI·Release 데모 배제 검사를, iOS 단위 테스트만 바꾸면 Debug·unit을, UI 테스트만 바꾸면 Debug·unit·UI를 실행합니다.
- `scripts/`는 소비자 기준으로 나눕니다. 선택·실행 핵심 스크립트와 미등록 스크립트는 App Full, quality static에서만 실행되는 검사·테스트 스크립트는 static만, CI에서 실행되지 않는 로컬 스크립트와 `.github/` 메타 파일·`.gitignore`·`.vscode/`·`.env.example`은 문서 수준 검사만 실행합니다. 예외로 `scripts/ci-checks.mjs`와 그 테스트만(문서·inert 경로 동반 가능) 바뀐 PR은 브라우저 E2E만 생략하고 pilot web security를 포함한 나머지 App 검사와 DB·업그레이드 매트릭스는 전부 실행합니다. 브라우저 여정은 제품 코드를 검증할 뿐 선택 로직을 검증하지 못하고, 같은 Job의 web security 단계가 실행 경로를 확인하기 때문입니다. 다른 핵심 스크립트·워크플로·설정·제품 코드가 하나라도 섞이면 App Full로 돌아갑니다. 고위험 단어가 들어간 테스트 전용 파일(unit·component·backend tests·Edge `*.test.ts`)은 해당 스위트만 실행하고, integration 테스트와 fixture는 기존 분류를 유지합니다. 분류되지 않은 경로는 macOS Job을 포함해 전부 실행합니다.
- `main` 푸시, `v*` 태그, merge queue와 수동 dispatch에서 Full 범위로 검사합니다. App checks는 매주 월요일 17:27 UTC에도 의존성 감사와 전체 이력 자격 증명 검사를 포함한 Full 범위를 실행합니다.
- Branch Protection과 Rulesets는 선택 사항이며 마이그레이션 차단 조건이 아니다(D-13). 현재 저장소에는 설정돼 있지 않으며(2026-12-20 확인), 병합 전 `app-checks`와 `ios-app` 집계 성공 확인은 운영 절차로 수행한다.

```bash
npm run test:preflight
FAST_CHECK_SUITE=static FAST_CHECK_MANUAL=true node scripts/ci-checks.mjs run
node --test scripts/ci-checks.test.mjs
actionlint
GITHUB_EVENT_NAME=pull_request CI_BASE_SHA="$(git rev-parse origin/main)" CI_HEAD_SHA="$(git rev-parse HEAD)" node scripts/ci-checks.mjs plan

gh workflow run checks.yml --ref BRANCH
gh workflow run ios-app.yml --ref BRANCH
```

실패한 검사만 재현하려면 Actions가 출력한 `Run:` 또는 Job Summary의 재현 명령을 사용합니다. DB 통합은 `npm run test:db -- 이름`, 업그레이드는 `node scripts/test-suites.mjs upgrade 버전`, 브라우저는 `npm run test:e2e -- socialing`으로 재현합니다. 로컬 iOS는 Xcode 26과 사용 가능한 iPhone Simulator가 필요합니다. [iOS 실행 명령](../.github/workflows/ios-app.yml)

새 DB·E2E 스위트는 `scripts/test-suite-catalog.mjs`의 기존 카탈로그나 E2E 러너에 등록합니다. Full 배정은 카탈로그를 사용합니다. 특정 변경에서 항상 실행해야 한다면 `scripts/ci-checks.mjs`의 계획과 `scripts/ci-checks.test.mjs`의 시나리오를 함께 갱신합니다. DB 업그레이드 기준점 추가 시 합성 데이터의 보존과 재적용 결과를 확인합니다.

## 로컬 DB와 브라우저에서 확인

```bash
npm ci
npm exec --yes --package=playwright@1.65.2 -- playwright install chromium
npm run test:e2e
npm run test:db
npm run test:db -- test-stack-isolation
node scripts/test-suites.mjs upgrade v13.2
node scripts/test-suites.mjs upgrade v13.2.1
node scripts/test-suites.mjs upgrade v14.0
node scripts/test-suites.mjs upgrade v15.0
node scripts/test-suites.mjs upgrade v16.0
node scripts/test-suites.mjs upgrade v16.1
```

`npm run test:e2e -- --list`는 `socialing` 한 줄을 출력합니다. 한 시나리오에서 V14 세션 6개로 파트너 초대, 재매칭, 채팅, 약속 동의·예치·GPS 반환, 후속 약속, 신고와 개인 요청 수신을 검증합니다. 이어서 새 V15 세션 8개가 360px 라이트와 390px 다크 뷰포트에서 친구 가입, 활동·일정 제출, 후보 합의, 배정, 대화, 약속 예치·GPS 반환과 사진 동의·철회를 진행합니다. 격리 DB는 플래그·배치·테스트 시각을 제어하며, 화면 결과는 원장·방 상태와 대조합니다. `DONGNE_E2E_SCREENSHOTS=1`이면 `screenshots/local/socialing/`에 결과를 저장합니다. [브라우저 결과와 캡처](V15.0_WORKFLOW_AUDIT.md) · [대표 체험](SCENARIOS.md)

`npm run test:db -- --list`에서 통합 테스트 이름을 확인합니다. V15만 실행하려면 `npm run test:db -- team-onboarding v15-rounds v15-commitments`를 사용합니다. 각각 초대·자격과 1회 적립, 후보·배정·정산 경계, 약속·예치·참석·관계를 검증합니다. `socialing-team`은 팀 합의와 즉시 그룹 활성화, 약속 수정 뒤 동의 초기화, 네 명 동의 이전 예치 차단, 방문과 반환, 피드백 권한 및 추천 지연 시간을 확인합니다. `socialing`은 개인 참여와 혼합 팀, 초대 권한, 제휴 혜택을 확인합니다. 프로그램·공동 참여·공급자 검증은 `program-enrollment`, `joint-enrollment`, `supplier-direct-meetings`, `activity-connections`를 사용합니다. `release-security`와 `pilot-readiness`는 권한 격리와 운영 설정을 검사합니다. `group-commitment`와 `friend-group-conversation`은 이전에 열린 방을 사용해 현재의 원장·약속·대화 기능을 검사합니다.

클린 DB와 업그레이드에 같은 카탈로그 검사와 인증 사용자 SQL 호출을 적용합니다. `test:legacy`는 PostgREST에서도 폐기된 네 RPC 액션의 오류를 확인한 뒤 격리 DB에서 정리 도구를 실행합니다. 기본 읽기 전용 동작, 혼합 그룹과 금융 기록 보존, 합성 행과 Storage 객체의 백업·삭제·복구 및 반복 실행을 검사합니다. 각 검사에서 `PASS` 항목을 확인합니다.

`test-stack-isolation`은 현재 체크아웃 소유의 임시 디렉터리, 실행별 ID와 동적 루프백 포트, 접속한 PostgreSQL의 실행 표식과 테스트 데이터 유형이 일치하는지 확인합니다. 개발 경로, 다른 실행 ID, 다른 테스트 데이터 유형, DB 표식 불일치, 테스트 모드 해제를 각각 거부하는지 검사합니다. DB·브라우저 테스트 데이터는 이 확인을 거친 격리 스택에서만 사용합니다.

업그레이드는 버전별 기준 마이그레이션에서 시작해 현재 체크아웃까지 적용합니다. 기존 테이블의 행 수와 내용 해시를 비교하고 두 번째 마이그레이션 적용 건수가 0인지 확인합니다. V16.0과 V16.1에서는 기존 일상 공유의 텍스트와 사진 상태, 모먼트와 반응, 그룹 알림 기록도 대조합니다. V13.2에서는 이전 대기 행이 `IDLE`로 바뀌는지도 확인합니다. 버전을 생략하면 전체 시작점을 검사합니다. 이전 로컬 데이터의 정리와 복구는 [V13.2.1 로컬 데이터 정리](V13.2.1_REPORT.md#로컬-데이터-정리)를 참고합니다.

## 성능

`npm run test:benchmark -- v15-rounds`는 격리 DB에서 고정 입력으로 후보 개설, 제출 정산, 후보 수와 성사 결과를 반복 측정합니다. 기본 입력은 10·30·100·300·1,000명이며, `npm run test:benchmark -- v15-rounds 10 30`으로 크기를 줄일 수 있습니다. 결과는 로컬 합성 입력과 테스트 호스트 조건에서 해석합니다. [V15.0 측정 결과](V15.0_MATCHING_PERFORMANCE.md)

`npm run test:benchmark -- socialing`은 격리 DB의 고정 입력에서 소셜링 배치 시간, 매칭 수, 점수와 안전·일정 위반을 출력합니다. 크기를 줄여 검증하려면 `npm run test:benchmark -- socialing 10 30`을 실행합니다. 약속 추천 지연은 `npm run test:db -- socialing-team`의 `V14 appointment recommendation`에서 봅니다. [V14.0 측정 결과](V14.0_REPORT.md)

`DONGNE_V16_MEDIA_BENCHMARK=1 npm run test:db -- v16-moments`는 480×360, 960×720, 1,100×825 합성 JPEG를 각각 다섯 번 게시합니다. 인코딩·게시·게시 상태 재확인·비공개 다운로드별 시간과 파일 크기를 출력합니다.

## V16 검증

- npm run test:db -- v15-rounds friend-groups v16-moments v16-notifications release-security로 라운드, 약속, 사진, 선택 알림, 권한을 검사한다.
- npm run test:e2e -- socialing으로 360px 라이트 및 390px 다크 Chromium의 전체 흐름을 실행한다. DONGNE_E2E_SCREENSHOTS=1과 DONGNE_E2E_SCREENSHOT_DIR을 지정하면 캡처를 저장한다.
- `node scripts/simulate-v16-credit.mjs`로 크레딧 모델을 실행한다.

## V17 회귀 확인

- 비로그인 시작 화면이 `/socialing-welcome`으로 이동하는지 확인한다.
- 하단 탭이 홈·채팅·프로필만 표시되고 `/activities`는 보조 경로로 유지되는지 확인한다.
- 채팅 탭의 기본 화면이 대화 목록이고 요청과 공지가 추가 섹션으로 분리되는지 확인한다.
- 프로필에서 가입 친구와 실제 관계, 만남 기록, 공개 활동 신청 내역, 크레딧 원장을 구분해 표시하는지 확인한다.
