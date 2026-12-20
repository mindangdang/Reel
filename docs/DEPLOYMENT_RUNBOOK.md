# Reel 배포

> **AS-IS 고지 (2026-12-20):** 이 문서는 현재 배포 절차의 서술이다. 확정 결정 D-01~D-13([migration/01_PRODUCT_SPEC.md](migration/01_PRODUCT_SPEC.md) §5.1)과 충돌하는 서술(실현금 결제·환불 운영 D-08, EAS 모바일 제출 D-10)은 TO-BE 기준이 아니며, 웹 표면 기술은 OD-19, AI 공급자는 OD-11 미결정이다. Clean Baseline 채택 여부(OD-23) 결정 전까지 기존 환경은 전진 마이그레이션 경로(Strategy A)를 전제한다.

| 환경 | 데이터 | 연결 |
| --- | --- | --- |
| Local | 로컬 Supabase와 재현용 데이터 | `npm run dev`, `npm run demo -- --ai` |
| Staging | 별도 Supabase 프로젝트와 내부 시험 계정 | HTTPS, OAuth 테스트 설정, PortOne TEST 채널 |
| Production | 승인된 Supabase 프로젝트와 실제 참가자 | HTTPS, 승인된 OAuth와 LIVE 채널, AI Gateway 미배포 |

## 배포 순서

1. 테스트 프로젝트와 운영 프로젝트를 나누고 Supabase 지역·비용·권한·복구 지점을 승인받습니다. PostGIS, pgcrypto, Cron, pg_net, Vault, 인증, Storage, Realtime을 확인합니다.
2. 기존 운영 DB가 있다면 비공개 객체를 포함한 백업 대상을 확정하고 복제 프로젝트에서 복원을 확인합니다. `node scripts/test-suites.mjs upgrade v13.1`로 과거 데이터 보존을 확인하고, 승인된 프로젝트를 지정해 `supabase --workdir infrastructure db push --dry-run`으로 적용 대상만 검토합니다. V13.2는 정규 시드를 비활성화합니다. 합성 데이터는 `npm run demo` 또는 격리 테스트 스택에서만 로드합니다.
3. 동일 프로젝트를 다시 확인한 뒤 `supabase --workdir infrastructure db push`로 적용합니다. 운영자 SQL에서 `app_private.runtime`의 `environment`를 `staging` 또는 `production`으로 지정하고 `mock=false, test_now=null`을 확인합니다. `app_private.v12_settings`에 승인된 정책 버전과 두 HTTPS 문서 주소를 등록합니다. 신규 매칭·결제·모집은 기본 꺼짐입니다.
4. [공급자 설정](PROVIDER_SETUP.md)에 따라 해당 프로젝트의 Edge Functions와 Vault에 환경을 구성합니다. `pilot-verification`, `pilot-payments`, `memory-photos`, 필요 시 `pilot-apple-events`를 배포합니다. 기존 프로그램·신고·알림에 사용하는 Edge Functions와 필요한 Vault 항목도 환경에 맞게 연결합니다.
5. 아래 공개 변수로 `npm ci`, `npm run build:pilot:web`을 실행합니다. Cloudflare Pages의 출력 경로는 `frontend/dist`입니다. 빌드가 생성한 `_headers`로 HTTPS, CSP 및 카메라·위치 정책을 적용하며 직접 URL은 SPA 진입점으로 복귀합니다. 미리보기 주소의 인증·결제 리디렉션은 명시적으로 승인한 경우에만 허용합니다.
6. [릴리스 체크리스트](V12.1_RELEASE_CHECKLIST.md)의 스테이징 항목을 통과한 뒤 운영 주소에서 내부 운영자 알파를 실행합니다. 핵심 경로와 백업·복구·경보가 확인되면 운영자 승인 아래 스위치를 순차 활성화합니다.

## 공개 웹 변수

