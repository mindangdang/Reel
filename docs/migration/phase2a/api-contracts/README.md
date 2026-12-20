# Phase 2A API 계약 인벤토리

Reel의 기존 클라이언트 및 백엔드 API 계약 전수 인벤토리다. Expo Zod 스키마에 분산된 요청·응답 계약과 실제 RPC·Edge Function·FastAPI 구현을 연결해 Phase 2B의 클라이언트 독립적 API 계약 설계 입력으로 쓴다. 제품 코드·API·DB 스키마·테스트는 변경하지 않았고, 신규 API 설계와 기존 API 삭제도 수행하지 않았다.

> **⚠ 세그먼트 과대근사 경고**: RPC action 행의 요청 필드·auth checks·오류는 action 세그먼트 과대근사다(contracts.json `segment_overapprox=true` 행). 위임 체인·공통 가드 같은 공유 구간의 필드/검사가 해당 action에서 실행되지 않는데도 행에 혼입될 수 있다(표본: friend_points--wallet, app_command--attend, activity_connections--accept). 필드/검사의 존재를 그 action의 실제 계약으로 단정하지 말고, Phase 2B 동결 전 본문 정독이나 실행 캡처로 확정해야 한다. 필드 단위 불일치 항목도 같은 이유로 후보이며, 확인된 거짓 양성 3건은 mismatches.md에 ⚠ 표시하고 집계에서 제외했다.

## 기준선

