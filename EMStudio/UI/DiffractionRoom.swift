//
//  DiffractionRoom.swift
//  Role: the Diffraction room's centre: the pattern (log display), the centre, the
//        annulus being dragged, the fitted rings and the clicked spots drawn over it, and the room's tables (the readout, the spots),
//        which are tabs of the shell's bottom area (`DiffractionTablePane`, #1094, #1112). The selected file
//        is the pattern; the state is `DiffractionAnalysis` (TEMSession, `OpenItem.diffraction`), every number DiffractoKit's.
//
//        The centre is the shell's (`WorkspaceCentre`, EMSuiteUI): the side pane of the part (the crystal, the zone-axis map, the
//        powder pattern) beside the pattern with one divider the person drags, or the pattern alone, and each is a `CentrePanel`, the
//        frame's one panel header. Ring, Spot and Tilt are a strip beside the pattern (#1346, `DiffractionPatternTools`). The pattern's header
//        names the picture, keys the marks, reads Δq and names the tool in hand, as far as it is wide (`DiffractionHeaderPlan`), and holds the
//        hand-set orientation and the figure handle at its right; Index's answer is the line's above the panes.
//        Pure SwiftUI. Zoom (control placement §6): the wheel and a pinch zoom about the pattern's centre, a double-click (Ring tool) fits again,
//        and the zoom buttons on the pattern and View > Zoom In, Zoom Out and Zoom to Fit (⌘+, ⌘−, ⌘0) do the same (`DiffractionZoomCommands`);
//        the view stays centred on the pattern, so there is no pan, and the drag belongs to the Ring tool. The R · q · d under the pointer is the
//        status line's (§7); a fit in flight is the infobar's, with Stop (WorkspaceView). Not here yet (open-items): Find Spots, the predicted
//        rings, the centre handle drag.
//
//  The annulus is a drag in the Ring tool: press at the inner radius, release at the outer (or the reverse); the fields in the inspector
//  type it. A click in the Spot tool measures a spot. Gesture-rate values (the drag, the pointer) are `@State` here and never touch the
//  owner until the gesture ends.
//
//  The click's keyboard and VoiceOver twin (macTEM#262, macEM#509, #510): in the Spot tool, an element of its own at a cursor
//  (`MarkCursor`, shared with the Image room's marks) with "Place point at centre", the coarse and the one-pixel "Move point …" and
//  "Add spot here", which makes the click's own `addSpot` call on the cursor's pixel (`SpotCursorActions`); the keys are ⌥ and an
//  arrow (⌥⇧ the coarse step) and Return (`DiffractionKeyedPane`, App/PaneKeys.swift). The cursor starts at the pattern's centre,
//  where the view is centred, and is spoken as the status line reads the pointer's pixel (R, q and d). Once moved it is drawn and
//  the status line reads its pixel, until the pointer moves over the pattern. It takes no hits.
//

import ShellControls
import ShellLayout
import ShellMetal
import ShellSpectroscopy
import ShellUndo
import SwiftUI
import ImagoCore
import TEMCore
import TEMSession
import DiffractoCore
import DiffractoGeometry

struct DiffractionRoom: View {
    let item: OpenItem
    @Environment(AppState.self) private var appState
    /// The part the window showed, restored with the scene (#1044).
    @SceneStorage("diffraction.part") private var storedPart = ""
    /// Read from the item, never stored: SwiftUI keeps a view's closures (hover, gestures, commands) after the view is gone, and a stored
    /// image kept its pixels alive after its tab closed (macTEM#574, `ImagePane.image`).
    private var image: CalibratedImage { item.session.image ?? ImagePane.blankImage }

    /// The pattern's display is built again for another item, a Log switch, or new pixels (`ImageSession.generation`: a frame, a CBED
    /// pattern at another thickness, #1003), whatever their size.
    private struct DisplayKey: Equatable {
        var id: OpenItem.ID
        var log: Bool
        // periphery:ignore - read by the synthesized ==
        var generation: Int
    }

    var body: some View {
        // The root reads only what a change of the RESULTS (or the log toggle) must redraw: the pointer, the zoom and the annulus drag live in
        // the leaf views that draw them, so a mouse move re-evaluates one small view and nothing above it.
        let analysis = item.diffraction
        let view = item.diffractionView
        let rows = analysis.figureReadout(image: image)
        // The part shown (#1044) decides the pane beside the pattern and the tables in the bottom area; the pattern itself, its zoom,
        // selection and overlays, are the same in every part.
        let part = appState.diffractionPart
        // The pane beside the pattern, by the part (#921, #1044): the crystal down the same beam in Index and Simulate (#790; one
        // orientation drives both; it appears once simulated spots are drawn and View > Hide Crystal hides it, #789), the zone-axis
        // map in Tilt Plan (#814), the powder pattern in Powder (#810); none, and the pattern alone fills the centre, in Calibrate and
        // Thickness. The centre is the shell's (#1094): the divider's place is the window's (scene storage under the key the split
        // had, which held the side pane's share too, so a place dragged in an earlier version is kept), the pane takes a third and
        // the pattern, the data, two thirds until the person drags it (#1046, `DiffractionCrystalSplit`), and a double click on the
        // divider puts it back there.
        Group {
            if DiffractionSidePaneView.shown(part: part, view: view, analysis: analysis) == .zoneAxisMap {
                // The Tilt Plan's map is the job there: more than half the centre, with a divider place of its own (#1351).
                WorkspaceCentre(storageKey: DiffractionTiltPlanSplit.storageKey, defaultFraction: DiffractionTiltPlanSplit.defaultMapFraction,
                                resizeLabel: "Resize the zone-axis map and the pattern", leadingName: DiffractionPaneWords.title(.zoneAxisMap)) {
                    DiffractionSidePaneView(item: item, analysis: analysis, view: view, pane: .zoneAxisMap)
                } trailing: {
                    patternPanel(analysis: analysis, view: view, rows: rows)
                }
            } else if let pane = DiffractionSidePaneView.shown(part: part, view: view, analysis: analysis) {
                WorkspaceCentre(storageKey: DiffractionCrystalSplit.storageKey, defaultFraction: DiffractionCrystalSplit.defaultCrystalFraction,
                                resizeLabel: "Resize the side pane and the pattern", leadingName: DiffractionPaneWords.title(pane)) {
                    DiffractionSidePaneView(item: item, analysis: analysis, view: view, pane: pane)
                } trailing: {
                    patternPanel(analysis: analysis, view: view, rows: rows)
                }
            } else {
                WorkspaceCentre {
                    patternPanel(analysis: analysis, view: view, rows: rows)
                }
            }
        }
        // A computed pattern's centre is known; only a measured one is looked for (#1350). Here, not in the inspector, which may be hidden or
        // on its Info tab.
        // `made`'s edits count: a turned square is another picture of the same size.
        .task(id: item.session.image.map { [item.id.uuidString, "\($0.width)", "\($0.height)", "\(item.made == nil ? 0 : item.session.generation)"] }) {
            guard let image = item.session.image, DiffractionSections.kind(of: item.url) == .measured,
                  DiffractionSections.notAPattern(item.url) == nil else { return }
            item.diffraction.bind(image)
            item.diffraction.findCentreOnOpen(image)
        }
        // The part: the scene's when the window comes back, else the one the document opens on; another document opens on its own.
        // The part's tables are the bottom area's tabs (`WorkspaceView`): the table the strip under the pattern showed is selected the
        // first time a part asks for it, once the part is settled, and the person's choice of tab rules after that (`DiffractionRoomState.offer`).
        .onAppear {
            appState.settleDiffractionPart(restored: DiffractionPart(rawValue: storedPart))
            offerTable()
        }
        .onChange(of: Self.openingTable(part, of: item)) { offerTable() }
        .onChange(of: item.id) { appState.settleDiffractionPart(restored: nil) }
        .onChange(of: part) { storedPart = part.rawValue }
        // The pattern is shown by its owner (the bind, the extent and the canvas, off the main actor); a quick Log toggle or another
        // file cancels the pass in flight.
        .task(id: DisplayKey(id: item.id, log: view.useLog, generation: item.session.generation)) {
            await view.show(image: image, generation: item.session.generation, analysis: analysis)
        }
        // A Simulation document's Dynamical spots follow the crystal and the beam in every step (#1311): the run is the room's, not
        // that of a section only one step lists.
        .task(id: DemoDocuments.isSimulation(item.url) ? item.dynamicalRunKey : nil) {
            let model = item.multislice
            guard DemoDocuments.isSimulation(item.url), model.isDynamical, model.atomModel == nil else { return }
            model.adoptVoltage(kV: item.diffraction.typedBeamKV)
            await model.updateExitWaves(crystal: item.diffraction.simulatedPhase, zoneAxis: item.diffraction.simulation.zoneAxis)
            appState.refreshHRTEMImage(of: item)
        }
        // The ring or spot just added is the selected row.
        .onChange(of: analysis.lastAdded) { if let id = analysis.lastAdded { view.selection = id } }
        // One that an undo took away is not.
        .onChange(of: Self.markIDs(analysis)) { _, ids in
            if let id = view.selection, !ids.contains(id) { view.selection = nil }
        }
        // The room's display canvas (the pattern, log or linear, 4 B/px) goes when the room does; the task above builds it again on
        // return, keeping the window. 12 Nov: the room held 1.4 GB more than the Image room on the 187 MP alite image for as long as it was open.
        .onDisappear { view.presentation.releaseCanvas() }
        // The Add Phase sheet is the room's (#788): Add Phase… in the Phases section or on the empty state, and New Simulation.
        .modifier(DiffractionAddPhaseSheet(item: item))
    }
}

extension DiffractionRoom {
    private static func markIDs(_ analysis: DiffractionAnalysis) -> [UUID] {
        let rings = analysis.rings.map(\.id), spots = analysis.spots.map(\.id)
        return rings + spots
    }

    /// The table `part` has something to show in: the spots of a Simulation document with a phase, or Index's once it answers; Powder's
    /// peaks once there is a phase; else the readout once a ring or a spot is on the pattern.
    private static func openingTable(_ part: DiffractionPart, of item: OpenItem) -> DiffractionTable? {
        let analysis = item.diffraction
        let hasPhase = !SimulationEmptyState.isShown(for: item)
        return DiffractionPart.openingTable(part, hasMarks: !analysis.rings.isEmpty || !analysis.spots.isEmpty,
                                            hasSpots: DemoDocuments.isSimulation(item.url) ? hasPhase : analysis.indexOutcome != nil,
                                            hasPhase: hasPhase)
    }

