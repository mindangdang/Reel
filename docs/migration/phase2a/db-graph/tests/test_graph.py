import json
from functools import cache
from pathlib import Path
import sys
import unittest

DIRECTORY = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(DIRECTORY / "tools"))

from model import Graph, SHA, evidence, source
from reach import closure, components
from sql_refs import Resolver, analyze_sql, dynamic_text


@cache
def artifact(name):
    return json.loads((DIRECTORY / f"{name}.json").read_text())


class AnalyzerTest(unittest.TestCase):
    def setUp(self):
        self.graph = Graph()
        self.at = evidence("migration.sql", 1, 15)
        self.src = self.graph.add("function:app_private.caller()", "function", self.at)
        self.text = self.graph.add("function:app_private.target(text)", "function", self.at)
        self.number = self.graph.add("function:app_private.target(integer)", "function", self.at)
        self.table = self.graph.add("table:app_private.team", "table", self.at)
        self.resolver = Resolver(self.graph, [
            ("app_private", "target", 1, 1, False, "text", self.text, ["arg"]),
            ("app_private", "target", 1, 1, False, "integer", self.number, ["arg"]),
            ("pg_catalog", "format", 1, 2, True, "text, any", None, []),
        ], [("app_private", "team", self.table)])

    def test_overloads_exact_and_ambiguous(self):
        self.resolver.query(self.src, "select app_private.target(arg => 1)", self.at, {})
        self.assertEqual({edge["target_id"] for edge in self.graph.edges.values()}, {self.number})
        self.resolver.query(self.src, "select app_private.target('unknown type')", self.at, {})
        self.assertEqual(next(iter(self.graph.unresolved.values()))["candidates"], sorted([self.number, self.text]))

    def test_plpgsql_custom_declarations_and_dynamic_commands(self):
        self.graph.objects[self.src]["details"] = {"language": "plpgsql", "args": "", "returns": "void"}
        body = """
declare team app_private.team%rowtype; other app_private.team;
begin
  execute 'select * from app_private.team';
  execute format('select * from %I', team.dynamic_name);
  perform app_private.target(3);
end
"""
        analyze_sql(self.resolver, {self.src: (body, self.at)})
        edges = {(edge["target_id"], edge["dependency_type"]) for edge in self.graph.edges.values()}
        self.assertIn((self.table, "row_type_reference"), edges)
        self.assertIn((self.table, "dynamic_literal_table_access"), edges)
        self.assertIn((self.number, "function_call"), edges)
        self.assertEqual([item["category"] for item in self.graph.unresolved.values()], ["dynamic_sql"])

    def test_literal_format_and_concat(self):
        self.assertEqual(dynamic_text("format('select %I from %I', 'a', 'b')"), 'select "a" from "b"')
        self.assertEqual(dynamic_text("'select ' || '1'"), "select 1")
        self.assertIsNone(dynamic_text("format('select * from %I', user_input)"))

    def test_closure_and_scc(self):
        self.graph.edge(self.src, self.table, "read", "STATIC")
        self.graph.edge(self.table, self.src, "trigger", "VERIFIED")
        self.graph.edge(self.number, self.number, "call", "VERIFIED")
        self.graph.unknown(self.table, "runtime", "dynamic object")
        result = closure(set(self.graph.objects), list(self.graph.edges.values()),
                         list(self.graph.unresolved.values()), [self.src, self.number])
        self.assertEqual(result["paths"][self.src][self.table], [self.src, self.table])
        self.assertEqual(result["direct"][self.src], [self.table])
        self.assertEqual(result["cycles"], [[self.src, self.table], [self.number]])
        self.assertEqual(len(result["unresolved"]), 1)
        self.assertNotIn(self.table, closure(set(self.graph.objects), list(self.graph.edges.values()),
                                           [], [self.src], verified_only=True)["closure"])
        with self.assertRaises(ValueError):
            closure(set(self.graph.objects), list(self.graph.edges.values()), [], ["missing"])


class ArtifactTest(unittest.TestCase):
    def test_baseline_ids_evidence_and_history(self):
        docs = [artifact(name) for name in ("objects", "edges", "unresolved", "migration-history",
                                           "domain-index", "schema-audit", "summary", "cycles")]
        self.assertEqual({doc["baseline_sha"] for doc in docs}, {SHA})
        objects, edges, issues, history = (docs[i][key] for i, key in enumerate(
            ("objects", "edges", "unresolved", "objects")))
        ids = {o["id"] for o in objects}
        self.assertEqual(len(ids), len(objects))
        self.assertEqual({i["id"] for i in issues}, {o["id"] for o in objects if o["status"] == "UNKNOWN"})
        for o in objects:
            self.assertTrue({"id", "kind", "schema", "name", "signature", "definition_source",
                             "status", "domains"} <= o.keys())
            location = o["definition_source"]
            self.check_lines(location["path"], location["lines"])
        for edge in edges:
            self.assertIn(edge["source_id"], ids)
            self.assertIn(edge["target_id"], ids)
            self.check_lines(edge["evidence_path"], edge["evidence_lines"])
        active = {row["id"] for row in history if row["events"][-1]["op"] != "drop"}
        self.assertEqual(active, {o["id"] for o in objects if o["status"] == "VERIFIED"})
        self.assertEqual(len(docs[3]["migrations"]), 169)
        self.assertTrue(any(len(row["events"]) > 1 for row in history))
        self.assertTrue(any(row["events"][-1]["op"] == "drop" for row in history))
        self.assertEqual(sum(docs[6]["edges"].values()), len(edges))

    def check_lines(self, path, limits):
        self.assertGreaterEqual(limits[0], 1, path)
        self.assertLessEqual(limits[0], limits[1], path)
        self.assertLessEqual(limits[1], line_limit(path), path)

    def test_real_paths_and_scc(self):
        objects, edges, issues = [artifact(name)[name] for name in ("objects", "edges", "unresolved")]
        nodes = {o["id"] for o in objects}
        formation = "rpc:public.v15_team_onboarding(text, jsonb)"
        cron = "cron:dongne-push-dispatch"
        result = closure(nodes, edges, issues, [formation, cron])
        self.assertIn("table:app_private.v15_team_onboarding_links", result["paths"][formation])
        self.assertIn("edge:push-dispatch", result["paths"][cron])
        self.assertIn("rpc:public.claim_push()", result["paths"][cron])
        social_profile = "client:expo:features/social-profile/api.ts"
        self.assertTrue(any(edge["source_id"] == social_profile
                            and edge["target_id"] == f"action:{formation}#status"
                            and edge["dependency_type"] == "client_action" for edge in edges))
        self.assertTrue(any(issue["symbol"].startswith("net.http_post") for issue in result["unresolved"]))
        self.assertEqual(artifact("cycles")["cycles"], components(
            nodes, [(e["source_id"], e["target_id"]) for e in edges if e["confidence"] != "UNKNOWN"]))
        self.assertIn(formation, artifact("domain-index")["domains"]["Team Formation / Invitation"]["entry_points"])
        self.assertIn("table:app_private.v15_round_teams",
                      artifact("domain-index")["domains"]["Team Matching / Group"]["objects"])


@cache
def line_limit(path):
    return source(path).count("\n") + 1


if __name__ == "__main__":
    unittest.main()
