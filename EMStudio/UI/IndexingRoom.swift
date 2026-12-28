//
//  IndexingRoom.swift
//  Role: the Indexing room (docs/sem/design/indexing-room.md §3): the indexed map on the left (the result on the layer `Display › Map`
//        picks, one pixel per scan point: an orientation or phase layer over the Patterns room's mean map dimmed until a point is
//        reached, a scalar layer through the Map Display's colormap, window and gamma; the picked position's marker; the layer's
//        legend in the footer beside the scale bar: the IPF key, the Euler key's ranges, the phases or the colour bar, D-SEM-96) and the
//        pattern pane on the right (the pattern at the picked position as the indexer sees it, with its detected bands: the ones the
//        solution matched solid light blue and labelled with their family, the others dashed orange). Under them the Results table (one row per point reached; a single row selected picks the pattern, ⌘C copies the
//        selected rows as TSV) beside, for a Hough result, the Bands table of the pattern on screen (pyEBSDindex's band list: ρ, θ,
//        peak, width, the family and the fit) or, for a dictionary result, the Best match pane (the point's best orientation simulated
//        from the master pattern, its score). While `Display › Compare` is on, Compare takes the tables' place: two results side by
//        side on one zoom and their disorientation histogram (`IndexingCompare.swift`, D-SEM-97). The map shows the run in flight, else
//        the last run of the method picked, and its title names the method. The phases, the method's settings and the exports are
//        the inspector's (`IndexingRoomInspector.swift`). Presentation only: every number is `HoughIndexer`'s, `DictionaryIndexing`'s or
//        `IndexingComparison`'s (TEMCore) through `IndexingSession` (TEMSession).
//
//  PICK AND KEYS: as the Patterns room (`SEMMapPick.swift`, D-SEM-110): a click or a drag on the map, or on a compared map, picks the
//  point under it and the pattern pane follows (zoomed in, the marker's handle); the pointer over a map only writes the status line;
//  ← → ↑ ↓ step the pick by one (⇧ by ten, `PatternsKeys`), and a press on a map takes the keyboard back from the Results table. The
//  picked position is the Patterns room's: the two rooms share one marker. In the Results and Bands tables, ⌘A selects every row and ⌘C
//  copies the selected ones (Copy is off with none selected); the tables' symbol headers are said in words (`SEMColumnSpeech`).
//

import CoreGraphics
import DiffractoOrientation
import ShellControls
import ShellLayout
import ShellMetal
import ShellSpectroscopy
import SwiftUI
import UniformTypeIdentifiers
import TEMCore
import TEMSession

struct IndexingRoom: View {
    @Environment(AppState.self) private var appState
    @State private var showImporter = false

    private var importTypes: [UTType] { EBSDOpening.readableExtensions.compactMap { UTType(filenameExtension: $0) } }

    var body: some View {
        let session = appState.indexing
        let state = appState.indexingRoom
        Group {
            if session.patterns.isOpening {
                VStack(spacing: 12) {
                    ProgressView().progressViewStyle(.linear).frame(maxWidth: EDXLayout.openingBarWidth)
                        .accessibilityLabel("Opening dataset")
                    Text("Opening dataset").font(.headline)
                    Button("Stop") { session.patterns.stop() }
                        .keyboardShortcut(.cancelAction)
                        .accessibilityIdentifier("indexing.opening.stop")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("indexing.opening")
            } else if let document = session.patterns.document {
                VerticalPaneSplit(storageKey: "indexing.lowerSplit", defaultFraction: 0.66, resizeLabel: "Resize the panes and the tables",
                                  topName: "Indexed map and pattern", minimumTop: 160, minimumBottom: 120) {
                    PaneSplit(storageKey: "indexing.split", resizeLabel: "Resize the indexed map and the pattern", leadingName: "Indexed map") {
                        IndexingMapPane(session: session, state: state, dataset: document.dataset)
                    } trailing: {
                        IndexedPatternPane(session: session, dataset: document.dataset)
                    }
                    // The keys live on the map and the pattern, not on the room: the tables below sit outside this focusable
                    // container, so a click in one keeps the keyboard there (blue rows, ⌘C, ↑ ↓), as the EELS room lays out its map
                    // tiles beside its edges table (#353).
                    .modifier(IndexingKeyedRoom(session: session))
                } bottom: {
                    if session.showsCompare {
                        IndexingComparePane(session: session, state: state, dataset: document.dataset)
                            .modifier(IndexingKeyedRoom(session: session, followsThePick: false))
                    } else {
                        PaneSplit(storageKey: "indexing.tablesSplit", resizeLabel: "Resize the results and the bands", leadingName: "Results") {
                            IndexingResultsTable(session: session, dataset: document.dataset)
                        } trailing: {
                            IndexingBesideTheResults(session: session)
                        }
                    }
                }
                .id(document.fileName)
                // The map's backdrop is the Patterns room's mean map, which lands after the open; the pattern follows the Patterns
                // room's processing (and the shared marker, in `IndexingKeyedRoom`).
                .onChange(of: session.patterns.meanIntensities == nil, initial: true) {
                    session.refreshMap()
                    session.refreshComparison()
                }
                .onChange(of: session.patterns.pipeline) { session.showPattern() }
                .onChange(of: session.patterns.processedWith) { session.showPattern() }
                .onAppear { session.showPattern() }
            } else {
                ContentUnavailableView {
                    Label("No EBSD dataset open", systemImage: "scope")
                } description: {
                    Text("Open an h5ebsd pattern file to index its scan, or try the nickel scan from the Help menu's demo data.")
                } actions: {
                    Button("Open EBSD Dataset…") { showImporter = true }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("indexing.openDataset")
                }
            }
        }
        .roomImporter(isPresented: $showImporter, types: importTypes)
        .roomExporter(isPresented: Binding(get: { state.exporting != nil }, set: { if !$0 { state.exporting = nil } }),
                      data: state.exportData, contentType: state.exporting?.contentType ?? .json,
                      defaultFilename: (session.patterns.fileName as NSString).deletingPathExtension + (state.exporting?.suffix(layer: state.exportLayer) ?? ""),
                      didWrite: { state.didWrite(to: $0) }, didFinish: { state.didFinishExport() })
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("indexing.room")
    }
}

// MARK: - The keys

/// The arrows step the picked position (⇧ ten): the Patterns room's keys (`PatternsKeys`), on the room's one focusable container (`SEMRoomFocus`).
/// The pattern pane follows the pick however it moved (`IndexingSession.pin` and `step` show it already; `showPattern` asks again only for
/// a point it does not show): here, not on the room's root, so a drag's stream of picks does not run the room's body.
private struct IndexingKeyedRoom: ViewModifier {
    let session: IndexingSession
    /// The upper panes' container follows the pick with the pattern; the Compare maps' own container only takes the keys.
    var followsThePick = true

