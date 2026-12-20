# 테스트 매핑

## 격리 실행

- **PASS** `npm run test:preflight -- --probe` — 전용 Native 스택 생성·신원 확인·마이그레이션 설치·종료.
- **PASS 6/6** `npm run test:db -- v15-commitments team-onboarding v15-rounds v16-moments friend-groups group-commitment`. 최초 실행에서 `v16-moments`만 격리 worktree 의존성 미설치(`@supabase/supabase-js`)로 시작 실패. 동일 manifest/lockfile의 기존 설치를 worktree에서 연결한 뒤 `npm run test:db -- v16-moments`만 재실행하여 PASS했다.
- **PASS 6/6** T-007 임시 SQL probe. 동일 격리 러너로 실행. `SET LOCAL ROLE anon/authenticated`와 fixture UUID의 `request.jwt.claim.sub`를 사용해 승인/거부를 검증했다. 두 소유자에게 별개 테스트 행을 만들고 다른 소유자 인자가 포함된 `public.friend_points('wallet', jsonb)`의 반환을 비교했다. 거부 사례는 프로필 없는 세션, PASS 타임스탬프 제거 fixture, `RESTRICTED`, anon EXECUTE, 인증 사용자의 원장 직접 SELECT였다. 프로브 초기 fixture의 상태명 오류를 `RESTRICTED`로 수정한 뒤 재실행했다. 소스·테스트 변경 없이 스택을 정리했다. [가드 매트릭스](wallet-guards.md)
- **PASS** 격리 Expo + Chromium에서 비인증 `/friend-points` 직접 열기. 화면 제목과 URL 유지, 잔액 미표시, 지갑 RPC 0회를 임시 probe로 확인했다. 인증 계정 브라우저 실행은 NOT_RUN이다.

| 최소 사례 | 기준선 기존 시나리오 | 결과와 범위 |
| --- | --- | --- |
| 정상 지급·중복 지급 | `team-onboarding.mjs:75–102`, `v15-commitments.sql:49–67,174–185,216–258`, `v16-moments.mjs` 사진 미션, `friend-groups.mjs:819–921` | PASS. 두 멤버 환영, 상호 대화와 단회 추억, 참석, 사진 미션, 레거시 보상 |
| 잔액 부족 | 136 writer 및 137 deposit과 최종 162 rematch의 잔액 검사 | STATIC / NO_TEST. 확인한 기존 스위트에서 부족분에 대한 명시적인 V15 거절 및 무변경 assertion 미확인 |
| 동시 차감 | `v15-rounds.mjs:226–257`, `friend-groups.mjs:284–297,927–941` | PASS. 같은 재탐색/모의 차감 key 경쟁, 각 참가자 예치 경쟁. 한 사람의 서로 다른 V15 차감 key 경쟁은 NO_TEST |
| 예치 성공·실패 | `v15-commitments.sql:98–173` | PASS. 사전동의 전 거절, 재시도와 확정, 버전 갱신, 전체 예치 |
| 반환·몰수 | `v15-commitments.sql:174–215` | PASS. GPS 반환, 증거 부족 노쇼 거부, 정당 노쇼 및 정정 반환 |
| 중복 정산 | 같은 SQL의 한 번의 원가 차감·반환 후 잔액, `friend-groups.mjs:669,817–818`의 레거시 재시도 | PASS로 확인한 해당 assertions 외 V15 교차 세션의 반환·몰수 동시 재실행은 NO_TEST |
| 취소·만료 | `v15-commitments.sql:116–157`, `friend-groups.mjs:769–814` | PASS. 개정, 만장일치 취소, V15 미확정 만료 반환, 레거시 cron 경합. V15 체크인·만료·취소의 교차 경합은 NO_TEST |
| 체크인·노쇼 및 이의 | `v15-commitments.sql:174–215`, `friend-group-commitment.sql` | PASS. GPS, 참석 정족수, 근거 요건과 신청·판정/반환. 실제 위치 공급자 및 구 운영 큐의 장기 보류는 별도 |
| 관리자 조정 | `friend-groups.mjs:856–865` | PASS. 한 번의 신고 기반 reversal. 음수 잔액 자체 방지·임의 충전·제품 크레딧 TTL은 해당 없음 |
| 지갑 접근 제한 | 위 T-007 probe 및 `v15-commitments.sql:203–224` | SQL PASS. 비인증 Web 브라우저 PASS, 인증 Web UI STATIC 및 브라우저 NOT_RUN. Swift NOT_IMPLEMENTED |
| 결제 분리 | `friend-groups.mjs:669–670`가 실행하는 `pilot-payments.sql` | 현행 통합 PASS. 결제 객체 미설치 및 실제 PortOne·PASS 운영 연동 NOT_RUN |

`rules.json`의 `test_status`는 연결한 시나리오의 실행 결과다. 한 규칙에 포함된 모든 시간 경계·failcase·동시성을 커버한다는 뜻은 아니다. `evidence`는 규칙 서술 전체의 근거 등급이며 SQL probe와 UI 정적 확인이 혼재하는 CREDIT-018은 STATIC으로 유지했다. [기준선 테스트 경로와 규칙](rules.json)
