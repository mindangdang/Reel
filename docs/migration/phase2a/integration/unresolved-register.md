# 미해결 사항 통합 등록부 (A12 / 2A-11)

A1~A11의 unresolved 항목을 주제 단위로 중복 제거했다. 동일 항목이 최대 5개 패키지에 중복 등장하므로 원본 건수를 단순 합산하지 않는다. 분류는 `GATE_1_BLOCKER | DESIGN_BLOCKER | IMPLEMENTATION_BLOCKER | DEFERRED`이며, 후속 Task로 이관하는 항목은 담당 Task·해결 조건·검증 기준을 명시한다. Owner 결정을 추정하지 않았고, UNKNOWN은 보수적으로 보호한다.

## Gate 1 관련

| ID | 항목 | OD | 분류 | 후속 | 해소 조건 / 검증 기준 |
|---|---|---|---|---|---|
| R-01 | OD-23 승인 기록 부재 (A10·A11 전제 vs 정본 OPEN) | OD-23 | GATE_1_BLOCKER | A12 | **해소**: 승인 근거·범위를 정본에 기록 ([strategy-comparison.md](strategy-comparison.md)) |
| R-02 | 승인 범위 3분할 미기록 (채택/프로비저닝/종료·삭제), 05·06 문면 충돌 | OD-23 | GATE_1_BLOCKER (채택 범위) | A12, C1, 8-4 | **해소(기록)**: 3분할 분리 기록. 프로비저닝·종료는 각각 미승인 상태로 C1·8-4 차단 유지 |
| R-03 | 운영 UNKNOWN 5항목 owner 조회 미수행: 진행 중 결제/환불, PortOne 웹훅·스케줄러 등록, RM-15 외부 등록, 운영 mock/fixture, 배포 마이그레이션 적용 범위 (`preflight/freeze-gate-closure.md` §6) | OD-23 입력 | GATE_1_BLOCKER에서 이관 | C1 착수 전, 8-4 전 | 대시보드·등록 목록 조회 기록. Strategy B 채택으로 B1 설계 입력에서는 제외되나, 프로비저닝·구 환경 종료 결정 전에는 반드시 조회한다. 현재 전부 UNKNOWN |

## 크레딧·현금·PASS 공유·디스패처

| ID | 항목 | OD | 분류 | 후속 | 해소 조건 / 검증 기준 |
|---|---|---|---|---|---|
| R-04 | 크레딧 독립 폐쇄 미입증: `v12_payments`·환불 트리거 체인·`v7_mock_deposits` 도달, 마이그레이션 094 혼재 | OD-12 | DESIGN_BLOCKER | B5 (2B-05), B8 (2B-08), C4 (2C-04) | 현금 객체 없는 격리 스키마에서 지급·예치·반환·몰수+PASS 회귀 통과 (GAP-027). 유지→현금 간선 0 재계산 |
| R-05 | `exclude_after_decoupling` 6건: `v12_payments`, `mock_identity_verification`, `push_claim_receipts`, `push_record_receipts`, `lightning_venues`, `guard_v16_group_push` (현금 관련은 첫째뿐) | OD-12, OD-21 | DESIGN_BLOCKER / IMPLEMENTATION_BLOCKER | B8, B6, B3/B4 | 차단 사유 해소 후 도달성 재계산에서 K 밖 확인. `guard_v16_group_push`는 외부 호출자 확인 선행 |
| R-06 | PASS/PortOne 공유 보호 7건 (공유 env·CDN/CSP·`pilot-verification` Edge·DB 객체 5종·복귀 경로). 보호 EXCLUDE 0 기계 검증됨 | OD-16 | DESIGN_BLOCKER | B3 (2B-04), B8, Phase 3 (3-6) | 결제 전용 secret만 제거하고 PASS 실여정 통과 (GAP-004) |
| R-07 | iamport CSP 3호스트의 PASS 필요 여부 UNKNOWN | — | IMPLEMENTATION_BLOCKER | Phase 3 (3-6) | PASS 브라우저 흐름 실측 후 제거/유지 결정. 검증 전 보호 유지 |
| R-08 | 레거시 디스패처 결합: `app_command`/`app_query` 모놀리식 본문이 레거시 객체 직접 참조, RM-14 대부분 MODIFY | OD-12 | DESIGN_BLOCKER | B4 (2B-03), B8 | 액션 단위 계약 분리 후 가지별 도달성 재계산, 유지→EXCLUDE 간선 0 유지 |
| R-09 | 문서 충돌로 보호한 객체 (`record_identity/face_before_pilot`, `story_jpeg`, `v12_friend_group_pilot`, `universal_intent` 일부) | OD-06, OD-12 | DESIGN_BLOCKER | B8 | 객체별 처분 확정과 재분류 기록 |
| R-10 | 비-EXCLUDE→EXCLUDE 간선 1건: UNDECIDED F-46 클라이언트 → `group_experience_write` (EXCLUDE) | OD-06 | DESIGN_BLOCKER | B8, Phase 6 | OD-06 결정 시 클라이언트 재설계 또는 EXCLUDE 철회 명시 |
| R-11 | RM-29 클라이언트 파일 3종이 A1 그래프 범위 밖 | OD-12 | DEFERRED | Phase 8 | repo 삭제 시 소비처 수술과 함께 처리 |

