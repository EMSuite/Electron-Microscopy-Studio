"""The split of touching particles (#1315): the labels scikit-image 0.26.0 gives a drawn mask, which `ParticleSplitTests` holds
`ParticleCompute.split` to, exactly.

Run (python3 -m venv v && v/bin/pip install scikit-image==0.26.0; numpy 2.5.5, scipy 1.18.1; a second):
    <venv>/bin/python -I -B tools/parity/particle-split/particle_split.py [out.json]
Writes EMStudioTests/Fixtures/particle-split.json.

The recipe is the one of scikit-image's watershed example: the Euclidean distance to the background, its local maxima within each
connected component as the markers, and the watershed of the negated distance inside the mask. The mask holds what decides an exact
match: pairs and a triple of touching discs, a pair that touches at a corner only (one component 8-connected, two 4-connected), an
even-sided square whose distance has a plateau, a rod, a disc cut by the edge and single pixels.

The mask and the labels are rows of characters: 0 is background, 1 to 9 and then a, b, c... the label.
"""
import json
import sys
from pathlib import Path

import numpy as np
import scipy
import skimage
from scipy.ndimage import distance_transform_edt
from skimage.feature import peak_local_max
from skimage.measure import label
from skimage.segmentation import watershed

ROOT = Path(__file__).resolve().parents[3]
OUT = Path(sys.argv[1]) if len(sys.argv) > 1 else ROOT / "EMStudioTests/Fixtures/particle-split.json"
ROWS, COLUMNS = 90, 120
DIGITS = "0123456789abcdefghijklmnopqrstuvwxyz"


def mask():
    y, x = np.mgrid[:ROWS, :COLUMNS]
    m = np.zeros((ROWS, COLUMNS), bool)
    for row, column, radius in [(20, 18, 11), (20, 38, 11), (18, 70, 9), (30, 80, 9), (17, 86, 8),
                                (62, 16, 10), (88, 60, 9), (55, 101, 12), (72, 109, 8)]:
        m |= (y - row) ** 2 + (x - column) ** 2 <= radius ** 2
    m[40:56, 40:56] = True
    m[56:68, 56:68] = True   # touches the square above at one corner
    m[80:85, 5:45] = True
    m[2, 110] = m[38, 5] = True
    return m


def split(m, minimum_distance, connectivity):
    components = label(m, connectivity=connectivity)
    distance = distance_transform_edt(m)
    peaks = peak_local_max(distance, min_distance=minimum_distance, exclude_border=False, labels=components)
    markers = np.zeros(m.shape, np.int32)
    markers[tuple(peaks.T)] = np.arange(1, len(peaks) + 1)
    return components, watershed(-distance, markers, mask=m, connectivity=connectivity)


def text(a):
    return ["".join(DIGITS[int(v)] for v in row) for row in a]


m = mask()
cases = []
for connectivity, neighbours in ((1, 4), (2, 8)):
    for minimum_distance in (3, 10):
        components, labels = split(m, minimum_distance, connectivity)
        cases.append(dict(connectivity=neighbours, minimum_distance=minimum_distance, components=int(components.max()),
                          objects=int(labels.max()), labels=text(labels)))
        print(neighbours, minimum_distance, int(components.max()), "->", int(labels.max()))
OUT.write_text(json.dumps(dict(
    reference=dict(scikit_image=skimage.__version__, numpy=np.__version__, scipy=scipy.__version__),
    rows=ROWS, columns=COLUMNS, mask=text(m), cases=cases), indent=1) + "\n")
