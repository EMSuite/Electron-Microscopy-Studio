//
//  PadFFTStep.swift
//  Role: what the FFT step gives the shared iPad frame: its two pictures, its tools, the bottom line's sentence and verb.
//

import ImagoCore
import ImagoFFT
import ShellCanvas
import ShellControls
import ShellPad
import SwiftUI
import TEMCore
import TEMSession

extension PadFFTPage {
    static let imagePane = "image", transformPane = "transform"

    var panes: [PadPane] {
        let image = imageCanvas, transform = transformCanvas
        return [PadPane(id: Self.imagePane, name: "Image", size: image.image, zoom: image.zoom),
                PadPane(id: Self.transformPane, name: "Transform", size: transform.image, zoom: transform.zoom)]
    }

    /// While the person measures nothing there is no table, and the tray has no room to give away.
    var results: PadResults { spots.isEmpty ? .none : .fitting }

    /// Find Spots measures the new place after the box has moved: that is the next thing to do while there are no spots.
    var verb: PadVerb {
        PadVerb("Find Spots", isQuiet: !spots.isEmpty,
                disabledReason: analysis.isFindingSpots ? "The spots are being looked for." : analysis.isSpectrumCurrent ? nil : "The transform is not ready yet.") {
            self.findSpots()
        }
    }

    var sentence: PadSentence {
        if let notice { return PadSentence(.check, notice) }
        if let failure = analysis.spectrumFailure { return PadSentence(.check, "No transform", detail: failure) }
        guard let image, analysis.spectrum != nil else { return PadSentence(.working(nil), "Transforming\u{2026}") }
        // While a finger has the box, the box comes first.
        if imageCanvas.touch.isActive, let region = analysis.region {
            return PadSentence(.result, "Box \(FFTRoomFormat.pixelSize(region, imageWidth: image.width, imageHeight: image.height))",
                               detail: "Left \(region.col), top \(region.row)")
        }
        if transformCanvas.touch.isActive { return PadSentence(.empty, "Lift to measure here") }
        if analysis.isFindingSpots { return PadSentence(.working(nil), "Finding spots\u{2026}") }
        if let failure = analysis.findSpotsFailure { return PadSentence(.check, "No spots found", detail: failure) }
        if let selected { return Self.sentence(for: selected, hint: boxHint) }
        if !spots.isEmpty { return PadSentence(.result, spots.count == 1 ? "1 spot" : "\(spots.count) spots", detail: "Touch one to read its spacing.") }
        return PadSentence(.empty, "Touch a spot to measure it", detail: boxHint)
    }

    private var boxHint: String {
        guard let image, FFTRegion.centredSquare(width: image.width, height: image.height) != nil else { return FFTRoomFormat.noRegionPossible }
        return analysis.region == nil ? "Drag on the image to transform only a part." : "Drag the box to compare places."
    }

    private static func sentence(for spot: FFTSpot, hint: String) -> PadSentence {
        switch spot.outcome {
        case .measuring: return PadSentence(.working(nil), "Measuring the spot\u{2026}")
        case .refused(let failure):
            let words = FFTRoomFormat.touchRefusal(failure), prefix = "Not measured: "
            return PadSentence(.check, "Not measured", detail: words.hasPrefix(prefix) ? String(words.dropFirst(prefix.count)) : words)
        case .measured(let spot):
            let d = FFTRoomFormat.length(spot.d, unit: spot.units), q = FFTRoomFormat.reciprocal(spot.q, realUnit: spot.units)
            return PadSentence(spot.neighbour ? .check : .result, "Spacing \(d)", detail: spot.neighbour ? "\(q). \(FFTRoomFormat.neighbourNote)" : "\(q). \(hint)",
                               spokenTitle: FFTRoomFormat.spoken("Spacing \(d)"))
        }
    }
}

extension PadFFTTool {
    var pictureTool: PictureTool<PadFFTTool> {
        let (title, image, key, instruction): (String, String, KeyEquivalent, String) = switch self {
        case .adjust: ("Adjust", "square.dashed", "1", "Drag the box, and touch a spot to measure it. Two fingers always zoom.")
        case .pan: ("Pan", "hand.raised", "2", "Drag to move a picture. Two fingers always zoom.")
        }
        return PictureTool(id: self, title: title, systemImage: image, instruction: instruction, shortcut: KeyboardShortcut(key, modifiers: [.command, .control]))
    }
}

/// One of the step's pictures, by the pane the frame asks for.
struct PadFFTPicture: View {
    let page: PadFFTPage
    let context: PadPictureContext

    var body: some View {
        if context.id == PadFFTPage.transformPane { PadFFTTransformPicture(page: page, context: context) } else { PadFFTImagePicture(page: page, context: context) }
    }
}
