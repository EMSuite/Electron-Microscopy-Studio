//
//  MapsRoomTests.swift
//  The Maps room's first slice (brief P3-04, docs/sem/design/orientation-maps-room.md): the map pictures against orix 0.15.0's
//  `CrystalMap.plot` (bundle `m3/maps-room-sdss`: the IPF-X, IPF-Y, IPF-Z and phase map images of orix-data's two-phase steel, the
//  F6 map on screen), the routing of an `.ang` or `.ctf` alone into the room, the session's layers, hover words and keys, the room
//  following the Patterns room's dataset, the unit cell of the orientation pane and the PNG figure. Red before: none of
//  `OrientationMaps`, `OrientationMapSession` or the room exists, and a lone `.ang` was refused. Red after a transposed map, a phase
//  coloured by another's key, a layer that does not land, or a lone map refused again.
//

import DiffractoOrientation
import Foundation
import ShellExport
import TEMCore
import TEMSession
import XCTest
@testable import EMStudio

nonisolated final class MapsRoomTests: XCTestCase {

    private static let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures")
    private static var sdss: URL { fixtures.appendingPathComponent("ebsd-sdss-ferrite-austenite.ang") }

    private func flat(_ a: [SIMD3<Double>]) -> [Double] { a.flatMap { [$0.x, $0.y, $0.z] } }

    // MARK: - Parity: the map pictures are orix's plot

    /// The IPF-Z, IPF-X and IPF-Y map images and the phase map image of the two-phase steel, laid out in rows and columns, equal orix's
    /// within the bundle's tolerance (colours atol 1e-6, phases exact). Red under: rows and columns swapped, the sample direction ignored,
    /// a phase's colour from the other phase, the not-indexed fill moved.
    func testTheMapPicturesAreOrixsPlotOfTheTwoPhaseSteel() throws {
        let ref = try SEMParityReference.load("m3/maps-room-sdss")
        let map = try ANGReader.read(url: Self.sdss).map.crystalMap()
        XCTAssertEqual(OrientationMaps.gridShape(map).rows, 100)
        XCTAssertEqual(OrientationMaps.gridShape(map).columns, 117)
        for (direction, name) in [(SampleDirection.z, "ipf_z_image"), (.x, "ipf_x_image"), (.y, "ipf_y_image")] {
            let raster = OrientationMaps.raster(.ipf(direction), of: map)
            XCTAssertEqual([raster.rows, raster.columns], [100, 117])
            SEMAssertParity(flat(try XCTUnwrap(raster.rgb)), try ref.array(name), shape: [100, 117, 3])
            XCTAssertTrue(raster.inData.allSatisfy { $0 })
        }
        // The phase map's colours are orix's by name (the parity fact); what the raster draws for a name is the shared palette.
        SEMAssertParity(flat(OrientationMaps.image(OrientationMaps.phaseColors(map), of: map)), try ref.array("phase_image"), shape: [100, 117, 3])
        let phase = try XCTUnwrap(OrientationMaps.raster(.phase, of: map).rgb)
        XCTAssertEqual(phase, OrientationMaps.image(map.phaseIDs.map { map.phases[id: $0]?.drawnRGB ?? .zero }, of: map))
        XCTAssertEqual(Set(phase.map { [$0.x, $0.y, $0.z] }), Set(["tab:blue", "tab:orange"].compactMap(PhasePalette.drawn).map { [$0.x, $0.y, $0.z] }))
        // The bundle's IPF-Z is F6's numbers (m3/ipf-sdss-ferrite-austenite), the same colours point by point.
        let f6 = try SEMParityReference.load("m3/ipf-sdss-ferrite-austenite")
        SEMAssertParity(flat(OrientationMaps.ipfColors(map, direction: Vector3.z)), try f6.array("ipf_z_rgb"))
    }

    /// The RGBA the Metal view and the figure take: each colour to the nearest byte, opaque where a point is.
    func testTheRasterBytesAreTheColoursRounded() throws {
        let map = try ANGReader.read(url: Self.sdss).map.crystalMap()
        let raster = OrientationMaps.raster(.ipf(.z), of: map)
        let bytes = try XCTUnwrap(raster.rgba8)
        let rgb = try XCTUnwrap(raster.rgb)
        XCTAssertEqual(bytes.count, 100 * 117 * 4)
        for i in [0, 117, 5000, 11_699] {
            XCTAssertEqual(bytes[4 * i], UInt8((rgb[i].x * 255).rounded()))
            XCTAssertEqual(bytes[4 * i + 2], UInt8((rgb[i].z * 255).rounded()))
            XCTAssertEqual(bytes[4 * i + 3], 255)
        }
        let iq = OrientationMaps.raster(.property("iq"), of: map)
        XCTAssertNil(iq.rgba8)
        XCTAssertEqual(try XCTUnwrap(iq.values?.first), 24.4, accuracy: 1e-4)
        XCTAssertNotNil(iq.valueRange)
    }

    // MARK: - Words

    /// The layers in the Maps control's order, and the hover's words (design §3): phase, Bunge angles in degrees, the file's properties.
    func testTheLayersAndTheHoverWords() throws {
        let map = try ANGReader.read(url: Self.sdss).map.crystalMap()
        XCTAssertEqual(OrientationMaps.layers(of: map), [.ipf(.z), .ipf(.x), .ipf(.y), .phase, .property("dp"), .property("iq")])
        XCTAssertEqual(OrientationMaps.layers(of: map).map(\.title), ["IPF-Z", "IPF-X", "IPF-Y", "Phase", "dp", "iq"])
        let grid = OrientationMaps.pointIndexGrid(map)
        let en = Locale(identifier: "en_US")
        XCTAssertEqual(OrientationMaps.readout(map, grid: grid, row: 0, column: 0, locale: en),
                       "row 0 · col 0 · ferrite/ferrite · φ₁ 203.3° Φ 38.8° φ₂ 171.2° · dp 0.799 · iq 24.4")
        XCTAssertNil(OrientationMaps.readout(map, grid: grid, row: 100, column: 0, locale: en))
        XCTAssertNil(OrientationMaps.readout(map, grid: grid, row: 0, column: -1, locale: en))
        XCTAssertEqual(MapsRoomFormat.capsuleDetail(map), "117 × 100 · 2 phases", "width × height: 117 columns, 100 rows")
        XCTAssertEqual(MapsRoomFormat.mapTitle(.ipf(.x)), "Map · IPF-X")
    }

    /// The toolbar's detail, the Info rows and the phases come from the numbers kept with the document and are the map's own. A million
    /// points are not counted again for them. Red before #1395: each pass of the results list counted every point once per phase.
    @MainActor func testTheDocumentsWordsAreTheMapsWithoutCountingItsPoints() throws {
        let sdss = try ANGReader.read(url: Self.sdss).map.crystalMap()
        let side = 1000, n = side * side
        let grid = CrystalMap.coordinates(shape: (rows: side, columns: side))
        let large = try CrystalMap(rotations: Array(repeating: SIMD4<Double>(1, 0, 0, 0), count: n), euler: Array(repeating: SIMD3<Double>(0, 0, 0), count: n),
                                   phaseIDs: (0..<n).map { $0 % 7 == 0 ? PhaseList.notIndexedID : $0 % 3 == 0 ? 1 : 0 }, x: grid.x, y: grid.y)
        let en = Locale(identifier: "en_US")
        for map in [sdss, large] {
            let document = OrientationMapSession.Document(fileName: "map.ang", url: nil, map: map, source: .mapFile, format: ".ang")
            XCTAssertEqual(document.phasesInData.map(\.id), map.phasesInData.entries.map(\.id))
            XCTAssertEqual(MapsRoomFormat.indexedPhases(document).map(\.id), MapsRoomFormat.indexedPhases(map).map(\.id))
            XCTAssertEqual(MapsRoomFormat.capsuleDetail(document), MapsRoomFormat.capsuleDetail(map))
            let rows = MapsRoomFormat.infoRows(document, locale: en)
            func value(_ label: String) -> String? { rows.first { $0.label == label }?.value }
            XCTAssertEqual(value("Points"), "\(map.size)")
            XCTAssertEqual(value("Not indexed"),
                           MapsRoomFormat.pointsAndShare(map.phaseIDs.filter { $0 == PhaseList.notIndexedID }.count, of: map.size, locale: en))
            XCTAssertEqual(rows.filter { $0.label == "Phase" }.map(\.value), MapsRoomFormat.indexedPhases(map).map { id, phase in
                MapsRoomFormat.legendLine(phase, id: id, count: map.phaseIDs.filter { $0 == id }.count, of: map.size, locale: en)
            })
        }
        let document = OrientationMapSession.Document(fileName: "large.ang", url: nil, map: large, source: .mapFile, format: ".ang")
        var words = 0
        let took = ContinuousClock().measure {
            for _ in 0..<1000 { words += MapsRoomFormat.infoRows(document, locale: en).count + MapsRoomFormat.capsuleDetail(document).count }
        }
        XCTAssertGreaterThan(words, 0)
        XCTAssertLessThan(took, .seconds(5))
    }

    /// Oxford's map of 12 points holds two phases of 6 and 5 points and one point not indexed: every place that gives a share gives it of
    /// all 12, so the shares make 100 %. Red before: "54.5 %" and "45.5 %" of the indexed points under Phases, the twelfth point unsaid.
    @MainActor func testEveryShareOfAMapIsOfAllItsPoints() async throws {
        let document = try await OrientationMapSession.read(Self.fixtures.appendingPathComponent("ebsd-oxford-map.h5oina"))
        let en = Locale(identifier: "en_US")
        let phases = MapsRoomFormat.indexedPhases(document)
        let names = phases.map { MapsRoomFormat.phaseName($0.phase, id: $0.id) }
        XCTAssertEqual(phases.map { document.phaseCounts[$0.id] }, [6, 5])
        let rows = MapsRoomFormat.infoRows(document, locale: en)
        XCTAssertEqual(rows.first { $0.label == "Not indexed" }?.value, "1 point · 8.3 %")
        for (value, words) in zip(rows.filter { $0.label == "Phase" }.map(\.value), ["6 points · 50.0 %", "5 points · 41.7 %"]) {
            XCTAssertTrue(value.hasSuffix(words), value)
        }
        XCTAssertEqual(ResultHeader.shares(document.phasesInData, counts: document.phaseCounts, locale: en),
                       "\(names[0]) 50.0 %, \(names[1]) 41.7 % of all points")
        XCTAssertEqual(ResultHeader.notIndexed(document.phaseCounts, locale: en), "1 point not indexed (8.3 %)")
        XCTAssertEqual(Set(document.phasesInData.map { MapsFigure.phaseLabel($0.phase, id: $0.id, in: document.map) }),
                       ["\(names[0]) · 50.0 %", "\(names[1]) · 41.7 %", "not indexed · 8.3 %"])
        let shares = document.phaseCounts.values.compactMap { MapsRoomFormat.sharePercent($0, of: document.size) }
        XCTAssertEqual(shares.reduce(0, +), 100, accuracy: 1e-9)
    }

    /// The key of a cubic phase: the TSL key image of m-3m, its longer side the key's pixels, its three corners labelled.
    func testTheCubicKeyIsLabelledAtItsCorners() throws {
        let group = try XCTUnwrap(PointGroup.named("432"))
        let (image, labels) = OrientationMaps.keyImage(for: group)
        XCTAssertTrue((OrientationMaps.keySide...(OrientationMaps.keySide + 1)).contains(max(image.width, image.height)), "\(image.width) × \(image.height)")
        XCTAssertEqual(Set(labels.map(\.text)), ["[001]", "[101]", "[111]"])
        for label in labels {
            // A corner on the sector's far edge sits on the image's last pixel boundary (to rounding).
            XCTAssertTrue((-1...Double(image.width) + 1e-6).contains(label.column), "\(label)")
            XCTAssertTrue((-1...Double(image.height) + 1e-6).contains(label.row), "\(label)")
        }
        XCTAssertEqual(OrientationMaps.directionLabel(SIMD3(0, 0, 1)), "[001]")
        XCTAssertNil(OrientationMaps.directionLabel(SIMD3(0.3, 0.7, 1)))
    }

    /// #298: a cubic key says which colour means which direction, as mac4DSTEM's does ("001 red, 101 green, 111 blue"), from the TSL
    /// key's own colour at each corner; a key that is not cubic has no labelled corners and keeps its title. Red before: no colour on a
    /// label, no `IPFKeySpeech`; VoiceOver heard "Colour key of Ni, IPF-Z" alone.
    func testACubicKeySaysWhichColourIsWhichDirection() throws {
        let group = try XCTUnwrap(PointGroup.named("m-3m"))
        let want = ["[001]": "red", "[101]": "green", "[111]": "blue"]
        let labels = OrientationMaps.keyImage(for: group).1
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: labels.map { ($0.text, $0.colour) }), want)
        XCTAssertTrue(OrientationMaps.keyImage(for: try XCTUnwrap(PointGroup.named("6/mmm"))).1.isEmpty, "a hexagonal key has no labelled corners")
        XCTAssertEqual(OrientationMaps.colourWord(SIMD3(0.9, 0.1, 0.05)), "red")
        XCTAssertEqual(OrientationMaps.colourWord(SIMD3(0.95, 0.95, 0.9)), "white")

        let sorted = labels.map { (direction: $0.text, colour: $0.colour) }.sorted { $0.direction < $1.direction }
        XCTAssertEqual(IPFKeySpeech.label(title: "Colour key of Ni, IPF-Z", corners: sorted),
                       "Colour key of Ni, IPF-Z: [001] red, [101] green, [111] blue")
        XCTAssertEqual(IPFKeySpeech.label(title: "Colour key of Ti, IPF-Z", corners: []), "Colour key of Ti, IPF-Z")
        XCTAssertTrue(try FFTRoomWiringTests.squeezedUI("MapsRoom.swift").contains("IPFKeySpeech.label("))
        XCTAssertTrue(try FFTRoomWiringTests.squeezedUI("IndexingRoom.swift").contains("IPFKeySpeech.label("))
    }

    /// The unit cell the orientation pane draws: twelve edges, the farthest corner at 1; at the identity a cube's edges lie along the axes,
    /// turned 90° about z its x edges lie along y.
    func testTheUnitCellIsTheLatticeTurnedIntoTheSampleFrame() throws {
        let phase = CrystalPhase(name: "austenite", pointGroup: "432", lattice: [3.595, 3.595, 3.595, 90, 90, 90])
        let identity = OrientationMaps.unitCellEdges(phase: phase, rotation: SIMD4(1, 0, 0, 0))
        XCTAssertEqual(identity.count, 12)
        let side = 2 / 3.0.squareRoot()
        for (a, b) in identity {
            let d = b - a
            XCTAssertEqual([abs(d.x), abs(d.y), abs(d.z)].filter { $0 > 1e-12 }.count, 1)
            XCTAssertEqual((d * d).sum().squareRoot(), side, accuracy: 1e-12)
        }
        let turned = OrientationMaps.unitCellEdges(phase: phase, rotation: Rotation.fromAxisAngle(Vector3.z, Double.pi / 2).q)
        let first = turned[0].1 - turned[0].0   // the a edge
        XCTAssertEqual(abs(first.y), side, accuracy: 1e-12)
        XCTAssertEqual(first.x, 0, accuracy: 1e-12)
    }

    // MARK: - Routing

    /// An `.ang` with no pattern file of its name next to it opens in the Maps room; the room is enterable exactly when the window holds a map.
    func testALoneMapRoutesToTheMapsRoom() throws {
        XCTAssertTrue(EBSDOpening.isLoneMap(Self.sdss))
        XCTAssertEqual(FileRouting.inventory(path: Self.sdss.path), FileInventory(orientationMap: true))
        XCTAssertEqual(FileInventory(orientationMap: true).landing, .maps)
        XCTAssertEqual(FileInventory(ebsdPatterns: true, orientationMap: true).landing, .patterns)
        XCTAssertGreaterThan(FileInventory.Landing.patterns.richness, FileInventory.Landing.maps.richness)
        XCTAssertGreaterThan(FileInventory.Landing.maps.richness, FileInventory.Landing.eds.richness)
        XCTAssertNil(RoomAvailability.reason(.maps, holdings: RoomHoldings(maps: true)))
        XCTAssertNotNil(RoomAvailability.reason(.maps, holdings: RoomHoldings(ebsd: true)))
        XCTAssertNotNil(RoomAvailability.reason(.patterns, holdings: RoomHoldings(maps: true)))
        XCTAssertEqual(RoomAvailability.fallback(holdings: RoomHoldings(maps: true)), .maps)
    }

    /// The app's Open: the `.ang` lands in the Maps room and the map is shown at IPF-Z.
    @MainActor func testOpeningALoneMapLandsInTheMapsRoom() async throws {
        let state = AppState(launch: LaunchOptions(arguments: []))
        await state.open(urls: [Self.sdss])?.value
        XCTAssertEqual(state.navigation.workspaceArea, .maps)
        try await waitUntil("state.maps.raster != nil", seconds: 20) { state.maps.raster != nil }
        XCTAssertEqual(state.maps.fileName, "ebsd-sdss-ferrite-austenite.ang")
        XCTAssertEqual(state.maps.document?.source, .mapFile)
        XCTAssertEqual(state.maps.layer, .ipf(.z))
        XCTAssertEqual(state.windowTitle, "ebsd-sdss-ferrite-austenite.ang")
        XCTAssertNil(state.roomUnavailableReason(.maps))
    }

    // MARK: - The session

    /// While a map's colour keys are still being made the room does not say that there are none. Red before: "No indexed phase with a point
    /// group: no colour key" stood beside a map of iron, 432, for as long as a large map was drawn.
    @MainActor func testAKeyOnItsWayIsNotAMissingKey() async throws {
        let session = OrientationMapSession()
        XCTAssertFalse(session.hasNoColourKey, "no map, nothing to say")
        let document = try await OrientationMapSession.read(Self.sdss)
        let drawn = session.bind(document)
        XCTAssertTrue(session.keys.isEmpty, "setup: the keys are not made yet")
        XCTAssertFalse(session.hasNoColourKey)
        await drawn.value
    }

    /// The session's layers land, the keys of both phases are made, and the orientation pane's point is the map's.
    @MainActor func testTheSessionDrawsEveryLayerAndTheKeys() async throws {
        let session = OrientationMapSession()
        await session.open(url: Self.sdss).value
        XCTAssertFalse(session.isOpening)
        XCTAssertEqual(session.layer, .ipf(.z))
        let ref = try SEMParityReference.load("m3/maps-room-sdss")
        SEMAssertParity(flat(try XCTUnwrap(session.raster?.rgb)), try ref.array("ipf_z_image"))
        XCTAssertEqual(session.rasterRGBA?.count, 100 * 117 * 4)
        await session.setLayer(.phase).value
        XCTAssertEqual(session.raster?.rgb, OrientationMaps.raster(.phase, of: try XCTUnwrap(session.map)).rgb)
        await session.setLayer(.property("iq")).value
        XCTAssertNil(session.rasterRGBA)
        XCTAssertEqual(session.propertyPresentation.canvas?.width, 117)
        try await waitUntil("!session.keys.isEmpty", seconds: 20) { !session.keys.isEmpty }
        XCTAssertEqual(session.keys.map(\.name), ["austenite/austenite", "ferrite/ferrite"])
        XCTAssertEqual(session.keys.map(\.pointGroup), ["432", "432"])

        session.pin(EBSDPosition(row: 0, column: 0))
        let point = try XCTUnwrap(session.orientation(at: .origin))
        XCTAssertEqual(point.phase.name, "ferrite/ferrite")
        XCTAssertEqual(point.euler.x, 3.54788, accuracy: 1e-6)
        session.step(.right, by: 10)
        XCTAssertEqual(session.pinned, EBSDPosition(row: 0, column: 10))
        session.step(.left, by: 100)
        XCTAssertEqual(session.pinned, EBSDPosition(row: 0, column: 0))
        session.close()
        XCTAssertFalse(session.hasMap)
        XCTAssertNil(session.raster)
    }

    /// The Maps room follows the Patterns room: a dataset whose file carries a crystal map shows it here with its patterns (the source is
    /// the patterns, so the live pattern pane is the Patterns room's); closing the dataset takes the map with it.
    @MainActor func testTheMapsRoomShowsThePatternFilesCrystalMap() async throws {
        let state = AppState(launch: LaunchOptions(arguments: []))
        let url = try XCTUnwrap(Bundle(for: MapsRoomTests.self).url(forResource: "ebsd-kikuchipy-h5ebsd", withExtension: "h5"))
        await state.ebsd.open(url: url).value
        XCTAssertEqual(state.maps.document?.source, .patterns)
        XCTAssertEqual(state.maps.fileName, "ebsd-kikuchipy-h5ebsd.h5")
        XCTAssertEqual(state.maps.gridShape.rows, state.ebsd.dataset?.scanRows)
        XCTAssertNil(state.roomUnavailableReason(.maps))
        state.ebsd.close()
        XCTAssertFalse(state.maps.hasMap)
    }

    /// On the Patterns room's scan the map's marker and the live pattern pane name one point (D-SEM-110, what `MapsKeyedRoom` calls): the
    /// map takes the point picked in Patterns as the room shows, the pattern pane follows a Grains-table row, and a ⌘-click selection of
    /// two grains survives the round trip. Run on the generated demo scan, which carries its own crystal map. Red before: nothing copied
    /// the Patterns pick into the map (the marker at the origin beside the pattern at row 5 col 7), and a Grains-table row moved the
    /// marker alone.
    @MainActor func testTheMapAndTheLivePatternPaneNameOnePoint() async throws {
        let state = AppState(launch: LaunchOptions(arguments: []))
        await state.ebsd.bind(try DemoDocuments.ebsd()).value
        let dataset = try XCTUnwrap(state.ebsd.dataset)
        XCTAssertTrue(state.maps.isOnScan(of: dataset), "the demo carries its own crystal map")
        await state.ebsd.pin(EBSDPosition(row: 5, column: 7)).value
        XCTAssertEqual(state.maps.pinned, .origin)
        state.mapsFollowPatternsPin()
        XCTAssertEqual(state.maps.pinned, EBSDPosition(row: 5, column: 7), "the marker takes the Patterns room's pick")

        await state.maps.segment().value
        let analysis = try XCTUnwrap(state.maps.analysis)
        let grains = Array(analysis.table.sorted { $0.points > $1.points }.prefix(2))
        XCTAssertEqual(grains.count, 2, "the demo map has two grains or more")
        state.maps.selectGrains([grains[0].id])
        state.followMapsPin()
        XCTAssertEqual(state.ebsd.pinned, state.maps.pinned, "the pattern pane follows a Grains-table row")

        let p = analysis.grains.segmentation.grains[grains[1].id - 1].points[0]
        state.maps.toggleGrain(at: EBSDPosition(row: p / analysis.columns, column: p % analysis.columns))
        state.followMapsPin()
        state.mapsFollowPatternsPin()
        XCTAssertEqual(state.ebsd.pinned, state.maps.pinned)
        XCTAssertEqual(state.maps.selectedGrains, Set(grains.map(\.id)), "the round trip keeps the ⌘-click selection")
        state.ebsd.close()
    }

    // MARK: - Export

    /// Map PNG… writes the figure (map, scale bar, key) as a PNG wider than the map, named after the file and the layer.
    @MainActor func testTheMapFigureIsWritten() async throws {
        let session = OrientationMapSession()
        await session.open(url: Self.sdss).value
        try await waitUntil("the map's colour keys", seconds: 20) { !session.keys.isEmpty }
        let state = MapsRoomState()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("maps-export-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        var reports: [String] = []
        await state.exportMap(from: session, directory: dir) { reports.append($0) }
        XCTAssertEqual(reports, ["Exported ebsd-sdss-ferrite-austenite map IPF-Z.png"])
        let data = try Data(contentsOf: dir.appendingPathComponent("ebsd-sdss-ferrite-austenite map IPF-Z.png"))
        XCTAssertEqual(Array(data.prefix(4)), [0x89, 0x50, 0x4E, 0x47])
        // The figure carries its methods record (#817): the map file by name and grid, the orientation map's method and orix.
        let record = try XCTUnwrap(ExportMethods.record(inPNG: data), "the map PNG carries its methods record")
        XCTAssertEqual(record.room, "maps")
        XCTAssertEqual(record.exportKind, "maps-map-png")
        XCTAssertEqual(record.sources.first?.fileName, "ebsd-sdss-ferrite-austenite.ang")
        XCTAssertEqual(record.sources.first?.kind, "orientation map")
        XCTAssertEqual(record.sources.first?.shape, [session.document?.columns ?? 0, session.document?.rows ?? 0])
        XCTAssertTrue(record.references.contains { $0.name == "orix" }, "\(record.references)")
        XCTAssertEqual(MapsFigure.scale(columns: 117), 6)
        XCTAssertEqual(MapsFigure.niceLength(175.5), 20)
        XCTAssertEqual(MapsFigure.niceLength(1000), 200)
    }

    /// Map SVG… writes the same map as a 90 mm vector figure (#902): the picture first at one pixel per point, the key's text live,
    /// the methods record in its metadata. Red under: the room writing its PNG under an .svg name, or a figure without its record.
    @MainActor func testTheMapIsAVectorFigure() async throws {
        let session = OrientationMapSession()
        await session.open(url: Self.sdss).value
        try await waitUntil("the map's colour keys", seconds: 20) { !session.keys.isEmpty }
        let state = MapsRoomState()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("maps-figure-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        var reports: [String] = []
        await state.exportMap(from: session, format: .svg, directory: dir) { reports.append($0) }
        XCTAssertEqual(reports, ["Exported ebsd-sdss-ferrite-austenite map IPF-Z.svg"])
        let svg = try String(contentsOf: dir.appendingPathComponent("ebsd-sdss-ferrite-austenite map IPF-Z.svg"), encoding: .utf8)
        XCTAssertTrue(svg.hasPrefix("<?xml") || svg.hasPrefix("<svg"), String(svg.prefix(40)))
        XCTAssertTrue(svg.contains("<text"), "the scale bar and the keys' labels are text")
        XCTAssertTrue(svg.contains("maps-map-svg"), "the figure carries its methods record")
        let raster = try XCTUnwrap(session.raster), document = try XCTUnwrap(session.document)
        let input = MapsFigure.MapInput(raster: raster, layer: session.layer, map: document.map, keys: session.keys, display: nil,
                                        fileName: document.fileName)
        let scene = try MapsFigure.scene(input, width: .mm90)
        guard case .raster(let picture, let frame) = try XCTUnwrap(scene.layers.first) else { return XCTFail("the map first") }
        XCTAssertEqual(picture.width, raster.columns, "one pixel per point")
        XCTAssertEqual(frame.width, scene.widthPoints, accuracy: 1e-9)
        XCTAssertGreaterThan(scene.heightPoints, frame.height, "the IPF keys sit below the map")
        // Every label on the page, by a generous width estimate (0.667 em a character): the keys' corner labels are centred on their
        // corners, so the keys are inset. Red under: a key at x = 0, half of "[001]" off the left edge.
        for case .text(let text) in scene.layers {
            let size = text.size ?? scene.style.typeSize, w = 0.667 * size * Double(text.string.count)
            let start = switch text.anchor {
            case .start: text.origin.x
            case .middle: text.origin.x - w / 2
            case .end: text.origin.x - w
            }
            XCTAssertGreaterThanOrEqual(start, 0, text.string)
            XCTAssertLessThanOrEqual(start + w, scene.widthPoints, text.string)
            XCTAssertLessThanOrEqual(text.origin.y, scene.heightPoints, text.string)
        }
    }

    // MARK: - The room key

    /// Maps is the EBSD workspace's last part, after Patterns and Indexing; EBSD is ⌘4, Results ⌘5 (2026-11-10).
    @MainActor func testTheMapsRoomIsTheLastPartOfEBSD() {
        XCTAssertEqual(WorkspaceArea.maps.group, .ebsd)
        XCTAssertEqual(WorkspaceGroup.ebsd.parts.last, .maps)
        XCTAssertEqual(WorkspaceGroup.ebsd.shortcutDigit, "3")
        XCTAssertEqual(WorkspaceArea.maps.title, "Maps")
        XCTAssertEqual(WorkspaceArea.maps.systemImage, "map")
        XCTAssertTrue(LaunchOptions(arguments: ["--demo-ang"]).demoOrientationMap)
        XCTAssertEqual(DemoDocument.orientationMap.room, .maps)
    }
}
