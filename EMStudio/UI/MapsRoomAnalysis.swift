//
//  MapsRoomAnalysis.swift
//  Role: what the Maps room shows of its grain analysis and texture (docs/sem/design/orientation-maps-room.md §3-§4, brief P5-04): the
//        boundaries, the selected grain's outline and its slip traces over the map; the Detail panel beside the map (the picked point
//        with the colour key, Pole figures, ODF, Histogram; #1089); the Grains and Slip tables, tabs of the shell's bottom area (#1095);
//        and the inspector's Misorientation, Grains, Slip and Texture sections. Presentation only: the numbers are `MapAnalysis` and
//        `MapTexture`'s (TEMCore), the state `OrientationMapSession`'s (TEMSession), the words `MapsRoomFormat`'s.
//

import ShellControls
import ShellInspector
import ShellLayout
import ShellMetal
import SwiftUI
import TEMCore
import TEMSession

// MARK: - The overlay on the map

/// Grain boundaries (white), phase boundaries (black), the selected grain's outline (the ink of a region) and its slip traces through its
/// centroid (each plane in DefDAP's trace colour), drawn in the map's own pixel coordinates through the pane's zoom. The outline and the
/// traces have the dark edge of every mark on a picture; the boundaries have none, because on a map of small grains it would cover the
/// grains, and their white and black already say which kind each is. The traces carry no
/// labels on the map (#1095: a grain's thirty plates piled over the map's corner): the Slip table names each plane with its trace's
/// angle and colour, which tell the lines apart without the colours too (#799).
struct MapsAnalysisOverlay: View {
    let session: OrientationMapSession
    let geometry: MarkGeometry
    /// Increase Contrast thickens the overlay lines (#799).
    @Environment(\.colorSchemeContrast) var contrast

    var body: some View {
        let high = contrast == .increased
        let boundary = OverlaySignal.width(LayoutPolicy.mapsBoundaryLineWidth, increasedContrast: high)
        Canvas { context, _ in
            if session.showsBoundaries {
                // A phase boundary is wider as well as black (#799).
                context.stroke(path(session.grainBoundaryEdges), with: .color(.white.opacity(0.9)),
                               lineWidth: boundary * OverlaySignal.grainBoundary.widthScale)
                context.stroke(path(session.phaseBoundaryEdges), with: .color(.black),
                               lineWidth: boundary * OverlaySignal.phaseBoundary.widthScale)
            }
            if !session.selectedOutline.isEmpty {
                context.strokeOnPicture(path(session.selectedOutline), with: MarkInk.region.color,
                                        width: OverlaySignal.width(LayoutPolicy.mapsOutlineLineWidth, increasedContrast: high))
            }
            if session.showsSlipTraces, let sampleX = session.document?.sampleX, let row = session.selectedRow, let slip = session.selectedSlip {
                let half = max(3, (Double(row.points)).squareRoot() / 2)
                for plane in slip.planes where plane.traceAngle.isFinite {
                    let d = MapsRoomFormat.traceDirection(plane.traceAngle, sampleX: sampleX) * half
                    var p = Path()
                    p.move(to: geometry.panePoint(of: ImagePoint(x: row.centroid.x - d.x, y: row.centroid.y - d.y)))
                    p.addLine(to: geometry.panePoint(of: ImagePoint(x: row.centroid.x + d.x, y: row.centroid.y + d.y)))
                    context.strokeOnPicture(p, with: Self.traceColour(plane.colour),
                                            width: OverlaySignal.width(LayoutPolicy.mapsTraceLineWidth, increasedContrast: high))
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel(spokenLabel)
    }

    /// "Grain 12 outlined, boundaries shown (grain boundaries white, phase boundaries black), traces (111) in blue, …", "3 grains
    /// outlined, …", or the boundaries alone: what each colour on the overlay means, in words (#356).
    private var spokenLabel: String {
        let boundaries = session.showsBoundaries ? "boundaries shown (grain boundaries white, phase boundaries black)" : "boundaries hidden"
        let count = session.selectedGrains.count
        var text = "Grain " + boundaries
        if count > 1 {
            text = "\(count) grains outlined, " + boundaries
        } else if let grain = session.selectedGrain {
            text = "Grain \(grain) outlined, " + boundaries
        }
        if session.showsSlipTraces, session.selectedRow != nil, let slip = session.selectedSlip,
           let traces = MapsRoomFormat.tracesSpeech(slip.planes) {
            text += ", " + traces
        }
        return text
    }

    /// DefDAP's matplotlib trace colour names as colours.
    static func traceColour(_ name: String) -> Color {
        switch name.lowercased() {
        case "blue": .blue
        case "green": .green
        case "red": .red
        case "purple": .purple
        case "orange": .orange
        case "yellow": .yellow
        case "cyan": .cyan
        case "magenta", "m": .pink
        case "white", "w": .white
        case "gray", "grey": .gray
        case "brown": .brown
        default: .black
        }
    }

    private func path(_ edges: [(SIMD2<Double>, SIMD2<Double>)]) -> Path {
        var p = Path()
        for (a, b) in edges {
            p.move(to: geometry.panePoint(of: ImagePoint(x: a.x, y: a.y)))
            p.addLine(to: geometry.panePoint(of: ImagePoint(x: b.x, y: b.y)))
        }
        return p
    }
}

// MARK: - The Detail panel

/// The Detail of the map: the pictures that sat on it (the picked point, the colour key) and the results pane's pictures (pole figures
/// with the IPF density, ODF sections, histogram), one at a time behind the tabs (`MapsDetailTab`), in a band under the map or in the
/// centre's trailing panel beside it (`MapArrangement`). The Grains table and the slip planes are tables of the bottom area
/// (`MapsTablePane`).
struct MapsDetailPane: View {
    let session: OrientationMapSession
    @Bindable var state: MapsRoomState
    /// The Patterns room's session when the map is on its scan: the Point tab shows its pattern.
    let patterns: EBSDSession?
    let arrangement: MapArrangement

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // The panel's full width, as every segmented control (control-placement §3, #629): MacEMUI's `SegmentedControl`, because a
            // segmented `Picker` keeps its own width whatever frame it is given (the drive of 16 Nov saw it stay 480 pt and centred). Across
            // the whole centre it would be a stripe, so in the band it ends where its four names have their room. Alone in its row, so the
            // tabs keep their width whichever is chosen (#1060): a tab's one choice (the histogram's kind, the texture's phase) is on that
            // tab's own header line.
            SegmentedControl(label: "Detail", segments: MapsDetailTab.allCases.map { .title($0.rawValue) },
                             selection: Binding(get: { MapsDetailTab.allCases.firstIndex(of: state.detailTab) ?? 0 },
                                                set: { if MapsDetailTab.allCases.indices.contains($0) { state.detailTab = MapsDetailTab.allCases[$0] } }))
                .frame(maxWidth: arrangement == .below ? LayoutPolicy.mapsBandTabsWidth : .infinity)
                .accessibilityIdentifier("maps.results.tabs")
                .fixedSize(horizontal: false, vertical: true)
            Group {
                switch state.detailTab {
                case .point: MapsPointTab(session: session, patterns: patterns, arrangement: arrangement)
                case .poleFigures: MapsTextureFigures(session: session, odf: false)
                case .odf: MapsTextureFigures(session: session, odf: true)
                case .histogram: MapsHistogramPane(session: session, state: state)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)   // science: the figures fit (#1060)
        }
        // The tabs stay at the top of the panel whatever its height: centred, they moved with each tab's content and, with the Output pane
        // open, a figure taller than the pane pushed them out of view (drive 2026-11-08). The minimum height of 0 keeps a tall figure from
        // moving the split; the texture figures size themselves to the panel (`MapsTextureLayout`, #1060).
        .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)   // science: no minimum, never a size
        .clipped()
    }
}

// MARK: - The tables in the bottom area

/// A table of the room as a tab of the shell's bottom area beside Output (#1095, #1112), supplied by `WorkspaceView` while the room shows a map.
struct MapsTablePane: View {
    let table: MapsTable
    @Environment(AppState.self) private var appState

