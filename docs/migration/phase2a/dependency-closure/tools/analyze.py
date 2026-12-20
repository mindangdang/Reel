#!/usr/bin/env python3
"""Phase 2A Task 2A-09 (A11): dependency closure and baseline disposition.

Reads the A1 graph (db-graph), Wave 2 rule catalogs, and API contract
inventory; computes retained roots R, conservative closure K, UNKNOWN /
undecided protection U, shared protection P, and a per-object disposition
for every A1 object. Writes the JSON outputs next to this tool's parent
directory. Deterministic: same inputs -> same outputs.

Edge direction follows A1: consumer -> dependency, so forward reachability
is the dependency closure. UNKNOWN-confidence sentinel edges are not
traversed (same rule as db-graph/tools/reach.py); the unknown objects they
point at are protected in U instead.

EXCLUDE is only assigned when an object is outside K, U and P *and* an
official removal basis (04_REMOVAL_MANIFEST RM item and/or a RETIRED
feature in 01_PRODUCT_SPEC) covers it. Reachable-but-retired objects are
MODIFY with a decoupling blocker, never EXCLUDE, so the assertions
EXCLUDE n K = EXCLUDE n U = EXCLUDE n P = empty and
"retained -> EXCLUDE edges = 0" hold by construction and are re-checked
by tools/verify.py with an independent BFS.
"""
import json
import re
from collections import Counter, defaultdict, deque
from pathlib import Path

HERE = Path(__file__).resolve().parent
OUT = HERE.parent
PHASE2A = OUT.parent
BASELINE_SHA = "76634000f9487d924f5858693ce30cbfd9a3e724"
GRAPH_BASELINE_SHA = "066463895cd2b72727bcda9427504b68e09b0c8c"

# 01_PRODUCT_SPEC feature matrix (REQUIRED 45 / UNDECIDED 9 / RETIRED 9).
REQUIRED_FEATURES = {
    "F-01", "F-04", "F-05", "F-06", "F-07", "F-08", "F-10", "F-11", "F-12",
    "F-13", "F-14", "F-15", "F-16", "F-17", "F-18", "F-19", "F-20", "F-21",
    "F-22", "F-23", "F-24", "F-25", "F-27", "F-28", "F-30", "F-31", "F-33",
    "F-34", "F-35", "F-36", "F-38", "F-39", "F-40", "F-42", "F-43", "F-45",
    "F-48", "F-49", "F-51", "F-52", "F-59", "F-60", "F-61", "F-62", "F-63",
}
UNDECIDED_FEATURES = {"F-29", "F-37", "F-44", "F-46", "F-47", "F-50",
                      "F-53", "F-55", "F-56"}
RETIRED_FEATURES = {"F-02", "F-03", "F-09", "F-26", "F-32", "F-41",
                    "F-54", "F-57", "F-58"}

DOMAINS = ["auth", "team-matching", "credit-commitment", "chat-safety", "push"]

# Rule roots that mark a retirement boundary rather than a retained
# entrypoint. AUTH-056 (KEEP) lists external:portone-payments only to
# document the shared PortOne env; following its webhook_receiver edge
# would pull the whole payment Edge into the retained closure. The shared
# env itself is protected in P (see shared-dependencies.md).
BOUNDARY_MARKER_ROOTS = {
    "external:portone-payments": (
        "AUTH-056 shared-env boundary marker, not a retained entrypoint; "
        "PORTONE_API_SECRET/PORTONE_STORE_ID protection is recorded in P"),
}

# Retained entrypoints that Wave 2 rule roots miss (verified against
# api-contracts feature mapping and cron target functions).
SUPPLEMENTARY_ROOTS = {
    "cron:dongne-maintenance": ("F-38/F-39/F-40 group/meeting expiry and "
                                "deposit review; legacy model redesign", ["F-38", "F-39", "F-40"]),
    "cron:dongne-pilot-reminders": ("F-39/F-42/F-48 appointment/check-in "
                                    "reminders; deposit_due payment branch "
                                    "must be cut (RM-31)", ["F-39", "F-42", "F-48"]),
    "cron:dongne-activity-start-reminders": ("F-39/F-48 activity start "
                                             "reminders", ["F-39", "F-48"]),
    "rpc:public.group_preflight(jsonb)": ("F-34 group preflight", ["F-34"]),
    "rpc:public.invite_readiness(text, jsonb)": ("F-20 invite readiness",
                                                 ["F-20"]),
    "rpc:public.pilot_face_review(text, uuid, text)": ("F-10 operator face "
                                                       "review (C-05/C-36)",
                                                       ["F-10"]),
    "rpc:public.push_preview_preference()": ("F-48/F-60 push preview "
                                             "preference (C-44)", ["F-48", "F-60"]),
    "rpc:public.socialing_hold(text, jsonb)": ("F-40 credit hold (C-57)",
                                               ["F-40"]),
    "rpc:public.socialing_invite_preview(text)": ("F-20/F-63 web invite "
                                                  "landing preview (C-08)",
                                                  ["F-20", "F-63"]),
    "client:swift:OnboardingService": ("SwiftUI is the sole official mobile "
                                       "client (D-07); currently unconnected, "
                                       "server wiring is NEW_REQUIRED",
                                       ["F-01", "F-04"]),
}

