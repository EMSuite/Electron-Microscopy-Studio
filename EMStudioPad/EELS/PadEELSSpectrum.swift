//
//  PadEELSSpectrum.swift
//  Role: the EELS spectrum worked by touch: the Mac's drawing, over it the two windows of the edge in hand with grips a finger takes hold of,
//        and the energy a tap reads. One finger pans, two zoom, a finger along an axis zooms that axis, two taps show the whole spectrum.
//        Every number and every limit of a window is the Mac's (`EELSEdgeWindows.moved`).
//

import ShellControls
import ShellEDXModel
import ShellSpectroscopy
import ShellUndo
import SpectroEELS
import SwiftUI
import TEMCore
import TEMSession

struct PadEELSSpectrum: View {
    let room: PadEELS
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let session = room.session, state = room.state
        let layers = EELSLowerPane.layers(session, pixel: state.spectrumPixel, scheme: colorScheme)
        let profile = EELSRegionBridge.series(session, state: state) { EELSTileStyle.hue(forID: $0) }
        VStack(spacing: 0) {
            PadEELSSpectrumHeader(room: room)
            if let plot = session.plot {
                // By file: a drag that is under way when the next file lands ends with the old one.
                PadEELSSpectrumPlot(room: room, plot: plot, layers: layers)
                    .id(room.fileID)
                    .overlay(alignment: .topLeading) {
                        SpectrumLayerLegend(layers: EELSLowerPane.legendLayers(layers))
                            .padding(.leading, EELSSpectrumLayout.legendLeading).padding(.top, EELSSpectrumLayout.legendInset)
                            .allowsHitTesting(false)
                    }
                    .overlay(alignment: .topTrailing) {
                        if room.step != .edges, !profile.isEmpty {
                            ProfileChart(series: profile, unit: EELSRegionBridge.profileUnit(session), valueTitle: EELSRegionBridge.profileValueTitle(session, state: state))
                                .frame(width: 240, height: 120)   // science: an inset chart
                                .padding(6)
                                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 6))
                                .padding(8)
                                .padding(.top, 14)
                                .allowsHitTesting(false)
                        }
                    }
            } else {
                Text("The spectrum appears once the file is read.").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

/// Where the energies and the grips stand in a spectrum of one size. Pure, so a test holds it.
struct PadEELSSpectrumFrame {
    let window: ClosedRange<Double>
    let scale: EELSSpectrumView.Scale
    let left: CGFloat
    let axis: EELSOneAxis
    let area: CGRect
    let size: CGSize

    init(plot: EELSPlotData, window chosen: ClosedRange<Double>?, yZoom: Double, isLog: Bool, layers: [SpectrumLayer], size: CGSize) {
        let domain = EELSSpectrumView.domain(plot)
        window = chosen.map { EDXSpectrumWindow.clamp($0, domain: domain, minimumSpan: EELSSpectrumView.minimumSpan(plot)) } ?? domain
        scale = EELSSpectrumView.Scale(plot, shown: window, yZoom: yZoom, layers: layers)
        left = CGFloat(EELSRoomFormat.leftMargin(labels: scale.labels(isLog: isLog).map(\.text)))
        axis = EELSSpectrumView.axis(plot, window: window, width: size.width, left: left)
        area = EELSSpectrumLayout.plotArea(in: size, left: left)
        self.size = size
    }

    /// Nil outside the energies shown: the axis would put it at the plot's end, where a finger would take hold of what is not there.
    func x(_ energy: Double) -> CGFloat? { !window.contains(energy) ? nil : axis.x(forEnergy: energy).map { left + CGFloat($0) } }
    func energy(at x: CGFloat) -> Double? { axis.energy(atX: Double(x - left)) }
    /// A finger that has left the plot stays at its edge.
    func draggedEnergy(at x: CGFloat) -> Double? {
        energy(at: min(max(x, area.minX), area.maxX)) ?? axis.segments.last.map { x < area.midX ? $0.energy.lowerBound : $0.energy.upperBound }
    }
    /// Where a point sits in the window, 0...1 (the zoom's anchor); the middle in the gap.
    func anchor(_ x: CGFloat) -> Double {
        guard let energy = energy(at: x), window.upperBound > window.lowerBound else { return 0.5 }
        return min(max((energy - window.lowerBound) / (window.upperBound - window.lowerBound), 0), 1)
    }

    /// How far from a grip a finger still takes it, in points.
    static let reach: CGFloat = 24
    /// The strip along the bottom of the plot where a finger takes a whole window by its name.
    static let nameStrip: CGFloat = 44

    /// The four ends' grips. The background's stand lower than the signal's: the two that meet at the edge are a few points apart.
    func grips(_ windows: EELSEdgeWindows) -> [(handle: EELSEdgeWindows.Handle, at: CGPoint)] {
        let low = area.minY + 0.62 * area.height, high = area.minY + 0.36 * area.height
        let ends: [(EELSEdgeWindows.Handle, Double, CGFloat)] = [(.backgroundLower, windows.background.lowerBound, low), (.backgroundUpper, windows.background.upperBound, low),
                                                                (.signalLower, windows.signal.lowerBound, high), (.signalUpper, windows.signal.upperBound, high)]
        return ends.compactMap { end in x(end.1).map { (end.0, CGPoint(x: $0, y: end.2)) } }
    }

    /// The part of a window that is on screen.
    func span(_ range: ClosedRange<Double>) -> ClosedRange<CGFloat>? {
        let low = max(range.lowerBound, window.lowerBound), high = min(range.upperBound, window.upperBound)
        guard low < high, let from = x(low), let to = x(high), from < to else { return nil }
        return from...to
    }

    /// What a drag that begins at `start` takes hold of: a window's name moves the whole window, a line near the finger that end; nil for the
    /// spectrum itself. Between two lines in reach the nearer grip wins, also up and down.
    func handle(at start: CGPoint, windows: EELSEdgeWindows) -> EELSEdgeWindows.Handle? {
        guard area.insetBy(dx: -Self.reach, dy: 0).contains(start) else { return nil }
        if start.y > area.maxY - Self.nameStrip {
            if let span = span(windows.background), span.contains(start.x) { return .backgroundBody }
            if let span = span(windows.signal), span.contains(start.x) { return .signalBody }
        }
        func distance(_ grip: CGPoint) -> CGFloat { abs(grip.x - start.x) + 0.25 * abs(grip.y - start.y) }
        return grips(windows).filter { abs($0.at.x - start.x) <= Self.reach }.min { distance($0.at) < distance($1.at) }?.handle
    }
}

private struct PadEELSSpectrumPlot: View {
    let room: PadEELS
    let plot: EELSPlotData
    let layers: [SpectrumLayer]

    /// What the finger on the plot does, with what it began at.
    private enum Hold {
        case window(CoreLossEdge, EELSEdgeWindows.Handle, start: EELSEdgeWindows, energy: Double, before: [String: EELSEdgeWindows])
        case cursor
        case pan(ClosedRange<Double>), energyAxis(ClosedRange<Double>), countsAxis(Double)
        /// The first of two fingers: the pinch has the spectrum, to the end of this drag.
        case nothing
    }

    @State private var hold: Hold?
    @State private var pinchStart: ClosedRange<Double>?
    @State private var previews = EELSBackgroundPreviews()
    @GestureState private var isDragging = false
    @GestureState private var isPinching = false
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let session = room.session, state = room.state
        let isLog = state.spectrumIsLog, references = session.references
        // Only where windows are set: beside a result a finger that pans would move one and leave the fit behind.
        let chosen = room.step == .edges ? room.chosenEdge : nil
        let refusals = Dictionary(session.refusals.map { (EELSFitCompute.id($0.edge), $0.reason) }, uniquingKeysWith: { first, _ in first })
        let items = plot.core == nil ? [] : session.pickedEdges.map { EELSWindowItem(edge: $0, windows: session.windows(for: $0), refusal: refusals[EELSFitCompute.id($0)]) }
        let backgrounds = items.map { item -> [Double]? in
            if let fitted = plot.backgrounds.first(where: { $0.edgeID == EELSFitCompute.id(item.edge) }), fitted.windows == item.windows { return fitted.curve }
            return plot.core.flatMap { previews.curve(of: $0, windows: item.windows) }
        }
        GeometryReader { geo in
            let frame = PadEELSSpectrumFrame(plot: plot, window: state.spectrumWindow, yZoom: state.spectrumYZoom, isLog: isLog, layers: layers, size: geo.size)
            let spoken = EELSRoomFormat.windowsSpeech(items: items.map { (title: EELSFitCompute.title($0.edge), windows: $0.windows) }, shown: frame.window)
            Canvas { context, size in
                EELSSpectrumView.draw(&context, size: size, left: frame.left, plot: plot, axis: frame.axis, shown: frame.window, scale: frame.scale, isLog: isLog,
                                      items: items, backgrounds: backgrounds, references: references, layers: layers, increasedContrast: contrast == .increased)
            }
            .overlay {
                if let chosen, let item = items.first(where: { $0.edge == chosen }) { PadEELSGrips(frame: frame, item: item) }
                if let energy = room.energyCursor, let x = frame.x(energy) { PadEELSCursor(x: x, area: frame.area) }
            }
            .overlay(alignment: .topTrailing) {
                Text(EELSRoomFormat.spectrumHeader(region: plot.regionName, pixels: plot.pixels))
                    .font(.caption).foregroundStyle(.secondary).padding(.trailing, EELSSpectrumView.right + 4).padding(.top, 2)
            }
            .contentShape(Rectangle())
            .gesture(drag(frame, chosen: items.contains { $0.edge == chosen } ? chosen : nil))
            .simultaneousGesture(pinch(frame))
            .gesture(TapGesture(count: 2).onEnded { room.showWholeSpectrum() }.exclusively(before: SpatialTapGesture().onEnded { tap in
                room.energyCursor = frame.area.contains(tap.location) ? frame.energy(at: tap.location.x).map { EELSOneAxis.snappedOnset($0, among: plot.edges.map(\.onsetEV)) ?? $0 } : nil
            }))
            .onChange(of: isDragging) { _, dragging in if !dragging { letGo() } }
            .onChange(of: isPinching) { _, pinching in 
                guard !pinching else { return }
                pinchStart = nil
                // Without a drag of its own nothing else would let the spectrum go.
                if !isDragging { hold = nil }
            }
            .accessibilityElement()
            .accessibilityLabel("Spectrum of \(plot.regionName), \(isLog ? "log" : "linear") counts")
            .accessibilityValue(room.energyCursor.map { EELSSpectrumView.readout(at: $0, plot: plot) } ?? spoken)
            .accessibilityIdentifier("eels.spectrum")
            .accessibilityChildren {
                if let core = plot.core { EELSWindowElements(items: items, core: core) { edge, windows in room.changeWindows(.change(.windows)) { session.setWindows(windows, for: edge) } } }
            }
            .accessibilityAction(named: "Zoom in") { room.zoomSpectrum(.zoomIn, in: plot) }
            .accessibilityAction(named: "Zoom out") { room.zoomSpectrum(.zoomOut, in: plot) }
            .accessibilityAction(named: "Pan left") { room.zoomSpectrum(.panToLower, in: plot) }
            .accessibilityAction(named: "Pan right") { room.zoomSpectrum(.panToHigher, in: plot) }
            .accessibilityAction(named: "Show whole spectrum") { room.showWholeSpectrum() }
        }
    }

    private func zoomed(_ window: ClosedRange<Double>, factor: Double, anchor: Double) -> ClosedRange<Double> {
        EDXSpectrumWindow.zoomed(window, factor: factor, anchor: anchor, domain: EELSSpectrumView.domain(plot), minimumSpan: EELSSpectrumView.minimumSpan(plot))
    }

    private func pinch(_ frame: PadEELSSpectrumFrame) -> some Gesture {
        MagnifyGesture()
            .updating($isPinching) { _, pinching, _ in pinching = true }
            .onChanged { value in
                // A window already in hand stays in hand.
                if case .window = hold { return }
                hold = .nothing
                let start = pinchStart ?? frame.window
                if pinchStart == nil { pinchStart = start }
                room.state.spectrumWindow = zoomed(start, factor: value.magnification, anchor: frame.anchor(value.startLocation.x))
            }
    }

    private func drag(_ frame: PadEELSSpectrumFrame, chosen: CoreLossEdge?) -> some Gesture {
        DragGesture(minimumDistance: 3)
            .updating($isDragging) { _, dragging, _ in dragging = true }
            .onChanged { value in
                let held = hold ?? taken(at: value.startLocation, frame, chosen: chosen)
                if hold == nil { hold = held }
                let state = room.state
                switch held {
                case .window(let edge, let handle, let start, let energy, _):
                    guard let core = plot.core, let now = frame.draggedEnergy(at: value.location.x) else { return }
                    room.session.setWindows(start.moved(handle, by: now - energy, within: core.range), for: edge)
                case .cursor: room.energyCursor = frame.draggedEnergy(at: value.location.x)
                case .pan(let start):
                    state.spectrumWindow = EDXSpectrumWindow.panned(start, byFraction: -Double(value.translation.width / max(frame.area.width, 1)),
                                                                   domain: EELSSpectrumView.domain(plot), minimumSpan: EELSSpectrumView.minimumSpan(plot))
                case .energyAxis(let start): state.spectrumWindow = zoomed(start, factor: exp(Double(value.translation.width) / 150), anchor: frame.anchor(value.startLocation.x))
                case .countsAxis(let start): state.spectrumYZoom = EDXSpectrumDrag.yZoom(start: start, dy: Double(value.translation.height))
                case .nothing: break
                }
            }
    }

    private func taken(at start: CGPoint, _ frame: PadEELSSpectrumFrame, chosen: CoreLossEdge?) -> Hold {
        if pinchStart != nil { return .nothing }
        if let chosen, let energy = frame.draggedEnergy(at: start.x) {
            let windows = room.session.windows(for: chosen)
            if let handle = frame.handle(at: start, windows: windows) { return .window(chosen, handle, start: windows, energy: energy, before: room.session.editedWindows) }
        }
        if let cursor = room.energyCursor, let x = frame.x(cursor), abs(x - start.x) <= PadEELSSpectrumFrame.reach, start.y <= frame.area.maxY { return .cursor }
        if start.y > frame.area.maxY { return .energyAxis(frame.window) }
        return start.x < frame.left ? .countsAxis(room.state.spectrumYZoom) : .pan(frame.window)
    }

    /// The finger is up, or the system took the drag away: what a window has moved is one step of the undo either way.
    private func letGo() {
        if case .window(_, let handle, _, _, let before) = hold {
            room.recordWindows([.backgroundBody, .signalBody].contains(handle) ? .move(.windows) : .change(.windows), from: before)
        }
        hold = nil
    }
}

