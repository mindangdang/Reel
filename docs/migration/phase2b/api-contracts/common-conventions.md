# B4(2B-03) 워크스트림 C — 공통 API 규약

> **Q11~Q13 Delta (기준선 #75):** 이전 통합/제안의 충돌 항목은 역사 기록이며 현재 목표 계약은 [공동 경계](../state-concurrency/transaction-boundaries.md) 및 [RTD](../api-contracts/remaining-technical-decisions.md) 우선. 정책 미결정·실행 NOT_RUN·공식 Gate 유지.

- 기준선: main `83f239e` (PR #73 B5 병합; PR #72 B2 통합). 상태 INTEGRATED / CODEX_REVIEW_PENDING. 입력 정본은 [01 제품 명세](../../01_PRODUCT_SPEC.md), [03 목표 아키텍처](../../03_TARGET_ARCHITECTURE.md)(특히 §2 권한 등급, §4 계약 매트릭스, §4.1 횡단 규칙), [B1 도메인 모델](../domain-model/domain-model.md)·[불변식 INV-01~29](../domain-model/invariants.md)·[결정 레지스터](../domain-model/decision-register.md)·[인수인계](../domain-model/handoff.md), [Phase 2A API 계약 인벤토리](../../phase2a/api-contracts/README.md)다.
- 이 문서는 SwiftUI 앱과 웹 표면이 공유하는 계약 규약의 골격이다. 액션별 요청/응답 상세는 각 Phase 슬라이스 첫 단계에서 확정한다([05 2B-03 인수 기준](../../05_MIGRATION_PLAN.md)).
- 표기: **[확정]**은 D-01~D-13, Q1~Q10, B1 불변식 등 이미 승인된 결정에서 도출되는 규약, **[제안]**은 기존 아키텍처와 호환되는 이 문서의 제안으로 B4 통합 리뷰에서 확정할 항목, **[의존]**은 B2/B3/B5/B9 또는 OD 결정 없이는 확정할 수 없어 [dependency-register.md](dependency-register.md)에 등록한 항목이다. PR #70 B9/B3 산출물은 PARTIAL/DRAFT·제안 표기를 존중해 증분 반영했고 제안 정책을 확정 기준으로 승격하지 않았다. B2/B5 병합 설계의 합의된 기술 결정은 §16에 통합했고, 미합의 선택은 [remaining-technical-decisions.md](remaining-technical-decisions.md)로 분리했다.
- 관련 문서: 오류 코드 체계는 [error-catalog.md](error-catalog.md), 상태 변경 멱등성은 [idempotency-matrix.md](idempotency-matrix.md), 미해결 의존성은 [dependency-register.md](dependency-register.md)를 따른다.

## 1. 인증 헤더와 JWT Bearer 원칙

- **[확정]** 네이티브 API 인증은 Supabase JWT Bearer + 서버 권한 검증이며 App Attest는 제외한다(D-11, C-32). 모든 인증 필요 호출은 `Authorization: Bearer <access_token>` 헤더를 사용하고, 서버는 토큰의 `sub`(사용자 UUID)를 행위자 식별의 유일한 출처로 삼는다. 요청 본문에 행위자 ID를 실어 보내도 서버는 이를 신뢰하지 않으며, 본문 ID와 토큰 주체가 다르면 권한 오류로 거부한다.
- **[확정]** 권한 등급은 `anon`(비인증) → `authenticated`(인증됐으나 가입 확정 C-12 전) → `user`(가입 확정)이며, 가입·PASS·얼굴 확인·매칭 자격 상태는 분리해 C-50 capability가 반환한다(INV-05/06). 매칭 참여 자격 `user+eligible`은 가입 확정+PASS 완료+얼굴 확인 완료+계정 제한 없음이다. 계약별 최소 등급은 [03 §4](../../03_TARGET_ARCHITECTURE.md) 표의 Auth 열을 따르고, 등급 부족 거부는 부족 항목을 구분하는 구조화 오류로 반환한다(§8, [error-catalog.md](error-catalog.md)).
- **[확정]** PASS 이전에도 가입·프로필 작성·초대·수락·팀 생성·조건 작성/승인은 허용되며(OD-03 결정), Formation 계약의 최소 등급은 `user`다. 이 정책은 추후 재논의할 수 있으나 현행 계약 골격은 이를 전제한다.
- **[확정]** 운영자는 MFA(aal2), 워커는 worker secret, 서버 내부 이벤트는 `internal`(클라이언트 호출 불가)로 구분한다. Origin 게이트는 웹 표면 전용으로 축소하고 네이티브 호출에 Origin을 요구하지 않는다(C-32).
- **[제안]** `apikey` 헤더(Supabase 게이트웨이 키)는 transport 계층이 일괄 주입하며 계약 본문에 노출하지 않는다. anon 계약은 명시적으로 열거된 표면(초대 미리보기 C-08, 웹 체험 C-61, 핸드오프 C-62 등)에 한정하고, anon 호출에는 rate-limit과 열거 방어를 적용한다(TD-020, 최종 경계는 B3).
- **[제안]** 토큰 만료 시 클라이언트는 1회 자동 갱신 후 원 요청을 재시도할 수 있으나, 상태 변경 요청의 재시도는 §11·[idempotency-matrix.md](idempotency-matrix.md)의 멱등 키 규칙을 따른다. 갱신 실패는 `SESSION_EXPIRED`로 표면화한다.
- **[의존]** 최종 JWT 클레임 구성, RLS/RPC 보안 경계, worker 인증 방식, 운영자 권한(OD-22)은 B3 최종 설계에서 확정한다(DEP-B3-01~04).

## 2. Request/Response 구조

- **[확정]** 계약 패키지의 스키마가 정본이며 Swift Codable DTO와 웹 타입은 거기서 생성·대조한다([03 §4.1·§4.2](../../03_TARGET_ARCHITECTURE.md)). 클라이언트는 테이블을 직접 조회하지 않고 RPC + invalidation 전용 realtime + 컬럼 grant 패턴을 따른다.
- **[제안]** 성공 응답은 액션별 DTO를 최상위에 그대로 반환한다(공통 `data` 래퍼를 강제하지 않음). 단, 목록 응답은 §5의 페이지 구조를, 비동기 작업 접수 응답은 §12의 작업 참조 구조를 따른다. 응답 DTO에는 이후 상태 조회·멱등 재시도에 필요한 식별자(생성된 `team_id`, 조건 `version`, 작업 ID 등)와 현재 상태 값을 포함해, 클라이언트가 성공 직후 별도 조회 없이 화면을 확정할 수 있게 한다.
- **[제안]** 요청 본문은 액션별 명명 필드만 허용한다. 알 수 없는 필드는 무시하지 않고 검증 오류(`VALIDATION_FAILED`)로 거부해 계약 드리프트를 조기에 드러낸다. 단, 하위 호환을 위해 추가된 선택 필드를 구버전 서버가 받는 경우는 §13의 버전 규칙을 따른다.
- **[제안]** 상태 변경 요청은 대상 컨텍스트 식별자(`team_id`/`round_id`/`group_id`/`invite_batch_id`)를 명시 인자로 운반한다. "내 현재 팀" 같은 암묵 컨텍스트에 의존하는 계약은 만들지 않는다(D-03 복수 팀).
- **[제안]** 서버 응답 검증 실패(계약 위반)는 서버 오류와 구분해 로깅하고, 사용자에게는 일반 오류로 표시한다([03 §4.1](../../03_TARGET_ARCHITECTURE.md)).

## 3. 식별자와 타입

- **[확정]** 모든 핵심 엔티티는 불투명 UUID 식별자를 가진다. 전화번호, 초대 토큰, 좌표, PASS 신원 정보는 식별자·알림 페이로드·URL에 넣지 않는다([03 §4.1](../../03_TARGET_ARCHITECTURE.md) ID 스코핑, B1 도메인 모델 §0).
- **[제안]** JSON 필드명은 `snake_case`로 통일한다(기존 RPC·PostgREST 표면과 일치). Swift DTO는 CodingKeys로 camelCase에 매핑한다. 열거값은 `UPPER_SNAKE_CASE` 문자열로 운반하고, 클라이언트는 알 수 없는 열거값을 오류로 처리하지 않고 "알 수 없는 상태"로 표시한 뒤 상태 재조회로 복원한다(전방 호환, §13).
- **[제안]** 크레딧 금액·잔액은 정수 단위(최소 단위 1크레딧)로 운반하고 부동소수점을 쓰지 않는다. 수량·상한 등 정책 수치는 계약에 하드코딩하지 않고 서버 응답 값으로 전달한다(OD-04 수치 분리).
- **[제안]** 버전 식별자(조건 버전, 약속 제안 버전)는 단조 증가 정수와 함께 불투명 버전 ID를 병행할 수 있으며, 승인·동의는 반드시 특정 버전에 바인딩한다(INV-07/14). 클라이언트는 버전을 비교·연산하지 않고 서버가 준 값을 그대로 되돌려 보낸다.
- **[제안]** 전화번호는 E.164 문자열로만 운반하고 로그·분석 이벤트에 남기지 않는다. 지역은 지역 코드/명칭 단위 값으로 운반하며 정확한 GPS 좌표는 체크인 검증 요청에만 포함한다(INV-28).

## 4. Timestamp와 timezone

- **[제안]** 모든 시각은 UTC 기준 ISO 8601(`2026-12-20T09:00:00Z`)로 운반한다. 날짜만 의미 있는 값(약속 날짜 등)은 `YYYY-MM-DD`로 구분한다. 클라이언트 로컬 timezone 변환은 표시 계층 책임이다.
- **[확정]** 기한·마감 판정은 서버 시각 단일 기준이다(투표 마감, 72시간 약속 성립 기한 INV-13). 클라이언트 시계로 기한 경과를 단정하지 않으며, 응답에 포함된 서버 기준 마감 시각(`deadline_at` 등)으로 카운트다운을 표시한다.
- **[제안]** 응답에는 필요 시 `server_time`을 포함해 클라이언트가 시계 오차를 보정할 수 있게 한다. 조건의 일정 시간대 해석(plan 만료·시간대)은 OD-09 잔여로 **[의존]**이다(DEP-B2-08).

## 5. Pagination과 cursor

- **[제안]** 목록 계약(알림 인박스 C-59, 채팅 이력, 원장 조회 C-41 등)은 cursor 기반 페이지네이션을 기본으로 한다. 요청은 `cursor`(불투명 문자열, 첫 페이지 생략)와 `limit`(서버 상한 적용), 응답은 `items`, `next_cursor`(없으면 null), 선택적 `total_count`를 포함한다.
- **[제안]** cursor는 서버가 발급한 불투명 값으로 클라이언트가 해석·조합하지 않는다. 정렬 기준은 계약마다 고정해 명시하고(예: 생성 시각 내림차순 + ID 타이브레이커), 페이지 간 중복·누락이 없도록 안정 정렬을 보장한다.
- **[제안]** 상한이 작고 전체 반환이 보장되는 목록(내 팀 ≤4, 후보 ≤3 등)은 페이지네이션 없이 전체를 반환하되, 그 사실을 계약에 명시한다.

## 6. Nullable과 optional 구분

- **[제안]** "필드 부재"와 "명시적 null"을 구분한다. 응답에서는 값이 없음을 null로 명시하고 필드를 생략하지 않는다(클라이언트 DTO의 optional은 null 허용으로 매핑). 요청에서는 생략 = "변경 없음/미지정", 명시적 null = "값 제거"로 해석하는 부분 수정 계약에만 이 구분을 적용하고, 그 외 요청 필드는 생략과 null을 동일하게 검증한다.
- **[제안]** 빈 문자열·빈 배열·0을 "없음"의 대용으로 쓰지 않는다. Phase 2A 인벤토리에서 확인된 nullability 불일치(NULLABILITY_MISMATCH 5건, [mismatches.md](../../phase2a/api-contracts/mismatches.md))가 재발하지 않도록 계약 스키마에 null 허용 여부를 필드마다 명시한다.

## 7. API versioning

- **[확정]** Baseline B 채택(OD-23)으로 계약은 v1부터 시작하고 구 액션 호환을 유지하지 않는다. 파괴적 변경은 새 액션 또는 `contractVersion` 상향으로만 하고, 클라이언트 최소 버전 게이트를 둔다. Swift와 Web이 같은 버전을 소비한다([03 §4.1](../../03_TARGET_ARCHITECTURE.md)).
- **[제안]** 비파괴적 변경(선택 필드 추가, 새 열거값 추가, 새 오류 코드 추가)은 버전 상향 없이 허용하되 §13의 전방 호환 규칙을 전제한다. 필드 제거·타입 변경·의미 변경은 파괴적 변경이다.
- **[제안]** 폐기된 액션 호출은 `ACTION_RETIRED`로 명시 거부한다(연락처 조회 C-06 등). 조용한 무응답이나 일반 오류로 숨기지 않는다.
- **[의존]** 최소 버전 게이트의 강제 방식(서버 거부 vs 클라이언트 강제 업데이트 화면)과 웹·앱 버전 동기화 절차는 B7/슬라이스에서 확정한다(DEP-B3-08).

## 8. 오류 응답 구조

- **[확정]** 서버는 구조화 오류 `{code, message, details?}`를 반환하고 클라이언트는 `code`로만 분기한다([03 §4.1](../../03_TARGET_ARCHITECTURE.md)). 코드 명칭 체계와 전체 목록은 [error-catalog.md](error-catalog.md)가 정본이다.
- **[제안]** 오류 본문의 표준 형태는 다음과 같다.

```json
{
  "error": {
    "code": "TEAM_LIMIT_REACHED",
    "message": "내부 진단용 메시지(사용자 표시 금지)",
    "details": { "limit": 4, "active_team_count": 4 },
    "request_id": "01J...",
    "retryable": false
  }
}
```

- **[제안]** `details`는 코드별로 정의된 기계 판독 필드만 담는다(부족 항목 목록, 충돌 대상 식별자, 재시도 가능 시각 등). 개인정보·타인 식별 정보를 details에 넣지 않는다(§10). `retryable`은 §11의 재시도 가능 여부를 서버가 명시하는 필드다.
- **[제안]** transport별 표현 차이(PostgREST RPC 예외, Edge HTTP, Auth/Storage 오류의 정규화)는 [error-catalog.md](error-catalog.md) §2를 따르며, 클라이언트 transport 계층이 단일 `AppError` 체계로 정규화한다([03 §3](../../03_TARGET_ARCHITECTURE.md)).

## 9. 사용자 메시지와 내부 진단 분리

- **[확정]** 화면 문구는 오류 분류별로 클라이언트가 소유한다. 서버 `message`는 내부 진단용이며 사용자에게 그대로 표시하지 않는다. 현행의 P0001 한국어 메시지 의존(Phase 2A 인벤토리 P1 오류 계약 부재)을 승계하지 않는다.
- **[제안]** 사용자 문구는 (1) 무슨 일이 일어났는지, (2) 사용자가 다음에 할 수 있는 행동을 포함하고, 내부 식별자·SQL·공급자 원문 오류를 노출하지 않는다. 자격 부족 오류는 부족 항목(PASS/얼굴 확인 등)을 구분해 안내하되, 타인의 부족 상태를 노출하는 문구는 쓰지 않는다(예: 상대 팀원의 PASS 미완료는 "팀원 확인이 끝나면 시작할 수 있어요" 수준으로 일반화). 세부 공개 범위는 B9 정책과 정합화한다(DEP-B9-01).
- **[제안]** 취소(`CancellationError`)는 오류로 표시하지 않는다(TD-010).

## 10. 개인정보 마스킹

- **[확정]** 전화번호·정확한 위치 원문·스토리 문구는 로그·분석 이벤트에 추가하지 않는다([docs/DEVELOPMENT.md](../../../DEVELOPMENT.md)). 본인인증·얼굴 확인 원본은 후보에게 공개하지 않으며 공개용 사진과 저장소·접근 권한을 논리 분리한다(Q8, INV-10). 정확한 GPS 원본은 영구 보존하지 않는다(Q9, INV-28).
- **[제안]** 오류 `details`, 로그, 크래시 리포트에는 식별자를 마스킹하거나 해시로 대체한다. 초대 토큰·서명 URL·세션 토큰은 어떤 로그에도 남기지 않는다. 응답 DTO는 관계 인가(본인/팀원/후보/그룹원 등)에 따라 필드를 차등 투영하며, 권한 없는 필드는 null이 아니라 필드 자체를 제외하는 투영을 기본으로 한다(존재 자체가 정보인 경우 방지). 관계별 공개 필드 표는 PR #70 B9 disclosure-matrix(PARTIAL/REVIEW)를 입력으로 하며, 제안 셀(동일 Team·Group 사진 공개 등)과 ? 셀(AI 사진, 기본정보 항목별 범위, Friendship 공개 범위)은 확정으로 승격하지 않는다(DEP-B9-01, PSD-10).
- **[의존]** 후보 사진 서명 URL의 만료·관계 종료 후 잔존 처리 방식은 PSD-04, GPS 일시 보존·정확도·이의 증빙 범위는 PSD-08에서 확정한다(DEP-B3-05, DEP-B9-04/05). B4는 오류 표면과 재발급 조건까지만 고정한다.

## 11. Correlation/request ID와 retry

- **[제안]** 모든 요청에 클라이언트 생성 `request_id`(UUID)를 헤더(`X-Request-Id`)로 실어 보내고, 서버는 응답·오류·로그에 같은 값을 에코한다. 서버 내부 전파(Edge→RPC, 워커 작업)에서도 동일 ID를 유지해 한 요청의 전 구간을 추적할 수 있게 한다. 멱등 키와 request ID는 별개다: request ID는 시도 단위, 멱등 키는 논리 작업 단위다.
- **[확정]** 네트워크 재시도는 멱등 계약에만 적용하고 지수 백오프+상한을 둔다([03 §5](../../03_TARGET_ARCHITECTURE.md)).
- **[제안]** 재시도 가능 여부는 오류 코드별로 [error-catalog.md](error-catalog.md)에 명시하고, `RATE_LIMITED`와 `PROVIDER_UNAVAILABLE`에는 `Retry-After` 상당 정보(헤더 또는 details의 `retry_after_seconds`)를 포함한다. 상태 충돌 계열(409)은 자동 재시도하지 않고 상태 재조회 후 사용자 판단으로 넘긴다. timeout처럼 결과 불명인 경우의 재시도는 [idempotency-matrix.md](idempotency-matrix.md)의 동일 키 재시도 규칙을 따른다.

## 12. 비동기 작업 상태 조회

- **[제안]** 즉시 완료되지 않는 작업(PASS 검증, 얼굴 검토, 사진 처리, 계정 삭제, AI 생성 등)은 접수 응답으로 작업 참조(`job_id` 또는 도메인 상태 식별자)와 현재 상태를 반환하고, 상태 조회 계약으로 진행을 확인한다. 상태 값은 `PENDING`/`RUNNING`/`SUCCEEDED`/`FAILED`/`EXPIRED` 같은 공통 골격을 도메인 상태로 구체화하되, 종료 상태에서는 결과 또는 오류 코드를 함께 반환한다.
- **[확정]** PASS 시도 상태 조회와 얼굴 미리보기 서명 URL은 C-70, 계정 삭제 유예 상태는 C-50 `accountState`가 담당한다. 가입 진행 상태는 서버 상태(가입 의도 바인딩)에서 재개한다.
- **[제안]** 폴링 간격·상한은 클라이언트 transport가 일원화하고, realtime invalidation이 있는 도메인은 구독으로 재조회를 트리거한다. 작업 접수 자체의 멱등성은 [idempotency-matrix.md](idempotency-matrix.md)를 따른다.
- **[의존]** 워커 큐·claim·재시도 상한 등 비동기 실행 구조는 B6(푸시)과 각 도메인 설계에서 확정한다. 이 문서는 조회 표면만 규정한다(DEP-B3-04).

## 13. 클라이언트 호환성

- **[확정]** SwiftUI가 유일한 정식 모바일 클라이언트이고 Expo는 동결된 참조 구현이다(D-07). 웹은 같은 인증·API 계약을 소비하며 매칭 참여 PASS 게이트도 동일하게 서버가 강제한다(D-09). 웹 투표 허용은 OD-19 하위 항목으로, 결정 전 기본값은 "웹은 가입·체험·초대까지, 매칭 본기능은 앱"이며 계약을 미리 열어 두지 않는다.
- **[제안]** 클라이언트는 알 수 없는 응답 필드를 무시하고, 알 수 없는 열거값·오류 코드를 일반 상태/일반 오류로 강등 처리한다. 서버는 구버전 클라이언트가 해석할 수 없는 의미 변경을 비파괴 변경으로 위장하지 않는다(§7).
- **[제안]** 계정 전환·차단·개인정보 리비전 시 계정 격리 캐시를 전체 삭제한다(TD-014). 딥링크 진입 시에는 페이로드를 신뢰하지 않고 서버 상태를 재조회한다([03 §4.1](../../03_TARGET_ARCHITECTURE.md) ID 스코핑).
- **[의존]** 웹 구현 기술과 계약 공유 방식(계약 패키지에서 웹 타입 생성·대조 가능 여부)은 2B-07/B7 비교에서 확정한다(DEP-B3-08).

## 14. 멱등성 요구사항 (공통)

- **[확정]** 부작용 계약(C-07/C-12/C-14/C-20/C-23/C-30/C-55/C-57 등)은 클라이언트 생성 멱등 키(UUID) 필수이며, 요청 scope는 `(principal_id, api_action, target_id, idempotency_key)`이며 요청 receipt와 영속 canonical operation을 분리한다(§16)([03 §4.1](../../03_TARGET_ARCHITECTURE.md)).
- **[제안]** 멱등 키는 요청 헤더(`Idempotency-Key`) 또는 본문 필드 중 하나로 통일한다. RPC transport에서는 본문 필드(`idempotency_key`)가, Edge HTTP에서는 헤더가 자연스러우므로, 계약 패키지 메타데이터에 액션별 운반 방식을 명시하고 클라이언트 transport가 일괄 주입한다. 최종 운반 방식 확정은 B4 통합 리뷰에서 한다.
- **[제안]** 동일 키·동일 payload 재시도는 최초 결과를 그대로 반환하고, 동일 키·상이 payload는 `IDEMPOTENCY_KEY_CONFLICT`로 거부한다. 키 보존 기간은 최소 클라이언트 재시도 창보다 길게 잡되 구체 수치는 슬라이스에서 확정한다.
- 대상별 분류·scope 후보·경합·원자성 요구는 [idempotency-matrix.md](idempotency-matrix.md)가 정본이다. lock 순서·isolation 등 B2/B5 통합 설계는 §16에 기록했고 Codex 최종 검증이 남아 있다.

## 15. PR #70 증분 규약 (B9 PARTIAL/REVIEW · B3 DRAFT)

- **[확정]** 관계 투영: 응답 DTO는 disclosure-matrix 관계 행(본인/무관계/초대 발신·수신/동일 Team/인가 후보/동일 Group/Group 탈퇴/종료 Group 기존 구성원/Friendship/차단·신고/운영자/worker)을 적용해 필드를 차등 투영하고, 권한 없는 필드는 제외한다. 실제 프로필 사진은 인가 후보에게만 확정 공개(Q8)하고 인증·얼굴 원본은 어떤 타 관계에도 반환하지 않는다. **[제안]** 동일 Team·동일 Group 구성원 사진 공개와 Group 탈퇴 후 채팅·Moment 차단은 B9 제안 표기를 유지하며 확정 계약으로 승격하지 않는다. **[의존]** AI 사진(PSD-10), 사진 외 항목별 범위, Friendship 공개 범위는 `PENDING_DECISION`이라 확정 필드로 반환하지 않는다.
- **[제안]** 접근 철회·존재 비노출: 후보 관계 종료·Team 해체·Group 종료/탈퇴·차단/신고·계정 삭제 후 접근은 `ACCESS_REVOKED`(철회 안내 가능 범위) 또는 `RESOURCE_NOT_FOUND`(존재 비노출 대상)로 거부하고, 후보 관계 없음은 `CANDIDATE_RELATION_REQUIRED`로 거부한다. 철회 사유 세부와 차단·신고 사실은 상대에게 확인해 주지 않으며, 액션별 최종 선택은 PSD-01에서 확정한다. Team 해체는 성립 Group·약속·예치 접근을 자동 무효화하지 않고(Q3), Group 종료는 Team/Friendship을 자동 삭제하지 않는다(Q10).
- **[확정/의존]** 후보 사진 signed URL: 부여는 인가 후보 관계 성립 시점부터 실제 사진만(Q8 확정), 철회 조건(관계 종료·사진 변경·동의 철회·계정 제한/삭제 시 신규 발급 중단)은 제안이며 확정은 B3 최종 설계다. 재발급은 인가 후보 관계가 현재 유효할 때만 허용한다. 만료·관계 재검사·무효화 방식은 PSD-04 `PENDING_DEPENDENCY`라 방식 확정 없이 오류 표면까지만 고정한다.
- **[제안/의존]** 열거·남용 방어(T-08/T-10): 초대·OTP 응답은 회원 여부를 추론할 수 없게 균일화하고 시도 제한 자리(오류 코드와 재시도 가능 시각)만 둔다. rate-limit 수치는 PSD-07 `PENDING_DECISION`이라 계약에 박지 않는다.
- **[확정/의존]** Group 종료·계정 삭제(Q10): 종료 Group 채팅·Moment 접근 차단과 계정 삭제 시 식별정보 삭제 기본·필수 보존 분리·접근 차단과 물리 삭제 구분은 확정 경계다. 보존 기간·필수 보존 범위·잔존 처리 수치는 PSD-11 `PENDING_DECISION`이라 계약에 박지 않는다.

## 16. 공통 트랜잭션 계약 (B2/B5 통합)

아래는 B2/B5 병합 설계의 통합이며 Codex 최종 검증 전 확정 결정이 아니다. 세부 잠금 설계는 재작성하지 않고 [B2 transaction-boundaries](../state-concurrency/transaction-boundaries.md), [B2 concurrency-design](../state-concurrency/concurrency-design.md), [B5 transaction-concurrency](../credit-ledger/transaction-concurrency.md)를 정본으로 참조한다. 계약 수준에서 다음을 고정한다.

- **[B2/B5 통합 설계 — Codex 최종 검증 대기]** 상태 변경 쓰기 RPC 1회 = DB 트랜잭션 1개. 도메인 상태, 관계, 성공 결과, 필요한 outbox intent가 함께 commit된다. 내부 DB 함수는 같은 트랜잭션에 참여한다.
- **[B2/B5 통합 설계 — Codex 최종 검증 대기]** 직렬화는 account guard 행 잠금에서 시작한다. 잠금 순서는 account guard(사용자 오름차순) → 도메인 관계 행(초대/Team/Group/Appointment) → 정렬된 사용자 쌍 → 원장 행(CreditAccount·Hold 오름차순)이며, 역순 획득이 필요하면 전체 트랜잭션을 중단·재시작한다.
- **[B2/B5 통합 설계 — Codex 최종 검증 대기]** 격리 수준은 READ COMMITTED + 명시 잠금이 기준이다. 잠금 후 최신 상태를 별도 문장으로 재조회하고, 조건부 갱신과 DB constraint로 최종 방어를 둔다. constraint 위반은 constraint 이름으로 분기해 도메인 오류로 변환하고 DB 내부 정보를 노출하지 않는다.
- **[B2/B5 통합 설계 — Codex 최종 검증 대기]** 기한 판정은 DB UTC 시각 기준이며, 잠금 획득 후 전이 직전에 평가한다. 약속 확정은 원장 작업 후 최종 재검사 시각을 확정 시각으로 삼는다. 경계 구간(기한 미만 허용/기한 이상 만료)은 B2 제안으로 Owner 승인 전 확정하지 않는다.
- **[B2/B5 통합 설계 — Codex 최종 검증 대기]** 외부 네트워크 호출(PASS·파일·푸시·AI)은 DB 잠금 밖에서 수행하고, 결과 반영은 attempt·revision·account epoch가 일치할 때만 한다. 늦은 공급자 응답이 최신 상태를 덮지 못한다.
- **[B2/B5 통합 설계 — Codex 최종 검증 대기]** worker claim/lease 트랜잭션은 업무 트랜잭션과 분리하고, queue ack는 업무 commit 후에만 한다. 중복 전달과 stale intent는 성공 no-op으로 수렴한다. lease·backoff 수치는 B6 의존이다.
- **[B2/B5 통합 설계 — Codex 최종 검증 대기]** 일시 장애(직렬화 실패·교착·잠금 시간 초과·결과 불명 단절)는 같은 멱등 키로 전체 트랜잭션을 제한 내에서 재시도한다. 업무 실패 후 조건이 바뀌면 새 의도·새 키를 쓴다.
- **[의존]** B3/B6 writer·worker의 guard 참여와 잠금 순서 준수 의무는 [dependency-register.md](dependency-register.md)에 등록했다. 실패 receipt 저장, TTL, 오류 우선순위 세부, HTTP status, 정수 직렬화는 RTD-01~04로 미확정 유지한다.

## Q11~Q13 공통 규약
RTD-01~07 결정 우선: UUID key 본문, canonical hash, authorized success/business error receipt envelope, transient same key retry, current auth before replay; credit bigint decimal string Swift Int64/Web BigInt; no direct table writes, worker/internal only; outbox intent와 dispatch 결과 분리. TTL·grants·worker 수치의 글로벌 선행 조건은 RTD 및 PD register에 둔다.
