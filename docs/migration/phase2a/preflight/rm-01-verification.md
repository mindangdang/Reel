# RM-01 삭제 검증

- 대상: `infrastructure/supabase/functions/_shared/providers.ts`
- 기준선: main `96614cc582c23dd8819d11a98f8444959a682ba3` (PR #50 병합)
- 기존 감사 판정: 04_REMOVAL_MANIFEST.md RM-01, 상태 READY(36건 중 유일), Risk P3, Target Phase 2A(즉시 가능). 사유는 "공급자 인터페이스 선언뿐, import하는 곳 없음(문서 링크 1건만)".
- 결론: **삭제 완료.** 현재 기준선 재검증 결과가 감사 판정과 일치했고 새로운 코드 의존성은 발견되지 않았다. Phase 2A 진입 판정(BLOCKED)과 별개로, 2A-10의 RM-01 삭제 범위는 의존성이 없어 수행했다.

## 삭제 전 의존성 검사

대상 파일: 18줄 / 1,020 bytes. import 없음. export 심볼 3개 전부 타입(interface)이며 런타임 값이 없다.

- `IdentityVerificationProvider`
- `FaceVerificationProvider`
- `PaymentProvider`

레포 전체 검색 (`git grep -I` 추적 파일 + `rg --hidden` 숨김 파일·설정 포함, node_modules 제외):

| 검색 | 결과 |
|---|---|
| 파일명 `providers.ts` | 5건, 전부 문서: `docs/ARCHITECTURE.md:107`, `docs/migration/02_CODEBASE_AUDIT.md` 2건, `04_REMOVAL_MANIFEST.md` RM-01 행, `05_MIGRATION_PLAN.md` 2A-10 행 |
| `_shared/providers` 경로 문자열 | 위와 동일한 5건 (문서뿐) |
| 상대 import 변형 (`./providers`, `../_shared/providers`, 확장자 유무/.ts/.js) | 0건 |
| `from/import/require "...providers..."` 패턴 | 0건 |
| export 심볼 3종 각각 (단어 단위, 대소문자 무시 재확인) | 각 1건, 파일 자기 자신뿐. 동명 심볼을 다른 파일에서 쓰는 경우 없음 |
| Dynamic import `import(...providers...)` | 0건 (`_shared` 동적 import는 테스트의 `transit-worker.ts` 1건뿐) |
| Barrel/re-export | `_shared/index.ts` 없음, `export ... from ..._shared` 0건 |
| `_shared/` 전체 참조 대조 | Edge `index.ts` 9개와 테스트가 http/webhook/worker-auth/pilot-monitoring/push-worker/kakao-transit/transit-worker만 import |
| `infrastructure/supabase/config.toml` | `[functions.*]` 9개만 선언, providers/`_shared` 언급 없음 |
| deno.json / import map | 레포에 존재하지 않음 |
| `.github/workflows` | providers 참조 없음 (`_shared` 언급은 `pilot-monitoring.test.ts`뿐) |
| `package.json` scripts / `scripts/` | providers.ts 참조 없음. 유사 명칭(`pilot-providers.test.mjs`, OAuth `providers` 변수)은 무관 |
| 테스트 파일 | providers.ts/심볼 참조 0건 |
| 문서 링크 | `docs/ARCHITECTURE.md:107` 1건 + migration 02/04/05의 RM-01 역사 서술 |

삭제 가능 조건 판정:

| 조건 | 판정 | 근거 |
|---|---|---|
| 실행 코드 소비자 0 | PASS | import 경로 변형 0건, 심볼 3종 자기 자신 외 0건, dynamic import 0건, barrel/re-export 0건, 테스트 참조 0건 |
| 빌드·배포 설정 참조 0 | PASS | config.toml 무언급, deno.json/import map 부재, workflows·package.json·scripts 무참조 |
| 문서 링크 외 의존성 없음 | PASS | 잔여 참조는 ARCHITECTURE 링크 1건과 migration 역사 서술뿐 |

참고: `scripts/ci-checks.mjs`는 `infrastructure/supabase/functions/_shared/` 변경을 Full CI로 분류한다. 의존성이 아니라 CI 분류 규칙이며, 이 PR에서 Full CI가 도는 근거다.

검색 한계: 바이너리 파일 내부 문자열과 레포 외부(배포된 Edge 번들, 외부 시스템 등록, 문자열 조립 동적 경로)는 이 검사로 확인할 수 없다. 다만 대상이 타입 전용 인터페이스라 런타임 호출 경로는 존재할 수 없고, 외부 시스템이 이 파일을 직접 참조할 경로도 없다. git 히스토리의 과거 참조는 범위 밖이다.

## 삭제 결과

- `infrastructure/supabase/functions/_shared/providers.ts` 삭제.
- `docs/ARCHITECTURE.md:107`의 "제공자 계약" 링크(대상: 삭제된 providers.ts)만 제거하고 앞 문장은 유지.
- migration 02/04/05의 RM-01 역사적 기록은 보존했다.
- 삭제 후 재검색: `providers.ts` 참조는 migration 문서의 역사 서술뿐이며 그 외 0건. export 심볼 3종 0건. import 패턴 0건.
- 다른 미사용 파일·의존성은 발견하더라도 이번 PR에서 삭제하지 않았다.

## 테스트 결과

| 검사 | 결과 | 비고 |
|---|---|---|
| `npm run test:preflight` | PASS | Node v24.22.1, psql·Supabase CLI 확인. 임시 디렉터리 여유 공간 경고 1건 |
| 삭제 후 참조 재검색 (파일명·심볼·import 패턴) | PASS | migration 역사 서술 외 0건 |
| `node scripts/check-legacy.mjs` | PASS | 폐기 경로·계약 재도입 없음 |
| `npm run test:structure` | PASS | 소스 311파일·교차 import 152건 검사 (의존성 설치 후 실행) |
| `npm run test:quality` | PASS | baseline 증가 검사는 base SHA 미지정으로 skip, 작업 트리 지표만 검사 |
| 수정·신규 문서 링크 검사 | PASS | 상대 링크 대상 존재 확인, 깨진 링크 0건 |
| Edge 타입 검사 `deno check --no-lock --node-modules-dir=none infrastructure/supabase/functions/*/index.ts` (CI checks.yml 정의) | NOT_RUN (로컬) | 이 환경에 deno가 없음. 명령은 각 함수 `index.ts` 진입점만 검사하므로 providers.ts는 원래 검사 그래프에 포함되지 않았다. `_shared/` 변경으로 이 PR의 CI에서 Full CI가 실행되며 그 결과가 최종 증거다 |
| `git diff --check` | PASS | PR 생성 전 로컬 확인 |
| 변경 파일 허용 범위 대조 | PASS | 허용 경로 밖 변경 0건 |

## 롤백 방법

이 PR을 revert하면 `providers.ts`와 `docs/ARCHITECTURE.md` 링크가 함께 복원된다. 데이터 영향이 없고 런타임 코드가 아니므로 롤백 시 추가 조치는 필요 없다.
