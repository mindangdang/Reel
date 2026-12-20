# 예치·정산 / B2 협업 계약

[공동 경계](../state-concurrency/transaction-boundaries.md)의 START, ASSIGN, END, SETTLE이 정본이다. Q12/Q13으로 약속 성립 시 4인 예치·동의·72시간 타이머는 폐기한다.

- 승인 자체는 분개 없음; 승인된 quote 및 두 account의 Available을 잠금 후 재검증. 잔액 부족 시 대기만, 충족 시 2 HOLD·동기 projection·Round entry·outbox 원자 commit. Hold 유일키 entry/account. 서로 다른 Round의 공유 account는 동일 CreditAccount lock으로 잔액 경쟁.
- 배정 전 실패/취소 END는 같은 entry·Hold lock 아래 두 원액 RETURN을 동기 처리한다. 배정 먼저면 승계된 Hold의 END 반환 불가, END 먼저면 ASSIGN 불가. 배정 실패 자체는 hold를 바꾸지 않고 terminal 종료 결정시에만 END 실행.
- ASSIGN은 4개 기존 Hold의 소유 의무를 appointment로 승계하며 ledger 이동/신규 차감 없음. 원 entry, participant, policy, amount 유지. Group 종료나 계정 삭제가 의무를 소멸시키지 않는다.
- 승인된 취소 기한 규칙의 반환/몰수 또는 확정 참석 RETURN/no_show FORFEIT만 durable intent를 만든다. 미결정 판정/기한/이의/귀속 정책은 활성화하지 않는다. settle:hold_id 방향 공통, terminal UNIQUE, correction 별도 전액 최초 정정 후보(정책 승인 전 disabled). 보상 이벤트 별도.
- append-only, projection, canonical operation, tombstone 및 R-04/GAP-027 미폐쇄는 기존 유지. 실제 검증 NOT_RUN.
