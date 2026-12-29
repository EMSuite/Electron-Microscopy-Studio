//
//  MapsRoomState.swift
//  Role: the Maps room's own view state (the import request, the status line's readout, the export in flight) and its words
//        (`MapsRoomFormat`) and figure (`MapsFigure`: the map with its colour key or phase legend and a scale bar, as one PNG). The room's
//        facts are `OrientationMapSession`'s (TEMSession); the pictures and the hover's words `OrientationMaps`' (TEMCore). Window-wide,
//        not saved; composed by `AppState` as `PatternsRoomState` is. P5-04 adds the results pane's tab, the grain table as CSV and the
//        texture figures as one PNG.
//
//  The room's tables, Grains and Slip, are tabs of the shell's bottom area beside Output (#1095, #1112; `ProcessTab`s supplied by
//  `WorkspaceView`), as the Diffraction room's are (#1094, `DiffractionRoomState`): one at a time at full width, chosen in the area's
//  header, under the bar the person drags, with one toggle for the area at the infobar's right end; the window selects each on its
//  own the first time it has something to list (`offer`), once; after that the tab, the toggle and the bar are the person's.
//  Nothing of it is saved, so a new window starts as the first did.
//

import CoreGraphics
import CoreText
import DiffractoOrientation
import Foundation
import ImagoCore
import Observation
import ShellExport
import ShellLayout
import ShellMetal
import UniformTypeIdentifiers
import TEMCore
import TEMSession

@Observable
final class MapsRoomState {
    /// Bumped by every "Open Orientation Map…" gesture; the room presents the open panel when it changes.
    private(set) var importRequest = 0
    /// The status line's cursor readout over the map; nil when the pointer is elsewhere.
    var readout: String?
    /// Whether the save panel is up, and the bytes it writes (made before it opens, as the Patterns room's).
    var isExporting = false
    private(set) var exportData = Data()
    private(set) var exportName = ""
    /// What the save panel writes: the map figure or the texture figure (PNG) or the grain table (CSV).
    private(set) var exportType = UTType.png
    /// The Detail panel's picture (the centre's trailing panel, #1089): the picked point with the colour key, the pole figures, the ODF
    /// or the histogram.
    var detailTab = MapsDetailTab.point
    /// The tables this window has selected on its own in the bottom area (`offer`), each once.
    private(set) var offeredTables: Set<MapsTable> = []
    /// What the Histogram tab counts.
    var histogramKind = MapAnalysis.HistogramKind.kam
    /// The export the save panel is writing, as the session record keeps it once the panel says where (`didWrite`).
    @ObservationIgnored private(set) var pendingRecord: SEMExportedFile?
    /// Told of every file the room writes (`AppState` keeps it in the session record for the Results tray and the report).
    @ObservationIgnored var onWritten: ((SEMExportedFile) -> Void)?

    /// The save panel wrote the export to `url`: the record goes to the session, and the bytes go (#619).
    func didWrite(to url: URL) {
        if let pendingRecord { onWritten?(pendingRecord.written(to: url, at: Date())) }
        didFinishExport()
    }

    /// The save panel is done, written or not: the export's bytes are let go (a map PNG can be hundreds of MB), not kept until the next one.
    func didFinishExport() {
        pendingRecord = nil
        exportData = Data()
    }

    func requestImport() { importRequest &+= 1 }

    /// Selects `table`'s tab in the bottom area the first time the window is asked to (`MapsTable.opening`); a shut area stays shut and
    /// its toggle gets a dot (`offerProcessPane`). A table asked for again is left as it is, so a tab the person picked since is never
    /// undone. As `DiffractionRoomState.offer`, and as there a selection left when the room or its map goes is harmless: the area draws
    /// Output for a tab it does not hold (`ProcessAreaLayout.shownTab`).
    func offer(_ table: MapsTable?, in panels: PanelNavigation) {
        guard let table, !offeredTables.contains(table) else { return }
        offeredTables.insert(table)
        panels.offerProcessPane(table.paneID)
    }

    /// Makes the map figure of the shown layer and opens the save panel, or, with `directory` (the UI journeys' export folder), writes it
    /// there; says why when there is nothing to write. The figure is drawn off the main actor (#251) from what the session shows when the
    /// export is asked for; the record is of that moment too.
    @MainActor func exportMap(from session: OrientationMapSession, format: FigureExport.Format = .png, directory: URL? = nil,
                              report: (String) -> Void) async {
        // A layer just switched to is still being drawn: its picture is waited for, so the figure, its name and its record are of
        // one layer (#1260).
        await session.whenDrawn()
        guard let document = session.document, let raster = session.raster else {
            report("Nothing to export yet: the map has not landed."); return
        }
        let layer = session.layer
        let name = (document.fileName as NSString).deletingPathExtension + " map " + layer.title
        let display = session.propertyPresentation.canvas.map { ExportSnapshot.display(canvas: $0, presentation: session.propertyPresentation) }
        let figure = MapsFigure.MapInput(raster: raster, layer: layer, map: document.map, keys: session.keys, display: display,
                                         fileName: document.fileName,
                                         boundaries: session.showsBoundaries ? (session.grainBoundaryEdges, session.phaseBoundaryEdges) : ([], []),
                                         grainCount: session.analysis?.table.count)
        let fields = MapsRoomFormat.recordFields(of: layer, session: session), methods = MapsRoomFormat.methods(of: layer)
        var record = SEMExportedFile(room: "Maps", what: "Map \(format.title)", source: document.fileName, fields: fields, methods: methods)
        let data: Data
        do {
            if format.isVector {
                // A vector figure (#902) carries its methods record in its metadata as it is drawn; the session keeps no thumbnail of it.
                let methodsRecord = await ExportSnapshot.semRecord(record, sourceURL: document.url, sourceKind: Self.sourceKind(document.source),
                                                                   shape: [document.columns, document.rows])
                data = try await MapsFigure.vector(figure, width: .mm90, format: format, software: ExportSnapshot.provenance(),
                                                   methodsRecord: try methodsRecord?.json())
            } else {
                data = try await Self.mapPNG(figure)
                record.png = data
            }
        } catch {
            report("Export failed: \(error.localizedDescription)"); return
        }
        await write(data, name: name, type: format.isVector ? ExportPanels.contentType(of: format) : .png, record: record, document: document,
                    directory: directory, report: report)
    }

    /// The map figure's PNG, off the main actor: up to 4096 px wide.
    @concurrent nonisolated static func mapPNG(_ figure: MapsFigure.MapInput) async throws -> Data {
        try MapsFigure.png(figure)
    }

    /// The texture figure's PNG, off the main actor.
    @concurrent nonisolated static func texturePNG(_ texture: MapTexture, fileName: String) async throws -> Data {
        try MapsFigure.texturePNG(texture, fileName: fileName)
    }

    /// The grain table as CSV (`MapsRoomFormat.grainsCSV`), to the save panel or the journeys' folder.
    @MainActor func exportGrains(from session: OrientationMapSession, directory: URL? = nil, report: (String) -> Void) async {
        guard let document = session.document, let analysis = session.analysis else {
            report("Nothing to export yet: segment the map first."); return
        }
        let name = (document.fileName as NSString).deletingPathExtension + " grains"
        let csv = MapsRoomFormat.grainsCSV(analysis, slip: session.slip, loadDirection: session.loadDirection)
        var fields = MapsRoomFormat.analysisFields(analysis.settings) + [SEMSessionField("Grains", "\(analysis.table.count)")]
        if !session.slip.isEmpty { fields.append(SEMSessionField("Load", "Sample \(session.loadDirection.rawValue.uppercased())")) }
        let record = SEMExportedFile(room: "Maps", what: "Grains CSV", source: document.fileName, fields: fields,
                                     methods: [.orientationMap, .grains, .gos] + (session.slip.isEmpty ? [] : [.schmid]))
        await write(Data(csv.utf8), name: name, type: .commaSeparatedText, record: record, document: document, directory: directory,
                    report: report)
    }

