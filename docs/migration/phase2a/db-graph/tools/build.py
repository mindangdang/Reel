"""Build deterministic Phase 2A inventory, dependency graph and audit comparison."""
import argparse
from collections import Counter, defaultdict
import json
from pathlib import Path
import re

from pglast import parse_sql

from domains import domain_index
from integrations import add_edge_functions, analyze_integrations, repo_paths
from model import BASE, HERE, SHA, catalog_graph, collect, git, load_snapshot, source
from reach import components
from sql_refs import Resolver, analyze_sql, type_name

AUDIT = "docs/migration/02_CODEBASE_AUDIT.md"


def audit_sets():
    text = source(AUDIT)
    parts = re.split(r"^### 부록 ([C-F])\.", text, flags=re.M)
    sections = {letter: block for letter, block in zip(parts[1::2], parts[2::2], strict=True)}
    result = defaultdict(set)
    for letter in sections:
        for match in re.finditer(r"^\| `([^`]+)` \| ([^|]*)\|", sections[letter], re.M):
            name, next_cell = match.groups()
            if letter == "C":
                result["table"].add("table:" + name)
            elif letter == "D":
                args = next_cell.strip()
                statement = parse_sql(f"create function dummy({'' if args == '—' else args}) returns void language sql as 'select 1'")[0].stmt
                types = ", ".join(type_name(p.argType) for p in statement.parameters or ())
                result["rpc"].add(f"rpc:public.{name}({types})")
            elif letter == "E":
                result["trigger"].add("trigger:" + next_cell.strip().strip("`") + "." + name)
            else:
                result["cron"].add("cron:" + name)
    if {key: len(value) for key, value in result.items()} != {"table":222, "rpc":129, "trigger":80, "cron":18}:
        raise ValueError("Historical appendix extraction did not match published counts")
    result["bucket"] = {"bucket:" + name for name in ("profile-photos", "group-memories", "group-moments")}
    edge_section = text.split("### 5.3", 1)[1].split("### 5.4", 1)[0]
    result["edge"] = {"edge:" + name for name in re.findall(r"^\| `([\w-]+)` \|", edge_section, re.M)}
    return result


def audit(graph, migrations, history):
    expected = audit_sets()
    actual = defaultdict(set)
    for obj in graph.objects.values():
        kind, identifier = obj["kind"], obj["id"]
        if kind in {"table", "function", "trigger"} and obj["schema"] not in {"app_private", "public"}:
            continue
        if kind == "function" and obj["schema"] != "app_private":
            continue
        actual[kind].add(identifier)
    if expected.keys() - actual.keys():
        raise ValueError("Major audited object kind missing")
    result = {}
    for kind, count in {"migration":169, "table":222, "rpc":129, "function":565, "trigger":80, "cron":18,
                        "bucket":3, "edge":9, "view":3, "rls_and_storage_policy":9, "index":129,
                        "extension":3}.items():
        if kind == "migration":
            ids = set(migrations)
        elif kind == "rls_and_storage_policy":
            ids = actual["rls_policy"] | actual["storage_policy"]
        elif kind == "index":
            ids = {o["id"] for o in graph.objects.values() if o["kind"] == kind and
                   o["schema"] in {"app_private", "public"} and not o["details"]["constraint_backing"]}
        elif kind == "extension":
            ddl = "\n".join(source(path) for path in migrations)
            extensions = re.findall(r"create extension (?:if not exists )?([a-z_]+)", ddl, re.I)
            ids = {o["id"] for o in graph.objects.values() if o["kind"] == kind and o["name"] in extensions}
        else:
            ids = actual[kind]
        result[kind] = dict(audit_count=count, replay_count=len(ids), difference=len(ids)-count, ids=sorted(ids))
        if kind in expected:
            result[kind].update(added=sorted(ids - expected[kind]), missing=sorted(expected[kind] - ids))
        if kind == "index":
            result[kind]["constraint_backed_ids"] = sorted(
                o["id"] for o in graph.objects.values() if o["kind"] == "index" and
                o["schema"] in {"app_private", "public"} and o["details"]["constraint_backing"])
            result[kind]["dropped_ids"] = sorted(
                identifier for identifier, events in history.items()
                if identifier.startswith(("index:public.", "index:app_private."))
                and events[-1]["op"] == "drop")
            result[kind]["create_index_statements"] = [
                {"path": path, "lines": item["lines"]}
                for path, items in migrations.items() for item in items if item["statement"] == "IndexStmt"]
    return result


