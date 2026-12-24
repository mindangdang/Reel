# P0-B 11. Open Decisions — 미해결 분류와 경계 조건

> 분류: `RESOLVED_TECHNICAL` / `OWNER_DECISION_REQUIRED` /
> `EXTERNAL_REVIEW_PENDING` / `BLOCKING_NOW` / `DEFERRED_WITH_BOUNDARY`.
> 어떤 항목도 임의로 APPROVED 처리하지 않았다.
> BLOCKING_NOW는 후속 구현을 차단하는 구체적 이유와 필요한 결정을 포함한다.

## 1. 경계 조건 8종 (착수 명세 지정)

### OD-B1. 당일 약속의 30분 환불 유예가 만남 시작과 겹치는 경우

- 상태: `RESOLVED_TECHNICAL` (정책 해석 제안, P0-C 기록 필요)
- 설계: 유예 종료 = `min(confirmed_at+30분, starts_at)` (04 §3.2).
  만남 시작 이후 취소는 참석·노쇼 판정 경로로 처리한다.
- 근거: PP-OD-03-S1의 취지는 확정 직후 번복 보호이며, 만남이
  시작된 뒤의 이탈은 노쇼 판정 영역이다.

### OD-B2. 결제 기한 1시간이 예정 만남 시작을 초과하는 경우

- 상태: `OWNER_DECISION_REQUIRED` (최소 리드타임 수치)
- 설계: payment_deadline은 만남 시작을 넘지 않게 캡한다 (04 §3.2).
  동의 완료 시점 잔여 시간이 최소 리드타임(제안 15분) 미만이면
  결제 창을 열지 않는다.
- 필요한 결정: 최소 리드타임 수치와, 캡으로 기한이 짧아진 경우의
  사용자 안내 문구. 스키마는 수치와 무관하게 수용 가능하다.
- 차단 범위: P3/P4 구현의 수치 확정만 차단. 구조 설계는 완료.

### OD-B3. AI 생성 사진 표시의 신뢰성과 실제 본인 사진 최소 요구

- 상태: `OWNER_DECISION_REQUIRED`
- 쟁점: AI 표시 메타데이터는 서버가 강제하지만(02 §3.4), 사용자가
  AI 사진을 실제 사진으로 등록하는 행위는 탐지 수단이 필요하다.
  실제 사진 최소 1장 요구 여부, AI 사진 비율 상한, 허위 등록 제재가
  정책 결정이다.
- 권장안: 실제 사진 1장 이상 필수, AI 사진은 추가만 허용, 허위
  등록은 신고·운영 심사 대상. 얼굴 확인 사진과의 대조는 인증
  원본 비공개 원칙과 충돌하므로 도입하지 않는다.
- 차단 범위: P2 탐색 표면의 사진 정책 확정. 스키마 수용 가능.

### OD-B4. 성별 필터의 팀 구성 단위와 상호 조건

- 상태: `OWNER_DECISION_REQUIRED` (단위 확정)
- 설계 기본안: Plan 단위 조건 + 상호 조건 + PASS 검증 성별만 입력
  (02 §3.2).
- 대안: 개인 단위 선호의 교집합. 팀원 간 선호 충돌 시 설명이 어렵다.
- 필요한 결정: 단위와 허용 구성 표현 방식.

### OD-B5. 실제 참석 확인 후 30분의 정확한 기준

- 상태: `OWNER_DECISION_REQUIRED` (기준 단위 확인)
- 설계 기본안: 쌍 기준 `max(양쪽 attended_at)+30분` (06 §3.1).
- 대안: 개인 기준, Meeting 기준. 각 대안의 문제는 06 §3.1 표 참조.
- 필요한 결정: 기준 단위와 호감 표시 마감 시점(제안 Meeting 종료
  후 7일).

### OD-B6. Group 유지 투표 기한과 미응답

- 상태: `OWNER_DECISION_REQUIRED` (기한 수치)
- 설계: 미응답은 유지 의사 없음, 기한 경과 시 해소 (07 §2).
  제안 기한 7일.
- 함께 결정: 불참자의 투표 자격, 탈퇴 시 Group 해소 여부.

### OD-B7. 피해팀 보상 및 몰수의 외부 검토

