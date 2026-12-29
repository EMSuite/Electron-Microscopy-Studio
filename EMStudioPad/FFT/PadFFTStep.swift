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

    /// Also without a spot: a new box empties the table, and a tray that closed then would move the picture under the finger.
    var results: PadResults { .fitting }

    /// Find Spots measures the new place after the box has moved: that is the next thing to do while there are no spots.
    var verb: PadVerb {
        PadVerb("Find Spots", isQuiet: !spots.isEmpty,
                disabledReason: analysis.isFindingSpots || findsNext ? "The spots are being looked for." : analysis.isSpectrumCurrent ? nil : "The transform is not ready yet.") {
            self.findSpots()
        }
    }

    var sentence: PadSentence {
        if let notice { return PadSentence(.check, notice) }
        // While a finger has the box, the box comes first.
        if imageCanvas.touch.isActive, let image, let region = analysis.region, analysis.spectrumFailure == nil {
            return PadSentence(.empty, "Box \(FFTRoomFormat.pixelSize(region, imageWidth: image.width, imageHeight: image.height))",
                               detail: "Left \(region.col), top \(region.row)")
        }
        if transformCanvas.touch.isActive {
            return analysis.isSpectrumCurrent ? PadSentence(.empty, "Lift to measure here") : PadSentence(.working(nil), "Transforming\u{2026}")
        }
        if findsNext, analysis.spectrumFailure == nil { return PadSentence(.working(nil), "Finding spots\u{2026}") }
        return switch analysis.situation {
        case .failed(let failure): PadSentence(.check, "No transform", detail: failure)
        case .transforming: PadSentence(.working(nil), "Transforming\u{2026}")
        case .findingSpots: PadSentence(.working(nil), "Finding spots\u{2026}")
        case .foundNone(let failure): PadSentence(.check, spots.isEmpty ? "No spots found" : "These are the earlier spots", detail: failure)
        case .spot(let spot): sentence(for: spot)
        case .spots(let count): PadSentence(.result, count == 1 ? "1 spot" : "\(count) spots", detail: "Touch one to read its spacing.")
        case .empty: PadSentence(.empty, "Touch a spot to measure it", detail: boxHint)
        }
    }

    private var boxHint: String {
        guard let image, FFTRegion.centredSquare(width: image.width, height: image.height) != nil else { return FFTRoomFormat.noRegionPossible }
        return analysis.region == nil ? "Drag on the image to transform only a part." : "Drag the box to compare places."
    }

    private func sentence(for spot: FFTSpot) -> PadSentence {
        switch spot.outcome {
        case .measuring: return PadSentence(.working(nil), "Measuring the spot\u{2026}")
        case .refused(let failure):
            let words = FFTRoomFormat.touchRefusal(failure), prefix = "Not measured: "
            return PadSentence(.check, "Not measured", detail: words.hasPrefix(prefix) ? String(words.dropFirst(prefix.count)) : words)
        case .measured(let measured):
            let d = FFTRoomFormat.length(measured.d, unit: measured.units), q = FFTRoomFormat.reciprocal(measured.q, realUnit: measured.units)
            let crop = spot.spectrumKey.crop
            let doubt = FFTRoomFormat.doubt(measured, width: crop?.width ?? image?.width ?? 0, height: crop?.height ?? image?.height ?? 0)
            return PadSentence(doubt == nil ? .result : .check, "Spacing \(d)", detail: "\(q). \(doubt ?? boxHint)", spokenTitle: FFTRoomFormat.spoken("Spacing \(d)"))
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
