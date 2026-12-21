# B3 인수인계 (B4 이후 Codex 최종 기술 설계)

- 기준선: `origin/main` `46483d81abe62f6b3c7888de13aa9e4f559545d8` (PR #69 병합, Q1~Q10 정본 반영 완료; B1 MERGED/COMPLETE, Gate 1 GO 조건부 이관 유지, OD-23 Strategy B 확정)
- 상태: **B3(2B-04) 분석 DRAFT**. B4 API 계약 완료 전이므로 최종 설계·COMPLETE 판정을 하지 않는다. PR #69 병합 후 최신 main 기준으로 작성·제출했다.
- 담당: 분석 초안 Muse, 최종 기술 설계 Codex(B4 이후).
- 근거: [01](../../01_PRODUCT_SPEC.md), [03](../../03_TARGET_ARCHITECTURE.md) §2·§4.1·§5, [05](../../05_MIGRATION_PLAN.md) 2B-04, [domain-model](../domain-model/domain-model.md), [invariants](../domain-model/invariants.md), [decision-register](../domain-model/decision-register.md) §6, B9 개인정보 정책(`../privacy/`, PARTIAL/REVIEW), Phase 2A A5/A8/A9 분석(역사적 기준선).
- 표기: **확정**=Owner/D 결정, **제안**=초안 방어 원칙, **미결정**=`PENDING_DECISION`. 최종 RLS·SQL/RPC·JWT 계약·worker 인증은 확정하지 않는다.

## 입력

- 위협 모델 T-01~T-18, 권한 매트릭스 초안, PSD-01~12, B9 개인정보 정책과 후보 URL 잔존 문제, B4 계약 골격(완료 후).
- 확정 전제: PASS 이전 Formation 허용·매칭 전 PASS·얼굴 필수, Q8 사진 분리, Q9 GPS 분리, Q10 접근 차단, D-11 Bearer+서버 인가.

## 최종 설계에서 확정할 것

- 객체별 RLS/RPC 권한표(anon/authenticated/user/eligible/제한/미성년/삭제 대기/operator/service_role/worker).
- JWT claim·만료·회전·계정 상태 연동, worker 인증·secret 범위.
- 서명 URL 발급 조건·만료·관계 종료 후 무효화, 캐시·realtime 철회.
- OD-22 운영 지표 RPC 권한(Owner 결정 입력), rate-limit 수치, 감사 범위.

## 병렬 B2/B4/B5 제약 (B3 최종 확정 전 전제)

- B2: 동시 매칭·일정 충돌·조건 승인·약속 확정 경합(T-11)의 직렬화 지점을 설계하되, 인가 검사는 등급·계정 상태·관계 인가 축을 분리한 본 초안 매트릭스를 전제로 한다. 제한·미성년·삭제 대기 계정은 상태 안내+일반 기능 거부+안전한 탈퇴 요청 경로가 확정됐고(R1 Q6-B, 2026-12-21), 세부 상태 전이·취소·유예·보존은 미결정(PSD-06 잔여/PSD-11)이므로 확정값으로 고정하지 않는다.
- B4: 관계별 접근·후보 사진 인가·서명 URL 만료/재검사·접근 철회 오류 계약을 계약 골격에 자리를 마련한다. 서명 URL 방식 자체는 미결정(PSD-04)이므로 B4는 방식 확정 없이 발급·철회 표면과 오류 체계만 고정한다. 초대 열거 방지(T-08)와 OTP·초대 rate-limit 수치(PSD-07)도 자리만 마련한다.
- B5: 크레딧 중복 지급·차감(T-12) 방어와 원장 보존·계정 삭제 경계를 설계하되, service_role·worker 권한 범위는 B3 최종 확정 전이므로 최소 권한 전제만 명시한다.

## 검증 기준

- 시나리오 5(후보 관계 종료 후 사진 URL), 6(Group 종료 후 채팅·Moment), 7(계정 삭제 후 잔존 접근과 타인 원장·증거 보존)을 케이스로 검증한다.
- IDOR·타 팀/그룹 접근, PASS·얼굴 우회, 초대 열거, 해시 역조회, OTP 남용, 체크인 위조, Push payload 노출 케이스를 포함한다.
- 위 검증과 B4 정합화가 끝나기 전 B3 COMPLETE나 Gate 2 GO를 선언하지 않는다.
