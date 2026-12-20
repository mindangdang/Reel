# B5 Delta Handoff — 크레딧 원장 재설계 범위 (Codex)

기준선: `origin/main` `a1253a0` (PR #74 병합). 기존 B5 설계는 [../credit-ledger/](../credit-ledger/README.md) (PR #73 병합, PARTIAL). Q12와 충돌하는 예치 트리거·batch 부분은 현재 목표 계약으로 사용할 수 없으며, 이 문서는 Delta 변경 범위만 지정한다. **R-04/GAP-027 실제 독립 폐쇄 의무는 유지되며 이 패키지에서 폐쇄를 선언하지 않는다.** Gate 1 이관(B5/B8/C4)도 그대로다.

## 공통 변경 요구사항 (B2와 공유, 먼저 확정)

- 예치 승인과 실제 차감 분리: 승인은 팀원별 기록, 차감은 매칭 시작 트랜잭션에서만 발생한다.
- Round별 2인 원자적 예치: 부분 예치 금지, 한 명 잔액 부족 시 차감 없이 대기 상태로 남는다.
- 배정 전 반환과 배정 경합: 반환이 배정보다 먼저 확정되면 배정 불가, 배정이 먼저면 Hold 의무 승계로 반환 경로가 닫힌다.
- B2와 공유하는 transaction boundary: 매칭 시작 경계와 배정 경계는 [b2-handoff.md](b2-handoff.md)와 동일하게 맞춘다.

## 변경 대상 ID

### BL (원장 불변식)

- BL-06 SUPERSEDED/재정의: "약속 성립+전원 hold/동의/예약 동일 tx"를 매칭 시작 2인 원자 예치 + 배정 시 승계로 교체한다.
- BL-04 REQUIRES_UPDATE: hold 고유키가 appointment_version×participant에서 round_entry×user로 이동한다. Held 합계 불변식은 유지한다.
- BL-01/02/03/05/07/08/09 재사용: BL-03은 canonical operation key 구성 변경, BL-05는 종결 source 확장만 필요하다.

### TX (경합 케이스)

- TX-06(버전 수정 vs 예치), TX-07(마지막 동의 vs 72h) SUPERSEDED.
- TX-04 핵심 수정: 4인 중 1명 잔액 부족 전체 롤백에서, 2인 예치·부족 시 대기 상태로 재정의한다.
- TX-05: 복수 Group 일정 충돌에서 복수 라운드 예치 경합+배정 시 충돌로 이동한다.
- TX-08: 일정 충돌 시 batch 미실행에서, 예치가 이미 held인 상태의 배정 실패 시 반환 경로로 재정의한다.
- TX-09/13/14/16 경미 수정(종결 source 확장, 해체 시 미배정 hold 반환). TX-01/02/03/10/11/12/15 재사용.

### V (검증 매트릭스)

- V-06, V-07 SUPERSEDED. V-04/V-05 수정. V-11/12/14/17/19 경미 수정. 나머지는 재사용하며 전부 NOT_RUN 상태를 유지한다.

### 스키마·canonical key

- `EscrowHold`의 appointment/version FK와 `UNIQUE(appointment_version_id, participant_ref)`를 round_entry/team/user 기준 + 배정 후 group/appointment 승계 참조로 변경한다.
- `hold_batch:{appointment_version_id}`를 라운드 기반 key로 교체하고, operation cardinality를 4 distinct account에서 2로 바꾼다.
- `SettlementIntent` typed source를 배정 전 반환·취소 반환/몰수까지 확장한다(기존 문서가 예고한 확장 지점).
- closure-target roots의 `hold_batch`/`expiry_worker` 명칭·역할을 재검토한다. 독립 폐쇄 입증 대상 흐름이 새 예치 경로로 교체됨을 B8에 명시한다.

### B5-PD

- B5-PD-03 취소 정책 부분 해소: 기한 내 반환/이후 몰수 원칙 확정, 기한 수치·주체 잔여.
- B5-PD-05 재약속 전원 동의 전제 폐기, 세부 조율로 재정의.
- B5-PD-08 예약 범위를 배정 시점으로 이동. 나머지는 유지한다.

### 규칙 ID

- CREDIT-010/011/012 직접 영향(버전/동의 전제, batch 원자성, 취소/만료). CREDIT-001/008/013/014 경미 수정(dedupe 단위, 재탐색 차감 상호작용, 참석 반환/노쇼 몰수 hold 출처). CREDIT-002~007/009/015~020 무영향.

## 재사용 가능한 기존 설계

- Append-only `LedgerEntry` 정본 + 동기 projection.
- Available/Held 두 버킷 signed delta 모델.
- Hold terminal settlement 유일성, RETURN/FORFEIT 상호 배타.
- Canonical operation과 request receipt 분리, replay 규칙.
- 정렬 잠금 순서(G→L), 정정 reversal 방식.
- CL-01~11 현금 절단 구조(단 CL-02/03/04의 목표 의미는 Q12로 갱신).
- 개인정보 최소화, Gate 1 이관 의무.

## 미결정 연결

예치 승인 유효기간·철회 조건, 조건·금액·정책 버전 변경 시 무효화 범위, 잔액 충족 시 자동 시작 여부, 잔액 대기 만료·취소 정책, 취소 반환 기한 수치, 부분 참석·이의·예외 정산, 예치 금액·보상 수치는 [pending-decisions.md](pending-decisions.md)를 따른다. 동일 사용자의 복수 Round 예치 경합과 매칭 후 취소·참석·노쇼 정산의 세부 설계는 Delta에서 확정한다.
