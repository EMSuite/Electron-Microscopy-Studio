# tools/parity/sem-readers/make_hspy_series_fixtures.py — writes hyperspy-series.hspy, hyperspy-eels-line.hspy and
# hyperspy-eds-line.hspy for EMStudioTests (#1529).
#
#   python -I -B make_hspy_series_fixtures.py <out dir>   (hyperspy 2.6.0, exspy 0.4.0, rosettasciio 0.16.0, h5py 3.16.0, NumPy 2.6.0)
#
# Three signals with one scan axis each, saved by HyperSpy's own `save` with its default chunks and compression:
# - a tilt series of four 6 x 5 uint16 images (values 0, 1, 2, ...; 0.5 nm a pixel, x from -1 nm; -20 to 40 degrees; 200 kV),
# - an EELS line scan of 7 spectra of 12 channels (float32, 0.5 * i; 2 nm a pixel, 0.25 eV a channel from -1 eV; 300 kV),
# - an EDS_TEM line scan of 5 spectra of 9 channels (uint16, 3 * i; 4 nm a pixel, 0.01 keV a channel from -0.02 keV; 200 kV).
import sys
from pathlib import Path
import hyperspy.api as hs
import numpy as np

out = Path(sys.argv[1])
out.mkdir(parents=True, exist_ok=True)


def axis(signal, index, name, scale, offset, units):
    found = signal.axes_manager[index]
    found.name, found.scale, found.offset, found.units = name, scale, offset, units


def save(signal, name, title, beam_energy):
    signal.metadata.General.title = title
    signal.metadata.set_item("Acquisition_instrument.TEM.beam_energy", beam_energy)
    signal.save(out / f"{name}.hspy", overwrite=True)
    print(name, signal)


series = hs.signals.Signal2D(np.arange(4 * 6 * 5, dtype=np.uint16).reshape(4, 6, 5))
axis(series, 0, "tilt", 20.0, -20.0, "deg")
axis(series, 1, "x", 0.5, -1.0, "nm")
axis(series, 2, "y", 0.5, 0.0, "nm")
save(series, "hyperspy-series", "tilt series", 200.0)

eels = hs.signals.Signal1D(0.5 * np.arange(7 * 12, dtype=np.float32).reshape(7, 12))
eels.set_signal_type("EELS")
axis(eels, 0, "x", 2.0, 0.0, "nm")
axis(eels, 1, "Energy loss", 0.25, -1.0, "eV")
save(eels, "hyperspy-eels-line", "interface", 300.0)

eds = hs.signals.Signal1D(3 * np.arange(5 * 9, dtype=np.uint16).reshape(5, 9))
eds.set_signal_type("EDS_TEM")
axis(eds, 0, "x", 4.0, 0.0, "nm")
axis(eds, 1, "Energy", 0.01, -0.02, "keV")
save(eds, "hyperspy-eds-line", "profile", 200.0)
