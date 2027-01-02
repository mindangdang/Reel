# P0-B 02. Plan, Discovery, Application/Consent

> **2027-01-02 OD-M01~M18**: 신규 매칭 진입은 탐색·신청이 아니라 3×3 풀 대표자 선택·상호 즉시 매칭이다. 이 문서의 하드 필터·랭킹·카드·Application 상태 계약은 재사용하되 진입 경로는 [07 계약](../07-od-m01-m18-matching-negotiation-contract.md) §2·§4~§6이 우선한다.

> 정책 근거: PP-OD-25, 12, 12-S1, 15, 06, 07, 07-S1, 16, 08, 08-S1,
> 13, 14, 14-S1, 14-S2, 17, 18.
> 동시성·예약 불변식 상세는 [03-reservation-concurrency.md](03-reservation-concurrency.md).

## 1. 용어 확정 (성립·확정 구분)

승인 문구의 "성립"과 "확정" 경계가 명시되지 않아 이 설계에서 고정한다.
P0-C 정본 통합 시 이 정의를 승인 정책 해석으로 기록할 것을 제안한다.

| 용어 | 의미 | 전이 |
|---|---|---|
| 신청 (apply) | 한 팀의 구성원 1명이 상대 Plan에 신청 | application 생성 |
| 동의 (consent) | 개인이 terms_digest에 명시 동의 | application_consent 행 |
| 동의 완료 (consent complete) | 양 팀 4명 전원 동의 | application.status=consent_complete |
| 결제 대기 (payment pending) | 임시 예약 획득 후 1시간 결제 창 | status=payment_pending |
| 확정 (confirmed) | 전원 결제 완료로 Meeting 생성 | status=confirmed, meeting 생성 |

"최종 성립"(PP-OD-15)은 확정(confirmed)을 뜻하는 것으로 해석한다.
동의 완료만으로는 Meeting이 생기지 않으며, 결제 미완료 시 신청은
종료되고 임시 예약은 해제된다.

## 2. Plan

### 2.1 등록과 부분 공유

- Plan은 team 소유다. 팀원 누구나 작성할 수 있으나 공개(publish)는
  아래 상한과 자격 검사를 통과해야 한다.
- 필수 입력: 활동, 시간 구간 `[start, end)`, 지역 (PP-OD-16 B).
  허위 약속 신고를 지원한다 (PP-OD-16 D, 신고 category에
  `fake_plan` 추가 제안 — 기존 taxonomy rude/fake/unsafe/spam/other의
  fake로 수용 가능하면 신규 category를 만들지 않는다).
- 부분 공유: Plan에는 확장하려는 활동 구간만 저장한다. 원래 약속의
  전체 일정·전후 계획은 저장하지 않으며, 탐색 노출 필드는
  share_scope로 제한한다 (01 §3.2).
- 원래 친구와의 약속은 상대 팀 매칭 실패·신청 종료와 독립적으로
  유지된다. Plan 종료가 팀 해체나 원래 약속 취소를 유발하지 않는다.
- 시간 구간 검증: `end > start`, 과거 구간 공개 금지, Asia/Seoul
  입력·UTC 저장. 최소·최대 구간 길이는 P2 구현 전 수치 확정 대상이다
  (11 문서, 기술 수치로 분류하되 사용자 영향이 크면 Owner 확인).

### 2.2 공개 상태와 상한 (PP-OD-12-S1: 팀당 동시 공개 최대 3개)

상한 계산 기준:

- 산입 대상: `status=published`이고 `expires_at > now()`이며
  시간 구간이 아직 끝나지 않은 Plan.
- 비산입: draft, paused, expired, closed.
- publish TX는 team 행을 `FOR UPDATE`로 잠근 뒤 산입 개수를 세어
  3개 미만일 때만 전이한다. 동시 publish 요청은 team 행 잠금으로
  직렬화되어 상한을 위반할 수 없다 (INV-PP-02).
- 만료 worker가 지난 Plan을 expired로 전이하되, 상한 판정은 worker
  실행 여부와 무관하게 시간 조건으로 계산한다. 즉 worker 지연이
  상한을 부당하게 막거나 풀지 않는다.

### 2.3 Plan 변경과 version

- 수정은 새 plan_version을 만든다. published Plan의 수정은
  탐색 노출 내용을 바꾸므로, 진행 중 application이 참조하는
  version은 불변으로 남는다.
