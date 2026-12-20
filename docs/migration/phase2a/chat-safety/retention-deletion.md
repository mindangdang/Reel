# 보존·삭제 및 Storage 연계

기준선 `77a5fef`. 표기: **[soft]** 논리 삭제 플래그/상태, **[물리]** DELETE/cascade, **[숨김]** 행 유지·읽기 차단, **[SET NULL]** 참조만 절단·본문 유지, **[파일]** Storage 객체 실제 삭제, **[없음]** 구현 없음. 현행 수치(48h/30일 등)는 구현 사실이며 OD-13/OD-14 결정이 아니다. 보존 기간·삭제 정책을 임의 확정하지 않았다.

핵심 결론: **7개 이벤트 중 물리 삭제를 일으키는 것은 사실상 없다.** 전부 상태 전이+가시성 차단이며, 계정 탈퇴는 요청 기록에서 끝난다(SAFETY-058). 물리 삭제는 본인 미디어 삭제, cleanup 큐 경유 파일 삭제, 운영 데이터 만료, FK cascade(발동 경로 없음)로 좁다.

## 1. 이벤트 × 자원 영향 표 (7 이벤트)

| # | 이벤트 (주체·트리거) | 채팅 메시지 | Moment·미디어 | 신고 | 차단 | 프로필·연락처 |
|---|---|---|---|---|---|---|
| 1 | **그룹 종료** — cron `dongne-friend-group-match`(10분) engagement 만료, 차단/신고 trigger 안전 종료, 레거시 maintenance | [숨김] 행 유지. 친구 그룹은 전원 읽기 불가, 레거시 그룹은 읽기 유지+시스템 메시지(불일치) | [숨김+유지] Moment 열람 불가, 행·파일 삭제 없음. PUBLISHED 만료 없음. 레거시 공유만 30일 cleanup 대상 | 영향 없음 | 영향 없음 | 영향 없음. 멤버 `left_at`도 안 찍힘, 큐만 IDLE |
| 2 | **그룹 탈퇴** — 본인 `leave_group` | [soft 멤버십] `left_at` 기록. 본인 메시지는 삭제·익명화 없이 남고 남은 멤버에게 계속 보임. 전원 탈퇴 시 DISBANDED | [숨김] 본인 Moment는 타인에게도 숨겨짐. 행·파일·반응 유지 | 영향 없음 | 영향 없음 | 영향 없음. 예치 진행 중이면 탈퇴 거부 |
| 3 | **팀 해체** — **해체 액션 없음**. 근접 경로 disconnect/cancel | [없음] disconnect는 링크 타임스탬프만, cancel은 MATCHED 이후 불가라 그룹 형성 후 이탈 경로 없음 | 영향 없음 | 영향 없음 | 영향 없음 | [soft] unit CANCELLED + preferences [물리] 삭제 |
| 4 | **사용자 차단** — 본인 `block` + trigger 4종 | [숨김] 삭제 없음. 양방향 메시지·답장·알림 숨김 | [숨김] Moment 상호 숨김, 파일 유지 | 차단 자체는 신고를 만들지 않음. 신고 INSERT도 같은 안전 종료 trigger 발동 | 행 INSERT + pending 초대 DECLINED + revision bump + v15 방 종료(비가역). 해제해도 복원 없음 | 연락처 차단은 별도 체계, 상호 영향 없음 |
| 5 | **계정 탈퇴** — 본인 `delete_request` | [유지+부분 숨김] 메시지·닉네임 그대로 남음. 본인은 active 실패로 접근 불가 | [숨김+유지] Moment·프로필 사진 숨겨지나 행·파일 유지, 파일 삭제 없음 | [유지] 전부 유지 | [유지] 양방향 유지, 차단 효과 지속 | [soft 상태만] DELETION_REQUESTED + device_tokens [물리] 삭제 + 감사 이벤트. 생년월일·위치·digest·인증 기록 전부 유지, 세션 폐기 없음 |
| 6 | **관리자 삭제/조치** — `review_report`, 얼굴 심사 | [없음] 메시지 삭제/수정 RPC 없음. 신고 상태 전이만 | [부분] 얼굴 retake 시 사진 cleanup 큐→파일 삭제. Moment/공유 관리자 삭제 없음 | [soft] status 전이 + 감사 이벤트. 행 삭제 없음 | 관리자 차단/해제 없음 | [없음] 계정·프로필 삭제·익명화 경로 없음 |
| 7 | **보존 기간 만료** — cron 18종 중 관련분 + Edge cleanup | [없음] 메시지·알림 본문 만료 삭제 없음. push 잡만 14일 [물리] 삭제 | 유형별 상이(§2). PUBLISHED Moment·READY memory·VERIFIED 사진 만료 없음 | 스토리 증거만 90일 [물리] 삭제. 본체·활동 증거 만료 없음 | [없음] 차단 만료 없음 | 얼굴 PENDING 30일→RETAKE, RETAKE 30일→행 [물리] 삭제+파일 큐. 프로필/연락처 만료 없음 |

