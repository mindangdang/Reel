# P0-D 02. 동시성·금전 안전 감사

## 경쟁 12종 판정

안전: ① 동시 Plan 공개, ③ 복수 임시 예약(EXCLUDE), ⑤ 결제·취소
승자 결정 골격, ⑩ savepoint 동의 보존, ⑫ 철회·승격 골격.
결함(수정 완료): ② 삽입 순서 교착·FIFO race, ⑦ 차단 후 webhook
확정, ⑨ barging, ⑪ 재만남 면제 대기 부재.
결함(Owner 필요): ④ 임시 예약 만료 vs 전원 결제(지연 승인
결정성), ⑥ Plan 변경 cascade 정책 선택.
⑧ worker lease는 내부 전이 멱등이나 외부 금전 호출 경계가
결함이었고 포트 계약으로 수정했다.

READ COMMITTED + 행 잠금 + 제약 삼중 방어는 카운트·상태 전이·
배타성에서 실효적이다. 실효가 없던 잠금 없는 검사 구간(FIFO,
fallback, 승인 시각 판정) 중 FIFO·fallback은 이 PR에서
프로토콜을 확정했고 승인 시각은 Owner 항목이다. lock order는
03 §7.1을 단일 정본으로 선언하고 누락 Entity 계층을 배정했다.

## EXCLUDE / btree_gist

로컬 PostgreSQL 16.16 격리 클러스터 실측: 확장 없이는 uuid
GiST 오류, btree_gist 1.7로 정상, 인접 구간 허용, savepoint
복구 정상, 만료 tentative는 released 전이 전까지 점유, empty
range는 CHECK 없으면 허용, 반대 순서 다행 삽입 교착 재현.
Supabase 실환경 확장 가용성·권한은 NOT_VERIFIED이며 OD-B25를
P1/P2 스파이크로 앞당겼다. fallback 프로토콜 확정으로 대체
해소가 가능하다.

## 결제 F1~F16

안전: F2, F3, F5. 부분: F1, F4, F9, F10, F12, F14, F15, F16.
결함: F6(지연 승인, Owner), F8 전제(기회적 해제, 수정 완료),
F11(환불 유일성, 수정 완료), F13(정정 line UNIQUE, 수정 완료).
시각 6종(provider 승인/webhook 도착/DB 반영/결제 기한/임시 예약
만료/확정) 혼동 지점은 지연 승인과 유예 분류이며 Owner 항목이다.
추가 반례(결제 완료 후 새 intent, 금액 불일치 고아 결제, 이중
유출)는 이 PR에서 계약으로 차단했다.
