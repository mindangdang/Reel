"""Graph storage, immutable Git sources, and migration provenance."""
from collections import defaultdict
from functools import cache
import hashlib
import json
from pathlib import Path
import re
import subprocess

from pglast import ast, parse_sql

HERE = Path(__file__).resolve().parent
BASE = json.loads((HERE.parent / "baseline.json").read_text())
SHA = BASE["baseline_sha"]
REPO = HERE.parents[4]
CATALOG = "docs/migration/phase2a/db-graph/tools/catalog.sql"
LOCK = "infrastructure/supabase/supabase.lock"


def git(*args):
    return subprocess.check_output(["git", "-C", str(REPO), *args], text=True)


@cache
def source(path):
    return git("show", f"{SHA}:{path}")


def line_at(text, position):
    return text.count("\n", 0, max(0, position)) + 1


def evidence(path, first, last=None):
    return {"path": path, "lines": [first, last or first]}


def definition(path, pattern):
    text = source(path)
    match = re.search(pattern, text, re.I | re.M)
    if match is None:
        raise ValueError(f"Evidence pattern missing in {path}: {pattern}")
    return evidence(path, line_at(text, match.start()), line_at(text, match.end()))


def walk(node):
    if isinstance(node, ast.Node):
        yield node
        for slot in node:
            yield from walk(getattr(node, slot))
    elif isinstance(node, (tuple, list)):
        for item in node:
            yield from walk(item)


def names(nodes):
    return tuple(node.sval for node in (nodes or ()))


class Graph:
    def __init__(self):
        self.objects = {}
        self.edges = {}
        self.unresolved = {}

    def add(self, identifier, kind, location, *, schema=None, name=None, signature=None,
            status="STATIC", **metadata):
        item = dict(id=identifier, kind=kind, schema=schema, name=name or identifier.split(":", 1)[1],
                    signature=signature, definition_source=location, status=status,
                    domains=[], **metadata)
        if identifier in self.objects:
            raise ValueError(f"Duplicate object ID: {identifier}")
        self.objects[identifier] = item
        return identifier

    def edge(self, src, dst, kind, confidence, location=None, **metadata):
        if src not in self.objects or dst not in self.objects:
            raise ValueError(f"Dangling graph edge: {src} → {dst}")
        location = location or self.objects[src]["definition_source"]
        lines = location["lines"]
        key = (src, dst, kind, location["path"], *lines)
        self.edges[key] = dict(source_id=src, target_id=dst, dependency_type=kind,
                               evidence_path=location["path"], evidence_lines=lines,
                               confidence=confidence, **metadata)

    def unknown(self, src, code, symbol, location=None, candidates=()):
        location = location or self.objects[src]["definition_source"]
        identity = [src, code, symbol, location, sorted(set(candidates))]
        identifier = "unknown:" + hashlib.sha256(json.dumps(identity).encode()).hexdigest()[:20]
        if identifier in self.unresolved:
            return
        self.unresolved[identifier] = dict(id=identifier, source_id=src, category=code, symbol=symbol,
                                           evidence_path=location["path"], evidence_lines=location["lines"],
                                           candidates=identity[-1], confidence="UNKNOWN")
        self.add(identifier, "unknown", location, name=symbol, status="UNKNOWN")
        self.edge(src, identifier, code, "UNKNOWN", location)


def statements(path):
    text = source(path)
    for raw in parse_sql(text):
        start = raw.stmt_location
        end = start + raw.stmt_len if raw.stmt_len else len(text)
        # RawStmt offsets are character offsets. Leading trivia may precede the statement.
        segment = text[start:end]
        trivia = re.match(r"(?:\s|--[^\n]*(?:\n|$)|/\*.*?\*/)*", segment, re.S)
        start += trivia.end()
        yield raw.stmt, evidence(path, line_at(text, start), line_at(text, end)), text[start:end]


def nearest(operations, identifier, item=None):
    bare = (item["name"] if item else identifier.split(":", 1)[-1]).split("(")[0].split(".")[-1]
    pattern = re.compile(r'(?<![\w-])' + re.escape(bare) + r'(?![\w-])', re.I)
    matching = [location for _, location, segment in operations if pattern.search(segment)]
    if matching:
        return matching[-1]
    return evidence(operations[0][1]["path"], operations[0][1]["lines"][0], operations[-1][1]["lines"][1])


