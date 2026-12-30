//
//  ImageRoomInspector.swift
//  Role: the Image room's inspector content. Settings, the sections of the step in front (`ImagingStep`, #1345) of `ImageSections.order`: the calibration a distance in this room is
//        measured in (readiness, the first section), Display (ImageRoomDisplay.swift), a simulated image's job (Microscope, HRTEM,
//        Thermal Vibrations, Beside Measured; or STEM), then Particles (ImageRoomParticles.swift), Measure (ImageRoomMeasure.swift), the marks' record and Export
//        (ImageRoomTables.swift).
//        Info: what the open image is, as the file states it, then what it records about the acquisition
//        (ImageRoomAcquisition.swift; an SEM TIFF's vendor rows and databar control: ImageRoomSEM.swift).
//
//  Every number shown is the file's own (`CalibratedImage`), in the reader's locale at up to 6 significant
//  digits (DM stores calibrations as float32, about 7); the value range uses 9, so an integer image's
//  extremes are exact. A unit is shown with `UnitDisplay.label` (nm, nm⁻¹, Å; anything
//  unrecognised as written), a metre axis in nm, µm or mm (`DisplaySampling`).
//

import ShellInspector
import ImagoCore
import SwiftUI
import TEMCore
import TEMSession

/// The room's Settings: the sections of the step the sidebar shows (`ImagingStep.mainSections`, #1345), what it needs rarely behind More
/// Settings.
struct ImageRoomSettings: View {
    let session: ImageSession
    private var image: CalibratedImage { session.imageOrBlank }
    @Environment(AppState.self) private var appState
    /// Whether the sections behind More Settings are listed, for the window's Image room.
    @SceneStorage("image.moreSettings") private var showsMore = false

    var body: some View {
        let item = appState.openItems.selected
        let kind = ImageSections.kind(of: item?.url)
        let step = appState.imageRoomStep
        let more = step.moreSections(kind)
        ForEach(step.mainSections(kind), id: \.self) { section in
            self.section(section, item: item)
        }
        if !more.isEmpty {
            InspectorActionRow {
                Button(showsMore ? "Fewer Settings" : "More Settings") { showsMore.toggle() }
                    .accessibilityIdentifier("image.moreSettings")
            }
            if showsMore {
                ForEach(more, id: \.self) { section in
                    self.section(section, item: item)
                }
            }
        }
    }

    /// One section of `ImageSections.order`.
    @ViewBuilder
    private func section(_ section: ImageSections.Section, item: OpenItem?) -> some View {
        switch section {
        case .calibration:
            ImageRoomCalibrationSection(session: session)
        case .images:
            // A Velox file's detectors (#1202): which one is shown, and the images of the file that did not open.
            if let item, item.part != nil || item.notRead != nil { ImageRoomImagesSection(item: item, items: appState.openItems) }
        case .stack:
            // An image stack read on demand (a multi-page TIFF, a Velox frame series): the frame shown and the slider that moves it.
            if let item, item.stack != nil { ImageRoomStackSection(item: item, items: appState.openItems) }
        case .series:
            // An image series: how its frames are aligned and added; Align and Sum is the toolbar's (#1382).
            if let item, item.series != nil { ImageRoomSeriesSection(item: item) }
        case .seriesDetails:
            if let item, item.series != nil { ImageRoomSeriesDetailsSection(item: item) }
        case .edit:
            // Crop, turn, flip, bin and smooth a single image: a file's on a copy of it (#1382).
            if let item, item.stack == nil { ImageRoomEditSection(item: item, crop: appState.imageRoomTools.crop) }
        case .editDetails:
            if let item, item.stack == nil { ImageRoomEditDetailsSection(item: item) }
        case .display:
            // A render's bar starts hidden (`ImagePresentation.startsWithScaleBar`), and its Display section says why.
            ImageRoomDisplaySection(presentation: appState.presentation, databarRows: item?.databarRowsLeftOut ?? 0,
                                    databarEdge: item?.databarCut?.edge ?? .bottom,
                                    isRender: !ImagePresentation.startsWithScaleBar(notes: image.notes))
        case .microscope:
            // A Simulation document's HRTEM image (#894): the voltage and the optics its Defocus and Thickness image through.
            if let item, let simulation = appState.simulationDocument(ofHRTEM: item) {
                SimulationMicroscopeSection(simulation: simulation) {
                    appState.refreshHRTEMImage(of: simulation)
                }
            }
        case .hrtem:
            if let item { SimulationHRTEMSection(item: item) }
        case .thermalVibrations:
            if let item, let simulation = appState.simulationDocument(ofHRTEM: item) { SimulationThermalSection(simulation: simulation) }
        case .besideMeasured:
            if let item, let simulation = appState.simulationDocument(ofHRTEM: item) { SimulationBesideSection(simulation: simulation) }
        case .stem:
            if let item { SimulationSTEMSection(item: item) }
        case .particles:
            // The Particles view: objects found on the image, outlined over it.
            if let item { ImageRoomParticlesSection(item: item, rawRange: appState.presentation.canvas?.rawRange) }
        case .particleDetails:
            if let item { ImageRoomParticleDetailsSection(analysis: item.particles) }
        case .columns:
            // The Atom Columns view: fitted columns, their distances and strain, over the image.
            if let item, let shown = ColumnImage(item) { ImageRoomColumnsSection(analysis: item.columns, image: shown) }
        case .columnDetails:
            if let item { ImageRoomColumnDetailsSection(analysis: item.columns) }
        case .measure:
            ImageRoomMeasureSection(session: session, measurements: appState.measurements, item: item)
        case .lineage:
            // The record of those marks: collapsed, drawn only when there is something to show.
            if let item { ImageRoomLineageSection(item: item) }
        }
    }
}

