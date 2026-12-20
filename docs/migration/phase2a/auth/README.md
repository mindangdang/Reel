# Phase 2A · Task 2A-02 — 인증·PASS·동의 규칙 카탈로그

> 기준선: `77a5fef2bab954b7b66f54385bba0b6476e67ee0` (main, PR #55 병합). 브랜치 `phase2a/auth-rules`.
> 선행: Phase 1.5 동결, Wave 1(2A-01 DB 그래프, API 계약 인벤토리, 웹/공급자 인벤토리) 완료.
> 이 문서는 규칙 추출 산출물이며 제품 코드·DB 스키마·운영 환경을 변경하지 않는다. 삭제는 실행하지 않고 분류만 한다.

## 분석 범위와 방법

- 범위: 가입 의도, Kakao·Apple·Google·이메일 인증, 계정 생성·연결, 세션, JWT 검증, 프로필·가입 완료,
  로그아웃·탈퇴·연결 해제, PASS(시도·PortOne·재사용 방지·만료·연령·상태 저장·변경·폐기·얼굴 관계·
  Web/Native 경계·Origin), `active()` 권한 조건 분해, 동의(필수·선택·버전·이력·재동의·철회·탈퇴 보존),
  상태×기능 권한표, RM-34/35 폐기 분류, 테스트 매핑.
- 방법: Wave 1 산출물(`../db-graph/`, `../api-contracts/`, `../web-providers/`)을 탐색 인덱스로 사용하고,
  규칙의 최종 근거는 기준선의 실제 유효 구현에서 확보했다. DB 객체는 마이그레이션 누적 최종 정의
  (superseded된 옛 정의 제외), RLS/Storage policy, Edge Function, Expo/웹/Swift 클라이언트 호출 경로를
  각각 추적했다. 클라이언트 UI 제한과 서버 강제 조건을 규칙마다 구분했다.
- A1 객체 ID는 `../db-graph/objects.json`의 ID를 그대로 사용한다. 단 A1의 기준선은 `0664638`로
  본 기준선과 다르다. 두 기준선 사이 변경은 문서, `_shared/providers.ts` 삭제(RM-01),
  스크립트 2건뿐이라 인증 관련 코드 객체는 동일함을 diff로 확인했다. A1 `definition_source`가
  최종 정의 위치와 다른 경우(예: `function:app_private.active(uuid)`) `source_refs`에는 직접 확인한
  최종 정의 위치를 적었다.
- AS-IS 동작과 확정된 TO-BE 요구사항(D-04 전화 가입+매칭 전 PASS 서버 강제, D-05 Supabase 6자리
  SMS OTP, D-11 JWT Bearer+서버 authz, OD-17 `ios/` UI 정본)을 구분했다. OD-23(Clean Baseline 채택)은
  미결정이므로 전제하지 않고 양쪽 영향을 기록했다. 미결정 정책은 OD에 연결하고, 확인되지 않은
  동작(운영 대시보드 상태 등)은 UNKNOWN으로 기록했다([unresolved.md](unresolved.md)).

## 산출물

| 파일 | 내용 |
|---|---|
| [rules.json](rules.json) | 인증·PASS·동의 규칙 80건 (AUTH-001~AUTH-080) |
| [state-transitions.md](state-transitions.md) | 상태 전이, `active()` 분해, 상태×기능 접근 권한표 (AS-IS/TO-BE) |
| [dependency-roots.json](dependency-roots.json) | 규칙별 A1 객체 ID 의존성 시작점 (rules와 1:1) |
| [target-gap.md](target-gap.md) | D-04/D-05/D-11 현행·목표 차이, 폐기·변경 후보 (RM-34/35, Apple, PortOne 분리) |
| [test-mapping.md](test-mapping.md) | 규칙별 테스트 근거, 실행 결과, 검증 스크립트 결과 |
| [unresolved.md](unresolved.md) | UNKNOWN, OD 연결, OWNER_ACTION, 후속 확인 |

규칙 ID 구간: AUTH-001~034 인증 흐름, AUTH-035~062 PASS·`active()`, AUTH-063~075 동의·계정 상태,
AUTH-076~080 보완(교통 동의·얼굴 제출 동의·운영자 인증·레거시 relay·mock 계정).

> **KEEP caveat**: `disposition: KEEP`은 재사용 후보를 의미한다. 실제 재사용 승인에는 관련 테스트
> 검증이 필요하며, 본 카탈로그의 규칙 대부분은 정적 분석(`evidence: STATIC`) 근거다.

## 핵심 결과

1. **현행 게이트 구조가 D-04와 정반대다 (P0).** PASS는 가입 온보딩 내부 단계이고, 가입 확정
   (PENDING→ACTIVE 전이)·프로필 저장·Team Formation·매칭이 전부 `active()`(ACTIVE+약관+PASS+얼굴+
   연령+검증 레코드+프로필) 뒤에 있다(AUTH-025/027/038/057/059/061). "가입 완료, PASS 미완료"
   (`user` 등급) 상태가 현행 전이·게이트로 표현되지 않는다. `active()` 직접 호출자는 A1 edges 기준
   고유 157개 객체(189 edge)이며, 이들의 게이트 재배치가 Phase 2B 권한 모델의 핵심 작업이다.
2. **전화번호 SMS OTP가 전면 부재하다 (P0).** 발송·검증·SMS 공급자·계정 연결 계약이 모두 신규이고
   Swift는 4자리 mock UI뿐이다(AUTH-013). D-05의 6자리 Supabase Auth SMS OTP로 교체가 필요하다.
3. **탈퇴가 상태 전이에서 멈춘다 (P0).** `delete_request`는 status 전이+푸시 토큰 삭제까지만 수행하고
   auth.users 삭제·세션 폐기·개인정보 파기·Apple 토큰 폐기 코드가 없다(AUTH-030/032/074).
   Apple 서버 알림 수신(연결 해제 정리)은 있으나 outbound revoke와는 별개다.
4. **미성년·번호 불일치·중복 신원의 간극 (P0).** 연령 판정은 DB에서 서버 강제되나 미성년 판정 후
   계정 상태 기록·재가입 차단이 없고(AUTH-044), PASS 전화번호와 계정 전화번호 불일치는 검사 없이
   조용히 바인딩되며(AUTH-048, C-04 요구와 반대), 중복 신원 기준은 CI/DI가 아닌 전화 다이제스트라
   번호 재발급·공유 시 구제 경로가 없다(AUTH-045).
5. **실 PASS는 CONFIG_REQUIRED 3중이다 (P0).** Edge env 3종(없으면 503), 웹 origin env(없으면
   네이티브·워커 포함 전 액션 403), DB 스위치+정책 버전이 모두 필요하고 실공급자 검증은 미수행이다
   (AUTH-051/055). 실환경 설정 상태는 UNKNOWN이다.
6. **동의는 이중 체계이고 재동의 강제가 부분적이다.** 버전 단위 기록과 무검증 레거시 `terms` 액션이
   공존하고(AUTH-064/065), 버전 상향 시 매칭 등은 차단되나 채팅·지갑 등 `active()` 기반 기능은
   서버에서 계속 열린다(AUTH-068). Swift 동의는 게이트만 있고 서버 기록이 없으며 항목 체계가
   서버 일괄 동의와 불일치한다(AUTH-070, OD-17상 서버 기록이 Swift 항목을 따라가야 한다).
7. **Swift 인증 실구현은 0이다.** Release 로그인 차단, 세션/Keychain/로그아웃/의도 바인딩 부재,
   `deleteAccount` 동기 no-op(AUTH-033). Expo 규칙의 이식이 Phase 3 본체다.
8. **Kakao·이메일 OTP 잔재는 클라이언트에 국한된다.** RM-34/35 삭제 범위가 명확하며, 전화 인증
   재사용 가능 공통 로직(가입 의도 기록, `shouldCreateUser` 원칙)과 PASS 공유 의존성(PortOne 공유
   env·로더)을 분리했다([target-gap.md](target-gap.md)). Apple 로그인은 F-01 REQUIRED로 유지 대상이다.

## 집계

규칙 80건.

| 축 | 집계 |
|---|---|
| disposition | MODIFY 37 / KEEP 22 / NEW_REQUIRED 8 / UNDECIDED 7 / RETIRE 6 |
| evidence | STATIC 79 / INFERRED 1 (AUTH-034 익명 인증 경계) |
| test_status | PASS 3 / NOT_RUN 55 / NO_TEST 22 |

`test_status: PASS`는 격리 환경에서 실제 실행해 통과한 Node 계약 테스트가 규칙을 직접 검증하는
경우만이다(실행 자체는 6파일 26케이스 전부 통과, 부분 검증 규칙은 NOT_RUN으로 표기). 나머지는 테스트가 존재해도 NOT_RUN으로 표기했다. 실공급자(Kakao/Apple/Google/
PortOne/SMS) 검증 테스트는 0건이다. 상세는 [test-mapping.md](test-mapping.md).

## Done Criteria 자체 점검

- [x] 인증·가입·PASS·동의 흐름 추출 완료 — rules.json AUTH-001~080, 흐름 서술은
  [state-transitions.md](state-transitions.md)
- [x] `active()`의 실제 권한 조건 분해 완료 — 9조건 분해표와 의존 호출자 집계
  ([state-transitions.md](state-transitions.md) §2)
- [x] 인증 단계별 접근 권한표 작성 — 상태 5종×기능 8종, AS-IS/TO-BE 분리
  ([state-transitions.md](state-transitions.md) §3)
- [x] D-04/D-05/D-11과 현행 구현 차이 기록 — [target-gap.md](target-gap.md) §1
- [x] Kakao·이메일 OTP 제외 후보 및 공유 의존성 구분 — [target-gap.md](target-gap.md) §2~§4
- [x] 규칙별 소스·객체·테스트 근거 연결 — rules.json의 `source_refs`/`object_ids`/`test_refs`,
  dependency-roots.json
- [x] JSON 유효성 및 규칙 ID 중복 검사 — 검증 스크립트 실행, 오류 0건 (독립 리뷰 지적 반영 후 재검사)
  ([test-mapping.md](test-mapping.md) §4)
- [x] 미확인 사항 및 미결정 정책 명시 — [unresolved.md](unresolved.md)
- [x] `git diff --check` PASS — PR 본문에 결과 기재
- [x] 지정 경로 외 변경 0건 — `docs/migration/phase2a/auth/` 7파일만 추가
