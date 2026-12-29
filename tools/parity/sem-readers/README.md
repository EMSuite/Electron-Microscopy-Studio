# sem-readers

The fixtures and truth of the SEM program's file readers (`Sources/TEMSEM/`), written by the Python references' own readers
so a reader is tested against what the reference returns. Classified `support` in `tools/run-tests.sh`: not a harness, nothing
runs per session; the unit tests read the committed fixtures.

| script | writes |
|---|---|
| `make_h5ebsd_fixtures.py <out>` | `ebsd-*.h5` / `.h5oina` (six h5ebsd files: kikuchipy, EDAX, two Bruker, two Oxford) and `ebsd-h5ebsd.truth.json` |
| `make_h5oina_map_fixtures.py <out>` | `ebsd-oxford-map*.h5oina` (four planted map-only H5OINA files, #513: no reference reads an H5OINA map, so the test states the map; the same map with processed or only unprocessed patterns, and `ebsd-oxford-eds.h5oina`, an EDS scan alone, #514; h5py and NumPy only) |
| `make_hspy_4d_fixture.py <out>` | `sem/hyperspy-4d-unnamed.hspy` (a 4D HyperSpy file whose experiment is "__unnamed__"; refused without that name) |
| `make_hspy_two_experiments_fixture.py <out>` | `hspy/hyperspy-image-and-eels.hspy` (a survey image and an EELS spectrum image in one HyperSpy file; each opens in its room, #820) |
| `make_hspy_series_fixtures.py <out>` | `hspy/hyperspy-series.hspy`, `hspy/hyperspy-eels-line.hspy`, `hspy/hyperspy-eds-line.hspy` (a tilt series of images, an EELS line scan and an EDS line scan, saved by HyperSpy 2.6.0 itself, #1529) |
| `make_zspy_zip_fixture.py <out>` | `hspy/hyperspy-packed.zspy` (a survey image and an EELS spectrum image in a `.zspy` packed in one zip, written by RosettaSciIO's `zspy` writer, the blocks compressed with Blosc and Zstandard, #1424) |
| `make_h5oina_lzf_fixture.py <ebsd-oxford.h5oina> <out>` | `ebsd-oxford-lzf.h5oina` (#524: ebsd-oxford.h5oina with every dataset LZF-compressed by h5py, as AZtec writes patterns; read as the uncompressed file) |
| `make_orix_map_fixtures.py <out>` | `ebsd-orix-map*.h5` (orix 0.15.0's own map files, written by `orix.io.save`: a map, one with two rotations a point, one cut from it) and `ebsd-orix-map.truth.json` (`orix.io.load`), #514 |
| `make_h5ebsd_map_fixtures.py <out>` | `ebsd-bruker-map.h5`, `ebsd-edax-map.h5` with `ebsd-edax-map.ang`, `ebsd-emsoft-map.h5` (planted map files without patterns, #514) and `ebsd-h5ebsd-map.truth.json` (orix 0.15.0 `io.load`; for EDAX, of the `.ang` of the same numbers) |
| `make_h5ebsd_without_patterns.py <fixtures>` | `ebsd-bruker-nopatterns-h5ebsd.h5`, `ebsd-edax-nopatterns-h5ebsd.h5`: the committed Bruker and EDAX files without their patterns (in place, from the fixtures folder), #514 |
| `make_edax_fixtures.py <out> [sdss_ferrite_austenite.ang]` | `ebsd-edax-binary*.up1/.up2`, `ebsd-sdss-ferrite-austenite.ang`, `ebsd-tsl*.ang` and `ebsd-edax.truth.json` (kikuchipy 0.13.1 `edax_binary`, orix 0.15.0 `ang`) |

`h5oina-eds-spectrum.h5oina`, `h5oina-eds-ebsd.h5oina` and `h5oina-eds-maps.h5oina` (#521) are FormatoKit 0.26.1's planted fixtures, unchanged
(`tools/ebsd-readers/make_h5oina_eds_fixtures.py` there).

Run with the SEM parity environment (`tools/parity/sem`): `python -I -B make_h5ebsd_fixtures.py out` or `make_edax_fixtures.py out`, then copy the files into
`EMStudioTests/Fixtures/`. A changed fixture or truth is a fixture move: its own commit with the reason.
