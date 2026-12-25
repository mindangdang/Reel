# P0-D 03. 보안·프라이버시·Foundation 재사용 감사

## 공격 16종 판정 요지

서버·DB 계약 기준으로 차단됨: 타인 ID 무단 접근(존재 비공개),
질문·답변 제3자 조회, 쿼터 동시 우회, 답변 1회 우회, 호감
제3자 추론, 철회·거절 주체 누출, webhook replay 기본 방어.
결함(수정 완료): 차단·신고 진입 인가가 신규 관계를 수용하지
못함(P0, FK-backed 관계 집합 설계), cursor 무서명 stale 열람,
답변 미디어 계약 부재, receipt replay 재인가 부재, `now()` 경계
우회. 결함(Owner 필요): 사진 동의 철회 효력 범위, AI 표시
자기신고·동일인 검사, 제한 중 결제 이행 허용 여부.
Edge byte-relay는 재인가 강도가 높으나 비용은 미측정 추정이다
(탐색 20카드×2장 시 Edge 40회·RPC 80~160회·no-store·최대
5MB 중계 추정, 측정 아님). rate limit·캐시 상한은 P2 확정이다.

## Foundation 재사용 코드 대조

핵심 주장 재확인: migration 16개 9,441행, 테이블 35개 전부
reel_private·RLS enable 35·CREATE POLICY 0·FORCE 0, 공개 RPC
47종, anon grant 1종·service_role grant 1종, 크레딧·매칭 코드
부재(주석만), 레거시 migration 169개 — p0-b/09 §1과 전수 일치.
등급 과대평가 2건(account_guard, verification originals)을
MODIFY로 정정했고, operator(aal2)·audit_log는 실체가 없어 NEW로
분리했다. capability의 19세 검사 부재와 사진 동의 결합 의미는
discovery 자격 투영 분리로 P2 entry condition에 남겼다.

## 일상 공유형 답변

레거시 Moment의 설계 이식 판단은 타당하다. 단 actor 파라미터
신뢰, 미션 크레딧·반응·상호공개, room 단위 가시성은 이식 금지로
이 PR에서 명시했다. 독립 일상 공유 기능 복원은 없다.
