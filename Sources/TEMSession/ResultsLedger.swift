//
//  ResultsLedger.swift
//  Role: every finished measurement of one open file, as `ResultRow`s for the Results tray. DERIVED, NEVER STORED: each call reads the owners — the
//        marks (`ImageMeasurements`) and the FFT spots (`FFTAnalysis`) — and builds the rows again, so a mark moved, a spot
//        re-measured or a file closed is the next call's answer and no copy can go stale. It makes no number: TEMCore's
//        builders (`ResultRow`) take the owners' values and the file's axes.
//
//        ORDER is creation order inside a group (the marks as the owner lists them, the spots as the FFT room numbered them),
//        never sorted by value; groups follow `ResultRow.Group.allCases`. A spot still measuring is absent (it has no
//        result yet); a refused one, or one with no peak, is listed with its reason (a refusal is a result a reader needs). A
//        mark drawn and not yet saved is listed (its `lineage` is nil until the record has its node). The calibration and the
//        rings join when the Diffraction room exists: the group enum is the one place to add them, and `rows` switches over it
//        exhaustively, so a group without a source does not compile.
//

import Foundation
import ImagoCore
import SpectroEDX
import SpectroEELS
import ShellEDXModel
import TEMCore

package enum ResultsLedger {

    /// The EDS room's finished fit of one region of this file: the window holds one EDS document, so the app hands it in only when it
    /// is this file's (`SpectrumFiles.edsFitBelongs`).
    package struct EDSResults {
        package let regionName: String
        package let fit: PooledQuantification

        package init(regionName: String, fit: PooledQuantification) {
            self.regionName = regionName
            self.fit = fit
        }
    }

    /// The EELS room's settled results of this file (the app hands them in only when the room holds this file and is not recomputing,
    /// `AppState.eelsResults`): the whole map's thickness map and summed fit, and each drawn region's row. `map` is nil, and `edges` empty,
    /// when that stage is not current; `regionThickness` and `regionEdges` say whether the regions' t/λ and edges are.
    package struct EELSResults {
        package let map: ThicknessMap?
        package let lambdaSource: String?
        package let edges: [EELSEdgeRow]
        /// The fit's own method name (`EELSModelResult.methodName`).
        package let fitMethod: String
        package let regions: [EELSRegionRow]
        package let regionThickness: Bool
        package let regionEdges: Bool
        /// Why the thicknesses are not to be trusted (`EELSSession.mapWarning`).
        package let thicknessCaveat: String?

        package init(map: ThicknessMap?, lambdaSource: String?, edges: [EELSEdgeRow], fitMethod: String, regions: [EELSRegionRow],
                     regionThickness: Bool, regionEdges: Bool, thicknessCaveat: String? = nil) {
            self.map = map; self.lambdaSource = lambdaSource; self.edges = edges; self.fitMethod = fitMethod
            self.regions = regions; self.regionThickness = regionThickness; self.regionEdges = regionEdges
            self.thicknessCaveat = thicknessCaveat
        }

        /// What the room holds that is settled and current, or nil. Nothing while it opens, computes or holds a refusal (the previous map or fit
        /// stays on screen there and would be listed under the new choices); of what is left, a result counts only when it was made from the
        /// inputs now (`thicknessState`, `fitState`: a map from before Align, a stopped pass or a refused choice, a fit from before an edge was
        /// picked or a window moved, is not), and the regions' rows only when they were made from the same inputs and are not being made again.
        /// A file with only a core loss has no t/λ (#1385): the map the room computes from it is a number without a meaning.
        @MainActor package static func settled(_ room: EELSSession) -> EELSResults? {
            guard room.hasImage, !room.isBusy, room.failure == nil else { return nil }
            let thickness = !room.onlyCoreLoss && room.thicknessState == .current && room.map != nil
            let fit = room.fitState == .current && room.fitRefusal == nil && room.regionModel != nil
            guard thickness || fit else { return nil }
            return EELSResults(map: thickness ? room.map : nil, lambdaSource: EELSRoomFormat.lambdaSource(room.meanFreePath),
                               edges: fit ? room.regionRows : [], fitMethod: room.regionModel?.methodName ?? EELSModelFit.methodName,
                               regions: room.pinRows, regionThickness: thickness && room.pinRowsThicknessCurrent,
                               regionEdges: fit && room.pinRowsFitCurrent, thicknessCaveat: room.mapWarning)
        }
    }

    /// The selected file's rows; none while the file holds no pixels (cold, or still being read).
    package static func rows(of item: OpenItem, eds: EDSResults? = nil, eels: EELSResults? = nil) -> [ResultRow] {
        guard let image = item.session.image else { return [] }
        return rows(image: image, measurements: item.measurements, analysis: item.fft, diffraction: item.diffraction, eds: eds, eels: eels)
    }

    /// A spectrum room's rows alone: of a spectrum image with no picture, which is no open item.
    package static func rows(eds: EDSResults?, eels: EELSResults?) -> [ResultRow] {
        (eds.map(edsRows) ?? []) + (eels.map(eelsThicknessRows) ?? []) + (eels.map(eelsEdgeRows) ?? [])
    }

    /// All the rows of `image`'s owners, group by group.
    package static func rows(image: CalibratedImage, measurements: ImageMeasurements, analysis: FFTAnalysis,
                             diffraction: DiffractionAnalysis? = nil, eds: EDSResults? = nil, eels: EELSResults? = nil) -> [ResultRow] {
        let diffractionRows = diffraction?.resultRows(image: image) ?? []
        return ResultRow.Group.allCases.flatMap { group -> [ResultRow] in
            switch group {
            case .marks: markRows(image: image, measurements: measurements)
            case .spots: spotRows(image: image, analysis: analysis)
            case .calibration: diffractionRows.filter { $0.group == .calibration }
            case .rings: diffractionRows.filter { $0.group == .rings }
            case .eds: eds.map(edsRows) ?? []
            case .eelsThickness: eels.map(eelsThicknessRows) ?? []
            case .eelsEdges: eels.map(eelsEdgeRows) ?? []
            }
        }
    }

    // MARK: Marks

    private static func markRows(image: CalibratedImage, measurements: ImageMeasurements) -> [ResultRow] {
        return zip(measurements.marks, markLabels(measurements.marks)).compactMap { mark, label in
            let id = "mark:\(mark.id.uuidString)"
            let lineage = measurements.nodeID(of: mark.id)
            let p = mark.points
            guard p.count == mark.kind.pointCount else { return nil }
            switch mark.kind {
            case .distance:
                return .distance(id: id, label: label, a: p[0], b: p[1], x: image.x, y: image.y, lineage: lineage)
            case .angle:
                return .angle(id: id, label: label, a: p[0], vertex: p[1], c: p[2], x: image.x, y: image.y, lineage: lineage)
            case .profile:
                return .profile(id: id, label: label, a: p[0], b: p[1], width: mark.width, x: image.x, y: image.y,
                                lineage: lineage)
            }
        }
    }

    /// "Distance 1", "Angle 1", "Distance 2": what each mark is called in a list and in the results CSV, counted by kind in the order of the marks.
    package static func markLabels(_ marks: [ImageMark]) -> [String] {
        var counts: [ImageMark.Kind: Int] = [:]
        return marks.map { mark in
            counts[mark.kind, default: 0] += 1
            return "\(MarkFormat.kindName(mark.kind)) \(counts[mark.kind] ?? 0)"
        }
    }

    // MARK: EDS

    /// One row per element of the fit, in the fit's order.
    private static func edsRows(_ eds: EDSResults) -> [ResultRow] {
        eds.fit.rows.map { row in
            .edsComposition(id: "eds:\(eds.regionName):\(row.element):\(row.groupID)", row: row, regionName: eds.regionName,
                            abundanceRefusal: eds.fit.abundanceRefusal, abundanceCaveat: eds.fit.abundanceCaveat)
        }
    }

    // MARK: EELS

    /// The whole map's thickness, then each region's, in the order they were drawn.
    private static func eelsThicknessRows(_ eels: EELSResults) -> [ResultRow] {
        var out: [ResultRow] = []
        if let map = eels.map {
            out.append(.eelsWholeMapThickness(id: "eels:thickness:whole", map: map, lambdaSource: eels.lambdaSource, caveat: eels.thicknessCaveat))
        }
        if eels.regionThickness {
            out += eels.regions.map {
                .eelsRegionThickness(id: "eels:thickness:\($0.pin.id)", row: $0, method: eels.map?.method ?? EELSThickness.methodName,
                                     caveat: eels.thicknessCaveat)
            }
        }
        return out
    }

    /// The whole map's fitted edges in onset order, then each region's.
    private static func eelsEdgeRows(_ eels: EELSResults) -> [ResultRow] {
        var out = eels.edges.map { ResultRow.eelsEdge(id: "eels:edge:whole:\($0.id)", row: $0, regionName: "Whole map", method: eels.fitMethod) }
        if eels.regionEdges {
            for region in eels.regions {
                if let why = region.edgesUnavailable {
                    out.append(.eelsRegionEdgesRefused(id: "eels:edge:\(region.pin.id):refused", regionName: region.pin.name, reason: why,
                                                      method: eels.fitMethod))
                }
                out += region.edges.map { .eelsEdge(id: "eels:edge:\(region.pin.id):\($0.id)", row: $0, regionName: region.pin.name, method: eels.fitMethod) }
            }
        }
        return out
    }

    // MARK: FFT spots

    private static func spotRows(image: CalibratedImage, analysis: FFTAnalysis) -> [ResultRow] {
        analysis.spots.compactMap { spot in
            let id = "spot:\(spot.id.uuidString)"
            // The region the spot's own spectrum was transformed from (its key), not the region the room shows now.
            let region = spot.spectrumKey.crop.map { ResultRow.Region(col: $0.col, row: $0.row, width: $0.width, height: $0.height) }
                ?? ResultRow.Region(col: 0, row: 0, width: image.width, height: image.height)
            switch spot.outcome {
            case .measuring:
                return nil
            case .measured(let measured):
                return .spot(id: id, number: spot.number, measured: measured, region: region)
            case .refused(let failure):
                return .unmeasuredSpot(id: id, number: spot.number, clickRow: spot.row, clickCol: spot.col, region: region,
                                       reason: ResultRow.reason(failure))
            }
        }
    }
}
