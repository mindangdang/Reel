# APNs 이식 요구사항 분리

D-12(직접 APNs), RM-16/RM-33(Expo Push 폐기), C-26(등록)/C-59(인박스·페이로드)/C-60(발송 워커) 기준. **APNs 발송기를 구현하거나 공급자 계정을 설정하지 않는다.** APNs 토큰·응답 오류·인증 자격·환경 분리는 후속 설계(2B-06/2C-07) 입력으로만 기록한다. Expo receipt ok(하위 provider 접수 주장)와 APNs 200(직접 접수)은 의미가 달라 상태명을 그대로 승계하지 않는다.

## 1. 공급자 구성요소 분류 (21행)

분류: PROVIDER_INDEPENDENT(APNs에서도 유지) / EXPO_ONLY(폐기 후보) / REPLACEMENT_REQUIRED(APNs 방식 대체) / SHARED_INFRA(공통 비동기 인프라) / UNKNOWN(근거 부족).

| # | 규칙/구성요소 | 분류 | 근거·이유 | 규칙 |
|---|---|---|---|---|
| 1 | `exp.host/--/api/v2/push/send`·`getReceipts` 호출, 8초 타임아웃 | EXPO_ONLY | `push-dispatch/index.ts:13-14`; RM-16/RM-33 | PUSH-045 |
| 2 | `EXPO_ACCESS_TOKEN` Bearer 인증(선택) | EXPO_ONLY | `push-dispatch/index.ts:9-10`; .p8 provider token으로 대체 | PUSH-045, PUSH-067 |
| 3 | Expo 토큰 형식 정규식 + `expo_token` 파라미터 | EXPO_ONLY | `202612170172…sql:34-35`; C-26 교체 명시 | PUSH-065 |
| 4 | `getExpoPushTokenAsync({projectId})`, `EXPO_PUBLIC_EAS_PROJECT_ID`, `expo-notifications` 등록 | EXPO_ONLY | `frontend/src/lib/push.ts:55-61`, `frontend/package.json:30` | PUSH-065 |
| 5 | ticket→15분 후 receipt 조회→24시간 만료 2단계 접수 확인 | EXPO_ONLY | `202612170173…sql:62-81`; APNs는 동기 응답이 접수 판정 | PUSH-050, PUSH-051 |
| 6 | `ticketed`/`receipt_ok`/`receipt_expired` 상태와 ticket 컬럼 | EXPO_ONLY | `202612170170…sql:28-36`; "접수 전/후" 구분 개념은 이식 | PUSH-019, PUSH-049 |
| 7 | Expo 오류 문자열 집합(DeviceNotRegistered 등) | EXPO_ONLY | `push-delivery.ts:163-188`; APNs reason으로 재정의 | PUSH-039, PUSH-040 |
| 8 | Expo 메시지 필드명(channelId/mutableContent/categoryId/collapseId/threadId/ttl/priority/sound) | REPLACEMENT_REQUIRED | 의미 유지, APNs 헤더/aps 키로 재표현. channelId는 iOS 무대응 | PUSH-046 |
| 9 | payload 3800바이트 상한+단계 축소 | PROVIDER_INDEPENDENT | 상한 근거가 APNs/FCM 4096 캡 | PUSH-047 |
| 10 | reelComm 계약 검증·kind 분류·v1 envelope | PROVIDER_INDEPENDENT | 목적지 허용목록·탭 재조회와 함께 이식 | PUSH-001, PUSH-052, PUSH-053 |
| 11 | claim/lease/claim_id fence/attempts 5/backoff/만료/재인가 억제 | PROVIDER_INDEPENDENT | provider 무관 발송 상태 머신(RM-33 "삭제가 아니라 이식") | PUSH-005, PUSH-029~032, PUSH-034~038 (receipt fence PUSH-033 제외) |
| 12 | 무효 토큰 삼중 일치 삭제 | PROVIDER_INDEPENDENT | 트리거 신호만 APNs 410 등으로 교체 | PUSH-014, PUSH-043 |
| 13 | "접수≠표시" 구분, at-least-once, unique(job,token) | PROVIDER_INDEPENDENT | APNs에서도 유지할 불변식 | PUSH-021, PUSH-028, PUSH-035 |
| 14 | 오류→상태 매핑 구조(invalid/retry/failed/config) | REPLACEMENT_REQUIRED | 4분류 구조 유지, 입력 문자열·판정 시점 재정의 | PUSH-039~041, PUSH-066 |
| 15 | config 오류 시 503+heartbeat 생략, metrics/health | SHARED_INFRA | 지표 상태명 일부는 #6 종속 | PUSH-041, PUSH-060, PUSH-062 |
| 16 | cron 1분+Vault endpoint/secret+worker 인증 | SHARED_INFRA | APNs 워커용 재정의는 provisioning 목록 명시 | PUSH-059~061 |
| 17 | 아바타 서명 URL·ttl 연동·Communication 확장 계약 | PROVIDER_INDEPENDENT | entitlement/확장 타깃 이전은 RM-21/C-60 연동 | PUSH-052 |
| 18 | badge 전송 | UNKNOWN | 필드는 있으나 worker가 항상 미전송, 의도 판정 불가 | PUSH-027 |
| 19 | `retryDelaySeconds` jitter·상수(미사용 export) | EXPO_ONLY | 사실상 사문, 실제 backoff는 DB | PUSH-037 |
| 20 | Android 발송 경로(FCM, 채널, MismatchSenderId) | UNKNOWN | D-12는 iOS만 확정, 존폐 미결정 | PUSH-069 |
| 21 | Expo enhanced security·운영 자격 등록 상태 | UNKNOWN | CONFIG_REQUIRED/미조회 | PUSH-045, PUSH-070 |

