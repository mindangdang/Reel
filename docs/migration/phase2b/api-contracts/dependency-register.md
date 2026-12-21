# B4(2B-03) 워크스트림 C — 의존성 레지스터

> **Q11~Q13 Delta (기준선 #75):** 이전 통합/제안의 충돌 항목은 역사 기록이며 현재 목표 계약은 [공동 경계](../state-concurrency/transaction-boundaries.md) 및 [RTD](../api-contracts/remaining-technical-decisions.md) 우선. 정책 미결정·실행 NOT_RUN·공식 Gate 유지.

- 기준선: main `83f239e` (PR #73 B5 병합; PR #72 B2 통합). 상태 INTEGRATED / CODEX_REVIEW_PENDING. 이 문서는 B4 공통 규약·오류 체계·멱등성 매트릭스([common-conventions.md](common-conventions.md), [error-catalog.md](error-catalog.md), [idempotency-matrix.md](idempotency-matrix.md))가 다른 패키지의 확정 없이는 닫을 수 없는 항목을 등록한다.
- B2/B5 병합 설계의 합의된 기술 결정은 통합했고 해당 의존은 재분류했다. B9(PARTIAL/REVIEW)·B3(DRAFT) 제안 정책은 확정 기준으로 승격하지 않으며, B5는 PARTIAL이라 실제 독립 폐쇄는 미입증이다. 잔여 기술 결정은 [remaining-technical-decisions.md](remaining-technical-decisions.md) RTD-01~10이다.
- 상태 분류: `CONFIRMED`(확정 결정·불변식으로 이미 닫힘, B4가 전제로 사용 가능) / `PROPOSED`(B4 제안, 통합 리뷰에서 확정) / `PENDING_DEPENDENCY`(담당 패키지 설계 확정 대기) / `PENDING_DECISION`(Owner 결정 대기, 관련 OD 연결).

## 1. Gate 1 이관 유지 항목

Gate 1 조건부 GO의 이관은 B4에서도 그대로 유지되며, B4 산출물이 이를 해소한 것으로 기록하지 않는다([phase2a/integration/gate-1-closure.md](../../phase2a/integration/gate-1-closure.md), [unresolved-register.md](../../phase2a/integration/unresolved-register.md) R-03/R-04).

| ID | 항목 | 상태 | 해소 조건·담당 |
|---|---|---|---|
| DEP-G1-01 | 크레딧 독립 폐쇄 미입증: 2A-04 부분 충족. 결제 제거 후 크레딧 전용 흐름이 닫힘을 증거로 확인하지 못했고 `v12_payments` 도달 등 차단 지점이 특정돼 있다 | PENDING_DEPENDENCY | B5(2B-05) 원장 설계에서 독립 폐쇄 입증, B8(2B-08) baseline 객체 선별, C4(2C-04) 골격 검증으로 이관 유지. B4의 예치·반환·몰수 계약 표면은 이 입증을 전제하지 않는다 |
| DEP-G1-02 | 운영 UNKNOWN 5항목 owner 조회 미수행: 진행 중 결제/환불, PortOne 웹훅·스케줄러 등록, RM-15 외부 등록, 운영 mock/fixture, 배포 마이그레이션 적용 범위 | PENDING_DEPENDENCY | C1(2C-01) 프로비저닝 전, 8-4 구 환경 종료 전 조회 선행. 신규 프로비저닝과 기존 환경 종료·삭제는 OD-23 채택과 별개의 미승인 사항이다 |

## 2. B2 (2B-02 상태머신·동시성) 의존

| ID | 항목 | 상태 | B4 영향·해소 조건 |
|---|---|---|---|
| DEP-B2-01 | 도메인별 상태 전이표와 불법 전이 차단 설계 | PROPOSED | 액션별 허용 상태는 B2 전이표로 통합했다(아래 [통합] 참조) [통합] B2 전이표 TR-01~51을 카탈로그 전이·INV 참조에 통합했다. 정책 자리 전이는 PD 결정 전 활성화하지 않는다 |
| DEP-B2-02 | 동시성 직렬화 지점: 팀 상한 동시 확정, 동일 사용자 두 팀 동시 약속 확정, 조건 수정·매칭 시작 동시 발생, 투표 마감·배정 경합 | PROPOSED | [idempotency-matrix.md](idempotency-matrix.md) IDEM-02/04/06/07/10의 경합 기대 결과는 계약 요구이며, lock 순서·isolation은 B2 설계로 통합했고 Codex 최종 검증이 남아 있다 [통합] B2 직렬화 설계(C01~C18)를 공통 트랜잭션 계약으로 통합했다. 실행 경합 테스트는 구현 단계 NOT_RUN이다 |
| DEP-B2-03 | Team 해체 파급: 진행 중 라운드 종료 처리, 기존 Group 접근 권한, 해체와 Group·예치 보존의 전이 설계 | PENDING_DECISION | IDEM-03의 원자성 범위와 해체 후 오류 응답(`INVALID_STATE`/`ACCESS_REVOKED` 구분)은 B2 확정 후 정합화한다. 자동 만료 없음·일방 해체·성립 Group/약속/예치 비무효화(Q3, INV-12/26)는 CONFIRMED 전제다 [통합] 해체 독립성·보존 전이는 통합했다. 라운드 후처리(PD-02)와 해체 후 Group 접근(PD-03)은 Owner 결정 대기다 |
| DEP-B2-04 | 72시간 기한 경합: 만료 전이와 마지막 동의·예치의 원자적 판정 | PROPOSED | 판정 시점과 경합 결과는 B2/B5 공동 설계로 통합했다. 기산점(Group 생성)과 성립 조건(Q5, INV-13/14)은 CONFIRMED 전제다 [통합] 72시간 기한과 마지막 동의·예치의 단일 트랜잭션 판정을 통합했다. 경계 구간 제안은 Owner 승인 전 확정하지 않는다 |
| DEP-B2-05 | 일정 충돌 판정 세부: 중복 판정 시간 범위, 이동 시간 고려, 동시 요청 직렬화 | PENDING_DECISION | `SCHEDULE_CONFLICT`의 details 범위와 판정 기준은 B2 확정 후 구체화한다. 동일 사용자 약속 시간 중복 방지 자체(Q1, INV-25)는 CONFIRMED 전제다. 판정 정책 수치는 OD-01 잔여다 [통합] 충돌 검사·예약 위치는 통합했다. 시간 범위·이동 여유·해제 범위는 PD-05/RTD-08 대기다 |
| DEP-B2-06 | 미선택자 만료·재초대·통지 시점, 기존 친구 팀 생성 UX·요청/수락 방식, disconnect와 팀 탈퇴 구분 | PENDING_DECISION | 초대 관련 오류(`INVITE_INVALID`/`INVITE_EXPIRED`/`ALREADY_SELECTED`)의 적용 경계가 달라질 수 있다. OD-02 잔여, Phase 4 전 결정 |
| DEP-B2-07 | 사전 취소·부분 참석·재약속·이의·예외 정책, 탈퇴 후 잔여 최소 인원·최종 종료 조건, 호감 철회·차단 상호작용 | PENDING_DECISION | 약속·체크인·호감 계약의 상태와 오류가 추가될 수 있다. OD-10 잔여, B2/B5 정책안 후 Owner 결정 |
| DEP-B2-08 | 조건 만료·시간대 해석, 팀 프로필 저장소 형태 | PENDING_DECISION | [common-conventions.md](common-conventions.md) §4의 일정 시간대 해석이 이에 종속된다. OD-09 잔여 |

## 3. B5 (2B-05 크레딧 원장) 의존

| ID | 항목 | 상태 | B4 영향·해소 조건 |
|---|---|---|---|
| DEP-B5-01 | 원장 구조: 계정·분개·dedupe·잔액 도출 방식 | PROPOSED | dedupe scope와 canonical operation은 B5 설계로 통합했고 Codex 최종 검증이 남아 있다. 잔액=분개 합, 음수 불가(INV-16)는 CONFIRMED 전제다 [통합] append-only 원장·signed delta·동기 projection·canonical operation을 통합했다. B5 PARTIAL이며 구현 검증은 NOT_RUN이다 |
| DEP-B5-02 | 예치 원자성과 부분 예치 방지, 잔액 부족 시 약속 미성립 처리 방식 | PROPOSED | 발생 시점과 원자성 범위는 B5 설계로 통합했다. 예치 실패·잔액 부족 시 미성립(Q5, INV-14/15)은 CONFIRMED 전제다 [통합] APPT-02/CREDIT-02 단일 트랜잭션과 전체 rollback을 통합했다. CREDIT-02는 내부 batch다 |
| DEP-B5-03 | 반환·몰수·취소 정산: 정상 참석 반환, 노쇼 확정 몰수, 사전 취소·부분 참석 시 처리, 이의 처리 순서 | PENDING_DECISION | IDEM-12/13의 상호 배타와 재실행 안전성은 계약 요구이며 판정 연결은 B5가 확정한다. 반환/몰수 원칙(Q7)은 CONFIRMED, 취소·부분 참석·몰수금 귀속·보상 수치는 OD-04/OD-10 PENDING_DECISION이다 [통합] 반환·몰수 상호 배타와 durable intent는 통합했다. 취소·부분 참석·귀속·수치는 B5-PD/OD-04 대기다 |
| DEP-B5-04 | 중복 정산 방지: 재탐색 비용 차감(C-57), 크레딧 획득 이벤트(C-68) dedupe와 일일 상한의 복수 팀 합산 | PROPOSED | dedupe 키 어휘는 B5 설계로 통합해 카탈로그와 대조했다. 수치는 OD-04 잔여로 계약에 하드코딩하지 않는다 [통합] rematch/grant canonical operation과 상한 합산 원칙을 통합했다. 수치는 OD-04 대기로 하드코딩하지 않는다 |
| DEP-B5-05 | 크레딧 독립 폐쇄 입증 (Gate 1 이관 DEP-G1-01과 동일 사안의 B5 측 항목) | PENDING_DEPENDENCY | B5/B8/C4에서 입증 전까지 B4는 크레딧 계약이 결제 객체와 무관함을 단정하지 않는다. 현금 결제 분리(INV-17)는 요구사항으로 CONFIRMED다 |

## 4. B9 (2B-09 개인정보·보존) 의존

| ID | 항목 | 상태 | B4 영향·해소 조건 |
|---|---|---|---|
| DEP-B9-01 | 관계별 공개 필드 표: 본인/팀원/후보/그룹원/종료 그룹 기존 구성원/Friendship/차단·신고 관계별 DTO 투영 범위, 타인 자격·상한·잔액 상태의 안내 공개 범위 | PENDING_DEPENDENCY | PR #70 B9 disclosure-matrix(PARTIAL/REVIEW)를 관련 API의 관계 인가·응답 스키마에 증분 연결했다. 제안 셀(동일 Team·Group 사진 공개 등)과 ? 셀(기본정보 항목별 범위, Friendship 공개 범위, AI 사진)은 확정으로 승격하지 않으며 B9 후속·Owner 결정 후 구체화한다. 실제 프로필 사진만 인가 후보에게 공개·인증 원본 비공개(Q8, INV-10)는 CONFIRMED 전제다 |
| DEP-B9-02 | 접근 철회 표면: Group 종료 후 채팅·Moment 차단 범위, 후보 관계 종료 후 사진 접근, 존재 비노출(`RESOURCE_NOT_FOUND` vs `FORBIDDEN`) 정책 | PENDING_DEPENDENCY | PR #70 증분으로 후보 관계 종료·Team 해체·Group 종료/탈퇴·차단/신고·계정 삭제 후 접근의 오류 표면(`ACCESS_REVOKED`/`RESOURCE_NOT_FOUND`/`CANDIDATE_RELATION_REQUIRED`)을 계약별 명시했다. 액션별 최종 선택과 캐시·realtime·URL 철회 집행은 B3 최종 설계(PSD-01/04) 후 정합화한다. 종료 후 접근 차단 원칙(Q10, INV-29)은 CONFIRMED 전제이고 Group 탈퇴 차단은 B9 제안이다 |
| DEP-B9-03 | 보존·삭제: 유형별 보존 기간, 필수 보존 범위, 계정 삭제 cascade와 공유 데이터 처리, 접근 차단과 물리적 삭제의 구분 집행 | PENDING_DECISION | 삭제된 리소스의 오류 응답과 IDEM-16의 원자성 범위가 종속된다. OD-13/OD-14 잔여, 기간·범위는 출시 전 검토로 확정하며 B4는 수치를 박지 않는다 |
| DEP-B9-04 | 후보 사진 정책 잔여: AI 생성 사진 공개 정책, 사진 외 항목별 공개 범위 | PENDING_DECISION | 후보 DTO 필드 구성이 종속된다. 공개 범위 동의 독립 필수 항목(R1 Q2-A)과 후보 사진 공개 기본값 ON·OFF 시 매칭 시작 불가(R1 Q3-A, 2026-12-21)는 확정 입력이며, AI·사진 외 항목은 OD-07 잔여, Phase 3 전 결정 |
| DEP-B9-05 | GPS 세부: 원본 일시 보존·처리 기간, 위치 정확도 기준, 이의제기 증빙 범위 | PENDING_DECISION | 체크인 계약(C-31)의 요청·응답 필드와 판정 오류가 종속된다. 지역 단위 매칭·원본 영구 보존 금지(Q9, INV-28)는 CONFIRMED 전제, 세부는 OD-08 잔여다 |

## 5. B3 (2B-04 보안 경계) 의존

B3 최종 기술 설계는 B4 완료 이후 Codex가 수행한다. 아래 항목은 B4가 골격만 제시하고 최종 확정을 B3에 넘기는 의존이다.

| ID | 항목 | 상태 | B4 영향·해소 조건 |
|---|---|---|---|
| DEP-B3-01 | 최종 인증·인가 모델: JWT 클레임, 등급·계정 상태·관계 인가의 객체별 경계, anon 표면 최종 목록과 rate-limit/열거 방어 | PENDING_DEPENDENCY | [common-conventions.md](common-conventions.md) §1의 등급 표기는 [03 §2](../../03_TARGET_ARCHITECTURE.md) 전제이며, 객체별 경계는 B3 권한 매트릭스 확정 후 대조한다. JWT Bearer+서버 검증, App Attest 제외(D-11)는 CONFIRMED 전제다 |
| DEP-B3-02 | RLS/RPC 보안과 오류 transport 구현: PostgREST 예외 표현(SQLSTATE 매핑 포함), definer RPC 내부 검사, RLS deny-by-default 집행 | PENDING_DEPENDENCY | [error-catalog.md](error-catalog.md) §2의 transport 표현은 PROPOSED이며 B3/Codex 검증으로 확정한다 |
| DEP-B3-03 | 존재 비노출 정책의 인가 집행: 권한 없음과 없음의 응답 구분, 열거 방어 | PENDING_DEPENDENCY | DEP-B9-02와 공동. 확정 전 워크스트림 B는 액션별 선택을 표시만 한다 |
| DEP-B3-04 | 운영자·worker 권한: aal2 운영 계약 범위, worker secret 인증 방식, 비동기 작업 실행 구조의 권한 경계 | PENDING_DEPENDENCY | `ADMIN_REQUIRED` 적용 범위와 [common-conventions.md](common-conventions.md) §12의 작업 조회 표면이 종속된다. 운영 지표 RPC 권한은 OD-22 OPEN으로 PENDING_DECISION을 병행한다 |
| DEP-B3-05 | signed URL 정책: 발급 조건, 만료, 후보 관계 종료 후 기존 URL 잔존 접근 처리(PSD-04) | PENDING_DEPENDENCY | PR #70 증분으로 부여·철회 조건(철회는 제안)과 오류 표면·재발급 조건까지만 고정하고 만료·재검사·무효화 방식은 PSD-04로 남겼다. 인증 원본/공개 사진 분리(Q8)는 CONFIRMED 전제다 |
| DEP-B3-06 | PASS·얼굴 확인 잔여: 수행 시점·순서·유효 기간, PASS 중복 계정, PASS↔계정 전화번호 불일치, 미성년 계정 상태 | PENDING_DECISION | `PASS_REQUIRED`/`FACE_VERIFICATION_REQUIRED`/`FACE_REVIEW_PENDING`의 상태 전이와 details가 종속된다. OD-03 잔여, Phase 3 전 결정 |
| DEP-B3-07 | 안전 관계 전파 범위: 차단·신고의 도메인별 단절 범위와 RESOLVED 신고의 영구 단절 의도 | PENDING_DECISION | `BLOCKED_RELATION` 적용 범위가 종속된다. INV-24에 따라 확정 전 임의 확대하지 않는다 |
| DEP-B3-08 | 클라이언트 최소 버전 게이트 강제 방식, 웹 계약 공유 방식과 웹 투표 허용 | PENDING_DEPENDENCY | [common-conventions.md](common-conventions.md) §7·§13이 종속된다. 웹 투표는 OD-19 하위 PENDING_DECISION(결정 전 기본값: 가입·체험·초대까지)이며 2B-07/B7에서 확정한다 |

## 6. B4 내부 제안 (통합 리뷰 확정 대상)

| ID | 항목 | 상태 | 비고 |
|---|---|---|---|
| DEP-B4-01 | 오류 코드 신설분 명칭: 정본 신설분 `FORBIDDEN`, `FACE_VERIFICATION_REQUIRED`, `DUPLICATE_TEAM`, `INVITE_INVALID`, `APPROVAL_INCOMPLETE`, `SCHEDULE_CONFLICT`, `APPOINTMENT_DEADLINE_EXCEEDED`, `DUPLICATE_REQUEST`, `IDEMPOTENCY_KEY_CONFLICT`, `RESOURCE_NOT_FOUND`, `ACCESS_REVOKED`, `CANDIDATE_RELATION_REQUIRED`와 [error-catalog.md](error-catalog.md) §6 확장 코드 43종 | PROPOSED | 동의어 7종 41건은 정본 명칭으로 정규화 완료. [03 §4.1](../../03_TARGET_ARCHITECTURE.md) 기존 명칭 승계분은 CONFIRMED 전제로 취급하고, 신설분·확장 코드는 통합 리뷰에서 확정한다 |
| DEP-B4-02 | 멱등 키 운반 방식(헤더 vs 본문 필드), 키 보존 기간, 진행 중 중복 요청 응답 방식(대기 vs `DUPLICATE_REQUEST`) | PROPOSED | [common-conventions.md](common-conventions.md) §14, [idempotency-matrix.md](idempotency-matrix.md) §1 |
| DEP-B4-03 | 성공 응답 무래퍼, 목록 cursor 구조, nullable/optional 규칙, `snake_case` 필드명 | PROPOSED | [common-conventions.md](common-conventions.md) §2·§3·§5·§6 |

## 7. PR #70 PSD-01~12 연결 (B9 PARTIAL/REVIEW · B3 DRAFT)

PR #70 병합 산출물 `phase2b/security/pending-security-decisions.md`의 PSD-01~12를 B4 계약에 연결한다. B9는 PARTIAL/REVIEW, B3는 DRAFT이며 아래 항목이 닫히기 전 B9 COMPLETE·B3 COMPLETE·Gate 2 GO를 선언하지 않는다. 제안 정책은 확정 계약으로 승격하지 않았다.

| ID | PSD 항목 | 상태 | B4 연결·영향 계약 |
|---|---|---|---|
| DEP-PSD-01 | PSD-01 최종 RLS 정책·객체별 grant | PENDING_DEPENDENCY | 존재 비노출 최종 선택(`RESOURCE_NOT_FOUND` vs `FORBIDDEN`)과 관계 인가 집행. 전 관계 스코프 API, DEP-B3-01/02/03·DEP-B9-01/02와 공동 |
| DEP-PSD-02 | PSD-02 최종 JWT 계약(claim·만료·회전·계정 상태 연동) | PENDING_DEPENDENCY | IDN-01~04 세션·capability 표면. D-11 방향은 CONFIRMED 전제, 세부만 미결정 |
| DEP-PSD-03 | PSD-03 worker 인증·secret 범위·회전 | PENDING_DEPENDENCY | OPS-07/09/10 `WORKER_UNAUTHORIZED` 표면과 worker 최소 권한(◐). DEP-B3-04와 공동 |
| DEP-PSD-04 | PSD-04 서명 URL 만료·관계 종료 후 무효화 방식 | PENDING_DEPENDENCY | MATCH-03·IDN-13·GROUP-05. 부여·철회 조건(철회는 제안)과 오류 표면·재발급 조건까지만 고정, 방식은 미확정. DEP-B3-05와 공동 |
| DEP-PSD-05 | PSD-05 OD-22 운영 지표 RPC 권한 | PENDING_DECISION | OPS-01/12. 최소 권한 정책안만 제시, 확정 금지. DEP-B3-04와 공동 |
| DEP-PSD-06 | PSD-06 제한·미성년·삭제 대기 계정 행위 범위 | PENDING_DECISION(부분 해소) | R1 Q6-B(2026-12-21)로 상태 안내+일반 기능 거부+안전한 탈퇴 요청 경로와 요청/물리 삭제 구분은 확정 입력이다. 세부 상태 전이·취소·유예는 미결정. IDN-10/24, PRIV-01/02, `ACCOUNT_RESTRICTED`/`MINOR_ACCOUNT` 표면. DEP-B3-06과 공동 |
| DEP-PSD-07 | PSD-07 OTP·초대 rate-limit 수치와 열거 방지 응답 | PENDING_DECISION | IDN-02/03, TEAM-01~05, SAFETY-04. 응답 균일성·시도 제한 자리만 반영, 수치 미기재(T-08/T-10) |
| DEP-PSD-08 | PSD-08 체크인 정확도 기준·스푸핑 방어 수준 | PENDING_DECISION | APPT-04 체크인 오류 표면. Q9 원칙은 CONFIRMED 전제, 수치 미기재. DEP-B9-05와 공동 |
| DEP-PSD-09 | PSD-09 차단·신고 전파 의도(INV-24) | PENDING_DECISION | SAFETY-01~03, MATCH-02/03, GROUP-02/03, TEAM-04/07/13, AFFIN-01. 임의 확대 금지. DEP-B3-07과 공동 |
| DEP-PSD-10 | PSD-10 AI 사진 공개·접근 정책 | PENDING_DECISION | IDN-18, MATCH-02/03. 후보 자동 공개 금지 제안 유지, 기본 미포함·미발급. DEP-B9-04와 공동 |
| DEP-PSD-11 | PSD-11 보존 기간·필수 보존 범위와 삭제 잔존 처리 | PENDING_DECISION | GROUP-01~07, PRIV-01/02/04, OPS-10, CREDIT-01~06. Q10 원칙은 CONFIRMED 전제, 기간·범위 수치 미기재. DEP-B9-03과 공동 |
| DEP-PSD-12 | PSD-12 PASS 이전 권한 정책 재논의 여부 | PENDING_DECISION | Formation 계약(IDN-07, TEAM-01/02/04/07, COND-01/03)의 `user` 등급 전제. 현행 OD-03 기준으로 설계하고 재논의 시 재검토 |

## 8. 상태 분포

| 상태 | 건수 | ID |
|---|---|---|
| CONFIRMED | 0 | — (B2/B5 설계 통합분은 Codex 최종 검증 전이라 PROPOSED로 둔다) |
| PROPOSED | 9 | DEP-B2-01, DEP-B2-02, DEP-B2-04, DEP-B5-01, DEP-B5-02, DEP-B5-04, DEP-B4-01~03 |
| PENDING_DEPENDENCY | 15 | DEP-G1-01~02, DEP-B5-05, DEP-B9-01~02, DEP-B3-01~05, DEP-B3-08, DEP-PSD-01~04 |
| PENDING_DECISION | 19 | DEP-B2-03, DEP-B2-05~08, DEP-B5-03, DEP-B9-03~05, DEP-B3-06~07, DEP-PSD-05~12 |

합계 43건. B2/B5 통합으로 설계 의존 9건을 재분류했고(§9), DEP-G1-01/02와 PSD 연결은 유지한다. B2/B5 설계 통합분도 Codex 최종 검증 전에는 확정으로 올리지 않으며 구현·운영 검증은 별도 NOT_RUN이다.

## 9. B2/B5 통합 후 재분류와 B3/B6 의무

- 의존 총수는 43건으로 유지하되 B2/B5 설계 의존 9건을 재분류했다: PROPOSED 9건(B2/B5 설계 통합분 포함, Codex 최종 검증 전), CONFIRMED 0건, PENDING_DEPENDENCY 15건, PENDING_DECISION 19건. DEP-G1-01/02는 변경 없이 유지한다.
- B3 최종 설계 의무: 모든 writer가 account guard 직렬화에 참여하고 정렬된 잠금 순서를 지킬 것, 원장 행을 도메인 행보다 먼저 잠그지 않을 것, 외부 호출을 트랜잭션 밖으로 분리할 것, 안전 관계 writer(SAFETY-01/04)도 guard 동기화에 참여할 것, 로그·receipt·오류 응답에서 민감정보를 제거할 것, account guard tombstone 형태를 B9와 합의할 것.
- B6 worker 의무: claim/lease를 업무 트랜잭션과 분리하고 commit 후 ack할 것, durable intent만으로 정산을 소비하고 queue payload로 방향을 결정하지 않을 것, 중복 전달·stale intent를 no-op으로 수렴할 것, worker 최소 권한과 secret 회전을 PSD-03으로 확정할 것, lease·backoff·경보 수치를 RTD-06으로 확정할 것.
- Codex 잔여 기술 결정은 RTD-01~10이며, Owner 정책(PD-01~10, B5-PD-01~11)과 구분한다.

## Q11~Q13 의존 갱신
DEP-B2-04 SUPERSEDED(4인 동의·72h). DEP-B2-01/02/03/05/07/08 및 DEP-B5-02/03/04는 공동 START/VOTE/ASSIGN/END에서 기술 경계 설계 처리; 정책·실제 검증은 남음. DEP-B9-01/02/03, DEP-B3-01/03/07/08, DEP-B4-01, DEP-PSD-01/03/06/09/11은 RTD-03/05/06/07 및 PD에 따라 잔여. DEP-G1-01/02 변경 없음.
