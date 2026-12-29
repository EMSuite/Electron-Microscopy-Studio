# Architecture

What the app is made of, how the layers depend on each other, where a new file goes, and how the code shared with
mac4DSTEM is held.

## Layers and the dependency rule

```text
EMStudioPad/ (the iPad app)      SwiftUI views over TEMCore and TEMSession, as the Mac   app target
                                 app's are: the frame and the canvas come from EMSuiteUI
                                 (ShellPad, ShellCanvas); no reader, scale or geometry
                                 of its own
SwiftUI views (EMStudio/UI/)     present state, send user intent                      app target
EMStudio/App/ (AppState, …)      own the window, compose the owners, dispatch           app target
Sources/TEMSession             the owners of session state: the open files, each      package
                               image, its presentation and marks, the sidecar, the
                               read of an image file, the words of a length, undo of
                               marks and scale, the exports of an image, a profile and a
                               transform, lineage and results, the SEM rooms'
                               sessions — no
                               SwiftUI, no AppState
Sources/TEMCore                readers, the rooms' compute over the kits, writers;    package
                               the file routing to the SEM doors — no SwiftUI,
                               no AppState, no Session
Sources/TEMSEM                 the SEM program's own ports and their two Metal        package
                               paths (#849) — kits and TEMBase only, never
                               TEMCore or TEMSession
Sources/TEMImages              the image readers that need no HDF5 (DM, TIFF, MRC, TIA, package
                               pictures) and a SEM image's metadata — kits and
                               TEMBase only (#1302)
Sources/TEMBase                what TEMCore and TEMSEM share: the app name, the       package
                               calibrated image and its stored pixels, unit
                               display, text lines, checked conversions, a scan
                               row's parallel work, error words — kits only
FormatoKit                     the suite's file-format library: the DM3/DM4, Velox    package dependency
                               EMD, MRC and TIFF readers, the HDF5 layer, the
                               libhdf5 it ships
DiffractoKit                   crystallography and diffraction: cells, symmetry,      package dependency
                               CIF import, kinematic lists, ring calibration and
                               fit, indexing
ImagoKit                       image analysis: FFT, spectrum display, profiles,       package dependency
                               filters, objects
SpectroKit                     EDS and EELS: spectrum images, line and edge windows,  package dependency
                               maps, Auto ID, quantification, the EELS pipeline
MacEMUI                        the window shell, controls, the Metal image view and   package dependency
                               the shared EDS room
```

`Package.swift` takes each kit by version range (`from:`), and `Package.resolved` holds the versions built. On the branch `integration`
it takes the kits' own `integration` branches, and `Package.resolved` holds the commits built.

Each layer knows nothing above it, and that is a module boundary: `Package.swift` builds `Sources/TEMBase`, `Sources/TEMImages`,
`Sources/TEMSEM`, `Sources/TEMCore` and `Sources/TEMSession` as SwiftPM targets, the app target links TEMCore and TEMSession as
package products (TEMCore re-exports TEMBase, TEMImages and TEMSEM, `Sources/TEMCore/Exports.swift`, so one `import TEMCore` still reaches
them), and `swift build` (`tools/run-tests.sh core`) fails the moment one reaches upward; `inventory` also fails an import of
TEMCore or TEMSession in TEMSEM or TEMBase, or of TEMSEM in TEMBase. Their sources live outside the app's
synchronized folder, so every file compiles exactly once with no exception list (mac4DSTEM keeps Core/ inside its
app folder and excludes it file by file; that list has drifted). Declarations use `package` access; the app and
test targets set `SWIFT_PACKAGE_NAME` to the package's identity, derived from the checkout folder so a renamed clone
still builds. `inventory` also greps that nothing in `Sources/` imports SwiftUI, AppKit, Cocoa or MetalKit (which
brings AppKit in).

Two app extensions sit beside the app (#903), `QuickLook/Thumbnail` and `QuickLook/Preview`: Quick Look's thumbnail and
data-based preview for the .dm3, .dm4, .mrc, .emd and .ser types the app imports (`UTImportedTypeDeclarations`). Each is one
class over FormatoKit's `Peek` (one decimated frame, the header facts) and EMSuiteUI's `ShellQuickLook` (the pixels, the card
and its scale bar); sandboxed, reading only the file it is handed. They keep Xcode's extension template settings (Swift 5
language mode, MainActor by default), as 4DSTEM Studio's do.