# Entrypoints whose product scope is undecided: protected in U, disposition
# UNDECIDED, never EXCLUDE before the linked OD decision.
UNDECIDED_ROOTS = {
    "cron:dongne-ai-budget-retention": "OD-11 AI provider/implementation",
    "cron:dongne-experience-maintenance": "OD-06 F-46 program scope",
    "cron:dongne-experience-wishes": "OD-06 F-46 program scope",
    "cron:dongne-kakao-transit": "OD-06/OD-12 C-69 Kakao transit",
    "cron:dongne-recruitment-maintenance": "OD-06 F-56 legacy records",
    "cron:dongne-social-pods": "OD-06 F-46 social pods",
    "cron:social-story-retention": "OD-06 F-56 story records",
    "edge:transit-refresh": "OD-06/OD-12 C-69 Kakao transit",
    "external:kakao-mobility": "OD-06/OD-12 C-69 Kakao transit",
    "external:configured-remote-inference": "OD-11 AI provider",
    "external:local-llm-runtime": "OD-11 AI provider",
    "endpoint:GET /health": "OD-11 FastAPI retention (EP-01)",
    "endpoint:GET /api/v1/ai/status": "OD-11/RM-09 EP-02 owner approval",
    "endpoint:POST /api/v1/ai/chat": "OD-11/RM-09 EP-03 owner approval",
    "endpoint:POST /api/v1/ai/intents/interpret": "OD-11/RM-26 EP-04 C-35",
    "endpoint:POST /api/v1/ai/participants/interpret": "OD-11/RM-26 EP-05 C-35",
    "endpoint:POST /api/v1/ai/programs/draft": "OD-11/RM-26 EP-06 C-35",
    "rpc:public.activity_connections(text, jsonb)": "SAFETY-079/OD-06 auxiliary surface (F-45/F-46/F-52 mixed)",
    "rpc:public.social_pods(text, jsonb)": "OD-06 F-46 social pods (F-45/F-52 mixed)",
    "rpc:public.joint_experience(text, jsonb)": "OD-06 auxiliary experience surface",
    "rpc:public.socialing_feedback(text, jsonb)": "OD-06 auxiliary surface",
    "rpc:public.v7_relationship(text, jsonb)": "F-25 friend list on legacy v7 surface; OD-02/OD-12 redesign scope",
    "rpc:public.my_activity_facts(text, jsonb)": "OD-06 auxiliary surface",
    "rpc:public.claim_kakao_routes(uuid)": "OD-06/OD-12 C-69 Kakao transit",
    "rpc:public.kakao_route_current(uuid, uuid, uuid, uuid, uuid)": "OD-06/OD-12 C-69 Kakao transit",
    "rpc:public.store_kakao_route(uuid, uuid, uuid, uuid, integer, text, uuid)": "OD-06/OD-12 C-69 Kakao transit",
    "rpc:public.discovery_preferences(text, jsonb)": "F-29 deferred personal conditions (D-01/OD-01)",
    "rpc:public.universal_intent(text, jsonb)": "save/reactivate raise-blocked but list/pause/delete retained for existing records (F-56/OD-06); RM-17 covers only the client JsonRpc type",
    "function:app_private.universal_intent(text, jsonb)": "save/reactivate raise-blocked but list/pause/delete retained for existing records (F-56/OD-06)",
}

# Shared protection roots P: PASS-shared PortOne surface, auth/session
# boundary, storage/RLS policy surface, realtime publication, and the
# monolithic gate/dispatcher functions every retained domain couples to.
SHARED_ROOTS = {
    "edge:pilot-verification": "PortOne PASS + photo/face/identity-change Edge (C-04/C-37/C-64/C-70); RM-30/RM-32 protection list",
    "external:portone-api": "PortOne PASS API; shared env PORTONE_API_SECRET/PORTONE_STORE_ID must survive payment removal",
    "external:supabase-auth": "Supabase Auth boundary (D-05/D-11); Kakao/email provider removal must not cut Google/Apple/phone",
    "external:apple-jwks": "Apple server-notification signature verification (F-01/F-07)",
    "external:apple-notifications": "Apple server notifications webhook (registration UNKNOWN)",
    "external:monitoring-dsn": "shared Edge monitoring (_shared/pilot-monitoring.ts surgery only, RM-32)",
    "function:app_private.active(uuid)": "9-condition gate coupling 157 callers; decompose to C-50 capability, never exclude",
    "function:app_private.mock()": "mock-mode gate read across retained domains; production value UNKNOWN",
    "bucket:profile-photos": "private profile-photo bucket (C-37)",
    "bucket:group-moments": "private Moment bucket (F-36)",
    "bucket:group-memories": "private group-memory bucket (F-36/F-56 boundary)",
    "publication:supabase_realtime": "realtime publication for chat/policy revisions (F-35)",
    "schema:cron": "pg_cron schema provided with retained cron jobs",
}

