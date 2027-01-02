# Product Policy Delta — 2026-12-24 정책 전환 P0-A / P0-A.1 / P0-B / P0-C

> 기준선: main `04eae9a` (PR #114·#115·#116 병합). 승인 36개를 [04 §0](04-owner-technical-decisions.md), 추가 8개를 §0.1, P0-C 추가 6개(OD-B1~B6)를 §0.2에 기록해 총 50개 승인 선택이 정본이다. P0-C에서 01·03·05·06 정본과 decision-register §18에 통합했다. Owner 확정 정책은
> [01_PRODUCT_SPEC §0](../01_PRODUCT_SPEC.md)과
> [decision-register §16](../phase2b/domain-model/decision-register.md)에 정본화했다.
> 이 디렉터리는 그 정책의 영향 분석·미결정 등록·로드맵 매핑과 P0-B 기술 설계([p0-b/](p0-b/00-design-overview.md))다.
> 제품 코드·migration·workflow 변경은 없으며, R2 `LOCAL_COMPLETE` 미선언,
> PR #110 Draft 보존, 기존 R3~R6 구현 보류, 공식 Gate 기준 유지가 전제다.

## 확정 정책 요지

친구와 이미 잡은 약속을 미팅으로 확장한다(자만추). 약속마다 이용 가능, 일부
활동·시간대만 공유, 날짜·지역·시간이 비슷한 팀 추천 + 스크롤 탐색, 오프라인 만남
성사, 현금 10,000원 노쇼 방지금, 사전 온라인 친밀감 강제 없음, 사진·취향 탐색 +
자발적 제한 N 질문, 만남 전 특정 시점부터 연락용 채팅, 만남 중간/이후 개인별 호감
확인 + 앱 내 애프터 신청.

P0-A.1(2026-12-25)에서 Owner가 36개 정책을 승인해 Team/Plan 분리, 신청·수락,
개인당 현금 방지금·결제·환불, 탐색 공개, 질문·채팅·호감·애프터, Group 유지·
재만남, MVP 범위가 확정됐다. PP-OD-05(피해팀 분배)는 법률·PG 검토 후 확정으로
남고, 수치·세부 규칙 일부와 PP-TD-01~16은 [04](04-owner-technical-decisions.md)
§4에 미해결 쟁점으로 분리했다.

## 문서 구성

| 문서 | 내용 |
|---|---|
| [01-policy-delta-classification.md](01-policy-delta-classification.md) | 기준선 감사, 문서 상태 vs 코드 상태, 요구사항·결정 ID 408개 분류 |
| [02-technical-impact-1-5.md](02-technical-impact-1-5.md) | 영역 1~5 영향 분석 + 재사용 매트릭스 39행 |
| [03-technical-impact-6-10.md](03-technical-impact-6-10.md) | 영역 6~10 영향 분석 + 재사용 매트릭스 34행 |
| [04-owner-technical-decisions.md](04-owner-technical-decisions.md) | 승인 50개 레지스트리(§0 36개 + §0.1 8개 + §0.2 6개), PP-OD-01~26 이력·상태, PP-TD-01~16, 미해결 쟁점 |
| [05-roadmap-mapping.md](05-roadmap-mapping.md) | P0~P8 단계, R0~R11·공식 Phase/Task/Gate 매핑 |
| [p0-b-handoff.md](p0-b-handoff.md) | P0-B 자족 handoff (착수 조건 포함, 역사 기록) |
| [p0-b/00-design-overview.md](p0-b/00-design-overview.md) | P0-B 기술 설계 13개 문서 (도메인·동시성·결제·질문/채팅·호감/애프터·Group·API/보안·재사용·검증·미해결·설계 검토) |
| [06-contract-supersession.md](06-contract-supersession.md) | 기존 C-01~C-71 ↔ PP-C-01~34 대응표 (P0-C), §4 OD-M 대응 |
| [07-od-m01-m18-matching-negotiation-contract.md](07-od-m01-m18-matching-negotiation-contract.md) | OD-M01~M18 3×3 Rolling Pool·일정 조율 정책/기술 계약 동결, API·DB·iOS·소유권·추적표·E2E 수용 계약 (2027-01-02) |
| [p0-c-handoff.md](p0-c-handoff.md) | P0-C 정본 통합 handoff (소비 완료, 역사 기록) |
| [p0-d-handoff.md](p0-d-handoff.md) | P0-D 독립 검증 handoff |

## 분류 결과 (ID 408개)

| 분류 | 개수 |
|---|---|
| RETAIN | 196 |
| MODIFY | 117 |
| SUPERSEDE | 66 |
| DEFER | 15 |
| OWNER_DECISION_REQUIRED | 14 |

핵심 충돌은 자동 라운드 vs 탐색, Q11 6시간 묵시 동의, Q13 ASSIGN 자동 성립,
Q12/D-08 크레딧 escrow vs 현금 방지금, 조건 기반 매칭, 일상 공유·미션, Friendship
상호 호감 vs 중간 호감+애프터, 채팅 시점·탐색 사진 공개의 8건이다. 충돌 대부분은
미구현 설계 층(R3~R6)에 있고, foundation migration `.001`~`.016`에는 크레딧·매칭
코드가 없어 R1/R2 자산은 대체로 재사용 가능하다.

## 기존 구현 재사용·변경 범위 요지

- **유지**: 계정·세션·capability, 초대 토큰·선택 대기, 팀·활성 쌍 유일성, 일정·활동·
  지역 정규화/검증, 차단·공유 구성원 제외 원칙, guard·receipt·outbox·inbox·journal,
  `[start,end)` 예약 의미, 사진 비공개 버킷+Edge 재인가, GPS 지역 단위 원칙.
- **수정**: 동의 문구, 프로필·취향 메타데이터, 사진 공개 인가(탐색 관계 신설), 최대
  4팀 상한의 의미, 해체·차단 cascade, lock order 골격의 약속/신청 행 번역, ASSIGN
  원자 commit의 상호 수락 확정 번역, disclosure matrix, API 계약군.
- **대체**: `team_condition_state` 팀당 단일 행 모델(약속 단위 개체 필요), TEAM-13
  기존 친구 팀 구성 신설, 크레딧 지갑→현금 내역.
- **폐기후보**: Round/CandidatePair/Ballot 상태 기계, 6시간 묵시 동의·seal, 후보 상한
  ≤3, 시간대 교집합 자동 확정, `balance_wait`, R3 크레딧 원장·Hold 설계(불변식
  사고방식만 승계), 레거시 Expo 탐색·pilot-payments.
- **신규**: Plan 모델, 추천·탐색 인가, 신청·수락 상태머신, 현금 결제·환불·정산
  (가상 크레딧 계약의 단위 변경 재사용 금지), 질문 N 서버 계약, 시간 기반 채팅 전이,
  참석 판정·개인 호감/애프터.

행 단위 판정과 근거는 02 §6, 03 재사용 매트릭스가 정본이다. 영역 6의 법률·회계·
소비자보호 항목은 결론이 아니라 OD/TD 질문으로만 등록했고, 결제 공급자는 `UNKNOWN`이다.

## 다음 단계

P0-B 기술 설계는 [p0-b/](p0-b/00-design-overview.md)에, P0-C 정본
통합은 01·03·05·06과 decision-register §18에 반영됐다. 이는
문서 통합 완료를 의미하며 구현 완료나 설계 동결이 아니다.
다음은 P0-D 독립 검증([p0-d-handoff.md](p0-d-handoff.md))이며,
어느 단계도 Gate GO 선언이 아니다.
