//
//  ImageRoomParticles.swift
//  Role: the Particles view, a section of the Image room's inspector: precipitates on
//        a 2D image, found by what stands above its noise or by a threshold (bright or dark objects), with Gaussian smoothing, connected-component
//        labelling, a split of touching particles (#1315, #1375) and the objects' moments, then counted (not on the edge, not
//        below the minimum area). The image keeps its marks;
//        the objects are outlined over it (`ParticleOverlay`), the mask can be tinted while the settings are edited, and an object
//        table (the Objects tab under the image, #864)
//        selects a row to outline it heavier (⌘C copies the selected row, `ParticleTableFormat`); the counts are the tab's and the
//        CSV in the toolbar's Export; the pointer
//        readout names the object under the pointer (`ImageReadout`). Presentation only: the numbers are ImagoKit's through
//        `ParticleCompute`, held per file by `ParticleAnalysis` (TEMSession).
//

import ShellControls
import ShellInspector
import SwiftUI
import ImagoCore
import TEMCore
import TEMSession
import ShellEDXModel
import ShellSpectroscopy
import ShellUndo

struct ImageRoomParticlesSection: View {
    @Environment(AppState.self) private var appState
    @Environment(\.undoManager) private var undoManager
    let item: OpenItem
    private var image: CalibratedImage { item.session.imageOrBlank }
    let rawRange: ClosedRange<Float>?

    /// The image's generation is in the key, so the tint is made again for another frame or a recomputed image (#1203).
    private struct PreviewKey: Equatable { var settings: ParticleSettings; var on: Bool; var generation: Int }

    var body: some View {
        let analysis = item.particles
        let settings = analysis.settings
        InspectorSection("Particles") {
            // The counts and the table are the Objects tab under the image (#864); the CSV is in the toolbar's Export. Show Objects is the
            // toolbar's verb in this step (`RoomPrimaryAction`, #1345).
            if analysis.report != nil, analysis.showsObjects {
                InspectorActionRow { Button("Hide Objects") { analysis.hideObjects() } }
            }
            SegmentedPicker(label: "Objects", items: ParticleSettings.Polarity.allCases.map { ($0, .title($0.title)) },
                            selection: Binding(get: { settings.polarity }, set: { new in analysis.change(Self.stepName(new), undoManager: undoManager) { $0.polarity = new } }))
                .accessibilityIdentifier("particles.polarity")
            SegmentedPicker(label: "Threshold", items: ParticleSettings.Method.allCases.map { ($0, .title($0.title)) },
                            selection: Binding(get: { settings.method }, set: { new in analysis.change(.changeThresholdMethod, undoManager: undoManager) { $0.method = new } }))
                .accessibilityIdentifier("particles.method")
            if settings.method == .automatic {
                InspectorNote(currentReport.flatMap { ParticleFormat.chosen($0) }
                    ?? "Finds what stands out from the image's own noise. Noise alone gives about 1 object in 100 images.")
                    .accessibilityIdentifier("particles.chosen")
                InspectorRow("Uneven background") {
                    Toggle("Uneven background", isOn: Binding(get: { settings.unevenBackground },
                                                              set: { new in analysis.change(new ? .levelBackground : .keepBackground, undoManager: undoManager) { $0.unevenBackground = new } }))
                        .labelsHidden().toggleStyle(.switch)
                        .help("Level a slope or a shading that runs across the image before the objects are found")
                        .accessibilityIdentifier("particles.unevenBackground")
                }
            } else if settings.method == .otsu {
                InspectorNote(currentReport?.thresholdValue.map { "Otsu's level: \(ParticleFormat.number(Double($0)))" }
                    ?? "Otsu's level is found with the objects.")
            } else if let range = rawRange, range.upperBound > range.lowerBound {
                AdjustmentSlider("Level",
                                 value: level(in: range),
                                 in: Double(range.lowerBound)...Double(range.upperBound),
                                 format: .number.precision(.significantDigits(1...5)), unit: "intensity")
                    .accessibilityIdentifier("particles.threshold")
            } else {
                InspectorWarning("The image has no range to threshold (constant or no finite value).")
            }
            InspectorRow("Minimum area") {
                Stepper(value: Binding(get: { settings.minimumArea }, set: { new in analysis.adjust(.changeMinimumArea, undoManager: undoManager) { $0.minimumArea = new } }), in: 1...100_000) {
                    Text(verbatim: "\(settings.minimumArea) px²").monospacedDigit()
                }
                // The stepper's label is its value on screen ("12 px²"), which VoiceOver took for its name: named and valued here.
                .accessibilityLabel("Minimum area")
                .accessibilityValue(UnitDisplay.count(settings.minimumArea, "square pixel", "square pixels"))
                .accessibilityIdentifier("particles.minimumArea")
            }
            ParticleSeparationRows(analysis: analysis)
            ParticleRegionRows(analysis: analysis, imageWidth: image.width, imageHeight: image.height)
            InspectorRow("Tint mask") {
                Toggle("Tint mask", isOn: Binding(get: { analysis.previewsMask }, set: { analysis.setPreviewsMask($0) }))
                    .labelsHidden().toggleStyle(.switch)
                    .help("Tint the pixels taken for objects while you edit the settings")
            }
            if let failure = analysis.failure { InspectorWarning(failure, systemImage: "xmark.octagon.fill") }
            if analysis.report != nil {
                if !analysis.isCurrent { InspectorWarning("The settings changed since these objects were found: Show Objects again.", systemImage: "arrow.triangle.2.circlepath") }
            } else if !analysis.isComputing {
                InspectorNote(settings.method == .automatic ? "Press Show Objects in the toolbar."
                    : "Choose bright or dark objects and a threshold, then Show Objects in the toolbar.")
            }
            // While the objects found are current the line above the picture says it.
            if !appState.lineSaysParticleSizes, let note = ParticleFormat.renderNote(notes: image.notes) { InspectorNote(note).accessibilityIdentifier("particles.renderNote") }
        }
        .task(id: PreviewKey(settings: settings, on: analysis.previewsMask, generation: item.session.generation)) {
            guard analysis.previewsMask else { return }
            try? await Task.sleep(for: .milliseconds(150))
            if !Task.isCancelled { analysis.updatePreview(image: image) }
        }
    }

