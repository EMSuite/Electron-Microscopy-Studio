//
//  PadMapsRoom.swift
//  Role: the EBSD room on iPad in the shared frame: the map with a second picture in Maps, a pole figure with the map beside it in Texture, the
//        grains in the tray, the settings and the export.
//

import ShellCanvas
import ShellControls
import ShellOrientation
import ShellPad
import ShellUndo
import SwiftUI
import TEMCore
import TEMSession

struct PadMapsRoom: View {
    @Bindable var room: PadMaps
    let frame: PadFrameState
    let export: PadExport

    static let mapPane = "map", secondPane = "second", texturePane = "texture"
    /// The proportions of what stands beside the map: as an image it gets an equal share of the room, where a field takes what is left.
    private static let figureSize = CGSize(width: 1000, height: 1200)
    /// The settings hold the large key; the map has the small one while they are closed.
    @State private var showsSettings = false

    var body: some View {
        PadFrame(state: frame, document: document, steps: steps, step: $room.step, stage: stage, sentence: sentence, undo: PadUndo(room.undo)) { context in
            switch context.id {
            case Self.mapPane: PadMapPicture(room: room, context: context, hasKey: room.step == .maps && !showsSettings).id(room.fileID)
            case Self.secondPane: PadMapSecondPicture(room: room, context: context)
            default: PadTexturePicture(texture: room.texture, context: context)
            }
        } results: {
            if room.step == .texture { EmptyView() } else if room.second == .boundaries { PadBoundaryTable(room: room) } else { PadGrainTable(room: room) }
        } settings: {
            PadMapsSettings(room: room)
                .onAppear { showsSettings = true }
                .onDisappear { showsSettings = false }
        } export: {
            PadMapsExportMenu(room: room, export: export)
        }
        .followsWindowUndo(room.undo)
        // What the bottom line says of an export stands until the person goes on.
        .onChange(of: room.session.pinned) { export.forget() }
        .onChange(of: room.session.selectedGrain) { export.forget() }
        .onChange(of: room.session.layer) { export.forget() }
        .onChange(of: room.step) { export.forget() }
        .onChange(of: room.second) { export.forget() }
        .onChange(of: room.tool) { export.forget() }
        .onChange(of: room.texture.index) { export.forget() }
        .onChange(of: room.setup) { export.forget() }
    }

    private var document: PadDocument? {
        guard let document = room.session.document else { return nil }
        let size = "\(document.columns) \u{00D7} \(document.rows) points"
        let step = document.dx > 0 ? ", step \(PadMapFormat.step(document))" : ""
        return PadDocument(name: document.fileName, detail: size + step)
    }

    private var steps: [PadStep<PadMapStep>] {
        PadMapStep.allCases.map { PadStep(id: $0, title: $0.rawValue, disabledReason: $0 == .patterns || $0 == .index ? "Not on iPad yet." : nil) }
    }

    private var stage: PadStage<PadMapTool> {
        let canvas = room.canvas, isTexture = room.step == .texture
        let map = PadPane(id: Self.mapPane, name: "Map", size: canvas.image, zoom: canvas.zoom)
        let beside = PadPane(id: isTexture ? Self.texturePane : Self.secondPane, name: isTexture ? "Pole figure" : room.second.rawValue,
                             size: Self.figureSize, isStill: true, zoom: room.secondZoom)
        return PadStage(panes: isTexture ? [beside, map] : [map, beside], tools: PadMapTool.allCases.map(\.pictureTool), tool: $room.tool,
                        results: isTexture ? .none : .filling)
    }

    private var sentence: PadSentence {
        if let said = export.sentence { return said }
        if let failure = room.failure { return PadSentence(.check, "The grains were not found", detail: failure) }
        return room.step == .texture ? textureSentence : mapSentence
    }

    private var textureSentence: PadSentence {
        let texture = room.texture
        if texture.isWorking { return PadSentence(.working(nil), "Making the pole figures\u{2026}") }
        if let failure = texture.failure { return PadSentence(.check, "No pole figure", detail: failure) }
        guard let figure = texture.figure else { return PadSentence(.empty, "No pole figure yet") }
        return PadSentence(.result, figure.summary.uppercasedFirst, detail: figure.heading, spokenTitle: figure.spokenSummary)
    }

