//
//  MapsRoom.swift
//  Role: the Maps room (docs/sem/design/orientation-maps-room.md §3, §6; brief P3-04): the map (IPF-Z, IPF-X, IPF-Y, Phase or a
//        property of the file, one pixel per scan point, the marker at the picked point, the scale bar from the step) and its Detail.
//        Presentation only: the pictures and words are `OrientationMaps`' (TEMCore), the state `OrientationMapSession`'s (TEMSession).
//
//  THE ROOM is the Map panel (its heading picks the map; the value under the pointer is the status line's alone) and the Detail
//  (`MapsDetailPane`: the picked point's pattern or unit cell with the colour key, the pole figures, the ODF, the histogram). The map is
//  the data, so it is drawn as large as the centre allows (`MapArrangement`): a wide map takes the full width and the Detail is a band
//  under it (`VerticalPaneSplit`, `MapsRoomLayout.bandKey`), a high one stands beside the Detail panel in the shell's centre
//  (`WorkspaceCentre`, `MapsRoomLayout.centreKey`; #1089, #1095). Each divider is remembered per window. The map is fitted to its panel
//  (`MapsRoomLayout.mapBox`) and nothing is drawn over it but what belongs to it: the boundaries, the picked grain's outline and slip
//  traces, the marker, the scale bar and the zoom badge. The Grains table and the picked grain's slip planes are tabs of the shell's
//  bottom area (`MapsTable`, supplied by `WorkspaceView`).
//
//  P5-04 completes it: Segment (the toolbar's verb) adds the grain analysis' layers (Grains, KAM, GOS, GND, Schmid factor), the boundaries
//  and the selected grain's outline and slip traces over the map, and the Grains and Slip tables, the pole figures and the ODF
//  (`MapsRoomAnalysis.swift`).
//
//  ⌘-click on the map adds the grain under the pointer to the selection, or takes it out (macTEM#239).
//
//  PICK AND KEYS: as the Patterns room (`SEMMapPick.swift`, D-SEM-110): a click or a drag on the map at 1× and below picks the point under
//  it and the pattern or orientation pane follows (zoomed in, the marker's handle); the pointer over the map only writes the status line.
//  The room's root is the one focusable container, given the keyboard by any press on the map: ← → ↑ ↓ step the pick by one (⇧ by ten).
//

import ShellControls
import ShellLayout
import ShellMetal
import ShellSpectroscopy
import SwiftUI
import UniformTypeIdentifiers
import TEMCore
import TEMSession

struct MapsRoom: View {
    @Environment(AppState.self) private var appState
    @State private var showImporter = false

    private var importTypes: [UTType] { EBSDOpening.readableExtensions.compactMap { UTType(filenameExtension: $0) } }

    /// Whether the map is on the open EBSD dataset's scan (its own map, or an Indexing run on it): then the live pattern pane shows its
    /// patterns at the same point.
    private var patternsDataset: EBSDDataset? {
        guard let dataset = appState.ebsd.dataset, appState.maps.isOnScan(of: dataset) else { return nil }
        return dataset
    }

