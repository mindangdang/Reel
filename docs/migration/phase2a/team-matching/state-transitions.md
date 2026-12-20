# 상태 전이

쓰기 행은 각각 RPC 또는 배치 트랜잭션 안에서 수행된다. 오류는 호출을 롤백한다. 외부 공유 UI는 커밋 이후 동작이다. 표의 TEAM 번호는 [규칙 원장](rules.json)의 소스·테스트로 연결된다.

## Formation

상태 9개. 초대 없음/PENDING/ACCEPTED/DECLINED/CANCELLED/EXPIRED 6개, 연결됨/연결 해제 2개, 신청 준비 1개다. 초대와 연결은 독립 상태다. 신청 준비는 Matching의 ACCEPTED와 같은 행의 Formation 쪽 의미다.

| 전이 | 주체·전제 | 읽기·쓰기·결과 | 실패·재시도 |
| --- | --- | --- | --- |
| F01 조회 → 상태 유지 | 활성 회원, 친구 온보딩 status 또는 소셜링 peers | status는 연결된 안전한 친구와 최신 발신 10건, 사용자 완료 이력. peers는 안전한 후보 이름·ID 최대 30명 | V15 OFF면 status는 비활성, peers는 V14의 기존 친구 탐색 분기로 위임. TEAM-001 |
| F02 없음 → PENDING | 활성 회원 invite, V15 ON, 입력과 쓰기 제한 | 7일 링크 발급. 기존 PENDING을 경과 여부로 EXPIRED/CANCELLED. Expo 공유/복사로 전달 | 제한 오류 롤백, 재호출은 링크 교체. TEAM-002 |
| F03 PENDING → 그대로/표시상 EXPIRED | 링크 보유자, 익명 허용 | preview는 valid/self와 만료시각, 또는 consumed/cancelled/expired/unavailable. 읽기는 상태 저장 안 함 | 불명 링크나 위험 관계는 unavailable. 익명은 쌍 판정 불가. TEAM-003 |
| F04 PENDING → ACCEPTED + 연결됨 | 활성 타인, 유효 기한, 안전한 쌍. 기존 소셜링 초대는 accept_link/accept_peer의 멤버·링크 조건도 적용 | 온보딩 초대의 응답자·상태, 또는 구 신청의 partner·상태를 갱신. 양쪽 모두 정렬 쌍 링크 upsert, 새 링크 완료 표시, V15 ON이면 환영 크레딧 | 만료·취소·소비·본인·접근 불가 오류. 같은 성공 응답 재생은 현재 뷰. TEAM-004 |
| F05 PENDING → DECLINED | F04에 준하는 응답자 | respondent 및 상태만 기록 | 동일 거절 재생은 현재 뷰, 반대 응답은 consumed. TEAM-005 |
| F06 PENDING → CANCELLED | 원 발신자, 기한 전 | ID와 발신자 조건부 갱신 | 타인/처리됨/기간 경과는 무효 갱신. TEAM-005 |
| F07 PENDING → EXPIRED | DB 시계 경과, 새 invite | 조회는 즉시 표시상 만료, 새 발급이 이전 행을 저장상 만료로 변경 | 응답 expired. 온보딩 초대 만료 cron 쓰기 경로 미확인. TEAM-003 |
| F08 연결됨 → 신청 준비 | 한 명이 연결 친구 1명 선택, 둘 다 eligible/open 아님 | start_team이 paired unit과 검색/설명 생성, 상대 알림. 다른 연결·초대 변화 없음 | 자격·카탈로그·재신청 제한 오류. 동일 요청 재전송은 열린 신청으로 거절. TEAM-006 |
| F09 신청 준비 → 신청 준비 | 구성원 confirm/revise | 공통 활동·지역·목적, 생성 시 설명, 개인별 선호 저장. revise로 버전 증가·제출 초기화. 별도 팀 이름/프로필 편집 없음 | 오래된 버전·진행 중 라운드/재고려·위험 관계 오류. M02–M03 참조. TEAM-007/011/012 |
| F10 연결됨 → 연결 해제 | 당사자 disconnect | 링크 disconnected_at만 설정. 완료 표시·신청·방·크레딧 동기 삭제 없음. 이후 매칭 준비 재평가 | 이미 해제/부재는 무효 갱신. TEAM-008 |
| F11 연결 해제/이전 신청 종료 → 연결됨/새 신청 준비 | 새 초대 수락, 또는 살아 있는 연결로 재신청 | 해제 링크 재활성화, 새 검색 ID 생성. 사용자 단위 재신청 제한과 유료 대기 승계 | 열린 신청·재고려·그룹 때문에 거절 가능. 영속 팀 탈퇴·해체는 미구현. TEAM-008/023 |

기존 소셜링 초대의 PENDING→ACCEPTED는 AFTER UPDATE 트리거가 연결을 생성·복구한다. 133 적용 시 기존 ACCEPTED/WAITING/MATCHED 2인 신청은 연결로 이관됐다. 현재 서버는 수락된 연결 여러 개와 발신 PENDING 하나를 허용한다. 선택이 다른 수락자에게 통지하거나 그 연결을 만료시키는 코드가 없다. 이전 미응답 링크는 새 초대 발급에서 교체된다. 다중 발송 배치, 미선택자 상태 및 통지는 OD-02다.

## Matching

상태 11개. 신청 없음/ACCEPTED/WAITING/MATCHED/CANCELLED/EXPIRED 6개, WAITING 위의 검토 중/UNASSIGNED/UNAVAILABLE/REVIEW_REQUIRED/REMATCH 대기 5개다. WITHDRAWN과 NO_RESPONSE는 라운드 결과이며 각각 신청 CANCELLED와 EXPIRED에 대응한다. 레거시 PENDING/DECLINED는 V15 신규 신청 밖이다.

