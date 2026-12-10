"""The centreline of a course drawn as a thick line, and two ways through it.

`follow` goes straight on at each junction, which a crossing of the course with itself needs.
`route` takes the shortest path between waypoints in order, for lines that touch where they don't
cross: a map's distance markers are such waypoints.
"""

from __future__ import annotations

import collections
import math

import numpy as np
from scipy.sparse import coo_matrix
from scipy.sparse.csgraph import dijkstra
from skimage.morphology import closing, disk, remove_small_objects, skeletonize

NEIGHBOURS = [(-1, -1), (-1, 0), (-1, 1), (0, -1), (0, 1), (1, -1), (1, 0), (1, 1)]


def centreline(mask: np.ndarray, close: int = 2, min_size: int = 200) -> np.ndarray:
    mask = closing(mask, disk(close))
    mask = remove_small_objects(mask, max_size=min_size - 1)
    return skeletonize(mask)


def chains(skel: np.ndarray):
    """The skeleton's pixel chains between nodes, junctions and ends: [(node a, node b, [pixels])]."""
    pixels = set(zip(*np.nonzero(skel)))

    def neighbours(p):
        return [(p[0] + dy, p[1] + dx) for dy, dx in NEIGHBOURS if (p[0] + dy, p[1] + dx) in pixels]

    degree = {p: len(neighbours(p)) for p in pixels}
    nodes = {p for p, k in degree.items() if k != 2}
    # Junction pixels touching each other form one junction.
    cluster = {}
    for p in nodes:
        if p in cluster or degree[p] < 3:
            continue
        stack = [p]
        cluster[p] = p
        while stack:
            q = stack.pop()
            for r in neighbours(q):
                if r in nodes and degree[r] >= 3 and r not in cluster:
                    cluster[r] = p
                    stack.append(r)
    for p in nodes:
        cluster.setdefault(p, p)
    edges = []
    seen = set()
    for start in nodes:
        for first in neighbours(start):
            if first in nodes and cluster[first] == cluster[start]:
                continue
            if (start, first) in seen:
                continue
            path = [start, first]
            prev, cur = start, first
            while cur not in nodes:
                nxt = [r for r in neighbours(cur) if r != prev and r not in path[-3:]]
                if not nxt:
                    break
                prev, cur = cur, nxt[0]
                path.append(cur)
            seen.add((start, first))
            if len(path) >= 2:
                seen.add((path[-1], path[-2]))
            edges.append((cluster[start], cluster.get(cur, cur), path))
    return edges


def _direction(path, at_start: bool, span: int = 12):
    seg = path[:span] if at_start else path[-span:][::-1]
    (y0, x0), (y1, x1) = seg[0], seg[-1]
    n = math.hypot(x1 - x0, y1 - y0) or 1
    return ((x1 - x0) / n, (y1 - y0) / n)


def follow(skel: np.ndarray, start_rc, max_turn_deg: float = 100.0):
    """The trace from the node nearest `start_rc` (row, col), straightest at each junction, taking
    no chain twice: [(row, col)]."""
    out = collections.defaultdict(list)
    for i, (a, b, path) in enumerate(chains(skel)):
        out[a].append((i, path))
        out[b].append((i, path[::-1]))
    node = min(out, key=lambda n: (n[0] - start_rc[0]) ** 2 + (n[1] - start_rc[1]) ** 2)
    used = set()
    trace = []
    heading = None
    while True:
        options = [(i, p) for i, p in out[node] if i not in used and len(p) > 3]
        if not options:
            break
        if heading is None:
            i, p = max(options, key=lambda o: len(o[1]))
        else:

            def turn(option):
                d = _direction(option[1], True)
                return math.degrees(math.acos(max(-1, min(1, d[0] * heading[0] + d[1] * heading[1]))))

            i, p = min(options, key=turn)
            if turn((i, p)) > max_turn_deg:
                break
        used.add(i)
        trace.extend(p if not trace else p[1:])
        heading = _direction(p, False)
        heading = (-heading[0], -heading[1])
        node = min(out, key=lambda n: (n[0] - p[-1][0]) ** 2 + (n[1] - p[-1][1]) ** 2)
    return trace


def route(skel: np.ndarray, waypoints_rc):
    """The shortest skeleton path through `waypoints_rc` (row, col) in order: [(row, col)], and how
    far each waypoint lay from the skeleton."""
    rows, cols = np.nonzero(skel)
    index = -np.ones(skel.shape, dtype=int)
    index[rows, cols] = np.arange(len(rows))
    a, b, w = [], [], []
    for dy, dx in NEIGHBOURS:
        r2, c2 = rows + dy, cols + dx
        ok = (r2 >= 0) & (r2 < skel.shape[0]) & (c2 >= 0) & (c2 < skel.shape[1])
        ok[ok] = index[r2[ok], c2[ok]] >= 0
        a.append(np.arange(len(rows))[ok])
        b.append(index[r2[ok], c2[ok]])
        w.append(np.full(ok.sum(), math.hypot(dy, dx)))
    graph = coo_matrix(
        (np.concatenate(w), (np.concatenate(a), np.concatenate(b))), shape=(len(rows), len(rows))
    ).tocsr()
    nodes = [int(np.argmin((rows - r) ** 2 + (cols - c) ** 2)) for r, c in waypoints_rc]
    snap = [float(math.hypot(rows[n] - r, cols[n] - c)) for n, (r, c) in zip(nodes, waypoints_rc)]
    path: list[int] = []
    for s, t in zip(nodes, nodes[1:]):
        dist, pred = dijkstra(graph, indices=s, return_predecessors=True)
        if not np.isfinite(dist[t]):
            raise SystemExit(f"no skeleton path between waypoints at {rows[s], cols[s]} and {rows[t], cols[t]}")
        seg = [t]
        while seg[-1] != s:
            seg.append(int(pred[seg[-1]]))
        seg.reverse()
        path.extend(seg if not path else seg[1:])
    return [(int(rows[i]), int(cols[i])) for i in path], snap
