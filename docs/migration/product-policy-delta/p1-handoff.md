# P1 Handoff — Foundation Closure

> P0-D 산출물 (2026-12-25). 기준선 main `6423d41`.
> P0 Design Freeze CONDITIONAL_GO(동결 제외 목록은
> [p0-d/06-freeze-verdict.md](p0-d/06-freeze-verdict.md)),
> P1 Entry GO. Gate 2 판정 아님, R2 `LOCAL_COMPLETE` 미선언.

## PR #110 상태와 R2-F 증거

- PR #110 open Draft, head `729b649`, base `160c181`, 변경 금지.
- `docs/migration/r2f-client-verification.md`는 PR #110 브랜치에만
  있고 main에 없다. 서버 실스택·upgrade 증거는 PR #108/#109로
  main에 있으나, Simulator 여정·시각 검수·relaunch 복구·Release
  검증은 NOT_RUN이다.
- 통합은 별도 브랜치/PR로 수행하고, 코드 변경이 닿은 여정은
  증거 무효로 재실행한다.

## 유지·재검증 계약

- 유지: 초대·수락·선택 대기·복수 팀 상한·차단/신고·해체·
  journal 복구·사진 인가 패턴.
- 재검증: safety fence 분리(fence_version 신설), 차단·신고 진입
  관계 집합 확장, capability discovery 자격 분리.
- 신규 정책으로 대체된 검증 범위 후보: 조건 초안·승인·매칭 시작
  여정, matchingEligible 구 의미. 제외 확정은 Owner 승인 필요
  (기존 완료 기준과 변경안을 병기해 요청, 임의 축소 금지).

## Blocker

SAFE-R2D-08(실 SMS·Gate 2 주장 차단, P1에서 수정 구현 단계
배정), INV-R2A-01/02, RTD-02 TTL, 공급자 전부 UNKNOWN,
Clean Baseline 프로비저닝·종료 별도 승인.

## P1 슬라이스와 첫 작업

첫 작업 Goal: PR #110 증거 재확정과 R2 판정 근거 완성.
Scope: (1) PR #110 diff 인벤토리와 main 충돌 목록, (2) 여정
단위 처분표(RETAIN/MODIFY/SUPERSEDE 검증 제외+근거), (3)
Simulator 여정·시각 검수·relaunch·Release isolation 실행,
(4) SAFE-R2D-08 수정 단계 배정안, (5) btree_gist 스파이크
(로컬·Supabase 설정·Clean Baseline 가정 분리 기록), (6) P2
착수 게이트 문안 Owner 결정 요청.
DoD: 증거표와 처분표 완성, NOT_RUN 항목의 실행 또는 보류 사유
명시, "보류 사유 명시"만으로 P2 착수 가능 표기 금지. P2 진입은
R2 `LOCAL_COMPLETE` 선언 또는 Owner가 항목별로 승인한 보류+착수
허용 기록이 있을 때만 가능하다.

## P2 진입 조건과 Owner 승인 사항

P2 전 결정: OD-B3 잔여(허위 표시 제재·동일인 검사), OD-B4 표현
방식·미설정 의미, OD-B16 취향 항목, OD-B22 수치, Plan 공개
승인 지위, 사진 철회 효력 범위. 비용 발생 항목(개발자 계정 등)은
별도 승인이다.