| 전이 | 주체·전제 | 읽기·쓰기·결과 | 실패·재시도 |
| --- | --- | --- | --- |
| M01 없음 → ACCEPTED | F08 주체·조건 | unit과 search 생성 | 활성 신청 중 재생성 실패. TEAM-006 |
| M02 ACCEPTED → ACCEPTED/WAITING | 각 구성원이 최신 버전, 공개 동의, 적격 및 조건으로 confirm | preference 및 activity choices upsert. 두 최신 일정에 활동 길이와 +12h 하한 충족 시 WAITING/joined_at | 불일치 일정은 ACCEPTED, 유효 WAITING 동일 버전 재시도는 조회. TEAM-011 |
| M03 ACCEPTED/WAITING → ACCEPTED | 구성원 revise, 최신 버전, 안전하며 열린 라운드/재고려 없음 | 공통 필드 수정, 버전 증가, joined_at 초기화, preference와 종속 activity choices 삭제, 상대 알림 | stale version 재시도와 진행 중 수정 거절. TEAM-012 |
| M04 WAITING → 검토 중/WAITING | 배치, 정책 ON, 주기 경과, 준비 충족 | 관측 행과 후보 생성, 후보가 있는 팀만 참가. 관측 팀 0이면 라운드 삭제, 간선 0이면 닫음 | 열린 참가 unique. 동일 팀 쌍 24h 제한. 후보·관측이 없어도 배치 실행 시각이 기록되어 다음 열기 간격 적용. TEAM-013/014 |
| M05 검토 중 → 검토 중/즉시 정산 | 각 구성원, 현재 라운드·기한·준비·유효 후보 | 자기 선택 집합 교체, 빈 배열은 모두 미선택. 모든 준비 팀 응답 시 종료 호출 | stale 후보·기한 오류, 종료 전 수정 가능, 종료 후 재시도 거절. TEAM-015/016 |
| M06 검토 중 → MATCHED | 정산 중 살아 있는 상호 선택 간선에 배정 성공 | 매치·네 명 큐/오퍼·팀 수락·활성 그룹/멤버 생성, 후보 match 연결, 양 팀 release | 활성 방 부재 시 호출 롤백. 닫힌 라운드 재정산 0. TEAM-017/018 |
| M07 검토 중 → UNAVAILABLE | 종료 시 준비 실패 | release/outcome 기록. 이 분기에서 unit 변경 없음 | 유효 WAITING과 자격 복구 시 재탐색. TEAM-019 |
| M08 검토 중 → EXPIRED / NO_RESPONSE | 준비됐으나 기한에 두 응답 미완료 | release 및 WAITING unit 만료 | 이후 투표 거절, 크레딧 차감 없음. TEAM-019 |
| M09 검토 중 → UNASSIGNED | 준비·응답, 미배정, 재고려 근거 없음 | release 및 WAITING 유지, 무료 탐색 | 후보 이력 24h 적용. TEAM-019 |
| M10 검토 중 → REVIEW_REQUIRED | 응답 완료, 정산 뒤 재고려 근거 존재 | 간선·시한 저장, release, available_at=+infinity | 이미 라운드 투표 종료. TEAM-020 |
| M11 REVIEW_REQUIRED → 같은 상태/REMATCH 대기 | 본인 동의/철회, 유효 quote와 자격 | 1인 동의·철회는 응답만, 양쪽 동의 시 각자 차감과 새 대기/수명 갱신 | quote 변경·잔액 부족 롤백. 이미 REMATCH인 agree는 조기 반환. TEAM-021 |
| M12 REVIEW_REQUIRED → UNASSIGNED | 근거 상실, 배치 또는 동의 요청에서 재확인 | 재고려 해제 및 +infinity를 -infinity로 복구 | 비용 없음. TEAM-020 |
| M13 REMATCH 대기/UNAVAILABLE/UNASSIGNED → WAITING 탐색 재개 | 배치, 시간·준비 조건 충족 | 새 라운드 후보군 진입 | 기간 경과 시 만료, 준비 실패는 제외. TEAM-013/019/021 |
| M14 ACCEPTED/WAITING/검토 중/REVIEW_REQUIRED → CANCELLED | 구성원 cancel, 유효한 unit | 조건 삭제. 열린 라운드면 재고려 저장 시도 후 WITHDRAWN/release와 정산 호출. 닫힌 REVIEW_REQUIRED의 재고려 기록도 남는다 | 살아 있는 기록은 양쪽 구성원의 새 신청을 막는다. 기록의 기한이나 안전·상대 적격을 잃으면 해당 차단이 풀린다. 유효 기간 내 취소 재생은 뷰. MATCHED·기한 경과는 오류. TEAM-022 |
| M15 ACCEPTED/WAITING/검토 중 → EXPIRED/CANCELLED | 배치, 신청 기한 또는 계정·안전 변화 | 신청 기한은 EXPIRED, 비활성/위험 쌍은 CANCELLED, 종료 상태 조건 삭제. 아직 닫히지 않은 라운드 참가 행은 별도 정산까지 미해제일 수 있다 | disconnect나 위치 삭제 자체는 즉시 취소하지 않음. TEAM-022 |

플래그 OFF에서 신규 시작·확인·라운드 열기는 막히고, 기존 열린 라운드의 투표·정산은 현재 적격성으로 판단한다. [참가 조건](matching-algorithm.md#참가와-후보).

그룹·약속 수명과 레거시 결제 경계는 [요구사항 비교](target-gap.md)를 참고한다.