근거 규칙: SAFETY-058~071. 대표 소스: `infrastructure/supabase/migrations/202612130124_retire_browsing_and_group_creation.sql:152-157,189-236,290-299`, `202612110105_group_engagement.sql:102-106,319-345`, `202612150141_v16_group_moments.sql:48-56,308-336`, `202612150137_v15_commitments.sql:304-344`.

## 2. 미디어 유형별 보존 (현행 사실, OD-13 미결정과 분리)

| 유형 | soft 삭제 | 파일 삭제 | 자동 만료 | 행 물리 삭제 | 소스 |
|---|---|---|---|---|---|
| Moment PUBLISHED | 본인 delete | 즉시 remove + cleanup 재수집(DELETED+1h) | **없음** (author null/그룹 소실 시에만 cleanup 대상) | **없음** (tombstone 영구, 캡션·미션만 null) | `202612150141_v16_group_moments.sql:13-26,136-156` |
| Moment PENDING | discard/만료 | cleanup 경유 | reserved+48h → DELETED | 없음 | 동 파일 `:138-145` |
| 레거시 공유 사진 | remove/동의 철회 | memory-photos cleanup 경유 | **30일** 가시성+삭제 / PENDING 15분 / author·room null 즉시 대상 | cleanup에서 [물리] 삭제 (앨범 cascade) | `202612120112_socialing_shares.sql:24-30,79-88` |
| 기억 사진(memory) | delete | 즉시 remove + cleanup | READY **없음** / PENDING 15분 / owner·meeting null 대상 | cleanup [물리] 삭제 (신고 cascade) | `202612020015_memory_photos.sql:69-85` |
| 얼굴 심사 사진 | retake/교체 시 큐 | pilot-verification cleanup 경유 | PENDING 30일→RETAKE, RETAKE 30일→행 삭제, 예약 15분. **VERIFIED 무기한** | submission 행만 | `202612170164_v173_photo_retention.sql:16-54` |
| 프로필 사진(교체분) | — | cleanup 큐 경유 | 교체 즉시 큐 등록 | — | `202612100095_v12_verification.sql:202-207` |

cleanup RPC는 전부 service_role 전용이다. **Edge `group-moments?action=cleanup`과 `memory-photos?action=cleanup`은 레포 내 스케줄러가 없어**(`docs/PRODUCTION_CHECKLIST.md:72` 미완 항목) 실행이 보장되지 않는다(SAFETY-065). 파일럿 사진 cleanup만 pg_cron→Vault→HTTP로 연결돼 있으나 설정 부재 시 무동작한다(SAFETY-071). `dongne-v16-group-social-retention` cron은 이름과 달리 push 잡 14일 삭제뿐이다.

DB 삭제와 파일 삭제는 분리돼 있다. Moment/memory delete의 즉시 객체 삭제는 에러를 무시하므로(SAFETY-070), cleanup 미연결 시 파일이 영구 잔존한다. 예약 없이 객체만 생기는 경로는 없고, 고아 회수는 각 cleanup 경로에 의존한다.

## 3. 계정 탈퇴 흐름 상세

```
Expo 설정(2단계 확인+선택 사유) SettingsScreen.tsx:88-99
  → app_command('delete_request',{reason})   [authenticated]
  → 사유 enum 검증(무효='skipped', 차단 안 함)
  → private_user_data.status='DELETION_REQUESTED'   [soft]
    device_tokens 전체 DELETE                        [물리]
    audit_logs 'deletion_requested' INSERT
  → trigger: production·비mock일 때만 월별 사유 집계 +1 (개인 식별 없음, 영구 보존)
  → 클라이언트 router.replace('/')  (세션 signOut 코드 없음)
```

이후 단계 없음: 유예, 취소, 확정 삭제 배치, 운영자 삭제 RPC, auth.users 삭제, Storage 정리, Apple revoke 전부 미구현이다. Swift `deleteAccount()`는 no-op이다. UI 문구는 "운영자가 검토하고 삭제합니다"로 수동 처리를 전제하나 레포 내 삭제 절차 런북은 확인되지 않았다(UNKNOWN).

