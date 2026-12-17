# 인증·결제 공급자 설정

각 공급자에서 승인받은 프로젝트와 채널을 사용합니다. 변경 전후의 시험 결과는 공급자별로 기록합니다.

## OAuth

| 공급자 | 운영자 설정 | 공급자 시험 |
| --- | --- | --- |
| Kakao | 앱에서 카카오 로그인을 켜고 REST API 키와 OAuth 보안 설정을 Supabase에 연결합니다. 승인받은 항목만 요청합니다. | 이메일 미제공, 인앱 브라우저 안내, Safari·Chrome 복귀, 연결 해제와 재로그인. [Kakao 설정](https://supabase.com/docs/guides/auth/social-sign-in/auth-kakao) |
| Google | 외부 동의 화면과 웹 Client를 만듭니다. 테스트와 운영 클라이언트를 분리하고 계정 선택과 최소 스코프를 확인합니다. | 신규·기존 계정, 로그인 취소, 만료, 기존 연결 상태와 계정 전환. [Google 설정](https://supabase.com/docs/guides/auth/social-sign-in/auth-google) |
| Apple | Primary App ID, Services ID, HTTPS 도메인과 return URL을 연결합니다. 키는 안전하게 보관하고 Client Secret 교체 일정을 기록합니다. | 최초 로그인과 이름 미제공, Private Relay, 서명된 이메일·동의·계정 상태 변경 통지. [Apple 설정](https://supabase.com/docs/guides/auth/social-sign-in/auth-apple) |

공급자 콘솔의 리디렉션은 `https://<SUPABASE_HOST>/auth/v1/callback`입니다. Supabase의 Site URL은 배포 origin, Redirect Allowlist는 `https://<APP_HOST>/auth-callback`을 등록합니다. 스테이징과 운영을 같은 allowlist에 섞지 않습니다. Supabase의 수동 계정 연결은 OFF로 유지합니다. 이미 연결된 공급자는 계정 설정에서 확인합니다. 검증된 공급자 이메일이 일치할 때 적용되는 Supabase 자동 연결 정책은 스테이징에서 계정 조합별로 검증합니다. [PKCE](https://supabase.com/docs/guides/auth/sessions/pkce-flow) · [Redirect URL](https://supabase.com/docs/guides/auth/redirect-urls) · [계정 연결](https://supabase.com/docs/guides/auth/auth-identity-linking)

Apple의 Server-to-server Notification URL은 `https://<SUPABASE_HOST>/functions/v1/pilot-apple-events`입니다. Edge 비밀값 `APPLE_NOTIFICATION_AUDIENCE`에 Apple이 서명한 이벤트의 정확한 앱 식별값을 등록합니다. Apple 공개 키와 서명을 검증하고, 재전송 중복을 제거한 뒤 Apple 연동과 이메일 안내 상태를 갱신합니다. Apple만 연결한 계정의 권한 복구와 삭제 요청은 운영자가 정해진 신원 확인 및 보관 절차로 처리합니다. Private Relay는 발신 도메인을 Apple에 등록하고 전달을 시험합니다. [Apple 계정 알림](https://developer.apple.com/documentation/signinwithapple/processing-changes-for-sign-in-with-apple-accounts) · [한국 요구사항](https://developer.apple.com/news/?id=j9zukcr6)

## PASS 및 얼굴 확인

1. PortOne V2 본인인증 계약·PASS 채널을 준비합니다. `PORTONE_STORE_ID`, `PORTONE_API_SECRET`, `PORTONE_IDENTITY_CHANNEL_KEY`, `DONGNE_PILOT_WEB_ORIGIN`을 해당 Supabase Edge에 등록합니다.
2. 본인인증 복귀 주소는 가입의 경우 `https://<APP_HOST>/onboarding`, 승인된 번호 변경의 경우 `https://<APP_HOST>/settings?section=phone`입니다. 서버가 PortOne REST로 같은 요청 ID·채널·환경 및 성인 여부를 확인합니다. 전화번호는 정규화된 비가역 비교값으로만 저장합니다. 도입 전 PASS 결과의 휴대전화 번호 반환과 중복 가입 기준을 계약에서 확인합니다. [PortOne 본인인증 요청](https://developers.portone.io/sdk/ko/v2-sdk/identity-verification-request?v=v2) · [조회 API](https://developers.portone.io/api/rest-v2/identityVerification?v=v2)
3. 얼굴은 운영자가 대면 또는 영상으로 확인합니다. 사용자가 제출한 사진에는 사전 동의를 받으며 촬영 영상이나 얼굴 특징값을 보관하지 않습니다. 운영자가 2단계 인증 후 사진을 열고 대면·영상 중 실제 수행한 방식을 기록합니다. 외부 얼굴 공급자는 별도 승인과 개인정보 검토 후 연결합니다.
4. 사진 정리 작업을 쓰려면 `DONGNE_PHOTO_WORKER_SECRET`과 Vault의 `dongne_photo_worker_secret`에 같은 운영 환경 전용 값(최소 32자)을 등록합니다. `dongne_photo_worker_endpoint`는 `https://<SUPABASE_HOST>/functions/v1/pilot-verification`입니다.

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

## 위치와 행정구역

현재 구현: 네이티브는 기기 지오코더 결과를 구·시·군 토큰으로 정규화하고,
웹은 좌표를 기기 밖으로 보내지 않은 채 중심점 기반 추정(표시 후 사용자
확인) 또는 수동 입력으로 폴백합니다. GPS 지점과 희망 지역은 독립적으로
저장합니다(마이그레이션 162). 한계는 중구·서구·강서구처럼 여러 도시에 같은
이름이 있는 구를 토큰만으로 구분할 수 없다는 점입니다.

결정 후보(유료 지도 계약 없이 가능한 순서):

1. 현행 유지 + 수동 확인 강화: 비용 없음. 중복 이름 지역은 사용자가 도시를
   함께 입력하도록 안내합니다.
2. Kakao 로컬 API 좌표→행정구역 변환을 서버(Edge)에서 호출: 기존 Kakao
   경로 연동과 같은 REST 키를 서버 전용으로 사용합니다. 좌표가 제3자로
   전송되므로 위치정보 동의·처리방침 반영이 필요합니다.
   [Kakao 로컬 API](https://developers.kakao.com/docs/latest/ko/local/dev-guide)
3. 공식 행정구역 경계/코드 데이터 적재: 행정안전부 법정동코드
   (공공데이터포털, 무료, https://www.Data.go.kr/en/data/15077871/openapi.do)와
   경계 데이터를 DB에 넣고 PostGIS로 판정합니다. 시군구 코드(5자리)를
   안정 식별자로 저장하면 중복 이름 문제가 사라지지만, 저장 형식 변경이
   매칭 그룹핑에 영향을 주므로 별도 마이그레이션과 데이터 갱신 절차가
   필요합니다.

권고: 출시 전 1로 시작하고, 지역 정확도가 매칭 품질의 병목으로 확인되면
3(코드 기반)을 도입합니다. 2는 좌표 제3자 전송 동의 부담 때문에 후순위입니다.
