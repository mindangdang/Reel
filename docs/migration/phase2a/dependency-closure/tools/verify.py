#!/usr/bin/env python3
"""Independent verification of the A11 dependency-closure outputs.

Recomputes reachability from the A1 graph with a separate DFS (analyze.py
uses BFS) and checks the assertions required by Task 2A-09. Exits nonzero
on any failure. Does not import analyze.py.
"""
import json
import sys
from collections import Counter, defaultdict
from pathlib import Path

HERE = Path(__file__).resolve().parent
OUT = HERE.parent
PHASE2A = OUT.parent

PASS_PROTECTED = {
    "edge:pilot-verification", "external:portone-api",
    "rpc:public.pilot_identity(uuid, text, uuid, jsonb)",
    "table:app_private.v12_identity_attempts",
    "table:public.identity_verifications",
    "table:app_private.verified_contact_phones",
}


def load(path):
    with open(path, encoding="utf-8") as fh:
        return json.load(fh)


def main():
    objects = {o["id"]: o for o in
               load(PHASE2A / "db-graph" / "objects.json")["objects"]}
    edges = load(PHASE2A / "db-graph" / "edges.json")["edges"]
    roots_doc = load(OUT / "retained-roots.json")
    disp_doc = load(OUT / "object-disposition.json")
    disp_doc["objects"] = [r for shard in disp_doc["shards"]
                           for r in load(OUT / shard)["objects"]]
    excl_doc = load(OUT / "baseline-exclude.json")
    evid = load(OUT / "closure-evidence.json")

    failures = []

    def check(name, ok, detail=""):
        print(f"{'PASS' if ok else 'FAIL'} {name} {detail}".rstrip())
        if not ok:
            failures.append(name)

    # Graph integrity
    check("object ids unique", len(objects) == 10454, str(len(objects)))
    check("edge endpoints exist",
          all(e["source_id"] in objects and e["target_id"] in objects
              for e in edges), str(len(edges)))

    # Independent DFS closure from retained roots
    adj = defaultdict(set)
    for e in edges:
        if e["confidence"] != "UNKNOWN":
            adj[e["source_id"]].add(e["target_id"])
    roots = [r["object_id"] for r in roots_doc["roots"]]
    check("retained roots valid", all(r in objects for r in roots),
          str(len(roots)))
    reached, stack = set(), list(roots)
    while stack:
        node = stack.pop()
        if node not in reached:
            reached.add(node)
            stack.extend(adj[node] - reached)
    check("K size matches evidence", len(reached) == evid["sets"]["K"],
          f"dfs={len(reached)} evidence={evid['sets']['K']}")

    # Disposition completeness
    records = disp_doc["objects"]
    ids = [r["object_id"] for r in records]
    check("every object classified exactly once",
          len(ids) == len(set(ids)) == len(objects)
          and set(ids) == set(objects))
    counts = Counter(r["disposition"] for r in records)
    check("disposition counts sum to V",
          sum(counts.values()) == len(objects), dict(counts))
    check("dispositions in vocabulary",
          set(counts) <= {"KEEP", "MODIFY", "EXCLUDE", "UNKNOWN",
                          "UNDECIDED"})
    check("reachable flag matches DFS",
          all(r["reachable_from_retained_root"] == (r["object_id"] in reached)
              for r in records))

    exclude = {r["object_id"] for r in records
               if r["disposition"] == "EXCLUDE"}
    check("EXCLUDE disjoint from K", not (exclude & reached),
          str(len(exclude)))
    check("EXCLUDE unreachable from retained roots",
          all(r["object_id"] not in reached for r in records
              if r["disposition"] == "EXCLUDE"))
    check("EXCLUDE has removal basis",
          all(r["removal_ids"] or r["requirement_ids"] for r in records
              if r["disposition"] == "EXCLUDE"))
    retained_to_exclude = [e for e in edges
                           if e["confidence"] != "UNKNOWN"
                           and e["source_id"] in reached
                           and e["target_id"] in exclude]
    check("retained -> EXCLUDE edges = 0", not retained_to_exclude,
          str(len(retained_to_exclude)))
    check("PASS shared protection EXCLUDE = 0",
          not (exclude & PASS_PROTECTED))
    check("baseline-exclude.json matches disposition",
          {r["object_id"] for r in excl_doc["exclude"]} == exclude)

    # SCC: no SCC mixes EXCLUDE with retained members
    cycles = load(PHASE2A / "db-graph" / "cycles.json")["cycles"]
    mixed = [c for c in cycles
             if any(x in exclude for x in c)
             and any(x in reached for x in c)]
    check("mixed retained/EXCLUDE SCC = 0", not mixed,
          f"scc sizes={[len(c) for c in cycles]}")

    # Dependency paths are real edge chains from a retained root
    edge_pairs = {(e["source_id"], e["target_id"]) for e in edges
                  if e["confidence"] != "UNKNOWN"}
    bad_paths = 0
    for r in records:
        path = r["dependency_path"]
        if r["object_id"] in reached:
            if not path or path[-1] != r["object_id"] \
                    or path[0] not in roots:
                bad_paths += 1
            elif any((a, b) not in edge_pairs
                     for a, b in zip(path, path[1:])):
                bad_paths += 1
    check("dependency paths valid", bad_paths == 0, str(bad_paths))

    # Reference integrity of rule/removal ids
    check("removal ids well-formed",
          all(x.startswith("RM-") for r in records
              for x in r["removal_ids"]))

    if failures:
        print("FAILED:", ", ".join(failures))
        return 1
    print("ALL CHECKS PASSED")
    return 0


if __name__ == "__main__":
    sys.exit(main())
