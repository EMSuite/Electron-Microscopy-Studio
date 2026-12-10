//
//  PadImageRoom.swift
//  Role: the iPad Image workspace, a first slice: open a picture from Files, see it, zoom and move it, measure one line, give it a pixel size (Set Scale) and undo. Built for
//        touch: every gesture (pinch, drag, double tap) has a button beside it, every control is at least 44 points, and nothing
//        depends on a pointer.
//  SPDX-License-Identifier: GPL-3.0-only
//

import SwiftUI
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
    @State private var panAtStart: CGSize?
    /// Set Scale's panel, while it is open: the known length as typed and its unit.
    @State private var settingScale = false
    @State private var lengthText = ""
    @State private var unit = "nm"
    @FocusState private var lengthHasFocus: Bool

    var body: some View {
        Group {
            if let image = model.image {
                viewer(image)
            } else {
                empty
            }
        }
        // The room's name and the file's stay on screen over any picture: the bar keeps its own background (#1323).
        .navigationTitle(model.image == nil ? "Image" : "Image · \(model.name)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    isImporting = true
                } label: {
                    Label("Open", systemImage: "folder")
                }
                .accessibilityIdentifier("pad.image.open")
            }
        }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.image]) { result in
            switch result {
            case .success(let url): model.open(url)
            case .failure(let error): model.failure = error.localizedDescription
            }
        }
    }

    private var empty: some View {
        ContentUnavailableView {
            Label("No image", systemImage: "photo")
        } description: {
            Text(model.failure ?? "Open a TIFF, PNG or JPEG from Files. Microscope formats follow.")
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
                    context.draw(Image(decorative: image, scale: 1).interpolation(.none), in: drawn.frame)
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
                .simultaneousGesture(magnify)
                .onTapGesture(count: 2) { model.fit() }
                .accessibilityLabel(model.name)
                .accessibilityValue(model.readout)
                .accessibilityIdentifier("pad.image.picture")
            }
            if settingScale { scalePanel }
            bar
        }
    }

    private func drag(_ geometry: PadImageGeometry) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in
                switch tool {
                case .move:
                    let start = panAtStart ?? model.pan
                    panAtStart = start
                    model.pan = CGSize(width: start.width + value.translation.width, height: start.height + value.translation.height)
                case .measure:
                    model.measure = PadMeasure(start: geometry.pixel(at: value.startLocation), end: geometry.pixel(at: value.location))
                }
            }
            .onEnded { _ in
                panAtStart = nil
                if tool == .measure { model.record() }
            }
    }

    private var magnify: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                let start = zoomAtStart ?? model.zoom
                zoomAtStart = start
                model.setZoom(start * value.magnification)
            }
            .onEnded { _ in zoomAtStart = nil }
    }

    /// Set Scale (#1323): the measured line spans a known length. A row above the bar, so the picture and its line stay in view;
    /// the length counts as typed, and every control is 44 points.
    private var scalePanel: some View {
        let typed = PadScale.typedLength(lengthText)
        let preview = model.measure.flatMap { line in typed.flatMap { PadScale(pixels: line.lengthInPixels, length: $0, unit: unit) } }
        return HStack(spacing: 16) {
            if let line = model.measure {
                Text("Line \(PadImageModel.number(line.lengthInPixels, digits: 1)) px =")
                    .font(.body.monospacedDigit())
                TextField("Known length", text: $lengthText)
                    .keyboardType(.decimalPad)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 140)
                    .frame(minHeight: 44)
                    .focused($lengthHasFocus)
                    .onSubmit { applyScale() }
                    .accessibilityIdentifier("pad.image.scale.length")
                Picker("Unit", selection: $unit) {
                    ForEach(PadScale.units, id: \.self) { Text($0).tag($0) }
                }
                .pickerStyle(.segmented)
                .controlSize(.large)
                .frame(maxWidth: 240)
                .frame(minHeight: 44)
                .accessibilityIdentifier("pad.image.scale.unit")
                Text(preview.map(\.pixelSizeWords) ?? "Type the length the line spans")
                    .font(.body.monospacedDigit())
                    .foregroundStyle(preview == nil ? .secondary : .primary)
            } else {
                Text("Choose Measure and drag a line over a known length, such as the scale bar in the picture.")
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            Button("Cancel") { settingScale = false }
                .frame(minWidth: 44, minHeight: 44)
                .accessibilityIdentifier("pad.image.scale.cancel")
            Button("Apply") { applyScale() }
                .buttonStyle(.borderedProminent)
                .frame(minWidth: 44, minHeight: 44)
                .disabled(preview == nil)
                .accessibilityIdentifier("pad.image.scale.apply")
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private func applyScale() {
        guard let length = PadScale.typedLength(lengthText), model.setScale(length: length, unit: unit) else { return }
        settingScale = false
        lengthHasFocus = false
    }

    private func beginSettingScale() {
        lengthText = ""
        if let scale = model.scale { unit = scale.unit }
        if model.measure == nil { tool = .measure }
        settingScale = true
    }

    /// The bar under the picture: the tool, what is read (the length, and always the picture's size, calibration and zoom), the
    /// calibration's actions, Undo, and a button for each gesture.
    private var bar: some View {
        HStack(spacing: 16) {
            Picker("Tool", selection: $tool) {
                ForEach(Tool.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .controlSize(.large)
            .frame(maxWidth: 260)
            .frame(minHeight: 44)
            .accessibilityIdentifier("pad.image.tool")

            Spacer(minLength: 12)
            VStack(spacing: 2) {
                if model.measure != nil {
                    Text(model.lengthWords)
                        .font(.body.monospacedDigit().weight(.semibold))
                        .accessibilityIdentifier("pad.image.length")
                }
                Text(model.pictureWords)
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("pad.image.readout")
            }
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .layoutPriority(1)
            Spacer(minLength: 12)

            // One choice is a button; the menu comes with the second (a scale set by hand can be taken back).
            if model.scale == nil {
                Button { beginSettingScale() } label: {
                    Label("Set Scale…", systemImage: "ruler")
                        .frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityIdentifier("pad.image.calibration")
            } else {
                Menu {
                    Button("Set Scale…", systemImage: "ruler") { beginSettingScale() }
                    Button("Use the File's Calibration", systemImage: "arrow.uturn.backward.circle") { model.useFileCalibration() }
                } label: {
                    Label("Calibration", systemImage: "ruler")
                        .frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityIdentifier("pad.image.calibration")
            }
            if model.measure != nil {
                Button("Clear") { model.clearMeasure() }
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityIdentifier("pad.image.clear")
            }
            barButton("Undo", systemImage: "arrow.uturn.backward") { model.undo() }
                .disabled(!model.canUndo)
                .accessibilityIdentifier("pad.image.undo")
            barButton("Redo", systemImage: "arrow.uturn.forward") { model.redo() }
                .disabled(!model.canRedo)
                .accessibilityIdentifier("pad.image.redo")
            barButton("Zoom Out", systemImage: "minus.magnifyingglass") { model.setZoom(model.zoom / 1.5) }
            Text(model.zoomWords)
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(minWidth: 44)
                .accessibilityIdentifier("pad.image.zoom")
            barButton("Fit", systemImage: "arrow.up.left.and.arrow.down.right") { model.fit() }
            barButton("Zoom In", systemImage: "plus.magnifyingglass") { model.setZoom(model.zoom * 1.5) }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .background(.bar)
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
