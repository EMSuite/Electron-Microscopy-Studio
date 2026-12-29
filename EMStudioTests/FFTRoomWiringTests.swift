// The FFT room's call sites that the pure tests cannot reach: the View menu read from its owner (C13), the radial chart's
// decade labels (C8) and the two spoken units (C14). Each fix of the 2026-10-14 review was right in its pure function while
// reverting the one line that used it left every test green; these go red when that line reverts.
import ShellControls
import ShellInspector
import ShellLayout
import XCTest
import SwiftUI
import AppKit
import TEMCore
import TEMSession
import ImagoFFT
@testable import EMStudio

nonisolated final class FFTRoomWiringTests: XCTestCase {

    // MARK: Fixtures

    /// An owner whose lanes answer at once: the spectrum and the products are stand-ins, a spot is the registered estimator's
    /// answer on `FFTAnalysisTests.plant`'s region A.
    @MainActor private func owner() -> FFTAnalysis {
        FFTAnalysis(compute: FFTCompute(
            spectrum: { _, key in FFTAnalysisTests.fakeSpectrum(key) },
            spot: { _, _, row, col in
                (try? FFTAnalysisTests.measured(row: row, col: col)).map { .measured($0) } ?? .measuring
            },
            maskedInverse: { _, key in FFTMaskedInverseProduct(key: key, canvas: FFTAnalysisTests.fakeCanvas(), imaginaryMax: 0) },
            filter: { _, key in
                FFTFilterProduct(key: key, absf: FFTAnalysisTests.fakeCanvas(), wiener: FFTAnalysisTests.fakeCanvas(), n: 64,
                                 passes: 3, finalDelta: 4.5)
            }))
    }

    /// An owner whose spot lane answers (31, 33) with a refusal and (29, 44) with no peak, and any other click with a measurement.
    @MainActor private func ownerRefusingSomeSpots() -> FFTAnalysis {
        FFTAnalysis(compute: FFTCompute(
            spectrum: { _, key in FFTAnalysisTests.fakeSpectrum(key) },
            spot: { _, _, row, col in
                if row == 31 && col == 33 { return .refused(.nearDC) }
                if row == 29 && col == 44 { return .refused(.noPower) }
                return (try? FFTAnalysisTests.measured(row: row, col: col)).map { .measured($0) } ?? .measuring
            },
            maskedInverse: { _, key in FFTMaskedInverseProduct(key: key, canvas: FFTAnalysisTests.fakeCanvas(), imaginaryMax: 0) },
            filter: { _, key in
                FFTFilterProduct(key: key, absf: FFTAnalysisTests.fakeCanvas(), wiener: FFTAnalysisTests.fakeCanvas(), n: 64,
                                 passes: 3, finalDelta: 4.5)
            }))
    }

    /// The owner with its spectrum shown for region A and one spot measured on it (In Mask, as a new spot is).
    @MainActor private func ownerWithASpot() async throws -> (FFTAnalysis, FFTSpot.ID) {
        let analysis = owner()
        analysis.setRegion(FFTAnalysisTests.regionA, committed: true)
        analysis.show(FFTAnalysisTests.plant(), contentVersion: 1)
        try await waitUntil("the spectrum", seconds: 5) { analysis.isSpectrumCurrent }
        analysis.measureSpot(row: 37, col: 40)
        try await waitUntil("the spot", seconds: 5) { analysis.hasMeasuredSpot }
        return (analysis, try XCTUnwrap(analysis.spots.last).id)
    }

    /// The repo's own source file at `path`, read beside this test file.
    private func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    /// The text of the declaration that begins with `start`, up to the first line that closes it at the top level.
    private func declaration(_ start: String, in text: String) throws -> String {
        let begin = try XCTUnwrap(text.range(of: start), "\(start) is not in the file")
        let end = try XCTUnwrap(text.range(of: "\n}\n", range: begin.upperBound..<text.endIndex), "\(start) is not closed")
        return String(text[begin.lowerBound..<end.upperBound])
    }

    /// `text` with every run of white space one space, so a check reads code, not its layout.
    private func squeezed(_ text: String) -> String { text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }

    // MARK: C13 — the View menu, item by item, read from its owner

    /// The menu the control draws is the owner's state, item by item: each view's title — its reason in brackets when it
    /// cannot be chosen, except the view the pane shows, which keeps its plain name — and whether it can be chosen. The
    /// finding's state is the one that matters: a measured spot taken out of the mask leaves the Masked Inverse "none in
    /// mask" and disabled, not "no spot", and not enabled. Red under (the review's mutants): the selected view carrying its
    /// reason (Mb4); `hasMaskSpot` passed for `hasMeasuredSpot` (Mb5); `hasMeasuredSpot` passed for `hasMaskSpot` (Mb8); a
    /// view enabled with a reason, or disabled without one; and, for the refused and peakless spots (they are In Mask by
    /// default but have no centroid), `entries(for:)` reading "any spot" (`!spots.isEmpty`, E-meas-nonempty) or "any spot In
    /// Mask" (E-mask-inmask) for the owner's flags.
    @MainActor func testTheViewMenuIsTheOwnersStateItemByItem() async throws {
        typealias Entry = FFTPaneFormat.MenuEntry
        let fresh = owner()
        XCTAssertEqual(FFTSourceViewControl.entries(for: fresh), [
            Entry(view: .original, title: "Original", isEnabled: true),
            Entry(view: .region, title: "Region (no transform yet)", isEnabled: false),
            Entry(view: .maskedInverse, title: "Masked Inverse (no spot)", isEnabled: false),
            Entry(view: .absf, title: "ABSF (filter first)", isEnabled: false),
            Entry(view: .wiener, title: "Wiener (filter first)", isEnabled: false),
            Entry(view: .strainXX, title: "Strain εxx (map strain first)", isEnabled: false),
            Entry(view: .strainYY, title: "Strain εyy (map strain first)", isEnabled: false),
            Entry(view: .strainXY, title: "Strain εxy (map strain first)", isEnabled: false),
            Entry(view: .rotation, title: "Rotation (map strain first)", isEnabled: false),
        ], "nothing transformed")

        let refusing = ownerRefusingSomeSpots()
        refusing.setRegion(FFTAnalysisTests.regionA, committed: true)
        refusing.show(FFTAnalysisTests.plant(), contentVersion: 1)
        try await waitUntil("the spectrum", seconds: 5) { refusing.isSpectrumCurrent }
        refusing.measureSpot(row: 31, col: 33)
        refusing.measureSpot(row: 29, col: 44)
        try await waitUntil("both answers", seconds: 5) {
            refusing.spots.count == 2 && refusing.spots.allSatisfy { if case .measuring = $0.outcome { false } else { true } }
        }
        XCTAssertFalse(refusing.hasMeasuredSpot, "a refused and a peakless spot have no centroid")
        XCTAssertEqual(FFTSourceViewControl.entries(for: refusing)[2],
                       Entry(view: .maskedInverse, title: "Masked Inverse (no spot)", isEnabled: false),
                       "only a refused and a peakless spot: no spot is measured, not 'none in mask'")

        let (analysis, spot) = try await ownerWithASpot()
        XCTAssertEqual(FFTSourceViewControl.entries(for: analysis), [
            Entry(view: .original, title: "Original", isEnabled: true),
            Entry(view: .region, title: "Region", isEnabled: true),
            Entry(view: .maskedInverse, title: "Masked Inverse", isEnabled: true),
            Entry(view: .absf, title: "ABSF (filter first)", isEnabled: false),
            Entry(view: .wiener, title: "Wiener (filter first)", isEnabled: false),
            Entry(view: .strainXX, title: "Strain εxx (map strain first)", isEnabled: false),
            Entry(view: .strainYY, title: "Strain εyy (map strain first)", isEnabled: false),
            Entry(view: .strainXY, title: "Strain εxy (map strain first)", isEnabled: false),
            Entry(view: .rotation, title: "Rotation (map strain first)", isEnabled: false),
        ], "a spot in the mask")

        analysis.setInMask(spot, false)
        XCTAssertTrue(analysis.hasMeasuredSpot)
        XCTAssertFalse(analysis.hasMaskSpot)
        XCTAssertEqual(FFTSourceViewControl.entries(for: analysis)[2],
                       Entry(view: .maskedInverse, title: "Masked Inverse (none in mask)", isEnabled: false),
                       "the finding's state: measured, taken out of the mask")

        analysis.setSourceView(.maskedInverse)
        XCTAssertEqual(analysis.sourceView, .maskedInverse)
        XCTAssertEqual(FFTSourceViewControl.entries(for: analysis)[2],
                       Entry(view: .maskedInverse, title: "Masked Inverse", isEnabled: false),
                       "the view shown is the face: its plain name, the pane says why")

        analysis.setSourceView(.original)
        analysis.runFilter()
        try await waitUntil("the filter", seconds: 5) { analysis.filtered != nil }
        let filtered = FFTSourceViewControl.entries(for: analysis)
        XCTAssertEqual(filtered.map(\.view), FFTAnalysis.SourceView.allCases)
        XCTAssertEqual(filtered[3], Entry(view: .absf, title: "ABSF", isEnabled: true))
        XCTAssertEqual(filtered[4], Entry(view: .wiener, title: "Wiener", isEnabled: true))
        for entry in filtered where entry.view != analysis.sourceView {
            XCTAssertEqual(entry.isEnabled, !entry.title.contains("("), "\(entry.title): a reason exactly when disabled")
        }
    }

    /// The real control, hosted in its inspector row (#629: it left the pane header), shows the plain name of the view the pane
    /// shows on its face and stays inside the narrowest inspector's row, in each state where that view has a reason (a filter's view never does: the owner leaves it when its result
    /// goes); and its items are the entries, each disabled as its entry says.
    /// (A hosted menu has no items until it opens, and the host no accessibility tree, so the items' wiring is read from the
    /// source; the drive reads the menu itself.) Red under: the control drawing its own titles; the face carrying a reason.
    @MainActor func testTheViewMenusFaceIsThePlainNameOfTheViewShown() async throws {
        // The narrowest inspector less its content padding on both sides: the row the control lives in.
        let rowWidth = Double(LayoutPolicy.inspectorWidth.min) - 2 * 16
        func hosted(_ analysis: FFTAnalysis) -> NSView {
            let host = NSHostingView(rootView: InspectorRow("View") { FFTSourceViewControl(analysis: analysis) }
                .frame(width: rowWidth))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: rowWidth, height: 60), styleMask: [.borderless],
                                  backing: .buffered, defer: true)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            return host
        }
        func popUp(in view: NSView) -> NSPopUpButton? {
            (view as? NSPopUpButton) ?? view.subviews.lazy.compactMap { popUp(in: $0) }.first
        }
        func face(_ analysis: FFTAnalysis) throws -> (title: String, width: Double) {
            let host = hosted(analysis)
            let button = try XCTUnwrap(popUp(in: host), "the control draws a pop-up button")
            // How far the pop-up reaches from the row's leading edge: inside the row, or the row overflows the inspector.
            return (button.title, Double(button.convert(button.bounds, to: host).maxX))
        }
        // macOS 27 draws SwiftUI's menu Picker itself, with no NSPopUpButton to read (the org's Mac runner on a pull request,
        // tools/unit-skips.allow). macOS 26, where main and the nightly run, still backs it with one, and there a missing
        // pop-up fails below.
        if ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27, popUp(in: hosted(owner())) == nil {
            throw XCTSkip("macOS 27 draws the menu Picker without an NSPopUpButton; macos-26 reads the face (#959)")
        }
        let fresh = owner()
        fresh.setSourceView(.maskedInverse)
        XCTAssertEqual(try face(fresh).title, "Masked Inverse", "selected with no spot")
        XCTAssertLessThanOrEqual(try face(fresh).width, rowWidth)
        fresh.setSourceView(.region)
        XCTAssertEqual(try face(fresh).title, "Region", "selected with no transform")

        let (analysis, spot) = try await ownerWithASpot()
        analysis.setInMask(spot, false)
        analysis.setSourceView(.maskedInverse)
        let shown = try face(analysis)
        XCTAssertEqual(shown.title, "Masked Inverse", "the finding's state, selected")
        XCTAssertLessThanOrEqual(shown.width, rowWidth, "\(shown.width) pt")
        analysis.setSourceView(.original)
        XCTAssertEqual(try face(analysis).title, "Original")

        let control = squeezed(try declaration("struct FFTSourceViewControl: View {", in: source("EMStudio/UI/FFTSourceImagePane.swift")))
        XCTAssertTrue(control.contains("ForEach(Self.entries(for: analysis), id: \\.view) { entry in"), "the items are the entries")
        XCTAssertTrue(control.contains("ViewThatFits(in: .horizontal) { picker.fixedSize() picker }"), "it gives way in a narrow inspector")
        XCTAssertTrue(control.contains("Text(entry.title).tag(entry.view).disabled(!entry.isEnabled)"),
                      "each item shows its entry's title and is disabled exactly when its entry is")
    }

    /// The words under a view whose product is not there yet are the owner's state, read by the pane's own call: the Masked
    /// Inverse waits by cause — nothing measured (a refused or peakless spot counts for nothing), measured spots none In
    /// Mask, a spot In Mask — and the pane's `missing(_:)` is the one `missingWords(for:view:)` the test reads. Red under
    /// (the review's mutants): the pane passing `hasMaskSpot` for `hasMeasuredSpot` (M-pane-mask), the reverse (M-pane-meas),
    /// or a constant (M-pane-false); `missingWords` reading "any spot" for `hasMeasuredSpot` (E-meas-nonempty); the pane
    /// calling `FFTPaneFormat.missing` itself, not `missingWords` (M-pane-bypass).
    @MainActor func testThePanesMissingWordsAreTheOwnersState() async throws {
        func words(_ analysis: FFTAnalysis) -> String {
            let w = FFTSourceImagePane.missingWords(for: analysis, view: .maskedInverse)
            return "\(w.title) | \(w.detail)"
        }
        let none = "No masked inverse yet | Click a spot in the transform, then keep it in the mask."
        XCTAssertEqual(words(owner()), none, "nothing measured")

        let refusing = ownerRefusingSomeSpots()
        refusing.setRegion(FFTAnalysisTests.regionA, committed: true)
        refusing.show(FFTAnalysisTests.plant(), contentVersion: 1)
        try await waitUntil("the spectrum", seconds: 5) { refusing.isSpectrumCurrent }
        refusing.measureSpot(row: 31, col: 33)
        refusing.measureSpot(row: 29, col: 44)
        try await waitUntil("both answers", seconds: 5) {
            refusing.spots.count == 2 && refusing.spots.allSatisfy { if case .measuring = $0.outcome { false } else { true } }
        }
        XCTAssertEqual(words(refusing), none, "only a refused and a peakless spot: still nothing measured")

        let (analysis, spot) = try await ownerWithASpot()
        XCTAssertEqual(words(analysis), "Computing the masked inverse… | ", "a measured spot In Mask")
        analysis.setInMask(spot, false)
        XCTAssertEqual(words(analysis), "No masked inverse yet | Tick a spot's checkbox in the Spots section to put it in the mask.",
                       "measured, none In Mask: the words name the checkbox the Spots section draws")
        XCTAssertEqual(FFTSourceImagePane.missingWords(for: analysis, view: .absf).title, "No filtered image yet")

        let pane = squeezed(try source("EMStudio/UI/FFTSourceImagePane.swift"))
        XCTAssertTrue(pane.contains("let words = Self.missingWords(for: analysis, view: view)"), "the pane draws the words the test reads")
        XCTAssertFalse(pane.replacingOccurrences(of: "return FFTPaneFormat.missing(view, isWorking: working,", with: "")
            .contains("FFTPaneFormat.missing("), "and calls FFTPaneFormat.missing nowhere else")
    }

    // MARK: C14 — the spoken units at their call sites

    /// Each Region field is titled with its spoken title ("Left in pixels") and nothing else speaks for it, so the kit's field
    /// names the unit once, in words; the row beside it shows the plain title and the field shows its unit "px"; and the
    /// inspector draws the Region fields through this row alone. (A hosted SwiftUI field exposes no accessibility tree to
    /// read, so the row's source is read; the drive hears it.) Red under (the review's mutants): the field titled with the
    /// row's title — "Left, px", the finding's defect (W1, Z3); the inspector drawing its own field and leaving the row unused
    /// (X1); an `accessibilityLabel` over the spoken title (X2, X5); the row combined into one element (X4); the field's
    /// unit changed (X3).
    func testTheRegionFieldsAreTitledWithTheirSpokenTitles() throws {
        let inspector = try source("EMStudio/UI/FFTRoomInspector.swift")
        let declared = try declaration("private struct FFTRegionFieldRow: View {", in: inspector)
        let row = squeezed(declared)
        XCTAssertTrue(row.contains("OptionalNumericField(title: field.spokenTitle,"), "the field speaks the spoken title")
        XCTAssertFalse(row.contains("OptionalNumericField(title: field.title"), "not the row's title")
        XCTAssertTrue(row.contains("InspectorRow(field.title)"), "the row shows the plain title")
        XCTAssertTrue(row.contains("unit: \"px\""), "the field shows its unit, px")
        XCTAssertEqual(row.components(separatedBy: ".accessibility").count - 1, 1, "only the identifier modifies the field: \(row)")
        XCTAssertTrue(row.contains(".accessibilityIdentifier(field.identifier)"))
        let rest = squeezed(inspector.replacingOccurrences(of: declared, with: ""))
        XCTAssertTrue(rest.contains("FFTRegionFieldRow(field: field, value: region.map(field.value(of:)))"),
                      "the inspector draws the Region fields through the row")
        XCTAssertFalse(rest.contains("OptionalNumericField(title: field.title"), "and through no field of its own")
    }

    /// The transform's footer draws `FFTSpectrumBar`, whose body is the spoken bar — `FFTSpectrumLayout.spokenBar` ("Scale
    /// bar, 20 per nanometre") as its one accessibility label over the bar's children ignored — and the shared `ScaleBar`
    /// appears nowhere else in the pane; nothing after the footer hides or relabels it. Red under (the review's mutants): the
    /// footer back to a bare `ScaleBar` ("20 nm⁻¹", the finding's defect: W2, W3, Z1, Z2, Y4, Y6); the bar's body the bare
    /// bar with the spoken one unused (Y1); a second label over the spoken one (Y2, Y5); the footer hidden from
    /// accessibility (Y3).
    func testTheTransformsFooterDrawsTheBarThatSpeaksItsUnit() throws {
        let pane = try source("EMStudio/UI/FFTSpectrumImagePane.swift")
        let declared = try declaration("struct FFTSpectrumBar: View {", in: pane)
        let bar = squeezed(declared)
        XCTAssertTrue(bar.contains("var body: some View { if let spoken = FFTSpectrumLayout.spokenBar(unitsPerPoint: unitsPerPoint, label: label) {"),
                      "the bar's body is the spoken bar")
        XCTAssertTrue(bar.contains(".accessibilityElement(children: .ignore) .accessibilityLabel(spoken) } else {"))
        XCTAssertEqual(bar.components(separatedBy: ".accessibility").count - 1, 2, "one element, one label, nothing over them: \(bar)")
        let rest = squeezed(pane.replacingOccurrences(of: declared, with: ""))
        let spoken = "FFTSpectrumBar(unitsPerPoint: bar.unitsPerPoint, label: bar.label)"
        XCTAssertTrue(rest.contains("PaneFooter { if barCorner == .bottomLeading { \(spoken) } }"), "the footer's bar is the spoken one")
        XCTAssertTrue(rest.contains("identifier: \"fft.spectrum.zoomBadge\") FFTRefusalNote(analysis: analysis) } } if barCorner != .bottomLeading { \(spoken) "
                          + ".padding(PicturePlates.footerMargin) .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: barCorner.alignment) "
                          + ".allowsHitTesting(false) } } .frame(width: box.width, height: box.height)"),
                      "and the one in a top corner; nothing else modifies the footer or it")
        XCTAssertFalse(rest.contains("ScaleBar("), "no bare ScaleBar elsewhere in the pane")
    }

    /// Found in a drive: an interpolated string literal given to a Charts `.value(…)` takes the
    /// LocalizedStringKey overload and traps Charts' layout in ~1 % of fresh processes ("Duplicate keys of type 'HashableText'").
    /// A title with `\(…)` goes through a String variable. Probabilistic, so pinned at the source, not by rendering.
    func testNoChartsValueTitleIsAnInterpolatedLiteral() throws {
        let ui = URL(fileURLWithPath: #filePath).resolvingSymlinksInPath()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("EMStudio/UI")
        let files = try FileManager.default.contentsOfDirectory(at: ui, includingPropertiesForKeys: nil).filter { $0.pathExtension == "swift" }
        let pattern = try NSRegularExpression(pattern: #"\.value\(\s*"[^"\n]*\\\("#)
        var checked = 0
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            guard text.contains("import Charts") else { continue }
            checked += 1
            let code = text.split(separator: "\n", omittingEmptySubsequences: false).filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n")
            let hits = pattern.numberOfMatches(in: code, range: NSRange(code.startIndex..., in: code))
            XCTAssertEqual(hits, 0, "\(file.lastPathComponent): .value(\"…\\(…)…\") in Charts code; use a String variable")
        }
        XCTAssertGreaterThanOrEqual(checked, 2, "the pin found no Charts files: it checks nothing")
    }

    // MARK: The Settings tab's order

    /// Every section once, and Masked Inverse only with a measured spot. Red under: a section dropped, listed twice, or Masked
    /// Inverse shown without a spot.
    func testOrderListsEverySectionOnce() {
        let withSpot = FFTRoomSections.order(hasMeasuredSpot: true)
        XCTAssertEqual(withSpot.count, FFTRoomSections.Section.allCases.count)
        XCTAssertEqual(Set(withSpot), Set(FFTRoomSections.Section.allCases))
        let without = FFTRoomSections.order(hasMeasuredSpot: false)
        XCTAssertEqual(Set(without), Set(FFTRoomSections.Section.allCases).subtracting([.maskedInverse, .strain]))
        XCTAssertEqual(without.count, withSpot.count - 2)
        XCTAssertEqual(withSpot.first, .calibration)
        XCTAssertEqual(withSpot[1], .display, "Display is second (control placement §2)")
        XCTAssertLessThan(try XCTUnwrap(withSpot.firstIndex(of: .spots)), try XCTUnwrap(withSpot.firstIndex(of: .maskedInverse)))
    }

    /// The tab draws the list (`FFTRoomSections.order`, asked with the owner's own `hasMeasuredSpot`), not a hand-written one; each
    /// section is drawn by its own view, the full line; and the Export pull-down row is gone. Red under: a fixed run of
    /// sections, a constant for the predicate, two views swapped, a section drawn by the wrong view.
    func testTheSettingsTabDrawsTheOrderAndHasNoExportSection() throws {
        let squeezed = try Self.squeezedUI("FFTRoomInspector.swift")
        XCTAssertTrue(squeezed.contains("FFTRoomSections.order(hasMeasuredSpot: analysis.hasMeasuredSpot)"), "the tab asks for the order with the real predicate")
        XCTAssertTrue(squeezed.contains("ForEach(sections.filter { !FFTRoomSections.more.contains($0) }, id: \\.self)"), "and iterates its main ones")
        XCTAssertTrue(squeezed.contains("ForEach(sections.filter(FFTRoomSections.more.contains), id: \\.self)"), "and the rest behind More Settings")
        XCTAssertTrue(FFTRoomSections.more.isDisjoint(with: [.region, .spots, .display]), "the step's own sections are always listed")
        XCTAssertFalse(squeezed.contains("FFTExportRow"), "the pull-down row is gone")
        XCTAssertFalse(squeezed.contains("InspectorAdaptiveMenu"), "no pull-down of actions in the inspector")
        let views: [FFTRoomSections.Section: String] = [
            .calibration: "ImageRoomCalibrationSection(session: session)",
            .region: "FFTRegionSection(session: session, analysis: analysis)",
            .spots: "FFTSpotsSection(session: session, analysis: analysis)",
            .radialProfile: "FFTRadialProfileSection(session: session, analysis: analysis)",
            .maskedInverse: "FFTMaskSection(analysis: analysis)",
            .strain: "FFTStrainSection(analysis: analysis)",
            .filters: "FFTFiltersSection(session: session, analysis: analysis)",
            .display: "FFTDisplaySection(analysis: analysis)",
        ]
        XCTAssertEqual(Set(views.keys), Set(FFTRoomSections.Section.allCases), "the table names every section")
        for (section, view) in views {
            XCTAssertTrue(squeezed.contains("case .\(section): \(view) "), "\(section) is drawn by \(view)")
        }
        XCTAssertTrue(try Self.squeezedUI("FFTRoomInspector.swift").contains("if analysis.hasMeasuredSpot { InspectorSection(\"Masked Inverse\")"),
                      "the Masked Inverse section's own guard is the owner's predicate")
    }

    /// The View picker is the Display section's first row and the source pane's header holds no control
    /// (control-placement §1 and §2, #629). Red under: the picker put back in the header, or dropped from the inspector.
    func testTheViewPickerIsTheDisplaySectionsFirstRowNotTheHeaders() throws {
        let inspector = try Self.squeezedUI("FFTRoomInspector.swift")
        XCTAssertTrue(inspector.contains("InspectorSection(\"Display\") { // What the source pane shows, first"), "Display opens with the View row")
        XCTAssertTrue(inspector.contains("InspectorRow(\"View\") { FFTSourceViewControl(analysis: analysis) }"), "the View row draws the picker")
        let pane = try Self.squeezedUI("FFTSourceImagePane.swift")
        // The header is the frame's `CentrePanel`: its controls and readout run from `} controls: {` to the pane's press modifier.
        let panel = try XCTUnwrap(pane.range(of: "CentrePanel(title: FFTPaneFormat.paneName(of: view)) {")).upperBound
        let header = try XCTUnwrap(pane.range(of: "} controls: {", range: panel..<pane.endIndex)).upperBound
        let end = try XCTUnwrap(pane.range(of: ".modifier(FFTPanePress(pane: .source", range: header..<pane.endIndex)).lowerBound
        let body = pane[header..<end]
        XCTAssertFalse(body.contains("FFTSourceViewControl"), "the header holds no picker")
        XCTAssertFalse(body.contains("Picker("), "the header holds no picker")
        XCTAssertTrue(body.contains("FFTFilteringIndicator(analysis: analysis)"), "the header keeps the filtering spinner")
    }

    /// The room's two panes sit in the frame's centre (`WorkspaceCentre`: a divider the person drags, remembered per window, back
    /// to halves on a double click) and each pane's header is the frame's `CentrePanel` (#1094). Red before: the panes were fixed
    /// halves in a bare `HStack` with a `Divider()`, each drawing a header of its own.
    func testThePanesSitInTheFramesCentreAndShareItsPanelHeader() throws {
        let room = try Self.squeezedUI("FFTRoom.swift")
        XCTAssertTrue(room.contains("WorkspaceCentre(storageKey: FFTRoomLayout.centreKey, defaultFraction: FFTRoomLayout.defaultFraction,"),
                      "the room's centre is the shared one")
        XCTAssertTrue(room.contains("{ FFTSourceImagePane(item: item, keyPane: $keyPane) } trailing: { FFTSpectrumImagePane(analysis: item.fft, keyPane: $keyPane) }"),
                      "the image leads, the transform trails")
        XCTAssertFalse(room.contains("HStack(spacing: 0) { FFTSourceImagePane"), "no fixed halves")
        XCTAssertFalse(room.contains("Divider()"), "the divider is the centre's")
        XCTAssertEqual(FFTRoomLayout.centreKey, CentreSplitModel.storageKey(room: "fft"))
        XCTAssertEqual(FFTRoomLayout.defaultFraction, 0.5)

        let source = try Self.squeezedUI("FFTSourceImagePane.swift")
        XCTAssertTrue(source.contains("CentrePanel(title: FFTPaneFormat.paneName(of: view)) {"), "the source pane's header names the picture")
        XCTAssertFalse(source.contains("title: image.fileName"), "the file's name is the tab's and the title's")
        XCTAssertTrue(source.contains("} controls: { FFTFilteringIndicator(analysis: analysis) } readout: { size(layer) } .modifier(FFTPanePress(pane: .source"),
                      "the spinner at the right, the size in the readout")
        let spectrum = try Self.squeezedUI("FFTSpectrumImagePane.swift")
        XCTAssertTrue(spectrum.contains("CentrePanel(title: \"FFT\") {"), "the transform pane's header says FFT")
        XCTAssertTrue(spectrum.contains("} readout: { HStack(spacing: 8) { headerIndicator(isUpdating) subjectText(spectrum.map { FFTPaneFormat.subject(crop: $0.key.crop, width: $0.width, height: $0.height) }) .layoutPriority(1) } } .modifier(FFTPanePress(pane: .spectrum"),
                      "what it is of at the right, Updating… before it")
        for (name, pane) in [("source", source), ("spectrum", spectrum)] {
            XCTAssertFalse(pane.contains(".frame(height: LayoutPolicy.paneHeaderHeight)"), "\(name): no header of its own")
            XCTAssertFalse(pane.contains("VStack(spacing: 6) { header("), "\(name): no header of its own")
        }
    }

    /// A source file of EMStudio/UI with its whitespace squeezed to single spaces (and a trailing space, so a line's end matches).
    static func squeezedUI(_ name: String) throws -> String {
        let ui = URL(fileURLWithPath: #filePath).resolvingSymlinksInPath()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("EMStudio/UI")
        let text = try String(contentsOf: ui.appendingPathComponent(name), encoding: .utf8)
        return text.split(whereSeparator: \.isWhitespace).joined(separator: " ") + " "
    }
}