## 인증·PASS·등급

| ID | 항목 | OD | 분류 | 후속 | 해소 조건 / 검증 기준 |
|---|---|---|---|---|---|
| R-12 | `active()` 9조건 합성 게이트 (직접 호출자 157객체), "가입 완료·PASS 미완료" 등급 표현 불가, PASS 게이트 영향 범위 12~450행 미확정 | OD-03 | DESIGN_BLOCKER | B1 (2B-01), B3, B4 | OD-03 결정 후 등급별 게이트 재배치표 (GAP-002) |
| R-13 | 전화 SMS OTP 전면 부재 (발송·검증·공급자·계약 신규) | OD-05 | DESIGN_BLOCKER | B3/B4, Phase 3 (3-2) | SMS 공급자 계약+6자리 OTP 계약 확정 (GAP-001) |
| R-14 | PASS 간극: 번호 불일치 무검사, 미성년 상태·재가입 차단 없음, 중복 신원 기준, 실 PASS CONFIG_REQUIRED, 실공급자 검증 0 | OD-03, OD-05, OD-16 | DESIGN_BLOCKER / IMPLEMENTATION_BLOCKER | B3, Phase 3 (3-6) | 정책 결정 + PortOne 계약·채널·env 등록 (GAP-003/004) |
| R-15 | 동의 이중 체계, 재동의 강제 범위, Swift 동의 서버 기록 부재, 정책 버전 등록 절차 없음 | OD-14 | DESIGN_BLOCKER | B3/B9, Phase 3 (3-3) | 재동의 전역 범위 결정, 등록 절차 설계 (GAP-010/030) |
| R-16 | 인증 경계 혼재: Origin 게이트 3종, 워커 secret 평문 비교, anon RPC 11함수, 구조화 오류 부재 | OD-03, OD-22 | DESIGN_BLOCKER | B3, B4 | Bearer+서버 인가 통일, anon 허용 분리+rate-limit, 오류 taxonomy (GAP-009) |
| R-17 | Supabase 대시보드 인증 설정 UNKNOWN | OD-19 | IMPLEMENTATION_BLOCKER | C1/C3, B7 | 대시보드 스냅샷 또는 신규 환경 설정 명세로 대체 |
| R-18 | RLS 정책의 `active()` 간접 의존 전수 미확인, `can_read_*` 사용처 UNKNOWN | OD-03 | DESIGN_BLOCKER | B3 | 정책 축 전수 대조 후 객체별 경계 명시 |

## 팀·매칭·복수 팀·동시성

