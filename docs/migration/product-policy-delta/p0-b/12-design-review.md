# P0-B 12. Design Review — 독립 비판 검토와 결함 처분

> 검토 방식: 설계 작성자와 분리된 별도 reviewer 서브에이전트가
> 초안(00~11, p0-c-handoff, 04 레지스트리)을 읽기 전용으로
> 비판 검토했다. SELF_REVIEW가 아니다.
> 검토 verdict: 현 상태로 설계 동결 불가. 아래 결함을 설계 범위
> 내에서 수정했고, 수정 위치를 함께 기록한다. 이 문서는 설계
> 동결 선언이 아니며, P0-D 독립 검증이 최종 판정 단계다.

## 1. P0 결함 5건과 처분

| # | 결함 | 처분 |
|---|---|---|
| P0-1 | 두 Plan에서 Meeting 조건(시간·지역·활동) 도출 규칙 부재. 동의 대상 미확정 | 교집합 구간 + 지역 호환 규칙 + 활동 snapshot으로 고정. application snapshot 필드와 digest 포함 (02 §5, 01 §3.3) |
| P0-2 | GPS 체크인 기준점 부재. region_code만으로 거리 판정 불가 | meeting_venue Entity 신설. 좌표 참가자 전용 보관·정산 후 삭제, 미설정 시 GPS inconclusive + 상대 확인 주 판정 (01 §3.4, 06 §5) |
| P0-3 | 다른 idempotency key 중복 intent로 이중 결제 가능 | obligation당 활성 intent 부분 UNIQUE, 중복 승인 자동 환불 F16, intent 생성 lock 순서 명시 (04 §9, 01 §3.5) |
| P0-4 | waived Meeting 참석자에게 환불 line 생성 가능 | waived 금전 line 금지 불변식 INV-PP-17, 취소·정산 분기 명시 (04 §9) |
| P0-5 | Group이 확정 시점 생성돼 실제 만남 없이 유지·재만남·면제 우회 가능 | 유지 투표 자격을 실제 만남 성립(양 팀 최소 1명 참석 확인)으로 제한, 취소·전원 불참 시 해소 (07 §1–2) |

## 2. P1 결함 26건과 처분 요약

