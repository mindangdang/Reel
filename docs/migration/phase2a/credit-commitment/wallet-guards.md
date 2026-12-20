# T-007 지갑 접근 규칙

## Web 화면과 서버 조회

`frontend/src/app/friend-points.tsx`는 파일 경로로 등록되고 프로필의 크레딧 링크에서 진입한다. 루트 `Stack.Protected`에 이 화면이 따로 포함되지 않으며 `PointWallet`에도 인증·온보딩 전용 리다이렉트가 없다. `useFriendPoints`는 로그인 UID와 화면 focus가 있을 때 사용자별 쿼리 키로 읽는다. 서버 오류는 해당 화면에서 처리된다. 격리 Chromium에서 비인증 직접 접근은 VERIFIED다. 인증 계정의 화면 상태는 STATIC이며 브라우저 실측은 NOT_RUN이다. [라우트·클라이언트 정의](rules.json)

서버는 `public.friend_points('wallet', args)`의 실행 권한을 `authenticated`에 부여한다. 138의 래퍼에서 108, 103의 지갑 정의로 내려가 `active(auth.uid())`를 적용한다. 002의 활성 계정은 `ACTIVE` 프로필, 약관, 성인 신원·인증 요청 기록, 승인된 얼굴/사진 조건을 함께 검사한다. 소유자 ID는 요청 인자에서 선택할 수 없다. 최근 20개 거래, 잔액·부채, 유효 신뢰 이력을 본인 범위로 조회한다.

| 사용자 상태 | Web 직접 URL 화면·리다이렉트 | 서버 데이터 접근(격리 SQL) |
| --- | --- | --- |
| 비인증 | 브라우저 PASS. URL 유지, 내 크레딧 제목 표시, 잔액 미표시·지갑 RPC 0회 | anon EXECUTE 거부, PASS |
| 가입 미완료 | 별도 지갑 route guard 없음. UID가 있으면 서버에 요청할 수 있음 | 프로필 없는 인증 세션 거부, PASS |
| 가입 완료·PASS 미완료 | 화면 자체에서 PASS 유도 리다이렉트 없음. 현행 가입 완료 조건에는 PASS 포함 | 인증 시각을 제거한 합성 ACTIVE 프로필 거부, PASS. 신규 전화 가입 플로우 입증과 구분 |
| PASS 완료 | 프로필의 정상 진입 경로 또는 URL. 조회는 활성 조건 충족 시 가능 | 정상 활성 계정이 본인 행만 반환. 다른 소유자 인자를 넣어도 범위 그대로, PASS |
| 제한·정지 계정 | 경로 자체는 별도 guard 없음. 인증 상태가 유효하다면 요청 가능 | `RESTRICTED` fixture 거부, PASS. 현행 enum에 별도 `SUSPENDED` 없음 |

Web 지갑은 읽기 전용이다. 사용자 역할의 private 원장 직접 SELECT는 격리 검증에서 거부됐으며 DDL의 RLS/ACL로 일반 사용자 직접 변경을 허용하지 않는다. 적립·예치·반환은 각 업무 RPC·트리거에 권한을 검사하고, 운영자 정정도 별도 정책을 적용한다. [검증 내역](test-mapping.md) · [원장 불변식](ledger-invariants.md)

## Swift — NOT_IMPLEMENTED

`ios/Reel/ReelApp.swift`의 웰컴·온보딩·메인 전환, `AppStore`, 메인의 `TeamFlowView`, `OnboardingService`의 서비스 경계를 확인했다. 지갑 화면·라우트·별도 UI 가드·`friend_points` 호출이 없다. 로그인/온보딩 화면 전환은 지갑 권한의 검증 근거가 될 수 없다. 위 다섯 계정 상태 모두 네이티브 지갑 실측 대상이 아직 없다. [규칙 CREDIT-019](rules.json)

## 목표와의 차이

D-04의 전화 가입과 매칭 전 PASS 분리로 가입 완료·PASS 미완료가 독립 사용자 상태가 된다. C-41의 접근 등급은 `user`이고 F-43은 모바일 지갑을 요구한다. 현행 `active` 구현의 PASS 결합을 그대로 가져오면 이 상태의 사용자에게 지갑 데이터가 거부된다. C-41의 `user`를 양 플랫폼에서 어느 시점부터 허용할지, 그에 맞는 Web 직접 링크와 Swift UI 가드를 계약·테스트로 확정해야 한다. D-09의 Web 접근성과 진입 보존, D-08의 조회 전용·구매 경로 배제 및 소유자 한정은 별개 검증 항목이다. [요구사항](../../01_PRODUCT_SPEC.md) · [C-41](../../03_TARGET_ARCHITECTURE.md)