수동 물리 삭제 가정(auth.users 삭제, 코드 경로 아님): FK cascade가 발동해 프로필·인증·차단·연락처·멤버십·반응·팀 행은 사라지고, 메시지 본문·신고 사유·Moment 행/파일·공유 행·기억 사진 행·감사 로그는 SET NULL로 잔존한다. 버킷 3개 객체는 cascade 대상이 아니어서 Moment/공유/기억 사진은 cleanup이 돌면 수집되지만 **프로필/얼굴 사진 파일은 수집 경로가 없어 고아**가 된다. NO ACTION FK 6종(experience 계열)이 있으면 삭제 자체가 실패한다(SAFETY-066).

## 4. FK ON DELETE 핵심

| 자식 → 부모 | 동작 | 의미 |
|---|---|---|
| private_user_data → auth.users | CASCADE | auth 삭제 시 연쇄 시작점 |
| profiles → private_user_data | CASCADE | 프로필 행 소멸 |
| messages.author → profiles | **SET NULL** | 채팅 본문 영구 잔존 |
| messages.group_id → groups | CASCADE | 그룹 행 삭제 시 채팅 전멸 (삭제 경로 없음) |
| group_members → groups/profiles | CASCADE | 멤버십 소멸 |
| v16_moments.author → profiles | **SET NULL** | Moment 행·파일 잔존 → cleanup 대상화 |
| v16_moments.room | **FK 없음** | 그룹 삭제와 무연동, cleanup 검사가 유일한 연결 |
| reports.* (4개 FK) | **전부 SET NULL** | 신고 사유 본문 영구 잔존 |
| user_blocks/contact_* → private_user_data | CASCADE | 차단·연락처 digest 소멸 |
| socialing_units.owner/partner → profiles | CASCADE | 한쪽 삭제 시 팀 행 자체 소멸 |
| socialing_shares/memory_photos | SET NULL | 행 잔존 → cleanup 대상화 |
| v12_face_submissions.uid | CASCADE | 심사 행 소멸하나 사진 파일은 큐 미등록 고아 |
| socialing_partner_messages.sender/unit | CASCADE/CASCADE | 파트너 1:1 메시지는 계정·unit 삭제 시 함께 소멸(그룹 메시지와 반대) |

집계: profiles 참조 FK 107개 = CASCADE 74 / SET NULL 27 / NO ACTION 6. 현행 배치는 설계 결정이 아니라 누적 결과이며 OD-14에서 재설계 입력이 필요하다.

## 5. soft-delete·익명화·trigger

- `deleted_at` 컬럼은 전 DB에 `v16_moments.deleted_at` 1개뿐, `left_at`은 `group_members` 1개. `retention`/`anonym*`/`purged`/`archived` 컬럼 0개. 논리 삭제는 상태 enum으로 표현한다(SAFETY-067).
- 익명화 전용 메커니즘이 없다. 가장 근접한 것은 스토리 만료 시 본문 null화와 Moment 삭제 시 캡션·미션 null화뿐이며 작성자 참조는 남는다.
- 삭제·익명화를 수행하는 trigger는 없다. 전부 상태 전이/숨김/감사다(SAFETY-068). Storage 파일 삭제는 API 경유만 가능하다.

## 6. 위험 후보

| # | 위험 | 규칙 |
|---|---|---|
| R1 | 탈퇴 후 개인정보 무기한 잔존, UI 약속과 불일치 | SAFETY-058 |
| R2 | cleanup 스케줄러 부재로 파일/행 누적, 30일 규칙 실행 보장 없음 | SAFETY-065 |
| R3 | 프로필/얼굴 사진 고아 파일 수집 경로 없음 | SAFETY-066 |
| R4 | cascade 비대칭: 그룹 삭제 시 증거 소실 vs 계정 삭제 시 본문·사유 영구 잔존 | SAFETY-066 |
| R5 | 익명화 부재로 닉네임+본문 노출 지속 | SAFETY-067 |
| R6 | NO ACTION FK 6종이 계정 삭제를 차단 | SAFETY-066 |
| R7 | 차단/신고 비가역 방 종료, 오차단 시 그룹 전체 피해 | SAFETY-051/061 |
| R8 | 보존 규칙 채널별 불일치, 앨범 30일 삭제와 영속 기대 충돌 가능 | SAFETY-064 |
| R9 | 관리자 콘텐츠 조치 부재, RESTRICT 후에도 콘텐츠 잔존·노출 | SAFETY-063 |
| R10 | 파일 삭제 실패 무검사 지점 | SAFETY-070 |
| R11 | 팀 해체 부재 파급 | SAFETY-060 |
| R12 | 감사/집계/신고 영구 보존 | SAFETY-069 |
