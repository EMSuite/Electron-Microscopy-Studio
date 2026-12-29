//
//  PadImageRoom.swift
//  Role: the iPad Image workspace: open an image from Files with the Mac's readers, set its contrast, zoom and move it, measure one line
//        in the file's calibration, give it a pixel size (Set Scale) and undo. What acts on the image as a whole is in the navigation bar;
//        the bar under it holds the tool, the reading and the zoom, in one row or, where the pane is narrow or the text large, two. Built for
//        touch: every gesture (pinch, drag, double tap) has a button beside it, every control is at least 44 points, and nothing
//        depends on a pointer.
//  SPDX-License-Identifier: GPL-3.0-only
//

import SwiftUI
import TEMBase
import TEMImages
import UniformTypeIdentifiers

struct PadImageRoom: View {
    enum Tool: String, CaseIterable, Identifiable {
        case move = "Move"
        case measure = "Measure"

        var id: String { rawValue }
    }

    @State private var model = PadImageModel()
    @State private var isImporting = false
    @State private var tool = Tool.move
    @State private var zoomAtStart: CGFloat?
    @State private var settingContrast = false
    @State private var panAtStart: CGSize?
    /// True while one finger drags; the system takes it back when the gesture ends or is cancelled.
    @GestureState private var isDragging = false
    /// The same for a pinch: the system can take the fingers away without an end (a four-finger pinch to the Home Screen).
    @GestureState private var isPinching = false
    /// A second finger made this drag a pinch: it moves and draws nothing more until both have left.
    @State private var isPinch = false
    /// The pane's width, which decides whether the bars take one row or two.
    @State private var width: CGFloat = 0
    @Environment(\.dynamicTypeSize) private var textSize
    /// Set Scale's panel, while it is open: the known length as typed and its unit.
    @State private var settingScale = false
    @State private var lengthText = ""
    @State private var unit = "nm"
    @FocusState private var lengthHasFocus: Bool

    var body: some View {
        Group {
            if let picture = model.picture {
                viewer(picture)
            } else if model.isOpening {
                ProgressView("Opening…").accessibilityIdentifier("pad.image.opening")
            } else {
                empty
            }
        }
        // Only while the length is typed: iPadOS brings the inset of a keyboard that is long gone back when the window grows again.
        .ignoresSafeArea(.keyboard, edges: lengthHasFocus ? [] : .bottom)
        // The room's name and the file's stay on screen over any picture: the bar keeps its own background (#1323).
        .navigationTitle(model.image == nil ? "Image" : "Image · \(model.name)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbar { actions }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: PadImageFiles.contentTypes) { result in
            switch result {
            case .success(let url): model.open(url)
            case .failure(let error): model.failure = error.localizedDescription
            }
        }
        // A file that does not open leaves the image on screen as it is, so the reason needs a place of its own.
        .alert("Can't open this file", isPresented: Binding { model.failure != nil && model.picture != nil } set: { if !$0 { model.failure = nil } }) {
            Button("OK") { model.failure = nil }
        } message: {
            Text(model.failure ?? "")
        }
    }

    /// What acts on the image as a whole: Undo and Redo, its contrast, its scale, and Open.
    @ToolbarContentBuilder private var actions: some ToolbarContent {
        if model.picture != nil {
            ToolbarItemGroup(placement: .primaryAction) {
                Button("Undo", systemImage: "arrow.uturn.backward") { model.undo() }
                    .disabled(!model.canUndo)
                    .keyboardShortcut("z", modifiers: .command)
                    .accessibilityIdentifier("pad.image.undo")
                Button("Redo", systemImage: "arrow.uturn.forward") { model.redo() }
                    .disabled(!model.canRedo)
                    .keyboardShortcut("z", modifiers: [.command, .shift])
                    .accessibilityIdentifier("pad.image.redo")
            }
            ToolbarSpacer(.fixed, placement: .primaryAction)
            ToolbarItemGroup(placement: .primaryAction) {
                Button("Contrast", systemImage: "circle.lefthalf.filled") { settingContrast = true }
                    .accessibilityIdentifier("pad.image.contrast")
                    .popover(isPresented: $settingContrast) { contrast }
                // One choice is a button; the menu comes with the second (a scale set by hand can be taken back).
                if model.scale == nil, model.databar == nil {
                    Button("Set Scale…", systemImage: "ruler") { beginSettingScale() }
                        .accessibilityIdentifier("pad.image.calibration")
                } else {
                    Menu("Calibration", systemImage: "ruler") {
                        Button("Set Scale…", systemImage: "ruler") { beginSettingScale() }
                        if model.scale != nil {
                            Button("Use the File's Calibration", systemImage: "arrow.uturn.backward.circle") { model.useFileCalibration() }
                        }
                        if model.databar != nil {
                            Toggle("Show Databar", systemImage: "rectangle.bottomthird.inset.filled",
                                   isOn: Binding { model.showsDatabar } set: { model.setShowsDatabar($0) })
                        }
                    }
                    .accessibilityIdentifier("pad.image.calibration")
                }
            }
            ToolbarSpacer(.fixed, placement: .primaryAction)
        }
        ToolbarItem(placement: .primaryAction) {
            Button("Open", systemImage: "folder") { isImporting = true }
                .disabled(model.isOpening)
                .keyboardShortcut("o", modifiers: .command)
                .accessibilityIdentifier("pad.image.open")
        }
    }

