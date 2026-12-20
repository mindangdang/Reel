"""Read application call sites from the pinned source tree."""
import ast
from collections import defaultdict
from pathlib import PurePosixPath
import posixpath
import re

from model import SHA, definition, evidence, git, line_at, source

EDGE = "infrastructure/supabase/functions/"
EXPO = "frontend/src/"
SWIFT = "ios/Reel/"
BACKEND = "backend/app/"
ROUTES = BACKEND + "api/routes.py"
CONFIG = "infrastructure/supabase/config.toml"
STR = r"""['"`]"""
WORD = r"[a-z][\w-]*"


def repo_paths():
    return set(git("ls-tree", "-r", "--name-only", SHA, "--", EXPO, SWIFT, EDGE, BACKEND).splitlines())


def routes(graph):
    tree = ast.parse(source(ROUTES))
    prefixes = {}
    for stmt in tree.body:
        if isinstance(stmt, ast.Assign) and isinstance(stmt.value, ast.Call):
            for keyword in stmt.value.keywords:
                if keyword.arg == "prefix" and isinstance(keyword.value, ast.Constant):
                    prefixes[stmt.targets[0].id] = keyword.value.value
    result = defaultdict(list)
    for node in tree.body:
        if not isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            continue
        for deco in node.decorator_list:
            if isinstance(deco, ast.Call) and isinstance(deco.func, ast.Attribute) and deco.args:
                owner = deco.func.value.id
                route = prefixes.get(owner, "") + deco.args[0].value
                method = deco.func.attr.upper()
                identifier = f"endpoint:{method} {route}"
                graph.add(identifier, "endpoint", evidence(ROUTES, deco.lineno, node.end_lineno),
                          name=route, http_method=method, protected=owner in prefixes, handler=node.name)
                result[route].append(identifier)
    return result


def provider(graph, name, at):
    identifier = "external:" + name
    if identifier not in graph.objects:
        graph.add(identifier, "external", at, name=name)
    return identifier


def add_runtime_boundaries(graph):
    auth_location = definition(BACKEND + "core/auth.py", r"/auth/v1/user")
    auth = provider(graph, "supabase-auth", auth_location)
    graph.edge(auth, "table:auth.users", "platform_auth_users", "INFERRED", auth_location)
    budget_source = definition(BACKEND + "llm/rate_limit.py", r"/rest/v1/rpc/")
    budget_match = re.search(r"/rest/v1/rpc/(\w+)", source(BACKEND + "llm/rate_limit.py"))
    assert budget_match
    budgets = [obj for obj in graph.objects.values() if obj["kind"] == "rpc" and obj["name"] == budget_match[1]]
    if len(budgets) != 1:
        raise ValueError("FastAPI rate limit RPC did not resolve uniquely")
    llm_local = definition(BACKEND + "llm/client.py", r"/chat/completions")
    llm_remote = definition(BACKEND + "llm/remote.py", r"/(?:status|infer)")
    local = provider(graph, "local-llm-runtime", llm_local)
    remote = provider(graph, "configured-remote-inference", llm_remote)
    scoped_rpcs = {
        "interpret_intent": BACKEND + "intents/service.py",
        "draft_program_copy": BACKEND + "intents/program_copy.py",
    }
    for obj in list(graph.objects.values()):
        if obj["kind"] != "endpoint":
            continue
        endpoint = obj["id"]
        if obj["protected"]:
            graph.edge(endpoint, auth, "fastapi_auth_http", "STATIC", auth_location)
        graph.edge(endpoint, local, "llm_local_http", "INFERRED", llm_local, condition="local AI enabled")
        if obj["handler"] in scoped_rpcs:
            path = scoped_rpcs[obj["handler"]]
            for match in re.finditer(r"/rest/v1/rpc/(\w+)", source(path)):
                at = evidence(path, line_at(source(path), match.start()))
                hits = [target["id"] for target in graph.objects.values()
                        if target["kind"] == "rpc" and target["name"] == match[1]]
                if len(hits) == 1:
                    graph.edge(endpoint, hits[0], "fastapi_rpc", "STATIC", at)
                else:
                    graph.unknown(endpoint, "fastapi_rpc_not_resolved", match[1], at, hits)
        if obj["handler"] == "status":
            graph.edge(endpoint, remote, "llm_remote_http", "INFERRED", llm_remote, condition="remote AI configured")
        if obj["http_method"] == "POST":
            graph.edge(endpoint, remote, "llm_remote_http", "INFERRED", llm_remote, condition="remote AI configured")
            graph.edge(endpoint, budgets[0]["id"], "fastapi_rpc", "INFERRED", budget_source,
                       condition="remote inference budget")
    for edge_name, provider_name, path, pattern, inbound in [
        ("pilot-apple-events", "apple-notifications", EDGE + "pilot-apple-events/index.ts", r"Deno.serve", True),
        ("verification-webhook", "verification-relay", EDGE + "verification-webhook/index.ts", r"Deno.serve", True),
        ("pilot-payments", "portone-payments", EDGE + "pilot-payments/index.ts", r"webhook", True),
        ("pilot-apple-events", "apple-jwks", EDGE + "pilot-apple-events/index.ts", r"createRemoteJWKSet\(new URL", False),
        ("push-dispatch", "monitoring-dsn", EDGE + "_shared/pilot-monitoring.ts", r"fetch\(endpoint", False),
    ]:
        at = definition(path, pattern)
        ext = provider(graph, provider_name, at)
        edge = "edge:" + edge_name
        if inbound:
            graph.edge(ext, edge, "webhook_receiver", "INFERRED", at)
            graph.unknown(ext, "deployment_configuration", f"registration of {edge_name}", at)
        else:
            graph.edge(edge, ext, "external_http", "STATIC", at)
    return auth


