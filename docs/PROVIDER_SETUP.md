# 인증·결제 공급자 설정

각 공급자에서 승인받은 프로젝트와 채널을 사용합니다. 변경 전후의 시험 결과는 공급자별로 기록합니다.

## OAuth

| 공급자 | 운영자 설정 | 공급자 시험 |
| --- | --- | --- |
| Kakao | 앱에서 카카오 로그인을 켜고 REST API 키와 OAuth 보안 설정을 Supabase에 연결합니다. 승인받은 항목만 요청합니다. | 이메일 미제공, 인앱 브라우저 안내, Safari·Chrome 복귀, 연결 해제와 재로그인. [Kakao 설정](https://supabase.com/docs/guides/auth/social-sign-in/auth-kakao) |
| Google | 외부 동의 화면과 웹 Client를 만듭니다. 테스트와 운영 클라이언트를 분리하고 계정 선택과 최소 스코프를 확인합니다. | 신규·기존 계정, 로그인 취소, 만료, 기존 연결 상태와 계정 전환. [Google 설정](https://supabase.com/docs/guides/auth/social-sign-in/auth-google) |
| Apple | Primary App ID, Services ID, HTTPS 도메인과 return URL을 연결합니다. 키는 안전하게 보관하고 Client Secret 교체 일정을 기록합니다. | 최초 로그인과 이름 미제공, Private Relay, 서명된 이메일·동의·계정 상태 변경 통지. [Apple 설정](https://supabase.com/docs/guides/auth/social-sign-in/auth-apple) |

공급자 콘솔의 리디렉션은 `https://<SUPABASE_HOST>/auth/v1/callback`입니다. Supabase의 Site URL은 배포 origin, Redirect Allowlist는 `https://<APP_HOST>/auth-callback`과 네이티브 브라우저 OAuth 복귀용 `dongnefriend://auth-callback`을 등록합니다. 네이티브 Google은 ID 토큰을, iOS Apple은 해시된 nonce와 함께 ID 토큰을 Supabase `signInWithIdToken`으로 검증하고, Kakao와 Android Apple은 시스템 브라우저 PKCE로 복귀합니다. Google과 Apple 공급자의 nonce 검사를 유지합니다. 실제 Linked ID의 audience, 네이티브 콜백 및 nonce 설정을 스테이징에서 검증합니다. 로그인 경로에서 처음 등장한 OAuth 신원은 Supabase 계정이 생기더라도 회원가입으로 자동 진행하지 않고, 명시적 회원가입 확인을 거친 뒤에만 온보딩이 시작됩니다. Apple 이름은 최초 승인 때만 사용자 메타데이터에 저장하고 이후 부재로 덮어쓰지 않으며, Private Relay 이메일은 계정 연결 키로 쓰지 않습니다. Apple 계정 삭제 시 토큰 폐기는 `.p8` 키를 서버 비밀값으로 보관하는 운영자 결정이 필요해 아직 구현되지 않았습니다(서버 간 알림 수신·세션 종료는 `pilot-apple-events`가 처리). 스테이징과 운영을 같은 allowlist에 섞지 않습니다. Supabase의 수동 계정 연결은 OFF로 유지합니다. 이미 연결된 공급자는 계정 설정에서 확인합니다. 검증된 공급자 이메일이 일치할 때 적용되는 Supabase 자동 연결 정책은 스테이징에서 계정 조합별로 검증합니다. [PKCE](https://supabase.com/docs/guides/auth/sessions/pkce-flow) · [Redirect URL](https://supabase.com/docs/guides/auth/redirect-urls) · [계정 연결](https://supabase.com/docs/guides/auth/auth-identity-linking)

Apple의 Server-to-server Notification URL은 `https://<SUPABASE_HOST>/functions/v1/pilot-apple-events`입니다. Edge 비밀값 `APPLE_NOTIFICATION_AUDIENCE`에 Apple이 서명한 이벤트의 정확한 앱 식별값을 등록합니다. Apple 공개 키와 서명을 검증하고, 재전송 중복을 제거한 뒤 Apple 연동과 이메일 안내 상태를 갱신합니다. Apple만 연결한 계정의 권한 복구와 삭제 요청은 운영자가 정해진 신원 확인 및 보관 절차로 처리합니다. Private Relay는 발신 도메인을 Apple에 등록하고 전달을 시험합니다. [Apple 계정 알림](https://developer.apple.com/documentation/signinwithapple/processing-changes-for-sign-in-with-apple-accounts) · [한국 요구사항](https://developer.apple.com/news/?id=j9zukcr6)

## PASS 및 얼굴 확인

1. PortOne V2 본인인증 계약·PASS 채널을 준비합니다. `PORTONE_STORE_ID`, `PORTONE_API_SECRET`, `PORTONE_IDENTITY_CHANNEL_KEY`, `DONGNE_PILOT_WEB_ORIGIN`을 해당 Supabase Edge에 등록합니다.
2. 본인인증 복귀 주소는 가입의 경우 `https://<APP_HOST>/onboarding`, 승인된 번호 변경의 경우 `https://<APP_HOST>/settings?section=phone`입니다. 네이티브 앱은 공식 PortOne React Native SDK 시트를 사용하고, 앱 종료·복귀 시 저장된 시도 ID로 서버에 다시 확인합니다. 클라이언트 성공 콜백은 신뢰하지 않으며 서버가 PortOne REST로 같은 요청 ID·채널·환경 및 성인 여부를 확인합니다. 전화번호는 `+82` 정규형의 비가역 비교값으로만 저장하고 CI/DI는 수집하지 않습니다. 도입 전 PASS 결과의 휴대전화 번호 반환과 중복 가입 기준을 계약에서 확인합니다. [PortOne 본인인증 요청](https://developers.portone.io/sdk/ko/v2-sdk/identity-verification-request?v=v2) · [조회 API](https://developers.portone.io/api/rest-v2/identityVerification?v=v2)
3. 얼굴은 운영자가 대면 또는 영상으로 확인합니다. 사용자가 제출한 사진에는 사전 동의를 받으며 촬영 영상이나 얼굴 특징값을 보관하지 않습니다. 운영자가 2단계 인증 후 사진을 열고 대면·영상 중 실제 수행한 방식을 기록합니다. 외부 얼굴 공급자는 별도 승인과 개인정보 검토 후 연결합니다.
4. 얼굴 사진은 운영자 AAL2 확인 후에만 미리보기·승인이 가능하고 열람·승인·재제출 요청이 감사 이벤트로 남습니다. 30일 넘게 검토되지 않은 제출은 재제출 필요 상태로 만료되어 사진이 삭제 큐에 들어가고, 재제출 필요 제출 기록은 30일 후 삭제됩니다. 사진 정리 작업을 쓰려면 `DONGNE_PHOTO_WORKER_SECRET`과 Vault의 `dongne_photo_worker_secret`에 같은 운영 환경 전용 값(최소 32자)을 등록합니다. `dongne_photo_worker_endpoint`는 `https://<SUPABASE_HOST>/functions/v1/pilot-verification`입니다.

## 5,000원 카드 보증금

| 환경 | Edge 설정 |
| --- | --- |
| 공통 | `PORTONE_STORE_ID`, `PORTONE_API_SECRET`, `PORTONE_PAYMENT_CHANNEL_KEY`, `PORTONE_WEBHOOK_SECRET`, `DONGNE_PILOT_WEB_ORIGIN`, `DONGNE_PAYMENT_WORKER_SECRET` |
| Staging | `PORTONE_PAYMENT_CHANNEL_MODE=TEST` |
| Production | `PORTONE_PAYMENT_CHANNEL_MODE=LIVE` |

- 결제 완료 복귀는 `https://<APP_HOST>/payment-return`입니다. PortOne에는 `https://<SUPABASE_HOST>/functions/v1/pilot-payments/webhook`을 등록하고 결제·취소·실패 이벤트를 확인합니다.
- Vault의 `dongne_payment_worker_endpoint`는 `https://<SUPABASE_HOST>/functions/v1/pilot-payments/worker`입니다. `dongne_payment_worker_secret`과 `DONGNE_PAYMENT_WORKER_SECRET`에 같은 환경 전용 값(최소 32자)을 입력합니다.
- 시험 거래를 시작으로 성공·실패·복귀 중단·중복 통지·늦은 취소·부분 반환·전체 반환을 콘솔의 실제 상태와 대조합니다. PG별 허용 도메인과 모바일 앱 복귀는 채널 계약·스테이징 브라우저에서 확인하고 CSP 변경이 필요하면 정확한 대상만 추가합니다.
- 수납·보관·환불 및 사업자 요건, 거래 고지·CS, 결제 자료 보관 기간은 계약과 법률 검토를 마친 뒤 승인합니다. [PortOne 결제 및 취소 API](https://developers.portone.io/api/rest-v2/payment?v=v2)

## 중요 알림

현재 파일럿은 사용자가 별도로 동의한 확인된 이메일로 운영자가 안내를 보낼 수 있습니다. 승인된 발신 계정과 제목·본문을 미리 준비하고, 수신 철회 대상은 목록에서 제외합니다. 결제 내역이나 개인 메시지를 메일 본문에 옮기지 않습니다. 전달 완료는 운영 화면에 기록합니다.

## 위치와 활동 지역

GPS 좌표와 활동 지역을 별도로 저장합니다. 웹의 37개 중심점은 작은 범위에서만 제안합니다. 경계 판정이나 정확한 역지오코딩 기능은 제공하지 않습니다. 네이티브는 OS 역지오코더를 사용하며, 확인할 수 없으면 직접 선택할 수 있습니다. 활동 지역을 수정해도 독립적으로 얻은 물리 위치가 유지됩니다. 매칭 거리 계산은 좌표를 사용합니다.

정확한 자동 확인에는 갱신 절차와 재배포 권한이 확인된 공식 시군구 경계 폴리곤 및 행정구역 코드가 필요합니다. 후보 데이터는 [국가공간정보 VWorld](https://www.vworld.kr/)의 시군구 경계입니다. 오프라인 후보 매핑은 WGS84 좌표로 변환한 폴리곤과 point-in-polygon으로 가능하며 좌표를 외부에 전송할 필요가 없습니다. 현재 매칭은 한글 구·시·군 이름 하나를 받습니다. 광역 지자체가 다른 동명 구는 선택 UI에 표시할 수 있어도, 코드로 구분해 영속화하려면 호환 필드, 기존 데이터 이전 및 매칭 계약 검토가 필요합니다. V17.3에서 중심점 반경, 현재 저장 계약 또는 외부 좌표 전송은 변경하지 않았습니다.
