# Phase 1.5 정적 감사와 PostgreSQL 재생 비교

비교 입력은 [Phase 1.5 감사 §4–5 및 부록 C–F](../../02_CODEBASE_AUDIT.md)와 `066463895cd2b72727bcda9427504b68e09b0c8c`의 `infrastructure/supabase/migrations/` 재생 결과다. 정적 감사는 최초 코드 스캔과 이후 문서 업데이트를 포함한다. 비교에 사용한 객체 ID, AST 문장 위치, 삭제된 인덱스는 [schema-audit.json](schema-audit.json)에 있다.

| 종별 | 감사 | 동일 범위 재생 | 차이 | 전체 카탈로그 또는 코드 |
| --- | ---: | ---: | ---: | ---: |
| 마이그레이션 | 169 | 169 | 0 | 169 |
| 제품 테이블 | 222 | 222 | 0 | 275 |
| Public RPC | 129 | 129 | 0 | 129 |
| Private Function | 565 | 565 | 0 | 621 (RPC 별도) |
| 제품 트리거 | 80 | 80 | 0 | 92 |
| Cron | 18 | 18 | 0 | 18 |
| Storage 버킷 | 3 | 3 | 0 | 3 |
| Edge Function | 9 | 9 | 0 | 9 |
| 뷰 | 3 | 3 | 0 | 3 |
| RLS·Storage 정책 | 9 | 9 | 0 | 9 |
| 명시적 제품 인덱스 | 129 | 125 | −4 | 572 (제약 인덱스 포함) |
| 마이그레이션 선언 확장 | 3 | 3 | 0 | 7 |

제품 테이블은 `public` 29개와 `app_private` 193개다. 전체에는 플랫폼 테이블 53개, 플랫폼 함수 56개, 플랫폼 트리거 12개가 더 있다. 공개 스키마 루틴 중 이력상 남아 있는 4개에는 `anon`, `authenticated`, `service_role` EXECUTE 권한이 없다. 다음 객체는 감사와 동일한 129개 집계에 포함된다.

- `rpc:public.claim_routes(uuid)`
- `rpc:public.group_recruitment_before_pilot(text, jsonb)`
- `rpc:public.record_face_before_pilot(uuid, text, text, text)`
- `rpc:public.record_identity_before_pilot(uuid, text, text, date)`

부록과 제품 테이블·Public RPC·트리거·Cron의 ID 집합은 완전히 일치한다. Storage와 Edge ID도 감사 목록과 일치한다. Private Function 감사는 합계만 게시됐으며 재생된 시그니처 565개는 비교 JSON에서 조회할 수 있다.

인덱스는 제품 스키마에서 398개로, 명시적 125개와 PK·UNIQUE·EXCLUDE 제약을 지원하는 273개다. 전체 마이그레이션에는 최상위 `CREATE INDEX` AST 문장이 131개 있다. 최종 제품 카탈로그에서 빠진 명시적 인덱스 여섯 개는 `discovery_exposure_rank`, `discovery_exposure_recipient`, `discovery_exposure_viewer_day`, `friend_group_waiting`, `meeting_intents_due`, `one_legacy_intent`다. 앞의 세 개와 `meeting_intents_due`는 소유 테이블 삭제에 따라 사라졌고, 다른 두 개는 직접 삭제됐다. 테이블과 함께 삭제된 PK 인덱스 두 개도 비교 JSON에 기록했다. 기존 감사는 명시적 인덱스 129개의 이름과 계산 과정을 게시하지 않았으므로 어떤 네 항목이 집계 차이에 해당하는지는 특정할 수 없다. [인덱스 변경 이력](migration-history.json)

카탈로그의 기타 집계는 스키마 13, 사용자 정의 타입 4 및 enum 12, 컬럼 1,925, 제약 1,228, 시퀀스 13, 저장 ACL 4,417, 기본 ACL 337, publication 1 및 멤버십 4다. 최종 명시적 프로시저와 물리화 뷰는 각 0개다. [전체 종류 및 간선 집계](summary.json)
