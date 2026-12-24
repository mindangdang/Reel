# P0-A 기술 영향 분석 — 영역 6~10

> 기준선: `105adf5` (PR #113 병합 후). 본 문서는 텍스트 분석만이며 코드·스키마·계약을
> 변경하지 않는다. 미결정 항목은 임의로 확정하지 않고 OD(제품 결정)/TD(기술 결정)
> 질문으로 남긴다. 법률 관련 항목은 결론이 아니라 전문가 검토가 필요한 질문 목록이다.
> 공급자 선정은 하지 않으며, 모든 외부 공급자의 운영 상태는 기존 인벤토리 기준
> `UNKNOWN`/`CONFIG_REQUIRED`(`CONFIGURED_VERIFIED` 0건,
> [provider-integration-inventory.md](../provider-integration-inventory.md))를 유지한다.

## 전제 (신정책 요약)

- 친구와 이미 잡은 약속을 미팅으로 확장한다(자만추). 약속(Plan)마다 이용하고,
  전체 일정이 아니라 일부 활동+시간대만 공유한다. 비슷한 팀을 추천하고 사용자가
  스크롤로 탐색하며, 오프라인 만남 성사를 지향한다.
- 노쇼 방지금은 현금 10,000원이다. 사전 친밀감 형성을 강제하지 않는다.
- 사진·취향 메타데이터를 탐색하고, 궁금할 때 자발적으로 제한 N개 질문을 한다.
- 만남 전 특정 시점부터 연락용 채팅을 허용한다.
- 만남 중/후 개인별 호감을 확인하고 인앱 애프터 요청을 보낸다.
- 미결정: 방지금 단위(개인/팀), 결제 시점·환불·취소·부분참석·노쇼 판정,
  피해 팀 분배, 수락·철회·동시 신청·예약 확정 규칙, 성비/선호, 질문 세부
  (N·단위·대상·시점·응답·공개), 채팅 개방·종료 시점, 호감 공개·애프터 수락 방식.
- 후보 구조(미확정): 지속 Team과 약속별 Plan 분리, 자동 매칭 라운드 대신
  추천·탐색·상호 수락, 가상 크레딧 대신 약속별 현금 결제·환불·정산,
  일상공유·미션·사전 상호작용 보상은 MVP 제외, 인증·초대·팀·안전·outbox·
  mutation journal 최대 재사용.

각 영역은 기존 자산(실경로/실명) → 충돌하는 기존 계약 → 재사용 가능 범위 →
신규 범위 → 선행 OD/TD → 검증 방법으로 서술한다.

---

## 영역 6. 현금 결제·환불·노쇼 정산

### 6.1 핵심 경고: 가상 크레딧 계약의 단위 변경으로 재사용 금지

현금 10,000원 방지금은 R3 크레딧 원장의 금액 단위를 `C`에서 `KRW`로 바꾸는
것으로 구현할 수 없다. 이유는 구조적이다.

| 구분 | R3 가상 크레딧 (기존 설계) | 현금 방지금 (신정책) |
|---|---|---|
| 자산의 소유 | 시스템이 발행·소각하는 내부 단위. 잔액은 분개 합으로 도출 | 사용자 돈. 시스템은 보관·반환·이전 의무를 질 수 있음 |
| 실패 모드 | DB 트랜잭션 롤백으로 원자성 확보 | 외부 PG 승인/취소/환불은 비동기·부분 실패·지연 확정 가능. DB 롤백으로 되돌릴 수 없음 |
| 정산 상대 | 없음(몰수는 Held 제거, 귀속은 B5-PD-07 미결정) | 피해 팀 분배 시 제3자 지급(송금/정산)이 발생 |
| 회계 | 내부 원장 보존만 | 예수금·매출·수수료·부가세 등 회계 처리와 증빙이 필요할 수 있음 |
| 소비자 권리 | 내부 정책으로 규정 | 청약철회·환불 기한 등 법정 권리가 개입할 수 있음 |
| 신원 | 계정 단위 | 결제자 본인 확인, 미성년 결제, 도용 결제 분쟁이 개입할 수 있음 |

따라서 R3에서 재사용 가능한 것은 **원장의 형태가 아니라 동시성·멱등성 패턴**
(canonical operation key, receipt, lock 순서, settlement intent 큐, terminal
배타성)이며, 돈의 이동 자체는 별도 도메인으로 설계해야 한다.

### 6.2 기존 자산

- **정책 정본**: [01_PRODUCT_SPEC.md](../01_PRODUCT_SPEC.md) D-08 — "크레딧 유지,
  실현금 결제 제외", 5,000원 카드 보증금(F-41) 폐기 확정, PortOne은 PASS
  공급자로만 유지. F-40(크레딧 예치·반환·몰수), F-43(지갑 조회, 구매/충전
  계약 신설 금지).
- **R3 handoff**: [r3-credit-implementation-handoff.md](../r3-credit-implementation-handoff.md)
  — foundation(`infrastructure/foundation/`, migration `.001`~`.016`)에 크레딧
  테이블/RPC/DTO가 **아직 없음**(주석 언급만). 즉 현금 전환 시 폐기할 실구현
  원장은 없고, 설계 문서만 존재한다.
- **B5 설계**: [phase2b/credit-ledger/](../phase2b/credit-ledger/README.md)
  (`ledger-architecture.md` BL-01~09, `ledger-schema.md`, `escrow-settlement.md`,
  `transaction-concurrency.md`, `pending-decisions.md` B5-PD-01~11).
- **API 계약**: [phase2b/api-contracts/api-contracts.md](../phase2b/api-contracts/api-contracts.md)
  §3.7 CREDIT-01~07. CREDIT-01 지갑 조회(읽기 전용), CREDIT-02/03/05/06 내부
  전이(클라이언트 직접 호출 금지), CREDIT-07 카드 보증금·실결제 RETIRE 자리.
  기계 판독 정본은 같은 디렉터리 `api-catalog.json`.
- **레거시 현금 경로(폐기 대상, 참고만)**:
  [phase2a/credit-commitment/cash-separation.md](../phase2a/credit-commitment/cash-separation.md),
  [phase2a/web-providers/portone-dependencies.md](../phase2a/web-providers/portone-dependencies.md)
  — `infrastructure/supabase/functions/pilot-payments/{index,portone,webhook}.ts`,
  `app_private.v12_payments`, RPC `pilot_payment_begin/lookup/observe/claim/cancel_ready/finish`,
  cron `dongne-pilot-payments`, `frontend/src/lib/pilot-payment.ts`(CARD 5,000원 고정,
  웹 전용, 네이티브 결제 SDK 없음), 모의 예치 `app_private.v7_mock_deposits`.
  현금 분리 분석 결론: 크레딧 여정조차 현금 객체 제거 폐쇄가 입증되지 않았고,
  레거시 참조·트리거가 현금 미사용 계정도 실행 경로에 포함한다.
- **Swift 표시 자산**: `ios/Reel/Home/MeView.swift` CreditsView,
  `ios/Reel/OnboardingHost.swift` 로컬 credits/creditLog/hold·release,
  `ios/Reel/Match/MeetService.swift` CreditEntry·MeetPlan. 전부 로컬 데모
  상태이며 정책 근거가 아니다(R3 handoff §3).
- **공통 인프라**: `.001` `reel_private.receipt`/`outbox`,
  `receipt_lookup/store`, 정렬 guard(`account_guard`), lock 순서 계약
  (`.013`/`.015` 헤더), `ios/Reel/Networking/MutationJournal.swift`(Owner
  Decision B), `FormationMutationRunner.swift`.

### 6.3 충돌하는 기존 계약

1. **D-08 정면 충돌**: "실현금 결제 제외"가 확정 결정이므로, 현금 방지금은
   D-08을 supersede하는 새 Owner Decision 없이는 착수할 수 없다. AGENTS.md의
   "실현금 결제는 제외하고 크레딧 원장은 유지한다(D-08)" 및 "실현금 결제·환불은
   신규 범위에서 제외" 문구도 함께 개정 대상이다.
2. **CREDIT-07 RETIRE 자리**: 실결제 계약을 만들지 않는 것이 계약이므로,
   현금 결제 API는 RETIRE 해제가 아니라 신규 계약군으로 신설해야 한다.
3. **R3 단위 계약**: R3 handoff §2.1 "KRW·소수·환율·결제 provider 식별자 없음",
   bigint/decimal string/Int64, 부분 정산 없음(전액 RETURN 또는 전액 FORFEIT),
   임의 mint 금지, 클라이언트 금액 주장 금지(C-68). 현금에서는 부분 환불·
   수수료 차감·PG 거래 식별자가 필요할 수 있어 이 계약들을 그대로 승계할 수 없다.
4. **Q12 예치 시점**: 매칭 시작 시 라운드별 예치, 배정 전 전액 반환, 배정 후
   기한 내 반환/이후 몰수. 신정책은 약속(Plan) 단위 이용이므로 예치 단위가
   라운드가 아니라 Plan/예약으로 바뀐다.
5. **몰수금 귀속 미결정(B5-PD-07)**: 가상 크레딧에서는 "사용자 Held 제거만
   확정, 비지출 pending 기록"으로 미룰 수 있었으나, 현금은 보관 중인 실제
   돈이라 귀속을 미루는 것 자체가 보관 의무·회계 처리를 발생시킨다.
6. **제한·탈퇴 계정 계약**: R3 §2.1은 제한 계정의 신규 grant/hold/spend와
   지갑 조회를 거부하되 기존 Hold 정산은 시스템 writer가 계속한다. 현금에서는
   제한·탈퇴 계정에게도 환불금 반환 의무가 남을 수 있어 "조회 거부"와
   "돈 반환"을 분리해야 한다.

### 6.4 R3 Credit Hold/escrow/Q-A/Q-B/Q-C와의 관계

- **Q-A (승인, 2026-12-24)**: 예치 승인을 `(team_id, condition_version_id,
  quote_id)` 튜플에 바인딩, 양쪽 명시 승인, 바인딩 변경 시 자동 무효화,
  START 전 철회 가능, START 트랜잭션 재검증. 현금 전환 시 "승인≠실행" 분리와
  바인딩 무효화 패턴은 재사용 후보이나, 바인딩 대상이 조건 버전이 아니라
  Plan·상대 팀·금액·환불 조건 버전으로 바뀌고, 실행이 PG 승인이라는 외부
  비동기 단계로 바뀐다. Q-A-S1(해체·차단·제한 시 미사용 승인 무효화, 정산
  의무 유지)과 Q-A-S2(철회 시 즉시 inbox 알림, 쿨다운 없음)도 패턴으로만 승계한다.
- **Q-B (승인)**: 잔액 부족 시 자동 START 없이 명시적 재시작, 새 idempotency
  key, 조건·승인·잔액 재검증. 현금에서는 "잔액 부족"이 "결제 실패/미결제"로
  바뀌며, 상대 팀이 먼저 결제한 상태에서 한쪽만 미결제인 비대칭 상태의
  수명·자동 해제·상대 환불이 새 문제가 된다. `balance_wait`를 요청 outcome
  기록과 도메인 대기 상태로 분리한 계약(R3 §2.3)은 결제 시도 outcome에도
  동일하게 적용할 가치가 있다.
- **Q-C (PENDING)**: 크레딧 수치·welcome grant 미결정, disabled seed·활성화
  차단 유지, PD-Q12-7이 5-1 SLICE_BLOCKER. 현금 전환이 확정되면 Q-C의
  예치 수치 부분은 소멸하지만, 참석 보상(별도 grant)과 방지금 반환의 구분,
  일상공유·미션 보상 MVP 제외 결정과 맞물려 "보상 크레딧 자체를 유지할지"가
  별도 OD가 된다. 크레딧을 완전 폐기하면 R3 전체가 폐기되고, 보상용으로
  남기면 현금 원장과 크레딧 원장이 공존하며 상호 환전 금지 경계가 필요하다.
- **Q-D (DEFERRED)**: 배정 후 취소 기한을 R5/R6로 연기, 전액 정산 invariant
  유지, 취소 정산 writer 비활성. 현금에서는 취소·환불 기한이 소비자 권리와
  직결될 수 있어 연기가 가능한 범위인지 자체가 법률 검토 질문이다.
- **Hold 상태기계**: `HELD(entry owner)` → 승계 → `HELD(assignment owner)` →
  `RETURNED|FORFEITED`(terminal 최초 1개), SettlementIntent 큐와
  `settle:{hold_id}` canonical key, ASSIGN vs END 배타성. 현금에서는 상태가
  최소한 `결제대기 → 승인 → 보관 → 환불대기 → 환불완료/몰수확정 → 분배대기 →
  분배완료`처럼 외부 확정 단계를 포함하게 되며, "terminal 최초 1개" invariant는
  환불과 몰수의 배타성으로 승계하되 PG 취소 실패 시 재시도·수동 개입 상태가
  추가된다.

### 6.5 재사용 가능 범위

- canonical operation key + fingerprint, receipt replay(현재 인가 후 재생),
  mutation journal(unknown outcome 시 key+HMAC digest 보존, 자동 재실행 금지,
  명시적 재시도는 동일 key+동일 payload) — 결제 시도에도 그대로 필요한 패턴.
- 정렬 guard → 도메인 행 → 계정 행 정렬 UPDATE의 lock 순서, CAS 기반 상태 전이,
  outbox lease/fence/retry와 발송 직전 재인가.
- "클라이언트가 금액·사유·대상·정책 버전을 주장할 수 없다"(C-68) — 금액은
  서버 정책 버전에서 도출하고 PG 요청 금액과 대조한다.
- 레거시 `pilot-payments`의 pre-register/lookup/cancel, webhook 서명 검증,
  worker claim 패턴은 **규칙 이식 원본**으로만 참고한다. 웹 전용·5,000원 고정·
  레거시 테이블 결합이 있어 코드 재사용이 아니다. PortOne PASS 공유 자산
  (`frontend/src/lib/portone.ts`의 `loadPortOne`, `PORTONE_STORE_ID`,
  `PORTONE_API_SECRET`, CSP origin)은 보호 대상이며, 결제 채널과 PASS 채널의
  분리 확인이 선행되어야 한다(운영 상태 UNKNOWN).

### 6.6 신규 범위 (전부 OD/TD 선행)

1. **PG/결제대행 연동**: 결제 수단(카드/간편결제/계좌이체 등), 네이티브 SDK vs
   웹뷰 vs 웹 결제, 앱스토어 인앱결제 정책과의 관계(디지털 재화 아님을 어떻게
   소명할지 포함), webhook 수신·서명 검증·순서 역전·복제 처리, 승인 조회
   (lookup) 기반 확정, 취소·부분취소 API, 정산 주기·수수료 구조.
2. **결제 상태기계와 대사(reconciliation)**: PG 거래와 내부 Plan/예약의
   1:1 바인딩, 미확정 거래의 주기적 조회·대사 worker, 금액 불일치·이중 승인·
   승인 후 내부 실패 시 자동 취소, 운영자 수동 조정 절차와 감사 로그.
3. **환불·정산 실행**: 원결제수단 환불 원칙 여부, 환불 불가 수단(계좌이체 등)
   처리, 피해 팀 분배 시 지급 수단(계좌 등록·본인 확인·송금 대행), 지급 실패·
   계좌 오류 재처리, 최소 지급액·수수료 부담 주체.
4. **정책 버전 관리**: 방지금 금액·환불 조건을 immutable policy version으로
   고정하고 결제 시점 버전을 거래에 스냅샷하는 구조. 조건 변경이 기존 결제에
   소급되지 않음을 보장.
5. **운영 표면**: 결제·환불·분쟁 조회, 수동 환불/몰수 확정 권한(OPS 계약 신설),
   이상 거래 탐지, 한도·속도 제한.

### 6.7 선행 OD/TD — 법률·회계·소비자보호 질문 (결론 아님)

아래는 전문가(법률/세무/회계) 검토와 Owner Decision이 필요한 질문 목록이다.
본 문서는 어느 항목도 결론 내리지 않는다.

**예치금 보관의 법적 성격**
- OD-6-1: 사용자가 낸 10,000원을 회사가 보관하다가 조건에 따라 반환/몰수/
  제3자에게 분배하는 구조가 전자금융거래법상 선불전자지급수단, 전자지급결제
  대행, 또는 그 밖의 인허가·등록 대상에 해당하는가? PG를 통하면 회사의 지위가
  어떻게 달라지는가?
- OD-6-2: 보관 중인 방지금에 대해 별도 계좌 분리, 지급보증, 예치(에스크로)
  서비스 이용 의무가 있는가? 회사 파산·서비스 종료 시 사용자 반환 청구는
  어떻게 보장되는가?
- OD-6-3: 몰수된 금액을 회사가 수익으로 인식할 수 있는가, 피해 팀 분배가
  의무인가 선택인가, 분배하지 않는 경우의 처분(소각에 해당하는 현금 처분)은
  무엇인가?

**소비자보호·청약철회**
- OD-6-4: 방지금 결제가 전자상거래법상 청약철회 대상인가? 만남 성사 전
  취소·철회 시 전액 환불이 강제되는가? "노쇼 시 몰수" 조항이 약관규제법상
  과도한 위약금으로 다투어질 여지는 없는가?
- OD-6-5: 환불 기한·방법에 법정 기준이 있는가? 결제 대행 수수료를 환불액에서
  차감할 수 있는가?
- OD-6-6: 미성년자 결제, 법정대리인 동의, 미성년자 취소권이 방지금에 어떻게
  적용되는가? PASS 본인인증의 연령 확인과 결제자 확인은 별개인가?

**본인인증·결제자 일치**
- OD-6-7: 결제 수단 명의자와 계정 본인(PASS 확인자)의 일치를 강제해야 하는가?
  타인 카드 결제·도용 결제·차지백 발생 시 몰수/분배가 이미 끝난 거래는
  어떻게 되돌리는가?
- OD-6-8: 피해 팀 분배 시 수령 계좌 명의 확인, 자금세탁방지·실명 확인 의무가
  회사에 있는가?

**회계·세무**
- OD-6-9: 방지금 수령 시 예수금 처리, 몰수·분배·수수료의 매출 인식 시점,
  부가가치세 과세 여부, PG 수수료의 비용 처리는 어떻게 되는가?
- OD-6-10: 피해 팀에 분배하는 금액의 소득 구분과 원천징수·지급명세서 의무가
  있는가? 현금영수증·세금계산서 발행 의무는 누구에게 있는가?
- OD-6-11: 거래 기록·증빙의 법정 보존 기간은 얼마이며, 기존 B9 보존 정책
  (OD-13/14, B5-PD-09)과 어떻게 결합하는가? 계정 삭제 시 결제 기록은
  어느 범위까지 남기는가?

**분쟁**
- OD-6-12: 노쇼 판정에 대한 이의제기 절차·기한·증거 기준을 약관에 어떻게
  명시해야 하는가? 판정 전 몰수금의 보관 상태는 무엇인가?
- OD-6-13: PG/PASS 공급자 계약 상태가 전부 UNKNOWN인 현 상황에서, 기존
  PortOne 결제 채널(RM-29~32 폐기 대상)의 실제 계약·진행 중 거래·미환불
  잔액이 존재하는가? (운영 UNKNOWN 조회, R8 진입 조건)

**제품 OD (미결정 승계)**
- OD-6-14: 방지금 단위는 개인별인가 팀별인가? 팀별이면 팀원 간 부담·환불
  수령 주체는 누구인가?
- OD-6-15: 결제 시점은 신청 시인가, 상호 수락 시인가, 예약 확정 시인가?
  한쪽만 결제한 비대칭 상태의 만료·자동 환불 규칙은?
- OD-6-16: 취소 시점별 환불 비율, 부분참석(팀원 1인만 참석) 시 처리,
  상대 팀 취소로 인한 내 방지금 반환 규칙은?
- OD-6-17: 피해 팀 분배 비율·상한, 분배 대상(팀/개인), 분배 대신 크레딧·
  쿠폰 등 대체 보상이 가능한가?

**TD**
- TD-6-1: PG 선정 기준(수수료, 정산 주기, 부분취소, webhook 신뢰성, 네이티브
  SDK, 간편결제 지원)과 sandbox 검증 계획. 선정 자체는 별도 승인.
- TD-6-2: 결제 확정 모델 — webhook 주도 vs 조회 주도 vs 병행, 미확정 거래
  대사 주기와 상태 전이, 이중 승인 방지 canonical key 설계.
- TD-6-3: 내부 현금 원장의 형태 — 복식 부기형 분개가 필요한가, 거래 상태
  테이블 + 감사 로그로 충분한가. 크레딧 원장(B5)과 테이블·operation 공간을
  공유하지 않는다는 경계를 어떻게 강제하는가.
- TD-6-4: 환불·분배 worker의 lease/fence, 외부 호출 멱등 키, 실패 시
  deadletter와 운영자 개입 경로.

### 6.8 검증

- PG sandbox에서 승인/취소/부분취소/webhook 복제·역순/조회 불일치 시나리오를
  contract test로 고정한다. fake PG로 내부 상태기계의 멱등성·대사·자동 취소를
  검증하되, fake 성공을 provider 검증으로 표기하지 않는다.
- 동시성: 양 팀 동시 결제, 결제 중 취소, 몰수 확정과 환불 요청 경합,
  차지백 사후 도착 시나리오를 직렬화 테스트로 검증한다.
- 금액 불변식: 보관 총액 = 미정산 거래 합, 환불+몰수+분배+수수료의 합이
  승인액을 초과하지 않음을 대사 쿼리로 상시 검증한다.
- 법률·세무 검토 결과가 OD-6-1~13에 문서로 답하기 전에는 실결제 활성화
  게이트를 열지 않는다.

---

## 영역 7. 제한적 질문 및 시간 기반 채팅

### 7.1 기존 자산

- **채팅 설계**: [phase2a/chat-safety/](../phase2a/chat-safety/README.md)
  (`access-matrix.md` 주체 9종×자원 8종, `retention-deletion.md`,
  `block-propagation.md`, `state-transitions.md`). 현행 레거시는 그룹 채팅
  중심이며, 파트너 1:1 채팅은 별도 표면(SAFETY-078)으로 존재한다.
- **API 계약**: GROUP-02/03 채팅 조회/전송, Group 종료 후 접근 차단 공통 전제,
  실시간은 invalidation 전용 구독 + RPC 재조회
  ([api-contracts.md](../phase2b/api-contracts/api-contracts.md) §3.5).
  Realtime은 `messages(id,group_id)` 힌트만, 본문은 재조회
  ([provider-integration-inventory.md](../provider-integration-inventory.md)
  Storage·Realtime 행).
- **Swift 자산**: `ios/Reel/Room/` — `RoomView.swift`, `ChatComposer.swift`,
  `ChatOutbox.swift`, `ChatMedia.swift`, `ChatIntro.swift`, `RoomInfoSheet.swift`
  등. OD-17 디자인 정본(`ios/`) 안의 화면 자산이다.
- **안전 자산**: `.013` `public.safety_block/unblock/report_submit`,
  `safety_blocks_reports()`, `.015` `safety_team_targets()` — 서버 인가 관계
  userRef로만 차단 가능(R2-E Q5), 신고 taxonomy rude/fake/unsafe/spam/other.
- **질문 기능의 기존 자산은 없다.** 후보 단계 상호작용은 투표(Q11: 1인 찬성+
  6시간 무반대, 명시 반대 시 불성립)로 설계돼 있을 뿐, 자유 질문/답변 계약은
  존재하지 않는다. 일상공유·미션은 MVP 제외 후보이므로 질문이 유일한 사전
  상호작용 표면이 된다.

### 7.2 충돌하는 기존 계약

1. **"사전 친밀감 강제 없음" vs 기존 후보 투표**: Q11 투표는 팀 단위 찬반이며
   개인 간 대화가 아니다. 질문은 개인(또는 팀) 간 콘텐츠 교환이므로 투표
   계약을 확장하는 것이 아니라 신규 도메인이다.
2. **채팅 개방 전제**: 기존 GROUP-02/03은 "배정 확정으로만 개설, 구성원 관계
   인가"가 전제다. 신정책의 채팅은 만남 전 특정 시점부터 열리는 연락용
   채널로, 개설 조건이 배정이 아니라 예약 확정+시간 조건으로 바뀐다.
3. **Group 종료 후 차단(Q10)**: 기존은 Group 종료 시 채팅·Moment 접근 차단 후
   보존 기간 뒤 삭제. 신정책 채팅의 종료 시점(만남 후 언제까지 열려 있는가,
   애프터 성사 시 연장되는가)은 미결정이며 Q10과 정합시켜야 한다.
4. **소개 완료 게이트**: 레거시 채팅은 소개 미완료 구성원의 읽기/전송을
   차단한다(access-matrix). 질문·채팅에 프로필 완성도 게이트를 둘지는 별도 결정.

### 7.3 재사용 가능 범위

- 관계 기반 인가 패턴: 채팅방 스코프 + 구성원 검사 RPC, RLS deny-by-default,
  Realtime invalidation + 재조회, 차단 쌍 메시지 숨김·답장 불가·알림 제외.
- `ChatOutbox.swift`의 클라이언트 전송 큐 패턴, mutation journal의 unknown
  outcome 처리(질문 전송·채팅 전송 모두 멱등 키 필요).
- 신고·차단 전파: 차단 시 방 종료·revision bump·알림 제외
  (`block-propagation.md`), 안전 표면의 restricted capability
  (제한 계정도 차단/신고/기존 팀 탈퇴 가능).
- outbox/inbox: `.006` `local_inbox` destination_kind 확장으로 질문 도착·
  채팅 개방 알림을 투영할 수 있다(현재 `invitation/invitation_batch/team`만 허용).

### 7.4 신규 범위

1. **질문 도메인**: 질문/답변 엔티티, N개 제한의 서버 강제(아래 7.5),
   질문 대상(개인/팀), 공개 범위(질문자·답변자·팀원), 답변 거부/무응답 처리,
   질문 내용 모더레이션·신고 연결.
2. **시간 기반 채팅 개방**: 개방 시점을 서버 시각 기준으로 판정하는 상태 전이
   (클라이언트 시계 불신), 개방 전에는 방 자체가 조회되지 않는지/읽기 전용인지,
   종료 후 읽기 전용 전환과 삭제 스케줄, 애프터 성사 시 채널 승계 여부.
3. **연락 정보 교환 정책**: 채팅 내 전화번호·SNS 계정 공유를 허용/차단/경고
   중 무엇으로 할지 — 기술적으로는 패턴 탐지·마스킹이 신규 범위다.

### 7.5 질문 N 제한의 서버 계약 (핵심)

N 제한은 UI 카운터가 아니라 서버 계약으로 강제해야 한다.

- **카운트 단위**: 질문자 개인 단위인가, 팀 단위인가, 상대 개인/팀 단위인가.
  팀 단위면 팀원 합산 카운터의 동시성(두 팀원 동시 질문 시 N 초과 방지)이
  필요하고, 개인 단위면 팀을 바꿔가며 우회하는 경로를 막을지 결정해야 한다.
- **카운트 시점**: 질문 전송 성공 시 차감인가, 답변 수신 시인가. 상대가
  답변하지 않거나 차단하면 카운트가 복원되는가. 삭제·철회한 질문은 카운트에
  남는가.
- **원자성**: 카운터 증가와 질문 INSERT를 같은 트랜잭션에서 수행하고,
  `(질문 주체, 대상, Plan/예약)` 단위 unique/CHECK로 상한을 구조적으로
  강제한다. 동시 요청 경합 테스트가 필수다.
- **멱등성**: 재전송(unknown outcome 재시도)이 카운트를 이중 차감하지 않도록
  canonical key `(actor, target, idempotency_key)`와 receipt를 결합한다.
- **우회 방지**: 새 Plan 생성·팀 재구성·차단 해제 후 재질문으로 N을 리셋할
  수 있는지, 기간 단위 상한(일/주)을 병행할지 결정한다.
- **공개 범위**: 질문과 답변을 팀원도 볼 수 있는가. 답변자가 공개 범위를
  선택할 수 있는가. 만남이 성사되지 않으면 질문·답변 기록은 언제 삭제되는가.

### 7.6 선행 OD/TD

- OD-7-1: N의 수치와 단위(개인/팀, 대상 개인/팀, Plan당/기간당).
- OD-7-2: 질문 가능 시점 — 탐색 단계(수락 전)인가, 상호 수락 후인가,
  예약 확정 후인가. 수락 전 질문이 허용되면 스팸·괴롭힘 표면이 커진다.
- OD-7-3: 답변 의무 여부, 무응답 시 처리, 답변 공개 범위.
- OD-7-4: 채팅 개방 시점(만남 몇 시간 전 등)과 종료 시점, 애프터 성사 시
  연장/승계, 노쇼·취소 시 즉시 종료 여부.
- OD-7-5: 채팅 내 연락처 교환 허용 여부와 모더레이션 수준.
- TD-7-1: 채팅방 엔티티를 기존 Group 채팅과 공유할지, Plan 단위 방을
  신설할지. 공유하면 Group 생명주기(Q6/Q10)와 Plan 생명주기가 결합된다.
- TD-7-2: 개방/종료 전이를 worker 스케줄로 수행할지, 조회 시점 lazy 판정으로
  할지. 알림(채팅 열림)은 outbox 생산자가 필요하므로 전이 시점 확정이 필요하다.
- TD-7-3: 메시지 보존·삭제 스케줄과 신고 증거 보존의 결합(영역 9와 공유).

### 7.7 검증

- N 상한 동시성 테스트(병렬 질문 시 정확히 N개만 성공), 재시도 멱등성,
  차단·제한 계정의 질문/채팅 거부, 개방 시점 경계(서버 시각 기준 전후 1초),
  종료 후 읽기/전송 거부, 차단 시 기존 방·질문 가시성 전파를 검증한다.
- Realtime 힌트만으로 본문이 새지 않는지, 관계 종료 후 재조회가 거부되는지
  확인한다.

---

## 영역 8. 참석 확인 및 개인별 애프터

### 8.1 기존 자산

- **GPS 체크인 정책**: [01_PRODUCT_SPEC.md](../01_PRODUCT_SPEC.md) F-42 —
  `/checkin`, 창 -30/+60분·100m·정확도 50m(폐기된 카드 경로 기준 수치라
  재확인 필요, OD-10 잔여). Q9/OD-08: 정확한 GPS는 체크인 검증에만 쓰고
  매칭 입력·점수화에 쓰지 않으며, 원본 GPS를 영구 보존하지 않고 검증 결과와
  원본 위치 데이터를 분리한다.
- **호감/Friendship**: F-45, AFFIN-01~04 — 실제 만남 확인 후에만 개인별 호감
  기록, 상호 호감 시에만 Friendship 생성, Group/Team 생명주기와 독립,
  Group 종료 후에도 유지(OD-10). AFFIN-04(해제)는 정책 미결정 자리.
- **정산 연결**: Q7 정상 참석 반환·노쇼 확정 몰수, B5-PD-04 부분 참석
  (미체크인 자동 몰수 금지 제안, 운영 심사), B5-PD-06 이의/정정(현행 7일·
  1~500자/운영자 근거), APPT-04 체크인, APPT-05 참석 판정, APPT-06
  취소·이의(정책 미결정 자리).
- **위치 자산**: `ios/Reel/Onboarding/RegionStepView.swift`,
  `ios/Reel/Team/TeamPlanViews.swift`의 MapKit/CoreLocation 지역 선택.
  체크인용 정밀 위치 수집·검증 구현은 foundation에 없다.

### 8.2 충돌하는 기존 계약

1. **만남 확인의 전제 변화**: 기존은 시스템이 배정한 Group/Appointment가
   만남의 단위였다. 신정책은 사용자가 이미 잡은 약속(Plan)이 단위이며,
   정확한 장소·시각을 시스템이 모를 수 있다. GPS 체크인은 "약속 장소"가
   서버에 등록돼 있어야 성립하므로, Plan에 장소·시각을 어느 정밀도로
   등록하게 할지가 선행 문제다. 일부 활동+시간대만 공유한다는 원칙과
   체크인용 정확한 장소 등록이 충돌할 수 있다.
2. **호감 공개 방식**: 기존 AFFIN은 상호 호감 시에만 Friendship이 생기고
   일방 호감은 상대에게 공개되지 않는 구조를 전제한다. 신정책의 "개인별
   호감 확인 + 인앱 애프터 요청"은 일방 요청이 상대에게 전달되는 구조일 수
   있어, 상호성 전제와 충돌한다. 애프터 요청 자체가 호감 공개이므로
   거절·무응답의 표시 방식이 새 계약이 된다.
3. **호감 자격의 입력**: 기존은 "검증된 만남 확인"이 호감 표시 자격이다.
   신정책은 만남 중/후 호감 확인을 말하므로, 만남 중(체크인 전/직후) 호감
   허용 여부가 자격 조건을 바꾼다.
4. **노쇼 판정의 증거 수준**: 가상 크레딧 몰수는 내부 정책으로 운영 심사를
   둘 수 있었으나, 현금 몰수는 영역 6의 분쟁·소비자보호 질문과 직결되어
   판정 증거의 객관성 요구가 높아진다.

### 8.3 재사용 가능 범위

- Q9 GPS 원칙(검증 전용, 원본 비영구 보존, 결과 분리)과 체크인 창·반경·
  정확도 파라미터를 정책 버전으로 분리하는 방식.
- AFFIN-01~03의 관계 모델(Friendship과 Team/Group 독립, 관계 목록 구분 표시
  AFFIN-03), 호감 기록의 멱등성·철회 자리(AFFIN-04).
- 이의제기 흐름의 형태(B5-PD-06: 기한, 사유, 운영자 판정 revision 고정,
  정정 시 원액 보상, 반대 판정 시 자동 재차감 금지) — 현금에서는 정정이
  환불/재청구로 바뀌므로 형태만 승계한다.
- 차단·신고와 호감의 상호작용 자리(OD-10 잔여: 호감 철회·차단·신고 상호작용).

### 8.4 신규 범위

1. **참석 확인 수단**: GPS 체크인 외 대안 — 상호 확인(상대 팀이 참석을
   확인), QR/코드 교환, 사진 인증, 채팅 내 도착 선언 등. 각 수단의 위조
   난이도와 개인정보 수집량이 다르므로 정책 결정 후 구현한다. GPS를 쓰면
   위치 권한 거부·실내 정확도·대리 체크인(위치 위조) 대응이 신규 범위다.
2. **노쇼 판정 파이프라인**: 체크인 없음 = 노쇼로 자동 확정하지 않는다는
   B5-PD-04 제안의 승계 여부, 판정 유예 기간, 상대 팀 진술의 증거력,
   부분참석(1인 참석) 시 팀 단위/개인 단위 판정 분리, 판정 결과와 방지금
   정산 intent의 결합(영역 6).
3. **애프터 도메인**: 애프터 요청/수락/거절/만료 상태기계, 요청 가능 기간과
   횟수 제한, 수락 시 채팅 채널 승계(영역 7) 또는 Friendship 생성 중
   무엇이 되는지, 거절 후 재요청 금지와 차단 연동.

### 8.5 선행 OD/TD

- OD-8-1: Plan에 등록하는 장소·시각의 정밀도(지역 단위 vs 정확한 장소)와
  상대 팀 공개 범위. 체크인 가능 조건과의 관계.
- OD-8-2: 참석 확인 수단과 조합(단일 수단 강제 vs 복수 수단 중 택일),
  확인 실패 시 구제 절차.
- OD-8-3: 노쇼 판정 주체(자동/상대 진술/운영 심사), 유예·이의 기한,
  부분참석 판정 단위.
- OD-8-4: 호감 공개 방식 — 상호 확인형(AFFIN 승계)인가, 일방 애프터
  요청형인가, 병행인가. 거절·무응답의 상대 표시 여부.
- OD-8-5: 애프터 수락의 효과(Friendship 생성, 채팅 연장, 새 Plan 제안 중
  무엇인지)와 요청 횟수·기간 제한.
- TD-8-1: 체크인 원본 위치의 일시 처리·보존 기간, 정확도 기준, 이의 증빙
  범위(OD-08 잔여 승계). 위치 로그 비노출 강제 방법.
- TD-8-2: 판정 revision과 정산 intent의 결합 — 판정 번복 시 이미 실행된
  환불/분배를 어떻게 정정하는가(영역 6 TD-6-3과 공유).

### 8.6 검증

- 체크인 창·반경·정확도 경계값, 위치 권한 거부, 위조 위치 신호 처리,
  체크인 없는 노쇼 판정의 유예·이의 흐름, 부분참석 판정, 호감/애프터
  상태 전이의 멱등성과 차단 연동을 검증한다.
- 원본 GPS가 로그·분석 이벤트·장기 테이블에 남지 않음을 정적 스캔과
  스키마 검사로 고정한다.

---

## 영역 9. 개인정보·접근 인가·신고·차단

### 9.1 기존 자산

- **공개 매트릭스**: [phase2b/privacy/disclosure-matrix.md](../phase2b/privacy/disclosure-matrix.md)
  (B9, PARTIAL/REVIEW) — 관계별 프로필/사진/팀 조건/후보 정보/채팅/약속/
  Friendship/신고·차단 기록 접근표. 확정: 실제 프로필 사진은 서버 인가 관계
  (팀 형성 단계 R2 Q3-B+, 인가된 후보 Q8)에서만 공개, 인증·얼굴 원본은
  어떤 관계에서도 비공개, 나이·성별은 PASS 검증값만 공개(R2 Q7-B),
  후보 사진 공개 설정 기본 ON·OFF 시 매칭 시작 불가(R1 Q3-A), 공개 범위
  동의 F-12는 독립 필수 동의로 버전·이력 관리(R1 Q2-A).
- **안전 구현**: `.013` formation_safety(`safety_block/unblock/report_submit`,
  `safety_terminate_pair`, `safety_revoke_relation_inbox`), `.014` hardening,
  `.015` `safety_team_targets()`와 restricted capability. 차단 시 2인 팀
  자동 해체(R2 Q5-B), 차단 목록에는 닉네임만 표시(R2-E Q4), 신고만으로
  즉시 제재하지 않음. 잔여: SAFE-R2D-08(미가입 번호 초대 토큰의 차단 중
  SMS 발송·unblock 후 부활, 실 SMS 활성화와 Gate 2 주장 차단),
  SAFE-R2D-09(차단/신고 범위 잔여).
- **보존 정책**: [phase2b/privacy/retention-policy.md](../phase2b/privacy/retention-policy.md),
  `account-deletion-policy.md`, Q10(Group 종료 후 접근 차단→보존 후 삭제,
  탈퇴 시 식별정보 삭제 기본+필수 보존 분리). 구체 기간은 OD-13/14 미결정.
- **인가 패턴**: JWT Bearer + 서버 인가(D-11), RLS deny-by-default,
  SECURITY DEFINER RPC만 공개, 관계 기반 userRef, 서명 URL 단기 만료와
  관계 종료 후 잔존 URL 문제(B3 전달 사항).

### 9.2 탐색 단계 공개 확대의 privacy 영향

신정책의 핵심 변화는 **공개 시점의 전진**이다. 기존은 서버가 인가한 후보
관계(라운드 안의 제한된 상대)에게만 사진이 공개됐으나, 신정책은 추천·스크롤
탐색 단계에서 불특정 다수의 팀이 사진·취향 메타데이터를 본다. 영향은 다음과 같다.

1. **공개 범위의 질적 변화**: 후보 관계는 양쪽이 매칭을 시작한 상태의
   상호 공개였으나, 탐색 공개는 상대가 나를 보고 있다는 사실을 내가 모르는
   비대칭 공개다. F-12 공개 범위 동의의 문구·버전을 이 구조에 맞게
   개정해야 하며, 기존 동의로 탐색 공개를 커버할 수 있는지는 법률 검토
   질문이다. 사진 공개 OFF 시 탐색 자체가 불가능해지는지(기존: 매칭 시작
   불가)도 재정의가 필요하다.
2. **취향 메타데이터의 민감도**: 활동·취향·시간대 패턴은 생활 패턴 추론
   재료다. "일부 활동+시간대만 공유" 원칙이 있어도, 반복 노출되는 Plan
   이력이 누적되면 일정 패턴이 재구성될 수 있다. 탐색 피드에 노출되는
   필드를 최소 집합으로 고정하고, 과거 Plan 이력은 노출하지 않는 계약이 필요하다.
3. **스크롤 탐색의 열거 위험**: 피드를 끝까지 스크롤하면 전체 사용자 풀을
   열거할 수 있다. 노출 상한, 동일 팀 반복 노출 제한, 지역·시간대 필터의
   최소 단위, 스크래핑 탐지(rate limit, 비정상 조회 패턴)가 신규 요구다.
   사진 서명 URL의 잔존 문제도 노출 규모만큼 커진다.
4. **성비/선호 필터**: 성별 선호를 탐색 필터로 제공하면 PASS 검증 성별의
   공개 범위와 차별 관련 정책 질문이 생긴다(미결정 승계).
5. **질문·채팅 표면 확대**: 탐색 단계 질문 허용 시(OD-7-2) 관계 없는
   사용자로부터의 접촉이 가능해져 신고·차단·속도 제한의 중요도가 올라간다.

### 9.3 disclosure matrix 갱신안 (제안, 확정 아님)

기존 매트릭스에 "탐색 노출 상대"와 "상호 수락 후/예약 확정 후" 관계를
추가하는 형태가 필요하다. 아래는 갱신 방향 제안이며 각 셀은 OD 대상이다.

| 관계 | 프로필 기본 | 실제 사진 | 취향 메타데이터 | Plan 활동·시간대 | 정확한 장소·시각 | 질문 | 채팅 | 호감·애프터 |
|---|---|---|---|---|---|---|---|---|
| 관계없는 일반 사용자 | ○ | ○ | ○ | ○ | ○ | ○ | ○ | ○ |
| 탐색 노출 상대(추천 피드) | ◐ 닉네임·검증 나이/성별? | ◐ 공개 설정 ON 전제? | ◐ 최소 집합? | ● 공유분만 | ○ | ◐ OD-7-2 | ○ | ○ |
| 상호 수락 후 | ◐ | ● | ● | ● | ◐ OD-8-1 | ● N 제한 | ○ 개방 전 | ○ |
| 예약 확정+채팅 개방 후 | ● | ● | ● | ● | ◐ OD-8-1 | ◐ 종료 여부 | ● | ○ |
| 만남 확인 후 | ● | ● | ● | 종료 | 종료 | ○ | ◐ OD-7-4 | ● |
| 애프터 수락 후 | ◐ Friendship 범위 | ◐ | ◐ | ○ | ○ | ○ | ◐ 승계 여부 | ● |
| 차단 관계 | 닉네임만(본인 목록) | ○ | ○ | ○ 후보 제외 | ○ | ○ | ○ | ○ |
| 인증·얼굴 원본 | 전 관계 ○ (기존 확정 유지) | | | | | | | |

### 9.4 충돌하는 기존 계약

1. **Q8 후보 사진 공개**: "인가된 후보 관계에서만"이 확정인데 탐색 공개는
   인가 관계 성립 전 공개다. Q8을 supersede하거나 "탐색 노출"을 새로운
   인가 관계로 정의하는 결정이 필요하다.
2. **차단 전파 범위**: 기존 차단은 팀 해체·후보 제외·inbox 회수까지
   전파된다. 신정책에서는 탐색 피드 제외, 진행 중 신청·예약·결제·질문·
   채팅에 대한 차단 효과가 각각 정의돼야 하며, 특히 예약 확정 후 차단 시
   방지금 정산(영역 6)과 결합된다. SAFE-R2D-09 잔여와 함께 닫아야 한다.
3. **신고 taxonomy**: rude/fake/unsafe/spam/other(R2-E Q7)는 질문·채팅·
   노쇼·결제 분쟁 사유를 담지 못한다. 사유 확장과 서버 강제(현재 other
   상세 필수만, 서버 강제는 R-36/B4 연기)가 필요하다.
4. **제한 계정 capability**: restricted 계정은 차단/신고/기존 팀 탈퇴만
   가능하다. 현금 환불 수령, 진행 중 예약의 취소, 이의제기가 제한 계정에게
   허용되는지 재정의가 필요하다.

### 9.5 재사용 가능 범위

- 관계 기반 인가와 userRef, 사진 발급 시 관계 재검사, 서명 URL 단기 만료,
  차단 시 inbox 회수와 팀 해체 전파, 신고·차단 기록의 본인 범위 조회.
- F-12 독립 동의의 버전·이력 관리 구조 — 동의 문구 개정 시 재동의 흐름에 재사용.
- PASS 검증값만 공개(R2 Q7-B), 인증 원본 비공개(Q8) 원칙.

### 9.6 선행 OD/TD

- OD-9-1: 탐색 단계 공개 필드 최소 집합과 사진 공개 설정 OFF의 효과.
- OD-9-2: F-12 동의 개정과 기존 사용자 재동의 필요 여부(법률 검토 포함).
- OD-9-3: 성비/선호 필터 제공 여부와 공개 필드.
- OD-9-4: 예약 확정 후 차단·신고 시 예약/방지금/채팅 처리.
- OD-9-5: 질문·채팅·결제 기록의 보존 기간과 신고 증거 보존(OD-13/14 결합).
- TD-9-1: 탐색 피드 열거 방지 — 노출 상한, 커서 설계, rate limit,
  사진 URL 발급 감사.
- TD-9-2: 관계 종료 시 사진 URL 무효화 방식(B3 잔여: 단기 만료 vs 재검사
  프록시 vs 세대 무효화).

### 9.7 검증

- 관계별 접근 매트릭스를 자동 테스트로 고정한다(탐색 상대가 정확한 장소·
  연락처·과거 Plan에 접근 불가, 차단 후 피드·질문·채팅·사진 전부 차단).
- 서명 URL 만료·관계 종료 후 접근 거부, 피드 열거 rate limit,
  동의 버전 불일치 시 탐색 노출 중단를 검증한다.

---

## 영역 10. API·DB·worker·알림·SwiftUI·테스트

### 10.1 기존 자산

- **API 카탈로그**: [phase2b/api-contracts/](../phase2b/api-contracts/README.md)
  — `api-catalog.json`(기계 판독 정본), `api-contracts.md`,
  `common-conventions.md`, `error-catalog.md`, `idempotency-matrix.md`.
  transport 원칙: 상태 전이는 RPC, 공급자 비밀 작업은 Edge Function,
  실시간은 invalidation 전용. 정책 미결정 자리는 `POLICY_NOT_DECIDED`로 닫는다.
  현행 구현 표면은 Formation 중심 25개 typed 메서드
  (`ios/Reel/Networking/FormationAPI.swift`)이며 TEAM-13/14, COND-04~07,
  SAFETY-04 등은 NOT_IMPLEMENTED다.
- **DB**: `infrastructure/foundation/supabase/migrations/` `.001`~`.016`
  (`.016`=`invite_my_waiting()`). forward migration만 추가하고 기존 migration을
  수정하지 않는 계약. 다음 번호 후보 `.017`은 예약된 번호가 아니다
  (R3 handoff 선행 조건 1).
- **worker/outbox**: `.001` outbox/receipt, `.005`/`.006` lease/fence/retry,
  `outbox_enqueue/claim/reauthorize/commit_local/commit_with_policy/ack`,
  `local_inbox`(destination_kind 3종), `infrastructure/foundation/local-worker.ts`
  LocalWorkerPort, `invitation-worker.ts`. 발송 직전 재인가
  (`outbox_reauthorize`)와 recipient epoch 검사가 있다.
- **알림/APNs**: 구현 없음. Swift 권한 요청 UI만 존재하고 토큰 등록·
  entitlements가 없다. D-12 직접 APNs, C-26 등록/C-59 인박스·페이로드/
  C-60 워커 설계 자리만 존재. Apple Developer·Bundle ID·.p8 키 전부
  미프로비저닝(OD-16/18/21). Expo Push 규칙(claim/fence/retry/재인가/
  목적지 재조회)만 이식 원본이다.
- **SwiftUI**: `ios/`가 OD-17 디자인 정본. `ios/Reel/Home/`
  (FormationHomeStore, FormationFlowStore, MeView, NoticesView,
  RestrictedSafetyStore, ServerHomeView), `Match/`(CandidateViews,
  MeetService, MeetDemoService), `Room/`(채팅 자산), `Team/`, `Onboarding/`,
  `Networking/`(FormationAPI, FoundationAPIClient, MutationJournal,
  FormationMutationRunner, SessionFoundation). Home gate는
  `registrationComplete && formationAllowed && accountState == "normal"`.
- **테스트**: `infrastructure/foundation/tests/` — `formation-db.mjs`,
  `formation-e2e-http.mjs`, `safety-db.mjs`/`safety-http.mjs`,
  `team-*.mjs`, `invitation-*.mjs`, `local-worker.test.mjs` 등.
  `local.sh`의 upgrade 스위트 6종 chain(`upgrade-formation-all`)과
  `scripts/check-release-isolation.mjs`(Release 번들 마커 스캔+Debug 양성 대조).
  `ios/ReelTests/` — FormationIntegratedReviewTests 등. Simulator UI 여정은
  NOT_RUN 상태가 유지되고 있다(R2-F/R2 LOCAL_COMPLETE withheld 사유).

### 10.2 API 카탈로그 영향

- **신규 계약군 필요**: Plan(생성·공유 범위·수정·종료), 탐색/추천(피드 조회,
  커서, 노출 기록), 신청·수락·철회·예약 확정, 결제·환불·정산 조회,
  질문·답변, 채팅 개방 상태, 참석 확인·노쇼 판정·이의, 호감·애프터.
  기존 MATCH-01~07(라운드·투표·배정), COND-04/07(START·예치 승인),
  CREDIT-01~07은 신정책에서 의미가 바뀌거나 폐기되므로, 카탈로그에서
  supersede/RETIRE 표기를 명시하고 신규 ID를 부여해야 한다. 기존 ID의
  의미를 조용히 바꾸지 않는다.
- **멱등성 매트릭스 확장**: 결제 시도, 질문 전송, 신청·수락, 체크인,
  애프터 요청은 전부 멱등 키와 receipt가 필요하다. `idempotency-matrix.md`와
  error-catalog에 결제 실패·상한 초과·개방 전 접근 등의 오류 코드를 추가한다.
- **정책 자리 격리 유지**: 미결정 분기(환불 비율, 노쇼 판정, 채팅 개방 시점 등)는
  `POLICY_NOT_DECIDED`로 닫아 승인 전 전이가 활성화되지 않게 한다.

### 10.3 DB·migration 영향 (.017 이후)

- `.001`~`.016`은 수정하지 않고 forward migration으로만 추가한다. Plan,
  탐색 노출, 신청/예약, 결제 거래, 질문, 채팅방, 참석 판정, 애프터 테이블이
  신규로 필요하며, 각 테이블은 RLS enable+정책 없음, `reel_private` revoke,
  public RPC만 security definer+authenticated grant라는 기존 관례를 따른다.
- **Team/Plan 분리**가 채택되면 기존 team/condition 테이블(`.009`~`.012`)과의
  관계(Plan이 Team에 속하는가, condition이 Plan으로 흡수되는가)를 먼저
  확정해야 migration 순서를 정할 수 있다. 조건 승인 계약(R2 Q4/Q6)과
  Plan 공유 범위 승인이 같은 메커니즘인지도 결정 대상이다.
- 현금 거래 테이블은 크레딧 설계(B5)와 operation 공간을 공유하지 않으며,
  금액은 KRW 정수, PG 거래 식별자·정책 버전 스냅샷을 포함한다(TD-6-3).
- upgrade 테스트는 기존 6종 chain에 신규 migration upgrade 스위트를
  추가하는 방식으로 확장하고, clean install 인벤토리 대조를 유지한다.

### 10.4 worker·outbox·알림 영향

- **신규 outbox 생산자**: 신청 도착, 수락/거절, 예약 확정, 결제 완료/실패,
  환불 완료, 질문 도착, 채팅 개방, 만남 임박, 노쇼 판정, 애프터 요청.
  `local_inbox` destination_kind 확장과 관계 재검증 분기가 선행된다
  (R3 handoff가 크레딧 알림에 대해 지적한 것과 같은 확장 지점).
- **시간 기반 전이 worker**: 채팅 개방/종료, 신청 만료, 결제 비대칭 만료,
  노쇼 판정 유예 종료, 질문 만료는 스케줄 전이가 필요하다. 기존 outbox
  lease/fence 패턴을 재사용하되, 전이 자체의 멱등성과 재인가를 보장한다.
- **APNs 미검증 유지**: 위 알림은 전부 inbox 투영까지만 로컬 검증 가능하고,
  실제 푸시 표시는 APNs 프로비저닝(OD-16/18/21) 이후 R8/R9 영역이다.
  payload 개인정보 최소 필드, 탭 시 재조회 원칙을 유지한다. 결제·환불
  알림은 금액 포함 여부 자체가 privacy 결정이다.
- **결제 webhook/대사 worker**는 outbox와 별도 경계로 둔다. 외부 확정
  이벤트를 내부 상태 전이로 변환하는 지점에서 서명 검증·복제 제거·순서
  보장을 수행한다(TD-6-2).

### 10.5 SwiftUI 영향 (ios/ 디자인 정본 유지)

- OD-17에 따라 `ios/` SwiftUI 디자인 체계가 유일한 UI/UX 정본이며, 신정책
  화면(탐색 피드, Plan 공유, 질문, 결제, 채팅 개방, 애프터)도 이 체계 안에서
  설계한다. Expo 디자인은 참조하지 않는다.
- 재사용: SessionFoundation·MutationJournal·FormationMutationRunner의
  세션 세대 바인딩과 캐시 purge, RestrictedSafetyStore의 제한 계정 표면,
  Room 채팅 자산, CandidateViews의 후보 표시 패턴(탐색 카드로 전용 시
  디자인 정본 내 재설계 필요).
- 신규: 결제 화면과 PG SDK/웹뷰 통합(네이티브 결제 자산 없음), 탐색 피드
  스크롤·커서, 질문 작성/답변, 체크인 위치 권한 흐름, 애프터 요청/수락.
  MeView CreditsView는 현금 전환 시 지갑이 아니라 결제·환불 내역 표면으로
  재정의되며, 로컬 credits 상태와 데모 문구(부분 환불 등)는 제거 대상이다.
- Release fail-closed와 `check-release-isolation.mjs` 마커 목록에 결제
  데모·mock 경로가 새지 않도록 마커를 확장한다.

### 10.6 테스트 자산 재사용

- 재사용: foundation DB/HTTP 테스트 하네스(`formation-db.mjs` 패턴),
  `formation-e2e-http.mjs`의 실스택 여정 방식, upgrade chain,
  Release isolation 검사, Swift 단위 테스트 구조와 통합 검토 회귀 테스트 방식.
- 신규 필요: PG fake contract test, 대사 불변식 테스트, 질문 N 동시성,
  채팅 개방 경계, 탐색 인가 매트릭스, 노쇼 판정·이의 흐름, 차단 전파의
  신규 표면(피드·신청·예약·결제) 검증.
- 증거 수준 구분 유지: mock/CI PASS는 HTTP/E2E/provider/staging/device
  증거가 아니며, Simulator UI 여정 NOT_RUN 상태는 신정책 화면에서도
  별도 검증 전까지 유지된다.

### 10.7 선행 OD/TD

- OD-10-1: Team/Plan 분리 채택 여부와 condition 계약의 흡수/유지.
- OD-10-2: 기존 MATCH/COND/CREDIT 계약군의 폐기 범위와 R3/R4 handoff의
  지위(폐기 vs 보상 크레딧용 유지).
- TD-10-1: 탐색 피드 랭킹·커서·노출 기록의 서버 계약과 열거 방지(TD-9-1 공유).
- TD-10-2: 시간 기반 전이의 실행 모델(worker 스케줄 vs lazy 판정)과
  알림 생산자 결합.
- TD-10-3: APNs 프로비저닝 시점과 inbox-only 기간의 사용자 경험.

### 10.8 검증

- 카탈로그-구현 정합성 검사(신규 ID, RETIRE 표기, 멱등성 매트릭스),
  clean install + upgrade chain, outbox 재인가·fence 경합,
  Release isolation 마커 확장, Swift 회귀 테스트를 기존 CI 분류 규칙
  (검증 정확성 > 회귀 방지 > 안정성) 안에서 수행한다.

---

## 재사용 매트릭스 (영역 6~10)

판정: `REUSE` 그대로 재사용 / `EXTEND` 확장 후 재사용 / `PATTERN` 패턴·규칙만
이식 / `REFERENCE_ONLY` 참고만 / `RETIRE` 폐기 / `NEW` 신규.

| 영역 | 자산 (실경로/실명) | 판정 | 비고 |
|---|---|---|---|
| 6 | D-08 크레딧 유지·실현금 제외 ([01_PRODUCT_SPEC.md](../01_PRODUCT_SPEC.md)) | RETIRE (supersede 필요) | 현금 방지금과 정면 충돌. 새 OD 없이는 착수 불가 |
| 6 | R3 handoff primitive 계약 (hold_batch/settle/canonical key) | PATTERN | 원장 형태가 아니라 멱등성·배타성·lock 패턴만 승계 |
| 6 | Q-A 승인 바인딩·무효화, Q-B 명시적 재시작 | PATTERN | 바인딩 대상과 실행 수단(PG 승인)이 바뀜 |
| 6 | Q-C 수치·welcome grant (PENDING, disabled seed) | RETIRE 또는 재정의 | 보상 크레딧 유지 여부가 별도 OD |
| 6 | B5 credit-ledger 설계 (BL-01~09, B5-PD-01~11) | REFERENCE_ONLY | 현금 원장은 별도 설계(TD-6-3) |
| 6 | CREDIT-01~07 API 계약 | RETIRE/신규 계약군 | CREDIT-07 RETIRE 해제 아닌 신설 |
| 6 | 레거시 `pilot-payments` Edge, `v12_payments`, `pilot-payment.ts` | REFERENCE_ONLY | 웹 전용·5,000원 고정·레거시 결합. 규칙 이식 원본 |
| 6 | PortOne PASS 공유 자산 (`portone.ts`, env, CSP) | REUSE (보호) | 결제/PASS 채널 분리 확인 선행, 운영 UNKNOWN |
| 6 | receipt·mutation journal·outbox lease/fence | REUSE/EXTEND | 결제 시도 outcome에 동일 적용 |
| 6 | PG 연동·webhook·대사·환불/분배 worker | NEW | 공급자 선정·법률 검토 선행(OD-6-1~13, TD-6-1~4) |
| 7 | chat-safety 접근표·차단 전파·보존 분석 | PATTERN | 그룹 전제를 Plan/시간 조건으로 재정의 |
| 7 | GROUP-02/03 채팅 계약, Realtime invalidation+재조회 | EXTEND | 개설 조건이 배정→예약+시간으로 변경 |
| 7 | `ios/Reel/Room/` 채팅 자산, ChatOutbox | REUSE/EXTEND | OD-17 정본 내 재사용 |
| 7 | Q11 후보 투표 계약 | RETIRE 또는 축소 | 질문·상호 수락으로 대체되는지 OD |
| 7 | 질문 도메인 + N 서버 강제 | NEW | 카운트 단위·원자성·멱등성 계약 신설(7.5) |
| 7 | 시간 기반 채팅 개방/종료 전이 | NEW | worker vs lazy 판정 TD-7-2 |
| 8 | Q9 GPS 원칙 (검증 전용·원본 비보존·결과 분리) | REUSE | 체크인 수단과 무관하게 유지 |
| 8 | F-42 체크인 수치 (-30/+60분·100m·50m) | REFERENCE_ONLY | 폐기 경로 기준 수치, 재확인 필요 |
| 8 | AFFIN-01~03 호감/Friendship 모델 | EXTEND | 일방 애프터 요청과 상호성 충돌 해소 선행(OD-8-4) |
| 8 | B5-PD-04/06 부분참석·이의 흐름 형태 | PATTERN | 현금 정정으로 변환 필요 |
| 8 | 참석 확인 수단·노쇼 판정 파이프라인·애프터 상태기계 | NEW | Plan 장소 정밀도(OD-8-1) 선행 |
| 9 | disclosure-matrix (B9) 관계 기반 접근표 | EXTEND | 탐색 노출 관계 추가, Q8 supersede 검토 |
| 9 | `.013`~`.015` safety 구현 (block/report/restricted) | EXTEND | 피드·신청·예약·결제 전파 범위 확장 |
| 9 | F-12 독립 동의 버전·이력 구조 | REUSE/EXTEND | 탐색 공개 문구 개정·재동의 검토 |
| 9 | PASS 검증값만 공개, 인증 원본 비공개 | REUSE | 기존 확정 유지 |
| 9 | 탐색 열거 방지·노출 상한·rate limit | NEW | TD-9-1 |
| 10 | api-catalog.json + 공통 규약·멱등성 매트릭스 | EXTEND | 신규 계약군, 기존 ID supersede/RETIRE 명시 |
| 10 | migration `.001`~`.016` + forward-only 관례 | REUSE | `.017` 이후 신규 테이블 추가 |
| 10 | outbox/inbox (`local_inbox` destination_kind) | EXTEND | 신규 생산자·destination 확장 |
| 10 | APNs 설계 자리 (C-26/59/60), Expo Push 규칙 | PATTERN | 실구현·프로비저닝 없음, R8/R9 영역 |
| 10 | `ios/` 디자인 정본, Session/Journal/Runner 인프라 | REUSE | OD-17 유지, 신규 화면은 체계 내 설계 |
| 10 | MeView CreditsView·로컬 credits 상태 | RETIRE/재정의 | 결제·환불 내역 표면으로 교체 |
| 10 | foundation 테스트 하네스·upgrade chain·Release isolation | EXTEND | 신규 스위트·마커 추가 |
| 10 | Simulator UI 여정 검증 | NOT_RUN 유지 | 신정책 화면도 별도 검증 전까지 동일 |

## 종합

영역 6~10의 공통 결론은 세 가지다. 첫째, 현금 방지금은 기존 크레딧 계약의
연장이 아니라 D-08을 supersede하는 새 도메인이며, 법률·회계·소비자보호
질문(OD-6-1~13)에 대한 전문가 검토와 PG 선정(TD-6-1)이 구현보다 먼저다.
둘째, 질문·채팅·참석·애프터는 기존 채팅/호감 자산의 패턴을 재사용할 수
있으나, N 제한의 서버 강제, 시간 기반 개방, 일방 애프터와 상호성의 충돌
해소는 신규 계약이다. 셋째, 탐색 단계 공개 확대는 Q8 후보 공개 계약과
F-12 동의를 다시 여는 privacy 변경이며, 인가 매트릭스 갱신과 열거 방지가
탐색 구현의 선행 조건이다. 인증·초대·팀·안전·outbox·journal 인프라는
전 영역에서 재사용 축으로 유지된다.