Swift 6 language mode in the app, its tests and its packages. The app and its tests default to MainActor isolation; TEMCore is nonisolated by
default; TEMSession defaults to MainActor because it holds the `@Observable` owners views read. Heavy work runs in
`@concurrent` functions (`AppState.read`, which calls TEMCore's synchronous readers), so the main actor only
publishes results. TEMCore and TEMSession compile at `-O` in Debug too, as mac4DSTEM's do; a versioned kit dependency cannot be given `-O`, so the kits
build `-Onone` in Debug (see "Known limitations").

## Data flow: file → screen

1. **Open.** ⌘O, the sidebar or the welcome door bump `AppState.openImageRequest`; `ContentView` presents the
   open panel; Finder's Open With arrives through `.onOpenURL`. Both reach `AppState.open(urls:)`
   (`App/AppState+Open.swift`).
2. **Read, off the main actor.** `AppState.read` holds the sandbox scope only while the file is read, then calls
   `ImageOpening.openNow` (`TEMCore/Data/ImageOpening.swift`): the reader by extension, then the object rule (the
   first object that is not the thumbnail, has exactly two dimensions larger than one, and whose axes do not carry
   two different units; in a DM file with none, a map computed from EELS spectra, then an image stack's first frame). DM3/DM4, TIFF, BMP, MRC, NumPy `.npy`, TIA `.ser`/`.emi` and Velox `.emd` are all FormatoKit's readings behind TEMCore's thin seams (`TIFFImageReader`, `MRCImageReader`, `NPYImageReader`, `TIAImageReader`,
   `VeloxImageReader` over one frame and one hyperslab, each detector of a file, and each part of a DPC image, an open item of its own (`VeloxImagePart`), `KitImages`); the libhdf5 the `.emd` reader loads is FormatoKit's FormatoLibHDF5 framework in `Contents/Frameworks`; the result is a `CalibratedImage`
   (`TEMBase/CalibratedImage.swift`): Float32 pixels, row-major, and each axis's origin, scale and unit exactly
   as the file states them.
3. **Normalise for display.** `FloatImage.normalized()` maps the finite range to [0, 1] and non-finite pixels to the
   masked sentinel; `MetalImageView.contentVersion` hashes the result; `IntensityHistogram` counts the RAW pixels for
   the Display section. All run in the same off-main read, with `AcquisitionMetadata.read(path:)`.
4. **Publish.** `ImageSession.finishOpen` publishes only the latest open's result (a slower, earlier read is
   dropped, and its failure is not reported over the newer image); `ImagePresentation.show` takes the canvas pixels.
   An open in flight is drawn over the image already shown, which stays if it fails.
5. **Show.** `ImagePane` letterboxes the image at its pixel aspect, draws it through MacEMUI's `MetalImageView` (the one
   SwiftUI↔Metal bridge) inside one `scaleEffect`/`offset` container (`ZoomPan`), and puts the scale bar in a
   `PaneFooter` outside that container, shown while Show Scale Bar is on: on a file's first read it starts on, except on a
   render, whose own bar may be in its pixels (`ImagePresentation.startsWithScaleBar`). The bar measures the screen
   horizontal, so it uses the x axis's sampling (`ImageScaleBar`), and counts pixels when x is not calibrated — a unit and a
   finite, positive scale (`AxisCalibration.isCalibrated`), the one definition the inspector shares. The contrast window
   and gamma reach only the shader (`DisplayWindow`); the marks are drawn in one pane-sized `Canvas` mapped through the shader's own
   transform (`MarkGeometry`), and their numbers come from the file's pixels, never the canvas.

EBSD patterns, orientation maps and SEM-EDS files take their own path into their rooms ("The SEM program", below).

## Project structure and where files go