def scan_calls(graph, identifier, path, endpoints, auth):
    text = source(path)
    rpcs = defaultdict(list)
    for obj in graph.objects.values():
        if obj["kind"] == "rpc":
            rpcs[obj["name"]].append(obj["id"])

    def at(match):
        return evidence(path, line_at(text, match.start()))

    def literal(match, candidates, kind):
        target = match[1]
        dst = candidates(target)
        if dst in graph.objects:
            graph.edge(identifier, dst, kind, "STATIC", at(match))
        else:
            graph.unknown(identifier, kind + "_not_resolved", target, at(match))

    def rpc_edges(options, match, kind, confidence="STATIC", action=None):
        for name in options:
            if not rpcs[name]:
                graph.unknown(identifier, kind + "_not_resolved", name, at(match))
            elif len(rpcs[name]) > 1:
                graph.unknown(identifier, kind + "_overload", name, at(match), rpcs[name])
            for target in rpcs[name]:
                graph.edge(identifier, target, kind, confidence if len(rpcs[name]) == 1 else "INFERRED", at(match))
                action_id = f"action:{target}#{action}"
                if action_id in graph.objects:
                    graph.edge(identifier, action_id, "client_action", "STATIC", at(match))

    def matches_prefix(fragment, patterns):
        return re.findall(STR + r"(\w+)" + STR, re.search(patterns, fragment, re.M)[1])

    rpc_kind = "edge_rpc" if path.startswith(EDGE) else "client_rpc"
    rpc_call = r"(?:\brpc(?:Output|Call)|\.rpc|(?<![.\w])rpc)(?:<[^\n]*?>)?\(\s*(?:client,\s*)?"
    for match in re.finditer(rpc_call + r"([^,;\n]+)", text):
        argument = match[1].strip()
        if re.match(r"\w+\s*:", argument):
            continue
        if "?" in argument:
            # Quoted literals in the condition test actions and scopes, not RPC names.
            options = re.findall(STR + r"(\w+)" + STR, argument.split("?", 1)[1])
        elif name := re.fullmatch(STR + r"(\w+)" + STR, argument.rstrip(")")):
            options = [name[1]]
        elif argument == "rpc" and "type WriteRpc =" in text:
            options = matches_prefix(text, r"type WriteRpc\s*=([^;]+);")
        elif argument == "rpc" and "type FriendCommand =" in text:
            if "mutationFn:" in text[text.rfind("\n", 0, match.start()):match.start()]:
                options = sorted(set(re.findall(r"\brpc:\s*" + STR + r"(\w+)" + STR, text)))
            else:
                options = matches_prefix(text, r"\(rpc:\s*([^,]+),")
        elif argument == "name" and path.startswith(EDGE) and re.search(r"function rpc<[^\n]+", text):
            # Resolve this local wrapper at its invocations in the same Edge module.
            continue
        else:
            options = []
        if not options:
            graph.unknown(identifier, "dynamic_rpc_dispatch", "computed RPC name", at(match))
        rest = text[match.end():match.end() + 150]
        action = re.search(r"^\s*,\s*" + STR + r"(" + WORD + r")" + STR
                           + r"|\b(?:action|operation)\s*:\s*" + STR + r"(" + WORD + r")" + STR, rest)
        label = next((value for value in action.groups() if value), None) if action else None
        rpc_edges(options, match, rpc_kind, action=label)

    imports = re.search(r"import\s*\{([^}]+)\}\s*from\s*['\"]@/lib/api['\"]", text)
    if imports:
        for wrapper, name in (("useData", "app_query"), ("command", "app_command"), ("useCommand", "app_command")):
            if not re.search(r"\b" + wrapper + r"\b", imports[1]):
                continue
            for match in re.finditer(r"\b" + wrapper + r"\s*\((?:\s*" + STR + r"(" + WORD + r")" + STR + r")?", text):
                rpc_edges([name], match, "expo_dispatcher_wrapper", action=match[1])

    for match in re.finditer(r"(?:/functions/v1/|\.functions\.invoke\(\s*" + STR + r")(" + WORD + r")", text):
        literal(match, lambda name: "edge:" + name, "client_edge")
    for match in re.finditer(r"\.storage\.from\(\s*" + STR + r"(" + WORD + r")", text):
        literal(match, lambda name: "bucket:" + name, "storage_access")
    for match in re.finditer(r"(?<!\.storage)\b(?:supabase|client|serviceClient\(\))\.from\(\s*" + STR
                             + r"(\w+)" + STR, text):
        literal(match, lambda name: "table:public." + name, "direct_table_access")
    for match in re.finditer(r"['\"]postgres_changes['\"][\s\S]{0,230}?\bschema:\s*['\"]public['\"]"
                             r"[\s\S]{0,100}?\btable:\s*['\"](\w+)['\"]", text):
        literal(match, lambda name: "table:public." + name, "realtime_subscription")
    for match in re.finditer(r"/api/v1/ai/[\w/-]+", text):
        for dst in endpoints.get(match[0], ()):
            graph.edge(identifier, dst, "client_fastapi", "STATIC", at(match))
        if match[0] not in endpoints:
            graph.unknown(identifier, "endpoint_not_resolved", match[0], at(match))
    for match in re.finditer(r"\.auth\.(getUser|getClaims|sign\w+|verifyOtp|exchangeCodeForSession|mfa)\b", text):
        graph.edge(identifier, auth, "supabase_auth_sdk", "STATIC", at(match), method=match[1])
    hosts = {"dapi.kakao.com": "kakao-mobility", "exp.host": "expo-push",
             "api.portone.io": "portone-api", "www.google.com": "google-maps"}
    for match in re.finditer(r"https://([a-z0-9.-]+)", text):
        if match[1] in hosts:
            graph.edge(identifier, provider(graph, hosts[match[1]], at(match)), "external_http", "STATIC", at(match))


