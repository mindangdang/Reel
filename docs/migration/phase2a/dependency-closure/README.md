# Phase 2A Task 2A-09 (A11) — 의존성 폐쇄와 Clean Baseline 객체 분류

## 기준선과 전제

- 분석 기준선: `76634000f9487d924f5858693ce30cbfd9a3e724` (작업 시작 시점 최신 main과 일치 확인).
  로컬 `fa6435c`(PR #59 병합) 이후 기준선까지의 변경은 PR #62·#64(CI)와 PR #63(로드맵 문서)뿐이며,
  파일 단위로 확인한 변경 파일은 `.github/workflows/checks.yml`, `scripts/ci-checks.*`,
  `docs/TESTING.md`, `docs/migration/05_MIGRATION_PLAN.md`, `docs/migration/06_EXECUTION_ROADMAP.md`이다.
  제품 코드·마이그레이션·DB 객체 변경은 없다.
- A1 그래프(`../db-graph/`)의 자체 `baseline_sha`는 `066463895cd2b72727bcda9427504b68e09b0c8c`이다.
  `0664638..fa6435c` 구간에서 그래프 입력(마이그레이션, 제품 코드, Edge Function)에 닿은 변경은
  RM-01로 삭제된 `infrastructure/supabase/functions/_shared/providers.ts` 하나뿐이며 이 파일은
  그래프 객체가 아니다(import 0). 따라서 기존 그래프를 수정 없이 재사용했다.
- **OD-23 전제 불일치**: 이 분석은 Owner 지시(Strategy B Clean Baseline 채택 승인)를 전제로 수행했다.
  그러나 01·03·04·05·06 정본 문서는 OD-23을 여전히 OPEN으로 기록하고, D-06은 "신규 Baseline·신규 환경
  구축 가능"까지만 결정한다. 승인 근거는 이 문서들 밖의 기록으로 별도 인용되어야 하며,
  **신규 환경 프로비저닝과 기존 환경 종료는 채택 승인과 별도 승인 대상**이다.
  이 산출물의 EXCLUDE는 "신규 Baseline에 넣지 않음"이라는 분석 결과일 뿐, 기존 환경 객체 삭제 승인이 아니다.
- 기존 Supabase 환경과 마이그레이션 이력은 보존한다. 이 작업은 어떤 DB 객체도 삭제·변경하지 않았다.

## 그래프 신뢰성

- 객체 10,454개(ID 중복 0), 간선 22,311개(endpoint 누락 0). `summary.json` 집계와 전수 재집계가 일치한다.
- 간선 방향은 A1 정의대로 **소비자(source) → 의존 대상(target)**이며 정방향 도달성이 의존성 폐쇄다.
  단 구조 포함 간선(table→column/constraint/trigger/index, 객체→grant, schema→default_grant,
  bucket→storage.objects, action→dispatcher)과 역방향 진입 간선(external→edge webhook_receiver 3건),
  UNKNOWN 센티넬 간선(source→unknown:*)이 섞여 있어 정방향 폐쇄는 보수적 과대근사다.
- confidence 분포: VERIFIED 14,200 / STATIC 8,044 / INFERRED 23 / UNKNOWN 44.
  `function_call`(3,631)과 `table_access`(3,176)는 전부 STATIC이라 VERIFIED 간선만으로는
  호출 폐쇄를 잡을 수 없다. EXCLUDE 판단에는 UNKNOWN 센티넬을 제외한 전체 간선(보수적 결과)을 썼고,
  VERIFIED 전용 폐쇄는 비교용으로만 기록한다.
- SCC는 4개(크기 463/7/5/1)이며 전 멤버가 유지 폐쇄 K 안에 있어, 유지/EXCLUDE 혼합 SCC는 0건이다.
  최대 SCC 463은 포함 간선 때문에 전 도메인에 걸쳐 있어, SCC 단위 보호만으로는 EXCLUDE를 만들 수 없고
  간선 유형·도달성 기반 판정이 필요했다.
- 함수 overload 중복은 `realtime.check_equality_op` 1건뿐이고 ID에 인자 타입이 포함돼 식별된다.
  unresolved 44건의 candidates는 전부 빈 배열이라 모호한 overload 잔존은 없다.

## 알고리즘

1. **유지 Root R (251개)**: Wave 2 다섯 도메인(auth/team-matching/credit-commitment/chat-safety/push)
   규칙 278개 중 KEEP/MODIFY/UNDECIDED 규칙의 `dependency-roots.json` root 합집합 241개에,
   규칙 root가 놓친 유지 진입점 10개(cron 3, RPC 6, Swift 클라이언트 1)를 보충했다.
   `external:portone-payments`는 AUTH-056의 공유 env 경계 표시자일 뿐 유지 진입점이 아니므로
   R에서 제외하고 공유 보호 P에 기록했다(포함하면 webhook 간선이 결제 Edge 전체를 K로 끌어들인다).
   NEW_REQUIRED 규칙 23건은 존재하지 않는 객체 ID를 만들지 않고 `retained-roots.json`에 별도 기록했다.
2. **유지 폐쇄 K (6,201개)**: `K = Reachable(G, R) ∪ R`, UNKNOWN 간선 제외 전체 간선 기준.
   VERIFIED 전용 폐쇄는 2,879개로, 호출 간선이 STATIC이라 과소평가임을 보여준다.
   A1 `db-graph/tools/reach.py`의 `closure()`로 같은 R을 계산해 6,201개 일치를 확인했다.
3. **UNKNOWN/미결정 보호 U (1,293개)**: 미결정 기능(F-29/37/44/46/47/50/53/55/56) 표면 진입점과
   그 폐쇄, FastAPI 엔드포인트(OD-11), Kakao 교통(C-69/OD-06·12), unknown 센티넬 44개를 보호했다.
   단 공식 제거 근거가 있는 객체(RM-10 지표 RPC 등)는 U 보호보다 제거 근거를 우선했다.
4. **공유 보호 P (2,156개)**: PASS 공유 PortOne 표면, Auth 경계, Storage 버킷·정책, realtime publication,
   `active()`/`mock()` 게이트의 폐쇄와, 신규 Supabase 환경이 플랫폼으로 제공하는 객체
   (scope=platform 등 2,702개 중 K/U 밖 2,156개)를 보호했다. 플랫폼 객체는 Baseline DDL이 아니므로
   EXCLUDE가 아니라 KEEP(플랫폼 제공)으로 분류한다.
5. **EXCLUDE (116개)**: 1차 후보 `V - (K ∪ U ∪ P)` 804개 중, 공식 제거 근거
   (04 RM 항목 또는 01 RETIRED 기능)가 있고 유지 Root에서 도달 불가하며 유지 객체의 참조가 없고
   공유 SCC·외부 진입점·OD 보호에 걸리지 않는 객체만 EXCLUDE로 확정했다.
   도달 가능한 제거 대상(결제 원장 등)은 EXCLUDE가 아니라 MODIFY + 분리 차단 요소로 기록했다.
6. **분류 의미**: KEEP=유지 기능에 필요하고 재사용 가능(최종 DDL 복사라는 뜻 아님),
   MODIFY=유지 기능에 필요하나 목표 계약·구조에 맞게 변경 필요(디스패처 가지 정리 포함),
   EXCLUDE=신규 Baseline 제외 근거 확보, UNKNOWN=의존성·운영 상태 미확인,
   UNDECIDED=제품 정책 결정 필요. 하위 구성요소(column/constraint/index/grant 등)와 action은
   소유 객체/디스패처의 분류를 상속한다(action은 유지 디스패처 소속이면 가지 정리 대상이라 MODIFY).

## 집계

전체 분석 객체 V=10,454, R=251, K=6,201 (VERIFIED 전용 2,879), U=1,293, P=2,156,
1차 후보 804, EXCLUDE 확정 116.

| 분류 | 전체 | migration scope | 주요 kind |
|---|---:|---:|---|
| KEEP | 7,099 | 4,387 | grant 3,335, column 1,455, constraint 866, function 343 |
| MODIFY | 1,654 | 1,254 | grant 416, action 321, column 253, constraint 195, function 157 |
| EXCLUDE | 116 | 101 | grant 56, column 17, rpc 14, action 6, function 5 |
| UNDECIDED | 1,539 | 1,242 | grant 609, action 255, column 200, constraint 164, function 115 |
| UNKNOWN | 46 | 2 | unknown 센티넬 44, function 1, grant 1 |

EXCLUDE 116개의 제거 근거별 구성: RM-13 지표 뷰·구성요소 41, RM-14/RM-36 레거시 27,
RM-31 결제 스키마 22, RM-10 지표·미사용 RPC 11(그중 2개는 RM-24와 중복),
RM-11 무참조 함수 4, RM-15 Edge/relay 3, RM-29/30 결제 Edge·cron·외부 4, RM-12 테이블 1,
RM-14 lightning 클라이언트 2, RETIRED 기능(F-02/F-03) mock 계정 클라이언트 1.

주요 EXCLUDE 표면 객체: `edge:pilot-payments`, `edge:content-ingest`, `edge:verification-webhook`,
`cron:dongne-pilot-payments`, `external:portone-payments`, `external:verification-relay`,
`pilot_payment_*` RPC 6종, 지표 RPC 6종, `claim_routes`, `group_experience_write`,
지표 뷰 3종, `legacy_group_invites`, 무참조 함수 2종.
전체 목록과 객체별 근거는 `baseline-exclude.json`, 전 객체 분류는 `object-disposition.json`(인덱스)과
`object-disposition-NN.json` 샤드에 있다.

## 핵심 결론

- **결제 분리 미입증이 최대 차단 요소다.** 전체 간선 기준 유지 폐쇄는 `table:app_private.v12_payments`에
  도달한다(유지 객체 incoming 10건). 현금 객체 중 도달 불가한 것만 EXCLUDE로 확정했고,
  원장·mock PASS·Expo receipt RPC·`lightning_venues`·`guard_v16_group_push`는
  분리 수술 전제(`exclude_after_decoupling`)로 분리했다. 상세는 `removal-blockers.md`.
- **디스패처 결합 때문에 RM-14 "구세대 약 90테이블"의 대부분은 현재 그래프에서 EXCLUDE할 수 없다.**
  모놀리식 디스패처 함수 본문이 다수 테이블·함수를 직접 참조하고, 그래프 granularity로는
  테이블 접근을 특정 액션 분기에 귀속할 수 없다. 도달 가능한 레거시 객체는 MODIFY로 분류하고
  2B 디스패처 재설계 시 가지 단위 가지치기를 전제로 기록했다.
- PASS 공유 보호 대상의 EXCLUDE는 0건이다. 공유 의존성은 `shared-dependencies.md` 참조.
- UNKNOWN/UNDECIDED는 보수적으로 보호했고 후속 해결 방법을 `unresolved.md`에 지정했다.

## 재현 방법

```sh
python3 docs/migration/phase2a/dependency-closure/tools/analyze.py   # JSON 4종 생성
python3 docs/migration/phase2a/dependency-closure/tools/verify.py    # 독립 DFS 검증
```

`analyze.py`는 결정적이며 동일 입력에서 동일 출력을 만든다(해시 비교 확인).
`verify.py`는 `analyze.py`를 import하지 않고 별도 DFS로 도달성을 재계산해
EXCLUDE∩K=∅, 유지→EXCLUDE 간선 0건, 혼합 SCC 0건, PASS 보호 EXCLUDE 0건,
전 객체 분류 유일성·합계, 의존성 경로 유효성 등을 검사한다.