- 신청 이후 대상 Plan이 변경되면 §4.4의 재동의/종료 규칙을 따른다.
- Plan pause/close 시 신규 신청을 차단하고, 진행 중 신청은
  §4.4에 따라 종료 또는 재동의로 처리한다.

## 3. Discovery

### 3.1 진입 자격과 하드 필터

탐색 진입 전 본인 인증과 얼굴 확인을 요구한다 (PP-OD-13 A).
후보 Plan 노출은 아래 하드 필터를 전부 통과해야 한다. 하나라도
실패하면 결과에서 제외하며, 제외 사유를 상대에게 노출하지 않는다.

| 필터 | 술어 |
|---|---|
| 인증 자격 | 양 팀 전원이 PASS+얼굴 확인 완료, 만 19세 이상 (PP-OD-18) |
| 사진 공개 | 양 팀 전원이 사진 공개 동의 ON (PP-OD-14-S1). OFF 팀은 추천·탐색 제외 |
| 계정 자격 | 제한·삭제대기·미성년 계정 제외 |
| 차단 | 어느 방향이든 block 존재 시 제외. 지인 차단 해시는 foundation 구현 근거가 없어 도입 전까지 필터에서 제외한다 (09 보완 행) |
| 공유 구성원 | 두 팀에 공통 구성원이 있으면 제외 (기존 Q1 원칙) |
| 자기 팀 | 자기 팀 Plan 제외 |
| 일정 충돌 | 탐색 팀 구성원의 확정 예약과 겹치는 Plan은 제외 또는 후순위 — 제외를 기본안으로 한다. 단 임시 예약(tentative)은 제외 사유가 아니다 |
| 성별 조건 | §3.2 hard filter (PP-OD-08-S1) |
| 시간 유효성 | 구간이 미래이고 신청 가능한 Plan만 |

### 3.2 성별 조건 hard filter (PP-OD-08, 08-S1)

- 성비 강제는 없다. 사용자가 선택한 성별 조건만 hard filter로 적용한다.
- 조건 단위 분석: 개인 선호를 그대로 쓰면 팀원 2명의 선호가 충돌할 수
  있다. **Plan 단위 조건**은 OD-B4 A로 확정됐다 (P0-C). Plan 공개 시
  팀이 상대 팀 구성에 대한 조건(예: 허용 구성 집합)을 정하고,
  plan_version에 snapshot한다. 개인 선호는 Plan 조건 작성 시
  초기값 제안으로만 쓴다.
- 상호 조건: 탐색 결과는 양방향을 모두 통과해야 한다.
  내 Plan 조건이 상대를 허용하고, 상대 Plan 조건이 내 팀을 허용할 때만
  노출한다. 단방향이면 조건을 건 팀이 원치 않는 상대에게 노출되는
  비대칭이 생긴다.
- 판정 입력은 PASS 검증 성별만 사용한다. 자기신고 성별은 필터 입력으로
  쓰지 않는다.
- 조건 미설정의 의미와 허용 구성 표현 방식은 Sprint 1 Owner
  결정 3(2026-12-25, 레지스트리 §0.3)으로 확정됐다: 허용 구성
  집합으로 표현하고 미설정은 제한 없음이며 양측 조건을 모두
  충족해야 한다.

### 3.3 랭킹과 pagination

초기 추천은 규칙 기반 필터링 + 유사도 랭킹이다 (AD-06).

- 하드 필터 통과 후 결정적 점수: 시간 구간 겹침 정도, 지역 근접
  티어(같은 구/인접/같은 시), 활동 코드 겹침 수의 가중합.
  취향 메타데이터 겹침은 OD-B16 결정 전까지 랭킹 입력에서
  제외한다 (P0-D). 정확한 GPS는 입력으로 쓰지 않는다 (기존 Q9 유지).
- 결정적 정렬: `(score DESC, starts_at ASC, plan_id ASC)`.
  같은 입력이면 같은 순서다.
- Cursor pagination: keyset cursor에 `(score, starts_at, plan_id,
  query_epoch)`를 담는다. (P0-D) cursor는 서버 서명(HMAC)으로
  발급하고, 매 페이지 현재 하드 필터(차단·동의·공개 상태·자격)를
  재평가한다. query_epoch는 정렬 안정성 용도로만 한정하며 stale
  snapshot 열람을 허용하지 않는다.