    func body(content: Content) -> some View {
        content
            // ⌘C with the keys on the map (after a click on it): the picked point's Results row, so a pick then ⌘C copies it even when
            // that row was already selected and the click on it changed nothing (#353, PaneKeys' arrangement).
            .modifier(SEMRoomFocus(copy: pickedRow == nil ? nil : { copiedPickedRow() }))
            .onKeyPress(phases: .down) { press in
                // ⌘C as a key, as FFTKeyedRoom and ImageKeyedRoom take it (PaneKeys, "the key path of ⌘C"): the picked point's row
                // onto the pasteboard through the app's one writer; Edit › Copy goes through the copy command above.
                if PaneKey(key: press.key, modifiers: press.modifiers) == .copy {
                    guard let text = pickedRowText else { return .ignored }
                    SystemPaneTextWriter().write(text)
                    return .handled
                }
                guard let step = PatternsKeys.step(key: press.key, modifiers: press.modifiers) else { return .ignored }
                session.step(step.direction, by: step.count)
                return .handled
            }
            .onChange(of: session.patterns.pinned) { if followsThePick { session.showPattern() } }
    }

    /// One point's row, never a search of the scan's: this body runs at every pick and at every landing (#1256, #1395).
    private var pickedRow: IndexingResult.Row? {
        guard let result = session.result, session.patterns.pinned.isInside(rows: result.scanRows, columns: result.scanColumns) else { return nil }
        return result.row(at: session.patterns.pinned.index(columns: result.scanColumns))
    }

    /// The picked point's Results row as the table copies it (header and row), nil before a run reaches the point.
    private var pickedRowText: String? {
        guard let result = session.result, let row = pickedRow else { return nil }
        return IndexingTableFormat.copyText([row], method: result.method, scoreTitle: result.scoreTitle)
    }

    private func copiedPickedRow() -> [NSItemProvider] {
        guard let text = pickedRowText else { return [] }
        return [NSItemProvider(object: text as NSString)]
    }
}

// MARK: - The indexed map

/// The result on its layer, one pixel per scan point, growing row by row while Index runs; before a run the mean map dimmed, with the
/// one sentence that says what fills it. A click or a drag picks the point and the pattern pane follows; hovering it only puts the point's
/// solution in the status line.
struct IndexingMapPane: View {
    let session: IndexingSession
    let state: IndexingRoomState
    let dataset: EBSDDataset
    @State var zoomModel = PaneZoomModel()
    private var zp: ZoomPan { zoomModel.state }

    var body: some View {
        VStack(spacing: 6) {
            header
            // The key stands on the ground, never on the map, and its place is there before a run and the same for every layer, so neither
            // Index nor another layer moves the map.
            MapWithKey(aspect: CGFloat(dataset.scanColumns) / CGFloat(dataset.scanRows), slot: .orientation) {
                GeometryReader { geometry in
                    content(in: geometry.size)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                if session.result != nil { IndexingLegend(session: session) }
            }
        }
        .padding(8)
        .clipped()
        // Any press on the pane gives the room the keyboard (from the Results table too); an ancestor of the map's gestures, so it takes none.
        .modifier(SEMMapPress())
    }

    /// "Indexed map · Hough · IPF-Z" ("Dictionary · Refined" for a refinement, D-SEM-109), with "· stale" once the inputs changed
    /// since the run (design §6).
    private var title: String {
        guard let result = session.result else { return "Scan map · mean intensity, not indexed" }
        return "Indexed map · \(session.shownRun?.title ?? result.method.title) · \(session.layer.title)" + (session.isStale ? " · stale" : "")
            + (session.failure == nil ? "" : " · failed")
    }

    /// "4120 of 4125 indexed" once a run has ended, "stopped at row 12 of 55 · 4100 indexed" after Stop, "failed at …" after a
    /// failure; nil while a run is in flight, whose progress is the toolbar's busy line alone (#1061), before any run, and while the line above
    /// the picture says it (#1348). The counts never grouped (`IndexingInfoFormat.count`).
    private var count: String? {
        guard let result = session.result, !session.isIndexing, !session.isRefining, !session.showsFinishedRun else { return nil }
        return IndexingInfoFormat.mapCount(result, stopped: session.wasStopped, failed: session.failure != nil)
    }

    /// The heading names the pane and its size only (#1061: a progress bar and the run's count beside the title cut it to "Indexed
    /// ma…"); the count of the run on screen is the secondary line under it.
    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.headline).lineLimit(1)
                    .help(title)
                    .accessibilityIdentifier("indexing.map.title")
                Spacer(minLength: 8)
                Text(verbatim: "\(dataset.scanColumns) × \(dataset.scanRows)")
                    .help("Scan columns × rows")
                    .font(.caption.monospaced()).foregroundStyle(.secondary).fixedSize()
            }
            .frame(height: LayoutPolicy.paneHeaderHeight)
            if let count {
                Text(count)
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(2)
                    .accessibilityIdentifier("indexing.map.count")
            }
        }
    }

    private func content(in size: CGSize) -> some View {
        let box = LayoutPolicy.fitted(in: size, aspect: CGFloat(dataset.scanColumns) / CGFloat(dataset.scanRows))
        let transform = MetalDisplayTransform(paneSize: box, imageBox: box, zoom: zp.drawZoom, offset: zp.effectiveOffset)
        let geometry = MarkGeometry(transform: transform, imageWidth: dataset.scanColumns, imageHeight: dataset.scanRows)
        let mode = SEMMapPointer.mode(zoom: zp.effectiveZoom)
        let points = dataset.scanRows * dataset.scanColumns
        let presentation = session.mapPresentation
        return ZStack {
            ZStack {
                if session.showsScalarMap, let canvas = presentation.canvas, canvas.width == dataset.scanColumns, canvas.height == dataset.scanRows {
                    // A scalar layer's values through the Map Display (colormap, window, gamma), as the Patterns room's map.
                    MetalImageView(pixels: canvas.values, width: canvas.width, height: canvas.height, contentVersion: canvas.contentVersion,
                                   colormap: presentation.colormap, displayLo: presentation.displayFractions.low,
                                   displayHi: presentation.displayFractions.high, gamma: Float(presentation.gamma), pixelScale: canvas.scale)
                        .displayTransform(transform)
                        .frame(width: box.width, height: box.height)
                        .allowsHitTesting(false)
                } else if let rgba = session.mapRGBA, rgba.count == points * 4 {
                    // The map as packed RGBA (orix's colours, `IndexingRaster`) through the view's RGBA pipeline.
                    // No scalar plane: the RGBA path reads none (#619).
                    MetalImageView(pixels: [], width: dataset.scanColumns, height: dataset.scanRows,
                                   contentVersion: session.mapVersion, rgba: rgba)
                        .displayTransform(transform)
                        .frame(width: box.width, height: box.height)
                        .allowsHitTesting(false)
                } else {
                    Rectangle().fill(.quaternary).frame(width: box.width, height: box.height)
                }
                // At 1× and below a click or a drag anywhere picks; zoomed in the drag is the pane's pan.
                if mode == .scrub {
                    SEMMapScrubLayer(geometry: geometry, zoomModel: zoomModel) { session.pin($0) }
                }
                SEMScanMarker(position: session.patterns.pinned, geometry: geometry, isHandle: mode == .panAndGrab, identifier: "indexing.map.marker",
                              onColours: session.result != nil && !session.showsScalarMap,
                              pick: { session.pin($0) }, step: { session.step($0) })
            }
            .frame(width: box.width, height: box.height)
            .coordinateSpace(.named(SEMMapPointer.space))
            .clipped()
            .contentShape(Rectangle())
            .border(.separator)
            .zoomPan(zoomModel, box: box, onHover: { phase in hovered(phase, geometry: geometry) })
            .zoomPanWheel(zoomModel, box: box)
            .zoomCommandTarget(zoomModel, isTarget: true)

            if session.result == nil {
                // The empty state: the one verb that fills the map (design §3).
                Text("Index to see the orientations")
                    .font(.title3).foregroundStyle(.secondary)
                    .allowsHitTesting(false)
                    .accessibilityIdentifier("indexing.map.empty")
            }

            PaneFooter {
                // The Map Display's switch hides the bar on a scalar layer; the orientation layers always carry it.
                let hidden = session.showsScalarMap && !presentation.showsScaleBar
                ScaleBar(unitsPerPoint: ImageScaleBar.unitsPerPoint(perPixel: dataset.stepX, imageWidth: dataset.scanColumns, boxWidth: box.width, zoom: zp.drawZoom),
                         unitLabel: EBSDBrowsing.unitLabel(dataset.scanUnit))
                    .opacity(hidden ? 0 : 1)
                    .accessibilityHidden(hidden)
            } trailing: {
                PictureZoomBadge(zoom: zp.drawZoom, hint: SEMMapPointer.zoomHint, identifier: "indexing.map.zoomBadge")
            }
        }
        .frame(width: box.width, height: box.height)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("indexing.map")
        .accessibilityLabel("Indexed map")
        .accessibilityValue(title + (count.map { ", " + $0 } ?? ""))
        .accessibilityHint(ZoomPan.accessibilityHint)
        .zoomPanAccessibilityActions(zoomModel, box: box)
        .pictureZoomControl(zoomModel)
    }

    /// The status line's readout of the point under the pointer (its solution): hovering reads, it never moves the pattern (D-SEM-110).
    private func hovered(_ phase: HoverPhase, geometry: MarkGeometry) {
        switch phase {
        case .active(let p) where SEMMapPointer.isOnImage(p, geometry: geometry):
            state.readout = session.readout(at: SEMMapPointer.position(at: p, geometry: geometry))
        case .active, .ended:
            state.readout = nil
        }
    }
}

