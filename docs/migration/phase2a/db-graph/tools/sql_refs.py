"""Find potential dependencies in final SQL, PL/pgSQL and cron commands."""
from collections import defaultdict
import re

from pglast import ast, parse_plpgsql, parse_sql, scan
from pglast.parser import ParseError

from model import evidence, line_at, names, walk


TYPE_ALIASES = {"int4": "integer", "int8": "bigint", "int2": "smallint",
                "float8": "double precision", "float4": "real", "bool": "boolean",
                "varchar": "character varying", "timestamptz": "timestamp with time zone",
                "timestamp": "timestamp without time zone", "timetz": "time with time zone",
                "bpchar": "character"}


def type_name(node):
    parts = names(node.names)
    base = ".".join(parts) if len(parts) > 1 and parts[0] != "pg_catalog" else parts[-1]
    return TYPE_ALIASES.get(base, base) + ("[]" if node.arrayBounds else "")


def argument_type(node, params):
    if isinstance(node, ast.NamedArgExpr):
        node = node.arg
    if isinstance(node, ast.TypeCast):
        return type_name(node.typeName)
    if isinstance(node, ast.ParamRef):
        return params.get(f"${node.number}")
    if isinstance(node, ast.ColumnRef) and len(node.fields) == 1 and isinstance(node.fields[0], ast.String):
        return params.get(node.fields[0].sval)
    if isinstance(node, ast.A_Const):
        if isinstance(node.val, ast.Integer):
            return "integer"
        if isinstance(node.val, ast.Boolean):
            return "boolean"
    return None


def search_path(obj):
    config = obj.get("details", {}).get("search_path")
    if config is None:
        return ("pg_catalog", "public", "extensions")
    return tuple(dict.fromkeys(("pg_catalog", *re.findall(r"[a-z_][\w]*", config))))