| ID | 항목 | OD | 분류 | 후속 | 해소 조건 / 검증 기준 |
|---|---|---|---|---|---|
| R-19 | 복수 팀 불변식 미결정 (활성 산정·상한 검사 시점·동일 쌍 중복·해체 파급 등) | OD-02 | DESIGN_BLOCKER | B1, B2 (2B-02), Phase 4 | OD-02 세부 결정 후 불변식 명문화 (GAP-005) |
| R-20 | `team_id`/`invite_batch_id` 계약 부재, 팀원 선택 계약 자체 없음 | OD-02, OD-09 | DESIGN_BLOCKER | B1, B4 | team_id 스코핑+상한 원자 검사 단일 지점 설계 (GAP-005/018) |
| R-21 | 동시성 R1~R5 미검증 (배정 중복·마감 선형화·정산 경합·차감 경쟁), 전역 advisory lock 의존 | OD-01, OD-02, OD-04 | DESIGN_BLOCKER / IMPLEMENTATION_BLOCKER | B2, Phase 5, C9 | 제약/함수 수준 차단 설계+경합 fixture (GAP-006) |
| R-22 | 매칭 정책 미결정 (purpose·점수 변수·정책값·재탐색 공유) | OD-01 | DESIGN_BLOCKER | B2, Phase 5 | 정책값 확정, 알고리즘 예시·경계 테스트 |
| R-23 | 팀 조건 편집·승인·잠금, 좌표·시간대·만료 | OD-09 | DESIGN_BLOCKER | B1/B2 | 조건 초안/제출 모델 확정 |

## API 계약 과대근사

| ID | 항목 | OD | 분류 | 후속 | 해소 조건 / 검증 기준 |
|---|---|---|---|---|---|
| R-24 | 세그먼트 과대근사 448행, 필드 단위 불일치 450건은 후보 (거짓 양성 비율 미측정) | — | DESIGN_BLOCKER | B4 (2B-03) | 본문 정독/실행 캡처로 action별 확정. 동결 계약 행에 `segment_overapprox` 잔존 0 |
| R-25 | 응답 스키마 UNKNOWN 170행, CURRENT_MATCH 61행도 필드 검증 아님 | — | DESIGN_BLOCKER | B4 | 실행 캡처/본문 정독으로 응답 확정 |
| R-26 | 불일치 P2 1,077건, SERVER_ONLY 미사용 후보 102행 운영 사용 UNKNOWN, anon rate-limit 미확인 | OD-06, OD-12 | DEFERRED (일부 DESIGN_BLOCKER) | B4, B8 | 유형별 판정 기록. 미판정 후보를 확정 계약으로 인용 금지 |
| R-27 | 웹 표면 계약 부재, 웹 투표, 라우트 UNKNOWN 11·UNDECIDED 29, 운영 라우트 권한 UNKNOWN | OD-19, OD-06 | DESIGN_BLOCKER | B7 (2B-07) | 웹 방식 1개+웹 투표 여부 확정 |

## APNs·푸시·공급자 운영