    /// The contrast window: what is drawn black and what white, in the file's own values. It opens as on the Mac, on Auto, or on the full
    /// range of a picture that was exported with its contrast (`GreyPicture.openingWindow`), and changes no number.
    @ViewBuilder private var contrast: some View {
        if let range = model.range, let window = model.window, range.upperBound > range.lowerBound {
            VStack(alignment: .leading, spacing: 16) {
                contrastRow("Black", value: window.lowerBound, in: range, id: "pad.image.contrast.black") {
                    model.setWindow(GreyPicture.window(window, black: $0, in: range))
                }
                contrastRow("White", value: window.upperBound, in: range, id: "pad.image.contrast.white") {
                    model.setWindow(GreyPicture.window(window, white: $0, in: range))
                }
                HStack {
                    Button("Full Range") { model.setWindow(range) }
                        .disabled(window == range)
                        .accessibilityIdentifier("pad.image.contrast.full")
                    Spacer()
                    Button("Auto") { model.setAutoWindow() }
                        .accessibilityIdentifier("pad.image.contrast.auto")
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }
            .padding(20)
            .frame(width: 340)
        } else {
            Text("Every pixel has the same value.").padding(20)
        }
    }

    private func contrastRow(_ title: String, value: Float, in range: ClosedRange<Float>, id: String,
                             set: @escaping (Double) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent(title) { Text(UnitDisplay.number(Double(value), digits: 4)).monospacedDigit() }
            Slider(value: Binding { Double(value) } set: { set($0) }, in: Double(range.lowerBound)...Double(range.upperBound)) { Text(title) }
                .accessibilityValue(UnitDisplay.number(Double(value), digits: 4))
                .accessibilityIdentifier(id)
        }
    }

    private var empty: some View {
        ContentUnavailableView {
            Label("No image", systemImage: "photo")
        } description: {
            Text(model.failure ?? "Open a DM3, DM4, TIFF, MRC, SER, NPY, PNG, JPEG or BMP image from Files.")
        } actions: {
            Button("Open Image…") { isImporting = true }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
        }
        .accessibilityIdentifier("pad.image.empty")
    }

