# 03. 목표 아키텍처 (Phase 1.5 확정본)

> **P0-C 통합 (2026-12-25):** 승인 50개와 P0-B 설계를 §0에
> 통합했다([01 §0](01_PRODUCT_SPEC.md),
> [product-policy-delta/](product-policy-delta/README.md)). 이 문서의
> 자동 라운드·크레딧 예치·ASSIGN 관련 계약은 §0과 계약 대응표로
> 대체된 승인 이력이며 신규 구현의 목표 계약으로 사용하지 않는다.


> **Q11~Q13 Delta (기준선 #75):** §4.1/§6의 횡단 경계는 [공동 TX](phase2b/state-concurrency/transaction-boundaries.md) 및 [RTD](phase2b/api-contracts/remaining-technical-decisions.md) 적용. START 2인 승인·원자 Hold 및 대기, VOTE 후보별 resolution, ASSIGN 4인 예약+자동 Group/Appointment+Hold 승계, END 미배정 전액 반환. 4인 약속 동의/72h 폐기. 충돌하는 기존 상세는 superseded.

> 기준선: main `8d119cf` (PR #47·#48 병합). 확정 결정 D-01~D-13([01 §5.1](01_PRODUCT_SPEC.md))이 기존 가설·제안보다 우선한다.
> 관측 사실 / 확정 결정 / 설계 제안 / 미결정을 구분한다. ID 체계: `F-` `C-` `TD-` `RM-` `T-` `OD-` `D-` `MT-`.
> **Clean Baseline(B) 채택은 OD-23으로 승인·확정됐다**(2026-12-20 Owner 결정, [phase2a/integration/strategy-comparison.md](phase2a/integration/strategy-comparison.md)). 단 신규 Supabase 프로비저닝 실행과 기존 환경 종료·데이터 삭제는 별도 승인 대상이며 아직 승인되지 않았다. 본 문서의 Baseline B 서술은 채택 확정 전제이며, Strategy A(전진 마이그레이션) fallback(§1)은 역사적 대안 기록으로만 유지한다. Feature는 총 63건(REQUIRED 44, F-23 폐기·F-62 복수 팀 관리·F-63 웹 표면 포함), OD는 총 23건(RESOLVED 2 / PARTIALLY_RESOLVED 18 / OPEN 2 / DEFERRED 1)이다([01](01_PRODUCT_SPEC.md) 정본, OD-13은 Q8/Q10으로 OPEN에서 이동). 2026-12-20 Owner Decision(B1의 OD-02/03/07/09/10과 Q1~Q10) 반영은 B1 산출물([phase2b/domain-model/decision-register.md](phase2b/domain-model/decision-register.md))을 따른다. 기준선은 main `c0690ab`(PR #75 병합)이며, 2026-12-20 저녁 Q11(팀 투표)·Q12(매칭 시작 예치)·Q13(자동 약속 성립)이 Q5와 기존 투표·예치·약속 성립 규칙 중 충돌하는 부분을 supersede한다([phase2b/matching-policy-delta/](phase2b/matching-policy-delta/README.md)). 공동 TX/RTD Delta가 이전 충돌 설계를 대체한다. 공식 Gate 조건은 유지한다. 2026-12-21 Owner Decision R1 Q1-A/Q2-A/Q3-A/Q4-A/Q5-B/Q6-B를 반영했다(2026-12-20 Q1~Q13과 구분, 기록은 [r1-contract-handoff.md](r1-contract-handoff.md) §3·§8).

## 0. P0-C 통합 아키텍처 정본 (2026-12-25)

> 기준선 main `04eae9a` (PR #114·#115·#116 병합). 승인 50개와
> P0-B 설계를 이 문서에 통합한다. 세부 계약의 단일 정본 경로는
> [product-policy-delta/p0-b/](product-policy-delta/p0-b/00-design-overview.md)
> 문서군이며, 이 절은 요지와 참조만 둔다. 아래 §1~§9의 자동
> 라운드·크레딧·ASSIGN 서술은 승인 이력·재사용 패턴 근거로
> 보존하되 활성 목표 계약이 아니다. 설계 동결·Gate GO 선언이
> 아니며 P0-D 독립 검증을 거친다.

- **구조**: 모듈러 모놀리스. PostgreSQL RPC(SECURITY DEFINER)가
  도메인 쓰기·인가 판정의 정본, Edge Functions는 사진 발급·결제
  webhook·공급자 어댑터 경계, worker는 만료·정산·대사, Realtime은
  invalidation 전용이다. 논리 도메인 분리는 배포 단위 분리가 아니다.
  상세는 [p0-b/00](product-policy-delta/p0-b/00-design-overview.md) §2.
- **도메인 경계**: Identity/Profile/Verification, Team/Plan,
  Discovery/Application/Consent, Reservation/Meeting,
  Payment/Commitment/Refund/Settlement, Question/Answer/Chat,
  Attendance/Interest/After, Group/Reunion/Friendship,
  Safety/Moderation/Notification. 데이터 소유권·ERD·Entity
  생명주기·제약은 [p0-b/01](product-policy-delta/p0-b/01-domain-model.md).
- **상태머신·TX**: 신청·동의·예약·결제·Meeting 상태 축을 분리한다.
  전원 동의 완료 시 임시 예약을 원자 획득하고 전원 결제 시 확정
  예약으로 승격한다. canonical lock order, 격리 수준, interleaving은
  [p0-b/03](product-policy-delta/p0-b/03-reservation-concurrency.md).
- **결제**: 현금 방지금은 신규 도메인이다. provider-neutral PG
  포트 + local fake, outbox/inbox/reconciliation, 보상 트랜잭션으로
  복구한다. 피해팀 지급·몰수 귀속은 법률·PG 검토 전 fail-closed로
  보류한다. [p0-b/04](product-policy-delta/p0-b/04-payment-settlement.md).
- **인가**: RLS deny-by-default + SECURITY DEFINER RPC 인가,
  IDOR 존재 비공개, 사진 발급 시 하드 필터 재평가와 Edge 재인가,
  질문·호감 당사자 전용, 채팅 서버 시간 강제, 차단 cascade fence.
  [p0-b/08](product-policy-delta/p0-b/08-api-security-client-contracts.md).
- **Foundation**: migration `.001`~`.046`이 병합됐고(2027-01-01
  main `96afe96`) 적용된 migration은 수정하지 않으며 forward
  migration으로만 확장한다. Sprint 1~3 도메인(`.017`~`.031`),
  재만남 결제·폐쇄(`.032`~`.037`), Sprint 4 운영자 인가·감사
  (`.038`), 금융 운영(`.039`~`.040`), 신고 심사·계정 제한
  (`.041`~`.043`), Worker heartbeat·backlog·조회(`.044`~`.046`)가
  포함된다. 운영자 표면은 서버 전용 전송 계약까지이며 콘솔 UI와
  실제 권한 활성화는 미완료다. 계약 정본은
  [../../infrastructure/foundation/README.md](../../infrastructure/foundation/README.md)다. 재사용 매트릭스 30행
  (RETAIN_AS_IS 6 / RETAIN_WITH_ADAPTER 11 / MODIFY 7 /
  SUPERSEDE 4 / DEFER 2)은
  [p0-b/09](product-policy-delta/p0-b/09-foundation-reuse-migration.md).

### 0.1 핵심 아키텍처 결정 AD-01~12 (요지)

| ID | 결정 |
|---|---|
| AD-01 | 모듈러 모놀리스 유지. 마이크로서비스·브로커·랭킹 서버 없음 |
| AD-02 | Plan 신규 Entity. `team_condition_state` 단일 행 대체 |
| AD-03 | 동의 완료 시 임시 예약 획득, 전원 결제 시 확정 승격 |
| AD-04 | 현금 결제 신규 도메인. Credit/Hold 잔액 의미 재사용 금지 |
| AD-05 | provider-neutral PG 포트 + fake. 피해팀 지급 fail-closed |
| AD-06 | 규칙 기반 hard filter + 결정적 랭킹. ML 없음 |
| AD-07 | 질문·답변·호감 당사자 전용 인가를 DB 술어로 강제 |
| AD-08 | 일상 공유는 `answer_kind` 답변 형태로만 편입 |
| AD-09 | AI 사진 표시 허용, 인증 사진과 분리. 실제 사진 ≥1 확정 |
| AD-10 | 성별 hard filter, Plan 단위·양측 충족, PASS 성별만 |
| AD-11 | READ COMMITTED + lock order + UNIQUE/EXCLUDE 삼중 방어 |
| AD-12 | `.001`~`.016` 무수정, forward migration만 |

대안 비교 전문은 [p0-b/00](product-policy-delta/p0-b/00-design-overview.md) §3.

### 0.2 계약 카탈로그와 불변식 (참조 정본)

- 신규 계약 PP-C-01~34의 본문 정본은
  [p0-b/08](product-policy-delta/p0-b/08-api-security-client-contracts.md)
  §1~§2·§6이다. 각 계약은 principal, 입출력, 인가 술어,
  idempotency, TX 경계, lock order, precondition, 오류 taxonomy,
  retry, side effect, 알림·audit를 포함한다.
- 기존 C-01~C-71과의 대응(RETAIN 37 / MODIFY 20 / SUPERSEDE 12 /
  DEFER 2)은
  [product-policy-delta/06-contract-supersession.md](product-policy-delta/06-contract-supersession.md)가
  정본이다. §4의 C 행은 이력으로 보존한다.
- 핵심 불변식 INV-PP-01~18과 테스트 T-PP-01~52 연결은
  [p0-b/10](product-policy-delta/p0-b/10-verification-matrix.md)이
  정본이다. T-PP와 실제 스위트의 대응·실행 상태는 같은 문서
  §0(2027-01-01 갱신)을 따르며, 공급자·staging·실기기 검증은
  여전히 NOT_RUN이다. 정책→계약→불변식→테스트→단계
  추적은 같은 문서 §2를 따른다.

### 0.3 OD-M01~M18 매칭 풀·일정 조율 아키텍처 (2027-01-02 동결)

- **구조 유지**: 모듈러 모놀리스, PostgreSQL RPC(SECURITY
  DEFINER) 도메인 쓰기 정본, Edge 사진 재인가, Worker 만료·
  충원·조율 만료, Realtime invalidation 전용. 신규 브로커·
  랭킹 서버·관리자 백엔드를 만들지 않는다.
- **신규 도메인**: MatchingPool(entry·selection)과
  ScheduleNegotiation(proposal version·consent). 매칭 TX가
  기존 Application(`origin='matching_pool'`)과 조율을 원자
  생성하고, 전원 동의 TX가 기존 임시 예약 hook을 호출한다.
  결제·Meeting 이후 경로는 기존 계약을 재사용한다.
- **동시성**: 풀 행 잠금으로 선택 판정을 직렬화하고 기존
  canonical lock order를 확장한다. UNIQUE/EXCLUDE가 최종
  방어선이다. 오류 taxonomy·receipt 멱등성·존재 비공개는
  기존 계약을 재사용하며 신규 오류 코드를 만들지 않는다.
- **migration**: main `.048`, #163 `.049`·`.050`, Codex A
  `.051`(풀), Codex C `.052`(조율), 통합 `.053` 예약. 병합
  순서는 07 계약 §8을 따른다.
- 세부 계약 정본은
  [product-policy-delta/07](product-policy-delta/07-od-m01-m18-matching-negotiation-contract.md)이다.

## 1. 목표 구조 (확정 결정 반영, 구정책 서술 포함)

| 컴포넌트 | 역할 | 근거 |
|---|---|---|
| SwiftUI 앱 | 유일한 정식 모바일 클라이언트. 유지 결정 모바일 기능 전부 구현·검증 후 Expo 모바일 제거. F-62 복수 팀 관리(목록·전환·추가 형성·탈퇴·해체 표시, REQUIRED)는 C-51/C-52/C-65가 담당. 활성 Team 자동 만료는 없다(Q3) | D-07, D-03 |
| Web App | F-63 웹 표면(REQUIRED): 사용자 유입·서비스 소개·가입·설치 전 체험·접근성 표면. 단순 콜백·법적 페이지만 남기지 않는다. 담당 계약 C-33/C-61/C-62, 웹 트랙은 Phase 7 | D-09 |
| Supabase Auth | 인증·세션. 전화 가입은 6자리 SMS OTP, 매칭 참여는 PASS 게이트 | D-04, D-05 |
| PostgreSQL/RPC/RLS | 비즈니스 규칙·트랜잭션·권한의 정본. **Baseline B 채택 확정(OD-23)** 신규 Clean Baseline + 신규 Supabase 환경(프로비저닝은 별도 승인 후) | D-06, OD-23, [02 §12](02_CODEBASE_AUDIT.md) |
| Edge Functions | 외부 공급자 및 서버 전용 작업(PASS, 사진, APNs 발송, 정리 워커) | 기존 경계 유지, 결제 Edge는 제외(D-08) |
| FastAPI | AI 기능 자체는 확정(F-17 AI 사진·F-51 AI 활동 추천, C-09/C-19 REQUIRED). 미결정은 공급자와 **구현 위치**(Edge/FastAPI/외부 API 중 택1)이며 OD-11에서 결정한다. FastAPI 채택 시에만 유지, 현 범위 확장 금지 | OD-11 |
| APNs | iOS 푸시 직접 전송. Expo Push 릴레이 임시안은 없다 | D-12 |
| Expo 모바일 | 전환 완료까지 동결된 참조 구현(계약·규칙·테스트 참조) | D-07 |

인증은 Supabase JWT Bearer + 서버 권한 검증이며 App Attest는 제외한다(D-11). 기존 Bundle ID 승계 의무가 없고 정식 Bundle ID는 프로비저닝 단계에서 확정한다(D-10). 웹 구현 기술은 현 단계에서 확정하지 않으며, 기존 Expo Web 재사용과 독립 웹앱 전환의 비교 작업(2B-07, 결정 게이트 Phase 2B)이 계획에 포함돼 있다. 2B-07 비교 기준: ① 계약 공유 방식(계약 패키지에서 웹 타입 생성·대조가 가능한가, §4.2), ② PASS 웹 흐름 재사용(PortOne CDN 로더·콜백을 그대로 쓰는가), ③ association 파일·법적 URL(약관/개인정보/지원)의 안정적 서빙, ④ 빌드·배포 독립성(Expo 모바일 제거 Phase 8과 웹 배포가 서로를 깨지 않는가), ⑤ 초대 랜딩→가입→앱 핸드오프(C-08/C-62) 연속성.

**Baseline 전략 게이트(OD-23)와 Strategy A fallback.** Baseline B(객체 선별 후 신규 환경에 Clean Baseline 구축) 채택은 OD-23으로 확정됐고, 실제 프로비저닝 착수는 별도 Owner 승인 후에만 가능하다(2C-01). Strategy A는 채택되지 않은 대안의 역사 기록이며, 그 내용은 다음과 같았다: 기존 Supabase 환경을 유지한 채 전진 마이그레이션으로 EXCLUDE 대상 객체를 제거·비활성화하고, 계약(C-01~C-71)과 도메인 규칙은 동일하게 적용하되, (a) 데이터 보존·행 수 대조·운영 사용 확인이 다시 필요해지고([04](04_REMOVAL_MANIFEST.md)의 baseline-EXCLUDE 항목 검증 열이 전진 마이그레이션 기준으로 복귀), (b) 구 액션 호환·업그레이드 테스트가 필요하며, (c) 신규 환경 프로비저닝은 하지 않는다. 어느 전략이든 계약 표면과 PASS 게이트·투표 규칙은 바뀌지 않는다.

백엔드 전면 재작성은 제안하지 않는다. 바꾸는 것은 (B 채택 시) Clean Baseline으로의 객체 선별·계약 재범위화([02 §12](02_CODEBASE_AUDIT.md)), 네이티브 인증 경계, APNs 전송 경로, Swift 서비스 계층, 웹 표면 역할이다. 재사용 규모 수치(테이블 REUSE 59+ADAPT 49 등)는 [02 §12](02_CODEBASE_AUDIT.md)의 잠정(provisional) 분류이며, app_private 함수 565개가 미분류라 재사용률은 Phase 2A 의존성 폐쇄 추출 후에만 확정된다(§9). 보안 자세(RLS deny-by-default, definer `search_path` 고정, mock 이중 게이트, 원장 dedupe)는 보존 자산이다.

**도메인 분리 원칙.** Team Formation(초대→선택→2인 팀→팀 프로필→팀 조건)과 Team Matching(후보 제시→개별 투표·팀 찬성(Q11)→최종 배정→4인 그룹·약속 자동 성립(Q13))은 순차·독립 도메인이다(D-01/D-02). 매칭 시작 시점 라운드별 예치와 배정 전 반환은 Q12를 따른다. 가입 확정은 팀 형성을 암시하지 않고, 팀 조건 제출은 라운드 진입이 아니며, 초대 수락은 팀 확정이 아니다. 계약 네임스페이스도 Formation(C-07~C-08, C-13~C-17, C-51, C-52, C-65)과 Matching(C-19~C-21, C-27, C-53~C-57)으로 분리한다. 연락처 회원 조회(C-06)는 폐기됐다(OD-07 결정). 2인 Team, 4인 Group, 개인 쌍 Friendship의 생명주기는 서로 독립이며 그룹 종료가 팀 해체나 Friendship 종료를 유발하지 않고, Team 해체만으로 성립한 Group·약속·예치금이 자동 무효화되지 않으며(Q3), Group 종료가 Team/Friendship 자동 삭제를 의미하지 않는다(Q10). 한 사용자는 여러 팀에서 동시에 매칭할 수 있으나 동일 사용자 약속 시간 중복은 방지하고 동일 사용자 포함 두 팀 간 매칭은 금지하며 사용자/팀 제한을 구분한다(Q1). 초대 링크 가입·열람만으로 자동 수락하지 않고 명시적 수락이 필요하며 기존 친구와도 새 팀을 구성할 수 있다(Q2). D-01의 "팀 단위 조건만" 경계: 하드 자격(PASS·차단·연령)과 팀 조건(일정·활동·지역)만 매칭 입력이며, 개인 조건(예산·성별 선호·관계 목적 등)은 연기다. 목적(purpose)·점수 입력(관심사 등)의 허용 여부는 OD-01에서 Phase 2B 계약 동결 전에 확정하되, 정확한 GPS 좌표는 매칭 입력·점수화에 쓰지 않고 지역 단위 정보만 사용한다(Q9).

## 2. 시스템 컴포넌트와 책임 경계

```text
SwiftUI 앱 (유일한 정식 모바일 클라이언트)          Web App (유입·소개·가입·체험·접근성)
 ├─ Supabase Auth (Google/Apple, 전화 OTP 6자리)      ├─ 같은 Supabase Auth·API 계약 공유
 ├─ RPC: 도메인별 타입 계약 (team_id 스코프)          ├─ 초대 랜딩·체험·앱 핸드오프 (C-61/C-62)
 ├─ Realtime: invalidation 전용 구독                  └─ 약관/개인정보/지원, association 파일
 └─ Edge Functions: PASS/사진/APNs (Bearer 인증)
PostgreSQL (Baseline B 채택 시 신규 Clean Baseline / 미채택 시 Strategy A 전진 마이그레이션): app_private + RLS + 트리거 불변조건 + pg_cron
Edge 워커: APNs 발송(C-60), 정리/교통 (Vault secret + heartbeat)
FastAPI: AI 기능은 확정, 구현 위치가 FastAPI로 결정될 때만 (OD-11)
외부 공급자: PortOne(PASS 전용), Apple, Google, SMS, APNs. Kakao Map/교통은 존폐 처분 미결정(C-69, OD-06/OD-12에서 Phase 2B 전 확정)
Expo 모바일: 동결 참조 구현. 기존 Supabase 환경: 동결 참조, 폐기는 별도 승인
```

책임 경계 원칙:
- **비즈니스 규칙의 정본은 DB다.** 상태 전이, 팀 상한 4(D-03), PASS 게이트(D-04), 투표·팀 찬성·배정, 예치 승인/실행·반환, 연령 게이트는 RPC/트리거가 강제하고 클라이언트는 표시와 입력만 담당한다.
- **클라이언트는 테이블을 직접 조회하지 않는다.** RPC + invalidation 전용 realtime + 컬럼 grant 패턴을 따른다.
- **서버 전용 작업과 공급자 비밀은 Edge에만 둔다.** PortOne은 PASS 공급자로만 남는다. 결제 채널 키·웹훅 secret(`PORTONE_PAYMENT_CHANNEL_KEY`/`PORTONE_PAYMENT_CHANNEL_MODE`/`PORTONE_WEBHOOK_SECRET`)은 baseline에 포함하지 않되, PASS와 공유하는 `PORTONE_API_SECRET`·`PORTONE_STORE_ID`는 PASS용으로 유지한다 — 이 둘을 "결제 env"로 지우면 PASS가 503이 된다(D-08, [04](04_REMOVAL_MANIFEST.md) RM-30 열거식 분리).
- **웹과 모바일은 같은 인증·API 계약을 소비한다.** 매칭 참여 PASS 게이트는 웹에서도 동일하게 서버가 강제한다. 웹에서 투표(찬성·반대·철회·예치 승인 포함)까지 허용할지는 D-09 범위를 넘는 제품 결정이므로 **OD-19 하위 항목**으로 분리해 Phase 2B에서 결정한다. 결정 전 기본값은 "웹은 가입·체험·초대까지, 매칭 본기능(후보·투표·팀 찬성·배정)은 앱"이며, 계약을 미리 열어 두지 않는다(보안 표면 확대 방지).
- **권한 등급과 자격 상태**: `anon`(비인증) → `authenticated`(인증됐으나 가입 확정 C-12 전) → `user`(가입 확정). 가입·PASS·얼굴 확인·매칭 자격 상태는 분리하며(2026-12-20 OD-03 결정), `user+eligible`은 가입 확정+PASS 완료+얼굴 확인 완료+계정 제한 없음으로 매칭 참여 자격을 갖춘 상태를 뜻하는 표기다. 등급과 별개로 계정 상태(`accountState`: 정상/제한/미성년/삭제 유예)가 있으며 C-50 capability가 함께 반환한다. 제한·미성년·삭제대기 계정에는 상태 안내와 일반 기능 거부, 안전한 계정 탈퇴 요청 경로를 제공하며 탈퇴 요청과 물리적 삭제를 구분한다(R1 Q6-B, 2026-12-21). 가입 완료 조건은 필수 동의·닉네임·지역·소개·관심사 ≥3·일반 프로필 사진 ≥1장이며(R1 Q1-A), 후보 사진 공개 설정 OFF에서는 매칭을 시작할 수 없다(R1 Q3-A). 게이트 판정의 단일 출처는 C-50이며, 거부 시 부족 항목을 구분하는 구조화 오류를 반환한다. 팀 양쪽 구성원 모두 PASS와 얼굴 확인을 완료해야 팀이 라운드에 진입한다(D-04, OD-03 결정).
- **PASS 전 허용 범위(PASS-before-Formation)는 확정됐다.** PASS 이전 가입·프로필 작성·초대·수락·팀 생성·조건 작성/승인이 허용되며(2026-12-20 OD-03 결정), Formation 계약 Auth는 가입 확정 `user`다. 이 PASS 이전 권한 정책은 현행 설계 기준으로 적용하되 추후 재논의할 수 있다. 얼굴 확인 수행 시점과 PASS와의 순서, 유효 기간은 OD-03 잔여 미결정이다.

## 3. Swift 모듈 및 서비스 계층

현 `OnboardingService` 단일 프로토콜(23메서드, 동기 4개, 전체 모델 전달, 오류 6-case, 세션 없음)은 폐기하고 도메인별 서비스로 나눈다(TD-004). 화면(UI)은 유지·재사용하되 서비스 경계만 교체한다.

| 계층 | 구성 | 규칙 |
|---|---|---|
| App | `ReelApp`, 라우터(딥링크 전 phase 처리), 세션 복원 | phase 전이는 세션 상태의 파생값. 딥링크는 큐에 보관 후 적절한 phase에서 소비(TD-007) |
| Feature UI | 온보딩/팀/홈/채팅/프로필 등 화면 | 뷰는 서비스 프로토콜만 호출, 모델 전체를 서비스에 넘기지 않음 |
| Domain services | `AuthService`, `IdentityService`, `ProfileService`, `InviteService`, `TeamService`, `MatchingService`, `ChatService`, `CommitmentService`(약속/예치/체크인), `PushService`, `SafetyService` | 전부 `async throws`, DTO 입출력, 취소 전파 |
| Contract layer | RPC 액션별 Codable 요청/응답 + 검증 | Expo zod에 종속된 계약을 클라이언트 독립 계약으로 분리한다(§4.2, Phase 2). 액션 문자열은 계약 층 안에만 존재 |
| Transport | Supabase Swift 클라이언트 또는 REST 직접 호출, Edge/FastAPI HTTP | 토큰 주입, 재시도/백오프, 멱등 키, 타임아웃 일원화 |
| Session/cache | Keychain 세션, 계정 격리 캐시 | 쿼리 키 `[uid, scope, …]`, 계정 전환/차단/개인정보 리비전 시 전체 삭제(TD-014) |
| Demo | `Demo*Service` 구현체 일체 | `#if DEBUG \|\| REEL_DEMO` 격리 유지, Release 배제 CI 검사 유지. Demo bundle id 분리는 프로비저닝 시 정식 ID(D-10)와 함께 확정한다(현 단계 확정 아님) |

오류 체계(제안): `AppError`를 인증 만료/권한/검증/충돌(상태 전이 불가)/rate-limit/네트워크/취소/서버로 분류하고, 화면 문구는 분류별로 분리한다. `CancellationError`는 오류로 표시하지 않는다(TD-010). 서버 오류 코드(RPC가 반환하는 구조화 코드)를 계약 층에서 이 체계로 매핑한다.

세션: Supabase Auth, refresh token은 Keychain, 앱 재시작 시 복원, 가입 진행 상태는 서버 상태(가입 의도 바인딩)에서 재개한다. D-10으로 Bundle ID·세션 승계 의무가 없어 신규 환경 재로그인을 전제한다. 홈 상태는 전역 행동(PASS 미완료 등)과 팀별 상태 배열(최대 4팀)로 분리한다(C-43/C-51).

## 4. API Contract Matrix (C-01~C-71, 구계약 이력)

> P0-C 표기: 신규 계약 정본은 PP-C-01~34
> ([p0-b/08](product-policy-delta/p0-b/08-api-security-client-contracts.md))이고
> 기존 C-* 처분은
> [06-contract-supersession.md](product-policy-delta/06-contract-supersession.md)를
> 따른다. 아래 C 행을 활성 계약으로 읽지 않는다.

C-01~C-23은 현 `OnboardingService` 23메서드에 대응하고, C-24~C-49는 감사에서 신설한 계약, C-50~C-65는 Phase 1.5에서 D-결정으로 신설이 필요해진 계약, C-66~C-71은 리뷰(B M-8)에서 누락이 확인돼 신설한 계약이다. 전수 영향 검토 결과: **변경 35 / 무변경 6 / 폐기·보류 8(C-06 폐기, C-18 흡수, C-35 조건부, C-45~C-49) / 신규 22(C-50~C-71) = 총 71, 유지 계약 63(조건부 C-35/C-69 포함)**. (C-35는 OD-11에서 FastAPI가 채택될 때만 baseline에 포함되므로 무변경에서 폐기·보류로 재분류했다. 2026-12-20 B1 재분류: C-06 변경→폐기·보류(OD-07 결정), C-05/C-29/C-31/C-37/C-42 무변경→변경(OD-03/07/10 결정).) 각 계약에 기존 구현, 목표 계약, 인증, 변경 이유(D-ID), 의존성, 검증 방법을 명시했다. Auth 표기: `anon`=비인증, `authenticated`=인증됐으나 가입 확정(C-12) 전, `user`=가입 확정(PASS·얼굴 미완료 포함), `user+eligible`=가입 확정+PASS 완료+얼굴 확인 완료+계정 제한 없음(매칭 자격), `aal2`=운영자 MFA, `worker`=워커 secret, `internal`=서버 내부 이벤트(클라이언트 호출 불가). 모든 팀·매칭 계약은 `team_id`를 명시 인자로 받고, 최대 4팀 상한은 실제 생성된 활성 팀만 산입하며(초대·수락·선택 대기 제외) 팀 확정(C-14) 한 지점의 양쪽 원자 검사로만 강제한다(발송·수락 검사는 점유 없는 사전 안내 검사, OD-02 결정). PASS 이전 Formation 허용은 확정됐고(OD-03 결정) Formation 계약 Auth는 `user`다.

| Contract ID | Domain | Swift Method (목표) | Existing Endpoint/RPC | Target Contract | Auth | Gap/신설 사유 | Action/Phase |
|---|---|---|---|---|---|---|---|
| C-01 | 인증 | `AuthService.signIn(provider)` | Supabase `signInWithIdToken` google/apple (Expo `oauth-native.ts:53,77`) | Google/Apple + 전화 가입이 동일 계정 등급 모델로 수렴. 응답에 가입 여부만이 아니라 **capability 상태(C-50)** 포함. 로그인 직후 등급은 가입 확정 전이면 `authenticated`, 확정 후면 `user`이며 PASS·얼굴·자격 상태는 capability로 분리해 반환한다. 웹 OAuth(PKCE)와 Swift 네이티브가 같은 세션/가입 의도 계약 공유. Kakao·이메일 OTP는 베이스라인에 없음 | anon→authenticated/user | [변경] D-04, D-09, D-11 | 의존: C-02, C-24, C-50, C-63. 검증: 실공급자 로그인, 웹↔앱 동일 계정, 미인증 등급으로 매칭 API 거부 확인 |
| C-02 | 전화 OTP | `IdentityService.sendPhoneCode(phone)` | 없음 (이메일 OTP만) | **6자리 Supabase Auth SMS OTP로 확정** (4자리 UI·커스텀 OTP안 폐기). 발송 rate-limit/재전송 간격/번호 형식(E.164) 서버·공급자 정책 명시. 웹 가입도 동일 경로 | anon | [변경] D-05, D-04, D-09 | 의존: Supabase SMS 공급자, C-03. 검증: 실번호 발송, 재전송 간격·일일 상한, 웹/Swift 동일 동작 |
| C-03 | 전화 OTP | `IdentityService.checkPhoneCode(code)` | 없음 | 확인 성공=**인증 완료(`authenticated` 등급)**일 뿐 가입 확정도 PASS도 아님을 응답 타입으로 구분한다. 응답은 고정값이 아니라 **C-50 capability를 그대로 반환**한다 — 기존 PASS·얼굴 확인 완료 계정이 전화 OTP로 재로그인하면 `matchingEligible: true`일 수 있다(`matchingEligible`은 PASS와 얼굴 확인을 모두 포함한다, OD-03 결정). 자기신고 생일로 19세 보증하는 문서안 폐기 — 연령은 PASS(C-04)가 보증 | anon→authenticated | [변경] D-05, D-04 | 의존: C-02, C-50. 검증: 오답 시도 제한, 만료, 자격 부족 계정의 매칭 계약 호출 시 부족 항목 구분 오류, 기존 PASS 계정 재로그인 시 capability 일치 |
| C-04 | 본인인증 | `IdentityService.verifyIdentity()` | Edge `pilot-verification` + RPC `pilot_identity`, mock `mock_identity` | 등급 상승 계약으로 재정의: 서버 발급 시도→PortOne 검증→**계정에 PASS 상태 바인딩**+신원 다이제스트 중복 검사+미성년 서버 기록. 클라이언트 age/gender/phone 값 신뢰 금지(TD-005 유지). 나이·성별은 서버 데이터 모델에 포함하되 클라이언트 입력과 PASS 검증 정보를 구분하고, 실제 인증 정보 처리는 R8 PASS 연동이다(R1 Q5-B, 2026-12-21). 저장 형태·값 집합·수정 가능 여부는 미결정이다. 공개 범위는 PASS 전 비공개, PASS 후 검증된 나이·성별만 R2 Q3-B+ 허용 관계에 공개하고 자기신고 정보는 비공개로 확정됐다(R2 Q7-B, 2026-12-21). 완료 시 capability 재조회 유도. **PASS에 기록된 전화번호와 계정 전화번호가 다를 때의 허용 여부**와 그 경우 C-64 재바인딩 요구 여부는 미결정이며 OD-03/OD-05에서 Phase 3 전에 결정한다(결정 전에는 불일치를 조용히 바인딩하지 않고 불일치 상태를 반환). PASS 수행 시점과 얼굴 확인과의 순서는 OD-03 잔여 미결정이다. 매칭 참여 전 양쪽 팀원 PASS·얼굴 완료 필수와 상태 분리는 2026-12-20 OD-03 결정으로 확정됐다 | user | [변경] D-04 | 의존: Edge `pilot-verification`, C-50, C-64, C-70. 검증: 위조 값 거부, 동일 신원 중복 계정 차단, 미성년 재가입 차단, 실공급자 검증 |
| C-05 | 얼굴 검증 | `IdentityService.checkFace(photo)` | `pilot_face_review` 운영자 검토, mock `mock_face` | 운영자 검토 상태 조회가 기본, 자동 판정은 별도 결정 시 신설. **얼굴 확인 완료는 매칭 참여 게이트의 한 축이다(2026-12-20 OD-03 결정)** — 양쪽 팀원 모두 PASS와 얼굴 확인을 완료해야 라운드에 진입하며, C-50 `matchingEligible` 정의에 포함한다. 수행 시점·PASS와의 순서·유효 기간, 사진 변경 재인증(F-16)과의 관계는 OD-03 잔여 미결정이다 | user / aal2(검토자) | [변경] OD-03 결정 | 의존: C-37, C-36, C-50, C-70. 검증: 검토 상태 전이, aal2 없는 검토 접근 거부, 얼굴 미완료 팀의 라운드 진입 거부 |
| C-06 | 연락처 회원 조회 | — (폐기) | 없음 (지인 차단은 `contact_privacy`) | **폐기(2026-12-20 OD-07 결정).** 연락처 기반 회원 검색은 목표 계약에 존재하지 않는다. 전화번호 직접 입력 초대(C-07)와 지인 차단(C-39)은 유지되며, 잔재 제거는 [04](04_REMOVAL_MANIFEST.md) RM-39를 따른다. 행은 ID 참조 무결성을 위해 보존한다 | — | [폐기·보류] OD-07 결정 | 의존: 없음. 검증: 베이스라인 계약 목록에 연락처 조회 액션 부재, 지인 차단 해시 객체 보호 분리 |
| C-07 | 초대 발송 | `InviteService.sendInvites(targets)` | `v15_team_onboarding` invite (링크 토큰 방식) | 다중 초대 ≤5 유지 + **초대가 속할 팀 컨텍스트** 명시(신규 팀 형성용인지 기존 팀인지 — 2인 팀 확정 후 추가 초대는 불가하므로 사실상 신규 팀 단위 배치). 배치 단위 `invite_batch_id` 발급(C-65). 회원 Push/비회원 SMS 분기, 3분 재전송 서버 강제 유지. 초대 유효 기간 7일, 개별 초대 단위 단일 사용 링크, 재발급 시 기존 링크 즉시 무효화, 동일 초대자→상대 활성 초대 중복 금지, 자기 초대·이미 동일 팀인 상대 초대 거부(R2 Q1-A/Q2-B, 2026-12-21). 웹 초대 발송도 동일 계약. 상한 검사는 **사전 안내 검사**다: 상한 도달 시 경고만 표시하고 슬롯을 점유하지 않으며 확정 보장은 없다(원자 검사는 C-14 한 지점). 최소 등급 `user` — SMS 비용이 발생하므로 `authenticated`는 발송 불가 | user (최소) | [변경] D-03, D-09 | 동일 배치에서 여러 수락자를 순차 선택해 복수 팀을 생성할 수 있다(OD-02 결정). 의존: C-26, C-65, SMS 공급자. 검증: 채널 분기, 재전송 간격, 배치 조회/취소, 상한 도달 시 경고 표시(점유 없음) |
| C-08 | 초대 조회 | `InviteService.previewInvite(token)` async | anon `v15_team_invite_preview` (상태/만료만) | 웹 랜딩(미설치/미가입)에서 동작하는 anon 계약으로 확장: 초대자 표시는 닉네임만(R2 Q3-B+), 팀 형성 초대임을 명시(매칭 초대 아님), 만료/소진 상태. 초대 토큰 운반은 방식 A(URL fragment)로 확정한다(2026-12-22 Owner 확정): 토큰은 fragment로만 운반하고 path/query·알림 페이로드·서버 로그·referrer에 남기지 않으며, 클라이언트가 fragment를 추출해 보호된 요청 본문으로만 제출한다. 링크 열람·가입만으로 자동 수락하지 않으며 명시적 수락(C-15)이 별도 행위다(Q2). 체험(C-61)으로 이어지는 진입점 | anon | [변경] D-09, D-03 | 의존: C-25, C-33, C-61. 검증: anon 열거 제한, 만료 토큰 응답, 웹 랜딩 렌더 |
| C-09 | AI 사진 | `ProfileService.makeAIPhotos(photo)` | 없음 | 문서안 유지 (얼굴 불변, 동일성 폐기 보고, AI 표기, 원본 보존). AI 기능은 확정(F-17 REQUIRED)이며 공급자·구현 위치는 OD-11, AI 생성 사진의 후보 공개 정책은 Q8에서 확정하지 않아 OD-07 잔여다 | user | [무변경] 없음 (공급자·위치 OD-11) | 의존: C-37, OD-11. 검증: 동일성 폐기 케이스, 원본 분리 저장 |
| C-10 | 관심사 통계 | `ProfileService.interestPeople(ids)` async | 없음 | 문서안 유지 (실수치 또는 표시 제거, 가짜 수 금지) | user | [무변경] 없음 | 의존: C-11. 검증: 집계 정확성, 소수 표본 비식별 |
| C-11 | 프로필 저장 | `ProfileService.saveProfile(dto)` | `save_profile` + 위치 액션 (`app-contract.ts:48`) | Swift/Web 공유 DTO. 웹 가입 퍼널에서 부분 저장(단계별) 허용하되 공개 범위는 동일 규칙. 닉네임 1~24자·중복 허용, 소개 5~100자, 관심사 기존 iOS 178개 카탈로그 정본 입력·최소 3개를 서버가 강제한다(R1 Q4-A, 2026-12-21). 나이·성별을 서버 모델에 포함하고 클라이언트 입력과 검증 정보를 구분하며 기타 선택정보 구현은 연기한다(R1 Q5-B). 공개 범위 설정은 C-67 | authenticated/user | [변경] D-09 | 의존: C-12, C-37, C-38, C-67. 검증: 웹 저장→앱 조회 일치, 공개 범위 적용 |
| C-12 | 가입 확정 | `AuthService.completeRegistration(dto)` | 없음 (terms/mock_identity/mock_face/save_profile/set_location 분리 액션) | 원자적 확정 유지 + 반환값을 **계정 capability**로 교체(팀원 반환 폐기, §2 권한 등급). 확정≠PASS≠얼굴 확인≠매칭 자격≠팀 형성임을 타입으로 분리(OD-03 결정). 약관·정책 동의 버전 기록(C-66, 공개 범위 동의 독립 필수 항목 포함)이 확정의 전제다. 가입 완료 집합은 필수 동의 완료+닉네임·지역·소개+관심사 ≥3+일반 프로필 사진 ≥1장이며(R1 Q1-A/Q2-A, 2026-12-21), 나이·성별은 확정 조건이 아니다. 웹/Swift 동일 멱등 키 규칙 | authenticated→user | [변경] D-04, D-09, D-03 | 의존: C-01/C-02/C-03 중 택1(인증 경로) + C-50 + C-66. **C-04(PASS)는 가입 확정의 선행조건이 아니다.** 검증: 집합 중 하나라도 없으면 거부와 부족 항목 구분, 중간 실패 시 부분 가입 없음, 중복 확정 멱등, 확정 직후 등급=user(PASS 미완료 가능) |
| C-13 | 초대 수락 대기 | `InviteService.acceptances()` 스트림/폴링 | `v15_team_onboarding status` 5초 폴링 | 배치/팀 컨텍스트별 수락자 목록. 공개 필드는 닉네임·실제 프로필 사진·나이·성별이며 나이·성별은 PASS 후 검증된 값만 공개한다(R2 Q3-B+/Q7-B). 복수 배치가 동시 진행 가능하므로 스트림/폴링 응답은 `invite_batch_id`로 구분. 푸시+재연결 복원 유지 | user | [변경] D-03 | 의존: C-07, C-14, C-59. 검증: 동시 2배치 상태 분리, 재연결 복원 |
| C-14 | 팀원 선택 | `TeamService.chooseTeammate(id)` | 없음 | 수락자 중 1명 선택 시 **팀 확정 + `team_id` 발급 + 양쪽 상한(≤4) 원자 검사**. 실제 생성된 활성 팀만 상한에 산입하고 초대·수락·선택 대기는 제외한다. 동일 구성원의 활성 팀 중복은 금지하고 해체 후 재구성은 가능하다. 동일 배치에서 여러 수락자를 순차 선택해 복수 팀을 생성할 수 있다(2026-12-20 OD-02 결정). 미선택 통지는 첫 팀 형성 시 하지 않고 배치 마감·선택 대기 7일 만료·배치 취소 종료 시 1회 한다(R2 Q1-A, 2026-12-21). taken 경합 세부는 B2 집행이다. 상한 초과 시 `TEAM_LIMIT_REACHED` 구조화 오류. **슬롯 점유 검사는 이 확정 지점 한 곳의 원자 검사로 단일화**한다(발송 C-07·수락 C-15는 점유 없는 사전 안내 검사). 최소 등급 `user` | user (최소) | [변경] D-03 | 의존: C-13, C-51, C-52. 검증: 동시 선택 경합(§4.1 동시성), 다섯째 활성 팀 확정 거부, 상한-1에서 동시 확정 2건 중 1건만 성공, 동일 구성원 중복 활성 팀 거부·해체 후 재구성 허용, 동일 배치 순차 선택으로 복수 팀 생성 |
| C-15 | 초대 응답 | `InviteService.answerInvite(token, accept)` | `v15_team_onboarding` accept/decline | 명시적 수락 행위만으로 선택 대기가 되며 링크 가입·열람은 자동 수락이 아니다(Q2). 토큰 제출은 C-08의 fragment 추출 후 인증된 보호 요청 본문으로만 하며 URL path/query로 제출하지 않는다(운반 방식 A, 2026-12-22). 전화 초대도 링크 소지자가 수락할 수 있고 전화번호 인증 일치를 강제하지 않으며 수락 시 계정에 바인딩되고 별도 선택 대기 7일이 시작된다. 수락자는 팀 형성 전 철회할 수 있고 거절 후 재수락은 새 초대로만 가능하다(R2 Q1-A/Q2-B). 수락=선택 대기 유지 + 응답에 배치/초대자 컨텍스트. 웹에서 수락 후 앱 핸드오프(C-62) 가능. 수락 시점 상한 검사는 **사전 안내 검사**로, 선택 대기 상태는 슬롯을 점유하지 않는다(점유·확정 검사는 C-14 원자 검사 한 지점) | user | [변경] D-03, D-09 | 의존: C-08, C-16, C-62. 검증: 중복 수락 멱등, 만료 응답, 웹 수락→앱 이어받기 |
| C-16 | 선택 대기 | `InviteService.waitForChoice(token)` | 없음 | 대기 대상이 `invite_batch_id`로 특정됨. 복수 배치 대기 동시 가능, 각각 수락 시점부터 독립 선택 대기 7일. 첫 팀 형성 시 미선택 통지하지 않고 배치 마감·기한 만료·배치 취소 종료 시 1회 통지한다. 개별 초대 취소와 선택 대기 종료는 별도 처리다(R2 Q1-A/Q2-B). 공개 필드는 닉네임·실제 사진·나이·성별(Q7-B 적용)이다(R2 Q3-B+) | user | [변경] D-03 | 의존: C-15, C-59. 검증: 배치별 결과 분리, 타임아웃 통지 |
| C-17 | 팀 프로필 | `TeamService.saveTeamProfile(dto)` | 없음 | `team_id` 스코프 저장/조회. 양쪽 구성원 모두 편집 가능하고 revision 동시 편집 충돌 검사를 하며 이름 필수 최대 12자·소개 선택 최대 30자다(R2 Q4-A, 2026-12-21). 상대 팀에 보이는 범위는 후보 제시(C-54) 단계와 배정 후(C-56)로 차등한다. 팀 찬성·반대 상태의 상대 팀 공개 여부는 B9/B4 Delta에서 확정한다(Q11). 팀 프로필 노출과 실제 프로필 사진 공개(인증 원본 비공개, Q8)는 별개 인가이며, 팀 형성 관계 사진 공개는 R2 Q3-B+ 단계별 범위와 후보 사진 공개 설정을 분리한다. 최소 등급 `user` | user (최소) | [변경] D-03 | 의존: C-14, C-54. 검증: 타 팀 프로필 무단 조회 거부, 단계별 노출 범위 |
| C-18 | 팀원 일정 | `TeamService.teammateDays()` | 일반 availability만 존재 | **독립 계약 폐기.** "팀원이 고른 날"은 개인 조건 제출(F-29)의 잔재이며 D-01은 팀 단위 조건만 인정한다. 일정 협의는 팀 조건 초안(C-20)+팀원 승인(C-53)으로 흡수 | — | [폐기·보류] D-01 | 의존: C-20, C-53 (대체). 검증: 베이스라인에 개인 일정 제출 액션 부재 확인 |
| C-19 | AI 활동 추천 | `MatchingService.activityIdeas()` | 없음 | 추천 단위가 개인이 아닌 **팀**(`team_id`, 두 구성원 관심사). 산출물은 팀 조건(C-20)의 활동 후보로만 쓰이며 개인 조건으로 저장되지 않음. 폴백 기본 목록 유지. AI 기능은 확정(F-51 REQUIRED)이며 공급자·구현 위치만 OD-11 미결정 | user | [변경] D-01, D-03 | 의존: C-20, OD-11. 검증: 추천 실패 폴백, 타 팀 데이터 미사용 |
| C-20 | 팀 조건 draft / 라운드 진입 | `MatchingService.saveConditionsDraft(dto)`, `MatchingService.enterRound(teamID, version)` | `socialing` start_team/confirm/revise | **전면 재정의, 두 단계로 분리.** (1) `draft`: 양쪽 팀원 모두 일정·활동·지역만 작성·수정 가능(예산/성별 선호/관계 목적 등 개인 조건 필드 제거), 버전 관리(수정 시 새 버전+기존 승인 무효 C-53). PASS·얼굴 확인 없이 초안 저장·승인 가능. (2) `enterRound`: 동일 버전 양쪽 승인(C-53) 완료 후 **명시적 매칭 시작** 행위로, 양쪽 팀원의 PASS·얼굴 확인 완료, 후보 사진 공개 설정 ON(R1 Q3-A, 2026-12-21: OFF에서는 매칭 시작 불가)과 **두 팀원의 명시적 예치 승인**을 이 진입 시점에 검사하고, 승인 확인 후 라운드별 크레딧 예치를 원자적으로 실행해 라운드 진입 자격을 부여한다(Q12). 예치 승인과 실제 예치 실행은 구분하며, 한 명이라도 잔액이 부족하면 오류로 종료하지 않고 충족될 때까지 매칭 시작을 대기한다. 부분 예치는 금지한다(B2/B5 Delta 설계). 날짜·시간대·지역·활동은 팀 조건으로 다루고 날짜·시간대 선택지는 시스템이 추천한다(Q13, 알고리즘·최종 확정 방식 미결정). 일정은 날짜+1시간 단위 시간대 구간을 Asia/Seoul 기준으로 저장하고 지난 일정은 조회에서 제외하며 enterRound에서 유효성을 재검증한다. 활동 직접 입력 최대 5개·각 20자, 지역 코드 또는 anywhere, 정확한 GPS 저장 금지, 목적 필드 제외다(R2 Q4-A/Q6-B, 2026-12-21). 라운드에 적용된 조건 버전은 초안과 분리해 고정한다(2026-12-20 OD-09/OD-03 결정). draft 저장·승인 자체는 라운드 진입이 아니다. 작성·수정자는 해당 버전을 자동 승인하고 상대 명시 승인이 필요하며, 양쪽 승인 후 어느 팀원이든 명시적으로 시작할 수 있고 승인 완료는 자동 시작이 아니다. 라운드 중 수정은 초안으로 저장해 양쪽 승인 후 다음 라운드부터 적용한다(Q4) | draft: user / enterRound: user+eligible (양쪽) | [변경] D-01, D-02, D-03, D-04 | 의존: C-17, C-38, C-50, C-53. 검증: 개인 조건 필드 거부, PASS·얼굴 미완료 팀의 draft 저장·승인 성공·enterRound 거부(부족 항목 구분), 동일 버전 양쪽 승인 전 시작 거부, 예치 승인 미완료 시작 거부, 잔액 부족 시 대기 상태·부분 예치 부재, 라운드 적용 버전이 초안 수정으로 바뀌지 않음, 버전 충돌 처리 |
| C-21 | 대기 추정 | `MatchingService.expectedWait()` | rematch waitHours (재추천 대기) | 불투명 탐색 ETA 폐기 → **라운드 일정 계약**으로 교체: 다음 라운드 시작/후보 제시 마감/후보별 반대 기한/팀 투표 확정 시각 반환(Q11). 추정 불가 시 nil 숨김 원칙 유지. 라운드 일정 자체는 정보 조회라 `user`로 낮춘다(팀 스코프 진입·후보 상태는 C-27 `user+eligible`) | user | [변경] D-02 | 의존: C-54. 검증: 라운드 시각 정확성, 라운드 외 상태 응답 |
| C-22 | 팀원 프로필 | `TeamService.teammateProfile()` | 없음 (일반 프로필 조회는 존재) | `team_id` 스코프: 해당 팀 상대 구성원만 조회. 복수 팀 상대 프로필 혼선 방지, 공개 범위 동의(F-12) 유지. 공개 필드는 닉네임·실제 사진·나이·성별·소개·지역·관심사이며 나이·성별은 PASS 후 검증된 값만 공개한다(R2 Q3-B+/Q7-B). 후보 관계 사진 인가(C-54) 및 후보 사진 공개 설정과는 별개 경로다 | user | [변경] D-03 | 의존: C-14, C-51. 검증: 비소속 팀 상대 조회 거부 |
| C-23 | 계정 삭제 | `AuthService.deleteAccount()` async throws | `delete_request` (`app-contract.ts:43`) | async 삭제 유지. 제한·미성년·삭제대기 계정에도 상태 안내·일반 기능 거부와 함께 안전한 탈퇴 요청 경로를 제공하며 탈퇴 요청 접수와 물리적 삭제를 구분한다(R1 Q6-B, 2026-12-21). 계정 탈퇴 시 개인 식별 정보 삭제를 기본 원칙으로 하되 법적·회계적·안전상 필수 보존 데이터는 별도 정책으로 분리하고, 접근 차단과 물리적 삭제를 구분한다(Q10). 구체적 기간·필수 범위와 탈퇴 요청 취소·유예·물리적 삭제 시점은 미결정이며 출시 전 검토(OD-13/OD-14)한다. 소속 팀/진행 중 라운드/그룹 처리 규칙 명시(팀 해산 C-52 연동 — Team 해체만으로 성립 Group·약속·예치금 자동 무효화 금지 Q3), 삭제 유예 상태는 C-50 `accountState`에 표시, APNs 토큰 폐기(C-26), Apple revoke 유지 | user(제한·미성년·삭제대기 안내·탈퇴 요청 경로는 가입 확정 여부와 무관하게 접근 가능하도록 구현 계약에서 등급 정합화) | [변경] D-06, D-08 | 의존: C-52, C-58, C-26, C-71. 검증: 삭제 후 PII 잔존 0, 팀 상대 통지, 원장 보존 |
| C-24 | 세션 복원 | `AuthService.restoreSession()` | Expo SecureStore 세션 | Keychain 복원 유지 + **Expo 세션 승계 없음**(신규 bundle id·신규 환경, 재로그인 전제). 웹 세션과 앱 세션은 같은 계정·등급을 보되 토큰은 분리. 가입 의도 재개는 서버 상태 기준 | user | [변경] D-09, D-10 | 의존: C-01, C-50, C-62. 검증: 재시작 복원, 계정 전환 캐시 격리, 웹 가입→앱 로그인 등급 일치 |
| C-25 | 딥링크 라우팅 | 라우터 전 phase 처리 | app-links 9경로, 구버전 리다이렉트 8개 | 신규 bundle id 기준 유니버설 링크/association 파일 신설(승계 없음). 경로는 팀/라운드/그룹 ID를 운반하되 전화번호 금지, 토큰은 초대 링크의 URL fragment 운반(C-08)만 예외로 허용하고 path/query 운반은 금지한다(§4.1 ID 스코핑). 구버전 `dongnefriend://` 호환은 베이스라인에서 제외(유입 측정 후 별도 결정) | anon/user | [변경] D-09, D-10 | 의존: C-08, C-33, C-59. 검증: 전 phase 딥링크 소비, 미설치 시 웹 폴백, ID 없는 매칭 링크 거부 |
| C-26 | 푸시 등록 | `PushService.register(apnsToken)` | `reconcile_push_installation`, `push_installations` | **APNs 디바이스 토큰** 계약으로 교체(Expo 토큰 형식 폐기). 토큰은 신규 bundle id(topic) 기준, 환경(sandbox/production) 구분, revision fence·목적지 허용목록 유지. 생명주기 명시: 알림 권한 상태(요청/거부/provisional) 기록, 환경(sandbox/production)·topic(=bundle id) 바인딩, 해제 조건(로그아웃·계정 전환·계정 삭제 시 토큰 폐기). **anon 사전 조정은 proof 없이는 등록 불가**로 확정한다 — 서버 발급 proof(챌린지) 없는 anon 등록 경로는 계약에서 제거(TD-021 보안 구멍을 남기지 않음) | user | [변경] D-12, D-10 | 의존: C-59, C-60. 검증: 실기기 등록, 토큰 회전, 계정 전환·삭제 시 이전 계정 토큰 무효, proof 없는 anon 등록 거부, 탈취 시나리오 |
| C-27 | 매칭 탐색/배정 | `MatchingService.searchState/matchResult` | `socialing` 라운드 RPC군 | **불투명 탐색 계약 폐기, 라운드 계약군으로 분해**: 후보 제시(C-54)·구성원별 투표(C-55)·팀 찬성/최종 배정 결과(C-56)·철회/재탐색(C-57). C-27은 라운드 상태 조회(팀 스코프: 예치 승인 대기/잔액 부족 대기/대기/후보 제시/투표 중/반대 대기/팀 찬성 확정/배정/미배정/만료)로 축소한다. 팀 찬성 성립과 최종 배정은 구분한다(Q11). 실제 프로필 사진은 후보 검토 단계부터 서버 인가 후보에게 공개하되 본인인증·얼굴 확인 원본은 공개하지 않고 저장소·접근을 논리 분리한다(Q8). 사진 외 신원 정보와 AI 사진 공개 범위는 OD-07 잔여 미결정이다 | user+eligible | [변경] D-01, D-02, D-03, D-04, Q11/Q12 | 의존: C-20, C-53..C-57. 검증: 상태 전이 전수, 후보 관계에서만 사진 접근 허용·비후보 접근 거부, 차단 상대 후보 제외 |
| C-28 | 그룹 채팅/Moment | `ChatService` + Edge `group-moments` | `app_query('chat')`, `group_moments`, realtime invalidation | 계약 재사용 유지 + `group_id` 스코프 명시(복수 팀→복수 그룹 동시 존재). 그룹은 배정 확정(C-56)으로만 생성되며 배정 성공 시 Appointment가 함께 자동 성립하고(Q13), 만남 후 자동 만료 없이 유지·종료의 생명주기(C-58)와 Team/Friendship 독립을 전제로 한다(Q6). Group 종료 후 일반 사용자의 채팅·Moment 접근은 차단하고 보존 기간 후 삭제한다(Q10). 구체적 보존 기간은 OD-13/OD-14 잔여다 | user | [변경] D-03 | 의존: C-56, C-58. 검증: 동시 2그룹 메시지 분리, 비구성원 접근 거부 |
| C-29 | 약속 자동 성립·세부 조율 | `CommitmentService.appointment/recommend/confirmDetail` | commitments RPC군 (마이그레이션 137, 142) | **배정 성공 시 Group과 Appointment가 자동 성립하며 별도 4인 약속 동의 단계는 없다(Q13, 구 propose/consent 계약 폐기).** 날짜·시간대·지역·활동은 매칭 전 팀 조건(C-20)으로 다루고, 날짜·시간대 선택지와 정확한 시각·장소 선택지는 시스템이 추천한다. 추천 알고리즘과 최종 확정 방식은 미결정이며, 정확한 시각·장소가 합의되지 않았다는 이유만으로 약속을 파기하지 않는다. 약속 성립·참석 의무 구체화·참석 판정 가능·몰수 가능 상태를 구분해 반환한다. 배정 트랜잭션에서 참가자 일정 충돌 검사 및 예약을 수행한다 | user | [변경] Q13 (OD-10 결정) | 의존: C-20, C-28, C-56, C-58. 검증: 배정 시 자동 성립, 세부 미합의 시 약속 유지, 일정 충돌 시 배정 차단·예약 원자성 |
| C-30 | 크레딧 예치 승인·실행/반환 | `CommitmentService.approveEscrow/deposit/dispute` | `friend_commitment`, `v15_escrow`, 원장 `friend_points` | **크레딧 전용, 예치 시점은 매칭 시작(Q12)**: 두 팀원이 각각 명시적으로 예치 승인하고(승인≠실행, 조건 승인 C-53과 별개), 매칭 시작 시 라운드별 독립 예치를 2인 원자적으로 실행한다. 한 명이라도 잔액 부족이면 충족될 때까지 매칭 시작을 대기하고 부분 예치를 만들지 않는다. 배정 전 실패·취소 시 해당 라운드 예치금 전액 반환, 매칭 후 일정 기한까지 취소 시 반환·이후 몰수 원칙(기한 수치 미결정), 정상 참석 반환·노쇼 확정 몰수(Q7), 이의, dedupe 멱등 유지. 금액 수치는 OD-04, 부분 예치 방지·원자성·승계는 B5 Delta 설계다. 카드 보증금 분기·PortOne 확인 후 확정 로직 삭제 | user | [변경] D-08, Q12 | 의존: C-20, C-41, C-56. 검증: 승인 없는 차감 0, 중복 차감 0, 배정 전 전액 반환, 판정 규칙, 결제 경로 부재 확인 |
| C-31 | GPS 체크인 | `CommitmentService.checkIn(location)` | checkin RPC, `checkin_challenges` | 창/반경/정확도 서버 판정. 정확한 위치는 체크인 검증에만 사용하고 원본 GPS는 영구 보존하지 않으며 검증 결과와 원본을 분리한다(Q9). 검증된 참석 판정은 호감 표시 자격(C-42)의 입력이다. 세부 시각·장소 미합의 시 참석 판정 가능 여부(Q13), 부분 참석 판정, 정확도 기준, 일시 보존·이의 증빙 범위는 잔여 미결정이다 | user | [변경] OD-10 결정 | 의존: C-30, C-42. 검증: 창·반경·정확도 경계값, 만남 확인 전 호감 표시 거부 |
| C-32 | 네이티브 인증 경계 | 전 Edge/FastAPI 호출 | 웹 Origin 게이트 | **Bearer JWT + 서버 인가로 확정, App Attest 제외**(D-11). Origin 게이트는 웹 표면 전용으로 축소. `pilot-payments` 브라우저 액션은 계약 자체가 폐기되므로 전환 대상에서 제거. `pilot-verification` env 결합(`DONGNE_PILOT_WEB_ORIGIN` 미설정 시 전면 403) 해소 유지. FastAPI 호출 경계는 OD-11에서 FastAPI 채택 시에만 존재(C-35). attestation 부재에 따른 남용 방어는 rate-limit·서버 인가로 대체 명시 | user | [변경] D-11, D-08, D-09 | 의존: C-01, C-33. 검증: 무Origin Bearer 통과, 웹 위조 Origin 거부, env 미설정 경보 |
| C-33 | 웹 표면 | 웹앱 (유입·소개·가입·체험) | `/auth-callback`, `/payment-return`, 초대 랜딩 | **최소 표면에서 취득·소개·가입·체험 표면으로 확장**: 소개/랜딩, 웹 가입(전화 OTP/OAuth), 초대 랜딩, 체험(C-61), 앱 핸드오프(C-62), 약관/개인정보/지원, association 파일. `/payment-return` 삭제. 웹은 Swift와 **같은 API 계약**을 소비하며 매칭 참여는 PASS 게이트 동일 적용. 웹 투표 허용은 OD-19 하위 항목(Phase 2B 결정)이며 결정 전 기본값은 웹=가입·체험·초대, 매칭 본기능은 앱이다. 웹 트랙은 Phase 7로 통일한다(구 6-8 착수분 포함) | anon/authenticated/user | [변경] D-09, D-08 | 의존: C-01..C-03, C-08, C-25, C-61, C-62. Phase 7. 검증: 웹 가입→앱 로그인 연속성, 초대 랜딩, 법적 URL 유효, 결제 복귀 경로 부재 |
| C-34 | 신고/차단 | `SafetyService.report/block` | 신고/차단 RPC군 | 차단 시 신규 초대·수락·선택 거부, 진행 중 초대·선택 대기 종료, 차단 상대와 구성한 기존 2인 팀 자동 해체(C-52 연동), 상대 프로필·사진 접근 차단, 해제 시 자동 복원 금지, 차단 비노출 균일 응답, 후보 제외(C-54) 서버 강제(R2 Q5-B, 2026-12-21). 신고만으로 즉시 Formation 제재하지 않고 운영 심사 대상으로 처리한다. 기존 4인 Group·Appointment·예치금에 대한 차단 영향은 R5/R6 결정으로 연기하며 해체만으로 자동 무효화하지 않는다 | user | [변경] R2 Q5-B | 의존: C-52, C-54, C-28. 검증: 차단 상대 초대·선택·후보/노출 0, 기존 팀 자동 해체, 해제 후 비복원, 성립 Group·약속·예치 비무효화, 캐시 리셋 |
| C-35 | AI 해석 | FastAPI EP-04~EP-06 | 현 계약 유지 | **조건부 계약**: AI 기능(C-09/C-19)은 확정이나 구현 위치는 OD-11에서 Edge/FastAPI/외부 중 택1. FastAPI 채택 시에만 baseline에 포함되며 그 경우 Bearer 전환, App Attest 요구 없음. 미채택 시 계약 자체가 소멸한다. [04](04_REMOVAL_MANIFEST.md) RM-09/RM-26과 동일 판정 | user | [폐기·보류] OD-11 채택 시에만 포함 (무변경 아님) | 의존: C-32, OD-11. 검증: 채택 시 무Origin Bearer·배포 경로, 미채택 시 baseline 부재 확인 |
| C-36 | 운영 콘솔 | 웹 유지 권장 | `/pilot-operations`, `/moderation` 등 | 웹 잔류 유지 + **결제/마켓 운영면 제거**, PASS·얼굴 검토 큐(C-04/C-05), 매칭 라운드 운영(**운영자 라운드 개설/마감 강제**를 별도 액션으로 명시 — 자동 라운드와 구분), 계정 제한/이의제기 심사(C-71)가 운영 계약에 포함됨을 명시 | admin/aal2 | [변경] D-08, D-09 | 의존: C-04, C-05, C-54, C-71. 검증: aal2 게이트, 검토 감사 기록 |
| C-37 | 프로필 사진 업로드/재인증 (F-16) | `ProfileService.uploadPhoto(photo)`, `requestPhotoChange(photo)` | Edge `pilot-verification` photo-upload + RPC `pilot_profile_photo`, 버킷 `profile-photos` SELECT 정책 3개 | Edge 경유 업로드, 변경 시 재인증, 서명 URL. 공개 대상은 실제 프로필 사진뿐이며 본인인증·얼굴 확인 원본은 어떤 관계에도 발급하지 않고 인증용/공개용 저장소·접근 권한을 논리 분리한다(Q8). 팀 형성 관계 공개는 미리보기 닉네임만, 수락자 목록·선택 대기 닉네임·실제 사진·나이·성별, 팀 형성 후 소개·지역·관심사 추가이며(R2 Q3-B+), 나이·성별은 PASS 후 검증된 값만 공개한다(R2 Q7-B). 일반 프로필 사진 최소 1장이 가입 완료 조건이며(R1 Q1-A, 2026-12-21) 공개용/인증용 저장소·접근 분리를 유지한다. 후보 사진 공개 설정 기본값 ON, OFF에서는 매칭 시작 불가, 기본값과 명시 동의 구분(R1 Q3-A). 사진 발급 조건에 본인, R2 Q3-B+ 팀 형성 관계, 서버 인가 매칭 후보 관계를 포함하며 허용 관계 없는 접근은 거부한다. 후보 사진 공개 설정과 팀 형성 관계 사진 공개 권한은 분리한다. 후보 관계 종료 후 기존 서명 URL 잔존 문제는 B3에서 다룬다. 업로드 액션은 Edge `pilot-verification`의 photo-upload/photo-status/photo-cleanup에 의존하므로 해당 액션은 보호 대상이다([04](04_REMOVAL_MANIFEST.md) 보호 목록) | user(가입 확정 전 업로드·부분 저장 허용 등급은 구현 계약으로 정합화 필요, 후보 발급은 인가 관계 필요) | [변경] OD-07 결정 | 의존: C-09, C-11, C-54, Edge `pilot-verification` photo 액션. 검증: 직접 업로드 정책 부재, 재인증 전이, 비후보 관계 서명 URL 발급 거부 |
| C-38 | 활동지역/GPS (F-19) | `ProfileService.saveRegion(region)`, `updateLocation(coord)` | `/activity-region`, 위치 액션, `user_locations`(geography) | 개인 활동지역 작성은 가입 완료 조건이다(R1 Q1-A, 2026-12-21). 개인 활동지역과 **팀 매칭 지역 조건(C-20)**을 별도 필드로 구분(개인 지역이 자동 매칭 조건이 되지 않음). 매칭에는 지역 단위 정보만 사용하고 정확한 GPS 좌표는 매칭 입력·점수화에 쓰지 않으며 원본 GPS를 영구 보존하지 않는다(Q9). 정확한 위치 검증은 체크인(C-31) 경로로 분리한다 | user(가입 확정 전 부분 저장 허용 등급은 구현 계약으로 정합화 필요) | [변경] D-01 | 의존: C-11, C-20. 검증: 개인 지역 변경이 제출된 팀 조건을 바꾸지 않음 |
| C-39 | 지인 차단 (F-24) | `SafetyService.syncContactBlocks(hashes)` | RPC `contact_privacy`, `contact_blocks`(digest) | 해시 전송, 후보 제외 서버 강제. 지인 차단은 유지 확정이며 연락처 회원 조회(C-06) 폐기와 분리된다(2026-12-20 OD-07 결정) | user | [무변경] OD-07 결정으로 유지 확인 | 의존: C-54. 검증: 차단 지인 후보 제외 |
| C-40 | 친구 목록 (F-25) | `InviteService.friends()` | `/friends`, RPC `v7_relationship` | **Friendship(만남 확인 후 상호 호감으로 생성, 그룹 종료 후 유지)과 현재 팀 상대(복수), 초대 연결 관계를 구분 표시한다(2026-12-20 OD-10 결정).** 팀 상대가 곧 Friendship은 아니다. 친구 목록에서 팀을 고르는 구 흐름(F-26)은 베이스라인에 없다. 연결 해제와 팀 탈퇴의 구분, Friendship 해제 정책은 OD-02/OD-10 잔여 미결정이다 | user | [변경] D-03, OD-10 결정 | 의존: C-42, C-51. 검증: Friendship·팀 상대 구분 표시 정확성, 그룹 종료 후 Friendship 유지, 차단 상대 제외 |
| C-41 | 크레딧 지갑 조회 (F-43) | `CommitmentService.wallet()` | RPC `friend_points`, `/friend-points` | 문서안 유지: 잔액·원장 조회 전용. 라운드별 Held 예치와 잔액 대기 상태의 구분 표시는 B4 Delta에서 확정한다(Q12). **크레딧 구매/충전 계약은 신설하지 않음**(실결제 제외의 귀결) | user | [무변경] D-08 확인 | 의존: C-30, C-57. 검증: 잔액=원장 합계, 구매 경로 부재 |
| C-42 | 호감 표시·Friendship (F-45) | `SafetyService.affinity/friendships(...)` 계열 | 검증 참석 전제 후속 RPC군 | **실제 만남이 확인된 이후 개인별 호감 표시가 가능하고, 상호 호감이 성립한 사용자 간에만 Friendship을 생성하며 그룹 종료 이후에도 유지된다(2026-12-20 OD-10 결정).** 기존 공동 참여·직접 제안·개인 대화의 존폐와 호감 철회·차단 상호작용은 OD-10 잔여 미결정이다. UUID 직접 제안 재도입 금지 | user | [변경] OD-10 결정 | 의존: C-31, C-40. 검증: 만남 확인 전 호감 표시 거부, 단방향 호감에서 Friendship 미생성, 상호 성립 시 1건 생성·그룹 종료 후 유지 |
| C-43 | 홈 상태 (F-59) | `HomeService.state()` | 홈 상태 우선순위 규칙(Expo), `app_query` | 단일 다음 행동 → **전역 행동(PASS 미완료 등) + 팀별 상태 배열**로 교체. 팀마다 Formation/Matching/그룹 단계가 다를 수 있음을 DTO로 표현 | user | [변경] D-03, D-04 | 의존: C-50, C-51. 검증: 복수 팀 상태 조합 전수, PASS 게이트 행동 우선순위 |
| C-44 | 설정/알림 설정 (F-60) | `SettingsService.load/save`, `PushService.setPreviewPreference` | `/settings`, `/notifications`, RPC `push_preview_preference` | 문서안 유지 (미리보기 선호, 삭제 진입). 팀별 알림 음소거는 C-59에서, 공개 범위 토글은 C-67에서 다룸 | user | [무변경] 없음 | 의존: C-23, C-26, C-67. 검증: 선호 저장/적용 |
| C-45 | 장소 혜택 교환 (F-44, UNDECIDED) | `BenefitsService.redeem(...)` | RPC `socialing_benefits`, `/benefit-redemption` | UNDECIDED 보조면을 (Baseline B 채택 시) Clean Baseline에 **싣지 않음**(Strategy A 시에도 비활성 유지, 재채택은 별도 결정). 채택 시 신규 계약으로 재제안(크레딧 차감 원자성은 그때 설계) | — | [폐기·보류] D-06, D-08 | 의존: 재채택 결정. 검증: 베이스라인 RPC 목록에 부재 확인 |
| C-46 | 공개 활동·프로그램 (F-46, UNDECIDED) | `ProgramsService.catalog/apply` | RPC `experience_catalog` 등, `/experiences` | 동상. 웹 표면(D-09)은 취득/가입/체험이지 프로그램 카탈로그가 아님 | — | [폐기·보류] D-06, D-09 | 의존: 재채택 결정. 검증: 동상 |
| C-47 | 공급자/파트너 운영 (F-47, UNDECIDED) | 웹 유지 권장 | RPC `experience_partner`, `/experience-operations`, `/experience-partners` | 동상. 운영 콘솔(C-36)은 PASS/얼굴/라운드 운영으로 한정 | — | [폐기·보류] D-06 | 의존: 재채택 결정. 검증: 동상 |
| C-48 | 사람 탐색 (F-55, UNDECIDED) | `DiscoveryService.people(scope)` | RPC `v82_people`, `/people` | 동상. 후보 제시는 라운드(C-54) 안에서만 일어나며 독립 탐색 계약 없음 | — | [폐기·보류] D-06, D-02 | 의존: 재채택 결정. 검증: 동상 |
| C-49 | 기존 기록 조회 (F-56, UNDECIDED) | `RecordsService.legacyRecords()` | 기존 모집·번개·스토리 읽기 RPC군 | **Baseline B 채택 시 신규 환경에는 기존 기록이 존재하지 않으므로 계약 자체가 성립하지 않음**(Strategy A 채택 시에는 기존 기록 접근 범위를 OD-23 결정과 함께 재평가). 구 환경 기록 접근이 필요하면 별도 이관 결정 필요 | — | [폐기·보류] D-06 | 의존: 이관 결정. 검증: 신규 환경 데이터 부재 확인 |
| C-50 | 인증·권한 | `AuthService.capability()` | 없음 (신설) | **Capability/자격 상태 조회**: `authTier`(anon/authenticated/user), 가입 확정, PASS 완료, 얼굴 확인 완료, `accountState`(정상/제한/미성년/삭제 유예), `matchingEligible`, 부족 항목 목록을 분리해 반환한다. `matchingEligible`은 가입 확정+PASS 완료+얼굴 확인 완료+계정 제한 없음으로 확정됐다(2026-12-20 OD-03 결정). 가입 완료 부족 항목은 R1 Q1-A 집합으로 산출하고, 제한·미성년·삭제대기 상태 안내와 탈퇴 요청 경로 제공 여부는 R1 Q6-B를 따른다. 후보 사진 공개 설정 OFF의 매칭 시작 차단은 C-20 진입 검사에 포함하며 capability 투영 방식은 구현 계약으로 정한다(R1 Q3-A). 모든 게이트 거부의 공통 근거이며 네 상태를 하나의 등급으로 합성하지 않는다 | authenticated/user | [신규] C-01/C-12 응답에 묻으면 웹·앱·재개 시점마다 판정이 갈라짐. 게이트 판정의 단일 출처 필요 | Phase 2B 설계, 3 구현. 검증: 상태 조합 전수에서 capability 일치, 게이트/경합 케이스 |
| C-51 | 팀 형성 | `TeamService.myTeams()` | 없음 (신설) | **내 팀 목록**(F-62 복수 팀 관리의 조회 진입점): 활성 팀 ≤4, 팀별 단계(형성/조건/라운드/그룹), 상한 사용량. 활성 팀은 실제 생성된 활성 2인 팀만 산입하고 초대·수락·선택 대기는 제외하며, 동일 구성원의 활성 팀 중복은 금지하고, 그룹 종료 후에도 팀은 유지되며, 활성 Team 자동 만료는 없다(Q3). 여러 팀 동시 매칭 상태를 팀별로 구분해 반환한다(Q1) | user | [신규] 기존 계약 전부 단수 팀 전제. 다중 팀(D-03)의 조회 진입점이 없음 | Phase 4. 검증: 계약 테스트 + 게이트/경합 케이스 |
| C-52 | 팀 형성 | `TeamService.leave/dissolve(teamID)` | 없음 (신설) | **팀 생명주기**: 구성원 한 명 탈퇴 시 상대 동의 없이 Team 해체, 상대 통지. 차단 상대와 구성한 기존 2인 팀도 차단 시 자동 해체한다(R2 Q5-B). 활성 Team 자동 만료는 없다. 해체 시 활성 산입이 해제되고 같은 구성원으로 재구성할 수 있으며, 그룹 종료가 팀 해체를 유발하지 않고 Team 해체(차단에 의한 자동 해체 포함)만으로 성립한 Group·약속·예치금이 자동 무효화되지 않는다(Q3, R2 Q5-B). 기존 4인 Group·Appointment·예치금에 대한 차단 영향은 R5/R6 결정으로 연기한다. 진행 중 라운드 종료·기존 Group 접근·동시성 경합의 전이 설계는 B2 범위다 | user | [신규] `disconnect` 액션은 있으나 다중 팀·라운드·예치 연쇄 의미가 정의돼 있지 않음 | Phase 4. 검증: 계약 테스트 + 게이트/경합 케이스 |
| C-53 | 매칭 | `MatchingService.approveConditions(teamID, version)` | 없음 (신설) | **팀 조건 승인**: 조건 draft 버전(C-20)에 대한 팀원 승인/반려. 동일 버전에 양쪽 승인이 필수이며 수정 시 기존 승인은 무효다. 승인과 반려를 구분하고 반려 후 새 버전을 작성하며 별도 승인 철회는 없다(R2 Q4-A). 승인 자체는 PASS·얼굴 확인 없이 `user`로 가능하고 자격 검사는 명시적 매칭 시작(C-20 enterRound) 시점에 수행한다. 양쪽 승인+양쪽 PASS·얼굴 완료일 때만 라운드 진입 자격(OD-09/OD-03 결정). 작성·수정자는 해당 버전을 자동 승인하고 상대 명시 승인이 필요하며, 수정 시 이전 승인은 무효다(Q4). **조건 승인은 예치 승인(C-30)과 별개 행위이며, 조건·금액·정책 버전 변경 시 예치 승인 무효화 범위는 미결정이다(Q12)** | user | [신규] 팀 단위 조건(D-01)은 "누가 정했는가"가 계약 문제. 개인 조건 각자 제출(F-29)의 대체재이며 C-20 단독으로는 한 명이 일방 결정 가능 | Phase 5. 검증: PASS·얼굴 미완료 팀원 승인 성공, 진입 시점 자격 검사, 버전 불일치 승인 거부, 수정 후 구승인 무효 |
| C-54 | 매칭 | `MatchingService.candidates(teamID)` | 없음 (신설) | **후보 제시**: 라운드 단위 후보 팀 목록, 팀 프로필·조건 요약, 실제 프로필 사진 공개(접근은 서버 인가 후보 관계로 제한, 본인인증·얼굴 확인 원본 비공개·저장소 분리 Q8), 제시 마감 시각. AI 사진과 사진 외 항목 공개 범위는 OD-07 잔여 미결정이다. 후보 상한은 정책 기본값 ≤3(`candidate_limit` 기본 3, 1~5 가변 — 마이그레이션 134:5). **제외 규칙(서버 강제)**: ① 공유 구성원이 있는 팀 쌍(A+B 팀과 A+C 팀) 제외(현행 `v15_pair_fit` 134:194의 구성원 교집합 검사 보존), ② 차단 쌍(C-34 신고/차단, C-39 지인 차단) 중 하나라도 걸리는 팀 쌍 제외, ③ 동일 팀의 중복 라운드 진입 등 팀 단위 중복은 B2 규칙으로 제한하되, 한 사용자의 복수 팀 동시 매칭 자체는 허용하고(Q1) 동일 사용자 약속 시간 중복은 배정 트랜잭션의 충돌 검사·예약에서 방지한다(Q13), ④ 동일 팀 쌍 재제시는 현행대로 24시간 내 재제시 금지(134 후보 생성의 24h 제외)를 기본으로 하고 조정은 OD-01(Phase 2B 동결 전) | user+eligible | [신규] C-27 문서안은 불투명 탐색이라 후보 DTO가 없음. D-02로 후보 제시가 1급 계약이 됨 | Phase 5. 검증: 공유 구성원 쌍·차단 쌍·24h 내 동일 쌍 후보 부재, 후보 수 상한, 비후보 관계 사진 접근 거부 |
| C-55 | 매칭 | `MatchingService.vote(teamID, candidateID, choice)` | 없음 (신설) | **구성원별 후보 투표(Q11)**: 구성원 각자가 후보별로 찬성·반대·미응답 상태를 가진다. **팀 찬성 = 한 명 이상 찬성 + 다른 팀원의 명시적 반대 없음**으로 성립할 수 있다. 최초 찬성 시 다른 팀원에게 후보 확인 알림을 보내고 알림 발송 후 최소 6시간의 반대 기회를 보장하며, 기한까지 반대가 없으면 미응답을 찬성으로 처리한다. 두 명 모두 명시적으로 찬성하면 즉시 팀 투표를 확정하고, 명시적 반대가 있으면 해당 후보는 팀 찬성 조건을 충족하지 않는다. 팀 투표 확정 전까지 투표 변경·철회를 허용한다. 전원 명시 찬성 집계(`v15_unanimous`)는 폐기됐다. 팀원 찬성·반대 사실의 팀 내 공개 범위와 후보 팀에 대한 공개 여부는 B9/B4 Delta에서 확정한다. 알림 발송 기준·실패 처리, 6시간 기한과 라운드 종료 기한의 관계, 철회 후 재찬성 시 기한 재설정은 미결정이다 | user+eligible | [신규] 투표는 팀 단위가 아니라 구성원 단위(D-02)이며 집계는 Q11로 재정의. 기존 `round_choices`는 개인 조건 모델에 묶여 있어 팀 조건·다중 팀 스코프로 재정의 필요 | Phase 5. 검증: 1인 찬성+6시간 무반대 시 팀 찬성, 양인 명시 찬성 즉시 확정, 반대 시 불성립, 확정 전 변경·철회, 확정 후 변경 거부, 멱등 제출 |
| C-56 | 매칭 | `MatchingService.matchOutcome(teamID)` | 없음 (신설) | **팀 찬성·최종 배정·자동 성립(Q11/Q13)**: 양쪽 팀의 찬성 조건이 모두 충족된 뒤에야 최종 매칭 배정이 가능하며 팀 찬성 성립과 최종 배정은 구분한다. 복수 간선이 경합하면 기존 최적화(`v15_choose_pairs`)로 팀당 한 쌍만 배정하고, **배정되지 않은 쌍은 그룹이 되지 않으며 해당 라운드 예치금은 전액 반환한다(Q12)**. 배정 트랜잭션에서 참가자 일정 충돌 검사 및 예약을 수행하고, 배정 성공 시 4인 Group과 Appointment가 자동 성립한다(별도 4인 동의·72시간 기한 없음). 라운드 Hold의 정산 의무는 배정된 Group/Appointment로 승계된다. 결과 상태 구분: 팀 찬성 확정/배정 확정/미배정/반대로 불성립/재고려 대기(REVIEW_REQUIRED, C-57)/재탐색(REMATCH) | user+eligible | [신규] 그룹 생성 트리거가 계약으로 명시돼 있지 않음. C-28은 그룹 존재를 전제할 뿐 | Phase 5. 검증: 팀 찬성≠배정, 복수 간선 경합 시 한 쌍만 배정, 미배정 쌍 그룹 미개설·예치 전액 반환, 배정 시 Group+Appointment 자동 성립·일정 예약 원자성 |
| C-57 | 매칭·크레딧 | `MatchingService.withdraw/rematch(teamID)` | 없음 (신설) | **철회/재탐색**: 라운드 철회, 미배정 후 재탐색 신청. 라운드 철회·배정 전 취소 시 해당 라운드 예치금은 전액 반환한다(Q12). 재고려(REVIEW_REQUIRED) 경로의 존폐와 재탐색 진입 시 예치 재승인 여부는 B2/B5 Delta에서 정합화한다. 재탐색은 양쪽 구성원이 동일 비용·대기 quote에 동의할 때만 성립하며 비용은 각자 부담·각자 차감한다. 비용 사전 고지 DTO 포함. 수치·상한 조정은 OD-01/OD-04(Phase 2B 동결 전) | user+eligible | [신규] 재탐색 비용(F-33)이 C-21/C-27에 흩어져 있고 크레딧 지출 계약이 없음(D-08로 지출 경로는 크레딧만 남음) | Phase 5. 검증: 계약 테스트 + 게이트/경합 케이스 |
| C-58 | 그룹 | `ChatService.groupLifecycle(groupID)` | 없음 (신설) | **그룹 생명주기(Q13/Q6)**: 배정 성공 시 Group과 Appointment가 자동 성립하며 72시간 약속 성립 기한과 기한 기반 종료 규칙은 없다. 세부 시각·장소 미합의만으로 그룹·약속을 파기하지 않는다. 만남 확인 후 자동 만료·연장 투표 없이 유지·구성원 탈퇴 가능. Team/Friendship 생명주기와 독립이다. Group 종료 후 채팅·Moment 접근 차단·보존 기간 후 삭제(Q10). 탈퇴 후 잔여 최소 인원·최종 종료 조건과 보존 기간은 잔여 미결정이다 | user | [신규] F-38에 대응하는 계약이 C-01..C-49에 없음(C-28은 채팅만) | Phase 5~6. 검증: 배정 시 자동 성립·세부 미합의 시 유지, 그룹 종료 후 팀·Friendship 유지 |
| C-59 | 알림 | `PushService.inbox()` | 없음 (신설) | **알림 인박스+페이로드 계약**: 종류별(초대/선택/후보/후보 확인·반대 기한/팀 찬성 확정/예치 승인·잔액 대기/배정·자동 성립/그룹) `team_id`·`round_id`·`group_id` 운반(Q11/Q12/Q13). 최초 찬성 알림은 6시간 반대 기한의 기산 근거이므로 발송 기록과 컨텍스트를 필수로 운반한다, 목적지 허용목록, 팀별 음소거, 읽음 처리 | user | [신규] C-44는 설정뿐, C-26은 토큰 등록뿐. 다중 팀에서 알림 컨텍스트가 없으면 오라우팅됨. 현행 `push-contract.ts`의 목적지 검증은 클라이언트 측이라 서버 계약으로 승격 필요 | Phase 4. 검증: 계약 테스트 + 게이트/경합 케이스 |
| C-60 | 알림(내부) | (서버 내부) APNs 발송 워커 | 없음 (신설) | **APNs 발송 워커 계약**: 발송 큐 claim, APNs HTTP/2 전송, provider token(.p8) 발급·회전·topic(=bundle id) 바인딩, sandbox/production 환경 불일치(`BadDeviceToken`) 처리, 410 `Unregistered` 시 토큰 즉시 폐기, collapse-id/thread-id는 `team_id` 기반(다중 팀 알림 묶음), 만료·우선순위 지정, 재시도 상한·중복 방지, heartbeat. Communication Notifications entitlement는 Xcode 타깃 이전(RM-21)과 연동. **웹 푸시는 하지 않는다**(웹 알림은 인박스 C-59 조회로만) | worker | [신규] C-26은 등록만 다룸. Expo 발송기(`exp.host`) 교체(D-12)의 서버 측 계약이 없음 | Phase 2C 골격, 4 완성. 검증: 계약 테스트 + 게이트/경합 케이스 |
| C-61 | 웹 | 웹 체험 세션 | 없음 (신설) | **웹 체험 세션**: anon 체험 상태(예시 팀/후보 흐름), 실사용자 데이터 비노출, 가입 전환 시 상태 인계 범위 | anon | [신규] D-09의 "체험"은 C-33 표면만으로 부족하고, 실후보 노출 없는 체험 데이터 계약이 필요. 폐기된 둘러보기(F-54)의 재도입과 구분 명시 | Phase 7 (범위 OD-19, 웹 투표 허용은 OD-19 하위 항목 Phase 2B 결정). 검증: 계약 테스트 + 게이트/경합 케이스 |
| C-62 | 웹·인증 | 웹→앱 핸드오프 코드 | 없음 (신설) | **웹→앱 핸드오프**: 초대 토큰+가입 진행 상태를 앱으로 넘기는 1회성 코드, 만료/재사용 방지, 미설치 시 웹 계속 | anon/user | [신규] C-25 딥링크는 경로만 다룸. 웹 가입(D-09) 후 앱에서 등급·초대가 이어지는 계약이 없음 | Phase 7. 검증: 계약 테스트 + 게이트/경합 케이스 |
| C-63 | 인증 | `AuthService.linkAccount(...)` | 없음 (신설) | **계정 연결**: 연결 시나리오 3종을 명시한다. ① 전화 계정→OAuth 추가: 로그인된 전화 계정에 Google/Apple 자격을 연결, 정본은 기존 계정. ② OAuth 계정→전화 추가: 로그인된 OAuth 계정에 전화 OTP로 번호를 연결(Supabase 전화 인증은 기존 OAuth 계정에 자동 연결되지 않으므로 명시 절차 필요), 정본은 기존 계정. ③ 양쪽 모두 PASS 완료 후 충돌: 신원 다이제스트가 이미 다른 계정에 바인딩돼 있으면 병합하지 않고 구조화 오류로 거부하며 운영자 심사(C-36/C-71)로 넘긴다. PASS 전화번호와 계정 전화번호 불일치 정책은 OD-03/OD-05에서 Phase 3 전에 결정 | user | [신규] D-04/D-05/D-09로 진입 경로가 3개가 되며 중복 계정·PASS 중복(C-04)과 충돌. 기존 계약에 연결 개념 없음 | Phase 3. 검증: 시나리오 ①② 연결 후 동일 계정·등급 유지, ③ 충돌 거부, 중복 계정 생성 방지 |
| C-64 | 본인인증 | `IdentityService.changePhone/reverify()` | 없음 (신설) | **신원 변경/재인증**: 전화번호 변경 시 PASS 재바인딩, PASS 만료·재검증, 등급 강등/복원 규칙. 현행 Edge `pilot-verification`의 identity-change-* 액션에 의존하므로 보호 대상이다. C-04 전화번호 불일치 시 재바인딩 요구 여부는 OD-03/OD-05 결정(Phase 3 전)에 따름 | user | [신규] C-04는 최초 인증만 다룸. 번호 변경이 등급 우회 경로가 되지 않으려면 별도 계약 필요(현행 Edge `identity-change-*` 액션의 계약화) | Phase 3. 검증: 계약 테스트 + 게이트/경합 케이스 |
| C-65 | 팀 형성 | `InviteService.batches()` | 없음 (신설) | **초대 배치 관리**: 배치 목록/상태, 개별 취소·재발송, 만료 처리. 초대 7일·선택 대기 7일, 첫 형성 시 미선택 통지 없음, 배치 마감·만료·배치 취소 종료 시 1회 통지, 개별 초대 취소와 선택 대기 종료 별도 처리(R2 Q1-A/Q2-B) | user | [신규] C-07은 발송, C-13은 수락 대기일 뿐. 다중 배치 동시 진행(D-03)에서 관리 계약이 없음 | Phase 4. 검증: 계약 테스트 + 게이트/경합 케이스 |
| C-66 | 동의 | `AuthService.policyConsent()` | `v12_policy_acceptances`(마이그레이션 092:19), consent 액션(092:93-100) | **약관·정책 동의 버전 기록**: 현재 정책 버전·약관/개인정보 URL 조회, 동의 기록(버전 단위), 버전 상향 시 재동의 게이트. 공개 범위 동의(F-12)는 독립적인 필수 동의 항목으로 버전·이력을 독립 관리하고(R1 Q2-A, 2026-12-21), 위치 필수·마케팅 선택을 유지한다. 가입 확정(C-12)의 전제이며 C-12 내부에 흡수하지 않는다. 초기 버전·전문, 재동의 차단 범위, 철회 처리, 기록 보존 기간은 미결정이다 | authenticated/user | [신규] 동의 기록 객체는 재사용 대상인데 계약이 없어 웹·앱 재동의 판정이 갈라질 수 있음 | Phase 3 (설계 2B). 검증: 공개 범위 동의 미완료 시 가입 확정 거부, 항목별 버전·이력 조회, 버전 상향 시 재동의 요구, 마케팅 미동의 시 확정 허용 |
| C-67 | 개인정보 설정 | `SettingsService.disclosureScope` | 프로필 공개 범위 동의(F-12) | **공개 범위 설정**: 후보 사진 공개 설정 기본값 ON, OFF에서는 매칭 시작 불가, 실제 접근은 서버 인가 후보 관계로 제한, 기본값 ON과 명시적 필수 동의 완료(Q2-A) 구분, 인증·얼굴 원본 공개 제외(R1 Q3-A, 2026-12-21). 사진 외 항목별 공개 범위와 토글 항목 구성은 OD-07 잔여 미결정이다. 연락처 회원 조회 opt-in은 F-23/C-06 폐기로 존재하지 않는다. 지인 차단(C-39)과 범위 분리 유지 | user(가입 확정 전 설정 허용 등급은 구현 계약으로 정합화 필요) | [신규] 공개 범위 동의 토글의 계약 부재 | Phase 3. 검증: 기본값 ON, OFF 시 매칭 시작 거부, 기본값이 명시 동의로 기록되지 않음, 후보 관계 밖 사진 접근 거부 |
| C-68 | 크레딧(내부) | (서버 내부) 크레딧 획득 이벤트 | `v15_credit_policy`(136:19-20), `v15_credit_record`(136:27) | **크레딧 획득 내부 이벤트 명세**: 사유별 금액·일일 상한(환영 100/채팅 5/미션 5/참석 30/메모리 10/반복 20 등 정책표), dedupe 키, 사용자 단위 일일 상한은 팀 간 공유(복수 팀에서도 합산). 클라이언트 호출 불가, 서버 도메인 이벤트에서만 발생. 수치 조정은 OD-04 | internal | [신규] 획득 규칙이 서버 내부라는 이유로 계약이 없었으나, 복수 팀·일일 상한 상호작용과 dedupe는 명세가 필요함 | Phase 4(환영)·5·6. 검증: 중복 지급 0, 일일 상한 팀 간 합산, 정책표 대조 |
| C-69 | 교통 | `CommitmentService.transit(...)` / 워커 | Edge `transit-refresh`, `_shared/kakao-transit.ts`, TransitConsent | **교통/Kakao Map 처분 계약(조건부)**: 존폐를 OD-06/OD-12에서 Phase 2B 전에 확정한다. 채택 시에만 baseline에 포함되며, 그 경우 교통 조회·동의·워커 갱신 계약을 확정한다. 미채택 시 Edge·공급자 키·동의 UI를 함께 제외한다([04](04_REMOVAL_MANIFEST.md) RM-34의 Kakao Map 별도 결정과 동일) | user/worker | [신규] §2 외부 공급자에 확정처럼 표기됐으나 계약도 존폐 결정도 없음 | Phase 2B 처분 결정, 채택 시 Phase 6 구현. 검증: 처분 기록, 미채택 시 baseline·env 부재 |
| C-70 | 본인인증 | `IdentityService.passAttemptStatus()`, `facePreviewURL()` | Edge `pilot-verification` face-preview(108), identity-change-status(119), pass-attempt | **PASS 시도 상태 조회 + 얼굴 미리보기 서명 URL**: 진행 중 PASS 시도 상태(시작/검증 중/실패/만료), 얼굴 미리보기 단기 서명 URL 발급(권한·만료 명시) | user | [신규] 현행 Edge 액션이 있으나 계약화되지 않아 C-04/C-05 재개 흐름이 정의되지 않음 | Phase 3. 검증: 시도 만료·재시도, 서명 URL 만료·타인 접근 거부 |
| C-71 | 계정 제한 | `SafetyService.restrictionStatus/appeal()` | `v12_allowed` capability(092:59) | **계정 제한/이의제기**: 제한 상태·사유 분류·해제 조건 조회(C-50 `accountState`와 연동), 이의제기 제출, 운영자 심사(C-36). 제한·미성년·삭제대기 계정에 필요한 상태 안내와 일반 기능 거부, 안전한 탈퇴 요청 경로(C-23 연동)를 제공하며 탈퇴 요청과 물리적 삭제를 구분한다(R1 Q6-B, 2026-12-21). 보존 기간·필수 범위·취소·유예는 미결정이다 | user / aal2(심사자)(제한 상태 안내는 가입 확정 여부와 무관하게 접근 가능하도록 구현 계약에서 등급 정합화) | [신규] 제한 계정 상태가 등급 모델에 없어 게이트 거부를 설명할 계약이 없음 | Phase 3(상태·조회)·6(이의제기 운영 완성). 검증: 제한 계정 매칭 거부 사유 표시, 이의제기 전이 |

### 4.1 횡단 계약 규칙

- **요청/응답 타입**: 계약 패키지의 스키마가 정본이며 Swift Codable DTO와 웹 타입은 거기서 생성·대조한다(§4.2). 응답 검증 실패는 서버 오류와 구분해 로깅한다.
- **오류 taxonomy**: 서버는 구조화 오류 `{code, message, details?}`를 반환하고 클라이언트는 `code`로만 분기한다. 분류: 인증(`UNAUTHENTICATED`/`SESSION_EXPIRED`), 권한 등급(`PASS_REQUIRED`/`FACE_REVIEW_PENDING`/`ADMIN_REQUIRED`/`ACCOUNT_RESTRICTED`/`REGISTRATION_INCOMPLETE`), 검증(`VALIDATION_FAILED`), 상태 충돌(`INVALID_STATE`/`VERSION_CONFLICT`/`ROUND_CLOSED`/`INVITE_EXPIRED`/`ALREADY_SELECTED`), 상한/자격(`TEAM_LIMIT_REACHED`/`NOT_ELIGIBLE`/`BLOCKED_RELATION`), 자원(`INSUFFICIENT_CREDITS`), 제한(`RATE_LIMITED`), 서버(`INTERNAL`/`PROVIDER_UNAVAILABLE`). 폐기 액션은 `ACTION_RETIRED`로 명시 거부한다. 얼굴 미완료, 후보 관계 아님, 동일 구성원 중복 팀에 대응하는 코드 필요성은 B4 Delta 재통합에서 확정한다. 잔액 부족은 매칭 시작에서 오류가 아니라 대기 상태이며(Q12), 약속 기한 만료 오류는 Q13으로 폐기됐다.
- **멱등성**: 부작용 계약(C-07/C-12/C-14/C-20/C-23/C-30/C-55/C-57)은 클라이언트 생성 멱등 키(UUID) 필수. 요청 scope는 `(principal_id, api_action, target_id, idempotency_key)`이며, 요청 receipt(응답 재생)와 영속 canonical operation(업무 dedupe)을 분리한다(B2/B5 통합). 동일 키·상이 payload는 `IDEMPOTENCY_KEY_CONFLICT`(422 semantic status), 성공 replay는 현재 인가 재검사 후 기한·상태 검사보다 앞선다. 실패 receipt 및 UUID body key는 RTD-01/02 결정대로, TTL/retention은 B9 공통 기반 선행 조건.
- **동시성·트랜잭션** (Q11~Q13 공동 경계 설계 제출): 상태 변경 쓰기 RPC 1회 = DB 트랜잭션 1개가 원칙이며 도메인 상태·관계·성공 결과·outbox intent가 함께 commit된다(B2/B5 통합). 팀 상한 경합은 팀 확정(C-14) 한 지점에서 양쪽 account guard 잠금 후 활성 팀 수 재계산으로 막고, 발송·수락 검사는 점유 없는 사전 안내 검사다. 잠금 순서는 account guard → 도메인 관계 행 → 정렬된 사용자 쌍 → 원장 행이며 READ COMMITTED+명시 잠금, 잠금 후 재조회, 조건부 갱신·constraint를 쓴다. 매칭 시작(C-20/C-30)은 예치 승인 확인과 2인 원자적 라운드 예치를 단일 트랜잭션으로 수행하고 부분 예치를 만들지 않으며, 잔액 부족은 대기 상태다(Q12). 배정(C-56)은 일정 충돌 검사·예약과 Group·Appointment 자동 성립·Hold 정산 의무 승계를 단일 트랜잭션으로 수행한다(Q13). 실패 시 해당 호출 전체를 rollback한다. 세부 경합은 공동 TX와 QV01~15 실행 명세를 적용한다(NOT_RUN). 크레딧 원장은 append-only 분개가 정본이고 Available/Held signed delta와 동기 projection을 쓰며, 금액·source·actor는 서버가 도출한다. 반환·몰수는 Hold 최초 정산으로 상호 배타다. 외부 호출은 잠금 밖에서 수행하고 worker claim/lease는 업무 트랜잭션과 분리해 commit 후 ack한다. 반대 기한·팀 투표 확정은 서버 시각 단일 판정이며, 팀 찬성과 최종 배정은 구분하고 배정과 그룹·약속 자동 성립은 단일 트랜잭션 + 유일 제약으로 수행한다(Q11/Q13). 조건 승인은 버전에 바인딩한다. 오류 status/envelope 및 credit Int64 decimal string은 RTD-03/04 계약을 적용한다.
- **버전 관리**: Baseline B 채택 시(OD-23) 계약은 v1부터 시작하고 구 액션 호환을 유지하지 않는다(Strategy A 채택 시 호환·업그레이드 규칙을 OD-23 결정과 함께 확정). 파괴적 변경은 새 액션 또는 `contractVersion` 상향으로만 하고, 클라이언트 최소 버전 게이트를 둔다. Swift와 Web이 같은 버전을 소비한다.
- **ID 스코핑**: 팀·라운드·그룹·초대 배치는 불투명 UUID로만 운반한다. 전화번호·좌표는 알림 페이로드/URL에 넣지 않는다. 초대 토큰은 알림 페이로드와 URL path/query에 넣지 않으며, 초대 링크의 URL fragment 운반만 예외다(운반 방식 A, 2026-12-22 Owner 확정). 클라이언트는 fragment를 추출해 보호된 요청 본문으로만 제출하고 서버 로그·referrer에 토큰이 남지 않게 한다. 팀 컨텍스트가 필요한 알림에 `teamId`가 없으면 발송을 거부하고, 딥링크 진입 시 서버 상태를 재조회한다.

### 4.2 계약 정본 분리 (Phase 2)

Expo Zod에 종속된 계약을 클라이언트 독립 계약으로 분리하는 작업을 Phase 2에 포함한다. 실측: zod 사용 파일 72개, 스키마 선언 318건, `JsonRpc` 58종, 정적 추출 가능한 (RPC,액션) 쌍 91개이며 액션이 변수로 전달되는 호출은 액션 유니온 타입을 함께 파싱해야 한다. 요청 본문은 TS 타입뿐인 경우가 많아 요청/응답 비대칭이 있다.

채택안: 계약 패키지(예: `contracts/`)에 액션별 요청/응답 zod 스키마 + 오류 코드 + 멱등/인증 등급 메타데이터를 두고, `z.toJSONSchema`로 JSON Schema를 산출해 Swift Codable 생성·대조와 웹 타입 추론으로 전파한다. refine/transform 손실분은 검증 규칙 목록으로 명시하고 양쪽 단위 테스트로 고정한다. 유지 계약 63건(C-01~C-44 중 폐기 C-06/C-18 제외 + C-50~C-71, 단 C-35/C-69는 조건부)만 추출하며, 구 액션 호환 스키마는 Baseline B 채택 시 만들지 않는다(D-06/OD-23). 작업 분해는 [05](05_MIGRATION_PLAN.md) Phase 2A/2B를 따른다.

## 5. 인증·인가·세션·오류 처리

- 인증: Supabase Auth. Google/Apple + 전화 OTP 6자리(D-05)가 정식 가입 경로이고(Kakao·이메일 OTP 제외), PASS와 얼굴 확인은 매칭 참여 게이트다(D-04, OD-03 결정). 권한 등급은 `anon → authenticated(가입 미확정) → user(가입 확정)`이며 가입·PASS·얼굴 확인·매칭 자격 상태는 분리해 C-50이 반환한다. PASS 이전 가입·프로필·초대·수락·팀 생성·조건 작성/승인은 허용되며 이 정책은 추후 재논의할 수 있다. 네이티브 인증은 JWT Bearer 및 서버 권한 검증, App Attest 제외(D-11). 운영자는 MFA(aal2) 유지.
- 인가: DB가 정본이다. RLS deny-by-default + definer RPC 내부 검사(`auth.uid()`, `is_admin`, 공개 범위 동의)를 클라이언트가 우회할 수 없어야 한다. anon RPC 11개는 rate-limit/열거 방어를 스테이징에서 검증한다(TD-020).
- 세션: Keychain 보관, 자동 갱신, 계정 전환 시 캐시·이미지 캐시 전체 삭제(TD-014). 가입 의도는 UID+세션 바인딩으로 재개한다.
- 오류: §3 오류 체계. 네트워크 재시도는 멱등 계약에만, 지수 백오프+상한. 취소는 오류 표시 없이 전파한다.
- 관측성: 현재 Swift 로깅 0건이다. PII를 제외한 구조화 로깅/크래시 수집을 도입하되, 전화번호·위치·토큰은 기록하지 않는다. 공급자(Sentry 등)는 OD-16.

## 6. 핵심 도메인 상태 전이와 무결성 (구정책 서술 포함)

> P0-C 표기: 현행 상태머신·불변식 정본은 §0.2 참조를 따른다.

서버가 강제하는 불변조건이며, Swift는 이 전이를 표시만 한다. 규칙 수치는 현행 문서/코드 기준이고 충돌 항목은 OD로 분리했다.

- **Team Formation** (D-03): 다중 초대 ≤5(회원 Push/비회원 SMS)→수락/거절/만료→초대자가 수락자 중 순차 선택(동일 배치에서 복수 팀 생성 가능)→2인 팀 확정(`team_id` 발급, 양쪽 상한 ≤4 원자 검사)→팀 프로필·팀 조건 등록. 불변조건: 구성원 정확히 2명, 실제 생성된 활성 팀만 산입해 사용자당 최대 4개(초대·수락·선택 대기 제외), 동일 구성원 활성 팀 중복 금지·해체 후 재구성 가능, 동시 생성에서도 상한 초과 불가, 팀 데이터는 구성원만 접근(2026-12-20 OD-02 결정). 초대 링크 가입·열람만으로 자동 수락하지 않고 명시적 수락이 필요하며 기존 친구와도 새 팀을 구성할 수 있다(Q2). 활성 Team 자동 만료 없음·일방 탈퇴 해체·성립 Group/약속/예치금 비무효화(Q3). 단 배정 전 라운드 예치는 해체 시 반환 의무와 연결되며(Q12), 초대 7일·수락 시 선택 대기 7일, 미선택 통지는 배치 마감·만료·배치 취소 종료 시 1회, 전화 초대도 링크 소지자 수락 가능·개별 단일 사용 링크·재발급 시 구 링크 무효·수락 시 계정 바인딩(R2 Q1-A/Q2-B). 차단 시 기존 2인 팀 자동 해체(R2 Q5-B). 해체 시 라운드 종료·Group 접근 파급 설계는 B2 Delta 잔여다.
- **Team Matching** (D-01/D-02): 팀 조건 draft 작성·수정(양쪽 팀원, 작성자 자동 승인, 버전 관리, `user`)→동일 버전 상대 명시 승인(C-53, PASS·얼굴 없이 가능, 수정 시 이전 승인 무효)→두 팀원의 명시적 예치 승인(C-30, 조건 승인과 별개, 승인≠실행)→양쪽 승인 후 어느 팀원이든 명시적 매칭 시작(C-20 enterRound, 승인≠자동 시작, 양쪽 PASS·얼굴 확인 검사, 라운드별 2인 원자적 예치 실행, 잔액 부족 시 충족까지 대기, 라운드 적용 버전 불변·라운드 중 수정은 다음 라운드 초안 Q4/Q12)→후보 선정·제시(공유 구성원 쌍·차단 쌍·동일 쌍 24h 재제시 제외, 후보 상한 정책 기본값 ≤3, 실제 프로필 사진만 후보 관계 안에서 공개·인증 원본 비공개 Q8, 복수 팀 동시 매칭 허용 Q1)→구성원 개별 투표·팀 찬성(Q11: 한 명 이상 찬성+다른 팀원 반대 없음, 최초 찬성 알림 후 최소 6시간 반대 기회, 무반대 시 미응답=찬성, 양인 명시 찬성 즉시 확정, 명시적 반대 시 불성립, 확정 전 변경·철회)→양쪽 팀 찬성 후 최종 배정(팀 찬성≠배정, 복수 간선 경합 시 기존 최적화로 한 쌍만 배정하고 미배정 쌍은 그룹이 되지 않으며 라운드 예치금 전액 반환)→배정 트랜잭션에서 일정 충돌 검사·예약 후 4인 Group·Appointment 자동 성립(Q13). 재고려 대기에서 양쪽 동의 시 크레딧 재탐색(F-33, C-57). 복수 팀 동시 매칭은 허용되며 동일 사용자 약속 시간 중복 방지·공유 구성원 팀 간 매칭 금지를 전제로, 일정 충돌 판정 세부·직렬화와 알림·기한 세부는 B2 Delta/OD-01 잔여다(Q1/Q11/Q13).
- **그룹 수명**: 배정 성공 시 Group·Appointment 자동 성립, 72시간 약속 성립 기한·기한 기반 종료 없음, 세부 시각·장소 미합의만으로 파기 금지(Q13). 만남 확인 후 자동 만료·연장 투표 없이 유지·탈퇴 가능, Team/Friendship과 생명주기 독립(Q6). Group 종료 후 채팅·Moment 접근 차단·보존 후 삭제(Q10). 잔여 최소 인원·최종 종료·보존 기간은 미결정이다. 채팅 정책 리비전과 차단 시 방 닫기 트리거가 안전 불변조건이다.
- **약속/예치**: 약속은 배정 시 자동 성립하고 날짜·시간대·정확한 시각·장소 선택지는 시스템이 추천한다(알고리즘·최종 확정 미결정, Q13). 예치는 매칭 시작 시점 라운드별 독립 예치이며 두 팀원의 명시 승인(승인≠실행)과 잔액 부족 대기를 거치고, 배정 전 실패·취소 시 전액 반환, 매칭 후 취소 기한 내 반환·이후 몰수 원칙을 적용한다(Q12). 원장 dedupe로 중복 차감 방지, 정상 참석 반환·노쇼 확정 몰수(Q7). 취소 기한 수치·부분 참석·이의·예외 정책안은 B2/B5 Delta, 수치는 OD-04/OD-10 잔여다. 실현금 결제는 없으며(D-08) PortOne은 PASS 전용이다.
- **체크인**: 시간 창·반경·위치 정확도는 서버가 판정한다. 클라이언트 GPS 값만으로 참석을 확정하지 않는다. 정확한 GPS는 매칭 입력·점수화에 쓰지 않고 원본을 영구 보존하지 않으며 검증 결과와 분리한다(Q9).
- **계정 삭제**: 삭제 요청→유예/확정→개인 식별 정보 삭제 기본(Q10), 법적·회계적·안전상 필수 보존은 별도 정책으로 분리하고 접근 차단과 물리적 삭제를 구분한다. 제한·미성년·삭제대기 계정에도 상태 안내·일반 기능 거부와 안전한 탈퇴 요청 경로를 제공한다(R1 Q6-B, 2026-12-21). 구체적 기간·범위·취소·유예·물리적 삭제 시점은 미결정이며 출시 전 OD-13/OD-14 검토로 확정한다(실결제 기록 보존 의무는 D-08로 소멸). APNs 토큰 폐기와 Apple revoke(TD-022) 포함.

## 7. Mock/Demo/Production 격리

- Demo 서비스는 `#if DEBUG || REEL_DEMO` 격리와 Release 배제 CI 검사를 유지한다. Demo 전용 스킴을 만들고, Demo bundle id 분리는 프로비저닝 시 정식 ID(D-10)와 함께 확정한다(TD-009).
- 서버 mock은 이중 게이트(`runtime.mock` + 로컬 fixture 인가 행)를 유지하고, 운영 체크리스트에 mock=false·인가 행 부재 확인을 넣는다(TD-029).
- 설정 게이트: staging/production 미설정 fail-closed, 비밀 키 번들 차단을 Swift에도 포팅한다(Expo `lib/config.ts:15-58` 동등).
- Demo/테스트 fixture는 유효한 개발·검증 수단이므로 유지한다. 삭제 대상이 아니다([04](04_REMOVAL_MANIFEST.md) 원칙).

## 8. 테스트 계층과 배포

| 계층 | 대상 | 기존 자산 | 목표 |
|---|---|---|---|
| DB 통합/업그레이드 | 마이그레이션·RPC·트리거 | integration 56파일, CI DB 샤드 | 그대로 유지, 신규 계약마다 케이스 추가 |
| 계약 테스트 | RPC 액션 DTO/오류/멱등 | Expo zod 스키마, unit 규칙 | Swift 계약 층 테스트로 포팅, 액션 전수 대조 |
| Swift 단위 | 상태 전이·검증·캐시 격리 | Model 36 + Service 15 = 51개 (UI 4개는 아래 행, 합계 55개) | 미시험 영역([02](02_CODEBASE_AUDIT.md) Swift 감사) 확장 |
| Swift UI | 핵심 여정 | UI 4개 | 가입→초대→팀→조건·예치 승인→매칭→투표·배정→그룹·약속 자동 성립→채팅→체크인 여정(Q11~Q13) |
| Edge/FastAPI | 웹훅·워커·AI | edge 테스트, pytest 37 | CI에서 실행, NOT_RUN 해소 |
| 실기기/공급자 | PASS/APNs/Apple/PortOne | CONFIG_REQUIRED | OD-16 게이트로 검증, mock 결과를 운영 검증으로 표기 금지 |

배포: 스토어 릴리스만(OTA 없음). 정식 Bundle ID와 Apple Developer 설정은 프로비저닝 단계에서 확정한다(D-10). CI 설계(fail-closed gate, 고위험 Full CI, Release 데모 배제)는 유지하고 Expo 모바일 종속 단계만 제거 Phase에서 교체한다. Branch Protection은 D-13으로 선택 사항이며 배포·마이그레이션 게이트가 아니다. CI 추가 성능 최적화는 전환 완료까지 보류한다.

## 9. 재사용 vs 재설계

| 구분 | 항목 |
|---|---|
| 재사용 (REUSE/ADAPT) | (Baseline B 채택 시) 선별 객체([02 §12.2](02_CODEBASE_AUDIT.md) **잠정 분류**: 테이블 REUSE 59+ADAPT 49, RPC REUSE 36+ADAPT 27 — app_private 함수 565개 미분류라 재사용률은 Phase 2A 의존성 폐쇄 추출 후 확정되며, 팀 프로필/팀 조건 저장소 같은 신설 객체가 ADAPT에 섞여 있어 신설분은 REUSE/ADAPT가 아니다), 라운드 후보·배정 최적화 로직(투표 집계는 Q11로 교체, 전원 찬성 집계 재사용 아님), 크레딧 원장 규칙(예치 시점·트리거는 Q12로 교체), 통신 알림 Swift 확장, Demo 격리, CI planner/gate, integration 테스트 유효 시나리오, cleanup-legacy, app-links 생성 |
| 이전 (MIGRATE) | Expo feature 계약(zod→Codable), 계정 격리 캐시 규칙, 세션 저장 규칙, 푸시 fence 규칙, unit 규칙 테스트, e2e 여정, 예시 자산 (Expo 디자인 토큰·컴포넌트는 OD-17 확정으로 폐기되어 이전 대상이 아니며, UI/UX 정본은 `ios/` 내부 SwiftUI 디자인 체계다) |
| 재설계 (REBUILD/REDESIGN) | 디스패처 계약 2종, Swift 서비스 프로토콜→도메인 서비스, 네이티브 인증 경계, APNs 푸시, 웹앱 표면(유입·가입·체험), 복수 팀 상태 모델, 루트 도구 체인(제거 Phase) |
| 결정 후 판단 | Baseline 전략 채택·프로비저닝(OD-23, Phase 2A 종료 결정·2B/2C 차단), 보조면 기능(OD-06), AI 공급자·구현 위치(OD-11 — AI 기능 자체는 확정), UNKNOWN 객체 처분(OD-12 — AI 포함 단일 원칙: 동결 전 결정하거나 미포함+후속 추가 가능을 명시), 웹 구현 기술·웹 투표 허용(OD-19, 2B-07 비교·Phase 2B 결정), 교통/Kakao Map 존폐(C-69, OD-06/OD-12) |
