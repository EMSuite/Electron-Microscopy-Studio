//
//  PictureFromTheTopTests.swift
//  The bottom area opens under a picture and the picture keeps its top edge, and its size while there is room; shut again, it is back to
//  the point (#1397).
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
        /// At 1280 x 800 the height limits the picture, so it gets lower as the area opens.
        var getsLower = false
        /// In a low pane the map's colour key may go to its side, or the Detail from under the map to beside it: the map's middle moves along.
        var middleMoves = false
    }

    /// The six rooms with their pictures, at 1280 x 800 and in a high window whose panes leave room under every picture.
    /// Mutation: `LayoutPolicy.pictureAlignment` is the centre, or one pane's `alignment:` is gone.
    @MainActor func testTheBottomAreaLeavesThePicturesTop() async throws {
        let rooms = [Room(demo: .lattice, area: .image, pictures: 1, getsLower: true), Room(demo: .lattice, area: .fft, pictures: 2),
                     Room(demo: .diffraction, area: .diffraction, pictures: 1, getsLower: true),
                     Room(demo: .ebsd, area: .patterns, pictures: 2, middleMoves: true),
                     Room(demo: .ebsd, area: .indexing, pictures: 2, getsLower: true, middleMoves: true),
                     Room(demo: .orientationMap, area: .maps, pictures: 1, getsLower: true, middleMoves: true)]
        for room in rooms {
            for size in [CGSize(width: 1280, height: 800), CGSize(width: 900, height: 1200)] {
                let state = AppState(launch: LaunchOptions(arguments: []))
                await state.openDemo(room.demo)?.value
                state.navigation.workspaceArea = room.area
                state.navigation.panels.showProcessArea = false
                try await check(room, in: RoomWindow(state: state, size: size), panels: state.navigation.panels,
                                name: "\(room.area) at \(Int(size.width)) x \(Int(size.height))", isHigh: size.height > size.width)
            }
        }
    }

    @MainActor private func check(_ room: Room, in window: RoomWindow, panels: PanelNavigation, name: String, isHigh: Bool) async throws {
        defer { window.close() }
        let shut = try await window.pictures(room.pictures, name)
        if isHigh {
            for picture in shut { XCTAssertLessThan(picture.maxY, 0.8 * window.height, "\(name): no room under the picture, so this proves nothing") }
        }
        panels.showProcessArea = true
        // A picture that gets lower shows that the area did open.
        let open = try await window.pictures(room.pictures, "\(name), the area open") { now in
            isHigh || !room.getsLower || zip(shut, now).contains { $1.height < $0.height - 1 }
        }
        for (before, after) in zip(shut, open) {
            XCTAssertEqual(after.minY, before.minY, accuracy: 0.5, "\(name): the top edge")
            if isHigh || !room.middleMoves { XCTAssertEqual(after.midX, before.midX, accuracy: 0.5, "\(name): the middle") }
            if isHigh {
                XCTAssertEqual(after.width, before.width, accuracy: 0.5, "\(name): the width")
                XCTAssertEqual(after.height, before.height, accuracy: 0.5, "\(name): the height")
            }
        }
        panels.showProcessArea = false
        _ = try await window.pictures(room.pictures, "\(name), shut again as before") { $0 == shut }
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

    var height: CGFloat { host.bounds.height }

    /// The room goes with its window, before the next one is drawn.
    func close() {
        window.contentView = nil
        window.close()
    }

    /// The `count` largest pictures from left to right, once they are as `expected` and stand still for a quarter of a second.
    func pictures(_ count: Int, _ name: String, expected: ([CGRect]) -> Bool = { _ in true }) async throws -> [CGRect] {
        var last: [CGRect] = [], still = 0
        for _ in 0..<600 {
            try await Task.sleep(for: .milliseconds(50))
            host.layoutSubtreeIfNeeded()
            let found = Array(frames(in: host).sorted { $0.width * $0.height > $1.width * $1.height }.prefix(count)).sorted { $0.minX < $1.minX }
            still = found.count == count && found == last && expected(found) ? still + 1 : 0
            last = found
            if still == 5 { return found }
        }
        XCTFail("\(name): \(last.count) of \(count) pictures, at last \(last); they never came or never stood still")
        throw WaitTimedOut(what: name)
    }

    private func frames(in view: NSView) -> [CGRect] {
        guard view is MTKView else { return view.subviews.flatMap { frames(in: $0) } }
        let frame = view.convert(view.bounds, to: host)
        return frame.isEmpty ? [] : [frame]
    }
}