    /// The Histogram tab's distribution as CSV.
    @MainActor func exportHistogram(from session: OrientationMapSession, directory: URL? = nil, report: (String) -> Void) async {
        guard let document = session.document, let analysis = session.analysis else {
            report("Nothing to export yet: segment the map first."); return
        }
        let kind = histogramKind
        let unit = kind == .grainSize ? analysis.scanUnit : "deg"
        let name = (document.fileName as NSString).deletingPathExtension + " histogram " + kind.rawValue
        let csv = MapsRoomFormat.histogramCSV(kind, histogram: session.histogram(kind) ?? analysis.histogram(kind), unit: unit)
        let methods: [SEMMethod] = switch kind {
        case .kam: [.orientationMap, .kam]
        case .gos: [.orientationMap, .grains, .gos]
        case .grainSize: [.orientationMap, .grains]
        }
        let record = SEMExportedFile(room: "Maps", what: "Histogram CSV", source: document.fileName,
                                     fields: [SEMSessionField("Histogram", kind.rawValue)] + MapsRoomFormat.analysisFields(analysis.settings),
                                     methods: methods)
        await write(Data(csv.utf8), name: name, type: .commaSeparatedText, record: record, document: document, directory: directory,
                    report: report)
    }

    /// The pole figures, the IPF density and the ODF sections of the texture shown, as one PNG, drawn off the main actor (#251).
    @MainActor func exportTexture(from session: OrientationMapSession, directory: URL? = nil, report: (String) -> Void) async {
        guard let document = session.document, let texture = session.texture else {
            report("Nothing to export yet: the texture has not landed."); return
        }
        let name = (document.fileName as NSString).deletingPathExtension + " texture " + texture.phaseName.replacingOccurrences(of: "/", with: "-")
        do {
            let data = try await Self.texturePNG(texture, fileName: document.fileName)
            let figures = texture.poleFigures.map(\.title) + (texture.inversePoleFigure.map { [$0.title] } ?? []) + texture.odfSections.map(\.title)
            let record = SEMExportedFile(room: "Maps", what: "Texture PNG", source: document.fileName,
                                         fields: [SEMSessionField("Phase", texture.phaseName), SEMSessionField("Points", "\(texture.points)"),
                                                  SEMSessionField("ODF points", "\(texture.odfPoints)"),
                                                  SEMSessionField("Figures", figures.joined(separator: ", "))],
                                         methods: [.orientationMap, .texture], png: data)
            await write(data, name: name, type: .png, record: record, document: document, directory: directory, report: report)
        } catch {
            report("Export failed: \(error.localizedDescription)")
        }
    }

    /// Writes to the journeys' folder (the record kept at once) or opens the save panel (the record kept once it has written), the
    /// bytes with their methods record inside (#817, `ExportSnapshot.semExport`); the session's record keeps the figure as written.
    @MainActor private func write(_ made: Data, name: String, type: UTType, record draft: SEMExportedFile, document: OrientationMapSession.Document,
                                  directory: URL?, report: (String) -> Void) async {
        let data = await ExportSnapshot.semExport(made, file: draft, fileExtension: type.preferredFilenameExtension ?? "png",
                                                  sourceURL: document.url, sourceKind: Self.sourceKind(document.source),
                                                  shape: [document.columns, document.rows])
        var record = draft
        if record.png != nil { record.png = data }
        if let directory {
            do {
                let url = try ExportDirectoryFile.write(data, named: name + "." + (type.preferredFilenameExtension ?? "png"), into: directory)
                onWritten?(record.written(to: url, at: Date()))
                report("Exported \(url.lastPathComponent)")
            } catch {
                report("Export failed: \(error.localizedDescription)")
            }
            return
        }
        pendingRecord = record
        exportData = data
        exportName = name
        exportType = type
        isExporting = true
    }

    /// What the methods record calls the map's source: a map file, or the patterns the map was read or indexed from.
    nonisolated static func sourceKind(_ source: OrientationMapSession.Document.Source) -> String {
        source.followsPatterns ? "EBSD patterns" : "orientation map"
    }
}

// MARK: - Words

/// An IPF colour key as VoiceOver hears it: its title, then each labelled corner and the key's colour there, so the colours carry words
/// (#298): "Colour key of Ni, IPF-Z: [001] red, [101] green, [111] blue". A key without labelled corners (not cubic) is its title.
nonisolated enum IPFKeySpeech {
    static func label(title: String, corners: [(direction: String, colour: String)]) -> String {
        let named = corners.filter { !$0.colour.isEmpty }
        return named.isEmpty ? title : title + ": " + named.map { "\($0.direction) \($0.colour)" }.joined(separator: ", ")
    }
}

/// Which colour key the map in front carries on its footer (#1065): each phase's IPF key along the layer's axis, the phases' colours,
/// the grain map's line, or a value layer's colour bar.
nonisolated enum MapsKeyKind: Equatable {
    case ipf(SampleDirection)
    case phases
    case grains
    case colourBar

    static func of(_ layer: OrientationMapLayer) -> MapsKeyKind {
        switch layer {
        case .ipf(let direction): .ipf(direction)
        case .phase: .phases
        case .derived(.grains): .grains
        case .property, .derived: .colourBar
        }
    }
}

