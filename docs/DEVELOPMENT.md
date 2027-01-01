# 개발 기준

> 적용 범위 (2026-12-20): SwiftUI가 유일한 정식 모바일 클라이언트이며 Expo/React Native는 전환 완료까지 동결된 참조 구현입니다(D-07). 아래 Expo 절은 참조 구현과 웹 표면(D-09) 유지·체험에 적용되며, 신규 모바일 기능의 기준이 아닙니다. Apple Developer·App Store 배포 설정은 아직 진행하지 않았으므로(D-10) EAS 제출 안내는 현재 출시 경로가 아닙니다. 제품 요구사항은 [migration/01_PRODUCT_SPEC.md](migration/01_PRODUCT_SPEC.md) §0(승인 50개), 기술 아키텍처는 [migration/03_TARGET_ARCHITECTURE.md](migration/03_TARGET_ARCHITECTURE.md) §0와 [migration/product-policy-delta/p0-b/](migration/product-policy-delta/p0-b/00-design-overview.md), 실행 단계는 [migration/06_EXECUTION_ROADMAP.md](migration/06_EXECUTION_ROADMAP.md) §4.10이 정본입니다. 자동 라운드·묵시 동의·크레딧 예치·ASSIGN 자동 성립·독립 일상 공유는 폐기·대체됐습니다. Reel의 UI/UX 디자인 정본은 `../ios/` 경로 내부의 SwiftUI 디자인 체계로 단일화한다. 그 외 기존 디자인 지침은 폐기되었으며 신규 구현의 참조 기준으로 사용하지 않는다. SwiftUI 개발·실행 기준은 [../ios/README.md](../ios/README.md)를 따릅니다. 현재 진행 상태(main `96afe96`, Sprint 1~4 로컬 구현 병합, P7 통합·Gate 2 준비, 공급자 연결은 P8)는 [migration/06_EXECUTION_ROADMAP.md](migration/06_EXECUTION_ROADMAP.md) §2.2가 정본입니다.

## Expo

