# 매칭 알고리즘

## 참가와 후보

1. start_team → 두 최신 confirm → WAITING. V15 기본 플래그는 OFF다. 10분마다 실행되는 friend group cron의 최종 batch는 먼저 기한이 지난 라운드 최대 50개를 닫고, V14 maintenance에서 만료/위험 신청을 정리하며 V15 search 없는 WAITING만 구 배치에 넘긴다. 유효하지 않은 재고려를 풀고 V15 라운드를 연다. 라운드 최소 간격 기본 10분, 응답 기한 24시간. TEAM-006/011/013.
2. search_ready는 paired·partner 존재, 활성·안전한 링크, WAITING, 미만료, available_at 도달, 양쪽 이용 가능, 지역 활성 venue, 현재 버전의 2+2 조건+활동 행 2개를 요구한다. 이용 가능은 ACTIVE/본인·얼굴·연령·프로필 적격과 제한 상태, 사진·지역, 거리 좌표 및 사용자 큐 비점유를 검사한다. 열린 라운드가 없는 팀을 (coalesce(last_offered, joined_at), joined_at, unit ID) 오름차순으로 가져온다. 기본 최대 512(2–1024).
3. 후보 팀 쌍은 ID a<b, district·purpose 일치, 팀별 교집합 일정 간 겹침, 이전 24시간 내 동일 unit 쌍 미제시가 전제다. 최종 v15_pair_fit(134:184–222)에 **NOT ARRAY[l.owner,l.partner] && ARRAY[r.owner,r.partner]**가 직접 있다. 공유 구성원 팀 쌍은 inputs가 비어 반환 복합값에 activity가 없으므로 후보에서 제외된다. score의 자기 자신 가드까지 내려갈 필요가 없다.
4. 구성원별 활동은 공백/구분기호·대소문자 정규화, 카탈로그/별칭 매핑 및 custom 키로 바뀐다. 각 팀의 전원 활동 교집합을 구하고 다시 두 팀 교집합을 구한다. 실행 활동은 공통 카탈로그 중 a의 선호 활동 우선, 그다음 ID순 1개. 공통 카탈로그가 없고 활동 행 전부 open_to_new일 때만 a의 선호 카탈로그 활동을 사용한다. custom/intent 키는 공통 활동에 포함될 수 있으나 실행 활동은 socialing_catalog에 있어야 한다. 선호 활동 선택 뒤 일정 불충분으로 탈락해도 두 번째 카탈로그 활동을 시도하지 않는다.
5. 네 개인 일정(tstzmultirange)을 교차하고 deadline+4h 이후, 서울 날짜 한 날 안에 활동 최소 분을 만족하는 범위만 남긴다. 날짜별 조각을 검사한 뒤 range_agg가 인접 조각을 합칠 수 있어 후보에는 자정을 넘는 구간도 표시될 수 있다. 배정이 첫 서울 날짜 범위로 자르고, 개별 시작시각 확정은 후속 약속 흐름이다. 개인 일정은 확정 요구의 팀 일정과 다르다. socialing_windows는 ISO 시각의 1–8개 구간을 받고, 각 시작이 현재+12시간부터 +30일 사이, 길이는 1–8시간인지 검사한다(109:89–110).
6. 팀 간 네 개인 조합 모두 fit이 필요하다. 차단(일반 및 인증 연락처/지인), DISMISSED 외 신고, 동일 사용자 제외는 안전 가드다. 개인 성별 허용의 상호 일치 및 relationship_intent(둘 다 NULL, 또는 1~5 차이 ≤1), 상호 연령 범위, 위치 거리 상한, 최근 7일 CLOSED 공동 오퍼도 필터다. 이 가운데 선호 필터와 재제시 운영 제한은 안전 적격성에서 분리한다. 배정 전과 카드 조회/투표 때도 재평가한다. TEAM-009/010/014.