/// The calibration this room's distances use: the x axis for horizontal lengths (the scale bar), each axis
/// for its own direction.
struct ImageRoomCalibrationSection: View {
    let session: ImageSession
    private var image: CalibratedImage { session.imageOrBlank }
    @Environment(AppState.self) private var appState

    var body: some View {
        let sem = appState.imageSession.sem
        InspectorSection("Calibration") {
            InspectorValueRow("Horizontal (x)", ImageInfoFormat.sampling(image.x))
            InspectorValueRow("Vertical (y)", ImageInfoFormat.sampling(image.y))
            // An SEM file names the vendor field the pixel size came from (design §4: "The file (Thermo PixelWidth)").
            InspectorValueRow("Source", ImageInfoFormat.calibrationSource(image, hand: session.handScale, semSource: sem?.pixelSizeSource,
                                                                                 made: appState.openItems.selected?.made))
            if image.x?.isCalibrated != true {
                // While Set Scale is open its own sentence says what to do next; two would be one too many (#1322).
                if appState.imageRoomTools.scaleEntry == nil { InspectorWarning("Not calibrated: the scale bar counts pixels.") }
            } else if image.hasSquarePixels == false {
                InspectorWarning("Pixels are not square: the scale bar uses x, and the image is drawn one pixel per pixel.")
            }
            if let item = appState.openItems.selected, item.session === session {
                ImageRoomDatabarRow(item: item)
                ImageRoomSetScale(item: item, tools: appState.imageRoomTools)
            }
        }
    }
}

/// The Databar switch (#1315), for an image with a databar, named by its file or found from its pixels: on leaves the strip out of the
/// picture and so out of every number of the room; off measures the image with it. Whether the strip that is left out is drawn under
/// the picture is Settings > Images' choice.
struct ImageRoomDatabarRow: View {
    let item: OpenItem
    @Environment(AppState.self) private var appState

    var body: some View {
        if let databar = item.databarCut {
            InspectorRow("Databar") {
                Toggle("Databar", isOn: Binding(get: { !item.keepsDatabar }, set: { leaveOut($0) }))
                    .labelsHidden().toggleStyle(.switch)
                    .accessibilityIdentifier("image.databar")
            }
            InspectorNote(databar.note(leftOut: !item.keepsDatabar))
                .accessibilityIdentifier("image.databar.note")
        }
    }

    private func leaveOut(_ on: Bool) {
        if on, let refusal = item.databarRefusal {
            appState.report(event: refusal, in: nil)
        } else {
            item.setKeepsDatabar(!on)
        }
    }
}

