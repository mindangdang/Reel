# UNKNOWN과 미결정

| 구분 | 질문·미확인 사항 | 객체·영향 | 필요 시점 |
| --- | --- | --- | --- |
| OD-01 | 대상 조건에서 purpose 처리, 허용 점수 변수와 정책값, 동시 팀/일정 충돌, 사용자 재탐색·재신청의 팀 간 공유, 마감·수정·철회·양방향 노출, 공통 구성원 정책의 상세 | fit/round/search/queue/response/선택 결과 | Phase 2B 계약 동결 전 경계, 세부 알고리즘 Phase 5 전 |
| OD-02 | 활성 산정과 상한 검사 시점, 수락 대기 산입, 동일 구성원 쌍, 해체·탈퇴·만료와 방/예치/채팅, 링크 자동 수락/수명, 한 배치에서 몇 팀, 미선택자 통지 및 추가 초대, 편집 권한 | 링크·초대·member/unit·알림·영속 팀 | Phase 2B 불변조건, 초대 규칙 Phase 4 전 |
| OD-03/05 | PASS 전 초대/수락/선택/조건 초안, 얼굴 승인·미성년 상태·재인증 및 계정 충돌 | active, provider verification, 가입/매칭 게이트 | Phase 2B 권한, Phase 3 전 계약 |
| OD-04 | 환영·재탐색 가격/상한, 일일 한도의 팀 간 공유, 예치 금액·수익화 | friend_points, v15_credit_policy, v15_rematches | 원장 Phase 2B, 수치 Phase 4 전, 수익화 Phase 6 전 |
| OD-09 | 팀 조건 초안/제출, 누가 편집/승인하고 라운드 중 잠그는지, 좌표·시간대·만료 | socialing_units/preferences, start_team·confirm·revise | Phase 2B |
| OD-19/23 | 웹 투표·핸드오프, 기존 DB 유지 또는 신규 환경 및 결제 기록 경계 | Expo Web/Swift/원격 설정, 삭제 매니페스트 | Phase 2B 웹/Phase 2A 종료 전 환경 결정 |
| U1 | 운영 정책값·cron 실행 이력·실제 공급자 발송/가입·PASS와 로컬과의 일치 UNKNOWN | V15 정책, cron, Edge/PASS/푸시 | 운영 검증 단계 |
| U2 | R1/R2의 lock 밖 경쟁과 동일 사용자 다중 팀 성분 간 배정 UNKNOWN. 쌍별 공유 구성원 제외는 격리 fixture로 확인했고 서로 다른 두 배정 간 경합은 별도 검증 필요 | group queue 및 create_match, pair_fit, opener | Phase 2B 설계·Phase 5 수용 |
| U3 | R3 기한 벽시계 경계 및 R4 disconnect/안전 변경과 진행 중 정산 경쟁, R5 팀 간 차감 경쟁 결과 UNKNOWN | lock, clock, round, link, credit | Phase 2B 경계·Phase 5 수용 |
| U4 | 미선택 다중 초대/영속 프로필/해체의 서버 계약이 없음. Swift 흐름의 실서비스 효과 UNKNOWN | iOS 서비스 및 향후 계약 | Phase 4 |
| U5 | A1 파일 범위 일부는 후속 ACL/rename 등 마지막 변경을 가리킴. 그래프의 보수적 경로와 실행 분기의 차이는 최종 본문으로 판정 | A1 objects/edges, 134/140/146 | 이 작업의 판정 근거 및 2B 재사용 시 확인 |

OD는 [제품 명세의 결정권자 목록](../../01_PRODUCT_SPEC.md), A1 그래프 자체의 미해결 간선은 [unresolved.json](../db-graph/unresolved.json)을 참조한다.
