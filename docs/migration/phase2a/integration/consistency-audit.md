# Phase 2A 정합성 감사 (A12 / 2A-11)

기준선 `a1ce903`. 검증 방법은 기존 산출물·검증 근거 재사용과 데이터 재계산이며, 전체 코드베이스 재감사는 하지 않았다. 실행 결과와 문서상 보고 결과를 구분한다.

## 1. 공식 Task 인수 기준 대조 (05 §4 기준)

| Task | 패키지 | 인수 기준 (05) | 판정 | 근거·잔여 |
|---|---|---|---|---|
| 2A-01 | A1 | 전 객체가 분류표에 있고 소비자 미확인 0건(미확인은 UNKNOWN 명시) | 충족 | 객체 10,454건 전수, 소비자 미관측 37·`net.http_post` 4·운영 등록 3건이 UNKNOWN으로 명시됨 (`db-graph/unresolved.json`). 운영 등록 확인은 미수행 상태로 이관 (unresolved-register R-03/R-44) |
| 2A-02 | A5 | 규칙마다 출처·테스트 유무 기록 | 충족 | AUTH 80건 전건 출처·test_status 기록. UNKNOWN 11·OWNER_ACTION 8은 `auth/unresolved.md`에 분리 기록 |
| 2A-03 | A6 | 후보·투표·선택·만료 전이가 표로 완결 | 충족 | TEAM 29건, Formation 9상태·11전이, Matching 11상태·15전이. 복수 팀 세부 정책은 OD-01/02로 연결 (R-19~R-23) |
| 2A-04 | A7 | 크레딧 전용 흐름이 결제 없이 닫힘을 증거로 확인 | **부분 충족·이관** | 규칙 추출(CREDIT 20건)과 격리 스위트 증거는 확보됐으나, A7 자체 판정이 "결제 제거 전 독립 폐쇄 미입증"이다. `v12_payments` 도달 등 차단 지점이 특정돼 있어 B5(2B-05)/B8(2B-08) 설계와 C4(2C-04) 검증으로 이관한다 (R-04). 충족으로 기록하지 않는다 |
| 2A-05 | A8 | 규칙 출처 완비 | 충족 | SAFETY 79건, evidence STATIC 72/UNKNOWN 6/INFERRED 1. DB 스위트 NOT_RUN(스택 기동 실패)은 실행 증거 한계로 기록 (R-41) |
| 2A-06 | A9 | 이식 규칙과 폐기 규칙이 분리됨 | 충족 | PUSH 70건, 공급자 구성요소 PROVIDER_INDEPENDENT 6/EXPO_ONLY 8/REPLACEMENT_REQUIRED 2/SHARED_INFRA 2/UNKNOWN 3 분리. 운영 cron/Vault/APNs 자격 UNKNOWN (R-28~R-31) |
| 2A-07 | A3 | 전 라우트 분류 완료 | 충족 | 라우트 67+레이아웃 2 분류, 공급자 30행. CONFIGURED_VERIFIED 0 — 운영 상태는 전부 미검증 UNKNOWN (R-31) |
| 2A-08 | A10 | REQUIRED 규칙마다 검증 수단 지정 | 충족 | 자산 129건, 규칙 278건 커버리지 FULL 8/PARTIAL 186/NONE 64/UNKNOWN 4/NOT_APPLICABLE 16, GAP 30건, REQUIRED 45기능 전건 검증 계층·Phase·수단·착지 Task 지정. NONE/UNKNOWN·NEW_REQUIRED 규칙 전건이 GAP에 포함됨을 재계산으로 확인 |
| 2A-09 | A11 | 제외 객체가 유지 경로에서 도달 불가임이 그래프로 증명 | 충족 | EXCLUDE 116건 전건 `reachable_from_retained_root=false`. 간선 데이터로 독립 BFS 재계산: 도달 집합 6,201건이 K와 일치, EXCLUDE 교집합 0, 유지→EXCLUDE 직접 간선 0 (UNKNOWN 간선 포함 시에도 교집합 0). PASS 공유 보호 EXCLUDE 0 |
| 2A-10 | A4+A7 분할 | 참조 0 (문서 02/04의 RM-01 서술 제외) | 충족 | RM-01 `providers.ts`는 PR #51에서 삭제 완료, T-007 지갑 가드 규칙은 A7이 기록. 분할 수행은 06 조정 메모대로이며 A12에서 최종 확인했다 |
| 2A-11 | A12 | OD-23 결정이 기록되지 않으면 Phase 2B 진입 불가 | 본 문서군으로 수행 | OD-23 채택 승인을 정본에 기록한다 ([strategy-comparison.md](strategy-comparison.md)). Gate 판정은 [gate-1-closure.md](gate-1-closure.md) |