    var body: some View {
        switch table {
        case .grains: MapsGrainsTable(session: appState.maps)
        case .slip: MapsSlipTable(session: appState.maps)
        }
    }
}

struct MapsTexturePhasePicker: View {
    let session: OrientationMapSession

    var body: some View {
        let phases = session.texturePhases
        if phases.count > 1 {
            Picker("Phase", selection: Binding(get: { session.texturePhaseID ?? phases[0].id }, set: { _ = session.showTexture(phaseID: $0) })) {
                ForEach(phases, id: \.id) { Text(MapsRoomFormat.phaseName($0.phase, id: $0.id)).tag($0.id) }
            }
            .fixedSize()
            .help("The phase whose texture the figures show")
            .accessibilityIdentifier("maps.texture.phase")
        }
    }
}

// MARK: The grain table

/// One row per grain (design §3, Grains tab): number, phase, size, equivalent diameter, mean orientation, GOS, neighbours. Selecting a row
/// outlines the grain and pins its point nearest its centroid; pinning a point selects its grain. ⌘C copies the selected rows (⌘A: all) as
/// TSV in the table's order (`GrainTableFormat`, #353); the symbol headers are said in words (`SEMColumnSpeech`, #320).
struct MapsGrainsTable: View {
    let session: OrientationMapSession
    @State private var sortOrder = [KeyPathComparator(\GrainRow.id)]
    @State private var rows: [GrainRow] = []
    @FocusState private var tableFocused: Bool
    @State private var personPicked = false

