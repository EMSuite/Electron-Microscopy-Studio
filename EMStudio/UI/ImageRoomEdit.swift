//
//  ImageRoomEdit.swift
//  Role: the Edit section of the Image room (#1382): crop, quarter turns and flips; a turn by an angle, binning and smoothing are behind More
//        Settings. A file is never changed: its first edit opens a copy, and the copy, as a series' sum, lists its edits with Undo, Redo
//        and Revert. Also the rectangle that Crop draws on the picture (`CropOverlay`). Presentation only: an edit is
//        `AppState.apply(_:to:)`, its pixels `ImageEdit`'s.
//

import ImagoCore
import ShellControls
import ShellInspector
import SwiftUI
import TEMCore
import TEMSession

struct ImageRoomEditSection: View {
    @Environment(AppState.self) private var appState
    let item: OpenItem
    let crop: CropDraft

    var body: some View {
        let refusal = appState.imageRoomTools.refusal(on: item), isBusy = appState.imageRoomTools.editsRunning > 0
        let isOpening = item.made == nil && appState.isMaking(from: item)
        InspectorSection("Edit") {
            if crop.isOn(item) {
                InspectorNote("Drag a rectangle on the image, or type it.")
                ForEach(CropDraft.Side.allCases, id: \.self) { side in cropRow(side) }
                InspectorActionRow {
                    Button("Cancel") { crop.end() }
                        .accessibilityIdentifier("image.edit.crop.cancel")
                    Button("Crop") { PendingEdits.run { applyCrop() } }
                        .disabled(isBusy || isOpening)
                        .accessibilityIdentifier("image.edit.crop.apply")
                }
            } else {
                Group {
                    InspectorActionRow {
                        Button("Crop…", systemImage: "crop") { beginCrop() }
                            .disabled(isBusy)
                            .accessibilityIdentifier("image.edit.crop")
                    }
                    InspectorActionRow {
                        Button("Turn Left", systemImage: "rotate.left") { make(.turnLeft) }
                            .accessibilityIdentifier("image.edit.turnLeft")
                        Button("Turn Right", systemImage: "rotate.right") { make(.turnRight) }
                            .accessibilityIdentifier("image.edit.turnRight")
                    }
                    InspectorActionRow {
                        Button("Flip Horizontal") { make(.flipHorizontal) }
                            .accessibilityIdentifier("image.edit.flipHorizontal")
                        Button("Flip Vertical") { make(.flipVertical) }
                            .accessibilityIdentifier("image.edit.flipVertical")
                    }
                }
                .disabled(isOpening)
            }
            if isBusy { ProgressView().controlSize(.small).accessibilityLabel("Making the edit") }
            if let refusal { InspectorWarning(refusal).accessibilityIdentifier("image.edit.refusal") }
            if item.made != nil {
                ImageEditList(item: item) { change in Task { await appState.changeEdits(of: item, change) } }
                InspectorNote(SeriesWords.notSaved)
            } else if refusal == nil, !crop.isOn(item) {
                InspectorNote("Edits open a copy. The file stays as it is.")
            }
        }
        // What was in the way may be gone.
        .onChange(of: item.measurements.marks.count) { appState.imageRoomTools.editRefusal = nil }
        .onChange(of: item.measurements.handScale) { appState.imageRoomTools.editRefusal = nil }
        .onChange(of: item.fft.spotCount) { appState.imageRoomTools.editRefusal = nil }
        .onChange(of: item.hasWorkToClear) { appState.imageRoomTools.editRefusal = nil }
    }

    private func cropRow(_ side: CropDraft.Side) -> some View {
        let image = item.session.imageOrBlank
        let whole = switch side {
        case .left, .top: 0
        case .width: image.width
        case .height: image.height
        }
        return InspectorRow(side.rawValue.capitalized) {
            OptionalNumericField(title: side.rawValue.capitalized, value: crop.value(side), format: IntegerFormatStyle<Int>.number.grouping(.never),
                                 unit: "px", prompt: "\(whole)") { crop.set(side, to: $0, width: image.width, height: image.height) }
                .accessibilityIdentifier("image.edit.crop.\(side.rawValue)")
        }
    }

    /// A crop that would be refused is refused before a rectangle is drawn.
    private func beginCrop() {
        let image = item.session.imageOrBlank
        let refusal = appState.refusal(of: .crop(row: 0, column: 0, height: image.height, width: image.width), on: item)
        appState.imageRoomTools.editRefusal = refusal.map { (item.id, $0) }
        if refusal == nil { crop.begin(on: item) }
    }

    private func applyCrop() {
        guard let region = crop.region else {
            appState.imageRoomTools.editRefusal = (item.id, "There is no rectangle yet. Drag one on the image, or type its numbers.")
            return
        }
        crop.end()
        make(.crop(row: region.row, column: region.col, height: region.height, width: region.width))
    }

    private func make(_ edit: ImageEdit) {
        Task { await appState.apply(edit, to: item) }
    }
}

/// The edits made on an image, in order, and the way back.
private struct ImageEditList: View {
    let item: OpenItem
    let change: (EditChange) -> Void