- 오래된 결과 재검증: 신청 시점에 서버가 하드 필터·Plan 상태·version을
  전부 재검증한다. 탐색 결과는 신청 가능을 보장하지 않으며,
  재검증 실패는 존재 비공개 오류로 반환한다 (08 §3).
- 노출 기록(discovery_impression)은 랭킹 공정성·평가용으로 남기되
  개인 신호 학습에는 쓰지 않는다. 보존 기간은 11 문서.

ML 도입 조건 (현재 미충족): 노출·신청·확정 로그가 통계적으로 유의한
규모로 쌓이고, 규칙 기반 대비 오프라인 평가(신청 전환율, 확정률)에서
개선이 입증되며, 개인 신호 사용 범위에 대한 Owner 결정(OD-01 잔여)이
있을 때만 검토한다. 데이터 요구량·평가 방법은 그 시점에 별도 문서로
제안한다.

### 3.4 탐색 사진과 AI 사진 (PP-OD-14, 14-S1, 14-S2)

- 공개 필드: 닉네임, PASS 검증 나이·성별, 프로필 사진, 취향
  메타데이터, 팀 소개 (PP-OD-14 A).
- 사진 접근은 탐색 인가 관계 안에서만 발급한다. 발급·만료·철회는
  08 §3.3 계약을 따른다. 인증·얼굴 확인 원본은 어떤 탐색 관계에도
  발급하지 않는다.
- AI 생성 사진은 `photo_kind=AI_GENERATED` 메타데이터와 함께 허용하고
  클라이언트 표시(배지)를 계약으로 강제한다 (PP-OD-14-S2 B).
  표시 메타데이터는 서버 응답 필드로 내려보내며 클라이언트가 임의로
  숨길 수 없게 한다.
- AI 사진은 얼굴 확인·본인 인증의 입력이 될 수 없다. 얼굴 확인은
  별도 촬영·검토 경로만 사용하며, AI 사진 등록이 인증 상태를
  변경하지 않는다.
- 실제 본인 사진 최소 1장 필수, AI 사진은 표시 후 추가만 허용한다
  (OD-B3 A 확정, P0-D stale 정정).
  스키마는 photo_kind 카운트 검사로 어느 선택이든 수용 가능하다.

## 4. Application and Consent

### 4.1 신청

- 팀원 1명이 신청할 수 있다 (PP-OD-15 B). 신청자는 자기 팀 Plan과
  상대 Plan을 지정한다.
- 신청 시점 재검증: §3.1 하드 필터 전부, 양 Plan published,
  version 최신 여부, 차단·제한 상태. 실패 시 존재 비공개 오류.
- 복수 신청 허용 (PP-OD-07 B). 같은 Plan 쌍의 활성 신청 중복은
  금지한다: UNIQUE(applicant_plan_id, target_plan_id) where status가
  활성. 종료된 신청 이후 재신청은 새 행으로 허용하되, 거절 후
  재신청 쿨다운은 11 문서 Owner 확인 항목이다.
- 신청 생성과 동시에 신청자의 동의 행을 기록한다. 신청 행위는
  신청자 본인의 명시 동의로 간주하되, terms_digest가 바뀌면
  재동의가 필요하다.
- 동의 기한(consent_deadline): 신청 후 일정 시간 내 전원 동의가
  없으면 expired. 수치(예: 24시간 또는 만남 시작 전 마감 중 이른 쪽)는
  11 문서에서 Owner 확인 대상으로 분리한다. 단 만남 시작 이후까지
  동의 대기가 이어지는 전이는 금지한다.

### 4.2 동의 수집과 확정 경로

```text
applied ──(상대 팀원 1명 이상 동의)──▶ consenting
consenting ──(4명 전원 동의)──▶ consent_complete
consent_complete ──(임시 예약 획득 성공)──▶ payment_pending (1시간)
consent_complete ──(예약 충돌)──▶ consent_complete 대기 (03 §3)
payment_pending ──(전원 결제)──▶ confirmed (Meeting 생성)
payment_pending ──(기한 만료/취소)──▶ payment_failed / withdrawn
어느 활성 상태든 ──(거절/철회/만료/무효화)──▶ declined/withdrawn/expired/invalidated
```

