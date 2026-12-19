# Reel

**팀 소셜링** · 친구와 연결한 뒤 각자 일정, 희망 활동, 예산을 등록합니다. 라운드가 열리면 상대 팀을 여러 팀 골라 제출할 수 있습니다. 양쪽 두 명이 모두 고른 후보를 기준으로 방을 배정합니다.

**내 그룹** · 배정과 함께 공통 날짜가 확정됩니다. 채팅에서 미디어와 미션을 선택적으로 공유하고, 기한 안에 시간·장소·비용에 모두 동의한 뒤 각자 크레딧을 예치합니다. 현장에서 GPS로 체크인한 뒤 반환 내역을 확인하고, 원하면 추억을 공유할 수 있습니다.

**활동** · 그룹 대기 중에도 무료·1만 원 이하·구·동·시간으로 공개 활동을 찾고 개별 신청할 수 있습니다. 새로 만난 참가자에게는 공동 참석이 확인된 뒤 개인 요청을 보낼 수 있습니다.

**채팅과 프로필** · 진행 중인 그룹과 개인 대화를 확인하고, 관계·만남 기록·크레딧 원장을 한 곳의 프로필에서 관리합니다.

## SwiftUI iOS 개발

macOS Apple Silicon, Xcode 26, Node.js 24 이상, Git, PostgreSQL 클라이언트가 필요합니다. iOS 대상은 17 이상입니다.

```bash
npm ci
npm run test:preflight
npm run db:start
npm run ios
```

Xcode에서 Reel 스킴과 iOS 시뮬레이터를 선택합니다. 실제 백엔드 모드는 Supabase의 URL과 publishable key를 Build Settings 또는 Debug 실행 환경의 `REEL_SUPABASE_URL`, `REEL_SUPABASE_PUBLISHABLE_KEY`로 받습니다. 서비스 역할 키는 앱에 넣지 않습니다. 기본 Debug와 Release는 실제 서비스로 시작합니다. 시연은 Debug의 명시적인 `-reel-demo` 인자 또는 Demo 구성을 사용합니다.

승인된 HTTPS 주소에서 `REEL_PASS_BRIDGE_URL`과 `REEL_INVITATION_ORIGIN`을 설정합니다. 공개 활동 공유에는 승인된 웹 출처를 `REEL_EXPERIENCE_WEB_ORIGIN`에 설정합니다. OAuth 콜백으로 `reel://auth-callback`을 등록합니다. PASS 채널, 실제 APNs와 서명, 앱 링크 및 약관 공개는 별도 승인과 설정이 필요합니다. 설정이 없는 기능은 해당 작업을 진행하지 않습니다.

```bash
xcodebuild -project ios/Reel.xcodeproj -scheme Reel -configuration Debug -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
npm run test:db -- native-product-journey v174-native v174-messaging v174-push release-security friend-groups group-program-recall
```

macOS의 격리 Supabase 네이티브 UI 검사는 시뮬레이터 UUID `SIMULATOR`와 테스트 출력 경로 `DERIVED`, `REEL_NATIVE_RESULT`를 지정한 뒤 `npm run test:native:integration`으로 실행합니다. 이 검사는 격리 스택에서 합성 계정 네 명으로 새 그룹을 만들고, 기본 사용자의 SwiftUI 검사는 초대와 매칭 조건 제출, 후보 선택과 그룹 대화, 예약 후 관계와 공개 철회의 세 단계로 실행합니다. 다른 참가자의 독립 Auth 세션으로 서버 상태를 확인합니다. [네이티브 계약](docs/NATIVE_API_CONTRACT.md) · [기능 이전 상태](docs/V17.4_NATIVE_FEATURE_PARITY.md) · [출시 확인 기준](docs/V17.4_FINAL_RELEASE_ACCEPTANCE.md)

## 레거시 웹 체험과 회귀 검사

Node.js와 npm, PostgreSQL 클라이언트 `psql`이 설치된 프로젝트 루트에서 실행합니다.

```bash
npm ci
npm run demo
```