    /// The objects found, while they are those of the settings on screen.
    private var currentReport: ParticleReport? { item.particles.isCurrent ? item.particles.report : nil }

    private static func stepName(_ side: ParticleSettings.Polarity) -> UndoName {
        switch side {
        case .automatic: .chooseAutomaticSide
        case .bright: .chooseBrightObjects
        case .dark: .chooseDarkObjects
        }
    }

    /// The Level slider's value: the settings hold it as a fraction of the image's raw range.
    private func level(in range: ClosedRange<Float>) -> Binding<Double> {
        let analysis = item.particles, low = Double(range.lowerBound), span = Double(range.upperBound - range.lowerBound)
        return Binding(get: { low + analysis.settings.thresholdFraction * span },
                       set: { new in analysis.adjust(.changeLevel, undoManager: undoManager) { $0.thresholdFraction = (new - low) / span } })
    }
}

/// How the threshold's mask becomes objects, behind the step's More Settings (#1345): the smoothing before it, which
/// pixels touch, and with the automatic outlines whether the weaker objects count.
struct ImageRoomParticleDetailsSection: View {
    @Environment(\.undoManager) private var undoManager
    let analysis: ParticleAnalysis

    var body: some View {
        let settings = analysis.settings
        InspectorSection("Smoothing and Connectivity") {
            InspectorRow("Smoothing σ") {
                OptionalNumericField(title: "Smoothing sigma", value: settings.method == .automatic && settings.sigma == 0 ? nil : settings.sigma, format: FloatingPointFormatStyle<Double>.number.precision(.significantDigits(1...4)),
                                     unit: "px", prompt: settings.method == .automatic ? "Auto" : "0") { v in analysis.change(.changeSmoothing, undoManager: undoManager) { $0.sigma = v } }
                    .accessibilityIdentifier("particles.sigma")
            }
            SegmentedPicker(label: "Connectivity",
                            items: [(Segmentation.Connectivity.four, .title("4-connected")), (.eight, .title("8-connected"))],
                            selection: Binding(get: { settings.connectivity }, set: { new in analysis.change(.changeConnectivity, undoManager: undoManager) { $0.connectivity = new } }))
                .accessibilityIdentifier("particles.connectivity")
            if settings.method == .automatic {
                InspectorRow("Leave out weaker particles") {
                    Toggle("Leave out weaker particles", isOn: Binding(get: { settings.leavesOutWeaker },
                                                                       set: { new in analysis.change(new ? .leaveOutWeakerParticles : .keepWeakerParticles, undoManager: undoManager) { $0.leavesOutWeaker = new } }))
                        .labelsHidden().toggleStyle(.switch)
                        .help("Leave out what is less than half as high as the typical object. Switch it off where brightness follows thickness, or small particles are missing from the sizes")
                        .accessibilityIdentifier("particles.leaveOutWeaker")
                }
            }
        }
    }
}