    /// Selects the part's opening table in the bottom area if the window has not selected it on its own before.
    private func offerTable() {
        appState.diffractionRoom.offer(Self.openingTable(appState.diffractionPart, of: item), in: appState.navigation.panels)
    }

    private func patternPanel(analysis: DiffractionAnalysis, view: DiffractionViewState, rows: [DiffractionReadoutRow]) -> some View {
        DiffractionPatternPanel(item: item, analysis: analysis, view: view, rows: rows)
            .background(PictureStage(), ignoresSafeAreaEdges: [])
    }
}

// MARK: - The pattern's panel

/// The pattern in the frame's panel. Its header names the picture (the file stands in the tab and the window's title), keys the marks, reads
/// Δq and names the tool in hand, as far as the panel is wide (`DiffractionHeaderPlan`); the figure handle is at its right. Index's answer
/// is the line's above the panes.
private struct DiffractionPatternPanel: View {
    let item: OpenItem
    /// Read from the item, never stored: SwiftUI keeps a view's closures (hover, gestures, commands) after the view is gone, and a stored
    /// image kept its pixels alive after its tab closed (macTEM#574, `ImagePane.image`).
    private var image: CalibratedImage { item.session.image ?? ImagePane.blankImage }
    let analysis: DiffractionAnalysis
    let view: DiffractionViewState
    let rows: [DiffractionReadoutRow]
    /// The panel's width; until it is laid out there is room for everything.
    @State private var width = CGFloat.infinity

