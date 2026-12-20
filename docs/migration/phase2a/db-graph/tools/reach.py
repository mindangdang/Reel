"""Calculate paths and strongly connected components using the exported graph."""
import argparse
from collections import defaultdict, deque
import json
from pathlib import Path


def adjacency(nodes, links):
    outgoing, incoming = {node: set() for node in nodes}, {node: set() for node in nodes}
    for src, dst in links:
        outgoing[src].add(dst)
        incoming[dst].add(src)
    return outgoing, incoming


def components(nodes, links):
    outgoing, incoming = adjacency(nodes, links)
    visited, ordered = set(), []
    for root in sorted(nodes):
        if root in visited:
            continue
        visited.add(root)
        stack = [(root, iter(sorted(outgoing[root])))]
        while stack:
            node, iterator = stack[-1]
            child = next(iterator, None)
            if child is None:
                ordered.append(node)
                stack.pop()
            elif child not in visited:
                visited.add(child)
                stack.append((child, iter(sorted(outgoing[child]))))
    visited.clear()
    cycles = []
    for root in reversed(ordered):
        if root in visited:
            continue
        group, stack = [], [root]
        visited.add(root)
        while stack:
            node = stack.pop()
            group.append(node)
            for parent in incoming[node] - visited:
                visited.add(parent)
                stack.append(parent)
        if len(group) > 1 or root in outgoing[root]:
            cycles.append(sorted(group))
    return sorted(cycles)


def closure(nodes, edges, issues, roots, verified_only=False):
    missing = set(roots) - nodes
    if missing:
        raise ValueError(f"Unknown root IDs: {', '.join(sorted(missing))}")
    # Unknown sentinels are reported at their source, independent of traversal mode.
    selected = [edge for edge in edges if edge["confidence"] != "UNKNOWN"
                and (not verified_only or edge["confidence"] == "VERIFIED")]
    by_source = defaultdict(list)
    for edge in selected:
        by_source[edge["source_id"]].append(edge)
    paths, edge_paths = {}, {}
    direct = {}
    for root in dict.fromkeys(roots):
        direct[root] = sorted({edge["target_id"] for edge in by_source[root]})
        paths[root], edge_paths[root] = {root: [root]}, {root: []}
        queue = deque([root])
        while queue:
            node = queue.popleft()
            for edge in sorted(by_source[node], key=lambda e: (e["target_id"], e["dependency_type"])):
                target = edge["target_id"]
                if target not in paths[root]:
                    paths[root][target] = [*paths[root][node], target]
                    edge_paths[root][target] = [*edge_paths[root][node], edge]
                    queue.append(target)
    reached = set().union(*(path.keys() for path in paths.values()))
    links = [(edge["source_id"], edge["target_id"]) for edge in selected if edge["source_id"] in reached]
    return dict(roots=roots, direct=direct, closure=sorted(reached), paths=paths, evidence_paths=edge_paths,
                cycles=components(reached, links),
                unresolved=[issue for issue in issues if issue["source_id"] in reached])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("roots", nargs="+")
    parser.add_argument("--graph-dir", type=Path, default=Path(__file__).resolve().parents[1])
    parser.add_argument("--verified-only", action="store_true")
    args = parser.parse_args()
    objects, edges, issues = (
        json.loads((args.graph_dir / f"{name}.json").read_text()) for name in ("objects", "edges", "unresolved")
    )
    if len({document["baseline_sha"] for document in (objects, edges, issues)}) != 1:
        parser.error("Graph artifacts have different baselines")
    try:
        result = closure({o["id"] for o in objects["objects"]}, edges["edges"], issues["unresolved"],
                         args.roots, args.verified_only)
    except ValueError as error:
        parser.error(str(error))
    print(json.dumps({"baseline_sha": objects["baseline_sha"], **result}, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
