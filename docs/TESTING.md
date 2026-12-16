# 테스트 실행과 결과 확인

Node.js 24, npm과 PostgreSQL 클라이언트 `psql`을 준비합니다. 브라우저 검사와 DB 검사는 Supabase CLI 3.5.0의 네이티브 런타임으로 별도 로컬 스택을 만들고 종료 시 정리합니다.

## 공통 및 출시 확인

| 명령 | 검증 범위 |
| --- | --- |
| `npm run lint`, `npm run typecheck`, `npm test` | 앱 정적 검사, 단위 테스트, 결제 웹훅과 클라이언트 보안 계약 |
| `npm run test:structure` | 기능 경계, 순환 의존성, 앱 도달 가능성, 미사용 export, allowlist 실효성 |
| `npm run test:quality` | 복잡도·대형 파일·억제 주석 ratchet(`scripts/quality-baseline.json` 이하 유지) |
| `npm run test:legacy` | 단일 데모·E2E, 폐기 코드와 활성 DB 카탈로그, 인증된 RPC 거부, 합성 데이터 삭제·복구 |
| `npm run test:design` | 화면의 디자인 토큰과 정적 자산 |
| `npm run test:ai-gateway` | Gateway 권한, 비공개 정보 처리 및 모델 장애. 실제 모델은 `npm run test:ai:live`로 별도 검사 |
| `npm run test:security:web` | 합성 HTTPS 경로에서 CSP, 운영 로그인 설정, 개발 인증 비노출, 텔레메트리 제한과 소스맵 제외 |
| `cd frontend && npx expo export --platform all` | Web·iOS·Android 번들 생성. 네이티브 서명 빌드는 해당 SDK와 빌드 호스트를 사용 |

Edge Function 검사는 [CI](../.github/workflows/checks.yml)와 동일한 Deno 버전에서 타입, 서명, 오류 이벤트의 민감 정보 제외를 확인합니다.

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