| ID | 항목 | OD | 분류 | 후속 | 해소 조건 / 검증 기준 |
|---|---|---|---|---|---|
| R-28 | APNs 전환 신규 구축 (토큰 계약·오류 매핑·자격·배칭 부재, Expo receipt 모델 재설계) | OD-16, OD-18, OD-21 | DESIGN_BLOCKER / IMPLEMENTATION_BLOCKER | B6 (2B-06), C6 (2C-07), Phase 4 | 자격 프로비저닝+토큰 생명주기 설계 (GAP-021) |
| R-29 | 푸시 신뢰성 위험: `config_error` 영구 소실, 중복 발송 창, silent drop, jitter 없음, cron silent no-op, team_id 미운반 | OD-02, OD-21 | DESIGN_BLOCKER | B6, B1 | 재시도·소실 정책 재설계, 알림에 team_id 운반 (GAP-018/022~024) |
| R-30 | 푸시 UNKNOWN/UNDECIDED (생산자 미발견, Android/FCM 존폐, badge 의도 등) | OD-21, OD-12, OD-22 | DESIGN_BLOCKER / DEFERRED | B6 | 존폐 결정 후 규칙 확정 (GAP-026) |
| R-31 | 전 공급자 운영 상태 미검증 (30행 CONFIGURED_VERIFIED 0, Vault·pg_cron·웹훅·SMS·APNs·Apple Developer 미프로비저닝) | OD-16, OD-19, OD-21 | IMPLEMENTATION_BLOCKER | C1, C3, B6/B7 | 공급자별 조회 또는 신규 환경 재구성+검증. R-03 5항목은 프로비저닝·종료 전 조회로 분리 |
| R-32 | Bundle ID/scheme 불일치 (Expo vs Swift) | OD-18 | DESIGN_BLOCKER | B6/B7, Phase 3 (3-1) | 개발용 ID 단일화, 정식 ID는 프로비저닝 단계 확정 (D-10) |

## 개인정보·보존·삭제·안전

| ID | 항목 | OD | 분류 | 후속 | 해소 조건 / 검증 기준 |
|---|---|---|---|---|---|
| R-33 | 계정 탈퇴가 요청 기록에서 종료 (auth 삭제·세션 폐기·PII 파기·Apple revoke 부재, 탈퇴 후 노출 지속) | OD-14 | DESIGN_BLOCKER / IMPLEMENTATION_BLOCKER | B9 (2B-09), Phase 3 (3-7) | 삭제 cascade·유예·취소 정책 확정 (GAP-008) |
| R-34 | 보존 규칙 채널별 상충, 익명화 메커니즘 부재, FK cascade 잠재 | OD-13, OD-14 | DESIGN_BLOCKER | B9 | 유형별 보존표 확정 (GAP-020) |
| R-35 | cleanup 실행 보장 부재 (스케줄러 레포에 없음, 운영값 UNKNOWN) | OD-13, OD-14 | IMPLEMENTATION_BLOCKER | B6/B9, C7/C10 | 스케줄러 연결+실행 증거 (GAP-020) |
| R-36 | 차단·신고 정책 의도 UNKNOWN (신고 1건 단절 범위, RESOLVED 영구 단절, 채팅 전송 미적용 등) | OD-06, OD-10 | DESIGN_BLOCKER | B1/B2, Phase 6 | 정책 의도 결정 후 전파표 확정 (GAP-015/017) |
| R-37 | 그룹 수명 문서-코드 불일치 (연장 정족수 3/4/v15 불가, 48h 캡) | OD-10 | DESIGN_BLOCKER | B2, Phase 5/6 | 정족수·캡·아카이브 결정 |
| R-38 | 프로필 공개 범위, signed URL bearer 우회, 평문 전화번호 전송 | OD-07, OD-08, OD-13 | DESIGN_BLOCKER | B9, B1 | 공개 범위표+동의 시점 확정 (GAP-016) |

## 테스트 공백

| ID | 항목 | OD | 분류 | 후속 | 해소 조건 / 검증 기준 |
|---|---|---|---|---|---|
| R-39 | 규칙 커버리지 FULL 8/278, NONE 64+UNKNOWN 4 전건 GAP 포함 확인 | 다수 | IMPLEMENTATION_BLOCKER | GAP별 Phase | GAP 항목별 테스트 작성·통과. 검증 수단 지정(2A-08 인수 기준)은 충족 |
| R-40 | GAP P0 18건 (OTP·PASS 게이트·4팀·삭제·JWT·크레딧 경합·APNs·Baseline 재현성 등), P1 11·P2 1 | OD-02/03/05/14/16/21 등 | IMPLEMENTATION_BLOCKER | 2C, Phase 3~6 각 슬라이스 | `test-assets/coverage-gaps.md` 항목별 목적 달성 |
| R-41 | 실행 증거 한계: PASS_PRIOR 53은 과거 기록, A8 NOT_RUN, 실공급자·실기기 검증 0, main push CI UNKNOWN | OD-16, OD-21 | IMPLEMENTATION_BLOCKER | 각 슬라이스, Owner | 재실행 리포트 기준 재집계, 공급자 검증 별도 수행 |
| R-42 | 참조 무결성 오류 다수 (A10 재판정 완료, 원본 rules.json 미수정 잔존) | — | DEFERRED | B 단계 인용 규칙 | 규칙 커버리지는 `rule-coverage.json` 우선 인용 |