    var body: some View {
        Group {
            if let analysis = session.analysis {
                let unit = EBSDBrowsing.unitLabel(analysis.scanUnit)
                let places = MapsRoomFormat.lengthPlaces(analysis)
                VStack(alignment: .leading, spacing: 4) {
                    // The grain statistics and the settings they were made with: results in the room, not the inspector (#1066).
                    Text(verbatim: MapsRoomFormat.grainHeadline(analysis))
                        .font(.callout.monospacedDigit())
                        .lineLimit(2)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("maps.grains.summary")
                    Text(verbatim: "Made with " + MapsRoomFormat.madeWith(analysis.settings))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                        .accessibilityIdentifier("maps.grains.madeWith")
                    // The person's selection takes the keyboard for the table (#353); a ⌘-click on the map selects grains through the
                    // session and leaves the keys with the map.
                    Table(rows, selection: Binding(get: { session.selectedGrains }, set: { picked in
                        personPicked = true
                        session.selectGrains(picked)
                    }), sortOrder: $sortOrder) {
                        TableColumn("Grain", value: \.id) { Text(verbatim: "\($0.id)").monospacedDigit() }
                            .sized(.grain(among: analysis.table.count))
                        TableColumn("Phase", value: \.phaseName) { Text(verbatim: $0.phaseName).help($0.phaseName) }.sized(.phase)
                        TableColumn("Points", value: \.points) { Text(verbatim: "\($0.points)").monospacedDigit() }.sized(.points)
                        TableColumn(SEMColumnSpeech.header("ECD (\(unit))"), value: \.diameter) {
                            Text(MapsRoomFormat.length($0.diameter, places: places)).monospacedDigit()
                        }
                        .sized(.diameter)
                        TableColumn(SEMColumnSpeech.header("φ₁ (°)"), value: \.phi1) { Text(MapsRoomFormat.angle($0.phi1)).monospacedDigit() }
                            .sized(.fourFigures)
                        TableColumn(SEMColumnSpeech.header("Φ (°)"), value: \.capitalPhi) { Text(MapsRoomFormat.angle($0.capitalPhi)).monospacedDigit() }
                            .sized(.fourFigures)
                        TableColumn(SEMColumnSpeech.header("φ₂ (°)"), value: \.phi2) { Text(MapsRoomFormat.angle($0.phi2)).monospacedDigit() }
                            .sized(.fourFigures)
                        TableColumn(SEMColumnSpeech.header("GOS (°)"), value: \.gosDegrees) {
                            Text(MapsRoomFormat.angle($0.gosDegrees, digits: 2)).monospacedDigit()
                        }
                        .sized(.spread)
                        TableColumn("Schmid") { row in Text(GrainTableFormat.schmid(row, byGrain: session.schmidByGrain)).monospacedDigit() }
                            .sized(.schmid)
                        TableColumn("Neighbours", value: \.neighbours) { Text(verbatim: "\($0.neighbours)").monospacedDigit() }.sized(.neighbours)
                    }
                    .focused($tableFocused)
                    .onCopyCommand(perform: session.selectedGrains.isEmpty ? nil : { copied(unit: unit, places: places) })
                    .onChange(of: session.selectedGrains) { _, picked in
                        // As the EELS edges table (294de6a), after the pick a selected grain moves has run its course (`selectGrain` pins
                        // the grain, and the panes follow): set in this turn, the keys went back to the map (drive, 2026-11-11).
                        if personPicked, !picked.isEmpty { Task { @MainActor in tableFocused = true } }
                        personPicked = false
                    }
                    .accessibilityIdentifier("maps.grains.table")
                }
                .padding(10)
            } else {
                Text(session.isSegmenting ? "Segmenting…" : "Segment the map to list its grains.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityIdentifier("maps.grains.empty")
            }
        }
        .onAppear { refresh() }
        .onChange(of: session.analysis?.table.count) { refresh() }
        .onChange(of: session.analysis?.settings) { refresh() }
        .onChange(of: sortOrder) { rows.sort(using: sortOrder) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("maps.grains")
    }

    private func refresh() { rows = (session.analysis?.table ?? []).sorted(using: sortOrder) }

    /// ⌘C: the selected grains as TSV, in the table's order (the sort on screen), under the column titles.
    private func copied(unit: String, places: Int) -> [NSItemProvider] {
        let picked = rows.filter { session.selectedGrains.contains($0.id) }
        guard !picked.isEmpty else { return [] }
        return [NSItemProvider(object: GrainTableFormat.copyText(picked, unit: unit, slip: session.slip, places: places) as NSString)]
    }
}

/// One slip plane of the picked grain, a row of the Slip table: the numbers and words of `MapsRoomFormat` (`fraction`, `traceText`, `angle`),
/// one per column. `id` is the plane's place in DefDAP's list, the table's first order.
nonisolated struct MapsSlipRow: Identifiable, Equatable, Sendable {
    let id: Int
    /// "(111)".
    let plane: String
    /// DefDAP's trace colour name, as the map draws the trace.
    let colour: String
    let schmid: Double
    /// Degrees from the sample's Y, counter-clockwise; NaN for a plane parallel to the map (no trace).
    let traceDegrees: Double
    /// Degrees between the plane and the map plane.
    let inclinationDegrees: Double

    /// The trace's order in a sort: a plane with no trace after every angle.
    var traceOrder: Double { traceDegrees.isFinite ? traceDegrees : .infinity }
    var colourWord: String { MapsRoomFormat.colourWord(colour) }

    /// The grain's planes in DefDAP's order, in degrees as `MapsRoomFormat.traceText` and `angle` convert them.
    static func rows(_ slip: GrainSlip) -> [MapsSlipRow] {
        slip.planes.enumerated().map { index, plane in
            MapsSlipRow(id: index, plane: plane.label, colour: plane.colour, schmid: plane.schmid,
                        traceDegrees: plane.traceAngle * 180 / .pi, inclinationDegrees: plane.inclination * 180 / .pi)
        }
    }

    /// The Trace cell: "132", or "no trace" for a plane parallel to the map, as `traceText` says it.
    func traceText(locale: Locale = UnitDisplay.reader) -> String {
        traceDegrees.isFinite ? MapsRoomFormat.angle(traceDegrees, digits: 0, locale: locale) : "no trace"
    }
}

/// The picked grain's slip planes as a table of the bottom area (#1095; under the Grains table as about thirty lines of text before, and
/// in the inspector before #1066): per plane a swatch in its trace's colour on the map with the plane, the largest Schmid factor of its
/// systems, the trace's angle and colour, and the inclination, each in `MapsRoomFormat`'s format; sortable by every column. One line says
/// why there is nothing to list.
struct MapsSlipTable: View {
    let session: OrientationMapSession
    @State private var sortOrder = [KeyPathComparator(\MapsSlipRow.id)]
    @State private var rows: [MapsSlipRow] = []

    /// The line in place of the table: Segment first, then a grain to pick, then a phase with no slip systems chosen.
    static func emptyLine(segmented: Bool, picked: Bool) -> String {
        if !segmented { return "Segment the map, then pick a grain for its slip systems." }
        if !picked { return "Pick a grain on the map or in the Grains table for its slip systems." }
        return "No slip systems for this grain's phase: choose them in the inspector's Slip section."
    }

    var body: some View {
        Group {
            if let row = session.selectedRow, let slip = session.selectedSlip {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: "Slip in grain \(row.id) · \(row.phaseName)")
                        .font(.caption).foregroundStyle(.secondary)
                        .accessibilityIdentifier("maps.slip.title")
                    if let document = session.document {
                        Text(verbatim: MapsRoomFormat.traceOrigin(document.sampleX))
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("maps.slip.traceOrigin")
                    }
                    Table(rows, sortOrder: $sortOrder) {
                        TableColumn("Plane", value: \.id) { plane in
                            HStack(spacing: 6) {
                                RoundedRectangle(cornerRadius: 2)
                                    .fill(MapsAnalysisOverlay.traceColour(plane.colour))
                                    .frame(width: LayoutPolicy.regionSwatchSize, height: LayoutPolicy.regionSwatchSize)
                                    .accessibilityHidden(true)
                                Text(verbatim: plane.plane).monospaced()
                            }
                        }
                        TableColumn("Schmid Factor", value: \.schmid) { Text(MapsRoomFormat.fraction($0.schmid)).monospacedDigit() }
                        TableColumn(SEMColumnSpeech.header("Trace (°)"), value: \.traceOrder) { Text($0.traceText()).monospacedDigit() }
                        TableColumn("Colour", value: \.colourWord)
                        TableColumn(SEMColumnSpeech.header("Inclined (°)"), value: \.inclinationDegrees) {
                            Text(MapsRoomFormat.angle($0.inclinationDegrees, digits: 0)).monospacedDigit()
                        }
                    }
                    .accessibilityIdentifier("maps.slip.table")
                }
                .padding(10)
                .onAppear { refresh(slip) }
                .onChange(of: slip) { _, changed in refresh(changed) }
            } else {
                Text(Self.emptyLine(segmented: session.analysis != nil, picked: session.selectedRow != nil))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityIdentifier("maps.slip.empty")
            }
        }
        .onChange(of: sortOrder) { rows.sort(using: sortOrder) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("maps.grains.slip")
    }

    private func refresh(_ slip: GrainSlip) { rows = MapsSlipRow.rows(slip).sorted(using: sortOrder) }
}

extension GrainRow {
    var phi1: Double { euler.x }
    var capitalPhi: Double { euler.y }
    var phi2: Double { euler.z }
}

// MARK: The texture figures

/// The pole figures and the IPF-Z density (Pole figures tab), or the ODF's φ₂ sections (ODF tab), of one phase, each in the inferno
/// colormap from 0 to its own largest density (multiples of a random distribution), which stands over it at the right. The figures share
/// one colour bar, with the phase and how they were made in the words beside or under them (`MapsTextureLayout`).
struct MapsTextureFigures: View {
    let session: OrientationMapSession
    let odf: Bool