/// What counts as one object (#1315): the split of touching particles, at their necks or by distance, and the edge particles.
private struct ParticleSeparationRows: View {
    @Environment(\.undoManager) private var undoManager
    let analysis: ParticleAnalysis

    var body: some View {
        let settings = analysis.settings
        InspectorRow("Split touching particles") {
            Toggle("Split touching particles", isOn: Binding(get: { settings.splitsTouching },
                                                             set: { new in analysis.change(new ? .splitTouchingParticles : .joinTouchingParticles, undoManager: undoManager) { $0.splitsTouching = new } }))
                .labelsHidden().toggleStyle(.switch)
                .accessibilityIdentifier("particles.split")
        }
        if settings.splitsTouching {
            SegmentedPicker(label: "Split at", items: ParticleSettings.Split.allCases.map { ($0, .title($0.title)) },
                            selection: Binding(get: { settings.split }, set: { new in analysis.change(.changeSplit, undoManager: undoManager) { $0.split = new } }))
                .accessibilityIdentifier("particles.splitAt")
        }
        if settings.splitsTouching, settings.split == .centres {
            InspectorRow("Centre distance") {
                Stepper(value: Binding(get: { settings.minimumCentreDistance }, set: { new in analysis.adjust(.changeCentreDistance, undoManager: undoManager) { $0.minimumCentreDistance = new } }),
                        in: 1...ParticleAnalysis.largestCentreDistance) {
                    Text(verbatim: "\(settings.minimumCentreDistance) px").monospacedDigit()
                }
                .accessibilityLabel("Centre distance")
                .accessibilityValue(UnitDisplay.count(settings.minimumCentreDistance, "pixel", "pixels"))
                .accessibilityIdentifier("particles.centreDistance")
            }
            InspectorNote("The smallest distance between the centres of two particles. A long particle is cut into pieces: choose Necks "
                + "to keep it whole.")
        }
        InspectorRow("Leave out edge particles") {
            Toggle("Leave out edge particles", isOn: Binding(get: { settings.leavesOutEdge },
                                                             set: { new in analysis.change(new ? .leaveOutEdgeParticles : .keepEdgeParticles, undoManager: undoManager) { $0.leavesOutEdge = new } }))
                .labelsHidden().toggleStyle(.switch)
                .accessibilityIdentifier("particles.leaveOutEdge")
        }
    }
}

// MARK: - The table

nonisolated struct ParticleRow: Identifiable, Hashable, Sendable {
    let id: Int32
    let counted: Bool
    let note: String
    let area: Double
    let length: Double
    let width: Double
    let angle: Double

    init(_ o: ParticleObject, scale: ParticleScale) {
        id = o.id; counted = o.isCounted
        note = o.touchesEdge ? "edge" : ""
        area = Double(o.moments.area) * scale.perPixel * scale.perPixel
        length = o.moments.lengthPx * scale.perPixel
        width = o.moments.widthPx * scale.perPixel
        angle = o.moments.orientationDegrees
    }

    /// A row from its values as shown (lengths already in the scale's unit): what a test of the table's words builds without a report.
    init(id: Int32, counted: Bool, note: String, area: Double, length: Double, width: Double, angle: Double) {
        self.id = id
        self.counted = counted
        self.note = note
        self.area = area
        self.length = length
        self.width = width
        self.angle = angle
    }
}

