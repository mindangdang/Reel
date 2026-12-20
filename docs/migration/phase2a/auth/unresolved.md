# UNKNOWN · OD · 후속 확인 (2A-02)

> 기준선 `77a5fef`. 확인되지 않은 동작은 UNKNOWN으로 기록하고 임의로 확정하지 않았다.
> 미결정 정책은 관련 OD에 연결했다.

## 1. UNKNOWN (운영 상태·미확인 소비자)

| # | 항목 | 관련 규칙 | 해소 방법 |
|---|---|---|---|
| U-01 | Supabase 대시보드의 공급자 활성화 상태(Google/Apple/Kakao), 이메일 가입·익명 로그인 허용 여부, 자동 계정 연결 정책, 세션 수명/refresh 회전, Google skip-nonce 토글, redirect allowlist 실제 등록값. 로컬 `config.toml`은 운영 근거가 아님 | AUTH-005/008/012/015/017/034 | OWNER_ACTION: 대시보드 인증 설정 스냅샷 확보 |
| U-02 | 실환경(스테이징/운영) Edge env 설정 여부(PortOne 3종, 웹 origin), `v12_settings` 스위치·policy_version 값, runtime.environment/mock 값, PortOne 계약·채널 상태 | AUTH-051/055 | OWNER_ACTION: PortOne PASS 계약·채널 생성, env 등록, TEST 채널 스테이징 검증 (기존 V17.3_OWNER_ACTIONS 항목 유지) |
| U-03 | Apple refresh token 보유 주체(Supabase 보유 여부)와 .p8 키 보관 상태 | AUTH-032 | OWNER_ACTION: Apple revoke 구현 결정 시 확인 |
| U-04 | iamport CSP 호스트 3종의 PASS 흐름 필요 여부. 위치는 `scripts/build-pilot-web.mjs:11-14,73-90`로 확정 | AUTH-056 | 실여정 검증 전 보호 유지 |
| U-05 | RLS 정책의 `active()` 간접 의존 전수 (A1 function_call edges 범위 밖) | AUTH-057 | Phase 2B 권한 모델 설계 시 정책 축 전수 |
| U-06 | 권한표 대표 진입점 외 하위 액션의 게이트 편차 (전수 RPC 검사 미실시) | state-transitions §3 | 2B에서 액션별 게이트 재배치 시 전수 대조 |
| U-07 | 정책 버전 등록 절차(누가·어떻게 `v12_settings`를 갱신하는지) — 등록 RPC/운영 UI 없음 | AUTH-063 | C-66 설계에 등록 운영 절차 포함 |
| U-08 | 기존 kakao/email 계정 수와 Strategy A(OD-23 기각) 시 로그인 경로 상실 영향 | AUTH-011/012 | OD-23 결정에 종속 |
| U-09 | 계정 삭제 유예 중 전화 다이제스트 유지/삭제 시점과 재가입 허용 시점 | AUTH-045/074 | OD-14 삭제 정책과 함께 확정 |
| U-10 | 미성년 판정 후 성인이 된 뒤 같은 계정 재시도 통과가 의도인지 | AUTH-044 | OD-03 |
| U-11 | A1 인덱스 기준선(`0664638`)과 본 기준선(`77a5fef`) 차이로 인한 `active()` 호출자 총수 오차 가능성. 코드 diff상 인증 객체 동일함을 확인했으나 집계 자체는 인덱스 기준 STATIC | AUTH-057 | 2B 재배치 시 재집계 |

## 2. OD 연결 (미결정 정책)