V15 플래그 OFF는 새 시작·조건 확인·라운드 열기와 유료 재고려 동의를 막는다. 이미 열린 라운드의 카드 본문·투표·정산은 각자의 실시간 적격성을 검사하고 플래그를 직접 검사하지 않는다. 카드 응답의 enabled 값은 별도로 false일 수 있다. 134:159–171/262–266/508–524, 140:105–145/242–275/296–302/341–345, 162:65–70.

## 점수 및 제시 그래프

개인 쌍 입력은 연령·공통 관심사 개수(int), 거리 km(double precision), 같은 사용자 지역(boolean), 큐 설정/투영 및 예산(int)이다. score는 numeric으로 반환된다. 레거시 큐에서 연령 범위·거리·occupation을 읽으며 미등록 기본값은 19–99세, 15km, other. schedule은 양쪽 WEEKEND로 정규화되어 실제 일정 교집합과 독립이고 purpose는 unit 값(dating이면 friend)으로 투영된다.

개인 쌍 점수는 아래 여섯 항의 합이다. dmax는 양쪽 거리 상한의 최솟값이다.

| 가중치 | 정규화 항 |
| --- | --- |
| .25 | .8 × (1 − 거리/dmax) + .2 × 같은 사용자 지역 |
| .20 | .65 × (1 − min(나이 차이,20)/20) + .35 × 같은 occupation |
| .20 | min(공통 관심사 수/3,1) |
| .20 | 같은 schedule 슬롯 수/5 (투영 결과 1/5) |
| .10 | 같은 purpose (같은 팀 쌍 purpose라 상수) |
| .05 | 1 − min(예산 차이,50000)/50000 |

네 fit을 f₁…f₄라 하면 quality = .50·min(f) + .45·mean(f) − .05·stddev_pop(f) + .06·min(공통 활동 수,5). 후보 예산은 네 명 최저 상한이다. 원천 정의는 079:44–61, 110:1–29, 114:27–30/62–68, 134:184–222다. TEAM-010/014.

각 허용 간선의 wait는 오래 기다린 끝점의 대기 시간(시간 단위, 상한 168), supply는 greedy 제약을 적용하기 전 각 끝점의 적격 간선 차수다. fairness = wait + 1/supply(a) + 1/supply(b). 제시는 quality + .002·wait + .04/supply(a) + .04/supply(b) 내림차순, 이어서 두 끝점의 큐 순위 min/max 오름차순이다. 양 끝 차수 기본 3(1–5), 합칠 연결 성분 크기 기본 12(2–14)를 지키는 간선을 순서대로 넣는다. 제시 점수 정렬과 최종 배정 목적함수는 별개다. 카드 정렬은 시각과 후보 ID이며 후보 카드에 사진은 없다. live_windows는 원래 활동을 유지하는 현재 fit과 원래 제시 범위의 교집합만 반환한다. 제거된 카드를 같은 라운드에서 새 간선으로 보충하는 동작은 없고, 다음 라운드가 새 후보를 만든다. 스냅샷과 ID가 고정되면 정렬은 결정적이지만 새 후보 UUID/시각/행 및 정책값은 실행마다 달라질 수 있다. TEAM-013/014/024.

## 투표와 할당

round_choices는 선택 전체 배열(원소 최대 5개, UUID 정렬·중복 제거)을 받아 (round,unit,uid)로 upsert한다. 빈 배열이 전부 거절이다. 열린 마감 전 재제출할 수 있으며 별도 미제출 원복은 없다. 신청 cancel은 전체 팀 철회다. 같은 팀원에게 각 제출 여부·선택을 반환하며 상대 팀에 개인 선택을 제공하지 않는다.

최종 134:350–355의 U(r,T,e)는 현재 T의 owner/partner 소속 행 중 해당 round와 unit, submitted=true, rematch=false, e=ANY(choices)를 모두 만족하는 행이 **정확히 2개**일 때 참이다. 유일 키 덕분에 양 구성원이 각각 선택해야 한다. 종료 여부의 (submitted OR rematch) 응답 카운트와 합의식은 다르다. 현재 round_rematch는 닫힌 REVIEW_REQUIRED 경로로 보낸다. 140의 close_round는 기한 전이라도 아직 응답하지 않은 준비 팀이 없으면 종료하며, 팀마다 즉시 개별 배정하는 경로는 없다. TEAM-015/016/019.

