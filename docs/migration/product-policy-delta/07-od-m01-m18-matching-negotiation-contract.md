# 07. OD-M01~M18 매칭 풀·일정 조율 정책 정본 및 개발 계약 동결

> 상태: **CONTRACT_FROZEN** (문서 전용, 제품 코드·migration·workflow 변경 없음)
> 최종 Owner Decision PD-M01 A·PD-M02 B·PD-M03 B·PD-M04 B를
> 2027-01-02 승인 반영했다 (§1·§11). 잔여 PENDING_DECISION은
> PD-M05·PD-M06뿐이며 동결 기본값으로 착수를 막지 않는다.
> 기준선: main `dbb057b28641d6a7cc35097726d04f14ba4ef8bd`
> (PR #162 병합, migration head `.048`), 2027-01-02 확인.
> 열린 PR: #156 head `93990945348feb13f28bfff5c2419c1a5cc8af13`
> (base main `dbb057b`, iOS), #163 draft head
> `a49574a0681c85dbc262ff2da2af98d51aa6c4bd` (base main `dbb057b`,
> W3, migration `.049`·`.050` 보유).
> 목표: 2027-01-03까지 Fake Provider 기반 실제 BE–iOS Core E2E 완성
> (OD-M10). 실제 인증·결제 Provider 연동은 병행하며 Production
> 활성화는 별도 Gate다.
>
> 이 문서는 OD-M01~M18의 기술 계약 단일 정본이다. 정책 승인
> 레지스트리는 [04 §0.7](04-owner-technical-decisions.md), 제품 요지는
> [01 §0.3.1](../01_PRODUCT_SPEC.md), 아키텍처 요지는
> [03 §0.3](../03_TARGET_ARCHITECTURE.md), 기존 계약 처분은
> [06 §4](06-contract-supersession.md), 실행 소유권은
> [06 로드맵 §4.10.5](../06_EXECUTION_ROADMAP.md)가 정본이며 이
> 문서는 그 세부 계약을 중복 없이 확정한다. 충돌 시 이 문서의
> OD-M 세부 계약이 [p0-b/02](p0-b/02-plan-discovery-matching.md)의
> 탐색·신청 진입 서술보다 우선한다.

## 0. 승인 정책과 기술 기본값의 구분

- **Owner 승인 정책**: OD-M01~M18 (§1). 구현자가 재해석하지 않는다.
- **기술 기본값 (TD-M)**: 승인 정책과 기존 정본에 충돌하지 않는
  범위에서 이 문서가 근거와 함께 동결한 구현 결정이다. Owner 승인
  정책이 아니며, 변경 시 이 문서를 같은 PR에서 갱신하고 소비
  작업(Codex A·C, PR #156)에 알린다.
- **승인된 PD-M01~M04**: §11의 PENDING_DECISION이던 4개 항목은
  2027-01-02 Owner 승인으로 정책이 됐다 (PD-M01 A, PD-M02 B,
  PD-M03 B, PD-M04 B). 관련 TD-M01·TD-M02·TD-M10·TD-M14는
  승인 정책의 구현 기본값으로 지위가 바뀌며, 본문 계약이 정본이다.
- **PENDING_DECISION (PD-M05·PD-M06)**: PD-M04 반영 과정에서
  분리한 잔여 항목이다 (§11). 각 항목은 동결된 기본값으로 병렬
  착수가 가능하며, Owner가 다르게 결정하면 해당 기본값만
  교체한다. PD-M이 남아 있다는 이유로 임의의 다른 분기를
  구현하지 않는다.

기존 승인 정책(50개, Sprint 1·2·4, Q1~Q40, OD-A1~A12)은 보존한다.
OD-M은 그중 §2 매트릭스에 명시한 범위만 대체한다. 특히 다음
불변식은 변경 없이 유지한다: 인증·얼굴 게이트, 사진 접근 인가와
철회, 차단·계정 제한(Q5~Q10, OD-A12), 금융 원장·멱등성·환불·
정산, 질문·채팅·출석, 개인별 현금 10,000원 방지금, 결제 기한
`min(reservation_acquired_at + 1시간, starts_at)`와 예약 획득 시
잔여 15분 재판정, 예약 유일성(EXCLUDE), 최소 60분 교집합, 활동
카탈로그, 기존 추천 점수, AI 추천 초기 제외(Q28·Q36), 연락처
교환 초기 제외(Q27 C), 실제 결제·피해자 지급 활성화 제한
(Q34·Q35), Gate 2 차단(Q24 B, SAFE-R2D-08, INV-R2A-01/02).

## 1. OD-M01~M18 승인 레지스트리 (요지)

전문 레지스트리와 상태는 [04 §0.7](04-owner-technical-decisions.md)이
정본이다. 아래는 계약 참조용 요지다.

| ID | 승인 정책 |
|---|---|
| OD-M01 | 기존 추천 알고리즘 기반 3×3 매칭 풀. 2인 Team 6개, 총 12명. 최종 Meeting은 2팀·4명 |
| OD-M02 | 복수 후보 선택 및 선호 순위 제출 |
| OD-M03 | 팀 대표자가 상대팀 선택을 결정 |
| OD-M04 | 상호 선택 즉시 매칭 |
| OD-M05 | 최초 6팀 구성 전 대기, 기한 만료 시 종료 |
| OD-M06 | 풀 구성 완료 후 선택 기한 6시간 |
| OD-M07 | 구조화된 날짜·시간·장소·활동 제안·수정. 전체 일정 동행 강제 없음, 부분 일정 합의 가능 |
| OD-M08 | 동일한 최종 일정에 4인 전원 명시 동의 후 결제 |
| OD-M09 | 일정 조율 실패 시 매칭 해제, 기존 Plan 유지 |
| OD-M10 | Fake Provider 기반 내부 E2E 완료가 완료 기준. 실제 Provider 연동 병행, Production 활성화 별도 Gate |
| OD-M11 | 풀 구성 대기 최대 24시간, Plan 시작 시각 상한 |
| OD-M12 | 기존 팀 생성자가 대표자 |
| OD-M13 | 낮은 순위라도 먼저 상호 선택하면 즉시 매칭. 이후 상위 후보로 교체하지 않음 |
| OD-M14 | 기존 성별 선호 및 상호 호환 조건 유지. 신규 성비 강제 금지 |
| OD-M15 | 매칭 완료 팀의 빈 슬롯에 신규 호환 팀을 충원하는 Rolling Pool |
| OD-M16 | 일정 조율은 기존 24시간 동의 기한 재사용, Plan 시작 시각 상한 |
| OD-M17 | 매칭·조율 실패 시 기존 Plan 유지, 사용자 직접 재참여 |
| OD-M18 | 활성 풀에서 이탈한 후 Plan 변경 및 재참여 |
| PD-M01 A | 3×3 면은 성별 무관 3+3 구성. 기존 성별 선호 및 상호 호환 조건 유지 (M14) |
| PD-M02 B | 대표자 자격 상실 시 남은 팀원에게 대표권 자동 승계 (§4.6.1) |
| PD-M03 B | 대표자만 매칭 풀 참여 가능, 팀원 누구나 이탈 가능 (§4.6.2) |
| PD-M04 B | 최종 만남 장소명 필수, 좌표는 추후 확정 가능 (§6.1·§6.7) |

## 2. 기존 정책과의 충돌·supersede 매트릭스

| # | 기존 계약 | 신규 계약 (OD-M) | 변경 근거 | 영향 범위·처분 |
|---|---|---|---|---|
| X-01 | PP-OD-06: 한 팀이 탐색에서 신청, 상대 팀이 수락 | 3×3 풀 안에서 대표자 복수 선택·순위, 상호 선택 즉시 매칭 (M01~M04, M13) | 매칭 진입 경로를 풀 기반으로 전환하는 Owner 결정 | PP-OD-06의 탐색·신청·수락 경로는 신규 매칭에서 **SUPERSEDE**. `discovery_list` 랭킹·카드·하드 필터는 풀 구성·후보 표시에 재사용(RETAIN). `application_create` 신규 호출은 §5.2 게이트로 차단하고 진행 중 기존 신청은 기존 계약으로 완결 |
| X-02 | PP-OD-15: 팀원 1인 신청 가능, 최종 성립 전원 명시 동의 | 대표자 선택(M03) + 최종 일정 4인 전원 명시 동의(M08) | 대표자 결정과 전원 동의 원칙의 결합 | PP-OD-15의 **전원 명시 동의 원칙 RETAIN**. "1인 신청" 부분은 대표자 선택으로 MODIFY. 대표자 대리 동의 금지 (§6.4) |
| X-03 | 최초 Venue 단독 지정: 확정 후 누구든 첫 장소 즉시 활성(`meeting_venue_set`), 변경만 전원 동의 | 최종 일정 제안에 Venue 포함, 4인 전원 동의 대상 (M07·M08) | 장소가 합의 대상 일정에 포함됨 | 풀 경로에서 최초 Venue 단독 지정 **SUPERSEDE**. 확정 후 Venue 변경의 전원 동의 계약은 RETAIN. 기존(비풀) 경로의 Venue 계약은 변경 없음 |
| X-04 | 동의 대상 terms: Plan 구간 교집합·지역·활동 snapshot, Venue 제외 | 최종 일정 version/digest: 부분 일정 구간·활동·지역·Venue 포함 (M07) | 부분 일정 합의 허용 | 풀 경로 Application의 동의 digest는 최종 일정 digest로 MODIFY (§6.3). 기존 경로 terms_digest 도출(`meeting_terms`)은 교집합·지역·활동 계산에 재사용 |
| X-05 | 동의 기한 `min(신청+24시간, meetingStartsAt)` | 조율 기한 `min(매칭+24시간, 양 Plan 시작 중 이른 시각)` (M16) | 기존 24시간 계약 재사용 + Plan 시작 상한 | 기산점만 매칭 시점으로 MODIFY. 정각 유효, 서버 clock 기준 RETAIN |
| X-06 | 복수 신청 허용, 팀당 활성 발신 최대 10, 겹치는 약속 하나만 확정 (PP-OD-07) | 팀당 활성 풀 참여 1개 (TD-M03), 확정 유일성은 예약 EXCLUDE 유지 | 풀 12명 서로 다른 사람 보장, 중복 배정 방지 | 풀 참여 상한은 신규 MODIFY. 기존 신청 상한·예약 유일성 RETAIN |
| X-07 | 사진 인가 관계: Discovery 카드 / Application 당사자 | 동일 활성 풀의 반대편 후보 관계 추가, 매칭 후 Application 관계로 승계 | 풀 후보 사진·프로필 조회 필요 | 인가 관계 1종 추가 MODIFY. 발급 시점 재평가·철회 즉시 중단·존재 비공개 RETAIN |
| X-08 | Plan 변경 시 진행 중 신청 재동의 요구 | 활성 풀 참여 중 Plan 변경 불가, 이탈 후 변경·재참여 (M18) | 풀 후보 조건의 안정성 | 풀 참여 Plan에 한해 MODIFY. 비참여 Plan·기존 신청 cascade RETAIN |
| X-09 | 추천: 탐색 목록 스크롤 + cursor pagination | 추천 점수로 풀 구성·충원·후보 정렬 | M01 기존 알고리즘 기반 | 점수·하드 필터 RETAIN, 소비 방식 MODIFY. 취향·AI 랭킹 입력 제외 유지(Q28·Q36) |
| X-10 | #163 본문: "#156 병합 후 iOS 인박스·제한 통지 연결" | #163은 W3 백엔드 계약 동결·인계, iOS 연동은 #156 소유 | 작업 소유권 재편 (§8) | #163 범위 MODIFY(문서·인계 기준). #163 코드에 풀·조율 포함 금지 |

충돌이 없는 재사용 범위: Team(생성자=`team.inviter`)·Plan·
Application·Consent·Reservation·Meeting 모델, 추천 점수
(시간 겹침·지역 티어·활동 교집합 결정적 가중합, 정렬
`(score DESC, starts_at ASC, plan_id ASC)`), 하드 필터 전수
([p0-b/02 §3.1~3.2](p0-b/02-plan-discovery-matching.md)), 최소
60분 교집합, 활동 카탈로그, 예약 유일성·FIFO, 방지금·결제·
환불·정산, 질문·채팅(만남 6시간 전 개방)·출석(−30~+30분, 200m,
정확도 >100m inconclusive), 신고·차단·제한, inbox/outbox,
receipt·journal 멱등성, 오류 taxonomy(migration `.017`
`error_taxonomy`).

## 3. 공통 계약

### 3.1 용어와 식별자

- **풀(pool)**: 6개 팀이 구성된 3×3 매칭 단위. 한쪽 3팀(A면)과
  반대쪽 3팀(B면)으로 나뉘며 선택은 반대편 후보에 대해서만
  가능하다. 면 배정은 성별과 무관한 3+3 구성이다
  (PD-M01 A, M14). 성별 선호·상호 호환은 후보 쌍 하드 필터로만
  적용하고 면 배정 입력으로 쓰지 않는다.
- **참여(entry)**: 한 Team의 한 Plan이 풀 대기·활성에 참여한 행.
- **팀 생성자**: `team.inviter`로 불변인 이력 필드다 (M12).
- **현재 대표자**: `team.representative_account_id`가 정본인
  현재 권한자다. 최초 대표자는 팀 생성자이고(M12), 자격 상실 시
  남은 팀원에게 자동 승계된다(PD-M02 B, §4.6.1). 생성자와 현재
  대표자는 별개 개념이며 권한 판정은 현재 대표자만 본다.
  풀 참여·선택 제출은 현재 대표자만, 풀 이탈은 팀원 누구나
  가능하다(PD-M03 B, §4.6.2).
- **매칭**: 상호 선택이 성립해 Application과 일정 조율이 생성된
  상태. 매칭은 Meeting 확정이 아니다.
- **최종 일정**: 조율에서 4인 전원이 동의한 제안 version의
  날짜·시간·장소·활동. 결제 진입 조건이다(M08).

### 3.2 기한 표 (전부 서버 `clock_timestamp()` 기준, 정각 유효)

| 기한 | 값 | 근거 |
|---|---|---|
| 풀 구성 대기 | `min(joined_at + 24시간, plan_version.starts_at)` | M05·M11 |
| 선택 (최초 구성 팀) | `min(pool_formed_at + 6시간, plan_version.starts_at)` | M06·M11 상한 준용 (TD-M04) |
| 선택 (충원 팀) | `min(refilled_at + 6시간, plan_version.starts_at)` | §5 기술 기본값 (TD-M04) |
| 일정 조율 | `min(matched_at + 24시간, min(양 plan_version.starts_at))` | M16 (TD-M05) |
| 임시 예약 대기 상한 | 기존 `min(consent_completed_at + 24시간, final_starts_at − 15분)` | 기존 D-2 계약 RETAIN |
| 결제 | 기존 `min(reservation_acquired_at + 1시간, final_starts_at)`, 획득 시 잔여 15분 이상 재판정 | 기존 계약 RETAIN |

기존 참여 팀의 선택 기한은 충원으로 연장되지 않는다. 클라이언트는
서버가 준 deadline 문자열만 표시하고 자체 계산으로 상태를 바꾸지
않는다(기존 계약 RETAIN).

### 3.3 오류·멱등성·존재 비공개

- 신규 오류 코드를 만들지 않는다. 기존 상세 코드만 사용한다:
  `VALIDATION_FAILED`, `RESOURCE_NOT_FOUND`, `FORBIDDEN`,
  `INVALID_STATE`, `VERSION_CONFLICT`, `TERMS_CHANGED`,
  `QUOTA_EXCEEDED`, `RESERVATION_CONFLICT`, `RATE_LIMITED`,
  `IDEMPOTENCY_KEY_CONFLICT`, `ACCOUNT_RESTRICTED`,
  `UNAUTHENTICATED`와 기존 자격 코드(`PASS_REQUIRED` 등).
  PP-C 변환은 `.017` taxonomy가 정본이다.
- 모든 쓰기 RPC는 `p_idempotency_key uuid` 필수. receipt scope는
  기존 `(principal_id, action, target_id, key)`. 같은 key·다른
  payload는 `IDEMPOTENCY_KEY_CONFLICT`. replay는 현재 인가를
  통과할 때만 반환하고, 인가 철회 후 replay는 축소된 현재 투영을
  반환한다(기존 Application DTO 축소 계약 준용).
- 비당사자·자격 미달·차단 상대는 `RESOURCE_NOT_FOUND`로 통일해
  존재를 숨긴다. 상대의 선택 여부·순위, 개인 동의·거절 행위와
  사유, 차단 사실은 어떤 응답·알림에도 포함하지 않는다.
- iOS journal 슬롯(action 이름 고정): `matching_pool_join`,
  `matching_pool_leave`, `matching_pool_selection_submit`,
  `schedule_proposal_submit`, `schedule_proposal_decide`,
  `schedule_negotiation_withdraw`,
  `schedule_venue_coordinate_set`. unknown outcome은 같은 key·
  같은 payload로만 재시도한다.
- 대표권 승계는 사용자 쓰기 RPC가 아니라 Team lifecycle TX의
  부수 효과다(§4.6.1). 별도 journal 슬롯·신규 오류 코드를
  만들지 않는다. 승계 후 구 대표자의 참여·선택 제출은 현재
  대표자 재판정으로 `FORBIDDEN`(팀원 잔류 시) 또는
  `RESOURCE_NOT_FOUND`(팀 이탈 시)다.

### 3.4 잠금 순서와 트랜잭션 경계

기존 canonical lock order를 확장한다. 풀·조율 쓰기는 다음 순서를
따르며 역순 잠금을 금지한다.

```text
account guard (account_id 정렬) → team → matching_pool → matching_pool_entry (id 정렬)
→ matching_pool_selection → application → schedule_negotiation
→ schedule_proposal/consent → venue_coordinate → reservation (기존 D-2 순서)
```

풀 단위 선택 판정은 풀 행 `FOR UPDATE`로 직렬화한다(풀 규모 6팀,
TD-M06). 대표권 승계·팀원 이탈·선택 제출·풀 이탈이 경합하면
team 행과 풀 행 잠금 순서로 직렬화하고, 잠금 후 현재 대표자와
entry 상태를 재조회해 판정한다. 이로써 동시 상호 선택·중복
배정·승계 직후 구 대표자 제출은 단일 TX 판정으로 수렴한다.
UNIQUE/EXCLUDE 제약이 최종 방어선이다(AD-11 준용).

## 4. Rolling Matching Pool 계약 (Codex A)

### 4.1 참여 자격과 후보 호환성

풀 참여와 후보 쌍 호환성은 기존 Discovery 하드 필터를 그대로
사용한다([p0-b/02 §3.1~3.2](p0-b/02-plan-discovery-matching.md),
[p0-b/13 §3](p0-b/13-sprint1-api-handoff.md)): 양 팀 전원
PASS+얼굴 확인·만 19세 이상, 사진 공개 ON, 실사진 ≥1, 제한·
삭제대기 제외, 양방향 차단 없음, 공유 구성원 없음, 자기 팀 제외,
확정 예약과 겹치는 Plan 제외(tentative는 제외 사유 아님), 성별
조건 양측 hard filter(PASS 검증 성별만, M14), 양쪽 Plan
published·미래 구간, 지역 호환(동일 지역 또는 한쪽 anywhere),
구간 교집합 미래 60분 이상, 폐기 활동 코드 제외. 취향은 프로필
표시만 하고 점수 입력에서 제외한다(Q28).

자격 재검증 시점: 참여, 풀 구성, 충원, 선택 제출, 매칭 TX,
조율 최종 동의 TX, 예약 획득 TX(기존). 어느 시점에서든 실패하면
해당 참여·후보 관계는 그 시점부터 무효이며 상대에게는 결과만
투영한다.

### 4.2 풀 구성 (최초 6팀)

- 참여는 현재 대표자만의 명시 행위다(PD-M03 B). 비대표 팀원의
  참여 시도는 `FORBIDDEN`, 비팀원은 `RESOURCE_NOT_FOUND`다.
  Plan 공개만으로 자동
  참여하지 않으며, 실패 후 재참여도 명시 행위다(M17).
- 팀당 활성 참여(대기+활성)는 1개다(TD-M03). 같은 팀의 다른
  Plan으로 중복 참여할 수 없고, 같은 Plan의 활성 참여도 1개다.
- 구성 시도 시점: 참여 직후 같은 TX의 bounded 시도와 Worker
  주기 시도. 시도 알고리즘은 결정적이다(TD-M07):
  1. seed는 대기 중 가장 오래된 참여(`joined_at ASC, entry_id ASC`).
  2. seed와 후보 호환인 대기 참여를 기존 추천 점수 순으로 탐욕
     선택하되, 선택 집합 중 최소 1팀과 호환인 후보만 추가한다.
     동점은 `(호환 간선 수 DESC, 점수 합 DESC, joined_at ASC,
     plan_id ASC)`.
  3. 6팀에 도달하면 3+3 분할 20가지 중 반대편 호환 간선이
     최대인 분할을 고른다. 동점은 entry_id 사전순으로 결정한다.
     모든 팀이 반대편 호환 후보를 1팀 이상 가져야 구성된다.
  4. 6팀 또는 분할 조건을満た하지 못하면 구성하지 않고 전원
     대기를 유지한다. seed의 대기 기한이 만료되면 seed만 종료
     (M05)되고 나머지는 각자 기한까지 대기를 유지한다.
- 구성 TX는 6개 참여를 `active`로 전이하고 면(side)과 선택
  기한을 기록하며 inbox `matching_pool/formed`를 발행한다.
  구성에 실패한 시도는 오류가 아니라 대기 상태 반환이다.

### 4.3 상태 머신

```text
matching_pool:        active ──(활성 참여 0)──▶ closed
matching_pool_entry:  waiting ──(구성/충원)──▶ active ──(상호 선택)──▶ matched
                      waiting ──(대기 기한/이탈/무효화)──▶ expired|withdrawn|invalidated
                      active  ──(선택 기한/이탈/무효화)──▶ expired|withdrawn|invalidated
selection:            참여당 반대편 후보 순위 목록 (제출 시 원자 교체)
```

- `matched` 참여는 풀 활성 집합에서 즉시 빠지고 빈 슬롯이 된다.
- 활성 참여가 1팀만 남아도 풀은 닫지 않는다. 남은 팀은 자기
  선택 기한까지 충원을 기다리며 기한은 연장되지 않는다(TD-M08).
- 종료 상태(`matched|expired|withdrawn|invalidated`)에서 나가는
  전이는 없다. 재참여는 새 entry다(M17·M18).

### 4.4 대표자 선택·순위와 즉시 매칭

- 선택 제출은 현재 대표자만 가능하다(M03, PD-M02 B). 비대표
  팀원의 제출은 `FORBIDDEN`, 비참여자는 `RESOURCE_NOT_FOUND`다.
  제출 TX는 잠금 후 `team.representative_account_id`와 actor를
  대조한다. entry의 대표자 snapshot만으로 권한을 인정하지
  않는다. 후보 조회와 사진 열람은 양 팀원 모두 가능하다
  (TD-M09).
- 제출은 반대편 후보 entry_id의 순위 목록(1~3개, 중복 금지,
  빈 목록은 선택 철회로 허용)이다. 제출 시점 후보 호환성을
  재검증하고, 무효 후보가 포함되면 전체 제출을
  `RESOURCE_NOT_FOUND`로 거부한다(부분 적용 금지).
- 재제출은 `p_expected_revision` CAS로 이전 순위를 원자 교체한다.
  revision 불일치는 `VERSION_CONFLICT`.
- 제출 TX 안에서 제출자 순위 오름차순으로 상호 선택을 판정한다.
  상대의 현재 선택 목록에 제출자가 포함된 첫 후보와 즉시
  매칭한다(M04·M13, §5 기술 기본값). 매칭 TX는 원자적으로:
  1. 양 entry를 `matched`로 전이하고 관련 selection 행을 제거한다.
  2. Application 1행(`origin='matching_pool'`)과 일정 조율 1행을
     생성한다(§5.1 연결 계약). 같은 Plan 쌍의 활성 Application
     유일성(기존)을 위반하면 매칭하지 않고 `INVALID_STATE`로
     거부한다.
  3. inbox `matching_pool/matched`를 양 팀에 발행한다.
  4. 빈 슬롯 2개(면별 1개)의 충원을 bounded 시도한다(§4.5).
- 먼저 성립한 매칭은 이후 상위 후보 상호 선택으로 교체하지
  않는다(M13). 매칭된 팀은 풀 선택·충원 대상에서 제외된다.
- 상대가 나를 선택했는지와 그 순위는 공개하지 않는다.

### 4.5 Rolling 충원

- 빈 슬롯은 면별로 충원한다. 충원 후보는 대기 중 참여 중 해당
  면의 반대편 활성 팀 최소 1팀과 호환인 팀이며, 기존 추천 점수
  합이 높은 순, 동점은 `(joined_at ASC, plan_id ASC)`다(TD-M07).
- 충원은 매칭 TX의 bounded 시도와 Worker 주기 시도로 수행한다.
  충원 실패는 오류가 아니며 슬롯은 빈 상태로 남는다.
- 충원 팀의 선택 기한은 충원 시점부터 6시간(Plan 시작 상한)이고
  기존 팀 기한은 유지된다(§5 기술 기본값). 기존 유효 선택은
  유지하고, 이탈·매칭된 후보를 가리키는 선택은 제거한다. 신규
  후보를 자동 선택하지 않는다.
- 충원 대기 중에도 남은 유효 후보 간 상호 선택은 허용한다.

### 4.6 이탈·Plan 변경·차단·탈퇴·제한

#### 4.6.1 대표권 자동 승계 (PD-M02 B)

- 최초 대표자는 팀 생성자다(M12). `team.representative_account_id`
  (현재 대표자)와 `team.inviter`(생성자)는 분리하며, 참여·선택
  권한은 현재 대표자만으로 판정한다.
- 승계 사유는 대표자의 팀원 자격 상실이다: 팀 탈퇴, 계정 탈퇴,
  기존 Team lifecycle상 팀원 지위 종료. 계정 제한·사진 공개
  OFF·PASS 만료 같은 일시적 자격 실패는 승계 사유가 아니며
  §4.1 자격 재판정으로만 처리한다. 제한을 우회하려고 대표권을
  옮기지 않는다.
- 승계는 자격 상실을 일으킨 Team lifecycle TX 안에서 원자적으로
  수행한다: team 행 잠금 → 남은 팀원 확인 →
  `representative_account_id` 교체와 `representative_revision`
  전진 → 활성 entry의 대표자 snapshot 갱신 → 감사 행
  (`team_representative_succession`) 기록 → 양 팀원 inbox
  결과 통지. 구 대표자의 참여·선택 권한은 commit 즉시 철회되며
  별도 유예·이중 대표 기간은 없다.
- 승계가 1인 팀 매칭을 허용하지 않는다. 남은 팀원이 1명뿐이면
  대표권은 그 팀원에게 승계되지만 2인 Team 자격(§4.1)을
  충족하지 못하므로 대기·활성 entry는 `invalidated`로 종료하고
  관련 선택 제거·사진 인가 철회·충원 시도를 수행한다. 이후
  새 팀원이 합류해 2인이 복원되면 승계된 대표자가 명시적으로
  재참여할 수 있다(M17). 자동 재참여는 없다.
- entry가 유지되는 승계(2인 자격이 유지되는 lifecycle 전이)
  에서는 기존 선택을 팀 단위 선택으로 유지한다. 선택은 대표자
  개인이 아니라 entry에 귀속된다. 신 대표자는
  `p_expected_revision` CAS로 순위를 교체·철회할 수 있고,
  승계 자체는 선택 기한을 연장하지 않는다.
- 동시성: 승계 TX와 선택 제출·참여 TX는 §3.4 잠금 순서로
  직렬화한다. 승계가 먼저 commit되면 구 대표자 제출은
  `FORBIDDEN`/`RESOURCE_NOT_FOUND`로 거부되고, 제출이 먼저
  commit된 매칭은 승계로 되돌리지 않는다. 매칭·조율 진행 중
  대표자가 팀을 떠나면 승계와 무관하게 기존 계약대로 조율은
  무효화·실패한다(§6.5). 대표권은 최종 일정 동의의 대리
  권한이 아니므로(M08) 승계가 동의 행을 만들거나 옮기지 않는다.

#### 4.6.2 풀 참여·이탈 권한 (PD-M03 B)

- 참여(`matching_pool_join`)는 현재 대표자만 가능하다.
  이탈(`matching_pool_leave`)은 현재 팀원 누구나 요청할 수
  있고 즉시 효력이 있다. 이탈은 해당 팀의 풀 참여 전체를
  종료한다: entry 종료, 이 entry를 가리키는 선택 제거, 후보
  사진 인가 즉시 철회, 빈 슬롯 충원 시도. 상대에게는 결과만
  투영하고 이탈 행위자는 공개하지 않는다. 기존 Plan은 유지되며
  재참여는 대표자의 명시 행위다(M17·M18).
- 양 팀원이 동시에 이탈을 요청하면 첫 TX가 entry를 종료하고,
  두 번째 요청은 종료 투영을 멱등 반환한다(오류 아님).
  이탈과 선택 제출이 경합하면 §3.4 순서로 직렬화하며, 이탈이
  먼저면 제출은 `INVALID_STATE`다. 제한 계정 팀원의 이탈은
  안전 출구로 허용한다(Q8).
- 상태별 경계 — 이탈 권한은 금융 의무 우회 수단이 아니다:
  - `waiting|active`: 풀 이탈로 종료. 결제 의무 없음.
  - `matched`(조율 중): 풀 이탈 불가(`INVALID_STATE`).
    종료는 조율 decline/withdraw(§6.5)만 가능하며 Plan은
    유지된다.
  - 전원 동의 후(예약 대기·결제 대기·Meeting 확정): 풀 이탈
    불가(`INVALID_STATE`). 취소·환불·귀책은 기존
    Application/Meeting 취소 계약만 적용하고, 이탈 요청이
    예약·결제 의무·환불 판정을 바꾸지 않는다.
- 활성·대기 참여 Plan의 조건 변경(`plan_update`)·pause·close는
  참여를 `invalidated`로 종료한 뒤에만 허용한다(M18: 이탈 후
  변경·재참여). 구현은 기존 Plan cascade 지점에 풀 무효화를
  연결하되, Plan RPC 본문 수정은 Codex A 소유로 한정한다(§8).
- 차단 성립 시 양방향 후보 관계와 상호 선택은 즉시 무효가 되고,
  차단 쌍이 같은 풀에 있으면 양 entry 중 차단 대상 관계만
  제거한다. 풀 자체와 다른 후보 관계는 유지한다. 매칭 후 차단은
  기존 Application cascade 계약을 따른다.
- 팀 해체 시 entry는 `invalidated`다. 대표자 자격 상실은
  §4.6.1 승계로 처리하되 2인 자격이 깨지면 entry를
  `invalidated`로 종료한다. 기존 Team lifecycle 계약이
  승계·해체의 전제 판정을 소유하고, 풀 계약은 그 결과를
  원자적으로 반영만 한다.
- 계정 제한 시 신규 참여·선택 제출은 차단하고(Q7), 기존 참여는
  만료까지 유지하되 매칭 TX에서 제한을 재판정해 매칭을 성립
  시키지 않는다(Q9 일괄 cascade 없음 준용). 제한 중 이탈·신고·
  차단은 허용한다(Q8). 본인 Plan pause/close 출구는 Q10을
  따르며 그 경우 entry는 무효화된다.

### 4.7 후보 사진·프로필 인가

- 인가 관계: 같은 활성 풀, 반대편, 쌍 호환성 현재 유효, 사진
  공개 ON. 발급 시점마다 전수 재평가하고 실패는 전부
  `RESOURCE_NOT_FOUND`다. 서명 URL을 쓰지 않고 기존 Edge
  재인가 패턴(`profile-photo` 중계)을 확장한다.
- 공개 필드는 기존 Discovery 카드와 동일하다(닉네임, PASS 검증
  나이·성별, 사진(`photoKind` 표시 강제), 취향, 팀 소개, Plan
  조건). 상대 accountId는 응답에 없다.
- 매칭 후에는 Application 사진 인가로 승계한다. 이탈·만료·
  무효화·타 팀과 매칭 시 풀 사진 인가는 즉시 철회된다. 사진
  공개 OFF 전환 시 즉시 발급이 중단되나 참여 자체는 유지되고
  신규 매칭 TX에서는 호환성 실패로 매칭이 성립하지 않는다
  (기존 결정 9 준용, TD-M11).

### 4.8 Worker와 만료

- service-role 전용 `matching_pool_worker_candidates(limit,
  workerId, leaseSeconds)`, `matching_pool_worker_process(entryId,
  workerId)`, `matching_pool_worker_run(limit, workerId)`를 기존
  reservation worker 패턴(lease claim, precondition 재확인 no-op,
  멱등)으로 제공한다.
- Worker 책임: 대기 기한 만료, 선택 기한 만료, 풀 구성 시도,
  충원 시도, 빈 풀 종료. 만료 처리가 구성·충원보다 먼저다.
  대표권 승계는 lifecycle TX에서 동기 처리하므로 Worker
  책임이 아니다. Worker의 구성·충원·만료 판정은 현재
  대표자와 2인 자격을 재검증하며, 승계로 무효화된 entry를
  되살리지 않는다.
- Worker가 돌기 전에도 조회·제출 시점에 기한 경과를 논리
  투영으로 반영한다(기존 Application 만료 투영 준용). 기한 경과
  entry의 선택 제출은 `INVALID_STATE`다.

## 5. Application 연결과 기존 경로 게이트

### 5.1 매칭 → Application·조율 생성 계약 (A·C 공통 경계)

매칭 TX(Codex A)가 다음을 원자 생성한다. Codex C는 이 생성
계약을 소비만 하고 Application 생성 경로를 수정하지 않는다.

- `application`: `origin='matching_pool'`, 양 Plan snapshot,
  교집합 구간·지역·활동 snapshot(기존 `meeting_terms` 도출),
  상태는 기존 `consenting` 투영, `consent_deadline`은 조율
  기한(§3.2). 신청자 동의 행은 만들지 않는다. 대표자 선택은
  최종 일정 동의가 아니다.
- `schedule_negotiation`: Application과 1:1, `status='open'`,
  `deadline`은 조율 기한, `current_version_no=0`.
- 이후 Application 조회·사진·안전(신고·차단)·inbox는 기존
  계약을 재사용한다. 단 풀 origin Application에서는
  `application_consent_decide`의 consent를 거부하고
  (`INVALID_STATE`) 최종 일정 동의 RPC만 허용한다. decline·
  withdraw는 조율 실패로 매핑한다(§6.5).

### 5.2 기존 탐색·신청 경로 게이트

- 서버 설정 `matching_pool_enabled`가 켜진 환경에서는
  `application_create` 신규 생성을 `INVALID_STATE`로 거부한다
  (TD-M12). 진행 중 기존 Application의 동의·예약·결제·Meeting은
  기존 계약으로 완결한다. `discovery_list`는 풀 구성 내부
  점수·카드 원천으로 유지하되 iOS 신규 흐름은 호출하지 않는다.
- 게이트 기본값은 환경별 설정이며 Production 활성화는 별도
  Gate다(M10). 내부 E2E 환경에서는 켠 상태로 검증한다.

## 6. Structured Schedule Negotiation 계약 (Codex C)

### 6.1 제안 구조와 부분 일정

- 제안은 구조화 필드만 받는다: `startsAt`, `endsAt`,
  `activityCodes`(카탈로그 코드 1~5개), `venueLabel`,
  `venueLatitude`, `venueLongitude`. 자유 텍스트 일정·채팅형
  조율은 만들지 않는다(M07).
- 구간은 양 Plan 구간 교집합의 부분 구간이어야 하고 길이는
  60분 이상이다. 전체 일정 동행을 강제하지 않는다(M07).
- 활동은 양 Plan 활동 교집합이 비어 있지 않으면 그 부분집합,
  비어 있으면 양 Plan 활동 합집합의 부분집합이어야 한다
  (TD-M13). 지역은 도출 지역(snapshot)을 벗어날 수 없다.
- 장소명(`venueLabel`)은 제안·최종 합의의 필수 요소다
  (PD-M04 B). 공백만 있는 값은 `VALIDATION_FAILED`다. 좌표
  (`venueLatitude`·`venueLongitude`)는 nullable이며 추후
  확정할 수 있다. 좌표는 둘 다 있거나 둘 다 없어야 하고,
  한쪽만 있으면 `VALIDATION_FAILED`다. 좌표가 있으면 도출
  지역 안이어야 하며 범위·지역 검증 실패는
  `VALIDATION_FAILED`다.
- 좌표 부재만으로 제안·동의·임시 예약·결제를 차단하지 않는다.
  최초 Venue 단독 지정 정책은 풀 경로에서 supersede된다(X-03).
  좌표 후속 확정은 §6.7 계약을 따른다.

### 6.2 제안·수정·거절

- 제안 제출은 매칭된 4인 누구나 가능하다. 제출은 새 version을
  만들고 이전 version을 `superseded`로 전이하며 이전 동의를
  전부 무효화한다(consent generation 전진).
- 동시 제출은 `p_expected_version_no` CAS로 직렬화한다. 불일치는
  `VERSION_CONFLICT`이며 클라이언트는 현재 version을 다시 읽는다.
- 현재 version 거절(reject)은 4인 누구나 가능하고 해당 version만
  `rejected`로 종료한다. 조율은 기한까지 계속되며 새 제안을
  기다린다. 거절자·사유는 상대에게 공개하지 않는다.
- 제안 횟수 상한은 두지 않되 기존 rate limit 패턴을 적용한다
  (`RATE_LIMITED`). 조율 기한 경과 후 제출·동의는
  `INVALID_STATE`다.

### 6.3 최종 일정 version/digest와 동의 무효화

- digest는 `(application_id, version_no, starts_at, ends_at,
  region_code, activity_codes 정렬, venue_label, venue_latitude,
  venue_longitude, 방지금 금액·환불 규칙 version)`의 해시다.
  장소명은 항상 포함한다(PD-M04 B). 좌표가 있으면 소수점
  6자리로 정규화해 포함하고(TD-M15), 없으면 명시적 null
  표지를 포함해 좌표 있는 제안과 digest가 구분되게 한다.
- 전원 동의 후의 좌표 보완(§6.7)은 합의된 version/digest를
  바꾸지 않는다. 보완 좌표는 별도 `venue_coordinate` 기록으로
  관리하며 재동의를 요구하지 않는다. 장소명 변경이나 확정된
  좌표의 변경은 보완이 아니라 실제 장소 변경이다(§6.7).
- 동의 행은 `(negotiation_id, account_id, version_no, digest)`에
  묶인다. version이 바뀌면 이전 동의는 어떤 경우에도 새 version
  동의로 승계되지 않는다. 동일 내용으로 되돌아와도 version이
  다르면 전원 재동의가 필요하다(기존 consent generation 계약
  준용).

### 6.4 4인 전원 동의와 대표자 대리 금지

- 동의는 4인 각자의 명시 행위다(M08, PP-OD-15 유지). 대표자를
  포함한 누구도 타인을 대리해 동의할 수 없다. 서버는 actor
  본인의 동의 행만 기록한다.
- 자기 팀원 동의 진행은 자기 팀에 정확히 투영하고, 상대 팀은
  집계(`pending|complete`)만 본다. 상대 개인 동의 행위는 공개
  하지 않는다(기존 투영 계약 RETAIN).
- 4인 전원이 동일 version/digest에 동의한 TX에서 원자적으로:
  1. 자격·차단·제한·Plan snapshot·성별 hard filter를 재판정한다.
     사진 공개 OFF는 기존 결정 9에 따라 예약 획득 재판정에서
     제외한다.
  2. Application terms를 최종 일정으로 확정하고
     `venue_coordinate` 행을 생성한다(제안 좌표가 있으면
     confirmed, 없으면 pending, §6.7). 이어서 기존 임시 예약
     획득 hook(D-2)을 호출한다. 좌표 pending은 획득·결제
     차단 사유가 아니다. 획득 성공 시 `payment_pending`,
     실패(충돌·FIFO·자격·잔여 15분 미달) 시 기존
     `consent_complete` 대기로 머문다. 충돌 사실은 공개하지
     않는다.
  3. 조율을 `consent_complete`로 닫고 inbox
     `schedule_negotiation/consent_complete`와 기존 reservation
     알림을 발행한다.
- 전원 동의 이후 결제·취소·환불·질문·채팅·출석·정산은 기존
  Meeting 계약을 그대로 따른다. 장소명 변경과 확정 좌표 변경은
  실제 장소 변경으로 기존 전원 동의(`meeting_venue_decide`)만
  허용하고, 좌표 보완만 §6.7로 허용한다.

### 6.5 조율 실패·만료·Plan 보존

- 실패 사유: 조율 기한 만료, 4인 중 1인의 decline/withdraw,
  차단·팀 해체·탈퇴로 인한 무효화. 실패 시 매칭은 해제되고
  Application은 종료 투영(`ended`, 결과만 공개), 양 Plan은
  변경 없이 유지된다(M09·M17). 재참여는 사용자의 명시 행위로
  새 entry를 만든다.
- 실패한 쌍의 즉시 재매칭은 금지하지 않으나, 같은 Plan 쌍이
  같은 풀에서 다시 상호 선택하려면 양쪽 모두 새 entry로
  재참여해야 한다(TD-M16). 거절·실패 사유와 행위자는 공개하지
  않는다.
- Worker: service-role 전용
  `schedule_negotiation_worker_candidates/process/run`이 기한
  만료를 기존 worker 패턴으로 처리한다. 만료 물질화 전에도
  조회·결정 시점 논리 투영으로 `ended`를 보인다.

### 6.6 예약 충돌과 자격 재검증

예약 획득·FIFO·대기 상한·해제 cascade는 기존 D-2 계약을
수정 없이 재사용한다. 최종 일정 구간이 예약 구간이며
`[start, end)` EXCLUDE가 최종 방어선이다. 전원 동의 후 예약
대기 중 Plan 변경·차단·해체는 기존 cascade로 예약을 해제하고
Application을 종료한다. 결제 이후 변경·취소 정책은 기존 계약
(RETAIN)이다. 좌표 미확정은 예약 획득·결제 진입의 차단 사유가
아니다(PD-M04 B).

### 6.7 좌표 후속 확정과 출석 정합성 (PD-M04 B)

- 보완 가능 구간: 최종 일정 전원 동의 후부터 예정 종료 시각까지.
  조율 중에는 새 제안 version으로만 좌표를 넣을 수 있고,
  동의 전 좌표 보완 RPC는 `INVALID_STATE`다. 보완 행위자는
  당사자 4인 누구나다(동결 기본값, PD-M05). 대표자 전용이
  아니며 대리 보완 개념은 없다.
- `schedule_venue_coordinate_set`은 `p_expected_revision` CAS로
  최초 유효 좌표 1건을 확정한다. 동시 제출은 한 건만
  확정되고 나머지는 `VERSION_CONFLICT`다. 확정 후 동일 좌표
  재제출은 멱등 no-op, 다른 좌표 제출은 실제 장소 변경으로
  거부하고(`INVALID_STATE`) 기존 전원 동의 경로
  (`meeting_venue_decide`)를 안내한다. 장소명이 합의값과
  다르면 보완이 아니라 장소 변경이다.
- 검증: 좌표 쌍 완전성, 위·경도 범위, 도출 지역 포함 여부를
  서버가 검증한다. 실패는 `VALIDATION_FAILED`이며 기존 확정
  좌표·합의 digest는 변하지 않는다. 확정 시 감사 행
  (actor, 시각, 좌표, revision)을 남기고 4인에게 결과만
  inbox로 알린다. 좌표는 알림 payload·URL에 넣지 않는다
  (기존 ID 스코핑 계약 RETAIN).
- 출석: 유효한 확정 좌표가 없으면 GPS 출석을 성공으로 처리하지
  않는다. 체크인 시도는 `inconclusive`로 기록되며 불참 증거가
  아니다. 좌표 미확정은 어느 사용자의 과실도 아니고 자동
  노쇼·자동 몰수 판정으로 이어지지 않는다. 판정은 기존
  이의제기(48시간)·운영 심사·정산 held 계약으로 넘어가며,
  심사 전까지 귀책분은 held를 유지한다. 좌표가 체크인 창
  안에서 보완되면 보완 시각 이후 시도부터 기존 −30~+30분·
  200m·정확도 >100m inconclusive 판정을 적용하고, 보완 전
  시도를 소급해 성공·불참으로 바꾸지 않는다.
- 실제 장소 변경이 전원 동의로 성립하면 `venue_coordinate`는
  새 장소명·좌표(또는 pending)로 같은 TX에서 갱신되고 감사
  행이 남는다. 보완 RPC가 이 경로를 우회하지 않는다.
- 좌표가 끝내 확정되지 않아도 Meeting·결제·채팅·질문 계약은
  그대로 진행한다. 미확정만을 이유로 한 자동 취소·자동 환불은
  만들지 않는다(동결 기본값, PD-M06). 취소는 기존 취소 계약만
  적용한다.

## 7. API·DTO·DB·Worker·iOS 명세

### 7.1 신규 RPC (기존 envelope·오류·멱등성 규칙 §3.3 적용)

| RPC | 입력 | 출력 data | 권한·상태 조건 | 부수 효과 |
|---|---|---|---|---|
| `matching_pool_join` | `p_plan_id, p_idempotency_key` | PoolEntry DTO | 현재 대표자만(PD-M03 B). 비대표 팀원 `FORBIDDEN`, 비팀원 `RESOURCE_NOT_FOUND`. Plan published, 자격 전수 통과. 팀 활성 참여 존재 시 `INVALID_STATE` | entry 생성, 구성 bounded 시도, inbox |
| `matching_pool_leave` | `p_entry_id, p_idempotency_key` | PoolEntry DTO(종료 투영) | 팀원 누구나(PD-M03 B), waiting/active. matched 이후 `INVALID_STATE`(§4.6.2 경계). 이미 종료된 entry는 종료 투영 멱등 반환 | 선택 제거, 사진 인가 철회, 충원 시도, 양 팀원 결과 통지 |
| `matching_pool_get` | `p_entry_id` | PoolEntry DTO + 후보 카드 | 참여 팀원. 그 외 `RESOURCE_NOT_FOUND` | 없음 |
| `matching_pool_list_mine` | 없음 | `{entries: [PoolEntry DTO]}` | 본인 팀 참여만 | 없음 |
| `matching_pool_selection_submit` | `p_entry_id, p_candidate_entry_ids uuid[], p_expected_revision, p_idempotency_key` | `{status, revision, selectionDeadline, matchedApplicationId, negotiationId}` | 현재 대표자만, active, 기한 내. 비대표·승계 후 구 대표자 `FORBIDDEN`, stale revision `VERSION_CONFLICT`, 무효 후보 `RESOURCE_NOT_FOUND` | 순위 교체, 상호 판정·매칭 TX, 충원 시도, inbox |
| `matching_pool_photo_access` | `p_entry_id, p_candidate_entry_id, p_photo_id` | `{photoId, photoKind, issueToken}` | 참여 팀원, §4.7 인가. 실패 전부 `RESOURCE_NOT_FOUND` | Edge 중계 전용 |
| `schedule_negotiation_get` | `p_application_id` | Negotiation DTO | 당사자 4인. 그 외 `RESOURCE_NOT_FOUND` | 없음 |
| `schedule_proposal_submit` | `p_application_id, p_starts_at, p_ends_at, p_activity_codes, p_venue_label, p_venue_latitude null, p_venue_longitude null, p_expected_version_no, p_idempotency_key` | Negotiation DTO | 당사자 4인, 조율 open·기한 내. 장소명 필수, 좌표 쌍 nullable(PD-M04 B). CAS 불일치 `VERSION_CONFLICT`, 구조 검증 `VALIDATION_FAILED` | 새 version, 이전 동의 무효화, inbox |
| `schedule_proposal_decide` | `p_application_id, p_version_no, p_digest, p_decision consent\|reject\|decline, p_idempotency_key` | Negotiation DTO | 당사자 본인만. 구 version/digest `TERMS_CHANGED`, 조율 종료 후 `INVALID_STATE`, 제한 계정 consent `ACCOUNT_RESTRICTED` | 동의 기록, 전원 도달 시 §6.4 TX, reject는 version 종료, decline은 조율 실패 |
| `schedule_negotiation_withdraw` | `p_application_id, p_idempotency_key` | Negotiation DTO(종료 투영) | 당사자 4인 | 조율 실패, Application 종료, Plan 유지 |
| `schedule_venue_coordinate_set` | `p_application_id, p_venue_label, p_venue_latitude, p_venue_longitude, p_expected_revision, p_idempotency_key` | Negotiation/Meeting venue 투영 | 당사자 4인, 전원 동의 후~예정 종료, 좌표 미확정 상태. 장소명 불일치·확정 후 다른 좌표 `INVALID_STATE`, CAS 불일치 `VERSION_CONFLICT`, 검증 실패 `VALIDATION_FAILED` | 좌표 확정·감사 행, inbox 결과 통지. digest·동의 불변 (§6.7) |

기존 RPC 재사용: `plan_*`, `application_get/list_mine`,
`application_photo_access`, `application_safety_block/report`,
결제·Meeting·질문·채팅·출석·정산 RPC 전부. 풀 origin에서
`application_consent_decide` consent와 `application_create`
신규 생성은 §5.1·§5.2 게이트를 따른다.

### 7.2 DTO

```json
// PoolEntry DTO (후보 카드는 기존 Discovery 카드 + entryId·side)
{
  "entryId": "uuid", "poolId": "uuid|null", "planId": "uuid",
  "status": "waiting|active|matched|ended",
  "side": "a|b|null", "isRepresentative": true, "canJoin": true,
  "canLeave": true, "representativeRevision": 1,
  "waitDeadline": "...|null", "selectionDeadline": "...|null",
  "mySelection": ["candidateEntryId in rank order"],
  "candidates": [{ "entryId": "uuid", "planId": "uuid",
    "activityCodes": ["coffee"], "startsAt": "...", "endsAt": "...",
    "regionCode": "마포구", "anywhere": false, "teamIntro": "string",
    "members": [{ "nickname": "string", "verifiedAge": 23,
      "verifiedGender": "female", "interestIds": ["coffee"],
      "photos": [{ "photoId": "uuid", "photoKind": "REAL", "sortOrder": 0 }] }],
    "termsPreview": { "meetingStartsAt": "...", "meetingEndsAt": "...",
      "regionCode": "마포구", "activityCodes": ["coffee"], "termsDigest": "hex" } }],
  "matchedApplicationId": "uuid|null", "revision": 1
}

// Negotiation DTO
{
  "negotiationId": "uuid", "applicationId": "uuid",
  "status": "open|consent_complete|ended",
  "deadline": "...", "currentVersionNo": 2,
  "currentProposal": { "versionNo": 2, "startsAt": "...", "endsAt": "...",
    "activityCodes": ["coffee"], "regionCode": "마포구",
    "venueLabel": "string", "venueLatitude": null, "venueLongitude": null,
    "coordinateStatus": "pending|confirmed",
    "digest": "hex", "proposedByMe": false } ,
  "myDecision": "consent|reject|null",
  "myTeamConsent": [{ "accountId": "uuid", "isMe": true, "decision": "consent|null" }],
  "opponentConsent": "pending|complete",
  "bounds": { "earliestStartsAt": "...", "latestEndsAt": "...",
    "regionCode": "마포구", "activityCodes": ["coffee"] },
  "revision": 1
}
```

종료 투영은 기존 Application 축소 계약을 준용한다: 필드 집합은
유지하되 후보·상대 정보는 비우고 `status`는 `ended`다.
`bounds`는 제안 가능 범위를 서버가 계산해 내려주며 iOS가 Plan
교집합을 자체 계산하지 않는다. `canJoin`은 현재 대표자에게만,
`canLeave`는 waiting/active entry의 팀원 전원에게 true다
(PD-M03 B). 승계 시 `isRepresentative`·`canJoin` 투영이
바뀌며 iOS는 inbox 수신·foreground 복귀 시 재조회한다.
`venueLatitude`·`venueLongitude`는 nullable이고
`coordinateStatus`가 `pending`이어도 동의·결제 CTA를 막지
않는다(PD-M04 B).

### 7.3 DB 스키마 (forward migration만, 적용된 migration 무수정)

| 테이블 | 핵심 컬럼·제약 | 소유 |
|---|---|---|
| `matching_pool` | `id, status(active\|closed), formed_at, closed_at, revision` | A `.051` |
| `team` 확장 | `representative_account_id`(backfill=`inviter`), `representative_revision`. 현재 대표자 정본이며 `inviter`는 생성자 이력으로 불변 | A `.051` |
| `team_representative_succession` | `id, team_id, from_account_id, to_account_id, reason, representative_revision, created_at`. 감사 전용, 물리 삭제 활성화는 W3 범위 | A `.051` |
| `matching_pool_entry` | `id, pool_id null, team_id, plan_id, plan_version_id, representative_account_id(snapshot, 승계 시 원자 갱신), side(a\|b) null, status, joined_at, wait_deadline, selection_deadline, matched_application_id null, revision`. 부분 UNIQUE: 활성 상태 `(team_id)`, `(plan_id)` | A `.051` |
| `matching_pool_selection` | `entry_id, candidate_entry_id, rank(1~3), updated_at`. PK `(entry_id, candidate_entry_id)`, UNIQUE `(entry_id, rank)` | A `.051` |
| `application` 확장 | `origin(legacy_discovery\|matching_pool) default legacy_discovery, matching_pool_id null` | A `.051` |
| `schedule_negotiation` | `id, application_id UNIQUE, status(open\|consent_complete\|failed\|expired), deadline, current_version_no, consent_generation, revision, matched_at, closed_at, failure_reason(내부 전용)` | C `.052` |
| `schedule_proposal` | `id, negotiation_id, version_no, proposer_account_id, starts_at, ends_at, region_code, activity_codes, venue_label NOT NULL, venue_latitude null, venue_longitude null, digest, status(current\|superseded\|rejected), created_at`. UNIQUE `(negotiation_id, version_no)`, CHECK 좌표 쌍 동시 null/동시 존재, CHECK 장소명 비공백 | C `.052` |
| `venue_coordinate` | `application_id PK, venue_label, venue_latitude, venue_longitude, status(pending\|confirmed), set_by_account_id null, set_at null, revision`. 전원 동의 TX에서 pending 행 생성(제안 좌표 있으면 confirmed로 복사), §6.7 CAS 확정, 감사 컬럼 포함 | C `.052` |
| `schedule_consent` | `negotiation_id, account_id, version_no, digest, decision(consent\|reject), decided_at`. PK `(negotiation_id, account_id, version_no)` | C `.052` |

RLS deny-by-default + SECURITY DEFINER RPC 인가(AD 기존 패턴),
IDOR 존재 비공개, service-role 전용 Worker 함수. 보존·삭제는
Q15 보존표와 Q38(Receipt·Journal 임의 TTL·삭제 금지)을 따르며
신규 테이블의 물리 삭제 활성화는 W3 계약 범위다.

### 7.4 이벤트·inbox

신규 kind는 `matching_pool`(formed/refilled/matched/ended/
representative_succeeded)과
`schedule_negotiation`(proposal/consent_complete/ended/
venue_coordinate_confirmed)이며
payload는 결과만 담는다. relation dispatch는 기존 fail-closed
패턴을 따르고, 소유 슬라이스가 relation 본문을 배선하기 전에는
목록에 뜨지 않는다. 제한·이의제기 통지(#163 백엔드)의 iOS
표시는 #156 소유다(§8).

### 7.5 iOS 연동 계약 (PR #156 소유)

| 화면 | 호출 | 상태 갱신 |
|---|---|---|
| Plan 상세: 풀 참여 진입 | `matching_pool_join` (`canJoin`인 현재 대표자만 CTA 활성, 비대표는 상태만) | 응답 DTO로 즉시 전이, journal 슬롯 사용. 승계 통지 수신 시 CTA 권한 재조회 |
| 풀 대기·활성 | `matching_pool_get/list_mine`, `matching_pool_leave` (팀원 누구나 이탈 CTA, PD-M03 B) | foreground 복귀·inbox 수신 시 재조회, waitDeadline 표시만. matched 이후 이탈 CTA 숨김, 조율 종료·취소 경로는 기존 화면 사용 |
| 후보 목록·상세(사진·프로필) | `matching_pool_get`, `matching_pool_photo_access`(Edge) | 사진 인가 철회 시 캐시 세대 전진으로 폐기(기존 패턴) |
| 선택·순위 제출 | `matching_pool_selection_submit` | matched 응답 시 조율 화면으로 전이, `VERSION_CONFLICT` 시 재조회 |
| 일정 조율: 제안 목록·편집 | `schedule_negotiation_get`, `schedule_proposal_submit` | `bounds` 안에서만 편집 허용, 장소명 필수 입력·좌표 선택 입력(PD-M04 B), CAS 충돌 시 현재 version 재표시 |
| 최종 일정 동의 | `schedule_proposal_decide` | 자기 팀 진행·상대 집계만 표시, 전원 동의 시 결제 화면 전이 |
| 좌표 보완 | `schedule_venue_coordinate_set` | `coordinateStatus=pending`일 때 당사자 전원에게 보완 CTA, 확정 후 장소 변경은 기존 전원 동의 화면으로 분기. 좌표 미확정을 오류·차단 상태로 표현 금지 |
| 결제·Meeting 이후 | 기존 결제·Meeting RPC | 기존 계약 그대로. tentative를 확정으로 표현 금지. 좌표 미확정 시 출석 화면은 inconclusive·이의제기 경로를 안내하고 노쇼로 표현 금지 |
| 인박스·제한·이의제기 통지 | 기존 inbox + #163 통지 계약 | #156이 #163 백엔드 계약을 소비해 표시 |

공통: 서버 deadline만 표시하고 클라이언트 계산으로 상태를 바꾸지
않는다. unknown outcome은 journal 같은 key·payload 재시도만
허용한다. Fake Provider는 로컬 Debug 전용이며 Release 격리
검사를 유지한다.

## 8. 작업 소유권·migration 할당·의존성

확인 사실(2027-01-02): main `dbb057b` migration head `.048`.
PR #163(draft, head `a49574a`, base `dbb057b`)이
`202701020049_p7_w3_lifecycle.sql`과
`202701020050_p7_w3_operations.sql`을 보유한다. PR #156(head
`9399094`, base `dbb057b`)은 `ios/` 중심 143개 파일이며 서버
migration을 포함하지 않는다.

| 담당 | 소유 범위 | migration·파일 경계 |
|---|---|---|
| Muse | 정책 정본·API/DB 기술 계약·추적표 (이 문서) | 문서 전용 |
| PR #156 | 모든 iOS 프론트엔드 구현·통합. 풀·조율 화면, #163 인박스·제한·이의제기 통지 iOS 연동 포함. 별도 매칭/조율 iOS 작업은 #156으로 통합 | `ios/` 및 iOS 격리 검사. 서버 migration 금지 |
| PR #163 | 기존 W3 운영 백엔드 완결(보존·Worker·운영자 콘솔·통지 백엔드). #156 병합을 기다리지 않고 백엔드 계약을 동결해 인계. 신규 매칭·조율 백엔드 포함 금지 | `.049`·`.050`, `infrastructure/foundation/` W3 범위, 운영자 웹 콘솔은 현 W3 범위 유지 |
| Codex A | Rolling Matching Pool 백엔드 (§4, §5), 대표권 승계·풀 참여/이탈 권한 (§4.6) | `.051` `202701030051_matching_pool.sql`, 풀 테스트 `matching-pool-db.mjs`, foundation README 풀 절 |
| Codex C | 일정 조율 백엔드 (§6), 장소명·좌표 후속 확정 (§6.7) | `.052` `202701030052_schedule_negotiation.sql`, 조율 테스트 `schedule-negotiation-db.mjs`, foundation README 조율 절 |
| Codex D | 외부 인증·결제 Provider | Fake E2E 선행 조건 아님. Production 활성화 별도 Gate |
| Codex F | 독립 통합 E2E 검증 (§9), Worker dispatch·테스트 등록 통합 | `.053`은 통합에 필요한 경우에만 예약. `lifecycle-worker-run.mjs`·`local.sh` 등록은 F 단일 통합 커밋 |

충돌 방지 경계:

- A와 C는 서로의 migration·테스트 파일을 수정하지 않는다.
  Application 생성 계약(§5.1)은 A가 구현하고 C는 소비만 한다.
  최종 동의 TX의 예약 hook 호출은 C가 구현하되 기존 D-2 예약
  함수 본문은 수정하지 않는다.
- 적용된 migration(`.001`~`.050`)은 수정하지 않는다. 공통
  Application/Consent/Worker 파일의 동시 수정은 금지하고,
  Worker dispatch와 `local.sh` 스위트 등록은 F가 한 번에
  통합한다.
- 병합 순서: #163(`.049`·`.050`) → A(`.051`) → C(`.052`) →
  #156 통합 → F E2E 판정. A·C는 main `dbb057b` 기준으로 병렬
  착수할 수 있으나 `.051`·`.052`를 `.049`·`.050`보다 먼저
  병합하지 않는다(forward 순서). #163이 지연되면 A·C PR은
  병합을 보류하고 번호를 임의 변경하지 않는다. 번호 재배정은
  Muse 조정으로만 한다.
- #156은 A·C 병합 전 이 문서 DTO fixture로 mock 병렬 구현할 수
  있다. 실제 BE 연동 판정은 F E2E 증거로만 한다.

## 9. Core E2E 수용 계약 (OD-M10)

### 9.1 16인 통합 시나리오 (필수)

최초 12명(6팀)과 신규 충원 4명(2팀), 총 16명의 서로 다른
사용자로 다음 경로를 Fake Provider(인증·결제) 기반 실제
BE–iOS 스택에서 완주한다. 코드 존재·CI 성공은 E2E 성공이
아니다.

| 단계 | 행위 | 합격 단언 |
|---|---|---|
| 1 | 가입·인증(Fake) 16인 | 전원 discovery 자격 투영 eligible |
| 2 | 친구 초대·수락으로 2인 Team 8개 생성 | 최초 대표자=생성자 투영 일치 |
| 3 | Plan 공개(양측 승인) 8개 | published, 조건 snapshot 고정 |
| 4 | 6팀 풀 참여 → 3×3 풀 구성 | 12명 서로 다름, 면별 3팀, 전원 반대편 후보 ≥1, 선택 기한 6시간 |
| 5 | 상대 사진·프로필 조회 | 인가된 후보만 발급, 비후보·철회 후 `RESOURCE_NOT_FOUND` |
| 6 | 대표자 복수 선택·순위 제출, 상호 선택 | 즉시 매칭 1건, Application+조율 생성, 중복 매칭 0 |
| 7 | 빈 슬롯에 신규 2팀(4명) 충원 | 면별 1팀 충원, 기존 선택·기한 유지, 충원 팀 기한 6시간 |
| 8 | 부분 일정 제안·수정 | version 전진, 이전 동의 무효화, bounds 밖 제안 거부 |
| 9 | 최종 일정 4인 전원 명시 동의 | 동일 digest 4/4에서만 결제 진입, 대리 동의 불가 |
| 10 | 임시 예약 획득 | tentative 1건·참여자 예약 4행, 구간 EXCLUDE 유지 |
| 11 | 4인 Fake 결제 | 전원 결제 후에만 Meeting 확정, 개인별 10,000원 obligation |
| 12 | 비실시간 질문·답변 | 개인당 3개, 당사자 전용, 답변 1회 |
| 13 | 만남 6시간 전 채팅 개방 | 개방 전 송신 거부, 개방 후 허용, 예정 종료 시 종료 |
| 14 | 오프라인 출석 인증 | −30~+30분·200m 판정, 정확도 >100m inconclusive |
| 15 | 정산·환불 | 참석자 환불, 귀책분 held, 피해자 지급 비활성 유지 |

### 9.2 실패 경로 (필수)

| ID | 실패 경로 | 기대 결과 |
|---|---|---|
| F-M01 | 중복 매칭(동시 상호 선택 경합) | 매칭 1건만 성립, 나머지는 현재 상태 투영 또는 `INVALID_STATE` |
| F-M02 | 비대표자 선택 제출 | `FORBIDDEN`, 선택 상태 불변 |
| F-M03 | 기한 만료(대기·선택·조율) | 종료 투영, Plan 유지, 명시 재참여만 가능 |
| F-M04 | 후보 인가 철회(사진 OFF·이탈·차단) | 사진 발급 즉시 중단, 존재 비공개 오류 |
| F-M05 | stale consent(구 version/digest 동의) | `TERMS_CHANGED`, 동의로 집계되지 않음 |
| F-M06 | 동의 누락(3/4 동의) | 결제 진입 불가, 조율 기한까지 대기 후 실패 |
| F-M07 | 예약 충돌 | `consent_complete` 대기 투영, 충돌 상대 비공개, FIFO 유지 |
| F-M08 | 일부 결제 실패·기한 만료 | 기존 결제 실패 계약(Q26), 결제분 환불 개시, Meeting 미확정 |
| F-M09 | 채팅 시간 제한 | 개방 전·종료 후 송신 거부 |
| F-M10 | 출석 실패·불참 | 귀책 개인만 held, 참석자 환불, 이의제기 경로 유지 |
| F-M11 | 대표자 자격 상실·승계 경합 | 승계 원자 반영, 구 대표자 제출 거부, 1인 팀 entry 무효화, 기존 선택 유지/제거 규칙 §4.6.1 |
| F-M12 | 비대표 팀원 이탈·성립 후 이탈 시도 | waiting/active 이탈 허용·Plan 유지, matched 이후 풀 이탈 `INVALID_STATE`, 금융 의무 불변 |
| F-M13 | 좌표 미확정 동의·결제·출석 | 동의·예약·결제 진행, GPS 성공 금지·inconclusive, 자동 노쇼/몰수 없음, 보완 후 판정 §6.7 |

### 9.3 판정 규칙

- 필수 단계·실패 경로 중 하나라도 `NOT_RUN`이면
  `INTERNAL_E2E_GO`를 선언할 수 없다. 판정은
  `PASS / PARTIAL / FAIL / NOT_VERIFIED`로 항목별 기록한다.
- Fake Provider E2E 성공은 Production 활성화, 실제 Provider
  검증, Gate 2 GO를 뜻하지 않는다. Q24 B·Q34·Q35·Q39 차단과
  §4.10.4 출시 체크리스트는 그대로 유지한다.

## 10. 요구사항-구현-테스트 추적표

| OD-M | 계약 절 | 구현 소유 | 테스트 ID (신규 스위트) |
|---|---|---|---|
| M01 | §4.2 | A `.051` | T-M01 구성·분할·후보 ≥1 |
| M02 | §4.4 | A `.051` | T-M02 복수 순위 제출·교체 CAS |
| M03 | §4.4 | A `.051`, #156 | T-M03 비대표 `FORBIDDEN` (F-M02) |
| M04 | §4.4 | A `.051` | T-M04 상호 즉시 매칭 원자성 (F-M01) |
| M05 | §4.2·§4.8 | A `.051` | T-M05 대기 만료·Plan 유지 (F-M03) |
| M06 | §3.2·§4.8 | A `.051` | T-M06 선택 6시간 만료 |
| M07 | §6.1·§6.2 | C `.052`, #156 | T-M07 부분 일정·bounds 검증 |
| M08 | §6.4 | C `.052` | T-M08 전원 동의·대리 금지 (F-M05·F-M06) |
| M09 | §6.5 | C `.052` | T-M09 조율 실패·Plan 보존 |
| M10 | §9 | F, D 병행 | T-M10 16인 E2E + F-M01~F-M10 |
| M11 | §3.2 | A `.051` | T-M11 대기 24시간·Plan 시작 상한 |
| M12 | §3.1·§4.4 | A `.051` | T-M12 최초 대표자=생성자 판정 (승계는 T-PD02) |
| M13 | §4.4 | A `.051` | T-M13 낮은 순위 선행 매칭·교체 금지 |
| M14 | §4.1 | A `.051` | T-M14 성별 양측 hard filter·성비 강제 없음 |
| M15 | §4.5 | A `.051` | T-M15 충원·기존 선택/기한 유지 |
| M16 | §3.2·§6.5 | C `.052` | T-M16 조율 24시간·Plan 시작 상한 |
| M17 | §4.3·§6.5 | A·C, #156 | T-M17 실패 후 명시 재참여 |
| M18 | §4.6 | A `.051`, #156 | T-M18 이탈 후 Plan 변경·재참여 |
| PD-M01 A | §3.1·§4.1·§4.2 | A `.051` | T-PD01 성별 무관 면 배정·성별 hard filter 유지 (T-M14 연계) |
| PD-M02 B | §4.6.1 | A `.051`, #156 | T-PD02 승계 원자성·구 대표자 권한 철회·1인 팀 무효화 (F-M11) |
| PD-M03 B | §4.6.2 | A `.051`, #156 | T-PD03 대표자만 참여·누구나 이탈·상태별 경계 (F-M12) |
| PD-M04 B | §6.1·§6.3·§6.7 | C `.052`, #156 | T-PD04 장소명 필수·좌표 nullable·보완 CAS·출석 inconclusive (F-M13) |

기존 회귀: Application/Consent/Reservation/Payment/Meeting/
질문·채팅·출석·정산 스위트와 Q1~Q40 관련 스위트는 각 소유 PR이
영향 범위만큼 실행하고, F가 전체 E2E에서 재확인한다. 테스트를
약화·삭제해 통과시키는 것은 금지한다.

## 11. 승인된 PD-M01~M04, 잔여 PENDING_DECISION, 기술 기본값

PD-M01~M04는 2027-01-02 Owner 승인으로 확정됐다. 이전 동결
기본값 중 PD-M02(무승계)·PD-M03(대표자만 이탈)·PD-M04(좌표
필수)는 승인 결정으로 교체됐고, PD-M01은 기존 기본값이 그대로
승인됐다. 구현자는 교체 전 기본값을 구현하지 않는다.

| ID | 승인 결정 | 계약 절 |
|---|---|---|
| PD-M01 A | 성별 무관 3+3 구성, 기존 성별 선호·상호 호환 유지 | §3.1·§4.1·§4.2 |
| PD-M02 B | 대표자 자격 상실 시 남은 팀원에게 대표권 자동 승계 | §4.6.1 |
| PD-M03 B | 대표자만 풀 참여 가능, 팀원 누구나 이탈 가능 | §4.6.2 |
| PD-M04 B | 최종 만남 장소명 필수, 좌표는 추후 확정 가능 | §6.1·§6.3·§6.7 |

잔여 PENDING_DECISION은 PD-M04 반영에서 분리한 2건뿐이다.
동결 기본값으로 착수 가능하며 어느 항목도 Codex A·C·#156
독립 구현을 막지 않는다. Owner가 다르게 결정하면 해당
기본값만 교체한다.

| ID | 항목 | 동결 기본값 | 영향 범위 |
|---|---|---|---|
| PD-M05 | 좌표 보완 행위자·기한 | 당사자 4인 누구나, 전원 동의 후~예정 종료까지 최초 유효 좌표 CAS 확정 (§6.7) | C `.052` 권한 판정, #156 보완 CTA 노출 |
| PD-M06 | 좌표 미확정으로 만남 시각 도달 시 권리 | 자동 취소·자동 환불·자동 노쇼 없음. 기존 취소 계약 + 출석 inconclusive·이의제기·운영 심사 (§6.7) | C 정산 연계, #156 출석 안내 문구 |

기술 기본값 전체: TD-M01 면 구조(PD-M01 A 구현), TD-M02
참여·선택 대표자 행위(PD-M03 B 구현), TD-M03 팀당 활성 참여
1개, TD-M04 선택 기한 상한·충원 기한, TD-M05 조율 기한 상한,
TD-M06 풀 행 직렬화, TD-M07 결정적 구성·충원 알고리즘, TD-M08
단일 잔류 팀 기한 유지, TD-M09 팀원 후보 조회 허용, TD-M10
승계 시 기존 선택 유지·기한 불연장(PD-M02 B 구현), TD-M11 사진
OFF 시 참여 유지·매칭 차단, TD-M12 기존 신청 경로 게이트,
TD-M13 활동 부분집합 규칙, TD-M14 장소명 필수·좌표 보완 분리
(PD-M04 B 구현), TD-M15 digest 좌표 정규화·null 표지, TD-M16
실패 쌍 재참여 규칙. 각 기본값의 본문은 해당 절이 정본이다.

## 12. 최소 구현 인계 명세

### Codex A (Rolling Matching Pool)

- 입력: 이 문서 §3~§5, §7.1~7.4, §8 경계, §10 T-M01~M06·
  M11~M15·M17·M18·T-PD01~PD03. base main `dbb057b`,
  migration `.051`. PD-M01 A·PD-M02 B·PD-M03 B 승인 반영분
  (§3.1·§4.6) 포함.
- 산출: `.051` migration(테이블·RPC·Worker·inbox relation,
  `team` 대표자 확장·승계 감사 포함), `matching-pool-db.mjs`,
  foundation README 풀 절. Application 생성 계약(§5.1)과 기존
  신청 게이트(§5.2) 포함. 승계는 Team lifecycle TX 부수
  효과로 구현하고 별도 승계 RPC를 만들지 않는다.
- 금지: `.049`·`.050`·`.052` 파일 수정, iOS 수정, 신규 오류
  코드, 취향·AI 랭킹 입력, `.051`의 `.049`·`.050` 선행 병합.
- 완료 보고: clean install·forward upgrade·풀 스위트·영향 회귀
  실행 결과와 NOT_RUN 항목을 분리해 보고한다.

### Codex C (Structured Schedule Negotiation)

- 입력: 이 문서 §3, §5.1, §6, §7, §8 경계, §10 T-M07~M09·
  M16·M17·T-PD04. base main `dbb057b`, migration `.052`.
  PD-M04 B 승인 반영분(장소명 필수·좌표 nullable·§6.7 보완·
  출석 inconclusive) 포함. A의
  Application 생성 계약을 소비하며 A 병합 전에는 fixture로
  개발하고 통합 판정은 A 병합 후 수행한다.
- 산출: `.052` migration(테이블·RPC·Worker·inbox relation,
  `venue_coordinate`·좌표 보완 RPC 포함),
  `schedule-negotiation-db.mjs`, foundation README 조율 절.
- 금지: Application 생성·예약 hook 본문 수정, 대표자 대리 동의
  경로, 자유 텍스트 일정, 신규 오류 코드, 좌표 부재를 동의·
  예약·결제 차단 사유로 구현, 좌표 미확정 자동 노쇼 판정.
- 완료 보고: A와 동일 형식. 예약 충돌·stale consent·동의 누락
  케이스 증거를 포함한다.

### PR #156 (iOS 전체)

- 입력: 이 문서 §7.5 DTO·화면 계약, #163 통지 백엔드 계약.
  head `9399094` 기준으로 풀·조율 화면과 인박스·제한·이의제기
  통지 표시를 통합한다. 별도 매칭/조율 iOS 작업은 만들지 않는다.
  PD 반영: 참여 CTA는 현재 대표자만, 이탈 CTA는 팀원 전원,
  승계 통지 시 권한 재조회, 장소명 필수·좌표 선택 입력,
  좌표 보완 CTA와 미확정 출석 안내를 포함한다.
- A·C 병합 전에는 §7.2 DTO fixture mock으로 구현하고, 실제 BE
  연동 완료를 주장하지 않는다. Fake Provider는 Debug 전용,
  Release 격리 유지.
- 완료 보고: 화면별 호출·상태 갱신 대조표와 NOT_RUN(실서버
  여정) 항목을 분리한다.

### PR #163 (W3 인계)

- #156 병합을 기다리지 않고 W3 백엔드 계약(통지 DTO·inbox
  relation·콘솔 조회)을 동결해 #156에 인계한다. 본문의 iOS 연결
  서술은 이 문서 §8로 대체된다.
- 신규 매칭·조율 백엔드를 포함하지 않는다. 운영자 웹 콘솔은 현
  W3 범위를 유지하며 소유권 충돌이 생기면 별도 보고한다.
- `.049`·`.050`이 A·C보다 먼저 병합되어야 한다(§8 병합 순서).
