# B4(2B-03) 워크스트림 C — 오류 카탈로그

> **Q11~Q13 Delta (기준선 #75):** 이전 통합/제안의 충돌 항목은 역사 기록이며 현재 목표 계약은 [공동 경계](../state-concurrency/transaction-boundaries.md) 및 [RTD](../api-contracts/remaining-technical-decisions.md) 우선. 정책 미결정·실행 NOT_RUN·공식 Gate 유지.

- 기준선: main `83f239e` (PR #73 B5 병합; PR #72 B2 통합). 상태 INTEGRATED / CODEX_REVIEW_PENDING. PR #70 산출물의 제안 정책을 확정 계약으로 승격하지 않는다. 공통 규약은 [common-conventions.md](common-conventions.md), 멱등성은 [idempotency-matrix.md](idempotency-matrix.md), 의존성은 [dependency-register.md](dependency-register.md)를 따른다.
- 이 카탈로그는 B4 워크스트림 B(API 카탈로그)가 액션별 오류를 참조할 때 쓰는 코드 명칭의 정본이다. 액션별 적용 코드는 워크스트림 B가 이 목록에서 선택하며, 새 코드가 필요하면 이 문서에 먼저 추가한다.

## 1. 코드 명칭 체계

- **[확정]** 서버는 구조화 오류 `{code, message, details?}`를 반환하고 클라이언트는 `code`로만 분기한다([03 §4.1](../../03_TARGET_ARCHITECTURE.md)). `message`는 내부 진단용이며 사용자 표시 문구는 클라이언트가 코드별로 소유한다([common-conventions.md](common-conventions.md) §9).
- **[제안]** 코드 명칭은 `UPPER_SNAKE_CASE`의 평면(flat) 네임스페이스를 쓴다. [03 §4.1](../../03_TARGET_ARCHITECTURE.md)이 이미 명명한 코드(`UNAUTHENTICATED`, `SESSION_EXPIRED`, `PASS_REQUIRED`, `FACE_REVIEW_PENDING`, `ADMIN_REQUIRED`, `ACCOUNT_RESTRICTED`, `REGISTRATION_INCOMPLETE`, `VALIDATION_FAILED`, `INVALID_STATE`, `VERSION_CONFLICT`, `ROUND_CLOSED`, `INVITE_EXPIRED`, `ALREADY_SELECTED`, `TEAM_LIMIT_REACHED`, `NOT_ELIGIBLE`, `BLOCKED_RELATION`, `INSUFFICIENT_CREDITS`, `RATE_LIMITED`, `INTERNAL`, `PROVIDER_UNAVAILABLE`, `ACTION_RETIRED`)는 명칭을 그대로 승계하고, 03이 "B4에서 확정"으로 남긴 얼굴 미완료·후보 관계 아님·동일 구성원 중복 팀·약속 기한 만료와 본 카탈로그 필수 상황의 부족분만 신설한다.
- **[제안]** 분류는 코드 접두사가 아니라 아래 카탈로그의 분류 열로 관리한다. 분류: 인증 / 권한·자격 / 검증 / 상태 충돌 / 상한·자원 / 멱등성 / 접근 / 제한 / 서버. 클라이언트 `AppError` 매핑([03 §3](../../03_TARGET_ARCHITECTURE.md))은 이 분류를 따른다.
- **[제안]** 하나의 거부 사유에는 하나의 코드만 쓴다. 복합 사유(예: PASS와 얼굴 확인 동시 미완료)는 대표 코드 하나에 `details.missing_items` 배열로 부족 항목을 열거한다. 게이트 판정의 단일 출처는 C-50 capability이며(INV-05/06), 오류 details의 부족 항목은 capability와 같은 어휘를 쓴다.
- **[제안]** HTTP 상태는 의미 기준으로 배정한다: 400 검증, 401 인증, 403 권한·자격, 404 존재 비노출, 409 상태 충돌, 410 소멸·만료·폐기, 422 의미상 처리 불가(잔액 부족, 멱등 키 충돌), 429 rate limit, 500 내부, 503 공급자 장애. transport별 실제 표현은 §2를 따른다.

## 2. Transport별 표현 차이

현행 오류 표면은 RPC P0001 한국어 메시지가 사실상 전부이고 Edge/FastAPI 본문 형식이 함수마다 다르다(Phase 2A 인벤토리 P1, [api-contracts/README.md](../../phase2a/api-contracts/README.md)). 목표 표현은 다음과 같으며, 구현 방식의 최종 확정은 B3/Codex 검증 대상이다(DEP-B3-02).

| Transport | 목표 표현 | 비고 |
|---|---|---|
| Supabase RPC (PostgREST) | RPC가 구조화 오류를 예외로 발생시키고, PostgREST 오류 본문(`code`/`message`/`details`/`hint`)에 카탈로그 코드와 details JSON을 실어 반환한다. HTTP 상태는 SQLSTATE 매핑으로 결정되므로, 카탈로그 HTTP 상태와 어긋나는 코드는 커스텀 SQLSTATE(예: PostgREST의 `PT<status>` 규약) 사용 여부를 B3/Codex가 검증해 확정한다 | **[제안]** 클라이언트 transport가 PostgREST 본문을 공통 오류 구조로 정규화한다. 한국어 메시지 문자열로 분기하는 현행 방식은 승계하지 않는다 |
| PostgREST 테이블/뷰 직접 접근 | 목표 아키텍처에서 클라이언트는 테이블을 직접 조회하지 않으므로([03 §2](../../03_TARGET_ARCHITECTURE.md)) 이 경로는 계약 표면에 없다. RLS 거부(42501 등)가 클라이언트에 도달하면 `FORBIDDEN`으로 정규화하고 계약 위반으로 로깅한다 | **[확정]** 직접 접근 경로 신설 금지 |
| Edge Functions | HTTP 상태 + 공통 오류 JSON 본문([common-conventions.md](common-conventions.md) §8)을 그대로 반환한다 | PASS·사진·APNs 등 서버 전용 작업(C-32 Bearer 경계) |
| Supabase Auth (GoTrue) | 공급자 오류 코드를 클라이언트 transport가 카탈로그 코드로 정규화한다(예: OTP 만료·오답 → `VALIDATION_FAILED` 또는 `UNAUTHENTICATED`, 발송 제한 → `RATE_LIMITED`) | **[제안]** 정규화 표는 Phase 3 슬라이스에서 확정 |
| Storage / 서명 URL | 발급 거부·만료 URL 접근은 `ACCESS_REVOKED` 또는 `RESOURCE_NOT_FOUND`로 정규화한다. 후보 관계 없음은 `CANDIDATE_RELATION_REQUIRED`, 관계 종료·철회 후 재발급 거부는 `ACCESS_REVOKED`, 존재 비노출 대상은 `RESOURCE_NOT_FOUND`다. 재발급은 인가 후보 관계가 현재 유효할 때만 허용한다. 이미 발급된 signed URL의 만료·관계 재검사·무효화 방식은 PSD-04 미결정이라 방식 확정 없이 오류 표면까지만 고정한다 | DEP-B3-05, DEP-B9-02, PSD-04 PENDING_DEPENDENCY |
| Realtime | invalidation 전용이므로 오류 코드를 운반하지 않는다. 재연결 시 상태 재조회로 복원한다 | **[확정]** [03 §2](../../03_TARGET_ARCHITECTURE.md) |

## 3. 필수 상황 17건과 코드 매핑

아래 표가 본 카탈로그의 필수 커버리지다. 각 행의 상세(재시도·사용자 메시지 원칙·관련 INV/OD)는 §4 카탈로그 표에 코드 단위로 기록한다.

| # | 상황 | 대표 코드 | 보조·구분 코드 |
|---|---|---|---|
| 1 | 인증 실패 | `UNAUTHENTICATED` | `SESSION_EXPIRED` |
| 2 | 권한 부족 | `FORBIDDEN` | `ADMIN_REQUIRED`, `REGISTRATION_INCOMPLETE`, `ACCOUNT_RESTRICTED` |
| 3 | PASS/얼굴 확인 미완료 | `PASS_REQUIRED`, `FACE_VERIFICATION_REQUIRED` | `FACE_REVIEW_PENDING`, `NOT_ELIGIBLE` |
| 4 | Team 최대 개수 초과 | `TEAM_LIMIT_REACHED` | — |
| 5 | 중복 Team | `DUPLICATE_TEAM` | — |
| 6 | 유효하지 않은 초대 | `INVITE_INVALID` | `INVITE_EXPIRED` |
| 7 | 조건 버전 불일치 | `VERSION_CONFLICT` | — |
| 8 | 승인 미완료 | `APPROVAL_INCOMPLETE` | — |
| 9 | 상태 전이 불가 | `INVALID_STATE` | `ROUND_CLOSED`, `ALREADY_SELECTED` |
| 10 | 일정 충돌 | `SCHEDULE_CONFLICT` | — |
| 11 | 약속 성립 기한 초과 | `APPOINTMENT_DEADLINE_EXCEEDED` | — |
| 12 | 크레딧 잔액 부족 | `INSUFFICIENT_CREDITS` | — |
| 13 | 중복 요청 | `DUPLICATE_REQUEST` | — |
| 14 | 멱등성 키 충돌 | `IDEMPOTENCY_KEY_CONFLICT` | — |
| 15 | 삭제/접근 철회 리소스 | `ACCESS_REVOKED`, `RESOURCE_NOT_FOUND` | `BLOCKED_RELATION`, `CANDIDATE_RELATION_REQUIRED` |
| 16 | rate limit | `RATE_LIMITED` | — |
| 17 | 일시적 공급자 장애 | `PROVIDER_UNAVAILABLE` | `INTERNAL` |

## 4. 오류 코드 카탈로그

재시도 열: `즉시` = 백오프 후 자동 재시도 가능, `조건부` = 상태 재조회·사용자 행동 후에만, `불가` = 동일 요청 재시도 무의미. 사용자 메시지 원칙은 문구 자체가 아니라 클라이언트가 지켜야 할 표시 규칙이다.

| 코드 | 분류 | HTTP | 재시도 | 발생 조건과 details | 사용자 메시지 원칙 | 관련 INV/OD·계약 |
|---|---|---|---|---|---|---|
| `UNAUTHENTICATED` | 인증 | 401 | 조건부 | 토큰 없음·위조·검증 실패. details 없음 | 로그인 화면으로 유도. 사유 세부는 노출하지 않음 | D-11, C-32 |
| `SESSION_EXPIRED` | 인증 | 401 | 조건부 | 토큰 만료이고 자동 갱신도 실패 | 재로그인 안내. 진행 중 입력은 보존 시도 | C-24 |
| `FORBIDDEN` | 권한·자격 | 403 | 불가 | 인증됐으나 해당 객체·행위에 대한 관계 인가 없음(비소속 팀 조회 등) | 일반 권한 안내. 객체 존재 여부는 정책에 따라 비노출(§5) | INV-10/29, B3 |
| `ADMIN_REQUIRED` | 권한·자격 | 403 | 불가 | 운영자(aal2) 전용 행위에 일반 계정 접근 | 일반 권한 안내 | C-36, OD-22 |
| `REGISTRATION_INCOMPLETE` | 권한·자격 | 403 | 조건부 | 가입 확정(C-12) 전 등급으로 `user` 계약 호출. details: `missing_items` | 가입 계속하기 흐름으로 유도 | INV-06, C-12/C-50 |
| `ACCOUNT_RESTRICTED` | 권한·자격 | 403 | 조건부 | 제한·미성년·삭제 유예 등 계정 상태로 행위 불가. details: `account_state` | 제한 사유 분류와 이의제기 경로(C-71) 안내. 세부 사정은 노출하지 않음 | C-50/C-71, OD-03/14 |
| `PASS_REQUIRED` | 권한·자격 | 403 | 조건부 | 매칭 참여 등 PASS 게이트 행위에서 본인 또는 팀원 PASS 미완료. details: `missing_items`(본인/팀원 구분은 B9 공개 범위 확정 후) | 본인 미완료면 PASS 진행 유도, 팀원 미완료면 일반화된 대기 안내 | INV-05, D-04, OD-03, C-04/C-20/C-50 |
| `FACE_VERIFICATION_REQUIRED` | 권한·자격 | 403 | 조건부 | 얼굴 확인 미완료 상태로 매칭 게이트 행위 시도. details: `missing_items` | 얼굴 확인 진행 유도. PASS 미완료와 구분해 안내 | INV-05, OD-03, C-05/C-50 |
| `FACE_REVIEW_PENDING` | 권한·자격 | 403 | 조건부 | 얼굴 확인이 운영자 검토 중이라 아직 자격 미충족 | 검토 중 상태와 예상 안내. 재시도 버튼 대신 상태 조회 유도 | OD-03, C-05/C-70 |
| `NOT_ELIGIBLE` | 권한·자격 | 403 | 조건부 | 자격 부족의 일반형. 구체 코드로 표현 가능한 경우는 구체 코드를 우선하고, 복합·기타 자격 부족에만 사용. details: `missing_items` 필수 | 부족 항목별 행동 유도 | INV-05/06, C-50 |
| `VALIDATION_FAILED` | 검증 | 400 | 불가 | 필드 형식·범위·필수값·알 수 없는 필드 등 입력 검증 실패. details: 필드별 사유 목록(개인정보 값 자체는 포함 금지) | 해당 입력 위치에 사유 표시 | C-02/C-11 등 |
| `TEAM_LIMIT_REACHED` | 상한·자원 | 409 | 조건부 | 팀 확정(C-14) 시 본인 또는 상대의 활성 팀이 상한 4 도달. details: `limit`, 본인/상대 구분은 B9 공개 범위 확정 후 | 본인 상한이면 팀 관리로 유도, 상대 상한이면 일반화된 안내 | INV-01, D-03, OD-02, C-14/C-51 |
| `DUPLICATE_TEAM` | 상태 충돌 | 409 | 불가 | 동일 구성원 쌍의 활성 팀이 이미 존재. details: 기존 `team_id`(본인 소속인 경우만) | 기존 팀으로 이동 유도 | INV-03, OD-02, C-14 |
| `INVITE_INVALID` | 상태 충돌 | 404 | 불가 | 초대 토큰이 존재하지 않음·위조·철회됨. anon 열거 방지를 위해 존재 여부를 구분하지 않음 | 유효하지 않은 초대 안내와 재발송 요청 유도 | Q2, OD-02, C-08/C-15 |
| `INVITE_EXPIRED` | 상태 충돌 | 410 | 조건부 | 유효한 초대이나 만료·소진됨. 미리보기(C-08)에서 상태 공개가 확정된 범위 내 details 허용 | 만료 안내와 새 초대 요청 유도 | OD-02, C-08/C-15/C-65 |
| `VERSION_CONFLICT` | 상태 충돌 | 409 | 조건부 | 승인·동의·시작 대상 버전이 현재 버전과 다름(조건 수정으로 승인 무효 등). details: `current_version` | 최신 내용 재확인 후 다시 승인하도록 유도. 자동 재시도 금지 | INV-07/08/14, Q4/Q5, C-20/C-29/C-53 |
| `APPROVAL_INCOMPLETE` | 상태 충돌 | 409 | 조건부 | 동일 버전 양쪽 승인(조건), 4인 동의(약속), 재탐색 양측 동의가 완료되지 않은 상태에서 시작·성립 시도. details: 승인 완료 수/필요 수(개인 식별 없이) | 누구의 승인을 기다리는지 관계 범위 내에서 안내 | INV-07/14, Q4/Q5, C-20/C-29/C-53 |
| `INVALID_STATE` | 상태 충돌 | 409 | 조건부 | 현재 상태에서 허용되지 않는 전이(해체된 팀 조작, 종료된 그룹 행위 등). details: `current_state` | 상태 재조회 후 현재 상태에 맞는 화면으로 복원 | INV-12/26/27, B2 전이표 |
| `ROUND_CLOSED` | 상태 충돌 | 409 | 불가 | 투표 마감·라운드 종료 후 제출·수정 시도 | 마감 안내와 결과/다음 라운드 유도 | C-55/C-56, OD-01 |
| `ALREADY_SELECTED` | 상태 충돌 | 409 | 불가 | 이미 선택·배정·응답이 확정된 대상에 대한 재행위(선택 완료된 수락자 재선택 등) | 이미 처리됐음을 안내하고 현재 상태 표시 | INV-20, C-14/C-15 |
| `SCHEDULE_CONFLICT` | 상태 충돌 | 409 | 조건부 | 동일 사용자의 오프라인 약속 시간 중복으로 약속 확정 불가. details: 충돌 약속의 시간 범위(본인 일정만) | 겹치는 본인 약속을 표시하고 시간 변경 유도. 타인 일정은 노출 금지 | INV-25, Q1, OD-01, C-29 |
| `APPOINTMENT_DEADLINE_EXCEEDED` | 상태 충돌 | 410 | 불가 | Group 생성 후 72시간 약속 성립 기한 경과 후 동의·예치·성립 시도 | 기한 경과와 그룹 종료 안내 | INV-13/14, Q5, OD-10, C-29/C-58 |
| `INSUFFICIENT_CREDITS` | 상한·자원 | 422 | 조건부 | 예치·재탐색 등 크레딧 차감 시 잔액 부족. details: `required`, `balance`(본인 잔액만) | 부족액과 획득 방법 안내. 타인 잔액 부족은 일반화된 미성립 안내 | INV-14/15/16, Q5/Q7, OD-04, C-30/C-41/C-57 |
| `DUPLICATE_REQUEST` | 멱등성 | 409 | 조건부 | 멱등 키 없는 중복 제출이거나, 도메인 dedupe 키 기준 이미 처리된 요청. details: 기존 결과 참조(가능한 경우) | 이미 처리됐음을 안내. 클라이언트는 결과 재조회로 복원 | [idempotency-matrix.md](idempotency-matrix.md) |
| `IDEMPOTENCY_KEY_CONFLICT` | 멱등성 | 422 | 불가 | 동일 멱등 키에 상이한 payload 재사용 | 사용자 표시 없이 클라이언트 버그로 로깅하고 일반 오류 표시 | [idempotency-matrix.md](idempotency-matrix.md) §2 |
| `RESOURCE_NOT_FOUND` | 접근 | 404 | 불가 | 존재하지 않거나 삭제된 리소스. 존재 비노출 정책 대상은 권한 없음도 이 코드로 응답 | 찾을 수 없음 안내 | INV-29, OD-13/14 |
| `ACCESS_REVOKED` | 접근 | 403 | 불가 | 관계 종료·Group 종료·차단 등으로 접근이 철회된 리소스(종료 그룹 채팅, 후보 관계 종료 후 사진 등) | 접근할 수 없게 됐음을 안내. 철회 사유 세부는 노출하지 않음 | INV-10/24/29, Q8/Q10, C-28/C-37/C-54 |
| `CANDIDATE_RELATION_REQUIRED` | 접근 | 403 | 불가 | 후보 관계가 없는 상태에서 후보 사진·프로필 접근 시도 | 일반 권한 안내. 후보 여부 자체를 확인해 주지 않음 | INV-10, Q8, OD-07, C-37/C-54 |
| `BLOCKED_RELATION` | 접근 | 403 | 불가 | 차단·신고 관계로 행위가 차단됨 | 차단 사실을 상대에게 확인해 주지 않는 일반 안내 | INV-09/24, C-34/C-39 |
| `RATE_LIMITED` | 제한 | 429 | 즉시 | 호출 빈도·발송 간격·일일 상한 초과. details: `retry_after_seconds` | 잠시 후 다시 시도 안내와 남은 시간 표시 | C-02/C-07, TD-020 |
| `PROVIDER_UNAVAILABLE` | 서버 | 503 | 즉시 | PASS·SMS·APNs·AI 등 외부 공급자 일시 장애 또는 설정 미비. details: `retry_after_seconds`(가능한 경우), 공급자 원문 오류 포함 금지 | 일시적 문제 안내와 재시도 유도 | C-04/C-60, OD-16 |
| `INTERNAL` | 서버 | 500 | 조건부 | 분류되지 않은 서버 내부 오류. details 없음, `request_id`로 추적 | 일반 오류 안내. 멱등 계약이면 재시도 유도 | — |
| `ACTION_RETIRED` | 상태 충돌 | 410 | 불가 | 폐기된 액션 호출(연락처 조회 C-06, 결제 계열 등) | 앱 업데이트 유도 | C-06, D-08, RM-39 |

## 5. 적용 원칙과 미결정

- **[제안]** 존재 비노출: 타인의 객체·후보 관계·차단 관계처럼 존재 자체가 개인정보인 경우 `FORBIDDEN` 대신 `RESOURCE_NOT_FOUND`로 응답하는 것을 기본 표면으로 두고, 액션별 최종 선택은 B3 최종 설계(PSD-01, DEP-B3-03/DEP-B9-02)에서 확정한다. PR #70 증분으로 후보 관계 종료·Team 해체·Group 종료/탈퇴·차단/신고·계정 삭제 후 접근은 `ACCESS_REVOKED`(철회 사실 안내 가능 범위) 또는 `RESOURCE_NOT_FOUND`(존재 비노출 대상)로 계약별 명시했으며, 철회 사유 세부와 차단·신고 사실은 상대에게 확인해 주지 않는다.
- **[제안]** 초대 열거(T-08)·OTP/초대 남용(T-10): 무효·철회·미존재·차단 대상 초대와 OTP 발송·확인 응답은 회원 여부를 추론할 수 없게 균일화하고, 시도 제한은 `RATE_LIMITED`/`OTP_RATE_LIMITED`/`OTP_ATTEMPTS_EXCEEDED`/`INVITE_LIMIT_EXCEEDED`/`INVITE_RESEND_TOO_SOON` 자리와 재시도 가능 시각으로만 표현한다. rate-limit 수치는 PSD-07 `PENDING_DECISION`이라 이 카탈로그에 박지 않는다.
- **[제안]** 자격·상한·잔액 오류의 details에서 본인 정보와 타인 정보를 구분한다. 타인의 PASS 상태·활성 팀 수·잔액은 details에 넣지 않는 것을 기본으로 하고, 팀 단위 안내에 필요한 최소 공개 범위는 B9가 확정한다(DEP-B9-01).
- **[제안]** 오류 코드는 추가만 허용하고 기존 코드의 의미 변경·삭제는 파괴적 변경으로 취급한다([common-conventions.md](common-conventions.md) §7). 알 수 없는 코드를 받은 클라이언트는 분류 기본값(일반 오류)으로 강등한다.
- **[의존]** 상태 전이 불가(`INVALID_STATE`)의 세부 코드 분리 여부(해체·종료·탈퇴 등)는 B2 전이표 확정 후 재검토한다(DEP-B2-01). 잔액 부족 시 약속 미성립 처리의 원자성·부분 예치 방지 방식은 B5가 확정한다(DEP-B5-02).

## 6. 확장 코드 (도메인 특화, PROPOSED)

§4 정본 33개로 표현할 수 없어 API 카탈로그(`api-catalog.json`)가 사용하는 도메인 특화 코드 43종이다. 전부 **[제안]**이며 명칭 확정은 통합 리뷰(DEP-B4-01) 대상이다. 재시도 열 의미는 §4와 같다.

| 코드 | HTTP | 재시도 | 의미·발생 조건 | 상태 |
|---|---|---|---|---|
| `AI_IDENTITY_REJECTED` | 422 | 불가 | AI 사진 동일성 판정에서 본인과 다른 인물로 판정돼 생성 거부(IDN-18). AI 사진 공개 정책은 PSD-10 미결정 | PROPOSED / DEP-B4-01 |
| `ALREADY_REGISTERED` | 409 | 조건부 | 이미 가입 확정된 계정의 가입 확정 재시도(IDN-07). 상태 재조회로 복원 | PROPOSED / DEP-B4-01 |
| `APPOINTMENT_VERSION_MISMATCH` | 409 | 조건부 | 동의 대상 약속 제안 버전이 최신 버전과 다름(APPT-02). `VERSION_CONFLICT`의 도메인 특화형 | PROPOSED / DEP-B4-01 |
| `CHAT_POLICY_VIOLATION` | 403 | 불가 | 채팅 정책 리비전 위반으로 메시지 전송 거부(GROUP-03) | PROPOSED / DEP-B4-01 |
| `CHECKIN_ACCURACY_INSUFFICIENT` | 422 | 조건부 | 체크인 위치 정확도가 판정 기준에 미달(APPT-04). 정확도 기준 수치는 PSD-08 미결정 | PROPOSED / DEP-B4-01 |
| `CHECKIN_OUT_OF_RANGE` | 422 | 조건부 | 체크인 위치가 약속 장소 허용 범위 밖(APPT-04). 원본 GPS는 응답·로그에 넣지 않음 | PROPOSED / DEP-B4-01 |
| `CHECKIN_WINDOW_CLOSED` | 409 | 불가 | 체크인 허용 시간 창 밖 제출(APPT-04) | PROPOSED / DEP-B4-01 |
| `CONDITION_NOT_BOTH_APPROVED` | 409 | 조건부 | 동일 버전 양쪽 승인이 완료되지 않은 조건으로 매칭 시작 시도(COND-04). deprecated alias — 사용 금지, 정본은 `APPROVAL_INCOMPLETE` (§8) | PROPOSED / DEP-B4-01 |
| `CONDITION_VERSION_MISMATCH` | 409 | 조건부 | 승인·시작 대상 조건 버전이 현재 버전과 다름(COND-03/04). `VERSION_CONFLICT`의 도메인 특화형 | PROPOSED / DEP-B4-01 |
| `CONSENT_VERSION_STALE` | 409 | 조건부 | 동의 대상 정책 버전이 현재 버전과 다름(IDN-06/07/19). 최신 버전 재동의 유도 | PROPOSED / DEP-B4-01 |
| `DEEPLINK_INVALID` | 400 | 불가 | 딥링크 형식·컨텍스트 ID가 유효하지 않음(IDN-27). 존재 비노출 대상은 `RESOURCE_NOT_FOUND` 병기 | PROPOSED / DEP-B4-01 |
| `DESTINATION_NOT_ALLOWED` | 403 | 불가 | 알림 목적지가 서버 허용목록에 없음(PUSH-03) | PROPOSED / DEP-B4-01 |
| `ESCROW_ALREADY_SETTLED` | 409 | 조건부 | 이미 반환·몰수 정산이 확정된 예치의 재정산 시도(CREDIT-03) | PROPOSED / DEP-B4-01 |
| `ESCROW_FAILED` | 422 | 조건부 | 예치 차감·성립 결합 처리 실패(APPT-02/CREDIT-02). 부분 예치 방지·원자성은 B5 의존 | PROPOSED / DEP-B4-01 |
| `FACE_REJECTED` | 403 | 조건부 | 얼굴 확인이 반려됨(IDN-12). 재제출 경로는 상태 조회로 안내 | PROPOSED / DEP-B4-01 |
| `HANDOFF_CODE_EXPIRED` | 410 | 조건부 | 웹→앱 핸드오프 코드 만료(IDN-26) | PROPOSED / DEP-B4-01 |
| `HANDOFF_CODE_INVALID` | 404 | 불가 | 핸드오프 코드 미존재·위조·재사용(IDN-26). 존재를 구분하지 않음 | PROPOSED / DEP-B4-01 |
| `IDENTITY_LINK_CONFLICT` | 409 | 불가 | 인증 수단 연결 시 신원 다이제스트 충돌(IDN-14). 병합 금지·심사 이관 | PROPOSED / DEP-B4-01 |
| `INVITE_ALREADY_RESPONDED` | 409 | 조건부 | 이미 수락·거절 응답이 확정된 초대의 재응답(TEAM-04) | PROPOSED / DEP-B4-01 |
| `INVITE_LIMIT_EXCEEDED` | 429 | 조건부 | 초대 발송 상한 초과(TEAM-02). 상한 수치는 PSD-07 미결정 | PROPOSED / DEP-B4-01 |
| `INVITE_RESEND_TOO_SOON` | 429 | 즉시 | 초대 재발송 간격 미경과(TEAM-02/05). 간격 수치는 PSD-07 미결정, 재시도 가능 시각 제공 | PROPOSED / DEP-B4-01 |
| `MEETING_NOT_CONFIRMED` | 409 | 조건부 | 만남 확인 전 호감 표시 시도(AFFIN-01) | PROPOSED / DEP-B4-01 |
| `MFA_REQUIRED` | 403 | 조건부 | 운영자 aal2 MFA 미충족(OPS-01) | PROPOSED / DEP-B4-01 |
| `MINOR_ACCOUNT` | 403 | 불가 | PASS 결과 미성년 판정(IDN-10). 계정 상태 세부는 PSD-06 미결정 | PROPOSED / DEP-B4-01 |
| `NOTIFICATION_CONTEXT_MISSING` | 422 | 불가 | 종류별 필수 team/round/group 컨텍스트 없는 알림 생성 거부(OPS-08, INV-22) | PROPOSED / DEP-B4-01 |
| `NOT_GROUP_MEMBER` | 403 | 불가 | 해당 Group 구성원이 아님. 존재 비노출 대상은 `RESOURCE_NOT_FOUND`, 종료·탈퇴 후 철회는 `ACCESS_REVOKED` 병기 | PROPOSED / DEP-B4-01 |
| `NOT_TEAM_MEMBER` | 403 | 불가 | 해당 Team 구성원이 아님. 존재 비노출 대상은 `RESOURCE_NOT_FOUND`, 해체 후 철회는 `ACCESS_REVOKED` 병기 | PROPOSED / DEP-B4-01 |
| `OTP_ATTEMPTS_EXCEEDED` | 429 | 조건부 | OTP 오답 시도 제한 초과(IDN-03). 제한 수치는 PSD-07 미결정 | PROPOSED / DEP-B4-01 |
| `OTP_EXPIRED` | 410 | 조건부 | OTP 코드 만료(IDN-03). 재발송 유도 | PROPOSED / DEP-B4-01 |
| `OTP_INVALID` | 400 | 조건부 | OTP 코드 불일치(IDN-03/15). 회원·가입 여부를 구분해 노출하지 않음 | PROPOSED / DEP-B4-01 |
| `OTP_RATE_LIMITED` | 429 | 즉시 | OTP 발송 빈도·상한 초과(IDN-02). 수치는 PSD-07 미결정 | PROPOSED / DEP-B4-01 |
| `PASS_IDENTITY_DUPLICATE` | 409 | 불가 | PASS 신원 다이제스트가 기존 계정과 중복(IDN-10/14). 상대 계정 정보 비노출 | PROPOSED / DEP-B4-01 |
| `PASS_PHONE_MISMATCH` | 422 | 조건부 | PASS 전화번호와 계정 전화번호 불일치(IDN-10/15). 처리 정책은 OD-03 잔여 | PROPOSED / DEP-B4-01 |
| `PASS_REVERIFY_REQUIRED` | 403 | 조건부 | 전화번호 변경 등으로 PASS 재검증 필요(IDN-15) | PROPOSED / DEP-B4-01 |
| `PASS_VERIFICATION_FAILED` | 422 | 조건부 | PASS 결과 검증 실패(IDN-10). 공급자 원문 오류 비노출 | PROPOSED / DEP-B4-01 |
| `PHOTO_REAUTH_REQUIRED` | 403 | 조건부 | 프로필 사진 변경에 따른 재인증 필요(IDN-17) | PROPOSED / DEP-B4-01 |
| `POLICY_NOT_DECIDED` | 409 | 불가 | 정책 미결정 자리의 행위 시도(APPT-06/CREDIT-04/AFFIN-04/PRIV-04/OPS-06/10/12). 임의 전이를 만들지 않는 자리 표시 코드 | PROPOSED / DEP-B4-01 |
| `PUSH_TOKEN_INVALID` | 422 | 조건부 | APNs 토큰 형식·환경 무효 또는 공급자 무효 판정(PUSH-01/OPS-07) | PROPOSED / DEP-B4-01 |
| `QUOTE_EXPIRED` | 410 | 조건부 | 재탐색 quote 만료(MATCH-07/CREDIT-05). 새 quote 조회 유도 | PROPOSED / DEP-B4-01 |
| `TEAMMATE_NOT_ELIGIBLE` | 403 | 조건부 | 팀원 자격(PASS·얼굴·제한) 미충족으로 매칭 시작 불가(COND-04). 팀원 부족 항목 세부 비노출 | PROPOSED / DEP-B4-01 |
| `VOTE_DEADLINE_PASSED` | 409 | 불가 | 투표 마감 경과 후 제출·수정(MATCH-04). `ROUND_CLOSED`와 병기 | PROPOSED / DEP-B4-01 |
| `WEBHOOK_SIGNATURE_INVALID` | 401 | 불가 | 공급자 웹훅 서명·재전송 검증 실패(OPS-11) | PROPOSED / DEP-B4-01 |
| `WORKER_UNAUTHORIZED` | 401 | 불가 | worker secret 인증 실패(OPS-07/09/10). 인증 방식은 PSD-03 미결정 | PROPOSED / DEP-B4-01 |

## 7. 정규화 기록 (PR #70 증분 통합)

카탈로그가 쓰던 74종 중 §4 정본 33개와 동의어인 7종 41건을 정본 명칭으로 치환했다.

| 동의어(폐기) | 정본 명칭 | 치환 건수 |
|---|---|---|
| `DUPLICATE_TEAM_PAIR` | `DUPLICATE_TEAM` | 2 |
| `NOT_CANDIDATE_RELATION` | `CANDIDATE_RELATION_REQUIRED` | 1 |
| `APPOINTMENT_DEADLINE_EXPIRED` | `APPOINTMENT_DEADLINE_EXCEEDED` | 3 |
| `NOT_FOUND` | `RESOURCE_NOT_FOUND` | 24 |
| `GROUP_ACCESS_REVOKED` | `ACCESS_REVOKED` | 9 |
| `PHOTO_ACCESS_DENIED` | `ACCESS_REVOKED` | 1 |
| `INVITE_NOT_FOUND` | `INVITE_INVALID` | 1 |

- 멱등성 `REQUIRED` API 56건 전건에 `DUPLICATE_REQUEST`·`IDEMPOTENCY_KEY_CONFLICT` 참조를 추가했다(112건).
- 조건 승인·매칭 시작 관련 API(COND-03, COND-04, APPT-02, MATCH-07, CREDIT-05)에 `APPROVAL_INCOMPLETE` 참조를 추가했다.
- 정규화 후 카탈로그 사용 코드는 73종(독립 검토 P1 반영 후 재계산)이며, 전건이 본 문서 §4·§6에 존재함을 기계 검증했다.

## 8. B2/B5 통합 검토 결과

- 정의 76종(정본 33 + 확장 43), 카탈로그 사용 73종으로 통합 전후 총수는 같다. 다만 내부 원장 계약(CREDIT-02/03/05/06)에서 클라이언트용 인증·rate-limit·키 충돌 코드를 제거하고, APPT-02/GROUP-06/COND-03 등에 `POLICY_NOT_DECIDED`·`ACCESS_REVOKED`·`INVALID_STATE` 적용을 추가했으므로 구성은 바뀌었다.
- 동의어 정리: `CONDITION_NOT_BOTH_APPROVED`는 `APPROVAL_INCOMPLETE`의, `VOTE_DEADLINE_PASSED`는 `ROUND_CLOSED`의 alias다. 코드 제거·의미 변경은 breaking이므로 정의는 유지하되 **사용 금지(deprecated alias)** 로 표시하고 신규 계약에서 쓰지 않는다. 활성 정의는 74종이다.
- `FORBIDDEN`은 정본 정의만 있고 카탈로그 미사용이다. 관계 특화 코드(`NOT_TEAM_MEMBER`, `NOT_GROUP_MEMBER`, `ACCESS_REVOKED`, `RESOURCE_NOT_FOUND`) 중 무엇을 외부에 투영할지는 B3 존재 비노출 정책(RTD-03) 결정 전 확정하지 않는다.
- 다자 원자 실패의 오류 투영: 호출자 본인의 잔액 부족·일정 충돌만 특화 코드(`INSUFFICIENT_CREDITS`/`SCHEDULE_CONFLICT`)로 알리고, 타 참여자 사유로 실패하면 대상자를 식별할 수 없는 generic `ESCROW_FAILED`로 투영한다(B5 공통 제안). 본인이 부족하지 않은데 `INSUFFICIENT_CREDITS`를 반환해 타인 부족을 드러내지 않는다. TEAM-07도 본인 상한만 `TEAM_LIMIT_REACHED`, 상대 상한은 generic `INVALID_STATE`로 투영한다. details에 타 참여자 잔액·일정·상한을 담지 않는다.
- `DUPLICATE_REQUEST`는 진행 중 중복 또는 저장된 결과 없는 도메인 dedupe에만 쓴다. 성공 replay는 오류가 아니라 원래 결과를 반환한다. 진행 중 중복의 대기/즉시 오류 선택은 RTD-02다.
- 버전 코드는 도메인 특화를 유지한다: 조건 `CONDITION_VERSION_MISMATCH`, 약속 `APPOINTMENT_VERSION_MISMATCH`, 그 외 CAS(투표·조건 편집·약속 제안)는 `VERSION_CONFLICT`.
- 우선순위 대분류는 형식·인증 → 현재 인가 → replay/hash → 시간/종료 → 버전 → 상태·정책 → 업무 제약으로 B2/B5가 합의했다. 동순위 세부와 HTTP status·SQLSTATE 매핑은 RTD-03으로 미확정이다.
- 개인정보: `INSUFFICIENT_CREDITS` details는 본인의 필요량·가용량만 담고, 타 참여자 부족 시 누구인지 특정하지 않는다. `SCHEDULE_CONFLICT`는 본인 일정 충돌 여부만 알리고 타 Group·시간을 노출하지 않는다. `TEAM_LIMIT_REACHED`는 본인 상한 안내만 담는다.
- retryable 분류는 transient(직렬화 실패·교착·잠금 시간 초과·공급자 일시 장애)와 definitive(인가·상태·정책·잔액)를 구분한다. definitive 오류의 receipt 저장 여부는 RTD-01 미합의다.

## Q11~Q13 현재 오류 계약
APPOINTMENT_DEADLINE_EXCEEDED RETIRED(역사 코드만). APPROVAL_INCOMPLETE: 조건/예치 승인; INSUFFICIENT_CREDITS: 시작에서는 balance_wait 성공 및 own reason만; ESCROW_FAILED: 원자 START/END 내부 실패; SCHEDULE_CONFLICT 내부 ASSIGN 또는 본인 조율 충돌; APPOINTMENT_VERSION_MISMATCH는 detail/attempt revision 입력에 한정; ROUND_CLOSED는 후보/entry 종료 또는 확정 후 수정. RTD-03 우선순위·비노출·status 적용. Persisted business error는 outer receipt commit 가능한 envelope, transient는 전체 rollback. POLICY_NOT_DECIDED 미승인 분기; 타인 사유는 generic INVALID_STATE 또는 RESOURCE_NOT_FOUND(인가 부재).