//
//  SimulationPadExportTests.swift
//  What the iPad app exported of the Silicon example against what this Mac build computes and writes for the same settings: the simulated spots
//  line by line, the HRTEM image and the CBED figure pixel by pixel. Opt-in: $EMS_PAD_SIMULATION is a folder with "Silicon spots.csv",
//  "Silicon HRTEM.png" and "Silicon CBED.png", played with EMSuite tools/runner: atoms at rest, [0 1 1], 200 kV, 10 nm; the HRTEM at 60 nm
//  defocus; the CBED as it opens, disc names off, 90 mm wide; scale bar and file name on.
//

import DiffractoCore
import FormatoCore
import ImagoCore
import ShellExport
import TEMBase
import TEMCore
import TEMImages
import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class SimulationPadExportTests: XCTestCase {

    @MainActor private struct Opened {
        let items: OpenItems
        let item: OpenItem
        let hrtem: OpenItem
        let cbed: OpenItem
    }

    private func folder() throws -> URL {
        guard let path = ProcessInfo.processInfo.environment["EMS_PAD_SIMULATION"] else { throw XCTSkip("Set EMS_PAD_SIMULATION to the iPad's files.") }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    @MainActor private func opened() async throws -> Opened {
        let items = OpenItems(frameReader: ImageFileReading.readFrame(_:_:), reader: ImageFileReading.read(_:))
        let url = DemoDocuments.simulationURL(1), hrtem = DemoDocuments.hrtemURL(of: url), cbed = DemoDocuments.cbedURL(of: url)
        _ = items.open(urls: [hrtem, cbed, url])
        await items.settled()
        func item(_ url: URL) throws -> OpenItem { try XCTUnwrap(items.items.first { $0.url == url }) }
        let opened = Opened(items: items, item: try item(url), hrtem: try item(hrtem), cbed: try item(cbed))
        opened.item.diffraction.setCrystal(.phase(PhaseCrystal(id: "example.silicon", name: "Silicon", structure: CrystalPresets.silicon)))
        opened.item.diffraction.simulation.isShown = true
        opened.item.diffraction.setZoneAxis(SIMD3(0, 1, 1))
        opened.item.lens.setVoltage(kV: 200)
        opened.item.multislice.changeOptics { $0.csMM = 0 }
        return opened
    }

    @MainActor private func show(_ image: CalibratedImage, in picture: OpenItem, of items: OpenItems) {
        let canvas = ImageFileReading.canvas(for: image)
        items.showComputed(picture, OpenedImage(image: image, canvas: canvas, metadata: AcquisitionMetadata(), url: picture.url,
                                                thumbnail: canvas.thumbnail(maxSide: Thumbnail.defaultMaxSide), bookmark: nil))
    }

    /// Beside the scale bar's box, bottom left, whose letters each system draws its own way.
    private func compare(_ path: URL, with mine: URL, _ name: String) throws {
        let ipad = try STEMPadExportTests.bytes(path), mac = try STEMPadExportTests.bytes(mine)
        XCTAssertEqual(ipad.size, mac.size)
        let width = ipad.size[0], height = ipad.size[1], rowBytes = ipad.size[2]
        let differences = zip(ipad.values, mac.values).enumerated().compactMap { index, pair -> Int? in
            let row = index / rowBytes, column = index % rowBytes / (rowBytes / width)
            return row >= height * 7 / 10 && column <= width * 2 / 5 + 2 ? nil : abs(Int(pair.0) - Int(pair.1))
        }
        print("\(name) pictures: \(differences.count) bytes beside the scale bar, \(differences.filter { $0 > 0 }.count) differ, largest \(differences.max() ?? 0)")
        XCTAssertLessThanOrEqual(differences.max() ?? 255, 1)
    }

    @MainActor func testTheSpotsTheIPadWroteAreTheMacsOwn() async throws {
        let folder = try folder(), opened = try await opened()
        let image = try XCTUnwrap(opened.item.session.image)
        opened.item.diffraction.bind(image)
        let mine = ExportSnapshot.diffractionSpotsCSV(opened.item.diffraction, image: image, openItems: opened.items, simulation: true)
        // The lines with "#" name the app and the day.
        func rows(_ text: String) -> [Substring] { text.split(whereSeparator: \.isNewline).filter { !$0.hasPrefix("#") } }
        let ipad = rows(try String(contentsOf: folder.appending(path: "Silicon spots.csv"), encoding: .utf8))
        XCTAssertGreaterThan(ipad.count, 10)
        XCTAssertEqual(ipad, rows(mine))
        print("spots pictures: \(ipad.count) lines the same")
    }

    @MainActor func testTheHRTEMImageTheIPadWroteIsTheMacsOwn() async throws {
        let folder = try folder(), opened = try await opened(), model = opened.item.multislice
        model.setDefocus(nm: 60)
        model.adoptVoltage(kV: 200)
        await model.updateExitWaves(crystal: opened.item.diffraction.simulatedPhase, zoneAxis: SIMD3(0, 1, 1))
        let image: CalibratedImage = await withCheckedContinuation { done in
            model.render(name: "Silicon HRTEM", prepare: { $0 }, deliver: { done.resume(returning: $0) })
        }
        show(image, in: opened.hrtem, of: opened.items)
        let snapshot = try XCTUnwrap(ExportSnapshot.imageSnapshot(of: opened.hrtem))
        let mine = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).png")
        _ = try await snapshot.write(to: mine, options: ExportSnapshot.options(scaleBar: true, marks: false, offersMarks: false), leaveOutFileNames: false)
        try compare(folder.appending(path: "Silicon HRTEM.png"), with: mine, "HRTEM")
    }

    @MainActor func testTheCBEDFigureTheIPadWroteIsTheMacsOwn() async throws {
        let folder = try folder(), opened = try await opened(), cbed = opened.item.cbed
        cbed.setConvergent(true)
        await opened.item.cbedDocument.compute()
        CBEDDocument.draw(try XCTUnwrap(cbed.origin), on: opened.cbed.diffraction)
        opened.cbed.diffraction.simulation.isShown = false
        show(try XCTUnwrap(cbed.image(name: "Silicon CBED")), in: opened.cbed, of: opened.items)
        let image = try XCTUnwrap(opened.cbed.session.image)
        opened.cbed.diffractionView.showNow(image: image, generation: opened.cbed.session.generation, analysis: opened.cbed.diffraction)
        let snapshot = try XCTUnwrap(ExportSnapshot.diffractionFigureSnapshot(of: opened.cbed))
        let mine = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).png")
        _ = try await snapshot.write(to: mine, format: .png, width: .mm90, scaleBar: true, labels: false)
        try compare(folder.appending(path: "Silicon CBED.png"), with: mine, "CBED")
    }
}
