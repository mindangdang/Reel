# 현금 결제 의존성 분리

**결론.** 크레딧 원장·보상 계산·예치 정산의 수량과 상태는 PortOne 결제 승인을 요구하지 않는다. 공개 약속 및 정상 체크인·버전 변경·취소를 포함한 현행 배포 단위의 크레딧 여정은 현금 객체를 제거한 의존성 폐쇄가 입증되지 않았다. 특히 레거시 참조와 트리거는 현금 결제 미사용 계정도 실행 또는 객체 해석 경로에 포함한다. [RM-29~32](../../04_REMOVAL_MANIFEST.md) · [A3 PortOne 인벤토리](../web-providers/portone-dependencies.md)

## 분류와 해체 지점

| 분류 | 객체·표면 | 제거 또는 보존 경계 |
| --- | --- | --- |
| CREDIT_ONLY | `friend_points` 원장·조회, `v15_credit_policy/record/deposit`, `v15_escrow` 및 원장 반환·몰수 | 이 분류는 업무 책임을 표시한다. SQL 전이의 공유 테이블·트리거 폐쇄는 아래 표 적용 |
| CASH_ONLY | RM-29 `/payment`, `/payment-return`, `deposits/Payment.tsx`, `lib/pilot-payment.ts` 및 카드 확인 분기. RM-31 `v12_payments`, `pilot_payment_*`, 환불 큐·결제 운영 RPC. RM-30 결제 Edge `pilot-payments`, cron `dongne-pilot-payments` | 결제 상태 및 환불 업무를 분리. `PORTONE_WEBHOOK_SECRET`, `PORTONE_PAYMENT_CHANNEL_KEY`, `PORTONE_PAYMENT_CHANNEL_MODE`, `DONGNE_PAYMENT_WORKER_SECRET`, Vault `dongne_payment_worker_endpoint/secret`은 결제 전용. RM-32의 checkout CSP origin, 결제 요청 타입, 결제 서버 SDK 소비처와 미사용 브라우저 패키지를 구분 |
| PASS_SHARED | `PORTONE_API_SECRET`, `PORTONE_STORE_ID`, `loadPortOne` 및 CDN, `PortOneResult/Browser/Window` | 결제 사용분을 제거할 때 공유분 유지. `PORTONE_IDENTITY_CHANNEL_KEY`, `pilot-verification` 및 identity·photo·face·identity-change 액션, `PassNative`와 웹 PASS 흐름도 유지 |
| COMMON_INFRA | auth, 프로필, 설정, 시간·락, 공통 클라이언트/RPC 경계, cron 확장, Vault/HTTP 기능 | 결제 전용 사용처만 제거. 사용자 접근 권한과 공유 인프라 보존 |
| MIXED | `friend_commitment` 래퍼, 094의 GPS·상태·만료, 142 plan 수정, `CommitmentModeration`, `commitment-api.ts`, `commitment-sections.tsx`, `pilot_health`, `_shared/pilot-monitoring.ts`, 공용 프론트 라우트 레이아웃 | 크레딧 모드·GPS·모더레이션 유지, 구 checkout 및 현금 사유·heartbeat·카드/현금 큐를 분리. 웹 CSP의 PASS origin 유지 |
| UNKNOWN | 구 환경의 외부 webhook·스케줄·결제 등록, 미정산 상태 및 A1 간접 호출 미해결 ID | 저장소에서 운영 상태를 확인할 수 없다. [미확인 목록](unresolved.md) |

## A1 폐쇄 결과

[루트 ID](dependency-roots.json)에서 A1 `reach.closure`를 전체 간선과 `VERIFIED` 간선 제한으로 각각 조회했다. 그래프 스냅샷은 `066463895cd2b72727bcda9427504b68e09b0c8c`이고 기준선까지 대상 SQL·앱 변경은 없었다. Edge 공유 파일의 RM-01 제거만 별도로 대조했다. 다음 숫자는 도달 객체 수 전체/VERIFIED이며 실행 횟수가 아니다. [A1 사용법·한계](../db-graph/README.md)

