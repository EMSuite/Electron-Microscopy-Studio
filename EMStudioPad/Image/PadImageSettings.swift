//
//  PadImageSettings.swift
//  Role: the Image room's settings on iPad, in inspector rows: the selected mark, the scale, the contrast, the file's databar and frames, and
//        the list of marks. Every value is the shared item's; nothing here computes one.
//

import ImagoCore
import ShellCanvas
import ShellControls
import ShellInspector
import ShellMetal
import SwiftUI
import TEMBase
import TEMCore
import TEMSession

struct PadImageSettings: View {
    let room: PadImages
    let isTypingLength: FocusState<Bool>.Binding
    static let scaleEntryID = "Set Scale"

    var body: some View {
        if let page = room.page, let image = page.image {
            // Set Scale has the panel's top while it is open: its field must be in sight, over the keyboard.
            if room.scaleEntry != nil {
                InspectorSection("Set Scale") { PadScaleEntryRows(room: room, page: page, hasFocus: isTypingLength) }.id(Self.scaleEntryID)
            } else {
                if let mark = page.current, mark.kind == .profile { PadProfileSection(page: page, mark: mark) }
                PadScaleSection(room: room, page: page, image: image)
            }
            PadContrastSection(presentation: page.item.presentation)
            PadFileSection(room: room, page: page)
            if page.measurements.marks.count > 1 { PadMarksSection(page: page, image: image) }
        } else if let item = room.items.selected {
            // On its way, or not read again after its memory was needed: the person can still close it.
            InspectorSection("File") {
                if let failure = item.readFailure { InspectorWarning(failure) } else { InspectorNote("The image is being read.") }
                InspectorActionRow {
                    if item.readFailure != nil {
                        Button("Try Again") { room.failure = nil; room.items.restoreSelected() }.accessibilityIdentifier("pad.image.retry")
                    }
                    PadCloseButton(room: room, item: item)
                }
            }
        }
    }
}

/// Closes the image, and asks first when marks, a scale or the work in FFT would be lost.
private struct PadCloseButton: View {
    let room: PadImages
    let item: OpenItem
    @State private var isAsking = false
    /// Found once at the press: it looks at the disk.
    @State private var loss: String?

    var body: some View {
        Button("Close Image") {
            loss = lost
            if loss == nil { room.close(item) } else { isAsking = true }
        }
            .accessibilityIdentifier("pad.image.close")
            .confirmationDialog("Close \(item.url.lastPathComponent)?", isPresented: $isAsking, titleVisibility: .visible) {
                Button("Close Image", role: .destructive) { room.close(item) }
            } message: {
                Text(loss ?? "")
            }
    }

    /// What goes with the image; nil when nothing does. Marks and a scale are kept in the app, unless that failed; the work in FFT is not kept yet.
    private var lost: String? {
        switch (item.hasWork && room.work.losesMarks(of: item), item.fft.work != nil) {
        case (true, true): "Its marks and the scale set by hand could not be kept and are lost, and so is the work in FFT, which is not saved yet."
        case (true, false): "Its marks and the scale set by hand could not be kept and are lost."
        case (false, true): "The work in FFT is not saved yet and is lost."
        case (false, false): nil
        }
    }
}

private extension OpenItem {
    var hasWork: Bool { !measurements.marks.isEmpty || measurements.handScale != nil }
}

/// A profile's width. Its length stands in the bottom line and Delete beside the line itself.
private struct PadProfileSection: View {
    let page: PadImagePage
    let mark: ImageMark

    var body: some View {
        InspectorSection("Profile") {
            AdjustmentSlider("Width", help: "The mean over this many pixels across the line.",
                             value: Binding(get: { Double(page.measurements.mark(mark.id)?.width ?? mark.width) },
                                            set: { page.setWidth(Int($0.rounded()), of: mark.id) }),
                             in: 1...Double(ImageMeasurements.maximumWidth), step: 1, format: .number.precision(.fractionLength(0)), unit: "px", defaultValue: 1)
        }
    }
}