| 변수 | 값 |
| --- | --- |
| `EXPO_PUBLIC_DEPLOYMENT_ENV` | `staging` 또는 `production` |
| `EXPO_PUBLIC_PILOT_ORIGIN` | 경로와 끝 슬래시가 없는 승인된 절대 HTTPS origin |
| `EXPO_PUBLIC_SUPABASE_URL` | 해당 환경의 Supabase HTTPS origin |
| `EXPO_PUBLIC_SUPABASE_PUBLISHABLE_KEY` | 해당 프로젝트의 공개용 키 |
| `EXPO_PUBLIC_OAUTH_PROVIDERS` | 검증된 공급자만 쉼표로 구분해 등록 |
| `EXPO_PUBLIC_SENTRY_DSN` | 해당 환경의 공개 Sentry DSN. 설정과 증빙은 [관측과 장애 대응](OBSERVABILITY_RUNBOOK.md) 참고 |
| `EXPO_PUBLIC_PILOT_SUPPORT_URL` | 가입 제한 상태에서도 열 수 있는 신고·지원·개인정보 요청용 공개 HTTPS 페이지 |

포트원 비밀값과 Supabase 서비스 역할 키는 앱 빌드 변수에 등록하지 않습니다. 운영 빌드는 프로덕션 AI 경로, 개발 계정 및 테스트 시간 제어 없이 검증합니다. Supabase에서 수동 OAuth 계정 연결은 OFF로 유지합니다. 선택적으로 스테이징에서 원격 추론을 켤 경우 Gateway의 `AI_BUDGET_SECRET`과 DB Vault의 `dongne_ai_budget_secret`을 일치시키고 `AI_REMOTE_USER_REQUESTS_PER_DAY`를 비롯한 분·일 한도를 모든 인스턴스에 동일하게 설정합니다. [테스트 안내](TESTING.md#공통-및-출시-확인)

## 운영 확인과 복구

- 운영자는 서로 다른 OAuth 계정으로 로그인합니다. 운영 DB 관리자가 해당 계정 UUID를 `app_private.admins`에 등록하면 `/pilot-operations`에서 TOTP를 등록할 수 있습니다. 운영자도 자기 사진은 승인할 수 없어 다른 관리자가 확인합니다.
- 참가자를 받기 전 새로고침으로 `/onboarding`, `/auth-callback`, `/payment-return`, 활동 상세에 접근합니다. 운영 도구에서 MFA와 기능별 스위치를 확인합니다.
- Cron에서 매칭·결제·파일럿 알림·사진 정리 작업의 최근 실행과 오류를, PortOne 콘솔에서 수신한 이벤트와 조회·취소 결과를 대조합니다. 경보에 전화번호, 사진, 위치, OAuth 코드나 인증 토큰을 담지 않습니다.
- 장애 시 파일럿 운영에서 신규 매칭·결제·모집을 중지합니다. 기존 환불 작업, 신고, 이의제기, 개인정보 삭제 및 동의 철회는 계속 처리합니다. 원장과 이전 상태를 대조한 뒤 이전 Pages 배포를 선택하고, DB는 쓰기 중단·복구 범위·데이터 손실을 승인받아 복제본에서 확인합니다.
- 운영 공급자 영상 연결, 정책, 자금 정산, 장애 알림을 담당할 사람과 응답 시간은 [운영 안내](PILOT_RUNBOOK.md)에 기입합니다.

[Supabase 마이그레이션](https://supabase.com/docs/guides/deployment/database-migrations) · [Supabase Edge 비밀값](https://supabase.com/docs/guides/functions/secrets) · [Cloudflare Pages 응답 헤더](https://developers.cloudflare.com/pages/configuration/headers/)

## V17.3 모바일 빌드와 딥링크

- 빌드 프로필은 `frontend/eas.json`이 소유합니다: development(dev client,
  내부 배포, `local`), preview(내부 배포, `staging`), production
  (autoIncrement, Android app-bundle, `production`). 버전은 원격
  (`appVersionSource: remote`)으로 관리하고 마케팅 버전만 `app.json`에서
  올립니다. [EAS 버전 관리](https://docs.expo.dev/build-reference/app-versions/)
- 환경별 공개 변수는 EAS Environment Variables(development/preview/
  production)에 등록합니다. staging/production 빌드는 HTTPS origin과
  publishable 키가 없으면 앱이 설정 오류 상태로 닫힙니다(fail-closed).
  비밀값은 EAS 변수에 넣지 않습니다.
- 서명은 EAS Credentials가 관리합니다. iOS는 Apple Developer의 App ID와
  APNs 키, Android는 Play App Signing을 먼저 준비합니다
  ([오너 액션](V17.3_OWNER_ACTIONS.md)). 제출 전 `submit` 프로필에 ASC App ID와
  Play 서비스 계정을 기입합니다.
- Universal Links/App Links 파일은 빌드가 생성합니다. 웹 빌드 환경에
  `APPLE_TEAM_ID`와 `ANDROID_SHA256_FINGERPRINTS`를 함께 넣으면
  `.well-known/apple-app-site-association`과 `assetlinks.json`이 출력되고,
  한쪽만 있으면 빌드가 실패합니다. 도메인 확정 후 `app.json`의
  Associated Domains와 Android intentFilters에 같은 도메인을 추가해야
  설치된 앱이 링크를 받습니다. 미설치 시 웹 앱이 같은 경로를 처리합니다.

## 정기 작업 인벤토리

pg_cron 작업은 마이그레이션이 등록합니다. 호스팅 적용 후
`select jobname, schedule, active from cron.job order by jobname;`과
`cron.job_run_details`의 최근 성공·실패를 확인합니다. 작업을 끄려면
`select cron.unschedule('<jobname>');`을 운영자 SQL로 실행하고, 재개는 같은
일정으로 `cron.schedule`을 다시 등록합니다. Edge 워커는 Vault의 endpoint/
secret 쌍으로 호출되며 비밀값은 최소 32자, 환경별로 다르게 둡니다.

| 작업 | 주기 | 역할 |
| --- | --- | --- |
| dongne-maintenance | 1분 | 약속·초대 만료 등 기본 유지 |
| dongne-v15-commitments, dongne-pilot-payments | 1분 | 약속 정산, 결제·환불 워커 구동 |
| dongne-kakao-transit | 2분 | 경로 캐시 갱신 큐 (킬 스위치 별도) |
| dongne-*-maintenance, dongne-social-pods, dongne-experience-wishes, dongne-activity-start-reminders, dongne-friend-group-commitments | 5분 | 모집·프로그램·팟·위시·리마인더·약속 |
| dongne-friend-group-match, dongne-pilot-reminders, dongne-pilot-photo-cleanup | 10분 | 매칭 배치, 파일럿 알림, 사진 정리 |
| social-story-retention, dongne-v16-group-social-retention, dongne-ai-budget-retention | 시간/일 | 보존 기간 정리 |

레거시 작업(스토리·팟·모집·위시)은 신규 쓰기가 종료됐어도 보존 정리 역할이
남아 있을 수 있어, 대상 테이블이 비었음을 DB에서 확인한 뒤에만 전진
마이그레이션으로 종료합니다. 푸시 발송·영수증 로직은 워크스트림 C 소유입니다.

## 백업·복구·롤백

1. 마이그레이션 전: dry-run으로 적용 목록을 검토하고, 백업 시점을 기록합니다.
2. 복원 리허설: 복제 프로젝트에 복원해 원장 합계, Storage 객체 수, RLS와
   버킷 공개 상태를 대조합니다. 실행 전까지 복구 가능으로 간주하지 않습니다.
3. 웹 롤백: 이전 Pages 배포를 선택합니다. DB는 되돌리지 않고 전진
   마이그레이션으로 수정합니다. 금융 원장은 삭제하지 않습니다.
4. 킬 스위치: 파일럿 운영 화면에서 신규 매칭·결제·모집을 각각 중단합니다.
   환불·신고·삭제 요청 처리는 중단하지 않습니다.
5. 인시던트: 영향 범위와 환경·SHA·시각을 기록하고, 개인 식별 정보 없이
   공유합니다. 절차는 [관측과 장애 대응](OBSERVABILITY_RUNBOOK.md)을 따릅니다.