# Official removal basis by exact object id: (removal_ids, feature_ids, why)
EXCLUDE_BASIS = {}
def _basis(ids, rm, feats, why):
    for oid in ids:
        EXCLUDE_BASIS[oid] = (rm, feats, why)

_basis(["rpc:public.claim_routes(uuid)"], ["RM-10", "RM-24"], [],
       "consumer not observed; superseded by claim_kakao_routes")
_basis(["rpc:public.guard_v16_group_push(jsonb)"], ["RM-10"], ["F-48"],
       "consumer not observed in product code (test consumer only)")
_basis(["rpc:public.socialing_pilot_metrics(jsonb)",
        "rpc:public.v15_pilot_metrics(jsonb)",
        "rpc:public.v16_pilot_metrics(jsonb)",
        "rpc:public.v16_departure_summary(date, date)",
        "rpc:public.v5_product_metrics(date)",
        "rpc:public.v7_market_metrics(date)"], ["RM-10"], [],
       "operator metrics RPC, consumer not observed; replacement is a "
       "2B/OD-22 design decision, definition extraction only if needed")
_basis(["function:app_private.v123_engagement_pilot(uuid[], timestamp with time zone, timestamp with time zone)",
        "function:app_private.v15_rematch_is_voluntary(uuid, uuid, timestamp with time zone)"],
       ["RM-11"], [], "unreferenced app_private function")
_basis(["table:app_private.legacy_group_invites",
        "table:app_private.lightning_venues"], ["RM-12"], ["F-57"],
       "unreferenced table")
_basis(["view:app_private.monthly_voluntary_reunions",
        "view:app_private.monthly_shared_participation",
        "view:app_private.monthly_activity_connection_metrics"],
       ["RM-13"], [], "operator metrics view, consumer not observed")
_basis(["edge:content-ingest", "edge:verification-webhook",
        "external:verification-relay"], ["RM-15"], [],
       "baseline EXCLUDE confirmed in RM-15; old-environment external "
       "registration remains UNKNOWN (separate approval)")
_basis(["edge:pilot-payments", "cron:dongne-pilot-payments",
        "external:portone-payments"], ["RM-30"], ["F-41"],
       "real-money payment Edge/cron/webhook (D-08); shared PASS env "
       "protected in P")
_basis(["rpc:public.pilot_payment_begin(uuid, uuid, integer, text, text, text)",
        "rpc:public.pilot_payment_cancel_ready(uuid, uuid)",
        "rpc:public.pilot_payment_claim()",
        "rpc:public.pilot_payment_finish(uuid, uuid)",
        "rpc:public.pilot_payment_lookup(uuid, uuid)",
        "rpc:public.pilot_payment_observe(uuid, text, text, timestamp with time zone, timestamp with time zone)"],
       ["RM-31"], ["F-41"], "payment schema RPC (D-08)")
_basis(["client:expo:lib/pilot-payment.ts"], ["RM-29"], ["F-41"],
       "payment frontend (D-08)")
_basis(["client:expo:features/social-profile/mock-accounts.ts"], [],
       ["F-02", "F-03"], "mock email/password accounts (AUTH-080 RETIRE)")
_basis(["rpc:public.group_experience_write(text, jsonb)"], ["RM-14", "RM-36"],
       ["F-57"], "retired group-experience writes blocked by migrations 152-155")
_basis(["function:app_private.v12_payment_maintenance()",
        "function:app_private.v12_admit_payment(app_private.v12_payments)"],
       ["RM-31"], ["F-41"], "payment-only function family (D-08)")

# Explicit protection overrides that beat the legacy-name heuristic.
PROTECT_UNDECIDED = {
    "function:app_private.story_jpeg(bytea)":
        "RM-11 explicitly excludes story_jpeg from removal candidates "
        "(intentional preservation comment); baseline retention is a "
        "2B decision",
}