/// The summary and the object table under the image: the Objects tab of the bottom area (`ImageTablePane`, #864), their one place (#1348).
struct ParticleTableSheet: View {
    let analysis: ParticleAnalysis
    let report: ParticleReport
    let scale: ParticleScale
    @State private var countedOnly = false
    @State private var sortOrder = [KeyPathComparator(\ParticleRow.id)]
    @State private var rowsMemo = ParticleRowsMemo()

    var body: some View {
        // Made once per objects, filter and order, not again on every selection (#623): the body reads the selection.
        let rows = rowsMemo.rows(report.objects, scale: scale, countedOnly: countedOnly, sortOrder: sortOrder)
        // Read here, so Edit > Copy is offered and dimmed as the selection comes and goes.
        let selected = analysis.selectedLabel
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                ImageObjectsSummary(report: report, scale: scale)
                Spacer()
                Toggle("Counted only", isOn: $countedOnly)
            }
            Table(rows, selection: Binding(get: { analysis.selectedLabel }, set: { analysis.selectedLabel = $0 }), sortOrder: $sortOrder) {
                TableColumn("#", value: \.id) { Text(verbatim: "\($0.id)").monospacedDigit() }.width(40)
                TableColumn("Length (\(scale.unit))", value: \.length) { Text(ParticleFormat.number($0.length)).monospacedDigit() }
                TableColumn("Width (\(scale.unit))", value: \.width) { Text(ParticleFormat.number($0.width)).monospacedDigit() }
                TableColumn("Angle (°)", value: \.angle) { Text(ParticleTableFormat.angle($0)).monospacedDigit() }
                TableColumn("Area (\(scale.unit)²)", value: \.area) { Text(ParticleFormat.number($0.area)).monospacedDigit() }
                TableColumn("Note") { Text(ParticleTableFormat.note($0)).foregroundStyle($0.counted ? Color.primary : Color.secondary) }
            }
            // ⌘C and Edit > Copy: the selected object's row under the column titles, tab-separated; dimmed with no row selected.
            .onCopyCommand(perform: rows.contains(where: { $0.id == selected }) ? { copied(rows, selected: selected) } : nil)
            .accessibilityIdentifier("particles.tableView")
        }
    }

    /// What ⌘C hands the system: the selected row as the table shows it (`ParticleTableFormat.copyText`), nothing when none is.
    private func copied(_ rows: [ParticleRow], selected: Int32?) -> [NSItemProvider] {
        let picked = rows.filter { $0.id == selected }
        guard !picked.isEmpty else { return [] }
        return [NSItemProvider(object: ParticleTableFormat.copyText(picked, unit: scale.unit) as NSString)]
    }
}

// MARK: - The overlay

/// The tinted mask and the objects' ellipses over the image, mapped through the pane's own transform (`MarkGeometry`), so they keep
/// their stroke at any zoom. The ellipse of an object is its centroid, its major and minor axis lengths and its orientation (ImagoKit's
/// moments): counted objects solid, edge and small ones dashed and a dim white, the selected one heavier and yellow, each over the dark edge
/// of every mark on a picture. An outline of settings that have changed since is faint.
struct ParticleOverlay: View {
    let analysis: ParticleAnalysis
    let geometry: MarkGeometry
    @State private var tint: CGImage?
    @State private var pathsMemo = ParticleEllipseMemo()

