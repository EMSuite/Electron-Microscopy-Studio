//
//  FilePanels.swift
//  Role: the system's save and open panels, driven as a person drives them: ⇧⌘G and the folder's path, the name typed in the name
//        field, the panel's own button, and the Replace question. For the journeys that prove a file reaches the disk
//        (SaveExportJourney): the others write with `--export-dir`, which shows no panel.
//
//  The panel of a sandboxed app is drawn by another process (com.apple.appkit.xpc.openAndSavePanelService) inside a sheet of the app's
//  window. WRITTEN ON LINUX, FROM APPKIT'S BEHAVIOUR AS PUBLISHED, AND NOT SEEN ON A MAC. What it takes for granted:
//    1. The panel's elements are in the app's own accessibility tree (THE RISKIEST: an answer on Apple's forum finds them there, thread
//       63275; a question of macOS 12 did not, thread 695333, and went by the keys alone).
//    2. Their identifiers are the ones other Mac apps' UI tests use: "saveAsNameTextField" (the name), "OKButton" (Save, Export or
//       Open), "GoToWindow" and "PathTextField" (⇧⌘G and its field). AppKit documents none of them, so each part has a second way to be
//       found: its kind inside a sheet, or its words.
//    3. ⇧⌘G works in the small form of the save panel too; when it brings nothing, the panel is opened out and asked once more.
//    4. Return in the ⇧⌘G field takes the path typed, not a suggestion under it; the path of a file, in the open panel, chooses it.
//    5. The test runner, sandboxed as Xcode signs it, may read (not write) the whole disk.
//  When one of these is wrong the journey fails in `panelFailure`, which writes what IS in the panel into the failure's one line (the
//  job's log shows it) and attaches the whole tree and a screenshot to the result.
//

import Foundation
import XCTest

extension Journey {
    /// The folder the panels are sent to: the system's temporary folder, there on every Mac, which neither the app nor the test runner
    /// owns. Not the runner's own temporary folder and not the app's: both are sandboxed, and macOS asks the person before one app reads
    /// another's container, a question no journey can answer.
    nonisolated static let panelFolder = "/private/tmp"

    // MARK: The panels

    /// The save panel on screen: goes to `panelFolder`, types `name` and presses the panel's button, titled `prompt`. `replacing` says
    /// whether the panel must ask to replace a file of that name; it is answered with Replace, and a question that was not
    /// expected, or one that did not come, fails.
    @MainActor
    func saveInPanel(as name: String, prompt: String, replacing: Bool = false, file: StaticString = #filePath, line: UInt = #line) {
        guard let field = firstThere(nameFields, timeout: 20) else {
            return panelFailure("no save panel with a name field", file: file, line: line)
        }
        goTo(Self.panelFolder + "/", file: file, line: line)
        field.click()
        app.typeKey("a", modifierFlags: .command)
        app.typeText(name)
        // The panel may show the name without its extension.
        let stem = (name as NSString).deletingPathExtension
        guard becomesTrue({ ((field.value as? String) ?? "").hasPrefix(stem) }, timeout: 10) else {
            return panelFailure("the name field reads \"\((field.value as? String) ?? "")\", not \(name)", file: file, line: line)
        }
        press(prompt, replacing: replacing, file: file, line: line)
    }

    /// The save panel on screen, taken as it is offered: the name field must already read `name`, and the panel's button is pressed.
    @MainActor
    func saveInPanel(asOffered name: String, prompt: String, file: StaticString = #filePath, line: UInt = #line) {
        guard let field = firstThere(nameFields, timeout: 20) else {
            return panelFailure("no save panel with a name field", file: file, line: line)
        }
        guard becomesTrue({ (field.value as? String) == name }, timeout: 10) else {
            return panelFailure("the panel offers \"\((field.value as? String) ?? "")\", not \(name)", file: file, line: line)
        }
        press(prompt, replacing: false, file: file, line: line)
    }

    /// The open panel on screen: chooses the file at `path` and presses Open.
    @MainActor
    func openInPanel(_ path: String, file: StaticString = #filePath, line: UInt = #line) {
        guard firstThere(buttons("Open"), timeout: 20) != nil else {
            return panelFailure("no open panel", file: file, line: line)
        }
        goTo(path, file: file, line: line)
        press("Open", replacing: false, file: file, line: line)
    }

    // MARK: Its parts

    @MainActor private var nameFields: [XCUIElement] {
        [app.textFields["saveAsNameTextField"].firstMatch, app.sheets.textFields.firstMatch, app.dialogs.textFields.firstMatch]
    }

