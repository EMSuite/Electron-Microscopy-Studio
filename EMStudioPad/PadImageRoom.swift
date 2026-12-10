//
//  PadImageRoom.swift
//  Role: the iPad Image workspace, a first slice: open a picture from Files, see it, zoom and move it, measure one line. Built for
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

    var body: some View {
        Group {
            if let image = model.image {
                viewer(image)
            } else {
                empty
            }
        }
        .navigationTitle(model.image == nil ? "Image" : model.name)
        .navigationBarTitleDisplayMode(.inline)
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
                let frame = geometry.frame
                let line = model.measure.map { (geometry.point(ofPixel: $0.start), geometry.point(ofPixel: $0.end)) }
                Canvas { context, _ in
                    context.draw(Image(decorative: image, scale: 1).interpolation(.none), in: frame)
                    if let line {
                        var path = Path()
                        path.move(to: line.0)
                        path.addLine(to: line.1)
                        context.stroke(path, with: .color(.black.opacity(0.6)), style: StrokeStyle(lineWidth: 6, lineCap: .round))
                        context.stroke(path, with: .color(.yellow), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    }
                }
                .background(Color.black)
                .contentShape(Rectangle())
                .gesture(drag(geometry))
                .simultaneousGesture(magnify)
                .onTapGesture(count: 2) { model.fit() }
                .accessibilityLabel(model.name)
                .accessibilityValue(model.readout)
                .accessibilityIdentifier("pad.image.picture")
            }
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
            .onEnded { _ in panAtStart = nil }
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

    /// The bar under the picture: the tool, what is read, and a button for each gesture.
    private var bar: some View {
        HStack(spacing: 20) {
            Picker("Tool", selection: $tool) {
                ForEach(Tool.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 260)
            .accessibilityIdentifier("pad.image.tool")

            Spacer(minLength: 12)
            Text(model.readout)
                .font(.body.monospacedDigit())
                .accessibilityIdentifier("pad.image.readout")
            Spacer(minLength: 12)

            if model.measure != nil {
                Button("Clear") { model.measure = nil }
                    .frame(minWidth: 44, minHeight: 44)
            }
            barButton("Zoom Out", systemImage: "minus.magnifyingglass") { model.setZoom(model.zoom / 1.5) }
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
