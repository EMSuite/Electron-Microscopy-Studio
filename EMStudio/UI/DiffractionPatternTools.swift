//
//  DiffractionPatternTools.swift
//  Role: the Diffraction room's tools as the strip beside the pattern draws them (#1346, EMSuiteUI's `pictureTools`): their words,
//        symbols, keys and one-line instructions, which a pattern offers (`DiffractionSections.tools`), and what Tilt waits for. What a
//        tool does with the pointer is the pattern pane's (`DiffractionRoom`); the tool in hand is `DiffractionViewState.tool`.
//

import ShellControls
import SwiftUI
import TEMCore
import TEMSession

enum DiffractionPatternTools {
    /// The line above the pattern with Tilt in hand while there is nothing on the pattern to tilt. The tool can be picked all the same:
    /// a dimmed one said why only on hover, which touch does not have (#1375).
    static let tiltNeedsSpots = "Needs simulated spots to tilt: index the pattern or show them first."

    /// The strip beside the pattern of `item`; empty while a Simulation document waits for its phase, when there is no pattern.
    static func shown(for item: OpenItem) -> [PictureTool<DiffractionViewState.Tool>] {
        guard !SimulationEmptyState.isShown(for: item) else { return [] }
        let analysis = item.diffraction
        return tools(DiffractionSections.kind(of: item.url), tilts: tilts(analysis))
    }

    /// Whether simulated spots are drawn over the pattern, for Tilt to move.
    static func tilts(_ analysis: DiffractionAnalysis) -> Bool { analysis.simulation.isShown && analysis.drawnOrientation != nil }

    /// The tools of a pattern of `kind`. `tilts`: simulated spots are drawn over it.
    static func tools(_ kind: DiffractionSections.Kind, tilts: Bool) -> [PictureTool<DiffractionViewState.Tool>] {
        DiffractionSections.tools(kind).map { $0.pictureTool(tilts: tilts) }
    }

    /// Puts a tool the pattern at `url` offers in hand, when the one in hand is not one of them.
    static func settle(_ view: DiffractionViewState, url: URL) {
        let tools = DiffractionSections.tools(DiffractionSections.kind(of: url))
        if !tools.contains(view.tool), let first = tools.first { view.tool = first }
    }
}

extension DiffractionViewState.Tool {
    func pictureTool(tilts: Bool) -> PictureTool<Self> {
        PictureTool(id: self, title: title, systemImage: systemImage,
                    instruction: self == .tilt && !tilts ? DiffractionPatternTools.tiltNeedsSpots : instruction,
                    shortcut: KeyboardShortcut(shortcutKey, modifiers: [.command, .control]),
                    accessibilityIdentifier: "diffraction.tool.\(rawValue)")
    }

    private var title: String {
        switch self {
        case .ring: "Ring"
        case .spot: "Spot"
        case .tilt: "Tilt"
        }
    }

    private var systemImage: String {
        switch self {
        case .ring: "circle.circle"
        case .spot: "smallcircle.filled.circle"
        case .tilt: "rotate.3d"
        }
    }

    /// ⌃⌘1 to ⌃⌘3, as the Image room's tools: a tool keeps its key on a pattern without the Ring.
    private var shortcutKey: KeyEquivalent {
        switch self {
        case .ring: "1"
        case .spot: "2"
        case .tilt: "3"
        }
    }

    /// What the pointer does with the tool in hand, one line.
    private var instruction: String {
        switch self {
        case .ring: "Drag from the inner to the outer edge of a ring."
        case .spot: "Click a spot to measure it."
        case .tilt: "Drag to tilt the simulated spots; \u{2325} drag turns them about the beam. \u{2325} arrow keys tilt 0.1°, with \u{21E7} 1°."
        }
    }
}
