# Decisions

Engineering decisions taken without asking, as the SEM program requires (Paul, 2026-11-06: "decide and log in
docs/decisions.md, never ask"). One entry per decision: date, what, why, what would reverse it. Newest at the bottom.

## 2026-11-06 — CI: every PR check on GitHub's runners, only the UI journeys on the Mac

**What.** `core` and `inventory` move from the org's Mac runner to `macos-26`, where `unit` already ran; the four
required checks (`unit`, `core`, `inventory`, `kit boundary`) and the lint jobs now never touch the Mac. A new workflow
`ui.yml` runs the XCUITest journeys on the Mac runner nightly (03:30 UTC) and by hand, uploads the step screenshots and
the result bundle as run artifacts, and has no fallback to a GitHub runner: while the Mac is offline it queues. The
SwiftPM repository cache (`~/Library/Caches/org.swift.swiftpm`) is restored per `Package.resolved` in the three macOS
jobs so the kit clones are not fetched again on an unchanged pin set; the builds themselves still start from scratch,
which the zero-warnings gate needs.

**Why.** The last PR run before this change had `core` queued 15 minutes on the Mac (run 42277943410); with the Mac
asleep a PR could not merge at all. On `macos-26` the same jobs took about 3 min (`core`) and under 1 min
(`inventory`) in late October, and `unit` takes 8 to 10 min. Only the journeys need a screen and the Mac's permission
grants, so only they stay.

**Also decided.** `ui.yml` uses the Mac's selected Xcode, not ci.yml's pinned 26.6: the UI runner app keeps its Screen
Recording and Accessibility grants by path, and that path is what the Mac's own toolchain builds and what Paul drives.
`ui.yml` is not a pull-request trigger and not a required check: a room PR runs the journeys by hand
(`workflow_dispatch` with its journey names) and attaches the artifact's screenshots to `release-assets/sem/`.
`scientific` stays unrun in CI until the parity environment of the SEM program exists (`tools/parity`).

**Amended 2026-11-10 (macTEM#391).** `ui.yml` never ran: its job-level `env` read the `runner` context, which a job-level
`env` cannot, so GitHub refused the file and listed every push as a failed run of it. The gate folder is now set in a
step. The nightly trigger does not come back: see the 2026-11-10 CI entry below.

**Reversal.** Set the jobs' `runs-on` back to the `vars.MACEM_MAC_RUNNER` expression (git history of ci.yml, before
this entry) if the hosted macOS queue (free plan, few concurrent macOS jobs) becomes the slower path again.

## 2026-11-06 — SEM program decisions

Numbered so briefs and PRs can cite them, one number per decision across this table and the SEM-EDS table below; the room designs keep their own D1-D8 in `sem/design/README.md`. One line of context, the decision, the reason.

| # | Date | Decision | Reason |
|---|---|---|---|
| D-SEM-1 | 2026-11-06 | SEM code lives in the app package, `Sources/TEMCore/SEM/` until 27 Nov 2026 and since then its own target `Sources/TEMSEM/` (#849; readers, patterns, rotations, indexing, maps) and `Sources/TEMSession/` owners, over FormatoKit's HDF5 layer and ImagoKit's images; no kit changes | the program's boundary; a kit move is a later program once the API has settled |
| D-SEM-2 | 2026-11-06 | North star: kikuchipy `nickel_ebsd_large` (EBSD) and exspy `EDS_SEM_TM002` (SEM-EDS) | both public, licensed (CC BY 4.0, GPL-3.0), small enough to ship as demo data, with published figures and Python code that emits every reference number |
| D-SEM-3 | 2026-11-06 | The parity Python environment is `tools/parity/sem` on CPython 3.14 with a full lock (`requirements.lock`), separate from the existing TEM lock | built 2026-11-06: kikuchipy 0.13.1, pyebsdindex 0.3.10.1, numba 0.68.1, orix 0.15.0, diffsims 0.7.0, hyperspy 2.5.0, exspy 0.3.2, rosettasciio 0.15.0 and numpy 2.5.4 install and import on 3.14.6; one stack per program keeps each lock reproducible |
| D-SEM-4 | 2026-11-06 | pyebsdindex is ported although it is not GPL: it is a US NRL public-domain work with a worldwide grant; `NOTICE` acknowledges NRL and marks the port as a modified derivative | the licence asks exactly that; it is the only open Hough indexer with tests |
| D-SEM-5 | 2026-11-06 | Rooms: Patterns ⌘6, Indexing ⌘7, Maps ⌘8, Results moves to ⌘9; no Simulation room | nine rooms is the ceiling of the ⌘1-9 keys; the simulation is a layer of the Indexing room's pattern pane. Room design decisions D1-D8: `sem/design/README.md` |
| D-SEM-6 | 2026-11-06 | Briefs live in `docs/sem/briefs/` in the repo (and are copied to the project's shared folder) | the program runs from the repo; the shared folder is not versioned. Retired 2026-11-27 (EMSuite/EMSuite#192): the program shipped in 2.0, its briefs and `docs/sem/plan.md` were removed (open work lives in issues); git history keeps them |
| D-SEM-7 | 2026-11-06 | SEM-EDS quantification ships what exspy ships (line intensities, k-factor quantification with supplied factors); no ZAF | there is no GPL Python ZAF reference with tests; DTSA-II is Java and public domain and can become a later reference |
| D-SEM-8 | 2026-11-06 | Grains, KAM, GOS and GND take DefDAP (Apache-2.0) as the reference, orix for everything orientation | orix has no grain segmentation; DefDAP's is tested and its licence is compatible |
| D-SEM-9 | 2026-11-06 | Hex-grid EBSD maps are refused with a sentence in phase 1 | kikuchipy refuses them; square-grid conversion is a phase 5 issue |
| D-SEM-10 | 2026-11-06 | Zenodo-only datasets (si_wafer, ni_gain, master patterns) are fetched on the Mac; the cloud sandbox reaches PyPI and raw.githubusercontent.com only | measured 2026-11-06: zenodo.org is refused by the sandbox proxy |
| D-SEM-11 | 2026-11-06 | Phase 1 orders the formats kikuchipy h5ebsd first (the north-star file), then Oxford h5oina, Bruker and EDAX h5ebsd, EDAX binary, Oxford binary, NORDIF, ctf and ang maps | the first figure needs the first; the others follow by how common they are in labs |
| D-SEM-12 | 2026-11-06 | References are committed bundles under `tools/parity/sem/references/<milestone>/<case>/` (a `manifest.json` with package, version, function, stack, input sha256, values, scalars and arrays with rtol/atol; raw little-endian `.bin`), emitted by `emit.py`, held to the stack by `check.py` in `.github/workflows/sem-parity.yml` (Linux); Swift ports compare in `EMStudioTests` through `SEMParityReference.swift` | small committed references let every port test run on hosted macOS without Python; drift on either side is red |
| D-SEM-13 | 2026-11-06 | Tolerances: readers, indices and metadata exact; float64 reductions rtol 1e-7; uint8-rounded results within 1 count; float32 matching scores rtol 1e-5; never stricter than the reference package | the suite's numbers rule (match, never exceed) |
| D-SEM-14 | 2026-11-06 | Nothing over 1 MiB is committed; datasets come through `fetch-data.sh` from `data-manifest.txt` (sha256), Zenodo items marked manual | the repo stays small; D-SEM-10 |
| D-SEM-15 | 2026-11-06 | The Oxford `.ctf` reader is tested on a planted 4×5 two-phase file (`make_fixtures.py`); the Tescan TIFF reader waits for a public fixture | orix 0.15.0 has no ctf writer and no public `.ctf` of known licence was found; no public Tescan TIFF |
| D-SEM-16 | 2026-11-06 | The SEM TIFF metadata reference is `hyperspy.api.load` over rsciio's tiff plugin | the vendor-tag parse happens on that path, not in `rsciio.tiff.file_reader` alone |
| D-SEM-17 | 2026-11-06 | The frequency-domain dynamic background (`PatternProcessing.dynamicBackground`) is the direct separable nearest-edge correlation with kikuchipy's Gaussian window, not a padded FFT | kikuchipy's window is an outer product of one `scipy.signal.windows.gaussian`, its padding is edge replication and its crop reads no zero sample, so the padded real FFT evaluates exactly this correlation (parity 5e-7 relative, `docs/parity.md`); the direct form keeps the float64 reference path with no padding bookkeeping; a Metal or Accelerate path behind the same parity test is phase 2's optimisation |
| D-SEM-18 | 2026-11-06 | Integer patterns match kikuchipy within one grey level on at most 1 % of a pattern's pixels (0.2 % of a whole set); rescaled float values within 1e-5 relative | kikuchipy rescales in float32 under numba fastmath and truncates to the integer type, so a float64 port lands one level lower or higher where the float32 value crosses an integer (measured 0.006 % to 0.10 % of the nickel set's pixels); exactness would mean reproducing float32 fastmath rounding instead of the reference numbers |
| D-SEM-19 | 2026-11-06 | The Oxford readers return value types of their own (`OxfordBinaryReader` → `EBSDPatternSet`, `CTFReader` → `CrystalMapData`) instead of waiting for P1-01's `EBSDDataset` (macTEM#125); a follow-up issue folds them together once both are on `main`. orix-data's `Ti_orientations.ctf` is an MTEX export without the Channel Text File header (first line names thirteen columns); `CTFReader` reads that form too, keeps every column under its name and leaves the phase to the caller, and the parity test attaches 622 as `orix.data.ti_orientations` does | the brief allows own types with adoption at closeout and the PRs stay independent; orix's reference reading of the Ti file has no phase list, so inventing a header would test numbers orix never produced |
| D-SEM-20 | 2026-11-06 | A hexagonal-grid EDAX `.up2` is read by `EDAXBinaryReader` as one row of patterns with kikuchipy's warning as its note, and refused at the app's door (`EDAXOpening`) together with a `HexGrid` `.ang` | the reader stays parity-exact with kikuchipy, which reads such a file rather than refusing it; the app lays out square grids only (D-SEM-9) |
| D-SEM-21 | 2026-11-06 | The Patterns room holds one dataset per window, as the EDS and EELS rooms do: no Open Files row, the batch's first EBSD file is the one opened | the sidebar's file list is the image rooms'; sifting several scans (design §1) is a later slice with its own issue |
| D-SEM-22 | 2026-11-06 | Patterns takes ⌘6 at once and Results moves to ⌘7; Results moves again to ⌘9 as Indexing and Maps land (the room list is one row per built room, `WorkspaceArea.allCases`) | a key for a room that does not exist yet would open nothing; design D1's final order holds once the rooms do |
| D-SEM-23 | 2026-11-06 | The Patterns room's demo entry (Help > Open Demo Data, Try Demo Data) opens the shipped nickel scan (`DemoDocuments.Shipped.nickelEBSD`, #127) through the app's own Open; the room's tests and journey use a generated dataset (`DemoDocuments.ebsd`, six grains of cosine bands, `--demo-ebsd-fixture`) answered from memory through `EBSDPatternAccess` | the menu shows real data as every other shipped entry does; the tests need planted numbers to assert against, and FormatoKit has no HDF5 writer, so the generated set is in memory, not a file |
| D-SEM-24 | 2026-11-06 | P1-06's scan map is the mean intensity of every pattern; P1-07 replaces it with the virtual BSE and adds the tiles, the bottom pane, ⌘P's pinned list and the ROI tool | the design's first picture is the virtual BSE (§2); the mean is its one-tile case and lets the room land before `VirtualBSEImaging` exists, with no placeholder in the code |
| D-SEM-25 | 2026-11-06 | One value for every pattern file: `OxfordBinaryReader` and `EDAXOpening` return `EBSDDataset` with the patterns left in the file (`EBSDPatternSource.Layout.records`: fixed-size records, read by map position through `EBSDPatternReader` as HDF5 datasets are); `CTFReader` and the `.ang` map fill `EBSDCrystalMapData` (Euler angles in radians, `x`/`y` coordinates added; `EBSDPhase` gains `id` and `formula`); `EBSDPatternSet` and `CrystalMapData` are gone. `.ebsp`/`.up1`/`.up2` route to the Patterns room with the `.ctf`/`.ang` of the same name as the crystal map; a `.ctf`/`.ang` opened alone opens the patterns next to it or is refused with the sentence that names them | the Patterns room reads one type through `EBSDPatternAccess` (P1-06, P1-07); a map without patterns has nothing to draw there, and the Maps room (M3) reads maps on their own when it lands; supersedes the own-type part of D-SEM-19 (macTEM#142) |
| D-SEM-26 | 2026-11-06 | No stop at the phase-1 gate and no 24 h objection window at later gates: each gate posts its figures beside the references for review and the next wave starts as soon as its prerequisites are on `main` (`briefs/README.md`, phases 2 to 8 written now) | Paul, 2026-11-06 22:32: "why stop until i say continue? … finish macEM fully"; numbered 26 because 21 to 25 are taken by open PRs (#144, P1-07) |
| D-SEM-30 | 2026-11-06 | NLPAR (`NLPAR`, brief P2-05) computes in float32 with pyebsdindex 0.3.10.1's own float64 steps (the neighbour count of the noise estimate, the distance normalisation's divisor, the weight's `exp`) and its order of every sum, not on a float64 reference path; no Metal path | the normalised distance subtracts n · (σ₀² + σ₁²) from a float32 sum of about 2700 squares, which cancels most of its digits, so a float64 port lands further from the reference than pyebsdindex's own rounding; the same types reproduce σ, the distances, λ and the denoised set bit for bit in a numba model of the port (`emit.py` m2/nlpar-*); the 55 x 75 set is about 1.3·10⁹ float operations, parallel over columns, well under the brief's 2 s threshold for Metal |
| D-SEM-31 | 2026-11-06 | NLPAR runs pyebsdindex's tiles (`_calcchunks`) with the tile budget fixed at its 32e9-byte cap; an axis whose tiles are narrower than the search window runs as one tile; a window larger than the scan is refused | pyebsdindex's per-tile saturation level and neighbour lists show at the tile seam, so the same tiles give the reference's numbers; its budget is min(32e9, RAM / 4), and fixing the cap keeps the result independent of the machine; on tiles narrower than the window pyebsdindex indexes outside the tile (undefined), so the 3 x 3 fixture's bundle holds the estimate and λ only |
| D-SEM-32 | 2026-11-06 | The Ni 20 kV master pattern of figure F15 and of the demo data is kikuchipy's in-package copy (`ni_mc_mp_20kv_uint8_gzip_opts9.h5`, 401 x 401 px, uint8, both hemispheres, 908 KB, md5 as kikuchipy's registry), committed as a fixture and shipped in `DemoData/`; the float32 Zenodo file (record 7498645) stays a manual fetch for phase 4 | zenodo.org is refused by the cloud sandbox (D-SEM-10); the in-package copy is the same EMsoft simulation that kikuchipy's own docs project (`nickel_ebsd_master_pattern_small`), fits under 1 MiB (D-SEM-14) and is CC BY 4.0 inside a GPL-3.0 package |
| D-SEM-33 | 2026-11-06 | An ECP master pattern's Lambert dataset of rank 4 is read as (numset, energy, y, x) like EBSD and TKD; the ECP parity covers the whole-energy Lambert and every stereographic reading | kikuchipy 0.13.1 does not prepend the numset slice for ECP, so its energy pick lands on the numset axis and returns an empty array; reproducing an empty read is not a reader |
| D-SEM-34 | 2026-11-06 | Projection: the float64 CPU path (`MasterPatternProjection.project`) is the reference for every output type; a float32 Metal path (`MasterPatternProjectionMetal`, kernel compiled from source, precise math) serves `patternsFloat32` from 10⁶ pattern pixels, held to the CPU path within 1e-3 on the -1 to 1 scale; F15 is kikuchipy's docstring example plus three orientations on the north-star detector | D16; float32 Lambert coordinates on a 401 px pattern move an interpolation weight by about 1e-5 px once 1 - |z| is taken as (x² + y²) / (1 + |z|), which avoids float32 cancellation near the pole (emulation 3.2e-5 at most; the naive form measured 2e-3 on the GPU); kikuchipy has no float32 projection to take a tolerance from; the docs give no Ni orientation for this detector, so the three are chosen and named in the bundle |
| D-SEM-35 | 2026-11-06 | The orientation core (P3-01) is orix 0.15.0 ported into TEMCore (`Sources/TEMSEM/Orientation/`) as plain float64 Swift loops on `SIMD4<Double>` quaternions, not DiffractoKit's `DiffractoOrientation` and not Accelerate; `PointGroup.axisOrders` groups rotation axes by their 10-decimal rounding where orix's `get_axis_orders` compares them exactly; `reduce` keeps orix's loop for two different groups | DiffractoOrientation is matrix-based, holds the proper Laue groups only and returns the smallest-angle equivalent where orix does not, so it cannot be held to orix's numbers; the kit-boundary gate (D15) keeps Accelerate and simd out of the app and a quaternion loop is cheap (a 1000 x 1000 map reduces in one pass over 12 to 24 elements); exact float comparison of axes would split a four-fold axis on a 1-ulp product difference, rounding gives orix's intended orders (all 41 group objects and 69 zones match orix within 1e-10); parity is the claim of every SEM port, so orix's reduce is kept and its multi-phase caveat stated in docs/parity.md. Since 2.6.1 (#850) the port lives in DiffractoKit's `DiffractoOrientation`, unchanged |
| D-SEM-36 | 2026-11-06 | The image quality and average neighbour dot product maps (`PatternQuality`, figure F3) match kikuchipy within rtol 1e-5 on kikuchipy's own input patterns; the end-to-end F3 chain on the app's own corrected patterns within rtol 1e-2 (IQ) and 5e-3 (ADP); both maps run on the CPU in float64 without a Metal path | the image quality moves about 5e-4 relative when 0.2 % of the pixels shift by one grey level, so D-SEM-18's background differences propagate into the chain (float64 replica: 5.3e-3 and 1.1e-3 at worst); the function itself agrees to 1e-7 (IQ) and 6e-7 (ADP); 4125 patterns of 60 x 60 take well under a second (`docs/parity.md`, Pattern quality) |
| D-SEM-37 | 2026-11-06 | Orientation sampling (P3-05) is orix 0.15.0's cubochoric `get_sample_fundamental` and `get_sample_local` ported into TEMCore (`OrientationSampling`), the grid filtered while it is made and its outer index split across cores with the bands joined in index order; the bundle `m3/orientation-sampling` keeps every stride-th row of a large sample (at most 1500 rows plus the last) beside its exact count | orix's (2N)³ grid at 1.5° is 5.8 M points, so making the whole grid before the zone test would hold about 190 MB where the m-3m sample keeps 243 129; joining the bands in order keeps orix's order, so `unique` keeps the same first appearances; the full m-3m 1.5° sample is 7.8 MB, over D-SEM-14's 1 MiB, and an exact count with rows spread over the whole order catches a moved boundary, a changed loop order or a missed normalisation as surely as every row |
| D-SEM-40 | 2026-11-06 | The inverse-pole-figure key image (P3-02, `DirectionColorKeyTSL.keyImage`) draws the exact TSL colour of every pixel's direction on orix's grid (its extent, 0.001 step, row order), where orix's `_create_rgba_grid` interpolates the colours of a 2° sphere sampling with scipy's cubic `griddata`; the Euler colour key is orix's `EulerColorKey`, not DefDAP's `calc_euler_colour` | the exact image is the one whose colours the map's pixels carry (orix's own map colours come from `direction2color`, held here within 1e-6); orix's interpolation differs from it by up to 0.048 inside the sector (13/255), so the brief's 1/255 against orix's image would need Qhull's triangulation and Clough-Tocher ported for a less correct picture; the bundle keeps orix's image and the test holds 99 % of its pixels within 0.05; orix is in the pinned parity stack and DefDAP is not, and both divide the Bunge angles by the Euler region's maxima |
| D-SEM-46 | 2026-11-06 | `EBSDDetectorGeometry.rMax` keeps kikuchipy 0.13.1's corner list, which takes the upper-left corner twice and never the lower-left (x_min, y_max) | parity is with the pinned reference, not with what it meant; the two differ only when PCx and PCy are both above 0.5 (Bruker), and phase 4's indexing reads r_max where kikuchipy does. Reversal: follow kikuchipy when it lists the fourth corner |
| D-SEM-47 | 2026-11-06 | TKD has no geometry type of its own: it is `EBSDDetectorGeometry` with the sample tilt near or below zero and the detector tilt as measured, as kikuchipy's `EBSDDetector` takes it; the TKD parity cases are five set-ups emitted from kikuchipy (it has no TKD test). The moving-screen bundle (figure F5) is emitted from the marked points and the 480 x 480 shape, no download | one rotation and one projection serve both techniques, so indexing and simulation cannot drift apart between them; the calibration reads nothing of the patterns but their shape, so the unit job needs no data and the figure script draws the fetched patterns |
| D-SEM-48 | 2026-11-06 | `CrystalMap` (`Sources/TEMSEM/CrystalMap/`) is orix's `CrystalMap` with its `is_in_data` mask, one type for every reader and every indexing result; figure F7 is the histogram of the neighbour disorientation angles of orix-data's Ti map (horizontal and vertical pairs, 622) on 1° bins from 0° to 94°, counts exact; the reference takes the pairs as flat arrays, because orix 0.15.0's subtraction of 2D-shaped orientations (`O[:, 1:] - O[:, :-1]`) returns the angles in a permuted order (same histogram, wrong pair per element), and the flat pairs agree with `angle_with` | orix's tutorials pair neighbours this way and state no bins; 1° bins up to the first whole degree above 622's largest disorientation (93.84°) show the low-angle peak and the twin peaks, and no angle lies within 6.5e-7° of an edge, so exact counts are a fair claim; keeping orix's mask keeps every slice in its place in the grid for the Maps room |
| D-SEM-53 | 2026-11-07 | Every EBSD reader hands its orientation map over as `CrystalMap` (D-SEM-48): `EBSDDataset.crystalMap`, `CTFReader.File.map` and `ANGMap.map`; `EBSDCrystalMapData` and `EBSDPhase` are gone (`CrystalPhase` in a `PhaseList`), the h5ebsd map takes x and y from the file or the scan grid, and the generated demo scan carries a one-phase Ni map from its planted grains | one type for the Maps room and the indexing results; each reader's phase list is then matched to its data as orix matches it (`not_indexed` included), which the reader truths already hold; supersedes the `EBSDCrystalMapData` part of D-SEM-25 |
| D-SEM-54 | 2026-11-07 | The crystal map writers (P8-01, figure F18): `.ang` is orix 0.15.0's `file_writer` to the byte (phases reversed, EDAX point-group aliases, numpy's 5-decimal rounding, float32 property columns, orix's not-indexed values, coordinates restarted at 0 on the data extent), the app writing `OPERATOR: macTEM` where orix writes its version; `.ctf` follows AZtec's Channel Text File layout as orix's reader reads it, stated once in `tools/parity/sem/ctf_writer.py` (Euler in degrees at 4 decimals, phase 0 and Euler 0 where not indexed, Bands/Error/MAD/BC/BS from properties of those names, else 0 with Error 3 where not indexed, Laue id from the point group, space group or 0). F18 holds when our bytes equal the reference's and orix reads the reference back with the original's shape, steps, phases, indexed points and rotations within the written precision. The HDF5 writers (orix HDF5, kikuchipy h5ebsd) are not shipped (issue #184): both store orix's `is_in_data` as a boolean array (h5py's int8 enum), which orix reads as a mask, and FormatoKit 0.12's `HDF5AppendWriter` writes a boolean only as a scalar; an int8 array would be read by orix as fancy indices, not a mask, and the program changes no kit | nothing in the pinned stack writes `.ctf` (orix `writes = False`, kikuchipy and rosettasciio none), so the reader that will open the file is the judge; byte equality with a reference that orix round-trips makes orix's round trip ours without a Python step in the Swift test. Reversal: when orix ships a `.ctf` writer, match it and regenerate `m8/write-ctf-*` |
| D-SEM-55 | 2026-11-07 | Grains, KAM and GOS (P5-01, `Sources/TEMSEM/Grains/`) are DefDAP 1.3.1's `find_boundaries`, `find_grains`, `build_neighbour_network`, `calc_kam` and grain average orientation / GROD ported literally (DefDAP's symmetry tables and order, its flood-fill stack order, so grain labels and point order equal DefDAP's, not only up to relabelling); three departures: boundaries take the symmetry of each pair's phase (DefDAP: the primary phase's, its own TODO), the default KAM is symmetric (four first neighbours of the same indexed phase, smallest angle over the symmetry, neighbours above 5° dropped, mean of the angles) with DefDAP's kept as `.defdap`, and GOS is the mean GROD angle with DefDAP's mean cosine kept as `averageCosine`; F11 and F12 are on orix-data's Ti map (boundaries 10°, grains of at least 10 points), the nickel map follows when phase 4 indexes it | DefDAP's `calc_kam` ignores crystal symmetry (its docstring says so), which on the Ti map reads a mean KAM of 4.1° where the symmetric one reads 2.4°, so its number is kept for parity and not shown as the default; a KAM over a boundary measures the boundary, not lattice curvature (Wright, Nowell and Field 2011), hence the threshold; the per-phase symmetry equals DefDAP on every map whose phases share a structure (both parity maps) and is right where they do not; the brief's F11 dataset is the Ti map, and orix has no grain segmentation to reproduce on the nickel map before indexing exists |
| D-SEM-56 | 2026-11-06 | The Patterns room's pass over the scan computes the whole-detector sum and every tile of the chosen grid at once (`VirtualBSEImaging.images`); the mean map is that sum over the pixels; a grid change runs the pass again; the colour mix is kikuchipy's `get_rgb_image` with its defaults (normalise, no percentiles) and is drawn through the Metal view's RGBA path | one read of the file per grid, never one per tile; the north star's F1 is the 5 x 5 grid and the (2,1)/(2,2)/(2,3) mix, so 5 x 5 is the grid on open; percentiles and alpha are not in the figure |
| D-SEM-57 | 2026-11-07 | The Patterns room's Map picker offers Image quality and Average dot product (P2-03, F3) of the patterns as stored, computed by their own pass the first time either is picked (both maps in one pass, two reads of the file a row at a time), labelled "(raw patterns)" in the map's title and an inspector note, until P2-01's processing gives the room corrected patterns to feed them. Since macEM#192 (2.1.0) a landed Process run remakes both maps from its patterns, titled "(processed patterns)"; before a run they stay the patterns as stored | the brief puts both maps in the room on the demo scan now and the processing pane is a separate brief; computing them on every open would double the opening pass for a map most users never pick; the numbers are kikuchipy's for the same input (rtol 1e-5, `m2/quality-kikuchipy-h5ebsd`) |
| D-SEM-58 | 2026-11-07 | Patterns room processing (P2-01): the pattern pane shows the shown pattern raw or through the current pipeline, computed on the fly from the raw pattern; `Process` writes the whole processed scan into memory (not yet the `.mactem.h5` sidecar of the design); the dynamic background's std defaults to kikuchipy's own default (pattern width / 8), not the tutorial's 8; a file with no static background starts on the scan's mean; the intensity stage is one of Off, Rescale, Normalise; rescale and downsample reproduce kikuchipy's fastmath arithmetic (product with the reciprocal, float32 binning) | a row's change is visible at once on one pattern without a run; the sidecar is a follow-up issue; `Process` on the demo scan then reproduces F2 exactly as `remove_dynamic_background()` does by default; with the reciprocal the uint8 results are exact against kikuchipy, with a plain division 6 % of a full-range pattern moved one grey level |
| D-SEM-68 | 2026-11-07 | Pole figures, IPF densities and the ODF (P5-02, figure F13, `Sources/TEMSEM/Texture/`): the densities are orix 0.15.0's `pole_density_function` as it is (equal-area histogram smoothed by scipy's `gaussian_filter`, not the de la Vallee Poussin kernel the brief names, which orix uses nowhere); the ODF is the kernel density estimate of Hielscher and Schaeben (2008) with MTEX's de la Vallee Poussin kernel (half-width 10°, every orientation and every proper symmetry element summed, no cut-off), its reference written in `texture_cases.py` on orix's rotations because orix has no ODF; Ti takes the hcp families {0001}, {10-10}, {11-20} and sections φ2 = 0°, 30°, 45°, the brief's {100}, {110}, {111} go to the cubic case; a vector within 1e-12 rad of a bin edge may land one bin over (the tests allow exactly those the bundle counts, and compare the smoothing on orix's own counts); TEMCore returns density values and rasters (`TextureRaster`, NaN outside), the Maps room colours them with the shared colormap, not RGBA from TEMCore | the brief's kernel is the ODF's, and parity is with what orix computes; F13 on the ODF needs a reference and the formula is closed, with two checks that do not rest on it (mean 1 mrd over a uniform sample, the identity's peak); {100}/{110}/{111} of hcp Ti are not the families anyone plots; the Ti map's Euler angles carry two decimals, so integer φ1 puts basal poles exactly on 1° azimuth edges, where the last bit of atan2 differs between libms; TEMCore cannot import MacEMUI's colormaps (layering), and the shared colormap keeps the Texture tab's colours the same as every other map's. Reversal: a cut-off at the kernel's tail when a 1000 x 1000 map's ODF is too slow, held to the same rtol 1e-4 |
| D-SEM-69 | 2026-11-07 | NLPAR joins the Patterns room's pipeline as its last stage, after the per-pattern stages and binning, over the whole processed scan in `Process`; its output is float32 and λ is `opt_lambda`'s median; the pattern pane shows NLPAR only from a current run, never as a one-pattern preview | NLPAR averages neighbours, so it needs the scan; running it after binning keeps it cheap (a quarter of the work at bin 2) and on the patterns the indexer will read; pyebsdindex's own pipeline denoises the patterns it indexes |
| D-SEM-70 | 2026-11-07 | Hough indexing (P4-01) is pyEBSDindex 0.3.10.1's CPU path ported into TEMCore (`Sources/TEMSEM/Indexing/`) in float64, the vendor fixed to "KIKUCHIPY" (Bruker PCs in, the orix frame out, as kikuchipy's `hough_indexing`), the rho mask fraction in [0, 1); ties broken stably; the tests hold band families and symmetry-reduced misorientations, not library variant indices, because symmetry-equivalent trial rotations tie and pyEBSDindex's float32 scores pick among them arbitrarily. No Metal path unless a release build takes over 5 s on the 55 x 75 scan (the brief's bound) | parity with the pinned reference within its float32 rounding: a float64 replica matched all 4124 indexed points within 1.3e-5° on kikuchipy's patterns, every matched-band count equal. Reverse if a pinned pyEBSDindex changes the voting or the frame, or users need EDAX/Oxford PCs without conversion |
| D-SEM-71 | 2026-11-07 | A Hough-indexed scan is `HoughIndexer.Map` (rotations as orix takes them, fit, CM, PQ, matched bands per point) until the orix `CrystalMap` port (P3-03) is on main; carrying the result into a `CrystalMap` is a follow-up issue | one PR per issue and no stacking on another open PR; reverse when P3-03 merges first |
| D-SEM-72 | 2026-11-07 | Dictionary indexing (`DictionaryIndexing`) ranks equal scores by the lower simulation index and NaN scores last; a point the navigation mask leaves out gets score NaN, simulation index -1 and the identity rotation, and is not in the `CrystalMap`'s data (its `isInData` false, as orix's `is_in_data`); the float64 CPU product is the reference and a float32 Metal product (`DictionaryIndexingMetal`, 1e-5 of the CPU's scores) runs from 10⁹ products on the automatic backend | kikuchipy breaks ties by an unstable `argsort` and leaves masked rows as `np.empty`'s garbage; a fixed order makes the result independent of the chunk size, which the memory budget chooses; the score matrix is the whole cost (4125 x 11 935 x 3600 for F9), so the GPU pays there and nowhere smaller |
| D-SEM-73 | 2026-11-07 | Figure F9 indexes nickel_ebsd_large against kikuchipy's in-package uint8 Ni master pattern (D-SEM-32) projected onto the F15 detector for orix's m-3m cubochoric sample at 4° (11 935 patterns), keep_n 5; the whole-scan test runs the app's own background chain and holds the best match equal at 99.5 % of points and the best scores within rtol 1e-2, while the 3 x 3 cut and a 6 x 6 block on kikuchipy's corrected patterns hold rtol 1e-4 and exact indices | the float32 Zenodo pattern is not reachable from the cloud; 4° keeps the dictionary under a minute on a hosted runner without a GPU and draws the same grains; a one-grey-level perturbation of 0.2 % of kikuchipy's corrected pixels (D-SEM-18's size) moved the scores 1.04e-3 and 2 of 4125 best matches, but the app's own chain (CI, 7 Nov) moved weak points (score near 0.1) up to 6.1e-3, as D-SEM-36's chain moved image quality 5.3e-3, so the bound is rtol 1e-2 as there, and the exact-input cases keep the function itself at the brief's 1e-4 |
| D-SEM-76 | 2026-11-06 | The SEM-EDS map readers (Bruker `.bcf`/`.spx`, EDAX `.spd`/`.lsd`/`.spc`, JEOL `.pts`/`.eds`/`.img`/`.map`/`.asw`) live in TEMCore (`Sources/TEMSEM/EDS`) and hand the EDS room a `CSRSpectrumImage` of their own, not SpectroKit's `SparseSpectrumImage` | the program's rule is no kit changes, and `SparseSpectrumImage`'s initialiser is package-only; a 512 x 512 x 4096 JEOL map holds about 90 000 counts, so a dense cube (4 GB of UInt32) is not an option. Reversal: once SpectroKit opens its sparse store, the readers hand that over and the CSR type goes. Amended 2026-12-21 (#853): the readers and the store are FormatoKit's (`FormatoEDS`, `EDSSparseSpectrumImage`), which the app conforms to SpectroKit's `SpectrumImage` |
| D-SEM-77 | 2026-11-06 | Counts are held as UInt32 whatever dtype rsciio reports (uint8/uint16 for a `.bcf` by its map depth, uint64 for an `.spx`); the dtype is kept as metadata and compared against rsciio, the values compared exact. JEOL `.pts` reads with `SI_dtype=uint32, read_em_image=True` (rsciio's default is uint8 with no image) | rsciio's estimated depth never overflows on its own test files (checked: equal sums), and a reader that wraps counts would lose X-rays in a deeper map; the JEOL default wraps after 255 counts in a channel and drops the S(T)EM image the room shows as its scan image |
| D-SEM-78 | 2026-11-06 | An EDAX `.spd` or `.lsd` without its `.spc` beside it is refused at the EDS room's door; rsciio reads it with an uncalibrated axis | the room's lines, windows and quantification are in keV; an axis in channels would place every line wrong without a word |
| D-SEM-79 | 2026-11-06 | RosettaSciIO's test files are committed under `tools/parity/sem/fixtures/rsciio` where under 1 MB, plus `bcf-edx-ebsd.bcf` (1.2 MB, the only version 2 `.bcf` without zlib); the 18 MB EDAX maps and the JEOL `.pts` streams are committed as cuts (`make_fixtures.py`: 8 x 8 windows of the maps, the first 4 and 2.5 frames of the stream), the whole files are downloaded datasets (`data-manifest.txt`) checked in the nightly | every reader case runs in each unit run without a download; the cut files are still files rsciio reads, so the reference stays rsciio's own reading. Amended 2026-12-21 (#853): FormatoKit holds the whole set with the readers' bundles; the app keeps the files its own tests open, none over 1 MB |
| D-SEM-80 | 2026-11-07 | The Maps room (P3-04) takes the SEM plan's fixed key ⌘8 and Results moves to ⌘9, leaving ⌘7 free for the Indexing room that lands next (Patterns ⌘6, Indexing ⌘7, Maps ⌘8, Results ⌘9); an `.ang` or `.ctf` with no pattern file of its name beside it opens in the Maps room (it was refused), a pattern file that carries a crystal map of its scan's size shows it there too, and closing the patterns closes that map; orix-data's `sdss_ferrite_austenite.ang` ships as the room's demo map (CC BY 4.0, `--demo-ang`); the colour key's corners are labelled with their directions only for the cubic groups; a map without patterns shows the shown point's unit cell in the sample frame where the pattern pane would be | the keys stay put when Indexing arrives instead of shuffling twice; a lone map was the one SEM file the app refused; the sdss map is the F6 map and the smallest public two-phase map with a licence; a non-cubic sector's corners need the lattice to be named as orix names them, so they stay unlabelled until a test against orix holds them; the unit cell reads the orientation without a pattern |
| D-SEM-81 | 2026-11-07 | A Hough-indexed scan becomes a `CrystalMap` through `HoughIndexer.crystalMap(_:steps:scanUnit:)`, as kikuchipy 0.13.1's `xmap_from_hough_indexing_data` builds it (the indexer's phases with Tableau colours, `not_indexed` and the identity rotation where phase is -1, properties fit, cm, pq, nmatch, x and y on the scan grid); `HoughIndexer.Map` stays as the per-band record beside it | the Maps and Indexing rooms read one map type (D-SEM-48, D-SEM-53); the band detail (matched variants, per-band fit) has no place in orix's map and the Indexing room's band overlay needs it; supersedes the interim of D-SEM-71 |
| D-SEM-83 | 2026-11-07 | The Indexing room (P4-04) indexes the patterns as the Patterns room's pipeline makes them: its processed scan in memory when it is current (the only way NLPAR reaches the indexer), else each stored pattern through the pipeline's per-pattern stages as it is read (`PatternPipeline.apply`, the numbers `Process` writes), else as stored when no stage is on; NLPAR on and the scan not processed is refused ("Process the scan in Patterns, then Index"). The PC is the mean of the file's per-point PCs (kikuchipy's `pc_average`), the sample tilt and camera elevation the file's. The Hough defaults are kikuchipy 0.13.1's tutorial (figure F8): 10 bands, σ 2 and 2 cells, 90 × 180 bins, 15 % ρ mask, 2° tolerance, early exit at 10 (the design said 9, pyEBSDindex's bare default). Reflectors follow pyEBSDindex's lists: HCP for space groups 168 to 194, BCC for the I-centred cubic groups, FCC for every other (its `addphase` default). Phases come from the file's crystal map, DiffractoKit's `CrystalPresets` (Ni, Al, Cu, Au, Fe-α, Si, Mg) or a CIF with a space group number | one source of truth for processing (the Patterns room's), so F8 through the room is F8 of the parity bundle; the tutorial's settings are the ones the parity bundle holds; a list pyEBSDindex cannot build (4-index HCP on a cubic group) is refused before it runs |
| D-SEM-84 | 2026-11-07 | The Indexing room is ⌘7 between Patterns and Results; Results keeps ⌘9 (Maps takes ⌘8). Its map layers are IPF-Z, IPF-X, IPF-Y (orix's TSL key of the phase's point group), Phase, CI, Fit, Matched bands and Pattern quality (grey from the smallest to the largest over the points reached); not indexed is black as orix draws it; a point not yet reached shows the Patterns room's mean map dimmed. No OSM layer (kikuchipy's orientation similarity map needs several solutions per point, which only dictionary indexing keeps) and no Backend control (the port is CPU float64; Metal waits for a measured need). Hough is the one method until dictionary indexing (#181) lands: no Method control and no disabled placeholder. The bottom pane holds the Results table beside the Bands table of the pattern on screen (the design's Log tab, pyEBSDindex's band list), no tabs; Compare and Dictionary come with dictionary indexing. Export: Map PNG, Results CSV, EDAX .ang and Oxford .ctf (the run's rows reached as `HoughIndexer.crystalMap` builds them, D-SEM-81, with the room's phase colours; .ang IQ from pq, CI from cm, fit from fit; .ctf Bands from nmatch and MAD from fit, 0 where not indexed), Method JSON; the hand-off to the Maps room follows the Maps room. The Bands table and overlay name a band's family only where the assignment matched it within the tolerance (the bands `nmatch` counts), and its fit only for the bands the QUEST fit weighed | the room ships with what Hough produces and nothing that cannot run yet; a disabled method or tab would be a placeholder; the shortcuts are the plan's fixed keys so they never move again |
| D-SEM-86 | 2026-11-07 | Refinement (P4-03, `EBSDRefinement`) ports kikuchipy 0.13.1's default solver only, SciPy's local Nelder-Mead (`NelderMead`, step for step); NLopt and SciPy's global optimisers are not ported. It runs on the CPU, one pattern per core. The map's phase is checked against the master pattern's by space group and point group, not by name or atoms (kikuchipy compares the whole `Phase`) | kikuchipy's documented default and tutorials use `minimize`/Nelder-Mead; each evaluation projects one detector-sized pattern, too small for the Metal path to pay (D16); a Hough phase carries no atoms, so kikuchipy's check would refuse every Hough map the app hands over. Reversal: port NLopt's variant or a global method when a user's data needs it |
| D-SEM-87 | 2026-11-07 | Refinement parity: the NCC sums in float64 over kikuchipy's float32 patterns; orientation-only and PC-only runs are held point by point (0.1°, rtol 1e-4), the six-variable joint run by its spread (90 % within 0.1°, all within 1°; 90 % of scores rtol 1e-4; 90 % of PC values rtol 2e-3), evaluation counts not compared | kikuchipy's float32 fastmath sums have no reproducible order; a float64 replica of kikuchipy meets the three-variable bounds on every point (0.005°, 5e-4) but scatters a few joint-run points into neighbouring optima (up to 0.38°, PC 1 %), where both answers are minima of the same objective. Reversal: a bit-reproducible reference would allow point-by-point bounds on the joint run |
| D-SEM-88 | 2026-11-07 | The orientation similarity map (`OrientationSimilarityMap`, kikuchipy 0.13.1's `orientation_similarity_map`) and the merge of dictionary-indexed maps (`DictionaryMapMerge`, `merge_crystal_maps`) work on `DictionaryIndexing.Result`, which keeps all keep_n matches per point (the app's `CrystalMap` holds one rotation per point); the merge hands a `CrystalMap` of the best match. The OSM refuses a line scan and a map with points out of data, the merge a single map, a single point and a point out of data in every map (kikuchipy raises or squeezes its arrays to another shape on each). Phases are equal by name, space group, point group and lattice (`np.allclose`): the app's phases carry no atoms, which kikuchipy also compares. kikuchipy's not-indexed step does nothing with navigation masks (it assigns into a copy) and dictionary results are always indexed, so it is left out | figure F9 and the Indexing room get the OSM and multi-phase dictionary maps exactly as kikuchipy computes them (`m4/orientation-similarity-map`, `m4/merge-crystal-maps`, exact) | two phases of one name that differ only in their atoms merge as one phase; a 1D OSM would need kikuchipy to support it first |
| D-SEM-91 | 2026-11-07 | The Indexing room's Method is a full-width `Hough · Dictionary` segmented control with the caption `Dictionary needs a master pattern` while none is open (it replaces D-SEM-84's "no Method control"); the picked method's section follows it (Hough or Dictionary). Dictionary indexing takes exactly one phase on and a master pattern of that phase's space group (kikuchipy indexes one phase per dictionary; several phases are separate runs it merges, which #221 ports); a mismatch is refused ("The master pattern is for ni (space group 225), the phase is Fe (α) (space group 229)."). The master pattern is an EMsoft EBSD or TKD file read as kikuchipy reads it for a projection (Lambert, both hemispheres, every energy), opened from the section; the shipped Ni 20 kV one opens with the first dataset and every master pattern stays open across datasets (it is not the dataset's); an ECP file or any other file is refused with its name. The energy is the master pattern's one energy, or with several the scan's beam energy (refused outside them), or the highest when the scan states none (kikuchipy's default; a beam energy of 0, which kikuchipy's h5ebsd writer stores when it has none, is none). The detector is the file's: the indexed pattern shape with the binning folded in, the tilts, and one projection centre, the mean of the file's (as Hough, D-SEM-83; the projection takes one centre for a dictionary). The defaults are figure F9's: orix's cubochoric sampling of the phase's point group at 4° (coarser does not hold on the demo scan's 60 × 60 patterns: kikuchipy itself lands a median 31° from its 4° result at 6° and 45° at 10°, measured 2026-11-07; 11 935 orientations of m-3m; the design's 2° is 100 347, 8.4 times F9's work, one field away), NCC, keep 5 (F9's keep_n; the design's 1 would leave an orientation similarity map nothing to compare), no signal mask; resolution 1° to 15°, keep 1 to 50; the signal mask is `None · Circular` (kikuchipy's negated circular window; the design's `From file` has no file format to read). No Backend control: `DictionaryIndexing` takes the GPU from 10⁹ products (D-SEM-72). The Chunk row shows how the memory budget cuts the dictionary | figure F9 on screen with at most one field changed; a phase and its master pattern belong together, so a mismatch is refused before it runs instead of indexing against the wrong crystal; the shipped master pattern makes the demo scan indexable without a download |
| D-SEM-92 | 2026-11-07 | A dictionary run reads the scan in blocks of rows whose patterns fit 128 MiB as float64 (the demo scan is one block) and matches each block against the whole dictionary, projected chunk by chunk inside `DictionaryIndexing` (its 256 MiB budget); a point's scores do not depend on the other points, so a block gives what the whole scan gives and F9 through the room's plan holds F9's thresholds. The backend (float64 CPU or float32 GPU) is `DictionaryIndexing`'s automatic choice made once for the run from the whole scan's work, so a short last block runs the path the others ran. The toolbar reads `Dictionary · k of n chunks · NCC` (n over every block); a block's rows land when its last chunk merges; Stop ends the run before the next chunk (a progress and cancellation hook in `DictionaryIndexing`'s chunk loop, which changes no number) and keeps the blocks landed, nothing of the block in flight. A point's best match is its solution: the rotation, phase 0, the score as its confidence; a point kikuchipy scores NaN (a pattern with no contrast) is not indexed. The layers are IPF-Z, IPF-X, IPF-Y, Phase, Score and OSM (CI, Fit, Matched bands and Pattern quality are Hough's and not offered for a dictionary result); OSM is kikuchipy's `orientation_similarity_map` with its defaults (every kept match, not normalised, the four nearest neighbours) through `OrientationSimilarityMap` (#221, D-SEM-88) on the rows landed, recomputed for each new block's rows and the row above them, so a finished run's map is kikuchipy's of the scan and a stopped run's is kikuchipy's of the rows kept; a point not indexed shows none, while its matches still count for its neighbours as in kikuchipy; the Results table shows the score under its metric's name, the simulation index and the OSM; the bottom pane's right half is the Best match pane (the point's best orientation simulated from the master pattern on the run's detector) in place of the Bands table, the design's Dictionary tab without tabs (D-SEM-84). The crystal map is `DictionaryIndexing.Result.crystalMap` (kikuchipy's) in the room's phase colour, a not-indexed point `not_indexed` with score 0 so the files hold numbers; the .ang's CI is the best score (`scores`, the name orix's writer takes), with no IQ or fit; the .ctf carries the orientations and the phase; the CSV the score, the simulation index and the OSM; the Method JSON kikuchipy's and orix's arguments. A result is stale when its own method's inputs change; picking the other method does not stale it. The design's Compare view is a separate change | memory stays bounded for any scan and a large scan's map grows block by block, while the demo scan keeps F9's single pass; a stopped block has met only part of the dictionary, so its ranks would be wrong and it is dropped |
| D-SEM-96 | 2026-11-07 | The Indexing room's scalar layers (CI, Fit, Matched bands and Pattern quality for Hough; Score and OSM for a dictionary) are their values drawn as the image rooms draw a picture (it replaces D-SEM-84's grey ramp): a `Map Display` section (colormap `Gray · Inferno · Viridis · RdBu`, Viridis by default, the histogram with its window, gamma, Show Scale Bar) follows Display while a scalar layer is on; the window goes back to the full range at each layer change (each layer has its own units) while the colormap and the gamma stay, as the Patterns room's map keeps them; the legend is ShellControls' colour bar over the window's ends in the layer's units; the map PNG of a scalar layer is the pane's picture through the Image room's exporter (colormap, window, gamma, scale bar, calibration). A point with no value on the layer (CI, Fit, Score and OSM where not indexed; any point not reached) is NaN, drawn in the masked grey, and the legend says what the grey stands for; the map starts on Viridis (matplotlib's default, which orix's `CrystalMap.plot` draws a property with), since on Gray the masked grey reads as a value a third of the way up the window. The design's `Colour key` pop-up (`IPF · Euler · Phase colours`) is folded into Map: orix's Euler key is a layer, `Euler`, after the IPF layers (its legend the angle ranges of the Euler fundamental region of the proper subgroup, `R φ₁ 0–360° · G Φ 0–90° · B φ₂ 0–90°` for m-3m), and Phase colours is the Phase layer; IPF, Euler and Phase keep not indexed black and the dimmed navigator where not reached. ⌘C copies the Results table's selected rows (⌘A: all) as TSV: a header line of the table's column titles, then each row's cells as the table shows them, in its sort order, numbers in the reader's locale without grouping; the table selects several rows, a single row added to the selection pins its pattern and a wide selection leaves the pin | a grey ramp from the smallest to the largest value hid the contrast in CI, PQ and OSM that a window or a colormap brings out, and black for a point not indexed read as the lowest value; the Euler key has no sample direction, so a key pop-up beside Map would draw one Euler picture for IPF-X, IPF-Y and IPF-Z and repeat Phase as a key, while one pop-up names each distinct picture once (control placement §3); the header keeps the pasted columns readable, since they differ by method and the rows carry no labels, unlike the Results room's |
| D-SEM-97 | 2026-11-07 | The Indexing room keeps the last run of each method (`IndexingSession.runs`: an `IndexingRun` per method with its result, inputs, pattern source, PC, time, stop flag and plan); a run replaces only its own method's, so a Dictionary run no longer drops the Hough map, its Bands families, its .ang, .ctf and method record. The room shows the run in flight, else the picked `Method`'s run when held, else the latest; the map title names it (`Indexed map · Hough · IPF-Z`), Info adds `Also held`. A run shown in Maps is stale only when a later run of its own method replaced it (`staleness(ofRun:method:)`, the sentence names the method; amends D-SEM-99). Compare (#230; design §3, §6) is a `Display › Compare` switch that puts it in the bottom pane in place of Results and Bands (no tabs, D-SEM-84, D-SEM-92; Patterns' Tiles switch is the precedent), with `A` and `B` pop-ups under it while on: `Hough`, `Dictionary`, and `File` when the dataset's crystal map lies on the scan's grid (the Maps room's guard); A Hough and B File by default (else Dictionary), picking B's source for A swaps them, switching on with A empty takes the shown run's method; a new dataset switches it off. A and B are drawn side by side on the Map layer when it is IPF-Z, IPF-X or IPF-Y (else IPF-Z), sharing one zoom and pan (View › Zoom stays the indexed map's); hovering either writes both solutions and their disorientation in the status line, and a click or a drag on either picks (amended 2026-11-11, D-SEM-110: hovering moved the pattern pane). Beside them, the histogram of the per-point disorientation: orix 0.15.0's `Orientation.angle_with` with each side's point group (for one group the same number as `Misorientation.angle` of `A - B`), on 1° bins from 0° to the first whole degree above the largest disorientation of the compared groups (63 for 432, 94 for 622, 181 for a cyclic group); the footer gives `numpy.median`, `numpy.mean(angle > 2°)` and what was left out. Phases pair when each side lists one phase of one Laue class (as kikuchipy compares two single-phase maps), else by equal name within one Laue class; a point not reached, not indexed, of a phase without a point group, or of unpaired phases is not compared. Compare waits while A's or B's method runs and is made off the main actor when the run ends, a pick or the layer changes. Parity `m4/indexing-compare-planted`, `m4/indexing-compare-nickel-large`. | Compare needs a second result, and a Dictionary run should not throw away the Hough map, its exports or Maps' view of it; Method already names what the verb runs, so it also names what the room shows. A switch keeps tabs and controls out of the centre (control placement §1) and keeps the pop-ups where the design put them. `angle_with` is how kikuchipy compares maps; it stays defined across two point groups, where subtraction's first-hit reduce does not. A Hough point that is not indexed has the quaternion (0, 0, 0, 0), which `angle_with` turns into 0°, so the phase index is the only mask. `.ang` phases never become room phases, so pairing by name alone would compare nothing against EDAX files. Fixed 1° edges set by the crystal put 2° on an edge and keep every demo angle at least 1.46e-5° (2.5e-7 rad) from an edge; 0.5° bins came within 3e-6°. The design's two footers disagreed (§3: 95th percentile; §6: fraction over 2°) and the issue takes §6. On the demo scan Hough against the file reads 0.44°, Hough against the 4° dictionary 2.37°, so §9 compares Hough with the file. Reversal: pair phases by space group and lattice (D-SEM-88) when files carry them, or bin finer once Paul's drive asks. |
| D-SEM-98 | 2026-11-07 | Dictionary indexing in the Indexing room takes every phase on (#231; it amends D-SEM-91's one phase): one dictionary per phase, each its phase's orientations (orix's sampling of its point group at the room's resolution, sampled once per point group) projected from the phase's master pattern on the run's one detector, with one backend for every dictionary (`DictionaryIndexingPlan.plans`, from the work of all of them); each block of rows is read once and matched against every phase's dictionary in turn, then lands as kikuchipy 0.13.1's `merge_crystal_maps` merges the phases' maps, with its defaults (`mean_n_best=1`, `greater_is_better=None`) and `simulation_indices_prop="simulation_indices"` (`DictionaryMapMerge.chosenMaps` and `picked`): each point takes the phase whose best score is highest, the first phase in the list on a tie (`np.nanargmax`), with that phase's keep_n rotations, scores and simulation indices (into that phase's dictionary). The OSM layer is kikuchipy's `orientation_similarity_map(merged, simulation_indices_prop="merged_simulation_indices")` with its defaults: every merged match (keep_n × phases per point), not normalised, the four nearest neighbours; computed block by block on each phase's own indices made distinct (phase i's index j is j · phases + i), which counts the same shared matches as kikuchipy's shift past the previous map's largest index (exact against `m4/merge-crystal-maps`' `_osm` arrays on the whole map; on the rows landed after each block, against the port's `merge_crystal_maps` and `orientation_similarity_map` of those rows; kikuchipy run on partial maps of 2 to 6 rows gave the same numbers, and it cannot make a one-row OSM, as orix makes a one-row map 1-D). Each phase on has a master pattern: the one picked for it under Dictionary (`<phase> master`, a pop-up of the files open, with its summary under it), else the latest opened of its space group, one of its name first, else the latest opened, which is refused with both space groups named; a pick or a newly opened file a phase takes stales the run; the open event says which phases take the file. The crystal map and its exports are kikuchipy's merged map (each point's phase, its best rotation, `scores`, `simulation_indices`); the phase list holds the phases that win a point, as kikuchipy builds it. The Phase layer, the status line, the Results rows, the CSV and the Best match pane (its header names the phase) read each point's phase; the toolbar and Info name the phase whose dictionary is being matched; the method record lists each phase's master pattern, energy, dictionary size and points won, and the merge; the end event gives the points per phase. Departures from kikuchipy: Keep 1 is allowed (kikuchipy raises on (M, 1) properties; the room keeps 1 as one column, parity run `best`); the choice compares the scores as the run made them (float64 on the CPU), not rounded to float32; a point no phase scores (NaN in every dictionary, where `nanargmax` raises) is not indexed; the phase list keeps the room's names and colours (they are unique in the room, so kikuchipy's collapse of an equal phase, its renaming of a different phase of the same name and its recolouring do not arise); the merged map keeps the room's (dy, dx) steps, where `merge_crystal_maps` passes `dx` as `dy` and `dy` as `dx`; Keep above a phase's dictionary size is refused. | kikuchipy indexes several phases as separate dictionary runs merged by `merge_crystal_maps`, and the issue asks for that recipe; the choice is per point, so a block of rows gets the choice the whole scan gives it, and the map grows block by block as for one phase; one backend keeps the phases' scores comparable (a float32 GPU map beside a float64 CPU map would bias the choice); distinct indices per phase avoid kikuchipy's shift, which depends on the rows landed, and give the same counts; a master pattern per phase is what several phases of different structure need, and the default picks the right file without a click when names and space groups match. Reversal: a per-phase backend, or Keep 1 refused as kikuchipy refuses it, if Paul's drive asks. |
| D-SEM-99 | 2026-11-07 | The Indexing room hands its run to the Maps room without a file: `Open in Maps`, a row of its own at the end of Export, shows the run's crystal map (`IndexingSession.crystalMap()`, the one the .ang and .ctf exports are written from: the rows reached, the room's phase colours, the scan's steps and unit, the run's values `cm`, `fit`, `nmatch`, `pq` or `scores`, `simulation_indices` as Maps layers) under the pattern file's name, at the pattern pinned in Patterns, with the live pattern pane beside it (a map on the dataset's scan, a stopped run's first rows too), and brings the Maps room to the front; it is refused while a run is going ("Stop the run or let it finish first") and before a row has landed ("Index first"). The Maps room holds one map of each source, the last map file opened, the dataset's own crystal map and the last run handed over, and its Maps section's `Source` row becomes a pop-up (`File · <name>`, `Hough · Indexing room`, `Dictionary · Indexing room`) when it holds more than one; a switch keeps the pinned point and the layer where the other map has them, else the origin and IPF-Z, and the Patterns room's pin follows the map's so the crosshair and the pattern pane show one point. The run shown is stale when the Indexing room has run again ("Open in Maps again to show the new run" once that run has rows, else "started another run since"), when the Patterns room's processing changed since, or when the Indexing room's phases or settings did: the map title reads `Map · IPF-Z · stale` and a note under Source names the cause; Maps keeps the run it was handed. Info names the run as the source, its Euler angles as converted from the run's rotations and its colours as the Indexing room's. A new dataset or a closed one drops its own map and the run; a run shown then gives way to the map file held, or the room goes back to its door | a snapshot with its run number lets the room say exactly when it is out of date without copying the Indexing room's state, and the crystal map is the export's source, so the orientations, phases and values in Maps are the files' point for point (the files keep only the columns their formats hold, and no colours); a run in progress grows row by row, so handing it over mid-run would show a map that is stale the moment it lands; keeping one map per source is what the design's Source pop-up needs (orientation-maps-room.md §2, §4) and lets a person compare the vendor's indexing with ours at the same point; Export is where the issue puts the link, and a row of its own keeps the file exports together |
| D-SEM-100 | 2026-11-07 | The Maps room's Segment (P5-04) is its toolbar verb: DefDAP 1.3.1's grain analysis (`GrainAnalysis`) of the whole map with the design's defaults (boundaries above 5°, grains of 10 points or more, KAM over first neighbours to 5°), then the Grains, KAM, GOS, GND and Schmid-factor layers join the Map picker, the boundaries (grain white, phase black) and the selected grain's outline draw over the map, and the Grains tab lists every grain (points, equivalent circle diameter, Bunge angles of DefDAP's mean orientation, GOS, largest Schmid factor, neighbours) with the ASTM E112 number from the mean lineal intercept. GND is DefDAP's Nye-tensor density from the primary phase's structure, shown as log₁₀ m⁻². A sliced map (points that do not fill its grid in row order) is refused with one sentence. Changed settings mark the analysis stale until Segment runs again. | DefDAP is the pinned reference and `m5/grains-sdss` holds it on the demo map at DefDAP's own settings (10°); the room's defaults are the design's. One verb keeps the heavy pass explicit, as Process and Index are; a stale mark avoids a silent re-run on every keystroke. |
| D-SEM-101 | 2026-11-07 | Slip in the Maps room: the Schmid factors and traces are for the map's own frame (the frame the IPF maps colour), not DefDAP's EDAX frame change; the load is a sample axis (X by default); each phase gets DefDAP's slip-system file by space group (225 fcc, 229 bcc, hexagonal with ⟨c+a⟩) or, for a cubic phase without one (EDAX .ang), by name (austenite or fcc → fcc; ferrite, martensite or bcc → bcc), and the inspector's new Slip section (after Grains) changes it per phase. The selected grain's traces are drawn through its centroid in DefDAP's colours. | The room shows one frame throughout; a hidden frame change would move traces against the map the user sees. The name rule makes the shipped steel map useful without a click; the picker corrects any wrong guess. The design's inspector has no Slip section: it sits after Grains, the section it depends on. |
| D-SEM-102 | 2026-11-07 | The Maps room's bottom pane has the tabs Key · Grains · Pole figures · ODF. Pole figures: orix 0.15.0's pole density function of {100} {110} {111} (cubic), {0001} {10-10} {11-20} (hexagonal) or {100} {010} {001}, upper hemisphere, 1° bins smoothed 5°, beside the IPF-Z density in the colour key's sector; ODF: φ₂ sections at 0°, 45°, 65° (cubic) or 0° and half the φ₂ range, de la Vallée Poussin kernel of 10° at 5° nodes, from at most 5000 points (a seeded random sample beyond; every k-th point aliased with the columns, macEM#615). Each figure in inferno from 0 to its maximum in multiples of random. Exports: Map PNG (now with the boundaries and a derived layer's range), Grains CSV, Texture PNG (every figure with its colour bar). The Histogram tab is a follow-up issue. | The families and sections are the textbook ones for the two systems the demo data have; the 5000-point cap keeps an ODF section under a second on a large map, and the caption says when it applies. |
| D-SEM-103 | 2026-11-07 | The SEM session report (P8-02, design export-and-reports §3, §4) is set from the Results room's SEM rows (`SEMSessionLedger`, App/): the dataset with its Calibration rows, the processing run with its stages in the inspector's words and its Output lines, the scan maps, each indexing run the room holds (the one on screen, then the other method's) in the Indexing room's Info words (now shared, `IndexingInfoFormat`), the orientation map, the SEM-EDS lines and composition, and every file the SEM rooms exported. The Results room shows them as a second native Table under the image's results, or alone when no image is open (the room is enterable with SEM results only); the inspector's Report section follows mac4DSTEM's Figure section (a checkbox per part with its count, Format PDF or Markdown, Title, Name me, one Export Report… button) and File › Export Session Report… is its twin. The PDF draws every exported picture from the bytes written; the Markdown links the exported files by name when they sit next to the report and by file URL otherwise, so the design's Embed/Link picker is the format (one choice less). Two numbers are aggregates of what a run stored: the indexed points' mean CI or score (the Results CSV holds them point by point); nothing is recomputed. Methods are cited only for the sections kept; each names its literature and its reference package with the lock's version (`SEMMethod`). Amended 2026-11-08 (macTEM#267): the report writes the numbers of the rows it sets with a decimal point and no grouping (`ExportSnapshot.labelLocale`, en_US_POSIX), as its Clock writes its times and the figures' labels their numbers; `SEMSessionLedger.rows(of:locale:)` threads that locale into the rooms' shared words, and the Results room keeps the reader's locale; the SEM-EDS rows take it too, with the EDS room's places. Output lines and an export's recorded settings are quoted as the room logged them. | The design asks for one report assembled from what the rooms hold and the session exported, never a number not on screen or in an export; mac4DSTEM's report UI is the model the program names. A Markdown file cannot hold a picture without inlining it, and a PDF that linked files would break when sent. Reverse: a per-figure Embed/Link choice if someone needs a self-contained Markdown (data URIs), or dropping the aggregates if they mislead. A report is sent and read on other Macs, so one spelling per file (the PNG labels' rule); reverse by passing the reader's locale from ExportPanels (one line). |
| D-SEM-104 | 2026-11-07 | The window keeps a session record (`SEMSessionRecord`, App/) that no room keeps: every file the Patterns, Indexing and Maps rooms write (room, what, the settings in the room's words, the methods, the PNG's bytes for a picture, where and when) and each SEM room's Output lines with their times. A room makes the record with the bytes; a save panel's export is kept only when the panel says where it wrote (`didWrite`), a journey's at once. The report's Versions section lists the app, the Swift packages it is built with (`SEMReferenceVersions.builtWith`) and the parity references (`SEMReferenceVersions.pinned`); a unit test holds the first to both `Package.resolved` files and the second to `tools/parity/sem/requirements.lock`, so a kit update changes the line in the same pull request. | The rooms kept only the last export's bytes and the Output pane only text; the report must list every figure of the session with its parameters and when it was made. The kits expose no version at run time and `Package.resolved` is not in the bundle; a list held by a test needs no build step. Reverse: bundling `Package.resolved` as a resource, or saving the record with the session file when sessions are saved. |
| D-SEM-105 | 2026-11-07 | The Maps room's Histogram tab (macTEM#239) counts KAM per point, GOS per grain or the equivalent circle diameter per grain in 40 equal bins (`numpy.histogram`'s rule, `AngleHistogram`): KAM from 0 to the KAM maximum, GOS and grain size from 0 to their largest value. Each selected grain's value is ticked under the bars, the caption gives the count and the mean from the bins, and Histogram CSV exports the bins. | KAM cannot exceed its maximum, so that range shows the whole distribution without empty bins; 40 bins read on the demo map's 102 grains and on a 10⁵-point map alike. Number-weighted grain sizes are what the table lists; an area-weighted view can be added if asked. |
| D-SEM-106 | 2026-11-07 | Several grains can be selected (macTEM#239): ⌘-click on the map adds or removes the grain under the pointer (a SwiftUI `SpatialTapGesture` with the ⌘ modifier, ahead of the plain click), and the Grains table selects several rows. All selected grains are outlined in one pass over the map, their values ticked on the histogram, and their mean orientations ringed on every pole figure of their phase (each pole turned into the sample frame and folded onto the upper hemisphere, as the density is). The Slip section shows the grain clicked or added last; a plain click returns to one grain. The IPF density and ODF sections carry no rings, and the Texture PNG none. | ⌘-click is macOS's add-to-selection gesture, as in Finder. Rings over the density say where a grain sits in the texture without a second figure. |
| D-SEM-107 | 2026-11-10 | An SEM spectrum is quantified by the shared EDS room itself, as a TEM one (Paul, 2026-11-10: SEM-EDS is mac4DSTEM's EDS room with minor changes); this replaces the `Line Intensities` and `Window Quantification` Settings sections of D-SEM-60. On open the elements the file names (`Sample.elements`) are picked in the room once it is at rest after Auto ID, which then searches again with them listed (amended 2026-12-29, #1445: its answer for the empty list named the file's own elements as uncorroborated), so the toolbar's Quantify, the results table and the maps serve it; the room's own k-factor choice applies, and with computed k it refuses lines other than K in the kit's words, so an SEM user types k as for a TEM one. exspy's background-window line table (since #854, 2026-12-21, SpectroKit 0.18.0's `EDSWindowPath` through `SEMEDSLineTable`) stays, read-only, as Info › `Line Windows` beside `SEM Conditions`, and in the Results room and the session report as before; the window composition is no longer offered. | One EDS room in both apps, one verb, results beside the spectrum (DNA 3, 4). What the room cannot do for SEM from the app alone, the L family by default at a low beam energy (exspy: the line below half the beam energy) and the background-window intensities as a Fitting choice, needs MacEMUI and is its issue. Reverse: the two Settings sections again, from D-SEM-60. |
| D-SEM-108 | 2026-11-10 | An SEM TIFF's Info › Acquisition shows each field once: the vendor rows (sem-image-room.md §5) and, above them, only the TEM readings they lack. A TEM row whose field an SEM row already shows (Instrument, Detector, HV, Magnification, Dwell, Date) is left out, and Camera length, Exposure and Mode, which an SEM micrograph never records, are left out as placeholders. | The design put the vendor rows beneath all nine TEM rows; on screen that read Instrument, Detector and Dwell twice and three "Not recorded" rows on every SEM file (drive 2026-11-08). Reverse: the nine TEM rows again. |
| D-SEM-109 | 2026-11-10 | The Indexing room's Refine (design §3, §4) is a stage of the Dictionary run, not a third Method: `Refine › After indexing` on, `Index` runs the stale stages in order (Dictionary then Refine in the same main-actor turn, so Stop always reaches the running stage; Refine alone when the Dictionary run is current and complete and its refinement is missing, stale, stopped or incomplete; both again when nothing is stale). The refinement is a separate run kept beside the Dictionary run (`IndexingSession.refinedRun`, a copy of its result with the refined rows and, under PC or Both, each point's refined PC, its plans and a record of the settings), shown in its place while the switch is on and it has reached a point, dropped by the next Dictionary run, and Compare's `Refined`. It is refined block by block with `EBSDRefinement`'s pattern-level calls (refine_orientation, refine_projection_center, refine_orientation_projection_center) over row blocks of about 512 patterns, never more than the dictionary's block, landing in order, so the map fills row by row and Stop keeps the refined rows; the map-level calls and `refineOrientationsAsync` take every pattern at once and report no progress. Refine's settings are not a run's input: an edit stales the refinement (its base replaced or stale, or another target or trust region), never the Dictionary run. Defaults `Orientation`, ±2° and ±0.05 (the trust region of kikuchipy's tutorial `refine_orientation_projection_center`, [2, 2, 2, 0.05, 0.05, 0.05]); Nelder–Mead only at SciPy's defaults (D-SEM-86); the dictionary's signal mask; no pseudo-symmetry operators; one phase on (refused otherwise). The refined score is NCC whatever the dictionary's metric; the run keeps the dictionary's matches and OSM (kikuchipy's OSM is a dictionary quantity), so Best match simulates the refined orientation, it and the Kikuchi overlay at the point's refined PC under PC or Both (the pattern its NCC scores); the refined PCs stay with the refinement (mean and std in the inspector, every one in the method JSON, `projectionCentersBruker` in map order with null where not refined, and the Results CSV's `pcx_bruker`, `pcy_bruker`, `pcz_bruker`) and the run's PC stays the file's mean. A refinement's CSV names the dictionary's columns `dictionary_simulation_index` and `dictionary_osm` (the refined orientation is no dictionary entry) and adds `num_evals`. A refinement's crystal map is kikuchipy's refined map (identity and not_indexed where not refined, `scores`, `num_evals`), never rebuilt from the dictionary's matches; its method JSON is the Dictionary record plus an additive `refinement` object; `SEMMethod.patternRefinement` cites it. | kikuchipy refines an indexed crystal map, so refinement follows indexing in one pipeline under one verb (DNA 3). A third Method would show a `Refined` segment against design §4 and break every switch on `IndexingMethod`. Reverse: an `IndexingMethod.refined` case with the Refine settings in `IndexingInputs`. |
| D-SEM-110 | 2026-11-11 | The SEM maps pick on a click or a drag, and hover only reads, as mac4DSTEM's real-space pane (reverses design D4 in `sem/design/README.md`; amends D-SEM-97, whose Compare tiles moved the pattern pane on hover). In Patterns, Indexing with its Compare, and Maps, a click or a drag on the map at 1× and below picks the scan point under the pointer and the pattern (or orientation) pane follows, streaming during the drag; zoomed in (zoom > 1 + 1e-4, mac4DSTEM's `RealSpacePointerPolicy`) a plain drag pans and only the marker's grab handle moves the pick; the pointer over a map only writes the status line; ← → ↑ ↓ step the pick (⇧ ten); Space no longer pins and there is no ⌥ ghost; a double-click still fits and Maps' ⌘-click still selects grains (at 1× and below the scrub's own, so it never holds a plain click back). A press on a map gives the room's root the keyboard explicitly (`@FocusState` bound to a value with `.focused(_:equals:)`, since a Bool reads true while a table inside the root has the keyboard; `.defaultFocus`, as `StackArrowKeys`), so the arrows work right after a click, after a Results row too. On the Patterns room's scan the Maps room's marker and its live pattern pane name one point: the map takes the point picked in Patterns or Indexing as the room shows, and the pane follows every change of the map's pick, a Grains-table row too. The marker is mac4DSTEM's: a white 1.5 pt circle over black 0.75 at 3.5 pt, 11 pt across, zoomed in a 20 pt grab handle with a 12 pt white centre, drawn in pane points (no division by the zoom: macTEM draws it outside the zoomed layer), adjustable for VoiceOver with Move left, right, up and down; it replaces the box-and-arms `ScanMarker`, whose arms were drawn at twice their offset from the point. The pattern headers read `Pattern · row r · col c` without `hovering` or `pinned`, the Compare histogram marks the picked point; code names keep `pin` and `pinned`. `SEMMapPointer`, `SEMMapScrubLayer` and `SEMScanMarker` live in `EMStudio/UI/SEMMapPick.swift`. | Why: Paul 2026-11-11: "pattern moves wherever i move the cursor over the realspace image in EBSD which is untypical and not like in mac4DSTEM where i can choose a pixel". Established practice picks: HyperSpy and kikuchipy, and py4D-browser, drag a marker over the navigator and step it with the keys; EDAX APEX clicks and drags a beam-position marker; EMsoftWorkbench commits a pick on a double-click; Bruker ESPRIT is the hover-following exception. One gesture across the suite's two apps. Reverse: Paul's taste. |
| D-SEM-111 | 2026-11-11 | An Oxford `.h5oina` that holds no patterns (AZtec's map export) opens in the Maps room as its orientation map, as a `.ctf` alone does (D-SEM-80), by double-click and through any Open panel (#513; it was refused with "the header has no 'Pattern Height' dataset", Paul: "this is not a shippable app"). No pinned reference reads an H5OINA map (kikuchipy 0.13.1 leaves an empty `xmap`, orix 0.15.0 has no plugin), so the reader follows the H5OINA specification and the two readers that do: MTEX (the header's cells and steps, row by row) and DREAM3D's EbsdLib (Laue ids as the `.ctf`'s, points placed by their X and Y where they fill the grid once). The map is read as the `.ctf` of it: Euler radians unrotated, the `.ctf`'s columns, MAD in degrees, the error codes renumbered to the `.ctf`'s | the map in the file is what the user exported; refusing it was a routing bug, not a missing file part. The pattern reader now names the Maps room for such a file instead of the missing 'Pattern Height' |
| D-SEM-112 | 2026-11-11 | An EBSD scan's and an orientation map's size reads width × height, columns before rows ("484 × 305" for AZtec's X Cells 484, Y Cells 305), in the toolbar, the Info rows, the Opened line and the NLPAR refusal, and a pattern's as width × height px (#518). It read rows × columns, numpy's order, while the step beside it read x × y | AZtec's X and Y Cells, mac4DSTEM's scan (Rx × Ry), HyperSpy's navigation shape and macEM's own image rooms all give X before Y; a Mac drive found the map's header and the toolbar disagreeing. Positions keep "row 12 · col 40" |

## 2026-11-06 — NORDIF: follow kikuchipy on the damaged settings files, read Setting.txt by section and key

**What.** The NORDIF readers (`Sources/TEMSEM/NORDIF`, brief P1-04) treat kikuchipy's three damaged settings
files as kikuchipy 0.13.1 does, not as the brief guessed ("the three bad settings files refused each with its
sentence"): `Setting_bad1.txt` and `Setting_bad2.txt` are refused for calibration patterns with one sentence (kikuchipy
raises `ValueError`), while `Setting_bad3.txt` reads in both readers, its missing `Top` corner counting as 0 and its
missing electron-image `Resolution` leaving the area shape unknown; all three still read the acquisition patterns.
`Setting.txt` is read by section and key, not by kikuchipy's fixed line offsets, which gives the same values on every
file of the parity set and refuses a file whose required line is missing by naming the section and the key.

**Why.** The parity reference is the behaviour, and a reader that refuses what kikuchipy reads would fail the user on
a file the Python stack accepts. The by-key lookup survives a reordered or extended settings file, where an offset
reads the wrong line silently.

**Also decided.** Until P1-01's `EBSDDataset` (macTEM#125) merges, the NORDIF scan is its own value type
(`NORDIFScan`, a uint8 block in map order); adopting `EBSDDataset` is a follow-up issue filed at closeout. The
bitmaps are decoded by a small reader of the 8-bit greyscale BMP NORDIF writes, not by ImageIO, so the parity stays
bit-exact without colour management; a bitmap of any other kind is refused with a sentence.

**Reversal.** Refuse `Setting_bad3.txt` once the Patterns room shows that an unknown area shape breaks a view; add
the sentence to `reference.json` and the test.

## 2026-11-06 — SEM-EDS: exspy's window path in TEMCore, k-factors for F17, the SEM rows in the inspector

| ID | Date | Decision | Reason |
|---|---|---|---|
| D-SEM-59 | 2026-11-06 | Figure F17 (Cliff-Lorimer on the TM002 window intensities) is held to exspy with two stated k-factor sets in the bundle `m7/eds-quant-tm002`: unit factors and a planted set (Al Kα 1.0, C Kα 2.5, Cu Lα 1.5, Mn Lα 1.25, Zr Lα 2.0); the app quantifies with k-factors the person types, `validation: none` beyond exspy (D-SEM-7). Amended 2026-11-11 (macTEM#284): SpectroKit 0.13.2 ports the same chain (`CliffLorimer.weightFractions`, package access; public through `EDXQuantification.quantify`), but that route refuses negative net counts, which exspy quantifies, and by default fewer than two lines above the floor (docs/parity.md's `cliffLorimer` row). Since D-SEM-107 the window composition is not on screen and this port was kept for F17. Amended 2026-12-21 (#854): the port and both bundles moved to SpectroKit 0.18.0, whose `EDSWindowPath.cliffLorimer` with `singleLine: .exspyHundredPercent` is exspy's raw route; the app's copy is gone and `SEMEDSLineTableTests` keeps F17's numbers | exspy ships no SEM k-factors and the BAM TM002 layer has no certified composition, so no published number exists to reproduce; parity checks the algorithm (every ratio of the Cliff-Lorimer chain, the 0.1-count floor, `weight_to_atomic`), not a composition |
| D-SEM-60 | 2026-11-06 | The SEM additions to the EDS room are macTEM inspector sections below MacEMUI's (`Line Intensities` with each line's integration and background windows as value rows, `Window Quantification`, `SEM Conditions` in Info); the windows are not shaded on the spectrum and their edges are not draggable | the EDS room's spectrum view is MacEMUI's and the program changes no shared package; drawing the windows on it is a MacEMUI ask for after the program (filed as an issue) |
| D-SEM-61 | 2026-11-06 | The X-ray line table the SEM-EDS port reads is exspy's own database, generated into `Sources/TEMSEM/EDS/XrayLineDatabase.swift` by `tools/parity/sem/make_xray_database.py` and checked exactly against the `db_` arrays of `m7/eds-quant-tm002` | the line picked for an element, its window and the atomic weights must be exspy's to match F16 and F17; SpectroKit's table is left unchanged. Amended 2026-12-21 (#854): SpectroKit's `XRayLines` holds the same 947 lines and values, so the app's table and its generator are gone |
| D-SEM-62 | 2026-11-06 | P1-05, SEM TIFF metadata in the Image room: SEM TIFF metadata (Thermo/FEI, Zeiss, Tescan) is read in `TEMSEM/SEMImageMetadata.swift` (`TEMImages/` since #1302) from the vendor tag through FormatoKit's public TIFF tag walker; FormatoKit's `AcquisitionMetadata` stays the Acquisition section's first nine rows and the SEM record adds its rows beneath them, in the design's order. Amended 2026-11-11 (macTEM#284): FormatoKit 0.12.1 parses the same FEI INI in three non-public copies (`AcquisitionMetadata.feiSections` in `AcquisitionMetadataTIFF.swift`, `TIFFAppImage.feiSections`, `TIFFSignals.feiMetadata`; docs/parity.md's Thermo/FEI row says how each differs), and its public `AcquisitionMetadata` and `TIFFAppImage` give no spot, chamber pressure, databar height or raw field list, so the app keeps `SEMImageMetadata.feiSections` until the kit exposes the sections; revisit after the SEM program | no kit change (D-SEM-1); the kit's nine TEM fields cannot hold pixel size, working distance, stage, pressure or a databar |
| D-SEM-63 | 2026-11-06 | The databar is cut only where the file states its height and the height fits the image: Thermo `[PrivateFei] DatabarHeight` with `[Image] ResolutionY` (all five Helios test files agree), Tescan `[MAIN] ImageStripSize` below the image height. Zeiss files are never cropped | SmartSEM draws its data zone into the scan's own rows and records no height (the `ap_line_counter` of one test file matches the zone's edge; one file is no rule, a later issue if a documented field appears). Nothing is guessed |
| D-SEM-64 | 2026-11-06 | Tescan is read as NexusLIMS's public `tescan_tif` extractor reads tag 50431 (`[MAIN]`/`[SEM]` INI; metres, volts, seconds, pascals), every value marked unvalidated until a public fixture exists (D-SEM-15) | RosettaSciIO has no Tescan branch and no public Tescan test file was reachable; the keys and units come from a published reader, not a guess |
| D-SEM-65 | 2026-11-06 | `Databar · Hide · Show` (Display section, Hide by default) is a UserDefaults setting applied at read time; flipping it reads the selected file again (`OpenItems.reread`). Show shows the whole frame; the design's footer strip under the picture is a follow-up issue. Amended 2026-11-16 (macEM#626): the choice is Settings > Images > Hide the SEM databar (control-placement §10: it holds for every image and changes no number in one); Display keeps a note saying which, and every window reads it through `@AppStorage` | one image per item keeps every room, measurement and export on the same pixels; a second resident copy per item would double the memory of a 4k SEM frame |
| D-SEM-66 | 2026-11-06 | The SEM TIFF parity runs in the unit target on the vendor tags of RosettaSciIO's eight SEM test files (the tag bytes as fixtures, 72 KB, GPL-3.0-or-later) against `EMStudioTests/Fixtures/sem-tiff/sem-tiff-reference.json`, written by `tools/parity/sem/sem-image/reference.py` with rsciio 0.15.0 + tifffile 2026.9.20; #130's bundles `m1/read-sem-tiff-fei-helios` and `m1/read-sem-tiff-zeiss` (D-SEM-12, D-SEM-16) hold two of the eight files and the same test reads their committed TIFFs against them; folding the other six into `emit.py` is a follow-up issue | the gate runs on every PR on the hosted runner without the 9 MB of images or the network, and the six files #130 does not commit are covered without adding 9 MB of images |
| D-SEM-67 | 2026-11-06 | EBSD pattern filters (P2-02): figure F4 filters the raw pattern (0, 0) (no background removal first); CLAHE keeps scikit-image's float32 accumulation of the four interpolated mappings; the spatial FFT filter pads to pattern + kernel − 1 instead of SciPy's `next_fast_len`; `PatternWindow` is always 2D (upstream's 1D shape `(n,)` is `n x 1`) and ports the windows the guide uses (lowpass, highpass, modified Hann, Gaussian, rectangular, circular, custom), not every SciPy window name; neighbour averaging's uint8 bound is 2 % of a pattern set for integer-weight windows (0.2 % for the Gaussian). Amended 2026-12-21 (#855): the FFT filter and CLAHE are ImagoKit's `FFTFilter` and `AdaptiveHistogramEqualization`, moved with their tests and bundles without a changed number; the windows and the averaging stay here | F4 then checks the filter alone, not F2's rounding; the float32 accumulation is what upstream computes, so the uint8 patterns are exact; the crop never reads the extra zeros, so the numbers are the same with no size table; upstream's 1D window fails on a chunked 2D map; kikuchipy's float32 fastmath lands exact integer averages just below the integer on up to 1.3 % of the committed cut (measured), never more than one grey level. Reverse: a user asks for another SciPy window, or kikuchipy changes its rescale arithmetic |
| D-SEM-74 | 2026-11-06 | The Nye tensor and GND density (P5-03, `NyeTensor`) keep the x and y lattice-curvature derivatives apart by default (`.separate`); DefDAP 1.3.1's numbers stay one switch away (`.defdap131`) and both are held to bundles: `gnd`/`nye_window` from DefDAP's own `calc_nye` with its line `betadery = betaderx` replaced by a second array, `gnd_defdap_1_3_1`/`nye_defdap_1_3_1_window` from DefDAP as shipped, rtol 1e-5 with atol 1e6 m⁻² | that line makes both derivative arrays one object, so DefDAP builds the Nye tensor from the y neighbour twice and its GND map is not Pantleon's (2008); the line is the same on DefDAP's master and develop branches today. Scientifically correct is the program's bar, parity the method: the corrected reference is DefDAP's code with one asserted line changed, not a rewrite. The atol sits nine decades below any physical density and above the rounding of R − I between identical neighbours (about 10 m⁻²) |
| D-SEM-75 | 2026-11-06 | The slip-analysis references (`m5/slip-ti`, `m5/slip-sdss`) build DefDAP's map from float64 numbers of the files (`PythonDictLoader`), not DefDAP's .ang loader: the EDAX angles get that loader's frame change (φ1 − π/2, wrapped into [0, 2π)) in float64 and the sdss phases are named by space group (austenite 225 → `cubic_fcc`, ferrite 229 → `cubic_bcc`); the Ti map (an MTEX export without a phase header) takes α-Ti a = 2.951 Å, c = 4.684 Å. The app's Schmid and trace views use `SlipSystemSet.consistent` (through `MapAnalysis.slipSystems`), DefDAP's systems without the twelve rows of `cubic_bcc` whose slip direction leaves its {123} plane; parity tests the file as DefDAP reads it | DefDAP's .ang loader parses in float32 and names every cubic phase bcc (space group 229, "can't determine"), which would test float32 rounding and slip the austenite on bcc systems; trace angles are arccos values, where float32 inputs move the angle by up to 1e-4 rad near 0 and π against a 1e-6 tolerance. Twelve of the 24 {123}<111> rows in DefDAP's `cubic_bcc.txt` (e.g. (123)[111], n·d = 6/√42) are no slip system, so their Schmid factors would put physically impossible systems on the map |
| D-SEM-82 | 2026-11-07 | The pattern filters join the Patterns room's pipeline as: `Equalise` (CLAHE, square kernel field, clip limit, 128 bins) at the end of Intensity; an `FFT filter` stage after Intensity whose `Pass` is `Low · High · Band` with cutoff and width fields for kikuchipy's Gaussian-edged lowpass and highpass (frequency domain, shift on; defaults the guide's 22/10 and 3/2, figure F4) instead of the design's SciPy `Window` pop-up and `Shape` row; `Average neighbours` as its own section and stage after Size (`3 × 3 · 5 × 5` circular, `Gaussian` 3 × 3 std 1), run by Process over the scan before NLPAR and shown once Process has run; all three refuse Normalise's float32 patterns | lowpass and highpass are the transfer functions kikuchipy's guide uses and the ones ported (D-SEM-67); a SciPy window as a frequency transfer function is not what the guide does. Averaging needs the neighbours like NLPAR, so it gets its own stage glyph rather than sharing Size's, whose preview runs on one pattern. The ports read 8 and 16 bit patterns only. Reverse: a user asks for spatial-domain kernels or float input |
| D-SEM-89 | 2026-11-07 | The Tescan TIFF reader follows NexusLIMS's `tescan_tif` byte pipeline step for step (text from the first of `[MAIN]`, `AccFrames=`, `AccType=`, `Company=`, `Date=`; NULs dropped; printable ASCII kept; `[MAIN]`/`[SEM]` added when missing; Python `configparser` rules, nothing read where it raises) and takes `PredictedBeamCurrent` in amperes. It is checked exactly against NexusLIMS's own test file `tescan-pfib_dataZeroed.tif` (MIT), whose tag bytes are the fixture; supersedes the "waits for a public fixture" part of D-SEM-15 and the unvalidated mark of D-SEM-64 | the real tag starts with a binary thumbnail and has no section headers, so the first reader found nothing in it, and it read the beam current as picoamperes, so a 300 pA beam would have shown as 3e-13 nA; NexusLIMS's file is the only public Tescan TIFF of known licence found (#216) |
| D-SEM-90 | 2026-11-07 | The SEM TIFF references are `emit.py` bundles, one per RosettaSciIO test file (`m1/read-sem-tiff-*`, eight). The six files #130 does not commit come from RosettaSciIO 0.15.0's zips via `fetch-data.sh` and are not committed; their pixels are a fingerprint. Every bundle also holds the vendor tag's bytes (`vendor_tag`, exact), which the unit tests plant; `sem-image/reference.py` and its JSON are gone. Supersedes D-SEM-66's JSON | one source for every SEM TIFF number, checked by the drift gate on every PR, while the per-PR unit gate keeps all eight files without the network or 9 MB of images (#218) |
| D-SEM-93 | 2026-11-07 | The Kikuchi overlay (P6-02, figure F14) is a Simulation section in the Patterns room's inspector (closed by default, Off or Geometrical) and a layer over the pattern pane: the bands and zone axes of the orientation the dataset's crystal map holds at the shown position, seen from that position's projection centre; the bands are every plane down to Min d (default 1.0 Å) that the lattice centring allows (since 2.7.0, #1254: that the space group's reflection conditions allow, glide planes and screw axes included, for groups 75 to 230; the centring alone for the monoclinic and orthorhombic groups, whose number does not fix the axes), one per direction (the lowest allowed order), grouped into the point group's families, largest spacing first, then symmetrised as kikuchipy's tutorial does, which gives its {111}, {200}, {220}, {311} on the demo nickel; a lattice with every edge under 2 is read as nm (orix and h5ebsd store nm); the lines end on the circle of the scan's largest r_max (kikuchipy's whole-scan `on_detector`, the tutorial's figure); \|F\| only is compared, the wavelength's inner potential is the first asymmetric atom's orbit, the master pattern reference is emitted on one numba thread; one `CrystalLattice` serves the overlay and #172's Miller vectors, in orix's frame, with diffpy's frame kept for the lattice bundle (#202) | the demo file carries its indexed map, so the overlay is useful before the Indexing room exists, and the design puts the same layer there later; a min-d rule gives any phase sensible bands without a family list, and 1.0 Å reproduces the tutorial on nickel; the scan's r_max keeps every pattern's lines the same length as kikuchipy draws them; diffsims copies one F per family, so only its modulus is defined across members; numba's parallel accumulation is not deterministic across threads; the diffpy frame is needed for the lattice bundle, and one lattice type keeps the Miller vectors and the simulations in the same frame |
| D-SEM-94 | 2026-11-07 | The Kikuchi overlay's `Band width` (#201) draws each band's two edges as kikuchipy's `plot(mode="bands")` does, the small circles at π/2 ∓ θ about the reflector (orix's `get_circle`, 360 steps), put on the detector as the centre lines are; θ is the Bragg angle at the file's beam energy with the relativistic wavelength and no mean inner potential (diffsims adds the inner potential of the phase's first atom orbit); the switch is off by default and disabled when the file states no beam energy; `Overlay CSV…` and `Pattern with Overlay…` join the Patterns room's Export section, the PNG enlarged by whole pixels to at least 480 px a side so its labels read | a file's phase carries no atoms the app reads, and the inner potential moves θ by 0.07 % at 20 kV (0.15 % at 10 kV), far under a pixel on any detector; the geometry itself is held to the pinned kikuchipy and orix (`m6/geometrical-band-edges-nickel`); a 60 px pattern at one pixel per detector pixel is too small to carry {hkl} labels |
| D-SEM-95 | 2026-11-07 | The overlay's third mode, `Kinematical` (#201; the design's `Dynamical` needs an EMsoft master pattern of the phase, which a file does not carry), draws the point's kinematical simulation under the bands at the `Blend` opacity (default 0.5) and shows the phase's kinematical master pattern (upper hemisphere, stereographic) in the Simulation section: the master pattern is kikuchipy's band rule (`get_pattern`) evaluated at each direction of a 401 x 401 square Lambert grid of both hemispheres (`_lambert2vector`), every band intensity 1, θ as D-SEM-94, made once per phase and Min d, and put on the detector by `get_patterns` (`MasterPatternProjection`) for the point's orientation and PC | kikuchipy's own Lambert kinematical pattern (`as_lambert`) interpolates the stereographic one with scipy's cubic spline, which rings at the band edges and would need FITPACK's spline fitting ported; the band rule at each Lambert direction is the same physics without the spline and is held to kikuchipy's functions (`m6/kinematic-overlay-nickel`); without atoms there is no \|F\|, so kikuchipy's `scaling=None`; the picture in the inspector keeps the room count (D3) |

## 2026-11-10 — The sidebar lists five workspaces with their parts, as mac4DSTEM's does

**What.** The nine flat rooms are grouped into five workspaces (`WorkspaceGroup`): Imaging (Image, FFT) ⌘1, Spectroscopy (EDS,
EELS) ⌘2, Diffraction ⌘3, EBSD (Patterns, Indexing, Maps) ⌘4, Results ⌘5. The workspace in front lists its parts in a section
titled by it, the way mac4DSTEM's Crystal Maps lists Strain, Orientation and Phase mapping; the part is the row that reads as
selected, and Diffraction and Results, one room each, are selected in their own right. Go to a workspace returns to the part it
was left in. The Workspace menu has ⌘1…⌘5 and a submenu of parts per workspace. The rooms, their content and their
`workspace.<room>` identifiers are unchanged; the rooms have no key of their own any more. Order: looking, the spectra, then
diffraction, as the rooms already were (Paul, 2026-10-22), then the SEM work, Results last.

**Why.** Paul, 2026-11-10: "i see patterns, indexing and maps, isnt this all part of ebsd ... explain why we deviate from how
mac4DSTEM does it". The flat list was drift, not a decision: the first rooms had no parts, and the SEM rooms were appended
(design D1). One way of finding things in both apps.

**Reverse it.** Paul names other workspaces or another grouping after his drive; the names live in `WorkspaceGroup.title`.

## 2026-12-22 — CI: the UI journeys stay on GitHub's Mac unless asked, and their pictures go to pr-pictures

**What.** A dispatch of `ui.yml` runs on GitHub's `macos-26` even when `MACEM_MAC_RUNNER` names a Mac; `where: mac` asks for
that Mac. A second job puts smaller copies of the step screenshots on the `pr-pictures` branch under
`ui-journeys/<branch>/`, replacing that branch's last run.

**Why.** The journeys take over the screen of the Mac they run on. The screenshots were artifacts only, which a cloud session
cannot download, so new screens were merged without anyone having seen them.

**Reversal.** Drop the `where` input and the `pictures` job.

## 2026-11-13 — CI: the UI journeys run on GitHub's macos-26 (macEM#592)

**What.** `ui.yml` falls back to GitHub's `macos-26` when the org variable `MACEM_MAC_RUNNER` is empty, as every other
workflow in the org does, instead of to the fixed labels of the org's Mac runner, which was removed on 2026-11-13. On a
GitHub runner the job builds with Xcode 26.6, turns on automation mode
(`automationmodetool enable-automationmode-without-authentication`) and sets the virtual display to its widest mode with
`displayplacer` (the image starts at 1024 x 768, narrower than the shell's step-aside line, so the sidebar started
hidden and the journeys that click a room in it failed). Still by hand only, still not a pull-request trigger and not
a required check.

**Why.** Without the Mac runner a dispatched run queued for 24 hours and produced nothing. Run 43494687296 on the
trial branch ran `LaunchJourney` and `FFTJourney` there: 6 journeys, 6 passed, 22 screenshots, screen 1920 x 1080.
Journeys no longer fight a person for the Mac's screen, so a nightly trigger could come back; that is left for a
later decision.

**Reversal.** Set `MACEM_MAC_RUNNER` to a self-hosted Mac's labels; the job then uses that Mac's own Xcode and grants.

## 2026-11-10 — CI: the UI journeys run by hand only

**What.** `ui.yml` keeps `workflow_dispatch` only; the nightly `schedule` trigger (03:30 UTC) that macTEM#391 parked
does not come back.

**Why.** The journeys drive the Mac's screen, which Paul and other sessions use at any hour; a nightly run would fight
them for the window.

**Reversal.** Put the `schedule` trigger (cron "30 3 * * *") back once the Mac has a screen of its own for the journeys.

## 2026-11-10 — Release: the next macTEM release is 2.0.0

**What.** The open Release PR stays unmerged. The next release is 2.0.0, after the quality pass and the design fixes
land; nothing ships before then.

**Why.** The SEM rooms changed what the app is (the `feat!` commits already make the next version 2.0.0), and one major
release with the new rooms, the quality pass and the design fixes is simpler for users than a 2.0.0 now and large
changes soon after.

**While it is held.** `release-please.yml` starts no CI on the Release PR at a merge to main (`RELEASE_HELD: 'true'`).
That run took three hosted macOS runners per merge, the scarce ones, and open PRs waited up to 40 minutes for a runner
behind it. The Release PR is still kept up to date. To release, run the release-please workflow by hand (it starts CI on
the Release PR whatever the switch says) and merge when the checks are green, or set the switch to `'false'`.

**Also decided.** `CITATION.cff` names the last release, 1.3.0 of 2026-11-05, and is kept by hand, as mac4DSTEM's is.
release-please updates neither app's `CITATION.cff`: in both, its only extra file is `Config/Version.xcconfig`. A
`yaml` extra file for `$.version` would keep the version current but not `date-released`, so the two fields would
disagree after every release. Adding it to one app and not the other would split the suite. A `docs:` PR moves both
fields once a release is tagged, starting with 2.0.0.

**Reversal.** Merge the Release PR as it is. For the citation: add `{"type": "yaml", "path": "CITATION.cff",
"jsonpath": "$.version"}` to the extra files of both apps' `release-please-config.json` and drop `date-released`.

## 2026-11-10 — A state per window: the first step to one file per window with native tabs

**What.** The main scene is a `WindowGroup`, not a single `Window`: every window makes its own `AppState` (`LazyAppState`, as
mac4DSTEM's dataset windows do), File > New Window (⌘N) opens another, and macOS's own window tabs work (the tab bar, Window >
Merge All Windows). The app knows its windows through `AppWindows`: a Finder open goes to the window in front; the quit question
is asked over every window; the launch arguments' documents open in the first window only; the Objects window shows the front
window's table. A window closed with marks the app could not keep, or with a room still working, is parked and shown
again by the next window made, so closing a window still loses nothing, which was the single window's promise (ADR 007); a
window with nothing to lose lets go of its files when it closes. Open Recent's list and the last session's record are the app's,
shared by the windows (the last session is the record of the window that changed last). In this step a file still opens into the
window in front and the Open Files list stays; the next steps give each opened file its own tab and then remove the list.

**Why.** Paul, 2026-11-10: "maybe we also need to rethink how multiple files opened show up in the app. what is the standard
apple way? ... we should make it simple and intuitive". The Mac's way is a document per window with the system's tabs, which is
also mac4DSTEM's. Parking instead of asking at the red button keeps the window pure SwiftUI: a window's close cannot be held for
a question without an AppKit window delegate.

**Reverse it.** `Window` again in `EMStudioApp` with one `AppState` on the app; `AppWindows` then holds one window.

## 2026-11-10 — One file per window: a second opened file comes up as a tab

**What.** A file opened while the window holds one already (the panel, a drop, Finder, Open Recent, Reopen Last Session, a room's own Open) opens in a
window of its own, which the system shows as a tab of the window that asked for it. The tabs a window asked for stand behind it in the order they were
asked for, the last file in front, whichever window comes up first (#1496); of a batch, an empty window takes the first file and each other file gets
its tab (`OpenBatch.perWindow`, `AppWindows.openInTabs`). A file that a window holds already comes forward there and is not read twice. Each tab
carries its window's title, the file's name. The last-session record covers every window on screen. Close reads "Close File" in every room (#1349).
Windows prefer tabs through `NSWindow.tabbingMode` (`WindowTabbing`): AppKit, named, because SwiftUI has no modifier for it and without it a new
window is a tab only for someone whose System Settings say so. SwiftUI can, as far as the code shows, bring up a window for a Finder open though the
one in front holds no file; that window then closes again and the one in front takes the file (#1463). The first `--open` file of a launch opens in
the first window and each later one in a tab; the demos open together in the first window, which is what the UI journeys drive. The Open Files list
stays until the next step.

**Why.** Paul, 2026-11-10: "in EMStudio/EM I see tabs like Finder or safari. Mac4DSTEM usually opens only one dataset at a time
anyways and should stay like this."

**What it changes for work across files.** Two files are no longer side by side in one window's rooms: the Results room and the
session report cover the window's file, and a map file opened beside a Patterns dataset is its own tab.

**Reverse it.** Drop the split at the top of `AppState.open(urls:refused:)`: every file then opens in the window it was given to.

## 2026-11-10 — The EDS room's region tools on ⌃⌘0…4, the Image room's tools only in the Image room's menu

**What.** The Workspace menu lists Select Tool, Rectangle, Ellipse, Polygon and Line on ⌃⌘0…4 and Pin Region while the EDS
room shows a spectrum image, as mac4DSTEM's Analysis menu does; the Image menu's measuring tools (⌃⌘1…4) are listed only while
the Image room is shown. No key is in the menu bar twice. The Image room's Pan stays ⌃⌘1, not ⌃⌘0 as the EDS room's pointer:
its tools were numbered before, and the two lists are never in the menu bar together.

**Why.** macTEM#317: the EDS region tools were reachable only by the pointer.

**Reverse it.** Remove the EDS block from the Workspace menu and the room condition around the Image tools.

## 2026-11-10 — The Open Files list is gone: the tabs are the open files

**What.** The sidebar holds the workspaces and the parts of the one in front, filling the column. The Open Files list below
them, its fixed-height rooms list, the Image menu's Previous Image, Next Image and file picker, and the toolbar Image menu's
file picker are removed. Several `--open` launch files open one per tab, as any other batch does. Close Image (⌘W) and Show in
Finder stay in the File menu.

**Why.** One file per window with the system's tabs (Paul, 2026-11-10: "tabs like Finder or safari"): the tab bar and the
Window menu list the open files, so a second list in the sidebar said the same thing twice.

**Reverse it.** Put `OpenItemsList` back under the rooms list in `WorkspaceSidebar` with the fixed height it had.

## 2026-11-11 — The workspaces' order: Imaging, Diffraction, EBSD, Spectroscopy, Results

**What.** The sidebar and Go to ⌘1…⌘5 list Imaging ⌘1, Diffraction ⌘2, EBSD ⌘3, Spectroscopy ⌘4, Results ⌘5 (were Imaging,
Spectroscopy, Diffraction, EBSD, Results). The names stay; TKD stays inside EBSD (the same patterns, indexing and maps; the
TKD geometry is a Patterns setting) and the workspace's hover text names both.

**Why.** Paul, 2026-11-11: this order "would feel natural": the images, then the two diffraction kinds side by side, then the
spectra. The keys follow the list, so they move with it.

**What would reverse it.** Paul's taste.

## 2026-11-11 — On a render, macTEM's scale bar starts hidden

**What.** A file read as a render (a TIFF of equal red, green and blue, read as 8-bit grey with FormatoKit's note "8-bit render,
not counts") opens with Show Scale Bar off, on screen and in Export Image's scale-bar box; every other file opens with it on, as
before. That includes an export with a burned-in bar stored as single-channel grey, which nothing tells from counts. The rule is
`ImagePresentation.startsWithScaleBar(notes:)`, applied once, at the file's first read (`OpenItem.publish`): a file read again
after it went cold keeps what the person chose. The Image room's Display section says why under Show Scale Bar, which brings the
bar back; Export Image follows the toggle as before. The Diffraction room's pattern and its figure follow the same rule and the same
toggle (#1422). The bar is not moved to another corner, and nothing looks for a bar in the
pixels. The calibration stays in Calibration and Info, Particles still finds a burned-in bar as objects (#110), and no number,
calibration or exported pixel of any other file changes. Since #110 the Particles section says so on a render and offers a region to analyse (ImageJ's
rectangle selection) that leaves the burned-in bar and labels out; with no region its numbers are as before.

**Why.** A render is a picture its acquisition software exported. Velox (Batch Export) and GMS (Save Display As, or the prompt
on Save As TIFF to burn the annotations in or leave them out) burn the scale bar into it only when the user chooses it at
export, and TIA has a separate "PC tiff with scale marker" format. After that the bar is part of the picture, and nothing in the
file says whether it is there or where. On the six Ceta renders of #110 Velox drew it bottom left, the corner where macTEM draws
its own on screen and in Export Image's PNG, so the two overlapped (#478). Fiji/ImageJ, napari and OMERO.figure do not add a bar
to a picture they open: Fiji/ImageJ draws one only from Analyze › Tools › Scale Bar (lower right by default), napari keeps its
scale bar hidden by default, and OMERO.figure starts a panel without one. HyperSpy, QuPath and OMERO.iviewer do draw a viewer
bar on any calibrated image, and none of these tools detects a bar already in the pixels. JMR and MRS Communications ask authors to
remove instrument annotations from SEM and TEM micrographs and add one proper scale marker in their place; QUAREP-LiMi asks that
annotations not hide data. The app's SEM rule leans the same way where it can: a Thermo or Tescan databar, whose height the file
states, is cut off the picture by default (D-SEM-63, D-SEM-65). A Zeiss data zone records no height, so it stays in the scan
and macTEM's bar can still sit over it; that case is not changed here.

Not moving the bar: no other tool moves its bar out of the way of one in the pixels, and macTEM's has one place, bottom left,
in the pane's footer on screen and in the export's geometry, in every room. Not detecting a burned-in bar: nothing in the file
marks one, no reference tool detects one, and a test on the pixels would guess, hiding the bar on a render without one or
drawing over one it missed.

**Reverse it.** If a reader learns where a render's bar is (a field in the file that states it), draw macTEM's bar by that
instead. If renders without a bar of their own turn out to be the common case, return true from
`ImagePresentation.startsWithScaleBar(notes:)` for every file and drop the Display note.
## 2026-11-11 — A file that cannot be read is refused for that; a refused file gets no tab

**What.** Before its format is asked, a file is opened once for reading (`FileRouting.accessRefusal`): one that is gone is
refused as "no longer where it was", one macTEM may not read as "macTEM was not given access to … open it with File > Open…,
drop it on the window or open it from the Finder". A file of a batch that would get a tab of its own is looked at first
(`tabsChecked`): a refused one is named in the message of the window it came from and gets no tab.

**Why.** Driven 2026-11-11: a Ceta TIFF and a Velox EMD given by path at launch (`--open`, which the sandbox does not grant)
were refused as "not a format macTEM opens", the sniff having read no bytes, and each left an empty tab. Preview opens no
window for a file it cannot open.

**What would reverse it.** A reader that needs to be handed an unreadable path (none does).

**Also decided (same day).** The image windows are not restored at launch (`restorationBehavior(.disabled)`, was `.automatic`
for a person's launch). A restored window came back without its file, because a file is read only when the person asks
(File > Reopen Last Session, through bookmarks). So it was an empty tab. One restored from a Finder open had that open handed
to it again by path, which the sandbox does not grant (driven 2026-11-11: a plain launch alerting on a TIFF opened in the
previous run). A launch presents one window.

## 2026-11-11 — The store build waits for a real-file sweep; EBSD files are refused in words that name them

**What.** 2.0.1, the first build for the Mac App Store, is cut only when the real-file sweep (`RealFileSweepTests`,
`tools/run-tests.sh real-files`, on the Mac with the owner's data) passes. Every file macEM claims must land in a room
that holds its data, or be refused in a sentence that names the file and carries no internals (no error domain, no HDF5
call or quoted path, no Swift type). A refusal left in the sweep must be a deliberate one. The EBSD `.h5` work of #514
lands in two parts, in this order:
1. Routing and wording. A file with patterns goes to Patterns, a map without patterns (Oxford, orix) to Maps, and the
   rest is refused in plain words. That covers Bruker and EDAX files saved without patterns, which name the `.ang` or
   `.ctf` export that opens, and an `.h5oina` holding only EDS (its reader is #521). A map that fails to read never
   blocks the patterns beside it.
2. Map readers for Bruker, EDAX and EMsoft `.h5` files. They wait for the sweep to show which of these files people have.

**Why.** Paul 2026-11-11, after his own map-only `.h5oina` was refused with an HDF5 message: "we need to fix this, this
is not a shippable app". Two refusals (#513, #518) were found by hand, one file at a time; the sweep finds the rest
before review does.

**What would reverse it.** Paul deciding to submit before the sweep passes.

## 2026-11-11 — #514 part 1 merges with the map beside LZF patterns checked by tests, not yet on a real file

The screen check of #528 (drive build, 11 Nov) passed on every file there was: Paul's map-only `.h5oina` in Maps, the
public `ShotPRR1000.ctf` reading 2409 × 1226, the orix map and the plain-words refusals (EDS-only `.h5oina`, Bruker and
EDAX files without patterns). The owner's data holds no AZtec `.h5oina` with both LZF patterns and a map. So on screen,
the LZF patterns were only seen through the fixture (`ebsd-oxford-lzf.h5oina`, which has no map). The map read beside
patterns is held by `EBSDH5ContentTests` on the planted `ebsd-oxford-map-patterns.h5oina` and
`ebsd-oxford-map-unprocessed.h5oina`. #528 merges on that. A real AZtec file with patterns and a map stays owed to the
real-file check before 2.0.1 (#523), and fails it there if it does not open both.

**Why.** Holding a tested fix for a file nobody here has would block the plan. The real-file gate still catches it.

**What would reverse it.** A real LZF `.h5oina` with patterns whose map does not reach the Maps room.

## 2026-11-12 — A colour TIFF (a GMS display export) opens as grey, the brightest of its channels

**What.** An 8-bit RGB TIFF whose channels differ opens in the image room as grey, each pixel the largest of its red, green
and blue (HSV value), with the note "Colour render (the file's colour table and any annotations burnt in), shown as grey"
and the file's calibration kept where its tags give one. Before, it was refused naming a pixel. The code is app-side
(`TIFFImageReader.colourRender`, delete at FormatoKit 0.16.0) until the kit's `TIFFAppImage` reads it.

**Why.** The real-file sweep after FormatoKit 0.15.0 (#541) found all 7 of Paul's GMS LZW TIFFs are RGB display renders: two
element maps through one-colour tables (C K red, O K blue: 99.7 % of pixels one hue), one map almost black with a few
coloured marks, and four ADF images that are grey with green-tinted marks on 0.2 to 45 % of pixels (probe numbers in #541).
They are pictures, not data; refusing real GMS exports fails the shippable bar. The brightest channel gives back a one-colour
table's ramp exactly and keeps the marks visible; luminance would scale a red or blue map down by 0.21 or 0.07. ImageJ/Fiji
and Preview show such a file in colour; HyperSpy reads it as an RGB signal.

**Paul, 2026-11-12:** chose grey (brightest channel) over a colour picture or a refusal.

**Calibration (screen check, 2026-11-12).** Both GMS exports checked open "not calibrated". That is the file's own
reading, not a loss: their Digital Micrograph tags carry only placeholder scales (65009/65010 = 1.0, offsets 0) and no unit
tags (65003, 65004 and 65005 are absent). The kit takes a DM axis only with a unit, and RosettaSciIO treats a TIFF as DM only
when 65003 to 65005 are present. The scale GMS burnt in as a bar is not read. Tag 65027 holds a DM tag group ("DataBar",
"EELS") whose decoding waits on an established reader that does it (macTEM#551).

**What would reverse it.** Paul choosing to see these files in colour (a colour picture in the image room, measurements on
distance only), or a real file where the brightest channel hides structure the colours carried.

## 2026-11-12 — CI: the macOS gates do not run again on a push to main

**What.** `unit`, `core` and `inventory` skip a push to main; they run on pull requests, tags, by hand and in the nightly
(`core` and `inventory` join the nightly). The Linux jobs still run on main. mac4DSTEM does the same.

**Why.** GitHub runs at most five macOS jobs at once for the whole org, and both apps' `unit` jobs run there. On 12 Nov
a PR's `unit` waited 13 to 22 minutes for a slot before running 13 to 16. Every merge ran the three macOS jobs a second
time on the same change. Folding `core` and `inventory` into
`unit` was weighed and left: it saves no slot time, only a queue entry. Skipping CI for docs-only changes was left too:
the unit tests read docs/architecture.md, docs/parity.md and docs/sem/north-star.md.

**What would reverse it.** A break between two PRs that each passed alone reaching a tag, or the nightly turning red on
main often enough that a per-merge run is cheaper than finding the culprit.

## 2026-11-15 — The File menu lists only the room on screen's exports

**What.** File lists the exports of the room in front and nothing else, flat after a divider: the Image room its Export
Image… (⇧⌘E) and Export Profile…, the FFT room its three (Export Transform… ⌥⌘E first), the Results room Export Results…
(⇧⌥⌘E) and Export Session Report…, the EDS, Patterns, Indexing and Maps rooms their own items and Export Session Report…
(`FixedExports.listed(in:)`, `ExportCommands`). Each item keeps its key and is still enabled only where it can act.

**Why.** The seven Image, FFT and Results items were listed in every room, greyed outside their own, beside the room's items;
mac4DSTEM's File menu lists the current room's items flat, and Paul picked the same (2026-11-15, #631). A key only works while its item is listed, which is the
room where it was enabled anyway.

**Reverse it.** Drop the `if fixed.contains(…)` checks in `ExportCommands` (every fixed item listed again, greyed outside its
room), or group them in an Export submenu.

## 2026-11-15 — The download's updater shares mac4DSTEM's feed host and signing key

**What.** The website download gets Sparkle 2 (#583), built as mac4DSTEM builds it (one `MACEM_STORE_BUILD` switch,
`Info-Direct.plist` and `EMStudio-Direct.entitlements` for the download, no updater in the store build). Its feed is
`https://mac4dstem.com/appcast/macem.xml`, beside mac4DSTEM's, and its DMGs are signed with the same EdDSA key in Paul's
login keychain; `SUPublicEDKey` is the same public key in both apps.

**Why.** The suite has one website and one signing Mac. Sparkle's `sign_update` reads one key from the keychain by default,
and a second key would be a second secret to keep for no gain: an attacker with the keychain has both.

**What would reverse it.** The apps getting separate websites, or one app's key having to be replaced without the other's.

## 2026-11-16 — #514 part 2: Bruker, EDAX and EMsoft `.h5` maps without patterns read for 2.1.0

**What.** The Bruker, EDAX and EMsoft map readers that part 2 left for the sweep land in 2.1.0
(`EBSDH5Reader+VendorMaps.swift`): Bruker and EMsoft as orix 0.15.0 reads them, EDAX as orix reads the `.ang` OIM writes
for the same scan, since no Python reader reads the EDAX `.h5` map. A Bruker or EDAX file with patterns now carries its
map too, as an `.h5oina` does. The Bruker phases take distinct colours where orix paints them all blue.

**Why.** Paul 2026-11-16: no known flaw ships in this stability release. A refusal that says "macEM does not read its
orientation map yet" is a known flaw, even if the sweep found no such file.

**What would reverse it.** A real Esprit, OIM or EMsoft file that these readers place differently from orix or MTEX.

## 2026-11-16 — The mark and spot cursor's keys, and who owns a stack's frame keys (macEM#509, #510)

**What.** The keyboard twin of a mark or a spot: in the Image room with Distance, Angle or Profile chosen, and in the Diffraction
room's Spot tool, ⌥ and an arrow move a cursor one pixel, ⌥⇧ and an arrow one coarse step (1 % of the axis), and Return sets a
point (adds a spot) there; Escape drops the points, as before. The VoiceOver actions (#262) gain the same one-pixel moves ("Move
point one pixel left" and so on). Once a key or an action has moved it, the cursor is drawn as a small open square and the
status line reads its pixel, until the pointer moves over the picture. The Image and Diffraction rooms now step a stack's frames
(←, →, Home, End) in their own keyed container (`ImageKeyedRoom`, `DiffractionKeyedPane`), and `StackArrowKeys` is off there.

**Why.** Design-dna principle 7: every pointer action has a keyboard twin. The plain arrows were already a stack's frame keys, so
the cursor takes ⌥. With two nested focusable containers (the stack's and the room's) the stack's took the keyboard on every click,
so keys only the inner one handles could not be relied on; one container per room now owns every key of that room, as
`SEMRoomFocus` does in the SEM rooms. The one-pixel step makes any pixel of a 4096² picture
reachable; the coarse step alone stepped 40 px.

**Reversal.** If ⌥-arrows clash with a system or app shortcut, change `PaneKey.cursorArrow`'s modifier in `App/PaneKeys.swift`;
the routers and the tests read the key from there. Turning `StackArrowKeys` back on in these rooms brings back the nested focus.

## 2026-11-23 — The download links Sparkle built with the app-name rename, committed under Vendor/Sparkle (#761)

**What.** The website download links `Vendor/Sparkle`, a local package around a `Sparkle.xcframework` built from Sparkle's
source at the pinned tag (`tools/lib/sparkle-pin.sh`) by `tools/build-sparkle.sh` with one build setting changed:
`SPARKLE_NORMALIZE_INSTALLED_APPLICATION_NAME=1`. Sparkle's installer then moves an updated app to `<SUBundleName>.app`, so a
copy installed as macEM.app becomes `Electron Microscopy Studio.app` from its second update on a build that carries this (the
installer that runs is the installed app's own). The framework is built on GitHub's macOS runner (`.github/workflows/sparkle.yml`)
and committed, about 3 MB and no file over 1 MiB, with a `build-info.txt` of hashes that the inventory checks. `tools/release.sh`
refuses a download whose Sparkle helpers are not that build; `tools/appcast.sh` takes `sign_update` from the same tag's official
zip, checksum-pinned. The store build has no Sparkle, as before.

**Why.** Committed rather than built on demand: every build of the app (Xcode on any Mac, six CI workflows, both release
scripts) resolves it with no extra step, and the release signs exactly the binary the inventory checked. Building Sparkle in each
of those would have added a step to each and a slow, failure-prone first build on every fresh checkout.

**What would reverse it.** The rename having reached the users (Sparkle's own note: turn the setting off once it is done); a
follow-up issue tracks it. `Vendor/Sparkle/README.md` lists the steps back to the stock package.

## 2026-11-23 — Show Next Room and Show Previous Room (⇧⌘] and ⇧⌘[) (#837)

**What.** The Workspace menu has Show Next Room (⇧⌘]) and Show Previous Room (⇧⌘[). They step through the rooms of the workspace
in front, in sidebar order, round from the last to the first, and skip rooms with no data for the open files
(`WorkspaceArea.neighbour`). Where no other room of the workspace can be entered, both are disabled; that includes Diffraction and
Results, which have one room each. The rooms keep their place in the Workspace menu's submenus.

**Why.** Rooms had no key of their own after the workspaces came in (2026-11-10), so Indexing could not be reached from the
keyboard alone (the Q10 keyboard-only journey, #800). ⇧⌘] and ⇧⌘[ are the system's next and previous tab keys (Safari, Finder,
Xcode), and nothing else in the app uses them. ⌘1…⌘9 per room would come back to the nine flat keys the workspaces replaced.

**Reversal.** Remove the two buttons from the Workspace menu in `EMStudioApp.swift`. The keyboard-only journey then cannot reach a
second room in a workspace.

## 2026-11-23 — The accessibility audit runs weekly on GitHub's runner (2.3 plan row Q6)

**What.** A new workflow, `accessibility.yml`, runs `AccessibilityAuditJourney` every Sunday and by hand on GitHub's `macos-26`
(never on the Mac: it does not read `MACEM_MAC_RUNNER`) and writes the journey's list into one standing issue, "Accessibility
audit", replaced by each run. The journey now also audits contrast, and prints each issue and the count to the log, where the
workflow reads them. `ui.yml` stays by hand only.

**Why.** The audit listed every issue only when someone ran the journeys, so a regression waited for the next release walk. The
2026-11-10 rule that keeps the journeys off a schedule protects the Mac's screen; a GitHub runner has no one at it.

**What would reverse it.** The weekly run costing more macOS runner time than the org's queue can spare; then by hand again.

## 2026-11-24 — CI: `unit` runs again on a push to main (reverses 2026-11-12)

**What.** A push to main runs `unit` (inventory, core, unit) again, unless the merge changes only docs: the `changes` job now
reads the merge commit as it reads a pull request. A newer push to main cancels the older run (the workflow's concurrency
group), so a burst of merges is tested once, at its newest commit.

**Why.** The nightly review found that main could go red unnoticed until the nightly: the ruleset does not require a
branch to be up to date, so two pull requests that each passed alone can break each other. The cost is at most one macOS
slot per merge burst, not one per merge.

**What would reverse it.** The macOS queue again holding pull requests back for long, with main seldom red; then the
nightly alone again.

## 2026-11-24 — TIA spectra: the room is read from the whole .emi (#906)

**What.** A TIA series of spectra opens in the EDS room when its `.emi` records a `<ShapingTime>` (an EDS detector: FEI-Edx,
EDAX) and in the EELS room when it records a `<GainCorrection>` or `<BiasCorrection>` (the EELS spectrometer's CCD). The whole
`.emi` is read, not the series' own document. An `.emi` that records both or neither, or a `.ser` with no `.emi`, asks once
which room; the answer is kept per file for the app's life, and the agent door's `open_file` gives it as `room`.

**Why.** RosettaSciIO and FormatoKit give every TIA series the signal type "", so the `.emi` is the only witness. RosettaSciIO's
document of `_1.ser` is the first, which is the scan's in every public file (the detector's is the second), so the series' own
document would say nothing. Every public TIA spectrum in FormatoKit's fixtures (the `new` EDS files and the `old` EELS files)
is placed by this rule.

**What would reverse it.** A TIA file whose `.emi` names its detector some other way, or holds EDS and EELS series together; then
the series' detector document, matched by more than its index.

## 2026-11-24 — CI: a pull request's `unit` runs on the org's Mac runner (reverses 2026-11-06 for that job)

**What.** On a pull request from this repo, `unit` runs on the org's self-hosted Mac runner while the org variable
`MACEM_MAC_RUNNER` is set; a fork's pull request, main, tags and the nightly stay on GitHub's `macos-26`. The runner runs
as its own standard user in that user's login session (XCTest launches the app), one job at a time, and clears
DerivedData and the app's preferences and folders before each job. Check names are unchanged.

**Why.** GitHub gives the org five macOS machines; with many pull requests open, `unit` queued for hours (51 runs queued
here on 24 Nov). The 2026-11-06 rule kept pull requests off the Mac so that none waited on it being awake; the variable
now answers that: deleting it sends every job back to `macos-26` at once.

**What would reverse it.** The Mac often asleep or away while pull requests wait, or a failure that only the Mac's state
explains; then delete the variable, and this line back to `runs-on: macos-26`.

## 2026-11-25 — CI: a pull request's `unit` overflows to GitHub's `macos-26` only while the Mac has a queue and GitHub has room

**What.** Before `unit` is queued, the Linux job `changes` counts this repo's queued and running jobs. The Mac takes the
job unless it already holds three (`MAC_DEPTH`: the one it runs and the ones waiting) and no job here waits for a GitHub
macOS runner; only then does `unit` run on `macos-26`. An API error picks the Mac. Check names are unchanged. Periphery
scans a pull request only when it carries the label `periphery`; the weekly scan on main is unchanged.

**Why.** One Mac takes one job at a time, so 13 pull requests queued behind it while GitHub's free macOS runners stood
idle. The first rule (#1051: GitHub whenever the Mac held any job) then sent ten to GitHub's five shared slots, three of
them held by Periphery's 15-minute pull-request scans, and left the Mac idle. GitHub chooses a runner when the job is
queued, not when it starts, so the choice weighs both queues before that.

**What would reverse it.** Failures that only `macos-26` shows (the Mac runs a newer macOS); then drop the `mac` output
from `unit`'s `runs-on`. Unused code that lands because no one added the label; then run Periphery on pushes to main.

## 2026-11-24 — A Simulation document's HRTEM image is an item of its own, in a tab beside its document

**What.** Show HRTEM Image opens "HRTEM of Simulation 1" as a separate item through the app's own Open, so a window that holds the
Simulation document gives the image a tab of its own. The two are paired by name across the windows on screen: the image tab
draws from the document's exit waves, and Defocus or Thickness in either redraws it. The design said images appear in Imaging
"from the same document".

**Why.** One item is one picture in this app (its pixels, marks, FFT region and session file), and one window holds one file
since 2026-11-10. A second item reuses the Image room whole (FFT, Profile, the scale bar, Export Image) with no special case.

**What would reverse it.** Paul's drive finding the pair confusing (two tabs for one simulation); then the Image room would show
a Simulation document's image as a view of that item instead.

## 2026-11-24 — Place Beside draws the pair into the HRTEM image itself

**What.** With Place Beside set, the HRTEM item's picture is the measured image and the simulation side by side (or the
simulation inset in it), resampled to the measured image's nanometres per pixel and matched to its mean and spread; with it
off, the item is the simulation alone. The measured image is named by its file and must be open.

**Why.** The design asks for the pair as one figure with one scale bar. One item is one picture (the entry above), so drawing
the pair into that picture gives Export Image, the scale bar and the agent door's get_image the pair with no new item kind.

**What would reverse it.** Measuring on the simulation alone (FFT, Profile) while the pair is shown; then the pair would become
an item of its own beside the HRTEM image.

## 2026-11-25 — A document names an outside file by name, size and fingerprint; the app keeps the bookmark (#824)

**What.** A document names each outside file as a `LinkedFile`: its name, its size and a fingerprint (the SHA-256 of the size,
the first MiB and the last MiB), never a path. The permission is the app's own security-scoped bookmark, kept in its defaults
under the link's id. A link resolves off the main actor, without interface and without mounting, within 5 seconds: found where
it moved or under a new name, a stale bookmark renewed; otherwise one line says the file is not connected, on a server that is
not connected, or different, with Locate…, and a file with other contents is linked only with Link Anyway. Place Beside's
measured image is the first link; the Simulation document's session file (#908) will save it as it is.

**Why.** The suite's files-exports design, "The sandbox rule for documents that point at other files": a path does not travel to
another Mac and tells a reader the user's folders, and a bookmark inside the document needs a second entitlement and fights the
write-then-rename save. Departure: the line sits in Place Beside's section, where the measured image is named, not in a window
header; a server that is not connected gets Locate… only (Connect, which mounts, is not offered).

**What would reverse it.** Two files that share their size and both ends taken for one (then the whole file is hashed, at the
cost of a pass over a gigabyte scan).

## 2026-11-25 — The toolbar's second button is Export (#1048)

**What.** The slot beside the verb (`ShellToolbar(documentMenu:)`) holds Export, a menu with a primary action: a click runs the
room's main export (⇧⌘E's Export Figure… in the Image and Diffraction rooms, else the first item the room's File menu lists), the
chevron lists the room's exports through the File menu's own view (`RoomExportItems`), and it is off with its reason while the room
holds no document. The Image menu that repeated File > Open Image… and Close is gone, and with it #629's departure.

**Why.** Paul's pick in the design review of 25 Nov 2026: exporting the figure follows every result, and HIG Toolbars puts the
commands people use most there, each also in the menu bar. In full screen with the menu bar hidden, #629's reason for the old
menu, ⌘O and ⌘W still work and the welcome screen has Open.

**Reverse it.** Put `ImageMenu` back in `ContentView` as the `documentMenu` and its row back in `AgentDoorCoverage`.

## 2026-11-25 — Diffraction has parts in the sidebar (#1044)

**What.** The Diffraction workspace lists six parts under it in the sidebar, as Imaging lists Image and FFT: Calibrate, Index,
Simulate, Tilt Plan, Powder and Thickness (`DiffractionPart`). Each shows a few of the room's existing sections, the pane beside the
pattern and the table under it; the pattern, its zoom, selection and overlays stay in every part. A part the document has nothing
for is listed, dimmed, with its reason; Calibrate and Index carry a mark once the scale is known and once Index has answered. A
measured pattern opens on Calibrate until it has a scale, then on Index; a Simulation document on Simulate; its CBED pattern on
Thickness. The part is the window's (`WorkspaceNavigation.diffractionPart`, kept with the scene), the toolbar reads
"file · Diffraction · Index", Show Next Room steps through the parts, and the door's set_diffraction_part and get_window reach it.
`WorkspaceArea.diffraction` stays one room, so no switch over the rooms changed.

**Why.** Paul's design review of 25 Nov 2026: the inspector stacked up to fifteen sections; HIG Layout's progressive disclosure
and 4DSTEM Studio's sidebar of parts.

**Reverse it.** Draw `DiffractionSections.order(kind)` in `DiffractionRoomSettings` again and drop the parts section from
`WorkspaceSidebar`; the door tool and the navigation field can stay unused.

## 2026-11-25 — The Maps room: the map leads, the results trail, the picked point is an inset (#1064)

**What.** The Maps room is one split: the map in the leading pane, the results (the colour key, Grains, Pole figures, ODF,
Histogram) in the trailing pane at full height; no strip under them. The picked point is a small inset on the map, in the
top-trailing corner opposite the scale bar: the Patterns room's pattern there when the map is on its scan, else the point's unit
cell with its IPF colour and Euler angles. Display › Pattern inset hides it (`set_maps show_inset`); it is left out when the map is
smaller than twice its side. Patterns and Indexing are unchanged.

**Why.** Approved by Paul in the design review of 25 Nov 2026 (proposal A): half the room showed the raw pattern under the pointer
while the results shared a short strip that cut the key, the pole figures and the ODF (#1060). Results beside the data they
describe (design DNA 4), the pattern as context on the map.

**What would reverse it.** A drive that needs the pattern large beside the map; then the Patterns room is where it is shown large.

## 2026-11-25 — The Maps room: the map is chosen in its heading, its key sits on it (#1065)

**What.** The map pane's heading is the map picker: a menu of the map kinds (IPF-X/Y/Z, Phase, the file's properties and, after
Segment, the derived maps) on the session's own layer, the property the inspector's Map row set (`maps.layer`, `set_maps layer`).
The inspector keeps Source and the line on what the map shows. The colour key sits on the map's footer beside the scale bar: each
phase's IPF key, the phase legend, the grain map's line or the value layer's colour bar. The results pane loses its Key tab.

**Why.** Approved by Paul in the design review of 25 Nov 2026. Departure from control-placement §1 (a picker in the centre): the
heading names what the pane shows, so choosing it there keeps the inspector to settings; the key belongs with the picture it
explains, not in a tab beside it.

**What would reverse it.** A map kind list too long for a menu, or a key too large for the footer on a small map.

## 2026-11-25 — The Maps room: grain statistics and slip results leave the inspector (#1066)

**What.** After Segment the Grains tab's heading carries the five statistics (grains, mean ECD, area-weighted, mean intercept,
ASTM E112) and its secondary line the settings they were made with; the picked grain's slip planes (Schmid factor, trace and
inclination, a swatch in the trace's colour) are listed under the Grains table. The inspector's Grains and Slip sections keep the
settings (Boundary, Smallest, Boundaries; Load, the systems, Traces), the stale warning and the notes. The Slip section of D-SEM-106
shows its grain under the table now. The door reads the same model (`get_maps` segment and slip).

**Why.** Approved by Paul in the design review of 25 Nov 2026 (proposal C): settings in the inspector, results in the room (design
DNA). The statistics were half repeated in the tab's line already.

**What would reverse it.** A grain table too short at the opening size to show its slip rows; then they move to a detail line.

## 2026-11-25 — The Maps room sits on the frame: Map and Detail panels, Grains and Slip in the bottom area (#1089, #1095)

**What.** The room's centre is the shell's `WorkspaceCentre` with two `CentrePanel`s: Map (its heading's control is the map picker of
#1065, with the map's facts; the point under the pointer in the readout slot) and Detail (Point, Pole figures, ODF, Histogram behind
one segmented control; Point shows the picked point's pattern or unit cell with its Euler angles, then the colour key). The divider
starts at 60 % for the map under its own key (`workspace.centre.maps.fraction`). The map is fitted to its panel; nothing is drawn
over it but the boundaries, the picked grain's outline and slip traces (lines, no label plates), the marker, the scale bar and the
zoom badge. The Grains table and the picked grain's slip planes (a sortable table: plane with its trace's colour swatch, Schmid
factor, trace angle, colour, inclination) are tabs of the shell's bottom area beside Output (panes side by side until #1112, below),
each selected once per window when it first has rows, as the Diffraction tables are (#1094). Display › Pattern inset and `set_maps show_inset` go (Display is listed only
for a value layer, the one with rows left); `set_maps tab` takes point, pole_figures, odf or histogram. This replaces the inset
of #1064 and the key on the map's footer of #1065.

**Why.** Paul's frame review of 25 Nov 2026 on sdss_ferrite_austenite.ang (117 × 100): in a half-width pane at full height the map
was a band across the middle, the inset, the two IPF keys and thirty slip-label chips covered most of it, and the slip rows pushed
the grain table to three rows. One frame for every room.

**What would reverse it.** A drive that needs the key or the picked point beside the map while another Detail tab is shown.

## 2026-11-26 — The bottom area's tables are tabs: one at full width, one toggle (#1112)

**What.** The bottom area shows Output and the room's tables (Diffraction: Readout, Spots, Peaks by part; Maps: Grains, Slip) as
tabs, one at a time at the area's full width, chosen in a segmented header (ShellLayout's `ProcessAreaStyle.tabs`, `process.tabs`);
the infobar keeps one toggle for the whole area. The window selects a table the first time it has something to show
(`DiffractionRoomState.offer`, `MapsRoomState.offer`; a shut area opened with it until #1397, below), once
per table; after that the person's tab, toggle and drag win. A tab left selected when its room or part goes shows as Output
(`ProcessAreaLayout.shownTab`), so the app's own fallback (`keepAPaneShown`) went. The tab header takes 27 pt, so at the area's
ideal height in a 1400 × 876 window a Diffraction table shows seven rows where it showed eight.

**Why.** Approved by Paul (#1112): side by side, Output and two tables were about 180 pt wide each and clipped, and the bar had up
to four toggles that looked alike. Tables need their width; one at a time reads.

**What would reverse it.** A drive that needs two tables in view at once (Readout beside Spots); then the second goes into the
room's centre, not back beside Output.

## 2026-12-21 — Diffraction is steps: Calibrate, Index, Thickness (#1345, #1312)

**What.** The sidebar lists the steps of the document in front (`DiffractionStep`): Calibrate, Index and Thickness for a measured
pattern, Simulate and Thickness for a computed one. Each row has a tick once the step is done and one line saying where it stands or
what it needs. Tilt Plan and Powder are views beside the pattern, chosen inside Index and Simulate by the Beside the Pattern control;
the parts, the door's `set_diffraction_part` and the scene's stored part keep their names. The inspector lists a step's main sections,
the rest behind More Settings, in rows of at least 44 pt. Show Next Room goes from step to step. Amends the entry of 2026-11-25.

**Why.** Paul's decision of 13 Dec 2026 after the whole-app review: steps as the backbone. Six rows were listed for every document,
two to four of them dimmed, with the reason on hover only.

**What would reverse it.** List `DiffractionPart.allCases` in `WorkspaceSidebar` and draw `DiffractionPart.sections` again.

## 2026-12-22 — Imaging is steps: Measure, Particles, FFT (#1345)

**What.** The sidebar lists Measure, Particles and FFT under Imaging (`ImagingStep`), with Simulate first for a simulated HRTEM or STEM
image, each with a tick once it has a result and a line saying where it stands. Show Objects is the toolbar's verb in Particles and
Find Spots in FFT; neither is a button in the inspector any more. The inspector lists the step's sections, what most images never need
behind More Settings. A file opens on its first step. The Image and FFT rooms stay as they are (`WorkspaceArea`); the FFT room's
inspector has the roomy rows too.

**Why.** Paul's decision of 13 Dec 2026 after the whole-app review: Show Objects sat at the bottom of a long section and Find Spots was
found only after scrolling.

**What would reverse it.** List `WorkspaceGroup.imaging.parts` in `WorkspaceSidebar` and draw `ImageSections.order` again.

## 2026-11-26 — The Diffraction toolbar's verb is the part's own

**What.** The toolbar's verb (and Workspace > Run, ⌘R) is the main action of the Diffraction part shown, calling the inspector's
own function: Calibrate (Calibrate on Ring, `DiffractionRingCalibration`) in Calibrate, Index in Index, Simulate in a CBED
pattern's Simulate part, Measure (Measure Thickness) in Thickness. A Simulation document's Simulate (live, with three Show
buttons), Tilt Plan (the plan follows the orientation; its Calibrate is the holder's set-up) and Powder (drawn from the phases)
have no single run and show no verb, only the Cancel of a run still going. Off, a verb's help says what it lacks.

**Why.** Design DNA 3, one verb per room with the blocker as its help, read per part since #1044: Calibrate, Powder and
Thickness showed Index greyed, a verb of another part that told the person nothing about the part in front.

**What would reverse it.** A part whose main run moves to the toolbar alone; then its inspector button goes, the verb stays.

## 2026-11-23 — CITATION.cff follows the release

**What.** release-please writes `CITATION.cff`'s `version` (a `yaml` extra file in `release-please-config.json`), the file
carries no `date-released`, and `tools/run-tests.sh inventory` fails when its version differs from
`.release-please-manifest.json` or when `date-released` comes back. The abstract loses its "not yet in release 1.3.0"
sentence and the `url` follows the page's move to `/electron-microscopy-studio/`.

**Why.** Suite issue RL17 (reach and launch): a citation that names a release two majors old makes people cite the wrong
version. A date that release-please cannot write would disagree with the version after every release, which is the reason
the entry of 2026-11-10 gave for keeping the file by hand. No date is better than a wrong one (CFF does not require it).

**Reversal.** Remove the extra file and the inventory check, and go back to a `docs:` PR after each tag.

## 2026-11-26 — The nanowire demo pattern ships distortion-corrected, with a scale

**What.** `DemoData/twinned_nanowire_frame.hspy` is now the frame (y 84, x 26) of pyxem's twinned nanowire scan corrected as
pyxem's tutorial does it (pyxem-demos notebook 01, "GaAs Nanowire", cell 35: `apply_affine_transformation` with
`[[0.99,0,0],[0,0.69,0],[0,0,1]]`, skimage warp convention about the pattern centre, order 1, back to uint8). Both axes carry
0.028471335881638242 Å⁻¹ per pixel (`DemoDocuments.Shipped.nanowirePatternDeltaQ`, offset 0). `tools/lib/extract-spot-pattern.py`
writes it, from the scan on the runner or from the raw frame first shipped.

**Why.** Paul, 26 Nov 2026: the demo had no scale, so a new user could not run Index without typing a number. The raw frame is
also stretched by about a third in y (lens distortion: its two {111} were 11.0 and 14.6 px apart at 81°; corrected they are
10.74 and 10.78 px at 69.9°, GaAs <110> wants 70.5°). The scale is calibrated on this frame's own GaAs {111} (a = 5.6535 Å), so
it is not an independent calibration: Index finds {111} at 0.3064 Å⁻¹ by construction. The tutorial's own value, sqrt(3)/5.6535/11.4
= 0.02687 Å⁻¹ per pixel, read off the whole scan's mean pattern, puts {111} of this frame 5.6 % short; Paul chooses between the
two (the script's `SCALE`, the app's one constant).

**What would reverse it.** Paul choosing the tutorial's scale or none: `SCALE = 'tutorial'` or `None` in the script, run it on the
raw frame again, and update NOTICE and the constant with the new md5, size and scale.

## 2026-11-26 — The nanowire demo is a mean of like frames, and Index's tolerance has a pixel floor

**What.** `DemoData/twinned_nanowire_frame.hspy` is now the mean of the 64 frames of pyxem's twinned nanowire scan whose spots
match frame (y 84, x 26) best (3 by 3 smoothed, background-subtracted annulus, Pearson 0.73 or more), distortion-corrected as
before, cropped to the 100 x 100 pixels the correction fills, float32, at 0.028326189107119697 Å⁻¹ per pixel (calibrated on its own
GaAs {111}, as before). The demo lands with the shipped GaAs CIF as the room's crystal. Index takes the room's Tolerance, and its
length floor is half a pixel of the image's scale where that is wider than the kit's 0.004 Å⁻¹ (`PatternIndexing.solverSettings`).

**Why.** The 2.6.0 re-walk (26 Nov 2026): Index on the single 144 px frame answered Au, the room's standard. Its {111} sit about
11 px from the centre, so a 1 % window is a tenth of a pixel while the spots scatter by 0.2 to 0.35 px; the kit's seed pairs ignored
the floor (DiffractoKit#249). Paul: the pattern lacks resolution. Averaging like frames, as pyxem's tutorial does with its region
means, cuts the noise (lattice rms 0.197 to 0.115 px) but cannot add pixels; the floor makes Index honest about the pixel.

**What would reverse it.** A demo pattern recorded at a larger camera length or on more pixels: drop the mean and the crop in the
script and update the pins with the new file.

## 2026-11-27 — CI: a light run reports `unit (XCTest)` as passed, on a Linux runner

**Decision.** The ruleset on `main` requires `unit (XCTest)`, `kit boundary` and `pr`. A light Release-PR run (the entry of 2026-11-26)
skipped `unit`, and GitHub refused the merge ("2 of 3 required status checks are expected"): a skipped job does not satisfy a
required check. A light run now runs `unit` on `ubuntu-latest` with every step skipped, so the check reports success in seconds. The
light decision itself is unchanged: it holds only when the base commit's `unit (XCTest)` on main passed.

**What would reverse it.** A ruleset that accepts a skipped required check.

## 2026-12-21 — A databar is found from the pixels, and Particles splits touching particles (#1315)

**What.** An image whose record names no databar is searched for one (`DatabarDetector`: a flat ground across the full width with
sparse high-contrast strokes and a sharp border, at the bottom or the top edge). What is found is cut as a named one is, for every
number of the room, and the Calibration section's Databar switch puts it back. This amends D-SEM-63 ("nothing is guessed", Zeiss
never cropped). Particles splits touching particles by default (scikit-image's watershed recipe, 10 px between centres); leaving out
the edge particles is off by default.

**Why.** Paul set the defaults in #1315: on a TIFF without a vendor record the databar's letters were counted as objects, and touching
particles were counted as one. 10 px keeps the planted ellipses of the tests whole and splits discs from about 6 px radius up; at
scikit-image's own default (1 px) every particle with an uneven outline falls apart. Particle counts differ from earlier versions.

**Marks saved earlier.** A session file is of one picture, its size included. Where marks were saved on the picture with its databar
in it, the file opens on that picture with the switch off, so no saved mark is refused.

**What would reverse it.** Pictures that lose rows that are no databar: the search then asks before it cuts.

## 2026-12-21 — The picture's tools stand beside the picture (#1346)

**What.** The Image room's Pan, Distance, Angle and Profile are a strip of icons and words on the picture's leading edge (EMSuiteUI's
`pictureTools`), in a column of its own, so it never covers the image. The line above the picture names the tool in hand and says what
to do with it. The Measure section keeps the list of marks and the selected profile's width; its picker is gone. Zoom out, Fit and
zoom in are buttons on the picture in the Image, FFT, Patterns, Indexing and Maps rooms. The keys stay the Image menu's (⌃⌘1 to ⌃⌘4).
EDS follows with the shared room in EMSuiteUI.

The Diffraction room's Ring, Spot and Tilt (22 Dec) stand the same way beside the pattern in every part, with ⌃⌘1 to ⌃⌘3; the line above the
pattern says what Tilt waits for while no simulated spots are drawn. The header keeps the scale's short summary, so the tool line has room. The EELS
room's Select, Rectangle, Ellipse, Polygon and Line stand beside its maps, with ⌃⌘0 to ⌃⌘4 as in EDS. In both, Zoom In, Fit and Zoom Out
stand under the tools and move all maps at once; they cover no map (EMSuiteUI 0.28.0).

**Why.** Paul, 13 Dec 2026: visible picture tools on the picture's edge. People did not find the tools among the settings, and zoom had
no visible control at all. Departure from control-placement §1 (a picker belongs in the inspector): a tool acts on the picture.

**What would reverse it.** A drive on a real image where the strip takes width the picture needs.

## 2026-12-22 — Results is a tray at the bottom of every room, not a workspace (#1313)

**What.** The Results workspace and its sidebar row are gone. Results is the first tab of the bottom area in every room, beside the
room's own tables and Output. Shut, the status strip names the count and the newest result ("Results 3 · Angle 1 58.3°"), and the
room's table when that is the tab in front; open, one table lists the file's measurements and the window's SEM results as Measurement,
Value, ± and From, with Copy, CSV… and Report…. ⌘5, the key the workspace had, opens and shuts it. The report's choices are a sheet,
from the tray and from File > Export Session Report…. The method and the numbers behind a row are at the top of the inspector's Info tab
while the row is selected. The Show switches are gone: the table's sections do that job. File > Export Results… (⇧⌥⌘E) is listed in the
Image, FFT and Diffraction rooms; the EDS and EELS rooms keep their own results file. A window saved in the old workspace opens in the
Image room.

**Why.** Paul, 10 Dec 2026: to see a number just measured, the person had to leave the room that made it. A new result opens nothing; only
the line changes. A room's own table (Readout, Profile, Objects, Grains) still comes forward once per window, the first time it has
something to list, as before: it is part of the step, not a result list.

**What would reverse it.** A drive in which the tray is too low for the tables people work in: Results then needs a window of its own.

## 2026-12-22 — A simulation is one document with steps: Crystal, Diffraction, HRTEM, CBED, STEM (#1311)

**What.** Every window that shows a part of a simulation lists the five steps in a Simulation section of the sidebar, above the shown
workspace's other steps. Crystal (phase, orientation, specimen) and Diffraction are the Simulation document; HRTEM, CBED and STEM stay
pictures in tabs of their own, which a row brings forward or opens on their Simulate step. Show HRTEM Image, Show CBED Pattern and Show
STEM Image are gone from the inspector; the door's `run_simulation`, `run_cbed` and `run_stem` stay. A row starts no long run: the
toolbar's Simulate does, and a static lattice's HRTEM image stays live. A new simulation opens on Crystal, a CBED pattern on Simulate
(Thickness before). Amends the entry of 2026-12-21 on Diffraction's steps.

**Why.** In the review of 13 Dec 2026 the pictures of one simulation were scattered over tabs and rooms, reached by three buttons in two
sections, and nothing said they belonged together. The pictures keep their own tabs, so two can stand side by side and each keeps its
marks and exports.

**What would reverse it.** A drive in which switching tabs from the sidebar is confusing: the pictures then become panes of one window.

## 2026-12-22 — One line above the picture says what to do next (#1347)

**What.** Every room with a verb has one line above its picture: the verb to press and what it does; why it cannot run yet; or, once its
result is there for the settings now, the result and a button to the step after. The words are the toolbar button's own
(`RoomPrimaryAction`), so the two cannot disagree. Imaging's steps are jobs of their own, so none is offered as the next. A room the
file has nothing for says why under its name in the sidebar. A file keeps its own part of the Diffraction workspace, and one never seen
opens on its first step, not on the last file's.

**Why.** In the review of 13 Dec 2026 the next step was silent and the reason a verb was off showed only on hover, which a finger does
not have. Departure from control-placement §1 (the centre holds data only): the line says what the data needs, and since #1348 what the result is: its
numbers, what they cover and what to know before they are used.

**What would reverse it.** A drive on real data where the line only repeats what the person already knows.

## 2026-12-22 — Everything a room exports is one list (#1349)

**What.** The toolbar's Export button opens a list of every file the room can write, by name, under Figure, Table and Data. The File menu
repeats the same list (`RoomExportList`). All of a room's files are always listed; one that cannot be written yet is dimmed and says why.
No inspector of this app has an Export section. The two switches of the EDS and EELS maps figures (scale bar, selected region) are at the
end of the list, and Open in Maps has its own section in the Indexing inspector. The keys are unchanged (⇧⌘E, ⌥⌘E, ⇧⌥⌘E). The EDS room
is EMSuiteUI's and leaves its section out for this app; its region tools stand beside the maps, as #1346 has them.

**Why.** In the review of 13 Dec 2026 people found some exports in the toolbar, others in the File menu, and the particles' CSV only at
the bottom of the inspector. The button's click wrote the EDS room's spectrum when the maps were wanted. This ends the click of #1048
and the lists that changed with the state (#631 stays: the File menu lists the room on screen only).

**What would reverse it.** People who export the same figure many times and miss the one click: ⇧⌘E is that click.

## 2026-12-22 — The fast first steps run when a file opens (#1350)

**What.** The FFT step finds its spots on the first transform of a file, and the Diffraction room moves a measured pattern's centre from
the image's middle to the direct beam, each once, with the settings its control uses. EDS Auto ID and the EELS t/λ map already ran on
open. The section says the answer was found when the file opened, and Remove All or Reset takes it back. Nothing chosen meanwhile is
replaced: a region, a preprocess or a clicked spot, a typed centre, a ring. DiffractoKit's `PatternCentre.find` refuses a beam behind a
stop, and the centre then stays at the image's middle. A pattern longer than 1024 px is searched on block means, which keep the centroid to a
fraction of a block. A computed pattern's centre is known and is not looked for.

**Not automatic.** Spots of a diffraction pattern: on a powder pattern the finder would list hundreds, and a click beside found spots
would change what Index reads. Index finds them itself when none is marked. Indexing, quantification, segmentation and simulations
never run unasked.

**Why.** Paul, 13 Dec 2026: only cheap steps run automatically.

**What would reverse it.** Files on which the found spots or centre are more often removed than kept.

## 2026-12-28 — The iPad app opens with the shared library, in one window (#1302)

**What.** `EMStudioPad/Shell/PadLibrary.swift` hands EMSuiteUI's `LibraryModel` this app's file kinds, its opening and its row pictures; the
app has no list, picker or folder code of its own. The library is the empty window's page until a first picture is on screen, and a panel
over the picture after that. The app's folder stands in Files, and a file opens in place, never as a copy. `UIApplicationSupportsMultipleScenes`
is off: the open images belong to the app, not to a window.

**Why.** 4DSTEM Studio's iPad app opens with the same library, so a person learns it once. A second window on the same open images would move
the first window's selection.

**What would reverse it.** The open images split by window; then the key in `EMStudioPad-Info.plist` goes.

## 2026-12-28 — The iPad's Image room is the Mac's session with other views (#1302)

**What.** The iPad app opens, scales, measures, undoes and exports an image through the code the Mac app uses: `OpenItems` with
`ImageFileReading`, `ImageMeasurements`, `MarkFormat`, `MarkUndo`, `ScaleUndo` and `ExportSnapshot` moved from the Mac app into
`TEMSession`. `EMStudioPad/` holds views and the one thing a finger needs beyond them, a mark while it is drawn. The iPad's own open,
grey picture and length words of #1384 are gone.

**Why.** Two apps that measure the same image have to give the same number. A second model would need a test for every way they could
part; one model needs none. `PadExportTwinTests` checks it from outside: the Mac app measures the line each iPad CSV names and writes
the same CSV.

**Marks.** Marks and a scale set by hand are read from the session file beside an image and are not written there: iPadOS gives an app the
file a person picks, not its neighbours. The app keeps them (2026-12-28, "Marks are kept").

**What would reverse it.** A room whose iPad version works on other state, not only with other controls.

## 2026-12-28 — A file opens again with the work done on it (#1378, #1210)

**What.** The app keeps the work done on a file in the Image, FFT, Particles, Diffraction, EDS, EELS, Patterns and Indexing rooms (not yet
in Maps) in its own folder (Application Support, `WorkStore`), one JSON record a room, found again by the file's contents (its size and the
SHA-256 of its first and last MiB), so a moved or renamed file has it and nothing is written beside the data. It is written as it changes,
and before a file closes or the app quits; what is done while a file's work is still
coming back is written too. A file closed before its record was read has its work written then: in EELS joined with what is there,
elsewhere only where nothing is there, and Output says so if not; the marks go on from those they came back with. What a room finds by itself
on opening is not work and is not kept, and the frame shown and the Databar switch are kept but never replace work done before. A result is
made again from its choices, as only cheap steps run by themselves (13 Dec): the steps that can be long, a filter run in the FFT room,
Process, the EELS stages, and Quantify and the composition maps of EDS, only when they took up to 10 s the last time, else they wait for
their button with the choices in place. The others are short on any image: the spectrum, the spots, the rings, Index of a pattern (at most 2
s, docs/performance.md), Show Objects (15 ms on 512 x 512 px, and its time grows with the pixels) and the strain maps (at most 2048 x 2048
px). An indexing run of a scan is kept whole, bit for bit, as bytes beside its record, with a link to each master pattern and the detector
it was made on: with the projection centre changed in the file since, the run reads as stale. A run is let go only once a newer one of its
method has ended with a row, so a quit or a crash on the way costs the new one alone; a finished run is let go only for another finished
one, and closing a scan with newer rows on screen that stopped before the end asks first. Runs are kept up to 1 GiB in all, those of the
files worked on longest ago going first, and one over 512 MiB is not kept, which the app says. Close File asks while an indexing run is
going, or when not all the work could be kept; Quit ends a run as Stop does and keeps its rows, unless a finished run is kept in their
place. Both say so before it happens. File > Start Over… clears a file's work.

**Why its own folder, not a session file beside the data.** Data folders are often read-only, on a server, or shared, and the sandbox
asks before the app may write beside a file. The marks' session file stays what it was: the one to share.

**Marks are kept.** Marks and a scale set by hand that are not in the session file are kept the same way, on the Mac and on iPad, in a
record of their own that holds the session file's two texts (`KeptMarks`). Close File and Quit ask about marks only when the app could not
keep them. Save to Session writes the session file as before, and the record then goes. When both exist, the kept marks are shown and the
session file stays as it is: a save over one that has changed since asks first, and Go Back to Session File… shows its marks instead. The
other rule, the session file first, would have dropped unsaved marks without a word whenever a colleague had saved theirs.
A file written anew while its image is open is another file to the record: read again, its marks are kept for what it is now, unless it has
kept marks already, which stay; not read again, the close asks. A second copy of the same bytes shares the record, and
opened second it is given the first one's marks, to change or remove as its own. Otherwise marks in the record are never written over by the
other copy's: that one's are then not kept, the room says so, and its close asks. Each looks at the record when a file closes, and when the app
quits or goes to the background, and writes its marks again where the other has removed them.
Marks kept that do not fit the picture, or that a newer version of the app kept, stay and are named in the room; marks drawn then are not
kept. File > Start Over… deletes the first kind (on iPad, Delete Kept Marks…), never the second. A session file from a newer version is never written over nor gone back to. One that macOS keeps from the app can be chosen
under kept marks, which stay; iPad offers Go Back to Session File too, as deleting every mark there would otherwise hide the file's for good.

**The demos keep nothing**, those shipped with the app included, so a tutorial or a reference measurement starts the same way each time. Nor does a file the agent door opens with `fresh`.

**What would reverse it.** People who need the work to travel with the data to another Mac: the records can then be exported into the
session file, whose format has room for them.

## 2026-12-28 — How a series is added up

**What.** A drift-corrected sum follows each frame against the frames before it, then once more against the mean of the others, on frames smoothed by
2 px and without the camera's bad pixels. It moves frames by whole pixels and keeps the area all of them show, so every pixel is a sum of counts. A frame whose match is no better than
noise or far below the other frames', or that jumps away alone is doubted; it stays in the sum until the person leaves it out.

**Why.** Whole pixels and the common area are HyperSpy's defaults. Its Sobel filter, and its median over every pixel, are not taken: at one electron a pixel they
misplace 14 or 15 of 15 frames of planted series that the smoothing follows (`docs/parity.md` has the table). A doubted frame is not
dropped unasked, because leaving data out is the microscopist's decision.

The bad pixels are found from nine frames of the series together (the smallest and the largest value of each pixel), which costs up to nine more
reads, and up to as many again when one of the nine was blanked. Two rules that looked at one frame failed: in a sparse frame an electron looks like a hot pixel.

The place is the highest correlation over the pixels both frames cover, not the peak of the windowed cross-correlation (HyperSpy's): on two public series that peak
was up to 32 px and up to 208 px off (issue 1407), because a window that stands still over broad contrast pulls it towards no shift, and because on a lattice
a long drift against the first frame lands on another period. Taking a broad background off first was tried: it follows
weak specimens under uneven light, but it loses the particles that tell a lattice's periods apart, and a beam's edge then holds the frames without a word.
Each frame is placed on the mean of all frames before it, which grows with the drift, not on the first frame: a long drift leaves nothing of the first frame in view.
How firmly a frame is held is reported beside its shift, because a match alone does not show it.

**What would reverse it.** Real series that this search loses and an edge filter follows.

## 2026-12-28 — A STEM image fills coarse first, and Stop keeps the potential (#1413)

**What.** A STEM run computes every fourth position in both directions first, then every second, then the rest. A position not yet reached
shows the value of the nearest one computed, as a block, never blended, and the image's notes say how far the run came and that equal
columns can still differ; the smooth drawing starts when every position has a value (with frozen phonons, after the first configuration). A
run stopped inside a later configuration says how many positions are the mean of one more. Stop ends the run after the round under way and
keeps the potential, so Continue goes on at once; a round longer than two seconds is dropped. On the GPU a round is 0.1 to 0.2 s of work on
an M5 Pro (`STEMImage.batchBytes`), not the 512 MB of the kit, which hold a third of a usual scan or all of it, 2 to 8 s; with frozen
phonons it is at least 8 positions, since the kit makes every slice again in each round (1 s at 50 nm). The potential is let go when another
simulation starts, a setting changes or the document closes.

**Why not row by row.** One unit of the crystal is computed and repeated over the image, so row by row leaves an empty stripe in every
repeat until the end.

**What would reverse it.** People who read numbers off an unfinished image in spite of its note.

## 2026-12-28 — Outer Laue zone spots are always named, their circle is a setting (#1413)

**What.** A dynamical spot takes the name of the reflection nearest the Ewald sphere, as abTEM names it, with no switch; the Spots table adds
"first-order Laue zone", and ", off the Ewald sphere" to a spot of an outer zone whose excitation error is above 0.28 of the distance between
two zones, on a tilted crystal too (a thin crystal's reflections are drawn out along the beam, so a {1 1 1} reflection of the next zone
shows at ⅓ {4 2 2} of silicon down [1 1 1]). The circle of a zone's ring is off at first and switched on in Settings > Images, since a
switch for every document is not a room's (control-placement).

**What would reverse it.** Patterns on which the outer names hide the zero-order ones people look for.

## 2026-12-28 — A sum and an edited image are images of their own

**What.** Align and Sum opens the sum as a new image, in a tab of its own; the first edit of a file (crop, turn, flip, bin, smooth) opens a copy and is made there.
Both are measured and exported in every room as any image is. The methods record names the file they come from and lists how they were made.
The file, its marks and its saved work stay untouched. A new sum takes the place of the last one while nothing was done with that one;
otherwise it opens beside it. An edit that moves the picture is refused while marks are on it, and every edit while FFT spots,
atom columns added or deleted by hand or work in the Diffraction room are.
What to doubt about a sum is said in the Image, FFT and Diffraction rooms, and a pixel size set by hand on the file stays "set by hand" on the copy.

**Why.** Marks and spots are places in pixels. An image whose pixels change under them would show old numbers on a new picture. ImageJ
and HyperSpy make a new image for the same reasons. Moving marks along with a crop or a turn would work for some edits and not for a turn by an angle or a bin
with a scale set by hand, so one rule holds for all.
For the same reason an edit that moves the picture, taken back or made, ends the steps of Edit > Undo that would put marks, spots or a scale from the picture before
on it, and the Diffraction room looks for the beam again. The steps of the Particles view, the FFT and the Diffraction
room end with any edit, a smoothing too.
A sum or a copy opens on the contrast its file would open on: without its outliers, or on the full range for a simulated image or an exported picture. More brightness by adding
frames or pixels lets go of a range set by hand and keeps a full range that was asked for.

**Not kept.** A sum or a copy is not saved with the file's work: Export TIFF… or Export HyperSpy File… keeps it.

**What would reverse it.** People who measure first and crop later: marks can then move with the edits that keep them exact.

## 2026-12-28 — Undo in the Diffraction room covers every change, and Index's answer comes back (#1408)

**What.** Each change a person makes in the Diffraction room, and the settings of one agent call, is one named step in Edit > Undo (a ring fit or
an Index the call starts is a step of its own when its answer lands): the centre, the
calibration, the phase, the tolerances, the rings and spots, Index, its solutions, the simulated spots typed, flipped, tilted or dragged, and
the Holder, Precipitate and Powder sections. A step holds what it changed as values. Undoing another phase brings back Index's answer with its verdict and the crystal it was made with,
and redoing Index does not calculate again. How the pattern is looked at is not a step: the zoom, the hkl labels, the simulated spots or the variants shown or
hidden, the ring tool's annulus, the zone axis picked in the tilt plan. Nor is Fit scale in
Find Phases, a setting of that search.

**A step looks only at the parts it changed.** It runs while those are as it left them, so the beam found meanwhile, or a setting changed another
way, neither blocks it nor is lost. An undo stops a ring fit or an Index that is running only when it changes what that run reads
or writes, and the status line says that it stopped.

**An undo is seen.** A window has one Edit > Undo for all its files. A step of a file, a room or a part that is not on screen brings it in front;
one that no longer fits changes nothing, and the status line says so (`UndoShown.swift`).

**Start Over is not a step.** It asks first, and clears the steps with the work, as do another image and the work of an earlier opening on its way back.

**What would reverse it.** Steps whose values grow to megabytes: the answer would then have to be calculated again from its choices, as a file's work is.

## 2026-12-28 — Undo in the FFT room covers every change, and finished results come back without a run (#1408)

**What.** The region (a whole drag, a held arrow key), the window, smoothing and band-pass, the finder, the spots found, added, removed or put in
the mask, the mask, the filter's parameters and the strain reference are each one named step, as in the Diffraction room. The settings of one agent
call are one step, and Find Spots is one when its spots land. Which picture is shown, its colours, the zoom and the selected spot are not steps.

**Filter and Map Strain are not steps.** They change nothing the person set, so there is nothing to take back; the steps carry their results.
An undo that returns to the settings of a finished run shows its result again.

**One filter run and one set of strain maps are kept beside the ones shown.** Going back and forth over one change needs no run. An older result
is made again by itself, with the running sign of any run: a list of steps that held every picture would fill the memory of a Mac with 4k
images. Back in a room that was left, as in a file reopened, only a filter run of up to 10 s is made again; a longer one waits for Filter. An undo ends a run only when it changes what the run reads, and the status line says so.

**A drag of the region that ends where it began changes nothing.** Its samples take the results away while the region is elsewhere; back at the start they
return, for a drag that changed nothing is no step and could not be undone. A filter run still going starts again.

**A click on the transform ends the room's own search for spots.** On a file just opened the room looks for spots by itself; a person who clicks one
meanwhile has begun their own list, so ⌘Z takes that spot back and leaves the list empty. Find Spots finds them.

**What would reverse it.** Runs so long that people wait for an older one after an undo: more results could then be kept, up to a stated size.

## 2026-12-29 — Undo in the Particles view covers every setting, and the objects found before come back without a run (#1408)

**What.** Every setting is a named step: the object choice, the threshold, the smoothing, the areas and distances, the switches, and the region with a
whole drag as one. Positions of the Level slider or presses of a stepper less than a second apart are one step; a
longer pause in a drag of the slider begins another, for the shared slider does not say when it is let go. The settings of one agent call are
one. The outlines, the tinted mask and the selected object are not steps.

**Show Objects is not a step.** It takes nothing away that a person set. Settings that go back to those of the objects found before have them on screen
again at once. An undo never ends a run: it finishes, and a redo has its objects.

**One set of objects is kept beside the ones shown.** Its labels are as large as the image, 64 MB for one of 4096 × 4096 pixels. For older ones the
view says to show the objects again. The kept set goes with the picture, and when the file is put aside.
A simulation draws its images again after an undo in it; one that is the same in every pixel and in its scale keeps its objects.

**A step holds all the settings, not the one it changed,** so a setting added later needs no step of its own. Putting back a databar at the top of the
picture, or leaving it out again, clears the steps, for their regions would lie on other pixels.

**What would reverse it.** Objects that take minutes to find: more sets could then be kept, up to a stated size.

## 2026-12-29 — Undo in a simulation covers every setting, and a finished run comes back with them (#1408)

**What.** Every control of the steps Crystal, Diffraction, HRTEM, CBED and STEM is a named step in Edit > Undo; positions of the Defocus slider
less than a second apart are one. Simulate, the stored thickness shown, the ringed atom columns and opening the measured image again are not
steps: they take nothing away that a person set. The CBED step in the sidebar is one where it switches a parallel beam to a convergent one.

**Four lists of settings, by where their controls are:** the specimen, the microscope of the HRTEM image, CBED and STEM. Each picture has a
tab of its own, and a tab its own Edit > Undo; a list used from two tabs forgets the steps of the first, so ⇧⌘Z after an undo that brought
another tab in front belongs to the tab the undo was pressed in. The voltage is the document's, so its step sets the pattern and the image
alike. The settings of one agent call are one undo, whichever lists they are in.

**The run shown before is kept beside the one shown,** one each for HRTEM with frozen phonons, CBED and STEM, so Frozen phonons switched off by
mistake costs one ⌘Z and not the run. It is shown when its settings are back by an undo or a redo; typed back, at the latest by Simulate.
It is as large as the run shown: HRTEM's exit waves, about 256 MiB for most, the CBED patterns, or a STEM scan without its potential. For older
runs, and settings never run, the picture shown stays until the next Simulate.

**An undo ends a frozen-phonon run only when it changes what the run works from,** and the status line says so; the configurations that landed
come back with a redo, for Continue. A smaller number of configurations ends the run there. A CBED or STEM run goes on to its end; settings
undone meanwhile then have their earlier picture again, and a redo has the new one.

**What would reverse it.** Runs so long that people compare more than two: more could then be kept, up to a stated size.

## 2026-12-28 — The scan's results have a table of our own (#1416)

**What.** The Indexing room's Results are drawn by `LongTable` (`EMStudio/UI/LongTable.swift`), not by SwiftUI's `Table`: it builds the rows in
view and a few beside them, and asks `IndexingListedRows` for each by its place. Titles sort, a click picks a row, ⌘ and ⇧ extend, the arrows
step, Home, End and the page keys scroll, ⌘A and ⌘C are the Edit menu's. A point picked on the map brings its row into view. The columns fill
the pane, and a title's edge drags its column. It names no AppKit view, so the iPad can use it.

**Why.** `Table` keeps an entry for each row it is given and takes them out one by one: a second run on 206,250 points held the window for up to
76 s, and leaving the room for 6 s.

**What would reverse it.** A `Table` that takes its rows by place. The other tables of the app are short and stay `Table`s.

## 2026-12-28 — The EBSD rooms in the shared look: the larger map, its key beside it, one set of marks

**What.** Maps draws its map with the Detail in a band under it, or beside it as before, whichever gives the larger map at the dividers'
first places (`MapArrangement`); the arrangement on screen stays until the other one is 10 % larger, so dragging a window's edge does not
flicker, and each has a divider of its own. The band has no title, its tabs name what it shows, and the pattern, its words and the colour
key are as high as the band. In Maps, Indexing and Compare one view draws the IPF key with its corner names (`IPFKeyCell`); keys, phase
legends, colour bars and "not indexed" with its number stand on the ground under or beside the map (`MapWithKey`), in a place kept before
a run, so neither Index nor another layer moves the map. The picked point is a cross, white on a map in colours and yellow on a gray one.
Detected bands that match are cyan and solid, unmatched ones orange and dashed, the simulation cyan (dotted in Indexing), and "Pattern with
overlay" exports the same inks. EBSD patterns open on their 0.5th to 99.5th percentile; maps of quantities stay at the 1st to 99th. Phases
drawn in matplotlib's Tableau colours appear in the suite's palette in the map, its legend, the exported figure and the Indexing room
(`PhasePalette`).

**Why.** The walk of 28 Dec 2026: a scan wider than high stood small in the left half of the window beside a mostly empty panel, the
indexing legend covered the map's corner, and each room drew its own circles, labels and zoom text. The stored colour names stay orix's
(`tab:blue` and so on), so a file written here still opens there with the same names; only the drawing changes, because Tableau's
red and green are one colour to many readers.

**Grain and phase boundaries keep no dark edge**: at one map pixel a grain it would cover the grain.

**What would reverse it.** A drive in which the band's pictures are too small to read a pattern; then the pattern gets a larger share.

## 2026-12-28 — Images and patterns open without their outliers

**What.** A picture opens on a contrast window made from its own values, and the Contrast row above its histogram says Auto, Full Range or
Set by Hand. Auto is the 0.5th to 99.5th percentile of an image of a detector and of an EBSD pattern, everything up to the 99.8th of a
diffraction pattern (its dark end is the background, and nothing is cut there), and the 1st to 99th of a map of a quantity, as before. The
iPad's Image room opens the same way (`OpeningContrast`). Images and patterns open in gray. The window is read from about 65 536 pixels
spread over every column.

On its full range, without the row, opens what holds no outliers to leave out: a picture that was exported with its contrast (a TIFF of the
screen, a colour TIFF, a PNG, a JPEG), whose author has chosen it already, and an image the app computed. A simulated image with a measured
one beside it (Place Beside) opens as the measured image does, since its hot pixels are in the picture; when the measured image goes, the
simulation has its full range again. A window set by hand on the pair is in the measured image's counts and goes with it, also when another
image takes its place.

In the FFT room the Region, Masked Inverse, ABSF and Wiener views follow the file's rule over their own values: a filtered image is made of
the detector's pixels, a hot one included, and drawn over its whole range it stood dark beside an Original that leaves the pixel out. They
follow Full Range too, but not a window set by hand, which is in the file's values. A strain map opens on the 1st to 99th percentile as
every map of a quantity, made symmetric about zero by its larger end, of the points where the lattice is seen: both reflections' fringe
amplitudes reach half their own 99th percentile. Beside a crystal the phase is noise and its slope takes any value; over all points that noise
set the range (±63 % on a real image) and the crystal stood nearly white. Every point is drawn, the words under the map say how many lie
beyond the bar, and with the image's Contrast on Full Range the map shows every value.

Reset Range under the histogram has two steps: a window set by hand goes back to Auto, and Auto opens to the full range. Same contrast for
every frame holds the window shown; switched off, it goes back to what was chosen before it, Auto or Full Range.

**Why.** One hot pixel took the whole contrast: a file of 35 to 60000 whose picture lies between 146 and 352 opened black, and its window had
to be set by hand first. Percentiles, not a multiple of the standard deviation: they are the same for a narrow and a long-tailed
distribution, a hot pixel does not move them, and they can be said in one sentence. Half a percent of an image is lost to the eye at each
end; a pattern's brightest 0.2 % are its spots, so more would flatten them.

**No number changes.** Measurements, profiles and exports of data read the pixels. An exported figure is drawn on the window on screen and
states it.

**What would reverse it.** Images whose few extreme pixels are the finding, such as single bright atoms on a dark support: then their kind
opens on its full range, as a render does.

## 2026-12-28 — Saving and exporting is walked through the save panel once a week (#1442)

**Decided.** `SaveExportJourney` runs every Sunday on GitHub's Mac, on `main`; the other journeys stay by hand (2026-11-10).

**Why.** The other journeys write with `--export-dir`, past the save panel and the access macOS gives with it, so nothing showed that a
person can save. The panel is the system's and can change with macOS while our code stays the same: a pull request would not notice.

**What would reverse it.** A panel that cannot be driven on GitHub's Mac: then the release walk presses it.

## 2026-12-28 — The unit tests' host has an identifier of its own (#1383)

**Decided.** The Debug configuration builds the app as `com.mac4dstem.macTEM.testhost` (`MACEM_APP_ID` in `Config/Version.xcconfig`). Develop
and Release keep `com.mac4dstem.macTEM`, and `tools/release.sh` checks it as `tools/release-store.sh` does. The UI journeys keep the app's
when `tools/run-tests.sh ui` runs them; ⌘U on the `EMStudioUI` scheme in Xcode does not.

**Why.** macOS keeps settings, saved windows and Application Support under the identifier, so a test run on a person's Mac changed those of
their own copy. A setting on the command line would miss ⌘U; defaults of its own would leave AppKit's window keys behind.

**What would reverse it.** Nothing planned.

## 2026-12-28 — What a DigitalMicrograph file opens as, and scales that are not the picture's own (#1424, #535, #536)

**What.** A .dm3 or .dm4 opens on its first image, as before. Only in a file without one does the Image room open the first map GMS computed
from EELS spectra (a thickness map, say), then the first image stack, a frame at a time. The EELS room opens GMS line scans and
single spectra beside spectrum images, from .dm3 as well as .dm4: an object the file names EELS, or, in a file that names none and holds no
X-ray spectra, a line scan or spectrum with an axis in eV and no signal of its own. A line scan is one row of positions with the file's step.
The room holds one of a file's EELS objects (and its core loss): a spectrum image before a line scan, a line scan before one spectrum.
Among several of the same scan the low loss goes by energy, not by the order in the file: the one that holds 0 eV, else the lowest that starts
below 50 eV and waits for Align.

A picture whose scale is not in it takes it from the text file a Hitachi or JEOL SEM saves beside it, when that file is for a picture of this
size and its numbers agree with each other (FormatoKit's `SEMSidecar`); the Info tab says the scale came from there. TIFF takes it too, as
the same microscopes save both, but only a TIFF that states no scale itself. A Fiji or ImageJ TIFF whose unit is written as nm, pm, Å or
µm has that scale.

**Why.** An image first, so no file that opened before opens on something else. GMS writes no signal on a spectrum copied out of
another, and it leaves the EELS signal on the maps it computes, so the axes decide. RosettaSciIO reads an ImageJ scale only in microns, but Fiji
writes the unit in words, and its pixels are then in that unit.

**On iPad** a stack opens on its first frame and says that the others are not shown yet (since the Image room of the shared open, it has them all, with a slider). iPadOS gives an app the file picked
and not the one beside it, and does not say whether there is one. A picture opened from Files without a scale therefore names the text file that
may hold it, and opens with the scale from its folder in the library (#1460). That sentence is not a note of the image, which exports carry.

**What would reverse it.** A GMS file with an axis in eV and no signal that is not EELS, or a text file that passes the checks and is for
another picture.

## 2026-12-29 — An EELS thickness in nm needs numbers somebody stated, and Align says where it looked (#1467, #1461)

**What.** t/λ needs nothing and stands at once. A thickness in nm appears when its numbers are there: the λ typed, or for the estimated λ
(Iakoubovskii) the density, the beam energy and both angles, typed or the file's. The room names the missing ones and fills in none: it no
longer starts at 2.7 g/cm³ or at a λ of 100 nm.

Align looks for the zero-loss peak in the Signal range, ±5 eV at first. A typed range is the one searched, unless it holds no channel of the
axis. Where the axis starts above 0 eV and ±5 eV holds no peak of its own, Align looks within 5 eV of the map's highest point, and a warning
beside t/λ names that energy, since it can be a plasmon. exSpy searches the whole axis there; a thick pixel would then be lined up by its
plasmon. Where the axis holds 0 eV but the highest point lies outside the range, and the range has no peak of its own, Align runs as asked
and a warning names that place; the range is not widened by itself. The subpixel pass compares with the first pixel that has a clear peak
(exSpy: with the first pixel); with a range away from 0 eV it is left out, and the readout says so.

**Limit.** This is for a low loss with a core loss beside it. A file of one cube that starts above 0 eV stays a core loss without Align or t/λ:
nothing in it says whether its axis is off or its zero-loss peak was never recorded.

**Why.** A density nobody typed made a thickness that is wrong by tens of percent for gold and looked measured. A peak outside the range was
lined up by its background without a word. Widening the range unasked would take a plasmon for the peak in a file that holds no zero-loss peak.

**What would reverse it.** A phase or an element list the room can take the density from: then it is stated, with its source.

## 2026-12-29 — Words and new tables leave the picture where it is (#1397)

**What.** The line above the picture is two rows of text high whatever it says, and it keeps its place while a run has no words for it.
Where the words need more, the first warning stands by its first clause, and Show All opens the sentence and every warning. The place goes
only with a step that has no verb; the sum of an image series keeps it in Measure, where its line says what was summed, and in any step
where there is something to doubt about it. A table that fills, or Index's answer, comes to the front of the bottom area; a shut area stays
shut and its toggle gets a dot. The Diffraction room's Readout is offered with its first ring or spot, no longer empty. The toggle opens the
area on the new table, ⌘5 on Results, where every table has a button.

**Why.** In the walk of 28 Dec 2026 the picture moved by 12 to 78 px when words came and went or the area opened by itself, and a click then
missed. The second warning is one press further away than it was; the button says how many there are.

**What would reverse it.** People who do not find their table. Then the line above the picture names it with a button; the area still does
not open by itself.

## 2026-12-29 — An error is part of the window, not an alert

**What.** A file that did not open, a failed export or a refused mark stands as a panel at the head of the window's data (EMSuiteUI's `problemPanel`; at its foot it covered the scale bar and the zoom buttons, #1517): what
did not happen, why in one sentence, the ways out that fit the cause, and Copy Details with the system's codes. It stays until it is closed or
answered, and the next Open takes it away. Where the centre has nothing else to show (a file that can't be read again, a first EELS map that was
refused) the same words fill it. An open the person stopped says nothing. Questions that need an answer first (Start Over, closing files with
unsaved marks) stay alerts.

**Why.** The alert held the whole window for a file that did not open, over data that was still good, and OK was its only answer. HIG, Alerts:
"Avoid using an alert merely to provide information."

**What would reverse it.** People missing the panel, or an error after which nothing in the window may be used.

## 2026-12-29 — A map knows how the sample lies on it (#1497)

**What.** Slip traces and the picked point's unit cell are drawn as they lie in the map. Each map says where the sample's X points on its
picture: up for EDAX's `.ang` and HDF5, EMsoft, orix, kikuchipy and our own indexing, left for Oxford, Bruker and NanoMegas ASTAR. Y is a
quarter turn counter-clockwise from X, because Z points at the reader. The Slip section shows it and changes it.

**Why.** Up to 2.6.1 every map was drawn as if X pointed right and Y down, which no maker uses, and it is a mirror image: with Z towards the
reader there is no such frame. DefDAP's numbers were right; its arrows have Y up on the screen and ours had it down. On straight twin
boundaries, which lie along the trace of a plane both grains share, the drawn trace was off by 45° (median) on an Oxford map and 36° on
kikuchipy's nickel scan. It is now 2.3° and 2.2° (`SampleXOnMapTests`). D-SEM-101 took no frame change so as to show one frame throughout; the
frame is now the map's own, stated.

**What stays open.** An `.ang` or `.ctf` does not say where X points, and EDAX exports have four settings. EDAX's HDF5 (`Coordinate System`)
and Oxford's `.h5oina` (`Scanning Rotation Angle`) can say it; the reader does not pass it on yet. The boundaries prove it for cubic metals only.
The app's own `.ctf` holds the Indexing room's angles unchanged, so it opens with X up like the run it came from. A trace looks the same after a half turn, so the
boundaries tell up from left but not up from down: that part follows kikuchipy's reference frames and MTEX's defaults. An Oxford file
with an acquisition surface or a scan rotation other than zero is not corrected.

**What would reverse it.** A map of a known crystal whose drawn cell is a half turn off.

## 2026-12-29 — Atom Columns is a step of the Image room, on Mac and iPad (#1443)

**What.** Between Particles and FFT stands Atom Columns: Find Columns fits every column, and one switch (over the picture on iPad, in the
inspector on the Mac) shows the columns, the distances between their rows, or the strain against a reference. State, calculation, words,
tables and files are one model (`ColumnAnalysis` in `TEMSession`, `TEMCore/Columns`); each app has views of its own. A figure of the image
taken in this step has what the step shows, with its colour key; in every other step it is the image as before. An undo of a column deleted
or added brings its file and the step in front.

On iPad the work on an image is kept in the app from here on, as on the Mac (#1378): the columns, the particles, the box and the spots of
the FFT step, the frame shown and the Databar switch. Closing an image asks when they could not be kept, and Start Over in the step's settings lets the columns go.

The uncertainty shown is how well positions repeat between neighbours, not the error the fit reports.

**Why.** On made-up images with noise blurred over a pixel or two, as most recorded images have it, the fit's own error was 3 to 8 times too
small. A distance shown with it would look surer than it is.

**Limits.** One kind of column is found at a time; a second sublattice, dumbbells and the distortion of the scan are not in it. Pixels have to be
square. Another frame of a stack, or a turn of the Databar switch, is another picture: the columns and the changes made by hand go with the old one,
as the objects of Particles do.

**What would reverse it.** A noise model that makes the fit's error agree with the scatter; then the error of each column can stand beside it.
## 2026-12-29 — Pictures hang from the top of their pane, on a quiet ground (#1397)

**What.** A fitted picture in the Image, FFT, Diffraction, Patterns, Indexing and Maps rooms stands at the top of its pane, in the middle of
its width, with its colour key or its words right under it (`LayoutPolicy.pictureAlignment`). The free space is at the pane's foot, where the
bottom area opens. A zoomed picture keeps its scale while its pane changes size (`zoomKeepsScale`), in Maps also when the Detail changes
its place. The Diffraction pattern's zoom is its own (a half-side about the beam) and still counts from the pane. The ground behind the
pictures is `PictureStage`. For VoiceOver a picture's element is as large as the picture, not as its pane.

**Why.** Centred, a picture moved up by half of what its pane lost each time the bottom area opened, under the pointer of the person
measuring on it. Preview's centred photo has no table that opens beneath it.

**What would reverse it.** People who take the free ground under a wide picture for a fault in a window they never open a table in.

## 2026-12-29 — FFT on iPad is the Mac's transform with a box for a finger (#1509)

**What.** The iPad's Image workspace has the FFT step: the image with its box beside the transform, the spots as a list below. The transform, the
finder, the measured spacing, the refusals, the undo steps and the three exports are the Mac app's (`FFTAnalysis`, `FFTSteps`, `FFTRoomFormat`,
`ExportSnapshot`). New is what turns touches into them: `FFTBoxGesture` makes a drawn, moved or resized box the region that is transformed,
and `FFTSpectrumPicture` makes a touch on the transform a bin. The step opens on the whole image with its strongest spots found, as on the Mac.
A touch within 14 pt of a ring, or of the place across the centre, selects that spot; any other touch measures there. The angle is the Mac's, to the first measured spot, not from the horizontal as in the design's
picture. A scale set by hand measures the spots again on the same bins, on the Mac too: they kept the spacings of the old scale before. So does the undo of one
while the FFT is shown. Find Spots selects no spot: the last it lists is the weakest, and its spacing stood as the answer.

**Why.** The same image and the same box have to give the same spacing on both. `PadFFTTwinTests` checks it from outside, as the Image room's
test does: the Mac app transforms the region an iPad CSV names, finds and measures the same spots and writes the same CSV. Words, bins and
flags are equal; measured numbers agree to 1e-7, the transform comes from the system, which is another build on iPad (seen: spacings
up to 2e-9 apart in a box of 224 px, three other files equal to the last digit). A finger is wider than the distance between a ring and its bin, so a
touch near a ring means the ring.

**Not yet.** The masked inverse, strain, the HRTEM filters, the radial profile's chart (its CSV can be exported) and the comparison with a phase.

**What would reverse it.** People who draw a box first every time. Then the step opens with the centred square.

## 2026-12-29 — A typed comma is a decimal sign (#1308)

**What.** In Set Scale, on Mac and iPad, "1,5" is one and a half in every region; a comma parts thousands only before three digits and where
the decimal sign is the point ("1,500").

**Why.** "1,5" used to be read as 1 where the decimal sign is the point, and the pixel size came out a third too small without a word.

**What would reverse it.** Nothing planned.

## 2026-12-29 — On iPad the room follows the file (#1302)

**What.** The iPad app has one window and no list of rooms. A file opens in the room of its data, found by the Mac app's routing
(`FileRouting`), and that room is on screen until another file opens, or an undo changes a file of another room. A file with several kinds of
data goes to the richest one that has a room on iPad; one without any is refused with a sentence that says the Mac app opens it. A room is a
class that conforms to `PadRoom`, with its screen, its exports and its open files in its own folder, and one line in `PadRooms.all`. The window
(`PadWindow`) has what they share: the library, the undo manager, dropped files and an export on its way to Files.

**Why.** The design has the steps of one kind of data in the top row and no place for eight rooms. The rooms are written side by side, and each
used to need the same three files.

**What would reverse it.** People who open a file in two rooms at once, an image and its spectra. Then the window needs a way to choose between them.

## 2026-12-29 — A diffraction pattern on iPad opens lit, and its ring is dragged by a point (#1308)

**What.** On iPad the file's reciprocal axes, or the switch Diffraction Pattern in Settings, take a picture to the Diffraction room, and a
file with a ring, a spot or a scale kept from there opens in it again. The first step is Calibrate: the beam found, the scale from a standard's
ring, and the spacing of rings and spots; Index and Thickness say that they are not on iPad yet. The ring in hand hangs on the pattern's
centre and one point of the ring, and dragging the centre leaves that point where it is. A measured pattern opens on its 1st to 99th
percentile. Every fit, the table, the CSV and the figure's numbers are the Mac's.

**Why.** A fingertip covers the two circles of an annulus the Mac draws, so one circle is dragged and the fit looks a twelfth of the radius
to each side; Search sets it otherwise. On the Mac's window (0 to 99.8 %) the rings of the public gold pattern `au_xgrating_20cm.tif` are black
beside the beam, and nobody can drag a circle onto a ring they do not see. A pattern is an image to the readers and to the library, so both rooms share the open files
(`PadImages`), and the switch between them needs no second read.

**What would reverse it.** A ring of the shared canvas's own.

## The STEM step on iPad is a room of its own (30 December 2026, #1542)

A simulation is no file yet, so `PadSimulations` keeps its own open items and pages, apart from the images'. Every setting is a step of the
document's own recorders, the Mac's, and every number and picture comes from `STEMDocument`. What iPadOS asks of a long run (no locking, a stop
in the background, memory given back) hangs on the room and not on its view: a run goes on while another room's file is on screen.

## The other four simulation steps on iPad share the STEM step's document (30 December 2026)

Crystal, Diffraction, HRTEM and CBED are steps of the page the STEM step began. What a CBED run is made of, why there is none, and what is
said of an HRTEM or CBED picture moved from the Mac's `AppState` into `CBEDDocument` and `HRTEMDocument`, so both apps ask one source.
A finger cannot hold a tenth of a degree, so a crystal dragged on iPad comes to rest on a zone axis within 3 degrees (`ZoneAxisSettling`); the
Tilt tool on a pattern does not settle, and is the way to a small tilt. A crystal keeps its own vibration amplitudes when another one is chosen, because
an element without an amplitude would stand still unnoticed.

## 2026-12-30 — The EDS room on iPad keeps the Mac's state and has three steps (#1302)

**What.** `PadEDS` owns a Mac `AppState` of which only the EDS room is used, so elements, fit, kept work, SEM additions and exports are the Mac's own
code. The steps are Elements (the spectrum alone), Maps and Composition; the settings show the sections of the step on screen. An opening ends when
the spectra are there, and Auto ID goes on by itself. The room lists every extension the Mac's EDS room reads, Velox `.emd` and HyperSpy `.hspy`
among them; a file goes to its room by its content, so an `.emd` with an image only opens as an image.

**Why.** A second model for iPad would be a second place for the numbers to go wrong. Element maps, periodic table and method do not fit one
narrow panel together.

**What would reverse it.** The state of the other rooms, which comes along unused, costing noticeable memory or launch time on iPad.

## 2026-12-30 — The EELS room on iPad: three steps, and one edge's windows in hand at a time (#1302)

**What.** `PadEELS` owns a Mac `AppState` of which only the EELS room is used, as the EDS room does. The steps are Thickness, Edges and Fit; a
file with a core loss opens at Edges, one without at Thickness. Under Edges the spectrum stands alone and shows the chosen edge large, on a linear
axis. Only that edge's two windows have grips; the edges over the spectrum choose another. The limits are the Mac's
(`EELSEdgeWindows.moved`), and one drag is one step of the undo. A tap on a map adds that pixel's spectra, which the Mac shows with Option held.

**Why.** Windows of neighbouring edges overlap, and on a spectrum of 1500 eV their ends stand closer than a finger is wide.

**What would reverse it.** People who compare the windows of two edges while they move one.

## 2026-12-30 — Particles on iPad is the Mac's pass with a touch for a row (#1525)

**What.** The iPad's Image workspace has the Particles step: the outlines on the picture, the particles as a table below, the Mac's settings.
The threshold, the split, the moments, the undo steps and the CSV are the Mac app's (`ParticleAnalysis`, `ParticleCompute`, `ExportSnapshot`).
The outline, the tint, the table's rows and its words moved to `TEMSession`, and both apps draw from them. New is `ParticlePicture`: a box as
the region, and a touch as a particle, the one whose pixel it is, else the nearest within 14 pt. The particle under the finger is read out
before it lifts. The box on the canvas is one type for this step and FFT (`PadRegionBox`).

**Picked.** The outlines are drawn, not marks of the canvas: an image has thousands, and a mark each would be a handle and a VoiceOver
element each. The table speaks for them. The Region tool is there before the first run, where the design has no tools: labels burnt into a
picture count as particles until a region leaves them out. The region's corners show only with that tool, or they would catch the touches
meant for particles. Lengths are read in nanometres where the file says a small pixel in micrometres; the CSV keeps the file's unit, as on
the Mac.

**Not yet.** Adding a particle by hand, which the design draws: the Mac has none, and what it would do to the count and the CSV is open.

**What would reverse it.** A need to edit single outlines. Then they are marks.