    var body: some View {
        let tools = DiffractionPatternTools.shown(for: item)
        let tool = tools.first { $0.id == view.tool }
        let simulated = (try? item.simulatedSpots(image: image)?.get()) ?? []
        let entries = DiffractionLegend.entries(
            overlayShown: !simulated.isEmpty, phase: analysis.crystal.name,
            hasFound: analysis.spots.contains { $0.row != nil && $0.column != nil },
            hasUnexplained: analysis.indexSpotRows.contains { $0.hkl == nil }, hasDoubleDiffraction: simulated.contains(where: \.isDoubleDiffraction))
        // The drawn orientation's nearest zone axis once it was tilted, turned or flipped by hand, or while no Index answer is shown (#787):
        // "Al · 2.1° from [001] · set by hand".
        let place: String? = if !SimulationEmptyState.isShown(for: item), let line = analysis.orientationHeaderLine(locale: .autoupdatingCurrent) { line } else { nil }
        let plan = DiffractionHeaderPlan(width: width, entries: entries, place: place, scale: DiffractionHeaderText.scale(analysis.calibration(for: image)),
                                         tool: tool.map { ($0.name, $0.disabledReason ?? $0.instruction) })
        CentrePanel(title: "Pattern", toolLine: tool.flatMap { plan.toolLine($0) }) {
            DiffractionPatternPane(item: item, analysis: analysis, view: view, rows: rows, key: plan.keyOnPicture)
                .modifier(DiffractionZoomCommands(item: item, view: view))
                // The tools stand beside the pattern, never on it (#1346), in every part: a drag or a click on it always does what the
                // tool in hand does. No menu lists them, so the strip answers their keys.
                .pictureTools(tools, selection: Binding(get: { view.tool }, set: { view.tool = $0 }))
                // A tool the pattern does not offer (the Ring on a computed one) gives way to its first.
                .onChange(of: item.id, initial: true) { DiffractionPatternTools.settle(view, url: item.url) }
        } controls: {
            DiffractionHeaderFacts(place: place, plan: plan)
        } readout: {
            DiffractionHeaderScale(item: item, analysis: analysis, entries: entries, plan: plan)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
}

extension DiffractionHeaderPlan {
    /// The line of the tool in hand as far as it fits, nil where not even its name does: the strip beside the pattern shows it too.
    @MainActor
    fileprivate func toolLine<ID>(_ tool: PictureTool<ID>) -> PictureToolLine? {
        switch self.tool {
        case .withHint: PictureToolLine(tool)
        case .nameOnly: PictureToolLine(name: tool.name, instruction: "")
        case .hidden: nil
        }
    }
}

/// The pattern panel's readout slot (`CentrePanel`): the key of the marks and Δq, as `DiffractionHeaderPlan` says. The panel sets it in the
/// caption, secondary, on one line. Both elements are there also when they show nothing, so VoiceOver and the journeys always reach the
/// scale and the key in full.
private struct DiffractionHeaderScale: View {
    let item: OpenItem
    /// Read from the item, never stored (macTEM#574, `ImagePane.image`).
    private var image: CalibratedImage { item.session.image ?? ImagePane.blankImage }
    let analysis: DiffractionAnalysis
    let entries: [DiffractionLegend.Entry]
    let plan: DiffractionHeaderPlan

    var body: some View {
        let calibration = analysis.calibration(for: image)
        // The beam energy and where the scale came from are the inspector's; the whole line is the tooltip's and VoiceOver's.
        let whole = DiffractionHeaderText.levels(width: image.width, height: image.height, volts: analysis.volts(for: image),
                                                 voltsFromFile: image.voltage != nil, calibration: calibration).first ?? ""
        HStack(spacing: plan.showsScale ? DiffractionHeaderPlan.gap : 0) {
            if !entries.isEmpty, plan.keyOnPicture.isEmpty { DiffractionMarkKey(entries: entries, shown: plan.key) }
            Text(plan.showsScale ? DiffractionHeaderText.scale(calibration) : "").lineLimit(1).fixedSize()
                .help(whole)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(whole)
                .accessibilityIdentifier("diffraction.scale")
                .accessibilityValue(DiffractionValueFormat.scale(calibration?.deltaQ))
        }
    }
}

/// The pattern panel's right end (`CentrePanel`'s controls): the orientation set by hand, where the panel has room for it, and the figure
/// handle.
private struct DiffractionHeaderFacts: View {
    @Environment(AppState.self) private var appState
    let place: String?
    let plan: DiffractionHeaderPlan

    var body: some View {
        HStack(spacing: 8) {
            if let place {
                Text(plan.showsPlace ? place : "")
                    .font(.callout.monospacedDigit()).lineLimit(1).fixedSize()
                    .help(place)
                    .accessibilityElement(children: .ignore)
                    .accessibilityIdentifier("diffraction.simulation.place")
                    .accessibilityLabel("Simulated orientation")
                    .accessibilityValue(place)
            }
            // The figure handle (#823): dragged out, the figure as a PDF file; the pattern's own drags are the Ring tool's annulus.
            Image(systemName: "photo.on.rectangle")
                .foregroundStyle(.secondary)
                .onDrag { ExportPanels.diffractionFigureDrag(appState: appState) }
                .help("Drag the figure out as a PDF file; Edit > Copy Figure puts it on the clipboard")
                .accessibilityLabel("Figure")
                .accessibilityIdentifier("diffraction.figureDrag")
                .accessibilityAction(named: "Copy Figure") { ExportPanels.copyDiffractionFigure(appState: appState) }
        }
    }
}

/// The key of the marks on the pattern (#1045): each mark as the pattern draws it beside its word, while predicted spots are drawn. It shows
/// the entries the header has room for (`DiffractionHeaderPlan`), never half words; the tooltip and VoiceOver have them all, in full.
private struct DiffractionMarkKey: View {
    let entries: [DiffractionLegend.Entry]
    let shown: [DiffractionLegend.Entry]

    var body: some View {
        HStack(spacing: DiffractionHeaderPlan.entrySpacing) {
            ForEach(shown, id: \.spoken) { entry in
                HStack(spacing: DiffractionHeaderPlan.markSpacing) {
                    DiffractionMarkSample(entry: entry)
                    Text(entry.text).lineLimit(1).fixedSize()
                }
            }
        }
        .help(DiffractionLegend.spoken(entries))
        .modifier(MarkKeyAccessibility(entries: entries))
    }
}

/// A mark as the pattern draws it, beside its word in the key: the suite's, or the hollow dot of a spot that double diffraction adds.
private struct DiffractionMarkSample: View {
    let entry: DiffractionLegend.Entry

    var body: some View {
        if entry.isHollow {
            Canvas { context, size in
                context.drawHollowDots([SizedMark(point: CGPoint(x: size.width / 2, y: size.height / 2), radius: 3.4)], increasedContrast: false)
            }
            .frame(width: DiffractionHeaderPlan.keyMark, height: DiffractionHeaderPlan.keyMark)
            .pictureMarks()
            .accessibilityHidden(true)
        } else {
            SpotMarkSample(entry.mark)
        }
    }
}

/// The key on the picture, on the suite's plate, where the header has no room for it.
private struct DiffractionKeyPlate: View {
    let entries: [DiffractionLegend.Entry]

    var body: some View {
        PictureKey {
            ForEach(entries, id: \.spoken) { entry in
                PictureKeyRow(entry.text) { DiffractionMarkSample(entry: entry) }
            }
        }
        .fixedSize()
        .allowsHitTesting(false)
        .modifier(MarkKeyAccessibility(entries: entries))
    }
}

/// The key as one element, wherever it stands.
private struct MarkKeyAccessibility: ViewModifier {
    let entries: [DiffractionLegend.Entry]

    func body(content: Content) -> some View {
        content
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Marks on the pattern")
            .accessibilityValue(DiffractionLegend.spoken(entries))
            .accessibilityIdentifier("diffraction.markKey")
    }
}

/// The words of the pattern's scale: Δq for the header, and the whole line of its tooltip and VoiceOver.
nonisolated enum DiffractionHeaderText {
    /// The scale in the header, in few words; where it came from is in the inspector.
    static func scale(_ calibration: DiffractionCalibration?) -> String {
        calibration.map { "Δq \(Num.fixed($0.deltaQ, 5)) Å⁻¹/px" } ?? "no scale yet"
    }

    /// The whole line first, then the ring's camera length, the "(file)" mark, the pixel size and Δq left out in that order (#1090).
    static func levels(width: Int, height: Int, volts: Double?, voltsFromFile: Bool, calibration: DiffractionCalibration?) -> [String] {
        func line(lengths: Bool, fileMark: Bool, size: Bool, deltaQ: Bool) -> String {
            var parts: [String] = []
            if size { parts.append("\(width) × \(height) px") }
            if let volts { parts.append("\(Num.sig(volts / 1000, 4)) kV\(fileMark && voltsFromFile ? " (file)" : "")") }
            if let calibration {
                parts.append("scale: \(calibration.sourceText)")
                if deltaQ { parts.append("Δq \(Num.fixed(calibration.deltaQ, 5)) Å⁻¹/px") }
                if lengths, let l = calibration.ring?.lengthPixels { parts.append("L \(Num.fixed(l, 0)) px") }
                if lengths, let mm = calibration.ring?.lengthMillimetres { parts.append("L \(Num.fixed(mm, 0)) mm") }
            } else {
                parts.append("no scale yet")
            }
            return parts.joined(separator: " · ")
        }
        let all = [line(lengths: true, fileMark: true, size: true, deltaQ: true),
                   line(lengths: false, fileMark: true, size: true, deltaQ: true),
                   line(lengths: false, fileMark: false, size: true, deltaQ: true),
                   line(lengths: false, fileMark: false, size: false, deltaQ: true),
                   line(lengths: false, fileMark: false, size: false, deltaQ: false)]
        return all.reduce(into: [String]()) { out, l in if out.last != l { out.append(l) } }
    }
}

// MARK: - The pattern

/// How the pattern is laid in its box: the image fills the box at `scale` points per pixel, then is magnified `zoom` times about the box
/// centre and moved so the pattern centre sits at the box centre. One map for the picture, the overlays and the gestures.
private nonisolated struct DiffractionLayout {
    let box: CGSize
    let width: Int
    let height: Int
    let centre: DiffractionCentre
    let halfSide: Double

    var scaleX: CGFloat { box.width / CGFloat(width) }
    var scaleY: CGFloat { box.height / CGFloat(height) }
    /// Box points per image point: the image's own half-side over the half-side wanted.
    var zoom: CGFloat { CGFloat(Double(min(width, height)) / 2 / halfSide) }
    private var middle: CGPoint { CGPoint(x: box.width / 2, y: box.height / 2) }
    private var unzoomedCentre: CGPoint { CGPoint(x: (centre.column + 0.5) * scaleX, y: (centre.row + 0.5) * scaleY) }
    var offset: CGSize { CGSize(width: (middle.x - unzoomedCentre.x) * zoom, height: (middle.y - unzoomedCentre.y) * zoom) }

    /// The point of a (column, row) pixel in the box.
    func point(column: Double, row: Double) -> CGPoint {
        let p = CGPoint(x: (column + 0.5) * scaleX, y: (row + 0.5) * scaleY)
        return CGPoint(x: middle.x + (p.x - middle.x) * zoom + offset.width, y: middle.y + (p.y - middle.y) * zoom + offset.height)
    }

    /// The (column, row) under a point of the box.
    func pixel(at p: CGPoint) -> (column: Double, row: Double) {
        let ux = (p.x - offset.width - middle.x) / zoom + middle.x, uy = (p.y - offset.height - middle.y) / zoom + middle.y
        return (Double(ux / scaleX) - 0.5, Double(uy / scaleY) - 0.5)
    }

    /// Box points per pixel after the zoom (x).
    var pointsPerPixel: CGFloat { scaleX * zoom }
}

private struct DiffractionPatternPane: View {
    let item: OpenItem
    /// Read from the item, never stored: SwiftUI keeps a view's closures (hover, gestures, commands) after the view is gone, and a stored
    /// image kept its pixels alive after its tab closed (macTEM#574, `ImagePane.image`).
    private var image: CalibratedImage { item.session.image ?? ImagePane.blankImage }
    let analysis: DiffractionAnalysis
    let view: DiffractionViewState
    let rows: [DiffractionReadoutRow]
    /// The marks' key where it stands on the picture; empty while the header has it.
    let key: [DiffractionLegend.Entry]
    @Environment(AppState.self) private var appState
    @AppStorage(LaueZoneSettings.circlesKey) private var showsLaueZoneCircles = LaueZoneSettings.circlesDefault
    @Environment(\.undoManager) private var undoManager
    /// A drag on the pattern is going on; false again also when the system ends it, which `onEnded` is not told.
    @GestureState private var isDragging = false
    @State private var drag: (start: CGPoint, end: CGPoint)?
    /// A Tilt-tool drag in flight (#787): the orientation it started from, and whether ⌥ was down at its start (it turns, not tilts).
    @State private var handDrag: (base: CrystalOrientation, turns: Bool)?
    /// The half-side while a pinch is running; committed to the view state once, when it ends.
    @State private var liveHalf: Double?
    @State private var pinchStart: Double?
    /// The Spot tool's VoiceOver cursor (`SpotCursorAccessibility`): nil until moved (it starts at the pattern's centre). Drawn
    /// nowhere.
    @State private var spotCursor: MarkCursor.Pixel?
    /// The spot cursor is drawn and the status line reads its pixel: a key or an action moved it, and the pointer has not moved over
    /// the pattern since.
    @State private var spotCursorShown = false
    /// Where the pointer was last reported over the pattern: a report at the same place (a redraw re-reports a resting pointer) is no
    /// move, so it leaves the spot cursor shown (`ImagePane.lastHover`).
    @State private var lastHover: CGPoint?

    /// The Spot tool's twin on the image the owner holds now (read at each use, never held).
    private var spotActions: SpotCursorActions { SpotCursorActions(image: image, analysis: analysis) }

    /// The pattern's keys: a stack's frames, and in the Spot tool the spot cursor's ⌥-arrows and Return.
    private var patternKeys: DiffractionPatternKeys {
        var keys = DiffractionPatternKeys(frames: StackFrameKeys.of(item, in: appState.openItems))
        if SpotCursorActions.addsSpots(view) {
            keys.cursor = CursorKeys(move: { direction, fine in
                                         guard let step = MarkCursor.Move(direction) else { return }
                                         moveSpotCursor(step, fine: fine)
                                     },
                                     set: { addSpotAtCursor() })
        }
        if view.tool == .tilt, DiffractionPatternTools.tilts(analysis) {
            keys.tilt = { direction, coarse in tilt(direction, degrees: coarse ? Self.coarseTiltDegrees : Self.fineTiltDegrees) }
        }
        return keys
    }

    /// The Tilt tool's key steps (#787): ⌥ and an arrow tilt 0.1°, ⌥⇧ 1°; VoiceOver's Tilt actions take the coarse step.
    private static let fineTiltDegrees = 0.1
    private static let coarseTiltDegrees = 1.0

    /// Tilts the simulated spots as a drag that way would: ↑ and ↓ up and down the rows, ← and → along the columns. A run of steps is one undo.
    private func tilt(_ direction: MoveCommandDirection, degrees: Double) {
        analysis.steps.nudge(.tiltSpots, in: undoManager) { analysis in
            switch direction {
            case .up: analysis.tilt(down: -degrees, across: 0)
            case .down: analysis.tilt(down: degrees, across: 0)
            case .left: analysis.tilt(down: 0, across: -degrees)
            case .right: analysis.tilt(down: 0, across: degrees)
            @unknown default: break
            }
        }
    }

    private func moveSpotCursor(_ step: MarkCursor.Move, fine: Bool) {
        spotCursor = spotActions.moved(spotCursor, by: step, fine: fine)
        showSpotCursor()
    }

    private func addSpotAtCursor() {
        let actions = spotActions
        let spot = actions.addSpotHere(spotCursor, undoManager: undoManager)
        showSpotCursor()
        AccessibilityNotification.Announcement(actions.announcement(for: spot)).post()
    }

    /// The cursor is drawn, and the status line reads its pixel as it reads the pointer's (this pane is the readout's one writer).
    private func showSpotCursor() {
        if !spotCursorShown { spotCursorShown = true }
        appState.diffractionRoom.readout = spotActions.spokenValue(spotCursor)
    }

    // The pane is in pieces, each its own expression: in one chain the compiler ran out of time (Xcode 26.6).
    var body: some View {
        GeometryReader { geo in
            let box = LayoutPolicy.fitted(in: geo.size, aspect: CGFloat(image.width) / CGFloat(image.height))
            let centre = analysis.centre ?? .imageCentre(width: image.width, height: image.height)
            let half = liveHalf ?? view.viewHalfSide(for: image)
            let layout = DiffractionLayout(box: box, width: image.width, height: image.height, centre: centre, halfSide: half)
            let pattern = ZStack { layers(box: box, half: half, layout: layout) }.frame(width: box.width, height: box.height)
            furnished(spoken(answering(pattern, half: half, layout: layout), layout: layout), half: half, layout: layout)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: LayoutPolicy.pictureAlignment)
        }
        // No margin: the pattern is fitted to the pane's whole width and height (#1046), and hangs from its top (#1397).
        // The pattern's keyboard: a stack's frames, and the spot cursor's keys in the Spot tool.
        .modifier(DiffractionKeyedPane(keys: patternKeys))
        // The pane going (another file, another room) leaves the readout naming a point of a pattern that is not shown: it goes until the
        // pointer moves (the status line and VoiceOver read it).
        .onDisappear { appState.diffractionRoom.readout = nil }
    }

    /// The pattern, and what is drawn on it.
    @ViewBuilder
    private func layers(box: CGSize, half: Double, layout: DiffractionLayout) -> some View {
        // The found spots where they stand on screen: their rings, and what the predicted spots' dots and labels keep clear of.
        let found = DiffractionMarks.found(analysis.spots, unexplained: DiffractionLegend.unexplained(in: analysis.indexSpotRows)) {
            layout.point(column: $0, row: $1)
        }
        Color.black
        if let canvas = view.presentation.canvas {
            let display = view.presentation
            MetalImageView(pixels: canvas.values, width: canvas.width, height: canvas.height, contentVersion: canvas.contentVersion,
                           colormap: display.colormap, displayLo: display.displayFractions.low, displayHi: display.displayFractions.high,
                           gamma: Float(display.gamma), pixelScale: canvas.scale, nativePixels: canvas.metalNative,
                           transfer: canvas.transfer)
                .displayTransform(MetalDisplayTransform(paneSize: box, imageBox: box, zoom: layout.zoom, offset: layout.offset))
                .allowsHitTesting(false)
        }
        if showsLaueZoneCircles, analysis.simulation.isShown {
            let centre = analysis.centre ?? .imageCentre(width: image.width, height: image.height)
            LaueZoneCircles(rings: item.laueZoneRings(image: image), centre: layout.point(column: centre.column, row: centre.row),
                            scale: layout.pointsPerPixel)
                .allowsHitTesting(false)
        }
        // The simulated spots of the typed zone axis (#782), under the measured marks; redrawn whenever the zone axis, its turn,
        // the crystal, the centre or the scale changes (`DiffractionAnalysis.simulatedSpots`), and a Simulation document's Dynamical
        // beams at its thickness (#911).
        // The Ring tool's annulus lies under them: its line stops where a name has no other place.
        SimulatedSpotsOverlay(spots: (try? item.simulatedSpots(image: image)?.get()) ?? [], labelMode: analysis.simulation.labelMode,
                              beam: analysis.centre.map { layout.point(column: $0.column, row: $0.row) }, found: found, layout: layout,
                              view: view, drag: drag.flatMap { radii(from: $0.start, to: $0.end, layout: layout) },
                              showsAnnulus: DiffractionViewState.drawsAnnulus(url: item.url),
                              taken: standingWords(half: half, found: found, layout: layout))
            .allowsHitTesting(false)
        // The shown variants of a precipitate (#808), pink diamonds, under the measured marks; placed off the main actor, the last
        // placement drawn until the next lands.
        if item.diffractionVariants.isShown {
            let variants = item.diffractionVariants
            Group {
                if case .success(let set)? = variants.variants(analysis: analysis, image: image) {
                    VariantSpotsOverlay(pixels: variants.pixels(of: set, analysis: analysis, image: image), layout: layout)
                    if case .success(let added)? = variants.addedSpots(analysis: analysis, image: image) {
                        VariantSpotsOverlay(pixels: variants.pixels(of: added, analysis: analysis, image: image), layout: layout,
                                            dashed: true)
                    }
                }
            }
            .allowsHitTesting(false)
            .task(id: variants.inputs(analysis: analysis, image: image)) {
                if let inputs = variants.inputs(analysis: analysis, image: image) { await variants.place(inputs) }
            }
        }
        DiffractionOverlay(analysis: analysis, view: view, rows: rows, found: found, layout: layout, pointer: lastHover)
            .allowsHitTesting(false)
        // The spot cursor, for the eyes, once a key or an action has moved it.
        if spotCursorShown, SpotCursorActions.addsSpots(view) {
            let pixel = spotActions.pixel(spotCursor)
            MarkCursorMarker(cursor: layout.point(column: Double(pixel.x), row: Double(pixel.y)), held: nil)
        }
    }

    /// The scale bar's units a point; nil while the pattern has no scale, and while the bar is off or an empty state covers the pattern.
    private func barUnitsPerPoint(_ layout: DiffractionLayout) -> Double? {
        guard view.presentation.showsScaleBar, !SimulationEmptyState.isShown(for: item) else { return nil }
        return DiffractionScaleBar.unitsPerPoint(deltaQ: analysis.calibration(for: image)?.deltaQ, pointsPerPixel: layout.pointsPerPixel)
    }

    /// The zoom against the pattern's own extent.
    private func zoom(half: Double) -> CGFloat { CGFloat(view.fitHalfSide(for: image) / half) }

    /// The plates of the words that stand on the pattern wherever the spots lie, which the names of the spots keep clear of: the key, the
    /// scale bar, the zoom badge, each fitted ring's d and the selected spot's. The spot under the pointer has its d over what is there.
    private func standingWords(half: Double, found: [DiffractionMarks.Found], layout: DiffractionLayout) -> [CGRect] {
        var plates: [CGRect] = []
        if !key.isEmpty { plates.append(DiffractionHeaderPlan.keyPlate(key)) }
        if let perPoint = barUnitsPerPoint(layout) {
            plates.append(PicturePlates.scaleBar(unitsPerPoint: perPoint, unit: DiffractionScaleBar.unit, in: layout.box))
        }
        if let badge = ZoomPan.badgeText(zoom: zoom(half: half)) { plates.append(PicturePlates.zoomBadge(badge, in: layout.box)) }
        let words = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, DiffractionMarkLabels.word(for: $0)) })
        for ring in analysis.rings {
            guard let word = words[ring.id], let first = ring.ellipse.flatMap({ RingOverlay.polyline($0).first }) else { continue }
            plates.append(DiffractionMarkLabels.plate(of: word, beside: layout.point(column: first.x, row: first.y),
                                                      offset: DiffractionMarkLabels.ringOffset, within: layout.box.width))
        }
        if let selected = found.first(where: { $0.id == view.selection }), let word = words[selected.id] {
            plates.append(DiffractionMarkLabels.plate(of: word, beside: selected.point, offset: DiffractionMarkLabels.spotOffset,
                                                      within: layout.box.width))
        }
        return plates.filter { !$0.isEmpty }
    }

    /// `pattern` with what stands over it: how much of it the pane shows, for VoiceOver, the marks' key, the scale bar and the zoom.
    private func furnished(_ pattern: some View, half: Double, layout: DiffractionLayout) -> some View {
        pattern
            // How much of the pattern the pane shows about its centre, for VoiceOver and for the journeys, which map their drags by the
            // half-side to three decimals. The eyes have the scale bar and the zoom badge.
            .overlay(alignment: .topLeading) {
                Color.clear
                    .frame(width: MarkCursor.elementSide, height: MarkCursor.elementSide)
                    .allowsHitTesting(false)
                    .accessibilityElement()
                    .accessibilityLabel("View ±\(Num.fixed(half, 0)) px")
                    .accessibilityIdentifier("diffraction.view")
                    .accessibilityValue(DiffractionValueFormat.halfSide(half))
            }
            // The key of the marks, where the header has no room for it. The names of the spots keep clear of it.
            .overlay(alignment: .topLeading) {
                if !key.isEmpty { DiffractionKeyPlate(entries: key).padding(DiffractionHeaderPlan.keyMargin) }
            }
            // The scale bar, bottom left as in the Image room, in the room's reciprocal unit; none while the pattern has no scale.
            .overlay {
                if let perPoint = barUnitsPerPoint(layout) {
                    PaneFooter { ScaleBar(unitsPerPoint: perPoint, unitLabel: DiffractionScaleBar.unit) } trailing: { EmptyView() }
                        .allowsHitTesting(false)
                }
            }
            // The zoom against the pattern's own extent, once it is not 1× (§6); the zoom buttons have the bottom corner.
            .overlay(alignment: .topTrailing) {
                PictureZoomBadge(zoom: zoom(half: half),
                                 hint: "Fit, or a double-click with the Ring tool, shows the whole pattern again.", identifier: "diffraction.zoomBadge")
                    .padding(PicturePlates.badgeMargin)
            }
            // A Simulation document with no phase shown (#907): the empty state covers the pattern, where Cancel in Add Phase leaves it.
            .overlay {
                if SimulationEmptyState.isShown(for: item) { SimulationEmptyStateView(item: item) }
            }
    }

    // MARK: The pointer

    /// `pattern` with its gestures, the wheel, the hover and the click.
    private func answering(_ pattern: some View, half: Double, layout: DiffractionLayout) -> some View {
        pattern
            .clipped()
            .contentShape(Rectangle())
            .gesture(toolDrag(layout: layout))
            .onChange(of: isDragging) { if !isDragging { drag = nil; handDrag = nil } }
            .endsUndoDrag(of: analysis.steps, whenNoLonger: isDragging)
            .simultaneousGesture(pinch(half: half))
            // The wheel zooms about the pattern's centre (the view is centred on it); the application-wide monitor stays gone.
            // DEPARTURE from control-placement §6 (#629): the pattern has its own zoom, not the shared container, because the view is
            // centred on the beam (rings and spots are read about it), so a zoom about the pointer or a pan would move what is measured
            // off centre. The wheel, pinch, double-click (Ring tool) and View > Zoom (`DiffractionZoomCommands`) act as elsewhere.
            .onScrollWheel { event in
                guard event.delta != 0 else { return }
                view.zoom(by: Double(ScrollZoom.factor(delta: event.delta, isPrecise: event.isPrecise)), image: image)
            }
            .simultaneousGesture(TapGesture(count: 2).onEnded { view.fitView() }, isEnabled: view.tool == .ring)
            .onContinuousHover { hovered($0, layout: layout) }
            .onTapGesture(coordinateSpace: .local) { clicked(at: $0, layout: layout) }
    }

    private func toolDrag(layout: DiffractionLayout) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .local)
            .updating($isDragging) { _, isOn, _ in isOn = true }
            .onChanged { value in
                switch view.tool {
                case .ring: drag = (value.startLocation, value.location)
                case .tilt: turnByHand(value, layout: layout)
                case .spot: break
                }
            }
            .onEnded { value in
                defer { drag = nil; handDrag = nil; analysis.steps.endDrag() }
                guard view.tool == .ring, let radii = radii(from: value.startLocation, to: value.location, layout: layout) else { return }
                view.setAnnulus(inner: radii.0, outer: radii.1)
            }
    }

    private func pinch(half: Double) -> some Gesture {
        MagnifyGesture()
            .onChanged { v in
                let start = pinchStart ?? half
                if pinchStart == nil { pinchStart = start }
                liveHalf = min(max(start / v.magnification, 8), Double(min(image.width, image.height)) / 2)
            }
            .onEnded { _ in
                if let liveHalf { view.zoomHalfSide = liveHalf }
                liveHalf = nil
                pinchStart = nil
            }
    }

    private func hovered(_ phase: HoverPhase, layout: DiffractionLayout) {
        switch phase {
        case .active(let p):
            guard p != lastHover else { return }
            lastHover = p
            // The pointer is back over the pattern: the cursor's square goes and the readout is the pointer's again.
            if spotCursorShown { spotCursorShown = false }
            let q = layout.pixel(at: p)
            appState.diffractionRoom.readout = DiffractionReadoutText.text(column: q.column, row: q.row, centre: analysis.centre,
                                                                            calibration: analysis.calibration(for: image),
                                                                            ellipse: analysis.calibratingEllipse)
        case .ended:
            lastHover = nil
            appState.diffractionRoom.readout = nil
        }
    }

    private func clicked(at p: CGPoint, layout: DiffractionLayout) {
        guard SpotCursorActions.addsSpots(view) else { return }
        let q = layout.pixel(at: p)
        analysis.steps.perform(.addSpot, in: undoManager) { $0.addSpot(image: image, row: q.row, column: q.column) }
    }

    // MARK: VoiceOver and the menu

    /// `pattern` as VoiceOver reads and works it, with the context menu.
    private func spoken(_ pattern: some View, layout: DiffractionLayout) -> some View {
        pattern
            .accessibilityElement(children: .ignore)
            .accessibilityIdentifier("diffraction.pane")
            .accessibilityLabel("Diffraction pattern")
            // q and d under the pointer, as the status line reads them; else the pattern's size, rings and spots. This pane is the readout's one writer.
            .modifier(ReadoutAccessibilityValue(readout: { appState.diffractionRoom.readout },
                                                fallback: spokenPattern))
            .accessibilityAction(named: "Zoom in") { view.zoom(by: 2, image: image) }
            .accessibilityAction(named: "Zoom out") { view.zoom(by: 0.5, image: image) }
            .accessibilityAction(named: "Reset zoom") { view.fitView() }
            .accessibilityAction(named: "Copy Figure") { ExportPanels.copyDiffractionFigure(appState: appState) }
            // The Tilt tool's drag for VoiceOver (#787): one coarse step each way, as ⌥⇧ and an arrow.
            .accessibilityActions {
                if view.tool == .tilt, DiffractionPatternTools.tilts(analysis) {
                    Button("Tilt up") { tilt(.up, degrees: Self.coarseTiltDegrees) }
                    Button("Tilt down") { tilt(.down, degrees: Self.coarseTiltDegrees) }
                    Button("Tilt left") { tilt(.left, degrees: Self.coarseTiltDegrees) }
                    Button("Tilt right") { tilt(.right, degrees: Self.coarseTiltDegrees) }
                }
            }
            .contextMenu {
                Button("Copy Figure") { ExportPanels.copyDiffractionFigure(appState: appState) }
            }
            // The click's twin while a click adds a spot: an element of its own at the cursor, beside the pattern's (whose children
            // are ignored), so the pattern keeps its label, its readout value and its zoom actions.
            .modifier(SpotCursorAccessibility(active: SpotCursorActions.addsSpots(view), layout: layout,
                                              pixel: spotActions.pixel(spotCursor), spoken: spotActions.spokenValue(spotCursor),
                                              place: { spotCursor = spotActions.centre(); showSpotCursor() },
                                              move: { step, fine in moveSpotCursor(step, fine: fine) },
                                              add: { addSpotAtCursor() }))
    }

    /// The pattern's size, rings and spots, the simulated spots and Index's answer.
    private var spokenPattern: String {
        let size = "\(image.width) by \(image.height) pixels"
        let rings = UnitDisplay.count(analysis.rings.count, "ring", "rings"), spots = UnitDisplay.count(analysis.spots.count, "spot", "spots")
        let simulated = DiffractionSimulationText.spoken(item.simulatedSpots(image: image), zoneAxis: analysis.simulation.zoneAxis)
        let indexed = DiffractionIndexText.spoken(analysis.indexHeaderLine(locale: .autoupdatingCurrent), rows: analysis.indexSpotRows.count)
        return "\(size), \(rings), \(spots)" + simulated + indexed
    }

    /// The Tilt tool's drag (#787): the simulated spots tilt with the drag, or turn about the beam with the pointer on an ⌥ drag, from
    /// the orientation drawn when the drag started (`ZoneAxisOverlay.tilted`, `.turned`). ⌥ is read once, at the start
    /// (`ModifierKeys`: a SwiftUI drag carries no modifier keys).
    private func turnByHand(_ value: DragGesture.Value, layout: DiffractionLayout) {
        if handDrag == nil {
            guard DiffractionPatternTools.tilts(analysis), let base = analysis.drawnOrientation else { return }
            handDrag = (base, ModifierKeys.optionIsDown)
        }
        guard let handDrag else { return }
        if handDrag.turns {
            guard let c = analysis.centre else { return }
            let centre = layout.point(column: c.column, row: c.row)
            func offset(_ p: CGPoint) -> SIMD2<Double> { SIMD2(Double(p.y - centre.y), Double(p.x - centre.x)) }
            if let o = ZoneAxisOverlay.turned(handDrag.base, start: offset(value.startLocation), now: offset(value.location)) {
                analysis.steps.drag(.changeRotation, in: undoManager) { $0.turnByHand(to: o) }
            }
        } else {
            let tilted = ZoneAxisOverlay.tilted(handDrag.base, drag: SIMD2(Double(value.translation.height), Double(value.translation.width)))
            analysis.steps.drag(.tiltSpots, in: undoManager) { $0.turnByHand(to: tilted) }
        }
    }

    /// The annulus the drag would make, in pixels: the distances of its two ends from the centre.
    private func radii(from a: CGPoint, to b: CGPoint, layout: DiffractionLayout) -> (Double, Double)? {
        guard let centre = analysis.centre else { return nil }
        func r(_ p: CGPoint) -> Double {
            let q = layout.pixel(at: p)
            let dy = q.row - centre.row, dx = q.column - centre.column
            return (dx * dx + dy * dy).squareRoot()
        }
        let (ra, rb) = (r(a), r(b))
        guard abs(ra - rb) >= 1 else { return nil }
        return (min(ra, rb), max(ra, rb))
    }
}

