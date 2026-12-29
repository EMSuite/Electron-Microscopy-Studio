"""Straight twin boundaries of two real EBSD maps, for the direction the Maps room draws a slip trace in (macEM#1497).

A coherent twin boundary of a face-centred cubic metal lies on the {111} plane both grains share, so on the map a straight one runs
along that plane's trace. Each row of the fixture is one: a grain's Bunge angles as the file states them, the shared plane in that
grain, and the boundary's direction on the picture (right, down), fitted to its pixel edges without any use of the orientations.

    python3 twin_boundaries.py testDataEBSD.ctf patterns.h5 ../../../EMStudioTests/Fixtures/twin-boundaries.json

testDataEBSD.ctf: github.com/MechMicroMan/DefDAP tests/data (Apache-2.0), a nickel superalloy written by Oxford's AZtec.
patterns.h5: kikuchipy-data nickel_ebsd_large (CC BY 4.0), its own crystal map in the frame of EDAX TSL and kikuchipy.
"""
import itertools
import json
import sys

import h5py
import numpy as np
from scipy import ndimage

PLANES = [(1, 1, 1), (-1, 1, 1), (1, -1, 1), (1, 1, -1)]
UNIT = np.array(PLANES) / 3**0.5


def symmetry():
    out = []
    for p in itertools.permutations(range(3)):
        for s in itertools.product([1, -1], repeat=3):
            m = np.zeros((3, 3))
            m[range(3), p] = s
            if np.linalg.det(m) > 0:
                out.append(m)
    return np.array(out)


SYMMETRY = symmetry()


def matrices(euler):
    """Bunge angles in radians to matrices that take sample directions into the crystal."""
    a, b, c = np.moveaxis(euler, -1, 0)
    ca, sa, cb, sb, cc, sc = np.cos(a), np.sin(a), np.cos(b), np.sin(b), np.cos(c), np.sin(c)
    rows = [[ca * cc - sa * sc * cb, sa * cc + ca * sc * cb, sc * sb],
            [-ca * sc - sa * cc * cb, -sa * sc + ca * cc * cb, cc * sb],
            [sa * sb, -ca * sb, cb]]
    return np.stack([np.stack(r, -1) for r in rows], -2)


def angle(a, b):
    trace = np.einsum("sij,ji->s", SYMMETRY, a @ b.T).max()
    return np.degrees(np.arccos(np.clip((trace - 1) / 2, -1, 1)))


def boundaries(euler, indexed, least=10):
    g = matrices(euler)
    rows, columns = indexed.shape
    grain = -np.ones((rows, columns), int)
    count = 0
    for start in zip(*np.nonzero(indexed)):
        if grain[start] >= 0:
            continue
        grain[start], queue = count, [start]
        while queue:
            r, c = queue.pop()
            for u, v in ((r + 1, c), (r - 1, c), (r, c + 1), (r, c - 1)):
                if 0 <= u < rows and 0 <= v < columns and indexed[u, v] and grain[u, v] < 0 and angle(g[r, c], g[u, v]) < 5:
                    grain[u, v] = count
                    queue.append((u, v))
        count += 1
    edges = {}
    for r in range(rows):
        for c in range(columns):
            for u, v, middle in ((r + 1, c, (c, r + 0.5)), (r, c + 1, (c + 0.5, r))):
                if u < rows and v < columns and grain[r, c] >= 0 and grain[u, v] >= 0 and grain[r, c] != grain[u, v]:
                    edges.setdefault(tuple(sorted((grain[r, c], grain[u, v]))), []).append(((r, c), (u, v), middle))
    out = []
    for pairs in edges.values():
        if len(pairs) < least:
            continue
        one, other, _ = pairs[len(pairs) // 2]
        a, b = g[one], g[other]
        normals = UNIT @ a
        shared = np.abs(normals @ (UNIT @ b).T)
        plane, _ = np.unravel_index(shared.argmax(), shared.shape)
        if np.degrees(np.arccos(min(1, shared.max()))) > 2 or not 57 < angle(a, b) < 61:
            continue
        if np.hypot(normals[plane][0], normals[plane][1]) < 0.3:
            continue  # nearly parallel to the surface: no direction to speak of
        picture = np.zeros((2 * rows + 2, 2 * columns + 2), bool)
        places = np.array([m for _, _, m in pairs])
        at = (2 * places).astype(int)
        picture[at[:, 1], at[:, 0]] = True
        pieces, number = ndimage.label(ndimage.binary_dilation(picture, np.ones((3, 3))))
        for n in range(1, number + 1):
            piece = places[pieces[at[:, 1], at[:, 0]] == n]
            if len(piece) < least:
                continue
            spread, axes = np.linalg.eigh(np.cov(piece.T))
            if spread[0] ** 0.5 > 0.6 or spread[1] ** 0.5 < 2.5:
                continue  # not a straight line
            out.append({"euler": [round(float(x), 3) for x in np.degrees(euler[one])], "plane": list(PLANES[plane]),
                        "direction": [round(float(x), 4) for x in axes[:, 1]]})
    return out


def main(ctf, kikuchipy, target):
    table = np.loadtxt(ctf, skiprows=15)
    shape = (243, 359)
    oxford = boundaries(np.radians(table[:, 5:8]).reshape(*shape, 3), (table[:, 0] == 1).reshape(shape))
    with h5py.File(kikuchipy) as f:
        data = f["Scan 1/EBSD/CrystalMap/crystal_map/data"]
        shape = (55, 75)
        euler = np.stack([data[k][()] for k in ("phi1", "Phi", "phi2")], -1).reshape(*shape, 3)
    edax = boundaries(euler, np.ones(shape, bool))
    with open(target, "w") as f:
        json.dump({"oxford_ctf": oxford, "kikuchipy": edax}, f, indent=None, separators=(",", ":"))
        f.write("\n")
    print(len(oxford), len(edax))


if __name__ == "__main__":
    main(*sys.argv[1:])
