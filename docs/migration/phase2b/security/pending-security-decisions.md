# 미결정 보안 결정

- 기준선: `origin/main` `46483d81abe62f6b3c7888de13aa9e4f559545d8` (PR #69 병합, Q1~Q10 정본 반영 완료; B1 MERGED/COMPLETE, Gate 1 GO 조건부 이관 유지, OD-23 Strategy B 확정)
- 상태: **B3(2B-04) 분석 DRAFT**. B4 API 계약 완료 전이므로 최종 설계·COMPLETE 판정을 하지 않는다. PR #69 병합 후 최신 main 기준으로 작성·제출했다.
- 담당: 분석 초안 Muse, 최종 기술 설계 Codex(B4 이후).
- 근거: [01](../../01_PRODUCT_SPEC.md), [03](../../03_TARGET_ARCHITECTURE.md) §2·§4.1·§5, [05](../../05_MIGRATION_PLAN.md) 2B-04, [domain-model](../domain-model/domain-model.md), [invariants](../domain-model/invariants.md), [decision-register](../domain-model/decision-register.md) §6, B9 개인정보 정책(`../privacy/`, PARTIAL/REVIEW), Phase 2A A5/A8/A9 분석(역사적 기준선).
- 표기: **확정**=Owner/D 결정, **제안**=초안 방어 원칙, **미결정**=`PENDING_DECISION`. 최종 RLS·SQL/RPC·JWT 계약·worker 인증은 확정하지 않는다.

| ID | 항목 | 현재 상태 | 결정 시점·담당 |
|---|---|---|---|
| PSD-01 | 최종 RLS 정책·객체별 grant | DRAFT, B4 이후 확정 | B3 최종(Codex) |
| PSD-02 | 최종 JWT 계약(claim·만료·회전·계정 상태 연동) | D-11 방향 확정, 세부 미결정 | B3 최종 |
| PSD-03 | worker 인증·secret 범위·회전 | 기존 경계만 존재 | B3 최종/B6 |
| PSD-04 | 서명 URL 만료·관계 종료 후 무효화 방식 | 문제 식별, 방식 미결정 | B3 최종/B4 |
| PSD-05 | OD-22 운영 지표 RPC 권한 | OPEN, 최소 권한 정책안만 제시 | 2B 권한 모델·2C 전 |
| PSD-06 | 제한·미성년·삭제 대기 계정의 행위 범위 | 부분 해소(R1 Q6-B, 2026-12-21: 상태 안내+일반 기능 거부+안전한 탈퇴 요청 경로, 요청과 물리적 삭제 구분). 세부 상태 전이·취소·유예는 OD-03 잔여 | B3/B2 |
| PSD-07 | OTP·초대 rate-limit 수치와 열거 방지 응답 | 원칙만 존재 | B3/B4 |
| PSD-08 | 체크인 정확도 기준·스푸핑 방어 수준 | Q9 원칙 확정, 수치 미결정 | B2/B3, Phase 6 전 |
| PSD-09 | 차단·신고 전파 의도(INV-24) | 임의 확대 금지, 의도 UNKNOWN | Owner 결정 후 B2/B3 |
| PSD-10 | AI 사진 공개·접근 정책 | Q8에서 미확정 | OD-07/11, B9 |
| PSD-11 | 보존 기간·필수 보존 범위와 삭제 잔존 처리 | Q10 원칙 확정, 수치 미결정 | 출시 전 검토, B9/Codex |
| PSD-12 | PASS 이전 권한 정책 재논의 여부 | 현행 설계 기준, 재논의 가능 | Owner 재검토 시 B3 |
