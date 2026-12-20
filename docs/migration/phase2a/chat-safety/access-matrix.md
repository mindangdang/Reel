# 접근 권한표 — 주체 9종 × 자원 8종

기준선 `77a5fef`. 범례: ● 가능, ○ 불가, ◐ 조건부(조건은 셀/주석), — 해당 없음. 각 셀은 읽기/생성/수정/삭제 순으로 표기하고, 강제 수단(RPC/RLS/Storage/Realtime)을 분리했다. 규칙 ID는 [rules.json](rules.json) 참조.

공통 전제:

- 클라이언트 직접 select는 `messages(id,group_id)`, `chat_policy_revisions`/`meeting_revisions`/`discovery_revisions` 본인 행, `profiles(user_id)`로 한정된다. 그 외 자원은 RLS enable + grant 없음/revoke라 SECURITY DEFINER RPC 경유만 가능하다(SAFETY-072).
- 주체 9종(비인증/일반 인증/팀 구성원/그룹 구성원/탈퇴한 사용자/차단된 사용자/신고 대상 사용자/관리자/service_role)을 자원 8종(메시지/채팅방/Moment/프로필/연락처/미디어/신고 기록/차단 기록)에 대해 표기했다. 자원 특성에 따라 일부 행은 세분(소개 미완료·작성자)하거나 병합(팀/그룹 구성원)했으며, 병합 행은 두 주체 모두에 같은 권한이 적용됨을 뜻한다.
- 공개 RPC execute는 `authenticated`만, anon/public은 revoke. 내부 판정 함수(`pair_blocked` 등)와 미디어 내부 RPC(`v16_moment_media` 등)는 service_role 전용이라 클라이언트가 actor를 위조할 수 없고 Edge가 JWT에서 actor를 도출한다(SAFETY-039).
- "일반 인증 사용자"는 active(본인인증+얼굴 완료) 전제다. PASS/얼굴 미완료자의 신고·차단 허용 범위는 OD-03 미결정이며 현행은 불가하다(SAFETY-056).

## 1. 자원별 권한표

### 메시지

| 주체 | 읽기 | 생성 | 수정 | 삭제 | 강제 수단 |
|---|---|---|---|---|---|
| 비인증 | ○ | ○ | ○ | ○ | RPC 로그인 필수, grant 없음 |
| 일반 인증(비구성원) | ○ | ○ | ○ | ○ | RPC `can_read_group_chat`, RLS `chat_read` |
| 팀 구성원(그룹 비소속) | ○ 그룹 메시지는 불가. 파트너 1:1 채팅은 별도 표면(SAFETY-078) | ○ 그룹 전송 불가, 파트너 전송은 safe_pair 조건 | ○ | ○ | RPC/RLS 동일 |
| 그룹 구성원(소개 완료·기간 내) | ● joined_at 이후·차단 쌍 제외 | ● member_count≥2 등 | ○ 기능 없음 | ○ 기능 없음 | RPC, RLS, Realtime (id,group_id)만 |
| 그룹 구성원(소개 미완료) | ○ | ○ | ○ | ○ | RPC 소개 게이트 |
| 탈퇴한 사용자 | ○ | ○ | ○ | ○ | RPC member 검사, RLS |
| 차단된 사용자(상대 메시지) | ○ 해당 author 행 제외 | ◐ 전송 가능, 답장 불가 | ○ | ○ | RPC 필터, RLS, 알림 제외 |
| 신고 대상 사용자 | ◐ 일반 메시지는 숨겨지지 않음 | ● 구성원 조건 동일 | ○ | ○ | RPC (Moment만 숨김) |
| 관리자 | ○ 구성원 아니면 불가 | ○ | ○ | ○ 삭제 수단 없음 | RPC is_admin은 신고 검토만 |
| service_role | ● | ● | ● | ● | RLS 우회 (Edge 내부 연산으로 한정) |

근거: SAFETY-003~013, SAFETY-017, SAFETY-040, SAFETY-063.

### 채팅방(그룹)