    var body: some View {
        Group {
            if let texture = session.texture {
                let figures = odf ? texture.odfSections : texture.poleFigures + (texture.inversePoleFigure.map { [$0] } ?? [])
                let aspect = figures.map { CGFloat($0.raster.height) / CGFloat(max($0.raster.width, 1)) }.max() ?? 1
                let selected = session.selectedOrientations(phaseID: texture.phaseID)
                let picksPhase = session.texturePhases.count > 1
                // The figures take the pane's size, aspect kept, in as many columns as make them largest (#1060: at a fixed 150 pt the
                // strip cut their lower third and the caption mid-word).
                GeometryReader { proxy in
                    let arrangement = MapsTextureLayout.arrangement(count: figures.count, aspect: aspect, picksPhase: picksPhase, in: proxy.size)
                    switch arrangement.words {
                    case .beside:
                        HStack(alignment: .top, spacing: MapsTextureLayout.spacing) {
                            grid(figures, selected: selected, in: arrangement)
                            ScrollView(.vertical) {
                                VStack(alignment: .leading, spacing: MapsTextureLayout.wordsSpacing) {
                                    MapsTexturePhasePicker(session: session)
                                    words(texture)
                                }
                            }
                            .scrollBounceBehavior(.basedOnSize)
                            .frame(minWidth: MapsTextureLayout.wordsWidth, maxWidth: MapsTextureLayout.wordsWidth * 2, alignment: .leading)
                        }
                    case .under:
                        VStack(alignment: .leading, spacing: 0) {
                            // The tab's own header line (#1060): the phase, when the map has more than one.
                            MapsTexturePhasePicker(session: session)
                                .padding(.horizontal, MapsTextureLayout.padding).padding(.top, MapsTextureLayout.wordsSpacing)
                            ScrollView(.vertical) {
                                VStack(alignment: .leading, spacing: MapsTextureLayout.spacing) {
                                    grid(figures, selected: selected, in: arrangement)
                                    words(texture)
                                }
                                .padding(MapsTextureLayout.padding)
                            }
                            .scrollBounceBehavior(.basedOnSize)
                        }
                    }
                }
            } else if session.isTexturing {
                ProgressView("Computing the texture…").controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                // Never blank: no phase to make it for, refused and why, or stopped, with the inspector's Compute Texture (macTEM#410).
                let words = MapsRoomFormat.textureUnavailable(stopped: session.textureStopped, failure: session.textureFailure,
                                                              hasPhases: !session.texturePhases.isEmpty)
                ContentUnavailableView {
                    Label(words.title, systemImage: words.systemImage)
                } description: {
                    Text(words.detail)
                }
                .accessibilityIdentifier("maps.texture.empty")
            }
        }
        .task(id: session.fileName) { _ = session.showTexture() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(odf ? "maps.odf" : "maps.poleFigures")
    }

    private func grid(_ figures: [MapTexture.Figure], selected: [SIMD4<Double>], in arrangement: MapsTextureLayout.Arrangement) -> some View {
        Grid(alignment: .topLeading, horizontalSpacing: MapsTextureLayout.spacing, verticalSpacing: MapsTextureLayout.spacing) {
            ForEach(Array(stride(from: 0, to: figures.count, by: arrangement.columns)), id: \.self) { start in
                GridRow {
                    ForEach(start..<min(start + arrangement.columns, figures.count), id: \.self) { index in
                        MapsTextureFigureCell(figure: figures[index], odf: odf, side: arrangement.side,
                                              markers: MapTexture.poleMarkers(figures[index], orientations: selected))
                            .accessibilityIdentifier("maps.\(odf ? "odf" : "pole").\(index)")
                    }
                }
            }
        }
    }

    /// The scale the figures share and how they were made; the caption wraps.
    private func words(_ texture: MapTexture) -> some View {
        VStack(alignment: .leading, spacing: MapsTextureLayout.wordsSpacing) {
            VStack(spacing: 2) {
                MapsColourBar().frame(height: LayoutPolicy.mapsColourBarHeight)
                HStack(spacing: 4) {
                    Text(verbatim: "0")
                    Spacer(minLength: 0)
                    Text("each figure's maximum")
                }
                .font(.caption2.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: MapsTextureLayout.wordsWidth)
            .accessibilityHidden(true)   // each figure says its maximum
            Text(verbatim: MapsRoomFormat.textureCaption(texture, odf: odf))
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("maps.texture.caption")
        }
    }
}

/// How the Pole figures and ODF tabs fit their figures to the pane (#1060): every figure the same width, aspect kept, in the number of
/// columns that makes them largest while all of them and their words fit the pane. The words (the phase, the shared scale, how the figures
/// were made) stand under the figures or in a column at their right, which leaves the whole height of a low, wide pane, the band under the
/// map, to the figures. Where not even `minimumSide` fits, the figures take the width in as many columns as it holds and the pane scrolls.
/// Pure, so a test pins it.
nonisolated enum MapsTextureLayout {
    enum Words { case under, beside }

    /// Between two figures, and around them when their words stand under them.
    static let spacing: CGFloat = 16
    static let padding: CGFloat = 10
    /// The line over a figure, with its title and its maximum, and the gap to the picture.
    static let titleLine: CGFloat = 14
    static let titleSpacing: CGFloat = 3
    /// The words under the figures: the colour bar with its line, and three lines of caption.
    static let wordsReserve: CGFloat = 8 + 2 + 14 + wordsSpacing + 48
    static let wordsSpacing: CGFloat = 6
    /// The line with the phase, over figures whose words are under them.
    static let phaseLine: CGFloat = 22 + wordsSpacing
    /// The words' column at the figures' right.
    static let wordsWidth: CGFloat = 160
    /// The words go beside the figures only for pictures this much larger, so a pane near the limit keeps its arrangement.
    static let gain: CGFloat = 1.1
    /// A figure narrower than this is not read; the pane scrolls instead.
    static let minimumSide: CGFloat = 64
    /// A figure wider than this gains nothing.
    static let maximumSide: CGFloat = 360

    struct Arrangement: Equatable {
        let columns: Int
        /// Each figure's width; its picture is `side × aspect` tall.
        let side: CGFloat
        let words: Words
    }

    /// The largest arrangement of `count` figures, each `aspect` times as tall as wide, that fits `size`; `picksPhase` when the words
    /// hold the choice of the phase.
    static func arrangement(count: Int, aspect: CGFloat, picksPhase: Bool = false, in size: CGSize) -> Arrangement {
        guard count > 0 else { return Arrangement(columns: 1, side: minimumSide, words: .under) }
        let tall = max(aspect, 0.01)
        func best(_ words: Words) -> Arrangement {
            let room = room(words, picksPhase: picksPhase, in: size)
            return (1...count).reduce(Arrangement(columns: 1, side: 0, words: words)) { best, columns in
                let rows = CGFloat(rowCount(count, columns: columns))
                let byWidth = (room.width - CGFloat(columns - 1) * spacing) / CGFloat(columns)
                let byHeight = ((room.height - (rows - 1) * spacing) / rows - titleLine - titleSpacing) / tall
                let side = min(byWidth, byHeight, maximumSide)
                return side > best.side ? Arrangement(columns: columns, side: side, words: words) : best
            }
        }
        let under = best(.under), beside = best(.beside)
        let larger = beside.side > gain * under.side ? beside : under
        if larger.side >= minimumSide { return larger }
        let width = max(size.width - 2 * padding, minimumSide)
        let columns = min(max(Int((width + spacing) / (minimumSide + spacing)), 1), count)
        let byWidth = (width - CGFloat(columns - 1) * spacing) / CGFloat(columns)
        let row = (size.height - 2 * padding - (picksPhase ? phaseLine : 0) - titleLine - titleSpacing) / tall
        return Arrangement(columns: columns, side: max(min(byWidth, row, maximumSide), minimumSide), words: .under)
    }

    /// What `size` leaves the figures with their words in their place.
    private static func room(_ words: Words, picksPhase: Bool, in size: CGSize) -> CGSize {
        switch words {
        case .under: CGSize(width: size.width - 2 * padding,
                            height: size.height - 2 * padding - (picksPhase ? phaseLine : 0) - spacing - wordsReserve)
        case .beside: CGSize(width: size.width - spacing - wordsWidth, height: size.height)
        }
    }

    /// The size the figures and their words take in `arrangement`, padding included.
    static func contentSize(count: Int, aspect: CGFloat, picksPhase: Bool = false, arrangement: Arrangement) -> CGSize {
        let rows = CGFloat(rowCount(count, columns: arrangement.columns)), columns = CGFloat(min(arrangement.columns, max(count, 1)))
        let figures = CGSize(width: columns * arrangement.side + (columns - 1) * spacing,
                             height: rows * (arrangement.side * aspect + titleLine + titleSpacing) + (rows - 1) * spacing)
        return switch arrangement.words {
        case .under: CGSize(width: figures.width + 2 * padding,
                            height: figures.height + 2 * padding + (picksPhase ? phaseLine : 0) + spacing + wordsReserve)
        case .beside: CGSize(width: figures.width + spacing + wordsWidth, height: figures.height)
        }
    }

    private static func rowCount(_ count: Int, columns: Int) -> Int { (max(count, 1) + columns - 1) / columns }
}

struct MapsTextureFigureCell: View {
    let figure: MapTexture.Figure
    let odf: Bool
    /// The figure's width, from `MapsTextureLayout` (#1060).
    let side: CGFloat
    /// The selected grains' poles in the figure's unit square (macTEM#239), drawn as rings over the density.
    var markers: [SIMD2<Double>] = []

    var body: some View {
        let aspect = CGFloat(figure.raster.height) / CGFloat(max(figure.raster.width, 1))
        VStack(alignment: .leading, spacing: MapsTextureLayout.titleSpacing) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(verbatim: figure.title).font(.caption).layoutPriority(1)
                Spacer(minLength: 0)
                Text(verbatim: "max \(MapsRoomFormat.number(figure.maximum))").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .frame(width: side, height: MapsTextureLayout.titleLine)
            if let image = MapsFigure.textureImage(figure.raster) {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(odf ? .none : .medium)
                    .frame(width: side, height: side * aspect)
                    .overlay(alignment: .topLeading) {
                        if odf {
                            Text(verbatim: "φ₁ →  Φ ↓").font(.caption2).foregroundStyle(.white).padding(2)
                        }
                    }
                    .overlay {
                        if !markers.isEmpty {
                            Canvas { context, size in
                                let r = LayoutPolicy.mapsPoleMarkerRadius
                                for m in markers {
                                    let rect = CGRect(x: m.x * size.width - r, y: m.y * size.height - r, width: 2 * r, height: 2 * r)
                                    context.stroke(Path(ellipseIn: rect), with: .color(.white), lineWidth: 2.5)
                                    context.stroke(Path(ellipseIn: rect), with: .color(.accentColor), lineWidth: 1.5)
                                }
                            }
                            .allowsHitTesting(false)
                        }
                    }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(figure.title), maximum \(MapsRoomFormat.number(figure.maximum)) multiples of random"
                            + (markers.isEmpty ? "" : ", \(markers.count) poles of the selected grains marked"))
    }
}

// MARK: The histogram

/// The Histogram tab (design §3): KAM per point, GOS or equivalent circle diameter per grain, in 40 bins (`MapAnalysis.histogram`),
/// with each selected grain's value ticked under the bars. Bars in the accent colour, counts on the left, the range under them.
struct MapsHistogramPane: View {
    let session: OrientationMapSession
    @Bindable var state: MapsRoomState

    var body: some View {
        Group {
            if let analysis = session.analysis {
                let kind = state.histogramKind
                let histogram = session.histogram(kind) ?? analysis.histogram(kind)
                let ticks = session.selectedRows.compactMap { analysis.histogramValue(kind, of: $0) }
                let unit = kind == .grainSize ? EBSDBrowsing.unitLabel(analysis.scanUnit) : "°"
                VStack(alignment: .leading, spacing: 4) {
                    // The tab's own header line (#1060): what the bars count, then their caption; in the tab row it changed the tabs' width.
                    HStack(spacing: 8) {
                        Picker("Histogram of", selection: $state.histogramKind) {
                            ForEach(MapAnalysis.HistogramKind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        .fixedSize()
                        .help("KAM of every point, or GOS or the equivalent circle diameter of every grain")
                        .accessibilityIdentifier("maps.histogram.kind")
                        Text(verbatim: MapsRoomFormat.histogramCaption(kind, histogram: histogram, unit: unit))
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.tail)
                            .accessibilityIdentifier("maps.histogram.caption")
                    }
                    Canvas { context, size in
                        let counts = histogram.counts
                        guard let top = counts.max(), top > 0, let low = histogram.edges.first, let high = histogram.edges.last, high > low else { return }
                        let barArea = CGRect(x: 0, y: 0, width: size.width, height: size.height - LayoutPolicy.mapsHistogramTickHeight)
                        let w = barArea.width / CGFloat(counts.count)
                        for (k, n) in counts.enumerated() where n > 0 {
                            let h = barArea.height * CGFloat(n) / CGFloat(top)
                            context.fill(Path(CGRect(x: CGFloat(k) * w + 0.5, y: barArea.maxY - h, width: max(w - 1, 1), height: h)),
                                         with: .color(.accentColor.opacity(0.8)))
                        }
                        for v in ticks where v.isFinite {
                            let x = CGFloat((min(max(v, low), high) - low) / (high - low)) * barArea.width
                            var p = Path()
                            p.move(to: CGPoint(x: x, y: barArea.maxY))
                            p.addLine(to: CGPoint(x: x, y: size.height))
                            context.stroke(p, with: .color(.primary), lineWidth: 2)
                        }
                    }
                    .accessibilityElement()
                    .accessibilityLabel(MapsRoomFormat.histogramSpoken(kind, histogram: histogram))
                    .accessibilityValue(MapsRoomFormat.histogramSpeech(histogram, unit: unit, ticks: ticks))
                    .accessibilityIdentifier("maps.histogram.bars")
                    HStack {
                        Text(verbatim: "\(MapsRoomFormat.number(histogram.edges.first ?? 0)) \(unit)")
                        Spacer()
                        Text(verbatim: "\(MapsRoomFormat.number(histogram.edges.last ?? 0)) \(unit)")
                    }
                    .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                }
                .padding(10)
            } else {
                Text(session.isSegmenting ? "Segmenting…" : "Segment the map for its KAM, GOS and grain-size histograms.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("maps.histogram")
    }
}

/// The inferno colour bar the texture figures use.
struct MapsColourBar: View {
    var body: some View {
        if let image = MapsFigure.colourBarImage() {
            Image(decorative: image, scale: 1).resizable().interpolation(.medium)
        }
    }
}

// MARK: - Inspector sections

/// Misorientation (design §4): the KAM's neighbour cut-off. The next Segment uses it.
struct MapsMisorientationSection: View {
    let session: OrientationMapSession

    var body: some View {
        InspectorSection("Misorientation") {
            InspectorRow("KAM maximum") {
                OptionalNumericField(title: "KAM maximum", value: session.analysisSettings.kamMaxDegrees, format: MapsRoomFormat.decimal, unit: "°",
                                     prompt: "5") { v in
                    var s = session.analysisSettings; s.kamMaxDegrees = v; session.setAnalysisSettings(s)
                }
                .help("Kernel average misorientation over the first neighbours of the same phase; a neighbour more misoriented than this is left out")
                .accessibilityIdentifier("maps.kamMax")
            }
            InspectorNote("KAM, GOS and GND appear in the map heading's menu after Segment. GND is DefDAP's Nye-tensor density from the primary phase's structure.")
        }
    }
}

/// Grains (design §4): the boundary angle and the smallest grain, and whether the boundaries show; the statistics are the Grains tab's.
struct MapsGrainsSection: View {
    let session: OrientationMapSession

    var body: some View {
        InspectorSection("Grains") {
            InspectorRow("Boundary") {
                OptionalNumericField(title: "Boundary angle", value: session.analysisSettings.boundaryDegrees, format: MapsRoomFormat.decimal,
                                     unit: "°", prompt: "5") { v in
                    var s = session.analysisSettings; s.boundaryDegrees = v; session.setAnalysisSettings(s)
                }
                .help("Neighbours more misoriented than this are on different grains (DefDAP's find_grains)")
                .accessibilityIdentifier("maps.boundaryAngle")
            }
            InspectorRow("Smallest") {
                OptionalNumericField(title: "Smallest grain", value: Double(session.analysisSettings.minimumSize), format: MapsRoomFormat.whole,
                                     unit: "points", prompt: "10") { v in
                    var s = session.analysisSettings
                    s.minimumSize = v.isFinite ? Int(min(max(v.rounded(), 1), 1e9)) : 10
                    session.setAnalysisSettings(s)
                }
                .help("Regions of fewer points are not grains: they show grey and leave the table")
                .accessibilityIdentifier("maps.minimumSize")
            }
            InspectorRow("Boundaries") {
                Toggle("Show the boundaries", isOn: Binding(get: { session.showsBoundaries }, set: { session.showsBoundaries = $0 }))
                    .toggleStyle(.switch).labelsHidden()
                    .help("Grain boundaries white, phase boundaries black, over the map")
                    .accessibilityIdentifier("maps.showBoundaries")
            }
            // The statistics of the last Segment are the Grains tab's heading (#1066); the inspector keeps the settings.
            if session.analysis != nil {
                if session.analysisIsStale {
                    InspectorWarning("The settings changed: Segment again to apply them.")
                }
            } else {
                InspectorNote("Segment (the toolbar's verb) finds the grains with these settings.")
            }
        }
    }
}

/// Slip: the load axis, each phase's slip systems and whether the traces show; the picked grain's planes are the Slip table's (#1095).
struct MapsSlipSection: View {
    let session: OrientationMapSession

    var body: some View {
        InspectorSection("Slip") {
            InspectorRow("Load") {
                Picker("Load axis", selection: Binding(get: { session.loadDirection }, set: { session.setLoadDirection($0) })) {
                    ForEach(SampleDirection.allCases, id: \.self) { Text("Sample \($0.rawValue.uppercased())").tag($0) }
                }
                .labelsHidden()
                .help("The uniaxial load the Schmid factors are for, along a sample axis")
                .accessibilityIdentifier("maps.slip.load")
            }
            if let document = session.document {
                InspectorRow("X on the map") {
                    Picker("The sample's X on the map", selection: Binding(get: { document.sampleX }, set: { session.setSampleX($0) })) {
                        ForEach(SampleXOnMap.allCases, id: \.self) { Text(MapsRoomFormat.sampleXTitle($0)).tag($0) }
                    }
                    .labelsHidden()
                    .help("Where the sample's X points on the map; Y is a quarter turn counter-clockwise from it. The slip traces and the unit cell follow it.")
                    .accessibilityIdentifier("maps.slip.sampleX")
                }
                InspectorNote("The maker's usual way, not read from the file: up for EDAX and for maps indexed here, left for Oxford and Bruker.")
                ForEach(MapsRoomFormat.indexedPhases(document), id: \.id) { entry in
                    InspectorRow(MapsRoomFormat.phaseName(entry.phase, id: entry.id)) {
                        Picker("Slip systems of \(entry.phase.name)",
                               selection: Binding(get: { session.slipFiles[entry.id] }, set: { session.setSlipFile($0, phaseID: entry.id) })) {
                            Text("None").tag(SlipSystemFile?.none)
                            ForEach(MapsRoomFormat.slipChoices(entry.phase), id: \.self) { Text(MapsRoomFormat.slipTitle($0)).tag(Optional($0)) }
                        }
                        .labelsHidden()
                        .help("DefDAP's slip-system file for this phase")
                        .accessibilityIdentifier("maps.slip.phase.\(entry.id)")
                    }
                }
            }
            InspectorRow("Traces") {
                Toggle("Show the slip traces", isOn: Binding(get: { session.showsSlipTraces }, set: { session.showsSlipTraces = $0 }))
                    .toggleStyle(.switch).labelsHidden()
                    .help("The selected grain's slip-plane traces through its centroid, in DefDAP's colours")
                    .accessibilityIdentifier("maps.slip.traces")
            }
            // The picked grain's planes are the Slip table's, in the bottom area (#1066, #1095); the inspector keeps the settings.
            if session.analysis != nil, session.selectedSlip == nil {
                InspectorNote("Pin a point in a grain, or pick a row of the Grains table, for its Schmid factors and traces in the Slip table.")
            }
        }
    }
}

/// Texture: which phase the Pole figures and ODF tabs show, Compute Texture to make it, and how it is made.
struct MapsTextureSection: View {
    let session: OrientationMapSession

    var body: some View {
        InspectorSection("Texture", startsExpanded: false) {
            let phases = session.texturePhases
            if phases.isEmpty {
                InspectorNote("No indexed phase with a point group.")
            } else {
                InspectorRow("Phase") {
                    Picker("Texture phase", selection: Binding(get: { session.texturePhaseID ?? phases[0].id }, set: { _ = session.showTexture(phaseID: $0) })) {
                        ForEach(phases, id: \.id) { Text(MapsRoomFormat.phaseName($0.phase, id: $0.id)).tag($0.id) }
                    }
                    .labelsHidden()
                    .accessibilityIdentifier("maps.texture.phaseInspector")
                }
                // The in-pane picker exists only with more than one phase, and this one never fires for the phase already picked:
                // after ⌘. the texture is made again here (macTEM#410). One action alone is full width.
                InspectorActionRow {
                    let canCompute = session.canComputeTexture
                    Button("Compute Texture") { _ = session.showTexture() }
                        .disabled(!canCompute)
                        .help(MapsRoomFormat.computeTextureHelp(isTexturing: session.isTexturing, failure: session.textureFailure,
                                                                canCompute: canCompute))
                        .accessibilityIdentifier("maps.texture.compute")
                }
                InspectorNote("Pole figures and the IPF-Z density: orix's pole density function, 1° bins smoothed 5°, upper hemisphere. ODF sections: a de la Vallée Poussin kernel of 10° half-width at 5° nodes.")
            }
        }
    }
}