- (참조 구현·웹 표면 한정) Expo와 React Native 화면은 모바일, 성능, iOS·Android·웹 호환성을 우선합니다. Expo, EAS, React Native API를 바꾸기 전에 `package.json`에서 Expo 메이저 버전을 보고 같은 버전 문서를 읽습니다. 추가 API는 공식 문서 색인에서 찾습니다. [프로젝트 SDK 58](https://docs.expo.dev/versions/v58.0.0/) · [Expo 문서 색인](https://docs.expo.dev/llms.txt)
- Expo CLI는 `frontend/`에서 실행합니다. 패키지는 Expo 권장 모듈과 설치된 스킬을 먼저 확인하고, `npx expo install <package>`으로 추가합니다. 버전 불일치는 `npx expo-doctor`와 `npx expo install --fix`로 확인·해결합니다. `bun.lock`이 있는 환경에서는 `npx` 대신 `bunx`를 씁니다.
- 화면 진입은 Expo Router의 `frontend/src/app`과 `_layout.tsx`에 둡니다. `Link`, `router`, `useLocalSearchParams`는 `expo-router`에서 가져옵니다. 화면 상태, API 계약과 도메인 로직은 `frontend/src/features`에 둡니다. [Expo Router](https://docs.expo.dev/router/introduction.md)
- `frontend/ios/`, `frontend/android/`는 Continuous Native Generation을 따릅니다. 네이티브 설정은 `frontend/app.json`과 설정 플러그인에서 관리합니다. Expo Go에 없는 모듈은 `npx expo run:ios`, `npx expo run:android` 또는 EAS 개발 빌드에서 실행합니다.
- (현재 출시 경로 아님, D-10) 클라우드 빌드·서명·출시는 `npx eas-cli@latest build`, `npx eas-cli@latest submit`, 무선 업데이트는 `npx eas-cli@latest update`를 사용합니다. Bun 환경에서는 `bunx eas-cli`를 사용합니다. [EAS 안내](https://docs.expo.dev/eas/index.md)

## 체험 DB

`npm run demo`는 현재 체크아웃에 연결된 별도 로컬 DB를 사용합니다. 마이그레이션을 적용한 뒤 `fixtures/demo/socialing.sql`에서 성인 태권도 참가자 100명을 준비합니다. A–F는 각각 앱에서 가입합니다. 브라우저와 DB 회귀 검사는 각자의 임시 스택에서 실행합니다.

스택 확인은 `npm run demo:status`, 웹 종료 후 체험 데이터 초기화는 `npm run demo:reset`을 사용합니다. [직접 체험 순서](SCENARIOS.md)

## 코드와 데이터

- TypeScript strict를 유지합니다. DB 변경은 Supabase 마이그레이션으로 추가합니다. 새 RPC의 요청·응답 타입을 구체적으로 정의하고 외부 응답을 화면에 전달하기 전에 검증합니다. 공개 RPC 타입은 로컬 마이그레이션 적용 후 다시 생성합니다. [DB 타입 생성](ARCHITECTURE.md#db-타입-갱신)
- 기능 외부에 공개하는 요청과 타입은 `api.ts`와 `contract.ts`에 둡니다. 다른 기능에서 조합하는 화면은 `scripts/check-imports.mjs`에 소비자와 용도를 기록합니다. 초안은 폼에서, 서버 캐시는 계정별 요청 키에서 관리합니다. [기능 경계](ARCHITECTURE.md#기능-경계)
- 비공개 정보, 외부 제공자 연결, 권한과 상태 변경 규칙은 서버에 둡니다. 탐색·신청·동의·예약·결제·질문·채팅·참석·호감의 판정은 [P0-B 설계](migration/product-policy-delta/p0-b/00-design-overview.md)와 계약 PP-C-01~34를 따릅니다. 전원 명시적 동의 후 임시 예약을 획득하고, 개인당 현금 10,000원 전원 결제 완료 시 Meeting이 확정됩니다. 공개 범위와 운영 Mock 차단을 먼저 검사하고, 외부 연동은 승인된 스테이징에서 검증합니다.
- UI/UX 디자인 정본은 `../ios/` 내부 SwiftUI 디자인 체계입니다([../ios/README.md](../ios/README.md), `../ios/Reel/` 구현). `ios/` 외부의 기존 디자인 지침은 폐기되었으며 신규 SwiftUI·웹 디자인의 참조 기준으로 사용하지 않습니다. Expo 참조 구현의 기존 토큰·컴포넌트는 현행 실행을 위해 유지될 뿐 디자인 기준이 아닙니다.
- 탐색과 공개 프로필의 접근 조건은 DB에서 강제합니다. 실제 프로필 사진 최소 1장이 탐색 자격이며 AI 사진은 표시 후 추가만 허용하고, 사진은 탐색 인가 관계 안에서만 공개하며, 본인인증용 사진·얼굴 확인 원본은 후보에게 공개하지 않으며 공개용 사진과 저장소·접근 권한을 논리적으로 분리합니다(2026-12-20 OD-07/OD-13 결정). 연락처 기반 회원 검색은 폐기됐고 지인 차단 해시는 보호하며, 매칭에는 지역 단위 정보만 쓰고 정확한 GPS 좌표는 매칭 입력·점수화에 쓰지 않으며 원본 GPS를 영구 보존하지 않습니다(OD-08). 그룹 채팅은 예정 종료 시점에 종료하고 Group 유지 투표(24시간)와 분리하며, 기록 보존·삭제는 OD-B8 결정 후 적용하고 접근 차단과 물리적 삭제를 구분합니다. 전화번호·정확한 위치 원문과 스토리 문구는 로그·분석 이벤트에 추가하지 않습니다. 기존 그룹·결제·정산 기록은 기존 환경 종료 승인 전까지 전진 마이그레이션으로 보존합니다. Clean Baseline 채택은 OD-23으로 확정됐으나 프로비저닝·종료는 별도 승인 대상입니다. 실제 PG 연동은 P8 승인 전까지 금지합니다. [서버 규칙](ARCHITECTURE.md#서버-규칙)

- (보조면 유지 여부는 OD-06 미결정) 새 활동과 동의어·프리셋은 운영자의 **만남 활동 카탈로그**에서 관리합니다. 요청에서 받은 활동 ID와 사용자 입력은 서버 카탈로그의 정책으로 검증합니다. 기능에 따른 기준은 [V6.2 활동 매칭](ARCHITECTURE.md#v62-활동-매칭)을 참고합니다.
- (OD-11 결정 전 임시 기준) 자연어 분석은 로컬 Gemma로만 실행합니다. 원격 LLM 모드 존재와 AI 공급자·비용·개인정보 정책은 OD-11에서 결정합니다. 원문을 로그나 분석 이벤트에 저장하지 않고 모델 연결이 없어도 상세 조건을 직접 편집할 수 있게 합니다.
- 대표 상황과 시간·계절 추천은 카탈로그의 프리셋에서 관리합니다. Plan 공개는 팀 단위 규칙(동시 공개 최대 3개)을 따르고, 자격과 조건은 탐색·신청·동의 시 서버에서 다시 검사합니다. [V6.2.1 서버 구조](ARCHITECTURE.md#v621-상황별-탐색과-그룹-모집)
- 독립적인 작업과 상세에는 주소가 있는 페이지를 씁니다. 짧은 선택은 현재 화면이나 한 단계의 시트에서 엽니다. 뒤로가기가 있는 조회는 기존 화면 위에 열고, 이미 변경이 끝난 로그인이나 호환 경로는 주소를 교체합니다. 브라우저 뒤로가기와 계정 전환을 확인합니다. [이동과 상태](ARCHITECTURE.md#v622-친구-홈과-스토리)

새 코드는 규칙과 데이터를 소유하는 기능에 둡니다. 여러 기능에서 동일한 표시·조작에 쓰고 업무 상태에 의존하지 않는 UI는 공통 컴포넌트로 옮길 수 있습니다. 새 의존성은 기존 코드로 구현할 수 있는지, 해당 클라이언트(Expo 참조 구현·웹·Swift) 지원 범위와 설치·번들 비용을 확인한 뒤 추가합니다. 레거시 코드는 앱 링크, 실험 플래그, 스크립트, SQL 적용 이력을 추적한 뒤 제거하거나 유지 근거를 기록합니다.

## 변경 후 확인

| 변경 | 실행 |
| --- | --- |
| 로컬 환경 | `npm run test:preflight`, 실제 격리 DB 기동은 `npm run test:preflight -- --probe` |
| 공통 | `npm run lint`, `npm run typecheck`, `npm test` |
| 코드 경계·가져오기 | `npm run test:structure` |
| UI·이미지 등 앱 디자인 | `npm run test:design`, 모바일·데스크톱의 라이트·다크 화면 렌더링 |
| AI 게이트웨이 | `npm run test:ai-gateway` |
| 서버 규칙 | `npm run test:db -- <검사명>` |
| 웹 흐름 | `npm run test:e2e` |

현재 기능의 권한·원장·참가 검증은 [DB 통합 테스트](TESTING.md#로컬-db와-브라우저에서-확인)를 사용합니다. 대표 흐름은 Chromium에서 실행합니다. 기존 로컬 합성 데이터는 `npm run cleanup:legacy -- --dry-run`으로 확인합니다. 이전 체험·폐기 테스트 스택 선택과 복구 명령은 [로컬 데이터 정리](V13.2.1_REPORT.md#로컬-데이터-정리)를 참고합니다.

검증할 때 `npm run test:legacy`로 폐기 경로의 재도입을 검사합니다. 적용된 마이그레이션은 Git 이력과 새 DB 설치 절차의 일부로 보관합니다. 기능별 정상·경계·동시성·권한은 현재 경로에서 검증합니다.

변경 중에는 관련 DB 스위트와 업그레이드 버전만 골라 검증할 수 있습니다. 계획상 실행해야 할 하위 작업의 skip·취소·실패는 집계를 통과할 수 없습니다. 최종 테스트 병합 커밋의 `app-checks`와 `ios-app` 상태를 확인합니다. [선택 실행과 결과 확인](TESTING.md#원격-선택-검사) · [CI 구성과 실측](CI_OPTIMIZATION_REPORT.md)
