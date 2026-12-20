# 개인정보 리스크 등록부

- 기준선: `origin/main` `46483d81abe62f6b3c7888de13aa9e4f559545d8` (PR #69 병합, Q1~Q10 정본 반영 완료; B1 MERGED/COMPLETE, Gate 1 GO 조건부 이관 유지, OD-23 Strategy B 확정)
- 상태: **B9(2B-09) 정책·분석 산출물, 판정 PARTIAL/REVIEW**. PR #69 병합 후 최신 main 기준으로 작성·제출했다. 미결정 정책과 Codex 핵심 기술 설계 검토가 닫히기 전 COMPLETE로 판정하지 않는다.
- 담당: 정책·분석 Muse, 핵심 기술 설계 검토 Codex. 공식 인수 기준과 기술 의존성은 완화하지 않는다.
- 근거: [01 제품 명세](../../01_PRODUCT_SPEC.md), [03 목표 아키텍처](../../03_TARGET_ARCHITECTURE.md), [05 Migration Plan](../../05_MIGRATION_PLAN.md) 2B-09, [domain-model](../domain-model/domain-model.md), [invariants](../domain-model/invariants.md) INV-10/11/23/24/28/29, [decision-register](../domain-model/decision-register.md) §6 Q8/Q9/Q10, Phase 2A A5(auth)·A8(chat-safety) 분석(역사적 기준선, 소급 수정 없음).
- 표기: **확정**=Owner Decision/D-결정, **제안**=B9 정책 설계 제안(Codex 기술 검토·Owner 결정 전 확정 아님), **미결정**=`PENDING_DECISION`.

| ID | 리스크 | 영향 | 확정 방어 | 제안·미결정 | 관련 INV·Task |
|---|---|---|---|---|---|
| PR-01 | 후보 관계 종료 후 서명 URL 재사용·유출 | 프로필 사진 무단 열람 | 인가 후보만 공개 Q8 | 단기 만료·재검사·무효화 방식 B3 확정 | INV-10, B3/B4 |
| PR-02 | 인증·얼굴 원본이 공개 사진 경로로 유출 | 민감 사진 노출 | 비공개·논리 분리 Q8 | 물리 분리·발급 경로 검사 B3/B8 | INV-10, B3/B8 |
| PR-03 | AI 사진 공개 정책 부재로 임의 공개 | 진실성·동의 문제 | F-17 유지, 정책 미확정 명시 | 공개 여부 Owner 결정 | OD-07/11, B9 |
| PR-04 | 정확 GPS가 매칭 점수·로그에 잔존 | 위치 추적 | 매칭 금지·비영구 보존 Q9 | 일시 처리·로그 검사 B3 | INV-28, B3/B9 |
| PR-05 | 연락처 해시 역추적·회원 탐색 전용 | 지인 관계 노출 | F-23 폐기·역조회 금지 | 해시 방식·rate-limit B3 | INV-11, B3/B8 |
| PR-06 | 초대 전화번호 열거·스팸 | 대상자 개인정보·남용 | 명시 수락 Q2, F-22 유지 | 열거 방지·제한 수치 B3/B4 | INV-26, B3 |
| PR-07 | Group 종료 후 채팅·Moment 접근 잔존 | 공유 콘텐츠 노출 | 접근 차단 Q10 | 캐시·realtime·URL 철회 B3 | INV-29, B3/B4 |
| PR-08 | 계정 삭제가 타인 원장·신고 증거 훼손 | 정합성·안전 증거 상실 | 삭제 기본+필수 보존 분리 Q10 | cascade 설계 Codex 검토 | INV-16/29, B5/B9 |
| PR-09 | 보존 기간 미확정 상태로 출시 | 과잉 보존 또는 조기 삭제 | 출시 전 검토 명시 Q10 | 법적 근거 기반 기간표 확정 | OD-13/14, B9/B10 |
| PR-10 | Push payload·로그·분석 이벤트 개인정보 노출 | 간접 식별·위치 노출 | 컨텍스트 ID 운반 INV-22 | payload 최소 필드·로그 검사 B3/B6 | INV-22/28, B3/B6 |
| PR-11 | 운영자·service_role 과잉 접근 | 전 데이터 노출 | 최소 권한 원칙 제안 | OD-22 결정, 객체별 권한 B3 최종 | INV-24, B3 |
| PR-12 | 차단·신고 전파 과잉·과소 | 안전 또는 관계 단절 오작동 | INV-24 임의 확대 금지 | 전파 의도 정책 확정 | INV-24, B2/B3 |