- Repository: `mindangdang/Reel`, branch `phase2a/api-contract-inventory`
- Baseline: main `96614cc582c23dd8819d11a98f8444959a682ba3` (PR #50 병합 후). 대응 Task: 2A-01 보조(기존 T-009 계약 추출 범위)
- 참조: `docs/migration/01_PRODUCT_SPEC.md`(Feature F-01~F-63, 확정 결정 D-01~D-13), `02_CODEBASE_AUDIT.md`, `03_TARGET_ARCHITECTURE.md`(목표 Contract C-01~C-71)
- Swift(`ios/**`)는 실제 백엔드 호출이 0건이다(Demo/Unconnected 서비스만 존재). 소비자 전수는 Expo/웹 공유 코드 기준이다.

## 산출물

| 파일 | 내용 |
|---|---|
| `README.md` | 기준선, 추출 방법, 집계, status 판정 기준, 미확인 사항, Phase 2B 주의사항 |
| `contracts.json` | 계약 행 584개. API별·action별 요청/응답/오류/인증, 서버·클라이언트 근거, feature_ids, target_contract_ids, decision_impacts, status, status_basis, consumer_count/response_unknown/segment_overapprox 플래그 |
| `consumers.json` | 클라이언트 호출 지점 유효 515건 + 추출 아티팩트 1건(CC-0445, excluded_from_counts, 파일에는 총 516건 수록). 각 항목에 contract_id 연결(래퍼 라우팅 보정·transport 보정은 synthesis_note 참조) |
| `mismatches.md` | 불일치 1103항목(계약+유형 그룹, 확인된 추출 아티팩트 3건 제외). 근거 양쪽, 영향, 후속 Task 제안 |
| `target-mapping.md` | 기존 API → F-ID → C-ID 매핑 전수 + 목표 Contract 역방향 요약 |

JSON 2종은 용량 때문에 압축(minified) 형태로 저장했다. 읽을 때는 `jq . contracts.json`처럼 포맷팅해서 본다. contracts.json의 근거(evidence)는 `파일경로:라인` 문자열로 표기하고, 값이 null·빈 문자열·빈 배열인 선택 필드는 생략했다(필수 필드 13종은 전 행 존재). auth checks는 같은 검사명을 행 단위로 합치고 `occurrences`에 등장 횟수를 적었으며, tests는 행당 최대 5건 + `tests_total`로 표기했다.

## 추출 방법

세 축으로 추출한 뒤 합성 스크립트로 대조했다. 확인되지 않은 필드 타입·오류·권한은 추측하지 않고 UNKNOWN으로 표기했다.

- **축 A 클라이언트 호출 전수**: `frontend/src/**` + `ios/**`에서 `.rpc(`, `.functions.invoke(`, `fetch(`, API wrapper, Storage/Auth 직접 호출, 변수 action 디스패처를 검색하고 래퍼 정의까지 추적했다. 호출 지점 유효 515건(rpc 450, edge 25, http 4, auth 30, storage 1, realtime 4, table 1; 추출 아티팩트 CC-0445 1건 제외), 고유 RPC 71종, (RPC, action) 357쌍(산정 기준: action이 있는 호출의 고유 쌍, 아티팩트 action known 1쌍 포함. typed-args(action 없음)까지 포함하면 369쌍). Swift 실호출 0건. 요청 필드는 호출 지점 리터럴 기준(required = 리터럴에 항상 존재), 응답은 클라이언트 Zod 스키마 파싱 기준이다.
- **축 B Public RPC 서버 계약**: 마이그레이션 169개를 정적 재생해 최종 public 함수 129개를 확정하고, (action, body jsonb) 디스패처 60개를 위임 체인 따라 action 444행으로 분리했다(비디스패처 69행, 합계 513행). payload 필드는 본문이 실제로 읽는 키만, 응답 키는 `jsonb_build_object` 리터럴 등 추적 가능한 근거만 기록했다. 운영 DB 적용 상태는 UNKNOWN이다.
- **축 C Edge·FastAPI·Auth·Storage**: Edge 9개 함수(action 분리 32행), FastAPI 6개 엔드포인트, Supabase Auth 22행, Storage 버킷 3행(합계 63행)을 정독 추출했다. 전화 OTP·refreshSession 직접 호출·linkIdentity 등은 부재를 전수 grep으로 확인했다.
- **합성**: 서버 행 579개(RPC 516 + Edge/FastAPI/Auth/Storage 63)에 서버 계약이 없는 클라이언트 직접 접근 5행(테이블 조회 1, Realtime 채널 4)을 CLIENT_ONLY 행으로 추가했다. 소비자 매칭은 (transport, endpoint, action) 기준이며 다음을 보정했다: ① `activity_connections` 래퍼가 `body.scope='pod'`일 때 `social_pods`로 라우팅하는 호출 5건(api.ts:164), ② 비JSONB 디스패처 `pilot_face_review`는 action 4종(list/approve_in_person/approve_video/retake)별 계약 행으로 분리했다(서버 근거는 원본 단일 행 공유, action별 차이 UNKNOWN; `pilot_health`는 소비자 action이 status 1종뿐이라 단일 행 유지), ③ `group-moments` delete|discard 변수 action 소비자 1건을 두 계약 모두에 연결, ④ CC-0060 테이블 직접 조회의 transport를 http에서 table로 정정했다. 소비자 1건(CC-0445, action 'known')은 mode 값 오추출 아티팩트로 표시하고 유효 건수에서 제외했다.
- **불일치 대조**: A 클라이언트 Zod/요청 리터럴 vs B 서버 구현 vs C 목표 Contract를 스크립트로 비교해 9개 유형으로 분류했다. 필드 단위 항목은 정적 추출 한계(세그먼트 과대근사 포함) 때문에 후보이며 확정 판정이 아니다. 독립 검수에서 확인된 거짓 양성 3건은 ⚠ 표시 후 집계에서 제외했고, REQUIRED_MISMATCH 중 클라이언트 근거가 빈 항목 20건은 미전송이 입증되지 않은 항목으로 표시했다(mismatches.md 서문 참조). anon 표면 검사는 소비자 유무와 무관하게 전수 수행한다.

## 계약 개수

| 구분 | 계약 행 | 비고 |
|---|---|---|
| RPC | 516 | public 함수 129개, action 행 448개(축 B 디스패처 444행 + pilot_face_review action 분리 4행) + 비디스패처 68개 |
| Edge Function | 32 | 함수 9개, action 분리 |
| FastAPI(HTTP) | 6 | EP-01~EP-06 |
| Supabase Auth | 22 | 제품 18 + 서버 전용 2 + 테스트 전용 admin 2 |
| Storage | 3 | 버킷 3개 전부 private |
| 테이블 직접 조회(CLIENT_ONLY) | 1 | chat_policy_revisions select 1건 |
| Realtime(CLIENT_ONLY) | 4 | 채널 4종 |
| **합계** | **584** |  |

- 실제 클라이언트 호출이 있는 계약: 415개 / 소비자 없는 계약: 169개(내부 전용 근거 있음 67개, 미사용 후보 102개 — mismatches.md SERVER_ONLY 절)
- 클라이언트 호출 가능(anon/authenticated EXECUTE) RPC는 89개 함수, anon 실행 가능 11개 함수 39행(소비자 없는 v7_market 5행 포함 전수), service_role 전용 36개, EXECUTE grant 없음 4개다(축 B).
- 서버 응답 스키마 UNKNOWN 행: 170개(CLIENT_ONLY 5행 포함, RPC 165행).
- 오류 추출 0건 행 57개와 요청 필드 추출 0건 행 28개는 contracts.json에 UNKNOWN으로 명시했다(`errors_unknown`/`request.unknown`). 오류 없음·무인자 확정이 아니다.

## status 판정 기준과 집계

| status | 판정 기준 | 행 수 |
|---|---|---|
| RETIRE_CANDIDATE | 폐기 Feature(F-02/F-03/F-09/F-26/F-32/F-41/F-54/F-57/F-58)에만 연결, D-08 실현금 결제, 무조건 raise로 차단된 액션, grant 없는 구버전 잔존 | 57 |
| CHANGE_REQUIRED | 확정 결정(D-01/D-03/D-04/D-05/D-08/D-09/D-11/D-12) 영향, 목표 계약이 03 표에서 변경/폐기·보류/신규, UNDECIDED 보조 기능, mock 액션, 테이블/Realtime 직접 접근 | 453 |
| CURRENT_MATCH | 목표 계약이 03 표에서 무변경인 경우만. 계약 표면 유지 판정이며 필드 단위 일치 검증이 아님. 이 중 응답 UNKNOWN 11행, 소비자 0건 10행 포함 | 61 |
| UNMAPPED | Feature 또는 목표 Contract 연결 근거 부족 | 13 |

**CURRENT_MATCH 61행은 표면 유지 판정일 뿐 필드 단위 일치 검증이 아니다.** 응답 스키마 UNKNOWN 11행과 소비자 0건 10행이 포함돼 있어, Phase 2B에서 행별 필드 검증을 거쳐야 동결할 수 있다. 각 행의 `response_unknown`/`consumer_count` 플래그로 기계 판독이 가능하다.

각 행의 판정 근거는 contracts.json의 `status_basis`에, 확정 결정 영향은 `decision_impacts`에 기록했다: D-01 15행, D-03 59행, D-04 12행, D-05 3행, D-08 20행, D-09 15행, D-11 13행, D-12 15행. 단 D-04 12행은 PASS 게이트를 직접 재설계할 계약의 하한이고, `active()` 검사가 기록된 450행은 세그먼트 과대근사를 포함한 상한이다. PASS 게이트 영향 범위의 정본으로 어느 숫자도 단독 사용하면 안 되며 실제 범위는 Phase 2B 본문 정독으로 확정한다.

RETIRE_CANDIDATE/UNMAPPED 경계 판정: universal_intent save/reactivate는 무조건 raise 차단이라 RETIRE_CANDIDATE이나 delete/list/pause는 차단 근거가 없고 authenticated EXECUTE가 남아 UNMAPPED로 유지했다. claim_routes는 grant 없는 구버전 잔존(현행 claim_kakao_routes)이라 RETIRE_CANDIDATE, can_read_* 정책 헬퍼는 grant가 있고 목표 Contract 대응만 없어 UNMAPPED다. v16_signup_source는 수집 제거 후 잔존+소비자 없음이라 RETIRE_CANDIDATE다. 행별 근거는 status_basis 참조.

## 불일치 유형별 집계

| 유형 | 항목 | P0 | P1 | P2 |
|---|---|---|---|---|
| TYPE_MISMATCH | 3 | 0 | 1 | 2 |
| REQUIRED_MISMATCH | 138 | 1 | 0 | 137 |
| NULLABILITY_MISMATCH | 5 | 0 | 0 | 5 |
| RESPONSE_MISMATCH | 275 | 0 | 1 | 274 |
| ERROR_MISMATCH | 6 | 0 | 1 | 5 |
| AUTH_MISMATCH | 44 | 2 | 3 | 39 |
| CLIENT_ONLY | 36 | 1 | 6 | 29 |
| SERVER_ONLY | 169 | 0 | 0 | 169 |
| UNKNOWN | 427 | 0 | 10 | 417 |

합계 1103항목(확인된 추출 아티팩트 3건 제외). 상세 목록·근거·후속 Task는 mismatches.md 참조.

## 주요 P0/P1 계약 문제

- **P0 PASS 게이트 위치**: 현행 `active()`는 identity+face+프로필+연령을 가입 게이트로 요구하나, D-04는 전화 가입 후 매칭 참여 전 PASS를 요구한다. PASS 미완료 등급(user)과 Formation 허용 범위(OD-03)가 계약에 없어 C-12/C-50 동결이 막힌다.
- **P0 전화 OTP 부재**: 현행 Auth는 이메일 OTP(F-03 모바일 폐기)뿐이고 D-05의 6자리 SMS OTP 계약(C-02/C-03)이 없다.
- **P0 단수 팀 가정**: 형성/매칭/알림 계약에 `team_id`/`invite_batch_id`가 없어 최대 4팀(D-03)을 식별할 수 없다. 팀원 선택(C-14), 내 팀 목록(C-51), 배치 관리(C-65)은 기존 계약 자체가 없다.
- **P1 응답 스키마 부재**: RPC 165행의 서버 응답을 확정할 수 없어 클라이언트 Zod가 사실상 정본이다. 핵심 도메인 10행은 P1로 분리했다.
- **P1 인증 경계 혼재**: Origin 게이트 3종이 서로 다르고(pilot-verification 부재 통과+env 단일 장애점, pilot-payments 정확 일치, FastAPI allowlist 1개), transit-refresh 워커 secret은 평문 비교이며, anon RPC 11개 함수(39행, 소비자 없는 행 포함 전수)는 내부 검사에만 게이트를 의존한다. v7_market--wait는 인증 검사 0건이나 무조건 raise로 차단돼 실위험이 낮다. reconcile_push_installation은 proof 없는 anon 조정이 가능하다.
- **P1 결제 계약 잔존**: pilot-payments 5행 + pilot_payment_* RPC 6행 + consent_and_pay/pay 등 RETIRE_CANDIDATE 57행 중 결제 계열이 포함된다. PortOne PASS와 공유하는 env(`PORTONE_API_SECRET`/`PORTONE_STORE_ID`)를 함께 지우면 PASS가 깨진다(03 §2).
- **P1 Expo Push 잔존**: push-dispatch와 등록 계약이 Expo 토큰 형식이라 APNs 직접 전환(D-12) 시 토큰 생명주기 전체를 재설계해야 한다.
- **P1 오류 계약 부재**: RPC 오류는 P0001 한국어 메시지가 사실상 전부이고(42501 18건은 클라이언트에서 폴백 처리), Edge/FastAPI 오류 본문 형식이 함수마다 다르다. 구조화 오류 코드(03 §4.1)가 없다.

## 미확인 사항 (UNKNOWN)

- 운영 DB 적용 상태, PostgREST 노출 설정, service_role 플랫폼 기본 권한: 마이그레이션 재생 결과와 실제 DB가 다를 수 있다.
- Supabase 대시보드 설정 일체(Auth provider, OTP 길이·만료·rate limit, redirect allowlist, MFA, 버킷/정책 운영 적용, verify_jwt 운영 값).
- 웹훅·워커 운영 등록 여부(PortOne, Apple 알림, verification-webhook 중계, content-ingest·cleanup 호출자, Vault 항목, Edge Secrets).
- 서버 응답 스키마 UNKNOWN 170행, 요청 필수 여부 UNKNOWN 필드를 포함한 계약 다수(mismatches.md UNKNOWN 절). 클라이언트 Zod 가정을 서버 사실로 쓰지 않았다.
- SERVER_ONLY 미사용 후보 102행의 운영 사용 여부, anon 표면의 rate-limit/열거 방어(TD-020).
- RLS 정책·Storage 정책·Realtime publication의 실제 인가 규칙(축 B/C 범위 밖).
- FastAPI EP-02/EP-03 운영 호출자와 배포 환경(production 불가 설정, Dockerfile 없음).

## Phase 2B 설계 주의사항

1. **등급 모델 먼저**: OD-03(PASS 전 Formation 허용 범위, 얼굴 게이트 포함 여부) 결정 없이는 Formation 계약 Auth를 동결할 수 없다. C-50 capability와 구조화 오류(PASS_REQUIRED 등)를 게이트 판정 단일 출처로 설계한다.
2. **team_id 스코핑**: 형성·매칭·알림·딥링크 계약 전부에 team_id(초대는 invite_batch_id)를 명시하고, 상한 4 검사는 팀 확정(C-14) 한 지점의 원자 검사로 단일화한다.
3. **응답 스키마 확정**: RPC UNKNOWN 165행은 계약 패키지 추출 전에 실행 캡처나 본문 정독으로 확정한다. 클라이언트 Zod를 그대로 정본으로 승격하면 서버 실제 응답과 어긋난 필드가 굳는다(RESPONSE_MISMATCH 후보 275항목 참조). CURRENT_MATCH 행도 필드 단위 검증 전에는 동결하지 않는다.
4. **디스패처 경계 명시**: action 문자열 디스패처 60개와 payload 값 라우팅(scope=pod 등)은 계약 패키지에서 액션별 스키마로 분리한다. 폐기 액션은 ACTION_RETIRED로 명시 거부한다(03 §4.1).
5. **인증 경계 통일**: Origin 게이트 3종과 워커 secret 비교 방식을 C-32(Bearer + 서버 인가)로 통일하고, anon 허용 액션만 분리해 rate-limit을 검증한다.
6. **결제/PASS 분리**: D-08 제외 시 PortOne PASS 공유 env를 보존한다. 크레딧 원장·예치·반환·몰수 규칙은 재사용한다.
7. **UNDECIDED 보조면**: F-37/F-44/F-46/F-47/F-50/F-53/F-55/F-56 연결 계약은 OD-06 결정 전 Baseline 포함 여부를 확정하지 않는다. C-45~C-49는 미포함이 기본값이다.
8. **웹 표면**: 웹 가입·체험·핸드오프(C-33/C-61/C-62)는 기존 계약이 없으므로 신설 설계가 필요하고, 웹 투표 허용은 OD-19 하위 결정(기본값: 가입·체험·초대까지)이다.

## 검증 결과

| 검사 | 결과 | 비고 |
|---|---|---|
| contracts.json 파싱 + contract_id 중복 0 | PASS | 584행 |
| 필수 필드 전 행 존재 | PASS | contract_id, transport, endpoint, action, request, response, errors, auth, server_evidence, client_evidence, feature_ids, target_contract_ids, status |
| consumers.json 파싱 + contract_id 전부 존재 | PASS | 파일 총 516건(유효 515 + 아티팩트 1), 미매칭 0건 |
| feature_ids가 01 문서에 실존 | PASS | F-01~F-63 |
| target_contract_ids가 03 문서에 실존 | PASS | C-01~C-71 |
| target-mapping.md에 모든 contract_id 등장 | PASS | 584개 |
| mismatches.md 생성 | PASS | 259048자 |
| anon 행 전수 = AUTH_MISMATCH anon 항목 수 | PASS | anon 39행/11함수 |
| 소비자 유효 건수(아티팩트 제외) | PASS | 유효 515건 + 추출 아티팩트 1건(CC-0445, excluded_from_counts) |
| 불일치 집계에서 확인된 아티팩트 제외 | PASS | 집계 1103항목 + 아티팩트 3건 |
| segment_overapprox/response_unknown/consumer_count 플래그 전 행 존재 | PASS | 세그먼트 과대근사 448행 |
| git diff --no-index --check /dev/null <파일> (신규 파일 5종 각각) + git status --porcelain | 별도 실행(최종 보고서 참조) | 산출물이 untracked 신규 파일이라 git diff --check로는 검사되지 않음. 지정 디렉터리 5종 외 변경 0건 확인 포함 |