# Reachable objects that are baseline-exclude targets only after a named
# decoupling step in 2B. They stay MODIFY here so no retained->EXCLUDE
# edge exists in the current graph.
DECOUPLING_BLOCKERS = {
    "table:app_private.v12_payments": (
        ["RM-31"], ["F-41"],
        "payment ledger reached from retained commitment functions "
        "(friend_commitment_before_socialing, socialing_select_plan, "
        "refund triggers); credit-only closure unproven (A7)"),
    "function:app_private.mock_identity_verification(uuid)": (
        [], ["F-08"], "mock PASS reached from onboarding dispatcher "
        "mock_identity branch (AUTH-054 RETIRE); branch removal required"),
    "rpc:public.push_claim_receipts(integer)": (
        ["RM-33"], ["F-48"], "Expo receipt polling reached from "
        "push-dispatch Edge; APNs sender redesign removes it (PUSH-050)"),
    "rpc:public.push_record_receipts(jsonb)": (
        ["RM-33"], ["F-48"], "Expo receipt recording reached from "
        "push-dispatch Edge; APNs sender redesign removes it (PUSH-033)"),
    "rpc:public.guard_v16_group_push(jsonb)": (
        ["RM-10"], ["F-48"], "RM-10 exclude candidate but root of "
        "UNDECIDED rule PUSH-026 (test consumer exists); owner/OD "
        "confirmation required before EXCLUDE"),
    "table:app_private.lightning_venues": (
        ["RM-12"], ["F-57"], "listed unreferenced in RM-12 but reachable "
        "in the A1 graph; reference must be cut or re-verified in 2B"),
}

# Retained-closure members whose scope is conditional on an open decision.
CONDITIONAL_MODIFY = {
    "external:kakao-mobility": "C-69 Kakao transit conditional on OD-06/OD-12 (AUTH-076 UNDECIDED)",
    "table:app_private.kakao_transit_consent": "C-69 Kakao transit conditional on OD-06/OD-12 (AUTH-076 UNDECIDED)",
    "function:app_private.transit_consented(uuid)": "C-69 Kakao transit conditional on OD-06/OD-12 (AUTH-076 UNDECIDED)",
}

LEGACY_NAME = re.compile(
    r"(^|_)(v5|v7|v82|lightning|experience|recruitment|market|story|stories)"
    r"(_|$)|_before_(pilot|activation|engagement|experience|friend|push|"
    r"socialing|workflow|v16)|_v(4|60|61|62|113|130)$")

CLIENT_UNDECIDED = re.compile(
    r"experience-programs|joint-experiences|recruitment|social-stories|"
    r"people-discovery|meeting-intents|market-experiments|"
    r"features/experiences|features/activities|content-operations|"
    r"meeting-proposals|features/meetings")
CLIENT_EXCLUDE = {
    "client:expo:features/lightning-meetings/LightningDetail.tsx":
        (["RM-14"], ["F-57"], "lightning meeting surface, retired writes"),
    "client:expo:features/lightning-meetings/api.ts":
        (["RM-14"], ["F-57"], "lightning meeting surface, retired writes"),
}


def load(path):
    with open(path, encoding="utf-8") as fh:
        return json.load(fh)


def bfs(roots, adj):
    """Multi-source BFS; returns (reached set, parent map root->...->node)."""
    parent = {}
    queue = deque()
    for root in sorted(roots):
        parent[root] = None
        queue.append(root)
    while queue:
        node = queue.popleft()
        for nxt in sorted(adj.get(node, ())):
            if nxt not in parent:
                parent[nxt] = node
                queue.append(nxt)
    return set(parent), parent


def path_to(parent, node):
    path = []
    while node is not None:
        path.append(node)
        node = parent[node]
    return list(reversed(path))


