//
//  PictureFromTheTopTests.swift
//  The bottom area opens under a picture and the picture keeps its top edge and its middle; shut again, it is back to the point (#1397).
//  Red before: a fitted picture stood in the middle of its pane, and opening the area moved it up by half of what the pane lost.
//

import AppKit
import MetalKit
import ShellLayout
import SwiftUI
import XCTest
@testable import EMStudio

nonisolated final class PictureFromTheTopTests: XCTestCase {
    private struct Room {
        let demo: DemoDocument
        let area: WorkspaceArea
        let pictures: Int
        /// A map with a colour key may take the key from under it to its side in a lower pane, and then its middle moves with the key.
        var hasKey = false
    }

    /// The rooms with their pictures at 1280 x 800 and in a high window, whose panes leave room under the pictures.
    /// Mutation: `LayoutPolicy.pictureAlignment` is the centre, or one pane's `alignment:` is gone.
    @MainActor func testTheBottomAreaLeavesThePicturesTop() async throws {
        let rooms = [Room(demo: .lattice, area: .image, pictures: 1), Room(demo: .lattice, area: .fft, pictures: 2),
                     Room(demo: .diffraction, area: .diffraction, pictures: 1), Room(demo: .ebsd, area: .patterns, pictures: 2, hasKey: true),
                     Room(demo: .orientationMap, area: .maps, pictures: 1, hasKey: true)]
        for room in rooms {
            let state = AppState(launch: LaunchOptions(arguments: []))
            await state.openDemo(room.demo)?.value
            state.navigation.workspaceArea = room.area
            for size in [CGSize(width: 1280, height: 800), CGSize(width: 1600, height: 1200)] {
                let name = "\(room.area) at \(Int(size.width)) x \(Int(size.height))"
                state.navigation.panels.showProcessArea = false
                let window = RoomWindow(state: state, size: size)
                let shut = try await window.pictures(room.pictures, name)
                if room.area == .fft, size.height == 1200 {
                    XCTAssertLessThan(shut[0].maxY, 0.8 * size.height, "\(name): no room under the picture, so this proves nothing")
                }
                state.navigation.panels.showProcessArea = true
                let open = try await window.pictures(room.pictures, name)
                for (before, after) in zip(shut, open) {
                    XCTAssertEqual(after.minY, before.minY, accuracy: 0.5, "\(name): the top edge")
                    if !room.hasKey { XCTAssertEqual(after.midX, before.midX, accuracy: 0.5, "\(name): the middle") }
                }
                state.navigation.panels.showProcessArea = false
                let again = try await window.pictures(room.pictures, name)
                XCTAssertEqual(again, shut, "\(name): shut again")
            }
        }
    }
}

/// A room as the app shows it, in a window that is never shown.
@MainActor private final class RoomWindow {
    private let window: NSWindow
    private let host: NSView

    init(state: AppState, size: CGSize) {
        host = NSHostingView(rootView: WorkspaceView().frame(width: size.width, height: size.height).environment(state))
        window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.frame = CGRect(origin: .zero, size: size)
    }

    /// The `count` largest pictures from left to right, once they stand still for a quarter of a second.
    func pictures(_ count: Int, _ name: String) async throws -> [CGRect] {
        var last: [CGRect] = [], still = 0
        for _ in 0..<600 {
            try await Task.sleep(for: .milliseconds(50))
            host.layoutSubtreeIfNeeded()
            let found = Array(frames(in: host).sorted { $0.width * $0.height > $1.width * $1.height }.prefix(count)).sorted { $0.minX < $1.minX }
            still = found.count == count && found == last ? still + 1 : 0
            last = found
            if still == 5 { return found }
        }
        XCTFail("\(name): \(last.count) of \(count) pictures, or they never stood still")
        throw WaitTimedOut(what: name)
    }

    private func frames(in view: NSView) -> [CGRect] {
        guard view is MTKView else { return view.subviews.flatMap { frames(in: $0) } }
        let frame = view.convert(view.bounds, to: host)
        return frame.isEmpty ? [] : [frame]
    }
}
