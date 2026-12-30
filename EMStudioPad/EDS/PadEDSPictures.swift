//
//  PadEDSPictures.swift
//  Role: the EDS room's two pictures in the frame's places: the colour mix with its regions, zoomed by the frame's buttons and by the fingers
//        alike, and the spectrum with its own line of reading and zoom buttons.
//

import ShellControls
import ShellPad
import ShellSpectroscopy
import SwiftUI

struct PadEDSMixPicture: View {
    let room: PadEDS
    let context: PadPictureContext

    var body: some View {
        let size = context.fit.size
        // The free area, not the fitted picture: beside the mix the single maps find their place there too.
        EDXMixPicture(session: room.session, state: room.state, actions: room.appState.edxActions)
            .placed(at: context.clear)
            .onChange(of: PadEDSShown(view: room.state.mapView, size: size), initial: true) { followMaps(in: size) }
            .onChange(of: context.zoom.state) { followButtons(in: size) }
    }

    /// The maps were pinched, dragged or started over: the buttons say the same.
    private func followMaps(in size: CGSize) {
        guard let state = PadEDSZoom.pane(for: room.state.mapView, now: context.zoom.state, in: size) else { return }
        context.zoom.update { $0 = state }
    }

    private func followButtons(in size: CGSize) {
        if let view = PadEDSZoom.maps(for: context.zoom.state, now: room.state.mapView, in: size) { room.state.mapView = view }
    }
}

private struct PadEDSShown: Equatable {
    let view: MapViewTransform
    let size: CGSize
}

/// How the frame's zoom model and the maps' shared view are kept equal. Each answers nil where the other says the same already, but for
/// rounding, so the two never hand a difference back and forth.
nonisolated enum PadEDSZoom {
    static func pane(for maps: MapViewTransform, now: ZoomPan, in size: CGSize) -> ZoomPan? {
        guard size.width > 0, size.height > 0 else { return nil }
        let meant = maps.paneState(in: size)
        return isSame(meant, now, tolerance: 0.01) ? nil : meant
    }

    static func maps(for pane: ZoomPan, now: MapViewTransform, in size: CGSize) -> MapViewTransform? {
        guard size.width > 0, size.height > 0 else { return nil }
        let meant = MapViewTransform(pane: pane, in: size)
        return isSame(meant.paneState(in: size), now.paneState(in: size), tolerance: 0.01) ? nil : meant
    }

    /// `tolerance` in points.
    private static func isSame(_ one: ZoomPan, _ other: ZoomPan, tolerance: CGFloat) -> Bool {
        abs(one.effectiveZoom - other.effectiveZoom) < 1e-6 && abs(one.effectiveOffset.width - other.effectiveOffset.width) < tolerance
            && abs(one.effectiveOffset.height - other.effectiveOffset.height) < tolerance
    }
}

struct PadEDSSpectrum: View {
    let room: PadEDS
    let context: PadPictureContext

    var body: some View {
        EDXSpectrumPicture(session: room.session, state: room.state).placed(at: context.clear)
    }
}

private extension View {
    /// This view at `place` of a picture's view.
    func placed(at place: CGRect) -> some View {
        frame(width: max(0, place.width), height: max(0, place.height))
            .offset(x: place.minX, y: place.minY)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
