# UNKNOWN 및 OD 의존 항목 (Phase 2A Task 2A-08 / A10)

확인 불가 항목은 UNKNOWN으로 남기고 원인, 영향, 해결 시점, 담당을 기록한다. 미결정 정책의 기대값은 확정하지 않는다.

## UNKNOWN

| ID | 항목 | 원인 | 영향 | 해결 시점 | 담당 |
|---|---|---|---|---|---|
| U-01 | 기준선 병합 커밋(`7663400`)의 main push CI 결과 | PR #64 head check runs만 확인 가능했고 main push 실행은 조회하지 않음 | 기준선 CI 녹색을 단정할 수 없음. 단 PR head 14/15 success(ios-build 계획상 skipped) | A12 통합 검증 시 GitHub Actions에서 확인 | A12 |
| U-02 | SAFETY-077, PUSH-003/069/070 규칙 범위·운영 사실 | 범위·운영 상태 자체가 미결정/미확인(운영 cron·Vault·APNs 자격 UNKNOWN) | 커버리지 UNKNOWN 4건, 기대값 확정 불가 | OD-06/OD-21 결정 및 프로비저닝 확인 후 | Owner / Phase 4 |
| U-03 | 선언 기반 케이스 수의 실제 실행 케이스 수 | 동적 생성·`it.each` 행·pytest parametrize 확장(7곳)은 텍스트 카운트에 미반영 | 인벤토리 케이스 수는 하한. 카테고리 간 비교 불가 | 이식 Phase에서 러너 리포트 기준 재집계 | 각 슬라이스 |
| U-04 | 명령형 DB/e2e 스위트의 모드별 assertion 분포 | 모드 분기 파일(friend-groups, supplier-programs 등)은 파일 단위로만 셀 수 있음 | 모드별 커버리지 분리 불가 | 이식 시 assertion 단위 분리하며 확정 | Phase 5~6 |
| U-05 | SQL fixture와 assertion SQL의 경계 | 파일명·assert 존재 휴리스틱으로 kind 분류 | 일부 파일 kind가 근사값 | 이식 시 파일 단위 재확인 | 2C |
| U-06 | 실 PortOne PASS 왕복, 실 APNs 발송, 실기기 표시 | 공급자 `CONFIGURED_VERIFIED` 0건, 전부 합성 proof/주입 fetch | 공급자 검증은 코드·CI 결과로 대체 불가 | 공급자 계약·프로비저닝 후 별도 검증 | Owner |
| U-07 | 운영 환경(cron tick, Vault 게이트, worker 인증, metrics) 실재 여부 | 레포에 스케줄러 연결 증거 없음 | PUSH-059/060/062 등 운영 경로 NONE 판정의 전제 | OD-21 및 프로비저닝 확인 후 | Owner / 2C-07 |
| U-08 | `scripts/ci-checks.test.mjs` 기준선 assertion 상세 | 기준선 파일 직접 대조 대신 PR #62/#64 패치와 로컬 스냅샷(15개 테스트)으로 확인 | CI planner 테스트 수 15는 확인했으나 assertion 단위 상세는 근사 | A12에서 기준선 파일 대조 | A12 |

## 참조 무결성 오류 (기존 매핑)

존재하지 않는 테스트 파일 참조는 0건, 파일 길이를 넘는 라인 범위도 0건이었다. 그러나 다음 인용은 assertion 근거로 부적합하거나 부정확해 본 조사에서 재판정했다. 상세는 `rule-coverage.json` 규칙별 `notes` 참조.

- TEAM-026: test_ref가 테스트 파일이 아닌 `team-matching/test-mapping.md` 자체. 커밋된 회귀 테스트 없음(GAP-006).
- TEAM-007: `test_status` PASS이나 description assertion 없음 → NONE 재판정.
- TEAM-029: NOT_RUN이나 test_refs 없음 → 사실상 NO_TEST.
- AUTH-056: 참조(portone-payment)가 규칙과 무관 → NONE.
- AUTH-058: 참조(team-onboarding)에 해당 assertion 없음. 실제 근거는 pilot-readiness 발견분.
- AUTH-019/022: 참조(release-security.mjs)는 러너, 실제 assertion은 미인용 `.sql`.
- SAFETY-001/008/010/019/075, PUSH-004/006/009/011/016/020/026/029/036/056/064: 인용 구간이 fixture helper·반대 방향 assertion·console.log·규칙 불일치 구간이거나 과소 인용.
- SAFETY-019: 버킷 private assertion이 없는 버킷명(`memory-photos`)을 검사해 `group-moments`/`group-memories` 누락.
- 과소 매핑 발견분: NO_TEST 기록이나 assertion 존재 — AUTH-030/074/075/078, SAFETY-007/011/039, PUSH-017/022/024/027/037/061 등. JSON에 발견분으로 반영하고 실행 상태는 NOT_RUN 유지.
- CREDIT-018: 지갑 가드 PASS 근거인 probe가 레포 테스트로 잔존하지 않음(GAP-014).

## OD 의존 항목

미결정 정책에 의존하는 규칙·기능·공백은 기대값을 확정하지 않고 아래 OD에 연결했다. 결정 전에는 해당 Phase 게이트를 통과로 판정하지 않는다.

| OD | 주제 | 영향 범위 |
|---|---|---|
| OD-01~03 | 복수 팀 세부(초대 수락 범위, 동시 매칭 충돌, 중복 쌍·활성 팀 카운트) | TEAM-028(GAP-005), 복수 팀 스코프(GAP-018) |
| OD-04 | 환영 크레딧 수치·지급 시점 | CREDIT 금액 기대값(GAP-012/013) |
| OD-06 | 보조 기능 채택(프로그램·혜택·사람 탐색 등) | UNDECIDED 자산 27건 중 보조면, SAFETY-044/077 |
| OD-10/11 | 그룹 수명·연장, AI 구현 위치 | 그룹 연장 assertion, backend-pytest 자산 전체 |
| OD-13/14 | 사진 보존, 삭제·보존 정책 | GAP-008/010/016/020, SAFETY 보존 규칙 |
| OD-16/18/21 | 푸시·공급자 운영 | GAP-021/023/026, APNs 자격·cron·metrics |
| OD-19 | 웹 이메일 OTP 등 웹 가입 수단 | 웹 관련 assertion UNDECIDED 분리 |
| OD-23 | Clean Baseline 채택 — **Strategy B 승인됨** | GAP-027. 프로비저닝·기존 환경 종료는 별도 승인 |

## 후속 Phase 연결

- A11(의존성 폐쇄)과 병렬 산출물이며, A12 통합 검증에서 본 디렉터리와 A11 결과를 대조한다.
- Phase 2B: 계약 재설계에 맞춰 REPLACE 자산의 새 계약 기준 확정.
- Phase 2C: Clean Baseline 재현성·부재 검증(GAP-027), DB 골격 불변식, 2C-07 발송기 골격.
- Phase 3~7: 도메인 슬라이스별 GAP 항목과 PARTIAL 보강, REQUIRED 기능 E2E(GAP-028).
- Phase 8: RETIRE 자산 제거와 부재 검증. Phase 9: CI 최종 구성.