| 영역 | 결함 요지 | 처분 |
|---|---|---|
| 정책 | AI-only 탐색 노출이 실제 사진 공개 정책을 무력화 | 결정 전 fail-closed 제외 (02 §6) |
| 정책 | 연락처 제한이 채팅·답변·미디어·프로필에 미적용 | 적용 표면 전수 열거 (05 §5) |
| 정책 | 질문·호감 수신자 범위 미정의 | 상대 팀원 술어 명시 (05 §5, 06 §5, 08 PP-C-13) |
| 동시성 | 계약 카탈로그 lock 순서 역행, 누락 Entity 계층 | 통합 lock order로 재작성 (03 §7.1, 08 §2) |
| 동시성 | 신규 순서와 기존 Foundation guard 순서 불일치 | session→advisory→guard(epoch=fence)→capability→domain→receipt로 통합 (03 §7.1) |
| 동시성 | EXCLUDE 위반 시 동의 행 롤백 | savepoint TX 분할 (03 §7.2) |
| 동시성 | FIFO barging, 대기 무기한, 확정 후 잔여 신청 처분 부재 | barging 방지, 대기 상한, 확정 cascade (03 §7.3, 02 §6) |
| 동시성 | 만료 tentative가 EXCLUDE를 계속 점유 | 획득 경로에서 만료 행 해제 (03 §7.3) |
| 동시성 | 대칭 중복 신청, 활성 신청 상한 부재 | 정규화 쌍 dedupe, 상한은 OD-B23 (02 §6) |
| 상태머신 | 재동의 상태·consent 이력·Meeting version 부재 | reconsent_required, digest별 이력, meeting_version (02 §6, 01 §3.3–3.4) |
| 상태머신 | 전이 구멍·미정의 상태 다수 | consent_complete 철회, confirmed 종료 상태, Meeting 전이 주체, obligation held/expired, question expired, reunion payment 상태, Plan 전이표 보완 (02 §6, 05 §5, 06 §5, 07 §4, 01 §3.5) |
| 상태머신 | attended_at 출처 부재 | 잠정 판정 충족 시각으로 정의 (06 §5) |
| 금전 | settlement_line·원장 중복 방지와 지급 상한 부재 | UNIQUE 제약, 지급 line 미생성, INV-PP-18 (01 §3.5, 04 §9) |
| 금전 | webhook 승인 시각·금액 검증·inbox 원본·대사 포트 불완전 | approved_at 판정, 금액 검증, 암호화 원본 보존, listTransactions (04 §9) |
| 금전 | 환불 실패·심사 보류 종착 경로 부재 | 에스컬레이션·통지·기본값 제안 (04 §9) |
| 개인정보 | 사진 발급 인가 관계 미정의 | 발급 시 하드 필터 재평가, 철회 시 재발급 중단·캐시 삭제, rate limit (08 §6) |
| 개인정보 | 차단 쌍 채팅 열람 모델 불성립 | 방 전체 전송 차단 + 참가자 열람 중단 (05 §5) |
| 개인정보 | 투영 누출 (동의 전이, 결제 진행률, 거절 시점, Realtime) | 투영 합치기, 이진 상태, 시점 구분 명시, 사용자별 채널 (08 §6) |
| 개인정보 | Plan 공개 1인 행위가 상대 프로필 노출 | 팀원 양쪽 공개 승인, 사진 동의와 공개 precondition 분리 (02 §6, 08 PP-C-02) |
| 개인정보 | 탐색 기준 팀 입력 부재, epoch snapshot 과장 | 기준 plan_id 필수, 근사 명시 (02 §6, 08 PP-C-03) |
| 안전 | cascade 소유자·TX 경계 모순 | 차단 TX는 epoch+outbox까지, 도메인 전이는 멱등 worker, 술어 즉시 차단 (08 §6) |
| 안전 | 제한·탈퇴·해체 후 의무 접근 경로 부재 | 참가자 기준 접근 술어, 제한 시 만료 종료 (08 §6) |
| 재사용 | 09 매트릭스 누락 행과 01 분류 불일치 | group/friendship/chat NEW 행, 분류 일치, condition 데이터 처분 (09 보완, 01 §6) |
| 단계 | 운영자 도구·worker 스케줄러 단계 부재 | P4 전 운영 표면, P3 전 worker 권한·스케줄러 확정 (09 보완) |
| 미결정 | 기본안과 비활성 구분 없음, OD-B1 분류 | POLICY_NOT_DECIDED 표시표, OD-B1 Owner 확인 상향 (11 §4) |
| 검증 | 핵심 결함 경로 테스트 부재, 단계 경계 어긋남 | T-PP-41~52 추가, P3/P4 게이트 정정 (10 §5) |

## 3. P2 결함 처분

절 참조 오류, INV-PP-02 정의 통일, 나이 공개 단위(만 나이 정수),
discovery_preference 소유와 FK 순서, 계약 카탈로그 누락
(PP-C-28~34 추가), 멱등성 UNIQUE 명시, 11 누락 항목
(OD-B23~25 추가), btree_gist BLOCKING_NOW 분류(OD-B25),
지인 차단 해시 근거 부재 시 필터 제외로 처리했다.
링크는 문서 완성 후 기계 검사로 재확인한다.

## 4. 결함이 없다고 확인된 영역

- 승인 44개 추적 완전성: 00 §4와 04 §0·§0.1이 1:1 일치.
- 현금 정책 방향: 개인당 10,000원 서버 도출, 대표 결제 없음,
  부분 환불 없음, 피해팀 지급 fail-closed, GPS 단독 자동 몰수 금지,
  일상 공유 독립 기능 미복원과 질문 편입 범위.
- 질문 쿼터 원자성, 답변 1회 UNIQUE, 채팅 서버 시간 판정.
- 검증 정직성: 전 테스트 NOT_RUN, R2 LOCAL_COMPLETE 미선언 유지.
- Foundation 사실 서술의 내부 정합.

## 5. 남은 판단

P0 5건과 lock order 통합, 재동의 모델, 사진 인가는 이 보완으로
닫았다. 남은 Owner 결정(11 문서 OD-B 항목)과 외부 검토
(피해팀 분배, PG)는 P0-C 통합과 각 Phase 착수 게이트에서
닫아야 하며, 이 설계가 임의로 확정한 항목은 없다.