| Putting in… | goes under… |
|---|---|
| App entry, `AppState` and its orchestration extensions, window-level state, menus | `EMStudio/App/` |
| SwiftUI views, the inspector kit, the canvas, overlays | `EMStudio/UI/` |
| Readers, the image and calibration model, writers | `Sources/TEMCore/Data/` |
| The histogram, the line-profile seam, the signposts (the FFT and its display rules are ImagoKit's) | `Sources/TEMCore/Compute/` |
| The FFT room's preprocessing over ImagoKit | `Sources/TEMCore/FFT/` |
| The particle pass over ImagoKit | `Sources/TEMCore/Particles/` |
| Drift-corrected sums of a series and the basic edits (crop, turns, flips, bin, smooth), over ImagoKit's registration and filters; their models and the image each makes are `Sources/TEMSession/` (`DriftSumModel`, `ImageEditModel`, `MadeImage`) | `Sources/TEMCore/Imaging/` |
| The atom columns over ImagoKit: the pass, its words and tables | `Sources/TEMCore/Columns/` |
| The Diffraction room's pure core (the standards, calling DiffractoKit directly) | `Sources/TEMCore/Diffraction/` |
| Opening an EDS spectrum image (the room itself is MacEMUI's) | `Sources/TEMCore/EDX/` |
| The EELS room's compute: SpectroKit called with the room's choices (stages, windows, fits, regions, exports) | `Sources/TEMCore/EELS/` |
| The seam between the app's `ImagePoint` and ImagoKit's `PixelPoint` | `Sources/TEMCore/Analysis/` |
| The Simulation document's specimen, HRTEM image, optics, frozen phonons and Place Beside, over SimulatoKit | `Sources/TEMCore/Simulation/` |
| The SEM program's ports: the EBSD and TKD doors over FormatoKit's readers, pattern processing, orientations, indexing, maps, grains, texture, Kikuchi simulation, the SEM-EDS door and line table, the session report ("The SEM program") | `Sources/TEMSEM/` and its subfolders |
| What TEMCore and TEMSEM share (`AppName`, `CalibratedImage`, `StoredPixels`, `UnitDisplay`, `CheckedConversion`, `ScanRowWork`, `ErrorDetail`) | `Sources/TEMBase/` |
| The work kept with each file: the store (`WorkStore`, TEMCore), what follows the rooms and writes it (`WorkKeeping`), each room's record (`…SavedWork`, `ImageWork`, `PatternsWork`), wired in `AppState+Work.swift` | `Sources/TEMCore/Data/`, `Sources/TEMSession/`, `EMStudio/App/` |
| Session owners (`@Observable`), no SwiftUI, the SEM rooms' `EBSDSession`, `IndexingSession` and `OrientationMapSession` among them | `Sources/TEMSession/` |
| What the agent door reads of the Atom Columns step and does with it (`AgentDoorColumns.swift`), beside the owner so that both apps' doors say the same | `Sources/TEMSession/` |
| Unit tests; committed fixtures (≤ 1 MiB) in `Fixtures/` | `EMStudioTests/` |
| Reference harnesses, the SEM reference bundles, their fixtures and scripts | `tools/parity/<name>/`, each folder in one array of `tools/run-tests.sh`; the gate and release scripts in `tools/`, their libraries in `tools/lib/` |
| Docs | `docs/` |
| Pinned references, fetched or provisioned | `References/` (gitignored; `tools/lib/python.sh`, `tools/lib/fetch-rsciio.sh`, `tools/lib/fetch-py4dstem-scattering.sh`; the SEM stack `References/sem-venv` from `tools/parity/sem/setup.sh`, its datasets `References/sem-data` from `tools/parity/sem/fetch-data.sh`) |
| Redistributed binaries and their licences | FormatoKit's three frameworks in `Contents/Frameworks` (`FormatoLibHDF5`, `FormatoLibSZ`, `FormatoLibAEC`; none committed here) and `Licenses/`, named and hashed in `NOTICE` |

The app's folder is a synchronized group: placement is wiring. Fixtures land flat in the test bundle's resources, so
two fixtures may not share a name.

## The kits, and what came from mac4DSTEM

**The kits are imported as packages, never copied** (`Package.swift` states the version ranges, `Package.resolved` the versions built; on the
branch `integration` they are the kits' `integration` branches and the commits built):

| Kit | What the app takes |
|---|---|
| FormatoKit | the DM3/DM4, Velox EMD, MRC, TIA and TIFF readings and metadata, the EBSD and SEM-EDS files, the HDF5 layer and libhdf5 as three frameworks in `Contents/Frameworks`, the PNG text chunks, the thumbnail maker; the sidecar's HDF5 root attributes |
| DiffractoKit | cells, symmetry, CIF import, kinematic lists, the reference crystals (`CrystalPresets`), ring calibration and fit, indexing |
| SpectroKit | the EDS and EELS numbers: the spectrum image and its Velox / GMS opening (over FormatoKit), line windows and net-count maps, Auto ID, the pooled Cliff-Lorimer fit with computed k and absorption, the EELS alignment, thickness and edge fits, the results CSV and method JSON; its NIST EPQ tables and the EELS generalised oscillator strengths ride in resource bundles in `Contents/Resources` |
| ImagoKit | the calibrated axis (`AxisCalibration`), the unit and scale-bar numbers, the CSV writers (profile, tidy results, FFT), distance and angle, the display mapping, the 2D FFT, spectrum and radial profile, spot spacing, masked inverse FFT, HRTEM filters, the registration of two images, shifts and turns (`ImagoAlignment`), geometric phase analysis (strain maps), the region / bin / unit / shape rules, the histogram, the line-profile numbers, objects and their moments |
| MacEMUI | the window skeleton, toolbar, sidebar and inspector, the controls, the scale bar and histogram, the Metal image view and engine, and the EDS room (`ShellEDXModel`, `ShellSpectroscopy`) shared with mac4DSTEM |

TEMCore keeps thin seams over the kits: `CalibratedImage+Micrograph` (the kit's `Micrograph`), `KitImages`,
`MRCImageReader`, `TIAImageReader`, `TIFFImageReader`, `VeloxImageReader`, `Compute/LineProfile` (the kit's `LineProfile` with the app's two refusals), `ImagePoint+PixelPoint`, `ProfileCSV`, `ResultsCSV` and `FFTExport` (the app's titles and validation sentences over the kit's CSV writers) and `UnitDisplay` (how a unit and a number are shown). A harness is an executable target in
`Package.swift` over TEMCore, so it links the kits `Package.resolved` pins. No name is shared with a kit: the app's twins are gone
(2026-10-21), the last of them, TEMCore's `DiffractionPattern`, with #580 (a pattern's log display is the canvas's shader transfer).

**What came from mac4DSTEM** is the app entry point, the scripts and the CI workflow, adapted; each says so in its first lines. The shared
window shell, controls, inspector kit and Metal image view are the MacEMUI package, imported, never copied.

## The SEM program

EBSD, TKD, SEM images and SEM-EDS (`docs/sem/north-star.md` names its figures). Its numbers follow the pinned Python SEM stack
(`tools/parity/sem/requirements.lock`), ported here rather than taken from a kit: decision D-SEM-1 (`docs/decisions.md`) keeps the
SEM code in the app package, now its own target `Sources/TEMSEM/` (#849), and the `Sources/TEMSession/` owners, over FormatoKit's
HDF5 layer and ImagoKit's images; the kit move (#848) takes it out of that one target, step by step. Each file names the module it ports in its
first lines; `docs/parity.md` lists every function with its reference, test and tolerance, `docs/sem/catalogue.md` what is
ported from where, and `NOTICE` the licences.

| Under `Sources/TEMSEM/` | holds | `docs/parity.md` section |
|---|---|---|
| its own files | the doors to FormatoKit's EBSD and TKD readers (`EBSDOpening`, `EDAXOpening`, `OxfordOpening`; the readers, `EBSDDataset`, NORDIF and the `.ang` and `.ctf` writers are FormatoKit's `FormatoEBSD` since #852), where the kit's map columns become DiffractoKit's `CrystalMap`, the writers' grid is laid out and the kit's refusals are said in the app's words (`EBSDFileMaps`), `EBSDPatternAccess`, the Patterns room's pure part and its virtual BSE images (`EBSDBrowsing`, `VirtualBSEImaging`), the detector geometry (`EBSDDetectorProjection`, `PCCalibrationMovingScreen`) and the SEM TIFF record (`SEMImageMetadata`) | Readers; Crystal map writers; SEM images (TIFF); Detector geometry; Patterns room |
| `Patterns/` | the pattern processing (`PatternPipeline`, `PatternProcessing`, `PatternWindow`, `NeighbourAveraging`, `NLPAR`) and `PatternQuality`; the FFT filter and CLAHE it calls are ImagoKit's `ImagoFilters` since #855 | Pattern processing; Pattern filters; Pattern quality |
| `CrystalMap/` | the Maps room's side of DiffractoKit's crystal map (#851): the layers, rasters, hover, colour key and unit cell (`OrientationMaps`), the derived layers, outlines, histograms and texture of one phase (`MapAnalysis`, `MapTexture`); the map, its grains, slip and texture numbers are DiffractoKit's `DiffractoOrientation` | Crystal map |
| `Texture/` | the rasters the Texture tab draws of DiffractoKit's pole densities and ODF sections (`TextureRaster`) | Pole figures, inverse pole figures and the ODF |
| `Indexing/` | Hough indexing (PyEBSDIndex), dictionary indexing with its Metal path, refinement (kikuchipy, with SciPy's Nelder-Mead), the orientation similarity map, the merge of dictionary maps, the comparison of two runs, and the Indexing room's plans and results | Hough indexing; Dictionary indexing; Refinement; Crystal map (`IndexingComparison`) |
| `MasterPattern/` | EMsoft's master pattern files (kikuchipy's reader) and their projection onto a detector, with its Metal path | Master patterns and their projection |
| `Simulation/` | kikuchipy's geometrical Kikuchi simulation and kinematical master pattern on diffsims' reflectors: the pattern panes' overlay | Kikuchi simulation |
| `EDS/` | the door (`SEMEDSOpening`) to FormatoKit's Bruker, EDAX and JEOL readers (`FormatoEDS`, #853), whose sparse map is the EDS room's spectrum image (D-SEM-76); the EDS room's table of an SEM spectrum's lines (`SEMEDSLineTable`), on SpectroKit's `EDSWindowPath` (#854) | SEM-EDS map readers; SEM-EDS (exspy's window path) |
| `Report/` | the SEM session's rows (`SEMSessionRow`), the files the rooms wrote, the methods the report cites, and the session report set as Markdown or PDF from numbers the rooms computed | none: no numbers of its own |

**The owners and the rooms.** TEMSession holds one owner per SEM room, the room's only state, which its views read:
`EBSDSession` (with `EBSDSession+Overlay`) is the Patterns room's: the open EBSD or TKD dataset, the picked
position (`pinned`), the pattern on screen, the navigation map, the processing pipeline and the simulation overlay. `IndexingSession`
(with `+Compare`, `+Overlay` and `IndexingRun`) is the Indexing room's, on the Patterns room's dataset: the phases, the method
(Hough or Dictionary) and its settings, the master patterns, the last run of each method, Compare and the overlay.
`OrientationMapSession` is the Maps room's: the map shown (an `.ang`, `.ctf` or map-only `.h5oina` opened on its own, the dataset's crystal map,
or an Indexing run sent by `Open in Maps`, D-SEM-99), its layer, pictures, colour keys and analysis. `AppState` composes them
as `ebsd`, `indexing` and `maps`, each with a view-state type in `EMStudio/App/` (`PatternsRoomState`, `IndexingRoomState`,
`MapsRoomState`) that holds only what the centre and the inspector share, and wires them in `init`: every dataset the
Patterns room binds starts the Indexing room over on it and gives the Maps room its crystal map (`ebsd.onBind`), and closing
it ends the Indexing room's work and drops the dataset's maps from the Maps room (a map opened on its own stays).
`SEMSessionRecord` keeps every file the rooms wrote and every line they logged; `SEMSessionLedger` sets the Results tray's
SEM rows from the rooms and that record, and the session report is set from those rows (D-SEM-103, D-SEM-104). An SEM
image stays in the Image room, which reads the vendor's record (`SEMImageMetadata`) beside FormatoKit's and cuts the
databar off (`ImageDatabar`: the record's rows, or found from the pixels of any image, #1315; `SEMImageSettings` shows it as a
strip when asked, and the Calibration section's switch puts it back into the image); an SEM `.hspy` spectrum gets exspy's rows in the EDS room
from `SEMEDSState`.

**How a file reaches an SEM room.** `FileRouting.inventory(path:)` (`Sources/TEMCore/Data/`) asks the SEM doors before
FormatoKit's sniff decides, since the sniff knows none of these formats (an h5ebsd file it knows only as HDF5):

- SEM-EDS files go by extension (`SEMEDSOpening`): a Bruker `.bcf`, an EDAX `.spd`/`.lsd` or a JEOL `.pts`/`.asw` is an EDS
  spectrum image and a `.spx`/`.spc`/`.eds` one spectrum, both for the EDS room (`EDXOpening.open`); a JEOL `.img`/`.map`
  is an image for the Image room (`ImageOpening`). A HyperSpy file (`.hspy`, HyperSpy's layout as `.h5`/`.hdf5`, or `.zspy`) is read with
  FormatoKit's `HSPYReader` (`HyperSpyOpening`): each experiment goes to its room (an image to the Image room, an EELS signal to
  the EELS room, an EDS spectrum image or a spectrum to the EDS room, `HyperSpySpectrumFile` for the spectrum). A `.zspy` is a Zarr
  store: a folder of small files, or a zip. `FileRouting.isFolderFile` names the folder, which the app takes for one
  file: Info.plist declares it a package (`org.hyperspy.zspy-folder`) beside the zip's type, `UTType.openable` gives File > Open and the
  EELS room's panel both, `LinkedFile` fingerprints it by its files in path order, `AgentFolder` lists it as one entry, and
  `RoomSizeRule` counts what its signals hold unpacked. Two places do not: the EDS room's own Open button (EMSuiteUI's `EDXRoom`) offers
  the zip alone, and an EELS export's methods record names the counts held, not the folder.
- A Ripple `.rpl` goes by its extension too (`RippleOpening`, #1403): a spectrum image for the EDS room, its counts in the `.raw` of its name.
  The energy scale is the header's, else that of the `.msa` of its name, else the person's (`RippleOpening.scaleInUse`). `AppState.open` asks
  about all such files of a batch (`FileInventory.asksForEnergyScale`, `RippleScaleQuestion`) before it gives them to windows, once for those of
  which the same is known; each file's Open
  then takes its answer (`RippleOpening.takeFresh`), as it takes the one the agent door brings as parameters. `LinkedFile` fingerprints header and
  counts together, `WorkKey` adds the scale, so work done on a wrong scale does not come back on the right one, and `RoomSizeRule` counts the `.raw`.
- The vendors' EBSD files (`EBSDOpening.isVendorFile`: EDAX `.up1`/`.up2`/`.ang`, Oxford `.ebsp`/`.ctf`, and a `.dat` with a
  NORDIF `Setting.txt` beside it): a pattern file, or a map with the pattern file of its name beside it, is a pattern
  dataset for the Patterns room; an `.ang` or `.ctf` alone (`EBSDOpening.isLoneMap`) is an orientation map for the Maps room.
- An HDF5 file, or a `.h5oina` or `.h5ebsd` the sniff does not know, that FormatoKit's `EBSDH5Reader.sniff` recognises is an h5ebsd
  pattern dataset (an H5OINA's EDS spectra go to the EDS room beside it, `OxfordEDSOpening`, #521), except an Oxford H5OINA whose scan holds no patterns (AZtec's map export, `EBSDH5Reader.probe`): that is
  an orientation map for the Maps room (`EBSDH5Reader.readOxfordMap`, #513).

`AppState.open(urls:)` then opens the batch's first pattern dataset in `EBSDSession` and its first lone map in
`OrientationMapSession`, and lands in the richest room: Patterns, then Maps, EDS, EELS, Image (`FileInventory.Landing`); an
image that says it is a diffraction pattern lands in Diffraction (`DiffractionPatternFile`: its axis or the microscope's mode, never its pixels). A
dataset's own crystal map reaches the Maps room through the Patterns room, an Indexing run through `Open in Maps`.

**Metal in TEMSEM.** Two numeric ports carry a float32 Metal path beside their float64 CPU reference (D16); they are the
only files in `Sources/` and `EMStudio/` that import Metal (the drawing is MacEMUI's):

- `TEMSEM/Indexing/DictionaryIndexingMetal.swift`: the score matrix of dictionary indexing. Its CPU reference is
  `DictionaryIndexing.matchCPU`; the automatic backend takes the GPU from 10⁹ products (`workThreshold`); it is held to
  the CPU within 1e-5 by `SEMDictionaryIndexingParityTests` (D-SEM-72).
- `TEMSEM/MasterPattern/MasterPatternProjectionMetal.swift`: many patterns projected from one master pattern (a dictionary).
  Its CPU reference is `MasterPatternProjection.project`; `patternsFloat32` takes the GPU from 10⁶ pattern pixels
  (`metalWorkThreshold`); it is held to the CPU within 1e-3 on the -1 to 1 scale by `MasterPatternParityTests` (D-SEM-34).

Both compile their kernel from source at first use with safe (not fast) math, and ship no `.metal` file, so the app's
shader library stays the shell's; they are the two rows of `tools/kit-boundary.allow` that let TEMSEM import Metal.

**Reference bundles and their CI.** `tools/parity/sem` (the `references` array of `tools/run-tests.sh`) holds the pinned
stack (`requirements.lock`, built into `References/sem-venv` by `setup.sh`), the downloaded datasets (`data-manifest.txt`,
fetched into `References/sem-data` by `fetch-data.sh`), small committed fixtures, and `emit.py`, which writes one bundle
per ported function into `references/<milestone>/<case>/` (`manifest.json` with the tolerances, and raw arrays). The unit
job of `ci.yml` holds each port to its bundle on every PR (`EMStudioTests/SEMParityReference.swift` loads one, the parity
tests compare), and `SEMParityHarnessTests` checks that every bundle loads intact, its fixtures match `SHA256SUMS` and its
case is named in `docs/sem/north-star.md`. `.github/workflows/sem-parity.yml` holds the bundles to the stack: on a Linux
runner, on a change under `tools/parity/sem`, it rebuilds the stack, fetches the data, regenerates the planted fixtures
(the tree must not change) and runs `check.py --require-data`. `tools/parity/sem-readers` (the `support` array) writes
the reader fixtures and their truth with the references' own readers. The harness's rules are in
`tools/parity/sem/README.md`.

## One folder, two apps

`EMStudio/` is compiled by the Mac app and by the iPad app (target `EMStudioPad`, whose own files are in `EMStudioPad/`), both as the
module `EMStudio`. Where the systems differ, the difference is in a door under `EMStudio/App/Doors/` and not in the room that
needs it: save and open panels (`PanelDoor`), questions (`QuestionDoor`), the pasteboard, text drawn into a bitmap, Show in Finder,
and the SwiftUI calls iPadOS lacks, under their own names (`MacCommandsOnPad`), so a room's file reads the same for both. A door may
have a stand-in on iPad that does nothing yet. `docs/ipad-doors.tsv` lists every such place with its reason and, for a stand-in, the
work that replaces it; `tools/lib/ipad_doors.py` fails the lint job when a place is missing from the list or the list names one that is gone. It also fails
for an `import AppKit` or a type of AppKit's outside `#if os(macOS)`.

## The UI contract

mac4DSTEM's, unchanged (its `docs/architecture.md`, "The UI contract"):

1. **SwiftUI only.** `MetalImageView` is the one platform bridge; no `import AppKit` in `UI/` (gated).
2. **No AppKit shell.** `HSplitView`, `VSplitView`, `NSSplitView`, `NSSplitViewController` are banned (gated).
3. **No bar or wash in the chrome**; the science panes are exempt, and a line marked `// science` (a label plate drawn on
   the data) (gated).
4. **`LayoutPolicy` is the whole number budget**: a numeric `.frame` outside it is science drawing geometry only —
   the panes and overlays (gated).
5. **No pane focus model; no UI selection stored beside the navigation seam** — the sidebar's selection is a binding
   onto `WorkspaceNavigation`.
6. **Three full-height columns, one job each**: the sidebar (navigation), the centre (the science, the 34-pt infobar
   that is the column's divider, the process area), the inspector (Settings · Info). The file, the room and the room's
   verb live in the toolbar. Below the 915-pt floor a panel closes before a science pane shrinks past its minimum.

## Numbers and dates: the screen and the files

The interface is English and is not translated (the project's only language is `en`). What follows the reader's Mac is
how a number and a time are written, and that depends on where they go (#302).

- **On screen: the reader's locale.** A number a person reads goes through `Num` (`EMStudio/UI/NumberFormat.swift`),
  which writes through `UnitDisplay` (`Sources/TEMBase/UnitDisplay.swift`): printf's digits, so the screen shows
  the last digit the CSV writes, with the locale's decimal mark, no grouping separator and no exponent. The EELS room's
  `EELSRoomFormat` (`Sources/TEMCore/EELS/EELSRoomChassis.swift`) writes the reader's mark without grouping as well.
  These helpers take a `locale` that defaults to `UnitDisplay.reader`, the Mac's region: right for a view, wrong for a file.
  A count in a sentence ("4,125 of 4,125 indexed") and a clock time are the reader's too.
- **To an agent: a decimal point.** A tool of the agent door runs inside `MacTEMAgentDoor.answering`, which sets
  `UnitDisplay.asked` to `en_US_POSIX`, so `reader` is that for every text the tool calls, and the Mac's region again when it
  has answered. A text the window stores and the door only hands on (Output, a notice, a run's refusal) keeps the mark it was
  written with. A new `locale` parameter therefore defaults to `UnitDisplay.reader`, never to `.autoupdatingCurrent`.
- **In every file the app writes: `en_US_POSIX`.** A decimal point, no grouping, and dates that do not depend on the
  Mac's region, so a figure, a table and a report made on a German Mac read as those made on an American one, and a
  script reads either. A writer never calls a display helper at its default. It passes `ExportSnapshot.labelLocale`
  (`EMStudio/App/ExportSnapshot.swift`, the app's constant for `en_US_POSIX`; TEMCore and TEMSession cannot see it and
  name the locale themselves) to a helper that takes a `locale`, or it uses a format that has none: `String(format:)`
  without a locale argument writes a point whatever the process locale is, and so do `JSONEncoder`,
  `JSONSerialization` and a Swift number's `description`. A helper made only for a file never defaults to the reader's
  locale: `EELSRoomFormat.fitQuality` takes a `locale` with no default, and the Maps figure labels default to
  `labelLocale`. A room's words that a file quotes have a `locale` form beside the reader's one:
  `IndexingRefineSettings.words(locale:)`, `IndexingMasterPattern.summary(locale:)` (over its `energyWords(locale:)`)
  and `DictionaryIndexingPlan.energyWords(locale:)`.

An image's notes are such a record: the files quote them, so a simulated image's method line has a point there, and where the Image room
shows the notes as they are.

`tools/lib/check_exports.py` reads exported files, from the Mac app or the iPad app, as a script would (CSV, `.xy`, the PNGs' text
chunks, the methods record) and names what it could not use; `--absent` looks for a name that "Leave out file names" should have left out, and
`--shown` for the texts the screen showed. `ExportedTablesTests` writes such a folder.

In the Results tray a quantity has the digits its uncertainty supports: with a 1σ beside it, σ to two significant digits and the value to the same
place, else as many as its room shows (`ResultsFormat.digits`). A file keeps every digit.

Which of the two each writer uses:

| File | Written by | Its numbers and dates |
|---|---|---|
| Image PNG | `ImageExport` (`Sources/TEMCore/Data/ImageExport.swift`), from `ExportSnapshot` | Mark labels: `MarkFormat.value(…, locale: labelLocale)`. Scale bar: ImagoKit's `ScaleBarMath` writes the number, `UnitDisplay.label` the unit. Description chunk: JSON built by hand, numbers by `description`. |
| Image and series TIFF | `ImageTIFF` (`Sources/TEMCore/Data/ImageTIFF.swift`) | Binary values at the bit depth held; the ImageJ description's numbers by `description`. |
| Drift CSV | `DriftSum.csv` (`Sources/TEMCore/Data/DriftExport.swift`) | `%.17g` (`CSVText.number`). |
| Line profile, results, radial profile and spots CSV | `Sources/TEMCore/Data/ProfileCSV.swift`, `ResultsCSV.swift` and `FFTExport.swift`, over ImagoKit's CSV writers | `%.17g` (`CSVText.number`). The results CSV's `session:` line: `ExportSnapshot.sessionHeader` (`EMStudio/App/ResultsExportSnapshot.swift`), ISO 8601 with the zone's offset. The spots CSV's note: `FFTRoomFormat.accuracyNote(…, locale: labelLocale)` (`Sources/TEMSession/FFTExportSnapshot.swift`). |
| Maps and Texture PNG | `MapsFigure` (`EMStudio/App/MapsRoomState.swift`) | `scaleBarLabel`, `rangeLabel` and `mrdLabel`, whose `locale` defaults to `labelLocale`. |
| EELS maps PNG | `EMStudio/UI/EELSRoom.swift` | Each tile's `EELSMapTile.detailText(locale: labelLocale)`. |
| Grains and histogram CSV | `MapsRoomFormat.grainsCSV` and `histogramCSV` (`EMStudio/App/MapsRoomState.swift`) | `String(format:)`, `%.6g`. |
| Indexing results CSV, `.ang`, `.ctf` | `IndexingResult.csv` (`Sources/TEMSEM/Indexing/IndexingResult.swift`), FormatoKit's `ANGWriter` and `CTFWriter` over `EBSDMapGrid` (`Sources/TEMSEM/EBSDFileMaps.swift`) | `String(format:)`. |
| Kikuchi overlay CSV | `KikuchiOverlay.csv` (`Sources/TEMSEM/Simulation/KikuchiOverlay.swift`) | A number's `description`. |
| Method and metadata JSON | `methodJSON` of `IndexingPlan`, `DictionaryIndexingPlan`, `PatternPipeline` and `EELSCompute`; `EBSDBrowsing.metadataJSON` | `JSONEncoder` or `JSONSerialization`. The dictionary record's `energy` words: `DictionaryIndexingPlan.energyWords(locale:)` in `en_US_POSIX`; `energyKeV` beside them is the number. |
| EELS CSV and MSA | `EELSExports` (`Sources/TEMCore/EELS/EELSExports.swift`) | `%.9g`; the `.msa` is FormatoKit's `MSAWriter`. The results CSV's thickness, fit quality and deconvolution lines are made in `en_US_POSIX` (`EELSSession.resultsCSV`, `EELSDeconvolveCompute.recordLine`). |
| Diffraction CSV | `DiffractionExport` (`Sources/TEMCore/Diffraction/DiffractionExport.swift`) | `%.9g`. |
| Particles CSV | `ParticleFormat.csv` (`Sources/TEMCore/Particles/ParticleCompute.swift`) | `String(format:)`. |
| Drift CSV, image TIFF | `DriftSum.csv` and `ImageTIFF` (`Sources/TEMCore/`), from `ExportSnapshot.driftCSV` and `ImageTIFFExport` | `CSVText.number`; a TIFF's texts are written without a locale. |
| Atom columns, distances and strain CSV | `ColumnFormat.csv` (`Sources/TEMCore/Columns/ColumnFormat.swift`) | ImagoKit's `CSVText.number`, every digit. |
| EDX CSV and MSA | MacEMUI's `ShellEDXModel` | `String(format:)` in the CSVs; the `.msa` is FormatoKit's `MSAWriter` (`EDXExports.msa`). |
| Session report, Markdown and PDF | `SEMSessionReport` (`Sources/TEMSEM/Report/SEMSessionReport.swift`), from `ExportPanels.exportSessionReport` | Rows: `SEMSessionLedger.rows(of:locale:)` with `labelLocale`, which reaches the Refine words and the dictionary's master and energy words (`SEMSessionLedger.refineField` and `dictionaryFields`). Dates: `SEMSessionReport.Clock`, a `DateFormatter` in `en_US_POSIX` on the Gregorian calendar ("2026-11-07 16:42"). |
| Session sidecar | `SessionSidecarFile` and `SessionLineage` (`Sources/TEMCore/Data/`) | `JSONEncoder`: integers, times as milliseconds. |

A test holds each writer that passes a locale: the file's string is the `en_US_POSIX` one, and the same value in `de_DE`
reads differently, so the literal separates the two on any Mac (`ExportSnapshotTests`, `MapsFigureLabelTests`,
`SEMSessionLedgerTests`, `EELSFitTextTests`, `ResultsWiringTests`, `IndexingFileWordsTests`; `FFTExportSnapshotTests`
with `NumberFormatTests` for the spots CSV's note). `ProfileCSVTests` holds `String(format:)` under a German C locale. A
new writer comes with its own.

The session report quotes two things as the room wrote them at the time, in the reader's locale: the Output lines, and
the settings a room recorded with an exported file. A line an agent's call wrote, or a `Task` it started, has a point
instead.

## Requirements, build, test

- macOS 26 or later on Apple silicon (`MACOSX_DEPLOYMENT_TARGET = 26.0`, `.macOS(.v26)`, lowered from 27 on 2026-10-28);
  Xcode 27 (Swift 6.4) on the dev Mac, Xcode 26.6 (Swift 6.3) on CI. An API newer than macOS 26.0 sits behind `if #available`.
  `ARCHS = arm64`.
- Build: open `EMStudio.xcodeproj`, scheme `EMStudio`, ⌘R; or `xcodebuild -project EMStudio.xcodeproj -scheme EMStudio -destination 'platform=macOS' build`.
- Gates: `tools/run-tests.sh unit | core | scientific | inventory`; the `scientific` array in that script is the
  harness roster. A harness is an executable target in `Package.swift` (`parityHarness`, TEMCore's own Swift
  settings, held equal by `inventory`), built by `tools/lib/harness.sh`, and compares against a reference
  pinned in `tools/lib/references-lock.txt` (Python, provisioned into `References/python-venv`) or fetched at a
  commit (`tools/lib/fetch-rsciio.sh`). Every folder under `tools/parity/` sits in one array of that script; the
  `references` array holds `sem`, whose pinned Python stack emits the committed SEM bundles the unit lane's parity tests
  compare against, and `.github/workflows/sem-parity.yml` checks on Linux that the stack still emits them ("The SEM
  program").
- Signing: local builds are signed ad hoc with no team; Hardened Runtime is off in Debug and on in Release, as in
  mac4DSTEM. The sandbox grants only user-selected files.

## Known limitations

- Reads 2D images and image stacks from DM3/DM4 and TIFF (with the Thermo/FEI, Zeiss and Tescan SEM records, and ImageJ's units), BMP (the scale from a Hitachi or JEOL SEM's
  `.txt` beside it, which a TIFF without a scale takes too), one-image MRC, NumPy `.npy` (an image or a series of them; the file states no scale), TIA `.ser`/`.emi` (images and patterns; the first frame of a series; an `.emi` opens each of its series), Velox `.emd` and
  JEOL `.img`/`.map`; a stack opens at "frame 1 of N" and steps through its frames with ← and → (on iPad with a slider). Reads spectrum images and
  single spectra from Velox `.emd`, GMS `.dm4` (EELS from `.dm3` too, and EELS line scans), `.msa`, HyperSpy `.hspy` and `.zspy`, TIA `.ser` (EDS or EELS by its `.emi`, asked once without one), Bruker `.bcf`/`.spx`, EDAX `.spd`/`.lsd`/`.spc`
  JEOL `.pts`/`.eds`/`.asw`, Oxford `.h5oina` and Ripple `.rpl` with its `.raw` (EDS counts only; on the Mac); EBSD and TKD patterns from h5ebsd (kikuchipy, Bruker, EDAX, Oxford H5OINA), EDAX
  `.up1`/`.up2`, Oxford `.ebsp` and NORDIF `Pattern.dat`; orientation maps from `.ang`, `.ctf` and map-only `.h5oina`. A hexagonal EBSD grid is
  refused (D-SEM-9).
- The kits compile at `-Onone` in a Debug build (a versioned dependency carries no `-O`): one DiffractoKit ring fit takes 2.0 s there and 0.04 s at `-O`, so the
  fit tests are the slow part of a unit run, and a room that runs the fit from a Debug build waits seconds.
- A 2D object larger than 1 GiB is refused, not streamed. Pixel types decoded: int8/16/32, uint8/16/32, float32/64; complex, packed-complex FFT, RGB and bool
  are refused by name. Pixels become Float32 (integers above 2^24 and float64 values round). Only little-endian DM files are read.
- The image is drawn at its pixel aspect; when the axes differ the Info tab says so and the horizontal scale bar uses x.
- No non-Metal fallback: MacEMUI's `MetalEngine` stops the app without a Metal device or when its shaders cannot be built.
  TEMCore's two SEM Metal paths are compute, each beside its float64 CPU reference ("The SEM program").