class Resolver:
    def __init__(self, graph, symbols, relations, type_symbols=()):
        self.graph = graph
        self.symbols = defaultdict(list)
        self.relations = {(schema, name): dst for schema, name, dst in relations}
        self.types = {(schema, name): dst for schema, name, dst in type_symbols}
        for schema, name, minimum, maximum, variadic, args, dst, arg_names in symbols:
            self.symbols[schema, name].append((minimum, maximum, variadic, args, dst, arg_names or []))

    def function(self, src, parts, arguments, location, kind, params, confidence="STATIC"):
        path = search_path(self.graph.objects[src]) if len(parts) == 1 else (parts[-2],)
        name = parts[-1]
        seen = set()
        candidates = []
        for schema in path:
            for minimum, maximum, variadic, args, dst, arg_names in self.symbols[schema, name]:
                argc = len(arguments)
                named = [arg.name for arg in arguments if isinstance(arg, ast.NamedArgExpr)]
                if argc < minimum - int(variadic) or (argc > maximum and not variadic):
                    continue
                if any(argument not in arg_names for argument in named) or args in seen:
                    continue
                candidates.append((args, dst, arg_names))
            seen.update(args for _, _, _, args, _, _ in self.symbols[schema, name])
        if not candidates:
            self.graph.unknown(src, "routine_not_resolved", ".".join(parts) + f"/{len(arguments)}", location)
            return
        if not any(dst for _, dst, _ in candidates):
            return
        if len({dst for _, dst, _ in candidates}) > 1:
            types = [argument_type(arg, params) for arg in arguments]
            # Only narrow when a complete exact argument match is possible.
            exact = []
            if all(types):
                for signature, dst, arg_names in candidates:
                    expected = signature.split(", ") if signature else []
                    indexes = [arg_names.index(arg.name) if isinstance(arg, ast.NamedArgExpr) else index
                               for index, arg in enumerate(arguments)]
                    if all(i < len(expected) and expected[i] == t for i, t in zip(indexes, types, strict=True)):
                        exact.append(dst)
            if len(exact) == 1:
                candidates = [candidate for candidate in candidates if candidate[1] == exact[0]]
            else:
                self.graph.unknown(src, "ambiguous_overload", ".".join(parts), location,
                                   [dst for _, dst, _ in candidates if dst])
                for _, dst, _ in candidates:
                    if dst:
                        self.graph.edge(src, dst, kind, "INFERRED", location, basis="possible overload")
                return
        for dst in sorted({dst for _, dst, _ in candidates if dst}):
            self.graph.edge(src, dst, kind, confidence, location, symbol=".".join(parts))

    def relation(self, src, parts, location, kind, confidence):
        path = search_path(self.graph.objects[src]) if len(parts) == 1 else (parts[-2],)
        for schema in path:
            key = (schema, parts[-1])
            if key in self.relations:
                if self.relations[key]:
                    self.graph.edge(src, self.relations[key], kind, confidence, location)
                return
        self.graph.unknown(src, "relation_not_resolved", ".".join(parts), location)

    def query(self, src, sql, location, params, kind_prefix="", mode=0, confidence="STATIC"):
        prefix = "" if mode == 0 else "select "
        if mode >= 3 and ":=" in sql:
            sql = sql.split(":=", 1)[1]
        elif mode >= 3 and "=" in sql:
            sql = sql.split("=", 1)[1]
        try:
            statements = parse_sql(prefix + sql)
        except ParseError:
            self.graph.unknown(src, "sql_fragment_parse", f"SQL fragment (mode {mode})", location)
            return ()
        for raw in statements:
            nodes = list(walk(raw))
            ctes = {node.ctename for node in nodes if isinstance(node, ast.CommonTableExpr)}
            locked = {id(rel) for node in nodes if isinstance(node, ast.LockingClause) for rel in node.lockedRels or ()}
            for node in nodes:
                offset = max(0, (getattr(node, "location", None) or 0) - len(prefix))
                first = min(location["lines"][1], location["lines"][0] + line_at(sql, offset) - 1)
                at = evidence(location["path"], first)
                if isinstance(node, ast.RangeVar):
                    if id(node) in locked:
                        continue
                    if not node.schemaname and node.relname in ctes | {"excluded", "new", "old"}:
                        continue
                    parts = (node.schemaname, node.relname) if node.schemaname else (node.relname,)
                    self.relation(src, parts, at, kind_prefix + "table_access", confidence)
                elif isinstance(node, ast.FuncCall):
                    parts = names(node.funcname)
                    arguments = node.args or ()
                    if parts in {("unnest",), ("pg_catalog", "unnest")} and len(arguments) > 1:
                        # PostgreSQL expands multi-argument unnest in FROM into separate calls.
                        continue
                    if node.agg_within_group:
                        arguments += tuple(item.node for item in node.agg_order or ())
                    self.function(src, parts, arguments, at, kind_prefix + "function_call", params, confidence)
                elif isinstance(node, ast.TypeName) and len(names(node.names)) > 1:
                    parts = names(node.names)
                    if dst := self.types.get(parts[-2:]):
                        self.graph.edge(src, dst, kind_prefix + "type_use", confidence, at)
                elif isinstance(node, ast.A_Const) and isinstance(node.val, ast.String):
                    value = node.val.sval
                    match = re.search(r"/functions/v1/([a-z][\w-]*)", value)
                    if match:
                        target = "edge:" + match[1]
                        if target in self.graph.objects:
                            self.graph.edge(src, target, "sql_edge_http", "STATIC", at)
                        else:
                            self.graph.unknown(src, "edge_not_resolved", match[1], at)
                    if re.fullmatch(r"[a-z][\w-]*", value) and "bucket:" + value in self.graph.objects:
                        self.graph.edge(src, "bucket:" + value, "sql_bucket_literal", "INFERRED", at)
        return statements