// MARK: - The legend

/// The map's key on the ground beside it (`MapWithKey`; design §3, D-SEM-96): the IPF colour key of each point group for an IPF layer, the
/// Euler key's angle ranges for Euler, the phases' colours for the Phase layer, each with the black points no solution was found for; the
/// colour bar of the Map Display's colormap and window for a scalar layer, with what its grey stands for.
private struct IndexingLegend: View {
    let session: IndexingSession

    var body: some View {
        Group {
            if let result = session.result {
                if session.showsScalarMap { scalarKey(result) } else { pointwiseKey(result) }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("indexing.map.legend")
    }

    @ViewBuilder private func scalarKey(_ result: IndexingResult) -> some View {
        let title = result.scalarTitle(session.layer)
        if session.mapPresentation.canvas?.rawRange == nil {
            Text(verbatim: "\(title): no point has a value").font(.caption2).foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                MapQuantityBar(presentation: session.mapPresentation, unitLabel: title)
                if let masked = session.mapMaskedWords {
                    Text(masked)
                        .font(.caption2).foregroundStyle(.secondary)
                        .accessibilityLabel(masked.replacingOccurrences(of: "grey:", with: "grey marks points"))
                }
            }
        }
    }

    @ViewBuilder private func pointwiseKey(_ result: IndexingResult) -> some View {
        let groups = result.phases.compactMap(\.pointGroupName).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        let notIndexed = result.reachedCount - result.indexedCount
        if session.layer.direction != nil {
            IndexingIPFKey(session: session, layer: session.layer, groups: groups, notIndexed: notIndexed)
        } else if session.layer == .euler {
            // orix's Euler key has no picture: each angle's range in its channel, per point group.
            VStack(alignment: .leading, spacing: 4) {
                ForEach(groups, id: \.self) { name in
                    if let group = PointGroup.named(name) {
                        let words = IndexingColorKey.eulerWords(group)
                        Text(verbatim: groups.count > 1 ? "Euler · \(name) · \(words)" : "Euler · \(words)")
                            .font(.caption2.monospacedDigit())
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if notIndexed > 0 { MapKeyRow.notIndexed(notIndexed) }
            }
        } else if session.layer == .phase {
            // One column while the strip under the map holds it, else two.
            let phases = result.phases, half = (phases.count + 1) / 2
            ViewThatFits(in: .vertical) {
                phaseRows(phases[...], notIndexed: notIndexed)
                HStack(alignment: .top, spacing: 16) {
                    phaseRows(phases.prefix(half), notIndexed: 0)
                    phaseRows(phases.dropFirst(half), notIndexed: notIndexed)
                }
            }
        }
    }

    private func phaseRows(_ phases: ArraySlice<IndexingPhase>, notIndexed: Int) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(phases) { phase in MapKeyRow(colour: phase.colorRGB, text: phase.name) }
            if notIndexed > 0 { MapKeyRow.notIndexed(notIndexed) }
        }
    }
}

/// The sizes of the indexed map's IPF keys in the strip under a map (`MapKeyPlacement.Slot.orientation`).
enum IndexingKeyLayout {
    /// Between two keys, and over the line of the points not indexed.
    static let gap: CGFloat = 12
    static let lineSpacing: CGFloat = 4
    /// That line's height: a swatch and its words.
    static let line: CGFloat = 14
    /// A key's height, without its corners' names, when the strip holds that line too.
    static let narrowHeight = MapKeyPlacement.Slot.orientation.strip - 2 * MapsKeyLayout.band - lineSpacing - line
}

/// The IPF colour key of each of `groups` (orix point group names) on IPF layer `layer`, each with its corners' directions and named when
/// there are several, and what the black points are. In the strip under a map: one row, and where the map is too narrow for it smaller keys
/// with the points not indexed on a line of their own. In the column beside a map: over each other, smaller where one is too wide for the
/// column. The indexed map's key and Compare's.
struct IndexingIPFKey: View {
    let session: IndexingSession
    let layer: IndexingLayer
    let groups: [String]
    let notIndexed: Int