- 상대 팀 수락은 상대 팀원 개인 동의의 집합이다. 별도의 팀 단위
  수락 행을 만들지 않는다. 전원 명시 동의가 최종 성립 조건이다
  (PP-OD-15). 묵시 동의·타임아웃 동의는 없다.
- 동의 대상 snapshot: terms_digest는 양 plan_version digest, 시간 구간,
  지역, 활동, 방지금 금액·환불 규칙 version의 해시다. 동의 행은
  이 digest에 묶인다 (INV-PP-05).
- 동의 완료 TX는 임시 예약 획득을 시도한다 (03 §3). 획득 성공 시
  payment_deadline = now()+1시간 (PP-OD-02-S1), 단 만남 시작을
  넘길 수 없다 (경계 조건은 04 §3.2, 11 문서).

### 4.3 철회·거절 노출 (PP-OD-07-S1 A)

- 철회·거절 시 상대 팀에는 **결과만** 알린다. 누가 거절했는지,
  사유는 공개하지 않는다.
- 개인별 동의 여부 노출 범위: 자기 팀 내부에서는 동의 진행 상태를
  볼 수 있다(팀 운영에 필요). 상대 팀에게는 "동의 진행 중 / 완료 /
  종료"의 팀 단위 상태만 투영한다. 상대 팀원 개인의 동의·거절 행위는
  어떤 API 응답·알림·inbox payload에도 포함하지 않는다.
- 알림 문구는 결과 중심의 중립 문구만 사용한다. 거절 사유 입력
  필드 자체를 만들지 않아 유출 경로를 차단한다. 신고는 별도 경로다.
- 무응답 만료도 같은 투영을 따른다. 거절과 만료를 상대가 구분할 수
  없게 하는 것이 기본안이며, 구분 허용 여부는 11 문서 확인 항목이다.

### 4.4 Plan 변경·차단·해체 cascade

| 사건 | 성립 전 (confirmed 이전) | 성립 후 (confirmed) |
|---|---|---|
| Plan 시간·지역·활동 변경 | terms_digest 변경 → 기존 동의 무효, 재동의 요구 또는 신청 종료 중 팀이 선택 (PP-OD-17). 기본안은 자동 종료 후 재신청 안내 | 전원 재동의 필요 (PP-OD-17). 재동의 실패 시 취소 규칙(04 §5) 적용 |
| Plan pause/close | 진행 중 신청 invalidated | 영향 없음 (Meeting은 snapshot으로 유지) |
| 팀 해체 | 공개 Plan closed, 진행 중 신청 invalidated | Meeting·obligation 유지. 참석·정산 의무 소멸 없음 |
| 차단 | 양방향 신청 invalidated, 탐색 제외 | 안전 취소 심사 경로 (04 §5.3). 자동 무효화하지 않음 |
| 계정 제한 | 신규 동의·신청 차단, 진행 중 신청은 만료까지 유지하되 결제 진입 차단 | 정산·이의제기 경로 유지 |
| 사진 공개 OFF 전환 | 탐색 제외. 진행 중 신청은 유지하되 신규 신청 차단 | 영향 없음 |

동시 수락·중복 신청·차단 경합의 TX 수준 처리는 03 문서 interleaving을
따른다.

### 4.5 상태 전이표

| 현재 | 사건 | 다음 | 부수 효과 |
|---|---|---|---|
| (없음) | 신청 | applied | 신청자 동의 행, 상대 팀 알림(결과 투영) |
| applied/consenting | 개인 동의 | consenting 또는 consent_complete | 4명 도달 시 임시 예약 시도 |
| applied/consenting | 개인 거절 | declined | 상대에 결과만 통지 |
| applied/consenting | 신청 팀 철회 | withdrawn | 상대에 결과만 통지 |
| applied/consenting | consent_deadline 경과 | expired | worker 전이, 결과만 통지 |
| consent_complete | 임시 예약 획득 | payment_pending | obligation 4행 생성, 결제 기한 시작 |
| payment_pending | 전원 결제 완료 | confirmed | Meeting·Group·chat_room 생성, 예약 승격 |
| payment_pending | 기한 만료 | payment_failed | 임시 예약 해제, 결제분 환불 개시 (04) |
| payment_pending | 취소 | withdrawn | 임시 예약 해제, 환불 규칙 적용 |
| 활성 상태 | 차단·해체·Plan 종료 | invalidated | 사유 코드는 내부 기록, 상대 투영은 결과만 |
| confirmed | (종료 상태 아님) | Meeting 생명주기로 이관 | application은 불변 기록 |