    /// The panel's own button. By its words only inside a sheet or a dialog: the window's toolbar has an Export button of its own.
    @MainActor private func buttons(_ prompt: String) -> [XCUIElement] {
        [app.buttons["OKButton"].firstMatch, app.sheets.buttons[prompt].firstMatch, app.dialogs.buttons[prompt].firstMatch]
    }

    /// ⇧⌘G, `path` and Return; ends when the field is gone again.
    @MainActor
    private func goTo(_ path: String, file: StaticString, line: UInt) {
        let fields = [app.textFields["PathTextField"].firstMatch, element("GoToWindow").textFields.firstMatch,
                      app.sheets.sheets.textFields.firstMatch, app.dialogs.sheets.textFields.firstMatch]
        app.typeKey("g", modifierFlags: [.command, .shift])
        var found = firstThere(fields, timeout: 10)
        if found == nil, let more = firstThere([app.sheets.disclosureTriangles.firstMatch, app.dialogs.disclosureTriangles.firstMatch], timeout: 2) {
            more.click()
            app.typeKey("g", modifierFlags: [.command, .shift])
            found = firstThere(fields, timeout: 10)
        }
        guard let field = found else {
            return panelFailure("⇧⌘G brought no field for a path", file: file, line: line)
        }
        app.typeKey("a", modifierFlags: .command)   // it can come back with the last path in it
        app.typeText(path)
        guard becomesTrue({ ((field.value as? String) ?? "").hasPrefix(path) }, timeout: 10) else {
            return panelFailure("the ⇧⌘G field reads \"\((field.value as? String) ?? "")\", not \(path)", file: file, line: line)
        }
        app.typeKey(.return, modifierFlags: [])
        guard field.waitForNonExistence(timeout: 15) else {
            return panelFailure("the ⇧⌘G field stayed after Return on \(path)", file: file, line: line)
        }
    }

    /// Presses the panel's button once it is on, answers the Replace question, and ends when the panel is gone.
    @MainActor
    private func press(_ prompt: String, replacing: Bool, file: StaticString, line: UInt) {
        guard let button = firstThere(buttons(prompt), timeout: 10) else {
            return panelFailure("the panel has no \(prompt) button", file: file, line: line)
        }
        guard becomesTrue({ button.isEnabled }, timeout: 15) else {
            return panelFailure("\(prompt) stayed off in the panel", file: file, line: line)
        }
        button.click()
        let replace = app.buttons["Replace"].firstMatch
        guard becomesTrue({ replace.exists || !button.exists }, timeout: 30) else {
            return panelFailure("the panel stayed after \(prompt)", file: file, line: line)
        }
        let asked = replace.exists
        guard asked == replacing else {
            return panelFailure(asked ? "the panel asked to replace a file that must not be there" : "the panel replaced a file without asking",
                                file: file, line: line)
        }
        if asked {
            replace.click()
            guard button.waitForNonExistence(timeout: 30) else {
                return panelFailure("the panel stayed after Replace", file: file, line: line)
            }
        }
    }

    // MARK: Waiting and failing

    /// The first of `candidates` on screen, in their order, once any of them is; nil when none came.
    @MainActor
    private func firstThere(_ candidates: [XCUIElement], timeout: TimeInterval) -> XCUIElement? {
        _ = becomesTrue({ candidates.contains { $0.exists } }, timeout: timeout)
        return candidates.first { $0.exists }
    }

    /// Whether `check` came true within `timeout`.
    @MainActor
    func becomesTrue(_ check: @escaping () -> Bool, timeout: TimeInterval) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in check() }, object: nil)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }

    /// Fails with what the panel holds, on one line, and keeps the app's tree and a picture of its window.
    @MainActor
    private func panelFailure(_ message: String, file: StaticString, line: UInt) {
        let tree = XCTAttachment(string: app.debugDescription)
        tree.name = "the app's elements when the panel failed"
        tree.lifetime = .keepAlways
        add(tree)
        if app.windows.firstMatch.exists {
            let shot = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
            shot.name = "the panel when it failed"
            shot.lifetime = .keepAlways
            add(shot)
        }
        func names(_ query: XCUIElementQuery) -> String {
            query.allElementsBoundByIndex.prefix(12).map { $0.identifier.isEmpty ? "'\($0.label)'" : $0.identifier }.joined(separator: ", ")
        }
        let held = "\(app.sheets.count) sheets, \(app.dialogs.count) dialogs; in the sheets: fields [\(names(app.sheets.textFields))], "
            + "buttons [\(names(app.sheets.buttons))]; in the dialogs: fields [\(names(app.dialogs.textFields))], "
            + "buttons [\(names(app.dialogs.buttons))]"
        XCTFail("\(message) (\(held.replacingOccurrences(of: "\n", with: " ")))", file: file, line: line)
    }
}
