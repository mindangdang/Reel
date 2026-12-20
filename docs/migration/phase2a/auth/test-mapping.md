# 규칙별 테스트 근거 (2A-02)

> 기준선 `77a5fef`. 테스트 존재와 테스트 통과를 구분한다. `test_status: PASS`는 이 작업에서
> 격리 실행해 통과한 것만이며, 나머지는 존재해도 NOT_RUN, 없으면 NO_TEST다.
> 규칙별 `test_refs`/`test_status`는 [rules.json](rules.json)에 있다.

## 1. 인벤토리 요지

- **실공급자 검증 0건.** 인증·PASS·동의의 모든 테스트가 mock/fixture/합성 응답 기반이다.
  PortOne은 fetch 주입, OAuth는 mock 계정, PASS는 proof 직접 주입, 전화 OTP는 demo 4자리뿐이다.
- Frontend 단위(Jest): 인증·PASS·동의 핵심 6파일 32케이스(auth-config 5, auth-intent 9,
  oauth-flow 2, pass-attempt 4, session-storage 7, env-validation 5) + 인접 3파일 13케이스.
- Node 계약: pilot-providers 3(PortOne 바인딩·Apple 클레임·전화 정규화), webhook 1,
  portone-payment 4, scripts 3파일 18케이스.
- DB 통합: `infrastructure/supabase/tests/`는 없고 전부 `frontend/tests/integration/`에서
  database 스위트 21개로 실행된다. 핵심은 pilot-readiness(동의 버전·PASS·얼굴·Apple relay),
  social-groups 32 subtest 중 인증 2개, release-security, team-onboarding.
  DB 테스트는 `request.jwt.claims`를 직접 세팅해 JWT 검증을 우회한다.
- E2E `socialing` 1스위트, Edge Deno 3파일(pilot-verification 등 진입점 테스트 없음),
  backend pytest 37케이스(인증 직접은 gateway Origin+Bearer 등), iOS XCTest 51케이스
  (demo/unconnected만).

## 2. 규칙 축 매핑 (판정: ● 직접 검증 / ◐ 부분·간접 / ○ NO_TEST)

| 규칙 축 | 판정 | 근거 테스트 | 공백 |
|---|---|---|---|
| 가입의도 login/register (AUTH-001~004) | ● | auth-intent 9, oauth-flow 2, e2e Apple 미가입 전환 | 전화 가입 의도 구분 없음 |
| Kakao 로그인 (AUTH-010/011) | ◐ | auth-config/env 파싱, e2e 버튼·mock 재로그인 | 실 OAuth 왕복 없음 |
| Apple 로그인 (AUTH-009) | ◐ | nonce 쌍, 최초 이름, pilot-providers 클레임 | 실 토큰 검증, revoke ○ |
| Google 로그인 (AUTH-008) | ◐ | client ID 검증, mock 레지스트리 | 실 네이티브 로그인 없음 |
| 이메일 OTP (AUTH-012) | ◐ | register만 생성 규칙 | 제품 흐름 자체 테스트 없음 |
| 계정 연결 (AUTH-015) | ○ | — | 연결/해제/병합 전부 NO_TEST |
| 세션 저장·복원 (AUTH-016~018) | ● | session-storage 7, oauth-flow 경합 | refresh 만료·revoke 후 무효화 ○ |
| JWT Bearer D-11 (AUTH-019~021) | ◐ | backend gateway Origin+Bearer | Edge 진입점 JWT 검증 없음 |
| 프로필·가입완료 (AUTH-023~026) | ● | social-groups 새 계정 케이스 | 전화 가입 경로 없음 |
| 로그아웃 (AUTH-029) | ◐ | e2e 로그아웃→재로그인 | 서버 세션 revoke 확인 없음 |
| 탈퇴 (AUTH-030/032) | ○ | e2e는 링크 노출만, iOS demo 삭제 | 실행·파기·재가입·Apple revoke NO_TEST |
| PASS 시도 수명주기 (AUTH-035~039) | ● | pass-attempt 4, pilot-readiness | 시도 횟수 제한·잠금 ○ |
| PortOne 결과 바인딩 (AUTH-040/041) | ● | pilot-providers 3 | 실 PortOne 호출·웹훅 ○ |
| PASS 재사용 방지 (AUTH-043) | ◐ | 동일 신원 중복 거부, 타 계정 attempt 거부 | 완료 attempt 재사용 케이스 없음 |
| PASS 만료 (AUTH-036/062) | ◐ | 클라이언트 시도 15분 만료 | 서버 만료·인증 유효기간 ○ |
| PASS 연령 게이트 (AUTH-044) | ● | pilot-readiness 미성년 거부, iOS 19세 미만 차단 | 경계값(만 19세 당일) 없음 |
| `active()` 게이트 (AUTH-027/057) | ◐ | social-groups 전이, e2e-db 직접 assert 1건 | 조건 조합 단위 검증 없음. 대부분 ACTIVE seed로 우회 |
| PASS 게이트 위치 D-04 (AUTH-061) | ○ | — | 현행 테스트는 가입 중 PASS 순서를 고정해 TO-BE와 충돌 |
| PASS–얼굴 관계 (AUTH-050) | ◐ | pilot-readiness 사진 reserve·승인 | 동일인 판정, 얼굴만 완료 상태 ○ |
| PASS Origin/채널 (AUTH-051) | ◐ | pilot-providers channel/store 바인딩 | 복귀 URL Origin 검증 ○ |
| 동의 필수/선택 (AUTH-064/069/070) | ◐ | e2e 동의 클릭, pilot_access consent | 필수 거부 차단·선택 미동의 허용 명시 케이스 없음 |
| 동의 버전 (AUTH-063/064) | ◐ | pilot-readiness 잘못된 version 거부 (유일) | 버전 상향 재동의, 항목별 버전 ○ |
| 재동의 (AUTH-068) | ○ | — | 정책 변경 재동의 NO_TEST |
| 동의 철회 (AUTH-071/072) | ◐ | invitation/transit/사진 공유 철회 | 필수 동의 철회=탈퇴 연동 ○ |
| 전화 OTP D-05 (AUTH-013) | ○ | iOS demo 4자리뿐 | 발송/검증/만료/제한 전부 NO_TEST |
| 전화번호 중복 (AUTH-045/046) | ◐ | 정규화, 동일 전화 타 계정 거부 | 전화 가입 시 OAuth 계정 충돌 처리 ○ |