/// The databar's switch, and the way out when a mark lies on the databar.
private struct PadDatabarRows: View {
    let page: PadImagePage
    let title: String
    /// In Set Scale the mark on the databar is the line in use: it is not asked to go.
    var offersRemoval = true

    var body: some View {
        let item = page.item
        if let cut = item.databarCut {
            InspectorSwitchRow(title, isOn: Binding(get: { item.keepsDatabar }, set: { item.setKeepsDatabar($0) }))
                .disabled(item.keepsDatabar && item.databarRefusal != nil)
                .accessibilityIdentifier("pad.image.databar")
            if offersRemoval || item.databarRefusal == nil {
                InspectorNote(item.databarRefusal ?? (item.keepsDatabar ? "Measured as part of the image." : cut.note(leftOut: true)))
            }
            if offersRemoval, item.databarRefusal != nil {
                InspectorActionRow {
                    Button("Remove Marks on the Databar") { page.remove(item.marksOnDatabar) }
                        .accessibilityIdentifier("pad.image.databar.removeMarks")
                }
            }
        }
    }
}

/// The pixel size, where it comes from, and Set Scale.
private struct PadScaleSection: View {
    let room: PadImages
    let page: PadImagePage
    let image: CalibratedImage

    var body: some View {
        InspectorSection("Scale") {
            InspectorValueRow("Pixel size", ImageInfoFormat.sampling(image.x))
            if image.hasSquarePixels == false { InspectorValueRow("Vertical", ImageInfoFormat.sampling(image.y)) }
            InspectorValueRow("Source", ImageInfoFormat.calibrationSource(image, hand: page.item.session.handScale, semSource: page.item.session.sem?.pixelSizeSource))
            InspectorActionRow {
                Button("Set Scale\u{2026}") { room.beginSettingScale() }
                    .accessibilityIdentifier("pad.image.scale.set")
                if page.measurements.handScale != nil {
                    Button("Use the File\u{2019}s Calibration") { page.set(nil) }
                        .accessibilityIdentifier("pad.image.scale.useFile")
                }
            }
            InspectorSwitchRow("Scale bar", isOn: Bindable(page.item.presentation).showsScaleBar)
        }
    }
}

private struct PadScaleEntryRows: View {
    @Bindable var room: PadImages
    let page: PadImagePage
    let hasFocus: FocusState<Bool>.Binding

    var body: some View {
        if let entry = room.scaleEntry {
            let pixels = SetScaleFormat.linePixels(page.measurements), scale = room.typedScale
            if let pixels { InspectorValueRow("Line", "\(UnitDisplay.number(pixels, digits: 5)) px") }
            // The number pad opens over its field. In the tray the field stands left, so the pad leaves the button at the right end free.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    Text("Known length").fixedSize()
                    length(entry)
                    unit(entry).frame(minWidth: 260)
                }
                VStack(spacing: 8) {
                    InspectorRow("Known length") { length(entry) }
                    unit(entry)
                }
            }
            if let scale { InspectorValueRow("New pixel size", SetScaleFormat.preview(scale)) }
            // A microscope draws its scale bar on the databar, which is cut off when the image opens.
            PadDatabarRows(page: page, title: "Show the databar", offersRemoval: false)
            // What is missing stands in the bottom line, beside the button that sets the scale.
            InspectorActionRow {
                Button("Cancel") { close { room.scaleEntry = nil } }
                    .accessibilityIdentifier("pad.image.scale.cancel")
            }
            // Back at the picture, the keyboard would cover half of it.
            .onChange(of: room.tool) { hasFocus.wrappedValue = false }
            .onChange(of: page.measurements.marks) { hasFocus.wrappedValue = false }
        }
    }

    private func length(_ entry: ScaleEntry) -> some View {
        TextField("Length", text: Binding(get: { entry.text }, set: { room.scaleEntry?.text = $0 }))
            .keyboardType(.decimalPad)
            .textFieldStyle(.roundedBorder)
            .multilineTextAlignment(.trailing)
            .frame(width: 110)
            .focused(hasFocus)
            .onSubmit { close { room.applyScale() } }
            .accessibilityIdentifier("pad.image.scale.length")
    }

    private func unit(_ entry: ScaleEntry) -> some View {
        SegmentedPicker(label: "Unit", items: HandScale.units.map { ($0, .title($0)) },
                        selection: Binding(get: { entry.unit }, set: { room.scaleEntry?.unit = $0 }))
            .accessibilityIdentifier("pad.image.scale.unit")
    }

    /// Lets go of the keyboard before its field goes: iPadOS otherwise keeps the keyboard's room free in the next window size.
    private func close(_ action: () -> Void) {
        hasFocus.wrappedValue = false
        action()
    }
}