    private func viewer(_ image: CGImage) -> some View {
        VStack(spacing: 0) {
            GeometryReader { proxy in
                let geometry = PadImageGeometry(image: CGSize(width: image.width, height: image.height), box: proxy.size,
                                                zoom: model.zoom, pan: model.pan)
                let measure = model.measure
                let zoom = model.zoom, pan = model.pan
                Canvas { context, size in
                    // Laid out in the size the canvas draws at, so the whole picture is in view at Fit whatever sits under the pane.
                    let drawn = PadImageGeometry(image: CGSize(width: image.width, height: image.height), box: size, zoom: zoom, pan: pan)
                    let line = measure.map { (drawn.point(ofPixel: $0.start), drawn.point(ofPixel: $0.end)) }
                    // Smaller than its pixels, a picture is averaged (a lattice would beat with the screen); larger, each pixel is a square.
                    context.draw(Image(decorative: image, scale: 1).interpolation(drawn.scale < 1 ? .high : .none), in: drawn.frame)
                    if let line {
                        var path = Path()
                        path.move(to: line.0)
                        path.addLine(to: line.1)
                        context.stroke(path, with: .color(.black.opacity(0.6)), style: StrokeStyle(lineWidth: 6, lineCap: .round))
                        context.stroke(path, with: .color(.yellow), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    }
                }
                // The picture's ground stays in its pane: a background that ran into the safe areas went under the status bar and the
                // sidebar, which then showed dark grey under black words (#1323).
                .background(Color.black, ignoresSafeAreaEdges: [])
                .clipped()
                .contentShape(Rectangle())
                .gesture(drag(geometry))
                .simultaneousGesture(magnify(geometry))
                .onTapGesture(count: 2) { model.fit() }
                .accessibilityLabel(model.name)
                .accessibilityValue(model.readout)
                .accessibilityIdentifier("pad.image.picture")
                // After the picture's own words: a view with a label hides what lies inside it from VoiceOver.
                .overlay(alignment: .bottomLeading) { scaleBar(geometry) }
                .overlay { if model.isOpening { opening } }
                .onChange(of: isDragging) { if !isDragging { endDrag() } }
                .onChange(of: isPinching) { if !isPinching { endPinch() } }
            }
            if settingScale { scalePanel }
            bar
        }
    }

    /// A second file is being read: the picture on screen stays under a word that says so.
    private var opening: some View {
        ProgressView("Opening…")
            .padding(20)
            .background(.regularMaterial, in: .rect(cornerRadius: 16))
            .accessibilityIdentifier("pad.image.opening")
    }

    private func drag(_ geometry: PadImageGeometry) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .updating($isDragging) { _, dragging, _ in dragging = true }
            .onChanged { value in
                guard !isPinch else { return }
                switch tool {
                case .move:
                    let start = panAtStart ?? model.pan
                    panAtStart = start
                    model.pan = CGSize(width: start.width + value.translation.width, height: start.height + value.translation.height)
                case .measure:
                    model.measure = PadMeasure(start: geometry.pixel(at: value.startLocation), end: geometry.pixel(at: value.location))
                }
            }
    }

    private func endDrag() {
        panAtStart = nil
        if zoomAtStart == nil { isPinch = false }
        if tool == .measure { model.record() }
    }

    /// A pinch opens around the fingers: what lies between them stays there.
    private func magnify(_ geometry: PadImageGeometry) -> some Gesture {
        MagnifyGesture()
            .updating($isPinching) { _, isPinching, _ in isPinching = true }
            .onChanged { value in
                if zoomAtStart == nil {
                    isPinch = true
                    model.dropUnfinished()
                }
                let start = zoomAtStart ?? model.zoom
                zoomAtStart = start
                let pan = geometry.pan(keeping: value.startLocation, atZoom: min(max(start * value.magnification, 1), 64))
                model.setZoom(start * value.magnification)
                if model.zoom > 1 { model.pan = pan }
            }
    }

    private func endPinch() {
        zoomAtStart = nil
        if !isDragging { isPinch = false }
    }