/// The grips and names of the windows in hand. Only drawn: the plot takes the fingers.
private struct PadEELSGrips: View {
    let frame: PadEELSSpectrumFrame
    let item: EELSWindowItem

    var body: some View {
        ZStack(alignment: .topLeading) {
            name("Background", item.windows.background, .orange)
            name("\(EELSFitCompute.title(item.edge)) signal", item.windows.signal, .accentColor)
            ForEach(frame.grips(item.windows), id: \.handle) { grip in
                Capsule().fill(.white)
                    .overlay { Capsule().strokeBorder(.black.opacity(0.35), lineWidth: 1) }
                    .overlay { Capsule().fill(.black.opacity(0.35)).frame(width: 2, height: 14) }
                    .frame(width: 12, height: 32)
                    .shadow(radius: 2)
                    .position(grip.at)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder private func name(_ text: String, _ range: ClosedRange<Double>, _ color: Color) -> some View {
        if let span = frame.span(range) {
            let width = span.upperBound - span.lowerBound
            ViewThatFits(in: .horizontal) {
                label(Label(text, systemImage: "arrow.left.and.right").labelStyle(.titleAndIcon), color)
                label(Image(systemName: "arrow.left.and.right"), color)
                Color.clear.frame(width: 0)
            }
            .frame(width: width, height: PadEELSSpectrumFrame.nameStrip)
            .position(x: (span.lowerBound + span.upperBound) / 2, y: frame.area.maxY - PadEELSSpectrumFrame.nameStrip / 2)
        }
    }

    private func label(_ content: some View, _ color: Color) -> some View {
        content.font(.caption.weight(.medium)).dynamicTypeSize(...DynamicTypeSize.xxLarge).lineLimit(1).fixedSize()
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(.regularMaterial, in: Capsule())
            .overlay { Capsule().strokeBorder(color.opacity(0.7), lineWidth: 1) }
    }
}

private struct PadEELSCursor: View {
    let x: CGFloat
    let area: CGRect

    var body: some View {
        ZStack {
            Path { path in
                path.move(to: CGPoint(x: x, y: area.minY))
                path.addLine(to: CGPoint(x: x, y: area.maxY))
            }
            .stroke(.primary, lineWidth: 1.5)
            Circle().fill(.primary).frame(width: 14, height: 14).position(x: x, y: area.maxY)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

extension PadEELS {
    /// One step of the energy axis, for the buttons and VoiceOver.
    func zoomSpectrum(_ step: EDXSpectrumWindow.Step, in plot: EELSPlotData) {
        let domain = EELSSpectrumView.domain(plot), least = EELSSpectrumView.minimumSpan(plot)
        let shown = state.spectrumWindow.map { EDXSpectrumWindow.clamp($0, domain: domain, minimumSpan: least) } ?? domain
        state.spectrumWindow = EDXSpectrumWindow.stepped(shown, step, domain: domain, minimumSpan: least)
    }
}
