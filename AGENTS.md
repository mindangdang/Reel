# Reel 개발 지침

작업 전에 [프로젝트 개발 기준](docs/DEVELOPMENT.md)을 읽습니다. 정본 체계: 제품 요구사항은 [docs/migration/01_PRODUCT_SPEC.md](docs/migration/01_PRODUCT_SPEC.md)(확정 결정 D-01~D-13은 §5.1), 기술 아키텍처는 [docs/migration/03_TARGET_ARCHITECTURE.md](docs/migration/03_TARGET_ARCHITECTURE.md), UI/UX 디자인은 `ios/` 내부 SwiftUI 디자인 체계([ios/README.md](ios/README.md)와 `ios/Reel/` 구현)가 정본이며 기존 문서보다 우선합니다. `ios/` 외부의 기존 디자인 지침은 폐기되었고 신규 SwiftUI·웹 디자인의 참조 기준으로 사용하지 않습니다(OD-17 확정). 신규 팀 수락, 공동 참석 기반 개인 요청의 기준은 [사용자 흐름](docs/USER_WORKFLOW.md)과 [소셜링 설계](docs/SOCIAL_ENGAGEMENT_DESIGN.md)를 따르되, D-01~D-13 및 2026-12-20 Owner Decision(OD-01 복수 팀 동시 매칭·일정 충돌·팀 찬성 투표(Q11), OD-02 팀 형성·명시적 초대 수락·팀 생명주기, OD-03 인증·얼굴 게이트, OD-04/OD-10 매칭 시작 예치·배정 전 반환·노쇼 몰수(Q12), OD-10 배정 시 Group·Appointment 자동 성립(Q13, 72시간 기한·4인 동의 폐기), OD-07/OD-13 후보 실제 프로필 사진 공개·인증 원본 비공개 분리, OD-08 GPS 지역 단위·원본 영구 보존 금지, OD-09 조건 승인, OD-10 그룹 수명·Friendship, OD-13/OD-14 Group 종료 후 접근 차단·보존 후 삭제·계정 탈퇴 시 식별정보 삭제 기본)과 충돌하는 서술은 확정 결정을 따릅니다. 공통 도메인 모델은 [docs/migration/phase2b/domain-model/](docs/migration/phase2b/domain-model/README.md)를 참조하고, Q11~Q13 영향 분석과 B2/B5/B4 인수인계는 [docs/migration/phase2b/matching-policy-delta/](docs/migration/phase2b/matching-policy-delta/README.md)를 따릅니다. B2/B5/B4 설계 중 Q11~Q13과 충돌하는 부분은 Delta·재통합 전까지 현재 목표 계약으로 사용하지 않습니다. 2026-12-24 제품 정책 전환(친구 약속 확장·추천/탐색·현금 10,000원 방지금(상호 수락·Team/Plan 분리는 재설계 후보, 미확정은 PP-OD-01~25), [01 §0](docs/migration/01_PRODUCT_SPEC.md)) 이후 자동 라운드·크레딧 예치 관련 계약은 P0-B 재설계 전까지 신규 구현의 목표 계약이 아니며, 기존 R3~R6 구현은 보류합니다.

## 개발 중 검증 순서

1. `npm run test:preflight`로 환경을 확인합니다. 로컬 DB 실행까지 확인할 때는 `npm run test:preflight -- --probe`를 사용합니다.
2. 변경 영역의 정적 검사를 실행한 뒤 관련 단위·통합 테스트를 실행합니다.
3. DB는 관련 스위트를, 마이그레이션은 관련 과거 버전의 업그레이드를 골라 확인합니다. 공통 스키마, 금융, 개인정보, 인증, 권한, 공유 모듈 변경은 영향 범위에 맞게 확대합니다.
4. 실패한 스위트만 재실행합니다. 로컬 DB를 쓸 수 없으면 Actions 실행 권한을 확인하고 CLI·API 또는 GitHub UI를 사용합니다. [실행 방법](docs/TESTING.md#원격-선택-검사)
5. 최종 변경에는 최신 테스트 병합 커밋의 `app-checks`와 `ios-app` 집계 성공을 확인합니다. 선택 실행에서 계획상 생략된 하위 Job은 실패가 아니며, Fast checks는 선택한 범위만 검증합니다.

DB 변경은 새 마이그레이션으로 적용하고 클린 설치와 업그레이드를 검증합니다. 실현금 결제는 제외하고 크레딧 원장은 유지합니다(D-08; 단 2026-12-24 현금 방지금 정책이 충돌 범위에서 이를 대체하므로 P0-B 재설계 전까지 신규 결제 구현을 시작하지 않습니다). Clean Baseline(Strategy B) 채택은 OD-23으로 확정됐으나(2026-12-20), 신규 Supabase 프로비저닝과 기존 환경 종료·삭제는 별도 승인 대상이며 미승인 상태입니다. 종료 승인 전까지 기존 환경의 관계·예정 약속·크레딧 원장 보존과 개인정보 접근 권한을 확인합니다. 개발·회귀·체험 스택을 분리합니다. 기존 개발 데이터를 정리할 때는 합성 데이터의 출처와 실제 데이터와의 연결을 검사합니다.

## 코드 품질 경계 (V16.1, `frontend/` Expo 참조 구현·웹 표면에 적용)

- 제품 소스는 앱 진입점에서 도달 가능해야 하고, 미사용 export를 남기지 않는다. `npm run test:structure`가 검사한다.
- 타 피처는 `api`/`contract` 또는 `scripts/check-imports.mjs` allowlist 공개 모듈만 참조한다. allowlist에는 실제 소비자가 있어야 한다.
- `lib`는 피처 contract만 참조한다. 계정 쿼리 무효화·리셋은 `lib/api.ts`의 헬퍼를 쓰고, 개인정보 리비전 시 스코프 목록을 손으로 유지하지 않는다.
- RPC는 `rpcOutput`/`rpcCall`로만 호출해 zod 검증을 거친다. 텔레메트리 같은 의도적 우회는 이유를 주석으로 남긴다.
- 복잡도·대형 파일·억제 주석은 `scripts/quality-baseline.json` ratchet 이하로 유지하고, 줄인 PR에서 기준선도 함께 낮춘다.
- 적용된 마이그레이션은 수정하지 않는다. 기존 환경 종료 승인 전까지 DB 정리는 전진 마이그레이션으로 하고, 크레딧 원장 기록은 보존한다. 실현금 결제·환불은 신규 범위에서 제외한다(D-08; 2026-12-24 현금 방지금 정책으로 대체 대상, P0-B 재설계 전 구현 금지).
- 레거시 삭제는 호출 경로(라우팅, 동적 import, RPC 문자열, 트리거, RLS, cron, 웹훅, 플래그)를 확인한 뒤 근거를 남긴다.
- 문서 역할은 [문서 안내](docs/README.md)를 따른다. 버전 보고서는 역사 기록이다.