- 상태: `EXTERNAL_REVIEW_PENDING` + `BLOCKING_NOW` (지급 활성화 한정)
- 설계: payout_pending 보류, 몰수 귀속 확정 전이 비활성 (04 §6–7).
- 차단 이유: 현금 보관·몰수·지급의 법적 허용성을 가정할 수 없다.
  법률·PG 검토와 Owner 확정 전에는 지급 기능을 활성화할 수 없다.
  단, 결제·환불·기록 구조의 구현 자체는 fake provider로 진행 가능하다.

### OD-B8. 채팅·질문·호감 기록의 보존 및 삭제

- 상태: `OWNER_DECISION_REQUIRED` + B9 개인정보 검토 연동
- 쟁점: 채팅 종료 후 열람 허용 여부·기간, 질문·답변 보존 기간,
  호감 기록 보존, 신고 증거 보존 기간, 탈퇴 시 식별정보 삭제 범위.
- 설계: 접근 차단과 물리 삭제를 구분하고, 기간 수치는 설정값으로
  분리해 결정 후 마이그레이션 없이 적용 가능하게 한다.

## 2. 그 밖의 미해결 사항

| ID | 항목 | 분류 | 설계 수용 여부 / 필요한 결정 |
|---|---|---|---|
| OD-B9 | 신청 동의 기한 수치, 거절 후 재신청 쿨다운, 거절·만료 구분 노출 | OWNER_DECISION_REQUIRED | 스키마 수용 가능. 수치·노출 정책 결정 필요 (02 §4) |
| OD-B10 | 취소 단위(개인 vs 팀), 무료 취소 남용 방지 | OWNER_DECISION_REQUIRED | 개인 취소 기록으로 수용. 정책 결정 필요 (04 §5) |
| OD-B11 | 귀책 심사 기한·미응답 처리, 이의제기 기간 | OWNER_DECISION_REQUIRED | 상태 기계 수용 가능. 수치 결정 필요 |
| OD-B12 | 지각·조기 이탈 판정 기준, 체크인 창·반경·정확도 수치 | OWNER_DECISION_REQUIRED (수치) | evidence 기록으로 수용. P6 전 확정 |
| OD-B13 | 질문 쿼터 복원 여부, 답변 수정 허용, 연락처 패턴 검사 강도 | OWNER_DECISION_REQUIRED | 기본안 제시 (05 §2). 정책 확인 필요 |
| OD-B14 | 호감 철회 허용 범위, 애프터 재신청·만료 기한 | OWNER_DECISION_REQUIRED | 상태 전이로 수용 (06 §3–4) |
| OD-B15 | Friendship·개인 채팅 유지 기간, 재만남 제안 만료, 면제 Meeting 반복 노쇼 제재 | OWNER_DECISION_REQUIRED | 기본안 제시 (06 §4, 07 §3) |
| OD-B16 | 취향 메타데이터 항목 집합과 추천 입력 사용 | OWNER_DECISION_REQUIRED | 항목 확정 전 랭킹 입력에서 제외 가능하게 설계 |
| OD-B17 | PG 선정·계약·수수료 부담, 현금 보관 형태 | EXTERNAL_REVIEW_PENDING | 포트 설계 완료. 선정은 별도 승인 (P8) |
| OD-B18 | SAFE-R2D-08, INV-R2A-01/02 | BLOCKING_NOW (기존 지위 유지) | 실 SMS 활성화와 Gate 2 주장을 차단. P0-B 설계와 무관하게 유지 |
| OD-B19 | RTD-02 receipt/journal TTL | DEFERRED_WITH_BOUNDARY | Gate 수준 결정. TTL 확정 전 임의 만료·새 키 재실행 금지 원칙 유지 |
| OD-B20 | OD-11 AI 공급자, OD-15 언어, C-69 Kakao 교통 | DEFERRED_WITH_BOUNDARY | 기존 경계 유지. P2 추천은 AI가 아님 |
| OD-B21 | R-04/GAP-027 명제 재정의 | DEFERRED_WITH_BOUNDARY | P0-C에서 새 명제 제안, 폐쇄 선언 아님 (p0-c-handoff) |
| OD-B22 | Plan 시간 구간 최소·최대 길이, 활동 자유 입력 규칙 | RESOLVED_TECHNICAL (P2 수치 확정) | 기존 조건 검증 규칙 승계 제안 |

