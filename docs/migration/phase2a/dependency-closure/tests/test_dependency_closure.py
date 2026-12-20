"""Assertions for the A11 dependency-closure outputs (Task 2A-09).

Run with: python3 -m pytest docs/migration/phase2a/dependency-closure/tests
or directly: python3 docs/migration/phase2a/dependency-closure/tests/test_dependency_closure.py
"""
import json
import subprocess
import sys
from collections import defaultdict
from pathlib import Path

OUT = Path(__file__).resolve().parent.parent
PHASE2A = OUT.parent


def load(path):
    with open(path, encoding="utf-8") as fh:
        return json.load(fh)


def _data():
    objects = {o["id"]: o for o in
               load(PHASE2A / "db-graph" / "objects.json")["objects"]}
    edges = load(PHASE2A / "db-graph" / "edges.json")["edges"]
    index = load(OUT / "object-disposition.json")
    records = [r for shard in index["shards"]
               for r in load(OUT / shard)["objects"]]
    roots = [r["object_id"]
             for r in load(OUT / "retained-roots.json")["roots"]]
    adj = defaultdict(set)
    for e in edges:
        if e["confidence"] != "UNKNOWN":
            adj[e["source_id"]].add(e["target_id"])
    reached, stack = set(), list(roots)
    while stack:
        node = stack.pop()
        if node not in reached:
            reached.add(node)
            stack.extend(adj[node] - reached)
    return objects, edges, records, roots, reached


def test_every_object_classified_once():
    objects, _, records, _, _ = _data()
    ids = [r["object_id"] for r in records]
    assert len(ids) == len(set(ids)) == len(objects)
    assert set(ids) == set(objects)


def test_exclude_disjoint_from_retained_closure():
    _, edges, records, _, reached = _data()
    exclude = {r["object_id"] for r in records
               if r["disposition"] == "EXCLUDE"}
    assert not (exclude & reached)
    assert not [e for e in edges if e["confidence"] != "UNKNOWN"
                and e["source_id"] in reached
                and e["target_id"] in exclude]


def test_exclude_has_removal_basis():
    _, _, records, _, _ = _data()
    for r in records:
        if r["disposition"] == "EXCLUDE":
            assert r["removal_ids"] or r["requirement_ids"], r["object_id"]


def test_pass_shared_protection_not_excluded():
    _, _, records, _, _ = _data()
    protected = {"edge:pilot-verification", "external:portone-api",
                 "table:app_private.v12_identity_attempts",
                 "table:public.identity_verifications",
                 "table:app_private.verified_contact_phones"}
    assert not {r["object_id"] for r in records
                if r["disposition"] == "EXCLUDE"} & protected


def test_verify_tool_passes():
    result = subprocess.run(
        [sys.executable, str(OUT / "tools" / "verify.py")],
        capture_output=True, text=True)
    assert result.returncode == 0, result.stdout + result.stderr


if __name__ == "__main__":
    for name, fn in sorted(globals().items()):
        if name.startswith("test_"):
            fn()
            print("PASS", name)