nonisolated enum MapsRoomFormat {
    /// The colour beside the picked point's phase and what it says: the point's own on an IPF map, the phase's on the phase map. None on a
    /// map whose colours are neither, where an orientation's colour would look like the phase's.
    static func pointSwatch(_ layer: OrientationMapLayer, orientation: SIMD3<Double>, phase: CrystalPhase) -> (colour: SIMD3<Double>, help: String)? {
        switch MapsKeyKind.of(layer) {
        case .ipf(let direction): (orientation, "The point's colour in the IPF-\(direction.rawValue.uppercased()) key")
        case .phases: (phase.drawnRGB, "The phase's colour on the map")
        case .grains, .colourBar: nil
        }
    }

    /// The methods a map figure of `layer` rests on, for the session report (D-SEM-104).
    static func methods(of layer: OrientationMapLayer) -> [SEMMethod] {
        switch layer {
        case .ipf: [.orientationMap, .ipfColours]
        case .phase, .property: [.orientationMap]
        case .derived(.kam): [.orientationMap, .kam]
        case .derived(.gos): [.orientationMap, .grains, .gos]
        case .derived(.gnd): [.orientationMap, .gnd]
        case .derived(.grains): [.orientationMap, .grains]
        case .derived(.schmid): [.orientationMap, .grains, .schmid]
        }
    }

    /// The Grains and Misorientation sections' settings an analysis ran with, in their words, the numbers in `locale`.
    static func analysisFields(_ settings: MapAnalysisSettings, locale: Locale = UnitDisplay.reader) -> [SEMSessionField] {
        [SEMSessionField("Boundary", "\(UnitDisplay.number(settings.boundaryDegrees, locale: locale))°"),
         SEMSessionField("Smallest", UnitDisplay.count(settings.minimumSize, "point", "points")),
         SEMSessionField("KAM maximum", "\(UnitDisplay.number(settings.kamMaxDegrees, locale: locale))°")]
    }

    /// A map figure's settings for the session report: the layer, and for a layer the analysis makes, the settings it ran with (and the
    /// load axis of the Schmid factors).
    @MainActor static func recordFields(of layer: OrientationMapLayer, session: OrientationMapSession) -> [SEMSessionField] {
        var fields = [SEMSessionField("Layer", layer.title)]
        guard case .derived(let derived) = layer, let analysis = session.analysis else { return fields }
        fields += analysisFields(analysis.settings)
        if derived == .schmid { fields.append(SEMSessionField("Load", "Sample \(session.loadDirection.rawValue.uppercased())")) }
        return fields
    }

    /// The toolbar's detail: "117 × 100 · 2 phases", the map's width × height in points (X before Y, as AZtec's X and Y Cells).
    static func capsuleDetail(_ map: CrystalMap) -> String {
        let (rows, columns) = OrientationMaps.gridShape(map)
        return capsuleDetail(rows: rows, columns: columns, phases: indexedPhases(map).count)
    }

    /// The same from the numbers kept with the document: the toolbar and the results list read it on every pass (#1395).
    static func capsuleDetail(_ document: OrientationMapSession.Document) -> String {
        capsuleDetail(rows: document.rows, columns: document.columns, phases: indexedPhases(document).count)
    }

    private static func capsuleDetail(rows: Int, columns: Int, phases: Int) -> String {
        "\(columns) × \(rows) · \(phases) \(phases == 1 ? "phase" : "phases")"
    }

    /// The indexed phases of the map's points, in id order.
    static func indexedPhases(_ map: CrystalMap) -> [(id: Int, phase: CrystalPhase)] {
        map.phasesInData.entries.filter { $0.id != PhaseList.notIndexedID }
    }

    /// The same without counting the map's points.
    static func indexedPhases(_ document: OrientationMapSession.Document) -> [(id: Int, phase: CrystalPhase)] {
        document.phasesInData.filter { $0.id != PhaseList.notIndexedID }
    }

    /// "Map · IPF-Z", "Map · Phase", "Map · iq"; "Map · IPF-Z · stale" for an Indexing run the room has moved on from (D-SEM-99).
    static func mapTitle(_ layer: OrientationMapLayer, stale: Bool = false) -> String { "Map · " + layerTitle(layer, stale: stale) }

    /// "IPF-Z", "Phase", "iq"; "IPF-Z · stale": the map panel's picker label, beside the panel's title "Map" (#1095).
    static func layerTitle(_ layer: OrientationMapLayer, stale: Bool = false) -> String { layer.title + (stale ? " · stale" : "") }

    /// A value layer's colour bar title: the property's name, or a derived layer's with its unit, "KAM (°)".
    static func keyUnit(_ layer: OrientationMapLayer) -> String {
        switch layer {
        case .derived(let derived): derived.unit.isEmpty ? derived.title : "\(derived.title) (\(derived.unit))"
        default: layer.title
        }
    }

    /// A held map's name in the Source pop-up (design §4: the result, then where it is from): "File · sdss.ang",
    /// "Hough · Indexing room".
    static func sourceTitle(_ document: OrientationMapSession.Document) -> String {
        switch document.source {
        case .mapFile, .patterns: "File · " + document.fileName
        case .indexing(_, let method): method.title + " · Indexing room"
        }
    }

    /// Where the map shown came from, in the Source row when it is the only map held.
    static func sourceWords(_ source: OrientationMapSession.Document.Source) -> String {
        switch source {
        case .mapFile: "The map file"
        case .patterns: "The pattern file's map"
        case .indexing(_, let method): "The Indexing room's \(method.title) run"
        }
    }

    /// The Info tab's note on what the map is.
    static func sourceNote(_ source: OrientationMapSession.Document.Source) -> String {
        switch source {
        case .mapFile:
            "The indexing as the file stores it; no patterns came with it, so the pane beside the map draws each point's unit cell."
        case .patterns:
            "The vendor's or kikuchipy's indexing as the file stores it; the patterns are the Patterns room's."
        case .indexing:
            "The Indexing room's run (the rows it reached), handed over without a file: the crystal map its .ang and .ctf exports are written from; the patterns are the Patterns room's."
        }
    }

    /// A phase's name as the room writes it: the file's, or "phase 2" for an unnamed one.
    static func phaseName(_ phase: CrystalPhase, id: Int) -> String { phase.name.isEmpty ? "phase \(id)" : phase.name }

    // MARK: Analysis words (P5-04)

    // The numbers are in the reader's locale unless the caller passes one (the session report passes `ExportSnapshot.labelLocale`), written
    // as `UnitDisplay` writes every number: printf's digits, no grouping, `UnitDisplay.noValue` where there is none.

    static let decimal = Num.decimalField
    static let whole = Num.wholeField

    static func angle(_ v: Double, digits: Int = 1, locale: Locale = UnitDisplay.reader) -> String {
        UnitDisplay.fixed(v, places: digits, locale: locale)
    }

    static func number(_ v: Double, locale: Locale = UnitDisplay.reader) -> String { UnitDisplay.number(v, digits: 4, locale: locale) }

    static func fraction(_ v: Double, locale: Locale = UnitDisplay.reader) -> String { UnitDisplay.fixed(v, places: 3, locale: locale) }

    /// The orientation pane's Bunge angles (`radians`) in degrees, one decimal each, as the Grains table writes them: ["203.3", "38.8", "171.2"].
    static func eulerValues(_ radians: SIMD3<Double>, locale: Locale = UnitDisplay.reader) -> [String] {
        let d = radians * (180 / Double.pi)
        return [d.x, d.y, d.z].map { angle($0, locale: locale) }
    }

    /// The orientation pane's Euler line from `eulerValues`: "φ₁ 203.3°  Φ 38.8°  φ₂ 171.2°" (`SEMColumnSpeech.spokenEuler` says it).
    static func eulerLine(_ values: [String]) -> String {
        zip(["φ₁", "Φ", "φ₂"], values).map { "\($0) \($1)°" }.joined(separator: "  ")
    }

    /// A grain length in the scan unit (an ECD, a mean intercept) at `places` decimals, one count wherever the room writes one: the
    /// table's column, the summary and the Grains rows read alike ("10,70 · 10,16 · 21,00", where significant digits read "10,7 · 10,16 ·
    /// 21"). The room passes `lengthPlaces(analysis)`.
    static func length(_ v: Double, places: Int = 2, locale: Locale = UnitDisplay.reader) -> String {
        UnitDisplay.fixed(v, places: places, locale: locale)
    }

    /// The decimals of `analysis`'s grain lengths: two, or more where the smallest length the room writes (a grain's ECD, the mean
    /// intercept) would show fewer than three significant digits, as the scan unit is the file's: a 10 nm step in µm reads "0.0113", where
    /// two decimals read "0.01" and a 4 nm step's one-point grain "0.00". One count for the whole table, so the column keeps one width.
    static func lengthPlaces(_ analysis: MapAnalysis) -> Int {
        var smallest = Double.infinity
        for row in analysis.table where row.diameter.isFinite && row.diameter > 0 { smallest = min(smallest, row.diameter) }
        if let intercept = analysis.meanLinealIntercept, intercept.isFinite, intercept > 0 { smallest = min(smallest, intercept) }
        return lengthPlaces(smallest: smallest)
    }

    /// Two decimals, or the decimals three significant digits of `smallest` need (0.5 → 3, 0.0113 → 4); two when it is not a finite
    /// positive length.
    static func lengthPlaces(smallest: Double) -> Int {
        guard smallest.isFinite, smallest > 0 else { return 2 }
        return max(2, 2 - Int(log10(smallest).rounded(.down)))
    }

    /// The orientation pane's Bunge angles from radians, one decimal each as the status line beside it writes them
    /// (`OrientationMaps.degrees`): "φ₁ 12.3°  Φ 44.0°  φ₂ 271.5°", never "-0.0°".
    static func eulerText(_ radians: SIMD3<Double>, locale: Locale = UnitDisplay.reader) -> String {
        eulerLine(eulerValues(radians, locale: locale))
    }

    // Every share is of all the map's points, those not indexed among them, as orix and MTEX list a crystal map: the phases and
    // "Not indexed" make 100 %. Shares of the indexed points alone read "100 %" beside a map with black points.

    /// A phase's point group, its points and its share of the map, as the Phases rows, the phase legend and the Info tab write them:
    /// "m-3m · 3812 points · 92.4 %".
    static func phasePoints(_ phase: CrystalPhase, count: Int, of total: Int, locale: Locale = UnitDisplay.reader) -> String {
        "\(phase.pointGroupName ?? "no point group") · \(pointsAndShare(count, of: total, locale: locale))"
    }

    /// A line of the phase map's legend: "Ni · m-3m · 3812 points · 92.4 %"; the points without an orientation belong to no crystal:
    /// "not indexed · 313 points · 7.6 %".
    static func legendLine(_ phase: CrystalPhase, id: Int, count: Int, of total: Int, locale: Locale = UnitDisplay.reader) -> String {
        guard id != PhaseList.notIndexedID else { return "not indexed · \(pointsAndShare(count, of: total, locale: locale))" }
        return "\(phaseName(phase, id: id)) · \(phasePoints(phase, count: count, of: total, locale: locale))"
    }

    /// "3812 points · 92.4 %"; the count alone for a map without points.
    static func pointsAndShare(_ count: Int, of total: Int, locale: Locale = UnitDisplay.reader) -> String {
        let points = UnitDisplay.count(count, "point", "points")
        return share(count, of: total, locale: locale).map { "\(points) · \($0)" } ?? points
    }

    /// `count` of a map's `total` points: "92.4 %". "0.0 %" is none and "100.0 %" is all of them, so a few points of a large map read
    /// "<0.1 %" and the rest ">99.9 %". nil for a map without points.
    static func share(_ count: Int, of total: Int, locale: Locale = UnitDisplay.reader) -> String? {
        guard let percent = sharePercent(count, of: total) else { return nil }
        let text = { (v: Double) in UnitDisplay.fixed(v, places: 1, locale: locale) }
        let shown = text(percent)
        if count > 0, shown == text(0) { return "<\(text(0.1)) %" }
        if count < total, shown == text(100) { return ">\(text(99.9)) %" }
        return "\(shown) %"
    }

    /// The same in percent, as a number.
    static func sharePercent(_ count: Int, of total: Int) -> Double? { total > 0 ? 100 * Double(count) / Double(total) : nil }

    /// The histogram's spoken label: "Histogram of KAM, 1 value in 40 bins".
    static func histogramSpoken(_ kind: MapAnalysis.HistogramKind, histogram: AngleHistogram) -> String {
        let n = histogram.counts.reduce(0, +)
        return "Histogram of \(kind.rawValue), \(UnitDisplay.count(n, "value", "values")) in \(UnitDisplay.count(histogram.counts.count, "bin", "bins"))"
    }

    /// What the bars show, for VoiceOver (#299): the range, the tallest bin with its count, and the selected grains' ticks; "0 to 5°, most
    /// values 0.5 to 0.625° (812), selected grain at 1.2°". "no values" for an empty histogram.
    static func histogramSpeech(_ histogram: AngleHistogram, unit: String, ticks: [Double], locale: Locale = UnitDisplay.reader) -> String {
        let n = { (v: Double) in number(v, locale: locale) }
        let space = unit == "°" ? "" : " "
        let edges = histogram.edges, counts = histogram.counts
        guard let low = edges.first, let high = edges.last, let top = counts.max(), top > 0, let k = counts.firstIndex(of: top) else {
            return "no values"
        }
        var text = "\(n(low)) to \(n(high))\(space)\(unit), most values \(n(edges[k])) to \(n(edges[k + 1]))\(space)\(unit) (\(top))"
        let marks = ticks.filter(\.isFinite)
        if !marks.isEmpty {
            text += ", " + (marks.count == 1 ? "selected grain at " : "selected grains at ")
                + marks.map { "\(n($0))\(space)\(unit)" }.joined(separator: ", ")
        }
        return text
    }

    /// "102 grains · mean ECD 3.14 µm · ASTM 14.2", the length as the grain table writes it.
    static func grainSummary(_ analysis: MapAnalysis, locale: Locale = UnitDisplay.reader) -> String {
        var parts = [UnitDisplay.count(analysis.table.count, "grain", "grains")]
        if let mean = analysis.meanDiameter {
            let places = lengthPlaces(analysis)
            parts.append("mean ECD \(length(mean.byNumber, places: places, locale: locale)) \(EBSDBrowsing.unitLabel(analysis.scanUnit))")
        }
        if let g = analysis.astmGrainSizeNumber { parts.append("ASTM \(angle(g, locale: locale))") }
        return parts.joined(separator: " · ")
    }

    /// The grain statistics as rows, for the session ledger; the lengths at the grain table's decimals (`lengthPlaces`).
    static func grainRows(_ analysis: MapAnalysis, locale: Locale = UnitDisplay.reader) -> [EBSDBrowsing.Row] {
        let unit = EBSDBrowsing.unitLabel(analysis.scanUnit)
        let places = lengthPlaces(analysis)
        let l = { (v: Double) in Self.length(v, places: places, locale: locale) }
        var out = [EBSDBrowsing.Row("Grains", "\(analysis.table.count)")]
        if let mean = analysis.meanDiameter {
            out.append(EBSDBrowsing.Row("Mean ECD", "\(l(mean.byNumber)) \(unit)"))
            out.append(EBSDBrowsing.Row("Area-weighted", "\(l(mean.byArea)) \(unit)"))
        }
        if let intercept = analysis.meanLinealIntercept { out.append(EBSDBrowsing.Row("Mean intercept", "\(l(intercept)) \(unit)")) }
        if let g = analysis.astmGrainSizeNumber { out.append(EBSDBrowsing.Row("ASTM E112", angle(g, locale: locale))) }
        out.append(EBSDBrowsing.Row("Made with", madeWith(analysis.settings, locale: locale)))
        return out
    }

    /// The Grains tab's heading line (#1066): the five statistics the inspector listed, "102 grains · mean ECD 3.14 µm · area-weighted
    /// 4.20 µm · mean intercept 2.90 µm · ASTM E112 14.2", the lengths at the grain table's decimals; a statistic the analysis has not is
    /// left out.
    static func grainHeadline(_ analysis: MapAnalysis, locale: Locale = UnitDisplay.reader) -> String {
        let unit = EBSDBrowsing.unitLabel(analysis.scanUnit)
        let places = lengthPlaces(analysis)
        let l = { (v: Double) in "\(Self.length(v, places: places, locale: locale)) \(unit)" }
        var parts = [UnitDisplay.count(analysis.table.count, "grain", "grains")]
        if let mean = analysis.meanDiameter {
            parts.append("mean ECD \(l(mean.byNumber))")
            parts.append("area-weighted \(l(mean.byArea))")
        }
        if let intercept = analysis.meanLinealIntercept { parts.append("mean intercept \(l(intercept))") }
        if let g = analysis.astmGrainSizeNumber { parts.append("ASTM E112 \(angle(g, locale: locale))") }
        return parts.joined(separator: " · ")
    }

    /// "5° · ≥ 10 points · KAM ≤ 2°": the settings a Segment ran with, the Grains tab's secondary line and the ledger's "Made with".
    static func madeWith(_ s: MapAnalysisSettings, locale: Locale = UnitDisplay.reader) -> String {
        let n = { (v: Double) in Self.number(v, locale: locale) }
        return "\(n(s.boundaryDegrees))° · ≥ \(UnitDisplay.count(s.minimumSize, "point", "points")) · KAM ≤ \(n(s.kamMaxDegrees))°"
    }

    /// The slip-system files that fit a phase's crystal structure.
    static func slipChoices(_ phase: CrystalPhase) -> [SlipSystemFile] {
        SlipSystemFile.allCases.filter { MapAnalysis.slipSystems($0, phase: phase) != nil }
    }

    static func slipTitle(_ file: SlipSystemFile) -> String {
        switch file {
        case .cubicFCC: "fcc {111}<110>"
        case .cubicBCC: "bcc {110} {112} {123}<111>"
        case .cubicBCC110Only: "bcc {110}<111>"
        case .cubicFCCDamask: "fcc (DAMASK order)"
        case .hexagonalWithCA: "hcp, with <c+a>"
        case .hexagonalNoCA: "hcp, without <c+a>"
        }
    }

    /// "trace 132° in blue", from the trace's angle in radians and DefDAP's colour name; "no trace" for a plane parallel to the map.
    static func traceText(_ radians: Double, colour: String, locale: Locale = UnitDisplay.reader) -> String {
        guard radians.isFinite else { return "no trace" }
        return "trace \(angle(radians * 180 / .pi, digits: 0, locale: locale))° in \(colourWord(colour))"
    }

    /// DefDAP's matplotlib colour name as a word: its one-letter names spelled out ("m" magenta, "w" white), the rest as they are.
    static func colourWord(_ name: String) -> String {
        switch name.lowercased() {
        case "m": "magenta"
        case "w": "white"
        case "b": "blue"
        case "g": "green"
        case "r": "red"
        case "c": "cyan"
        case "y": "yellow"
        case "k": "black"
        case "": "black"
        default: name.lowercased()
        }
    }

    /// The traces the overlay draws, for its spoken label: "traces (111) in blue, (11-1) in green"; nil when none is drawn.
    static func tracesSpeech(_ planes: [GrainSlip.Plane]) -> String? {
        let drawn = planes.filter { $0.traceAngle.isFinite }.map { "\($0.label) in \(colourWord($0.colour))" }
        return drawn.isEmpty ? nil : "traces " + drawn.joined(separator: ", ")
    }

    /// A trace's direction on the map (to the right, down). `angle` is DefDAP's (`calc_slip_traces`): from the sample's Y,
    /// counter-clockwise as seen with Z towards the reader. `sampleX` says how the sample lies on the map (#1497).
    static func traceDirection(_ angle: Double, sampleX: SampleXOnMap) -> SIMD2<Double> {
        let onPicture = sampleX.onPicture(SIMD3(-sin(angle), cos(angle), 0))
        return SIMD2(onPicture.x, onPicture.y)
    }

    /// The unit cell's edges as they lie in the map: to the right, down, and towards the reader (#1497), those farthest from the reader
    /// first, so nearer ones are drawn over them.
    static func unitCellOnMap(phase: CrystalPhase, rotation: SIMD4<Double>, sampleX: SampleXOnMap) -> [(SIMD3<Double>, SIMD3<Double>)] {
        let edges = OrientationMaps.unitCellEdges(phase: phase, rotation: rotation)
        return edges.map { (sampleX.onPicture($0.0), sampleX.onPicture($0.1)) }.sorted { ($0.0.z + $0.1.z) < ($1.0.z + $1.1.z) }
    }

    /// Where a trace angle is counted from (#1505): the sample's Y, a quarter turn counter-clockwise from X on the map.
    static func traceOrigin(_ sampleX: SampleXOnMap) -> String {
        let y = switch sampleX {
        case .up: "to the left"
        case .left: "down"
        case .down: "to the right"
        case .right: "up"
        }
        return "Trace: the angle from the sample's Y, which points \(y) on the map, counter-clockwise."
    }

    /// "Up", for the inspector's menu.
    static func sampleXTitle(_ direction: SampleXOnMap) -> String { direction.rawValue.capitalized }

    /// What a derived layer shows, in one sentence.
    static func derivedNote(_ layer: DerivedMapLayer, load: SampleDirection) -> String {
        switch layer {
        case .grains: "Each grain in its own colour, from Segment's boundary angle and smallest grain (DefDAP's find_grains)."
        case .kam: "Kernel average misorientation (°): the mean misorientation to the first neighbours of the same phase, those above the KAM maximum left out."
        case .gos: "Grain orientation spread (°): each grain's mean misorientation to its mean orientation (DefDAP)."
        case .gnd: "Geometrically necessary dislocation density, log₁₀ m⁻²: DefDAP's Nye-tensor estimate from the primary phase's structure."
        case .schmid: "Each grain's largest Schmid factor for a load along sample \(load.rawValue.uppercased()), from its mean orientation and the Slip section's systems."
        }
    }

    /// "KAM · 11700 points · mean ≈ 0.62 ° · 40 bins": what the histogram counts and its centre.
    static func histogramCaption(_ kind: MapAnalysis.HistogramKind, histogram: AngleHistogram, unit: String) -> String {
        let n = histogram.counts.reduce(0, +)
        guard n > 0 else { return "\(kind.rawValue) · no values" }
        let what = kind == .kam ? UnitDisplay.count(n, "point", "points") : UnitDisplay.count(n, "grain", "grains")
        // The centre from the bins (each value at its bin's middle), the precision the bars show.
        var sum = 0.0
        for (k, c) in histogram.counts.enumerated() { sum += Double(c) * (histogram.edges[k] + histogram.edges[k + 1]) / 2 }
        return "\(kind.rawValue) · \(what) · mean ≈ \(number(sum / Double(n))) \(unit) · \(UnitDisplay.count(histogram.counts.count, "bin", "bins"))"
    }

    /// The histogram as CSV: one line per bin, its edges and its count.
    static func histogramCSV(_ kind: MapAnalysis.HistogramKind, histogram: AngleHistogram, unit: String) -> String {
        let name = kind.rawValue.lowercased().replacingOccurrences(of: " ", with: "_")
        var lines = ["\(name)_low_\(unit),\(name)_high_\(unit),count"]
        for (k, c) in histogram.counts.enumerated() {
            lines.append(String(format: "%.6g,%.6g,%d", histogram.edges[k], histogram.edges[k + 1], c))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// The texture tab's caption: the points it used and the kernel.
    static func textureCaption(_ texture: MapTexture, odf: Bool) -> String {
        let points = UnitDisplay.count(texture.points, "point", "points")
        if odf {
            let used = texture.odfPoints == texture.points ? "all \(points)" : "\(texture.odfPoints) of \(points) (a seeded random sample)"
            return "\(texture.phaseName): ODF φ₂ sections from \(used), de la Vallée Poussin kernel 10°, multiples of random."
        }
        return "\(texture.phaseName): \(points), upper hemisphere, 1° bins smoothed 5°, multiples of random. IPF-Z in the colour key's sector."
    }

    /// The Texture PNG's lines under its title: how the figures were made, and, when the ODF was computed from a sample of the
    /// points, a line saying how many (#1263; the pole figures use every point, and a figure in a paper must say that its ODF does not).
    static func textureFigureLines(_ texture: MapTexture) -> [String] {
        textureFigureLines(points: texture.points, odfPoints: texture.odfPoints)
    }

    static func textureFigureLines(points: Int, odfPoints: Int) -> [String] {
        let made = "Pole figures: upper hemisphere, 1° bins smoothed 5°. ODF: φ₁ across, Φ down, de la Vallée Poussin 10°. Densities in multiples of random."
        guard odfPoints != points else { return [made] }
        return [made, "The pole figures are of every point; the ODF is of \(odfPoints) of the "
            + "\(UnitDisplay.count(points, "point", "points")) (a seeded random sample)."]
    }

    /// What the Pole figures and ODF panes say while no texture is shown or being made: no phase to make it for, refused for the phase
    /// picked (`failure`, the status line's reason), stopped by ⌘., or not yet asked for; the last two name the inspector's Compute
    /// Texture (macTEM#410), which a refusal leaves off.
    static func textureUnavailable(stopped: Bool, failure: String?, hasPhases: Bool) -> (title: String, detail: String, systemImage: String) {
        guard hasPhases else { return ("No texture", "No indexed phase with a point group.", "circle.grid.cross") }
        if let failure { return ("No texture", failure, "circle.grid.cross") }
        if stopped { return ("Texture stopped", "Compute Texture in the inspector's Texture section makes it again.", "stop.circle") }
        return ("No texture", "Compute Texture in the inspector's Texture section makes it.", "circle.grid.cross")
    }

    /// The help of the Texture section's Compute Texture: what it makes, or why it is off.
    static func computeTextureHelp(isTexturing: Bool, failure: String?, canCompute: Bool) -> String {
        if isTexturing { return "The texture is being computed" }
        if let failure { return failure }
        return canCompute ? "The phase's pole figures, IPF-Z density and ODF sections, in the Pole figures and ODF tabs"
            : "The Pole figures and ODF tabs show this phase's texture"
    }

    /// The grain table as CSV: one header line, one line per grain; lengths in the scan unit, angles in degrees. The phase name is an
    /// RFC 4180 cell (`CSVText.quoted`, #338), as in the indexing results CSV.
    static func grainsCSV(_ analysis: MapAnalysis, slip: [GrainSlip], loadDirection: SampleDirection) -> String {
        let unit = analysis.scanUnit
        var bySlip: [Int: Double] = [:]
        for s in slip { bySlip[s.grain] = s.maximumSchmid }
        var lines = ["grain,phase,points,area_\(unit)2,ecd_\(unit),phi1_deg,Phi_deg,phi2_deg,gos_deg,neighbours,centroid_column,centroid_row,schmid_max_load_\(loadDirection.rawValue)"]
        func f(_ v: Double) -> String { v.isFinite ? String(format: "%.6g", v) : "" }
        for r in analysis.table {
            lines.append([String(r.id), CSVText.quoted(r.phaseName), String(r.points), f(r.area), f(r.diameter), f(r.euler.x), f(r.euler.y), f(r.euler.z),
                          f(r.gosDegrees), String(r.neighbours), f(r.centroid.x), f(r.centroid.y), f(bySlip[r.id] ?? .nan)].joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// The Info tab (design §5): what the map is, where it came from and how its colours are made; the step in `locale`.
    static func infoRows(_ document: OrientationMapSession.Document, locale: Locale = UnitDisplay.reader) -> [EBSDBrowsing.Row] {
        // The document's own numbers: the results list reads these rows on every pass, and counting a large map's points stalls the window (#1395).
        let unit = EBSDBrowsing.unitLabel(document.map.scanUnit)
        var out = [
            EBSDBrowsing.Row("File", document.fileName),
            EBSDBrowsing.Row("Format", document.format),
            EBSDBrowsing.Row("Source", Self.infoSource(document.source)),
            EBSDBrowsing.Row("Map", "\(document.columns) × \(document.rows)"),
            EBSDBrowsing.Row("Step", "\(UnitDisplay.number(document.dx, locale: locale)) \(unit) × \(UnitDisplay.number(document.dy, locale: locale)) \(unit)"),
            EBSDBrowsing.Row("Points", "\(document.size)"),
            EBSDBrowsing.Row("Not indexed", pointsAndShare(document.notIndexedCount, of: document.size, locale: locale)),
        ]
        for (id, phase) in indexedPhases(document) {
            out.append(EBSDBrowsing.Row("Phase", legendLine(phase, id: id, count: document.phaseCounts[id] ?? 0, of: document.size, locale: locale)))
        }
        out.append(EBSDBrowsing.Row("Euler angles", Self.infoEuler(document)))
        let turned = indexedPhases(document).contains { document.axes.hasXAlongAStar($0.phase) }
        out.append(EBSDBrowsing.Row("IPF colours", "TSL key of each phase's Laue group (Nolze and Hielscher 2016), as orix 0.15.0"
                + (turned ? "; hexagonal cells read as Oxford writes them, x along [10-10], where orix takes x along [2-1-10]" : "")))
        out.append(EBSDBrowsing.Row("Phase colours", Self.infoPhaseColours(document.source)))
        return out
    }

    private static func infoSource(_ source: OrientationMapSession.Document.Source) -> String {
        switch source {
        case .mapFile: "The map file alone (no patterns)"
        case .patterns: "The pattern file's crystal map"
        case .indexing(_, let method): "The Indexing room's \(method.title) run on the pattern file"
        }
    }

    /// The Euler row names the reader that read the angles: an H5OINA, with or without patterns, is read as its .ctf is (orix has
    /// no H5OINA reader, #539), an EDAX .h5 as its .ang is (#514); the other map files and pattern files' maps through orix's readers or their ports.
    private static func infoEuler(_ document: OrientationMapSession.Document) -> String {
        let h5oina = [OrientationMapSession.h5oinaFormat, EBSDFileFormat.oxfordH5OINA.rawValue].contains(document.format)
        let edax = [OrientationMapSession.edaxFormat, EBSDFileFormat.edaxH5EBSD.rawValue].contains(document.format)
        return switch document.source {
        case .mapFile where h5oina, .patterns where h5oina:
            "Bunge (φ₁, Φ, φ₂), lab to crystal, as the H5OINA file stores them (read as its .ctf is)"
        case .mapFile where edax, .patterns where edax:
            "Bunge (φ₁, Φ, φ₂), lab to crystal, as the EDAX file stores them (read as its .ang is)"
        case .mapFile, .patterns: "Bunge (φ₁, Φ, φ₂), lab to crystal, as orix reads the file"
        case .indexing: "Bunge (φ₁, Φ, φ₂), lab to crystal, from the run's rotations as orix converts them"
        }
    }

    private static func infoPhaseColours(_ source: OrientationMapSession.Document.Source) -> String {
        switch source {
        case .mapFile, .patterns: "By the names of orix's phase list, drawn in colours that colour-blind readers tell apart (Okabe and Ito)"
        case .indexing: "The Indexing room's, by orix's names, drawn in colours that colour-blind readers tell apart (Okabe and Ito)"
        }
    }
}

// MARK: - The figure

/// The map as a figure: the shown layer at a whole number of pixels per point, a scale bar under it, and on the right the colour key of
/// each phase (an IPF layer), the phase legend (Phase) or the value range (a property), on white. One PNG, drawn with Core Graphics.
nonisolated enum MapsFigure {
    struct Failure: Error, LocalizedError {
        let text: String
        var errorDescription: String? { text }
    }

    /// The pixels per map point: the map at least `minimumWidth` pixels wide, at most `maximumWidth`.
    static func scale(columns: Int, minimumWidth: Int = 600, maximumWidth: Int = 4096) -> Int {
        guard columns > 0 else { return 1 }
        let up = (minimumWidth + columns - 1) / columns
        return max(1, min(up, maximumWidth / columns))
    }

    /// A round scale bar length near a fifth of `span`: 1, 2 or 5 times a power of ten.
    static func niceLength(_ span: Double) -> Double {
        guard span > 0, span.isFinite else { return 0 }
        let target = span / 5
        let power = pow(10, floor(log10(target)))
        for m in [5.0, 2, 1] where m * power <= target { return m * power }
        return power
    }

    // MARK: Labels

    // The words burned into the PNGs are in `ExportSnapshot.labelLocale`, not the reader's: a de_DE reader still gets "0.5 µm" in a
    // figure, as from the Image room. A test passes another locale; the figures take the default.

    /// The scale bar's label: "0.5 µm" (the files write "um").
    static func scaleBarLabel(length: Double, unit: String, locale: Locale = ExportSnapshot.labelLocale) -> String {
        "\(UnitDisplay.number(length, locale: locale)) \(EBSDBrowsing.unitLabel(unit))"
    }

    /// A phase in the legend: "Ni · 95.8 %", its share of the map as the Maps room gives it, and "not indexed · 4.2 %".
    static func phaseLabel(_ phase: CrystalPhase, id: Int, in map: CrystalMap, locale: Locale = ExportSnapshot.labelLocale) -> String {
        let name = id == PhaseList.notIndexedID ? "not indexed" : MapsRoomFormat.phaseName(phase, id: id)
        let count = map.phaseIDs.reduce(0) { $0 + ($1 == id ? 1 : 0) }
        return ([name] + [MapsRoomFormat.share(count, of: map.size, locale: locale)].compactMap(\.self)).joined(separator: " · ")
    }

    /// A property or derived layer's value range in the legend: "0.5 to 2.25".
    static func rangeLabel(_ range: ClosedRange<Double>, locale: Locale = ExportSnapshot.labelLocale) -> String {
        "\(UnitDisplay.number(range.lowerBound, digits: 4, locale: locale)) to \(UnitDisplay.number(range.upperBound, digits: 4, locale: locale))"
    }

    /// A texture figure's colour bar: "0 to 3.21 MRD" (multiples of random).
    static func mrdLabel(_ maximum: Double, locale: Locale = ExportSnapshot.labelLocale) -> String {
        "0 to \(UnitDisplay.number(maximum, digits: 3, locale: locale)) MRD"
    }

    /// An image of premultiplied RGBA bytes (#331: the IPF colour key has no other builder): each pixel a block where it is drawn larger
    /// (a map, a figure), or smoothed with `interpolate` (a room's key, `keyPicture`).
    static func cgImage(premultipliedRGBA rgba: [UInt8], width: Int, height: Int, interpolate: Bool = false) -> CGImage? {
        guard width > 0, height > 0, rgba.count == width * height * 4,
              let provider = CGDataProvider(data: Data(rgba) as CFData),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider, decode: nil,
                       shouldInterpolate: interpolate, intent: .defaultIntent)
    }

    /// The key of a point group as a room draws it (`IPFKeyCell`), smoothed, made once per point group and size (#271): the key is a
    /// function of the Laue group alone, and rebuilding it on every body pass was linear work for nothing.
    static func keyPicture(_ key: IPFKeyImage, pointGroup: String) -> CGImage? {
        let name = "\(pointGroup) \(key.width)x\(key.height)" as NSString
        if let cached = keyPictures.object(forKey: name) { return cached }
        guard let made = cgImage(key, interpolate: true) else { return nil }
        keyPictures.setObject(made, forKey: name)
        return made
    }

    // NSCache is thread-safe (Apple documents it so), which the compiler cannot see through its non-Sendable type.
    nonisolated(unsafe) private static let keyPictures = NSCache<NSString, CGImage>()

    /// An IPF colour key as an image: its premultiplied RGBA, transparent outside the sector.
    static func cgImage(_ key: IPFKeyImage, interpolate: Bool = false) -> CGImage? {
        cgImage(premultipliedRGBA: key.premultipliedRGBA8, width: key.width, height: key.height, interpolate: interpolate)
    }

    /// The colour layer's map image (its RGBA is straight alpha that is 0 only on black, so it is premultiplied as it stands).
    static func mapImage(_ raster: OrientationMapRaster) -> CGImage? {
        raster.rgba8.flatMap { cgImage(premultipliedRGBA: $0, width: raster.columns, height: raster.rows) }
    }

    /// What the map figure draws, read from the session on the main actor (#251): the property layer's display as
    /// `ExportSnapshot.display` takes it, nil when the layer has no canvas.
    struct MapInput: Sendable {
        let raster: OrientationMapRaster
        let layer: OrientationMapLayer
        let map: CrystalMap
        let keys: [OrientationMapSession.PhaseKey]
        let display: ImageExport.Display?
        let fileName: String
        var boundaries: (grain: [(SIMD2<Double>, SIMD2<Double>)], phase: [(SIMD2<Double>, SIMD2<Double>)]) = ([], [])
        var grainCount: Int? = nil
    }

    @MainActor static func png(raster: OrientationMapRaster, layer: OrientationMapLayer, map: CrystalMap, keys: [OrientationMapSession.PhaseKey],
                               presentation: ImagePresentation, fileName: String,
                               boundaries: (grain: [(SIMD2<Double>, SIMD2<Double>)], phase: [(SIMD2<Double>, SIMD2<Double>)]) = ([], []),
                               grainCount: Int? = nil) throws -> Data {
        let display = presentation.canvas.map { ExportSnapshot.display(canvas: $0, presentation: presentation) }
        return try png(MapInput(raster: raster, layer: layer, map: map, keys: keys, display: display, fileName: fileName,
                                boundaries: boundaries, grainCount: grainCount))
    }

    /// The map figure: the map at `scale` pixels per point with the boundaries the pane shows, the scale bar under it, the legend
    /// beside it. Nonisolated: drawn with Core Graphics and Core Text.
    static func png(_ input: MapInput) throws -> Data {
        let raster = input.raster, layer = input.layer, map = input.map, keys = input.keys, fileName = input.fileName
        let boundaries = input.boundaries, grainCount = input.grainCount
        let s = scale(columns: raster.columns)
        let mapW = raster.columns * s, mapH = raster.rows * s
        let margin = 16, legendW = 220, barRoom = 36
        let width = margin + mapW + margin + legendW + margin
        let legendH = legendHeight(layer: layer, map: map, keys: keys, width: legendW)
        let height = margin + max(mapH + barRoom, legendH) + margin
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw Failure(text: "The figure could not be drawn.") }
        // Top-left coordinates throughout: y grows down. Text is drawn through `text`, which flips it back.
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.interpolationQuality = .none

        let mapRect = CGRect(x: margin, y: margin, width: mapW, height: mapH)
        let picture: CGImage?
        if layer.isColour {
            picture = mapImage(raster)
        } else if let display = input.display {
            picture = propertyImage(display)
        } else {
            picture = nil
        }
        guard let picture else { throw Failure(text: "The map has no picture to export.") }
        draw(picture, in: mapRect, ctx: ctx)

        // The boundaries the pane shows, at the pixel edges: grain boundaries white, phase boundaries black.
        func stroke(_ edges: [(SIMD2<Double>, SIMD2<Double>)], gray: CGFloat) {
            guard !edges.isEmpty else { return }
            ctx.setStrokeColor(CGColor(gray: gray, alpha: 1))
            ctx.setLineWidth(max(1, CGFloat(s) / 4))
            for (a, b) in edges {
                ctx.move(to: CGPoint(x: mapRect.minX + CGFloat(a.x + 0.5) * CGFloat(s), y: mapRect.minY + CGFloat(a.y + 0.5) * CGFloat(s)))
                ctx.addLine(to: CGPoint(x: mapRect.minX + CGFloat(b.x + 0.5) * CGFloat(s), y: mapRect.minY + CGFloat(b.y + 0.5) * CGFloat(s)))
            }
            ctx.strokePath()
        }
        stroke(boundaries.grain, gray: 1)
        stroke(boundaries.phase, gray: 0)

        // The scale bar under the map, from the step.
        let step = map.dx
        if step > 0 {
            let length = niceLength(Double(raster.columns) * step)
            let barW = CGFloat(length / step) * CGFloat(s)
            let y = mapRect.maxY + 12
            ctx.setFillColor(CGColor(gray: 0, alpha: 1))
            ctx.fill(CGRect(x: mapRect.minX, y: y, width: barW, height: 4))
            text(scaleBarLabel(length: length, unit: map.scanUnit), at: CGPoint(x: mapRect.minX + barW + 8, y: y - 4), size: 12, ctx: ctx)
        }

        // The legend.
        var y = CGFloat(margin)
        let x = CGFloat(margin + mapW + margin)
        switch layer {
        case .ipf(let direction):
            for key in keys {
                text("\(key.name) · IPF-\(direction.rawValue.uppercased())", at: CGPoint(x: x, y: y), size: 12, ctx: ctx)
                y += 18 + figureKeyLabelBand
                let w = CGFloat(legendW - 20), h = w * CGFloat(key.image.height) / CGFloat(max(key.image.width, 1))
                let keyRect = CGRect(x: x, y: y, width: w, height: h)
                if let image = cgImage(key.image) {
                    ctx.interpolationQuality = .high
                    draw(image, in: keyRect, ctx: ctx)
                    ctx.interpolationQuality = .none
                }
                for label in key.labels {
                    let origin = figureKeyLabelOrigin(column: label.column, row: label.row, imageWidth: key.image.width,
                                                      imageHeight: key.image.height, key: keyRect)
                    text(label.text, at: origin, size: figureKeyLabelSize, ctx: ctx)
                }
                y += h + 22
            }
        case .phase:
            for (id, phase) in map.phasesInData.entries {
                let rgb = phase.drawnRGB
                ctx.setFillColor(CGColor(srgbRed: rgb.x, green: rgb.y, blue: rgb.z, alpha: 1))
                ctx.fill(CGRect(x: x, y: y, width: 16, height: 16))
                ctx.setStrokeColor(CGColor(gray: 0, alpha: 0.4))
                ctx.stroke(CGRect(x: x, y: y, width: 16, height: 16))
                text(phaseLabel(phase, id: id, in: map), at: CGPoint(x: x + 24, y: y + 1), size: 12, ctx: ctx)
                y += 24
            }
        case .property(let name):
            text(name, at: CGPoint(x: x, y: y), size: 12, ctx: ctx)
            y += 18
            if let range = raster.valueRange {
                text(rangeLabel(range), at: CGPoint(x: x, y: y), size: 11, ctx: ctx)
            }
        case .derived(.grains):
            text("Grains", at: CGPoint(x: x, y: y), size: 12, ctx: ctx)
            y += 18
            text("\(UnitDisplay.count(grainCount ?? 0, "grain", "grains")), each its own colour", at: CGPoint(x: x, y: y), size: 11, ctx: ctx)
            y += 16
            text("grey: below the smallest grain", at: CGPoint(x: x, y: y), size: 11, ctx: ctx)
        case .derived(let derived):
            text(derived.unit.isEmpty ? derived.title : "\(derived.title) (\(derived.unit))", at: CGPoint(x: x, y: y), size: 12, ctx: ctx)
            y += 18
            if let range = raster.valueRange {
                text(rangeLabel(range), at: CGPoint(x: x, y: y), size: 11, ctx: ctx)
            }
        }
        guard let image = ctx.makeImage() else { throw Failure(text: "The figure could not be drawn.") }
        return try encoded(image, fileName: fileName)
    }

    /// A figure as PNG bytes through the app's one encoder (`ImageExport.encodePNG`), the file's name as its Title and macEM as
    /// its Software, as the Patterns room's map PNG carries them.
    private static func encoded(_ image: CGImage, fileName: String) throws -> Data {
        guard let png = try? ImageExport.encodePNG(image, title: fileName, software: ExportSnapshot.provenance()) else {
            throw Failure(text: "The figure could not be encoded.")
        }
        return png
    }

    /// The legend column's height: a title and a key per phase, a row per phase, or two lines.
    /// The corner labels of an IPF key in a figure (#1187): 10 pt, a corner in the key's upper half labelled in a band above the key, one in
    /// the lower half just below it, as the Detail panel's `MapsKeyLayout` (#725) places them; drawn at the corner, "[111]" sat on the m-3m
    /// triangle's dark blue tip.
    static let figureKeyLabelSize: CGFloat = 10
    static let figureKeyLabelBand: CGFloat = 14

    /// The top left of a corner label's text (about 24 pt wide, centred on the corner's x) for the corner at key-image pixel (`column`, `row`)
    /// of a key drawn in `key` (y down).
    static func figureKeyLabelOrigin(column: Double, row: Double, imageWidth: Int, imageHeight: Int, key: CGRect) -> CGPoint {
        let px = key.minX + CGFloat(column) * key.width / CGFloat(max(imageWidth, 1))
        let py = key.minY + CGFloat(row) * key.height / CGFloat(max(imageHeight, 1))
        let upper = row < Double(imageHeight) / 2
        return CGPoint(x: px - 12, y: upper ? key.minY - figureKeyLabelBand : max(py, key.maxY) + 2)
    }

    static func legendHeight(layer: OrientationMapLayer, map: CrystalMap, keys: [OrientationMapSession.PhaseKey], width: Int) -> Int {
        switch layer {
        case .ipf:
            return keys.reduce(0) { sum, key in
                sum + 18 + Int(figureKeyLabelBand) + Int((Double(width - 20) * Double(key.image.height) / Double(max(key.image.width, 1))).rounded(.up)) + 22
            }
        case .phase: return map.phasesInData.count * 24
        case .property, .derived: return 56
        }
    }

    // MARK: Texture figures

    /// A texture raster through inferno from 0 to its maximum; NaN (outside the projection or the sector) transparent.
    static func textureImage(_ raster: TextureRaster) -> CGImage? {
        let lut = Colormaps.lutRGBA(.inferno)
        let top = Double(raster.high)
        var rgba = [UInt8](repeating: 0, count: raster.width * raster.height * 4)
        for (i, v) in raster.values.enumerated() where v.isFinite {
            let t = top > 0 ? min(max(Double(v) / top, 0), 1) : 0
            let (r, g, b) = Colormaps.sampleRGB(lut, t)
            rgba[4 * i] = r; rgba[4 * i + 1] = g; rgba[4 * i + 2] = b; rgba[4 * i + 3] = 255
        }
        return cgImage(premultipliedRGBA: rgba, width: raster.width, height: raster.height)
    }

    /// The inferno colour bar, 256 × 1.
    static func colourBarImage() -> CGImage? {
        let lut = Colormaps.lutRGBA(.inferno)
        var rgba = [UInt8](repeating: 255, count: 256 * 4)
        for i in 0..<256 {
            let (r, g, b) = Colormaps.sampleRGB(lut, Double(i) / 255)
            rgba[4 * i] = r; rgba[4 * i + 1] = g; rgba[4 * i + 2] = b
        }
        return cgImage(premultipliedRGBA: rgba, width: 256, height: 1)
    }

    /// The texture of one phase as a figure: the pole figures and the IPF density on the first row, the ODF sections on the second,
    /// each with its title, its colour bar and maximum (multiples of random), and the phase and points as a caption, on white.
    static func texturePNG(_ texture: MapTexture, fileName: String, side: Int = 240) throws -> Data {
        let top = texture.poleFigures + (texture.inversePoleFigure.map { [$0] } ?? [])
        let bottom = texture.odfSections
        let lines = MapsRoomFormat.textureFigureLines(texture)
        let margin = 16, gap = 20, titleH = 18, barH = 10, captionH = 20 + 14 * lines.count
        let cellH = titleH + side + 6 + barH + 18
        let columns = max(top.count, bottom.count, 1)
        let width = margin + columns * side + (columns - 1) * gap + margin
        let height = margin + captionH + cellH + (bottom.isEmpty ? 0 : gap + cellH) + margin
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw Failure(text: "The figure could not be drawn.") }
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        text("\(fileName) · \(texture.phaseName) · \(UnitDisplay.count(texture.points, "point", "points"))", at: CGPoint(x: margin, y: margin), size: 13, ctx: ctx)
        for (k, line) in lines.enumerated() { text(line, at: CGPoint(x: margin, y: margin + 17 + 14 * k), size: 10, ctx: ctx) }
        let bar = colourBarImage()
        func row(_ figures: [MapTexture.Figure], y0: Int, odf: Bool) {
            for (k, figure) in figures.enumerated() {
                let x = CGFloat(margin + k * (side + gap))
                var y = CGFloat(y0)
                text(figure.title, at: CGPoint(x: x, y: y), size: 12, ctx: ctx)
                y += CGFloat(titleH)
                let aspect = CGFloat(figure.raster.height) / CGFloat(max(figure.raster.width, 1))
                if let image = textureImage(figure.raster) {
                    ctx.interpolationQuality = odf ? .none : .high
                    draw(image, in: CGRect(x: x, y: y, width: CGFloat(side), height: CGFloat(side) * aspect), ctx: ctx)
                }
                if !odf {
                    ctx.setStrokeColor(CGColor(gray: 0, alpha: 0.5))
                    if figure.title.hasPrefix("IPF") == false {
                        ctx.strokeEllipse(in: CGRect(x: x, y: y, width: CGFloat(side), height: CGFloat(side)))
                    }
                }
                y += CGFloat(side) + 6
                if let bar {
                    ctx.interpolationQuality = .high
                    draw(bar, in: CGRect(x: x, y: y, width: CGFloat(side), height: CGFloat(barH)), ctx: ctx)
                }
                text(mrdLabel(figure.maximum), at: CGPoint(x: x, y: y + CGFloat(barH) + 2), size: 10, ctx: ctx)
            }
        }
        row(top, y0: margin + captionH, odf: false)
        if !bottom.isEmpty { row(bottom, y0: margin + captionH + cellH + gap, odf: true) }
        guard let image = ctx.makeImage() else { throw Failure(text: "The figure could not be drawn.") }
        return try encoded(image, fileName: fileName)
    }

    /// A property layer through the pane's colormap, window and gamma (`ExportSnapshot.display`, the Image room's exporter's mapping).
    static func propertyImage(_ display: ImageExport.Display) -> CGImage? {
        guard let mapping = DisplayMapping(low: display.low, high: display.high, gamma: display.gamma, lut: display.lut) else { return nil }
        var rgba = [UInt8](repeating: 255, count: display.width * display.height * 4)
        for (i, v) in display.normalized.enumerated() {
            let (r, g, b) = mapping.rgb(v)
            rgba[4 * i] = r; rgba[4 * i + 1] = g; rgba[4 * i + 2] = b
        }
        return cgImage(premultipliedRGBA: rgba, width: display.width, height: display.height)
    }

    /// Draws `image` into `rect` of the flipped context, upright.
    static func draw(_ image: CGImage, in rect: CGRect, ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: rect.minX, y: rect.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: rect.width, height: rect.height))
        ctx.restoreGState()
    }

    /// One line of black text with its top-left at `point` of the flipped context.
    static func text(_ string: String, at point: CGPoint, size: CGFloat, ctx: CGContext) {
        let font = CTFontCreateUIFontForLanguage(.system, size, nil) ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1),
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: attributes))
        ctx.saveGState()
        ctx.translateBy(x: point.x, y: point.y + size)
        ctx.scaleBy(x: 1, y: -1)
        ctx.textPosition = .zero
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }
}