집계: PROVIDER_INDEPENDENT 6 / EXPO_ONLY 8 / REPLACEMENT_REQUIRED 2 / SHARED_INFRA 2 / UNKNOWN 3.

## 2. 그대로 보존할 비즈니스 규칙 (KEEP 43)

- 이벤트·게이트: kind 계약, 2경로 큐, 라이브 payload 재구성·재인가, 그룹 dedupe·digest/off, quiet hours·카테고리 선호 (PUSH-001, PUSH-004~007, PUSH-064).
- 토큰 fence: capability 해시, JWT subject 바인딩·해제 전용 anon, generation fence, 24시간 유효기간, 소유권 인수, registration_id 삼중 fence, 다중 기기, 로그아웃 해제, 알림 끄기·삭제 처리 (PUSH-009~018).
- 비동기 인프라: job tier, materialize 중복 방지, finish 독립성, 만료 sweep, retention, at-least-once (PUSH-020~025, PUSH-028).
- claim/fence/retry: SKIP LOCKED claim 수치, claim_id fence, 층별 fence, 중복 발송 창 인지, lease 재획득, DB backoff, 최대 5회, transport retry, 무효 토큰 삭제 (PUSH-029~032, PUSH-034~038, PUSH-042, PUSH-043).
- payload: 3800 상한·축소, reelComm 계약·강등 (PUSH-047, PUSH-052).
- 목적지: 탭 재조회·폴백·외부 URL 금지, group/direct 재확인 (PUSH-053, PUSH-057).
- 운영: cron tick 게이트, worker 인증·heartbeat, service_role 경계, metrics, 중복 tick 안전성 (PUSH-059~063).

KEEP은 재사용 후보이며 테스트 검증과 구분한다(`test-mapping.md`).

## 3. 공급자 교체에 따라 수정할 규칙 (MODIFY 12)

- kind 경로 휴리스틱 이중 구현 통합, team_id/round_id 운반 추가(D-03) (PUSH-002, PUSH-008).
- delivery 상태 집합에서 Expo receipt 상태 제거·재설계 (PUSH-019).
- ticket 오류 분류와 config_error terminal 정책 재결정 (PUSH-039, PUSH-041).
- silent drop 기록 여부 (PUSH-044).
- 메시지 필드 APNs 매핑, 배칭 재설계 (PUSH-046, PUSH-048).
- 목적지 허용목록 Swift 라우팅 재정의(AS-IS 기록만, 확정 안 함), 서버 허용목록 승격(C-59), ordinary 멤버십 재확인, 생산자-허용목록 불일치 해소 (PUSH-054~056, PUSH-058).

## 4. Expo 전용 폐기 후보 (RETIRE 6)

receipt fence(PUSH-033), receipt 오류 분류(PUSH-040), exp.host·EXPO_ACCESS_TOKEN(PUSH-045), ticketed 의미(PUSH-049), receipt 폴링(PUSH-050), receipt_expired(PUSH-051). 구성요소 단위 폐기 목록은 §1 EXPO_ONLY 8행이며, 클라이언트 토큰 획득·형식(#3,#4)은 PUSH-065 신규 계약으로 흡수된다.

## 5. APNs 전환으로 새로 필요한 요구사항 (NEW_REQUIRED 4)

- **토큰 계약**(PUSH-065): hex 토큰+환경(sandbox/production)+topic(bundle id) 바인딩, 기존 토큰 이관 불필요. 선행: 최종 Bundle ID(OD-18), 자격(OD-16).
- **동기 오류 매핑**(PUSH-066): 200 접수/400·403·410·429·500 reason → 4분류, 410 `Unregistered` 즉시 폐기, `BadDeviceToken`(환경 불일치) 처리, 판정 불가 상태 필요성 재결정.
- **자격 운용**(PUSH-067): .p8 provider token 발급·회전·보관, Team/Key ID, 환경별 endpoint 선택. 상태 UNKNOWN, 본 작업에서 설정 안 함.
- **배칭·묶음**(PUSH-068): 요청당 1기기 HTTP/2 동시성·연결 재사용·429 backoff, receipt 경로 삭제, collapse/thread team_id 기반.

필드 매핑 입력: `mutableContent`→`mutable-content`, `categoryId`→`aps.category`, `collapseId`→`apns-collapse-id`, `threadId`→`aps.thread-id`, `ttl`→`apns-expiration`, `priority:'high'`→`apns-priority:10`, `sound/badge`→`aps` 내부, `channelId` iOS 무대응. badge 실제 전송 여부 결정 포함(PUSH-027).

## 6. 공급자 설정 확인이 필요한 항목 (UNDECIDED 5 + UNKNOWN)

deposit/checkin 도달성(PUSH-003), 레거시 RPC 외부 호출자(PUSH-026), badge 의도(PUSH-027), Android 존폐(PUSH-069), 운영 사실 전반(PUSH-070). Apple Developer 등록·최종 Bundle ID·.p8 보관·entitlements는 전부 미프로비저닝으로 기록됨(OD-16/OD-18/OD-21, `web-providers/provisioning-checklist.md:44-51`). 웹 푸시는 하지 않는다(C-60).
