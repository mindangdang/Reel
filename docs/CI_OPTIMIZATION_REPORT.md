# Reel CI 선택 실행과 성능

## 2026-12-19 CI 안정화 감사

기준선은 PR #34 병합 커밋 `04d82c0565c56ef23fb2061ee2e8a9cf95372ba6`입니다. 우선순위는 검증 정확성, 회귀 방지, 안정성, 실행 비용, 간결성 순으로 적용했습니다.

| 우선순위 | 문제 | 원인·근거 | 수정 |
| --- | --- | --- | --- |
| P0 | 최신 main iOS 컴파일 실패 | PR #34가 `shot()` 헬퍼를 제거한 뒤, 오래된 base에서 개발된 PR #32의 팀 흐름 UI 테스트가 같은 헬퍼를 호출하는 상태로 병합됨 | `XCTAttachment` 기반 `shot()` 복원. assertion과 시나리오 유지 |
| P0 | 오래된 테스트 병합이 병합될 수 있음 | PR #34 검사 중 PR #32가 main에 병합됐지만, 검사한 테스트 병합과 실제 병합 트리가 달라짐 | 집계 Job이 종료 시 PR base SHA를 다시 확인해 이동했으면 실패. strict base 또는 merge queue는 여전히 관리자 설정 필요 |
| P0 | planner 출력 누락 시 false green 가능 | 집계 기대값을 같은 출력의 YAML 식으로 만들어, 출력이 비면 실행 불필요와 생략이 일치함 | 전체 출력 계약을 검증하고 기대 Job을 코드에서 도출. 누락·형식 오류·불일치는 실패 |
| P1 | iOS·Expo 고위험 경로 일부가 선택 실행 | iOS 분기가 고위험 규칙보다 먼저였고, Expo 토큰·로그인·관리자·모더레이션 및 `catalogApi.ts` 같은 계약 파일이 누락됨 | 인증·결제·개인정보·동의·토큰·관리자·공통 계약은 클라이언트와 무관하게 Full |
| P1 | 일반 SwiftUI 변경에서 Release 검사 생략 | Release 전용 컴파일 오류와 데모 코드 유입을 main Full까지 발견하지 못함 | 제품·프로젝트·권한 변경은 Release 데모 배제 검사 포함. 단위·UI 테스트만 바꾸면 제외 |
| P1 | 팀 UI 테스트 대기 race | 보이지 않는 제목·버튼도 존재로 판정되고, `-teamstage` 진입에서는 `-fast`가 적용되지 않음 | 누를 수 있을 때까지 상태 기반 대기, 숨은 글자·버튼의 접근성 노출 차단, 팀 진입에도 `-fast` 적용 |
| P1 | 재현성·계약 drift | iOS 계획 Job은 planner 테스트를 실행하지 않았고, 시뮬레이터 기종은 목록 순서에 의존했으며, 집계 Node가 고정되지 않음 | 두 계획 Job에서 planner 테스트 실행, 표준 크기 iPhone 우선 선택과 로그, Node 24 고정 |
| P2 | 중복·문서 불일치 | Fast checks 중복 dispatch가 병행 실행되고, Release Runner와 최종 확인 Job 설명이 실제와 다름 | 같은 Fast 입력은 이전 실행 취소, 문서와 `AGENTS.md`를 집계 이름 기준으로 수정 |

### 선택 매트릭스

아래는 `scripts/ci-checks.test.mjs`의 exact-set planner 테스트로 고정합니다. 실제 GitHub Actions 실행 여부는 PR 검사 기록으로 별도 확인합니다.

| 변경 유형 | 선택 범위 |
| --- | --- |
| 문서만 | 제품 Job 없음. Quality의 문서·구조·자격 증명 검사와 집계만 실행 |
| 일반 SwiftUI 제품 | iOS Debug·unit·UI·Release 데모 배제 |
| iOS 단위 테스트만 | iOS Debug·unit |
| iOS UI 테스트만 | iOS Debug·unit·UI |
| Expo 화면·컴포넌트 | static, iOS·Android export, Browser E2E, pilot 웹 production export·보안 |
| 일반 Python | AI Gateway |
| 허용 문법의 새 Supabase 마이그레이션 | static, legacy, Browser E2E, DB 통합 전체, 최신 업그레이드 기준점 |
| 일반 Edge Function | static, 전체 Edge 진입점 Deno 검사, 관련 DB 스위트 |
| 인증·결제·개인정보·동의·토큰·관리자 | Full |
| 공통 API 계약 | Full |
| CI 설정·planner | Full |
| 여러 영역 | 필요한 검사 합집합. 하나라도 Full 조건이면 Full |
| 미분류 경로, 빈 diff, diff 조회 실패 | Full |
| rename | 이전·새 경로 모두 분류 |
| push·태그·merge_group·dispatch·schedule | Full |

