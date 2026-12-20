# B4(2B-03) 인수인계

- 기준선: `origin/main` `57ca09b` (PR #70 병합). 브랜치 `phase2b/api-contracts`, 산출물은 `docs/migration/phase2b/api-contracts/` 전용 경로에만 작성했다.
- 상태: **Muse 초안(DRAFT)**. 공식 B4 COMPLETE 선언이 아니며, Codex 핵심 기술 검증([codex-review.md](codex-review.md) REV-01~08)과 B2/B5 최종 산출물, B3 최종 설계(B4 이후), B9 기술 검토가 남아 있다. 병합은 Owner가 직접 수행한다.

## 다음 담당자별 인수 사항

- Codex(B4 최종): REV-01~08 기술 판단. 특히 트랜잭션 경계, 멱등 키 scope·저장 구조, 경합 직렬화, transport 확정. `segment_overapprox` 잔존 해소(R-24 동결 조건)는 세그먼트 위치 미확정 43행과 응답 UNKNOWN 잔여 157행의 처리 방침 확정을 포함한다.
- B2(2B-02): 전이표와 카탈로그 선행 상태 대조, 해체 파급·기한 경합·일정 충돌 판정(DEP-B2 항목).
- B5(2B-05): 원장 구조·예치 원자성·크레딧 독립 폐쇄 입증(DEP-G1-01, B5/B8/C4 의무 유지).
- B3 최종(2B-04): 객체별 RLS/RPC 권한표, JWT 세부, signed URL 방식(PSD-04), rate-limit 수치(PSD-07), 존재 비노출 범위.
- B9 기술 검토: 보존 기간·필수 범위(PSD-11), AI 사진(PSD-10), 삭제 worker·잔존 처리.
- B6/B7: B4 계약 골격 이후 확정(공식 의존성 2B-03). B10 Gate 2는 B1~B9 완료 후 판정하며 이 초안으로 GO를 선언하지 않는다.

## 정본 변경 요청 (직접 수정하지 않음)

- 01/03/04/05/06 및 domain-model: 이 PR에서 수정하지 않았다. B4 초안 병합 후 통합 작업에서 06 로드맵 B4 상태(READY→초안 제출/Codex 검증 중)와 담당 표기를 갱신할 것을 요청한다. PR #70에서 갱신된 06 내용은 중복 수정하지 않았다.
- 03 §4.1 오류 명칭: 신설 제안 12종과 확장 43종은 [error-catalog.md](error-catalog.md)에 PROPOSED로 기록했으니, Codex 검증 후 정본 반영 여부를 결정할 것을 요청한다.
- domain-model handoff B4 절의 R-24(`segment_overapprox` 잔존 0 동결 조건)는 본 초안에서 위치 확정 405/미확정 43으로 부분 진전했음을 통합 시 반영 요청한다.

## 잔여 리스크·미수행 검증

- 운영 DB 적용 상태·대시보드 설정은 전 행 UNKNOWN 유지(Gate 1 운영 UNKNOWN 5건 이관, C1 프로비저닝 전·8-4 종료 전 조회 선행).
- 응답 UNKNOWN 잔여 157행(동적 반환 82, action 리터럴 부재 70, RLS/Realtime 5)은 추측 확정하지 않았다.
- 실제 provider/staging/실기기 검증은 수행하지 않았다. 본 산출물은 문서 초안이며 실행 검증이 아니다.
- Mermaid 블록은 본 산출물에 포함하지 않았다(렌더 검증 대상 없음).
- 수치 미결정(rate-limit, 보존 기간, 체크인 정확도, 크레딧 수치)은 계약에 박지 않았다.
