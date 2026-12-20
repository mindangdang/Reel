# 테스트와 재현

기준 SHA의 분리 작업 트리에서 실행했다. `npm run test:preflight -- --probe`와 `npm run test:db -- team-onboarding v15-rounds release-security socialing-team`이 통과했다. 러너가 임시 스택에 마이그레이션과 합성 데이터만 설치하고 종료 시 스택을 제거했다. `PASS`는 표에 적힌 단언 범위이며 규칙에 속한 모든 분기를 보증하지 않는다. `KEEP`은 이식 후보의 분류다.

| 확인 사항 | 실행 근거와 단언 | 상태 |
| --- | --- | --- |
| 초대·실패·재연결 | 초대 미활성, PASS 전 스냅샷 가드, 익명 preview, 본인 수락 방지, 거절·취소·만료, 동일 토큰 동시 수락 1건, 승자 재시도, disconnect 후 승인 상태 및 재연결, 환영 크레딧 1회. [team-onboarding](../../../../frontend/tests/integration/team-onboarding.mjs#L25) | PASS |
| 신청·두 조건과 후보 | 링크 없이 시작 금지, 두 조건 제출, 네 사람 활동 합의/낯선 활동 opt-in, 차단된 간선과 일정 불일치 미제시, 위치 소실 후 기존 신청 철회 가능과 복구. [v15-rounds](../../../../frontend/tests/integration/v15-rounds.mjs#L51) | PASS |
| 공통 구성원 제외 | 최종 본문 조건과 아래 임시 DB 재현. [134](../../../../infrastructure/supabase/migrations/202612150134_v15_round_matching.sql#L184-L195) | PASS |
| 제출·팀 합의·상호 선택 | 파트너만 투표 조회, 한쪽 미완료 중 0건, 후보 선택 교집합과 상대 만장일치가 있는 후보만 배정. [v15-rounds](../../../../frontend/tests/integration/v15-rounds.mjs#L133-L155) | PASS |
| 4팀 배정 목적함수 | A–B–C–D의 간선 p,q,r에서 q 점수가 더 높아도 p+r. 별도 입력으로 같은 개수일 때 합산 품질 비교. [v15-rounds](../../../../frontend/tests/integration/v15-rounds.mjs#L348-L356) | PASS |
| 중복 방 및 조회 범위 | 병렬 최종 제출 후 ACTIVE 방 1건, 네 인증 사용자의 동일 배정과 제3자 미노출, 같은 라운드 다시 닫기 0건. 4인 저장 roster는 최종 활성화 SQL에서 확인했다. [v15-rounds](../../../../frontend/tests/integration/v15-rounds.mjs#L138-L157) | PASS |
| 마감·미응답 및 미배정 | 미응답 기한에 round 종료 및 신청 만료, 정상 제출 후 리뷰 필요/미배정 분기. [v15-rounds](../../../../frontend/tests/integration/v15-rounds.mjs#L168-L193) | PASS |
| 재고려·재시작·크레딧 | 차단·신고·상대 취소로 무료 해제, 동시 재탐색 확인 후 차감 2행, 재시작 뒤 가용시각 유지. [v15-rounds](../../../../frontend/tests/integration/v15-rounds.mjs#L202-L271) | PASS |
| 보안 및 V14 경로 | RPC/테이블·역할 권한, Realtime 공개 범위, 스토리지 및 운영 역할 가드. `socialing-team`는 구 링크·동의·방 경로를 별도로 확인. [release-security](../../../../frontend/tests/integration/release-security.mjs) · [SQL](../../../../frontend/tests/integration/release-security.sql) · [socialing-team](../../../../frontend/tests/integration/friend-groups.mjs#L113) | PASS |

## 공유 구성원 최소 재현

별도 재현에서는 `v15-rounds`를 다시 실행하면서 임시 Node 모듈 로드 훅으로 다음 SQL을 주입했다. 기존 파일은 그대로 사용했다. 훅은 기존의 `v15_open_round(app_private.clock())` 결과를 `'3'`으로 검사하는 첫 단언 직전에, 앞에서 만든 `first`(1·2), `second`(3·4)를 사용한다. 두 번째 팀의 구성원 열 한 개만 바꿔 다른 조건이 그대로인 대조군을 만든다. 아래의 기호는 테스트의 기존 `quote()`, `uid()` 도우미로 바인딩한다.

~~~sql
begin;
do $$begin
  assert (app_private.v15_pair_fit(FIRST, SECOND, app_private.clock())).activity = 'boardgame';
  update app_private.socialing_units
    set partner = UID_2
    where id = SECOND;
  assert (app_private.v15_pair_fit(FIRST, SECOND, app_private.clock())).activity is null;
end$$;
rollback;
~~~

공유 구성원 단언, 기존 라운드 스위트, 스택 정리가 모두 통과했다. 이 재현은 기존 API로 중복 신청을 만들지 않고 함수 내부의 쌍별 필터를 분리해 확인한다.

## 후속 테스트 요구사항

- R1/R2는 같은 사용자로 동시 `start_team`을 보내는 사례, 두 별개 배정 간 사용자 중복·재최적화, 서로 다른 토큰의 교차 사용을 정책 확정 뒤 분리해 검증한다.
- R3/R4는 마감 직전 잠금 대기, 같은 시각의 만료 배치·사용자 투표, disconnect/차단/신고와 활성 그룹 생성 경쟁을 양쪽 커밋 순서로 검증한다.
- R5는 여러 팀이 공유 계정의 원장 잔액·한도를 동시에 차감하는 사례를 검증한다. 기존 동시 재탐색 단언은 단일 팀의 재전송이다.
- 기존 소셜링 링크를 V15 켜기 전에 발급하고 켠 뒤 수락할 때 연결·완료 표시·환영 크레딧이 함께 기록되는 교차 버전 통합 테스트를 별도로 둔다.
- 조건 변경의 구 V14 단언은 이번에 선택하지 않은 `socialing` 모드에 있다. V15의 열린 라운드·재고려 중 수정 거절과 플래그 전환 중 투표·정산에는 별도 단언이 필요하다. [구 조건 수정](../../../../frontend/tests/integration/friend-groups.mjs#L352-L355)
- 점수와 fairness가 모두 같은 후보 간 UUID 동점, 연결 성분 상한과 차수 제한의 경계, 열린 라운드 마지막 응답 전 재제출·철회 경계는 별도 단언이 필요하다.
- 다중 초대 미선택자, 영속 팀 프로필·해체, 사용자별 4팀 상한과 팀 단위 캐시/알림, PASS 전 진입 정책은 미결정 계약에서 인수 조건을 정한다. 운영 공급자 PASS와 cron·푸시 전달은 로컬 모의 스택 실행 범위 밖이다.
