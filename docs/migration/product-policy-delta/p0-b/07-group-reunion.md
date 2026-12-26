# P0-B 07. Group and Reunion

> 정책 근거: PP-OD-26-S1, 26-S2, 26-S3, 10-S2.

## 1. 개념 분리

| 개념 | 의미 | 생명주기 |
|---|---|---|
| Team | 지속 2인 관계 | 초대·선택으로 생성, 해체까지 |
| Meeting | 실제 만남 1회차 | 확정→종료/취소 |
| Group | Meeting으로 만난 4인의 관계 컨테이너 | 형성→유지 투표→유지/해소 |
| ChatRoom | Meeting 단위 임시 채팅 | 개방→종료 (05 §4) |
| Friendship | 개인 쌍 관계 | 애프터 성립→종료 (06 §4) |

- Group은 Meeting 확정 시점에 formed 상태로 생성하되, 유지 투표와 재만남 자격은 실제 만남이 성립한 경우에만 열린다. 취소된 Meeting과 양 팀 모두 참석 확인이 없는 Meeting에서는 Group을 dissolved로 전이하고 투표를 열지 않는다. 실제로 만난 적 없는 상대와 탐색 자격을 우회해 재만남·면제를 반복하는 경로는 만들지 않는다.
  최초 Meeting 참여 관계와 지속 Group은 별개 행이다.
- Group Chat 종료가 Group 자동 종료를 의미하지 않는다.
- Group이 해소돼도 Meeting·정산·신고·이의제기 기록은 보존한다.
  전원 유지 동의가 없더라도 기존 기록이 유실되지 않는다.

## 2. Group 유지 투표 (PP-OD-26-S1 B)

- 전원이 유지 의사를 표시한 경우에만 Group을 유지한다.
- 투표 생성: Meeting 종료 시점에 retention_voting으로 전이한다.
  양 팀 각각 최소 1명의 참석 확인을 개시 조건으로 두는 것과
  불참자 투표 자격은 OD-B6 잔여로 P6 착수 전 확정한다
  (승인 문구는 24시간·전원 동의·미응답/거절 해소까지다).
- 투표 기한: Meeting 종료 후 24시간 (OD-B6 B 확정, 기존 7일 권장안 교체). 기한 내 미응답은
  유지 의사 없음으로 처리해 Group을 해소한다. 묵시 유지 없음.
- 거절: 1명이라도 decline이면 기한을 기다리지 않고 해소할 수 있다.
  단 거절 사실과 거절자는 다른 구성원에게 공개하지 않는다.
  결과(유지/해소)만 통지한다.
- 전원 retain 도달 TX에서 retained로 전이한다. 동시 투표 경합은
  group 행 잠금으로 직렬화한다.
- 탈퇴: retained Group 구성원은 언제든 탈퇴할 수 있다. 탈퇴자가
  생긴 Group의 유지 여부(3인 유지 vs 해소)는 11 문서 확인 항목이며,
  기본안은 해소다. 재만남은 4인 전제가 정책이므로 3인 재만남을
  만들지 않는다.
- 차단: 구성원 간 차단 발생 시 Group은 해소 경로로 들어가고,
  재만남 제안을 차단한다. 차단 사실은 공개하지 않는다.
- 계정 삭제: 삭제 계정 구성원이 있으면 Group을 해소하되 기록은
  pseudonym 참조로 보존한다.

## 3. 재만남 (PP-OD-26-S2, 26-S3)

### 3.1 제안과 동의

- retained Group 구성원 1명이 재만남을 제안할 수 있다.
- 제안 snapshot: 시간 구간, 지역, 활동, 면제 요청 여부를
  terms_digest로 묶는다. 제안 변경은 새 제안이다.
- 성립은 전원 명시 동의가 필요하다. 동의 행은 meeting 동의와
  waiver 동의를 분리해 기록한다 (reunion_consent).
- 거절·미응답 노출은 결과만 공개한다. 제안 만료 기한 수치는
  11 문서로 분리한다.

### 3.2 방지금 면제 (PP-OD-26-S3 C)

- 전원이 면제에 동의한 경우에만 방지금이 면제된다.
- 면제 동의 범위: 해당 재만남 1회차에만 적용된다. 이후 재만남은
  다시 동의가 필요하다.
- 면제 철회: 확정 전에는 동의를 철회할 수 있으며, 철회 시
  면제 없는 재만남으로 자동 전환하지 않는다. 제안은 종료되고
  새 제안이 필요하다. 돈이 걸린 조건 변경을 묵시로 바꾸지 않기 위함이다.
- 원자적 확정: 전원 meeting 동의 + 전원 waiver 동의 도달 TX에서
  임시 예약을 획득하고, obligation 4행을 waived로 만들며,
  Meeting을 확정한다. 결제 창이 없으므로 tentative에서 confirmed로
  같은 TX에서 승격한다.
- 면제되지 않은 재만남: 일반 신청과 같은 결제 흐름(04 문서)을
  따른다. 동의 완료 후 1시간 결제, 전원 결제 시 확정.
- 일정 충돌·중복 재만남: participant_reservation EXCLUDE 제약이
  동일하게 적용된다. 같은 Group의 복수 재만남 제안은 허용하되
  겹치는 시간의 확정은 하나만 가능하다.

### 3.3 면제 Meeting의 참석·안전 정책

- 면제 Meeting도 참석 판정(06 §2), 질문·채팅(05 문서), 호감·애프터
  (06 §3–4) 정책을 동일하게 적용한다.
- 몰수할 방지금이 없으므로 노쇼 시 금전 제재는 없고, 반복 노쇼
  제재(계정 제한 등) 정책은 11 문서로 분리한다.
- Group 유지 투표는 재만남 Meeting 종료 시 다시 수행한다.
  유지 동의는 회차마다 새로 받는다.

## 4. 상태 전이표

| Entity | 전이 |
|---|---|
| group | formed → retention_voting → retained / dissolved; retained → (재만남 종료 시) retention_voting; 어느 상태든 차단·탈퇴·삭제 시 dissolved |
| reunion_proposal | proposed → consenting → payment_pending(비면제) → confirmed / payment_failed / declined / expired / withdrawn / invalidated. 면제 확정은 consenting에서 confirmed로 직접 전이. obligation은 reunion_proposal_id를 참조한다 |

종료 상태(dissolved, declined 등)에서 나가는 전이는 없다.
해소된 Group의 재결성은 새 Meeting을 통해서만 가능하다.
