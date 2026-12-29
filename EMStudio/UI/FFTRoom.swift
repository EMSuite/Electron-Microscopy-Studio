//
//  FFTRoom.swift
//  Role: the FFT room: the image
//        beside its transform, mounted by `WorkspaceView`'s room switch; its inspector content mounted by
//        `WorkspaceInspector`'s Settings and Info switches.
//
//  THE ROOM is the shell's centre, `WorkspaceCentre` (EMSuiteUI): two panes with one divider the person drags, starting at
//  halves, remembered per window under `FFTRoomLayout.centreKey`, back to halves on a double click, neither driven under
//  `LayoutPolicy.imagePaneMinimum` while there is room for both (the window budgets `scienceMinimum` for "the image beside
//  its transform"). Each pane is a `CentrePanel`, the frame's one panel header: the source pane (FFTSourceImagePane.swift: the file with the
//  region, or a product of the transformed pixels) and the transform pane (FFTSpectrumImagePane.swift: the spectrum, its
//  spots and the mask). Both are built as `ImagePane` is. The room appearing asks the owner for the spectrum
//  (`.task(id: contentVersion)` asks again when the file is read again; skill, views.md ".task(id:) for Reactive Async
//  Work"); leaving the room releases the products (`onDisappear`), so the selected file's megabytes go with the room.
//  `WorkspaceView` keys the room by the item's id, so a file switch is a new room. The room's accessibility identifier is
//  `fft.room`; `fft.view` is the Display section's View picker (the design note's list), `fft.sourcePane` and `fft.spectrumPane` the panes'.
//  The window's View > Zoom commands act on the pane pressed last (`FFTZoomTarget`).
//
//  The inspector's two sections are lane C2's (FFTRoomInspector.swift); the two forwarders below are the mount points
//  the shell's switches call.
//

import ShellLayout
import ShellMetal
import ShellControls
import SwiftUI
import TEMCore
import TEMSession

/// The room's canvas: the source pane beside the transform pane.
struct FFTRoom: View {
    let item: OpenItem
    /// Read from the item, never stored: SwiftUI keeps a view's closures (hover, gestures, commands) after the view is gone, and a stored
    /// image kept its pixels alive after its tab closed (macTEM#574, `ImagePane.image`).
    private var image: CalibratedImage { item.session.image ?? ImagePane.blankImage }
    private var canvas: CanvasPixels { item.presentation.canvas ?? ImagePane.blankCanvas }
    /// The pane the keys are for: the one pressed last, nil until one is (`PaneKeys.swift`). Owned here, written by the panes on a press.
    /// View > Zoom acts on the same pane (`FFTZoomTarget`).
    @State private var keyPane: FFTKeyPane?

    var body: some View {
        // The shell's centre (EMSuiteUI's `WorkspaceCentre`): one divider the person drags, remembered per window, back to
        // halves on a double click; each pane is a `CentrePanel` with the shared header (#1094).
        WorkspaceCentre(storageKey: FFTRoomLayout.centreKey, defaultFraction: FFTRoomLayout.defaultFraction,
                        resizeLabel: "Resize the image and its transform", leadingName: "Image") {
            FFTSourceImagePane(item: item, keyPane: $keyPane)
        } trailing: {
            FFTSpectrumImagePane(analysis: item.fft, keyPane: $keyPane)
        }
        .background(PictureStage(), ignoresSafeAreaEdges: [])
        // The one keyed container of the room: arrows, ⌫, ⌘C and Edit > Copy / Delete (`PaneKeys.swift`).
        .modifier(FFTKeyedRoom(analysis: item.fft, imageWidth: image.width, imageHeight: image.height, active: $keyPane))
        // The scale too: Edit > Undo and the agent door change it while the room is shown, with the same pixels.
        .task(id: FFTAnalysis.Shown(image, contentVersion: canvas.contentVersion)) {
            item.fft.findsSpotsOnOpen = true
            item.fft.show(image, contentVersion: canvas.contentVersion)
        }
        .onDisappear { item.fft.release() }
        .accessibilityIdentifier("fft.room")
    }
}

/// Where the room's centre divider is remembered and where it starts.
nonisolated enum FFTRoomLayout {
    static let centreKey = CentreSplitModel.storageKey(room: "fft")
    static let defaultFraction = 0.5
}

/// The room's Settings tab content.
struct FFTRoomSettings: View {
    let item: OpenItem

    var body: some View {
        FFTRoomInspectorSettings(session: item.session, analysis: item.fft)
    }
}

/// The room's section of the Info tab, above the Image section: what is transformed.
struct FFTRoomInfoSection: View {
    let item: OpenItem

    var body: some View {
        FFTRoomInspectorInfo(session: item.session, analysis: item.fft)
    }
}

/// How both panes map image coordinates (a pixel's centre at integers) to their own points: the shader's transform with
/// a pane-sized, untransformed drawable (`MetalDisplayTransform(paneSize: box, imageBox: box, …)`), the same map the
/// marks use, so an overlay cannot slip from the picture at any zoom or pan.
nonisolated enum FFTPaneGeometry {
    static func make(box: CGSize, width: Int, height: Int, zoom: CGFloat, offset: CGSize) -> MarkGeometry {
        MarkGeometry(transform: MetalDisplayTransform(paneSize: box, imageBox: box, zoom: zoom, offset: offset),
                     imageWidth: width, imageHeight: height)
    }
}

/// Which pane View > Zoom In, Zoom Out and Zoom to Fit (⌘+, ⌘−, ⌘0) act on: the one pressed last (the room's `keyPane`, which the
/// keys follow too), and the transform until a pane has been pressed, since the transform is the room's own picture. A pane with
/// no picture drawn offers no zoom. Each pane publishes its `PaneZoomModel` by this rule (`zoomCommandTarget`), so exactly one
/// answers the menu; mac4DSTEM's two panes do the same by their last-clicked pane.
nonisolated enum FFTZoomTarget {
    static func isTarget(pane: FFTKeyPane, lastClicked: FFTKeyPane?, hasPicture: Bool) -> Bool {
        hasPicture && pane == (lastClicked ?? .spectrum)
    }
}

/// A pane as one accessibility container: a label, a value, an identifier (skill, accessibility.md "Accessibility
/// Grouping"). The canvases inside are hidden or drawn by the shader; every number is in the inspector.
struct FFTPaneAccessibility: ViewModifier {
    let label: String
    let value: String
    let identifier: String

    func body(content: Content) -> some View {
        content
            .accessibilityElement(children: .contain)
            .accessibilityLabel(label)
            .accessibilityValue(value)
            .accessibilityIdentifier(identifier)
    }
}

extension View {
    func fftPaneAccessibility(label: String, value: String, identifier: String) -> some View {
        modifier(FFTPaneAccessibility(label: label, value: value, identifier: identifier))
    }
}

extension MarkGeometry {
    /// Screen points per image pixel along y. `pointsPerPixel` is x's; the two differ on the transform's box, which is
    /// drawn at its physical aspect (a ring is a circle), and on any image whose box is not its pixel aspect.
    nonisolated var pointsPerPixelY: CGFloat { transform.imageBox.height / CGFloat(imageHeight) * transform.zoom }
}