    @ViewBuilder private func scaleBar(_ geometry: PadImageGeometry) -> some View {
        if let bar = model.scaleBar(pointsPerPixel: geometry.scale) {
            VStack(spacing: 4) {
                Text(bar.words).font(.callout.weight(.semibold).monospacedDigit())
                Rectangle().frame(width: bar.points, height: 4)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(.black.opacity(0.55), in: .rect(cornerRadius: 8))
            .padding(16)
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Scale bar")
            .accessibilityValue(bar.words)
            .accessibilityIdentifier("pad.image.scaleBar")
        }
    }

    /// One row, or two where the pane is narrow or the text large. The layout changes and the controls stay the same ones, so a text
    /// field keeps its focus when the iPad turns.
    private func rows(above least: CGFloat) -> AnyLayout {
        width >= least && !textSize.isAccessibilitySize ? AnyLayout(HStackLayout(spacing: 16)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
    }

    /// Set Scale (#1323): the measured line spans a known length. A row above the bar, so the picture and its line stay in view;
    /// the length counts as typed, and every control is 44 points.
    private var scalePanel: some View {
        let typed = PadScale.typedLength(lengthText)
        let preview = model.measure.flatMap { line in typed.flatMap { PadScale(pixels: line.lengthInPixels, length: $0, unit: unit) } }
        let layout = rows(above: 900)
        let known = width >= (textSize.isAccessibilitySize ? 760 : 560) ? AnyLayout(HStackLayout(spacing: 16)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
        return layout {
            known {
                if let line = model.measure {
                    Text("Line \(PadImageModel.number(line.lengthInPixels, digits: 1)) px =")
                        .font(.body.monospacedDigit())
                    TextField("Known length", text: $lengthText)
                        .keyboardType(.decimalPad)
                        .textFieldStyle(.roundedBorder)
                        .frame(minWidth: 90, maxWidth: 140, minHeight: 44)
                        .focused($lengthHasFocus)
                        .onSubmit { applyScale() }
                        .accessibilityIdentifier("pad.image.scale.length")
                    Picker("Unit", selection: $unit) {
                        ForEach(PadScale.units, id: \.self) { Text($0).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .controlSize(.large)
                    .frame(maxWidth: 240, minHeight: 44)
                    .accessibilityIdentifier("pad.image.scale.unit")
                } else {
                    Text("Choose Measure and drag a line over a known length, such as the scale bar in the picture.")
                        .foregroundStyle(.secondary)
                    // The scale bar of an SEM picture is in the databar, which is left out until it is asked for.
                    if model.databar != nil, !model.showsDatabar {
                        Button("Show Databar") { model.setShowsDatabar(true) }
                            .buttonStyle(.bordered)
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("pad.image.scale.databar")
                    }
                }
            }
            HStack(spacing: 16) {
                if model.measure != nil {
                    Text(preview.map(\.pixelSizeWords) ?? "Type the length the line spans")
                        .font(.body.monospacedDigit())
                        .foregroundStyle(preview == nil ? .secondary : .primary)
                }
                Spacer(minLength: 12)
                Button("Cancel") { closeScale() }
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityIdentifier("pad.image.scale.cancel")
                Button("Apply") { applyScale() }
                    .buttonStyle(.borderedProminent)
                    .frame(minWidth: 44, minHeight: 44)
                    .disabled(preview == nil)
                    .accessibilityIdentifier("pad.image.scale.apply")
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private func applyScale() {
        guard let length = PadScale.typedLength(lengthText), model.setScale(length: length, unit: unit) else { return }
        closeScale()
    }

    /// Lets go of the keyboard before its field goes: iPadOS otherwise keeps the keyboard's room free in the next window size.
    private func closeScale() {
        lengthHasFocus = false
        settingScale = false
    }

    private func beginSettingScale() {
        lengthText = ""
        if let scale = model.scale { unit = scale.unit }
        if model.measure == nil { tool = .measure }
        settingScale = true
    }

    /// The bar under the picture: the tool, what is read (the length, and always the picture's size and calibration), and a button for
    /// each zoom gesture. The reading goes above the controls where one row has no room for both.
    private var bar: some View {
        let layout = rows(above: 860)
        return layout {
            reading.frame(maxWidth: .infinity)
            // A small window (Split View, a window pulled narrow) has no room for the tool and the zoom side by side.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { toolControls; Spacer(minLength: 0); zoomControls }
                VStack(spacing: 8) {
                    HStack(spacing: 12) { toolControls }
                    HStack(spacing: 12) { zoomControls }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .background(.bar)
    }

    @ViewBuilder private var toolControls: some View {
        Picker("Tool", selection: $tool) {
            ForEach(Tool.allCases) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
        .controlSize(.large)
        .frame(minWidth: 180, maxWidth: 260, minHeight: 44)
        .accessibilityIdentifier("pad.image.tool")
        if model.measure != nil {
            Button("Clear") { model.clearMeasure() }
                .fixedSize()
                .frame(minWidth: 44, minHeight: 44)
                .accessibilityIdentifier("pad.image.clear")
        }
    }

    @ViewBuilder private var zoomControls: some View {
        barButton("Zoom Out", systemImage: "minus.magnifyingglass") { model.setZoom(model.zoom / 1.5) }
        Text(model.zoomWords)
            .font(.callout.monospacedDigit())
            .foregroundStyle(.secondary)
            .fixedSize()
            .frame(minWidth: 44)
            .accessibilityIdentifier("pad.image.zoom")
        barButton("Zoom In", systemImage: "plus.magnifyingglass") { model.setZoom(model.zoom * 1.5) }
        barButton("Fit", systemImage: "arrow.up.left.and.arrow.down.right") { model.fit() }
    }

    private var reading: some View {
        VStack(spacing: 2) {
            // The navigation bar has no room for its title in a narrow window.
            if width < 560 {
                Text(model.name).font(.callout).lineLimit(1).truncationMode(.middle).accessibilityIdentifier("pad.image.name")
            }
            if model.measure != nil {
                Text(model.lengthWords)
                    .font(.body.monospacedDigit().weight(.semibold))
                    .accessibilityIdentifier("pad.image.length")
            }
            Text(model.pictureWords)
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("pad.image.readout")
            if !model.notes.isEmpty {
                Text(model.notes.joined(separator: " · "))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("pad.image.notes")
            }
        }
        .multilineTextAlignment(.center)
    }

    private func barButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .labelStyle(.iconOnly)
                .font(.title3)
                .frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel(title)
    }
}