| 흐름 | 대표 루트와 객체 수 | 현금 객체 도달 및 실제 의미 |
| --- | --- | --- |
| 환영·활동·참석·재만남 보상 | 연결 3904/85, 원장 writer 3852/6, 미션 4000/85, 추억 3958/6 | 전체 그래프는 원장 → 신고 FK → 신고/안전 트리거 → 약속 참가자 변경 → `v12_queue_refund → v12_payments`. 정상 적립이 신고 테이블을 갱신하거나 결제를 호출하는 근거는 없음 |
| 유료 재탐색 | rematch 4062/332 | 위와 같은 넓은 연결. 팀 동의·잔액 검사·원장 차감 자체는 공급자 호출 없음 |
| 제안·예치·확정 | plan 3990/390, deposit 4087/582, 공개 약속 4327/85 | plan 변경 SQL이 `v12_payments`와 `v7_mock_deposits`를 직접 검사. deposit이 참가자·약속 업데이트를 수행하며 결제 환불 트리거에 닿는다. `JOINED/CONFIRMED`에는 현금 처리 분기 가드가 적용된다 |
| 취소·만료·반환 | return 3852/6, 레거시 cron 3860/2, V15 cron 3858/2 | `friend_commitment_cancel` 또는 legacy tick → 참가자/약속 갱신 → 093의 `v12_withdraw_refund / v12_proposal_refund → v12_attention_on_change → v12_queue_refund → v12_payments`. 취소·특정 변경에서는 UPDATE 대상이 0건이어도 테이블이 필요. 순수 반환 helper의 FK 간선은 직접 SQL 호출과 구별 |
| 체크인·몰수·이의 | `v7_checkin` 3951/432, review 3885/432 | GPS 성공 본문이 `v7_mock_deposits`를 갱신하며 크레딧 경로에서는 매칭 행이 없다. 체크인 시각만의 갱신은 status 전용 환불 트리거의 실행 사유가 아니다. 몰수의 직접 변경은 `v15_escrow`. 공개 wrapper의 레거시 분기와 운영 큐는 현금에 연결 |
| 지갑 | `friend_points` 4016/85 | 읽기 전용. 약속 이행 이력을 읽는 간선이 약속 cash 트리거에 도달해도 조회는 트리거를 실행하지 않음 |
| 현금 대조군 | Edge 4127/1, `v12_payments` 76/76, 현금 cron 4136/2 | cash cron → `v12_payment_maintenance` → 현금 원장 및 결제 Edge 호출. Edge는 결제 수신·검증·환불 worker 경계 |

크레딧 루트의 전체 폐쇄는 대표 경로마다 `v12_payments`와 `v12_queue_refund`에 도달한다. 공개 약속 루트에는 `v12_checkin`도 있다. 크레딧 루트의 VERIFIED 제한 폐쇄에서는 이 현금 지점, 결제 Edge 및 공급자 호출을 찾지 못했다. 전체 폐쇄에서도 해당 크레딧 루트는 결제 Edge에 도달하지 않았다. 동적 cron/HTTP 증거에는 UNKNOWN이 남는다. VERIFIED 제한 결과는 분리 완료를 뜻하지 않는다. 직접 참조와 트리거 본문은 별도로 소스와 대조했다.

공개 분리 지점은 `friend_commitment_with_escrow → friend_commitment_v14 → friend_commitment_v130 → friend_commitment_before_socialing`과 운영 `review_queue`다. 여기서 구 분기를 떼고, 플랜 수정의 결제 보유 검사·093 트리거·094 체크인/cron·관측/카드 UI를 의존성 단위로 분해해야 한다. 이후 결제 테이블·RPC·Edge가 없는 격리 스키마에서 지급·예치·반환·몰수와 PASS 회귀를 함께 확인해야 폐쇄 판정을 할 수 있다. 이 검증의 실제 스택에는 기존 현금 객체가 설치되어 있었다. [대상 전이](state-transitions.md) · [테스트 범위](test-mapping.md)
