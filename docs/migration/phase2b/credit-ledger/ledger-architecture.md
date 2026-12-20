# 원장 아키텍처

## 경계·선택

D-08/F-40/F-43 유지: 사용자별 계정·지갑·정책 적립/재탐색 지출·예치·반환·몰수·정정·감사. F-41 RETIRED: 현금 충전·결제 상품·카드 보증금·환불 큐·결제 provider 호출·전용 webhook 제외(RM-29~32). 보조면 차감(C-45 등)은 OD-06 채택 전 비활성, 임의 삭제하지 않는다. PASS 공유 PortOne은 신원 도메인에 남기고 신원 결과/capability만 소비한다. [폐쇄 분석](independent-closure.md).

| 비교 | 선택 및 근거 |
| --- | --- |
| mutable balance만 vs append-only | append-only LedgerEntry가 정본. 잔액만 수정하면 원인·재시도·감사를 잃음. 불변 원장과 동기 투영을 한 DB 커밋에 결합 |
| single vs double entry | **사용자별 single-entry, 두 버킷 signed delta**. C는 비현금 포인트이며 발행/소진 허용; 시스템 상대 계정·현금 부채/통화 환산은 필요 없음. 내부 hold 이동은 합 0, 적립/소각류는 양/음. 회계적 복식원장이 요구되면 Owner 검토 후 별도 모델; 임의 귀속 결정 금지 |
| 매번 SUM vs materialized | 원장 SUM이 정본, CreditAccount에 available/held 동기 projection 및 sequence. SUM-only는 hot account 긴 스캔·경합, 비동기 캐시는 지출 승인에 부적합. row lock/동일 트랜잭션 변경과 정기 대조. projection drift면 해당 계정 쓰기 중단, 재생 복구 |
| 단일 잔액 vs 분리 | available(A), held(H) 분리. A만 지출 가능. 총 보유=T=A+H; 지갑이 legacy balance 하나로 오해하지 않게 명명. Hold에 금액 복제는 업무 snapshot이지 별도 잔액 원천 아님 |
| 기존 행 수정 vs reversal | 과거 분개 UPDATE/DELETE 금지(승인된 별도 보존 파기 제외). 원분개·판정 revision을 참조한 보상/정정 분개, 음수 허용하지 않음 |
| 요청 키 단독 vs operation dedupe | 요청 receipt와 서버 업무 operation을 분리. 다른 요청 키/worker 전달도 같은 업무 식별자로 귀결. 사용자별 분개 unique + hold 단일 종결. 정책 변경으로 key 바꾸어 재지급 불가 |

B1 CreditAccount/LedgerEntry/EscrowHold 그대로 유지; CreditOperation(업무 단위), SettlementIntent/Settlement(판정·정산), IdempotencyReceipt, PolicyVersion은 하위 기술 엔티티. Group/Appointment/Attendance는 B2 소유. credit 전용 내부 writer는 해당 도메인 트랜잭션 안에서만 호출되고 Edge/provider/네트워크 호출 없음. 승인된 내부 이벤트의 정책 평가와 분개를 연결하되 정책이 정해지지 않은 이벤트는 쓰지 않는다.

## 불변식 (BL)

| ID | 정의와 강제 방식 | B1 |
| --- | --- | --- |
| BL-01 | A,H >=0, 정수 C; lock 후 조건부 projection 승인 및 CHECK. 음수 숨기기 금지 | INV-16 |
| BL-02 | A=sum(delta_available), H=sum(delta_held), T=sum(delta_available+delta_held); 생성 0/0 또는 승인된 opening operation. 원장/투영 동시 커밋 | INV-16 |
| BL-03 | 같은 canonical operation 한 번만 효과, 동일 payload 재생, 다른 payload conflict, 판정/dedupe 영속 | INV-15/16 |
| BL-04 | Hold 고유성 (entry_id,account_id), Held=live Hold 합; 배정 승계는 금액/원본 불변, 새 차감 아님 | INV-15/16/31/32 |
| BL-05 | hold당 최초 종결 하나(RETURN/FORFEIT 상호 배타); 몰수는 H에서만 제거, A 재차감 없음. 승인된 정정은 별개 revision/linked entry | INV-15 |
| BL-06 | START에서 2인 승인 후 2 Hold/분개/entry 원자 commit; 부족 대기에는 0 Hold. ASSIGN 승계와 END 전액 반환 상호 배타; 일정 예약·자동 성립 원자 | INV-25/31/32/33 |
| BL-07 | 보존된 원장에는 actor kind, source event stable ref, policy version, 시간, operation/reversal 연결. 읽기/쓰기 최소 권한 | INV-16/24/29 |
| BL-08 | 현금 객체로의 유지 의존성 없음, PASS 공유 보호 | INV-17 |
| BL-09 | Team/Group 종료나 계정 삭제가 기존 미정산 의무/타인 원장 삭제하지 않음 | INV-12/26/29 |

## 수량 의미

C는 최소 정수 단위, KRW/소수/환율/결제 provider 식별자 없음. 예: A=30,H=0에서 20 예치 시 (-20,+20) → A=10,H=20; 정상 참석 (+20,-20) → 30/0; 몰수 (0,-20) → 10/0. 20은 예시(AS-IS), 확정 정책 아님. 몰수금 귀속 미결정: 사용자 held 제거는 Q7; AttributionPending 기록은 귀속을 주장하지 않고 추가 지급을 막는다. 신규 지급·재분배·운영자 arbitrary mint 금지. 적립 정정에 A 부족하면 원본을 수정하거나 H를 침해하지 않고 미해결 review obligation 기록(회수/보상 정책 미승인), 승인 전 효과 없음. 음수 부채를 현재 모델로 승계하지 않는다.

정합성 증명(설계): 초기 0/0, 유일 writer가 account row lock 상태에서 기존 projection의 합을 읽고 유효 vector delta의 새 값 >=0일 때만 append 및 projection 갱신; transaction rollback은 둘 모두 제거한다. 같은 account의 commit 순서는 lock 순서, induction으로 BL-01/02. hold와 종결도 각각 동일 트랜잭션·유일키·state CAS. 독립 writer/DDL 권한 또는 잘못된 데이터 import가 이 증명을 깨므로 C4에 permission negative test/대조 의무. 장애 시 원장을 권위로 정지·복원하며 자동 조정 분개를 발행하지 않는다.