    var body: some View {
        ViewThatFits(in: [.horizontal, .vertical]) {
            HStack(alignment: .center, spacing: IndexingKeyLayout.gap) {
                notIndexedRow
                keys(height: LayoutPolicy.indexingKeyHeight)
            }
            // Before the strip's one row of smaller keys, which is too wide for a column: over each other, at their full size or, when one of
            // them is a wide sector (6/mmm), all at the strip's smaller size. A strip is too low for either.
            column(keyHeight: LayoutPolicy.indexingKeyHeight)
            column(keyHeight: IndexingKeyLayout.narrowHeight)
            narrowStrip
            // More point groups than a narrow strip holds: they scroll, none is cut off.
            ScrollView(.horizontal) { narrowStrip }
        }
    }

    private func column(keyHeight: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: IndexingKeyLayout.lineSpacing) {
            keys(height: keyHeight)
            notIndexedRow
        }
    }

    private var narrowStrip: some View {
        VStack(alignment: .leading, spacing: IndexingKeyLayout.lineSpacing) {
            HStack(alignment: .center, spacing: IndexingKeyLayout.gap) { keys(height: IndexingKeyLayout.narrowHeight) }
            notIndexedRow
        }
    }

    @ViewBuilder private var notIndexedRow: some View {
        if notIndexed > 0 { MapKeyRow.notIndexed(notIndexed) }
    }

    private func keys(height: CGFloat) -> some View {
        ForEach(groups, id: \.self) { name in
            if let key = session.keyImages[name] {
                let labels = session.keyLabels[name] ?? []
                HStack(spacing: 2) {
                    if groups.count > 1 { Text(verbatim: name).font(.caption2).foregroundStyle(.secondary) }
                    IPFKeyCell(image: key, labels: labels, pointGroup: name,
                               width: height * CGFloat(key.width) / CGFloat(max(key.height, 1)))
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(IPFKeySpeech.label(title: "\(layer.title) colour key of point group \(name)",
                                                       corners: labels.map { ($0.text, $0.colour) }))
            }
        }
    }
}

// MARK: - The pattern pane

/// The pattern at the picked position as the indexer reads it, with its detected bands drawn over it.
struct IndexedPatternPane: View {
    let session: IndexingSession
    let dataset: EBSDDataset
    @State var zoomModel = PaneZoomModel()
    private var zp: ZoomPan { zoomModel.state }

    var body: some View {
        VStack(spacing: 6) {
            header
            GeometryReader { geometry in
                content(in: geometry.size)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(8)
        .clipped()
    }

    private var title: String {
        guard let position = session.patternPosition else { return "Pattern" }
        return EBSDBrowsing.patternTitle(position) + " · as indexed"
    }

    private var rows: Int { session.patternShape.rows > 0 ? session.patternShape.rows : dataset.patternRows }
    private var columns: Int { session.patternShape.columns > 0 ? session.patternShape.columns : dataset.patternColumns }

    private var header: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.headline).lineLimit(1)
                .accessibilityIdentifier("indexing.pattern.title")
            Spacer(minLength: 8)
            if let why = session.patternFailure {
                Text(why).font(.caption).foregroundStyle(.secondary).lineLimit(1).help(why)
            }
            Text(verbatim: "\(columns) × \(rows)")
                .help("Pattern columns × rows as indexed, in detector pixels")
                .font(.caption.monospaced()).foregroundStyle(.secondary).fixedSize()
        }
        .frame(height: LayoutPolicy.paneHeaderHeight)
    }

    private func content(in size: CGSize) -> some View {
        let box = LayoutPolicy.fitted(in: size, aspect: CGFloat(columns) / CGFloat(rows))
        let presentation = session.patternPresentation
        let transform = MetalDisplayTransform(paneSize: box, imageBox: box, zoom: zp.drawZoom, offset: zp.effectiveOffset)
        let geometry = MarkGeometry(transform: transform, imageWidth: columns, imageHeight: rows)
        return ZStack {
            Group {
                if let canvas = presentation.canvas {
                    MetalImageView(pixels: canvas.values, width: canvas.width, height: canvas.height, contentVersion: canvas.contentVersion,
                                   colormap: presentation.colormap, displayLo: presentation.displayFractions.low,
                                   displayHi: presentation.displayFractions.high, gamma: Float(presentation.gamma), pixelScale: canvas.scale)
                        .displayTransform(transform)
                        .allowsHitTesting(false)
                } else {
                    Rectangle().fill(.quaternary)
                }
                // The Kikuchi simulation of the run's solution here, under the detected bands (IndexingSimulationOverlay.swift).
                if case .success(let overlay)? = session.simulationOverlay {
                    KikuchiOverlayLayer(pattern: overlay, settings: session.patterns.overlaySettings, geometry: geometry, size: box, ids: .indexing,
                                        isDotted: true)
                }
                if session.showsDetectedBands, !session.detectedBands.isEmpty {
                    DetectedBandsOverlay(bands: session.detectedBands, geometry: geometry)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: box.width, height: box.height)
            .clipped()
            .contentShape(Rectangle())   // the image and the overlay take no hits: the pane itself pans, zooms and fits
            .border(.separator)
            .zoomPan(zoomModel, box: box)
            .zoomPanWheel(zoomModel, box: box)

            PaneFooter {
                ScaleBar(unitsPerPoint: ImageScaleBar.unitsPerPoint(perPixel: 1, imageWidth: columns, boxWidth: box.width, zoom: zp.drawZoom),
                         unitLabel: "px")
                    .opacity(presentation.showsScaleBar ? 1 : 0)
                    .accessibilityHidden(!presentation.showsScaleBar)
            } trailing: {
                PictureZoomBadge(zoom: zp.drawZoom, hint: SEMMapPointer.zoomHint, identifier: "indexing.pattern.zoomBadge")
            }
        }
        .frame(width: box.width, height: box.height)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("indexing.pattern")
        .accessibilityLabel("Pattern as indexed")
        .accessibilityValue(title)
        .accessibilityHint(ZoomPan.accessibilityHint)
        .zoomPanAccessibilityActions(zoomModel, box: box)
        .pictureZoomControl(zoomModel)
    }
}

/// The detected bands' centre lines through the pane's geometry (they keep their place at any zoom), in the inks of the Diffraction room's
/// spots: a band the solution matched solid in `MarkInk.spot` with its family on a label plate, one it did not dashed in
/// `MarkInk.unexplained`, so the two differ by more than colour. Stroked through `SEMOverlayStyle`: every band's solid dark track first,
/// then the lines on top, so a dashed line reads on an unbroken track and no track cuts a line where two bands cross.
private struct DetectedBandsOverlay: View {
    let bands: [IndexedBand]
    let geometry: MarkGeometry