| 주체 | 읽기(카드/목록) | 생성 | 수정(연장/privacy) | 삭제(탈퇴/종료) | 강제 수단 |
|---|---|---|---|---|---|
| 비인증 | ○ | ○ | ○ | ○ | RPC |
| 일반 인증 | ○ 본인 member 행만 목록 | ○ 직접 생성 불가(매칭으로만) | ○ | ○ | RPC |
| 팀 구성원 | ◐ 자기 그룹만 | ○ 상호 선택 배정으로만 | ◐ 자기 그룹 연장 투표 | ◐ 자기 그룹 탈퇴 | RPC |
| 그룹 구성원 | ● 마스킹 조건 적용 | — | ● 연장 동의/철회, privacy 철회 | ● 본인 탈퇴(left_at) | RPC |
| 탈퇴한 사용자 | ○ | ○ 재합류 경로 없음 | ○ | — | RPC |
| 차단된 사용자 | ◐ 카드 유지, 상대 정보 마스킹 | ○ safe_pair 실패 시 생성 중단 | ◐ 정족수 카운트에서 차단 쌍 제외 | ● 본인 탈퇴 가능 | RPC, trigger |
| 신고 대상 사용자 | ◐ 동일 | ○ 미기각 신고 시 생성 중단 | ◐ | ● 본인 탈퇴 가능 | RPC, trigger |
| 관리자 | ◐ moderation 조회만 | ○ | ○ | ○ | RPC is_admin |
| service_role | ● | ● | ● | ● | 내부 함수/cron |

근거: SAFETY-001/002/011/014~017/051.

### Moment

| 주체 | 읽기 | 생성 | 수정 | 삭제 | 강제 수단 |
|---|---|---|---|---|---|
| 비인증 | ○ | ○ | ○ | ○ | Edge JWT, RPC |
| 일반 인증(비멤버) | ○ 404 은닉 | ○ | ○ | ○ | Edge eligible, 가시성 판정 |
| 팀 구성원(그룹 비소속) | ○ | ○ | ○ | ○ | share_room 판정 |
| 그룹 구성원 | ● 가시성 조건 충족 시 | ● 정책 on+open_group+동의 | ○ 수정 없음(반응만) | ◐ 본인 것만 | Edge 프록시, RLS restrictive, RPC |
| 작성자 | ◐ 본인 것도 방·정책 조건 동일, 상태 조회는 본인만 | ● | ○ | ● delete/discard | Edge, RPC |
| 탈퇴한 사용자 | ○ 작성자 포함 전원 불가 | ○ | ○ | ◐ 본인 삭제는 Edge 자격 재확인 | Edge, 가시성 판정 |
| 차단된 사용자 | ○ 상호 비공개 | ◐ 자기 그룹 조건 동일 | ○ | ◐ 본인 것만 | safe_pair |
| 신고 대상/신고자 | ◐ 신고자에게만 비공개, 타인은 계속 보임 | ● | ○ | ◐ 본인 것만 | trigger, 가시성 판정 |
| 관리자 | ○ 전용 조치 없음 | ○ | ○ | ○ takedown 없음 | — |
| service_role | ● 판정 경유 | ● reserve/finalize | ● cleanup 전이 | ● cleanup | 내부 RPC 전용 |

근거: SAFETY-021~032, SAFETY-046.

### 프로필

| 주체 | 읽기 | 생성/수정 | 삭제 | 강제 수단 |
|---|---|---|---|---|
| 비인증 | ○ | ○ | ○ | RPC, RLS `profile_read` |
| 일반 인증 | ◐ `can_read_profile` 통과 시(차단 시 본인 외 불가) | ● 본인만 | ○ 삭제 경로 없음(요청만) | RPC, RLS |
| 팀 구성원 | ◐ 같은 그룹/초대 맥락 가시 | ● 본인만 | ○ | RPC |
| 그룹 구성원 | ● share 조건 적용, 사진은 별도 판정 | ● 본인만 | ○ | RPC, Storage 정책 |
| 탈퇴한 사용자 | ◐ 타인 프로필은 일반 조건, 본인 닉네임은 메시지와 함께 잔존 | ◐ active 상실로 제한 | ○ | RPC active 검사 |
| 차단된 사용자 | ○ discovery_blocked면 본인 외 불가 | ● 본인만 | ○ | RPC |
| 신고 대상 사용자 | ◐ safe_pair 맥락에서 제외, 일반 조회는 조건부 | ● 본인만 | ○ | RPC |
| 관리자 | ◐ moderation 큐 범위 | ○ | ○ | RPC is_admin |
| service_role | ● | ● | ● | RLS 우회 |