Expo 일반 변경에서 Quality의 별도 웹 export는 실행하지 않습니다. 대신 `web_security`가 production 웹 export를 수행하고 Browser E2E가 실제 화면을 검사합니다. Full에서는 세 플랫폼 export를 모두 실행합니다.

### 비용 판단

- 적용: Fast checks 동일 입력 중복 취소, 하위 문서 경로의 문서 전용 분류, 팀 UI 테스트 `-fast` 적용, 기존 npm 캐시·Playwright 단일 설치·iOS `build-for-testing` 재사용·Simulator 부팅 겹침 유지.
- 비용 증가를 감수: planner 테스트를 iOS 계획 Job에서도 실행, 집계 Node 고정, 일반 SwiftUI Release 검사, 고위험 경로 Full 확대. 모두 false green과 회귀 누락을 막기 위한 범위입니다.
- 제안만 유지: uv·Playwright·Deno·gitleaks 캐시, iOS Release 병렬 Job, Browser E2E 분할, 집계 sparse checkout. 동일 조건 전후 측정과 캐시 적중률, Runner-minutes 변화가 확인되지 않아 적용하지 않았습니다.
- 적용하지 않음: iOS DerivedData 캐시와 DB 스택 재사용은 오염·격리 위험이 있고, UI 재시도는 flaky 원인을 숨기므로 사용하지 않습니다.
- PR #34 Full CI가 이전 Full보다 빨라졌다는 동일 조건 표본은 없습니다. 단일 실행 시간으로 절감률을 계산하지 않습니다.

Branch Protection/Rulesets의 실제 필수 검사, strict base, merge queue, CODEOWNERS 필수 리뷰 적용 여부는 현재 접근으로 확인 불가입니다. `.github/CODEOWNERS`는 추가했지만 보호 설정 자체는 변경하지 않았습니다.

## PR #34 재검증

### 병합 검사와 변경 범위

| 확인 범위 | 기존 #34 | 개선 후 |
| --- | --- | --- |
| PR 검사 대상 | PR head | GitHub 테스트 병합 SHA. 두 부모와 checkout을 확인하고 이벤트 base가 이미 앞서면 Full |
| 결과 집계 | 선언한 검사 결과 비교 | 직접 의존 Job 전체와 계획이 정확히 일치해야 통과. 실패·취소·누락·계획 밖 실행과 생략 거부 |
| Python·Swift 단독 | 공통 구조 검사 및 프론트엔드 Fast static | 공통 구조·레거시 정적·자격 증명 검사에 각 언어의 검사만 추가 |
| iOS | 정해진 가입·앱 진입 경로 | 앱 Swift·UI 자산·번역은 UI smoke. 앱 진입·인증·온보딩·상태·공유 서비스·탐색·프로젝트 설정은 Release도 확인. 단위 테스트만 변경하면 Debug·unit |
| 새 SQL | 경로와 위험 신호 패턴 | 평범한 비고유 인덱스 또는 제한된 비공개 스키마의 nullable 기본 타입 열 추가만 선택 검사. 주석 등 허용 문법 밖의 변경은 Full |
| SQL 변경 이력과 계약 | 일부 위험 신호 검사 | 기존 SQL 수정·삭제, 권한, RLS, 함수·RPC·트리거, 데이터 변환, 제약조건·삭제는 Full |
| 공통 계약 | 대표 API 계약 | 피처 API, AI 소비자, 공유 사진 인코딩, Python 핵심 진입점, Swift 네트워크 계약 및 미분류 경로를 Full로 확대 |

선택 SQL은 Fresh DB 통합 21개, 카탈로그의 최신 보존 시작점 `v17.0`, 레거시 복구 및 Browser E2E를 실행합니다. DB에 배포된 운영 버전은 확인 불가입니다. 배포 기록을 확인할 수 있는 관리자가 실제 시작점을 카탈로그와 대조해야 합니다.

### 비교 실행과 측정 범위

