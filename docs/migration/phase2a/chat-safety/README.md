# Reel Phase 2A · 채팅·Moment·미디어·신고·차단·개인정보 규칙 카탈로그 (2A-05)

- 기준선: `77a5fef2bab954b7b66f54385bba0b6476e67ee0` (원격 `main` HEAD와 일치 확인), branch `phase2a/chat-safety-rules`
- 범위: `group-moments` Edge, 채팅 RPC·테이블, 메시지·그룹 구성원 함수, 신고·차단 함수, `contact_privacy`, Storage bucket·policy, Realtime subscription, 미디어 업로드·삭제 Edge, RLS·trigger·cron, Expo·Swift 호출과 테스트
- 방법: 최종 유효 구현 기준(마이그레이션 169개의 rename 체인·`create or replace`·DROP·정책 교체를 끝까지 추적). A1 `db-graph/objects.json` 객체 ID와 A2 `api-contracts/contracts.json` 계약을 대조했고, 문서 주장과 코드가 다르면 코드를 우선하고 차이를 기록했다. A1 기준선(`0664638`)과 본 기준선의 DB 차이는 `providers.ts` 삭제뿐이라 A1 객체 ID를 그대로 사용했다.
- 전제 결정: D-02(팀 매칭 이후 4인 그룹 유지), D-03(활성 팀 최대 4개), D-11(JWT Bearer+서버 권한 검증), OD-17(UI/UX 정본은 `ios/` 내부 디자인 체계). 그룹 수명 OD-10, 보조 기능 OD-06, 사진 보존 OD-13, 계정 삭제·보존 OD-14, 프로필 공개 범위 OD-07은 미결정으로 연결만 하고 확정하지 않았다.

## 산출물

| 파일 | 내용 |
|---|---|
| [rules.json](rules.json) | 전체 비즈니스 규칙 79건 (`SAFETY-001`~`SAFETY-079`) |
| [state-transitions.md](state-transitions.md) | 채팅·Moment·신고·차단 상태 전이 |
| [access-matrix.md](access-matrix.md) | 주체 9종 × 자원 8종 접근 권한표 (RPC/RLS/Storage/Realtime 열 분리) |
| [block-propagation.md](block-propagation.md) | 기능 10종별 차단 효과 (서버 강제 vs UI) |
| [retention-deletion.md](retention-deletion.md) | 이벤트 7종 보존·삭제 및 Storage 연계 |
| [dependency-roots.json](dependency-roots.json) | 규칙별 A1 객체 ID 연결 |
| [target-gap.md](target-gap.md) | 현행·목표(01/03/04/05) 차이 |
| [test-mapping.md](test-mapping.md) | 테스트 근거와 실행 결과 |
| [unresolved.md](unresolved.md) | UNKNOWN 및 OD 연결 |

규칙 집계: disposition KEEP 21 / MODIFY 25 / UNDECIDED 24 / NEW_REQUIRED 7 / RETIRE 2. evidence STATIC 72 / UNKNOWN 6 / INFERRED 1. test_status NOT_RUN 58 / NO_TEST 21 / PASS 0. **KEEP은 재사용 후보일 뿐 테스트 검증을 뜻하지 않는다.** DB 통합 스위트는 격리 스택 기동 실패로 실행하지 못해(NOT_RUN) 대부분의 규칙은 정적 근거만 가진다([test-mapping.md](test-mapping.md)).

## 핵심 발견

### 접근 제어·차단