    var body: some View {
        if let edits = item.made?.edits { rows(edits) }
    }

    @ViewBuilder private func rows(_ edits: ImageEditModel) -> some View {
        if !edits.edits.isEmpty {
            InspectorNote(edits.edits.enumerated().map { "\($0.offset + 1). \($0.element.title(locale: UnitDisplay.reader))" }.joined(separator: "\n"))
                .accessibilityIdentifier("image.edit.list")
        }
        if edits.canUndo || edits.canRedo {
            InspectorActionRow {
                Button("Undo Edit") { change(.undo) }.disabled(!edits.canUndo)
                    .accessibilityIdentifier("image.edit.undo")
                Button("Redo Edit") { change(.redo) }.disabled(!edits.canRedo)
                    .accessibilityIdentifier("image.edit.redo")
            }
            InspectorActionRow {
                Button("Revert") { change(.revert) }.disabled(!edits.canUndo)
                    .help("Takes every edit back. Redo Edit makes them again.")
                    .accessibilityIdentifier("image.edit.revert")
            }
        }
    }
}

/// The edits that compute new values, behind More Settings.
struct ImageRoomEditDetailsSection: View {
    @Environment(AppState.self) private var appState
    let item: OpenItem
    @State private var degrees: Double?
    @State private var factor = 2
    @State private var method = ImageEdit.BinMethod.sum
    @State private var sigma = 1.0

    private static let decimal = FloatingPointFormatStyle<Double>.number.precision(.significantDigits(1...4))

    var body: some View {
        InspectorSection("More Edits") {
            InspectorRow("Angle") {
                OptionalNumericField(title: "Angle", value: degrees, format: Self.decimal, unit: "°", prompt: "0") { degrees = $0 }
                    .help("Counter-clockwise. The corners left empty are cut off.")
                    .accessibilityIdentifier("image.edit.angle")
            }
            InspectorActionRow {
                Button("Turn by Angle") { make(orSay: "Type the angle first.") { degrees.map { .rotate(degrees: $0, corners: .cut) } } }
                    .accessibilityIdentifier("image.edit.rotate")
            }
            InspectorRow("Bin") {
                Stepper(value: $factor, in: 2...ImageEdit.largestBin) { Text(verbatim: "\(factor) × \(factor) px").monospacedDigit() }
                    .accessibilityLabel("Bin")
                    .accessibilityValue("\(factor) by \(factor) pixels")
                    .accessibilityIdentifier("image.edit.binFactor")
            }
            SegmentedPicker(label: "Binned value", items: [(ImageEdit.BinMethod.sum, .title("Sum")), (.mean, .title("Mean"))], selection: $method)
                .accessibilityIdentifier("image.edit.binMethod")
            InspectorActionRow {
                Button("Bin") { make { .bin(factor: factor, method: method) } }
                    .accessibilityIdentifier("image.edit.bin")
            }
            InspectorRow("Smoothing σ") {
                OptionalNumericField(title: "Smoothing sigma", value: sigma, format: Self.decimal, unit: "px", prompt: "1") { sigma = $0 }
                    .accessibilityIdentifier("image.edit.sigma")
            }
            InspectorActionRow {
                Button("Smooth") { make { .smooth(sigma: sigma) } }
                    .accessibilityIdentifier("image.edit.smooth")
            }
        }
    }

    /// The number still being typed counts (`PendingEdits`), so the edit is made of the fields after they are taken.
    private func make(orSay missing: String = "", _ edit: @escaping () -> ImageEdit?) {
        PendingEdits.run {
            guard let edit = edit() else {
                appState.imageRoomTools.editRefusal = (item.id, missing)
                return
            }
            Task { await appState.apply(edit, to: item) }
        }
    }
}

// MARK: - The rectangle on the picture

/// Crop's rectangle: a drag draws it, what would be cut off is dimmed. The pane's pan and zoom come back when the crop is made or cancelled.
struct CropOverlay: View {
    let crop: CropDraft
    let geometry: MarkGeometry

    var body: some View {
        ZStack {
            Canvas { context, size in
                guard let region = ParticleRegion.clamped(crop.region, width: geometry.imageWidth, height: geometry.imageHeight) else { return }
                let rect = ParticleRegionOverlay.rect(of: region, in: geometry)
                var outside = Path(CGRect(origin: .zero, size: size))
                outside.addRect(rect)
                context.fill(outside, with: .color(.black.opacity(0.45)), style: FillStyle(eoFill: true))
                context.stroke(Path(rect), with: .color(.white), lineWidth: 2)
            }
            .allowsHitTesting(false)
            Color.clear
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 2).onChanged { draw($0) }.onEnded { draw($0) })
                .pointerStyle(.rectSelection)
        }
        .accessibilityHidden(true)   // the section's Crop row says where it is, and its buttons make and cancel it
    }

    private func draw(_ value: DragGesture.Value) {
        guard let region = ParticleRegion.drawn(from: geometry.imagePoint(atPanePoint: value.startLocation),
                                                to: geometry.imagePoint(atPanePoint: value.location),
                                                width: geometry.imageWidth, height: geometry.imageHeight), region != crop.region else { return }
        crop.setRegion(region)
    }
}
