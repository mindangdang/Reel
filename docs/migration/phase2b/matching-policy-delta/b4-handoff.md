# B4 Delta Handoff — API 재통합 범위 (Muse 재통합, Codex 최종 검증)

기준선: `origin/main` `a1253a0` (PR #74 통합본 병합, INTEGRATED / CODEX_REVIEW_PENDING). 기존 카탈로그는 [../api-contracts/api-catalog.json](../api-contracts/api-catalog.json) API 105건(CONFIRMED 7/PROPOSED 32/PENDING_DEPENDENCY 28/PENDING_DECISION 38)이다. **최종 API 계약은 B2/B5 Delta 이후에 확정하며, 이 문서는 변경 대상 식별까지만 한다. B4 COMPLETE를 선언하지 않는다.**

영향 요약: 기존 API 32건 영향(핵심 15 + 연쇄 17), CONFIRMED 7건 전부 무영향, 나머지 73건 UNAFFECTED. 신규 계약 자리 최소 2건.

## 핵심 15건 (의미 supersede/재작성)

| 영역 | API | 변경 내용 |
|---|---|---|
| 투표·반대·철회 | MATCH-04 | 선택 집합 upsert·전원 찬성 집계를 후보별 찬성/반대/미응답, 최초 찬성 알림+6시간 반대 기한, 양인 명시 찬성 즉시 확정, 확정 전 변경·철회로 교체. `partner_selected[]` 공개 범위 재정의 |
| 팀 찬성 확정 | MATCH-01, MATCH-05 | 후보별 팀 찬성 상태(반대 대기/확정/반대로 불성립)와 반대 기한 투영 추가. 팀 찬성≠배정 분리, `appointment_deadline_at` 제거, 배정 시 Group+Appointment 자동 성립 결과 반환 |
| 예치 승인·잔액 대기·매칭 시작 | COND-04 | 양쪽 예치 승인 확인, 2인 원자적 예치 실행, 잔액 부족 시 오류가 아닌 대기 상태 반환. entry state enum에 balance-wait 계열 추가 |
| 내부 예치 | CREDIT-02 | 4인·appointment-version batch를 팀 2인·라운드별 예치로 교체. canonical operation 라운드 스코프, deadline/version-mismatch 전제 제거. 부분 예치 방지·전체 rollback 원칙 재사용 |
| 라운드 실패·취소 반환 | CREDIT-03, MATCH-06 | settlement intent에 배정 전 전액 반환, 매칭 후 취소 기한 내 반환/이후 몰수 유형 추가. 라운드 철회에 반환 트리거·배정 경합 결합. `settle:{hold_id}` 상호 배타 구조 재사용 |
| 약속 동의 API | APPT-02 → RETIRE, APPT-01 → 전용 또는 RETIRE+신규 | APPT-02는 폐기 자리로 남기고 ID를 재사용하지 않는다. APPT-01은 세부 시각·장소 조율 전용과 신규 추천 API 중 B4 재통합에서 판정 |
| 자동 약속·상태 조회 | APPT-03, GROUP-01, GROUP-07 | deadline 필드·forming 상태·72시간 서술 제거. 성립/세부 확정/판정 가능/몰수 가능 4단 상태 분리 투영. 본인 예치 상태는 라운드 Hold 승계 기준 |
| 취소 정산 | APPT-06 | 정책 미결정 자리에서 취소 접수·기한 판정·반환/몰수 연결 실계약으로 승격할 자리. 기한 수치는 미결정 |
| 마감·배정 워커 | OPS-09, COND-05 | 72시간 미성립 종료 경로 삭제, 6시간 반대 기한 확정 타이머 추가, 배정 트랜잭션 일정 검사·예약+자동 성립 포함. 일정 조회에 반대 기한·예치 대기 반영 |

## 연쇄 17건 (투영·전제·오류 표면 수정)

- 투표/후보: MATCH-02(제시 수명 vs 반대 기한), MATCH-03(사진 발급 구간), PUSH-02/OPS-08(신규 알림 종류·컨텍스트), IDN-22(next_action), TEAM-09(팀 stage).
- 예치: CREDIT-01(라운드별 Held 구분), MATCH-07(재탐색과 새 라운드 예치·재승인), TEAM-12(해체 시 반환·라운드 종료), PRIV-01(held/대기 중 삭제 정산), CREDIT-04/OPS-06(이의 대상 확장).
- 약속/참석: APPT-04/APPT-05(미합의 시 체크인·판정, version 바인딩), GROUP-06(만남 전 탈퇴와 예치 의무), OPS-03(강제 마감 시 확정·반환), COND-01(조건 schedule 스키마와 추천 입력 정합).

## 신규 계약 자리

1. 예치 승인 제출/철회/상태 조회 — 기존 카탈로그에 대응 API 없음. COND-04 흡수 vs 별도 ID는 B2/B5 Delta 후 결정.
2. 약속 추천·세부 조율 — 날짜·시간대 추천, 정확한 시각·장소 추천, 최종 확정. APPT-01 전용 또는 신규. AI 활동 추천(IDN-25)과 별개 계약.
3. (선택) 팀 투표 확정 상태 조회 — MATCH-01/05 투영으로 흡수 가능하면 신규 불요.

## 오류·멱등·의존성

- 오류 폐기: `APPOINTMENT_DEADLINE_EXCEEDED` (APPT-01/APPT-02/CREDIT-02와 함께 소멸).
- 의미 재정의: `APPROVAL_INCOMPLETE`(4인 동의 부분 삭제, 예치 승인 포함 여부 결정), `INSUFFICIENT_CREDITS`(매칭 시작에서는 대기 상태, 본인/팀원 투영 원칙 유지), `ESCROW_FAILED`(발생 지점 이동), `SCHEDULE_CONFLICT`(배정 내부 전이로 이동, 통지 대상·형태가 신규 쟁점), `APPOINTMENT_VERSION_MISMATCH`(체크인 잔존분 재정의), `ROUND_CLOSED`(반대 기한 만료·확정 후 변경과 구분).
- 신규 오류 후보(명칭 미확정): 투표 확정 후 변경, 예치 승인 미완료/철회 불가 구간, 취소 반환 기한 경과, 추천 만료. 잔액 대기는 오류가 아닌 상태로 둔다.
- IDEM 재작성: IDEM-06(시작=예치 결합), IDEM-07(후보별 찬반·철회), IDEM-08(배정+자동 성립+예약 원자 단위), IDEM-11(client key 소유자 이동, 라운드 스코프 canonical). IDEM-09 폐기, IDEM-10 자동 성립 전이로 대체. IDEM-03/12/13/14/17 확장. IDEM-01/02/04/05/15/16 무영향.
- 의존성: DEP-B2-04 SUPERSEDED. DEP-B2-01/02/03/05/07/08, DEP-B5-02/03/04, DEP-B9-01/02/03, DEP-B3-01/03/07/08, DEP-B4-01, DEP-PSD-01/03/06/09/11 REQUIRES_UPDATE. DEP-G1-01/02는 변경 없이 유지한다.

## RTD/REV 영향

- RTD 재검토 필요: RTD-01(잔액 부족 대표 사례 소멸), RTD-03(오류 우선순위 쌍 교체), RTD-06(6시간 타이머·알림 실패·대기 만료 워커), RTD-08(예약 시점 이동, 시간대 vs 정확한 시각 예약), RTD-09(취소 intent 추가).
- RTD 범위 확장하되 유효: RTD-02, RTD-05, RTD-07. UNAFFECTED: RTD-04, RTD-10.
- REV 부분 무효화: REV-01, REV-03, REV-04, REV-05(기존 판정 전제 supersede). REV-02/06/08은 기존에도 Codex 검토 필요이며 범위 확장. REV-07은 사실상 유효.

## B9/B3 입력 (재통합 시 함께 반영)

- B9(PARTIAL/REVIEW 유지): 투표·반대 공개 범위 행 신설, 예치 승인 기록·일정 예약·추천 입력/결과 데이터 유형 추가, 반대·예치 승인 기록 보존, held 예치 계정 삭제 경계.
- B3(DRAFT 유지): T-11/T-12 공격 표면 교체·확장(투표 확정 경합, 예치 승인 위조/재사용, 반대 기회 무력화, 미응답=찬성 악용, 추천 조작), 인가 매트릭스에 예치 승인·취소 행위 추가와 약속 동의 삭제, PSD-01/03/06/09/11 범위 확장.