def write_json(out, name, data, array_key=None):
    # One object per line keeps large generated arrays reviewable.
    with (out / (name + ".json")).open("w") as handle:
        handle.write('{"baseline_sha": ' + json.dumps(SHA))
        for key, value in data.items():
            handle.write(",\n" + json.dumps(key) + ": ")
            if key == array_key:
                handle.write("[\n" + ",\n".join(json.dumps(row, ensure_ascii=False, sort_keys=True) for row in value) + "\n]")
            else:
                handle.write(json.dumps(value, ensure_ascii=False, sort_keys=True, indent=2))
        handle.write("\n}\n")


def build(snapshot, output):
    rows, dependencies, symbols, relations, type_symbols, migrations, history, bodies, server_version = collect(load_snapshot(snapshot))
    expected_paths = git("ls-tree", "-r", "--name-only", SHA, "--", BASE["migration_path"]).splitlines()
    if list(migrations) != sorted(path for path in expected_paths if path.endswith(".sql")):
        raise ValueError("Replay migration paths or execution order do not match baseline")
    graph, sql_bodies = catalog_graph(rows, dependencies, history, bodies)
    paths = repo_paths()
    roots = add_edge_functions(graph, paths)
    analyze_sql(Resolver(graph, symbols, relations, type_symbols), sql_bodies)
    analyze_integrations(graph, paths, roots)
    incoming = {edge["target_id"] for edge in graph.edges.values() if edge["confidence"] != "UNKNOWN"}
    for obj in list(graph.objects.values()):
        if obj["kind"] in {"table", "rpc", "function", "view", "materialized_view", "edge", "endpoint", "cron"} and obj["id"] not in incoming:
            if obj.get("scope") != "platform":
                graph.unknown(obj["id"], "consumer_not_observed", "upstream consumer absent in scanned sources")
    domains, multi_team = domain_index(graph)
    comparison = audit(graph, migrations, history)
    edges = [graph.edges[key] for key in sorted(graph.edges)]
    objects = [graph.objects[key] for key in sorted(graph.objects)]
    issues = [graph.unresolved[key] for key in sorted(graph.unresolved)]
    cycles = components(set(graph.objects), [(e["source_id"], e["target_id"]) for e in edges if e["confidence"] != "UNKNOWN"])
    definite_cycles = components(set(graph.objects), [(e["source_id"], e["target_id"]) for e in edges if e["confidence"] == "VERIFIED"])
    output.mkdir(parents=True, exist_ok=True)
    write_json(output, "objects", {"objects": objects}, "objects")
    write_json(output, "edges", {"edges": edges}, "edges")
    write_json(output, "unresolved", {"unresolved": issues}, "unresolved")
    write_json(output, "domain-index", {"domains": domains, "multi_team": multi_team})
    write_json(output, "migration-history", {"server_version_num": server_version, "migration_dynamic_sql": [
        {"path": path, "lines": item["lines"], "resolution": "VERIFIED_EFFECT_BY_REPLAY"}
        for path, items in migrations.items() for item in items if item.get("has_dynamic_sql")
    ], "migrations": [
        {"path": path, "statements": statements} for path, statements in migrations.items()
    ], "objects": [{"id": identifier, "events": events} for identifier, events in sorted(history.items())]},
        "objects")
    write_json(output, "schema-audit", {"comparison": comparison})
    write_json(output, "cycles", {"cycles": cycles, "verified_only": definite_cycles})
    summary = dict(objects=Counter(o["kind"] for o in objects), edges=Counter(e["dependency_type"] for e in edges),
                   confidence=Counter(e["confidence"] for e in edges), unknown=Counter(i["category"] for i in issues),
                   total_objects=len(objects), total_edges=len(edges), migrations=len(migrations),
                   cycles=len(cycles), largest_cycle=max(map(len, cycles), default=0),
                   verified_cycles=len(definite_cycles), postgres=server_version)
    write_json(output, "summary", summary)
    print(json.dumps(summary, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("snapshot", type=Path)
    parser.add_argument("--out", type=Path, default=HERE.parent)
    args = parser.parse_args()
    build(args.snapshot, args.out)
