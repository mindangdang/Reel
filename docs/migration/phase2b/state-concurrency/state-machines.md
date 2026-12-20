# 상태 모델

[transitions.json](transitions.json)이 전이표다. 각 행은 출발·도착 상태, 이벤트와 호출 주체, 가드, 같은 트랜잭션의 결과, INV·API·오류·구현 Task·[경계](transaction-boundaries.md)를 갖는다. 복수 도착 상태는 사건 종류 또는 검증 결과별 대안이다. API 목록이 비어 있는 행은 내부 함수이며 공개 RPC를 추가한다는 뜻이 아니다. 상태명·내부 표현·오류 우선순위는 B2 기술 제안이다. TR-02/03/15/37/44/51과 그 밖의 PD 조건은 [Owner 결정](pending-decisions.md)이 필요한 분기다.

| 도메인 | 초기·중간·종료 상태와 의미 | 시간·재시도 식별자 |
| --- | --- | --- |
| Account / Signup / PASS / Face | 계정 `active` 또는 정책상 `restricted`, 삭제 요청 `deletion_pending`, 집행 선점 `deleting`, 완료 `deleted`. Registration은 `uncommitted → committed`로 별도 확정. PASS `new → pending → verified/failed/expired`, Face `new → review → verified/rejected/expired`는 각각 개별 시도의 수명. MatchingEligibility는 가입·유효 PASS·유효 얼굴·계정 제한을 평가하는 C-50 파생값 | 본인·시도 ID·account epoch. 새 시도는 새 ID, 늦은 결과는 상태/세대 가드로 폐기. 시도 유효기간·재인증 정책은 PD-09. 삭제 worker는 요청 ID와 epoch로 재개 |
| Invitation / Acceptance / Selection | `new → open`; 가입·링크 미리보기는 조회. `accepted`는 선택 대기, `selected`는 팀 확정 완료. `declined/cancelled/expired/closed_unselected`는 종료. 초대와 대기 상태는 논리적으로 분리해도 합성 상태는 표와 동일. 배치는 최대 5개의 초대 컨텍스트이며 하위 상태로 진행을 표시 | invite/acceptance ID와 revision. 열림 기한 이후 수락 차단. 수락 후 선택 기한 및 취소·재발급은 PD-01 |
| Team / Membership | `absent → active → disbanded`. 정렬된 두 사람은 고정, 활성 소속은 Team의 활성 상태에서 파생. 해체는 소속 종료 시각을 기록하되 과거 두 사람 참조 보존. 같은 쌍 재구성은 별도 Team | team_id, 해체 1회. 활성 만료 없음. 원래 팀원의 허용된 해체 재시도는 이전 성공 확인 |
| Condition / Version / Approval | `none → awaiting_peer → approved`. 각 수정은 불변 새 버전과 작성자 승인. 현재 포인터와 라운드 고정 포인터 분리. 구승인은 이력이며 현재 승인 계산에서 제외. 승인 후 시작 호출을 기다림 | team_id + expected/current version, 승인 고유키에 actor 포함. 유효기간/시간대는 PD-04. 반려 별도 상태는 미정 |
| Matching Round / Candidate | Round planned→admitting→voting→sealed→complete. Entry balance_wait→queued→voting→assigned/unassigned/withdrawn/expired. balance_wait는 미예치·미진입. 후보 visible→closed는 승인된 round policy와 인가로 판정 | entry generation, candidate generation, DB clock. 종료 시 미배정 Hold 전액 반환 |
| Vote / Mutual Selection / Assignment | 후보별 개인 none/yes/no/withdrawn; 팀 resolution pending/objection_window/approved, 명시 반대 시 blocked 투영. 양인 명시 yes 즉시 또는 qualifying dispatch+최소 6h 무반대 승인. 양팀 승인 후에도 별도 배정 | 후보·팀·세대별 resolution lock, actor revision; assignment unique slots |
| Group / Membership | absent→scheduled→met→closed(종료 정책 별도). 배정과 동시에 4인 membership·Appointment 생성; 72h 없음 | Group lifecycle revision; 종료 후 권한 철회, 정산 지속 |
| Appointment / Escrow / Details | absence→formed via ASSIGN; detail pending/confirmed 별도, 취소 정책 별도. 2인 Round Hold는 START에서 생성, END 반환 또는 ASSIGN 승계. 참석/몰수 가능 여부 독립 | entry generation, hold_id, assignment_id, appointment detail revision |
| Attendance / Verification | 확정 약속의 각 참여자 `pending → evidence_recorded → present/no_show`. 최종 판정은 시간 경과나 체크인 요청 자체와 구별. 체크인 검증·최종 판정·실제 공동 만남을 구분. 정산 `not_requested → pending → settled` 별도 | 확정 버전+참여자 및 check-in attempt, decision revision. transient worker 실패는 정산만 재시도. 시간 창·증빙·판정 정정은 PD-06/09 |
| Affinity / Friendship | 호감은 `absent → sent` 방향성. Friendship `absent → active`는 유효한 상호 호감 한 쌍. `ended` 및 철회는 PD-08. Group 종료가 Friendship을 끝내지 않음 | 공동 만남 근거 ID와 정렬 사용자 쌍; 동일 방향 재시도와 역방향 요청 모두 안전해야 함. 호감 표시 기한은 미결정 |

## 불법 전이

공개 DB 역할의 도메인 직접 쓰기를 막고, 지정된 서버 RPC가 현재 상태와 역할·관계·버전·시간을 잠금 후 재평가한다. 대상이 없거나 볼 수 없으면 B3/B4 존재 비노출 정책을 따른다. 인가된 호출에만 구체적 버전·기한 오류를 반환한다. 허용되지 않은 상태는 `INVALID_STATE` 또는 지정된 상태별 오류, 미정 분기는 출시 계약에 활성화하지 않는다. 공통 재시도, 오류 순서, 성공 응답 재사용 조건은 [트랜잭션 경계](transaction-boundaries.md)를 적용한다.
