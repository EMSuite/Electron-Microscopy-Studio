//
//  FileRoutingTests.swift
//  Open by content (`FileRouting`, TEMCore; `AppState.open(urls:)`): FormatoKit's sniff decides where a file goes, a single spectrum (an
//  `.msa`, a Velox file of spectra) opens in the EDX room as a one-pixel spectrum image, a 4D dataset or an unknown file is refused in
//  words, and a file of images keeps the Image room. The kit's fixtures are planted and committed; the owner's and RosettaSciIO's example
//  files are read from `References/` when they are there (and the test says it skipped when not): nothing of them is copied.
//

import FormatoCore
import FormatoHDF5
import XCTest
import SpectroCore
import TEMCore
import TEMSession
@testable import EMStudio
import ShellEDXModel

nonisolated final class FileRoutingTests: XCTestCase {

    static func fixture(_ name: String) -> String {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/\(name)").path
    }

    static func temp(_ name: String, _ data: Data) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("route-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    /// The suite's `References/…` file, or a skip: the owner's data and the parity examples are not committed anywhere.
    static func reference(_ relative: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        // The org folder's References (this repo's own `References/` when it has one).
        let candidates = [root.appendingPathComponent("References/\(relative)").path,
                          root.deletingLastPathComponent().appendingPathComponent("References/\(relative)").path]
        guard let path = candidates.first(where: { FileManager.default.fileExists(atPath: $0) }) else {
            throw XCTSkip("\(relative) is not in the data folder ($MACEM_DATA)")
        }
        return path
    }

    // MARK: Routes

    /// Images are images, a Velox file of spectra only is one spectrum, 4D datasets and unknown files are refused with the sentence that
    /// says what they are. Red under: the extension deciding; a Velox spectrum opened as an image.
    func testFilesAreInventoriedByContent() throws {
        XCTAssertEqual(FileRouting.inventory(path: Self.fixture("planted-2d.dm4")), FileInventory(image: true))
        XCTAssertEqual(FileRouting.inventory(path: Self.fixture("velox-aniso.emd")), FileInventory(image: true))
        XCTAssertEqual(FileRouting.inventory(path: Self.fixture("velox-single-spectrum.emd")), FileInventory(singleSpectrum: true))
        let mib = try Self.temp("scan.mib", Data("x".utf8))
        guard let fourD = FileRouting.inventory(path: mib.path).refusal else { return XCTFail("a MIB file is a 4D dataset") }
        XCTAssertTrue(fourD.contains("scan.mib") && fourD.contains("4D dataset") && fourD.contains("4DSTEM Studio"), fourD)
        // A NanoMEGAS blockfile, the first part of a TVIPS recording and a NumPy array are named by their first bytes, and nobody is sent to an app that
        // does not open them yet. The same name over other bytes says nothing of a scan.
        for (file, head, says) in [("scan.blo", Array("IMGBLO".utf8) + [2, 1], "scan.blo is a 4D-STEM scan"),
                                   ("scan_000.tvips", [0, 1, 0, 0, 2, 0, 0, 0], "scan_000.tvips is a TVIPS camera recording"),
                                   ("scan.npy", [0x93] + Array("NUMPY".utf8) + [1, 0], "scan.npy is a NumPy array")] {
            let url = try Self.temp(file, Data(head))
            defer { try? FileManager.default.removeItem(at: url) }
            XCTAssertEqual(FileRouting.inventory(path: url.path).refusal, "\(says): Electron Microscopy Studio opens images, spectra and EBSD patterns.")
        }
        // A .zspy is HyperSpy's too, in a form no room reads; "open it once more" would never help.
        let zarr = try Self.temp("map.zspy", Data("PK".utf8) + Data([3, 4]))
        XCTAssertEqual(FileRouting.inventory(path: zarr.path).refusal, "map.zspy is a HyperSpy file in the .zspy form: Electron Microscopy Studio opens the .hspy form. "
                       + "Save it as .hspy in HyperSpy.")
        let other = try Self.temp("other.blo", Data("hello".utf8))
        XCTAssertEqual(FileRouting.inventory(path: other.path).refusal,
                       "other.blo is not a format Electron Microscopy Studio opens (or its extension and its first bytes disagree).")
        let unknown = try Self.temp("notes.xyz", Data("hello".utf8))
        XCTAssertEqual(FileRouting.inventory(path: unknown.path).refusal,
                       "notes.xyz is not a format Electron Microscopy Studio opens (or its extension and its first bytes disagree).")
        let liar = try Self.temp("fake.dm4", Data("this is not a DM file".utf8))
        XCTAssertNotNil(FileRouting.inventory(path: liar.path).refusal, "bytes that disagree with the extension are refused")
    }

    /// A plain stack of images in HDF5 is refused for what is known of it, and 4DSTEM Studio is named only for a file with 4D-STEM data (#1386).
    /// Red before: "a 4D dataset or an HDF5 file that is neither … open it in 4DSTEM Studio", which does not open it either.
    func testAPlainHDF5StackIsNotCalled4DSTEMData() throws {
        let url = try Self.temp("placeholder.txt", Data()).deletingLastPathComponent().appendingPathComponent("frames.h5")
        try HDF5NewFile.write(to: url) {
            try $0.writeDataset("frames", FormatoArray(dataType: .uint16, shape: [3, 8, 8], bytes: Data(count: 3 * 8 * 8 * 2)))
        }
        let why = try XCTUnwrap(FileRouting.inventory(path: url.path).refusal)
        XCTAssertTrue(why.hasPrefix("frames.h5 is an HDF5 file with a layout Electron Microscopy Studio does not know."), why)
        XCTAssertFalse(why.contains("4D dataset"), why)
        XCTAssertTrue(why.hasSuffix("If this one holds 4D-STEM data, open it in 4DSTEM Studio."), why)
    }

    /// An HDF5 file cut off by a copy or an acquisition that stopped is called damaged, whichever program wrote it, and one another program holds
    /// is called busy. Red before: "an HDF5 file with a layout … does not know. … open it in 4DSTEM Studio" for a cut-off Velox file.
    func testACutOffHDF5FileIsCalledDamaged() throws {
        let folder = try Self.temp("placeholder.txt", Data()).deletingLastPathComponent()
        let whole = folder.appendingPathComponent("whole.h5")
        try HDF5NewFile.write(to: whole) {
            try $0.writeDataset("frames", FormatoArray(dataType: .uint16, shape: [3, 64, 64], bytes: Data(count: 3 * 64 * 64 * 2)))
        }
        XCTAssertNil(FileRouting.damagedHDF5Refusal(path: whole.path), "a whole file opens")
        let bytes = try Data(contentsOf: whole)
        for (name, length) in [("scan.emd", bytes.count / 2), ("cube.hspy", bytes.count - 1), ("map.h5oina", 600), ("patterns.h5", 40)] {
            let cut = folder.appendingPathComponent(name)
            try bytes.prefix(length).write(to: cut)
            let why = try XCTUnwrap(FileRouting.inventory(path: cut.path).refusal, name)
            XCTAssertTrue(why.hasPrefix("\(name) is damaged or not complete"), why)
            XCTAssertFalse(why.contains("4DSTEM"), why)
        }
        XCTAssertNil(FileRouting.damagedHDF5Refusal(path: try Self.temp("notes.txt", Data("text".utf8)).path), "no HDF5 file")

        let writer = open(whole.path, O_RDWR)
        defer { close(writer) }
        XCTAssertEqual(flock(writer, LOCK_EX | LOCK_NB), 0)
        XCTAssertEqual(FileRouting.inventory(path: whole.path).refusal,
                       "whole.h5 is still being written by another program. Open it once that has closed it.")
    }

    /// HDF5's other answers for a file that is whole but not free (its own words, from HDF5 2.0 and a writer that was killed): neither is damage.
    func testAnHDF5FileThatIsNotFreeIsNotCalledDamaged() {
        let marked = FileRouting.damagedHDF5Words(name: "a.h5", detail: "file is already open for write (may use <h5clear file> to clear file consistency flags)")
        XCTAssertTrue(marked.hasPrefix("a.h5 is still being written, or the program that wrote it stopped before closing it."), marked)
        let volume = FileRouting.damagedHDF5Words(name: "a.h5", detail: "unable to lock file, errno = 45, error message = 'Operation not supported'")
        XCTAssertEqual(volume, "a.h5 cannot be locked where it lies, and HDF5 opens no file it cannot lock. Copy it to this Mac and open the copy.")
    }

    /// The master file of a DECTRIS ARINA scan is an HDF5 file the kit knows by its detector group: named as a scan, not as an unknown layout.
    func testAnARINAScanIsNamed() throws {
        let url = try Self.temp("placeholder.txt", Data()).deletingLastPathComponent().appendingPathComponent("scan_master.h5")
        try HDF5NewFile.write(to: url) {
            try $0.writeDataset("entry/instrument/detector/detectorSpecific/ntrigger", FormatoArray(dataType: .uint32, shape: [1], bytes: Data([4, 0, 0, 0])))
            try $0.writeDataset("entry/data/data_000001", FormatoArray(dataType: .uint16, shape: [4, 8, 8], bytes: Data(count: 4 * 8 * 8 * 2)))
        }
        XCTAssertEqual(FileRouting.inventory(path: url.path).refusal,
                       "scan_master.h5 is a 4D-STEM scan: Electron Microscopy Studio opens images, spectra and EBSD patterns.")
    }

    /// A file that cannot be read at all is refused for what happened, never for its format: one gone from where it was, and one macTEM
    /// may not read (the sandbox closes a path that came neither from the Open panel, a drop, the Finder nor a bookmark; here the
    /// file's own permissions close it the same way). Red before: both "is not a format macEM opens", the format blamed for bytes
    /// that were never read (driven 2026-11-11: a Ceta TIFF and a Velox EMD given by path at launch).
    func testAFileThatCannotBeReadIsRefusedForThatNotForItsFormat() throws {
        let tiff = try Self.temp("ceta.tif", Data("II*\0 not read".utf8))
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: tiff.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tiff.path) }
        XCTAssertEqual(FileRouting.inventory(path: tiff.path).refusal,
                       "Electron Microscopy Studio was not given access to ceta.tif: open it with File > Open…, drop it on the window or open it from the Finder.")
        let gone = tiff.deletingLastPathComponent().appendingPathComponent("moved.emd")
        XCTAssertEqual(FileRouting.inventory(path: gone.path).refusal, "moved.emd is no longer where it was (moved, renamed or deleted).")
        XCTAssertNil(FileRouting.accessRefusal(path: Self.fixture("planted-2d.dm4")), "a file that reads is judged by its format")
    }

    /// The landing room is the richest dataset: a spectrum cube before an image, EELS between.
    func testTheLandingRoomIsTheRichestDataset() {
        XCTAssertEqual(FileInventory(image: true).landing, .image)
        XCTAssertEqual(FileInventory(image: true, edsSpectrumImage: true).landing, .eds)
        XCTAssertEqual(FileInventory(image: true, eelsSpectrumImage: true).landing, .eels)
        XCTAssertEqual(FileInventory(image: true, edsSpectrumImage: true, eelsSpectrumImage: true).landing, .eds)
        XCTAssertEqual(FileInventory(singleSpectrum: true).landing, .eds)
        XCTAssertNil(FileInventory(refusal: "no").landing)
        XCTAssertGreaterThan(FileInventory.Landing.eds.richness, FileInventory.Landing.eels.richness)
        XCTAssertGreaterThan(FileInventory.Landing.eels.richness, FileInventory.Landing.image.richness)
    }

    // MARK: Single spectra

    /// An `.msa` written by the room's own export reads back as a one-pixel spectrum image with the same counts, axis and beam energy; it
    /// routes to the EDX room. Red under: counts rounded wrongly; the axis read in eV as keV; the beam energy dropped.
    func testAnMSAFileIsAOnePixelSpectrumImage() throws {
        let counts: [UInt64] = (0..<256).map { UInt64($0 % 17) * 3 + 1 }
        let axis = EnergyAxis(offset: -0.1, scale: 0.01, size: counts.count)
        let url = try Self.temp("planted.msa", try EDXExports.msa(counts: counts, axis: axis, title: "planted", beamEnergyKeV: 200, host: .macTEM))
        XCTAssertEqual(FileRouting.inventory(path: url.path), FileInventory(singleSpectrum: true))
        XCTAssertTrue(FileRouting.isSingleSpectrum(path: url.path))
        let loaded = try FileRouting.spectrumFile(path: url.path)
        XCTAssertEqual(loaded.metadata.scanWidth, 1); XCTAssertEqual(loaded.metadata.scanHeight, 1)
        XCTAssertEqual(loaded.metadata.channelCount, 256)
        XCTAssertEqual(loaded.metadata.beamEnergyKeV, 200)
        XCTAssertEqual(loaded.energyAxis.offset, -0.1, accuracy: 1e-9); XCTAssertEqual(loaded.energyAxis.scale, 0.01, accuracy: 1e-9)
        XCTAssertEqual(loaded.metadata.energyDispersionEV, 10, accuracy: 1e-6)
        XCTAssertEqual(loaded.image.sum(mask: nil), counts, "the counts, exactly")
        let negative = try Self.temp("neg.msa", try EDXExports.msa(counts: [1, 2, 3], axis: axis, title: "x", beamEnergyKeV: nil, host: .macTEM).replacingBytes("1.000000", with: "-1.000000"))
        XCTAssertThrowsError(try FileRouting.spectrumFile(path: negative.path)) {
            XCTAssertEqual(($0 as? LocalizedError)?.errorDescription, "The spectrum holds negative or non-finite values: it is not a count spectrum.")
        }
        // A fractional value is refused, never rounded (#1213). Red before: 0.3 opened as 0 and the total changed without a word.
        let fractional = try Self.temp("frac.msa", try EDXExports.msa(counts: [1, 2, 3], axis: axis, title: "x", beamEnergyKeV: nil, host: .macTEM).replacingBytes("1.000000", with: "0.300000"))
        XCTAssertThrowsError(try FileRouting.spectrumFile(path: fractional.path)) {
            XCTAssertEqual(($0 as? LocalizedError)?.errorDescription, "The spectrum " + FileRouting.fractionalValues)
        }
        XCTAssertEqual(FileRouting.wholeCounts([0, 2.0000001, 3e9]), [0, 2, 3_000_000_000])
        XCTAssertNil(FileRouting.wholeCounts([1, 0.5]))
    }

    /// FormatoKit's planted Velox single spectrum (12 channels of 5 eV from -480 eV, 200 kV): it opens as a one-pixel spectrum image.
    func testAVeloxSingleSpectrumOpens() throws {
        let path = Self.fixture("velox-single-spectrum.emd")
        XCTAssertTrue(EDXOpening.isSpectrumImage(at: URL(fileURLWithPath: path)))
        let loaded = try FileRouting.spectrumFile(path: path)
        XCTAssertEqual(loaded.metadata.channelCount, 12)
        XCTAssertEqual(loaded.energyAxis.offset, -0.48, accuracy: 1e-9); XCTAssertEqual(loaded.energyAxis.scale, 0.005, accuracy: 1e-9)
        XCTAssertEqual(loaded.metadata.beamEnergyKeV, 200)
        XCTAssertEqual(loaded.image.sum(mask: nil).count, 12)
    }

    // MARK: Through the app's Open

    /// The app's Open sends an `.msa` to the EDX room (the room is selected, the spectrum bound as one pixel) and an image to the Image room
    /// (no room change); a refused file raises the alert with its sentence. Red under: everything opened as an image.
    @MainActor func testTheAppsOpenRoutesASpectrumToTheEDXRoomAndAnImageToTheImageRoom() async throws {
        let counts: [UInt64] = (0..<512).map { UInt64($0 % 23) * 2 + 1 }
        let msa = try Self.temp("spectrum.msa", try EDXExports.msa(counts: counts, axis: EnergyAxis(offset: 0, scale: 0.01, size: counts.count), title: "t", beamEnergyKeV: 200, host: .macTEM))
        let state = AppState(launch: LaunchOptions(arguments: []))
        XCTAssertEqual(state.navigation.workspaceArea, .image)
        await state.open(urls: [msa])?.value
        XCTAssertEqual(state.navigation.workspaceArea, .edx)
        try await waitUntil("the spectrum to land in the EDS room", seconds: 10) { state.edx.hasImage }
        XCTAssertEqual(state.edx.fileName, "spectrum.msa")
        await state.edx.settled()
        XCTAssertEqual(state.edx.regionPixels, 1)
        XCTAssertEqual(state.edx.totalCounts, counts.reduce(0, +))
        XCTAssertTrue(state.openItems.items.isEmpty, "a spectrum is not an open image")

        let dm = try Self.temp("planted.dm4", Data(contentsOf: URL(fileURLWithPath: Self.fixture("planted-2d.dm4"))))
        await state.open(urls: [dm])?.value
        XCTAssertEqual(state.openItems.items.count, 1)
        XCTAssertEqual(state.navigation.workspaceArea, .image, "an image opened from a spectrum room lands on the image")
        XCTAssertTrue(state.edx.hasImage, "the spectrum is still there")

        let mib = try Self.temp("scan.mib", Data("x".utf8))
        await state.open(urls: [mib])?.value
        XCTAssertTrue(state.errorMessage?.contains("4D dataset") == true, "the alert says what the file is: \(state.errorMessage ?? "none")")
        XCTAssertEqual(state.openItems.items.count, 1, "a refused file opens nothing")
    }

    /// Opening the spectrum the EDS room already holds keeps the room: its picks stay (#1194). The same path with other bytes is read
    /// again. Red before: every Open of the held file read it again and the picks were gone.
    @MainActor func testOpeningTheHeldSpectrumAgainKeepsItsPicks() async throws {
        let counts: [UInt64] = (0..<512).map { UInt64($0 % 23) * 2 + 1 }
        let axis = EnergyAxis(offset: 0, scale: 0.01, size: counts.count)
        let msa = try Self.temp("held.msa", try EDXExports.msa(counts: counts, axis: axis, title: "t", beamEnergyKeV: 200, host: .macTEM))
        let state = AppState(launch: LaunchOptions(arguments: []))
        await state.open(urls: [msa])?.value
        try await waitUntil("the spectrum to land in the EDS room", seconds: 10) { state.edx.hasImage && !state.edx.isOpening }
        await state.edx.settled()
        state.edx.toggle("Fe")
        XCTAssertTrue(state.edx.picks.contains { $0.symbol == "Fe" })

        await state.open(urls: [msa])?.value
        await state.edx.settled()
        XCTAssertFalse(state.edx.isOpening, "the held file is not read again")
        XCTAssertTrue(state.edx.picks.contains { $0.symbol == "Fe" }, "the picks stay")
        XCTAssertEqual(state.navigation.workspaceArea, .edx)

        // Other bytes at the same path: read again.
        let longer = counts + [5, 5, 5, 5]
        try EDXExports.msa(counts: longer, axis: EnergyAxis(offset: 0, scale: 0.01, size: longer.count), title: "t", beamEnergyKeV: 200, host: .macTEM)
            .write(to: msa)
        await state.open(urls: [msa])?.value
        try await waitUntil("the replaced file to land", seconds: 10) { !state.edx.isOpening && state.edx.totalCounts == longer.reduce(0, +) }
    }

    /// A GMS spectrum image saved with the spectra picked from it (#553): the EELS cube and two single spectra, no image. It opens in
    /// the EELS room only; the image path took the single spectra as an image and raised "holds no 2D image" beside the open room.
    /// A file of single spectra alone, which carry no signal of their own, opens in the EELS room (#1424; before, no room took it).
    func testADMSpectrumImageWithItsPickedSpectraIsNoImage() throws {
        let ev = DM4TestFile.Axis(origin: 0, scale: 0.5, units: "eV")
        let nm = DM4TestFile.Axis(origin: 0, scale: 2, units: "nm")
        let cube = DM4TestFile.object(name: "EELS SI", dims: [4, 3, 16], axes: [nm, nm, ev])
        let picked = DM4TestFile.object(name: "Spectrum 1", dims: [16], axes: [ev])
        let both = try DM4TestFile.write(DM4TestFile.file([cube, picked, picked]), named: "(1) Picker of STEM SI.dm4", for: self)
        let found = FileRouting.inventory(path: both)
        XCTAssertTrue(found.eelsSpectrumImage)
        XCTAssertFalse(found.image, "the picked spectra are not an image")
        XCTAssertEqual(found.landing, .eels)
        let spectraOnly = try DM4TestFile.write(DM4TestFile.file([picked, picked]), named: "spectra.dm4", for: self)
        XCTAssertEqual(FileRouting.inventory(path: spectraOnly), FileInventory(eelsSpectrumImage: true))
    }

    /// A GMS EELS line scan ("C K Signal (EELS).dm4": one [channels, positions] object, its position axis without a unit) opens in the EELS room
    /// and is not also drawn as a 432 × 172 picture of spectra in an Image tab (#559). The same shape with no EELS role is not an image either.
    func testADMEELSLineScanIsNotAlsoAnImage() throws {
        let ev = DM4TestFile.Axis(origin: 0, scale: 0.5, units: "eV")
        let bare = DM4TestFile.Axis(origin: 0, scale: 1, units: "")
        let lineScan = DM4TestFile.object(name: "C K Signal (EELS)", dims: [16, 5], axes: [ev, bare])
        let path = try DM4TestFile.write(DM4TestFile.file([lineScan]), named: "C K Signal (EELS).dm4", for: self)
        let found = FileRouting.inventory(path: path)
        XCTAssertTrue(found.eelsSpectrumImage)
        XCTAssertFalse(found.image, "the line scan is not an image")
        let unnamed = DM4TestFile.object(name: "Spectrum line", dims: [16, 5], axes: [ev, bare])
        let other = try DM4TestFile.write(DM4TestFile.file([unnamed]), named: "line.dm4", for: self)
        XCTAssertEqual(FileRouting.inventory(path: other), FileInventory(eelsSpectrumImage: true), "nor without a name that says EELS")
        XCTAssertThrowsError(try ImageOpening.openNow(path: other), "a line scan with an energy axis is not opened as an image")
    }

    // MARK: Example files (read from References, not committed)

    /// A real Velox single spectrum (the FEI example in the parity set): it routes to the EDX room and reads as 4096 channels with a
    /// plausible beam energy.
    func testTheFEIExampleSpectrumOpensAsASpectrum() throws {
        let path = try Self.reference("mac4DSTEM/velox-parity/fei_emd_files/fei_emd_spectrum.emd")
        XCTAssertEqual(FileRouting.inventory(path: path), FileInventory(singleSpectrum: true))
        let loaded = try FileRouting.spectrumFile(path: path)
        XCTAssertEqual(loaded.metadata.channelCount, 4096)
        XCTAssertGreaterThan(loaded.image.sum(mask: nil).reduce(0, +), 0)
    }

    /// The three Velox files of the study each hold images AND spectrum streams (the EELS one also an EELS cube): the file decides, so the
    /// inventory says image + EDS (+ EELS), and the landing room is the spectrum cube's, never the image's. Red under: images first.
    func testAVeloxSpectrumImageIsAnImageAndAnEDSCubeAndLandsInEDS() throws {
        let small = FileRouting.inventory(path: try Self.reference("mac4DSTEM/velox-parity/velox_emd_version11/Test SI 16x16 215 kx.emd"))
        XCTAssertEqual(small, FileInventory(image: true, edsSpectrumImage: true))
        XCTAssertEqual(small.landing, .eds)
        let dual = FileRouting.inventory(path: try Self.reference("mac4DSTEM/velox-parity/velox_EELS_EDS/example_velox_EELS_EDS.emd"))
        XCTAssertEqual(dual, FileInventory(image: true, edsSpectrumImage: true, eelsSpectrumImage: true))
        XCTAssertEqual(dual.landing, .eds)
        let loaded = try EDXOpening.open(url: URL(fileURLWithPath: try Self.reference("mac4DSTEM/velox-parity/velox_emd_version11/Test SI 16x16 215 kx.emd")))
        XCTAssertEqual(loaded.metadata.scanWidth, 16); XCTAssertEqual(loaded.metadata.scanHeight, 16)
    }

    /// The study's own file (1.7 GB, in the data folder): inventoried from its group names without reading a pixel.
    func testTheStudyFileIsAnImageAndAnEDSCube() throws {
        let path = RealDataFolder.path + "/stem-edx/SI HAADF 1456 77000 x 20260420.emd"
        try XCTSkipUnless(FileManager.default.fileExists(atPath: path), "the study file is not in the data folder ($MACEM_DATA)")
        XCTAssertEqual(FileRouting.inventory(path: path), FileInventory(image: true, edsSpectrumImage: true))
    }

    /// Opening a file with a spectrum cube fills BOTH rooms (the image item and the EDS session) and lands in EDS; the Image room's data is
    /// not dropped by the switch. A spectrum-only file leaves the Image room disabled with its reason.
    @MainActor func testOpeningAVeloxSpectrumImageFillsTheImageAndTheEDSRoomsAndLandsInEDS() async throws {
        let path = try Self.reference("mac4DSTEM/velox-parity/velox_emd_version11/Test SI 16x16 215 kx.emd")
        let state = AppState(launch: LaunchOptions(arguments: []))
        XCTAssertEqual(state.navigation.workspaceArea, .image)
        await state.open(urls: [URL(fileURLWithPath: path)])?.value
        XCTAssertEqual(state.navigation.workspaceArea, .edx, "the file decides, not the room the window was in")
        try await waitUntil("the EDS room to have the cube", seconds: 20) { state.edx.hasImage }
        XCTAssertEqual(state.openItems.items.count, 1, "and the Image room has the image")
        state.selectWorkspace(.image)
        XCTAssertEqual(state.navigation.workspaceArea, .image, "switching rooms drops nothing")
        XCTAssertTrue(state.edx.hasImage)
        XCTAssertNil(state.roomUnavailableReason(.edx)); XCTAssertNil(state.roomUnavailableReason(.image))
        XCTAssertNotNil(state.roomUnavailableReason(.eels), "no EELS cube in this file")
        XCTAssertNotNil(state.roomUnavailableReason(.diffraction), "the file's image is a HAADF scan image, not a pattern")
        XCTAssertNil(state.roomUnavailableReason(.fft))
    }

    // MARK: A drop

    /// A drop hands on the files of an extension an Open routes, in its order, and names each of the others once, with what macTEM
    /// opens once after them; a drop of routed files alone refuses nothing, and a dragged web link is not a file. One file's own
    /// sentence is as it was. Red before: no `FileRouting.dropped` and no `fileClause`, and every refused file's line carried the
    /// whole list of formats (three files, the list three times in the alert and in the one-line status bar).
    func testADropNamesEachRefusedFileOnceAndTheFormatsOnce() throws {
        func file(_ name: String) -> URL { URL(fileURLWithPath: "/data/nordif/\(name)") }
        let drop = FileRouting.dropped([file("Setting.txt"), file("Pattern.dat"), file("Background.XYZ"), file("README")])
        XCTAssertEqual(drop.accepted, [file("Pattern.dat")])
        XCTAssertEqual(drop.refusals, ["Setting.txt is a .txt file.", "Background.XYZ is a .xyz file.", "README is a file without an extension.",
                                       FileRouting.openableSentence])
        XCTAssertEqual(drop.refusals.joined(separator: " ").components(separatedBy: "Electron Microscopy Studio opens").count, 2, "the formats are named once")
        let routed = FileRouting.dropped([file("a.dm4"), file("b.TIF")])
        XCTAssertEqual(routed.accepted, [file("a.dm4"), file("b.TIF")])
        XCTAssertEqual(routed.refusals, [])
        let link = try XCTUnwrap(URL(string: "https://example.org/scan.tif"))
        XCTAssertEqual(FileRouting.dropped([link]).accepted, [], "a web link ending in .tif is not a file")
        XCTAssertEqual(ImageOpening.Refusal.unreadableFormat(file: "notes.txt", ext: "txt").errorDescription,
                       "notes.txt is a .txt file. " + FileRouting.openableSentence, "one file's own sentence is as it was")
    }

    /// The rooms a window's documents fill: with nothing open every room stays enterable; with an image only, the spectrum rooms say
    /// why not; with a spectrum cube only, the image rooms do; the room that loses its data gives way to one that has some.
    func testRoomAvailabilityFollowsTheDocuments() {
        let none = RoomHoldings()
        for area in WorkspaceArea.allCases { XCTAssertNil(RoomAvailability.reason(area, holdings: none), "\(area)") }
        let image = RoomHoldings(images: true)
        XCTAssertNil(RoomAvailability.reason(.fft, holdings: image))
        XCTAssertNotNil(RoomAvailability.reason(.edx, holdings: image))
        XCTAssertNotNil(RoomAvailability.reason(.eels, holdings: image))
        let cube = RoomHoldings(eds: true)
        XCTAssertNil(RoomAvailability.reason(.edx, holdings: cube))
        XCTAssertNotNil(RoomAvailability.reason(.image, holdings: cube))
        XCTAssertEqual(RoomAvailability.fallback(holdings: cube), .edx)
        XCTAssertEqual(RoomAvailability.fallback(holdings: image), .image)
        XCTAssertEqual(RoomAvailability.fallback(holdings: RoomHoldings(images: true, eds: true)), .image)
        // The HAADF of a spectrum-image file is a scan image: Image and FFT take it, Diffraction does not. Red under: Diffraction enabled for it.
        let companion = RoomHoldings(images: true, eds: true, imagesAreSpectrumCompanions: true)
        XCTAssertNil(RoomAvailability.reason(.image, holdings: companion)); XCTAssertNil(RoomAvailability.reason(.fft, holdings: companion))
        XCTAssertNotNil(RoomAvailability.reason(.diffraction, holdings: companion))
        XCTAssertNil(RoomAvailability.reason(.diffraction, holdings: RoomHoldings(images: true, eds: true)), "an image file beside the cube is a candidate pattern")
    }
}

private nonisolated extension Data {
    func replacingBytes(_ a: String, with b: String) -> Data {
        guard let text = String(data: self, encoding: .isoLatin1) else { return self }
        return Data(text.replacingOccurrences(of: a, with: b).utf8)
    }
}