    var body: some View {
        let session = appState.maps
        let state = appState.mapsRoom
        Group {
            if session.isOpening {
                VStack(spacing: 12) {
                    ProgressView().progressViewStyle(.linear).frame(maxWidth: EDXLayout.openingBarWidth)
                        .accessibilityLabel("Opening orientation map")
                    Text("Opening orientation map").font(.headline)
                    Button("Stop") { session.stop() }
                        .keyboardShortcut(.cancelAction)
                        .accessibilityIdentifier("maps.opening.stop")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("maps.opening")
            } else if let document = session.document {
                MapsCentre(session: session, state: state, patterns: patternsDataset.map { _ in appState.ebsd }, map: document.map)
                    .background(PictureStage(), ignoresSafeAreaEdges: [])
                    .id(document.id)
                // The window shows Grains, then Slip, on its own the first time each has something to list (`MapsRoomState.offer`).
                .modifier(MapsOffersTables(session: session, state: state))
            } else {
                ContentUnavailableView {
                    Label("No orientation map open", systemImage: "map")
                } description: {
                    Text("Open an indexed map (.ang, .ctf, an .h5oina saved without patterns, or orix's .h5) or an EBSD pattern file that carries one, or try the demo map from the Help menu.")
                } actions: {
                    Button("Open Orientation Map…") { state.requestImport() }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("maps.openMap")
                }
            }
        }
        .onChange(of: state.importRequest) { showImporter = true }
        .roomImporter(isPresented: $showImporter, types: importTypes)
        .roomExporter(isPresented: Binding(get: { state.isExporting }, set: { state.isExporting = $0 }),
                      data: state.exportData, contentType: state.exportType, defaultFilename: state.exportName,
                      didWrite: { state.didWrite(to: $0) }, didFinish: { state.didFinishExport() })
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("maps.room")
    }
}

// MARK: - The centre

/// The map and its Detail in the arrangement that draws the larger map (`MapArrangement`): the Detail in a band under a wide map, or beside
/// a high one. The map's zoom is held here, so a flip keeps the place looked at and its size on screen.
private struct MapsCentre: View {
    let session: OrientationMapSession
    let state: MapsRoomState
    /// The Patterns room's session when the map is on its scan.
    let patterns: EBSDSession?
    let map: CrystalMap
    @State private var zoomModel = PaneZoomModel()
    @State private var placedBox = CGSize.zero
    /// The arrangement on screen, which gives way only to a clearly larger map; nil before the first layout.
    @State private var shown: MapArrangement?
    /// The room's keyboard, held above the arrangement: a flip rebuilds the map's panel.
    @FocusState private var keyboard: SEMRoomFocus.Target?
    @State private var keys = MapKeysAcrossArrangements()
    @Environment(AppState.self) private var appState

    var body: some View {
        let shape = session.gridShape
        GeometryReader { geometry in
            let arrangement = MapArrangement.choose(aspect: MapsRoomLayout.aspect(columns: shape.columns, rows: shape.rows),
                                                    centre: geometry.size, current: shown)
            Group {
                switch arrangement {
                case .below:
                    // The band has no title: its tabs name what it shows, and its height is the pictures'.
                    VerticalPaneSplit(storageKey: MapsRoomLayout.bandKey, defaultFraction: MapArrangement.mapShare,
                                      resizeLabel: "Resize the map and the detail", topName: "Map",
                                      minimumTop: MapArrangement.mapMinimum, minimumBottom: MapArrangement.bandMinimum) {
                        mapPanel(in: .below)
                    } bottom: {
                        MapsDetailPane(session: session, state: state, patterns: patterns, arrangement: .below)
                            .padding(LayoutPolicy.centrePanelPadding)
                    }
                case .beside:
                    WorkspaceCentre(storageKey: MapsRoomLayout.centreKey, defaultFraction: MapsRoomLayout.defaultFraction,
                                    resizeLabel: "Resize the map and the detail", leadingName: "Map") {
                        mapPanel(in: .beside)
                    } trailing: {
                        CentrePanel(title: "Detail") {
                            MapsDetailPane(session: session, state: state, patterns: patterns, arrangement: .beside)
                        }
                    }
                }
            }
            .onChange(of: geometry.size, initial: true) { _, size in
                if size.width > 0, size.height > 0 { shown = arrangement }
            }
            .onChange(of: keyboard) { _, now in keys.focusChanged(isRoom: now == .room, in: arrangement) }
        }
    }

