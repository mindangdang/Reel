# 푸시 알림과 iOS Communication Notifications (V17.3 Workstream C)

## 준비 상태

| 영역 | 상태 |
|---|---|
| 클라이언트 등록·권한·탭 라우팅·배지·억제 | `CODE_READY` (실기기 검증 필요) |
| 서버 발송·티켓·영수증·재시도·토큰 정리 | `CODE_READY` (마이그레이션 170–171 적용 + DB 테스트 필요) |
| iOS Communication Notification 확장(Swift NSE) + Config Plugin | `CODE_READY` (clean prebuild 생성 검증 완료, Xcode 컴파일·실기기 검증 필요) |
| Apple Developer capability/APNs 키, EAS 자격 증명, FCM | `CONFIG_REQUIRED` — 소유자 작업 프래그먼트 참조 |
| 호스팅 Supabase 시크릿(`PUSH_WORKER_SECRET`, `EXPO_ACCESS_TOKEN`)과 dispatch 스케줄 | `CONFIG_REQUIRED` (Workstream D와 조율) |

모의 테스트나 웹 문서 확인으로 네이티브/제공자 검증을 주장하지 않는다.

## 제공자 결정: Expo Push 유지 (직접 APNs 아님)

Expo Push Service는 `mutableContent`(→ APNs `mutable-content: 1`), `threadId`,
`collapseId`, `categoryId`, `badge`, `ttl`, `channelId`를 모두 지원하므로
Communication Notification에 필요한 페이로드를 그대로 전달할 수 있다
(<https://docs.expo.dev/push-notifications/sending-notifications/>).
직접 APNs/FCM 연동은 토큰 관리·자격 증명·재시도를 이중으로 구현해야 하므로
기술적으로 필요하지 않다. 단, Expo가 `data` 필드를 APNs 페이로드 루트에
배치하는지는 실기기에서 확장 로그로 확인해야 하며, 확장은 루트와
`data` 중첩 형태를 모두 허용한다.

## 페이로드 계약 v1

단일 기준은 `frontend/src/lib/push-contract.ts`이며, 서버
(`infrastructure/supabase/functions/_shared/push-delivery.ts`)와 Swift 확장이
같은 검증을 반복한다. 비호환 변경 시 `v`를 올리고 셋을 함께 바꾼다.

- `data`: `{v, eventId, kind, path?, conversationId?, reelComm?}`
- `reelComm`: `{v, kind, eventId, messageId, sender{id,name,avatarUrl?,avatarExpiresAt?},
  conversation{id,type,groupName?,others?}, preview?, path}`
- ID는 불투명 UUID만. 전화번호·좌표·토큰·추가 프로필 정보 금지.
- `avatarUrl`은 발송 시점에 권한 재검사 후 발급하는 30분 만료 단일 객체
  서명 URL이다. 비공개 버킷은 비공개로 유지되며 영구 공개 URL은 없다.
  차단/동의 철회 후에도 이미 전달된 알림과 만료 전 서명 URL은 회수할 수
  없다 — 짧은 만료가 그 구간을 제한한다.
- `preview`는 수신자가 메시지 미리보기를 켠 경우에만 포함된다(기본 꺼짐).

### Communication 적격성

적격: 1:1 메시지(현재 제품에 1:1 채팅 표면이 없어 생산자는 없음, 계약·확장은
지원), 4인 그룹 채팅 메시지, Moment 답글. 단, 실시간 작업에 보이는 이벤트가
정확히 1개일 때만이다. 초대·매칭·약속·보증금·체크인·시스템·요약(digest)·
반응·Moment 게시 자체는 일반 알림이며, 시스템 이벤트를 사람인 것처럼
꾸미지 않는다.

## 발송 수명주기

`push-dispatch` 1회 실행 = 3단계.

1. 작업 claim(기존 `claim_push`, 그룹 작업은 `guard_v16_group_push` 재검사)
   → 기기별 delivery 행 materialize(중복 억제 키: 작업+토큰)
   → 발송 직전 `push_guard_deliveries` 재검사(토큰 소유자, 활성 계정,
   알림 설정, 차단/신고 관계, 그룹 멤버십, 만료, 미리보기·아바타 허용)
   → Expo 발송(≤100/배치) → 티켓 기록.
2. 기기별 재시도: 지수 백오프(30초→최대 1시간), 최대 5회, 부분 배치 실패는
   해당 기기만 재시도. 작업 lease 만료 후 재claim돼도 티켓 완료 기기는
   재발송되지 않는다.
3. 영수증: 티켓 후 15분부터 조회(Expo 권고), 24시간 후 `receipt_expired`.
   `DeviceNotRegistered`는 토큰 삭제, `MessageRateExceeded`는 재시도,
   `InvalidCredentials`/`MismatchSenderId`는 `config_error`로 지표에 남는다.

의미론은 at-least-once + 중복 억제(collapseId 포함)다. 티켓/영수증 `ok`는
Expo/APNs/FCM 수락을 뜻할 뿐 기기 표시를 보장하지 않는다. 지표는
service_role 전용 `push_delivery_metrics()`로 조회한다.

계정 전환 격리: 토큰 재등록 시 소유자가 바뀌면 이전 계정의 대기 중
delivery가 취소되고, 발송 직전 소유자 재검사가 이중으로 막는다. 로그아웃은
detach를 먼저 시도하며, 오프라인으로 실패해도 다음 계정 등록이 토큰을
재할당한다.

## 클라이언트 동작

- 권한: 설정에서 명시적으로 요청(iOS alert/badge/sound). Android 채널
  `messages`(높음)/`default`를 토큰 요청 전에 생성.
- 등록 동기화: 로그인·계정 전환·토큰 회전 시 조용히 재등록(권한 프롬프트 없음).
- 포그라운드: 보고 있는 대화의 푸시는 배너/소리/배지를 억제(목록에는 남음).
- 탭: 목적지 allowlist 검증, 비로그인 시 보관 후 로그인 뒤 적용, 알 수 없는
  목적지는 알림함으로. 종료 상태 탭은 마지막 응답을 1회 소비. 중복 탭 dedupe.
- 배지: 읽지 않은 알림함 개수와 동기화, 푸시 페이로드에도 포함.
- 설정: 푸시 켜기/끄기(끄면 기기 detach + 대기 delivery 취소), 메시지
  미리보기 토글.

## iOS 확장

`frontend/plugins/reel-communication-notifications/` Config Plugin이 clean
prebuild마다 다음을 재생성한다. 수동 Xcode 단계 없음.

- 앱 타깃 entitlement `com.apple.developer.usernotifications.communication`
  (EAS Build가 App ID capability를 동기화:
  <https://docs.expo.dev/build-reference/ios-capabilities/>)
- 앱·확장 Info.plist `NSUserActivityTypes`에 `INSendMessageIntent`
  (<https://developer.apple.com/documentation/usernotifications/implementing-communication-notifications>)
- Swift `UNNotificationServiceExtension` 타깃 `ReelNotificationService`
  (번들 ID `<app>.NotificationService`), 앱에 임베드, EAS appExtensions 선언.

확장은 페이로드 검증 → 아바타 다운로드(8초 타임아웃, 512KB·이미지 타입 제한,
영구 캐시 없음) → `INPerson`/`INSendMessageIntent`(그룹은 다른 참여자를
recipients에, 현재 사용자는 제외, 그룹명은 speakableGroupName) →
`INInteraction` incoming donation → `content.updating(from:)` 순으로 동작한다.
어떤 실패에서도 원래 일반 알림을 그대로 전달하며, 유효한 메시지를 억제하지
않는다. `serviceExtensionTimeWillExpire`도 원본을 전달한다.

## 남은 실기기 검증

1. EAS 개발 빌드(iOS/Android)에서 권한 프롬프트, 토큰 등록, fg/bg/종료 탭.
2. Communication Notification 표시(아바타·이름·그룹명), Focus/요약 돌파 동작.
3. Expo `data` 페이로드가 확장에 도달하는 형태(루트 vs 중첩) 확인.
4. 계정 A→B 전환 후 A 메시지 미수신, 로그아웃 후 미수신.
5. 보고 있는 대화 억제, 배지 숫자, Android 채널별 표시.
6. 아바타 서명 URL 만료/차단 후 동작, 미리보기 끈 상태 표시.
7. 영수증 기반 `DeviceNotRegistered` 정리(앱 삭제 후 재발송).
8. Xcode에서 확장 타깃 서명/프로비저닝과 App Store 심사 제출.

## 겹침·조율 메모

- `eas.json`은 Workstream D 소유. 이 작업은 앱 설정(app.json 플러그인,
  `extra.eas.build.experimental.ios.appExtensions`는 플러그인이 주입)만 건드린다.
- 인증(B) 파일 미수정. 로그아웃 detach는 기존 ProfileScreen 경로 유지.
- DB 타입 재생성은 마이그레이션 적용 후 필요(로컬 DB 없음으로 미실행).
  새 RPC는 service_role 전용이라 클라이언트 타입에 영향 없음.
- 루트 `package.json` 테스트 목록에
  `frontend/tests/integration/push-plugin.test.mjs`와
  `infrastructure/supabase/functions/_shared/push-delivery.test.ts` 추가 필요
  (공유 파일이라 코디네이터가 통합).
