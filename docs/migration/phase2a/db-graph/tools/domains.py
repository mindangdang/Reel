"""Seed domain membership from observed object names and structural ownership."""
from collections import defaultdict
import re

from model import definition

PATTERNS = {
    "Auth / Identity / Consent": r"auth|identity|verify|verification|consent|(^|[_.])terms|pass_|private_user_data|signup|sign.in|account|oauth",
    "Profile / Privacy": r"profile|privac|discovery_pref|contact_pref|location|interest|face_preview|mask",
    "Team Formation / Invitation": r"team_onboard|team_setup|invite|pair_linked|team_eligible|socialing_units|socialing_preferences|team_one_pending|friend_invite|socialing_partner",
    "Team Matching / Group": r"round|match|candidat|rematch|vote|socialing_units|socialing_preferences|v15_search|v15_activity_choices|v15_choose_pairs|group",
    "Chat / Media": r"chat|message|photo|media|moment|album|storage|shares",
    "Credit / Commitment / Check-in": r"credit|point|payment|ledger|deposit|refund|commitment|check.?in|attendance|forfeit|hold|appointment",
    "Notification": r"notif|push|reminder|installat|deliver|recipient",
    "Safety / Moderation": r"safety|moderation|abuse|block|report|sanction|restrict|unsafe",
    "AI": r"(^|[_.:/-])ai([_:/-]|$)|llm|inference|interpret|programs/draft|can_draft",
    "Web / Operations": r"pilot|admin|ops|health|audit|retention|metric|observ|release|cleanup|webhook|cron|publication|worker",
    "Legacy": r"legacy|_before_|recruitment|lightning|experience|social_story|v7_|v82_|retired|deprecated",
}
SURFACES = {"rpc", "edge", "endpoint", "client", "cron", "action"}
OWNERSHIP = {"relation_member", "relation_index", "object_grant", "column_sequence", "action_dispatcher"}
MIGRATIONS = "infrastructure/supabase/migrations/"
TEAM = [
    ("table:app_private.v15_team_onboarding_links", "202612150133_v15_team_onboarding.sql",
     r"unique\(first_member,second_member\)", "정렬한 구성원 쌍의 중복만 금지하는 관계 저장소."),
    ("index:app_private.v15_team_one_pending_invite", "202612150133_v15_team_onboarding.sql",
     r"create unique index v15_team_one_pending_invite", "발신자당 PENDING 초대 하나를 강제하는 부분 인덱스."),
    ("table:app_private.v172_team_setup", "202612170161_v172_preserve_friend_setup.sql",
     r"user_id uuid primary key", "사용자당 팀 설정 완료 표식 한 행."),
    ("table:app_private.socialing_units", "202612120109_socialing.sql",
     r"create table app_private\.socialing_units", "독립 UUID와 owner/partner를 가진 매칭 단위."),
    ("table:app_private.socialing_preferences", "202612120109_socialing.sql",
     r"primary key\(unit,uid\)", "팀 단위 ID 안에서 구성원별 조건을 저장하는 복합 키."),
    ("table:app_private.v15_round_teams", "202612150134_v15_round_matching.sql",
     r"primary key\(round,unit\)", "라운드 참여 키는 사용자 대신 매칭 단위."),
    ("index:app_private.v15_one_open_round", "202612150134_v15_round_matching.sql",
     r"create unique index v15_one_open_round", "매칭 단위별로 미해제 라운드 한 개를 제한."),
]


def domain_index(graph):
    tags = defaultdict(set)
    for identifier, obj in graph.objects.items():
        text = obj["dispatcher"] if obj["kind"] == "action" else identifier
        if obj["kind"] not in {"unknown", "grant", "default_grant"}:
            tags[identifier].update(domain for domain, pattern in PATTERNS.items() if re.search(pattern, text, re.I))
        if obj["kind"] == "endpoint":
            tags[identifier].add("AI")
    for edge in graph.edges.values():
        src, dst = edge["source_id"], edge["target_id"]
        if edge["dependency_type"] in OWNERSHIP:
            tags[dst].update(tags[src])
        if graph.objects[src]["kind"] == "client" and graph.objects[dst]["kind"] in SURFACES | {"table", "bucket"}:
            tags[src].update(tags[dst])
        if graph.objects[dst]["kind"] == "unknown":
            tags[dst].update(tags[src])
    result = {domain: {"objects": [], "entry_points": []} for domain in PATTERNS}
    result["Unclassified"] = {"objects": [], "entry_points": []}
    for identifier, obj in sorted(graph.objects.items()):
        obj["domains"] = sorted(tags[identifier] or {"Unclassified"})
        for domain in obj["domains"]:
            result[domain]["objects"].append(identifier)
            if obj["kind"] in SURFACES:
                result[domain]["entry_points"].append(identifier)
    team = []
    for identifier, path, pattern, observation in TEAM:
        if identifier not in graph.objects:
            raise ValueError(f"Missing multi-team evidence object: {identifier}")
        team.append({"id": identifier, "evidence": definition(MIGRATIONS + path, pattern), "observation": observation})
    return result, team