| OD | 남은 결정 | 관련 규칙 | 결정 시점 |
|---|---|---|---|
| OD-03 본인인증 보증 | PASS 전 허용 범위(프로필/초대/수락/선택/팀 조건 초안 각각), 얼굴 게이트 등급 포함 여부와 PASS 순서, 미성년 판정 후 계정 상태, 팀원별 PASS 정책, 성별 출처·잠금, PASS 중복 계정 기준(전화 다이제스트 vs CI/DI), PASS 번호 불일치 처리(OD-05 연동) | AUTH-013/019/023/025~028/038/044/045/048/050/057~059/061/062/066/075 | Phase 2B (Phase 3/5 차단) |
| OD-05 로그인/OTP | SMS 공급자 계약·비용·남용 제한, 전화번호 변경/계정 복구 모델(운영자 승인 창 유지 여부), PASS 번호 불일치 처리 | AUTH-013/015/039/045/047/048/062 | SMS 공급자 Phase 3 전 |
| OD-14 데이터 보존 | 삭제 cascade 범위, 유예·취소·실행 정책, 동의 기록 보존/삭제, 약관·개인정보 동의 철회 경로 신설 여부 | AUTH-073/074 | 삭제 정책 기초 Phase 3 전 |
| OD-19 웹 범위 | 웹 가입 인증 수단(웹 이메일 OTP 포함), 웹에서 PASS 완료 허용 여부, 웹 투표 허용 | AUTH-006/007/012/051/052 | Phase 2B |
| OD-23 Clean Baseline | 채택 여부. 채택 시 `contact_secret`·다이제스트·identity_verifications 승계 여부, EXCLUDE 처리. 기각 시 전진 마이그레이션 검증 복귀 | AUTH-005/014/049/054/074 | Phase 2A 종료 (2A-11), Phase 2B/2C 차단 |
| OD-07 프로필 확장 | 성별 등 프로필 항목 스키마·공개 범위 (가입 확정 검증과 연동) | AUTH-026 | Phase 2B |
| OD-11 AI 공급자 | FastAPI 존폐 (인증 경계 AUTH-021의 처분이 조건부) | AUTH-021 | Phase 2B 포함 여부 |
| OD-13 사진 보존/동의 | 공개 범위 동의 단위·사진 보존 | AUTH-071/072/077 | Phase 3 전 기초 |
| OD-06/OD-12 보조면·레거시 | Kakao 교통 동의 존폐 (C-69) | AUTH-076 | Phase 2B 전 |
| OD-18 배포 | Android Apple 브라우저 흐름 존폐 (Swift 전환 연동) | AUTH-010 | 프로비저닝 단계 |
| OD-01 매칭 안전 | 팀 조건 모델 변경 시 공개 동의 주체·단위 재정의 | AUTH-071 | Phase 2B 계약 동결 전 |
| OD-17 UI 정본 | RESOLVED. Swift 동의 항목 체계가 기준, 서버 기록이 따라가야 함 | AUTH-033/070 | 확정됨 |

OD에 연결되지 않은 설계 결정 필요 항목: 재동의 게이트의 전역 적용 범위(AUTH-068),
제한 계정의 잔액 조회·기존 그룹 접근 범위(state-transitions TO-BE 표) — OD-03 결정 시 함께
확정할 것을 OWNER_ACTION으로 제안한다.

## 3. OWNER_ACTION

1. Supabase 대시보드 인증 설정 스냅샷 확보 (U-01 해소).
2. PortOne PASS 계약·채널 생성, Edge env 등록, TEST 채널 스테이징 검증 (U-02).
3. Apple .p8 키 보관·revoke 구현 결정, C-23 범위에 명시 (AUTH-032).
4. SMS 공급자 계약·비용·남용 제한 결정 (OD-05).
5. 탈퇴 파기 기한·유예·취소 정책 확정 (OD-14, AUTH-074).
6. OD-03 결정 시 재동의 게이트 전역 적용 범위와 제한 계정 접근 범위를 함께 확정.
7. 정책 버전 등록 운영 절차를 C-66 설계에 포함 (U-07).
8. OD-23 Clean Baseline 채택 여부 결정 (2A-11).

## 4. 후속 확인 (Phase 2B 입력)

- `active()` 호출자 157개의 등급별 게이트 재배치표 작성 시 RLS 정책 간접 의존 전수(U-05)와
  하위 액션 게이트 편차(U-06)를 함께 대조할 것.
- C-50 capability의 부족 항목 목록은 `active()` 9조건 분해(state-transitions §2)를 입력으로 삼을 것.
- KEEP 규칙 22건은 재사용 후보이며, 실제 재사용 승인 전 관련 테스트 검증이 필요하다
  (현재 PASS 근거는 3건뿐, [test-mapping.md](test-mapping.md)).
