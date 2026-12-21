# 계정 삭제·데이터 보존 정책

- 기준선: `origin/main` `46483d81abe62f6b3c7888de13aa9e4f559545d8` (PR #69 병합, Q1~Q10 정본 반영 완료; B1 MERGED/COMPLETE, Gate 1 GO 조건부 이관 유지, OD-23 Strategy B 확정)
- 상태: **B9(2B-09) 정책·분석 산출물, 판정 PARTIAL/REVIEW**. PR #69 병합 후 최신 main 기준으로 작성·제출했다. 미결정 정책과 Codex 핵심 기술 설계 검토가 닫히기 전 COMPLETE로 판정하지 않는다.
- 담당: 정책·분석 Muse, 핵심 기술 설계 검토 Codex. 공식 인수 기준과 기술 의존성은 완화하지 않는다.
- 근거: [01 제품 명세](../../01_PRODUCT_SPEC.md), [03 목표 아키텍처](../../03_TARGET_ARCHITECTURE.md), [05 Migration Plan](../../05_MIGRATION_PLAN.md) 2B-09, [domain-model](../domain-model/domain-model.md), [invariants](../domain-model/invariants.md) INV-10/11/23/24/28/29, [decision-register](../domain-model/decision-register.md) §6 Q8/Q9/Q10, Phase 2A A5(auth)·A8(chat-safety) 분석(역사적 기준선, 소급 수정 없음).
- 표기: **확정**=Owner Decision/D-결정, **제안**=B9 정책 설계 제안(Codex 기술 검토·Owner 결정 전 확정 아님), **미결정**=`PENDING_DECISION`.

## 분류

| 분류 | 대상 예시 | 원칙 |
|---|---|---|
| DELETE | 전화번호·인증 식별자, 얼굴 원본, 프로필·사진, 활동지역, 연락처 해시, Push 토큰 | 탈퇴 시 개인 식별 정보 삭제 기본(확정 Q10) |
| ANONYMIZE | 채팅·Moment 작성자 표시, Team/Matching 공유 기록, 약속 기록 | 공유 데이터의 타인 권리·정합성을 지키며 식별 분리(제안) |
| RESTRICT_ACCESS | 신고·모더레이션, 이의 기록, 삭제 대기 데이터 | 일반 관계 접근 차단, 목적별 최소 권한(제안) |
| RETAIN_REQUIRED | 크레딧 원장, 동의 증거, 법적·회계적·안전상 필수 기록 | 별도 정책, 기간·범위 출시 전 검토(확정 경계, 수치 미결정) |
| PENDING_DECISION | AI 원본, GPS 결과, Friendship, 운영 로그의 세부 기간·범위 | Owner·법적 검토 전 확정 금지 |

## 공유 데이터 경계

- 개인 데이터와 공유 데이터를 구분한다. 계정 삭제가 다른 사용자의 크레딧 원장 정합성, 신고 증거, 약속 처리, 감사 기록을 훼손해서는 안 된다(확정 경계).
- Team 해체·Group 종료·Friendship 유지와 계정 삭제는 서로 다른 전이다. Group 종료가 Team/Friendship 자동 삭제를 의미하지 않는다(확정 Q10).
- 제한·미성년·삭제대기 계정에는 필요한 상태 안내와 일반 서비스 기능 거부, 안전한 계정 탈퇴 요청 경로를 제공하며 탈퇴 요청과 물리적 데이터 삭제를 구분한다(확정, R1 Q6-B 2026-12-21). 삭제 유예·취소 가능 여부, 물리적 삭제 시점, 삭제 완료 통지는 정책 결정으로 Owner 결정을 받고, 구체적 보존 기간·필수 보존 범위와 백업·캐시·검색 인덱스·서명 URL 잔존 처리 기간은 미결정이며 Codex 기술 검토에서 확정한다.
- 실제 FK cascade, SQL 삭제 함수, 트랜잭션, 삭제 worker 구현 설계는 본 문서 범위가 아니며 Codex로 이관한다.
- 검증 시나리오 7: 계정 삭제 후 타인 원장 합계·신고 증거·약속 상태가 유지되고 본인 식별정보가 조회되지 않아야 한다. 제한·미성년·삭제대기 계정에서는 상태 안내·일반 기능 거부·탈퇴 요청 접수가 동작하고, 요청 접수가 물리적 삭제 완료로 표시되지 않아야 한다(R1 Q6-B).
