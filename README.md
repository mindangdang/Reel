# Reel

> 전환 고지 (2026-12-20): SwiftUI가 유일한 정식 모바일 클라이언트이며, Expo/React Native 앱은 전환 완료까지 동결된 참조 구현입니다. 웹앱은 사용자 유입·소개·가입·설치 전 체험·접근성 표면으로 유지합니다. 제품 요구사항은 [docs/migration/01_PRODUCT_SPEC.md](docs/migration/01_PRODUCT_SPEC.md), 기술 아키텍처는 [docs/migration/03_TARGET_ARCHITECTURE.md](docs/migration/03_TARGET_ARCHITECTURE.md), 마이그레이션 계획은 [docs/migration/05_MIGRATION_PLAN.md](docs/migration/05_MIGRATION_PLAN.md)가 정본입니다. Reel의 UI/UX 디자인 정본은 `ios/` 경로 내부의 SwiftUI 디자인 체계로 단일화한다. 그 외 기존 디자인 지침은 폐기되었으며 신규 구현의 참조 기준으로 사용하지 않는다. 아래 체험·실행 안내는 현재 참조 구현(Expo 웹) 기준입니다.

**팀 소셜링** · Team Formation(친구 초대·팀원 선택·2인 팀 구성)과 Team Matching(팀 간 후보·개별 투표·상호 선택)은 순차·독립 도메인이며, 한 사용자는 최대 4개 팀에 동시에 참여할 수 있습니다. 친구와 연결해 2인 팀을 만들고, 팀 단위 일정·활동·지역 조건을 등록합니다. 라운드가 열리면 상대 팀을 여러 팀 골라 제출할 수 있습니다. 양쪽 두 명이 모두 고른 후보를 기준으로 방을 배정합니다.

**내 그룹** · 배정과 함께 공통 날짜가 확정됩니다. 채팅에서 미디어와 미션을 선택적으로 공유하고, 기한 안에 시간·장소·비용에 모두 동의한 뒤 각자 크레딧을 예치합니다. 현장에서 GPS로 체크인한 뒤 반환 내역을 확인하고, 원하면 추억을 공유할 수 있습니다.

**활동** · (현행 참조 구현의 보조면이며 유지 여부는 OD-06 미결정) 그룹 대기 중에도 무료·1만 원 이하·구·동·시간으로 공개 활동을 찾고 개별 신청할 수 있습니다. 새로 만난 참가자에게는 공동 참석이 확인된 뒤 개인 요청을 보낼 수 있습니다.

**채팅과 프로필** · 진행 중인 그룹과 개인 대화를 확인하고, 관계·만남 기록·크레딧 원장을 한 곳의 프로필에서 관리합니다.

## 바로 체험하기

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

(AS-IS 체험 안내) V15는 로컬 체험 스택에서 활성화됩니다. 호스팅 환경에서 새 V15 팀 가입과 검색을 열려면 운영자가 전환 플래그를 켜야 합니다. 진행 중인 V14 기록은 당시 약속 조건과 함께 조회됩니다. [V15 개발 보고서](docs/V15.0_REPORT.md)

## 준비

- Node.js 24 이상, npm, Git
- macOS Apple Silicon 또는 지원되는 Linux에서 실행하는 Supabase CLI 3.5.0. 루트 명령이 CLI와 로컬 런타임을 준비합니다.
- AI를 쓰려면 `uv`, Python 3.12 이상, `llama-server`가 필요합니다. 이 프로젝트는 llama.cpp 빌드 `b1b770d90`으로 검증했습니다.
- 기존 모델을 `backend/models/gemma/gemma-4-12B-it-qat-UD-Q4_K_XL.gguf`에 둡니다. 다른 파일을 사용하면 `backend/.env`의 `LLM_MODEL_PATH`를 바꿉니다. 상대 경로의 기준은 `backend/`입니다.
- DB 통합 테스트를 실행할 때 PostgreSQL 클라이언트 `psql`이 필요합니다.

## 설치와 실행

프로젝트 루트에서 실행합니다.

```bash
npm run setup
npm run dev
```

**웹 주소는 http://localhost:8081**입니다. 공개 목록에서 시작하며 체험에 신청할 때 로그인합니다. `Ctrl+C`를 누르면 이번 `dev`가 시작한 서비스가 종료됩니다. 이전에 시작한 서비스는 계속 실행됩니다.

`npm run dev`는 로컬 Supabase의 적용 이력을 확인하고 대기 중인 마이그레이션을 자동으로 적용합니다. 적용 건수는 터미널에 표시됩니다. SQL 오류나 적용 순서 충돌이 있으면 개발 서버 시작을 중단합니다.

| 따로 실행할 때 | 명령 |
| --- | --- |
| Supabase 시작·상태·종료 | `npm run db:start` · `npm run db:status` · `npm run db:stop` |
| Gemma 시작·상태·종료 | `npm run ai:start` · `npm run ai:status` · `npm run ai:stop` |
| FastAPI | Supabase 실행 후 `npm run backend` |
| Expo 웹만 실행 | `npm run setup:local` 후 `npm run web` |
| AI 없이 앱만 처음 실행 | `npm ci`, `npm run db:start`, `npm run setup:local`, `npm run web` |
| 네이티브 미리보기 (Expo 참조 구현 한정) | `npm run ios` 또는 `npm run android`. Android 에뮬레이터는 Expo 설정의 Supabase 호스트를 `10.0.2.2`로 지정합니다. SwiftUI 앱은 [ios/README.md](ios/README.md)를 참고합니다. |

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

- [마이그레이션 정본](docs/migration/01_PRODUCT_SPEC.md) · [SwiftUI 앱](ios/README.md) · [V17.3 보고서](docs/V17.3_REPORT.md) · [V17.2 인수 보고서](docs/V17.2_ACCEPTANCE_REPORT.md)
- [직접 체험](docs/SCENARIOS.md) · V15 팀 수락·2:2 매칭, V16 사진 Moment, 무료 채팅, GPS 반환과 다음 만남
- [V14.0 개발 보고서](docs/V14.0_REPORT.md) · [360px·390px 화면과 동선](docs/V14.0_WORKFLOW_AUDIT.md) · [파일럿 지표](docs/V14.0_PILOT_METRICS.md)
- [검사 명령과 통과 기준](docs/TESTING.md) · [프로젝트 개발 기준](docs/DEVELOPMENT.md) · [문서 안내](docs/README.md)
- [웹·DB 배포](docs/DEPLOYMENT_RUNBOOK.md) · [공급자 설정](docs/PROVIDER_SETUP.md) · [파일럿 운영](docs/PILOT_RUNBOOK.md)
- [이전 버전과 업그레이드](docs/RELEASES.md)

## V16 사진 모먼트와 재탐색

팀 소셜링을 시작하면 그룹 대화에서 선택 사진 미션, 사진 모먼트, 답장과 반응을 사용할 수 있습니다. 격리 데모는 npm run demo로 열고, npm run demo:time -- round로 합성 상대 팀의 라운드를 진행합니다. 그룹 사진은 동의를 받은 뒤 공유합니다.

[V16 제품 사양](docs/V16.0_PRODUCT_SPEC.md) · [개발 보고서](docs/V16.0_REPORT.md) · [검증 명령](docs/TESTING.md)

V16.1은 신규 기능 없이 기술 부채를 정리한 엔지니어링 릴리스다. [V16.1 보고서](docs/V16.1_REPORT.md)