A2는 공식 Task 번호가 없는 2A-01 보조(구 T-009) 산출물이다. 계약 584행·소비자·불일치 1,103건이 기록됐으나 RPC action 세그먼트 과대근사 448행과 응답 UNKNOWN 170행이 남아 B4(2B-03) 동결 전 확정이 필요하다 (R-24/R-25). 보조 산출물의 한계가 공식 Task 인수 기준 미충족은 아니다.

## 2. Traceability 검증

[traceability-matrix.json](traceability-matrix.json)은 기존 ID만으로 구축했다. 없는 링크는 만들지 않고 `link_basis`로 구분한다.

- **명시 ID 연결 (기계 조인 가능)**: Rule→DB Object (`object_ids` 참조 627건, 유일 객체 251개, 미존재 0), DB Object→Disposition (양방향 차집합 0), Rule→Test/Gap (278건 전건 일치, NONE 64+UNKNOWN 4+NEW_REQUIRED 23 전건 GAP 포함), Feature→Target Task/목표 계약 (REQUIRED 45건 전건 `landing_task_ids`·`contract_ids`·검증 수단 존재), Consumer→Contract (516건 전건 실존).
- **부분·근사 연결**: Feature→Rule은 REQUIRED 45 중 25개만 명시 연결된다. TEAM 규칙 29건은 `requirement_ids`에 F-가 없고(D-만), CREDIT은 3/20만 F-를 가진다. F-14/15/17/18/19/20/21/22/25/27/28/30/31/33/39/40/42/51/61/63은 도메인 단위 귀속(`domain_only`)만 존재하며 규칙 단위 커버리지 증거로 쓰면 안 된다. Rule→Contract 행은 공유 C- 경유 간접 조인(근사)이고, Contract→DB Object는 RPC endpoint 이름 정규화 조인(129종 1:1)이며 비-rpc 68행은 조인 키가 없다. `segment_overapprox` 448행의 필드 단위 주장은 B4 확정 전까지 근사로 강등한다.
- **누락 연결**: REQUIRED 12개 기능(F-06/12/14/15/17/18/22/28/49/51/61/63)은 현행 계약 행이 없다. 신규/클라이언트 전용으로 추정되나 사유는 데이터만으로 확정 불가(UNKNOWN)이며, 목표 계약과 착지 Task는 전건 존재하므로 후속 구현 차단은 아니다. 계약 8행은 `feature_ids`가 비어 있고 19행은 `target_contract_ids`가 비어 있다. `unresolved_links`에 전건 등록했다.
- 객체 10,454건 전수는 매트릭스에 복제하지 않고 disposition 샤드 7개를 참조하며, retained root 251개·EXCLUDE 116개·`exclude_after_decoupling` 6개의 ID 목록만 싣는다.

## 3. 발견된 충돌·불일치