## 3. PP-TD-01~16 처분

| ID | 처분 | 설계 위치 |
|---|---|---|
| PP-TD-01 | S1·S2 SUPERSEDE, S3~S7 MODIFY 재작성 | 03 §4–6 |
| PP-TD-02 | Plan 신규 Entity + 패턴 승계 (AD-02) | 01, 09 |
| PP-TD-03 | dedupe·동시 수락·성립 TX 범위 확정 | 02 §4, 03 §5, 08 |
| PP-TD-04 | 탐색 인가·사진 발급 계약 | 02 §3.4, 08 §3.3 |
| PP-TD-05 | 규칙 기반 랭킹, 입력 경계 확정 | 02 §3.3 |
| PP-TD-06 | 결제 포트·webhook·대사 구조 확정, PG 선정 분리 | 04 |
| PP-TD-07 | 참석 증거·판정 분리, 자동 몰수 금지 | 06 §2 |
| PP-TD-08 | 채팅 수명 서버 강제, 재사용 범위 | 05 §4, 09 |
| PP-TD-09 | 질문 쿼터·인가 구조 | 05 §2 |
| PP-TD-10 | 호감·애프터 상태 모델 | 06 §3–4 |
| PP-TD-11 | 알림 종류·공개 필드 | 08 §4 |
| PP-TD-12 | 차단 cascade/fence | 02 §4.4, 03 §6 |
| PP-TD-13 | journal·receipt 재사용, TTL은 OD-B19 | 08 §2, 09 |
| PP-TD-14 | 신규 계약 ID PP-C-* 신설, 구 ID supersede 기록은 P0-C | 08 §1 |
| PP-TD-15 | Baseline 재선별 원칙, 프로비저닝 경계 유지 | 09 §5 |
| PP-TD-16 | 검증 계층·상태 분리 유지 | 10 |

## 4. 기본안과 비활성 구분 (설계 검토 반영)

아래 기본안은 Owner 결정 전까지 `POLICY_NOT_DECIDED` 비활성이
원칙이며, 스키마·상태머신이 수용 가능하다는 뜻이지 구현 기본값으로
확정됐다는 뜻이 아니다. 예외는 fail-closed 안전 기본값뿐이다.

| 기본안 | 상태 |
|---|---|
| AI-only 탐색 노출 제외 | fail-closed 기본값으로 적용 (PP-OD-14 유지) |
| 쌍 기준 호감 활성화, 호감 마감 7일 | POLICY_NOT_DECIDED (OD-B5) |
| 질문 쿼터 미복원, 답변 수정 불가 | POLICY_NOT_DECIDED (OD-B13) |
| 취소 단위 개인 | POLICY_NOT_DECIDED (OD-B10) |
| 탈퇴 시 Group 해소, 거절 후 애프터 재신청 불가 | POLICY_NOT_DECIDED (OD-B14/B15) |
| 거절·만료 투영 | 결과만 공개는 승인 정책. 시점 구분 가능성은 명시 완료 |
| OD-B1 30분 유예의 만남 시작 캡 | RESOLVED_TECHNICAL에서 OWNER 확인으로 상향. 환불 권리를 좁히는 해석이기 때문이다 |
| OD-B2 결제 기한 캡·최소 리드타임 | OWNER 확인 (기존 분류 유지) |

추가 미해결 항목:

| ID | 항목 | 분류 |
|---|---|---|
| OD-B23 | 활성 신청 상한, consent_complete 대기 상한, 미결제 반복 처분, 같은 상대 반복 Meeting 제한 | OWNER_DECISION_REQUIRED |
| OD-B24 | auth_identity 계정당 연결 정책과 UNIQUE 제약, 사진 변경 재인증 연동, 공개 범위 재동의 | OWNER_DECISION_REQUIRED |
| OD-B25 | btree_gist 가용성 확인과 예약 배타성 fallback 확정 | BLOCKING_NOW (P3 착수 전). fallback은 동시성 설계 자체를 바꾸므로 P3 게이트 조건이다 |
