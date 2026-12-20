# 권한 매트릭스 초안

- 기준선: `origin/main` `46483d81abe62f6b3c7888de13aa9e4f559545d8` (PR #69 병합, Q1~Q10 정본 반영 완료; B1 MERGED/COMPLETE, Gate 1 GO 조건부 이관 유지, OD-23 Strategy B 확정)
- 상태: **B3(2B-04) 분석 DRAFT**. B4 API 계약 완료 전이므로 최종 설계·COMPLETE 판정을 하지 않는다. PR #69 병합 후 최신 main 기준으로 작성·제출했다.
- 담당: 분석 초안 Muse, 최종 기술 설계 Codex(B4 이후).
- 근거: [01](../../01_PRODUCT_SPEC.md), [03](../../03_TARGET_ARCHITECTURE.md) §2·§4.1·§5, [05](../../05_MIGRATION_PLAN.md) 2B-04, [domain-model](../domain-model/domain-model.md), [invariants](../domain-model/invariants.md), [decision-register](../domain-model/decision-register.md) §6, B9 개인정보 정책(`../privacy/`, PARTIAL/REVIEW), Phase 2A A5/A8/A9 분석(역사적 기준선).
- 표기: **확정**=Owner/D 결정, **제안**=초안 방어 원칙, **미결정**=`PENDING_DECISION`. 최종 RLS·SQL/RPC·JWT 계약·worker 인증은 확정하지 않는다.

인증 등급, 계정 상태, 관계 기반 인가, 객체별 접근 권한을 독립 축으로 모델링한다. 아래는 초안이며 최종 RLS/RPC 권한이 아니다.

## 축 정의

| 축 | 값 |
|---|---|
| 인증 등급 | anon, authenticated(가입 확정 전), user(가입 확정), operator(aal2), service_role, internal worker |
| 계정 상태 | 정상, matching eligible(PASS·얼굴 완료+제한 없음), 제한 계정, 미성년 판정 계정, 삭제 대기 계정 |
| 관계 인가 | 본인, 초대 발신/수신, 동일 Team, 인가 후보, 동일 Group, Group 탈퇴자, 종료 Group 기존 구성원, Friendship, 차단·신고 |
| 객체 권한 | 객체별 읽기/생성/수정/삭제와 발급(서명 URL) 권한 분리 |

## 등급·상태별 허용 범위 초안

| 주체 | 가입·프로필 | 초대·수락·팀 생성 | 조건 작성·승인 | 매칭 시작·후보·투표 | Group 채팅·Moment | 약속·예치·체크인 | 운영·지표 |
|---|---|---|---|---|---|---|---|
| anon | 초대 미리보기·체험만 | ○ | ○ | ○ | ○ | ○ | ○ |
| authenticated | 가입 확정 전 단계 | ○ 제안 | ○ | ○ | ○ | ○ | ○ |
| user(PASS·얼굴 미완료) | ● | ● 확정 OD-03 | ● 확정 | ○ 확정 | ◐ 기존 그룹 범위 ? | ◐ 기존 약속 범위 ? | ○ |
| user+eligible | ● | ● | ● | ● 관계 인가 전제 | ● 소속 그룹 | ● | ○ |
| 제한 계정 | ◐ 상태 조회·이의 | ? | ? | ○ 제안 | ? | ? | ○ |
| 미성년 판정 계정 | ◐ 상태 안내 | ? OD-03 잔여 | ? | ○ | ? | ? | ○ |
| 삭제 대기 계정 | ◐ 삭제 취소·상태 ? | ○ 제안 | ○ 제안 | ○ | ○ 제안 | ◐ 정산·이의 ? | ○ |
| operator(aal2) | ◐ 심사 범위 | ○ | ○ | ◐ 라운드 운영 범위 | ◐ 신고 검토 ? | ◐ 이의 심사 | ? OD-22 미결정 |
| service_role | ◐ 내부 연산 최소 범위 | ◐ 내부 전이 | ◐ 내부 전이 | ◐ 배정·그룹 개설 | ◐ 정리·전달 | ◐ 판정·원장 | ◐ 내부 집계 ? |
| internal worker | ◐ 목적별 | ◐ 만료·통지 | ○ 원칙 | ◐ 마감·배정 보조 | ◐ 전달·정리 | ◐ 만료·판정 보조 | ◐ heartbeat |

관계 인가 셀은 B9 [disclosure-matrix](../privacy/disclosure-matrix.md)를 따르며, 등급 허용과 관계 허용을 모두 충족해야 접근할 수 있다(제안). OD-22 운영 지표 RPC는 최소 권한 원칙으로 operator 전용·집계 전용·원본 접근 금지를 정책안으로 제시하되 확정하지 않는다.
