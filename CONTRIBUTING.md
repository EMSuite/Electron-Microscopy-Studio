# Contributing

Thanks for looking. Electron Microscopy Studio is a measuring instrument as much as an application: a wrong number that looks plausible is
worse than a crash, so the conventions below are mostly about making correctness checkable by someone other than the
author.

## Reporting a problem

Open an issue. A scientific bug report is much more useful with:

- **The file type and its shape**: DM3/DM4, TIFF, MRC, Velox `.emd`, a spectrum image; its size and pixel type.
- **What the app reported**: the calibration it read, the `validation` text of the result, and any refusal it gave.
  These are on screen and in every export for exactly this reason.
- **macOS version and Mac model.** Apple silicon only.
- **What the Python reference produced**, if you have it (ncempy, RosettaSciIO, NumPy, scikit-image, HyperSpy/exSpy).
  A discrepancy with numbers attached is the most useful report this project can receive.

Please do not attach datasets to issues. Describe them, or link to a published one.

## Building and testing

You need Xcode 27 or Xcode 26.6 (the Command Line Tools alone cannot build it) on an Apple silicon Mac with macOS 26 or
later.

```sh
xcodebuild -project EMStudio.xcodeproj -scheme EMStudio -destination 'platform=macOS' build
tools/run-tests.sh unit         # the unit tests, and no compiler warning: run these before you open a pull request
tools/run-tests.sh changed      # only the unit tests your changes need, for in between (tools/lib/tests_for_change.py)
tools/run-tests.sh core         # the package's targets build alone, with no warning (the layering check)
tools/run-tests.sh inventory    # repository checks (notices, large files, harness list, UI identifiers)
```

The unit tests run inside the app, built under an identifier of its own (`MACEM_APP_ID` for Debug in `Config/Version.xcconfig`),
so a run, ⌘U included, leaves the settings, windows and files of the app installed on your Mac alone.

A test that needs neither the app nor its sources also runs in the iPad Simulator: add its file to `TEMPackageTests` in `Package.swift`
(`tools/lib/package_tests.py` fails if one is missing there), and run them all with `tools/lib/ipad-package-tests.sh <work folder>`. The work folder lies
outside the checkout; each run leaves about 90 MB there, and old `run-*` folders can go.

Everything under `tools/` finds its own toolchain through `tools/lib/developer-dir.sh`: an explicit `DEVELOPER_DIR`
wins, then `xcode-select`, then any Xcode in `/Applications`.

## Where code goes

The Xcode project uses synchronized folder groups, so placement is wiring: a file under `EMStudio/` joins the app target.
Views describe the interface only; compute lives in `Sources/TEMCore`, the SEM program's ports in `Sources/TEMSEM`, what both
share in `Sources/TEMBase`, session state in `Sources/TEMSession`, and none imports SwiftUI or anything above it. More in [`docs/architecture.md`](docs/architecture.md).

The numerics are the suite's kits ([FormatoKit](https://github.com/EMSuite/FormatoKit),
[DiffractoKit](https://github.com/EMSuite/DiffractoKit), [ImagoKit](https://github.com/EMSuite/ImagoKit),
[SpectroKit](https://github.com/EMSuite/SpectroKit)). A wrong number in a reader, a fit or a transform is fixed in
the kit's repository and reaches the app when `Package.swift` moves to the kit's new tag.

## The rules that matter

- **Tests move with the code.** A change comes with a test that fails before it and passes after it.
- **Numbers match the Python reference** within the tolerance that package's own tests use for the function, never
  widened to hide a bug. Readers, I/O and metadata are tested exact.
- **One focused change per commit**, with a clear message, and CI green.
- A result not yet compared with a dataset of known truth says `validation: none` until it has been.
- **One owner holds a file's data.** `OpenItems` → `OpenItem` → its session and presentation, and the room sessions,
  hold the pixels, canvases, masks and spectrum cubes. A view, `@State`, closure, `Binding`, preference, focused value
  or environment value holds the owner (or a small value: an index, a size, a version) and reads the pixels through it.
  An array is a value: a closure that SwiftUI keeps after its view is gone keeps every buffer it captured alive.
  `PixelOwnershipTests` fails a view in `EMStudio/UI` that stores one.

## Licence

By contributing you agree that your contribution is licensed under the GNU General Public License v3.0 only (GPL-3.0-only), as the
project is. See `LICENSE` and `NOTICE`.

## Snapshot tests

`EMStudioTests/RoomSnapshotTests` draws each room in light and in dark with EMSuiteUI's `ShellSnapshotTesting` and compares it
with the PNG committed under `EMStudioTests/__Snapshots__/RoomSnapshotTests/<name>.<light|dark>.png`. Pictures differ between
macOS versions and Macs, so the references are the ones CI's unit job draws on the org's Mac runner, where pull requests run
(`SNAPSHOTS=1`); GitHub's macos-26 (main, the nightly, a fork's PR) and a run on another Mac skip them. When that Mac's macOS is
updated, every picture changes once: commit the new set in one `test:` PR. A picture that is new or differs fails the test; CI puts it on the `pr-pictures` branch under
`<PR number>/snapshots/` and shows it in one comment on the pull request, which is the PR's picture. Review it there, then commit
it beside the test (`git fetch origin pr-pictures` and `git checkout FETCH_HEAD -- <PR>/snapshots`, moved into `__Snapshots__/`).
A deliberate change replaces the reference in the same PR.
