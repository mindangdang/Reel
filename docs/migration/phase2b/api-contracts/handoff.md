# B4(2B-03) 인수인계 — B2/B5 통합 후

> **Q11~Q13 Delta (기준선 #75):** 이전 통합/제안의 충돌 항목은 역사 기록이며 현재 목표 계약은 [공동 경계](../state-concurrency/transaction-boundaries.md) 및 [RTD](../api-contracts/remaining-technical-decisions.md) 우선. 정책 미결정·실행 NOT_RUN·공식 Gate 유지.

- 기준선: `origin/main` `83f239e` (PR #73 B5 병합). 브랜치 `phase2b/api-contracts-integration`.
- 상태: **INTEGRATED / CODEX_REVIEW_PENDING**. 공식 B4 COMPLETE 선언이 아니며 Gate 2 GO를 선언하지 않는다. 병합은 Owner가 직접 수행한다.
- 패치 처리: 91건 중 APPLIED 75, ALREADY_SATISFIED 1, CONFLICT 3, PENDING_DEPENDENCY 4, PENDING_DECISION 5, OUT_OF_SCOPE 3. 상세는 [integration-patch-register.md](integration-patch-register.md).

## 다음 담당자별 인수 사항

- Codex(B4 최종): [codex-review.md](codex-review.md) REV-01~08 중 NEEDS_CODEX_REVIEW 항목(REV-02/06/07/08)과 [remaining-technical-decisions.md](remaining-technical-decisions.md) RTD-01~10 결정. 특히 실패 receipt·TTL, 오류 우선순위·HTTP status, 정수 직렬화, transport, worker 수치.
- B3 최종(2B-04, B4 이후): 객체별 RLS/RPC 권한표, JWT 세부, signed URL 방식(PSD-04), rate-limit 수치(PSD-07), 존재 비노출 범위, account guard tombstone. writer guard 참여·잠금 순서 의무는 [dependency-register.md](dependency-register.md) §9.
- B6(2B-06): queue·lease·backoff·ack 수치, worker 인증(PSD-03), 알림 컨텍스트 표, APNs fence.
- B7(2B-07): 웹 계약 공유 방식과 웹 투표 허용 여부(OD-19).
- B8/C4: 크레딧 독립 폐쇄 실제 증거(R-04/GAP-027/DEP-G1-01). B5는 PARTIAL이며 설계만으로 폐쇄를 선언하지 않는다.
- B9 기술 검토: 보존 기간·필수 범위(PSD-11), AI 사진(PSD-10), 삭제 worker·잔존 처리. B9는 PARTIAL/REVIEW 유지.
- B10 Gate 2: B1~B9 완료 후 판정한다. 이 통합본으로 GO를 선언하지 않는다.

## 정본 동기화 내역

- 03: §4.1에 합의된 트랜잭션·멱등·원장 계약을 반영했다. 오류 명칭 정본화는 Codex 검증 후 결정으로 유지한다.
- 05: B2/B5 설계 제출·B4 통합 상태와 후속 구현·검증 의무를 기록했다. 인수 기준 자체는 변경하지 않았다.
- 06: PR #70~73 병합과 패키지 상태를 실제 상태로 갱신했다. 이 PR의 통합본은 병합 전 제출 상태로 표기한다.
- B1 domain-model: handoff에 B2 전이·B5 원장 연결과 R-24 부분 진전(위치 확정 405/미확정 43, 응답 UNKNOWN 잔여 157)을 기록했다. INV-01~29 ID는 변경하지 않았다.
- 01과 Phase 2A 역사 산출물은 수정하지 않았다.

## 독립 검토 결과

- 별도 검토자가 P0 1건(다자 원자 실패 오류의 타인 잔액·일정·상한 노출), P1 6건(확정 표기 승격, 의존 상태 정의, COND-03 상태, 정책 자리 의미, APPT-02 실패 의미, patch_ids 연결), P2 6건을 지적했다.
- P0/P1 전건과 P2 중 문서 정합 항목을 반영하고 기계 검증을 재실행했다. 다자 실패는 본인 사유만 특화 코드, 타인 사유는 generic 코드로 투영한다. B2/B5 설계는 Codex 최종 검증 전 확정으로 표기하지 않는다.
- 이는 문서 검토이며 구현·provider·staging·실기기 검증이 아니다.

## 잔여 리스크·미수행 검증

- 운영 DB 적용 상태·대시보드 설정은 UNKNOWN 유지(Gate 1 운영 UNKNOWN 5건 이관, C1 프로비저닝 전·8-4 종료 전 조회 선행).
- 응답 UNKNOWN 잔여 157행과 세그먼트 위치 미확정 43행은 추측 확정하지 않았다(R-24 유지).
- 실제 provider/staging/실기기 검증과 DB 경합·실패 주입 테스트는 수행하지 않았다(NOT_RUN). 설계 검증(B2 C01~C18, B5 TX-01~16/V-01~20)을 구현 검증으로 대체하지 않는다.
- 수치 미결정(rate-limit, 보존 기간, 체크인 정확도, 크레딧 금액·상한)은 계약에 박지 않았다.
- B5 PARTIAL, B3 DRAFT, B9 PARTIAL/REVIEW 상태를 유지한다.

## 현재 인수인계 (#75 이후 Delta)
B2/B5 공동 경계와 B4 RTD 설계 반영; B5 PARTIAL, B4 REVIEW_PENDING(공식 COMPLETE 아님). B3: 모든 writer/guard·grants, 투표/예치 승인 인가, 현재 auth replay·worker 인증. B6: durable candidate notice/dispatch basis·lease/fence/ACK; B9: vote audience/approval/hold/예약 데이터 보존·PII 없는 tombstone. B8/C4: 새 entry Hold 및 END/ASSIGN/settlement roots 포함/제외·현금 경로 독립 폐쇄 실제 근거. [PD 준비 분류](../matching-policy-delta/pending-decisions.md), [QV](../state-concurrency/concurrency-test-matrix.md); Gate 1 DEP-G1-01/02, R-24 및 Gate 2 유지.