// MARK: - The Spot tool's twin

/// The VoiceOver twin of a click in the Spot tool (mac4DSTEM's "Label centre here"): the shared cursor and "Add spot here", which
/// makes the click's own call with the cursor's row and column. On the owners at the moment of use, as `ImageRoomKeys`; the
/// modifier below only forwards to it, so a test drives these same calls.
@MainActor
struct SpotCursorActions {
    let image: CalibratedImage
    let analysis: DiffractionAnalysis

    static let addActionName = "Add spot here"

    /// Whether a click on the pattern adds a spot: in the Spot tool. The click and the twin ask the same.
    static func addsSpots(_ view: DiffractionViewState) -> Bool { view.tool == .spot }

    /// The centre the room draws and centres its view on, the pattern's (`analysis.centre`), at its nearest pixel; the picture's
    /// middle before there is one. Where the cursor starts, and where "Place point at centre" takes it.
    func centre() -> MarkCursor.Pixel {
        analysis.centre.flatMap { MarkCursor.nearest(column: $0.column, row: $0.row, width: image.width, height: image.height) }
            ?? MarkCursor.centre(width: image.width, height: image.height)
    }

    /// Where the cursor is, on this pattern: where it was moved, else the pattern's centre.
    func pixel(_ cursor: MarkCursor.Pixel?) -> MarkCursor.Pixel {
        guard let cursor else { return centre() }
        return MarkCursor.clamped(cursor, width: image.width, height: image.height)
    }

