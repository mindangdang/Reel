# 현행·목표 차이

기준선 `77a5fef`. 목표는 [01_PRODUCT_SPEC](../../01_PRODUCT_SPEC.md), [03_TARGET_ARCHITECTURE](../../03_TARGET_ARCHITECTURE.md), [04_REMOVAL_MANIFEST](../../04_REMOVAL_MANIFEST.md), [05_MIGRATION_PLAN](../../05_MIGRATION_PLAN.md) 기준이다. 미결정 정책은 확정하지 않고 OD로 연결했다.

## 1. 기능·계약 차이

| 영역 | 현행 (코드 사실) | 목표 | 차이/필요 작업 | 규칙 |
|---|---|---|---|---|
| 그룹 채팅 F-35/C-28 | Expo 구현, action 디스패처, 단일 그룹 status 전제, 소개 게이트·프롬프트 포함. 파트너 1:1·활동 대화는 별도 표면 | Swift 채팅, `group_id` 스코프 명시, 복수 그룹 동시 존재 | Swift 신설, 계약 분리, status/extend group_id 재설계, 파트너/활동 대화 존폐 결정 | SAFETY-003/011/073/074/078/079 |
| Moment F-36/C-28 | Expo+Edge 구현, 정책 플래그 기본 off·수동 전환, 초안은 클라이언트 전용 | Swift Moment, 보존표 OD-13 확정 후 Phase 6 | Swift 신설, 정책 플래그 존폐·컷오버 절차 결정 | SAFETY-021/031/073 |
| 그룹 수명 F-38/C-58 | 정족수 3/4 혼재, v15 연장 불가, 마감 캡, 만료 후 조회 전면 차단 | C-58 신설 계약, OD-10에서 단일 규칙 확정(Phase 5 전) | 수치·캡·아카이브 여부 결정 | SAFETY-014~016 |
| 신고·차단 F-52/C-34 | Expo 구현, 핵심 신고 분류·증거·중복 없음, RESOLVED 영구 단절, takedown·해제 경로 없음 | Swift 신고·차단(Phase 4), 차단 효과 서버 강제 유지 | Swift 신설, 사유 분류·RESOLVED 의미·운영 조치 결정 | SAFETY-040~049/073 |
| 지인 차단 F-24/C-39 | 평문 번호 전송→서버 HMAC, digest만 저장 | 문서상 "해시 전송" | 문서 수정 또는 전송 방식 재설계 결정 | SAFETY-050 |
| 공개 범위 F-12/C-67 | 동의 강제이나 버전 기록 없음, share_photo 강제 true | C-66 동의 버전 + C-67 opt-in/공개 범위 토글 | 계약 신설, 동의 시점 확정(OD-07) | SAFETY-037/054 |
| 연락처 조회 F-23/C-06 | 공개 경로 자체 없음 | opt-in 회원만 해시 비교+rate-limit 조회 | 계약 신설(NEW_REQUIRED) | SAFETY-055 |
| 프로필 사진 F-16/C-37 | Edge 업로드·재인증·signed URL 60/120/45초, 타인 읽기는 맥락 한정 | 문서안 유지 | signed URL 무효화·테스트 보강 | SAFETY-036~038 |
| 계정 삭제 F-07/C-23 | 요청 기록만, Swift no-op | async 삭제, 팀/라운드/그룹 연쇄, 토큰 폐기, Apple revoke | 확정 삭제 전체 신설(NEW_REQUIRED), OD-14 cascade 범위 | SAFETY-058/073 |
| 운영 콘솔 F-53/C-36/C-71 | Expo moderation, is_admin+aal2 서버 강제, 지표 RPC authenticated execute | 웹 유지 권장, UNDECIDED(OD-06), 제한/이의제기 C-71 신설 | 존폐 결정, RESTRICTED 해제·이의제기 신설, OD-22 권한 | SAFETY-047/057/063 |
| 보조 기능 F-37/44~47/55/56 | 프롬프트·활동 신고·스토리 신고 등 잔존 | UNDECIDED, Baseline 포함 여부는 Phase 2B | OD-06 결정 전 포함 여부 확정 불가 | SAFETY-018/042~045/077 |
| 레거시 그룹/기록 | 초대 수락·3-6인·14일·공유/memory 관리 잔존 | F-56 UNDECIDED, baseline-EXCLUDE 후보(RM-14/36) | OD-06/OD-12/OD-23 연동 분류 | SAFETY-002/033/034 |
| 푸시 F-48/C-59/C-60 | Expo 토큰+guard 재검사, sender 없는 알림 예외 | APNs 직접(D-12), team/round/group ID 페이로드 | 발송기 교체 시 guard 규칙 이식 | SAFETY-075 |

