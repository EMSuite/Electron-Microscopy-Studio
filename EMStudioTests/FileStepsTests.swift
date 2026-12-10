//
//  FileStepsTests.swift
//  A file's steps are a switch in the toolbar and the window has no sidebar (#1329): the switch lists the steps of the technique in
//  front that the file fills, nothing dimmed; one step is no switch; a file that fills several techniques gets the technique pop-up;
//  ⌘1…⌘6 go to the steps. Red before: the window had a sidebar of five workspaces with dimmed rows, and ⌘1…⌘5 went to the workspaces.
//

import ShellLayout
import XCTest
@testable import EMStudio

nonisolated final class FileStepsTests: XCTestCase {

    private func squeezed(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// An image lists Image and FFT; a room the file does not fill is left out, and one step alone is no switch.
    func testTheSwitchListsTheStepsTheFileFills() {
        let all: (DiffractionPart) -> Bool = { _ in true }
        let image = FileSteps.steps(area: .fft, canEnterRoom: { _ in true }, canEnterPart: all)
        XCTAssertEqual(image.map(\.title), ["Image", "FFT"])
        XCTAssertEqual(image.map(\.id), [.room(.image), .room(.fft)])
        let ebsd = FileSteps.steps(area: .patterns, canEnterRoom: { $0 != .maps }, canEnterPart: all)
        XCTAssertEqual(ebsd.map(\.title), ["Patterns", "Indexing"], "a room with nothing for the file is not listed")
        XCTAssertEqual(FileSteps.steps(area: .edx, canEnterRoom: { $0 == .edx }, canEnterPart: all), [], "one step is no switch")
        XCTAssertEqual(FileSteps.steps(area: .results, canEnterRoom: { _ in true }, canEnterPart: all), [])
    }

    /// A pattern lists the Diffraction parts it can enter, and the selection is the part shown.
    func testAPatternListsItsParts() {
        let steps = FileSteps.steps(area: .diffraction, canEnterRoom: { _ in true }, canEnterPart: { $0 != .simulate })
        XCTAssertEqual(steps.map(\.id), [.diffractionPart(.calibrate), .diffractionPart(.index), .diffractionPart(.tiltPlan),
                                         .diffractionPart(.powder), .diffractionPart(.thickness)])
        XCTAssertTrue(steps.map(\.id).contains(SidebarRoute.current(.diffraction, diffractionPart: .index)))
    }

    /// The technique pop-up appears only where the file fills more than one.
    func testTheTechniquePopUpNeedsTwoTechniques() {
        XCTAssertEqual(FileSteps.techniques { $0 == .spectroscopy }, [])
        XCTAssertEqual(FileSteps.techniques { [.imaging, .diffraction, .results].contains($0) }, [.imaging, .diffraction, .results])
    }

    /// ⌘1 is the first step, ⌘6 the last with a key.
    func testTheKeysCountTheSteps() {
        XCTAssertEqual(FileSteps.shortcutDigit(at: 0), "1")
        XCTAssertEqual(FileSteps.shortcutDigit(at: 5), "6")
        XCTAssertNil(FileSteps.shortcutDigit(at: 6))
    }

    /// With nothing open there is no switch and no pop-up; with a spectrum image alone, neither (one technique, one step).
    @MainActor func testNothingOpenShowsNoSwitch() {
        let state = AppState()
        XCTAssertTrue(state.fileSteps.isEmpty)
        XCTAssertTrue(state.fileTechniques.isEmpty)
        state.edx.bind(DemoDocuments.edx())
        XCTAssertTrue(state.fileSteps.isEmpty)
        XCTAssertTrue(state.fileTechniques.isEmpty)
    }

    /// The window has no sidebar, the toolbar has the switch, and the menu's keys are the steps'.
    func testTheWindowHasNoSidebarAndTheToolbarHasTheSteps() throws {
        let view = try squeezed("EMStudio/UI/ContentView.swift")
        XCTAssertFalse(view.contains("sidebar: {"), "no sidebar column")
        XCTAssertTrue(view.contains("ShellToolbar( steps: { FileStepsSwitch() },"))
        let app = try squeezed("EMStudio/App/EMStudioApp.swift")
        XCTAssertTrue(app.contains("Button(\"Go to \\(step.title)\") { appState?.stepRoute.wrappedValue = step.id }"))
        XCTAssertTrue(app.contains(".keyboardShortcut(FileSteps.shortcutDigit(at: index).map { KeyboardShortcut(KeyEquivalent($0), modifiers: .command) })"))
        XCTAssertFalse(app.contains("KeyEquivalent(group.shortcutDigit)"), "the techniques have no keys")
        XCTAssertFalse(app.contains("Show Sidebar"))
        XCTAssertFalse(app.contains("Picker(\"Open Images\""), "no file picker in the Image menu")
    }

    /// Results is a tab of the bottom area in every room but its own. Red before: no such tab.
    func testResultsIsATabOfTheBottomArea() throws {
        let view = try squeezed("EMStudio/UI/WorkspaceView.swift")
        XCTAssertTrue(view.contains("+ imageTabs + diffractionTabs + mapsTabs + resultsTabs,"))
        XCTAssertTrue(view.contains("guard hasDocument, appState.navigation.workspaceArea != .results else { return [] }"))
        XCTAssertEqual(ResultsTab.title, "Results")
        XCTAssertEqual(ResultsTab.paneID, ProcessPaneID("results"))
    }
}
