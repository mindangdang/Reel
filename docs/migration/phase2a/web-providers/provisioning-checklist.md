# 신규 환경 프로비저닝 체크리스트 (Phase 2A-07, 1.5-1 보조)

> 기준선: main `96614cc582c23dd8819d11a98f8444959a682ba3` (PR #50 병합 확인).
> 전제: Clean Baseline 채택은 아직 결정되지 않았다. D-06은 신규 Baseline·신규 환경 구축이 가능하다는 결정이며, 채택과 프로비저닝 승인은 OD-23(Phase 2A 종료 결정, Phase 2B/2C 차단)이다. 아래 목록은 **채택될 경우** 필요한 설정의 준비 목록이며, 본 인벤토리는 실제 설정·프로비저닝·Secret 변경을 수행하지 않는다.
> 현재 확인 상태는 레포 증거 기준이다. 운영 대시보드를 조회하지 않았으므로 실제 설정 여부는 전부 UNKNOWN이며, 문서상 주장은 CONFIG_REQUIRED다.

## 1. 체크리스트

담당자 표기: Owner = 사용자 본인만 가능한 계약·계정·결제 수단 등록, Agent = 승인 후 Muse가 수행 가능한 설정·검증, 공동 = Owner가 자격을 발급하고 Agent가 연결·검증.

| # | 항목 | 선행 조건 | 설정 담당자 | 검증 방법 | 현재 확인 상태 |
|---|---|---|---|---|---|
| P-01 | OD-23 Clean Baseline 채택 결정 | Phase 2A 산출물 종합 (2A-11 게이트) | Owner | 결정 기록 | OPEN (미결정) |
| P-02 | Supabase 신규 프로젝트 (staging/production 분리 여부 포함) | P-01, 요금제·리전 결정 | Owner (생성) + Agent (연결) | 프로젝트 ref·리전 확인, publishable 키로 anon 접속 | UNKNOWN (문서상 미설정) |
| P-03 | DB 확장 활성화: `pgcrypto`, `postgis`, `pg_cron`, `pg_net`, Vault | P-02 | 공동 | 확장 목록 조회. pg_net/Vault는 마이그레이션이 만들지 않으므로 수동 활성화 필수 | CONFIG_REQUIRED |
| P-04 | Clean Baseline 스키마 적용 (2C 산출물) | P-02, P-03, 2B 계약·보안 설계 | Agent | 객체 인벤토리 대조, 제외 객체 부재, RLS 전수 확인 | 미착수 (Phase 2C) |
| P-05 | Storage 버킷 3개 (`profile-photos`, `group-memories`, `group-moments`, 전부 private) + 정책 | P-04 | Agent | signed URL 발급·만료, anon 접근 거부 | CONFIG_REQUIRED |
| P-06 | Supabase Auth 기본 설정: Site URL, Redirect allowlist(`<웹 origin>/auth-callback`, 앱 scheme), 이메일 가입 설정(모바일 폐기는 F-03, 웹 채택은 OD-19 결정 후), 수동 연결 비활성화 | P-02, 웹 도메인(P-16), scheme 확정(P-13) | 공동 | 허용 외 redirect 거부, OD-19 결정에 따른 이메일 가입 허용/거부 | CONFIG_REQUIRED (로컬 `config.toml` 증거: 수동 연결·익명 off, 이메일 가입 on, localhost Redirect. 호스팅 값 UNKNOWN) |
| P-07 | Auth Provider: Google (웹/iOS 클라이언트, reversed client ID scheme) | Google Cloud 프로젝트, Bundle ID(P-13) | Owner (콘솔) + Agent (연결) | 실계정 로그인 여정, ID 토큰 audience 확인 | CONFIG_REQUIRED |
| P-08 | Auth Provider: Apple (Services ID, 키, 서버 알림 URL 등록) | Apple Developer 등록(P-12), Bundle ID(P-13) | Owner (콘솔) + Agent (연결) | 실계정 로그인, `pilot-apple-events` 수신 | CONFIG_REQUIRED |
| P-09 | 계정 삭제 시 Apple revoke 구현·자격(.p8 보관 방식 승인) | P-08 | Owner (승인) + Agent (구현) | 삭제 여정에서 revoke 호출 확인 | 미구현 |
| P-10 | SMS 공급자 계약 + 발신번호 등록 + Supabase Auth phone provider 연결 (6자리 OTP) | 공급자 선정(비용·남용 제한 OD-05), 사업자 요건 확인 | Owner (계약) + Agent (연결) | 실번호 OTP 수신·만료·재전송 제한, Swift 6자리 UI | 공급자 없음 (신규) |
| P-11 | PortOne PASS 계약·스토어·identity 채널 (결제 채널과 분리) | 사업자 요건, 웹 도메인(P-16) | Owner (계약) + Agent (연결) | 웹·네이티브 PASS 실여정, 서버 룩업 확정, 채널 모드(LIVE/TEST) 확인 | CONFIG_REQUIRED |
| P-12 | Apple Developer Program 등록 + App Store Connect 앱 생성 | Owner 계정·결제 수단 | Owner | Team ID 확인 | 미등록 (D-10) |
| P-13 | 최종 Bundle ID·URL scheme 확정 (Expo/Swift 불일치 해소) | P-12 | Owner (결정) | 전 설정(P-06~P-08, P-14, P-17)에 동일 값 반영 | 미확정 (D-10) |
| P-14 | APNs 인증 키(.p8) 발급 + 발송 워커 연결 (Expo Push 대체) | P-12, P-13, APNs 발송기 구현(2C 골격) | Owner (키 발급) + Agent (연결) | 실기기 푸시 수신, 토큰 등록·무효화, Communication Notifications | 직접 연동 코드 없음 |
| P-15 | iOS Entitlement: Sign in with Apple, Push Notifications, Associated Domains, Communication Notifications | P-12, P-13, 웹 도메인(P-16) | Agent | 서명 빌드, association 파일 검증 | Swift에 entitlements 없음 |
| P-16 | 웹 도메인 확보 + DNS + 호스팅 프로젝트 (Cloudflare Pages 전제 재확인, OD-19 기술 결정) | OD-19 (2B-07), 도메인 결정 | Owner (도메인·계정) + Agent (배포 설정) | HTTPS, `_headers`/CSP 적용, SPA 폴백, 직접 URL 진입 | UNKNOWN |
| P-17 | association 파일 게시 (`apple-app-site-association`, `assetlinks.json`) + Android SHA-256 지문 | P-13, P-15, P-16, Android 서명 키 | 공동 | Apple/Google 검증 도구, 초대 링크 앱 열기/웹 폴백 | 조건부 생성 코드만 존재 |
| P-18 | Edge Functions 배포 (기존 유지 4개 pilot-verification·pilot-apple-events·memory-photos·group-moments + 신규 APNs 발송기, transit-refresh는 OD-06 결정 후) | P-02, P-04 | Agent | 함수 목록·`verify_jwt=false`·자체 인증 확인 | CONFIG_REQUIRED |
| P-19 | Edge Secrets 주입 (이름은 [provider-inventory.md](provider-inventory.md) §4, 결제 전용 제외) | P-07, P-08, P-11, P-16 | Owner (값 발급) + Agent (주입·확인) | fail-closed 해제 확인, Secret 값 미노출 | CONFIG_REQUIRED |
| P-20 | Vault 입력 (endpoint/secret 쌍, 결제분 제외) + pg_cron 18종 중 유지분 등록 확인 | P-03, P-18 | Agent | cron 실행 기록, no-op 아님을 확인 | CONFIG_REQUIRED |
| P-21 | Webhook 등록: Apple 서버 알림만 신규 등록. PortOne 결제 Webhook·레거시 relay는 등록하지 않음 | P-08, P-18 | 공동 | 테스트 이벤트 수신·서명 검증 | CONFIG_REQUIRED |
| P-22 | Sentry 프로젝트 (웹/Edge DSN, 릴리스 SHA, 소스맵 업로드 경로) | 없음 | 공동 | 테스트 오류 수신, 소스맵 매핑 | CONFIG_REQUIRED |
| P-23 | AI 공급자·구현 위치 결정 (OD-11) 후 게이트웨이 배포 또는 서버 내장 | OD-11, 비용·개인정보 정책 | Owner (결정) + Agent | 예산 상한, 실사용자 데이터 비노출 | UNDECIDED |
| P-24 | Kakao 대중교통 유지 결정 (OD-06/OD-12) 시 REST 키 발급·킬 스위치 | OD-06/OD-12 | Owner (키) + Agent | `KAKAO_TRANSIT_ENABLED` on/off 동작 | UNDECIDED (기본 off) |
| P-25 | Android 범위 결정 시 FCM 프로젝트·`google-services.json` | Android 출시 결정 | Owner + Agent | 실기기 푸시 | UNDECIDED |
| P-26 | 약관·개인정보·지원 페이지 URL 확보 (전용 라우트 신설) | OD-19, 법률 검토 | Owner (내용) + Agent (게시) | 법적 URL 유효, 가입 화면 링크 | 전용 페이지 미발견 |
| P-27 | 백업·복구 리허설, 운영 지표·알림 경로 | P-02, P-04 | 공동 | 복구 시점 목표 실측 | CONFIG_REQUIRED |
| P-28 | 구 환경 종료 판단 입력: 진행 중 결제/환불, 외부 Webhook·스케줄러 등록, mock 상태 조회 | 1.5-1 | Owner (조회 승인) + Agent (기록) | 조회 기록 대조, UNKNOWN 명시 | 미조회 |

## 2. APNs 전환 관련 설정 목록 (D-12)

현행 푸시는 Expo Push(`exp.host`) 경유만 존재하고 APNs 직접 연동 코드는 없다. 전환에 필요한 설정은 다음과 같다.

- Apple Developer 등록(P-12)과 최종 Bundle ID(P-13)가 모든 APNs 설정의 선행 조건이다.
- APNs 인증 키(.p8) 발급과 보관 위치 결정(P-14). 키 값은 Secret으로만 다루고 레포·문서에 기록하지 않는다.
- Swift 앱 entitlements: `aps-environment`, Communication Notifications, Associated Domains(P-15). 현재 Swift에는 entitlements 파일과 토큰 등록 코드가 없다.
- 토큰 등록 계약(C-26)과 발송 워커(C-60): 기존 `push_installations`의 Expo 토큰 형식은 재사용하지 않고 신규 등록한다(D-06/D-10으로 토큰 이관 의무 없음). fence/claim/retry 규칙은 삭제가 아니라 이식 대상이다(RM-16/RM-33).
- Expo 쪽 잔재 정리: `getExpoPushTokenAsync`, `expo-notifications`, `EXPO_PUBLIC_EAS_PROJECT_ID`, `EXPO_ACCESS_TOKEN`, `push-dispatch`의 `exp.host` 발송, cron `dongne-push-dispatch`와 Vault `dongne_push_worker_*`의 APNs 워커용 재정의.
- 검증: 실기기 수신, 무효 토큰 정리, 알림 목적지 허용목록, Communication Notifications 발신자 표시. 시뮬레이터·CI 결과로 대체하지 않는다.

## 3. 순서와 차단 관계

1. P-01(OD-23)이 전체의 게이트다. 기각 시 이 목록은 Strategy A(전진 마이그레이션) 기준으로 치환되며, 신규 프로젝트 항목(P-02 등)은 기존 환경 설정 보완 목록으로 바뀐다.
2. P-12/P-13(Apple 등록·Bundle ID)은 P-07/P-08/P-14/P-15/P-17을 차단한다. D-10상 아직 설정이 없으므로 가장 긴 리드타임 후보다.
3. P-16(웹 도메인)은 P-06/P-11/P-15/P-17의 입력이다. OD-19 웹 기술 결정(2B-07) 전에는 호스팅 방식을 확정하지 않는다.
4. P-10(SMS)과 P-11(PASS)은 계약·심사 리드타임이 있어 Phase 3 인증 구현보다 먼저 착수해야 한다.
5. 어떤 항목도 본 인벤토리에서 실행하지 않았다. 실행은 OD-23 결정과 항목별 Owner 승인 후 별도 작업이다.