def add_edge_functions(graph, paths):
    edges = sorted(path for path in paths if path.startswith(EDGE) and path.endswith("/index.ts")
                   and len(PurePosixPath(path).parts) == 5)
    roots = {}
    for index in edges:
        edge_name = PurePosixPath(index).parent.name
        if edge_name.startswith("_"):
            continue
        identifier = graph.add("edge:" + edge_name, "edge", evidence(index, 1, len(source(index).splitlines())),
                               config_source=definition(CONFIG, r"\[functions\." + re.escape(edge_name) + r"\]"))
        roots[identifier] = index
    return roots


def analyze_integrations(graph, paths, roots):
    endpoints = routes(graph)
    auth = add_runtime_boundaries(graph)
    for identifier, index in roots.items():
        stack = [index]
        visited = set()
        while stack:
            path = stack.pop()
            if path in visited:
                continue
            visited.add(path)
            scan_calls(graph, identifier, path, endpoints, auth)
            for match in re.finditer(r"from\s+['\"](\.[^'\"]+)['\"]", source(path)):
                target = posixpath.normpath(posixpath.join(posixpath.dirname(path), match[1]))
                if target in paths:
                    stack.append(target)
                else:
                    graph.unknown(identifier, "edge_import_not_resolved", target,
                                  evidence(path, line_at(source(path), match.start())))

    callsite = re.compile(r"\brpc(?:Call|Output)\b|\.rpc\(|\.functions\.invoke\(|/functions/v1/|"
                          r"@/lib/api|/api/v1/ai/|\.auth\.|\.storage\.from\(|\bpostgres_changes\b|\bsupabase\.from\(")
    for path in sorted(paths):
        if (not path.startswith(EXPO) or not path.endswith((".ts", ".tsx")) or re.search(r"\.test\.", path)
                or path == EXPO + "infrastructure/supabase/rpc.ts"):
            continue
        match = callsite.search(source(path))
        if match:
            identifier = graph.add("client:expo:" + path.removeprefix(EXPO), "client",
                                   evidence(path, line_at(source(path), match.start())), client="expo")
            scan_calls(graph, identifier, path, endpoints, auth)
            if not any(src == identifier for src, *_ in graph.edges):
                del graph.objects[identifier]
    swift = SWIFT + "Onboarding/OnboardingService.swift"
    releases = [i for i, line in enumerate(source(swift).splitlines(), 1) if "throw OnboardingFailure.notConnected" in line]
    graph.add("client:swift:OnboardingService", "client", evidence(swift, min(releases), max(releases)),
              client="swift", connection="release_unconnected", unconnected_methods=len(releases))
    for path in sorted(paths):
        if path.startswith(SWIFT) and path.endswith(".swift"):
            for match in re.finditer(r"URLSession\b|\.rpc\(|\.functions\.invoke\(|/rest/v1/|/functions/v1/",
                                     source(path)):
                graph.unknown("client:swift:OnboardingService", "swift_transport_review", "possible network call",
                              evidence(path, line_at(source(path), match.start())))