/// Set Scale… (#1317): a line over a known length gives the image its pixel size, as ImageJ's Set Scale. The line is the Distance
/// tool's own: the selected distance mark, else the last one drawn. The panel is in the Calibration section, under the rows it
/// changes; Use the File's Calibration takes the scale back.
struct ImageRoomSetScale: View {
    let item: OpenItem
    @Bindable var tools: ImageRoomTools
    @Environment(AppState.self) private var appState
    /// The window's, for Edit > Undo of Apply and of Use the File's Calibration (#1322).
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        if let entry = tools.scaleEntry {
            let pixels = SetScaleFormat.linePixels(item.measurements)
            let scale = SetScaleFormat.scale(pixels: pixels, entry: entry)
            if let pixels {
                InspectorValueRow("Line", "\(UnitDisplay.number(pixels, digits: 5)) px")
            }
            InspectorRow("Known length") {
                TextField("Known length", text: Binding(get: { entry.text }, set: { tools.scaleEntry?.text = $0 }), prompt: Text("Length"))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .onSubmit { apply(scale) }
                    .accessibilityIdentifier("image.scale.length")
            }
            InspectorRow("Unit") {
                Picker("Unit", selection: Binding(get: { entry.unit }, set: { tools.scaleEntry?.unit = $0 })) {
                    ForEach(HandScale.units, id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden()
                .accessibilityIdentifier("image.scale.unit")
            }
            if let scale {
                InspectorValueRow("Pixel size", SetScaleFormat.preview(scale))
            }
            // One sentence: what to do next, or which line counts.
            InspectorNote(SetScaleFormat.hint(hasLine: pixels != nil, hasLength: entry.length() != nil, usesSelection: SetScaleFormat.usesSelection(item.measurements),
                                              hidesDatabar: item.databarCut != nil && !item.keepsDatabar))
            InspectorActionRow {
                Button("Cancel") { tools.scaleEntry = nil }
                    .accessibilityIdentifier("image.scale.cancel")
                Button("Apply") { apply(scale) }
                    .disabled(scale == nil)
                    .accessibilityIdentifier("image.scale.apply")
            }
        } else {
            InspectorActionRow {
                Button("Set Scale…") { tools.beginSettingScale(imageUnit: item.session.image?.x?.unit, measurements: item.measurements) }
                    .accessibilityIdentifier("image.scale.set")
                if item.measurements.handScale != nil {
                    Button("Use the File's Calibration") { _ = ScaleUndo.set(nil, on: item, appState: appState, undoManager: undoManager) }
                        .accessibilityIdentifier("image.scale.useFile")
                }
            }
        }
    }

    private func apply(_ scale: HandScale?) {
        guard let scale else { return }
        if let refusal = ScaleUndo.set(scale, on: item, appState: appState, undoManager: undoManager) {
            appState.report(event: "The scale was not set: \(refusal.reason).", in: nil)
        } else {
            UserDefaults.standard.set(scale.unit, forKey: ImageRoomTools.scaleUnitKey)
            tools.scaleEntry = nil
        }
    }
}

/// The file, the object it came from, its size, voltage and both axes as stored (a metre axis in nm, µm or mm),
/// and the value range the display spans.
struct ImageInfoSection: View {
    let session: ImageSession
    private var image: CalibratedImage { session.imageOrBlank }
    let presentation: ImagePresentation
    private var canvas: CanvasPixels? { presentation.canvas }
    @Environment(AppState.self) private var appState

    var body: some View {
        imageSection
        // A Simulation document's HRTEM or STEM image: its method line and Copy Methods Paragraph, a record not a setting (#1043).
        if let item = appState.openItems.selected { SimulationRecordSection(item: item) }
        // What the file records about the acquisition (ImageRoomAcquisition.swift), then what an SEM file records beyond it (ImageRoomSEM.swift).
        AcquisitionSection(metadata: appState.imageSession.metadata,
                           formatExtension: (image.fileName as NSString).pathExtension, sem: appState.imageSession.sem)
    }

    private var imageSection: some View {
        InspectorSection("Image") {
            InspectorValueRow("File", image.fileName)
            InspectorValueRow("Object", image.source)
            InspectorValueRow("Size", "\(image.width) × \(image.height) px")
            if let voltage = image.voltage {
                InspectorValueRow("Voltage", "\(UnitDisplay.number(voltage / 1000)) kV")
            }
            // What the file states, whatever scale was set by hand since (#1317); that scale's sentence is among the notes below.
            InspectorValueRow("x axis", ImageInfoFormat.axis(session.handScale == nil ? image.x : session.fileX))
            InspectorValueRow("y axis", ImageInfoFormat.axis(session.handScale == nil ? image.y : session.fileY))
            if let canvas {
                InspectorValueRow("Values", canvas.rawRange.map { ImageInfoFormat.range($0.lowerBound, $0.upperBound) }
                                  ?? "No finite values")
            }
            // What the reader must say beyond the numbers ("frame 1 of 212", "8-bit render, not counts"): the
            // pane's header carries them too, so they are never off screen.
            ForEach(image.notes, id: \.self) { InspectorNote($0) }
            if let closed = ImageInfoFormat.closedScaleFile(appState.openItems.selected?.closedScaleFile, image: image) {
                InspectorNote(closed + " Set Scale measures the picture without it.")
            }
        }
    }
}

/// The images of a file that holds several (a Velox file's detectors, #1202): a pop-up picks the one shown, each an open item with its
/// own marks, display and zoom. A pop-up for any count, not segments up to five: a detector's name does not always fit one. The note
/// names the images of the file that did not open, and why.
struct ImageRoomImagesSection: View {
    let item: OpenItem
    let items: OpenItems