근거: SAFETY-053/054/058. 항목별 공개 범위는 OD-07.

### 연락처

| 주체 | 읽기 | 생성(지인 차단 추가) | 수정 | 삭제(지인 차단 해제) | 강제 수단 |
|---|---|---|---|---|---|
| 비인증 | ○ | ○ | ○ | ○ | RPC |
| 일반 인증 | ◐ 본인 목록 suffix만, 타인 번호 공개 경로 없음 | ◐ 본인 인증 전화 전제, 200 상한 | — | ● 본인 id만 | RPC `contact_privacy` |
| 팀/그룹 구성원 | ◐ 동일(구성원 자격 무관) | ◐ 동일 | — | ● 본인 것만 | RPC |
| 탈퇴한 사용자 | ○ active 상실 | ○ | — | ○ | RPC active 검사 |
| 차단된 사용자 | ◐ 본인 목록만 | ◐ 동일 | — | ● 본인 것만 | RPC |
| 신고 대상 사용자 | ◐ 본인 목록만 | ◐ 동일 | — | ● 본인 것만 | RPC |
| 관리자 | ○ digest 조회 경로 없음 | ○ | ○ | ○ | — |
| service_role | ● | ● | ● | ● | 내부 비교 전용 |

근거: SAFETY-050/055. C-06 연락처 회원 조회는 신설 계약이다.

### 미디어 (Storage 객체)

| 주체 | 읽기 | 생성(업로드) | 수정 | 삭제 | 강제 수단 |
|---|---|---|---|---|---|
| 비인증 | ○ | ○ | ○ | ○ | Storage RLS, Edge JWT |
| 일반 인증 | ◐ 본인 프로필 사진만 직접, 타인은 맥락 판정 | ◐ Edge 경유만, 직접 INSERT 정책 없음 | ○ | ◐ 본인 Moment/memory/공유만 | Storage 정책 3종, Edge 프록시 |
| 팀 구성원 | ◐ 그룹 맥락 사진 조건부 | ◐ 그룹 조건 충족 시 | ○ | ◐ 본인 것만 | Edge, Storage 정책 |
| 그룹 구성원 | ● Moment/공유/앨범 가시성 조건 | ● 정책·동의·open 조건 | ○ | ◐ 본인 것만 | Edge 프록시 재확인 |
| 탈퇴한 사용자 | ○ 그룹 미디어 전원 불가 | ○ | ○ | ◐ 본인 삭제 자격 재확인 | Edge, 가시성 판정 |
| 차단된 사용자 | ○ 상호 비공개 | ◐ 자기 조건 동일 | ○ | ◐ 본인 것만 | safe_pair, Storage 정책 |
| 신고 대상/신고자 | ◐ Moment/공유는 신고자만 숨김, memory는 무영향 | ● | ○ | ◐ 본인 것만 | Edge, trigger |
| 관리자 | ◐ 얼굴 미리보기 signed URL 45초만 | ○ | ◐ 승인/반려(retake 시 cleanup 큐) | ○ Moment takedown 없음 | Edge, RPC admin+AAL2 |
| service_role | ● | ● | ● | ● cleanup | Edge 내부 연산 |

근거: SAFETY-019/020/026/034~038. signed URL은 프로필만 60/120/45초이며 만료 전 소지자 사용이 가능하다.

### 신고 기록

