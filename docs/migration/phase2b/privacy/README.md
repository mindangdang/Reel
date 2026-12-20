# Phase 2B B9(2B-09) — 개인정보·보존·삭제 횡단 정책 설계

- 기준선: `origin/main` `46483d81abe62f6b3c7888de13aa9e4f559545d8` (PR #69 병합, Q1~Q10 정본 반영 완료; B1 MERGED/COMPLETE, Gate 1 GO 조건부 이관 유지, OD-23 Strategy B 확정)
- 상태: **B9(2B-09) 정책·분석 산출물, 판정 PARTIAL/REVIEW**. PR #69 병합 후 최신 main 기준으로 작성·제출했다. 미결정 정책과 Codex 핵심 기술 설계 검토가 닫히기 전 COMPLETE로 판정하지 않는다.
- 담당: 정책·분석 Muse, 핵심 기술 설계 검토 Codex. 공식 인수 기준과 기술 의존성은 완화하지 않는다.
- 근거: [01 제품 명세](../../01_PRODUCT_SPEC.md), [03 목표 아키텍처](../../03_TARGET_ARCHITECTURE.md), [05 Migration Plan](../../05_MIGRATION_PLAN.md) 2B-09, [domain-model](../domain-model/domain-model.md), [invariants](../domain-model/invariants.md) INV-10/11/23/24/28/29, [decision-register](../domain-model/decision-register.md) §6 Q8/Q9/Q10, Phase 2A A5(auth)·A8(chat-safety) 분석(역사적 기준선, 소급 수정 없음).
- 표기: **확정**=Owner Decision/D-결정, **제안**=B9 정책 설계 제안(Codex 기술 검토·Owner 결정 전 확정 아님), **미결정**=`PENDING_DECISION`.

## 판정

**PARTIAL / REVIEW** — 전 개인정보 항목의 수집·공개·접근 철회·보존·삭제 정책 골격은 제시했으나, 구체적 보존 기간·필수 보존 범위(출시 전 검토, Q10), AI 사진 공개 정책(Q8 잔여), GPS 일시 보존·정확도·이의 증빙(Q9 잔여), 사진 외 항목 공개 범위가 미결정이고, FK cascade·삭제 worker 등 핵심 기술 설계는 Codex 검토로 이관했으므로 공식 인수 기준(05 2B-09: 전 개인정보 항목에 규칙 존재)을 완전히 충족했다고 판정하지 않는다. 법정 보존 기간은 확인된 법적 근거 없이 확정하지 않았다.

## 확정 원칙 요약

- 실제 프로필 사진만 서버 인가 후보에게 공개, 본인인증·얼굴 확인 원본 비공개, 저장소·접근 논리 분리(Q8, INV-10). F-17 AI 사진 유지, 공개 정책 미확정.
- 매칭은 지역 단위만, 정확 GPS 매칭 입력·점수화 금지, 체크인 검증 가능, 원본 GPS 영구 보존 금지, 검증 결과와 원본 분리(Q9, INV-28).
- Group 종료 후 채팅·Moment 접근 차단, 보존 기간 후 삭제, 계정 탈퇴 시 식별정보 삭제 기본, 법적·회계적·안전상 필수 보존 별도, 접근 차단≠물리 삭제, Group 종료≠Team/Friendship 자동 삭제(Q10, INV-29).
- F-23 연락처 회원 검색 폐기 유지, F-22 전화번호 직접 입력 초대와 F-24 지인 차단 보호, 연락처 해시 회원 탐색·역조회 금지(INV-11).

## 산출물

| 파일 | 내용 |
|---|---|
| [privacy-inventory.md](privacy-inventory.md) | 데이터 유형별 인벤토리(목적·주체·필수·소유·저장 후보·접근·공개·철회·보존·삭제·탈퇴·예외·OD/INV·후속 Task) |
| [disclosure-matrix.md](disclosure-matrix.md) | 관계 기반 공개·접근 매트릭스, 후보 사진 인가 부여·철회 |
| [retention-policy.md](retention-policy.md) | 생명주기 단계와 이벤트별 전이, 보존 정책 |
| [account-deletion-policy.md](account-deletion-policy.md) | 계정 삭제 분류와 공유 데이터 경계 |
| [privacy-risk-register.md](privacy-risk-register.md) | 개인정보 리스크 등록부 |
| [traceability.json](traceability.json) | 데이터 유형별 삭제 분류·OD/INV·후속 Task 연결 (Feature/Contract/Rule 연결은 domain-model traceability가 정본이며 승격하지 않음) |
| [handoff.md](handoff.md) | Codex 기술 검토·B3/B8·슬라이스 인수인계 |
