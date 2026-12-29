//
//  TestHostTests.swift
//  The unit tests run inside the app, and macOS keeps an app's settings, saved windows, recent files and Application Support folder
//  under its bundle identifier: a host with the app's own identifier reads and changes those of the copy installed on the Mac (#1383).
//  The host therefore has its own (Config/Version.xcconfig, MACEM_APP_ID for Debug), and every other configuration keeps the app's,
//  which installed copies need for their settings and updates.
//

import ShellPhaseLibrary
import TEMCore
import XCTest

nonisolated final class TestHostTests: XCTestCase {
    /// The identifier of the released app, never the host's.
    private static let released = "com.mac4dstem.macTEM"
    private let root = URL(fileURLWithPath: #filePath).resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent()

    /// `UserDefaults.standard`, AppKit's window frames and the saved application state are all kept under this identifier; the two
    /// stores name their folder by it. Mutation: the Debug line of MACEM_APP_ID dropped or set to the app's, or a run with
    /// MACEM_APP_ID=com.mac4dstem.macTEM - red.
    func testTheHostIsNotTheInstalledApp() throws {
        let host = try XCTUnwrap(Bundle.main.bundleIdentifier)
        XCTAssertNotEqual(host, Self.released, "this run reads and changes the settings and windows of the app installed on this Mac")
        let folders = [try XCTUnwrap(WorkStore.standard()).folder, try XCTUnwrap(PhaseLibraryStore.standard()).folder]
        for folder in folders {
            XCTAssertEqual(folder.deletingLastPathComponent().lastPathComponent, host, folder.path)
        }
    }

    /// Mutation: the app's identifier changed for Release or Develop, a condition other than Debug's, or a target with a literal
    /// identifier again (its extensions would then not start with the host's) - red.
    func testOnlyDebugHasAnotherIdentifier() throws {
        let config = try String(contentsOf: root.appendingPathComponent("Config/Version.xcconfig"), encoding: .utf8)
        let lines = config.components(separatedBy: "\n").filter { $0.hasPrefix("MACEM_APP_ID") }
        XCTAssertEqual(lines, ["MACEM_APP_ID = \(Self.released)", "MACEM_APP_ID[config=Debug] = \(Self.released).testhost"])
        let project = try String(contentsOf: root.appendingPathComponent("EMStudio.xcodeproj/project.pbxproj"), encoding: .utf8)
        for suffix in ["", ".QuickLookThumbnail", ".QuickLookPreview"] {
            let line = "PRODUCT_BUNDLE_IDENTIFIER = \"$(MACEM_APP_ID)\(suffix)\";"
            XCTAssertEqual(project.components(separatedBy: line).count - 1, 3, "Debug, Release and Develop: \(line)")
        }
    }
}
