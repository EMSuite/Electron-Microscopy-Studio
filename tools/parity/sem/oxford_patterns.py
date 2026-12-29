"""Six patterns of an Oxford scan with the angles the file gives them, for the frame of an Oxford file on the detector (#1526).

The picks are six points with a good fit (a mean angular deviation under the median), spread over the scan; how well simulated bands lie on
them is not looked at in choosing them. Each pattern is flattened (a Gaussian of a twelfth of its width taken off), averaged 2 x 2 and stored as
bytes; the projection centre is written in Bruker's convention, as the reader gives it.

    python3 oxford_patterns.py "F82H ... Subset 4.h5oina" ../../../EMStudioTests/Fixtures/oxford-patterns.json

The file: Zenodo 20331737 (CC BY 4.0), F82H steel, Oxford AZtec, 156 x 128 pixels, bcc iron.
"""
import base64
import json
import sys

import h5py
import numpy as np
from scipy.ndimage import gaussian_filter

KEPT = 6

with h5py.File(sys.argv[1], "r") as file:
    scan = file[next(k for k in file if k.isdigit())]["EBSD"]
    data, header = scan["Data"], scan["Header"]
    mad = data["Mean Angular Deviation"][()].ravel()
    iron = data["Phase"][()].ravel() == 1
    good = np.nonzero(iron & (mad > 0) & (mad < np.median(mad[iron])))[0]
    kept = good[np.linspace(0, len(good) - 1, KEPT + 2).astype(int)[1:-1]]
    rows, columns = data["Processed Patterns"].shape[1:]
    out = {"rows": rows // 2, "columns": columns // 2, "sampleTilt": float(np.degrees(header["Tilt Angle"][()]).ravel()[0]),
           "tilt": float(np.degrees(header["Detector Orientation Euler"][()]).ravel()[1]) - 90, "patterns": []}
    for k in kept:
        picture = data["Processed Patterns"][k].astype(float)
        picture -= gaussian_filter(picture, columns / 12)
        picture = picture.reshape(rows // 2, 2, columns // 2, 2).mean((1, 3))
        picture = np.clip(128 + 40 * (picture - picture.mean()) / picture.std(), 0, 255).astype(np.uint8)
        x, y, z = (float(data[name][k]) for name in ("Pattern Center X", "Pattern Center Y", "Detector Distance"))
        aspect = columns / rows
        out["patterns"].append({"euler": [round(float(v), 6) for v in np.degrees(data["Euler"][k])],
                                "centre": [round(x, 6), round(1 - y * aspect, 6), round(z * aspect, 6)],
                                "pixels": base64.b64encode(picture.tobytes()).decode()})

with open(sys.argv[2], "w") as f:
    json.dump(out, f, separators=(",", ":"))
    f.write("\n")
