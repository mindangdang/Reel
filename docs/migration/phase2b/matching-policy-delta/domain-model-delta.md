# B1 Domain Model Delta — Q11/Q12/Q13 변경 요구사항

기준선: `origin/main` `a1253a0`. 기존 모델은 [../domain-model/domain-model.md](../domain-model/domain-model.md)와 [../domain-model/erd.md](../domain-model/erd.md)의 B1/Q1~Q10 스냅샷이다. 이 문서는 개념적 변경 요구사항만 기록하며, 실제 엔티티 명칭·신규 엔티티 필요 여부·DB schema·transaction 구현은 B2/B5 Delta 설계가 확정한다.

## 1. 엔티티 대응

| 개념 대상 | 기존 엔티티 | 상태 | 변경 요구사항 |
|---|---|---|---|
| MatchingConditionVersion | `TeamConditionVersion` + `ConditionApproval` | 존재, 재사용 | 날짜·시간대·지역·활동이 이미 조건 축이다. 날짜·시간대 선택지 시스템 추천의 입력 관계와, 조건 변경 시 예치 승인 무효화 범위(미결정)를 연결한다 |
| MatchingRound | `MatchingRound` | 존재 | 라운드 제시/투표 마감 일정과 후보별 6시간 반대 기한의 선후·봉인 관계 정의 필요(미결정 포함) |
| RoundEntry | `RoundEntry` (적용 조건 버전 고정) | 존재, 상태 확장 | 예치 승인 상태, 잔액 부족 대기 상태, 예치 실행 완료 상태의 자리가 필요하다. 잔액 대기가 매칭 시작 전/후 어디인지 상태 모델에서 구분한다 |
| Candidate | `CandidatePair` | 존재, 상태 확장 | 팀별 찬성·반대·미응답 상태와 반대 가능 기한이 필요하다 |
| Vote | `Ballot` | 의미 충돌, 재정의 | 기존 "2인 모두 제출+교집합=팀 선택" 전제를 폐기하고 후보별 찬성·반대·철회로 재정의한다 |
| TeamVoteResolution | 없음 | **신규 개념 필요** | 팀 찬성 확정(양인 명시 즉시 / 기한 경과 무반대 / 반대 차단)과 최종 배정의 분리를 담는다 |
| EscrowApproval | 없음 (`ConditionApproval`은 조건 승인) | **신규 개념 필요** | 팀원별 명시적 예치 승인과 실제 예치 실행을 구분한다. 유효기간·철회·무효화 범위는 미결정 |
| CreditHold | `EscrowHold` | 존재, 재정의 | "약속 성립 시 예치, 사용자×약속" 전제를 라운드 단위 hold로 바꾸고, 배정 시 Group/Appointment 정산 의무 승계를 표현한다 |
| MatchAssignment | `Assignment` | 존재, 부분 폐기·추가 | 72시간 기산 제거. 자동 Appointment 성립, 일정 예약, hold 승계 연결 추가 |
| Group | `Group` (`appointment_deadline` 속성 포함) | 존재, 속성 폐기 | 72시간 기한 속성과 미성립 종료를 폐기한다 |
| Appointment | `Appointment` + `AppointmentVersion`/`AppointmentConsent` | 재정의/폐기 검토 | Appointment는 배정 시 자동 성립으로 재정의한다. Version/Consent는 4인 동의 전제라 폐기하거나 세부 시각·장소 추천·확정 개념으로 대체할지 B2 Delta에서 정한다 |
| ScheduleReservation | B1 부재 (B2에서 시간 범위 점유로만 등장) | **신규 개념 필요** | 배정 트랜잭션의 일정 충돌 검사·예약이 차지할 도메인 자리. 예약 범위·이동시간·시간대 충돌 세부는 미결정 |
| SettlementIntent | B5 하위 기술 엔티티 | 존재, source 확장 | attendance 판정 외에 배정 전 반환, 매칭 후 취소 반환·몰수 source가 필요하다 |

기타: `MatchingEntry`(명시적 시작 행위)는 예치 승인·실행·잔액 대기와 결합해 재정의한다. `AttendanceRecord`는 유지하되 세부 시각·장소 미합의 시 판정 가능 여부를 분리한다.

## 2. 관계 요구사항

- 후보별 찬성·반대·미응답: 각 구성원의 후보별 상태가 팀 찬성 판정의 입력이며, 팀 찬성 확정 전까지 변경·철회가 가능하다.
- 반대 가능 기한: 최초 찬성 알림 발송 후 최소 6시간을 보장한다. 기한의 기산 근거인 알림 발송 기록이 모델에 남아야 한다.
- 명시적 예치 승인과 실제 예치 구분: 승인은 팀원별 기록이고, 실행은 매칭 시작 시점의 라운드별 차감이다. 승인 없는 차감은 없다.
- Round별 독립 예치: 복수 팀 동시 매칭에서도 hold는 라운드 단위로 분리되고 다른 라운드에 전용되지 않는다.
- 매칭 성공 시 예치 의무 승계: 라운드 hold의 정산 의무가 배정된 Group/Appointment로 승계되며, 승계 후 라운드 반환 경로는 닫힌다.
- 매칭 배정과 약속 자동 성립: 배정 성공이 Group과 Appointment 성립의 유일한 트리거이며 별도 동의 단계가 없다.
- 약속 성립과 세부 확정 구분: 약속 성립, 참석 의무 구체화, 참석 판정 가능 여부, 몰수 가능 여부는 서로 다른 상태로 표현한다. 세부 시각·장소 미합의는 약속 파기 사유가 아니다.
- 일정 예약: 배정 트랜잭션에서 참가자 일정 충돌 검사와 예약을 수행하고, 동일 사용자의 약속 시간 중복을 방지한다(Q1 원칙 유지).

## 3. 불변식 변경

[../domain-model/invariants.md](../domain-model/invariants.md)에 반영했다.

- SUPERSEDED: INV-13(72시간 기한), INV-14(4인 동의·예치 성립). 역사 기록으로 보존한다.
- 신설: INV-30 팀 찬성 성립, INV-31 예치 승인·실행 분리와 잔액 대기, INV-32 배정 전 반환과 의무 승계, INV-33 자동 약속 성립과 상태 구분.
- REQUIRES_UPDATE 반영: INV-05(자격 검사 순서), INV-07(예치 승인 결합), INV-08(시작·대기), INV-12(해체·반환 구분), INV-15(예치 트리거·중복 방지), INV-18(미합의 시 판정), INV-20(팀 찬성≠배정), INV-21(동시 개설), INV-22(알림 컨텍스트), INV-25(배정 시 충돌 검사·라운드별 예치), INV-26(해체 시 반환), INV-29(삭제 시 반환 의무 보존).
- UNAFFECTED: INV-01, 02, 03, 04, 06, 09, 10, 11, 16, 17, 19, 23, 24, 27, 28.

## 4. 확정하지 않는 것

세부 DB schema, lock 순서 변경, worker 구현, 추천 알고리즘, 알림 발송 기준·실패 처리, 예치 승인 유효기간·철회 조건, 취소 반환 기한 수치는 이 문서에서 확정하지 않는다. [pending-decisions.md](pending-decisions.md)와 B2/B5 인수인계를 따른다.