/// The histogram with the window's two edges, the colour maps and the gamma.
private struct PadContrastSection: View {
    @Bindable var presentation: ImagePresentation
    /// Grey first, as microscopes show it.
    private static let maps: [(ColormapKind, String)] = [(.gray, "Gray"), (.inferno, "Inferno"), (.viridis, "Viridis"), (.rdbu, "RdBu")]

    var body: some View {
        InspectorSection("Contrast") {
            if let histogram = presentation.canvas?.histogram {
                let span = histogram.maximum - histogram.minimum
                HistogramChart(counts: histogram.counts,
                               statistics: HistogramStatistics(minimum: histogram.minimum, maximum: histogram.maximum, mean: Float(histogram.mean)),
                               rangeLo: edge(\.windowLow, at: 0, from: histogram.minimum, span: span),
                               rangeHi: edge(\.windowHigh, at: 1, from: histogram.minimum, span: span),
                               reset: presentation.resetRange)
                    .accessibilityIdentifier("pad.image.histogram")
            } else {
                InspectorNote("No finite value: there is no histogram.")
            }
            SegmentedPicker(label: "Colormap", items: Self.maps.map { ($0.0, .title($0.1)) }, selection: $presentation.colormap)
                .accessibilityIdentifier("pad.image.colormap")
            AdjustmentSlider("Gamma", value: $presentation.gamma, in: 0.2...5, defaultValue: 1)
        }
    }

    /// A window edge as a fraction of the data's range, held inside it as on the Mac.
    private func edge(_ path: ReferenceWritableKeyPath<ImagePresentation, Float?>, at end: Float, from low: Float, span: Float) -> Binding<Float> {
        Binding(get: { presentation[keyPath: path].map { span > 0 ? min(max(($0 - low) / span, 0), 1) : end } ?? end },
                set: { presentation[keyPath: path] = DisplayWindow.edge(at: $0, from: low, to: low + span) })
    }
}

/// What the file is and what must be said about it, its databar and its frames, and Close.
private struct PadFileSection: View {
    let room: PadImages
    let page: PadImagePage

    var body: some View {
        let item = page.item
        InspectorSection("File") {
            // While Set Scale is open it has the switch.
            if room.scaleEntry == nil { PadDatabarRows(page: page, title: "Measure with databar") }
            if let stack = item.stack {
                AdjustmentSlider("Frame", value: Binding(get: { Double(item.requestedFrame + 1) },
                                                         set: { room.items.slideFrame(item, to: Int($0.rounded()) - 1) }),
                                 in: 1...Double(max(stack.frameCount, 2)), step: 1, format: .number.precision(.fractionLength(0)),
                                 unit: "of \(stack.frameCount)")
                    .accessibilityIdentifier("pad.image.frame")
                InspectorSwitchRow("Same contrast for every frame", isOn: Binding(
                    get: { item.presentation.contrast == .own },
                    set: { $0 ? item.presentation.holdCurrentRange() : item.presentation.releaseRange() }))
            }
            if let failure = item.readFailure { InspectorWarning(failure) }
            notes
            InspectorActionRow {
                if item.canGoBack { PadGoBackButton(page: page) }
                if item.hasKeptMarksToDelete { PadDeleteKeptMarksButton(room: room, item: item) }
                PadCloseButton(room: room, item: item)
            }
        }
    }

