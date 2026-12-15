# Find Friend 개발 지침

작업 전에 [프로젝트 개발 기준](docs/DEVELOPMENT.md)을 읽습니다. 신규 팀 수락, 버전별 약속 동의, 공동 참석 기반 개인 요청의 기준은 [사용자 흐름](docs/USER_WORKFLOW.md)과 [소셜링 설계](docs/SOCIAL_ENGAGEMENT_DESIGN.md)를 따릅니다.

마무리 전 `npm run lint`, `npm run typecheck`, `npm test`, `npm run test:structure`, `npm run test:quality`, `npm run test:legacy`를 실행합니다. 변경 기능의 DB·금융·보안 검증과 단일 Chromium 시나리오는 [테스트 안내](docs/TESTING.md)를 따릅니다.

DB 변경은 새 마이그레이션으로 적용하고 클린 설치와 업그레이드를 검증합니다. 관계·예정 약속·결제 및 크레딧 원장의 보존과 개인정보 접근 권한을 확인합니다. 개발·회귀·체험 스택을 분리합니다. 기존 개발 데이터를 정리할 때는 합성 데이터의 출처와 실제 데이터와의 연결을 검사합니다.

## 코드 품질 경계 (V16.1)

- 제품 소스는 앱 진입점에서 도달 가능해야 하고, 미사용 export를 남기지 않는다. `npm run test:structure`가 검사한다.
- 타 피처는 `api`/`contract` 또는 `scripts/check-imports.mjs` allowlist 공개 모듈만 참조한다. allowlist에는 실제 소비자가 있어야 한다.
- `lib`는 피처 contract만 참조한다. 계정 쿼리 무효화·리셋은 `lib/api.ts`의 헬퍼를 쓰고, 개인정보 리비전 시 스코프 목록을 손으로 유지하지 않는다.
- RPC는 `rpcOutput`/`rpcCall`로만 호출해 zod 검증을 거친다. 텔레메트리 같은 의도적 우회는 이유를 주석으로 남긴다.
- 복잡도·대형 파일·억제 주석은 `scripts/quality-baseline.json` ratchet 이하로 유지하고, 줄인 PR에서 기준선도 함께 낮춘다.
- 적용된 마이그레이션은 수정하지 않는다. DB 정리는 전진 마이그레이션으로 하고, 크레딧 원장·결제·환불 기록은 보존한다.
- 레거시 삭제는 호출 경로(라우팅, 동적 import, RPC 문자열, 트리거, RLS, cron, 웹훅, 플래그)를 확인한 뒤 근거를 남긴다.
- 문서 역할은 [문서 안내](docs/README.md)를 따른다. 버전 보고서는 역사 기록이다.
