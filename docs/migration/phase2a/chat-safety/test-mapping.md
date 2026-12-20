# 테스트 근거

기준선 `77a5fef`. 규칙별 `test_refs`와 `test_status`는 [rules.json](rules.json)에 연결했다. **실행하지 못한 테스트는 NOT_RUN으로 기록했고, CI 통과 여부를 실행 결과로 쓰지 않았다.**

## 1. 실행 결과 (이번 조사)

환경: Node v24.22.1, npm 10.9.4, `psql` 있음, Python 3.12.3. `node_modules` 없음, `uv`·`deno`·Xcode 없음.

| 시도 | 명령 | 결과 |
|---|---|---|
| 환경 점검 | `npm run test:preflight` | **PASS** (임시 디렉터리 여유 0.5GiB 경고) |
| Edge 단위 | `node --test infrastructure/supabase/functions/_shared/push-delivery.test.ts` | **PASS 10/10** |
| CI 선택 규칙 | `node --test scripts/ci-checks.test.mjs` | **PASS 11/11** |
| DB 스위트 3개 | `node scripts/test-suites.mjs database release-security friend-group-conversation v15-commitments` | **NOT_RUN** — 격리 스택 기동 실패 `No managed stack was found for this project.` 스위트 본문 미실행이라 코드 FAIL로 판정하지 않음 |
| DB 재시도/probe | `release-security` 단독, `test:preflight -- --probe` | **NOT_RUN** — 동일 지점 동일 오류. 특정 스위트 문제가 아니라 이 환경의 스택 기동 자체 실패 |
| Jest | `npm run test:unit` | **NOT_RUN** — `node_modules` 부재. `npm ci` 약 1,440패키지·임시공간 부담으로 미시도 |
| backend pytest / Deno / iOS / e2e / db-graph unittest | 각 명령 | **NOT_RUN** — uv·deno·Xcode·node_modules·pglast 부재 |

따라서 규칙 `test_status`는 PASS 0건, NOT_RUN 58건, NO_TEST 21건이다. 실행해 통과한 `push-delivery.test.ts`는 페이로드 검증만 다루고 safe_pair 재검사(SAFETY-075)를 검증하지 않으므로 PASS로 기록하지 않았다. DB 통합 테스트가 존재하는 규칙도 이번 조사에서 실행 증거가 없어 NOT_RUN이다.

## 2. 테스트 자산 개요

| 위치 | 자산 | 이 축 관련성 |
|---|---|---|
| `frontend/tests/unit/` | Jest 20파일 91케이스 | moment-reactions, account-cache, push-contract, session-storage 등 |
| `frontend/tests/integration/` | DB 통합 `.mjs` 22개 + SQL 33개 (pgTAP 0, SQL assert+rollback) | 핵심 자산. 카탈로그 DB 스위트 21개 |
| `frontend/tests/e2e/` | Playwright 1시나리오 | 채팅·사진·신고·나가기 흐름 |
| `backend/tests/` | pytest 37개 | AI 전용, 이 축 무관(개인정보 인접 2건) |
| `ios/ReelTests`·`ReelUITests` | XCTest 55개 | 전부 온보딩, **이 축 0개** |
| Edge 단위 | 3파일 | `group-moments`/`memory-photos` 단위 테스트 없음 |
| `docs/migration/phase2a/db-graph/tests/` | unittest 6개 | A1 도구 무결성, **CI 미등록** |

CI: Full(main/태그/merge queue/수동/주간)에서 DB 3샤드+upgrade 2샤드+e2e+static(Jest 포함) 전체 실행. PR은 경로 기반 선택 실행이라 일반 `frontend/src` 변경은 DB 스위트를 돌리지 않는다(고위험 키워드/마이그레이션 시 확대).

## 3. 주제별 커버리지 (존재하는 테스트)