    /// The map in the frame's panel: the title and the map picker at the right. The point under the pointer stands in the status line, as in
    /// every room; a second time here it was the same words 700 pt above. The keys live on it; the Detail and the bottom area's tables sit
    /// outside this focusable container, so a click in the Grains table keeps the keyboard there (blue rows, ⌘C), as in the EELS room (#353).
    private func mapPanel(in arrangement: MapArrangement) -> some View {
        CentrePanel(title: "Map") {
            MapPane(session: session, state: state, patterns: patterns, map: map, zoomModel: zoomModel, placedBox: $placedBox)
        } controls: {
            MapsMapControls(session: session, staleness: appState.mapsStaleness)
        }
        .modifier(MapsKeyedRoom(session: session, patterns: patterns, keyboard: $keyboard))
        .onAppear {
            // Once the new panel stands, so the arrows go on after a flip.
            if keys.panelAppeared(in: arrangement) { Task { keyboard = .room } }
        }
    }
}

// MARK: - The layout

/// Where the Maps room puts what: the map with its Detail in a band below or in the centre's trailing panel (`MapArrangement`), the Grains
/// and Slip tables as tabs of the shell's bottom area (`MapsTable`), nothing over the map that is not the map's.
nonisolated enum MapsRoomLayout {
    /// The divider between the map and the Detail panel beside it, remembered per window: a key of its own, so the results pane's old
    /// half does not size the Detail panel.
    static let centreKey = CentreSplitModel.storageKey(room: "maps")
    /// The divider over the Detail's band, a share of the height, so it never sizes the panels side by side.
    static let bandKey = "workspace.centre.maps.band"
    /// Side by side, the map takes 60 % until the person drags: it is the data, the Detail panel's pictures need less width than the map.
    static let defaultFraction = 0.6

    /// The map's width over its height; a map without points counts as one point.
    static func aspect(columns: Int, rows: Int) -> CGFloat { CGFloat(max(columns, 1)) / CGFloat(max(rows, 1)) }

    /// The map's box in a panel of `panel` points (the Map panel under its header): the largest box of the map's aspect (columns over
    /// rows) that fits, so the map grows with the window and never leaves the panel.
    static func mapBox(columns: Int, rows: Int, in panel: CGSize) -> CGSize {
        LayoutPolicy.fitted(in: panel, aspect: aspect(columns: columns, rows: rows))
    }
}

/// Selects the room's tables in the bottom area the first time each has something to list (`MapsTable.opening`), on a modifier of its
/// own so the room's body does not read the pick.
private struct MapsOffersTables: ViewModifier {
    let session: OrientationMapSession
    let state: MapsRoomState
    @Environment(AppState.self) private var appState

    func body(content: Content) -> some View {
        content
            .onChange(of: MapsTable.opening(hasGrains: session.analysis != nil, hasSlip: session.selectedSlip != nil), initial: true) { _, tables in
                for table in tables { state.offer(table, in: appState.navigation.panels) }
            }
    }
}

// MARK: - The keys

/// The arrows step the picked point (⇧ ten), on the room's one focusable container (`SEMRoomFocus`); the pattern pane follows when the
/// map has patterns. On the Patterns room's scan the map and the pattern pane name one point: as the room shows, the map takes the point
/// picked in Patterns or Indexing, and the pane follows every change of the map's pick, whatever made it (the map, the arrows, ⌘-click,
/// a Grains-table row). A modifier of its own reads both picks, so the room's body does not run at a drag's rate.
private struct MapsKeyedRoom: ViewModifier {
    let session: OrientationMapSession
    let patterns: EBSDSession?
    let keyboard: FocusState<SEMRoomFocus.Target?>.Binding
    @Environment(AppState.self) private var appState

    func body(content: Content) -> some View {
        content
            .modifier(SEMRoomFocus(held: keyboard))
            .onKeyPress(phases: .down) { press in
                guard let step = PatternsKeys.step(key: press.key, modifiers: press.modifiers) else { return .ignored }
                session.step(step.direction, by: step.count)
                patterns?.pin(session.pinned)
                return .handled
            }
            .onChange(of: patterns?.pinned, initial: true) { appState.mapsFollowPatternsPin() }
            .onChange(of: session.pinned) { appState.followMapsPin() }
    }
}

// MARK: - The map

/// The map panel's controls, at the right of its header: the map picker, and a small spinner while the map is drawn. How many points are
/// not indexed stands with its colour in the map's key (`MapsColourKey`), columns × rows in the toolbar's capsule.
struct MapsMapControls: View {
    let session: OrientationMapSession
    /// Why the map is stale, when it is an Indexing run the room has moved on from (D-SEM-99).
    let staleness: String?