    /// One step that way (`fine`: one pixel), held on the pattern.
    func moved(_ cursor: MarkCursor.Pixel?, by step: MarkCursor.Move, fine: Bool = false) -> MarkCursor.Pixel {
        MarkCursor.moved(pixel(cursor), by: step, fine: fine, width: image.width, height: image.height)
    }

    /// The element's value: the status line's readout of the cursor's pixel, in the pointer's words ("x 241, y 311 · R 57.0 px ·
    /// q … · d …").
    func spokenValue(_ cursor: MarkCursor.Pixel?) -> String {
        let p = pixel(cursor)
        return DiffractionReadoutText.text(column: Double(p.x), row: Double(p.y), centre: analysis.centre,
                                           calibration: analysis.calibration(for: image), ellipse: analysis.calibratingEllipse)
    }

    /// "Add spot here": the click's `addSpot` on the cursor's pixel, at its centre, where a click on that pixel's centre reads
    /// (`DiffractionLayout.pixel(at:)`). The spot it listed.
    @discardableResult
    func addSpotHere(_ cursor: MarkCursor.Pixel?, undoManager: UndoManager? = nil) -> MeasuredSpot? {
        let p = pixel(cursor)
        analysis.steps.perform(.addSpot, in: undoManager) { $0.addSpot(image: image, row: Double(p.y), column: Double(p.x)) }
        return analysis.spots.last
    }

    /// What VoiceOver hears after "Add spot here": the spot's row as the readout table lists it (`announcement(_:)` of the row).
    func announcement(for spot: MeasuredSpot?) -> String {
        guard let spot else { return "No spot added" }
        guard let row = analysis.readout(image: image).first(where: { $0.id == spot.id }) else { return "Spot added" }
        return Self.announcement(row)
    }

    /// A new spot's row in the table's words: its name, d and family ("Added Spot 2, d 1.4419 ångströms, {220}"), the verdict where
    /// there is no family, and the verdict alone where there is no d (no centre found, no scale yet), as the table shows them.
    static func announcement(_ row: DiffractionReadoutRow) -> String {
        var parts = ["Added " + DiffractionReadoutFormat.spokenName(row)]
        if row.d != nil { parts.append("d " + DiffractionReadoutFormat.cell(.d, row) + " ångströms") }
        parts.append(row.family ?? row.verdictWords)
        return parts.joined(separator: ", ")
    }
}

/// The Spot tool's named actions on an element of their own at the cursor, while a click adds a spot. Beside the pattern's element
/// (which ignores its children), so the pattern keeps its label, its readout value and its zoom actions; nothing here is drawn, and
/// it takes no hits. The work is the pane's (`place`, `move`, `add`), which the keys share; it holds no image (#577).
private struct SpotCursorAccessibility: ViewModifier {
    let active: Bool
    /// The pattern's map, which places the element on the cursor's pixel at the pane's zoom.
    let layout: DiffractionLayout
    let pixel: MarkCursor.Pixel
    let spoken: String
    let place: @MainActor () -> Void
    let move: @MainActor (MarkCursor.Move, Bool) -> Void
    let add: @MainActor () -> Void

    func body(content: Content) -> some View {
        content.overlay {
            if active { element }
        }
    }

