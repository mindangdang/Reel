# 상태 전이 — 채팅·Moment·신고·차단

기준선 `77a5fef`. 규칙 ID는 [rules.json](rules.json) 참조. 수치는 현행 구현 사실이며 OD-10/OD-13 확정값이 아니다.

## 1. 그룹 (매칭 그룹: `groups.status` × `friend_group_engagement.state` × `friend_group_matches.state`)

| 전이 | 조건/주체 | 근거 |
|---|---|---|
| (없음) → groups ACTIVE + match ACTIVE + engagement TRIAL | roster 4명·전원 수락(또는 팀 수락)·전 쌍 safe_pair, `friend_match_ready` + track trigger (SAFETY-001/014) | `infrastructure/supabase/migrations/202612140127_experience_socialing_activation.sql:14-39` |
| TRIAL → EXTENDED | 마감 전 연장 정족수(3 또는 4, SAFETY-015) 도달, 1회만. v15는 `max_extensions=0`이라 전이 없음 | `infrastructure/supabase/migrations/202612110105_group_engagement.sql:483-489` |
| TRIAL/EXTENDED → ACTIVITY_AGREED | 활동 합의 정족수 도달 sync | `infrastructure/supabase/migrations/202612110105_group_engagement.sql:283-304` |
| ACTIVITY_AGREED → TRIAL/EXTENDED | 합의 무효화 재계획, 필요 시 연장 한도 1회 소비 | `infrastructure/supabase/migrations/202612110105_group_engagement.sql:306-318` |
| ACTIVITY_AGREED → ESTABLISHED | 합의 활동 verified. 이후 deadline 만료 없음 | `infrastructure/supabase/migrations/202612110105_group_engagement.sql:271-281` |
| TRIAL/EXTENDED → EXPIRED (+match CLOSED, groups EXPIRED) | deadline 경과 sync. 접근 차단은 sync 전에도 즉시 강제 (SAFETY-016) | `infrastructure/supabase/migrations/202612110105_group_engagement.sql:320-328` |
| engagement ACTIVE → CLOSED | match ACTIVE→CLOSED (전원 탈퇴, 안전 종료, 만료) | `infrastructure/supabase/migrations/202612110105_group_engagement.sql:184-188` |
| groups ACTIVE → DISBANDED | 마지막 구성원 탈퇴 (SAFETY-017) | `infrastructure/supabase/migrations/202612130124_retire_browsing_and_group_creation.sql:292-298` |
| groups ACTIVE → EXPIRED | engagement 만료 또는 v15 안전 종료 (SAFETY-051) | `infrastructure/supabase/migrations/202612150137_v15_commitments.sql:304-344` |

레거시 그룹: FORMING →(구성원 3명) ACTIVE(deadline+14일) → EXPIRED/DISBANDED/VERIFIED. MEETING_SCHEDULED/VERIFIED는 레거시 약속 흐름 상태로 매칭 그룹에서는 쓰이지 않는다(SAFETY-002, OD-06/OD-12).

## 2. 그룹 구성원 (`group_members`)

| 전이 | 조건 | 근거 |
|---|---|---|
| (없음) → `joined_at=t, left_at NULL` | 그룹 생성 시 4명 동시 / 레거시 초대 수락 | SAFETY-001/002 |
| 현재 구성원 → `left_at=t` | `leave_group`, privacy 동의 철회 | SAFETY-017 |
| `left_at` 이후 재합류 | 경로 없음 | SAFETY-017 |
| `last_read_at` NULL→t→t… | `mark_read` 단조 커서 (메시지 단위 아님) | SAFETY-010 |

## 3. 메시지 (`messages`)

| 전이 | 조건 | 근거 |
|---|---|---|
| (없음) → TEXT (author=본인) | `send_message` | SAFETY-004~006 |
| (없음) → SYSTEM (author NULL) | 내부 `system_message` (레거시/v7만) | SAFETY-008 |
| (없음) → MOMENT | Edge `group-moments` finalize | SAFETY-024 |
| 수정/삭제 전이 | **없음** (no-op update 1건은 Realtime 발화용) | SAFETY-007 |
| 가시성 상실 (행 유지) | 차단/연락처차단/탈퇴/만료/소개 미완료 시 조회·RLS에서 제외 | SAFETY-009/017/040 |

## 4. Moment·미디어

