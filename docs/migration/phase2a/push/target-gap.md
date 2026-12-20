# 현행·목표 차이 (AS-IS → TO-BE)

목표는 `01_PRODUCT_SPEC.md`(F-48, D-03/D-11/D-12), `03_TARGET_ARCHITECTURE.md`(C-26/C-44/C-59/C-60), `04_REMOVAL_MANIFEST.md`(RM-16/RM-33) 기준. 본 문서는 차이 기록이며 설계 확정·구현이 아니다. 후속: 2B-06 설계, 2C-07 발송기 골격, Phase 4 실기기 완성.

| 영역 | 현행 (AS-IS) | 목표 (TO-BE) | 차이/규칙 |
|---|---|---|---|
| 전송 경로 | Expo Push 릴레이(exp.host send/getReceipts) | APNs 직접 연동, 릴레이 임시안 없음(D-12) | ticket/receipt 2단계 소멸, 동기 응답 판정으로 재설계. PUSH-045, PUSH-049~051, PUSH-066 |
| 토큰 | Expo 토큰 형식+projectId, 환경 구분 없음(Expo 흡수) | APNs hex 토큰+환경+topic 바인딩(C-26) | 등록 계약 교체, 기존 토큰 이관 불필요. PUSH-065 |
| 등록 인증 | anon 허용은 해제 전용, 등록은 JWT 바인딩+active+동의 | proof 없는 anon 등록 경로 계약에서 제거(C-26, TD-021) | 현행 구분을 계약에 명시 필요. PUSH-010 |
| 알림 식별 | user_id(+room)만, team_id/round_id 없음 | 종류별 team_id·round_id·group_id 운반(C-59, D-03) | 다중 팀 오라우팅 해소 필요. PUSH-008 |
| 인박스·음소거 | 인박스 행 존재, unread user 합산, room 단위 선호만 | 인박스+페이로드 계약, 팀별 음소거, 읽음 처리(C-59) | 팀 단위 분리 신설. PUSH-064 |
| 목적지 검증 | 허용목록 클라이언트 전용, ordinary 멤버십 미재확인, 생산자-허용목록 불일치 | 서버 계약으로 승격(C-59), Swift 라우팅은 ios/ 정본 | 서버 방어·불일치 해소 필요. PUSH-054~058 |
| kind 분류 | 경로 휴리스틱 이중 구현, deposit/checkin 잔재 | kind/ID 기반 계약 | 분류 통합·잔재 처분. PUSH-002, PUSH-003 |
| 발송 상태 | delivery 9상태(ticket/receipt 포함), config_error terminal, silent drop | APNs 워커 계약: claim, HTTP/2, .p8 회전, BadDeviceToken, 410 폐기, team collapse/thread, 만료·우선순위, heartbeat(C-60) | 상태 재설계+정책 재결정. PUSH-019, PUSH-041, PUSH-044, PUSH-067, PUSH-068 |
| 재시도 | claim 시점 attempts 5회, backoff jitter 없음, 분당 약 100 drain | 재시도 상한·중복 방지 명시(C-60) | jitter·동시성·429 정책 신규 결정. PUSH-031, PUSH-037, PUSH-068 |
| badge | 필드 있으나 미전송(의도 UNKNOWN) | aps.badge 전송 여부 명시 | 결정 필요. PUSH-027 |
| Android | Expo가 iOS/Android 중계, 채널 존재 | D-12는 iOS만 확정 | 존폐 미결정. PUSH-069 |
| 자격·프로비저닝 | Expo/APNs 모두 CONFIG_REQUIRED, 운영 UNKNOWN | Apple Developer·Bundle ID·.p8·entitlements(OD-16/18/21) | 전부 미충족 기록. PUSH-067, PUSH-070 |
| 관측 | metrics+heartbeat, 알림 주체 UNKNOWN | heartbeat 유지(C-60), 운영 지표 권한 OD-22 | 폴링/알림 확정 필요. PUSH-062 |
| 레거시 객체 | guard_v16_group_push 운영 소비자 미발견(테스트 소비자 존재), vestigial 컬럼, dead code | RM-10 EXCLUDE 후보, baseline 선별(OD-12/OD-23) | 호출자 확인 후 처분. PUSH-026, PUSH-027 |

보존 자산(차이 없음, 이식 후보): claim/fence/retry 상태 머신 골격, 발송 직전 재인가·라이브 재구성, 토큰 installation/generation/registration fence, 목적지 탭 재조회, payload 축소, reelComm 계약, cron/Vault/worker 인증 경계. 상세는 `apns-transition.md` §2.