/// One of the Maps room's tables (#1095): a tab of the shell's bottom area beside Output, chosen in the area's header (#1112), as
/// Output is. Grains lists every grain of the last Segment; Slip the picked grain's slip planes.
nonisolated enum MapsTable: String, CaseIterable, Sendable {
    case grains, slip

    /// The tab's name in the area's header, and its VoiceOver label.
    var title: String {
        switch self {
        case .grains: "Grains"
        case .slip: "Slip"
        }
    }

    /// The tab's symbol (`ProcessTab`'s; the header names the tab by its title, the shell's `.panes` style drew it on a toggle).
    var systemImage: String {
        switch self {
        case .grains: "tablecells"
        case .slip: "line.diagonal"
        }
    }

    /// The table's tab in the shell's bottom area: "maps.table.grains", "maps.table.slip".
    var paneID: ProcessPaneID { ProcessPaneID("maps.table.\(rawValue)") }

    /// The tables the window selects on its own once (`MapsRoomState.offer`): Grains once Segment has found grains (the results pane showed
    /// them then), Slip once a picked grain has slip planes to list (they sat under the grain table).
    static func opening(hasGrains: Bool, hasSlip: Bool) -> [MapsTable] {
        guard hasGrains else { return [] }
        return hasSlip ? [.grains, .slip] : [.grains]
    }
}

/// The Detail panel's pictures (#1089, #1095): what sat on the map as insets (the picked point's pattern or unit cell, the colour key)
/// and the results pane's pictures (pole figures, ODF, histogram). The Grains table and the slip planes are bottom-area tables
/// (`MapsTable`).
enum MapsDetailTab: String, CaseIterable, Identifiable {
    case point = "Point"
    case poleFigures = "Pole figures"
    case odf = "ODF"
    case histogram = "Histogram"
    var id: String { rawValue }
}