    private var mapSentence: PadSentence {
        let session = room.session
        if room.isAnalysing { return PadSentence(.working(nil), "Finding the grains\u{2026}") }
        if session.analysis == nil, let blocker = session.segmentBlocker { return PadSentence(.check, "No grains", detail: blocker.asSentence) }
        guard let analysis = session.analysis else { return PadSentence(.empty, "Touch the map to read a point") }
        if analysis.table.isEmpty { return PadSentence(.check, "No grains found", detail: "Every region has fewer points than the smallest grain in Settings.") }
        if room.second == .boundaries, let histogram = room.facts?.histogram {
            return PadSentence(.result, histogram.countText, detail: histogram.highAngleText?.uppercasedFirst)
        }
        let mean = PadMapFormat.mean(analysis, cut: room.facts?.cut ?? [])
        guard room.hasPoint else { return PadSentence(.result, mean.title, detail: mean.doubt ?? "Touch a grain to read it.") }
        if let row = session.selectedRow {
            return PadSentence(.result, "This grain \(PadMapFormat.diameter(row, in: analysis))\(room.facts?.cut.contains(row.id) == true ? " or more" : "")",
                               detail: [mean.title, mean.doubt].compactMap(\.self).joined(separator: ", "))
        }
        guard session.orientation(at: session.pinned) != nil else { return PadSentence(.empty, "No indexed point here", detail: mean.title) }
        return PadSentence(.empty, "No grain here", detail: "The region has fewer points than the smallest grain in Settings.")
    }
}

extension PadMapTool {
    var pictureTool: PictureTool<PadMapTool> {
        let (title, image, key, instruction): (String, String, KeyEquivalent, String) = switch self {
        case .probe: ("Probe", "scope", "1", "Touch a grain to read it. Two fingers move and zoom.")
        case .pan: ("Pan", "hand.raised", "2", "Drag to move the map. Two fingers always zoom.")
        }
        return PictureTool(id: self, title: title, systemImage: image, instruction: instruction, shortcut: KeyboardShortcut(key, modifiers: [.command, .control]))
    }
}

/// The room's words. Lengths have the Mac's digits (`MapsRoomFormat`).
enum PadMapFormat {
    static func unit(_ unit: String) -> String { EBSDBrowsing.unitLabel(unit) }

    static func step(_ document: OrientationMapSession.Document) -> String {
        let unit = unit(document.map.scanUnit), x = UnitDisplay.number(document.dx, digits: 4)
        guard abs(document.dx - document.dy) > 1e-6 * document.dx, document.dy > 0 else { return "\(x) \(unit)" }
        return "\(x) \u{00D7} \(UnitDisplay.number(document.dy, digits: 4)) \(unit)"
    }

    static func diameter(_ row: GrainRow, in analysis: MapAnalysis) -> String {
        "\(MapsRoomFormat.length(row.diameter, places: MapsRoomFormat.lengthPlaces(analysis))) \(unit(analysis.scanUnit))"
    }

    /// The mean over the grains. A grain the map's edge cuts is larger than it reads: with a quarter of them cut, the mean is a least one.
    static func mean(_ analysis: MapAnalysis, cut: Set<Int>) -> (title: String, doubt: String?) {
        let count = analysis.table.count, grains = UnitDisplay.count(count, "grain", "grains")
        guard let mean = analysis.meanDiameter else { return (grains, nil) }
        let length = "\(MapsRoomFormat.length(mean.byNumber, places: MapsRoomFormat.lengthPlaces(analysis))) \(unit(analysis.scanUnit))"
        let isLeast = 4 * cut.count >= count
        return ("Mean \(length)\(isLeast ? " or more" : "") over \(grains)", isLeast ? "many are cut by the edge" : nil)
    }

    static func euler(_ row: GrainRow) -> [String] { MapsRoomFormat.eulerValues(row.euler * (.pi / 180)) }
}