    var body: some View {
        HStack(spacing: 8) {
            // DEPARTURE from control-placement §1 (#1065, approved by Paul 25 Nov 2026): the heading is the map picker, a menu of the
            // map kinds on the same property the inspector's Map row set; the heading names what the pane shows, and choosing it there
            // keeps the inspector to settings. On the frame (#1095) it is the Map panel's control, beside the title "Map".
            Menu {
                Picker("Map", selection: Binding(get: { session.layer }, set: { session.setLayer($0) })) {
                    ForEach(session.layers) { layer in
                        Text(layer.title).tag(layer)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                Text(MapsRoomFormat.layerTitle(session.layer, stale: staleness != nil))
                    .lineLimit(1)
            }
            .menuStyle(.button)
            .buttonStyle(.borderless)
            .menuIndicator(.visible)
            .fixedSize()
            .help(staleness ?? "What the map draws: the IPF colours along a sample axis, the phases, a property of the file, or after Segment a grain map")
            .accessibilityIdentifier("maps.layer")
            if session.isDrawing {
                ProgressView().controlSize(.small).accessibilityLabel("Drawing the map")
            }
        }
    }
}

/// The shown layer, one pixel per scan point, with the picked point's marker: a click or a drag at 1× picks the point (zoomed in, the
/// marker's handle) and the pattern or orientation pane follows; hovering only puts the point's phase, Euler angles and properties in the
/// status line. The content of the map's `CentrePanel`, which draws the header.
struct MapPane: View {
    let session: OrientationMapSession
    let state: MapsRoomState
    /// The Patterns room's session when the map came with its patterns: the pick follows there too.
    let patterns: EBSDSession?
    let map: CrystalMap
    /// The room's, so it outlives a change of the arrangement (`MapsCentre`), and the box the place looked at was last fitted to.
    let zoomModel: PaneZoomModel
    @Binding var placedBox: CGSize
    @State private var isPlaced = false
    private var zp: ZoomPan { zoomModel.state }

    var body: some View {
        GeometryReader { geometry in
            content(in: geometry.size)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .clipped()
        // Any press on the pane gives the room the keyboard; an ancestor of the pick's, the pan's and ⌘-click's gestures, so it takes none.
        .modifier(SEMMapPress())
    }

    private func content(in size: CGSize) -> some View {
        let shape = session.gridShape
        let box = MapsRoomLayout.mapBox(columns: shape.columns, rows: shape.rows, in: size)
        let transform = MetalDisplayTransform(paneSize: box, imageBox: box, zoom: zp.drawZoom, offset: zp.effectiveOffset)
        let geometry = MarkGeometry(transform: transform, imageWidth: shape.columns, imageHeight: shape.rows)
        let mode = SEMMapPointer.mode(zoom: zp.effectiveZoom)
        let presentation = session.propertyPresentation
        return ZStack {
            ZStack {
                if let raster = session.raster, raster.rows == shape.rows, raster.columns == shape.columns {
                    if let rgba = session.rasterRGBA {
                        // An IPF or phase map: packed RGBA through the view's RGBA pipeline.
                        MetalImageView(pixels: [], width: raster.columns, height: raster.rows, contentVersion: session.rasterVersion, rgba: rgba)
                            .displayTransform(transform)
                            .frame(width: box.width, height: box.height)
                            .allowsHitTesting(false)
                    } else if let canvas = presentation.canvas {
                        // A property: the values through the Display section's colormap, window and gamma.
                        MetalImageView(pixels: canvas.values, width: canvas.width, height: canvas.height, contentVersion: canvas.contentVersion,
                                       colormap: presentation.colormap, displayLo: presentation.displayFractions.low,
                                       displayHi: presentation.displayFractions.high, gamma: Float(presentation.gamma), pixelScale: canvas.scale)
                            .displayTransform(transform)
                            .frame(width: box.width, height: box.height)
                            .allowsHitTesting(false)
                    }
                } else {
                    Rectangle().fill(.quaternary).frame(width: box.width, height: box.height)
                }
                if session.analysis != nil {
                    MapsAnalysisOverlay(session: session, geometry: geometry)
                        .frame(width: box.width, height: box.height)
                        .allowsHitTesting(false)
                        .accessibilityIdentifier("maps.grain.outline")
                }
                // At 1× and below a click or a drag anywhere picks, and ⌘-click is the scrub's own; zoomed in the drag is the pane's pan.
                if mode == .scrub {
                    SEMMapScrubLayer(geometry: geometry, zoomModel: zoomModel) { pick($0) } commandClick: { toggle($0) }
                }
                SEMScanMarker(position: session.pinned, geometry: geometry, isHandle: mode == .panAndGrab, identifier: "maps.map.marker",
                              onColours: session.rasterRGBA != nil,
                              pick: { pick($0) }, step: { session.step($0); patterns?.pin(session.pinned) })
            }
            .frame(width: box.width, height: box.height)
            .coordinateSpace(.named(SEMMapPointer.space))
            .clipped()
            .contentShape(Rectangle())
            // ⌘-click adds the grain under the point to the selection, or takes it out (macTEM#239). Zoomed in only, where no scrub is
            // mounted: at 1× and below it is the scrub's, so no gesture over the pick holds a plain click or drag back.
            .highPriorityGesture(SpatialTapGesture().modifiers(.command).onEnded { value in
                guard SEMMapPointer.isOnImage(value.location, geometry: geometry) else { return }
                toggle(SEMMapPointer.position(at: value.location, geometry: geometry))
            }, including: mode == .panAndGrab ? .all : .subviews)
            .border(.separator)
            .zoomPan(zoomModel, box: box, onHover: { phase in hovered(phase, geometry: geometry) })
            .zoomPanWheel(zoomModel, box: box)
            .zoomKeepsScale(zoomModel, box: box)
            .zoomCommandTarget(zoomModel, isTarget: true)
            .onChange(of: box, initial: true) { keepPlace(box) }

            // Over the map only what is the map's (#1089): its scale bar and its zoom. The picked point, the colour key and the number of
            // points not indexed are the Detail's (`MapsPointTab`).
            PaneFooter {
                if map.dx > 0 {
                    ScaleBar(unitsPerPoint: ImageScaleBar.unitsPerPoint(perPixel: map.dx, imageWidth: shape.columns, boxWidth: box.width, zoom: zp.drawZoom),
                             unitLabel: EBSDBrowsing.unitLabel(map.scanUnit))
                }
            } trailing: {
                PictureZoomBadge(zoom: zp.drawZoom, hint: SEMMapPointer.zoomHint, identifier: "maps.map.zoomBadge")
            }
        }
        .frame(width: box.width, height: box.height)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("maps.map")
        .accessibilityLabel("Orientation map, \(session.layer.title)")
        .modifier(ReadoutAccessibilityValue(readout: { state.readout },
                                            fallback: SEMMapPointer.spokenMap(rows: shape.rows, columns: shape.columns, at: session.pinned)))
        .accessibilityHint(ZoomPan.accessibilityHint)
        .zoomPanAccessibilityActions(zoomModel, box: box)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: LayoutPolicy.pictureAlignment)
        .pictureZoomControl(zoomModel)
    }

    /// A flip of the arrangement builds a new pane, so its first box counts from the last pane's; `zoomKeepsScale` follows every later one.
    private func keepPlace(_ box: CGSize) {
        guard box.width > 0, box.height > 0 else { return }
        if !isPlaced {
            isPlaced = true
            zoomModel.update { $0 = $0.keepingScale(from: placedBox, to: box) }
        }
        placedBox = box
    }

    /// A click, a drag or the handle picks `point`; the live pattern pane follows when the map has patterns.
    private func pick(_ point: EBSDPosition) {
        session.pin(point)
        patterns?.pin(session.pinned)
    }

    /// ⌘-click: the grain at `point` joins the selection or leaves it, and the point is picked; the live pattern pane follows.
    private func toggle(_ point: EBSDPosition) {
        session.toggleGrain(at: point)
        patterns?.pin(session.pinned)
    }

    /// The status line's readout of the point under the pointer: hovering reads, it never moves the pick (D-SEM-110).
    private func hovered(_ phase: HoverPhase, geometry: MarkGeometry) {
        switch phase {
        case .active(let p) where SEMMapPointer.isOnImage(p, geometry: geometry):
            state.readout = session.readout(at: SEMMapPointer.position(at: p, geometry: geometry))
        case .active, .ended:
            state.readout = nil
        }
    }
}

// MARK: - The picked point

/// The Detail's Point tab (#1089): the picked point (its pattern or its unit cell) and the colour key of the map shown. In the panel
/// beside the map one stands over the other and they scroll when the panel is short; in the band under the map they stand at its two ends,
/// as high as the band.
struct MapsPointTab: View {
    let session: OrientationMapSession
    /// The Patterns room's session when the map is on its scan.
    let patterns: EBSDSession?
    let arrangement: MapArrangement

    var body: some View {
        switch arrangement {
        case .beside:
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 12) {
                    MapsPointDetail(session: session, patterns: patterns, side: LayoutPolicy.mapsPointSide, isRow: false)
                    Divider()
                    MapsColourKey(session: session, room: nil)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
        case .below:
            GeometryReader { geometry in
                let key = CGSize(width: geometry.size.width * MapsBandLayout.keyShare, height: geometry.size.height)
                HStack(alignment: .top, spacing: 16) {
                    MapsPointDetail(session: session, patterns: patterns, side: MapsBandLayout.pointSide(in: geometry.size), isRow: true)
                    MapsColourKey(session: session, room: key)
                        .frame(maxWidth: key.width, alignment: .trailing)
                        .layoutPriority(1)
                }
                .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
            }
        }
    }
}

/// The sizes in the band under the map: everything as high as the band the person has dragged, the pattern first.
enum MapsBandLayout {
    /// The most of the band's width the colour key takes, so two phases' keys leave the pattern and its words their place.
    static let keyShare: CGFloat = 0.45
    /// The line under a key with its phase or axis, and the line that names the points not indexed, each with its space.
    static let line: CGFloat = 17

    /// The pattern's or the unit cell's side: the band's height, and no more than a third of its width.
    static func pointSide(in band: CGSize) -> CGFloat { max(min(band.height, band.width / 3), 0) }

    /// How wide each of `count` keys of `imageWidth` × `imageHeight` pixels stands beside the others in `room`, with its corner names
    /// around it and `lines` lines of words under it. Never wider than in the figure, never too small to read.
    static func keyWidth(imageWidth: Int, imageHeight: Int, count: Int, lines: Int, in room: CGSize) -> CGFloat {
        let high = (room.height - 2 * MapsKeyLayout.band - CGFloat(lines) * line) * CGFloat(max(imageWidth, 1)) / CGFloat(max(imageHeight, 1))
        let wide = (room.width - CGFloat(max(count, 1) - 1) * keyGap) / CGFloat(max(count, 1)) - 2 * LayoutPolicy.mapsKeyLabelInset
        return min(max(min(high, wide), 32), LayoutPolicy.mapsKeyWidth)
    }
    /// Between two phases' keys.
    static let keyGap: CGFloat = 12
}

/// The picked point in the Detail (#1089; before, an inset on the map, and before #1064 half the room): the pattern there as the Patterns
/// room shows it when the map came with its patterns, else (design §3) the point's unit cell in the sample frame seen down z (x to the
/// right, y down, as the map); with it the point's place, its colour on the map, its phase and its Euler angles.
struct MapsPointDetail: View {
    /// What `OrientationMapSession.orientation(at:)` gives for an indexed point.
    typealias PointOrientation = (phase: CrystalPhase, euler: SIMD3<Double>, rotation: SIMD4<Double>, rgb: SIMD3<Double>, direction: SampleDirection)

    let session: OrientationMapSession
    /// The Patterns room's session when the map is on its scan.
    let patterns: EBSDSession?
    let side: CGFloat
    /// The words beside the picture (the band under the map), not under it.
    let isRow: Bool

    var body: some View {
        let found = session.orientation(at: session.pinned)
        Group {
            if isRow {
                HStack(alignment: .top, spacing: 12) { picture(found); words(found) }
            } else {
                VStack(alignment: .leading, spacing: 6) { picture(found); words(found) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(patterns == nil ? "Orientation at the picked point" : "Pattern at the picked point")
        .accessibilityIdentifier("maps.inset")
    }

    @ViewBuilder private func picture(_ found: PointOrientation?) -> some View {
        if let patterns {
            pattern(patterns)
        } else if let found {
            cell(found)
        } else {
            Text("No indexed point here").font(.caption).foregroundStyle(.secondary)
                .frame(width: side, height: side)
        }
    }

    /// The point's place, then its phase with the point's colour on an IPF or a phase map, and its Euler angles (nothing where the point has no orientation).
    private func words(_ found: PointOrientation?) -> some View {
        let point = session.pinned
        return VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: "row \(point.row) col \(point.column)").foregroundStyle(.secondary)
                .accessibilityIdentifier("maps.orientation.title")
            if let found {
                let swatch = MapsRoomFormat.pointSwatch(session.layer, orientation: found.rgb, phase: found.phase)
                HStack(spacing: 6) {
                    if let swatch { MapKeySwatch(colour: swatch.colour) }
                    // A file may leave its phases without names; the swatch then stands alone.
                    if !found.phase.name.isEmpty { Text(verbatim: found.phase.name).lineLimit(1) }
                }
                .help(swatch?.help ?? "")
                // The angles' symbols are said in words (`SEMColumnSpeech`, #320); what is drawn is unchanged.
                let euler = MapsRoomFormat.eulerValues(found.euler)
                Text(verbatim: MapsRoomFormat.eulerLine(euler)).foregroundStyle(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .accessibilityLabel(SEMColumnSpeech.spokenEuler(euler))
                    .accessibilityIdentifier("maps.orientation.values")
            } else if patterns != nil {
                Text("not indexed").foregroundStyle(.secondary)
            }
        }
        .font(.caption.monospacedDigit())
    }

    /// The Patterns room's pattern at the point, through its own Display (colormap, window, gamma).
    @ViewBuilder private func pattern(_ patterns: EBSDSession) -> some View {
        let presentation = patterns.patternPresentation
        if let canvas = presentation.canvas, canvas.width > 0, canvas.height > 0 {
            let box = LayoutPolicy.fitted(in: CGSize(width: side, height: side), aspect: CGFloat(canvas.width) / CGFloat(canvas.height))
            MetalImageView(pixels: canvas.values, width: canvas.width, height: canvas.height, contentVersion: canvas.contentVersion,
                           colormap: presentation.colormap, displayLo: presentation.displayFractions.low,
                           displayHi: presentation.displayFractions.high, gamma: Float(presentation.gamma), pixelScale: canvas.scale)
                .displayTransform(.identity(box))
                .frame(width: box.width, height: box.height)
                .accessibilityIdentifier("maps.inset.pattern")
        } else {
            Rectangle().fill(.quaternary).frame(width: side, height: side)
        }
    }

    /// The unit cell of the point's phase in the sample frame, far edges first and fainter.
    private func cell(_ found: PointOrientation) -> some View {
        let edges = OrientationMaps.unitCellEdges(phase: found.phase, rotation: found.rotation)
        return Canvas { context, size in
            let scale = min(size.width, size.height) * 0.42
            let centre = CGPoint(x: size.width / 2, y: size.height / 2)
            // Far edges first and fainter, so the cell reads in depth (z into the sample is away from the viewer).
            for (a, b) in edges.sorted(by: { $0.0.z + $0.1.z > $1.0.z + $1.1.z }) {
                var path = Path()
                path.move(to: CGPoint(x: centre.x + a.x * scale, y: centre.y + a.y * scale))
                path.addLine(to: CGPoint(x: centre.x + b.x * scale, y: centre.y + b.y * scale))
                let depth = (a.z + b.z) / 2
                context.stroke(path, with: .color(.primary.opacity(depth > 0 ? 0.35 : 0.9)), lineWidth: depth > 0 ? 1 : 2)
            }
        }
        .frame(width: side, height: side)
        .accessibilityLabel("Unit cell of \(found.phase.name) in the sample frame, IPF-\(found.direction.rawValue.uppercased())")
        .accessibilityIdentifier("maps.orientation.cell")
    }
}

// MARK: - The colour key

/// Where an IPF key and its corner labels sit in the key cell (#725): the key between two label bands, a corner in the key's upper
/// half labelled in the band above it, one in the lower half in the band below, so no label covers the key ("[1̄11]" sat on the
/// triangle's top), and a margin either side for the corners on the key's left and right edges.
struct MapsKeyLayout {
    let imageWidth: Int
    let imageHeight: Int
    var width: CGFloat = LayoutPolicy.mapsKeyWidth

    /// A label line's height (caption2) plus a gap: the band above and below the key.
    static let band: CGFloat = 16

    var keySize: CGSize {
        CGSize(width: width, height: width * CGFloat(imageHeight) / CGFloat(max(imageWidth, 1)))
    }
    var keyOrigin: CGPoint { CGPoint(x: LayoutPolicy.mapsKeyLabelInset, y: Self.band) }
    var cellSize: CGSize {
        CGSize(width: keySize.width + 2 * LayoutPolicy.mapsKeyLabelInset, height: keySize.height + 2 * Self.band)
    }

    /// The centre of the label of the corner at key-image pixel (`column`, `row`).
    func labelCentre(column: Double, row: Double) -> CGPoint {
        let x = keyOrigin.x + CGFloat(column) * keySize.width / CGFloat(max(imageWidth, 1))
        let y = keyOrigin.y + CGFloat(row) * keySize.height / CGFloat(max(imageHeight, 1))
        let upper = row < Double(imageHeight) / 2
        return CGPoint(x: x, y: upper ? keyOrigin.y - Self.band / 2 : max(y, keyOrigin.y + keySize.height) + Self.band / 2)
    }
}

/// The colour key of the map in front, in the Detail's Point tab with the picked point (#1089; on the map's footer it covered the map,
/// #1065): an IPF layer's TSL key of each indexed phase with its corners labelled and what the black points are, Phase's colours with
/// names and point counts, the grain map's one line, or a value layer's colour bar over its window in the Display section's colormap.
struct MapsColourKey: View {
    let session: OrientationMapSession
    /// What the band under the map leaves the key, which then fills its height; nil in the panel, where the key has its own size and two
    /// phases' keys stand over each other when the panel is narrow.
    let room: CGSize?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            switch MapsKeyKind.of(session.layer) {
            case .ipf(let direction):
                if session.keys.isEmpty, session.hasMap {
                    Text("No indexed phase with a point group: no colour key").font(.caption).foregroundStyle(.secondary)
                }
                if room != nil {
                    HStack(alignment: .bottom, spacing: MapsBandLayout.keyGap) { keyCells(direction) }
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .bottom, spacing: MapsBandLayout.keyGap) { keyCells(direction) }
                        VStack(alignment: .leading, spacing: 8) { keyCells(direction) }
                    }
                }
                if session.notIndexedCount > 0 {
                    MapKeyRow.notIndexed(session.notIndexedCount).accessibilityIdentifier("maps.map.notIndexed")
                }
            case .phases:
                phaseLegend
            case .grains:
                Text(verbatim: "Grains · " + (session.analysis.map { "\($0.table.count)" } ?? UnitDisplay.noValue)
                     + " · each its own colour, grey below the smallest, black not indexed")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            case .colourBar:
                colourBar
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("maps.map.key")
    }

    private func keyCells(_ direction: SampleDirection) -> some View {
        ForEach(session.keys) { key in keyCell(key, direction: direction) }
    }

    private var colourBar: some View {
        MapQuantityBar(presentation: session.propertyPresentation, unitLabel: MapsRoomFormat.keyUnit(session.layer))
            .accessibilityIdentifier("maps.map.colourBar")
    }

    private func keyCell(_ key: OrientationMapSession.PhaseKey, direction: SampleDirection) -> some View {
        let axis = "IPF-\(direction.rawValue.uppercased())"
        let width = room.map {
            MapsBandLayout.keyWidth(imageWidth: key.image.width, imageHeight: key.image.height, count: session.keys.count,
                                    lines: session.notIndexedCount > 0 ? 2 : 1, in: $0)
        } ?? LayoutPolicy.mapsDetailKeyWidth
        return VStack(alignment: .center, spacing: 0) {
            IPFKeyCell(image: key.image, labels: key.labels, pointGroup: key.pointGroup, width: width)
            Text(verbatim: session.keys.count > 1 ? "\(key.name) · \(axis)" : axis)
                .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                .frame(maxWidth: width + 2 * LayoutPolicy.mapsKeyLabelInset)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(IPFKeySpeech.label(title: "Colour key of \(key.name), \(axis)", corners: key.labels.map { ($0.text, $0.colour) }))
        .accessibilityIdentifier("maps.key.\(key.phaseID)")
    }

    private var phaseLegend: some View {
        let counts = session.phasePointCounts, total = session.document?.size ?? 0
        return VStack(alignment: .leading, spacing: 3) {
            ForEach(session.document?.phasesInData ?? [], id: \.id) { entry in
                MapKeyRow(colour: entry.phase.drawnRGB,
                          text: MapsRoomFormat.legendLine(entry.phase, id: entry.id, count: counts[entry.id] ?? 0, of: total))
                    .accessibilityIdentifier("maps.legend.\(entry.id)")
            }
        }
    }
}