def dynamic_text(query):
    """Only resolve a literal command or a format whose SQL identifiers are literal."""
    try:
        expression = parse_sql("select " + query)[0].stmt.targetList[0].val
    except (ParseError, IndexError):
        return None

    def constant(node):
        if isinstance(node, ast.A_Const) and isinstance(node.val, ast.String):
            return node.val.sval
        if isinstance(node, ast.A_Expr) and names(node.name) == ("||",):
            left, right = constant(node.lexpr), constant(node.rexpr)
            if left is not None and right is not None:
                return left + right
        if isinstance(node, ast.FuncCall) and names(node.funcname) in {("format",), ("pg_catalog", "format")}:
            template = constant(node.args[0])
            if template is None:
                return None
            args = iter(node.args[1:])
            try:
                def replace(match):
                    code = match[0]
                    if code == "%%":
                        return "%"
                    value = constant(next(args))
                    if value is None or code not in {"%I", "%L", "%s"}:
                        raise ValueError
                    if code == "%I":
                        return '"' + value.replace('"', '""') + '"'
                    if code == "%L":
                        return "'" + value.replace("'", "''") + "'"
                    return value

                return re.sub(r"%.", replace, template)
            except (StopIteration, ValueError):
                return None
        return None

    return constant(expression)


def walk_pl(node, line=1):
    """Yield expression or statement nodes with the nearest PL/pgSQL source line."""
    if isinstance(node, dict):
        for tag, data in node.items():
            if isinstance(data, dict):
                current = data.get("lineno", line)
                if tag.startswith("PLpgSQL_"):
                    yield tag, data, current
                yield from walk_pl(data, current)
            elif isinstance(data, list):
                yield from walk_pl(data, line)
    elif isinstance(node, list):
        for item in node:
            yield from walk_pl(item, line)


def collect_actions(src, body, location, graph):
    # Keep function-level closure conservative: every action reaches its dispatcher.
    action_arg = any(name in {"action", "operation"} for name in graph.objects[src]["details"].get("names") or ())
    if not action_arg:
        return
    # Compare literal labels in final code only. Compound conditions and delegation are
    # still represented by function-level edges; an action label is not proof of reachability.
    def add(label, offset):
        index = min(location["lines"][1], location["lines"][0] + line_at(body, offset) - 1)
        at = evidence(location["path"], index)
        action = f"action:{src}#{label}"
        if action not in graph.objects:
            graph.add(action, "action", at, name=label, dispatcher=src)
            graph.edge(action, src, "action_dispatcher", "STATIC", at)

    pattern = (r"\b(?:action|operation)\s*(?:=\s*'([a-z][\w-]*)'|"
               r"in\s*\(\s*((?:'[a-z][\w-]*'\s*,?\s*)+)\))")
    for match in re.finditer(pattern, body, re.I):
        for label in re.findall(r"[a-z][\w-]*", next(group for group in match.groups() if group)):
            add(label, match.start())

    tokens = scan(body)
    cases = []
    for index, (token, following) in enumerate(zip(tokens, tokens[1:])):
        if token.name == "CASE":
            if index and tokens[index - 1].name == "END_P":
                continue
            cases.append(body[following.start:following.end + 1].lower() in {"action", "operation"})
        elif token.name == "END_P" and cases:
            cases.pop()
        elif token.name == "WHEN" and cases and cases[-1] and following.name == "SCONST":
            label = body[following.start + 1:following.end]
            if re.fullmatch(r"[a-z][\w-]*", label):
                add(label, following.start)


QUALIFIED_TYPE = r"([a-z_]\w*)\.([a-z_]\w*)(?:\.[a-z_]\w*)?(?:\s*%\s*(rowtype|type)\b)?"
DECLARED_TYPE = re.compile(r"(?:^|;)\s*([a-z_]\w*)\s+(?:constant\s+)?" + QUALIFIED_TYPE, re.I)


def declarations(body):
    start = None
    for token in scan(body):
        if token.name == "DECLARE":
            start = token.end + 1
        if token.name == "BEGIN_P" and start is not None:
            for match in DECLARED_TYPE.finditer(body[start:token.start]):
                yield start + match.start(2), start + match.end(), match.groups()
            start = None