```
Moment:   (없음) --reserve--> PENDING --finalize--> PUBLISHED --delete--> DELETED --cleanup(1h+)--> DELETED+cleaned_at
          (없음) --discard--> DELETED        PENDING --discard/delete--> DELETED
          PENDING --48h 경과 cleanup--> DELETED
          PUBLISHED --작성자 null/그룹 삭제 cleanup--> DELETED   (그룹 종료·정책 off는 전이 없음, 가시성만 차단)
레거시공유: (없음) --reserve--> PENDING --publish(15분 내)--> READY --delete/동의철회(앨범)--> DELETED --cleanup--> 행 삭제
          PENDING --15분 cleanup--> 행 삭제   READY --30일 cleanup--> 행 삭제 (가시성은 30일부터 종료)
memory:   PENDING --(과거 publish)--> READY --delete--> DELETED --cleanup--> 행 삭제   (신규 생성 폐지, READY 무기한)
          READY --withdraw/restore--> group_shared 토글 (상태 전이 아님)
프로필:   예약행(15분) --publish--> 제출 PENDING --운영자 승인--> VERIFIED (photo_path 확정)
          PENDING --반려/30일--> RETAKE --30일--> 제출 행 삭제   (객체는 cleanup 큐 경유 삭제)
초안(클라이언트): PREPARING -> READY -> UPLOADING -> VERIFYING -> PUBLISHED(삭제) / FAILED(재시도) / CANCELLED(삭제)
```

근거: `infrastructure/supabase/migrations/202612150141_v16_group_moments.sql:13-36,136-180`, `202612120112_socialing_shares.sql:76-121`, `202612020015_memory_photos.sql:6-19,68-80`, `202612100095_v12_verification.sql:13-26,193-242`, `202612170164_v173_photo_retention.sql`, `frontend/src/lib/moment-upload-types.ts:1-32`. 규칙 SAFETY-022~035.

없는 전이: Moment 댓글·수정·앨범 조회·만료 자동 비공개·신고 누적 자동 조치·서버 초안. 부가 기능은 반응·인용 답장·미션 크레딧·푸시뿐이다.

## 5. 신고 (`reports.status`)

| 전이 | 트리거 | 근거 |
|---|---|---|
| (없음) → OPEN | 모든 제출 경로 insert default | `infrastructure/supabase/migrations/202612020001_schema.sql:156-161` |
| OPEN → RESOLVED | `review_report` RESOLVED 또는 RESTRICT | SAFETY-047 |
| OPEN → DISMISSED | `review_report` DISMISSED | SAFETY-047 |
| RESOLVED/DISMISSED → * | 없음 (OPEN 조건 update, 재처리 예외) | SAFETY-047 |
| 부수효과 | DISMISSED 시 safe_pair/Moment/공유 가시성 복원. **RESOLVED는 복원 안 됨**(미기각으로 취급) | SAFETY-040/046 |

채널별 차이: 핵심 신고는 중복 행 누적(SAFETY-041), 활동/체험/스토리/콘텐츠/사진 신고는 중복 no-op 또는 재사용(SAFETY-042~046). 콘텐츠 신고는 처리 전이 자체가 없다(SAFETY-044). 계정 제한 RESTRICTED → ACTIVE 해제 전이는 없다(SAFETY-047).

## 6. 차단

| 전이 | 트리거 | 근거 |
|---|---|---|
| 없음 → 사용자 차단 | `app_command block` / 맥락 block / 체험 신고 `block=true` (멱등) | SAFETY-048/049 |
| 차단 → 없음 | `app_command unblock` (본인 행만) | SAFETY-048 |
| 없음 → 지인 차단 | `contact_privacy add` (멱등, 200 상한) | SAFETY-050 |
| 지인 차단 → 없음 | `contact_privacy remove` (본인 id) | SAFETY-050 |
| 부수효과 복원 | 초대 DECLINED·v15 방 CLOSED·참석 취소는 해제해도 복원 안 됨 | SAFETY-051/061 |

방향성: 행은 단방향 저장이나 `pair_blocked`/`discovery_blocked`/`socialing_safe_pair`가 양방향 평가하므로 효과는 대칭이다. 상대 차단 행이 남아 있으면 해제해도 효과가 유지된다.

## 7. 파트너 1:1 채팅·활동 대화

- 파트너 메시지: (없음) → 행 insert만 있고 수정·삭제·읽음 전이가 없다. unit 상태가 PENDING/DECLINED이거나 safe_pair가 깨지면 조회·전송 모두 차단된다(SAFETY-078). sender FK CASCADE라 계정 삭제 시 본인 메시지가 소멸한다.
- 활동 게시글: 맥락이 열려 있을 때만 조회·게시 가능하고, 차단 상대 게시글은 조회에서 제외된다(SAFETY-079).

## 8. 계정 상태 (안전 연동분)

| 전이 | 트리거 | 근거 |
|---|---|---|
| ACTIVE → RESTRICTED | `review_report` RESTRICT (ACTIVE일 때만) | SAFETY-047 |
| RESTRICTED → ACTIVE | **경로 없음** | SAFETY-047 |
| * → DELETION_REQUESTED | `delete_request` (요청 기록에서 종료) | SAFETY-058 |
| DELETION_REQUESTED → 삭제 확정/취소 | **경로 없음** | SAFETY-058 |
