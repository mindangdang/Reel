# Find Friend 개발 지침

작업 전에 [프로젝트 개발 기준](docs/DEVELOPMENT.md)을 읽습니다. 신규 팀 수락, 버전별 약속 동의, 공동 참석 기반 개인 요청의 기준은 [사용자 흐름](docs/USER_WORKFLOW.md)과 [소셜링 설계](docs/SOCIAL_ENGAGEMENT_DESIGN.md)를 따릅니다.

마무리 전 `npm run lint`, `npm run typecheck`, `npm test`, `npm run test:structure`, `npm run test:legacy`를 실행합니다. 변경 기능의 DB·금융·보안 검증과 단일 Chromium 시나리오는 [테스트 안내](docs/TESTING.md)를 따릅니다.

DB 변경은 새 마이그레이션으로 적용하고 클린 설치와 업그레이드를 검증합니다. 관계·예정 약속·결제 및 크레딧 원장의 보존과 개인정보 접근 권한을 확인합니다. 개발·회귀·체험 스택을 분리합니다. 기존 개발 데이터를 정리할 때는 합성 데이터의 출처와 실제 데이터와의 연결을 검사합니다.