    private var element: some View {
        Color.clear
            .frame(width: MarkCursor.elementSide, height: MarkCursor.elementSide)
            .accessibilityElement()
            .accessibilityLabel("Spot point")
            .accessibilityValue(spoken)
            .accessibilityHint("Add spot here measures the spot at this point.")
            .accessibilityAction(named: MarkCursor.placeActionName) { place() }
            // The coarse and the one-pixel moves (macEM#510).
            .modifier(MarkCursorMoveActions(move: move))
            .accessibilityAction(named: SpotCursorActions.addActionName) { add() }
            .accessibilityIdentifier("diffraction.spotCursor")
            .position(MarkCursor.elementCentre(layout.point(column: Double(pixel.x), row: Double(pixel.y)), in: layout.box))
            .allowsHitTesting(false)
    }
}

// MARK: - View > Zoom

/// What View > Zoom In, Zoom Out or Zoom to Fit asks of the pattern. The commands act on a `PaneZoomModel` (ShellControls) and on
/// nothing else, and the pattern's zoom is a half-side about its centre (`DiffractionViewState`), not a `ZoomPan`. So the room publishes
/// a model of its own that follows the pane's zoom (the badge's number) and reads what the menu did to it, as MacEMUI's maps keep a
/// model beside their shared transform. The rules are pure; the three steps below them are the whole round, on the real owners.
nonisolated enum DiffractionZoomCommand: Equatable {
    /// The half-side divided by this factor (`DiffractionViewState.zoom(by:image:)`).
    case zoom(by: Double)
    /// The pattern's own extent again (`DiffractionViewState.fitView`).
    case fit

    /// The zoom the menu's model holds while the pane shows `halfSide` and a fit shows `fitHalfSide`: the badge's number, held to the
    /// model's own range (`ZoomPan.clampZoom`); 1 when either is not a positive number.
    static func mirrored(fitHalfSide: Double, halfSide: Double) -> CGFloat {
        guard fitHalfSide.isFinite, halfSide.isFinite, fitHalfSide > 0, halfSide > 0 else { return 1 }
        return ZoomPan.clampZoom(CGFloat(fitHalfSide / halfSide))
    }

    /// What the menu asked for, from the model's zoom and the pane's (`mirrored`): nil when they agree (the model only followed the
    /// pane, or the menu's step stopped at the model's limit), the fit at 1×, else the step as a factor on the pane's zoom.
    static func asked(model: CGFloat, mirrored: CGFloat) -> DiffractionZoomCommand? {
        guard model.isFinite, model > 0, mirrored > 0, model != mirrored else { return nil }
        return model == 1 ? .fit : .zoom(by: Double(model / mirrored))
    }

    /// The pane's zoom as the model holds it.
    @MainActor
    static func mirrored(_ view: DiffractionViewState, image: CalibratedImage) -> CGFloat {
        mirrored(fitHalfSide: view.fitHalfSide(for: image), halfSide: view.viewHalfSide(for: image))
    }

    /// The pane zoomed (the wheel, a pinch, a double-click, the pattern's extent found) or a menu step was performed: the model follows
    /// what the pane shows, written only when it differs.
    @MainActor
    static func follow(_ view: DiffractionViewState, image: CalibratedImage, with model: PaneZoomModel) {
        let shown = mirrored(view, image: image)
        if model.state.zoom != shown { model.update { $0.zoom = shown } }
    }

    /// The model changed: when the menu did it, the same step on the pattern (the VoiceOver actions' step, a factor of 2).
    @MainActor
    static func perform(from model: PaneZoomModel, on view: DiffractionViewState, image: CalibratedImage) {
        guard let command = asked(model: model.state.zoom, mirrored: mirrored(view, image: image)) else { return }
        switch command {
        case .zoom(let factor): view.zoom(by: factor, image: image)
        case .fit: view.fitView()
        }
    }
}

/// Publishes the pattern's zoom to View > Zoom In, Zoom Out and Zoom to Fit while the room is shown. Its own modifier with the model as
/// its state, so a zoom step re-evaluates this and not the room around it.
private struct DiffractionZoomCommands: ViewModifier {
    let item: OpenItem
    /// Read from the item, never stored: SwiftUI keeps a view's closures (hover, gestures, commands) after the view is gone, and a stored
    /// image kept its pixels alive after its tab closed (macTEM#574, `ImagePane.image`).
    private var image: CalibratedImage { item.session.image ?? ImagePane.blankImage }
    let view: DiffractionViewState
    @State private var model = PaneZoomModel()

    func body(content: Content) -> some View {
        content
            .pictureZoomControl(model)
            .zoomCommandTarget(model, isTarget: true)
            .onChange(of: DiffractionZoomCommand.mirrored(view, image: image), initial: true) {
                DiffractionZoomCommand.follow(view, image: image, with: model)
            }
            // The step is performed, then the model is put back on what the pane shows: a step the pane takes in part or not at all
            // (its 8 px limit, the whole image, a zoom past the model's range) changes no mirrored value, so the half above would not
            // run and the model would stay off the pane's zoom, where the next step the other way does nothing.
            .onChange(of: model.state.zoom) {
                DiffractionZoomCommand.perform(from: model, on: view, image: image)
                DiffractionZoomCommand.follow(view, image: image, with: model)
            }
    }
}

/// The status line's readout over the pattern (control placement §7): "x 290, y 256 · R 54,8 px · q 0,6848 Å⁻¹ · d 1,460 Å", the pixel
/// alone until there is a centre and a scale. nil off the image is the caller's (the hover ends).
nonisolated enum DiffractionReadoutText {
    /// `ellipse` is the calibrating ring's: the R, q and d under the pointer are the readout table's (#1231).
    static func text(column: Double, row: Double, centre: DiffractionCentre?, calibration: DiffractionCalibration?,
                     ellipse: RingEllipse? = nil) -> String {
        let pixel = "x \(Int(column.rounded())), y \(Int(row.rounded()))"
        guard let centre, let calibration else { return pixel }
        let r = DiffractionCompute.radius(row: row, column: column, centre: centre, ellipse: ellipse)
        let q = calibration.q(radius: r)
        guard q.isFinite, q > 0 else { return "\(pixel) · R \(Num.fixed(r, 1)) px" }
        return "\(pixel) · R \(Num.fixed(r, 1)) px · q \(Num.fixed(q, 4)) Å⁻¹ · d \(Num.fixed(1 / q, 3)) Å"
    }
}

// MARK: - Overlays

/// What was measured on the pattern: the fitted rings, the found spots and the beam's centre, each a mark of the suite's (`MarkInk`,
/// `SpotMark`) over its dark edge, and their d. The selected row's mark is the heavier one.
private struct DiffractionOverlay: View {
    let analysis: DiffractionAnalysis
    let view: DiffractionViewState
    let rows: [DiffractionReadoutRow]
    let found: [DiffractionMarks.Found]
    let layout: DiffractionLayout
    /// Where the pointer is over the pattern: the found spot under it carries its d label (#1045).
    let pointer: CGPoint?
    /// Increase Contrast thickens the overlay lines (#799).
    @Environment(\.colorSchemeContrast) var contrast

    var body: some View {
        let centre = analysis.centre
        let high = contrast == .increased
        let rings = analysis.rings
        let selection = view.selection
        let labels = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, DiffractionMarkLabels.word(for: $0)) })
        // A found spot's d label only on the selected row and under the pointer (#1045); every ring keeps its own.
        let shown = DiffractionMarkLabels.labelled(
            rings: rings.map(\.id), spots: found.map { ($0.id, SIMD2(Double($0.point.x), Double($0.point.y))) },
            selection: selection, pointer: pointer.map { SIMD2(Double($0.x), Double($0.y)) })
        Canvas { ctx, size in
            func point(column: Double, row: Double) -> CGPoint { layout.point(column: column, row: row) }
            var words: [(text: String, at: CGPoint, offset: CGFloat)] = []
            if let centre {
                ctx.drawPoint(at: point(column: centre.column, row: centre.row), color: .white, reach: CGFloat(HKLLabelPlacement.beamMarkHalfSide), width: DiffractionMarks.width(increasedContrast: high))
            }
            for ring in rings {
                guard let ellipse = ring.ellipse else { continue }
                var path = Path()
                let points = RingOverlay.polyline(ellipse)
                path.addLines(points.map { point(column: $0.x, row: $0.y) })
                path.closeSubpath()
                // The calibrating ring is dashed as well as orange (#799).
                ctx.strokeOnPicture(path, with: ring.isCalibrating ? .orange : MarkInk.measure.color,
                                    width: DiffractionMarks.width(selected: ring.id == selection, increasedContrast: high),
                                    dash: OverlaySignal.diffractionRing(calibrating: ring.isCalibrating).dash)
                if shown.contains(ring.id), let text = labels[ring.id], let first = points.first {
                    words.append((text, point(column: first.x, row: first.y), DiffractionMarkLabels.ringOffset))
                }
            }
            for mark in [SpotMark.found, .unexplained] {
                ctx.drawFound(mark, at: found.filter { $0.mark == mark && $0.id != selection }.map(\.point),
                              width: DiffractionMarks.width(increasedContrast: high))
            }
            if let selected = found.first(where: { $0.id == selection }) {
                ctx.drawFound(selected.mark, at: [selected.point], width: DiffractionMarks.width(selected: true, increasedContrast: high))
            }
            for spot in found {
                if shown.contains(spot.id), let text = labels[spot.id] { words.append((text, spot.point, DiffractionMarkLabels.spotOffset)) }
            }
            ctx.labelsOnPicture { layer in
                for word in words where !word.text.isEmpty {
                    let place = DiffractionMarkLabels.beside(word.at, width: DiffractionMarkLabels.width(of: word.text), within: size.width,
                                                             offset: word.offset)
                    layer.draw(Text(word.text).font(DiffractionMarks.labelFont).foregroundStyle(.white), at: place.point, anchor: place.anchor)
                }
            }
        }
        .pictureMarks()
        .accessibilityHidden(true)
    }
}

