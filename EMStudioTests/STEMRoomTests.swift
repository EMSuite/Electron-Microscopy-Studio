//
//  STEMRoomTests.swift
//  What the iPad's STEM room draws and moves beside the run itself: the atom columns where the picture will show them, the ring under a
//  finger, the brightness of each angle.
//

import CoreGraphics
import DiffractoCore
import ImageIO
import FormatoCore
import ImagoCore
import TEMBase
import TEMCore
import TEMImages
import TEMSession
import XCTest

nonisolated final class STEMRoomTests: XCTestCase {

    /// Silicon, 0.5 nm, a 20 mrad probe in focus, rings to 100 mrad.
    @MainActor private func document(_ zoneAxis: SIMD3<Int>) -> STEMDocument {
        let document = STEMDocument(analysis: DiffractionAnalysis(), multislice: SimulationModel(), stem: STEMModel())
        document.analysis.setCrystal(.phase(PhaseCrystal(id: "mp-149", name: "Si", structure: CrystalPresets.silicon)))
        document.analysis.setZoneAxis(zoneAxis)
        document.analysis.typedBeamKV = 200
        document.multislice.adoptVoltage(kV: 200)
        document.multislice.setThickness(nm: 0.5)
        document.multislice.changeOptics { $0.csMM = 0; $0.fieldOfViewNM = 1 }
        document.stem.changeSettings {
            $0.semiangleMrad = 20
            $0.scanStepAngstrom = 0.7
            $0.collectMrad = 100
        }
        document.stem.setBand(STEMBand(inner: 50, outer: 100))
        return document
    }

    /// The columns stand where the picture then has them: same size, same scale, and brighter there than elsewhere. [0 1 1] has a unit that is
    /// not square, so rows and columns changed over fail. Mutation: x and y swapped; the unit's tiles counted along the other side.
    @MainActor func testTheColumnsStandOnTheBrightPlacesOfTheImage() async throws {
        let document = document(SIMD3(0, 1, 1))
        let field = try XCTUnwrap(document.field())
        await document.simulate {}
        let image = try XCTUnwrap(document.picture(name: "Si"))
        XCTAssertEqual([field.width, field.height], [image.width, image.height])
        XCTAssertNotEqual(field.width, field.height)
        XCTAssertEqual(field.scale.x, try XCTUnwrap(image.x?.scale), accuracy: 1e-12)
        XCTAssertEqual(field.scale.y, try XCTUnwrap(image.y?.scale), accuracy: 1e-12)
        XCTAssertFalse(field.columns.isEmpty)
        let pixels = image.pixels
        let on = field.columns.map { pixels[Int($0.row.rounded()) * image.width + Int($0.column.rounded())] }
        let mean = pixels.reduce(0, +) / Float(pixels.count)
        XCTAssertTrue(on.allSatisfy { $0 > 1.3 * mean }, "every column is bright: the darkest \(on.min() ?? 0), the mean of the image \(mean)")
        XCTAssertEqual(document.field(), field, "the run changes nothing of the field")
    }

    @MainActor func testWithoutARunThereAreNoColumns() {
        let document = document(SIMD3(0, 0, 1))
        document.analysis.typedBeamKV = nil
        XCTAssertNil(document.field())
    }

    // MARK: The ring under a finger

    private let dial = STEMDial(collectedMrad: 200, side: 200)
    private let haadf = STEMBand(inner: 60, outer: 200)

    /// Mutation: the nearer edge not taken, a touch in the open that moves one.
    func testAFingerTakesTheEdgeItIsOn() {
        XCTAssertEqual(dial.mrad(at: CGPoint(x: 100 + dial.radius(120), y: 100)), 120, accuracy: 1e-9)
        for edge in STEMDial.Edge.allCases { XCTAssertEqual(dial.edge(at: dial.handle(edge, of: haadf), of: haadf, reach: 22), edge) }
        // Off the handles the edge itself can be held, all the way round.
        XCTAssertEqual(dial.edge(at: CGPoint(x: 100, y: 100 - dial.radius(70)), of: haadf, reach: 22), .inner)
        XCTAssertEqual(dial.edge(at: CGPoint(x: 100, y: 100 - dial.radius(190)), of: haadf, reach: 22), .outer)
        XCTAssertNil(dial.edge(at: CGPoint(x: 100, y: 100), of: haadf, reach: 22))
        // A disc has its inner edge at the middle: beside it the outer one is meant.
        let disc = STEMBand(inner: 0, outer: 40)
        XCTAssertEqual(dial.edge(at: CGPoint(x: 100, y: 100 - dial.radius(35)), of: disc, reach: 22), .outer)
        XCTAssertEqual(dial.edge(at: dial.centre, of: disc, reach: 5), .inner)
        XCTAssertEqual(dial.edge(at: dial.centre, of: STEMBand(inner: 0, outer: 10), reach: 22), .outer, "a small disc grows")
        // Two edges under one finger: the side it comes from says which.
        let thin = STEMBand(inner: 100, outer: 110)
        for edge in STEMDial.Edge.allCases { XCTAssertEqual(dial.edge(at: dial.handle(edge, of: thin), of: thin, reach: 22), edge) }
    }

    /// The edge moves as far as the finger, wherever it took hold. Mutation: a jump to the finger; edges that pass each other or leave the angles
    /// collected.
    func testTheEdgeFollowsTheFinger() {
        let start = CGPoint(x: 100 + dial.radius(66), y: 100)
        func at(_ mrad: Double) -> CGPoint { CGPoint(x: 100 + dial.radius(mrad), y: 100) }
        XCTAssertEqual(dial.dragging(.inner, of: haadf, from: start, to: at(96)), STEMBand(inner: 90, outer: 200))
        XCTAssertEqual(dial.dragging(.inner, of: haadf, from: start, to: at(400)), STEMBand(inner: 199, outer: 200))
        XCTAssertEqual(dial.dragging(.inner, of: haadf, from: start, to: at(0)), STEMBand(inner: 0, outer: 200))
        XCTAssertEqual(dial.dragging(.outer, of: haadf, from: at(200), to: at(150.4)), STEMBand(inner: 60, outer: 150))
        XCTAssertEqual(dial.dragging(.outer, of: haadf, from: at(200), to: at(300)), haadf)
        XCTAssertEqual(dial.dragging(.outer, of: haadf, from: at(200), to: at(10)), STEMBand(inner: 60, outer: 61))
        XCTAssertEqual(dial.moving(.outer, of: haadf, by: -5), STEMBand(inner: 60, outer: 195))
    }

    /// Per area and on a log scale: a ring that holds as much as one three times further in is three times as dark. Mutation: the ring's
    /// sum drawn as its brightness, which hides the bright disk.
    func testTheShadesArePerArea() {
        let shades = STEMDial.shades(angles: [10, 30, 100, 150], intensities: [1, 0.003, 0.001, 0])
        // Per area: 0.1, 1e-4 and 1e-5: four decades from the brightest to the darkest.
        XCTAssertEqual(shades[0], 1, accuracy: 1e-9)
        XCTAssertEqual(shades[1], 0.25, accuracy: 1e-9)
        XCTAssertEqual(shades[2], 0, accuracy: 1e-9)
        XCTAssertEqual(shades[3], 0)
        XCTAssertEqual(STEMDial.shades(angles: [10, 20], intensities: [0, 0]), [0, 0])
        XCTAssertEqual(STEMDial.shades(angles: [10, 20], intensities: [1, 1])[1], 1 - log10(2) / 3, accuracy: 1e-9, "a flat pattern is no contrast")
    }
}

