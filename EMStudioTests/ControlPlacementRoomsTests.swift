// Control placement standard in the Results, Image, Diffraction and FFT rooms (2026-10-22): segmented controls that are MacEMUI's full-width `SegmentedPicker` with no leading label, the
// wheel zooming the pictures. Pinned at the source, in the rooms' existing style (`FFTRoomWiringTests.squeezedUI`); ⌘. on the
// Diffraction room's ring fit is held by a behaviour test that runs a fit and stops it, not by a pin.
import XCTest
import TEMCore
import TEMSession
import ShellMetal
@testable import EMStudio

nonisolated final class ControlPlacementRoomsTests: XCTestCase {

    private func ui(_ name: String) throws -> String { try FFTRoomWiringTests.squeezedUI(name) }

    /// Both pictures of the FFT room say their zoom in the footer as the Image room's does (§6), and the badge is the shared one in all
    /// three. Red under: a pane without it, a hand-made badge, the badge given the committed zoom, which stands still while a pinch lives.
    func testTheZoomIsSaidOnEveryPictureTheSameWay() throws {
        for (name, identifier) in [("ImagePane.swift", "image.zoomBadge"), ("FFTSourceImagePane.swift", "fft.source.zoomBadge"),
                                   ("FFTSpectrumImagePane.swift", "fft.spectrum.zoomBadge")] {
            let pane = try ui(name)
            XCTAssertTrue(pane.contains("PictureZoomBadge(zoom: zp.drawZoom, hint: "), name)
            XCTAssertTrue(pane.contains("identifier: \"\(identifier)\")"), name)
            XCTAssertFalse(pane.contains("ZoomPan.badgeText("), "\(name): the words are the shared badge's")
        }
    }

    /// The Image room's tools stand beside its picture and nowhere else, the tool in hand is named above it, and every zoomable picture
    /// has zoom buttons (#1346). Red under: the picker back in the inspector, the strip answering the Image menu's keys, a picture
    /// that only a gesture or the menu zooms.
    func testThePicturesCarryTheirToolsAndZoomButtons() throws {
        let pane = try ui("ImagePane.swift")
        XCTAssertTrue(pane.contains(".modifier(ImagePaneTools(measuring: toolInHand, columns: appState.columnsTakePresses ? item.columns : nil))"))
        XCTAssertTrue(try ui("ColumnOverlay.swift").contains("content.pictureTools(tools, selection: Binding(get: { hand }, set: { take($0) }), answersShortcuts: false)"))
        XCTAssertTrue(pane.contains("PictureToolLine(appState.imageRoomTools.tool.pictureTool)"))
        XCTAssertFalse(try ui("ImageRoomMeasure.swift").contains("SegmentedPicker("), "no second place for the tools")
        for (name, count) in [("ImagePane.swift", 2), ("FFTSourceImagePane.swift", 1), ("FFTSpectrumImagePane.swift", 1), ("MapsRoom.swift", 1),
                              ("PatternsRoom.swift", 2), ("IndexingRoom.swift", 3), ("IndexingCompare.swift", 1)] {
            XCTAssertEqual(try ui(name).components(separatedBy: ".pictureZoomControl(zoomModel)").count - 1, count, name)
        }
    }

    /// Every picture hangs from the top of its pane, a zoomed one keeps its scale when the pane changes size, and all stand on the shared
    /// ground (#1397). Red under: a pane that centres its picture, or whose picture shrinks as the bottom area opens.
    func testPicturesHangFromTheTopAndKeepTheirScale() throws {
        // The databar's strip and the compared pair are aligned as well as the pictures in them.
        for (name, tops, zooms, grounds) in [
            ("ImagePane.swift", 2, 1, 1), ("FFTSourceImagePane.swift", 1, 1, 0), ("FFTSpectrumImagePane.swift", 1, 1, 0), ("FFTRoom.swift", 0, 0, 1),
            ("DiffractionRoom.swift", 1, 0, 1), ("MapsRoom.swift", 1, 1, 1), ("PatternsRoom.swift", 2, 2, 1), ("IndexingRoom.swift", 3, 3, 1),
            ("IndexingCompare.swift", 2, 1, 1), ("EELSRoom.swift", 0, 0, 1),
        ] {
            let source = try ui(name)
            XCTAssertEqual(source.components(separatedBy: "alignment: LayoutPolicy.pictureAlignment)").count - 1, tops, name)
            XCTAssertEqual(source.components(separatedBy: ".zoomKeepsScale(zoomModel, box: box)").count - 1, zooms, name)
            XCTAssertEqual(source.components(separatedBy: ".background(PictureStage(), ignoresSafeAreaEdges: [])").count - 1, grounds, name)
        }
    }

    /// Gray says "picture": the ground stands behind the panes that show one, and a chart, a table or the Detail beside or under it keeps the
    /// window's own. Red under: the transfer function, the histogram of two compared maps, the powder pattern or a map's Detail on the gray.
    func testChartsAndTablesKeepTheWindowsGround() throws {
        let ground = ".background(PictureStage(), ignoresSafeAreaEdges: [])"
        for (name, words) in [
            ("ImagePane.swift", ".padding(8) .clipped() \(ground) } var body: some View { VStack(spacing: 0) { picturePane "),
            ("DiffractionRoom.swift", "DiffractionPatternPanel(item: item, analysis: analysis, view: view, rows: rows) \(ground) }"),
            ("DiffractionSidePane.swift", ".background(pane == .powder ? AnyShapeStyle(.clear) : AnyShapeStyle(PictureStage()), ignoresSafeAreaEdges: [])"),
            ("IndexingCompare.swift", "IndexingCompareMaps(session: session, state: state, dataset: dataset) \(ground) } trailing: { IndexingCompareHistogram("),
            ("MapsRoom.swift", ".modifier(MapsKeyedRoom(session: session, patterns: patterns, keyboard: $keyboard)) \(ground)"),
            ("EELSRoom.swift", "zoom: $state.mapView) \(ground) } bottom: {"),
        ] {
            XCTAssertTrue(try ui(name).contains(words), name)
        }
    }

    /// Every segmented control of the Image room is the full-width `SegmentedPicker`, none a `Picker` in a row; ids kept.
    /// Red under: a `.pickerStyle(.segmented)` back, a leading `InspectorRow` label, an identifier dropped.
    func testImageRoomSegmentedControlsAreSegmentedPickers() throws {
        let particles = try ui("ImageRoomParticles.swift")
        XCTAssertTrue(particles.contains("SegmentedPicker(label: \"Objects\""))
        XCTAssertTrue(particles.contains(".accessibilityIdentifier(\"particles.polarity\")"))
        XCTAssertTrue(particles.contains("SegmentedPicker(label: \"Connectivity\""))
        XCTAssertFalse(particles.contains("InspectorRow(\"Objects\")") || particles.contains("InspectorRow(\"Connectivity\")"), "no leading label")
        for name in ["ImageRoomMeasure.swift", "ImageRoomParticles.swift", "DiffractionRoomInspector.swift"] {
            XCTAssertFalse(try ui(name).contains(".pickerStyle(.segmented)"), "\(name): a segmented control is a SegmentedPicker")
        }
    }

    /// The Diffraction room's tools stand beside its pattern and nowhere else, named in the line above it, and the pattern has zoom
    /// buttons (#1346). Red under: the picker back in the inspector, the strip off the pattern, a pattern only a gesture zooms.
    func testDiffractionToolsStandBesideThePattern() throws {
        let room = try ui("DiffractionRoom.swift")
        XCTAssertTrue(room.contains(".pictureTools(tools, selection: Binding(get: { view.tool }, set: { view.tool = $0 }))"))
        XCTAssertTrue(room.contains("toolLine: tool.flatMap { plan.toolLine($0) }"))
        XCTAssertTrue(room.contains(".pictureZoomControl(model)"))
        let source = try ui("DiffractionRoomInspector.swift")
        XCTAssertFalse(source.contains("InspectorSection(\"Tools\")") || source.contains("diffraction.tool"), "no second place for the tools")
        let display = try XCTUnwrap(source.components(separatedBy: "private struct DiffractionDisplaySection").last)
        XCTAssertFalse(display.contains("Tool"), "Display no longer holds the tool")
    }

    /// The Diffraction room's sections read Calibration · Display · Phases · Index · Holder · Simulation · Crystal View · Precipitate · Powder · Rings (Centre above Calibration, which it
    /// feeds; a Simulation document's Microscope in their place and its Orientation in Index's, #907), its Display is the image rooms' one section with the log switch, and the zoom buttons are gone (§2, §5, §6).
    /// Red under: Display back after Rings, a hand-made Display, the View row of small buttons back.
    @MainActor func testDiffractionDisplayIsTheImageRoomsSectionAndSecond() throws {
        let source = try ui("DiffractionRoomInspector.swift")
        // The order is the part's (#1044, `DiffractionPart.mainSections`, then those behind More Settings, #1345, from `DiffractionSections`, #1043).
        XCTAssertTrue(source.contains("ForEach(DiffractionPart.mainSections(part, kind: kind), id: \\.self) { section in self.section(section, kind: kind, part: part, analysis: analysis, view: view) } if !more.isEmpty {"))
        XCTAssertEqual(Array(DiffractionSections.order(.measured).prefix(4)), [.centre, .calibration, .display, .phases])
        XCTAssertTrue(source.contains("ImageRoomDisplaySection(presentation: view.presentation, colormapID: \"diffraction.colormap\", logID: \"diffraction.log\", log: Binding(get: { view.useLog }, set: { view.useLog = $0 }), isRender: isRender, startsExpanded: startsExpanded)"))
        XCTAssertFalse(source.contains("InspectorRow(\"View\")") || source.contains(".controlSize(.small)"))
        let display = try ui("ImageRoomDisplay.swift")
        XCTAssertTrue(display.contains(".accessibilityIdentifier(logID)") && display.contains(".accessibilityIdentifier(colormapID)"))
        XCTAssertEqual(DiffractionViewState().presentation.colormap, .gray, "a pattern reads in gray by default, as every picture of intensity")
    }

    /// The pattern zooms with the wheel about its centre, shows a badge off 1×, draws through its own presentation, and has no Stop in its
    /// header: the fit runs in the infobar (§1, §6, §7), and ⌘. stops it (`testCommandPeriodEndsTheRingFitInTheDiffractionRoom`). Red
    /// under: the wheel unwired, the colormap hard-wired, the Stop back.
    func testDiffractionPaneZoomsReadsOutAndRunsInTheInfobar() throws {
        let pane = try ui("DiffractionRoom.swift")
        XCTAssertTrue(pane.contains(".onScrollWheel { event in guard event.delta != 0 else { return } view.zoom(by: Double(ScrollZoom.factor(delta: event.delta, isPrecise: event.isPrecise)), image: image) }"))
        XCTAssertTrue(pane.contains("PictureZoomBadge(zoom: zoom(half: half),") && pane.contains("identifier: \"diffraction.zoomBadge\")"))
        XCTAssertTrue(pane.contains("func zoom(half: Double) -> CGFloat { CGFloat(view.fitHalfSide(for: image) / half) }"), "against the whole pattern")
        XCTAssertTrue(pane.contains("colormap: display.colormap, displayLo: display.displayFractions.low"))
        XCTAssertFalse(pane.contains("diffraction.stop") || pane.contains("colormap: .viridis"))
        XCTAssertTrue(pane.contains("appState.diffractionRoom.readout = DiffractionReadoutText.text("))
        XCTAssertTrue(try ui("WorkspaceView.swift").contains("case .diffraction: appState.diffractionRoom.readout"))
        XCTAssertTrue(try ui("WorkspaceView.swift").contains("InfobarRunReadout(operation: \"Ring fit\""))
        XCTAssertTrue(InfobarRunPolicy.showsFit(area: .diffraction, fitting: true))
        XCTAssertFalse(InfobarRunPolicy.showsFit(area: .diffraction, fitting: false))
        XCTAssertFalse(InfobarRunPolicy.showsFit(area: .image, fitting: true))
    }

    /// With the Diffraction room shown, ⌘. reaches the selected pattern's ring fit: the item is on and reads "Stop", it ends the fit,
    /// and the stopped fit lands no ring. Red under: the `.diffraction` case of `RoomPrimaryAction.stopActive` dropped (the fit runs
    /// on and lands its ring), or that room's case of `canStop(room:)` answering false (⌘. off while the fit runs).
    @MainActor func testCommandPeriodEndsTheRingFitInTheDiffractionRoom() async throws {
        let state = AppState(launch: LaunchOptions(arguments: []))
        await state.openDemo(.diffraction)?.value
        state.navigation.workspaceArea = .diffraction
        let analysis = try XCTUnwrap(state.openItems.selected?.diffraction, "the demo pattern is open and selected")
        let image = DemoDocuments.diffractionPattern()
        analysis.bind(image)
        XCTAssertFalse(RoomPrimaryAction.canStop(state), "nothing runs")

        let fit = try XCTUnwrap(analysis.fitRing(image: image, inner: 29, outer: 37), "the Au {111} annulus starts a fit")
        XCTAssertTrue(analysis.isFitting)
        XCTAssertTrue(RoomPrimaryAction.canStop(state), "⌘. reaches the ring fit")
        XCTAssertEqual(RoomPrimaryAction.stopTitle(state), "Stop")
        RoomPrimaryAction.stopActive(state)
        XCTAssertFalse(analysis.isFitting, "⌘. ends the ring fit")
        XCTAssertFalse(RoomPrimaryAction.canStop(state))
        await fit.value
        XCTAssertTrue(analysis.rings.isEmpty, "a stopped fit lands no ring")
    }

    /// The pattern's readout: the pixel, then R, q and d once there is a centre and a scale (§7). Red under: q from the wrong radius, d not 1/q.
    func testDiffractionReadoutText() {
        XCTAssertEqual(DiffractionReadoutText.text(column: 290.2, row: 255.6, centre: nil, calibration: nil), "x 290, y 256")
        let calibration = DiffractionCalibration(source: .typed, deltaQ: 0.0125, ring: nil)
        let text = DiffractionReadoutText.text(column: 296, row: 256, centre: DiffractionCentre(row: 256, column: 256, source: .typed), calibration: calibration)
        XCTAssertEqual(text, "x 296, y 256 \u{00B7} R \(Num.fixed(40, 1)) px \u{00B7} q \(Num.fixed(0.5, 4)) \u{00C5}\u{207B}\u{00B9} \u{00B7} d \(Num.fixed(2, 3)) \u{00C5}")
    }

    /// The image and both FFT panes zoom with the wheel through MacEMUI's bounded `zoomPanWheel`, next to `zoomPan`.
    /// Red under: a pane without the wheel, or an application-wide monitor.
    func testThePicturesTakeTheWheel() throws {
        for name in ["ImagePane.swift", "FFTSourceImagePane.swift", "FFTSpectrumImagePane.swift"] {
            XCTAssertTrue(try ui(name).range(of: #"\.zoomPan\(zoomModel, box: box(, onHover: \{[^}]*\})?\) \.zoomPanWheel\(zoomModel, box: box\)"#, options: .regularExpression) != nil, name)
            XCTAssertFalse(try ui(name).contains("addLocalMonitorForEvents"), name)
        }
    }

    /// The Image room's cursor readout is the pixel under the pointer and its raw value, nil off the pixels (§7).
    /// Red under: the display range read instead of the file's value, rows and columns swapped, an edge pixel refused.
    func testImageReadoutIsThePixelAndItsRawValue() {
        let image = CalibratedImage(width: 3, height: 2, pixels: [0, 1, 2, 30, 40, 9744], x: nil, y: nil,
                                    fileName: "t", source: "t", voltage: nil)
        XCTAssertEqual(ImageReadout.text(image, at: ImagePoint(x: 2.2, y: 0.9)), "x 2, y 1 \u{00B7} 9744")
        XCTAssertEqual(ImageReadout.text(image, at: ImagePoint(x: -0.4, y: -0.4)), "x 0, y 0 \u{00B7} 0")
        XCTAssertNil(ImageReadout.text(image, at: ImagePoint(x: 3.0, y: 0)))
        XCTAssertNil(ImageReadout.text(image, at: ImagePoint(x: 0, y: -0.6)))
    }

    /// The Image room puts its readout in the status line, draws no crosshair, shows the zoom badge, and answers View > Zoom (§6, §7).
    /// Red under: the hover not wired, the badge slot empty, the pane not a zoom command target, the app without ZoomCommands.
    func testImagePaneReadoutBadgeAndZoomCommands() throws {
        let pane = try ui("ImagePane.swift")
        XCTAssertTrue(pane.contains(".zoomPan(zoomModel, box: box, onHover: { phase in hovered(phase, box: box) }) .zoomPanWheel(zoomModel, box: box) .zoomCommandTarget(zoomModel, isTarget: true)"))
        XCTAssertTrue(pane.contains("appState.imageRoomTools.readout = ImageReadout.text(image, at: geometry.imagePoint(atPanePoint: p), particles:"))
        XCTAssertTrue(pane.contains("if appState.imageRoomStep == .columns { ColumnColourKey(analysis: item.columns) } zoomBadge") && pane.contains("identifier: \"image.zoomBadge\")"))
        XCTAssertFalse(pane.contains("Crosshair"), "no crosshair over the picture")
        XCTAssertTrue(try ui("WorkspaceView.swift").contains("case .image: appState.imageRoomTools.readout"))
        let app = URL(fileURLWithPath: #filePath).resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("EMStudio/App/EMStudioApp.swift")
        XCTAssertTrue(try String(contentsOf: app, encoding: .utf8).contains("ZoomCommands()"))
    }

    /// The EDS room's region tools and Pin Region are in the Workspace menu on ⌃⌘0…4 while that room shows a spectrum image (as
    /// mac4DSTEM's Analysis menu), and the Image room's ⌃⌘1…4 measuring tools are listed only while the Image room is shown, so no
    /// key is in the menu bar twice (macTEM#317). Red under: the EDS tools reachable only by the pointer; the Image tools listed in
    /// every room, which would share ⌃⌘1…4 with the EDS tools.
    func testTheEDSRegionToolsHaveKeysThatNoOtherItemShares() throws {
        let root = URL(fileURLWithPath: #filePath).resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent()
        let app = try String(contentsOf: root.appendingPathComponent("EMStudio/App/EMStudioApp.swift"), encoding: .utf8)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let eds = "if let appState, appState.navigation.workspaceArea == .edx, appState.edx.hasImage {"
        XCTAssertTrue(app.contains(eds))
        let edsBlock = try XCTUnwrap(app.components(separatedBy: eds).last)
        for (title, key) in [("Select Tool", "0"), ("Rectangle Region Tool", "1"), ("Ellipse Region Tool", "2"),
                             ("Polygon Region Tool", "3"), ("Line Tool", "4")] {
            XCTAssertTrue(edsBlock.contains("Button(\"\(title)\")"), title)
            XCTAssertTrue(edsBlock.contains(".keyboardShortcut(\"\(key)\", modifiers: [.command, .control])"), title)
        }
        XCTAssertTrue(edsBlock.contains("Button(\"Pin Region\") { appState.edx.pinRegion() } .disabled(appState.edx.selectedPin != nil)"))
        // The Image menu is never empty: its tools are always listed, but carry ⌃⌘1…4 and are enabled only in the Image room.
        XCTAssertTrue(app.contains("let inImageRoom = appState?.navigation.workspaceArea == .image && appState?.columnsTakePresses != true "
                                   + "ForEach(ImageRoomTools.Tool.allCases)"))
        XCTAssertTrue(app.contains(".keyboardShortcut(inImageRoom ? KeyboardShortcut(KeyEquivalent(tool.shortcutDigit), "
                                   + "modifiers: [.command, .control]) : nil) .disabled(!inImageRoom || appState?.hasImage != true)"),
                      "the Image room's tools take their keys only while that room is shown")
        // Every ⌃⌘ digit stands in one of the two room blocks: the Image tools' one line and the EDS room's five (⌃⌘S and ⌃⌘L are the
        // sidebar's and Output's, letters).
        XCTAssertEqual(app.components(separatedBy: "modifiers: [.command, .control])").count - 1, 8)
    }
}