    var body: some View {
        let images = items.images(ofFileOf: item)
        InspectorSection("Images") {
            if images.count > 1 {
                InspectorRow("Detector") {
                    Picker("Detector", selection: Binding(get: { item.id }, set: { items.select($0) })) {
                        ForEach(images) { image in Text(image.part?.name ?? "").tag(image.id) }
                    }
                    .labelsHidden().fixedSize()
                    .help("The image of this file to show: one a detector, each with its own marks and session file")
                    .accessibilityIdentifier("image.images.detector")
                }
            }
            if let notRead = item.notRead { InspectorNote(notRead) }
        }
    }
}

/// The frame of an image stack: "Frame 12 of 100", a slider and the two steps. One frame is read at a time, off the main actor
/// (`OpenItems.showFrame`); the slider moves at once and the image follows when the frame has been read. The sandbox scope of the
/// file is held while the item is open. Previous and Next are the arrow keys' step (`OpenItems.stepFrame`), so after a frame that
/// could not be read they go on from that frame, as the keys do. The slider stays on the frame shown, and its own one-frame move
/// onto the frame that failed (VoiceOver's increment, its arrow keys, a one-tick drag: the setter cannot tell them apart) is that
/// step too (`OpenItems.slideFrame`); a longer move asks for the frame it names.
struct ImageRoomStackSection: View {
    let item: OpenItem
    let items: OpenItems

    /// What the section says of the contrast from frame to frame.
    static func contrastNote(_ contrast: ImagePresentation.Contrast) -> String {
        let steps = "← and → step through the frames; frames are read one at a time."
        return switch contrast {
        case .automatic: "Each frame gets a contrast window of its own, from its own values. \(steps)"
        case .fullRange: "Each frame is drawn from its own lowest to its own highest value. \(steps)"
        case .own: "The contrast window stays at the same values from frame to frame (Reset Range under the histogram releases it)."
        }
    }

    var body: some View {
        if let stack = item.stack {
            let shown = item.frame, wanted = item.requestedFrame
            // Where the next step starts: the frame that failed last, or the one asked for.
            let at = item.failedFrame ?? wanted
            InspectorSection("Stack") {
                InspectorValueRow("Frame", "\(wanted + 1) of \(stack.frameCount)")
                    .accessibilityIdentifier("image.stack.frame")
                    .accessibilityValue(String(shown + 1))
                Slider(value: Binding(get: { Double(wanted) }, set: { items.slideFrame(item, to: Int($0.rounded())) }),
                       in: 0...Double(max(stack.frameCount - 1, 1)), step: 1)
                    .accessibilityLabel("Frame")
                    .accessibilityValue(Text(verbatim: "\(wanted + 1) of \(stack.frameCount)"))
                    .accessibilityIdentifier("image.stack.slider")
                InspectorActionRow {
                    Button("Previous", systemImage: "chevron.left") { items.stepFrame(item, by: -1) }
                        .disabled(at <= 0).accessibilityIdentifier("image.stack.previous")
                    Button("Next", systemImage: "chevron.right") { items.stepFrame(item, by: 1) }
                        .disabled(at >= stack.frameCount - 1).accessibilityIdentifier("image.stack.next")
                }
                Toggle("Same contrast for every frame", isOn: Binding(
                    get: { item.presentation.contrast == .own },
                    set: { on in if on { item.presentation.holdCurrentRange() } else { item.presentation.releaseRange() } }))
                    .help("Keep the contrast window of this frame, so a change of brightness between frames shows")
                    .accessibilityIdentifier("image.stack.holdContrast")
                InspectorNote(Self.contrastNote(item.presentation.contrast))
            }
        }
    }
}