def main():
    graph = PHASE2A / "db-graph"
    objects = {o["id"]: o for o in load(graph / "objects.json")["objects"]}
    edges = load(graph / "edges.json")["edges"]
    unresolved = load(graph / "unresolved.json")["unresolved"]
    cycles = load(graph / "cycles.json")["cycles"]
    contracts = load(PHASE2A / "api-contracts" / "contracts.json")

    rules = {}
    rule_domain = {}
    for domain in DOMAINS:
        for rule in load(PHASE2A / domain / "rules.json"):
            rules[rule["rule_id"]] = rule
            rule_domain[rule["rule_id"]] = domain

    # --- graph integrity -------------------------------------------------
    assert len(objects) == 10454, len(objects)
    for edge in edges:
        assert edge["source_id"] in objects and edge["target_id"] in objects

    adj = defaultdict(set)          # conservative: all non-UNKNOWN edges
    adj_verified = defaultdict(set)
    radj = defaultdict(set)
    edge_evidence = {}
    for edge in edges:
        if edge["confidence"] == "UNKNOWN":
            continue
        adj[edge["source_id"]].add(edge["target_id"])
        radj[edge["target_id"]].add(edge["source_id"])
        if edge["confidence"] == "VERIFIED":
            adj_verified[edge["source_id"]].add(edge["target_id"])
        key = (edge["source_id"], edge["target_id"])
        edge_evidence.setdefault(key, []).append(
            {k: edge[k] for k in ("dependency_type", "confidence",
                                  "evidence_path", "evidence_lines")})

    # --- retained roots R ------------------------------------------------
    root_rules = defaultdict(list)   # object_id -> [(rule_id, disposition)]
    for domain in DOMAINS:
        for entry in load(PHASE2A / domain / "dependency-roots.json"):
            rule = rules[entry["rule_id"]]
            for oid in entry["root_ids"]:
                assert oid in objects, oid
                root_rules[oid].append((entry["rule_id"], rule["disposition"]))

    retained_roots = {}
    for oid, refs in root_rules.items():
        kept = [r for r, d in refs if d in ("KEEP", "MODIFY", "UNDECIDED")]
        if kept and oid not in BOUNDARY_MARKER_ROOTS:
            retained_roots[oid] = {
                "object_id": oid, "kind": objects[oid]["kind"],
                "source": "wave2-rule",
                "rule_ids": sorted(set(kept)),
                "rule_dispositions": sorted({d for r, d in refs
                                             if r in kept}),
                "requirement_ids": sorted({
                    x for r in kept for x in rules[r]["requirement_ids"]
                    if x.startswith("F-")}),
                "contract_ids": sorted({
                    x for r in kept for x in rules[r]["requirement_ids"]
                    if x.startswith("C-")}),
                "removal_ids": sorted({
                    x for r in kept for x in rules[r]["requirement_ids"]
                    if x.startswith("RM-")}),
                "open_decision_ids": sorted({
                    x for r in kept for x in rules[r]["open_decision_ids"]}),
                "reason": "root of KEEP/MODIFY/UNDECIDED Wave 2 rule(s)",
            }
    for oid, (reason, feats) in SUPPLEMENTARY_ROOTS.items():
        assert oid in objects, oid
        if oid not in retained_roots:
            retained_roots[oid] = {
                "object_id": oid, "kind": objects[oid]["kind"],
                "source": "supplementary-entrypoint", "rule_ids": [],
                "rule_dispositions": [], "requirement_ids": feats,
                "contract_ids": [], "removal_ids": [],
                "open_decision_ids": [], "reason": reason,
            }
    R = set(retained_roots)
    K, k_parent = bfs(R, adj)
    K_verified, _ = bfs(R, adj_verified)

    # --- protection sets U and P -----------------------------------------
    for oid in list(UNDECIDED_ROOTS) + list(SHARED_ROOTS) \
            + list(EXCLUDE_BASIS) + list(DECOUPLING_BLOCKERS) \
            + list(CONDITIONAL_MODIFY):
        assert oid in objects, f"curated object id not in graph: {oid}"
    undecided_roots = dict(UNDECIDED_ROOTS)
    # Surface RPCs whose contract features are undecided-only.
    by_endpoint = defaultdict(list)
    for contract in contracts:
        by_endpoint[contract["endpoint"]].append(contract)
    for oid, obj in objects.items():
        if obj["kind"] != "rpc" or oid in K:
            continue
        feats = set()
        for contract in by_endpoint.get(obj["name"], []):
            feats.update(contract["feature_ids"])
        if feats and feats <= UNDECIDED_FEATURES | RETIRED_FEATURES \
                and feats & UNDECIDED_FEATURES:
            undecided_roots.setdefault(
                oid, "undecided feature surface " + ",".join(sorted(feats)))
    U_closure, u_parent = bfs(set(undecided_roots), adj)
    unknown_objects = {oid for oid, o in objects.items()
                       if o["kind"] == "unknown"}
    # Official removal basis (RM-10 metrics etc.) beats the undecided
    # surface protection; reachability from retained roots still blocks
    # EXCLUDE via K.
    U = (U_closure | unknown_objects) - K - set(EXCLUDE_BASIS)

    shared_roots = dict(SHARED_ROOTS)
    P_closure, _ = bfs(set(shared_roots), adj)
    platform = {oid for oid, o in objects.items()
                if o.get("scope") == "platform"
                or oid.startswith(("index:cron.", "index:extensions.",
                                   "default_grant:postgres."))}
    P = (P_closure | platform) - K - U

    # --- rule/object annotations -----------------------------------------
    object_rules = defaultdict(list)
    for rule in rules.values():
        for oid in rule["object_ids"]:
            object_rules[oid].append(rule)

    def rule_fields(oid):
        refs = object_rules.get(oid, [])
        return {
            "rule_ids": sorted({r["rule_id"] for r in refs}),
            "requirement_ids": sorted({x for r in refs
                                       for x in r["requirement_ids"]
                                       if x.startswith("F-")}),
            "contract_ids": sorted({x for r in refs
                                    for x in r["requirement_ids"]
                                    if x.startswith("C-")}),
            "removal_ids": sorted({x for r in refs
                                   for x in r["requirement_ids"]
                                   if x.startswith("RM-")}),
        }

    def modify_reason(oid):
        """Why a retained object must change for the target contract."""
        obj = objects[oid]
        refs = object_rules.get(oid, [])
        reasons = []
        if any(r["disposition"] == "MODIFY" for r in refs):
            reasons.append("MODIFY rule(s): " + ",".join(sorted(
                r["rule_id"] for r in refs if r["disposition"] == "MODIFY")))
        if oid in CONDITIONAL_MODIFY:
            reasons.append(CONDITIONAL_MODIFY[oid])
        if oid in DECOUPLING_BLOCKERS:
            reasons.append("decoupling blocker: "
                           + DECOUPLING_BLOCKERS[oid][2])
        if obj["kind"] == "client":
            reasons.append("Expo client replaced by SwiftUI/web (D-07/D-09, "
                           "RM-27/RM-28)")
        if oid == "external:expo-push":
            reasons.append("Expo Push replaced by direct APNs (D-12, RM-33)")
        if oid == "edge:push-dispatch":
            reasons.append("sender rewritten for APNs; claim/fence/retry "
                           "ported (C-60, RM-16/RM-33)")
        if "Legacy" in (obj.get("domains") or []):
            reasons.append("legacy-generation object reachable from retained "
                           "roots; branch-level attribution absent in A1 "
                           "graph, prune during dispatcher redesign (RM-14)")
        return reasons

    # --- primary disposition ---------------------------------------------
    disposition = {}
    reason = {}
    protection = defaultdict(list)

    for oid, obj in objects.items():
        if oid in unknown_objects:
            disposition[oid] = "UNKNOWN"
            reason[oid] = ("unresolved reference sentinel; see "
                           "unresolved.md")
            protection[oid].append("U: unknown sentinel")
        elif oid in K:
            reasons = modify_reason(oid)
            disposition[oid] = "MODIFY" if reasons else "KEEP"
            reason[oid] = ("; ".join(reasons) if reasons else
                           "reachable from retained roots; no target-"
                           "contract change identified")
            if oid in P_closure:
                protection[oid].append("P: shared protection closure")
            if oid in platform:
                protection[oid].append("P: platform-provided")
        elif oid in EXCLUDE_BASIS and oid not in P:
            disposition[oid] = "EXCLUDE"
            reason[oid] = EXCLUDE_BASIS[oid][2]
        elif oid in PROTECT_UNDECIDED:
            disposition[oid] = "UNDECIDED"
            reason[oid] = PROTECT_UNDECIDED[oid]
            protection[oid].append("U: explicit RM-11 protection")
        elif oid in U:
            disposition[oid] = "UNDECIDED"
            reason[oid] = ("protected pending product decision: "
                           + undecided_roots.get(
                               oid, "reachable only from undecided "
                                    "entrypoints"))
            protection[oid].append("U: undecided/unknown protection")
        elif oid in P:
            disposition[oid] = "KEEP"
            reason[oid] = ("platform-provided by a new Supabase "
                           "environment; not baseline DDL"
                           if oid in platform else
                           "shared protection closure")
            protection[oid].append("P: shared/platform protection")

    # Remaining objects: EXCLUDE only with an official removal basis.
    for oid, obj in objects.items():
        if oid in disposition:
            continue
        if oid in EXCLUDE_BASIS:
            disposition[oid] = "EXCLUDE"
            reason[oid] = EXCLUDE_BASIS[oid][2]
        elif obj["kind"] == "client" and oid in CLIENT_EXCLUDE:
            disposition[oid] = "EXCLUDE"
            reason[oid] = CLIENT_EXCLUDE[oid][2]
        elif obj["kind"] == "client" and CLIENT_UNDECIDED.search(oid):
            disposition[oid] = "UNDECIDED"
            reason[oid] = "auxiliary surface pending OD-06 scope decision"
            protection[oid].append("U: undecided auxiliary surface")
        elif obj["kind"] == "client":
            disposition[oid] = "MODIFY"
            reason[oid] = ("Expo client replaced by SwiftUI/web "
                           "(D-07/D-09, RM-27/RM-28); not a baseline DB "
                           "object")
        elif obj["kind"] == "action":
            # Inherit from dispatcher (resolved below).
            disposition[oid] = None
        elif obj["kind"] in ("column", "constraint", "index", "grant",
                             "default_grant", "sequence", "trigger",
                             "rls_policy", "storage_policy",
                             "publication_member"):
            disposition[oid] = None  # inherit from owner (below)
        elif "Legacy" in (obj.get("domains") or []) or \
                LEGACY_NAME.search(obj["name"]):
            disposition[oid] = "EXCLUDE"
            reason[oid] = ("legacy-generation object unreachable from "
                           "retained, undecided and shared roots "
                           "(RM-14/RM-36)")
        else:
            disposition[oid] = "UNKNOWN"
            reason[oid] = ("unreachable from retained roots but no official "
                           "removal basis identified; protected pending "
                           "2B review")
            protection[oid].append("U: no removal basis")

    # Component/action inheritance from owner or dispatcher.
    owner = {}
    for edge in edges:
        if edge["dependency_type"] in ("relation_member", "relation_index",
                                       "object_grant",
                                       "schema_default_grant",
                                       "publication_member",
                                       "column_sequence"):
            # consumer(owner) -> component, except column -> sequence.
            if edge["dependency_type"] == "column_sequence":
                owner.setdefault(edge["target_id"], edge["source_id"])
            else:
                owner.setdefault(edge["target_id"], edge["source_id"])
    for oid, obj in objects.items():
        if obj["kind"] == "action":
            owner.setdefault(oid, obj.get("dispatcher"))

    def resolve(oid, seen=()):
        if disposition.get(oid):
            return disposition[oid]
        parent = owner.get(oid)
        if parent and parent in objects and parent not in seen:
            inherited = resolve(parent, seen + (oid,))
            if objects[oid]["kind"] == "action" and inherited == "KEEP":
                inherited = "MODIFY"
            disposition[oid] = inherited
            reason[oid] = f"component of {parent} ({inherited})"
            if inherited == "EXCLUDE":
                pass
            elif inherited in ("UNDECIDED", "UNKNOWN"):
                protection[oid].append("U: inherited from owner")
            return inherited
        disposition[oid] = "UNKNOWN"
        reason[oid] = "owner not identified in graph; protected"
        protection[oid].append("U: owner unknown")
        return "UNKNOWN"

    for oid in list(objects):
        if not disposition.get(oid):
            resolve(oid)

    # An inherited EXCLUDE is only valid outside K/U/P; components of an
    # excluded owner are unreachable by construction, but re-check.
    for oid in list(objects):
        if disposition[oid] == "EXCLUDE" and (oid in K or oid in U
                                             or oid in P):
            disposition[oid] = "MODIFY"
            reason[oid] += "; reachable/protected, decoupling required"
            protection[oid].append("decoupling blocker")

    exclude = {oid for oid, d in disposition.items() if d == "EXCLUDE"}

    # --- evidence records --------------------------------------------------
    def root_of(parent, node):
        path = path_to(parent, node)
        return path[0], path

    records = []
    for oid in sorted(objects):
        obj = objects[oid]
        fields = rule_fields(oid)
        removal = list(fields["removal_ids"])
        feats = list(fields["requirement_ids"])
        if oid in EXCLUDE_BASIS:
            removal = sorted(set(removal) | set(EXCLUDE_BASIS[oid][0]))
            feats = sorted(set(feats) | set(EXCLUDE_BASIS[oid][1]))
        if oid in CLIENT_EXCLUDE:
            removal = sorted(set(removal) | set(CLIENT_EXCLUDE[oid][0]))
            feats = sorted(set(feats) | set(CLIENT_EXCLUDE[oid][1]))
        if disposition[oid] == "EXCLUDE" and not removal and \
                ("Legacy" in (obj.get("domains") or [])
                 or LEGACY_NAME.search(obj["name"])):
            removal = ["RM-14", "RM-36"]
        if disposition[oid] == "EXCLUDE" and not removal:
            parent = owner.get(oid)
            if parent in EXCLUDE_BASIS:
                removal = sorted(set(removal)
                                 | set(EXCLUDE_BASIS[parent][0]))
                feats = sorted(set(feats) | set(EXCLUDE_BASIS[parent][1]))
        if oid in DECOUPLING_BLOCKERS:
            removal = sorted(set(removal)
                             | set(DECOUPLING_BLOCKERS[oid][0]))
            feats = sorted(set(feats) | set(DECOUPLING_BLOCKERS[oid][1]))
        if oid in K:
            root, path = root_of(k_parent, oid)
            root_ids, dep_path = [root], path
        elif oid in U_closure:
            root, path = root_of(u_parent, oid)
            root_ids, dep_path = [root], path
        else:
            root_ids, dep_path = [], []
        src = obj.get("definition_source") or {}
        records.append({
            "object_id": oid,
            "kind": obj["kind"],
            "scope": obj.get("scope"),
            "domains": obj.get("domains") or [],
            "disposition": disposition[oid],
            "reachable_from_retained_root": oid in K,
            "root_ids": root_ids,
            "dependency_path": dep_path,
            "rule_ids": fields["rule_ids"],
            "requirement_ids": feats,
            "contract_ids": fields["contract_ids"],
            "removal_ids": removal,
            "protection_reasons": sorted(set(protection[oid])),
            "source_refs": ([f"{src['path']}:{src['lines'][0]}-"
                             f"{src['lines'][1]}"] if src.get("path")
                            else []),
            "unresolved_refs": sorted(
                u["id"] for u in unresolved if u["source_id"] == oid),
            "reason": reason[oid],
        })

    counts = Counter(disposition.values())
    kind_counts = {}
    for oid, obj in objects.items():
        kind_counts.setdefault(obj["kind"], Counter())[disposition[oid]] += 1

    # --- write outputs -----------------------------------------------------
    def dump(name, payload, compact=False):
        with open(OUT / name, "w", encoding="utf-8") as fh:
            if compact:
                json.dump(payload, fh, ensure_ascii=False,
                          separators=(",", ":"))
            else:
                json.dump(payload, fh, ensure_ascii=False, indent=1,
                          sort_keys=False)
            fh.write("\n")

    dump("retained-roots.json", {
        "baseline_sha": BASELINE_SHA,
        "graph_baseline_sha": GRAPH_BASELINE_SHA,
        "root_count": len(R),
        "boundary_marker_roots_excluded": BOUNDARY_MARKER_ROOTS,
        "roots": [retained_roots[oid] for oid in sorted(R)],
        "new_required_rules": [
            {"rule_id": r["rule_id"], "domain": rule_domain[r["rule_id"]],
             "description": r["description"],
             "existing_object_ids": r["object_ids"],
             "requirement_ids": r["requirement_ids"],
             "open_decision_ids": r["open_decision_ids"]}
            for r in sorted(rules.values(), key=lambda x: x["rule_id"])
            if r["disposition"] == "NEW_REQUIRED"],
    })
    # Sharded so each file stays pushable through the GitHub MCP size
    # limit; object-disposition.json is the index.
    shard_size = 1500
    shards = []
    for i in range(0, len(records), shard_size):
        name = f"object-disposition-{i // shard_size + 1:02d}.json"
        dump(name, {"objects": records[i:i + shard_size]}, compact=True)
        shards.append(name)
    dump("object-disposition.json", {
        "baseline_sha": BASELINE_SHA,
        "graph_baseline_sha": GRAPH_BASELINE_SHA,
        "object_count": len(objects),
        "disposition_counts": dict(sorted(counts.items())),
        "shards": shards,
    })
    exclude_records = [r for r in records if r["disposition"] == "EXCLUDE"]
    dump("baseline-exclude.json", {
        "baseline_sha": BASELINE_SHA,
        "note": "EXCLUDE means omit from the new Clean Baseline; it is not "
                "approval to delete objects in the existing environment.",
        "exclude_count": len(exclude_records),
        "exclude": exclude_records,
        "exclude_after_decoupling": [
            {"object_id": oid, "removal_ids": rm, "requirement_ids": feats,
             "blocker": why,
             "incoming_from_retained": sorted(
                 s for s in radj[oid] if s in K)}
            for oid, (rm, feats, why) in sorted(DECOUPLING_BLOCKERS.items())
            if disposition[oid] != "EXCLUDE"],
    })
    dump("closure-evidence.json", {
        "baseline_sha": BASELINE_SHA,
        "graph_baseline_sha": GRAPH_BASELINE_SHA,
        "graph": {
            "objects": len(objects), "edges": len(edges),
            "edge_direction": "consumer -> dependency",
            "confidence_counts": dict(Counter(
                e["confidence"] for e in edges)),
            "unknown_edges_traversed": False,
            "scc_sizes": sorted((len(c) for c in cycles), reverse=True),
            "scc_members_in_K": [sum(1 for x in c if x in K)
                                 for c in cycles],
        },
        "sets": {
            "V": len(objects), "R": len(R), "K": len(K),
            "K_verified_only": len(K_verified),
            "U": len(U), "P": len(P),
            "U_roots": sorted(set(undecided_roots) - set(EXCLUDE_BASIS)),
            "P_roots": sorted(shared_roots),
            "platform_objects": len(platform),
            "exclude": len(exclude),
            "candidate_V_minus_KUP": len(set(objects) - K - U - P),
        },
        "disposition_counts": dict(sorted(counts.items())),
        "disposition_by_kind": {
            kind: dict(sorted(c.items()))
            for kind, c in sorted(kind_counts.items())},
        "retained_to_exclude_edges": sum(
            1 for e in edges if e["confidence"] != "UNKNOWN"
            and e["source_id"] in K and e["target_id"] in exclude),
        "exclude_intersections": {
            "K": len(exclude & K), "U": len(exclude & U),
            "P": len(exclude & P)},
        "unresolved": unresolved,
    })
    print(json.dumps({
        "V": len(objects), "R": len(R), "K": len(K),
        "K_verified": len(K_verified), "U": len(U), "P": len(P),
        "counts": dict(counts),
        "candidate": len(set(objects) - K - U - P),
    }, ensure_ascii=False))


if __name__ == "__main__":
    main()