    /// Closing would lose marks or a scale: they are not in the session file, and the app could not keep them.
    private var losesWork: Bool { page.item.hasWork && page.measurements.isDirty && !room.work.keepsMarks(of: page.item) }

    /// What the reader and the session file beside the image have to say.
    @ViewBuilder private var notes: some View {
        ForEach(page.image?.notes ?? [], id: \.self) { InspectorNote($0) }
        if let image = page.image, let closed = ImageInfoFormat.closedScaleFile(page.item.closedScaleFile, image: image) {
            InspectorNote(closed + " Close the picture and open it from its folder in the library, or use Set Scale.").accessibilityIdentifier("pad.image.scale-file")
        }
        if page.item.sidecarNeedsAccess {
            InspectorWarning("A session file with marks or a scale is beside this image, but the app may not read it. Close the image, then open it "
                + "from its folder in the library.")
        }
        if case .refused(let reason) = page.measurements.sidecar { InspectorWarning("The session file beside this image was not used. \(reason)") }
        ForEach(page.measurements.notes.map(\.sentence), id: \.self) { InspectorWarning($0) }
        if losesWork {
            InspectorWarning("Marks and a scale set by hand could not be kept: they go when the image or the app closes.")
        } else if page.item.hasWork, page.measurements.isDirty {
            InspectorNote("Marks and a scale set by hand are kept in the app and come back when the image opens again.")
        }
        if page.item.fft.work != nil { InspectorNote("The work in FFT stays until the image or the app closes. It is not saved on iPad yet.") }
        if let left = page.item.keptMarksLeft { InspectorNote(left.sentence) }
        if page.item.canGoBack, !page.measurements.notes.contains(.sessionFileDiffers) {
            InspectorNote("The marks were changed. The session file beside the image still has its own.")
        }
    }
}

/// Shows the session file's marks again, once it is confirmed.
private struct PadGoBackButton: View {
    let page: PadImagePage
    @State private var isAsking = false

    var body: some View {
        Button("Go Back to Session File…") { isAsking = true }
            .accessibilityIdentifier("pad.image.goBack")
            .confirmationDialog("Go back to the marks in the session file?", isPresented: $isAsking, titleVisibility: .visible) {
                Button("Go Back", role: .destructive) { Task { await page.goBackToSessionFile() } }
            } message: {
                Text("The marks and the scale here are replaced by those of the session file. This cannot be undone.")
            }
    }
}

/// Deletes marks kept for the file that do not fit its picture, once it is confirmed: those drawn now can then be kept.
private struct PadDeleteKeptMarksButton: View {
    let room: PadImages
    let item: OpenItem
    @State private var isAsking = false

    var body: some View {
        Button("Delete Kept Marks…") { isAsking = true }
            .accessibilityIdentifier("pad.image.deleteKeptMarks")
            .confirmationDialog("Delete the marks kept for this file earlier?", isPresented: $isAsking, titleVisibility: .visible) {
                Button("Delete", role: .destructive) { room.deleteKeptMarks(of: item) }
            } message: {
                Text("They do not fit this picture. The marks drawn on it now stay and are kept from then on. This cannot be undone.")
            }
    }
}

/// All marks of the image; a press selects one on the picture.
private struct PadMarksSection: View {
    let page: PadImagePage
    let image: CalibratedImage

    var body: some View {
        InspectorSection("Marks") {
            ForEach(Array(page.measurements.marks.enumerated()), id: \.element.id) { place, mark in
                Button { page.canvas.selection = mark.id } label: {
                    InspectorValueRow(MarkFormat.kindName(mark.kind), MarkFormat.alone(mark, x: image.x, y: image.y))
                }
                .buttonStyle(.plain)
                .fontWeight(page.measurements.selection == mark.id ? .semibold : nil)
                .accessibilityAddTraits(page.measurements.selection == mark.id ? .isSelected : [])
                .accessibilityIdentifier("pad.image.mark.\(place + 1)")
            }
            InspectorActionRow {
                Button("Delete All", role: .destructive) { page.removeAll() }
                    .accessibilityIdentifier("pad.image.deleteAll")
            }
        }
    }
}