성분별 미해제·준비 팀만 정렬한 후 양쪽 U가 참인 간선이 상호 선택이다. 그중 +4h live_windows가 있는 간선을 최종 최적화에 넣는다. 후보 ID 순으로 배열을 만들고 다음 완전 탐색을 수행한다. 134:233–254, 140:105–145.

~~~text
search(remaining, picked):
    if remaining is empty: emit picked
    otherwise:
        first = remaining[0]
        search(remaining − {first}, picked)
        for each eligible edge (first, peer) with peer in remaining:
            search(remaining − {first, peer}, picked appended with edge.id)

pick the first leaf ordered by:
    edge count DESC, sum(stored quality) DESC,
    sum(stored fairness) DESC, picked UUID array ASC
~~~

예를 들어 A–B, B–C, C–D 모두 상호 선택하고 quality가 1, 100, 1이면 A–B와 C–D를 배정한다. B–C 단독이 더 높은 점수라도 두 쌍이 한 쌍보다 우선한다. 세 팀 삼각형 ABC에서는 모두 상호 선택해도 하나만 배정한다. 동일 quality와 fairness라면 선택 배열 UUID가 가장 작은 간선이 승리하고 나머지 팀은 정상 응답·재고려 여부에 따라 후속 상태로 간다. 기존 DB 테스트가 네 팀 경로와 동일 개수 내 합산 quality 우선을 직접 검증한다. 세 팀 삼각형 tie는 식에서 계산한 예시다. [테스트 근거](test-mapping.md).

지정 간선은 UUID 순으로 생성한다. 준비가 달라지거나 슬롯을 잃어 null인 간선에 대해 같은 호출에서 최적화를 재실행하는 분기는 없다. 성공 시 가장 이른 유효 서울 날짜 범위로 제한하고 약속 마감은 min(배정 시각+기본 48h, 가장 이른 슬롯−2h)이다. match/2+2 문맥, 네 사용자 큐·오퍼, 양팀 수락을 저장하고 friend_match_ready가 검증 후 그룹을 열어야 한다. 열린 그룹이 없으면 예외로 모두 롤백한다. TEAM-017/018.

## 미배정과 재탐색

남은 팀은 준비 실패 → UNAVAILABLE, 두 응답 미완료 → NO_RESPONSE(신청 EXPIRED), 재고려 저장 성공 → REVIEW_REQUIRED, 그 외 UNASSIGNED 순이다. 재고려는 자신이 발급받은 어느 후보에도 만장일치가 없고, 위험한 상대가 하나도 없으며, 아직 배정되지 않은 상대 간선 중 상대 팀만 만장일치이고 현재 유효한 간선이 있는 경우다. 기한은 유효 윈도우 및 정책 rematch_period에 의해 제한된다. WAITING 상태에서 재고려 유효성을 잃으면 무료 대기로 돌아간다. 신청을 철회한 경우에는 자신의 선호 행이 삭제되어 재고려 동의로 진행할 수 없다. 저장된 재고려는 기한과 안전·상대 준비를 재평가하여 유효한 동안 두 구성원 모두의 새 신청을 막는다(140:58–76, 309–313, 365–373).

유료 재탐색은 두 구성원이 현재 quote와 동일한 비용·대기에 동의할 때만 각자 차감한다. 기본 20/40C, 24/72h, 사용자당 이동 7일 기본 2회 제한. 최종 146 quote는 두 사람의 최근 행을 합해 최초/후속 비용을 판정하고, 각 사람별 최신 순위가 rematch_limit인 행의 만료 중 최댓값을 limitUntil로 쓴다. 동의 API는 최종 162에서 양쪽 위치·매칭 자격을 다시 검사한다. 기존 검색 철회·재신청으로 남은 유료 대기를 피할 수 없다. TEAM-019–023.
