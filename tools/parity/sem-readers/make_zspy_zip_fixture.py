# tools/parity/sem-readers/make_zspy_zip_fixture.py — writes hyperspy-image-and-eels.zspy for EMStudioTests (#1424).
#
#   python -I -B make_zspy_zip_fixture.py <out dir>   (rosettasciio 0.16.0, zarr 2.18.7, numcodecs 0.15.2, NumPy 2.5.5)
#
# The two signals of hyperspy-image-and-eels.hspy (make_hspy_two_experiments_fixture.py) as HyperSpy's own writer saves them to a
# zarr ZipStore: a 3 x 4 uint16 survey image and a 2 x 2 x 5 float32 EELS spectrum image, one experiment each, blocks compressed as
# by default (Blosc, Zstandard). The app must read both files alike. The zip holds the time of writing, so its bytes change each run.
import sys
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
    signal("survey", np.arange(12, dtype=np.uint16).reshape(3, 4), [("y", 0.5, 0.0, "nm", False), ("x", 0.5, 0.0, "nm", False)], ""),
    signal("core", (0.5 * np.arange(20, dtype=np.float32)).reshape(2, 2, 5),
           [("y", 2.0, 0.0, "nm", True), ("x", 2.0, 0.0, "nm", True), ("Energy loss", 0.25, -1.0, "eV", False)], "EELS", 200.0),
]
path = out / "hyperspy-image-and-eels.zspy"
store = zarr.ZipStore(str(path), mode="w")
zspy.file_writer(store, SIGNALS[0], close_file=False)
root = zarr.open_group(store, mode="a")
ZspyWriter(store, SIGNALS[1], root["Experiments"].create_group("core"), chunks=None,
           compressor=numcodecs.Blosc(cname="zstd", clevel=1, shuffle=numcodecs.Blosc.SHUFFLE)).write()
store.close()
print(path)