def plpgsql_nodes(details, body, declarations):
    def parse(args, returns, text):
        return list(walk_pl(parse_plpgsql(
            f"create function graph_body({args}) returns {returns} language plpgsql "
            f"as $graph_source${text}$graph_source$"
        )))

    args = details["args"]
    returns = details["returns"] or "void"
    try:
        return parse(args, returns, body), False
    except ParseError:
        # libpg_query has no application catalog. Substitute opaque declaration types for its
        # procedural parser only. Analyze all original expressions against the real catalog.
        rewritten = body
        for start, end, (_, _, _, qualifier) in reversed(declarations):
            stand_in = "text" if qualifier == "type" else "record"
            stand_in += "\n" * body[start:end].count("\n")
            rewritten = rewritten[:start] + stand_in + rewritten[end:]
        args = re.sub(r"(\b\w+\s+)" + QUALIFIED_TYPE, r"\1record", args, flags=re.I)
        returns = re.sub(QUALIFIED_TYPE, "record", returns, flags=re.I)
        return parse(args, returns, rewritten), True


def analyze_sql(resolver, sql_bodies):
    graph = resolver.graph
    for src, (body, location) in sql_bodies.items():
        obj = graph.objects[src]
        details = obj["details"]
        parameters = {}
        for i, type_ in enumerate((obj["signature"] or "").split(", "), 1):
            if type_:
                parameters[f"${i}"] = type_
                arg_names = details.get("names") or []
                if i <= len(arg_names):
                    parameters[arg_names[i - 1]] = type_
        if obj["kind"] == "cron":
            resolver.query(src, body, location, parameters, "cron_")
            if "extension:pg_catalog.pg_cron" in graph.objects:
                graph.edge(src, "extension:pg_catalog.pg_cron", "cron_scheduler", "VERIFIED")
            continue
        collect_actions(src, body, location, graph)
        if details["language"] == "sql":
            resolver.query(src, body, location, parameters)
            continue
        if details["language"] != "plpgsql":
            graph.unknown(src, "routine_language", details["language"], location)
            continue
        try:
            types = list(declarations(body))
            for offset, _, (variable, schema, name, qualifier) in types:
                at = evidence(location["path"], location["lines"][0] + line_at(body, offset) - 1)
                target = resolver.types.get((schema, name)) if qualifier is None else None
                if target:
                    graph.edge(src, target, "declared_type", "STATIC", at)
                else:
                    resolver.relation(src, (schema, name), at, "row_type_reference", "STATIC")
                if qualifier != "type":
                    parameters.setdefault(variable, f"{schema}.{name}")
            nodes, substituted = plpgsql_nodes(details, body, types)
        except ParseError:
            graph.unknown(src, "plpgsql_body_parse", "PL/pgSQL body", location)
            continue
        for tag, data, _ in nodes:
            if tag in {"PLpgSQL_var", "PLpgSQL_rec"} and data.get("datatype"):
                type_ = data["datatype"]["PLpgSQL_type"]["typname"]
                if not substituted or type_ not in {"text", "record"}:
                    parameters.setdefault(data["refname"], TYPE_ALIASES.get(type_, type_))
        for tag, data, line in nodes:
            start = min(location["lines"][0] + line - 1, location["lines"][1])
            at = evidence(location["path"], start, location["lines"][1])
            if tag == "PLpgSQL_expr":
                resolver.query(src, data["query"], at, parameters, mode=data.get("parseMode", 0))
            if tag in {"PLpgSQL_stmt_dynexecute", "PLpgSQL_stmt_dynfors", "PLpgSQL_stmt_return_query",
                       "PLpgSQL_stmt_open"}:
                expression = data.get("dynquery") or (data.get("query") if "dyn" in tag else None)
                if expression:
                    command = dynamic_text(expression["PLpgSQL_expr"]["query"])
                    if command is None:
                        graph.unknown(src, "dynamic_sql", "constructed EXECUTE command", evidence(at["path"], start))
                    else:
                        resolver.query(src, command, at, parameters, "dynamic_literal_")
