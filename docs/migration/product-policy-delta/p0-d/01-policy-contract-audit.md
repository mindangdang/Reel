# P0-D 01. 정책·계약·상태머신·시간 경계 감사

## 승인 50개 전수

추적표(p0-b/00 §4) 50/50 존재, C-01~71 집계·누락·중복 없음은
기계 검증했다. 정책별 판정은 OK 14 / 부분(기본안 혼입·잔여) 31 /
모순·누락 5이며, 모순은 전원 명시 동의 의미, 결제 기한 기산점,
변경 cascade, Group 투표 모델, 정산 모델이다. 폐기 정책(자동
라운드·묵시 동의·크레딧·ASSIGN·독립 일상 공유)이 정본 §0에서
활성으로 잔존한 사례는 없었다. 부모·하위 결정의 대체 관계 표기가
추적표에 없는 점은 P2로 기록한다.

집중 16종: 공개 Plan 3, 방지금 1만원, 질문 3개, 일상 공유형
당사자 전용, 수신자 즉시 공개, 애프터 신청·수락은 결함 없음.
전원 명시 동의·1시간 기한은 P0, 나머지는 잔여 결정과 연결된
부분 판정이다 (05 등록부 참조).

## 상태머신

정상 경로 골격은 도달 가능하고 terminal 재활성화 금지 원칙은
명시됐다. 누락 전이는 reconsent_required enum, obligation held
진입·출구, intent 늦은 승인, refund 재시도, answer tombstone,
chat 취소 전이, cancel_review 시간 경과, interest 무효화, vote
결정 변경, friendship 재활성 등이며, 이 PR에서 핵심 모델
(group_retention_vote 회차 식별, settlement line version, held
보류)을 수정했고 나머지는 해당 단계 entry condition으로
05 등록부에 남겼다.

## 시간 경계

등호가 정의된 경계는 Plan [start,end), 15분 이상, 채팅
[opens,closes), 호감 opens·closes 정각, Group deadline 정각이다.
미정의는 6시간 환불 정각, 결제 기한 정각 승인, grace_until 정각,
동의 기한, 질문 창 구간이다. `now()`(TX 시작 시각) 표기는 잠금
후 `clock_timestamp()` 재판정으로 이 PR에서 정정했다. 기간은
절대시간 duration으로 선언했다. 등호의 사용자 불리 방향 선택은
Owner 확인 항목이다.

## PP-C 완성도

PP-C-01~27은 Principal·인가 골격은 있으나 Capability·IO 스키마·
precondition·계약별 오류·retry·side effect·audit가 계약별로
비어 있어 03 §0.2의 주장은 과장이다. 이 PR에서 PP-C-04 기준
Plan, PP-C-07 principal·확정 전 취소, PP-C-09 due 검사, PP-C-12
lock, PP-C-14 미디어 결합을 정정했다. 나머지 필드 완성은 각
구현 단계 entry condition이다.

PP-C-28~34 판정: A(동결 차단) PP-C-28 venue_set, PP-C-29
settlement.appeal, PP-C-32 중 reunion.decline·withdraw.
B(단계 착수 전 상세화) PP-C-31(P6 전), PP-C-33(P3 전),
PP-C-34(P1 종료 전). C(구현 시 결정) PP-C-30(공개 필드는 B
수준 고정), PP-C-32 중 group.get.

## C-01~71 대응

집계 RETAIN 37/MODIFY 20/SUPERSEDE 12/DEFER 2는 정확하다.
RETAIN 의심(C-11·22·23·34·37·38·39·44·59·61·62·66·71)과
연결 부정확(C-07·19·21·53·54·56·57)은 행별 증거 범위 명시를
P2로 남겼다. 기존 ID 의미의 조용한 변경은 발견되지 않았다.