    var body: some View {
        let report = analysis.showsObjects ? analysis.report : nil
        let preview = analysis.previewsMask ? analysis.maskPreview : nil
        let current = analysis.isCurrent
        let selected = analysis.selectedLabel
        // The ellipses are built once per objects and selection in image coordinates and placed per frame by one affine map (#623).
        let paths = report.map { pathsMemo.paths($0.objects, selected: selected) }
        let toPane = geometry.imageToPane
        Canvas { ctx, _ in
            if let tint, preview != nil {
                let a = geometry.panePoint(of: ImagePoint(x: -0.5, y: -0.5))
                let b = geometry.panePoint(of: ImagePoint(x: Double(geometry.imageWidth) - 0.5, y: Double(geometry.imageHeight) - 0.5))
                ctx.draw(Image(decorative: tint, scale: 1).interpolation(.none), in: CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y))
            }
            guard let paths else { return }
            ctx.opacity = current ? 1 : 0.4
            ctx.strokeOnPicture(paths.other.applying(toPane), with: .white.opacity(0.7), width: 1.25, dash: [3, 3])
            ctx.strokeOnPicture(paths.counted.applying(toPane), with: MarkInk.spot.color, width: 1.25)
            ctx.strokeOnPicture(paths.selected.applying(toPane), with: MarkInk.measure.color, width: PictureLook.selectedMarkWidth)
        }
        .allowsHitTesting(false)
        .task(id: preview?.version) {
            guard let preview else { tint = nil; return }
            let w = preview.width, h = preview.height, mask = preview.mask
            let made: CGImage? = await offMainActor {
                var rgba = [UInt8](repeating: 0, count: w * h * 4)
                for (i, on) in mask.enumerated() where on { rgba[4 * i] = 255; rgba[4 * i + 1] = 60; rgba[4 * i + 2] = 60; rgba[4 * i + 3] = 110 }
                guard let provider = CGDataProvider(data: Data(rgba) as CFData),
                      let sRGB = CGColorSpace(name: CGColorSpace.sRGB) else { return nil as CGImage? }
                return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: sRGB,
                               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider, decode: nil,
                               shouldInterpolate: false, intent: .defaultIntent)
            }
            // A newer preview cancelled this tint while it ran: it lands nothing over the newer one.
            guard !Task.isCancelled else { return }
            tint = made
        }
    }

    /// Adds the ellipse of `m` to `p` as its own closed subpath in image coordinates (pixel centres at whole numbers): 64 points round
    /// the centroid, the long axis turned from +x toward +y. `MarkGeometry.imageToPane` places it on the pane.
    static func addEllipse(_ o: ParticleObject, to p: inout Path) {
        let m = o.moments
        let a = m.axisMajorLength / 2, b = m.axisMinorLength / 2
        let t = m.orientationDegrees * .pi / 180
        for k in 0...64 {
            let s = Double(k) / 64 * 2 * .pi
            let u = a * cos(s), v = b * sin(s)
            let pt = CGPoint(x: o.centroidCol + u * cos(t) - v * sin(t), y: o.centroidRow + u * sin(t) + v * cos(t))
            if k == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        p.closeSubpath()
    }
}

// MARK: - The region to analyse (#110)

/// The section's Region rows: where the region is ("Whole image" without one), Draw Region (the next drag on the image draws it, as
/// ImageJ's rectangle selection) and Whole Image (clears it). The drag itself is `ParticleRegionOverlay`'s.
struct ParticleRegionRows: View {
    @Environment(\.undoManager) private var undoManager
    let analysis: ParticleAnalysis
    /// The image's size only, never the image: a view holds no file's pixels (PixelOwnershipTests).
    let imageWidth: Int
    let imageHeight: Int

    var body: some View {
        let region = ParticleRegion.clamped(analysis.settings.region, width: imageWidth, height: imageHeight)
        let drawing = analysis.isDrawingRegion
        InspectorRow("Region") {
            Text(ParticleRegion.text(region)).monospacedDigit()
                .accessibilityIdentifier("particles.region")
        }
        InspectorActionRow {
            Button(drawing ? "Cancel Drawing" : "Draw Region") { analysis.setDrawingRegion(!drawing) }
                .help("Drag a rectangle on the image: only its pixels are analysed, and an object cut by its border is an edge object")
                .accessibilityIdentifier("particles.drawRegion")
            Button("Whole Image") { analysis.useWholeImage(undoManager: undoManager) }
                .disabled(region == nil)
                .help(region == nil ? "the whole image is analysed" : "Analyse the whole image again")
                .accessibilityIdentifier("particles.wholeImage")
        }
        if drawing { InspectorNote("Drag a rectangle on the image.") }
    }
}

/// The region to analyse over the image: a dashed outline on the pixel edges, and while Draw Region is on, the drag that draws it (the
/// pane's pan and zoom get every press otherwise). The region is the owner's setting; this view maps and writes.
struct ParticleRegionOverlay: View {
    let analysis: ParticleAnalysis
    /// Whether the step shown is the region's: in another one the drag is that step's tool's.
    let takesDrag: Bool
    let geometry: MarkGeometry
    @Environment(\.undoManager) private var undoManager
    /// True while the finger is down, also for a drag the system cancels, which never ends.
    @GestureState private var isDragging = false

