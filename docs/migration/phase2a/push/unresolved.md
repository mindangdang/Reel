# UNKNOWN 및 OD

근거 부족으로 확정하지 않은 항목. 운영 설정 상태와 외부 전달 성공은 본 문서 어디에서도 단언하지 않는다.

## UNKNOWN

| # | 항목 | 근거 상태 | 관련 규칙/OD |
|---|---|---|---|
| U-1 | 운영 cron 실제 등록/활성, Vault secret 존재, pg_cron·pg_net 활성화, Edge env(`PUSH_WORKER_SECRET`), runtime environment 값 | repo는 로컬 재생 사실만. tick silent no-op이라 미설정 시 무증상 | PUSH-059, PUSH-060, PUSH-070 / OD-16, OD-21 |
| U-2 | `EXPO_ACCESS_TOKEN` 등록 여부, Expo enhanced security 활성화, 실제 발송 이력 | 코드·인벤토리 모두 CONFIG_REQUIRED/미조회 | PUSH-045, PUSH-070 / OD-21 |
| U-3 | APNs 자격(.p8, Team/Key ID, topic=최종 Bundle ID), Apple Developer 등록, entitlements | 전부 미프로비저닝 기록 | PUSH-065, PUSH-067, PUSH-070 / OD-16, OD-18, OD-21 |
| U-4 | 실기기 표시·Communication Notification 렌더링·확장 동작 | STATIC 판독만, 실기기 검증은 release requirement로 잔존 | PUSH-028, PUSH-052 / OD-21 |
| U-5 | deposit/checkin kind·경로 생산자 도달성 | 정적 검색 미발견, 잔재 추정이나 확정 아님 | PUSH-003 |
| U-6 | `unregister_push`, `guard_v16_group_push` 외부/운영 호출자 | 클라이언트 사용처 미발견, RM-10 EXCLUDE 후보 | PUSH-026 |
| U-7 | badge 미전송이 의도인지 누락인지 | worker가 항상 undefined 전달, 코드로 판정 불가 | PUSH-027 |
| U-8 | Android(FCM) 푸시 존폐, FCM 계열 오류 승계 | D-12는 iOS만 확정 | PUSH-069 / OD-21 |
| U-9 | Expo 공식 배치/rate 한도 수치 | 코드에 상수 없음, 현행 수치는 자체 claim 한도 | PUSH-048 |
| U-10 | `pilot_health` 폴링/알림 주체, 실제 발송량·backlog 거동 | 알림 코드 없음 | PUSH-062 |
| U-11 | device_tokens RLS 정책 전수 | 일괄 활성화만 확인, 정책 목록 미전수 | PUSH-009~018 |
| U-12 | 그룹별 알림 선호 클라이언트 UI 존재 여부 | 본 추출 범위에서 미확인 | PUSH-064 |
| U-13 | `UNAUTHORIZED_ACCESS_TOKEN` 실제 발생 조건 | Expo errors 통과로만 도달, 합성 경로 없음 | PUSH-039, PUSH-041 |
| U-14 | provider측 dedupe/idempotency 여부 | dedupe 키 미전송, provider 거동 미확인 | PUSH-035 |
| U-15 | A1 db-graph baseline(`0664638…`)과 본 baseline(`77a5fef…`) 차이로 인한 객체 최종성 | ID는 verbatim+존재 검증, 행 번호는 직접 검증으로 대체 | 전 규칙 |

## OD 연결

| OD | 상태(01 기준) | 본 추출과의 관계 |
|---|---|---|
| OD-16 공급자 프로비저닝 | PARTIALLY_RESOLVED | APNs 키·topic·자격, Apple Developer 등록 시점. PUSH-041, PUSH-059, PUSH-065~067, PUSH-070 |
| OD-18 앱 정체성 | PARTIALLY_RESOLVED | 최종 Bundle ID가 APNs topic·딥링크를 차단. PUSH-065 |
| OD-21 푸시 전송 경로 | PARTIALLY_RESOLVED | D-12 방향 확정, 자격은 OD-16 잔여. PUSH-010, PUSH-045, PUSH-059, PUSH-060, PUSH-065~070 |
| OD-12 레거시 세대 존폐 | PARTIALLY_RESOLVED | 레거시 알림 도메인 유지 선별, guard RPC 처분. PUSH-026, 알림 카탈로그 #17~21 |
| OD-22 운영 지표 권한 | OPEN | metrics/health 폴링·권한. PUSH-062 |
| OD-23 Clean Baseline 채택 | OPEN | push 객체 baseline 포함 범위(2A-11 결정). 전 규칙 처분의 전제라 규칙 단위 `open_decision_ids`에는 연결하지 않았다 |

## UNDECIDED 규칙

PUSH-003(deposit/checkin 도달성), PUSH-026(레거시 RPC 호출자), PUSH-027(badge/vestigial), PUSH-069(Android 존폐), PUSH-070(운영 사실). 결정 전까지 폐기·유지를 확정하지 않는다.