## 3. 실행 결과

환경: Node v24.22.1, Python 3.12.3, psql 존재. node_modules 미설치(루트·frontend 모두),
uv/deno/swift/xcodebuild/supabase CLI 부재. 설치하지 않고 의존성 없는 `node --test` 단일 파일만
격리 실행했다. 실행 후 레포 clean 확인.

### 실행함 (전부 PASS, 6파일 26케이스)

| 명령 | 결과 |
|---|---|
| `node --test frontend/tests/integration/pilot-providers.test.mjs` | 3 pass / 0 fail |
| `node --test frontend/tests/integration/webhook.test.mjs` | 1 pass / 0 fail |
| `node --test frontend/tests/integration/portone-payment.test.mjs` | 4 pass / 0 fail |
| `node --test scripts/app-links.test.mjs` | 3 pass / 0 fail |
| `node --test scripts/build-pilot-web.test.mjs` | 4 pass / 0 fail |
| `node --test scripts/ci-checks.test.mjs` | 11 pass / 0 fail |

이 실행이 규칙을 직접 검증하는 경우(AUTH-040/041/046)만 `test_status: PASS`로 표기했다.
부분 검증(AUTH-006 빌드 설정만, AUTH-031 클레임 파싱만, AUTH-053 상태 매핑만,
AUTH-056 결제 관찰 로직)은 NOT_RUN으로 표기했다.

### NOT_RUN + 사유

| 대상 | 사유 |
|---|---|
| Frontend Jest 단위 전체 (인증 6파일 32케이스 포함) | node_modules 미설치, jest/jest-expo 부재 |
| DB 스위트 21개 (pilot-readiness, social-groups, release-security, team-onboarding 등) | Supabase CLI 네이티브 런타임 부재 — 격리 스택 기동 불가 |
| E2E socialing, test:security:web | Playwright 미설치 + 격리 스택 + Expo 서버 필요 |
| Edge Deno 테스트 3파일 | deno 부재 |
| Backend pytest 37케이스 | uv 부재, pytest 없음 |
| iOS XCTest 51케이스 | Linux 환경, Xcode/Simulator 부재 |

문서상 main CI green 기록은 기준선 이전 `8d119cf`의 것이다(02 §1). 현 기준선 CI 상태는
이 PR의 CI 결과로 확인하며 PR 본문에 기재한다. 테스트 존재를 현 기준선 통과로 취급하지 않는다.

## 4. 산출물 검증 스크립트

규칙 JSON에 대해 다음을 검사하는 스크립트를 실행했다 (방법: Python, 레포 파일 시스템 대조).

- rules.json 스키마: 필드 15개 누락/추가, 타입, enum(disposition/evidence/test_status) 유효성
- 규칙 ID 형식(`AUTH-\d{3}`)과 중복
- dependency-roots.json의 rule_id가 rules와 정확히 1:1 대응하는지, 필드 구성
- `object_ids`/`root_ids`가 A1 db-graph `objects.json`에 실존하는지
  (없는 참조는 dependency-roots의 `unresolved_refs`로 분리)
- `source_refs`/`test_refs`의 경로 실존과 라인 번호가 파일 길이 이내인지 전수 검사

결과: **rules=80, roots=80, errors=0**. 최초 검사에서 인용 라인 4건이 파일 길이를 초과해
실제 위치로 수정했고, 독립 리뷰에서 지적된 의존성 루트 조각·객체 연결 누락을 수정한 뒤
재검사해 통과했다. 내부 문서 링크와 `git diff --check`,
지정 경로 외 변경 0건, 비밀값 패턴 스캔 결과는 PR 본문에 기재한다.

## 5. 폐기·신규 테스트 후보

폐기 후보: auth-intent의 mock 레지스트리·공급자 문구 케이스, oauth-flow 2케이스,
e2e 공급자 버튼·테스트 PASS/얼굴 흐름, social-groups의 terms→mock_identity→mock_face 순서 강제
(D-04와 충돌, active 전이 골격은 재사용), iOS demo 4자리 코드, DB fixture의 email provider seed.

신규 필요(NEW_REQUIRED): 전화 OTP 6자리 전 흐름, PASS 게이트 위치(가입·draft 허용/매칭 진입
차단/한쪽만 PASS인 팀 차단), `active()` 조건 조합, PASS 서버 만료·재사용·CI 중복, 동의
필수/선택/재동의/철회-탈퇴 연동, 탈퇴 실행·Apple revoke, 계정 연결, Edge 진입점 JWT/Origin,
Apple revoke 이벤트, 세션 refresh 만료·로그아웃 후 토큰 재사용 거부.