| 주제 | 대표 테스트 | 검증 내용 | 규칙 |
|---|---|---|---|
| 권한 없는 채팅 조회·전송 | `social-groups.test.mjs:382-450`, `release-security.sql:3-68` | 비회원 0행·거부, `messages.body` 직접 SELECT 42501, Realtime 페이로드 `{id,group_id}`뿐, 전 테이블 RLS·grant 카탈로그 | SAFETY-004/009/012/072 |
| 차단된 사용자 접근 | `social-groups.test.mjs:693-755`, `friend-groups.mjs:649-652`, `v16-moments.mjs:317-320`, `v15-rounds.mjs:83-89`, `team-onboarding.mjs:81-102` | 메시지/인용/알림/Moment 숨김, 후보 제외, 초대 unavailable 은폐, 푸시 회수 | SAFETY-040/048/052/075 |
| Moment·Storage 접근 | `v16-moments.mjs:91-280`, `v15-commitments.sql:68-92,232-275` | 구성원 전용, 타방/외부인/신고자/작성자 탈퇴 시 404, Storage 직접 download 거부, EXIF 제거, 멱등·409, 앨범 동의 철회 | SAFETY-020~035 |
| 그룹 탈퇴·만료 후 조회 | `friend-groups.mjs:481-492,668-814`, `group-journey.sql:130-139`, `v15-commitments.sql:276-302` | 탈퇴 후 활동/기록 거부, 만료 시 cron 없이 `can_read_group_chat=false` | SAFETY-016/017/059 |
| 신고·중복 | `social-privacy.sql:78-80`, `supplier-programs.mjs:357-371`, `v16-moments.mjs:256-258` | 스토리/프로그램 신고 중복 방지, Moment 신고 숨김 | SAFETY-041~046 |
| contact_privacy·공개 범위 | `social-privacy.sql:18-132`, `pilot-readiness.mjs:150-165` | 중복 멱등·revision, matched 비노출, 차단 시 프로필/초대 차단과 복원, 전화 변경 재매칭 | SAFETY-050/053~055 |
| 삭제·보존 | `v15-rounds.mjs:308-347`, `v16-moments.mjs:268-280`, `friend-groups.mjs:406-410` | `delete_request` 접수·집계만, Moment/공유 cleanup 목록 | SAFETY-058/064/065 |

## 4. 커버리지 공백

1. **SwiftUI 클라이언트 전체**: 이 축 XCTest 0개. Expo 규칙 테스트가 Swift 구현을 검증하지 않는다.
2. **signed URL**: 발급·만료·차단/탈퇴/삭제 후 무효화 테스트 없음(SAFETY-038).
3. **계정 삭제 실행·보존**: `delete_request` 접수만 검증. 실제 파기·유예·재로그인 차단 없음. retention/cleanup RPC·cron 6종 직접 테스트 없음(SAFETY-058/064).
4. **신고 중복**: 메시지/공유/사진/그룹원 신고 중복 멱등성 없음. `review_report` 호출 테스트 없음(SAFETY-041/047).
5. **탈퇴 본인의 조회 차단**: chat/messages RLS/Moment/공유 목록 직접 단언 없음(활동·기록·설정·푸시만).
6. **Moment 경계**: 가입 전 히스토리, 탈퇴 본인 read, 차단 시 캡션/반응 가시성, 장기 보존/만료 없음.
7. **contact 차단의 채팅 영향**: 탐색/초대/스토리/모집만 검증, 기존 그룹 채팅·Moment 영향 없음.
8. **차단 해제 복원**: 채팅 가시성 복원 단언 없음(contact 차단은 복원 단언 있음).
9. **anon 거부·Realtime 비수신**: 직접 단언 없음.
10. **버킷 정책 전수**: `release-security.sql` 비공개 버킷 단언이 `group-memories`/`group-moments`를 누락한다(없는 버킷명 `memory-photos` 검사).
11. **Edge 단위 테스트 부재**: `group-moments`/`memory-photos` 핸들러 단위 테스트 없음.
12. **PR 선택 실행 사각**: 일반 `frontend/src` 변경은 DB 스위트를 돌리지 않아 채팅 규칙 회귀가 PR 단계에서 DB로 검증되지 않을 수 있다.

## 5. 후속 검증 제안

| 우선 | 제안 | 근거 |
|---|---|---|
| P0 | 격리 스택 기동 실패 해소 또는 Fast checks 원격 dispatch로 핵심 5스위트(release-security, friend-group-conversation, v15-commitments, v16-moments, social-groups) 기준선 통과 확정 | 이번 조사 DB 실행 증거 0건 |
| P0 | 계정 삭제 실행 E2E 신설(요청→유예→파기/보존 예외→재로그인 차단) | SAFETY-058 |
| P0 | SwiftUI 채팅/Moment/신고/차단 최소 테스트 세트 | SAFETY-073 |
| P1 | signed URL 발급/만료/무효화, 신고 중복+`review_report`, 탈퇴 본인 조회 차단, retention/cleanup 직접 테스트 | §4-2~5 |
| P2 | Moment 히스토리 경계, 차단 해제 복원, contact 차단 채팅 영향, anon 거부, Realtime 비수신, 버킷 단언 보강, Edge 단위 테스트, db-graph CI 등록 | §4-6~11 |