1. **클라이언트 직접 접근은 invalidation 표면으로 한정된다.** 직접 select는 `messages(id,group_id)`, `chat_policy_revisions`/`meeting_revisions`/`discovery_revisions` 본인 행, `profiles(user_id)`뿐이고, 그 외 자원은 전부 SECURITY DEFINER 디스패처(`app_command`/`app_query`/`friend_group`/`contact_privacy`/`socialing_partner_chat`) + 내부 함수 체인이다(SAFETY-072). 파트너 1:1 채팅과 활동 대화는 그룹 채팅과 별도 표면이다(SAFETY-078/079). D-11과 정합적이나 action 디스패처라 계약 단위 분리(C-28/C-34/C-39)가 필요하다.
2. **차단 전파는 10개 기능 전부 서버 강제가 확인됐다.** UI만인 항목은 없으나, 미디어 중 체험 사진 preview 내부 차단 검사는 UNKNOWN으로 남았다([block-propagation.md](block-propagation.md)). 축은 술어 3종 `pair_blocked ⊂ discovery_blocked ⊂ socialing_safe_pair`이며, **미기각 신고 1건만으로** 초대·팀 연결·후보·그룹 생성·Moment·푸시가 끊긴다(SAFETY-040). RESOLVED 신고도 영구 단절을 유지하는 점은 의도인지 UNKNOWN이다.
3. **채팅 전송 자체는 차단으로 막히지 않는다.** 읽기·답장·알림·Realtime 행 수신만 막히고, 레거시 그룹은 지인 차단(`contact_blocks`)을 보지 못한다. v15 그룹만 차단/신고 시 방 전체가 비가역 종료된다(SAFETY-051).
4. **Realtime은 invalidation 전용이다.** `messages` publication은 `(id,group_id)` INSERT/UPDATE만 발행하고 본문은 RPC 재조회로만 얻는다(SAFETY-012). `chat_policy_revisions`는 동의 게이트가 아니라 캐시 무효화 카운터다(SAFETY-013).
5. **그룹 수명 규칙은 문서와 다르다.** 연장 정족수는 기본 3 / socialing 구성에 따라 4 / v15는 연장 자체 불가(`max_extensions=0`)이며, 마감도 슬롯·합의 캡으로 48h보다 짧아질 수 있다(SAFETY-014/015, X-02/X-03 실측). 만료 후에는 과거 메시지도 조회할 수 없다(SAFETY-009/016).
6. **미디어는 Edge 프록시 중심이다.** 버킷 3개 전부 private, 직접 업로드 정책은 DROP됐고, Moment/memory 읽기는 signed URL 없는 Edge 프록시가 응답 직전 권한을 재확인한다(SAFETY-019/020/026). signed URL은 프로필 사진만(60/120/45초) 쓰며 만료 전 소지자 우회가 가능하다(SAFETY-038). Moment 전역 정책 플래그는 기본 off이고 켜는 RPC/UI가 없다(SAFETY-021).
7. **신고 채널별 규칙이 갈린다.** 핵심 신고는 서버 분류·증거·중복 방지가 없고 행이 누적되는 반면(UI 카테고리 접두만 존재), 체험 신고는 9종 분류·일 8건 상한·증거를 갖춘다(SAFETY-041/043). 사진 신고 효과도 Moment/공유/memory가 서로 다르다(SAFETY-046). 운영자 takedown·RESTRICTED 해제 경로가 없다(SAFETY-047/063).
8. **개인정보 공개 경로는 좁다.** 전화번호를 타인에게 반환하는 RPC가 없고, 지인 차단은 HMAC digest만 저장한다. 단 문서 C-39의 "해시 전송"과 달리 실제로는 평문 번호를 전송해 서버가 HMAC한다(SAFETY-050/055). `share_photo`는 기본 false이나 socialing 제안 생성 시 서버가 true로 강제 설정한다(SAFETY-037).

### 보존·삭제 위험 후보

1. **계정 탈퇴는 요청 기록에서 끝난다.** 확정 삭제·익명화·유예/취소·세션 폐기·Apple revoke가 전부 없고, 탈퇴 후에도 본인 텍스트 메시지와 닉네임이 타인에게 계속 보인다(SAFETY-058, F-07/OD-14). 가장 큰 위험이다.
2. **cleanup Edge 2종의 스케줄러가 레포에 없다.** Moment 파일 재수집·공유 사진 30일 삭제·기억 사진 행 삭제 실행이 보장되지 않는다(SAFETY-065).
3. **보존 규칙이 채널별로 정반대다.** Moment PUBLISHED 무기한 / 레거시 공유·앨범 30일 / memory READY 무기한 / 얼굴 30+30일(SAFETY-064, OD-13 충돌이 코드에 공존).
4. **FK cascade가 잠재해 있다.** 수동 auth 삭제 가정 시 메시지 본문·신고 사유·Moment 파일은 SET NULL로 잔존하고 프로필 사진은 고아가 되며, NO ACTION FK 6종이 삭제를 차단할 수 있다(SAFETY-066). 그룹 행 삭제 시에는 반대로 메시지 전멸+신고 증거 소실이 일어난다.
5. **익명화 메커니즘이 없고** `deleted_at` 컬럼은 전 DB에 1개뿐이다(SAFETY-067). 감사 로그·신고 본체는 만료 없이 영구 보존된다(SAFETY-069).

## 한계

- 정적 분석이 중심이다. 격리 Supabase 스택 기동이 반복 실패해 DB 통합 스위트를 실행하지 못했고, Jest는 `node_modules` 부재로 실행하지 못했다. 실행한 것은 `push-delivery.test.ts` PASS 10/10, `ci-checks.test.mjs` PASS 11/11, `test:preflight` PASS뿐이다.
- 운영 환경 상태(Moment 정책 플래그 값, cleanup 스케줄러 연결, Vault 시크릿, admins 행, cron 가동)는 코드로 확인할 수 없어 UNKNOWN으로 남겼다.
- Swift에는 이 축 구현이 없어(SAFETY-073) Expo 참조 구현 기준으로 규칙을 추출했다.