    private func point(_ p: SIMD2<Double>) -> CGPoint { geometry.panePoint(of: ImagePoint(x: p.x, y: p.y)) }

    private func path(_ matched: Bool) -> Path {
        Path { path in
            for band in bands where band.isMatched == matched {
                guard let start = band.start, let end = band.end else { continue }
                path.move(to: point(start))
                path.addLine(to: point(end))
            }
        }
    }

    var body: some View {
        ZStack {
            path(false).stroke(Color.black.opacity(SEMOverlayStyle.haloOpacity), style: SEMOverlayStyle.halo)
            path(true).stroke(Color.black.opacity(SEMOverlayStyle.haloOpacity), style: SEMOverlayStyle.halo)
            path(false).stroke(MarkInk.unexplained.color, style: SEMOverlayStyle.line(dashed: true))
            path(true).stroke(MarkInk.spot.color, style: SEMOverlayStyle.line(dashed: false))
            // The families on their dark plates, placed from the strongest band down so no plate covers another (#1059): a band
            // whose label finds no free spot on its line is left unlabelled (the Bands table names it).
            Canvas { context, size in
                let labelled = bands.filter { $0.isMatched && $0.start != nil && $0.end != nil }.sorted { $0.id < $1.id }
                let words = labelled.map { band in
                    context.resolve(Text(band.family ?? "").font(PictureLook.labelFont.monospacedDigit()).foregroundStyle(.white))
                }
                let measured = words.map { $0.measure(in: CGSize(width: 200, height: 40)) }
                let plates = measured.map { CGSize(width: $0.width + 2 * SEMOverlayStyle.plateHorizontalPadding,
                                                   height: $0.height + 2 * SEMOverlayStyle.plateVerticalPadding) }
                let spots = labelled.map { band in EBSDOverlayLabels.bandSpots(from: point(band.start ?? .zero), to: point(band.end ?? .zero)) }
                for placed in EBSDOverlayLabels.place(sizes: plates, spots: spots, in: CGRect(origin: .zero, size: size)) {
                    context.fillLabelPlate(placed.frame)
                    context.draw(words[placed.index], at: CGPoint(x: placed.frame.midX, y: placed.frame.midY))
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Detected bands")
        .accessibilityValue(IndexingInfoFormat.matchedBands(bands.filter(\.isMatched).count, of: bands.count))
        .accessibilityIdentifier("indexing.pattern.overlay")
    }
}

// MARK: - The tables

/// Beside the Results: the best match of a dictionary run, the bands of a Hough run. A view of its own, so that the room's body, which
/// lays out every pane, does not run each time a run lands rows (#1395).
private struct IndexingBesideTheResults: View {
    let session: IndexingSession

    var body: some View {
        if (session.result?.method ?? session.method) == .dictionary {
            IndexingBestMatchPane(session: session)
        } else {
            IndexingBandsTable(session: session)
        }
    }
}

/// "Results · Dictionary · Refined": the run on screen named as the map's title names it (`IndexingInfoFormat.resultsHeading`); its
/// phases and PC are the secondary line (`resultsDetail`, #1061: in one heading they ran to "PC (0,4…").
private struct IndexingResultsHeading: View {
    let session: IndexingSession

    private var header: String {
        guard let result = session.result else { return "Results" }
        return IndexingInfoFormat.resultsHeading(run: session.shownRun?.title ?? result.method.title)
    }

    private var detail: String? {
        session.result.map { IndexingInfoFormat.resultsDetail($0, projectionCentre: session.resultProjectionCenter) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(header)
                .font(.headline).lineLimit(1)
                .frame(height: LayoutPolicy.paneHeaderHeight)
                .accessibilityIdentifier("indexing.results.title")
            if let detail {
                Text(detail)
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    .help(detail)
                    .accessibilityIdentifier("indexing.results.detail")
            }
        }
    }
}

/// What the empty Results table says: how it fills, or that a large scan's rows come when its run ends.
private struct IndexingResultsEmpty: View {
    let session: IndexingSession

    var body: some View {
        if let words {
            Text(words).foregroundStyle(.secondary).allowsHitTesting(false)
        }
    }

    private var words: String? {
        guard let result = session.result else { return "Index fills this table, one row per scan point" }
        guard session.isIndexing, result.pointCount > IndexingTableFormat.largeScan else { return nil }
        return "The rows of a scan this large are listed when the run ends"
    }
}

/// One row per point reached (design §3, the Results tab): sortable by any column; a row clicked picks its pattern, and the picked
/// point's row is selected; ⌘C copies the selected rows (⌘A: all) as TSV in the table's order (`IndexingTableFormat`, D-SEM-96). The
/// rows are rebuilt as the run lands them, every twentieth of the scan and once at its end; a large scan's once at its end
/// (`IndexingTableFormat.listedRows`). The body reads nothing of the run: SwiftUI would go over every row each time rows land (#1395).
/// What follows the run is in the heading, the empty table's words and `FollowsTheRun`.
struct IndexingResultsTable: View {
    let session: IndexingSession
    let dataset: EBSDDataset
    @State private var rows: [IndexingResult.Row] = []
    /// The run the rows are of, as its columns and the copied text need it.
    @State private var listed: Listed?
    @State private var selection: Set<IndexingResult.Row.ID> = []
    @State private var sortOrder = [KeyPathComparator(\IndexingResult.Row.id)]
    @FocusState private var tableFocused: Bool
    @State private var personPicked = false

    /// The table's selection as the person sets it: a click (or ⇧/⌘-click) writes it and, once the change lands, takes the keyboard
    /// for the table, as AppKit's click makes the clicked view first responder; the pick selecting its row (`SelectsThePickedRow`) writes
    /// `selection` itself and leaves the keys with the map (#353).
    private var picks: Binding<Set<IndexingResult.Row.ID>> {
        Binding(get: { selection }, set: { picked in
            personPicked = true
            selection = picked
        })
    }

    private struct Listed {
        let method: IndexingMethod
        let scoreTitle: String
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            IndexingResultsHeading(session: session)
            table
            .focused($tableFocused)
            .onCopyCommand(perform: selection.isEmpty ? nil : { copied() })
            .overlay { IndexingResultsEmpty(session: session) }
            .accessibilityIdentifier("indexing.results")
        }
        .padding(8)
        .modifier(FollowsTheRun(session: session, order: sortOrder, refresh: refresh))
        .onChange(of: selection) { _, picked in
            if personPicked, !picked.isEmpty { tableFocused = true }   // as the EELS edges table (294de6a)
            personPicked = false
        }
        .onChange(of: selection) { old, new in
            // A row's id is its point's index in map order: its position without a search of the rows (#623).
            guard let id = IndexingTableFormat.pinTarget(old: old, new: new), session.result?.hasRow(id) == true else { return }
            let position = EBSDPosition(row: id / dataset.scanColumns, column: id % dataset.scanColumns)
            guard position != session.patterns.pinned else { return }
            session.pin(position)
        }
        .modifier(SelectsThePickedRow(session: session, columns: dataset.scanColumns, selection: $selection))
    }

    /// A Hough result's columns (CI, fit, matched bands, pattern quality) or a dictionary result's (the score, the simulation index, the
    /// orientation similarity).
    @ViewBuilder private var table: some View {
        if let result = listed, result.method == .dictionary {
            Table(rows, selection: picks, sortOrder: $sortOrder) {
                TableColumn("Row", value: \.row) { Text(verbatim: "\($0.row)").monospacedDigit() }
                    .width(min: LayoutPolicy.ebsdIndexColumn.min, ideal: LayoutPolicy.ebsdIndexColumn.ideal)
                TableColumn(SEMColumnSpeech.header("Col"), value: \.column) { Text(verbatim: "\($0.column)").monospacedDigit() }
                    .width(min: LayoutPolicy.ebsdIndexColumn.min, ideal: LayoutPolicy.ebsdIndexColumn.ideal)
                TableColumn("Phase", value: \.phase)
                    .width(min: LayoutPolicy.ebsdNameColumn.min, ideal: LayoutPolicy.ebsdNameColumn.ideal)
                TableColumn(SEMColumnSpeech.header("φ₁ (°)"), value: \.phi1Key) { Text(IndexingTableFormat.angle($0.phi1)).monospacedDigit() }
                    .width(min: LayoutPolicy.ebsdNumberColumn.min, ideal: LayoutPolicy.ebsdNumberColumn.ideal)
                TableColumn(SEMColumnSpeech.header("Φ (°)"), value: \.capitalPhiKey) {
                    Text(IndexingTableFormat.angle($0.capitalPhi)).monospacedDigit()
                }
                .width(min: LayoutPolicy.ebsdNumberColumn.min, ideal: LayoutPolicy.ebsdNumberColumn.ideal)
                TableColumn(SEMColumnSpeech.header("φ₂ (°)"), value: \.phi2Key) { Text(IndexingTableFormat.angle($0.phi2)).monospacedDigit() }
                    .width(min: LayoutPolicy.ebsdNumberColumn.min, ideal: LayoutPolicy.ebsdNumberColumn.ideal)
                TableColumn(SEMColumnSpeech.header(result.scoreTitle), value: \.confidence) {
                    Text(IndexingTableFormat.fraction($0.confidence)).monospacedDigit()
                }
                .width(min: LayoutPolicy.ebsdNumberColumn.min, ideal: LayoutPolicy.ebsdNumberColumn.ideal)
                TableColumn("Simulation", value: \.simulationIndex) {
                    Text(IndexingTableFormat.simulation($0.simulationIndex)).monospacedDigit()
                }
                .width(min: LayoutPolicy.ebsdNumberColumn.min, ideal: LayoutPolicy.ebsdNumberColumn.ideal)
                TableColumn(SEMColumnSpeech.header("OSM"), value: \.similarityKey) {
                    Text(IndexingTableFormat.angle($0.similarity, digits: 2)).monospacedDigit()
                }
                .width(min: LayoutPolicy.ebsdNumberColumn.min, ideal: LayoutPolicy.ebsdNumberColumn.ideal)
            }
        } else {
            Table(rows, selection: picks, sortOrder: $sortOrder) {
                TableColumn("Row", value: \.row) { Text(verbatim: "\($0.row)").monospacedDigit() }
                    .width(min: LayoutPolicy.ebsdIndexColumn.min, ideal: LayoutPolicy.ebsdIndexColumn.ideal)
                TableColumn(SEMColumnSpeech.header("Col"), value: \.column) { Text(verbatim: "\($0.column)").monospacedDigit() }
                    .width(min: LayoutPolicy.ebsdIndexColumn.min, ideal: LayoutPolicy.ebsdIndexColumn.ideal)
                TableColumn("Phase", value: \.phase)
                    .width(min: LayoutPolicy.ebsdNameColumn.min, ideal: LayoutPolicy.ebsdNameColumn.ideal)
                TableColumn(SEMColumnSpeech.header("φ₁ (°)"), value: \.phi1Key) { Text(IndexingTableFormat.angle($0.phi1)).monospacedDigit() }
                    .width(min: LayoutPolicy.ebsdNumberColumn.min, ideal: LayoutPolicy.ebsdNumberColumn.ideal)
                TableColumn(SEMColumnSpeech.header("Φ (°)"), value: \.capitalPhiKey) {
                    Text(IndexingTableFormat.angle($0.capitalPhi)).monospacedDigit()
                }
                .width(min: LayoutPolicy.ebsdNumberColumn.min, ideal: LayoutPolicy.ebsdNumberColumn.ideal)
                TableColumn(SEMColumnSpeech.header("φ₂ (°)"), value: \.phi2Key) { Text(IndexingTableFormat.angle($0.phi2)).monospacedDigit() }
                    .width(min: LayoutPolicy.ebsdNumberColumn.min, ideal: LayoutPolicy.ebsdNumberColumn.ideal)
                TableColumn(SEMColumnSpeech.header("CI"), value: \.confidence) { Text(IndexingTableFormat.fraction($0.confidence)).monospacedDigit() }
                    .width(min: LayoutPolicy.ebsdNumberColumn.min, ideal: LayoutPolicy.ebsdNumberColumn.ideal)
                TableColumn(SEMColumnSpeech.header("Fit (°)"), value: \.fitKey) {
                    Text(IndexingTableFormat.angle($0.fit, digits: 2)).monospacedDigit()
                }
                .width(min: LayoutPolicy.ebsdNumberColumn.min, ideal: LayoutPolicy.ebsdNumberColumn.ideal)
                TableColumn("Bands", value: \.bands) { Text(verbatim: "\($0.bands)").monospacedDigit() }
                    .width(min: LayoutPolicy.ebsdIndexColumn.min, ideal: LayoutPolicy.ebsdIndexColumn.ideal)
                TableColumn(SEMColumnSpeech.header("PQ"), value: \.patternQualityKey) {
                    Text(IndexingTableFormat.number($0.patternQuality)).monospacedDigit()
                }
                .width(min: LayoutPolicy.ebsdNumberColumn.min, ideal: LayoutPolicy.ebsdNumberColumn.ideal)
            }
        }
    }

    private func refresh() async {
        guard let result = session.result else { rows = []; listed = nil; return }
        let run = Listed(method: result.method, scoreTitle: result.scoreTitle)
        guard IndexingTableFormat.listedRows(of: result, isRunning: session.isIndexing) > 0 else { rows = []; listed = run; return }
        // The comparators and the run are Sendable values, copied for the sort.
        let order = sortOrder
        let made = await offMainActor { result.rows.sorted(using: order) }
        guard !Task.isCancelled else { return }
        rows = made
        listed = run
    }

    /// ⌘C: the selected rows as TSV, in the table's order (the sort on screen), under the column titles.
    private func copied() -> [NSItemProvider] {
        guard let result = listed else { return [] }
        let picked = rows.filter { selection.contains($0.id) }
        guard !picked.isEmpty else { return [] }
        let text = IndexingTableFormat.copyText(picked, method: result.method, scoreTitle: result.scoreTitle)
        return [NSItemProvider(object: text as NSString)]
    }
}

/// Makes the Results rows again as the run lands them or the order changes, built and sorted off the main actor (#623). This modifier
/// alone reads the run, so the table's body does not run at every landing.
private struct FollowsTheRun: ViewModifier {
    let session: IndexingSession
    let order: [KeyPathComparator<IndexingResult.Row>]
    let refresh: @MainActor () async -> Void

    /// What the rows are of: the run (its id, so the Refine switch's swap of a Dictionary run and its refinement, alike in every other
    /// field, rebuilds them; its rows done, and whether it still runs).
    private struct Key: Equatable {
        var run: Int?
        var rowsDone: Int
        var points: Int
        var running: Bool
        var phases: [String]
        var method: IndexingMethod
    }

    private var key: Key? {
        guard let result = session.result else { return nil }
        let landed = IndexingTableFormat.listedRows(of: result, isRunning: session.isIndexing)
        return Key(run: session.shownRun?.id, rowsDone: landed, points: result.pointCount, running: session.isIndexing,
                   phases: result.phases.map(\.name), method: result.method)
    }

    /// What the rows are made from: the run as it has landed and the order on screen.
    private struct RowsRequest: Equatable {
        let key: Key?
        let order: [KeyPathComparator<IndexingResult.Row>]

        // Written out so the fields read as used (the synthesised one hides them from the unused-code scan).
        static func == (a: Self, b: Self) -> Bool { a.key == b.key && a.order == b.order }
    }

    func body(content: Content) -> some View {
        content.task(id: RowsRequest(key: key, order: order)) { await refresh() }
    }
}

/// A point picked elsewhere (the map, a compared map, the arrows) selects its Results row alone, once the pick rests; one already in the
/// selection leaves it. A drag streams picks, and each would walk the rows and redraw the table: this modifier alone reads the pick, so
/// the table's body does not run at the drag's rate, and the walk waits until the pick has rested for `rest`.
private struct SelectsThePickedRow: ViewModifier {
    /// The room, not its result: for a view that held the result every landing copied the scan's solutions, and SwiftUI compared them
    /// one by one with the last (#1395).
    let session: IndexingSession
    let columns: Int
    @Binding var selection: Set<IndexingResult.Row.ID>

    static let rest = Duration.milliseconds(120)

    func body(content: Content) -> some View {
        content.task(id: session.patterns.pinned) {
            guard (try? await Task.sleep(for: Self.rest)) != nil else { return }   // cancelled: the pick moved on
            let pinned = session.patterns.pinned
            let id = pinned.row * columns + pinned.column
            // Whether the picked point has a row, without a search of the rows (#623).
            if !selection.contains(id), session.result?.hasRow(id) == true { selection = [id] }
        }
    }
}

/// A dictionary run's best match at the pattern pane's point (design §3, the Dictionary tab): the simulated pattern of the point's best
/// orientation on the run's detector, from its master pattern, to set beside the experimental pattern; the score and the simulation index
/// in the header. The bottom pane holds no controls: the pattern follows the picked point.
struct IndexingBestMatchPane: View {
    let session: IndexingSession
    @State var zoomModel = PaneZoomModel()
    private var zp: ZoomPan { zoomModel.state }

    private var header: String {
        guard let position = session.bestMatchPosition, let result = session.result, let solution = result.solution(at: position) else {
            return "Best match"
        }
        var words = "Best match · row \(position.row) · col \(position.column)"
        // Against several phases the point's phase, whose dictionary the simulation index counts in (D-SEM-98).
        if result.phases.count > 1, let phase = result.phase(of: solution) { words += " · \(phase.name)" }
        words += " · \(result.scoreTitle) \(IndexingTableFormat.fraction(solution.confidence))"
        if let index = result.simulationIndex(at: position) {
            words += " · simulation \(index)"
            let plans = session.dictionaryPlans
            if plans.indices.contains(solution.phase) { words += " of \(IndexingInfoFormat.count(plans[solution.phase].rotations.count))" }
        }
        return words
    }

    /// What the pane says while it has no pattern to show.
    private var emptyWords: String {
        if let why = session.bestMatchFailure { return why }
        guard let result = session.result, result.method == .dictionary else { return "Index with Dictionary to see each point's best match" }
        if session.isIndexing, result.rowsDone == 0 { return "The best matches land when the dictionary has run" }
        return "This point has no match"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(header)
                .font(.headline).lineLimit(1)
                .frame(height: LayoutPolicy.paneHeaderHeight)
                .accessibilityIdentifier("indexing.bestMatch.title")
            GeometryReader { geometry in
                content(in: geometry.size)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(8)
        .clipped()
    }

    private func content(in size: CGSize) -> some View {
        let presentation = session.bestMatchPresentation
        let canvas = session.bestMatchPosition == nil ? nil : presentation.canvas
        let aspect = canvas.map { CGFloat($0.width) / CGFloat(max($0.height, 1)) } ?? 1
        let box = LayoutPolicy.fitted(in: size, aspect: aspect)
        let transform = MetalDisplayTransform(paneSize: box, imageBox: box, zoom: zp.drawZoom, offset: zp.effectiveOffset)
        return ZStack {
            Group {
                if let canvas {
                    MetalImageView(pixels: canvas.values, width: canvas.width, height: canvas.height, contentVersion: canvas.contentVersion,
                                   colormap: presentation.colormap, displayLo: presentation.displayFractions.low,
                                   displayHi: presentation.displayFractions.high, gamma: Float(presentation.gamma), pixelScale: canvas.scale)
                        .displayTransform(transform)
                        .allowsHitTesting(false)
                } else {
                    Rectangle().fill(.quaternary)
                    Text(emptyWords).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(8)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: box.width, height: box.height)
            .clipped()
            .contentShape(Rectangle())
            .border(.separator)
            .zoomPan(zoomModel, box: box)
            .zoomPanWheel(zoomModel, box: box)
        }
        .frame(width: box.width, height: box.height)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("indexing.bestMatch")
        .accessibilityLabel("Best match")
        .accessibilityValue(canvas == nil ? emptyWords : header)
        .accessibilityHint(ZoomPan.accessibilityHint)
        .zoomPanAccessibilityActions(zoomModel, box: box)
        .pictureZoomControl(zoomModel)
    }
}

/// The detected bands of the pattern on screen (design §3, the Log tab: pyEBSDindex's band list), strongest first, with the family the
/// solution matched each to and its fit. ⌘C copies the selected bands (⌘A: all) as TSV in the table's order (`IndexingTableFormat`,
/// #353). Other bands clear the selection (another point, the same point detected again after new processing or detector settings, a
/// run that matches them), so a rank picked on one detection is never copied from the next, and Copy is never on for a rank the table no
/// longer has. The symbol headers are said in words (`SEMColumnSpeech`, #320).
struct IndexingBandsTable: View {
    let session: IndexingSession
    @State private var selection: Set<IndexedBand.ID> = []
    @FocusState private var tableFocused: Bool

    private var header: String {
        guard let position = session.patternPosition else { return "Bands" }
        let matched = session.detectedBands.filter(\.isMatched).count
        let words = "Bands · row \(position.row) · col \(position.column)"
        return session.detectedBands.isEmpty ? words : words + " · \(matched) of \(session.detectedBands.count) matched"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(header)
                .font(.headline).lineLimit(1)
                .frame(height: LayoutPolicy.paneHeaderHeight)
                .accessibilityIdentifier("indexing.bands.title")
            Table(session.detectedBands, selection: $selection) {
                TableColumn(SEMColumnSpeech.header("#")) { Text(verbatim: "\($0.id)").monospacedDigit() }
                    .width(min: LayoutPolicy.ebsdIndexColumn.min, ideal: LayoutPolicy.ebsdIndexColumn.ideal)
                TableColumn(SEMColumnSpeech.header("ρ (px)")) { Text(IndexingTableFormat.angle($0.rho, digits: 2)).monospacedDigit() }
                    .width(min: LayoutPolicy.ebsdNumberColumn.min, ideal: LayoutPolicy.ebsdNumberColumn.ideal)
                TableColumn(SEMColumnSpeech.header("θ (°)")) { Text(IndexingTableFormat.angle($0.thetaDegrees, digits: 2)).monospacedDigit() }
                    .width(min: LayoutPolicy.ebsdNumberColumn.min, ideal: LayoutPolicy.ebsdNumberColumn.ideal)
                TableColumn("Peak") { Text(IndexingTableFormat.number($0.peak)).monospacedDigit() }
                    .width(min: LayoutPolicy.ebsdNumberColumn.min, ideal: LayoutPolicy.ebsdNumberColumn.ideal)
                TableColumn("Width") { Text(IndexingTableFormat.number($0.width)).monospacedDigit() }
                    .width(min: LayoutPolicy.ebsdNumberColumn.min, ideal: LayoutPolicy.ebsdNumberColumn.ideal)
                TableColumn("Family") { Text(IndexingTableFormat.bandFamily($0.family, isValid: $0.isValid)) }
                    .width(min: LayoutPolicy.ebsdFamilyColumn.min, ideal: LayoutPolicy.ebsdFamilyColumn.ideal)
                TableColumn(SEMColumnSpeech.header("Fit (°)")) { Text(IndexingTableFormat.bandFit($0.fitDegrees)).monospacedDigit() }
                    .width(min: LayoutPolicy.ebsdNumberColumn.min, ideal: LayoutPolicy.ebsdNumberColumn.ideal)
            }
            .focused($tableFocused)
            .onCopyCommand(perform: selection.isEmpty ? nil : { copiedBands() })
            .accessibilityIdentifier("indexing.bands")
        }
        .padding(8)
        .onChange(of: session.detectedBands) { selection = [] }
        // Only the person writes this selection (new bands clear it), so a selection takes the keyboard, as the EELS edges table (#353).
        .onChange(of: selection) { _, picked in if !picked.isEmpty { tableFocused = true } }
    }

    /// ⌘C: the selected bands as TSV, in the table's order (strongest first), under the column titles.
    private func copiedBands() -> [NSItemProvider] {
        let picked = session.detectedBands.filter { selection.contains($0.id) }
        guard !picked.isEmpty else { return [] }
        return [NSItemProvider(object: IndexingTableFormat.bandsCopyText(picked) as NSString)]
    }
}
