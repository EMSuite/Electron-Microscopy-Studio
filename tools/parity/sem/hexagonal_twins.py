"""Twin pairs of two real magnesium maps, for the axes a file's angles take a hexagonal cell in (macEM#1505).

The common twin of magnesium, {10-12}, turns the lattice by 86.3 degrees about a = <11-20>. So the axis of such a pair says where the file
has a: at 0 degrees from the crystal's x (EDAX) or at 30 (Oxford). The pairs are neighbouring points whose misorientation angle is within
3 degrees of 86.3; the axis is not looked at in choosing them. Every row is the Bunge angles of the two points, in degrees, as the file has them.

    python3 hexagonal_twins.py "EBSD for HRDIC in AZ31.crc" EBSD_deformed_I_ED.ang ../../../EMStudioTests/Fixtures/hexagonal-twins.json

EBSD for HRDIC in AZ31.crc: Orozco-Caballero and Quinta da Fonseca, Zenodo 345925 (CC BY 4.0), AZ31, 511 x 482 points, Oxford's CHANNEL 5.
EBSD_deformed_I_ED.ang: Maj et al., Zenodo 18668585 (CC BY 4.0), AZ31B, written by EDAX's OIM; the first 70 MB are read.

Two more maps from Oxford's software agree and are not kept: MTEX's example twins.ctf, and In-Situ_Mg1Al_4.ctf of Zenodo 10225450 (written out by MTEX).
"""
import json
import sys

import numpy as np

KEPT = 60


def matrices(euler):
    """Bunge angles in radians to matrices that take sample directions into the crystal."""
    a, b, c = np.moveaxis(euler, -1, 0)
    ca, sa, cb, sb, cc, sc = np.cos(a), np.sin(a), np.cos(b), np.sin(b), np.cos(c), np.sin(c)
    rows = [[ca * cc - sa * sc * cb, sa * cc + ca * sc * cb, sc * sb],
            [-ca * sc - sa * cc * cb, -sa * sc + ca * cc * cb, cc * sb],
            [sa * sb, -ca * sb, cb]]
    return np.stack([np.stack(r, -1) for r in rows], -2)


def turn(degrees):
    c, s = np.cos(np.radians(degrees)), np.sin(np.radians(degrees))
    return np.array([[c, -s, 0], [s, c, 0], [0, 0, 1]])


SYMMETRY = [turn(60 * k) @ np.diag(f) for k in range(6) for f in ([1, 1, 1], [1, -1, -1])]


def twins(one, other):
    """The rows of the pairs `one`, `other` (Bunge angles in degrees) that are 86.3 degrees apart, thinned to KEPT."""
    m = matrices(np.radians(one)) @ np.swapaxes(matrices(np.radians(other)), -1, -2)
    trace = np.max([np.einsum("ij,nji->n", s, m) for s in SYMMETRY], axis=0)
    angle = np.degrees(np.arccos(np.clip((trace - 1) / 2, -1, 1)))
    found = np.nonzero(np.abs(angle - 86.3) < 3)[0]
    kept = found[np.linspace(0, len(found) - 1, KEPT).astype(int)]
    print(len(found), "pairs,", len(kept), "kept")
    return [[round(float(v), 3) for v in np.concatenate([one[k], other[k]])] for k in kept]


# One point of this .crc, as its .cpr lists the fields.
POINT = np.dtype([("phase", "u1"), ("euler", "<f4", 3), ("mad", "<f4"), ("rest", "u1", 4)])


def oxford(path, rows=482, columns=511):
    data = np.fromfile(path, POINT).reshape(rows, columns)
    euler = np.degrees(data["euler"].astype(float))
    both = (data["phase"][:, :-1] == 1) & (data["phase"][:, 1:] == 1)
    return twins(euler[:, :-1][both], euler[:, 1:][both])


def edax(path):
    rows = []
    with open(path, "rb") as f:
        for line in f:
            if line[:1] == b"#":
                continue
            values = line.split()
            if len(values) < 13 or f.tell() > 70_000_000:
                break
            rows.append([float(v) for v in values[:7]])
    data = np.array(rows)
    good = (data[:, 6] > 0.1) & (data[:, 2] < 12)
    both = good[:-1] & good[1:] & (data[:-1, 4] == data[1:, 4])
    return twins(np.degrees(data[:-1, :3][both]), np.degrees(data[1:, :3][both]))


if __name__ == "__main__":
    pairs = {"oxford_crc": oxford(sys.argv[1]), "edax_ang": edax(sys.argv[2])}
    with open(sys.argv[3], "w") as f:
        json.dump(pairs, f, separators=(",", ":"))
        f.write("\n")