## UNDECIDED/UNKNOWN 객체·정책

| ID | 항목 | OD | 분류 | 후속 | 해소 조건 / 검증 기준 |
|---|---|---|---|---|---|
| R-43 | UNDECIDED 객체 1,539개 (보조 기능·FastAPI·Kakao 교통·C-45~C-49 미포함 기본값은 EXCLUDE가 아닌 UNDECIDED 보호) | OD-01/02/03/06/07/10/11/12/13/19/22 | DESIGN_BLOCKER | B8, 각 OD 결정 작업 | OD 결정 후 객체 재분류, UNDECIDED 잔량 추적 |
| R-44 | UNKNOWN 객체 46개 (센티넬 44 + `v12_friend_group_pilot` 2) | OD-11, OD-12, OD-22 | DESIGN_BLOCKER / DEFERRED | B6/B8, 구 환경 종료 전 확인 | 호출자·등록 확인 또는 명시 계약 전환 |
| R-45 | OD 잔여: RESOLVED 2(OD-17/23)/PARTIALLY 15/OPEN 5(OD-07/10/11/13/22)/DEFERRED 1(OD-15). OWNER_ACTION 잔여: OD-04 환영 배치, OD-10/11 진입 차단 재확인, OD-20 RESOLVED 전환 | 전 OD | DESIGN_BLOCKER / DEFERRED | B1~B9 각 담당 | 05 §9 결정 작업·차단 작업 표 준수. 스키마·계약 영향 OD는 해당 설계 착수 전 해결 |
| R-46 | 크레딧 수치 정책 (환영 지급 시점·재탐색 비용·일한도·수익화) | OD-04 | DESIGN_BLOCKER | B5 (구조), Phase 4/6 (수치) | 수치 확정 (GAP-012/013 기대값 고정) |
| R-47 | 웹·AI·보조면 존폐 (OD-19/11/06/22) | OD-06/11/19/22 | DESIGN_BLOCKER | B7, B8, B3 | 각 결정 기록, Gate 2 전 차단 OD 해소 |
| R-48 | 기준선 드리프트 (패키지별 기준선 상이, 집계는 STATIC) | — | DEFERRED | B3/B8 재집계 | 재배치·재분류 시 현 기준선 재계산 |

## 요약

- GATE_1_BLOCKER는 R-01~R-03뿐이며, R-01/R-02는 본 A12 기록으로 해소되고 R-03은 프로비저닝·종료 전 조회로 이관된다. 2A-04 인수 기준은 부분 충족 상태로 B5/B8/C4에 이관되며 충족으로 기록하지 않는다. 이 이관과 R-03 재이관은 A12 판정이며 A12 PR 병합으로 Owner가 수용하는 조건부 GO다 ([consistency-audit.md](consistency-audit.md) C-5).
- 나머지 항목은 전부 후속 Task와 해소 조건이 지정돼 이관 원칙(후속 Phase에서 해결하도록 정의된 항목은 Task와 인수 기준이 명확하면 이관)에 부합한다.
- Gate 1 GO가 전 B 패키지의 무조건 착수를 뜻하지는 않는다. B1/B3/B4 설계 전 OD-02/03/07, B8 전 OD-06/11/12/22, B9 전 OD-13/14 결정이 필요하고, B3 최종 확정은 B4 이후다.