## 2. 문서·코드 충돌 (코드 우선으로 기록)

| ID | 충돌 | 코드 사실 | 처리 |
|---|---|---|---|
| X-02 | 연장 정족수 4명(USER_WORKFLOW) vs 3명(SOCIAL_ENGAGEMENT_DESIGN) | 기본 3, socialing 구성/experience면 4, v15는 연장 불가 | OD-10 단일 규칙 확정 |
| X-03 | 그룹 형태 3-6인·14일 읽기전용 vs 4인·48+24h | 4인·48h(+조건부 24h)는 매칭 그룹, 3-6인·14일은 레거시 그룹. 레거시도 읽기전용이 아니라 전송만 차단 | OD-10 + 레거시 존폐 OD-06/12 |
| X-07 | 사진 보존 30일 vs 영속 Moment vs 앨범 동의 | 채널별로 전부 다르게 구현됨 | OD-13 유형별 보존표 |
| — | F-35 "정책 리비전"이 동의 게이트로 오독 가능 | `chat_policy_revisions`는 캐시 무효화 카운터 | 명세에서 분리 표기 |
| — | F-36 "초안 영속" | 서버가 아닌 클라이언트 전용 구현 | Swift 재구현 범위에 명시 |
| — | C-39 "해시 전송" | 평문 번호 전송 후 서버 HMAC | 문서 수정 필요 |
| — | C-37 "SELECT 정책 3개" | 맞으나 타인 공개는 그룹/프로그램 맥락 한정, 운영자 검토 사진은 프로그램 경로 제외 | 공개 범위 OD-07과 함께 확정 |
| — | active() 게이트 vs D-04 | 신고·차단·contact_privacy가 PASS+얼굴 완료를 요구 | OD-03 허용 범위 결정 |
| — | A1 인벤토리 오차 | 테이블 definition_source가 실제 CREATE 라인이 아님, `report_experience` definition_source 오지목, app_query blocks/moderation action 행 부재 | 본 카탈로그는 직접 확인 라인 사용 |
| — | A2 CURRENT_MATCH | 표면 일치일 뿐 필드 검증 아님, 필드 단위 mismatch 잔존 | C-28/C-34/C-39 동결 시 필드 대조 |

## 3. 아키텍처 차이

- **인증 경계(D-11)**: 현행 RPC는 `auth.uid()` 기반이라 JWT Bearer와 호환되나, Edge는 `verify_jwt=false`+수동 검증+Origin 게이트가 섞여 있다. 목표는 Bearer+서버 인가, Origin은 웹 전용(C-32)이다.
- **계약 형태**: 현행 action 디스패처(`app_command`/`app_query` 등 rename 체인)를 도메인별 타입 계약으로 분리해야 한다. A2 기준 관련 계약 대부분 CHANGE_REQUIRED, `can_read_*` 일부 UNMAPPED다(SAFETY-076).
- **다중 팀(D-03)**: 현행 status/extend가 단일 그룹 전제라 `group_id` 스코프 재설계가 필요하다(SAFETY-074). 채팅 RPC 자체는 group_id 스코프라 복수 그룹이 가능하다.
- **클라이언트**: Swift에는 이 축 구현이 전무하다. Expo 규칙·테스트를 Swift 계약 테스트로 이식해야 하며, UI 정본은 `ios/`다(OD-17). Expo 디자인은 참조 기준이 아니다.
- **Baseline(OD-23)**: Clean Baseline 채택 시 레거시 객체는 EXCLUDE, 미채택 시 전진 마이그레이션으로 제거한다. 어느 쪽이든 본 카탈로그의 KEEP/MODIFY 규칙이 계약 표면의 입력이다. RETIRE 후보(레거시 그룹 생성, 스토리 신고)는 2A-09 제외 목록과 연동한다.
- **삭제·보존 설계 부재**: 목표 C-23/C-71과 OD-13/OD-14 보존표가 현행에 대응물이 없어 2B 횡단 규칙(삭제 cascade, 보존 필드)에서 신설해야 한다.
