# CI 실행 시간과 개발 반복 개선

## 기준선

[안정 main 성공 실행](https://github.com/mindangdang/find_friend/actions/runs/49740675191)의 SHA는 `ef7cb30feeb5295f5825cc2bba214b261ffc3329`입니다. GitHub-hosted Ubuntu 24.04 이미지 `20261129.29.1`에서 통합 20개와 업그레이드 기준점 17개가 실행됐습니다. Node는 workflow의 24, 앱 의존성은 같은 lockfile입니다. 실행당 표본 1개이며 캐시 적중·미적중 정보는 작업별 로그에 따릅니다. 아래 Runner 시간은 로그의 경과 시간을 합산한 값으로 과금 단위 반올림과 다를 수 있습니다.

| Job | 첫 로그까지 대기 | 준비 | 검사와 산출물 | 후처리 | Runner 실행 |
| --- | ---: | ---: | ---: | ---: | ---: |
| quality | 3.6초 | 29.1초 | 221.1초 | 0.4초 | 250.7초 |
| database | 3.7초 | 23.5초 | 712.6초 | 0.3초 | 736.4초 |
| e2e | 3.8초 | 59.3초 | 358.0초 | 0.4초 | 417.8초 |
| ai-gateway | 4.2초 | 15.2초 | 4.0초 | 0.3초 | 19.5초 |

전체 742초, 합산 23.74 Runner분입니다. 대기는 workflow 생성부터 첫 Runner 로그까지이며 GitHub 스케줄링과 Runner 초기 부팅을 포함합니다. 준비는 첫 검사 명령까지, 후처리는 Actions 정리 로그부터 마지막 로그까지입니다. DB가 critical path였습니다.

[PR #22 실패 실행](https://github.com/mindangdang/find_friend/actions/runs/49765387940) `c212341b6ed9ed9fd43e3edee4a663b516cbea6f`의 대기/Runner 실행은 quality 4.6/241.5초, DB 4.7/662.0초, E2E 4.4/344.2초, AI Gateway 4.5/15.9초였습니다. DB 설치·준비 34.5초 이후 통합 검사에서 실패했고 업그레이드 단계는 생략됐습니다. Quality는 웹 보안 단계에서 실패했습니다. 이 실행의 11분 2초를 성공한 전체 DB 기준선에 포함하지 않았습니다.

### DB 및 품질 비용

- DB npm ci 16.9초, psql 확인 약 0.05초. CLI 준비·Native Runtime 설치·스택 시작·첫 마이그레이션·fixture·카탈로그는 기존 로그에서 처음 23.6초에 합쳐져 있습니다. 세부 시간은 개선 실행에서 단계별로 찍습니다.
- 통합 449.6초, 업그레이드 263.5초. 기존 reset 로그에서 대표 reset은 5.4초(첫 SQL까지 3.2초, 전체 마이그레이션 약 2.1초)였습니다. reset 명령 전후의 CLI 호출, 스택 신원 검증, fixture 재적용 및 테스트 시간은 아래 구간에 포함됩니다.
- 통합의 시작~다음 스위트 시작 초는 isolation 5.8, friend-groups 19.4, v15-rounds 18.2, v16-moments 33.3, v16-notifications 16.9, v15-commitments 15.9, team-onboarding 13.9, socialing-team 24.1, socialing 26.7, pilot-readiness 12.7, release-security 12.1, group-commitment 53.3, friend-group-conversation 21.2, social-groups 35.4, meeting-proposals 17.9, program-enrollment 17.1, supplier-direct-meetings 19.6, joint-enrollment 15.8, activity-connections 20.1, community-quality 26.8입니다. 마지막 구간은 종료도 포함합니다.
- 업그레이드 명령 시작 또는 이전 PASS에서 다음 PASS까지는 v10 13.3, v11 15.4, v11.1 15.6, v11.2 15.3, v11.3 15.1, v12 15.6, v12.1 15.0, v12.2 15.3, v12.3 15.7, v13.0 15.4, v13.1 15.3, v13.2 15.6, v13.2.1 15.3, v14.0 15.5, v15.0 15.7, v16.0 15.9, v16.1 15.9초였습니다.
- Quality 주요 단계는 lint 24.5, typecheck 5.9, ratchet 0.7, legacy 48.7(구조 검사 포함), unit 18.3, design 0.2, Deno 준비 및 검사 6.3, audit 및 자격 증명 검사 2.6, Expo Doctor 4.1, 전체 export 78.1, Playwright 준비 21.9, 웹 보안 약 10초였습니다.

## 구현과 범위

통합 3개 샤드는 기준선 시간으로 분배하고, 업그레이드는 시간 차가 작은 17개 기준점을 두 샤드에 교대로 배정합니다. 현재 카탈로그에서 행렬과 실행 목록을 함께 생성합니다. 새 항목은 별도의 YAML 수정 없이 분배됩니다. 각 통합 샤드는 자체 스택에서 테스트 사이에 reset을 수행하고, 업그레이드 기준점마다 검증된 과거 스택을 별도로 생성합니다. 기존 권한·원장·행 해시·재적용 0건 검증을 유지합니다.

기존 `quality`, `database`, `e2e`, `ai-gateway` 이름과 PR의 전체 실행 정책을 유지합니다. `database`는 `always()`에서 계획 및 두 매트릭스의 결과가 모두 `success`인지 확인합니다. 공개 API의 main 브랜치 적용 Rules 응답은 빈 목록이었고, Branch Protection 상세는 인증 권한 부족으로 확인하지 못했습니다. 규칙은 조정하지 않았습니다.

업그레이드 샤드와 Fast upgrade는 Node 표준 라이브러리, psql, 핀된 Supabase CLI만 사용하며 워크스페이스 npm 설치를 생략합니다. 기존 npm 다운로드 캐시를 사용합니다. DB 초기 상태 재사용은 Auth·Storage·Realtime·Cron·Edge와 DB marker까지 동등하게 초기화해야 하므로 이번 변경에 포함하지 않았습니다. Native·uv·Deno·브라우저 캐시 추가 효과는 cold/warm 반복 표본을 확보한 뒤 판단합니다. 전체 Expo export와 pilot HTTPS 보안 빌드는 환경·공개 설정이 달라 각각 유지했습니다. E2E와 Quality를 독립 유지하고 Draft에도 전체 CI를 실행하는 Option A를 유지합니다.

## PR #22 재개

PR #22는 `c212341b6ed9ed9fd43e3edee4a663b516cbea6f`, Open·Draft·미병합입니다. `scripts/test-suites.mjs`의 v17.0 cutoff 추가 위치가 이동했습니다. Muse가 main을 반영할 때 cutoff `['v17.0', '202612160151']`를 `scripts/test-suite-catalog.mjs`에 추가하고, 제품 브랜치의 v17.0 보존 fixture와 추가 레거시 RPC 검증은 러너에 유지합니다. main에는 v17.0 기준점을 추가하지 않았습니다.

```bash
git switch muse/v17.1-product-pruning
git fetch origin main
git merge origin/main
node scripts/test-suites.mjs upgrade --list
npm run test:db -- social-groups
node scripts/test-suites.mjs upgrade v17.0
```

Muse GitHub App의 dispatch 권한은 이 환경에서 확인할 수 없었습니다. Actions 쓰기 권한이 있을 때만 CLI 또는 API를 사용합니다. 브랜치 갱신, 선택적 원격 실행, 병합 후 smoke는 [테스트 안내](TESTING.md#원격-선택-검사)를 따릅니다.

## 비교 실행

| 항목 | 기준선 | 개선 실행 |
| --- | ---: | --- |
| 단일 DB 스위트 | isolation 본체 5.8초(준비 제외) | 로컬 warm preflight isolation 18.8초(준비 10.6, 테스트 6.4, 종료 1.8초) |
| 전체 통합 | 449.6초 | PR CI에서 측정 |
| 전체 업그레이드 | 263.5초 | PR CI에서 측정 |
| Quality | 250.7초 | PR CI에서 측정 |
| E2E | 417.8초 | PR CI에서 측정 |
| 전체 wall-clock | 742초 | PR CI에서 측정 |
| 합산 Runner 시간 | 23.74분 | PR CI에서 측정 |

신규 workflow의 실제 수동 dispatch는 기본 브랜치에 파일이 반영된 뒤 확인합니다. 로컬에서는 같은 입력 검증과 고정된 실행 인자를 사용하고, Actions YAML은 actionlint로 검증합니다.