종료 상태(declined/withdrawn/expired/invalidated/payment_failed)에서
나가는 전이는 없다. 재신청은 새 application이다.

## 5. Meeting 조건 도출 (동의 대상 확정)

두 Plan의 구간이 동일하지 않을 수 있으므로, 신청 시점에 Meeting
조건을 도출해 application snapshot으로 저장하고 terms_digest에
포함한다. 동의·예약·채팅 개방·환불 기준은 전부 이 snapshot을 쓴다.

- 시간 구간: 두 Plan 구간의 교집합 `[max(start), min(end))`.
  교집합 길이가 최소 만남 길이(제안 60분, 수치 확정은 P2) 미만이면
  신청을 거부한다.
- 지역: 양쪽 region_code가 같으면 그 값, 한쪽이 anywhere이면
  상대 값, 서로 다르면 신청을 거부한다. 지역이 다른 약속의 결합은
  탐색 하드 필터에서 제외한다.
- 활동: 활동 코드 교집합을 기본으로 하고, 교집합이 비면 신청
  Plan의 활동을 snapshot한다. 상대 팀은 동의 화면에서 이를 확인한다.
- 장소: 신청 단계에서는 지역까지만 확정한다. 상세 장소는 확정 후
  meeting_venue로 설정한다 (06 §2.2, 01 §3.4).

## 6. Plan 공개 동의와 신청 dedupe

- Plan 공개와 성별 조건 변경은 팀원 양쪽의 명시 승인이 필요하다.
  1인의 행위로 상대 팀원의 프로필이 탐색에 노출되지 않는다.
  기존 조건 approval 패턴을 승계한다. 수정으로 조건이 바뀌면
  재승인 전까지 탐색 노출을 중단한다.
- 사진 공개 동의 OFF는 공개 자체를 막지 않고 탐색 제외로 처리한다
  (PP-OD-14-S1). 공개 precondition과 탐색 필터를 구분한다.
- 대칭 중복 신청 금지: 정규화된 Plan 쌍
  `(least(plan_a,plan_b), greatest(plan_a,plan_b))`에 대해 활성
  application은 최대 1개다. A→B와 B→A 동시 신청은 같은 신청으로
  수렴하거나 후순위를 거부한다.
- 활성 신청 상한과 동의 완료 후 미결제 반복 남용 처분은
  OD-B23으로 분리하되, rate limit과 미결제 이력 기록은 지금 설계에
  포함한다.
- 탐색 조회 입력에는 기준 plan_id를 필수로 받는다. 상호 성별
  필터·일정 충돌·공유 구성원 판정은 기준 Plan의 팀을 기준으로 한다.
  query_epoch snapshot은 근사이며, 페이지 간 중복·누락이 완전히
  제거되지 않음을 계약에 명시한다. 신청 시점 재검증이 정본이다.
- AI 사진만 등록한 사용자는 실제 사진 최소 1장 요구(OD-B3 A 확정)에 따라
  탐색 노출에서 제외한다. PP-OD-14의 실제 사진 공개를
  기본 동작으로 유지하기 위함이다.
- 확정 시 cascade: Meeting이 확정되면 참가자 4명의 시간 겹치는
  다른 활성 application은 invalidated로 종료하고 결과만 통지한다.
  겹치지 않는 신청은 유지된다.
- 재동의 상태: Plan 변경으로 digest가 바뀌면 application은
  `reconsent_required` 상태가 되고, 새 digest에 대한 전원 동의가
  다시 필요하다. 구 digest 동의 행은 이력으로 남는다.
  consent_complete 상태에서도 철회·거절 전이가 가능하며,
  개인 동의 철회는 신청 전체 종료로 처리한다.
- application의 confirmed는 종료 상태다. Meeting 취소 후 같은
  Plan 쌍 재신청은 새 application으로 허용한다.
- Plan 전이: draft→published/paused/closed, published→paused/
  expired/closed, paused→published(재승인+상한 검사)/closed.
  expired·closed는 종료 상태다.