/// The predicted spots of a zone axis or of Index's orientation (#782): a dot at each spot's place, its size growing with the square root
/// of its intensity against the strongest, left out where a found ring already stands on it (`DiffractionMarks.showsDot`). The hkl of
/// those the `hkl labels` pop-up asks for (#1045): Strongest up to 16 from the brightest down, All, or None, each only where it meets no
/// other label, not the centre's mark, no found ring and no other dot, whole inside the pattern (`HKLLabelPlacement`).
/// A spot double diffraction adds (#786) is a hollow dot, labelled after the others.
/// Under them the Ring tool's annulus, a faint guide until the tool is in hand. The labels keep off its line where they can; where one
/// cannot, the line stops at it.
private struct SimulatedSpotsOverlay: View {
    let spots: [ZoneAxisOverlay.Spot]
    let labelMode: HKLLabelMode
    /// The central beam's mark, in points: no label covers it.
    let beam: CGPoint?
    let found: [DiffractionMarks.Found]
    let layout: DiffractionLayout
    let view: DiffractionViewState
    /// The annulus a drag would make, its radii in pixels.
    let drag: (Double, Double)?
    /// The Ring tool's annulus is drawn: never on a simulated pattern (#1149).
    let showsAnnulus: Bool
    /// The plates of the words that stand on the pattern already: no label under one.
    let taken: [CGRect]
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let layout = layout, found = found, beam = beam
        let isHigh = contrast == .increased, isRingInHand = drag != nil || view.tool == .ring
        let set = showsAnnulus && beam != nil ? [view.annulusInner, view.annulusOuter] : []
        let drawnRadii = set.isEmpty ? [] : drag.map { [$0.0, $0.1] } ?? set
        let placed = HKLLabelPlacement.place(
            spots, mode: labelMode,
            point: { spot in
                let p = layout.point(column: spot.column, row: spot.row)
                return SIMD2(Double(p.x), Double(p.y))
            },
            radius: { DiffractionMarks.labelClearance($0, at: layout.point(column: $0.column, row: $0.row), found: found) },
            beam: beam.map { SIMD2(Double($0.x), Double($0.y)) },
            found: found.map {
                HKLLabelPlacement.FoundRing(centre: SIMD2(Double($0.point.x), Double($0.point.y)), radius: Double(SpotMark.ringRadius + PictureLook.edge),
                                            isExplained: !$0.isUnexplained)
            },
            // The annulus as it is set, so the labels hold still while a new one is dragged.
            circles: beam.map { c in
                set.map { HKLLabelPlacement.Circle(centre: SIMD2(Double(c.x), Double(c.y)), radius: $0 * Double(layout.pointsPerPixel)) }
            } ?? [],
            taken: taken.map { (low: SIMD2(Double($0.minX), Double($0.minY)), high: SIMD2(Double($0.maxX), Double($0.maxY))) },
            picture: SIMD2(Double(layout.box.width), Double(layout.box.height)))
        let drawn = spots.filter { DiffractionMarks.showsDot(at: layout.point(column: $0.column, row: $0.row), found: found) }
        Canvas { ctx, _ in
            func marks(hollow: Bool) -> [SizedMark] {
                drawn.filter { $0.isDoubleDiffraction == hollow }.map {
                    SizedMark(point: layout.point(column: $0.column, row: $0.row), radius: DiffractionMarks.radius($0))
                }
            }
            if let beam {
                var guide = ctx
                if !placed.isEmpty {
                    guide.clip(to: Path { path in
                        for label in placed {
                            path.addRect(CGRect(x: label.low.x, y: label.low.y, width: label.high.x - label.low.x, height: label.high.y - label.low.y))
                        }
                    }, options: .inverse)
                }
                let width = OverlaySignal.width(1, increasedContrast: isHigh)
                for radius in drawnRadii {
                    let r = CGFloat(radius) * layout.pointsPerPixel
                    let circle = Path(ellipseIn: CGRect(x: beam.x - r, y: beam.y - r, width: 2 * r, height: 2 * r))
                    if isRingInHand {
                        guide.strokeOnPicture(circle, with: .white.opacity(0.8), width: width, dash: [4, 3])
                    } else {
                        guide.stroke(circle, with: .color(MarkInk.guide.color), lineWidth: width)
                    }
                }
            }
            ctx.drawDots(marks(hollow: false))
            ctx.drawHollowDots(marks(hollow: true), increasedContrast: isHigh)
            ctx.labelsOnPicture { layer in
                for label in placed {
                    layer.draw(Text(label.spot.label).font(DiffractionMarks.labelFont).foregroundStyle(.white),
                               at: CGPoint(x: label.middle.x, y: label.middle.y), anchor: .center)
                }
            }
        }
        .pictureMarks()
        .accessibilityHidden(true)
    }
}

/// The shown variants' spots (#808): a pink diamond per merged spot, its size growing with the square root of its intensity against
/// the strongest; a spot several variants predict is one diamond. A diamond, not the matrix's ring or dot, so the two are told apart
/// without colour (#923).
private struct VariantSpotsOverlay: View {
    let pixels: [VariantPixel]
    let layout: DiffractionLayout
    /// Spots double diffraction adds (#809): dashed diamonds of the smallest size.
    var dashed = false
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let layout = layout, dashed = dashed
        let width = DiffractionMarks.width(increasedContrast: contrast == .increased)
        let marks = pixels.map {
            SizedMark(point: layout.point(column: $0.column, row: $0.row), radius: DiffractionMarks.diamondRadius(relative: Double($0.relative)))
        }
        Canvas { ctx, _ in ctx.drawDiamonds(marks, color: .pink, width: width, dash: dashed ? [2, 2] : []) }
            .pictureMarks()
            .accessibilityHidden(true)
    }
}

// MARK: - The tables, tabs of the bottom area

/// One of the room's tables as a tab of the shell's bottom area (#1094, #1112): `WorkspaceView` registers one `ProcessTab` per table
/// of the part (`DiffractionPart.tables`) beside Output, under the bar the person drags; the area's header picks the one shown, at
/// the area's full width. The selected document is read here, at each draw, and never held by the tab. Readout and Spots are two
/// tabs, where the strip under the pattern switched between them; Powder lists its peaks.
struct DiffractionTablePane: View {
    let table: DiffractionTable
    @Environment(AppState.self) private var appState

    var body: some View {
        if let item = appState.openItems.selected {
            DiffractionTableContent(item: item, table: table)
        }
    }
}

private struct DiffractionTableContent: View {
    let item: OpenItem
    let table: DiffractionTable
    @Environment(AppState.self) private var appState
    /// Read from the item, never stored: SwiftUI keeps a view's closures (hover, gestures, commands) after the view is gone, and a stored
    /// image kept its pixels alive after its tab closed (macTEM#574, `ImagePane.image`).
    private var image: CalibratedImage { item.session.image ?? ImagePane.blankImage }

    var body: some View {
        let analysis = item.diffraction
        let view = item.diffractionView
        switch table {
        case .readout:
            DiffractionReadoutTable(analysis: analysis, view: view, rows: analysis.readout(image: image))
        case .spots:
            // A Simulation document lists its simulated spots (#907); a measured pattern Index's once it answers (#785: hkl, expected d
            // and misfit per spot).
            if DemoDocuments.isSimulation(item.url) {
                DiffractionSpotTable(view: view, rows: SimulationEmptyState.spotRows(of: item, image: image),
                                     empty: "Add a phase and show the simulated spots to list them.", selectsMarks: false,
                                     showsDynamical: item.dynamicalBeams != nil)
            } else if analysis.indexOutcome == nil {
                DiffractionSpotTable(view: view, rows: [], empty: "Index the pattern to list its spots with their hkl.")
            } else {
                DiffractionSpotTable(view: view, rows: analysis.indexSpotRows)
            }
        case .peaks:
            // The Powder part lists the powder pattern's peaks (#921), strongest first, with ⌘C.
            DiffractionPowderPeakTable(table: DiffractionPowderSection.table(of: item, openItems: appState.openItems))
        }
    }
}

// MARK: - The readout

/// The rings and spots as a system `Table` with a selection: arrow keys, ⌫ (removes the selected row), ⌘C (copies it, tab-separated under
/// the column titles), column resizing and VoiceOver rows come with it. The titles and the cells are `DiffractionReadoutFormat`'s, so the
/// copied text is what the table shows. A value a journey reads is a cell's accessibility value (`diffraction.row.<kind><n>.<column>`);
/// the d there has one decimal more than the cell (`DiffractionValueFormat.spacing`). A header is drawn as its title and spoken as
/// words (`Column.spoken`: the titles are symbols and units, and the first is empty), and the ring that sets the scale says so, not
/// "●" (whether the system's table header speaks a `Text`'s accessibility label is unverified on screen).
private struct DiffractionReadoutTable: View {
    let analysis: DiffractionAnalysis
    let view: DiffractionViewState
    let rows: [DiffractionReadoutRow]
    @Environment(\.undoManager) private var undoManager

    private typealias Column = DiffractionReadoutFormat.Column

