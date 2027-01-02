# Reel 개발 지침

작업 전에 [프로젝트 개발 기준](docs/DEVELOPMENT.md)을 읽습니다. 정본 체계: 제품 요구사항은 [docs/migration/01_PRODUCT_SPEC.md](docs/migration/01_PRODUCT_SPEC.md) §0(승인 50개, 레지스트리는 [docs/migration/product-policy-delta/04-owner-technical-decisions.md](docs/migration/product-policy-delta/04-owner-technical-decisions.md) §0~§0.5), 기술 아키텍처는 [docs/migration/03_TARGET_ARCHITECTURE.md](docs/migration/03_TARGET_ARCHITECTURE.md) §0와 [docs/migration/product-policy-delta/p0-b/](docs/migration/product-policy-delta/p0-b/00-design-overview.md), 실행 단계는 [docs/migration/06_EXECUTION_ROADMAP.md](docs/migration/06_EXECUTION_ROADMAP.md) §4.10(P0~P8), UI/UX 디자인은 `ios/` 내부 SwiftUI 디자인 체계([ios/README.md](ios/README.md)와 `ios/Reel/` 구현)가 정본이며 기존 문서보다 우선합니다. `ios/` 외부의 기존 디자인 지침은 폐기되었고 신규 SwiftUI·웹 디자인의 참조 기준으로 사용하지 않습니다(OD-17 확정). 신규 제품 흐름은 Team → Plan → 3×3 매칭 풀(OD-M01~M18, 대표자 복수 선택·상호 즉시 매칭·Rolling 충원) → 구조화된 부분 일정 조율 → 최종 일정 4인 전원 명시 동의 → 임시 예약 → 개인당 현금 10,000원 방지금 결제 → Meeting 확정 → 오프라인 만남 → Group 유지(24시간 투표)/애프터이며, PP-OD-06 탐색·신청 진입은 풀 경로로 대체됐고 PP-OD-15 전원 명시 동의는 유지된다. OD-M 레지스트리는 docs/migration/product-policy-delta/04 §0.7, 기술 계약은 같은 디렉터리 07 문서가 정본이다. 자동 라운드·후보 투표·6시간 묵시 동의(Q11)·크레딧 예치(Q12)·ASSIGN 자동 성립(Q13)·독립 일상 공유·미션·보상은 폐기·대체됐다. 기존 계약 처분은 [docs/migration/product-policy-delta/06-contract-supersession.md](docs/migration/product-policy-delta/06-contract-supersession.md), 미결정 결정 일정은 [docs/migration/product-policy-delta/p0-b/11-open-decisions.md](docs/migration/product-policy-delta/p0-b/11-open-decisions.md) §5를 따르고 미결정 분기를 임의 확정하지 않는다. P0-D 판정은 Design Freeze CONDITIONAL_GO·P1 Entry GO(PR #118 병합, main `b91202a`)이며 Gate GO 선언이 아니다. Sprint 1~4와 P7 W1·W2는 main `dbb057b`(2027-01-02 기준, migration `.048`까지, PR #162 병합)에 병합됐다. 열린 PR #163(draft, W3, `.049`·`.050`)은 백엔드 계약 동결·인계, #156은 모든 iOS 구현·통합(풀·조율 화면과 #163 통지 iOS 연동 포함), Codex A는 풀 백엔드 `.051`, Codex C는 조율 백엔드 `.052`를 담당하며 병합 순서는 #163 → A → C → #156 통합 → 독립 E2E 판정이다(07 §8). 목표는 2027-01-03 Fake Provider BE–iOS Core E2E이며 실제 Provider·Production 활성화는 별도 Gate다. 진행 상태 정본은 [06 §2.2](docs/migration/06_EXECUTION_ROADMAP.md)이며, 병합(MERGED)과 `LOCAL_COMPLETE` 선언·공식 Gate 통과는 구분한다. Gate 2/3은 미판정이고 실제 공급자 연결은 P8이다. 기존 R3~R6 구현은 보류합니다.

## 개발 중 검증 순서

1. `npm run test:preflight`로 환경을 확인합니다. 로컬 DB 실행까지 확인할 때는 `npm run test:preflight -- --probe`를 사용합니다.
2. 변경 영역의 정적 검사를 실행한 뒤 관련 단위·통합 테스트를 실행합니다.
3. DB는 관련 스위트를, 마이그레이션은 관련 과거 버전의 업그레이드를 골라 확인합니다. 공통 스키마, 금융, 개인정보, 인증, 권한, 공유 모듈 변경은 영향 범위에 맞게 확대합니다.
4. 실패한 스위트만 재실행합니다. 로컬 DB를 쓸 수 없으면 Actions 실행 권한을 확인하고 CLI·API 또는 GitHub UI를 사용합니다. [실행 방법](docs/TESTING.md#원격-선택-검사)
5. 최종 변경에는 최신 테스트 병합 커밋의 `app-checks`와 `ios-app` 집계 성공을 확인합니다. 선택 실행에서 계획상 생략된 하위 Job은 실패가 아니며, Fast checks는 선택한 범위만 검증합니다.

DB 변경은 새 마이그레이션으로 적용하고 클린 설치와 업그레이드를 검증합니다. 현금 방지금은 신규 결제 도메인으로 구현하며 크레딧 계약을 단위만 바꿔 재사용하지 않는다(D-08 SUPERSEDE). 실제 PG 연동과 피해팀 지급 활성화는 법률·PG 검토와 별도 승인 전까지 금지한다. Clean Baseline(Strategy B) 채택은 OD-23으로 확정됐으나(2026-12-20), 신규 Supabase 프로비저닝과 기존 환경 종료·삭제는 별도 승인 대상이며 미승인 상태입니다. 종료 승인 전까지 기존 환경의 관계·예정 약속·정산 기록 보존과 개인정보 접근 권한을 확인합니다. 개발·회귀·체험 스택을 분리합니다. 기존 개발 데이터를 정리할 때는 합성 데이터의 출처와 실제 데이터와의 연결을 검사합니다.

## 코드 품질 경계 (V16.1, `frontend/` Expo 참조 구현·웹 표면에 적용)

- 제품 소스는 앱 진입점에서 도달 가능해야 하고, 미사용 export를 남기지 않는다. `npm run test:structure`가 검사한다.
- 타 피처는 `api`/`contract` 또는 `scripts/check-imports.mjs` allowlist 공개 모듈만 참조한다. allowlist에는 실제 소비자가 있어야 한다.
- `lib`는 피처 contract만 참조한다. 계정 쿼리 무효화·리셋은 `lib/api.ts`의 헬퍼를 쓰고, 개인정보 리비전 시 스코프 목록을 손으로 유지하지 않는다.
- RPC는 `rpcOutput`/`rpcCall`로만 호출해 zod 검증을 거친다. 텔레메트리 같은 의도적 우회는 이유를 주석으로 남긴다.
- 복잡도·대형 파일·억제 주석은 `scripts/quality-baseline.json` ratchet 이하로 유지하고, 줄인 PR에서 기준선도 함께 낮춘다.
- 적용된 마이그레이션은 수정하지 않는다. 기존 환경 종료 승인 전까지 DB 정리는 전진 마이그레이션으로 하고, 결제·환불·정산 기록은 보존한다. 실제 PG 연동은 P8 승인 전까지 금지한다.
- 레거시 삭제는 호출 경로(라우팅, 동적 import, RPC 문자열, 트리거, RLS, cron, 웹훅, 플래그)를 확인한 뒤 근거를 남긴다.
- 문서 역할은 [문서 안내](docs/README.md)를 따른다. 버전 보고서는 역사 기록이다.
