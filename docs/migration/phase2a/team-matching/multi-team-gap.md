# 단일 팀 가정

| 번호 | 현재 제약과 객체 | 영향 및 변경 유형 |
| --- | --- | --- |
| MT1 | v172_team_setup PK(user_id), onboarding status complete/ setupFinished는 계정 단일 플래그 | 첫 연결의 UX 이력과 각 팀의 준비 상태를 구분 |
| MT2 | onboarding_invites의 발신자당 PENDING partial unique, respondent는 응답 시 기록 | 다중 초대/선택 대기 수명·재발송·멱등성 계약 재정의 |
| MT3 | onboarding_links는 정렬 사용자 쌍 unique, disconnect도 상대 ID만 받음 | 친구 연결과 다중 팀의 정체성·해체 구분. 같은 쌍 중복 팀 허용 여부 OD-02 |
| MT4 | socialing_open(who,except_unit) + start_team가 어느 한쪽 사용자의 열린 신청을 거절 | 절차적 사용자당 활성 신청 1개 가드를 활성 팀 최대 4개 요구와 대조. active 정의 OD-02 |
| MT5 | owner가 상대 선택/생성 및 description의 최초 작성, partner는 알림 수신. 둘 다 confirm/revise/cancel 가능. status의 teammate는 서로 반대 | 생성 역할, 편집 권한, 알림/응답 문맥 재정의. 레거시 decline·링크 회전 역할도 별도 |
| MT6 | socialing_units는 검색 시도 UUID이며 만료된다. v15_searches의 unit PK와 설명은 시도에 종속 | 독립 팀 식별과 연속 검색·프로필 수명의 경계 결정 |
| MT7 | friend_group_queue PK(uid), 한 match/state/로스터 및 socialing_available(user) 비점유 검사 | 큐·배정·그룹 조회가 여러 팀에서 한 계정의 상태를 덮어쓰는 문제. 일정/동시 배정 OD-01 |
| MT8 | socialing_preferences/activity_choices는 (unit,uid), 개인 조건/동의·수정 버전. WAITING은 두 개인 일정 의존 | 팀 조건과 사용자 안전 적격·개인 투표의 계약 분리 |
| MT9 | v15_round_teams는 열린 참가 unique(unit), responses PK(round,unit,uid), candidates 라운드별 쌍 unique, optimizer는 unit 단위 | DB는 이미 라운드별 투표를 저장. 사용자당 보이는 라운드 하나는 진입 가드/조회에서 발생. 동시 라운드·사용자 중복 배정 검증 추가 |
| MT10 | status 및 round_status가 ID 없이 auth.uid로 최근 우선 단일 행을 읽음; start_team은 peer 전달; round 쓰기는 신청 id와 round ID/멤버 검사 | 조회·재개·결과에 어떤 팀의 문맥인지 지정. 기존 쓰기의 범위 검증 유지 후보 |
| MT11 | v15_rematches와 reapply_window/limit가 사용자 기준. 새 unit에 두 사용자 중 최대 미래 available_at 승계 | 팀 간 한도·대기 전파와 크레딧 사용의 결정 필요 |
| MT12 | Expo [uid,'socialing'], [uid,'socialing-round'], [uid,'v15_team_onboarding'] 캐시/무효화, SocialingScreen/RoundReview의 단수 unit | 계정 격리 위에서 팀/라운드별 캐시와 화면 상태 정리. 미해결 입력을 클라이언트가 추측하지 않도록 계약 필요 |
| MT13 | /socialing notice와 라우트는 팀을 명시하지 않음, 그룹 활성 알림은 /group/{gid}, 권한 일부는 ACTIVE uid 큐 기반 | 팀 컨텍스트 표기와 푸시 재개/수신 검증. 그룹 식별자 경로는 유지 후보 |
| MT14 | Swift OnboardingService 및 OnboardingModel의 초대/선택/팀 프로필은 온보딩 단일 흐름. Release 구현은 notConnected | 다중 팀 화면·상태·계약 신설 시 단수 UI 전제 분리. 목업을 서버 근거로 사용하지 않음 |

14개 항목은 설계 영향 분류다. 기존 감사 MT ID와 독립적인 이 문서 표 번호이며 새 스키마를 제안하지 않는다. 증거는 TEAM-001/002/006–008/011–013/015/017/021/023–025와 [A2 계약 감사](../api-contracts/README.md)에 있다.