// MARK: The iPad's picture and the Mac's

nonisolated final class STEMPadExportTests: XCTestCase {

    /// The STEM picture the iPad exported (`$EMS_PAD_STEM`: the Silicon example as it opens, HAADF, scale bar and file name on)
    /// against the same state computed and exported by this Mac build: every pixel beside the scale bar the same, but for the last step of
    /// rounding between the two graphics chips.
    @MainActor func testThePictureTheIPadExportedIsTheMacsOwn() async throws {
        guard let path = ProcessInfo.processInfo.environment["EMS_PAD_STEM"] else { throw XCTSkip("Set EMS_PAD_STEM to the iPad's PNG.") }
        let items = OpenItems(frameReader: ImageFileReading.readFrame(_:_:), reader: ImageFileReading.read(_:))
        let url = DemoDocuments.simulationURL(1)
        _ = items.open(urls: [DemoDocuments.stemURL(of: url), url])
        await items.settled()
        let picture = try XCTUnwrap(items.items.first { $0.url == DemoDocuments.stemURL(of: url) })
        let item = try XCTUnwrap(items.items.first { $0.url == url })
        item.diffraction.setCrystal(.phase(PhaseCrystal(id: "example.silicon", name: "Silicon", structure: CrystalPresets.silicon)))
        item.lens.setVoltage(kV: 200)
        item.multislice.changeOptics { $0.csMM = 0 }
        item.multislice.setThermal(HRTEMThermal(sigmas: [14: 0.078]))
        item.stem.changeSettings { $0.semiangleMrad = 20 }
        let document = item.stemDocument
        await document.simulate {}
        let image = try XCTUnwrap(document.picture(name: "Silicon STEM"))
        let canvas = ImageFileReading.canvas(for: image)
        items.showComputed(picture, OpenedImage(image: image, canvas: canvas, metadata: AcquisitionMetadata(), url: picture.url,
                                                thumbnail: canvas.thumbnail(maxSide: Thumbnail.defaultMaxSide), bookmark: nil))
        let snapshot = try XCTUnwrap(ExportSnapshot.imageSnapshot(of: picture))
        let mine = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).png")
        _ = try await snapshot.write(to: mine, options: ExportSnapshot.options(scaleBar: true, marks: false, offersMarks: false),
                                     leaveOutFileNames: false)
        let ipad = try Self.bytes(URL(fileURLWithPath: path)), mac = try Self.bytes(mine)
        XCTAssertEqual(ipad.size, mac.size)
        // The scale bar's box, bottom left: iPadOS and macOS draw its letters' edges their own way.
        let width = ipad.size[0], height = ipad.size[1], rowBytes = ipad.size[2]
        let differences = zip(ipad.values, mac.values).enumerated().compactMap { index, pair -> Int? in
            let row = index / rowBytes, column = index % rowBytes / (rowBytes / width)
            return row >= height * 7 / 10 && column <= width * 2 / 5 + 2 ? nil : abs(Int(pair.0) - Int(pair.1))
        }
        print("STEM pictures: \(differences.count) bytes beside the scale bar, \(differences.filter { $0 > 0 }.count) differ, largest \(differences.max() ?? 0)")
        XCTAssertLessThanOrEqual(differences.max() ?? 255, 1)
    }

    private static func bytes(_ url: URL) throws -> (size: [Int], values: [UInt8]) {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let data = try XCTUnwrap(image.dataProvider?.data) as Data
        return ([image.width, image.height, image.bytesPerRow], [UInt8](data))
    }
}