    var body: some View {
        // The selection is read here, in the leaf: handed to the table as a binding to the view state, and to Edit > Copy as a value.
        let selection = Binding<UUID?>(get: { view.selection }, set: { view.selection = $0 })
        let selected = view.selection
        Table(rows, selection: selection) {
            TableColumn(header(.name)) { row in
                Text(DiffractionReadoutFormat.cell(.name, row)).help(row.isCalibrating ? "Set the scale" : "")
                    .accessibilityLabel(DiffractionReadoutFormat.spokenName(row))
                    .accessibilityValue(DiffractionReadoutFormat.spokenMark(row))
            }.width(min: 52, ideal: 58)
            TableColumn(header(.radius)) { row in Text(DiffractionReadoutFormat.cell(.radius, row)).monospacedDigit() }.width(min: 44, ideal: 50)
            TableColumn(header(.q)) { row in Text(DiffractionReadoutFormat.cell(.q, row)).monospacedDigit() }.width(min: 56, ideal: 62)
            TableColumn(header(.d)) { row in
                Text(DiffractionReadoutFormat.cell(.d, row)).monospacedDigit()
                    .accessibilityIdentifier("diffraction.row.\(row.kind.rawValue)\(row.number).d")
                    .accessibilityValue(DiffractionValueFormat.spacing(row.d))
            }.width(min: 52, ideal: 56)
            TableColumn(header(.family)) { row in
                Text(DiffractionReadoutFormat.cell(.family, row))
                    .accessibilityIdentifier("diffraction.row.\(row.kind.rawValue)\(row.number).family")
                    .accessibilityValue(row.family ?? "")
            }.width(min: 46, ideal: 52)
            TableColumn(header(.dListed)) { row in Text(DiffractionReadoutFormat.cell(.dListed, row)).monospacedDigit() }.width(min: 52, ideal: 58)
            TableColumn(header(.intensity)) { row in Text(DiffractionReadoutFormat.cell(.intensity, row)).monospacedDigit() }.width(min: 40, ideal: 46)
            TableColumn(header(.delta)) { row in Text(DiffractionReadoutFormat.cell(.delta, row)).monospacedDigit() }.width(min: 48, ideal: 54)
            TableColumn(header(.odds)) { row in Text(DiffractionReadoutFormat.cell(.odds, row)).monospacedDigit() }.width(min: 60, ideal: 68)
            TableColumn(header(.verdict)) { row in
                Text(DiffractionReadoutFormat.cell(.verdict, row)).lineLimit(1)
                    .help(row.verdictDetail ?? row.verdictWords)
                    .accessibilityIdentifier("diffraction.row.\(row.kind.rawValue)\(row.number).verdict")
                    .accessibilityValue(row.verdictWords)
            }.width(min: 70, ideal: 90)
        }
        .onDeleteCommand(perform: removeSelected)
        // ⌘C and Edit > Copy: the selected ring or spot; dimmed with no row selected.
        .onCopyCommand(perform: rows.contains(where: { $0.id == selected }) ? { copied(selected) } : nil)
        .overlay {
            if rows.isEmpty {
                Text("Drag an annulus over a ring (Ring tool) or click a spot (Spot tool). A scale comes first: Calibrate on a standard's ring, or use the file's.")
                    .font(.callout).foregroundStyle(.secondary).padding(10).allowsHitTesting(false)
            }
        }
        // Empty, the hint sits on the plain background under the header row, never across striped bars (#1041).
        .alternatingRowBackgrounds(TableStripes.shown(rowCount: rows.count) ? .automatic : .disabled)
        .accessibilityIdentifier("diffraction.readout")
    }

    /// A column's header: the title as drawn, with the column's words as what VoiceOver calls it.
    private func header(_ column: Column) -> Text {
        Text(column.title).accessibilityLabel(column.spoken)
    }

    private func removeSelected() {
        guard let id = view.selection else { return }
        analysis.remove(id, undoManager: undoManager)
        view.selection = nil
    }

    /// What ⌘C hands the system: the selected row as the table shows it (`DiffractionReadoutFormat.copyText`), nothing when none is.
    private func copied(_ selected: UUID?) -> [NSItemProvider] {
        let picked = rows.filter { $0.id == selected }
        guard !picked.isEmpty else { return [] }
        return [NSItemProvider(object: DiffractionReadoutFormat.copyText(picked) as NSString)]
    }
}

// MARK: - The Spots table

/// Index's spots (#785), or a Simulation document's (#907): Spot, hkl, R px, R mm, q, d, d expected, Δd/d % and Phase and, with Dynamical on (#911), I dyn %, sortable by
/// any column (ties by the spot's number, so the rows keep their order). A row's selection is the mark's: selecting it selects the spot on the pattern and in the readout.
/// The table is the pattern's text alternative: VoiceOver reads each row's cells, and the pane says the spots are listed here.
private struct DiffractionSpotTable: View {
    let view: DiffractionViewState
    let rows: [PatternIndexing.SpotRow]
    /// What the empty table says.
    var empty = "Index found no spot still marked: Index again."
    /// A row is a mark (Index's spots): selecting it selects the spot. A Simulation document's rows are no marks, so they keep a
    /// selection of their own and never reach the Rings section's Remove (#907).
    var selectsMarks = true
    @State private var ownSelection: UUID?
    /// A Simulation document with Dynamical on (#911): the I dyn % column, each spot's beam at the shown thickness.
    var showsDynamical = false
    @State private var sortOrder = [KeyPathComparator(\PatternIndexing.SpotRow.number)]

    private typealias Column = DiffractionSpotFormat.Column

    var body: some View {
        let selection = selectsMarks ? Binding<UUID?>(get: { view.selection }, set: { view.selection = $0 }) : $ownSelection
        let sorted = DiffractionSpotFormat.sorted(rows, by: sortOrder)
        Table(sorted, selection: selection, sortOrder: $sortOrder) {
            TableColumn(header(.spot), value: \.number) { row in
                Text(DiffractionSpotFormat.cell(.spot, row)).accessibilityIdentifier("diffraction.spots.\(row.number).spot")
            }.width(min: 44, ideal: 52)
            TableColumn(header(.hkl), value: \.hklText) { row in
                Text(DiffractionSpotFormat.cell(.hkl, row)).monospacedDigit()
                    .accessibilityIdentifier("diffraction.spots.\(row.number).hkl")
                    .accessibilityValue(DiffractionSpotFormat.spokenHKL(row))
            }.width(min: 44, ideal: 52)
            TableColumn(header(.radius), value: \.radiusPx) { row in Text(DiffractionSpotFormat.cell(.radius, row)).monospacedDigit() }
                .width(min: 44, ideal: 50)
            TableColumn(header(.radiusMM), value: \.radiusMMKey) { row in Text(DiffractionSpotFormat.cell(.radiusMM, row)).monospacedDigit() }
                .width(min: 44, ideal: 52)
            TableColumn(header(.q), value: \.q) { row in Text(DiffractionSpotFormat.cell(.q, row)).monospacedDigit() }.width(min: 56, ideal: 62)
            TableColumn(header(.d), value: \.d) { row in Text(DiffractionSpotFormat.cell(.d, row)).monospacedDigit() }.width(min: 52, ideal: 56)
            TableColumn(header(.dExpected), value: \.dExpectedKey) { row in
                Text(DiffractionSpotFormat.cell(.dExpected, row)).monospacedDigit()
            }.width(min: 56, ideal: 64)
            TableColumn(header(.delta), value: \.deltaKey) { row in
                Text(DiffractionSpotFormat.cell(.delta, row)).monospacedDigit()
                    .accessibilityIdentifier("diffraction.spots.\(row.number).delta")
            }.width(min: 48, ideal: 54)
            TableColumn(header(.phase), value: \.phase) { row in
                // An outer Laue zone's words are longer than the column. "gallium arsenide" fits it, and with I dyn beside it the
                // numbers' columns come first.
                Text(DiffractionSpotFormat.cell(.phase, row)).help(DiffractionSpotFormat.cell(.phase, row))
            }.width(min: 44, ideal: showsDynamical ? 60 : 104)
            if showsDynamical {
                TableColumn(header(.dynamical), value: \.dynamicalKey) { row in
                    Text(DiffractionSpotFormat.cell(.dynamical, row)).monospacedDigit()
                        .accessibilityIdentifier("diffraction.spots.\(row.number).dynamical")
                }.width(min: 52, ideal: 60)
            }
        }
        .overlay {
            if rows.isEmpty {
                Text(empty)
                    .font(.callout).foregroundStyle(.secondary).padding(10).allowsHitTesting(false)
            }
        }
        .alternatingRowBackgrounds(TableStripes.shown(rowCount: rows.count) ? .automatic : .disabled)
        .accessibilityIdentifier("diffraction.spots")
        .accessibilityLabel("Spots")
    }

    private func header(_ column: Column) -> Text { Text(column.title).accessibilityLabel(column.spoken) }
}

// MARK: - The values beside the words

/// The numbers the room hands accessibility beside the text it draws: the scale (Δq, Å⁻¹ per pixel), the half-side the pane shows (px)
/// and a row's d (Å). Each is one number with more decimals than the text, written in the reader's locale as the text is (#329:
/// VoiceOver spoke "0.01250" under a header that read "0,01250"), never grouped. A UI journey reads them and parses the reader's
/// decimal mark. Pure.
nonisolated enum DiffractionValueFormat {
    /// Δq to five decimals, "0,01250" in a comma locale; "" while there is no scale.
    static func scale(_ deltaQ: Double?, locale: Locale = UnitDisplay.reader) -> String {
        deltaQ.map { Num.fixed($0, 5, locale: locale) } ?? ""
    }

    /// The half-side to three decimals, "79,412".
    static func halfSide(_ half: Double, locale: Locale = UnitDisplay.reader) -> String {
        Num.fixed(half, 3, locale: locale)
    }

    /// A row's d to five decimals, "2,03910"; "" for a row that has none.
    static func spacing(_ d: Double?, locale: Locale = UnitDisplay.reader) -> String {
        d.map { Num.fixed($0, 5, locale: locale) } ?? ""
    }
}

/// The crystal pane's share of the centre beside the pattern (#1046): a third, so the pattern, the data, has two thirds. The centre
/// (`WorkspaceCentre`, #1094) keeps the key the split had under `HorizontalPaneSplit` and `PaneSplit`, whose stored value was the
/// crystal's share too, so a place dragged in an earlier version is read back and only the default changes. Pure.
nonisolated enum DiffractionCrystalSplit {
    static let storageKey = "diffraction.crystalSplit"
    static let defaultCrystalFraction = 1.0 / 3

    /// The pattern's side, points, in a centre `width` × `height` (the infobar and the bottom area already taken off the height): the
    /// crystal pane takes `crystalFraction` of the width less the divider, held to `minimumPane` each side as the centre holds it
    /// (`CentreSplitModel.widths`), the pattern's panel takes its inset and its header off what is left, and the square pattern is the
    /// smaller of the two sides of the panel's content. No margin of the room's own.
    static func patternSide(width: CGFloat, height: CGFloat, crystalFraction: Double, minimumPane: CGFloat) -> CGFloat {
        let model = CentreSplitModel(arrangement: .split, defaultFraction: defaultCrystalFraction,
                                     minimumLeading: minimumPane, minimumTrailing: minimumPane)
        let panel = model.widths(fraction: crystalFraction, total: width).trailing
        let across = panel - 2 * LayoutPolicy.centrePanelPadding
        let down = height - 2 * LayoutPolicy.centrePanelPadding - LayoutPolicy.paneHeaderHeight - LayoutPolicy.centrePanelHeaderSpacing
        return max(min(across, down), 0)
    }
}
