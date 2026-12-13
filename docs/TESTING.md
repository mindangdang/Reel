# 테스트 실행과 결과 확인

Node.js 24, npm과 PostgreSQL 클라이언트 `psql`을 준비합니다. 브라우저 검사와 DB 검사는 Supabase CLI 3.5.0의 네이티브 런타임으로 별도 로컬 스택을 만들고 종료 시 정리합니다.

## 공통 및 출시 확인

| 명령 | 검증 범위 |
| --- | --- |
| `npm run lint`, `npm run typecheck`, `npm test` | 앱 정적 검사, 단위 테스트, 결제 웹훅과 클라이언트 보안 계약 |
| `npm run test:structure`, `npm run test:legacy` | 기능 경계, 런타임 순환 의존성, 소스 도달 가능성, 폐기 경로 검색과 E2E 등록 수 |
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
node scripts/test-suites.mjs upgrade v13.1
```

`npm run test:e2e -- --list`는 `socialing` 한 줄을 출력합니다. 모바일 Chromium 세션 여섯 개에서 가입과 파트너 초대, 상대 소개, 실제 재매칭 대기, 팀 수락, 개별 예치, 미션, 약속과 GPS 반환, 신고, 공동 참여 및 태권도 정보판을 확인합니다. `DONGNE_E2E_SCREENSHOTS=1`이면 `screenshots/local/socialing/`에 결과를 저장합니다. 직접 조작하는 순서는 [대표 체험](SCENARIOS.md)에 있습니다.

`npm run test:db -- --list`에서 통합 테스트 이름을 확인합니다. `socialing-team`은 팀 합의, 상대 수락 전 예치 차단, 네 건의 예치, 만남 및 반환을 확인합니다. `socialing`은 개인 참여와 혼합 팀, 초대 권한, 제휴 혜택을 확인합니다. 프로그램·공동 참여·공급자 검증은 `program-enrollment`, `joint-enrollment`, `supplier-direct-meetings`, `activity-connections`를 사용합니다. `release-security`와 `pilot-readiness`는 권한 격리와 운영 설정을 검사합니다. `group-commitment`와 `friend-group-conversation`은 이전에 열린 방을 사용해 현재의 원장·약속·대화 기능을 검사합니다.

클린 DB와 업그레이드 끝에 같은 카탈로그 검사를 실행합니다. 기존 레코드의 건수와 내용 해시를 비교하고 두 번째 마이그레이션 실행에서는 적용 건수가 0개인지 확인합니다. 통합 테스트 데이터는 테스트 실행 중에만 로드합니다.

## 성능

`npm run test:benchmark -- socialing`은 격리 DB의 고정 입력에서 소셜링 배치 시간, 매칭 수, 점수와 안전·일정 위반을 출력합니다. 크기를 줄여 검증하려면 `npm run test:benchmark -- socialing 10 30`을 실행합니다. 측정 결과와 환경은 [V13.2 성능 보고서](V13.2_PERFORMANCE.md)에 기록합니다.
