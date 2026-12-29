//
//  LongTableTests.swift
//  The table that builds the rows in view only (#1416): which rows a scroll position needs, what a click and a key select, how wide the columns
//  are; and on a hosted view, that a table of 206,250 rows asks for a few dozen of them, also when its rows are replaced.
//  Red before the change: SwiftUI's `Table` took an entry for each row, and a second run on 206,250 points held the window for up to 76 s.
//

import AppKit
import CoreGraphics
import SwiftUI
import XCTest
@testable import EMStudio

nonisolated final class LongTableTests: XCTestCase {

    /// Rows named by `ids`, in that order; it notes the places it is asked for.
    private final class Rows: LongTableSource, @unchecked Sendable {
        let ids: [Int]
        private let lock = NSLock()
        private var askedPlaces: Set<Int> = []

        init(_ ids: [Int]) { self.ids = ids }

        var asked: Set<Int> { lock.withLock { askedPlaces } }
        var count: Int { ids.count }
        func id(at place: Int) -> Int { ids[place] }
        func place(of id: Int) -> Int? { ids.firstIndex(of: id) }
        func cells(at place: Int) -> [String] {
            lock.withLock { _ = askedPlaces.insert(place) }
            return ["\(ids[place])", "x"]
        }
    }

    private static let columns = [LongTableColumn(title: "a", spoken: "a", minimum: 30, ideal: 40), LongTableColumn(title: "b", spoken: "b", minimum: 40, ideal: 60)]

    /// The rows in view, out to steps of sixteen and one step more, wherever the table is scrolled to.
    func testTheRowsBuiltAreThoseInViewAndAFewBeside() {
        func built(_ row: Int) -> Range<Int> { LongTableGeometry.built(top: 24 * CGFloat(row), height: 240, rowHeight: 24) }
        XCTAssertEqual(built(0), 0..<32)
        XCTAssertEqual(built(100), 80..<128)
        XCTAssertEqual(built(206_240), 206_224..<206_272)
        XCTAssertEqual(LongTableGeometry.built(top: -50, height: 240, rowHeight: 24).lowerBound, 0, "pulled down past the first row")
    }

    /// A row in view stays where it is, one just outside comes in by the least scroll, one far away to the middle.
    func testAPickedRowIsBroughtIntoView() {
        let visible = CGRect(x: 0, y: 2400, width: 500, height: 240)
        func top(_ place: Int) -> CGFloat? { LongTableGeometry.top(toShow: place, visible: visible, rowHeight: 24) }
        XCTAssertNil(top(100))
        XCTAssertNil(top(109))
        XCTAssertEqual(top(110), 2424)
        XCTAssertEqual(top(99), 2376)
        XCTAssertEqual(top(5000), 5000 * 24 - 108)
        XCTAssertEqual(top(0), 0)
    }

    /// The columns fill the table to the point, so that nothing scrolls sideways until their least widths do not fit.
    func testTheColumnsFillTheTable() {
        func widths(_ available: CGFloat, scale: CGFloat = 1) -> [CGFloat] { LongTableGeometry.widths(Self.columns, in: available, scale: scale) }
        XCTAssertEqual(widths(251.5), [100, 151.5])
        XCTAssertEqual(widths(85), [35, 50])
        XCTAssertEqual(widths(60), [30, 40])
        XCTAssertEqual(widths(0), [40, 60], "before the table knows its width")
        XCTAssertEqual(widths(100, scale: 2), [60, 80], "with larger text")
        func dragged(_ widths: [String: CGFloat], in available: CGFloat) -> [CGFloat] {
            LongTableGeometry.widths(Self.columns, in: available, dragged: widths)
        }
        XCTAssertEqual(dragged(["a": 120], in: 300), [120, 180], "a dragged column keeps its width, the other takes the rest")
        XCTAssertEqual(dragged(["a": 290], in: 300), [290, 40], "at its least the table scrolls sideways")
        XCTAssertEqual(dragged(["a": 50, "b": 60], in: 300), [50, 60])
    }

    /// A click selects one row, ⌘ adds or removes one, ⇧ takes all from the anchor in the order on screen; the arrows step and stop at the ends.
    func testClicksAndKeysSelectAsInTheMacsTables() {
        let rows = Rows([4, 2, 0, 1, 3])
        func click(_ place: Int, _ keys: EventModifiers = [], on selection: Set<Int>, anchor: Int?) -> Set<Int> {
            LongTablePicking.clicked(place, modifiers: keys, selection: selection, anchor: anchor, in: rows)
        }
        XCTAssertEqual(click(1, on: [4, 0], anchor: 4), [2])
        XCTAssertEqual(click(1, .command, on: [4, 0], anchor: 4), [4, 0, 2])
        XCTAssertEqual(click(0, .command, on: [4, 0], anchor: 4), [0])
        XCTAssertEqual(click(3, .shift, on: [2], anchor: 2), [2, 0, 1])
        XCTAssertEqual(click(0, .shift, on: [0], anchor: 0), [4, 2, 0])
        XCTAssertEqual(click(0, .shift, on: [], anchor: nil), [4])
        XCTAssertEqual(LongTablePicking.stepped(from: nil, down: true, count: 5), 0)
        XCTAssertEqual(LongTablePicking.stepped(from: nil, down: false, count: 5), 4)
        XCTAssertEqual(LongTablePicking.stepped(from: 2, down: false, count: 5), 1)
        XCTAssertNil(LongTablePicking.stepped(from: 4, down: true, count: 5))
        XCTAssertNil(LongTablePicking.stepped(from: nil, down: true, count: 0))
    }

    /// Home, End and the page keys scroll and leave the selection; other keys are not the table's.
    func testThePageKeysScroll() {
        let visible = CGRect(x: 0, y: 2400, width: 500, height: 240)
        func top(_ key: KeyEquivalent, rows: Int = 1000) -> CGFloat? { LongTablePicking.scrolled(by: key, visible: visible, rows: rows, rowHeight: 24) }
        XCTAssertEqual(top(.home), 0)
        XCTAssertEqual(top(.end), 23_760)
        XCTAssertEqual(top(.end, rows: 3), 0)
        XCTAssertEqual(top(.pageDown), 2616)
        XCTAssertEqual(top(.pageUp), 2184)
        XCTAssertNil(top(.upArrow))
    }

    func testAClickOnATitleSortsAndASecondOneTurnsTheOrder() {
        let first = LongTableSort.clicked("a", now: nil)
        XCTAssertEqual(first, LongTableSort(title: "a", ascending: true))
        XCTAssertEqual(LongTableSort.clicked("a", now: first), LongTableSort(title: "a", ascending: false))
        XCTAssertEqual(LongTableSort.clicked("b", now: LongTableSort(title: "a", ascending: false)), LongTableSort(title: "b", ascending: true))
    }

    /// 206,250 rows on a hosted view: the table asks for the rows in view and the steps beside them, for the first run's and for the second's.
    @MainActor func testALargeTableAsksForTheRowsInViewOnly() async throws {
        func table(_ rows: Rows) -> LongTable<Rows> {
            LongTable(columns: Self.columns, rows: rows, selection: .constant([7]), sort: .constant(nil), dragged: .constant([:]), identifier: "test",
                      copied: { "" })
        }
        let first = Rows(Array(0..<206_250)), second = Rows(Array((0..<206_250).reversed()))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: table(first))
        window.contentView = host
        defer { window.close() }
        for rows in [first, second] {
            host.rootView = table(rows)
            host.layoutSubtreeIfNeeded()
            for _ in 0..<50 where rows.asked.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
            try await Task.sleep(for: .milliseconds(300))   // the scroll view says what is in view a turn later
            XCTAssertTrue(rows.asked.isSuperset(of: 0..<12), "the rows in view: \(rows.asked.sorted())")
            XCTAssertLessThan(rows.asked.max() ?? .max, 96, "nothing further down is built")
        }
        XCTAssertLessThan(second.asked.max() ?? .max, 48, "by then the table knows how much is in view")
    }
}
