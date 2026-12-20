# Reel Phase 2A · DB 객체 및 의존성 그래프

Task 2A-01. 기준선은 당시 `main`의 `066463895cd2b72727bcda9427504b68e09b0c8c`다. Phase 1.5의 [PR #50](https://github.com/mindangdang/Reel/pull/50)은 `96614cc582c23dd8819d11a98f8444959a682ba3`로 병합됐고 기준선의 조상이다. 분석 입력은 Git의 기준선 객체에서 읽는다. [기준선 메타데이터](baseline.json) · [Phase 1.5 문서](../../)

격리된 Supabase Native에서 PostgreSQL 17.12로 마이그레이션 169개를 모두 적용했다. 제품 범위에는 테이블 222개, Public RPC 129개, Private Function 565개, 트리거 80개, Cron 18개, 버킷 3개, Edge Function 9개가 남아 있다. 플랫폼을 포함한 전체 집계와 정적 감사 비교는 아래 파일에서 확인할 수 있다.

| 파일 | 후속 작업에서의 용도 |
| --- | --- |
| [objects.json](objects.json) · [edges.json](edges.json) | 실제 객체 ID와 의존성 및 파일·줄 근거 |
| [unresolved.json](unresolved.json) | 실행 환경·운영 등록·소비자 범위 등 확인이 필요한 항목 |
| [domain-index.json](domain-index.json) | 도메인별 객체와 진입점, 팀 형성·매칭 및 복수 팀 관련 제약 |
| [migration-history.json](migration-history.json) | 마이그레이션 순서, AST 문장 범위, 객체 상태의 생성·변경·삭제 이력 |
| [schema-audit.json](schema-audit.json) · [schema-diff.md](schema-diff.md) | 감사 수치 비교, 객체별 목록과 집계 범위 |
| [summary.json](summary.json) · [cycles.json](cycles.json) | 유형·신뢰도별 개수와 순환 구성원 |
| [tools/reach.py](tools/reach.py) | Root별 직접·전이 의존성, 최단 경로와 근거, 도달 가능한 미해결 항목 |

## 분석 기준

- 기준선의 lock과 로컬 설정으로 새 루프백 인스턴스를 만들고 파일명 순서대로 마이그레이션을 적용한다. 매 파일 직후 카탈로그 스냅샷을 비교한다. 카탈로그 주소로 파일 내 이름 변경·스키마 이동을 연결하고, 객체 해시로 함수 본문·제약·권한 등 동일 ID의 변경을 추적한다. 한 파일에서 상쇄된 변경은 AST 문장 목록에서 확인할 수 있다. 네 개의 동적 DDL 블록은 재생 결과로 반영했다.
- 지원하는 카탈로그 키에는 스키마, 확장, 명시적 타입과 enum, 관계와 컬럼, 제약, 인덱스, 시퀀스, 뷰와 물리화 뷰, 함수·프로시저, 트리거, RLS·Storage 정책, 저장된 ACL과 기본 ACL, Cron, 버킷이 포함된다. 서버 내장 객체와 확장이 소유한 내부 객체는 별도 행을 전개하지 않는다. 해석 가능한 확장 심볼 참조는 해당 확장으로 연결한다. 암묵적 row type과 array type은 소유 객체로 연결한다. ACL은 카탈로그에 저장된 권한이며 역할 상속을 전개한 실효 권한표와 범위가 다르다.
- 함수 ID는 스키마·이름·입력 인자 타입 조합이다. 카탈로그와 SQL AST를 사용해 FK, 뷰, RLS, 트리거, 타입, 권한 및 Cron 의존성을 찾았다. SQL·PL/pgSQL 최종 본문은 별도 AST로 조사했다. 파서 자체에 제품 카탈로그가 없으므로 일부 선언 타입을 파서 입력에서만 대치하고 실제 타입과 심볼은 재생 카탈로그에서 해석한다. [PostgreSQL 카탈로그 의존성](https://www.postgresql.org/docs/17/catalog-pg-depend.html) · [함수 오버로드 해석](https://www.postgresql.org/docs/17/typeconv-func.html)
- 확인할 수 있는 문자열 `EXECUTE`는 다시 파싱한다. 함수 호출 분석은 검색 경로, 인자 수·이름, 확인 가능한 타입을 사용한다. 해석이 모호하면 후보와 UNKNOWN을 남긴다. Action 리터럴은 dispatcher에 연결하며 폐쇄는 해당 dispatcher에서 접근 가능한 분기를 보수적으로 포함한다. Expo SDK 호출과 공통 `app_query`/`app_command` wrapper, Edge 공유 모듈, FastAPI 라우트와 하위 호출 경계를 조사했다. Swift의 릴리스 온보딩 서비스 19개 메서드는 연결되지 않은 구현이며 소스에서 DB·Edge·FastAPI 전송 경로를 확인하지 못했다.
- `VERIFIED`는 재생 카탈로그와 명시적 연결, `STATIC`은 고정 소스에서 확인한 참조, `INFERRED`는 조건부 또는 간접 연결, `UNKNOWN`은 증거가 부족한 참조다. 소스 줄은 해당 SQL 문 또는 호출 근방이다. 로컬 플랫폼 기본 객체의 근거는 기준선 Native 서비스 lock과 카탈로그 쿼리다. 전체 그래프는 같은 두 객체 사이에도 근거가 다른 간선을 보존한다.
- 소비자에서 의존 대상으로 간선이 향한다. 테이블의 정의 구성요소, 동작을 수행하는 트리거와 정책, 저장된 권한도 함께 방문한다. 이 포함 관계와 FK·함수 호출이 SCC에 함께 나타난다. `verified_only`를 별도로 제공하며, 전체 SCC 수와 비교할 때는 간선 추가로 작은 SCC들이 한 SCC에 합쳐질 수 있다.
- 팀 형성과 매칭은 별도 인덱스다. 다중 소속을 허용한다. `multi_team` 항목은 팀 ID, 구성원 쌍, 발신 초대, 팀별 라운드 제약에서 관측한 근거다. 이름과 소유 관계 기반의 도메인 분류는 후속 조사에 쓸 수 있으며, 미분류 객체도 인벤토리에 남는다.

## 재현 및 조회

저장소 루트에서 Node.js, npm, `psql`, Python 3.12 이상과 `uv`를 사용한다. Native Runtime 요구 사항은 [개발 기준](../../../DEVELOPMENT.md)을 따른다. 스냅샷 경로는 새 파일이어야 하며 로컬 분석에 사용한다.

```sh
d=docs/migration/phase2a/db-graph
snapshot="$(mktemp -d)/catalog.jsonl"
node "$d/tools/replay.mjs" "$snapshot"
PYTHONDONTWRITEBYTECODE=1 uv run --with pglast==8.9 python "$d/tools/build.py" "$snapshot"
PYTHONDONTWRITEBYTECODE=1 uv run --with pglast==8.9 python -m unittest discover -s "$d/tests" -v
python3 "$d/tools/reach.py" 'rpc:public.v15_team_onboarding(text, jsonb)' \
  'cron:dongne-push-dispatch' > /tmp/reel-closure.json
```

`build.py --out`으로 별도 디렉터리에 JSON을 생성할 수 있다. `reach.py --verified-only`는 비교용 카탈로그 폐쇄를 계산한다. 기본 출력은 루트별 최단 경로 하나와 그 간선 근거를 제공하며, 전체 폐쇄에는 루트 자체가 포함된다. 예를 들어 `cron:dongne-push-dispatch` → `function:app_private.push_dispatch_tick()` → `edge:push-dispatch` → `rpc:public.claim_push()`를 재현할 수 있다.

## 후속 검증 범위

37개 객체의 상위 소비자가 조사 범위에서 관측되지 않았다. 이 항목은 제공자나 외부 소비자 확인이 필요한 목록이다. 네 SQL 호출의 `net.http_post`는 로컬 Native 카탈로그에 없어서 호출 대상을 UNKNOWN으로 남겼다. 확인 가능한 네 Edge URL은 별도 간선이다. Apple·PortOne·검증 릴레이의 운영 웹훅 등록 세 건 역시 설정 확인이 필요하다. 운영 등록, Vault 값과 외부 호출 실행은 조사 범위 밖이다.

2A-09에서 후보 root를 정하면 전체 폐쇄와 `--verified-only` 결과, 도달한 UNKNOWN, 해당 경로의 테스트 근거를 함께 비교한다. 이 자료는 기준선 관측을 기록하며 유지·삭제와 Clean Baseline 채택은 2A-09 및 OD-23에서 결정한다.
