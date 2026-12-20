# UNKNOWN 및 OD 연결

기준선 `77a5fef`. 공개 범위·보존 기간·삭제 정책을 임의 확정하지 않았다. 아래 항목은 결정 전까지 관련 구현을 시작하지 않는 입력이다.

## 1. OD 연결표

| OD | 상태 | 이 카탈로그에서 걸린 질문 | 규칙 |
|---|---|---|---|
| OD-02 친구/팀 형성 | PARTIALLY_RESOLVED | 팀 해체·탈퇴·disconnect 구분과 진행 중 그룹·채팅 파급, 활성 팀 산정, 연락처 조회 범위 | SAFETY-017, 055, 060, 061, 074, 078 |
| OD-03 본인인증 보증 | PARTIALLY_RESOLVED | PASS/얼굴 미완료자의 신고·차단·contact_privacy 허용 범위 (현행 active 게이트가 D-04보다 강함) | SAFETY-056 |
| OD-06 SwiftUI 범위 | PARTIALLY_RESOLVED | 보조 기능(F-37/44~47/53/55/56) 유지 여부, 소개 게이트·프롬프트·운영 콘솔·레거시 기록 존폐 | SAFETY-002, 003, 008, 018, 033, 034, 040, 041, 042, 043, 044, 045, 046, 047, 048, 049, 057, 063, 077, 079 |
| OD-07 프로필 확장 설계 | OPEN | 항목별 공개 범위, 소셜 ID 공개 시점, share_photo 동의 시점, signed URL 무효화 정책 | SAFETY-037, 038, 050, 053, 054, 055 |
| OD-10 그룹 수명 규칙 | OPEN | 연장 정족수 단일화, 48h 캡 유지 여부, 미션 보상, 만료 후 기록 열람(아카이브), 안전 종료 전 그룹 적용 여부 | SAFETY-005, 009, 014, 015, 016, 017, 051, 059 |
| OD-12 레거시 세대 존폐 | PARTIALLY_RESOLVED | 레거시 그룹/공유/memory/스토리 객체 baseline 포함 여부 | SAFETY-002, 033, 034, 045, 052, 077 |
| OD-13 사진 보존/동의 | OPEN | 유형별 보존표(Moment 영속 vs 공유 30일 vs memory 무기한 vs 얼굴 30+30일), 앨범 동의, 정책 플래그 컷오버 | SAFETY-019, 021, 032, 033, 034, 035, 036, 059, 064, 065, 070, 071 |
| OD-14 데이터 보존 기간 | PARTIALLY_RESOLVED | 계정 삭제 cascade 범위, 증거·감사·신고 보존, 익명화 방식, 출시 후 운영 보존 | SAFETY-007, 009, 029, 032, 042, 058, 059, 060, 063, 064, 065, 066, 067, 068, 069, 070 |
| OD-22 운영 지표 RPC 권한 | OPEN | 지표 RPC execute를 service_role로 좁힐지, 운영자 사용 방식 | SAFETY-057 |
| OD-23 Clean Baseline 채택 | OPEN | RETIRE 후보의 EXCLUDE vs 전진 마이그레이션 제거, 레거시 객체 분류 확정 | SAFETY-002, 045 |

OD-17(디자인 정본)은 RESOLVED이며 본 카탈로그는 `ios/`를 UI 정본으로 전제했다.

## 2. UNKNOWN 목록

### 운영 상태 (코드 밖이라 확인 불가)

1. Moment 정책 플래그(`v16_moment_policy.enabled`, 기본 false)의 실제 운영값과 전환 절차. 정책 off에서는 게시된 Moment까지 비공개가 된다(SAFETY-021).
2. `group-moments?action=cleanup`·`memory-photos?action=cleanup` 스케줄러 연결 여부. 레포 내 호출자가 없고 체크리스트는 미완 항목이다(SAFETY-065).
3. `dongne-pilot-photo-cleanup` Vault endpoint/secret 실제 구성 여부. 미구성 시 무동작한다(SAFETY-071).
4. moderation 큐 실제 사용 여부, admins 행 존재, cron 가동 여부, 운영자 수동 auth 삭제 절차 존재 여부.
5. 백업/스냅샷 보존 기간(공급자 설정).

### 정책 의도 (결정 필요)

6. RESOLVED 신고가 safe_pair를 영구 단절하는 것이 의도인지, RESOLVED(무조치)와 RESOLVED+RESTRICT를 구분해야 하는지(SAFETY-040).
7. 핵심 block/report 대상 제한(eligible/그룹 동료만)이 안전 정책상 의도인지. 지인 차단 상대·탐색 부적합 상대를 차단/신고할 수 없다(SAFETY-041/048).
8. RESTRICTED 해제 경로 부재가 DB 직접 조작 전제인지(SAFETY-047).
9. 차단 관계여도 같은 그룹 메시지 전송이 가능한 것이 의도인지, TEXT 신고 시 숨김/삭제가 필요한지(SAFETY-007/052).
10. 소개 게이트와 대화 프롬프트가 F-35 필수 흐름인지 OD-06 보조 기능인지(SAFETY-003/018).
11. per-message 읽음 표시, 메시지 수정/삭제가 Swift 채팅에 필요한지(SAFETY-007/010).
12. 만료 그룹 기록 열람(아카이브)을 제품이 원하는지(SAFETY-009/016).
13. `share_photo` 강제 true를 "상호 선택 후 공개" 동의로 볼 수 있는지(SAFETY-037).
14. 증거 보존기간(activity/memory/content 신고는 만료 없음, 스토리만 90일)과 개인정보 보존 정책의 정합(SAFETY-042/046).

### 기술 확인 부족

15. 체험 사진 preview 내부 차단 검사 여부(SAFETY-052 기능 8).
16. 채팅 본문 연락처 패턴 차단 여부(SAFETY-055 인접).
17. 지인 차단 변경 후 상대 클라이언트 캐시 잔존 기간. 서버 재조회 시에는 강제되나 revision bump가 없다(SAFETY-050).
18. v15 신고 경유 방 종료 시 revision bump 누락이 의도인지. 캐시 폐기가 10초 폴링에 의존한다(SAFETY-051).
19. 클라이언트 Moment 초안 로직 단위 테스트 존재 여부(확인되지 않음, SAFETY-031).
20. A1/A2 인벤토리 오차: 테이블 definition_source 부정확, `report_experience` definition_source 오지목, app_query blocks/moderation action 행 부재, `can_read_*` UNMAPPED, CURRENT_MATCH 필드 미검증(SAFETY-076).

## 3. 교차 참조 (다른 2A 축과 겹치는 규칙)

- Formation/Matching 축: 차단 전파 기능 1~4, 팀 해체·탈퇴 파급(SAFETY-052/060/074).
- 인증/계정 축: active 게이트, 계정 삭제, PASS 전화 digest 공급(SAFETY-050/056/058).
- 프로필 축: 공개 범위, share_photo, 연락처 조회 신설(SAFETY-037/053~055).
- 크레딧 축: Moment 미션 크레딧, 앨범 크레딧, 안전 종료 예치 반환(SAFETY-024/035/051).
- 알림 축: 푸시 guard, 아바타 signed URL(SAFETY-038/075).
- 테스트 축(2A-08): 본 카탈로그의 NO_TEST/NOT_RUN 규칙이 검증 수단 지정 입력이다.
