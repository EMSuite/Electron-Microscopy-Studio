//
//  PadParticlesStep.swift
//  Role: what the Particles step gives the shared iPad frame: its picture, its tools, the bottom line's sentence and verb, and its export.
//

import ImagoCore
import ShellCanvas
import ShellControls
import ShellPad
import SwiftUI
import TEMCore
import TEMSession

extension PadParticlesPage {
    var panes: [PadPane] {
        let canvas = canvas
        return [PadPane(id: "image", name: "Image", size: canvas.image, zoom: canvas.zoom)]
    }

    var results: PadResults { analysis.report == nil ? .none : .fitting }

    /// Quiet once the particles belong to the settings: pressing it again finds the same.
    var verb: PadVerb {
        PadVerb("Find Particles", isQuiet: analysis.report != nil && analysis.isCurrent && analysis.showsObjects, disabledReason: blocker) { self.find() }
    }

    var sentence: PadSentence {
        if let notice { return PadSentence(.check, notice) }
        // While a finger has the box, the box comes first.
        if canvas.touch.live?.shape == .rectangle, let region {
            return PadSentence(.result, "Region \(region.width) \u{00D7} \(region.height) px", detail: "Left \(region.col), top \(region.row)")
        }
        let scale = scale ?? ParticleScale(perPixel: 1, unit: "px")
        if let pointed, analysis.isCurrent, let object = analysis.report?.objects.first(where: { $0.id == pointed }) { return Self.sentence(for: object, scale: scale) }
        switch analysis.situation {
        case .finding: return PadSentence(.working(nil), "Finding particles\u{2026}")
        case .failed(let why): return PadSentence(.check, "No particles found", detail: why)
        case .notFoundYet(let polarity):
            if let note = renderNote { return PadSentence(.check, "Next: draw a region", detail: note) }
            return PadSentence(.empty, "Next: Find Particles", detail: "Outlines and measures the \(polarity.rawValue) particles.")
        case .stale: return PadSentence(.check, "The settings changed", detail: "These particles were found before. Find them again.")
        case .selected(let object): return Self.sentence(for: object, scale: scale)
        case .found(let summary): return sentence(for: summary, scale: scale)
        }
    }

    /// Burnt-in labels are found as particles until a region leaves them out.
    var renderNote: String? {
        guard region == nil, let image, ParticleFormat.renderNote(notes: image.notes) != nil else { return nil }
        return "Labels and a scale bar in the picture count as particles until a region leaves them out."
    }

    private static func sentence(for object: ParticleObject, scale: ParticleScale) -> PadSentence {
        let row = ParticleRow(object, scale: scale)
        func length(_ value: Double) -> String { "\(ParticleFormat.number(value)) \(scale.unit)" }
        let size = "\(length(row.width)) wide, \(ParticleFormat.number(row.area)) \(scale.unit)\u{00B2}"
        return PadSentence(row.counted ? .result : .check, "Particle \(row.id): \(length(row.length)) long",
                           detail: row.counted ? size : "\(size). The edge cuts it, so it is not counted.")
    }

    private func length(_ pixels: Double, _ scale: ParticleScale) -> String { "\(ParticleFormat.number(pixels * scale.perPixel)) \(scale.unit)" }

    private func sentence(for summary: ParticleSummary, scale: ParticleScale) -> PadSentence {
        let words = ParticleFormat.sizes(summary, scale: scale)
        guard summary.counted > 0 else { return PadSentence(.check, summary.total == 0 ? "No particles found" : "No particle is counted", detail: words) }
        let count = summary.counted == 1 ? "1 particle" : "\(summary.counted) particles"
        guard let mean = summary.meanLengthPx else { return PadSentence(.result, count) }
        let doubt = renderNote ?? (scale.isCalibrated ? nil : "The image has no scale, so this is in pixels.")
        let others = [summary.medianLengthPx.map { "Median length \(length($0, scale))" }, summary.meanWidthPx.map { "mean width \(length($0, scale))" }].compactMap(\.self)
        return PadSentence(doubt == nil ? .result : .check, "\(count), mean length \(length(mean, scale))", detail: doubt ?? others.joined(separator: ", ") + ".")
    }
}

extension PadParticlesTool {
    var pictureTool: PictureTool<PadParticlesTool> {
        let (title, image, key, instruction): (String, String, KeyEquivalent, String) = switch self {
        case .select: ("Select", "hand.tap", "1", "Touch a particle to read it. Two fingers always zoom.")
        case .region: ("Region", "square.dashed", "2", "Drag a box: only the particles in it are looked for. Two fingers always zoom.")
        case .pan: ("Pan", "hand.raised", "3", "Drag to move the picture. Two fingers always zoom.")
        }
        return PictureTool(id: self, title: title, systemImage: image, instruction: instruction, shortcut: KeyboardShortcut(key, modifiers: [.command, .control]))
    }
}

extension PadExport {
    /// The Mac's file: every object found, the ones that are not counted too.
    func particles(of page: PadParticlesPage, in items: OpenItems) {
        guard let report = page.analysis.report, let image = page.image else { return }
        let text = ExportSnapshot.particlesCSV(report, image: image, openItems: items)
        write(ExportSnapshot.particlesName(fileName: image.fileName), "csv") { try Data(text.utf8).write(to: $0); return nil }
    }
}

struct PadParticlesExportMenu: View {
    let page: PadParticlesPage
    let items: OpenItems
    let export: PadExport

    var body: some View {
        Button("Particles (CSV)\u{2026}", systemImage: "tablecells") { export.particles(of: page, in: items) }
            .disabled(page.analysis.report == nil)
    }
}