    var body: some View {
        let region = ParticleRegion.clamped(analysis.settings.region, width: geometry.imageWidth, height: geometry.imageHeight)
        let drawing = takesDrag && analysis.isDrawingRegion
        ZStack {
            Canvas { context, _ in
                guard let region else { return }
                context.strokeOnPicture(Path(Self.rect(of: region, in: geometry)), with: MarkInk.region.color, width: 2, dash: [6, 4])
            }
            .allowsHitTesting(false)
            if drawing {
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(regionDrag)
                    .pointerStyle(.rectSelection)
            }
        }
        .endsUndoDrag(of: analysis.steps, whenNoLonger: isDragging)
        .id(ObjectIdentifier(analysis))   // another file selected in mid-drag: this one goes, and ends the drag it began
        .accessibilityHidden(true)   // the section's Region row says where it is, and its buttons draw and clear it
    }

    private var regionDrag: some Gesture {
        DragGesture(minimumDistance: 2)
            .updating($isDragging) { _, flag, _ in flag = true }
            .onChanged { draw($0) }
            .onEnded { value in
                draw(value)
                analysis.setDrawingRegion(false)
            }
    }

    private func draw(_ value: DragGesture.Value) {
        // Off in mid-drag, by an agent's call or another step: the samples still coming draw nothing.
        guard analysis.isDrawingRegion,
              let crop = ParticleRegion.drawn(from: geometry.imagePoint(atPanePoint: value.startLocation),
                                              to: geometry.imagePoint(atPanePoint: value.location),
                                              width: geometry.imageWidth, height: geometry.imageHeight),
              crop != analysis.settings.region else { return }
        analysis.dragRegion(to: crop, undoManager: undoManager)
    }

    /// The region's outline in pane points: the edges of its pixels.
    static func rect(of region: PixelCrop, in geometry: MarkGeometry) -> CGRect {
        let a = geometry.panePoint(of: ImagePoint(x: Double(region.col) - 0.5, y: Double(region.row) - 0.5))
        let b = geometry.panePoint(of: ImagePoint(x: Double(region.col + region.width) - 0.5, y: Double(region.row + region.height) - 0.5))
        return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
    }
}

/// The overlay's ellipses in image coordinates, one path per stroke style, made again only when the objects or the selection change
/// (#623), not per pan or zoom frame. Held in `@State`; not observed.
final class ParticleEllipseMemo {
    struct Paths {
        var counted = Path(), other = Path(), selected = Path()
    }
    private var objects: [ParticleObject]?
    private var selected: Int32?
    private var made = Paths()
    /// How many times the paths were built: a test pins that panning builds none.
    private(set) var builds = 0

    func paths(_ objects: [ParticleObject], selected: Int32?) -> Paths {
        if objects == self.objects, selected == self.selected { return made }
        var paths = Paths()
        for o in objects {
            if o.id == selected {
                ParticleOverlay.addEllipse(o, to: &paths.selected)
            } else if o.isCounted {
                ParticleOverlay.addEllipse(o, to: &paths.counted)
            } else {
                ParticleOverlay.addEllipse(o, to: &paths.other)
            }
        }
        self.objects = objects
        self.selected = selected
        made = paths
        builds += 1
        return paths
    }
}

/// The object table's rows, made again only when the objects, the scale, the Counted only filter or the order change (#623), not on
/// every selection. Held in `@State`; not observed.
final class ParticleRowsMemo {
    private var key: (objects: [ParticleObject], scale: ParticleScale, countedOnly: Bool, sortOrder: [KeyPathComparator<ParticleRow>])?
    private var made: [ParticleRow] = []
    /// How many times the rows were made: a test pins that a selection makes none.
    private(set) var builds = 0

    func rows(_ objects: [ParticleObject], scale: ParticleScale, countedOnly: Bool, sortOrder: [KeyPathComparator<ParticleRow>]) -> [ParticleRow] {
        if let key, key.objects == objects, key.scale == scale, key.countedOnly == countedOnly, key.sortOrder == sortOrder { return made }
        made = objects.map { ParticleRow($0, scale: scale) }.filter { !countedOnly || $0.counted }.sorted(using: sortOrder)
        key = (objects, scale, countedOnly, sortOrder)
        builds += 1
        return made
    }
}
