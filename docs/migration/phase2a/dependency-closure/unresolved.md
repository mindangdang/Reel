# UNKNOWN 및 Owner 확인 사항

UNKNOWN이 보수적으로 보호되고 후속 해결 방법이 지정된 항목들이다.
기계 판독 가능한 원본은 `closure-evidence.json`의 `unresolved`(A1 unresolved 44건)와
`object-disposition.json`의 UNKNOWN/UNDECIDED 분류에 있다.

## Owner 확인이 필요한 전제

1. **OD-23 승인 기록**: 이 분석은 Strategy B 채택 승인을 전제로 했으나 정본 문서는 OD-23을
   OPEN으로 기록한다. 승인 근거를 문서에 남기고, 신규 환경 프로비저닝과 기존 환경 종료는
   별도 승인으로 분리해야 한다. (Gate 1, 2A-11)
2. **OD-22 운영 지표**: 지표 RPC 6종·뷰 3종을 RM-10/RM-13으로 EXCLUDE했다.
   대체 지표 설계와 운영자 권한 모델은 2B에서 확정해야 한다.
3. **`guard_v16_group_push`**: RM-10 후보이나 PUSH-026 UNDECIDED와 테스트 소비자가 있다.
   외부 호출자 유무를 확인하면 EXCLUDE로 이동할 수 있다.

## 그래프 UNKNOWN 44건

- `consumer_not_observed` 37건: cron 18개 전부, RPC 8개, view 3개, endpoint 3개,
  function 3개, edge 1개, table 1개. 호출자 부재만으로 EXCLUDE하지 않았고,
  공식 제거 근거가 있는 것만 EXCLUDE했다. cron은 운영 등록 상태 자체가 UNKNOWN이라
  유지 cron 10개와 미결정 cron 7개, 결제 cron 1개(EXCLUDE)로 나눠 보호·분류했다.
- `routine_not_resolved` 4건: 전부 `net.http_post/4` 동적 호출
  (`v12_photo_maintenance`, `v12_payment_maintenance`, `enqueue_kakao_refresh`,
  `push_dispatch_tick`). 외부 호출 대상이 그래프 밖에 있어 관련 객체를 보호했다.
  해결 방법: 2B에서 Edge 호출 경로를 명시 계약으로 바꾸고 pg_net 사용 여부를 확정한다.
- `deployment_configuration` 3건: apple-notifications, portone-payments,
  verification-relay의 외부 등록. 해결 방법: 공급자 대시보드에서 등록 상태를 확인한다
  (구 환경 종료 전 필수).

## 운영 상태 UNKNOWN

- 전 공급자 CONFIGURED_VERIFIED 0건. Supabase 대시보드 provider 설정, Edge env,
  Vault/pg_cron/pg_net 활성화, 웹훅 등록, 호스팅(Cloudflare Pages 추정) 게시 상태가 미확인이다.
- iamport CSP 3호스트의 PASS 필요 여부. 해결 방법: PASS 실여정 검증 후 제거 여부를 정한다.
- `mock()` 게이트의 운영값, Moment 정책 플래그 운영값, cleanup Edge 스케줄러 연결 여부,
  moderation 큐 사용 여부, RESOLVED 신고의 영구 단절 의도.
- deposit/checkin push kind의 생산자 도달성(PUSH-003). 생산자가 없으면 kind 자체가
  vestigial인지 2B에서 확정해야 한다.

## 미결정 정책 (UNDECIDED 1,539개)

| OD | 남은 결정 | 영향 범위 |
|---|---|---|
| OD-01 | 매칭 알고리즘, purpose·점수 입력 경계, 후보 상한 | 개인 조건/점수 입력 객체 |
| OD-02 | 다중 초대·미선택자·활성 팀 산정·해체 파급 | 팀 형성 객체 |
| OD-03 | PASS 전 허용 범위, 얼굴 확인 시점, 성별 저장 | `active()` 분해, 인증 객체 |
| OD-06 | 보조 기능(F-37/44/46/47/50/53/55/56) 유지 여부 | 보조면 객체 대부분 |
| OD-07 | 프로필 확장 스키마, 관심사 카탈로그 | 프로필 객체 (OPEN) |
| OD-10 | 그룹 연장 정족수 3 vs 4, 미션 보상, 체크인 창 | 그룹 수명 객체 (OPEN) |
| OD-11 | AI 공급자, FastAPI 유지 여부 | endpoint 6개, AI 객체 (OPEN) |
| OD-12 | 레거시 세대 Baseline 포함 범위 | RM-14/RM-36 실행 범위 |
| OD-13 | 사진 보존 기간 | Moment/미디어 객체 (OPEN) |
| OD-19 | 웹 범위, 웹 인증 수단, 웹 투표 | 웹 표면 객체 |
| OD-22 | 운영 지표 권한 | 지표 객체 (OPEN, EXCLUDE 전제) |

## 분류상 UNKNOWN으로 남긴 객체

- unknown 센티넬 44개: 위 그래프 UNKNOWN의 표현이다.
- `function:app_private.v12_friend_group_pilot(...)`와 그 grant: 유지 Root에서 도달 불가하지만
  공식 제거 근거를 찾지 못해 보호했다. 2B에서 레거시 파일럿 로직인지 확인하면
  RM-14/RM-36으로 EXCLUDE할 수 있다.
- `universal_intent` RPC/함수: save/reactivate는 raise로 막혀 있으나 list/pause/delete는
  기존 기록용으로 유지된다(마이그레이션 152/153). RM-17은 클라이언트 타입만 대상이라
  DB 객체는 F-56/OD-06 결정 전까지 UNDECIDED로 보호했다.

## 그래프 한계로 인한 보호

- 디스패처 가지 단위 귀속 부재: 도달 가능한 레거시 객체를 MODIFY로 남겼다.
  해결 방법: 2B 계약 재설계 후 가지별 도달성 재계산.
- RLS 정책의 간접 의존(`active()` 경유 등)은 A1 간선 범위 밖이라 전수 확인되지 않았다.
  해결 방법: Baseline 정책 작성 시 정책별 헬퍼 의존을 명시한다.
- api-contracts RPC action 행은 세그먼트 과대근사라 필드 단위 계약으로 단정하지 않았다.