def collect(snapshot):
    migrations = {}
    server_version = None
    history = defaultdict(list)
    active = set()
    object_rows, dependency_rows, symbols, relations, type_symbols = [], [], [], [], []
    bodies = defaultdict(list)
    for row in snapshot:
        if "source" in row:
            path = row["source"]
            if path == "platform":
                server_version = row["server_version"]
                operations = None
            else:
                operations = list(statements(path))
                migrations[path] = [
                    dict(statement=type(stmt).__name__, lines=location["lines"],
                         **({"object_hint": ".".join(names(stmt.funcname)), "replace": stmt.replace}
                            if isinstance(stmt, ast.CreateFunctionStmt) else {}),
                         **({"has_dynamic_sql": True} if isinstance(stmt, ast.DoStmt) and
                            re.search(r"\bexecute\s+(?!function\b|procedure\b)", segment, re.I) else {}))
                    for stmt, location, segment in operations
                ]
                for stmt, location, segment in operations:
                    if not isinstance(stmt, ast.CreateFunctionStmt):
                        continue
                    for option in stmt.options or ():
                        if option.defname != "as" or not isinstance(option.arg, tuple):
                            continue
                        body = option.arg[0].sval
                        offset = segment.find(body)
                        if offset >= 0 and body.strip():
                            start = location["lines"][0] + segment.count("\n", 0, offset)
                            bodies[body].append((".".join(names(stmt.funcname)),
                                                 evidence(path, start, start + body.count("\n"))))
            drops = {change["address"]: change["id"] for change in row["changes"]
                     if change["op"] == "drop" and not change["id"].startswith(("grant:", "bucket:", "cron:"))}
            # An engine address may be shared by columns, ACL entries and job rows.
            for change in row["changes"]:
                identifier = change["id"]
                event = {key: value for key, value in change.items() if key not in {"address", "id"}}
                event["source"] = nearest(operations, identifier) if operations else evidence(LOCK, 1)
                if change["op"] == "drop":
                    active.remove(identifier)
                else:
                    active.add(identifier)
                    old = drops.get(change["address"])
                    if old and change["op"] == "create" and identifier.split(":")[0] == old.split(":")[0]:
                        event["previous_id"] = old
                history[identifier].append(event)
        elif "object" in row:
            object_rows.append(row["object"])
        elif "dependency" in row:
            dependency_rows.append(row["dependency"])
        elif "symbol" in row:
            symbols.append(row["symbol"])
        elif "relation" in row:
            relations.append(row["relation"])
        elif "type_symbol" in row:
            type_symbols.append(row["type_symbol"])
    if active != {item["id"] for item in object_rows} or not migrations or server_version is None:
        raise ValueError("Platform, migration history and final catalog do not agree")
    return object_rows, dependency_rows, symbols, relations, type_symbols, migrations, history, bodies, server_version


def body_location(item, body, bodies):
    if body not in bodies:
        return None
    qualified = item["schema"] + "." + item["name"]
    matches = bodies[body]
    exact = [location for name, location in matches if name in {qualified, item["name"]}]
    return (exact or [matches[-1][1]])[-1]


def catalog_graph(rows, dependencies, history, bodies):
    graph = Graph()
    sql_bodies = {}
    for row in rows:
        identifier = row["id"]
        events = history[identifier]
        latest = events[-1]["source"]
        origin = next((e["source"] for e in reversed(events) if e["op"] in {"create", "recreate"}), latest)
        path = latest["path"]
        fields = {k: row[k] for k in ("schema", "name", "signature", "parent", "details")}
        body = row["body"]
        location = body_location(row, body, bodies) if body and row["kind"] != "cron" else None
        graph.add(identifier, row["kind"], latest, status="VERIFIED",
                  origin_source=origin, body_source=location,
                  scope="platform" if path == LOCK else "migration", **fields)
        if body and path != LOCK:
            sql_bodies[identifier] = (body, location or latest)
    for dep in dependencies:
        src, dst, kind = (dep[key] for key in ("source_id", "target_id", "dependency_type"))
        location = graph.objects[dst]["definition_source"] if kind in {
            "relation_member", "relation_index", "object_grant", "schema_default_grant", "publication_member"
        } else None
        graph.edge(src, dst, kind, "VERIFIED", location, basis=dep["basis"])
    return graph, sql_bodies


def load_snapshot(path):
    with path.open() as handle:
        for line in handle:
            if line.startswith("{"):
                yield json.loads(line)
