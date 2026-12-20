# B4(2B-03) Codex 핵심 기술 검증 패키지

- 기준선: `origin/main` `57ca09b` (PR #70 병합, B9 privacy PARTIAL/REVIEW + B3 security DRAFT 포함; PR #69 Q1~Q10 반영, B1 MERGED/COMPLETE, Gate 1 GO 조건부 이관 유지, OD-23 Strategy B 확정)
- 상태: **Muse 초안(DRAFT) 인수인계**. 본 문서는 B4 최종 기술 검증을 완료했다는 선언이 아니다. 공식 담당은 Codex이며(06 로드맵), 아래 항목의 기술 판단·확정은 Codex 검증과 B2/B5/B9/B3 최종 산출물을 거친다.
- 목적: Codex가 레포 전체를 재분석하지 않고 핵심 설계만 검증할 수 있도록, 기술적 판단이 필요한 부분만 압축한다. 일반 설명은 [api-contracts.md](api-contracts.md)·[common-conventions.md](common-conventions.md)에 있다.
- 입력: [api-catalog.json](api-catalog.json)(API 105건), [as-is-contract-evidence.json](as-is-contract-evidence.json)(AS-IS 584행 정제), [error-catalog.md](error-catalog.md), [idempotency-matrix.md](idempotency-matrix.md)(IDEM-01~17), [dependency-register.md](dependency-register.md)(DEP), [traceability.json](traceability.json).

## 검토 항목

### REV-01 API와 DB 트랜잭션 경계

- 관련 API/INV/OD: TEAM 초대 수락·Team 확정, MATCH 투표·Group 생성, APPT 동의·확정, CREDIT 예치; INV-01/03/13/14/25, Q1/Q2/Q5
- 문제 정의: 초대 수락 시 양쪽 활성 Team ≤4 검사와 중복 쌍 금지가 원자적으로 성립해야 하고, 약속 확정은 4인 동의+전원 예치가 한 경계에서 성립/미성립으로 갈려야 한다. 계약은 기대 동작만 명세했고 트랜잭션 경계(단일 RPC vs 다단계+보상)는 미확정이다.
- 근거: AS-IS 디스패처 세그먼트 448행·공유 가드 `active()` 기록 417행([as-is-contract-evidence.json](as-is-contract-evidence.json) summary), A5 `active()` 9조건 게이트 문제.
- Muse 제안: 상태 변경 API 1건 = 서버 트랜잭션 1건 원칙([common-conventions.md](common-conventions.md)), 부분 성공은 응답 스키마에 명시된 경우만 허용.
- 대안·trade-off: 다단계+보상 트랜잭션은 외부 공급자(PASS/APNs) 연동에는 필요하나 도메인 상태 전이에는 부분 상태 노출 위험이 크다.
- 필요한 판단: 각 상태 변경 API의 원자성 단위, 외부 호출이 경계 안에 들어가는 API 목록과 그 보상 방식.
- 실패 시나리오: 동시 수락으로 한 사용자가 활성 Team 5개 보유; 동의 완료·예치 일부 실패 상태가 "성립"으로 노출.
- 관련 산출물: B2 전이표, B5 원장 설계. 검증 기준: INV-01/03/14 위반 사례가 제약/함수로 차단 가능함을 케이스로 대조.

### REV-02 멱등성 키 scope와 충돌 처리

- 관련 API/INV/OD: 멱등성 REQUIRED 56건, IDEM-01~17; INV-15/16/20
- 문제 정의: 키 scope 후보(사용자+API, 사용자+API+대상 리소스, 도메인 dedupe 키) 중 어느 것을 어떤 API에 쓸지, 동일 키·상이 payload 충돌(`IDEMPOTENCY_KEY_CONFLICT` 422) 판정 기준(payload 해시 범위)이 미확정이다.
- 근거: [idempotency-matrix.md](idempotency-matrix.md) 표 A/B. AS-IS에는 멱등 키 계약이 사실상 없어 신규 설계다.
- Muse 제안: 클라이언트 생성 키 + 서버 scope(호출 주체·API·대상) 조합, 결과 재조회 가능 기간은 정책 수치와 분리.
- 대안·trade-off: 도메인 dedupe 키만 쓰면 클라이언트 재시도 식별이 약하고, 키 저장소 방식은 만료·정리 비용이 든다.
- 필요한 판단: scope 확정, 저장 구조·보존 기간, 충돌 판정 해시 범위, Worker 재시도(IDEM-17)의 dedupe 단위.
- 실패 시나리오: timeout 후 재시도로 크레딧 이중 차감; 같은 키 재사용으로 타인 결과 반환.
- 관련 산출물: B5 dedupe, B6 Worker. 검증 기준: IDEM 전건에 scope·충돌 결과가 확정값으로 채워짐.

### REV-03 동시 요청과 재시도 안전성

- 관련 API/INV/OD: COND 수정·승인·매칭 시작, MATCH 배정, APPT 확정, TEAM 해체; INV-07/08/25/26, Q1/Q3/Q4
- 문제 정의: 조건 수정과 매칭 시작 동시 발생, 동일 사용자 두 팀 동시 약속 확정, 72시간 만료와 마지막 예치 경합에서 계약 오류(`VERSION_CONFLICT`/`SCHEDULE_CONFLICT`/`APPOINTMENT_DEADLINE_EXCEEDED`) 중 무엇이 우선 반환되는지 직렬화 지점이 미확정이다.
- 근거: decision-register §6 검증 시나리오 1/3/4, [dependency-register.md](dependency-register.md) DEP-B2 항목.
- Muse 제안: 버전 기반 낙관적 충돌을 계약 표면으로 고정하고, 자동 재시도는 멱등 계약 API에만 허용([common-conventions.md](common-conventions.md) §11).
- 대안·trade-off: 비관적 잠금은 단순하나 모바일 재시도·긴 트랜잭션과 충돌한다.
- 필요한 판단: 경합 쌍별 직렬화 지점, lock 순서, isolation 수준, 오류 우선순위.
- 실패 시나리오: 승인되지 않은 조건 버전으로 라운드 시작; 일정이 겹치는 두 약속 동시 성립.
- 관련 산출물: B2(2B-02). 검증 기준: 시나리오 1/3/4 경합 표에서 각 순서의 최종 상태·오류가 하나로 결정됨.

### REV-04 B2 상태 머신과 API 전이 정합성

- 관련 API/INV/OD: 전 도메인 상태 변경 API; INV-12/26/27/29, Q3/Q6/Q10
- 문제 정의: 카탈로그의 선행/후행 상태 서술이 B2 전이표 확정 전 초안이라, 불법 전이의 오류 분리(`INVALID_STATE` 세부 코드)와 Team 해체 파급(라운드 종료, 기존 Group 접근)이 미확정이다.
- 근거: [dependency-register.md](dependency-register.md) DEP-B2-01 이하, handoff B4 절의 R-24(`segment_overapprox` 잔존 0이 동결 조건).
- Muse 제안: 전이 불가 사유는 `details.current_state`로 구분하고 코드 분리는 B2 확정 후 재검토([error-catalog.md](error-catalog.md) §5).
- 대안·trade-off: 세부 코드를 지금 나누면 B2 전이표와 어긋날 위험, 늦추면 클라이언트 분기가 늦어진다.
- 필요한 판단: 전이표와 카탈로그 선행 상태의 1:1 대조, 해체·종료 파급 전이 확정.
- 실패 시나리오: 해체된 Team의 라운드가 계속 진행; 종료 Group 채팅 접근이 계약상 허용으로 남음.
- 관련 산출물: B2. 검증 기준: 전 상태 변경 API의 선행 상태가 전이표 행과 연결됨.

### REV-05 B5 원장·예치 계약 정합성

- 관련 API/INV/OD: CREDIT-01~07, APPT 확정; INV-14/15/16/17, Q5/Q7, OD-04
- 문제 정의: 예치 원자성·부분 예치 방지·잔액 부족 시 미성립 처리·중복 정산 방지의 계약 표면은 정의했으나 원장 구조(계정/분개/dedupe/잔액 도출)와 크레딧 독립 폐쇄 입증은 B5/B8/C4 의무로 남아 있다(Gate 1 이관 DEP-G1-01). 새 API 정의만으로 폐쇄를 입증했다고 판정하지 않는다.
- 근거: A7 크레딧 규칙, [dependency-register.md](dependency-register.md) DEP-B5 항목.
- Muse 제안: 금액·수치는 정책 파라미터로 분리해 계약에 하드코딩하지 않음, `INSUFFICIENT_CREDITS` details는 본인 잔액만.
- 대안·trade-off: 잔액 캐시 vs 분개 도출은 정합성·성능 trade-off가 B5 판단 영역이다.
- 필요한 판단: 원장 구조와 계약 응답(잔액·내역)의 도출 방식, 취소·부분 참석 정책안(Owner 결정 입력).
- 실패 시나리오: 중복 차감·음수 잔액; 계정 삭제가 타인 원장을 훼손(시나리오 7).
- 관련 산출물: B5(2B-05). 검증 기준: 중복 차감·음수 잔액 구조적 불가 + 현금 결제 객체 간선 0 재계산(05 2B-05).

### REV-06 개인정보 공개와 권한 경계

- 관련 API/INV/OD: MATCH 후보 사진·프로필, GROUP 채팅·Moment, PRIV 삭제; INV-10/11/23/24/28/29, Q8/Q9/Q10, PSD-04/10/11
- 문제 정의: disclosure-matrix(병합, PARTIAL/REVIEW)의 관계별 필드 제약을 계약에 연결했으나, "제안" 셀(프로필 사진 팀원·그룹원 공개 등)과 사진 외 항목 공개 범위, AI 사진 정책은 미결정이다. 후보 사진 signed URL 만료·재검사·무효화 방식은 PSD-04로 B3 최종 확정 대상이며 계약에는 오류 표면만 뒀다.
- 근거: [../privacy/disclosure-matrix.md](../privacy/disclosure-matrix.md), [../security/pending-security-decisions.md](../security/pending-security-decisions.md) PSD-04.
- Muse 제안: 존재 비노출 대상은 `RESOURCE_NOT_FOUND`, 철회 후 재발급 거부는 `ACCESS_REVOKED`/`CANDIDATE_RELATION_REQUIRED`로 구분([error-catalog.md](error-catalog.md) §5, B3/B9 확정 전 제안).
- 대안·trade-off: 단기 만료 URL은 단순하나 잔존 접근 창이 남고, 관계 재검사 프록시는 비용·지연이 든다.
- 필요한 판단: signed URL 방식, 존재 비노출 범위, 제안 셀의 확정 여부(Owner/B9), 보존 기간·필수 범위(PSD-11, 출시 전 검토).
- 실패 시나리오: 후보 관계 종료 후 사진 URL 잔존 접근(시나리오 5); Group 종료 후 채팅·Moment·미디어 URL 접근(시나리오 6).
- 관련 산출물: B9 기술 검토, B3 최종. 검증 기준: 시나리오 5/6/7 케이스에서 철회 후 접근이 계약 오류로 거부됨.

### REV-07 RPC / Edge Function / 직접 접근 선택 타당성

- 관련 API/INV/OD: 전 API transport 후보; D-11, OD-22, PSD-01/02/05
- 문제 정의: 카탈로그 transport는 확정 아키텍처(03) 우선 후보이며, anon 표면 최소화·`team_id`/`round_id`/`group_id` 스코핑·RLS/RPC 경계의 최종 확정은 B3(2B-04) 이후다. PostgREST 커스텀 SQLSTATE 표현은 제안이다(DEP-B3-02).
- 근거: AS-IS transport 분포(rpc 516/edge 32/auth 22 등), [common-conventions.md](common-conventions.md).
- Muse 제안: 상태 변경은 RPC/Edge 경유, 직접 테이블 접근은 RLS로 보호되는 조회로 제한하는 방향을 후보로 기록.
- 대안·trade-off: 직접 접근 확대는 개발 속도와 인가 일관성의 trade-off가 있다.
- 필요한 판단: API별 transport 확정, anon 허용 목록, 운영 지표 RPC 권한(OD-22).
- 실패 시나리오: anon RPC 남용(T-10 계열), 관계 인가 우회 IDOR.
- 관련 산출물: B3 최종, B7 웹. 검증 기준: anon/authenticated/service_role 경계가 객체별로 명시됨(05 2B-04).

### REV-08 Worker와 비동기 호출 계약

- 관련 API/INV/OD: OPS-01~13, PUSH-01~04; INV-22, D-12, PSD-03
- 문제 정의: 알림 컨텍스트(`team_id`/`round_id`/`group_id`) 운반, 토큰 등록·fence·재시도·무효 토큰, 비동기 작업 상태 조회 계약의 골격은 있으나 APNs·Queue·Worker 설계는 B6(2B-06, B4 이후 확정)이고 worker 인증·secret 범위는 PSD-03이다.
- 근거: A9 Push 규칙(터미널 `config_error` 영구 소실, 중복 발송 창 등), [idempotency-matrix.md](idempotency-matrix.md) IDEM-17.
- Muse 제안: payload에 개인정보를 넣지 않고 목적지 허용목록(D-12)을 계약으로 고정, 발송 dedupe 단위를 B6와 공동 확정.
- 대안·trade-off: at-least-once+클라이언트 dedupe vs 서버 fence 강화.
- 필요한 판단: 큐·재시도·소실 방지 정책, worker 권한 범위, 비동기 상태 조회 응답 확정.
- 실패 시나리오: 복수 팀 동시 매칭에서 알림이 잘못된 팀 맥락으로 이동; 중복 발송.
- 관련 산출물: B6, B3 최종. 검증 기준: Expo 토큰 전제 0건, 종류별 필수 컨텍스트 누락 시 발송 차단(05 2B-06).

## PR #70 증분 반영분 (B9/B3 병합 후)

- 영향받은 계약: disclosure-matrix 관계별 필드 제약 연결, 후보 사진 인가·철회 오류 표면, 접근 철회 오류 계약, 초대 열거·rate-limit 자리(PSD-07), Group 종료·계정 삭제 접근 제한. 상세 목록은 [api-contracts.md](api-contracts.md) 증분 절과 [dependency-register.md](dependency-register.md)의 PSD 연결 항목을 따른다.
- 새로 생긴/명시된 PENDING: PSD-04(signed URL 방식), PSD-07(rate-limit 수치), PSD-10(AI 사진), PSD-11(보존 기간·범위) 등 — 제안 정책을 확정 계약으로 승격하지 않았다.
- B3 최종/B9 기술 검토로 넘어가는 항목: REV-06·REV-07의 방식 확정, 객체별 RLS/RPC 권한표, 삭제 worker·잔존 처리.
