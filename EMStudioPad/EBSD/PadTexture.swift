//
//  PadTexture.swift
//  Role: the pole figures of one phase of the map, made off the main actor by the shared figures (`ShellOrientation`), and which of them is
//        on screen. They lie as the map lies: right and up in the figure are right and up on the map.
//

import DiffractoOrientation
import Foundation
import Observation
import ShellOrientation
import TEMBase
import TEMCore
import TEMSession

@Observable
final class PadTexture {
    /// The poles of the Mac's families, then the inverse pole figure along Z.
    private(set) var figures: [OrientationFigure] = []
    private(set) var phaseID: Int?
    private(set) var isWorking = false
    private(set) var failure: String?
    var index = 0
    @ObservationIgnored private var task: Task<Void, Never>?

    var figure: OrientationFigure? { figures.indices.contains(index) ? figures[index] : nil }

    static func phases(of document: OrientationMapSession.Document) -> [(id: Int, phase: CrystalPhase)] {
        document.phasesInData.filter { $0.id != PhaseList.notIndexedID && $0.phase.pointGroup != nil }
    }

    /// Makes the figures of `phaseID`, else of the phase shown before, else of the phase with the most points.
    func show(_ document: OrientationMapSession.Document, phaseID wanted: Int? = nil) {
        task?.cancel()
        failure = nil
        let phases = Self.phases(of: document)
        let kept = wanted ?? phaseID
        let id = phases.contains { $0.id == kept } ? kept : phases.max { document.phaseCounts[$0.id] ?? 0 < document.phaseCounts[$1.id] ?? 0 }?.id
        // Never the figures of another phase or of the map lying otherwise under the new words.
        figures = []
        phaseID = id
        guard let id else {
            isWorking = false
            failure = "No indexed phase has a point group."
            return
        }
        isWorking = true
        let map = document.map, sampleX = document.sampleX
        task = Task { [weak self] in
            var made: [OrientationFigure] = [], said: String?
            do { made = try await Self.make(map, phaseID: id, sampleX: sampleX) } catch { said = ErrorDetail.text(error) }
            guard let self, !Task.isCancelled else { return }
            figures = made
            failure = said
            isWorking = false
        }
    }

    func clear() {
        task?.cancel()
        figures = []
        phaseID = nil
        failure = nil
        isWorking = false
        index = 0
    }

    @concurrent private nonisolated static func make(_ map: CrystalMap, phaseID: Int, sampleX: SampleXOnMap) async throws -> [OrientationFigure] {
        guard let phase = map.phases[id: phaseID], let group = phase.pointGroup else { return [] }
        let orientations = try map.points(ofPhases: [phase.name]).orientations(), lattice = phase.crystalLattice
        let onMap = PadTextureFrame.turned(orientations, sampleX: sampleX), names = PadTextureFrame.names(sampleX)
        var figures: [OrientationFigure] = []
        for family in MapTexture.families(for: group) {
            try Task.checkCancellation()
            figures.append(try .pole(onMap, family: family.indices.map { Int($0) }, lattice: lattice, right: names.right, up: names.up))
        }
        try Task.checkCancellation()
        figures.append(try .inversePole(orientations, direction: SIMD3(0, 0, 1), name: "Z", lattice: lattice))
        return figures
    }
}

/// The sample's axes on the map. The figures draw their first axis to the right and their second up, so the orientations are given from the axes
/// that point there.
nonisolated enum PadTextureFrame {
    /// The quarter turns about Z from the sample's X to the direction that points right on the map.
    private static func quarters(_ sampleX: SampleXOnMap) -> Int {
        switch sampleX {
        case .right: 0
        case .down: 1
        case .left: 2
        case .up: 3
        }
    }

    static func names(_ sampleX: SampleXOnMap) -> (right: String, up: String) {
        switch sampleX {
        case .right: ("X", "Y")
        case .down: ("Y", "\u{2212}X")
        case .left: ("\u{2212}X", "\u{2212}Y")
        case .up: ("\u{2212}Y", "X")
        }
    }

    static func turned(_ orientations: Orientations, sampleX: SampleXOnMap) -> Orientations {
        let quarters = quarters(sampleX)
        guard quarters > 0 else { return orientations }
        let half = Double(quarters) * .pi / 4, turn = SIMD4(cos(half), 0, 0, sin(half))
        // A direction on the map is turned into the sample first, then into the crystal.
        return Orientations(quaternions: orientations.quaternions.map { Rotation.product($0, turn) }, symmetry: orientations.symmetry)
    }
}