[체험 앱 열기](http://localhost:8185) · **로그인 또는 가입**에서 역할마다 새 테스트 계정을 만듭니다. 계정을 동시에 쓰려면 브라우저 프로필을 나누세요.

| 할 일 | 명령 |
| --- | --- |
| 팀 후보를 열고 가상 상대의 응답 받기 | 내 팀 두 명의 조건 제출 후 `npm run demo:time -- round` |
| 스택과 초기 데이터 수 확인 | `npm run demo:status` |
| 기다리지 않고 참석 화면 열기 | `npm run demo:time -- taekwondo-start` 후 새로고침 |
| 친구 그룹 GPS 체험 시각으로 이동 | 약속 확정 후 `npm run demo:time -- friend-start` |
| 웹 종료 및 체험 기록 보존 | 터미널에서 `Ctrl+C` |
| 체험 DB 다시 준비 | 웹 종료 후 `npm run demo:reset` |
| 로컬 Gemma까지 실행 | `npm run demo -- --ai` |

체험 DB는 기본 개발 DB와 포트 및 저장 위치가 분리되어 있습니다. 재실행해도 신청·참석 기록이 이어집니다. 초기화하면 체험 중 생성한 데이터가 지워집니다. 체험 계정·장소·크레딧과 시계는 합성 데이터로 운영됩니다. [직접 체험 순서와 결과](docs/SCENARIOS.md)

V15는 로컬 체험 스택에서 활성화됩니다. 호스팅 환경에서 새 V15 팀 가입과 검색을 열려면 운영자가 전환 플래그를 켜야 합니다. 진행 중인 V14 기록은 당시 약속 조건과 함께 조회됩니다. [V15 개발 보고서](docs/V15.0_REPORT.md)

## 준비

- Node.js 24 이상, npm, Git
- macOS Apple Silicon 또는 지원되는 Linux에서 실행하는 Supabase CLI 3.5.0. 루트 명령이 CLI와 로컬 런타임을 준비합니다.
- AI를 쓰려면 `uv`, Python 3.12 이상, `llama-server`가 필요합니다. 이 프로젝트는 llama.cpp 빌드 `b1b770d90`으로 검증했습니다.
- 기존 모델을 `backend/models/gemma/gemma-4-12B-it-qat-UD-Q4_K_XL.gguf`에 둡니다. 다른 파일을 사용하면 `backend/.env`의 `LLM_MODEL_PATH`를 바꿉니다. 상대 경로의 기준은 `backend/`입니다.
- DB 통합 테스트를 실행할 때 PostgreSQL 클라이언트 `psql`이 필요합니다.

## 레퍼런스 웹과 운영 도구

프로젝트 루트에서 실행합니다.

```bash
npm run setup
npm run dev
```

**웹 주소는 http://localhost:8081**입니다. 공개 목록에서 시작하며 체험에 신청할 때 로그인합니다. AI는 **모든 활동 보기 → Reel AI**에서 사용합니다. `Ctrl+C`를 누르면 이번 `dev`가 시작한 서비스가 종료됩니다. 이전에 시작한 서비스는 계속 실행됩니다.

`npm run dev`는 로컬 Supabase의 적용 이력을 확인하고 대기 중인 마이그레이션을 자동으로 적용합니다. 적용 건수는 터미널에 표시됩니다. SQL 오류나 적용 순서 충돌이 있으면 개발 서버 시작을 중단합니다.

| 따로 실행할 때 | 명령 |
| --- | --- |
| Supabase 시작·상태·종료 | `npm run db:start` · `npm run db:status` · `npm run db:stop` |
| Gemma 시작·상태·종료 | `npm run ai:start` · `npm run ai:status` · `npm run ai:stop` |
| FastAPI | Supabase 실행 후 `npm run backend` |
| Expo 웹만 실행 | `npm run setup:local` 후 `npm run web` |
| AI 없이 앱만 처음 실행 | `npm ci`, `npm run db:start`, `npm run setup:local`, `npm run web` |
| 레퍼런스 모바일 | `npm run ios:reference` 또는 `npm run android`. Android 에뮬레이터는 Expo 설정의 Supabase 호스트를 `10.0.2.2`로 지정합니다. |

표준 개발 DB는 마이그레이션으로 준비합니다. 합성 계정과 체험 프로그램을 초기화하는 공식 진입점은 `npm run demo`입니다. 자동 검사는 [별도 테스트 DB](docs/TESTING.md#로컬-db와-브라우저에서-확인)에서 실행합니다. `npm run setup:local`은 기존 프론트엔드 설정 파일을 보존합니다.

### 주소와 설정

| 서비스 | 기본 주소 | 바꿀 때 |
| --- | --- | --- |
| Expo 웹 | `http://localhost:8081` | `DONGNE_WEB_PORT` |
| FastAPI | `http://127.0.0.1:8000` | `BACKEND_PORT` |
| llama.cpp | `http://127.0.0.1:8080/v1` | `LLM_BASE_URL` |
| Supabase API | `http://127.0.0.1:54321` | [별도 로컬 스택](docs/TESTING.md#로컬-db와-브라우저에서-확인) |

[루트 실행 설정 예시](.env.example) · [Expo 환경 변수 예시](frontend/.env.example) · [FastAPI와 모델 환경 변수 예시](backend/.env.example)

## 체험과 테스트

- [직접 체험](docs/SCENARIOS.md) · V15 팀 수락·2:2 매칭, V16 사진 Moment, 무료 채팅, GPS 반환과 다음 만남
- [V14.0 개발 보고서](docs/V14.0_REPORT.md) · [360px·390px 화면과 동선](docs/V14.0_WORKFLOW_AUDIT.md) · [파일럿 지표](docs/V14.0_PILOT_METRICS.md)
- [검사 명령과 통과 기준](docs/TESTING.md) · [프로젝트 개발 기준](docs/DEVELOPMENT.md) · [문서 안내](docs/README.md)
- [웹·DB 배포](docs/DEPLOYMENT_RUNBOOK.md) · [공급자 설정](docs/PROVIDER_SETUP.md) · [파일럿 운영](docs/PILOT_RUNBOOK.md)
- [이전 버전과 업그레이드](docs/RELEASES.md)

## V16 사진 모먼트와 재탐색

팀 소셜링을 시작하면 그룹 대화에서 선택 사진 미션, 사진 모먼트, 답장과 반응을 사용할 수 있습니다. 격리 데모는 npm run demo로 열고, npm run demo:time -- round로 합성 상대 팀의 라운드를 진행합니다. 그룹 사진은 동의를 받은 뒤 공유합니다.

[V16 제품 사양](docs/V16.0_PRODUCT_SPEC.md) · [개발 보고서](docs/V16.0_REPORT.md) · [검증 명령](docs/TESTING.md)

V16.1은 신규 기능 없이 기술 부채를 정리한 엔지니어링 릴리스다. [V16.1 보고서](docs/V16.1_REPORT.md)
