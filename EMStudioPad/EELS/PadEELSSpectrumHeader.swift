//
//  PadEELSSpectrumHeader.swift
//  Role: the line over the EELS spectrum: the picked edges, a tap on one shows it with its windows; what the energy cursor and the tapped pixel
//        read; the zoom of the energy axis and, in the menu, the counts axis.
//

import ShellControls
import ShellEDXModel
import ShellSpectroscopy
import ShellUndo
import SpectroEELS
import SwiftUI
import TEMCore
import TEMSession

struct PadEELSSpectrumHeader: View {
    let room: PadEELS

    var body: some View {
        HStack(spacing: 4) {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    readings
                    edges
                    if room.session.pickedEdges.isEmpty, room.energyCursor == nil, room.state.probePixel == nil {
                        Text("Spectrum").font(.headline).lineLimit(1)
                    }
                }
                .padding(.leading, 12)
                .frame(minHeight: PictureControlMetrics.target)
            }
            .scrollIndicators(.hidden)
            if let plot = room.session.plot {
                button("Zoom Out", "minus.magnifyingglass") { room.zoomSpectrum(.zoomOut, in: plot) }
                button("Show Whole Spectrum", "arrow.left.and.line.vertical.and.arrow.right") { room.showWholeSpectrum() }
                button("Zoom In", "plus.magnifyingglass") { room.zoomSpectrum(.zoomIn, in: plot) }
                more(plot)
            }
        }
        .frame(minHeight: 48)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("pad.eels.spectrum.header")
    }

    @ViewBuilder private var readings: some View {
        if let plot = room.session.plot, let energy = room.energyCursor {
            chip(EELSSpectrumView.readout(at: energy, plot: plot), clear: "Clears the energy reading") { room.energyCursor = nil }
                .accessibilityIdentifier("pad.eels.reading")
        }
        if let pixel = room.state.probePixel {
            chip("Pixel \(pixel.x), \(pixel.y)", clear: "Clears the pixel") { room.state.probePixel = nil }
                .accessibilityIdentifier("pad.eels.pixel")
        }
    }

    private var edges: some View {
        let chosen = room.chosenEdge.map(EELSFitCompute.id)
        return ForEach(room.session.pickedEdges.map { (id: EELSFitCompute.id($0), edge: $0) }, id: \.id) { item in
            Button { room.look(at: item.edge) } label: {
                Text(EELSFitCompute.title(item.edge)).font(.callout.weight(.medium)).lineLimit(1)
                    .padding(.horizontal, 14).padding(.vertical, 6)
                    .background(item.id == chosen ? AnyShapeStyle(.tint.opacity(0.25)) : AnyShapeStyle(.quaternary), in: Capsule())
                    .frame(minHeight: PictureControlMetrics.target)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(item.id == chosen ? .isSelected : [])
            .accessibilityHint("Shows the edge with its windows")
            .accessibilityIdentifier("pad.eels.edge.\(item.id)")
        }
    }

    private func more(_ plot: EELSPlotData) -> some View {
        @Bindable var state = room.state
        return Menu {
            Picker("Counts axis", selection: $state.spectrumIsLog) {
                Text("Linear").tag(false)
                Text("Log").tag(true)
            }
            Divider()
            Button("Taller Peaks", systemImage: "arrow.up.and.line.horizontal.and.arrow.down") { state.spectrumYZoom = min(state.spectrumYZoom * 2, 1000) }
            Button("Lower Peaks", systemImage: "arrow.down.and.line.horizontal.and.arrow.up") { state.spectrumYZoom = max(state.spectrumYZoom / 2, 1) }
                .disabled(state.spectrumYZoom <= 1)
            Button("Show Lower Energies", systemImage: "arrow.left") { room.zoomSpectrum(.panToLower, in: plot) }
            Button("Show Higher Energies", systemImage: "arrow.right") { room.zoomSpectrum(.panToHigher, in: plot) }
            if !room.session.pickedEdges.isEmpty {
                Divider()
                Button("Reset All Windows", systemImage: "arrow.counterclockwise") { room.changeWindows(.change(.windows)) { room.session.resetAllWindows() } }
                    .disabled(!room.session.hasEditedWindows)
            }
        } label: { symbol("ellipsis.circle") }
            .accessibilityLabel("More for the spectrum")
            .accessibilityIdentifier("pad.eels.spectrum.more")
    }

    /// One reading, which goes away by a tap on it.
    private func chip(_ text: String, clear: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(text).font(.callout.weight(.medium)).monospacedDigit().lineLimit(1)
                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary).imageScale(.small)
            }
            .frame(minHeight: PictureControlMetrics.target)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(text)
        .accessibilityHint(clear)
    }

    private func button(_ name: String, _ image: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { symbol(image) }.buttonStyle(.plain).foregroundStyle(.tint).accessibilityLabel(name)
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .frame(width: PictureControlMetrics.target, height: PictureControlMetrics.target).contentShape(Rectangle())
    }
}
