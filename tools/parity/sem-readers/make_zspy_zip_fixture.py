# tools/parity/sem-readers/make_zspy_zip_fixture.py — writes hyperspy-packed.zspy for EMStudioTests (#1424).
#
#   python -I -B make_zspy_zip_fixture.py <out dir>   (rosettasciio 0.16.0, zarr 2.18.7, numcodecs 0.15.2, NumPy 2.5.5)
#
# Two signals as HyperSpy's own writer saves them to a zarr ZipStore: a 48 x 32 uint16 survey image (values 0, 1, 2, ...; 0.5 nm a
# pixel) and a 4 x 3 x 64 float32 EELS spectrum image (values 0.5 * i, 2 nm a pixel, 0.25 eV a channel from -1 eV, 200 kV), one
# experiment each, blocks compressed as by default (Blosc, Zstandard; the script checks that they are: Blosc copies a small block as it
# is). The zip holds the time of writing, so its bytes change each run.
import sys
import zipfile
from pathlib import Path
import numcodecs
import numpy as np
import zarr
from rsciio import zspy
from rsciio.zspy._api import ZspyWriter

out = Path(sys.argv[1])
out.mkdir(parents=True, exist_ok=True)


def signal(name, data, axes, signal_type, beam_energy=None):
    metadata = {"General": {"title": name}, "Signal": {"signal_type": signal_type}}
    if beam_energy:
        metadata["Acquisition_instrument"] = {"TEM": {"beam_energy": beam_energy}}
    return {"data": data, "metadata": metadata, "original_metadata": {}, "learning_results": {}, "models": {},
            "attributes": {"_lazy": False, "ragged": False}, "package_info": {"package": "hyperspy", "package_version": "2.3"},
            "axes": [{"_type": "UniformDataAxis", "name": axis, "size": size, "scale": scale, "offset": offset, "units": units,
                      "navigate": navigate, "is_binned": False} for size, (axis, scale, offset, units, navigate) in zip(data.shape, axes)]}


SIGNALS = [
    signal("survey", np.arange(48 * 32, dtype=np.uint16).reshape(48, 32), [("y", 0.5, 0.0, "nm", False), ("x", 0.5, 0.0, "nm", False)], ""),
    signal("core", (0.5 * np.arange(4 * 3 * 64, dtype=np.float32)).reshape(4, 3, 64),
           [("y", 2.0, 0.0, "nm", True), ("x", 2.0, 0.0, "nm", True), ("Energy loss", 0.25, -1.0, "eV", False)], "EELS", 200.0),
]
path = out / "hyperspy-packed.zspy"
store = zarr.ZipStore(str(path), mode="w")
zspy.file_writer(store, SIGNALS[0], close_file=False)
root = zarr.open_group(store, mode="a")
ZspyWriter(store, SIGNALS[1], root["Experiments"].create_group("core"), chunks=None,
           compressor=numcodecs.Blosc(cname="zstd", clevel=1, shuffle=numcodecs.Blosc.SHUFFLE)).write()
store.close()
with zipfile.ZipFile(path) as packed:
    for name in ("Experiments/survey/data/0.0", "Experiments/core/data/0.0.0"):
        flags = packed.read(name)[2]
        assert not flags & 2 and flags >> 5 == 4, f"{name} is not compressed with Zstandard"
print(path)