이미 시작한 격리 비교 실행의 GitHub 표시 경과 시간입니다. 입력별 한 번씩 측정했으며 대기와 다운로드 편차를 포함합니다. 모든 비교용 Draft PR을 닫고 임시 브랜치를 삭제했습니다. 비교 실행과 최종 회귀 검사의 링크는 아래와 [PR #34 검사](https://github.com/mindangdang/Reel/pull/34/checks)에 남습니다.

| 시나리오 | App checks 전 → 후 | iOS app 전 → 후 | 선택 검증 |
| --- | --- | --- | --- |
| 문서 | [1분 9초](https://github.com/mindangdang/Reel/actions/runs/50488287119) → [1분 7초](https://github.com/mindangdang/Reel/actions/runs/50488812538) | [17초](https://github.com/mindangdang/Reel/actions/runs/50488287124) → [16초](https://github.com/mindangdang/Reel/actions/runs/50488812618) | 구조·자격 증명·집계 성공. 제품 Job과 macOS 생략 |
| 일반 Python | [1분 49초](https://github.com/mindangdang/Reel/actions/runs/50488689405) → [1분 8초](https://github.com/mindangdang/Reel/actions/runs/50488807904) | [22초](https://github.com/mindangdang/Reel/actions/runs/50488689337) → [25초](https://github.com/mindangdang/Reel/actions/runs/50488807864) | AI Gateway와 집계 성공. DB·브라우저·macOS 생략 |
| 프론트엔드 UI | [7분 15초](https://github.com/mindangdang/Reel/actions/runs/50488283631) → [실행 기록](https://github.com/mindangdang/Reel/actions/runs/50488810474) | [32초](https://github.com/mindangdang/Reel/actions/runs/50488283609) → [14초](https://github.com/mindangdang/Reel/actions/runs/50488810419) | Quality와 Browser E2E 선택. DB 행렬과 macOS 생략 |
| 일반 Swift | [1분 39초](https://github.com/mindangdang/Reel/actions/runs/50488282640) → [1분 3초](https://github.com/mindangdang/Reel/actions/runs/50488814041) | [7분 47초](https://github.com/mindangdang/Reel/actions/runs/50488282590) → [실행 기록](https://github.com/mindangdang/Reel/actions/runs/50488813976) | App 집계 성공. macOS Debug·unit 선택, DB·브라우저 생략 |
| 일반 SQL | [실행 기록](https://github.com/mindangdang/Reel/actions/runs/50488694149) → [E2E 실패 실행](https://github.com/mindangdang/Reel/actions/runs/50488816746) | [25초](https://github.com/mindangdang/Reel/actions/runs/50488694074) → [30초](https://github.com/mindangdang/Reel/actions/runs/50488816747) | 통합 3샤드·업그레이드 1샤드 통과. Browser E2E에서 재발급 직후 이전 링크를 읽는 경합 발견 |

고의 실패 실행에서 `ai-gateway` 실패가 `app-checks` 실패로 이어졌고 정상 범위 밖의 iOS 빌드는 생략됐습니다. 취소·비정상 생략·누락은 집계 회귀 테스트로 검증했습니다. 고위험·복합 변경·미분류 분기와 테스트 병합 SHA 불일치도 자동화로 검증했습니다. [고의 실패 App 실행](https://github.com/mindangdang/Reel/actions/runs/50488818113) · [같은 커밋의 iOS 실행](https://github.com/mindangdang/Reel/actions/runs/50488818092)

### Critical path와 유지한 검사

- 기존 #34 Full App은 8분 34초였고 첫 로그부터 마지막 로그까지 473초, 합산 Runner 로그 구간은 약 1,697초였습니다. E2E가 438초, Quality 181초, DB 통합 261·180·219초, 업그레이드 140·157초였습니다. 알림 확장은 macOS 76초를 사용했습니다. DB는 독립 스택·스위트별 reset·합성 fixture·기존 업그레이드 18개를 유지했습니다. 이전 샤딩 로그에 있는 reset·fixture 비용은 재사용에서 생길 격리 위험과 함께 평가했습니다. [기존 #34 App Full](https://github.com/mindangdang/Reel/actions/runs/50485899625)
- 기존 #34 Full iOS는 13분 51초였고 macOS 로그 구간 621초 중 Debug 36초, Release 63초, 테스트 명령 498초였습니다. 최초 XCTest 시작까지 약 202초, UI 두 테스트 본문 174초, 종료 후 정리 약 103초였습니다. Runner 대기와 Simulator 대기는 동일 지표로 합산하지 않습니다. 새 워크플로는 빌드와 Simulator 부팅을 겹치고 부팅 대기 단계를 따로 기록합니다. 기존 Xcode·시뮬레이터·Release 데모 배제와 Debug 산출물 재사용, XCTest 구성은 유지합니다. [기존 #34 iOS Full](https://github.com/mindangdang/Reel/actions/runs/50485899630)
- 개선 SQL 표본에서 Browser DB 준비 25.05초, Expo 서버 시작 2.04초, 첫 번들·탐색 13.64초, V14 135.72초를 기록했습니다. 성공 시 스크린샷 파일 생성을 생략하고 실패 시 세션 화면을 저장합니다. 레이아웃 assertion과 선택적 전체 캡처는 유지했습니다. V15 초대 링크 재발급은 새 링크가 나타날 때까지 기다린 뒤 링크 변경, 기존 링크 무효, 새 링크 유효를 그대로 검사합니다. V14와 V15는 각 흐름 안에서 계정·대화·약속의 연속성이 필요해 시나리오 분할이나 로그인 생략을 적용하지 않았습니다.
- 세 집계 Job은 Node 24를 고정하고 planner 출력 계약과 Job 결과를 대조합니다. npm 다운로드 캐시는 테스트 결과를 저장하지 않으며 종속 패키지를 설치하지 않는 Fast 업그레이드의 캐시 복원을 생략합니다. 신규 캐시, DB 스택 재사용, 샤드 재배정의 전후 효과와 유형별 캐시 적중률은 확인 불가입니다. 단일 표본으로 중앙값이나 절감률을 산출하지 않았습니다.

### 병합 조건

공개 API는 제한으로 403을 반환했고 브라우저의 저장소 보호 설정에도 읽기 접근을 확보하지 못했습니다. 저장소 관리자는 `app-checks`·`ios-app` 필수 등록과 출처, 이름 충돌과 기존 개별 검사, bypass, strict base 갱신 또는 merge queue, CI 변경의 필수 리뷰를 확인해야 합니다. 병합 SHA를 검사해도 검사 후의 base 이동이나 PR에서 CI 자체를 수정하는 상황에는 이 정책이 필요합니다. [GitHub 필수 상태 검사](https://docs.github.com/en/pull-requests/how-tos/merge-and-close-pull-requests/troubleshooting-required-status-checks)

## 12월 19일 변경 전 실측

GitHub Actions의 최신 목록 22건씩에서 완료된 성공·실패를 사용했습니다. 취소·진행 중인 건은 제외했습니다. 경과 시간은 workflow 생성에서 완료까지이며 Runner 시간은 Job 시작부터 완료까지의 합입니다. [App checks 실행 목록](https://github.com/mindangdang/find_friend/actions/workflows/checks.yml) · [iOS app 실행 목록](https://github.com/mindangdang/find_friend/actions/workflows/ios-app.yml)

| Workflow | 표본 | 경과 중앙값 / 최대 | 최신 성공 main |
| --- | ---: | ---: | ---: |
| App checks | 15 | 7분 2초 / 9분 11초 | 6분 30초 |
| iOS app | 12 | 약 17분 6초 / 23분 19초 | 9분 42초 |

App checks의 합산 Runner 중앙값은 30분 13초, macOS 중앙값은 1분 18초였습니다. 최신 main은 Runner 28분 16초를 썼고, 알림 확장이 그중 macOS 79초를 사용했습니다. E2E가 388초로 마지막에 끝났습니다. DB 통합 샤드는 172·207·258초, 업그레이드는 164·165초였습니다. 각 DB 통합 샤드의 패키지 설치는 19~28초였고, 개별 스위트는 스택 신원 검사와 독립 reset을 거칩니다. [App checks 작업 기록](https://github.com/mindangdang/find_friend/actions/runs/50483128065)

같은 실행에서 Quality 238초 중 설치 26초, lint·typecheck·ratchet 28초, 레거시 43초, Expo export 72초, Playwright 설치와 pilot 웹 보안 29초가 걸렸습니다. 별도 E2E도 패키지 25초와 Chromium 21초를 설치했습니다. 같은 시점의 iOS main에서 Debug 빌드 49초, Release 40초, unit 단계 165초, UI 단계 306초가 걸렸습니다. iOS는 Debug와 Release 빌드 뒤 unit과 UI에서 각각 `xcodebuild test`를 호출했고, 실패 시 UI를 다시 시도했습니다. [Quality 작업 기록](https://github.com/mindangdang/find_friend/actions/runs/50483128065) · [iOS 최신 성공 작업 기록](https://github.com/mindangdang/find_friend/actions/runs/50483127957)

## PR 선택 규칙

| 전체 diff에 포함된 변경 | 추가로 실행하는 검사 |
| --- | --- |
| 문서에 한정 | 구조·레거시 정적 검사 및 PR 커밋 자격 증명 검사 |
| 일반 제품 변경 | 관련 Fast CI, 공통 구조·레거시 정적 검사와 PR 커밋 자격 증명 검사 |
| Expo 이미지 | iOS·Android export 및 pilot 웹 보안 |
| Expo 화면·컴포넌트·기능 | 위 Expo 검사와 Chromium socialing E2E |
| Python 구현 | ruff, 포맷, pytest. API·스키마·설정의 파급 범위가 넓으면 Full |
| Edge Function | Deno 전체 Edge 진입점 타입 확인 및 DB 격리·pilot·release 보안. push·moments는 알림 수명주기 포함 |
| 허용 문법의 새 SQL 마이그레이션 | Fresh DB 통합 21개, 최신 등록 업그레이드 `v17.0`, 레거시 복구 및 E2E |
| 독립 Swift 앱 | 제품·프로젝트·권한 변경은 Debug·unit·UI·Release 데모 배제. 단위 테스트만 바꾸면 Debug·unit, UI 테스트만 바꾸면 Debug·unit·UI |
| Expo 알림 확장 | unsigned 확장 빌드, payload Swift 검사, 네이티브 export 및 push DB 통합 |
| 인증·금융·개인정보·동의·토큰·관리자·권한, 공유 계약, lockfile, CI, 미분류 경로 | Full. 기존 SQL 수정·삭제 또는 새 SQL이 허용 문법 밖이면 Full |

일반 SQL도 Fresh DB 권한·RLS·무결성 검사를 포함한 통합 전부를 실행합니다. 이미 적용된 SQL을 수정하거나 삭제하면 전체 업그레이드를 실행합니다. 운영 DB의 배포 버전은 확인하지 못했으므로 `v17.0`을 카탈로그에서 확인 가능한 최신 보존 기준점으로 사용합니다. Full의 업그레이드 기준점 18개와 기존 통합 3샤드·업그레이드 2샤드를 유지합니다.

Expo 앱 설정과 EAS 프로필에서 iOS·Android·웹을 확인했습니다. Full에서 세 플랫폼을 export합니다. pilot HTTPS 보안은 배포 환경과 공개 설정을 검증하는 별도 빌드입니다. 브라우저 작업에서 Playwright 설치를 한 번 공유합니다. 일반 PR의 구조 검사와 레거시 정적 검사는 DB 없이 실행하며, 레거시 초기화·복구 검사는 관련 변경과 Full에서 수행합니다. 별도 Runner에서 격리가 필요한 DB 샤드·브라우저·확장의 패키지 설치는 각각 유지합니다. 업그레이드 샤드는 워크스페이스 설치와 npm 캐시 복원을 생략합니다.

iOS는 Debug `build-for-testing` 결과물을 재사용해 선택된 unit과 UI 테스트를 한 번의 `test-without-building`으로 실행합니다. Release는 같은 macOS Job의 별도 DerivedData에서 빌드하고 Debug의 데모 서비스 존재와 Release에서의 부재를 모두 확인합니다. 온보딩 UI의 가입·PASS 실패 복구·얼굴 확인·지역 화면 도달·선택 정보 건너뛰기·가입 결과 assertion은 유지했습니다. 팀 흐름 화면 증거용 스크린샷 헬퍼는 복원했고, 미사용 키 입력 헬퍼는 제거된 상태를 유지합니다. XCTest 실패 결과는 xcresult로 보관합니다.

## 변경 후 비교 및 검증

| 범위 | 변경 전 | 변경 후 실행 계획 |
| --- | --- | --- |
| 문서·Python·Swift 무관 PR의 DB | 통합 21개 + 업그레이드 18개 | 0개 |
| 독립 Swift·알림 확장과 무관한 PR | macOS 2개 워크플로 실행 | macOS 0개 |
| 일반 새 마이그레이션 | 업그레이드 18개 | `v17.0` 1개 |
| iOS Full | Debug build, unit test, UI test 및 실패 재시도, Release build | 공용 Debug test build, Simulator test 1회, Release build |
| App Full 브라우저 준비 | Chromium 설치 2회 | Chromium 설치 1회 |

표의 변경 후 값은 초기 선택 실행 설계에서 비교한 작업 수입니다. 현재 PR 검사와 최신 실측은 위 재검증에 기록합니다. DB 통합은 스위트별 스택 reset을 유지하며 전체 브라우저 시나리오와 함께 App checks의 주요 비용입니다.

로컬에서 `actionlint`, 선택 규칙과 결과 집계 테스트 7개, Swift 문법, DB preflight probe와 `v17.0` 업그레이드를 검증했습니다. GitHub 공개 API에서 main 적용 Rules는 빈 목록이었고 Branch Protection 상세는 HTTP 401이었습니다. 보호 설정 변경 여부는 저장소 관리자 확인이 필요합니다. [실행과 실패 재현](TESTING.md#원격-선택-검사)

## 이전 샤딩 개선 기록

## 기준선

[안정 main 성공 실행](https://github.com/mindangdang/find_friend/actions/runs/49740675191)의 SHA는 `ef7cb30feeb5295f5825cc2bba214b261ffc3329`입니다. GitHub-hosted Ubuntu 24.04 x64 이미지 `20261129.29.1`에서 통합 20개와 업그레이드 기준점 17개가 실행됐습니다. 공개 저장소의 표준 Linux Runner 사양은 4 vCPU와 16 GB이며 Node는 24.22.3입니다. 양쪽 제품 코드와 앱 lockfile은 같습니다. 아래 Runner 시간은 각 작업에서 첫 로그와 마지막 로그 사이 시간을 합산한 값입니다. [표준 GitHub-hosted Runner 사양](https://docs.github.com/en/actions/reference/runners/github-hosted-runners)

| Job | 첫 로그까지 대기 | 준비 | 검사와 산출물 | 후처리 | Runner 실행 |
| --- | ---: | ---: | ---: | ---: | ---: |
| quality | 3.6초 | 29.1초 | 221.1초 | 0.4초 | 250.7초 |
| database | 3.7초 | 23.5초 | 712.6초 | 0.3초 | 736.4초 |
| e2e | 3.8초 | 59.3초 | 358.0초 | 0.4초 | 417.8초 |
| ai-gateway | 4.2초 | 15.2초 | 4.0초 | 0.3초 | 19.5초 |

전체 742초, 합산 23.74 Runner분입니다. 대기는 workflow 생성부터 첫 Runner 로그까지이며 GitHub 스케줄링과 Runner 초기 부팅을 포함합니다. 준비는 첫 검사 명령까지, 후처리는 Actions 정리 로그부터 마지막 로그까지입니다. DB가 critical path였습니다.

[PR #22 실패 실행](https://github.com/mindangdang/find_friend/actions/runs/49765387940) `c212341b6ed9ed9fd43e3edee4a663b516cbea6f`의 대기/Runner 실행은 quality 4.6/241.5초, DB 4.7/662.0초, E2E 4.4/344.2초, AI Gateway 4.5/15.9초였습니다. DB 설치·준비 34.5초 이후 통합 검사에서 실패했고 업그레이드 단계는 생략됐습니다. Quality는 웹 보안 단계에서 실패했습니다. 이 실행의 11분 9초를 성공한 전체 DB 기준선에서 제외했습니다.

### DB 및 품질 비용

- DB npm ci 16.9초, psql 확인 약 0.05초. CLI 준비·Native Runtime 설치·스택 시작·첫 마이그레이션·fixture·카탈로그는 기존 로그에서 처음 23.6초에 합쳐져 있습니다. 세부 시간은 개선 실행에서 단계별로 찍습니다.
- 통합 449.6초, 업그레이드 263.5초. 기존 reset 로그에서 대표 reset은 5.4초(첫 SQL까지 3.2초, 전체 마이그레이션 약 2.1초)였습니다. reset 명령 전후의 CLI 호출, 스택 신원 검증, fixture 재적용 및 테스트 시간은 아래 구간에 포함됩니다.
- 통합의 시작~다음 스위트 시작 초는 isolation 5.8, friend-groups 19.4, v15-rounds 18.2, v16-moments 33.3, v16-notifications 16.9, v15-commitments 15.9, team-onboarding 13.9, socialing-team 24.1, socialing 26.7, pilot-readiness 12.7, release-security 12.1, group-commitment 53.3, friend-group-conversation 21.2, social-groups 35.4, meeting-proposals 17.9, program-enrollment 17.1, supplier-direct-meetings 19.6, joint-enrollment 15.8, activity-connections 20.1, community-quality 26.8입니다. 마지막 구간은 종료도 포함합니다.
- 업그레이드 명령 시작 또는 이전 PASS에서 다음 PASS까지는 v10 13.3, v11 15.4, v11.1 15.6, v11.2 15.3, v11.3 15.1, v12 15.6, v12.1 15.0, v12.2 15.3, v12.3 15.7, v13.0 15.4, v13.1 15.3, v13.2 15.6, v13.2.1 15.3, v14.0 15.5, v15.0 15.7, v16.0 15.9, v16.1 15.9초였습니다.
- Quality 주요 단계는 lint 24.5, typecheck 5.9, ratchet 0.7, legacy 48.7(구조 검사 포함), unit 18.3, design 0.2, Deno 준비 및 검사 6.3, audit 및 자격 증명 검사 2.6, Expo Doctor 4.1, 전체 export 78.1, Playwright 준비 21.9, 웹 보안 약 10초였습니다.

## 구현과 범위

통합 3개 샤드는 기준선 시간으로 분배하고, 업그레이드는 시간 차가 작은 17개 기준점을 두 샤드에 교대로 배정합니다. 현재 카탈로그에서 행렬과 실행 목록을 함께 생성합니다. 새 항목은 별도의 YAML 수정 없이 분배됩니다. 각 통합 샤드는 자체 스택에서 테스트 사이에 reset을 수행하고, 업그레이드 기준점마다 검증된 과거 스택을 별도로 생성합니다. 기존 권한·원장·행 해시·재적용 0건 검증을 유지합니다.

기존 `quality`, `database`, `e2e`, `ai-gateway` 이름과 PR의 전체 실행 정책을 유지합니다. `database`는 `always()`에서 계획 및 두 매트릭스의 결과가 모두 `success`인지 확인합니다. 공개 API의 main 브랜치 적용 Rules 응답은 빈 목록이었고, Branch Protection 상세는 인증 권한 부족으로 확인하지 못했습니다. 규칙은 조정하지 않았습니다.

업그레이드 샤드와 Fast upgrade는 Node 표준 라이브러리, psql, 핀된 Supabase CLI만 사용하며 워크스페이스 npm 설치를 생략합니다. 기존 npm 다운로드 캐시를 사용합니다. DB 초기 상태 재사용은 Auth·Storage·Realtime·Cron·Edge와 DB marker까지 동등하게 초기화해야 하므로 이번 변경에 포함하지 않았습니다. Native·uv·Deno·브라우저 캐시 추가 효과는 cold/warm 반복 표본을 확보한 뒤 판단합니다. 전체 Expo export와 pilot HTTPS 보안 빌드는 환경·공개 설정이 달라 각각 유지했습니다. E2E와 Quality를 독립 유지하고 Draft에도 전체 CI를 실행하는 Option A를 유지합니다.

## 비교 실행

[PR #23의 측정 실행](https://github.com/mindangdang/find_friend/actions/runs/49774710693)은 `adb14a22a6f9dadffabfa54990c315ecb3d569b3`에서 성공했습니다. 기준선과 같은 Runner 이미지·Node로 실행했고, 양쪽 모두 설정된 npm 다운로드 캐시가 적중했습니다. 새 Runner마다 Native Runtime을 처음 설치했으며 이후 같은 업그레이드 작업 내에서는 설치 단계가 약 1.1~1.4초였습니다. 각 버전에 원격 표본이 한 개씩 있어 실행 간 변동 범위는 알 수 없습니다. 보고서 반영 후 커밋도 [PR #23의 검사](https://github.com/mindangdang/find_friend/pull/23/checks)에서 전체 범위로 재검증합니다.

| 항목 | 기준선 | 개선 실행 | 변화 |
| --- | ---: | ---: | ---: |
| 단일 DB 격리 스위트, 로컬 warm | 17.38초 | 17.85초 | 0.47초 증가 |
| 전체 DB 통합, 테스트 명령 구간 | 449.6초 | 236.5초 | 47.4% 단축 |
| 전체 업그레이드, 테스트 명령 구간 | 263.5초 | 168.0초 | 36.2% 단축 |
| Quality Runner | 250.7초 | 286.1초 | 14.1% 증가 |
| E2E Runner | 417.8초 | 326.7초 | 21.8% 단축 |
| 전체 경과 시간 | 742초 | 333초 | 55.1% 단축 |
| 합산 Runner 시간 | 23.74분 | 26.82분 | 13.0% 증가 |
| 통합 DB 초기화, 스택당 | 약 23.6초 | 16.8~25.3초 | 초기화가 독립 Runner 3개에서 겹쳐 실행됨 |

전체 경과 시간은 GitHub workflow 생성부터 완료까지로 Runner 대기를 포함합니다. 병렬 DB 명령 구간은 같은 유형의 첫 러너 명령 시작부터 마지막 스위트와 스택 정리 완료까지입니다. 단일 스위트는 같은 macOS arm64 호스트에서 `/usr/bin/time`으로 측정했습니다. Node 26.13.1, psql 16.16, Native Runtime 캐시가 준비된 상태에서 기준선의 `npm run test:db -- test-stack-isolation`과 개선 실행기의 같은 스위트를 각각 한 번 실행했습니다. 원격 단일 스위트 목표인 1~3분은 새 workflow의 수동 dispatch에서 측정합니다.

DB 결과 집계는 workflow 시작 4분 54초 후 성공했고 E2E가 마지막에 끝났습니다. 업그레이드 단축 폭은 초기 목표 40%에 3.8%p 못 미쳤습니다. Quality와 E2E 명령 구성은 같으며 작업별 시간 편차에는 Runner와 다운로드 상태의 차이가 포함될 수 있습니다. DB 준비·설치가 여러 Runner에서 반복돼 합산 실행 시간은 3.08분 늘었습니다. 합산은 Runner 점유 시간이며 표준 공개 저장소 Runner의 청구 금액과는 별개입니다.

| 작업 | 첫 로그까지 대기 | Runner 실행 | DB 실행기 | 테스트 수 |
| --- | ---: | ---: | ---: | ---: |
| db-plan | 3.8초 | 3.1초 | | |
| Database integration (1) | 12.1초 | 262.5초 | 226.5초 | 6 |
| Database integration (2) | 11.2초 | 207.9초 | 181.1초 | 7 |
| Database integration (3) | 12.0초 | 185.5초 | 150.0초 | 7 |
| Database upgrade (1) | 11.8초 | 176.1초 | 168.0초 | 9 |
| Database upgrade (2) | 12.3초 | 134.4초 | 117.6초 | 8 |
| database | 281.8초 | 10.4초 | | |
| quality | 4.7초 | 286.1초 | | |
| e2e | 3.6초 | 326.7초 | | |
| ai-gateway | 4.8초 | 16.6초 | | |

통합 샤드의 npm ci는 약 17~27초였습니다. psql은 Runner에 설치돼 있었고, CLI 준비를 포함한 첫 Native Runtime 설치는 7.6~12.0초, 스택 시작과 초기 마이그레이션은 5.9~10.1초, 스택 신원 검증은 1.5~1.8초, 초기 fixture는 1.5~1.9초, 카탈로그는 0.09~0.13초였습니다. 다음 스위트용 reset과 마이그레이션은 5.5~9.9초, fixture 재적용은 2.8~3.8초, 종료는 1.6~2.3초였습니다. 업그레이드에서는 첫 Runtime 설치가 15.2~18.0초였고, 시작과 초기 마이그레이션 4.8~7.3초, 전진 마이그레이션 1.2~2.5초, 재적용 검사 1.2~1.4초, 스택 종료 1.3~2.0초였습니다.

- 통합 1 (초) · v15-commitments 9.93, socialing-team 33.28, pilot-readiness 15.49, group-commitment 94.72, meeting-proposals 21.41, activity-connections 25.72.
- 통합 2 (초) · test-stack-isolation 6.05, v15-rounds 20.58, v16-notifications 15.72, social-groups 41.88, supplier-direct-meetings 24.55, joint-enrollment 17.65, community-quality 27.08.
- 통합 3 (초) · friend-groups 8.52, v16-moments 32.41, team-onboarding 15.39, socialing 26.34, release-security 11.27, friend-group-conversation 21.50, program-enrollment 16.23.
- 업그레이드 1 (초) · v10 32.86, v11.1 16.78, v11.3 16.50, v12.1 16.52, v12.3 16.61, v13.1 17.04, v13.2.1 16.88, v15.0 17.21, v16.1 17.64.
- 업그레이드 2 (초) · v11 27.56, v11.2 12.63, v12 12.84, v12.2 12.71, v13.0 12.97, v13.2 12.89, v14.0 12.75, v16.0 13.27.

신규 workflow의 실제 수동 dispatch는 기본 브랜치에 파일이 반영된 뒤 확인합니다. 로컬에서는 같은 입력 검증과 고정된 실행 인자를 사용했고, Actions YAML은 actionlint를 통과했습니다.

## 진단 및 선택 실행 확인

- 로컬 macOS arm64에서 `test:preflight -- --probe`가 동일한 checkout의 합성 스택을 시작하고 isolation 검사를 통과한 뒤 삭제했습니다.
- Fast CI와 동일한 실행기로 `database / social-groups`(32개 DB assertion, 32.26초)와 `upgrade / v16.1`(6개 마이그레이션, 보존 검사 31개, 재적용 0건, 14.34초)을 통과했습니다. 두 시간 모두 warm 로컬 실행입니다.
- 격리 DB의 `v15-commitments.sql`에서 의도적으로 SQL 오류를 반환한 실행은 종료 코드에 실패를 반영했고, 파일·SQLSTATE 42601·단일 스위트 재현 명령을 출력했습니다. 후속 isolation 스위트와 스택 정리는 통과했습니다. 별도 SIGTERM 검사에서는 진행 중인 스위트가 실패로, 시작하지 않은 스위트가 미실행으로 기록됐고 스택 정리가 통과했습니다.
- 실행기 단위 테스트에서 알려진 대상 선택, 중복 제거, 잘못된 이름과 샤드 번호, 빠짐없는 분배, 안전한 인자 전달과 결과 전파를 확인했습니다. `database` 결과 집계는 하위 검사의 실패·취소·건너뜀·누락을 실패로 처리합니다.
