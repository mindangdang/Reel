# B4(2B-03) 잔여 기술 결정 — Codex 최종 검증 입력

- 기준선: `origin/main` `83f239e13935ee7e1f35c47f7fff6e8676a90cb5` (PR #73 B5 병합)
- 상태: **INTEGRATED / CODEX_REVIEW_PENDING**. 아래 항목은 B2/B5에서 최종 합의되지 않은 기술 선택으로, 이번 통합에서 임의 확정하지 않았다. 각 항목은 결정 주체와 검증 기준을 함께 기록한다.
- 제품 정책 결정(PD-01~10, B5-PD-01~11, OD 잔여, PSD-05~12)은 이 문서의 기술 결정과 구분하며 [dependency-register.md](dependency-register.md)에 유지한다.

| ID | 결정 사항 | 현재 계약 상태 | 선택지·trade-off | 결정 주체·시점 | 검증 기준 |
|---|---|---|---|---|---|
| RTD-01 | 실패 receipt 저장 정책: definitive 업무 오류(잔액 부족·상한·버전 충돌 등)를 요청 receipt에 저장할지, 저장한다면 범위와 재생 조건 | B2는 조건부 재시도 오류 영구 캐시 금지, B5는 definitive 제한 저장·transient 미저장 제안으로 미합의(CONFLICT X-01). 성공 receipt와 영속 operation dedupe는 확정 | (a) 성공만 저장, 실패는 재실행으로 재판정 — 조건 회복 후 같은 키 재시도가 성공할 수 있으나 동일 키 의미가 시간에 따라 달라짐. (b) definitive만 제한 기간 저장 — 같은 키 결과 안정, 조건 회복 시 새 키 강제. (c) 전 오류 저장 — 일시 장애까지 고정될 위험 | Codex, B4 동결 전 | 잔액 부족 후 충전→같은 키/새 키, 상한 해제 후 재시도, transient 장애 후 같은 키 재시도 케이스에서 결과가 하나로 결정됨(B5 V-10) |
| RTD-02 | receipt TTL·payload hash 범위·키 운반 방식(헤더 vs 본문)·진행 중 중복 요청 응답(대기 vs DUPLICATE_REQUEST)·전용 receipt 조회 endpoint 신설 여부 | scope `(principal_id, api_action, target_id, idempotency_key)`와 hash 포함 필드 원칙은 합의. TTL 수치, hash 정규화 세부, 운반 방식 미확정. 전용 조회 endpoint는 신설하지 않고 APPT-03/CREDIT-01/APPT-05 상태 조회로 대체한 상태 | TTL이 짧으면 저장 비용↓·TTL 후 dedupe는 영속 operation이 담당. 전용 조회는 timeout 복원이 명확하나 인가 표면이 늘어남 | Codex, B4 동결 전 (B9 보존과 정합) | TTL 경과 후 같은 키·새 키·상이 payload 케이스, 철회 후 replay 거부 케이스(B5 V-10) |
| RTD-03 | 오류 우선순위 세부와 HTTP status·SQLSTATE 매핑: 동순위 오류(버전+기한, 인가+존재 비노출, 잔액+일정) 중 대표 코드, PostgREST `PT<status>` 커스텀 SQLSTATE 사용 여부, NOT_TEAM_MEMBER/NOT_GROUP_MEMBER/FORBIDDEN/RESOURCE_NOT_FOUND/BLOCKED_RELATION/TEAMMATE_NOT_ELIGIBLE 외부 투영(차단·신고·자격 상태 노출 여부 포함) | 대분류 순서(형식·인증 → 인가 → replay/hash → 시간/종료 → 버전 → 상태·정책 → 업무 제약)는 B2/B5 합의. 카탈로그 HTTP 상태는 제안 | 도메인 특화 코드 유지 시 클라이언트 분기 명확, 코드 수 증가. 존재 비노출 투영은 B3 정책과 결합 | Codex + B3 최종, B4 동결 전 | 경합 쌍별 최종 상태·오류가 하나로 결정됨(B2 C01~C18, B5 TX-01~16). 타인 잔액·일정·관계 정보가 details에 없음 |
| RTD-04 | 정수 직렬화: 크레딧 금액·잔액·seq의 JSON 표현(안전 정수 경계 2^53-1 초과 시 decimal string 여부), Swift Int64 매핑, 금액 최대값·오버플로 오류 코드 | 논리 정수 타입만 확정. B5는 signed bigint와 decimal string 후보를 B4 확정으로 이관 | 숫자 유지 시 클라이언트 단순, 경계 초과 시 정밀도 손실. 문자열은 안전하나 DTO 복잡도 증가 | Codex, 계약 패키지 확정 전 | 경계값·오버플로 케이스에서 거부/표현이 결정됨(B5 V-01) |
| RTD-05 | Transport 최종 선택: API별 RPC/Edge/internal 경계, anon 허용 목록, PostgREST write RPC VOLATILE·단일 트랜잭션 전제의 객체별 적용, 직접 테이블 접근 금지의 grant 집행 | 상태 변경은 RPC 후보, 공급자·비밀 작업은 Edge, CREDIT-02/03/05/06은 internal로 통합. 객체별 RLS/RPC 권한표는 B3 최종 | RPC 중심은 인가·트랜잭션 일관성↑, Edge 분산은 공급자 격리↑ | Codex B3 최종 (REV-07) | anon/authenticated/service_role/worker 경계가 객체별로 명시됨(05 2B-04) |
| RTD-06 | Worker·비동기 계약: claim/lease 기간·heartbeat·backoff·재시도 상한·dead-letter/경보, queue ack와 commit 순서의 구현, 알림 종류별 필수 컨텍스트 표, APNs fence·무효 토큰 | claim/lease와 업무 CAS 분리, commit 후 ack, 중복 전달 no-op 원칙은 합의. 수치는 B6 미확정 | lease 짧으면 복구 빠름·이중 처리 창 증가. at-least-once+클라이언트 dedupe vs 서버 fence 강화 | Codex B6 (REV-08), B3 worker 인증 PSD-03 | 중복 전달·ack 유실·lease 만료 케이스에서 효과 1회(B5 V-09, A9 Push 규칙) |
| RTD-07 | 개인정보·인가 경계 기술 방식: signed URL 만료·관계 재검사·무효화(PSD-04), 캐시·realtime 철회, account guard tombstone의 물리 형태, 로그·receipt·오류 응답 민감정보 검사 방식 | 부여·철회 조건과 오류 표면까지만 고정. B9 제안 셀은 확정으로 승격하지 않음 | 단기 만료 URL은 단순하나 잔존 창 존재. 관계 재검사 프록시는 비용·지연 증가 | Codex B3 최종 + B9 기술 검토 (REV-06) | 후보 관계 종료 후 URL 접근, Group 종료 후 채팅·Moment·미디어 접근, 계정 삭제 후 잔존 접근 케이스 거부(시나리오 5/6/7) |
| RTD-08 | 일정 예약 구조: 반개구간 `[start,end)`·이동 여유·임시 점유·예약 해제 범위, exclusion constraint(`btree_gist`) 가용성, ends_at 필수 여부 | tstzrange+exclusion 제안과 guard 아래 재검사 대안까지 기록. 정책 수치는 PD-05 | exclusion constraint는 구조적 방어 강함, 확장 가용성 확인 필요. guard 재검사는 writer 봉인 전제 | Codex + Owner PD-05, 6-3 전 | 동시 확정·인접 범위·해제 후 재확정 케이스(B2 C10, B5 TX-05/08) |
| RTD-09 | 판정·정산 세부 기술: 최초 intent revision 교체 허용 여부, Group 전체 동시 종결 필요성, correction 1회·전액 제한의 기술 강제, attribution pending 기록 형태 | 현재 authorized decision 재검사, 최초 settlement 후 correction만 허용까지 합의. 귀속 정책은 OD-04 | revision 교체 허용 시 유연성↑·상호 배타 복잡도↑ | Codex + Owner 정책, 6-4/6-5 전 | 반환 vs 몰수 동시·stale intent·정정 중복 케이스(B5 V-08/V-13) |
| RTD-10 | AS-IS 근거 잔여 처리 방침: segment_overapprox 위치 미확정 43행, 응답 UNKNOWN 157행의 슬라이스별 증거 연결 방식과 R-24 동결 조건 판정 | 목표 계약과 AS-IS 공백을 구분해 유지. 추측으로 채우지 않음 | 슬라이스 단위 해소는 일정 분산, 일괄 해소는 동결 지연 | Codex + 담당 슬라이스, B4 동결 판정 시 | 대상별 위임 함수 최종 정의·접근 제한·소비자·응답 검증 증거 연결(B2 R-24 절) |

## 결정이 아닌 유지 항목

- R-04/GAP-027/DEP-G1-01: 크레딧 독립 폐쇄는 B8/C4 실제 객체·간선 증거가 필요하며 이 문서의 결정으로 닫히지 않는다.
- Gate 1 운영 UNKNOWN 5건: C1 프로비저닝 전·8-4 종료 전 owner 조회가 선행한다.
- B5 PARTIAL, B3 DRAFT, B9 PARTIAL/REVIEW 상태는 유지한다. B4 COMPLETE와 Gate 2 GO는 선언하지 않는다.