| # | 충돌 | 처리 |
|---|---|---|
| C-1 | A10·A11은 OD-23 Strategy B 채택 승인을 전제로 작성됐으나 정본 01·03·04·05·06은 OPEN | 승인 근거를 확인해 정본에 기록하고 해소 ([strategy-comparison.md](strategy-comparison.md)) |
| C-2 | 05는 OD-23을 "채택+프로비저닝" 한 결정으로, 06·A10·A11은 프로비저닝·종료를 별도 승인으로 기술 | 승인 범위를 3분할해 정본 문면을 정합화. 프로비저닝은 C1(2C-01) 착수 전, 종료·삭제는 8-4 전 별도 승인 |
| C-3 | 03 헤더 OD 집계(RESOLVED 0/PARTIALLY 16)가 01·05·06(RESOLVED 1/PARTIALLY 15)과 불일치 | OD-23 RESOLVED 반영과 함께 전 정본 집계를 RESOLVED 2/PARTIALLY 15/OPEN 5/DEFERRED 1로 통일 |
| C-4 | A2 계약 `record_identity_before_pilot`/`record_face_before_pilot` RETIRE_CANDIDATE vs 04 유지 명시(RM-10/RM-24) | A11이 04 우선으로 보호(KEEP/재설계)한 판정을 유지. B8에서 객체별 처분 확정 (R-09) |
| C-5 | A7 2A-04 인수 기준 "결제 없이 닫힘 확인" vs A7 자체 판정 "미입증" | 부분 충족으로 기록하고 B5/B8/C4로 이관. Gate 1 판정에서 명시적으로 다룬다 |
| C-6 | 패키지별 test PASS 수(A6 26, A7 18 등)와 A10 assertion 단위 재판정 | 합산 금지. 규칙 커버리지는 A10 `rule-coverage.json`을 우선 인용한다 (R-42) |
| C-7 | 기준선 드리프트: A1 `0664638`, A2·A3 `96614cc`, A5~A9 `77a5fef`, A10·A11 `7663400`, 현 main `a1ce903` | 그래프 입력 변경은 RM-01 삭제뿐임이 각 패키지에서 확인됐다. 집계는 인덱스 기준 STATIC이며 B3/B8 재분류 시 현 기준선으로 재계산한다 (R-48) |
| C-8 | 계약 수 표기: 유지 64개 중 조건부 C-35 착지 시 총수(64 vs 65) 모호, 마이그레이션 "169개"와 "마이그레이션 170" 표기 관계 | UNKNOWN으로 기록. B4 계약 동결 시 확정한다. Gate 1 차단은 아니다 |

## 4. 실행한 검증과 미검증 항목

실행한 검증 (전부 데이터 재계산·정적 대조):

- 집계 전건 재계산 (README 표) — 불일치 0건.
- 참조 무결성: rule-coverage↔rules.json ID 집합·disposition·requirement_ids·open_decision_ids 불일치 0, disposition↔db-graph 양방향 차집합 0, baseline-exclude 116건 = EXCLUDE 집합, 간선 source/target 전건 실존.
- 도달성 독립 BFS 재계산: 유지→EXCLUDE 도달 불가 확인 (위 2A-09).
- PASS 보호: `external:portone-api` KEEP, `edge:pilot-verification` MODIFY, identity 관련 43건 EXCLUDE 0. `external:portone-payments` EXCLUDE는 boundary marker로 분리 기록돼 PASS 공유 env 보호와 모순이 아니다.
- `exclude_after_decoupling` 6건 전건 현재 MODIFY·도달 가능 상태이며 EXCLUDE 116건에 포함되지 않음을 확인.

미검증 (PASS로 표현하지 않음):

- 제품 테스트 재실행 없음. PASS_PRIOR 53건은 `77a5fef` 기록이다.
- 실 PortOne PASS, APNs, 실기기, 운영 환경(대시보드·웹훅·cron/Vault 등록) 검증 0건. 공급자 CONFIGURED_VERIFIED 0건이 그대로다.
- main push CI 결과 UNKNOWN, PR #66 `app-checks` 실패 원인 UNKNOWN (README 참조).
- 1.5-1 운영 UNKNOWN 5항목 owner 조회 미수행 (R-03).