| 주체 | 읽기 | 생성 | 수정(상태 전이) | 삭제 | 강제 수단 |
|---|---|---|---|---|---|
| 비인증 | ○ | ○ | ○ | ○ | RPC, grant 없음 |
| 일반 인증 | ○ 본인 신고 목록 조회 경로 없음 | ◐ eligible/그룹 동료/가시 대상만 | ○ | ○ | RPC |
| 팀/그룹 구성원 | ○ | ● 그룹 맥락 대상 신고 가능 | ○ | ○ | RPC, trigger |
| 탈퇴한 사용자 | ○ | ○ active 상실 | ○ | ○ | RPC |
| 차단된 사용자 | ○ | ◐ 이미 차단한 상대는 eligible 경로 불가 | ○ | ○ | RPC eligible |
| 신고 대상 사용자 | ○ 통지 없음(activity 증거 신고만 결과 통지) | ◐ 맞신고는 자격 조건 동일 | ○ | ○ | RPC |
| 관리자 | ● OPEN 큐 100건+증거 | — | ● RESOLVED/DISMISSED/RESTRICT | ○ 행 삭제 없음 | RPC is_admin+aal2 |
| service_role | ● | ● | ● | ● | RLS 우회 |

근거: SAFETY-041~047.

### 차단 기록

| 주체 | 읽기 | 생성 | 수정 | 삭제(해제) | 강제 수단 |
|---|---|---|---|---|---|
| 비인증 | ○ | ○ | ○ | ○ | RPC, grant 없음 |
| 일반 인증 | ◐ 본인이 차단한 상대 목록만 | ◐ eligible/그룹 동료만(핵심), 맥락 차단은 느슨 | — | ● 본인 행만 | RPC |
| 팀/그룹 구성원 | ◐ 본인 목록만 | ● 그룹 동료 차단 가능 | — | ● 본인 행만 | RPC, trigger |
| 탈퇴한 사용자 | ○ | ○ active 상실 | — | ○ | RPC |
| 차단당한 사용자 | ○ 목록·통지 없음 | ◐ 맞차단은 자격 조건 동일 | — | ○ 상대 행 삭제 불가 | RPC |
| 신고 대상 사용자 | ◐ 본인 목록만 | ◐ 자격 조건 동일 | — | ● 본인 행만 | RPC |
| 관리자 | ○ 전용 조회 없음 | ○ 관리자 차단 경로 없음 | ○ | ○ | — |
| service_role | ● | ● | ● | ● | trigger 포함 |

근거: SAFETY-048~051.

## 2. 강제 수단 분리 요약

| 수단 | 담당 범위 | 대표 근거 |
|---|---|---|
| RPC (SECURITY DEFINER 디스패처) | 채팅 조회·전송·읽음·탈퇴, 신고·차단 제출/처리, contact_privacy, 프로필 조회, Moment 반응/상태 | SAFETY-004/009/041/048/050 |
| RLS | `messages.chat_read`, Moment restrictive 정책, `chat_policy_revisions` 본인 행, `profiles.profile_read`, 전 테이블 deny-by-default | SAFETY-012/013/072 |
| Storage policy | `profile-photos` SELECT 3종만. INSERT 정책 없음, group-* 버킷 정책 없음 | SAFETY-020 |
| Realtime | `messages(id,group_id)` INSERT/UPDATE, `chat_policy_revisions` 전체 컬럼. 행 가시성은 RLS가 결정 | SAFETY-012/013 |
| Edge (service_role) | Moment/memory/프로필 업로드·읽기 프록시·삭제·cleanup, JWT 수동 검증, JPEG 재인코딩 | SAFETY-026/039 |
| Trigger | 차단/신고 시 방 종료·revision bump·Moment 신고 검사, engagement 추적 | SAFETY-051/068 |
| UI만 | composer 표시(canChat), 동의 체크 버튼 비활성, 캡션 절단, 캐시 clear. 서버 강제의 보완이며 단독 차단 수단이 아님 | SAFETY-011/022/052 |
