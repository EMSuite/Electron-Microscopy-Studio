//
//  ImageRoomMeasure.swift
//  Role: the Image room's Measure section (Settings tab, under Display): the list of marks on the open file and, for a
//        selected profile, its width (its chart is the Profile tab under the image, #864). Presentation only: the marks and their profiles are the file's
//        `ImageMeasurements` (TEMSession), the numbers TEMCore's (`ImageMeasurement`, `LineProfile`). The tool is the
//        window's `ImageRoomTools`, chosen in the strip beside the picture (#1346); its words are here. What a mark's value READS as is `MarkFormat` (TEMSession).
//

import ShellControls
import ShellInspector
import ShellLayout
import ImagoCore
import SwiftUI
import Charts
import TEMCore
import TEMSession

// MARK: - The section

/// The marks and the selected profile, for the selected file. The owners come in as parameters, as the Display
/// section's does, so `ImageRoomSettings` is the one place that follows the selected file.
struct ImageRoomMeasureSection: View {
    let session: ImageSession
    let measurements: ImageMeasurements
    /// The selected item, whose session state the tail shows; nil with no file open.
    let item: OpenItem?

    var body: some View {
        InspectorSection("Measure") {
            if measurements.marks.isEmpty {
                InspectorNote("Pick Distance, Angle or Profile beside the picture and draw on it. Each measurement is listed here.")
                    .accessibilityIdentifier("image.measure.empty")
            }
            MeasureMarksList(session: session, measurements: measurements)
            MeasureProfileDetail(session: session, measurements: measurements)
            if let item { ImageRoomSessionTail(item: item) }
        }
    }
}

// MARK: - The tools

extension ImageRoomTools.Tool {
    /// The tool as the strip beside the picture draws it (`pictureTools`, EMSuiteUI) and as the line above the picture names it.
    /// The key is the Image menu's, which answers it; the strip shows it in the tooltip.
    var pictureTool: PictureTool<Self> {
        PictureTool(id: self, title: title, systemImage: systemImage, instruction: instruction,
                    shortcut: KeyboardShortcut(KeyEquivalent(shortcutDigit), modifiers: [.command, .control]),
                    accessibilityIdentifier: "image.tool.\(rawValue)")
    }

    /// What the pointer does with the tool in hand, one line.
    var instruction: String {
        switch self {
        case .pan: "Drag to pan; drag a mark's end to move it."
        case .distance: "Drag from one point to the other."
        case .angle: "Drag the first arm to the vertex, then click the third point."
        case .profile: "Drag a line; the Profile tab under the picture plots it."
        }
    }
}

// MARK: - The marks

/// One row per mark of the file and Remove All (where the marks are kept is the session tail's, `ImageRoomSession.swift`). The list takes the keyboard when
/// clicked: ⌫ removes the selected mark, ⌘C copies its value, ↑ and ↓ move the selection.
///
/// A row is a plain `Button` over a `.quaternary` fill when selected, not a `List(selection:)` (not allowed inside the
/// inspector's `ScrollView`), with the kind's symbol in the accent colour as the selected mark is drawn on the image.
/// Not `.selection`: its use outside a list is not documented; rendered off screen (2026-10-13, no key window) it came
/// out the neutral grey of an inactive selection, and in a key window it would presumably be the accent colour under
/// unchanged text, which a list swaps to white and a plain row does not (not checked on screen). `.quaternary` is the
/// system's own fill, adapts to light, dark and Increase Contrast, and is no custom wash (UI contract rule 3).
private struct MeasureMarksList: View {
    let session: ImageSession
    private var image: CalibratedImage { session.imageOrBlank }
    let measurements: ImageMeasurements
    @FocusState private var hasFocus: Bool
    /// The window's, for Edit > Undo of a removal (#325).
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        // One read of each, here, then values down to the rows (a row that read `selection` itself would register N
        // identical dependencies).
        let marks = measurements.marks
        let selection = measurements.selection
        if !marks.isEmpty {
            VStack(alignment: .leading, spacing: Self.rowSpacing) {
                ForEach(marks) { mark in
                    MeasureMarkRow(mark: mark, x: image.x, y: image.y,
                                   isSelected: mark.id == selection, measurements: measurements, session: session)
                }
            }
            .focusable()
            .focused($hasFocus)
            .simultaneousGesture(TapGesture().onEnded { hasFocus = true })
            .onDeleteCommand {
                if let selection { MarkUndo.remove([selection], in: measurements, session: session, undoManager: undoManager) }
            }
            .onCopyCommand { copyProviders(marks: marks, selection: selection) }
            .onMoveCommand { move($0, marks: marks, selection: selection) }
            InspectorActionRow {
                Button("Remove All") { MarkUndo.remove(marks.map(\.id), in: measurements, session: session, undoManager: undoManager) }
            }
        }
    }

    private static let rowSpacing: CGFloat = 2

    /// The selected mark's value, as the row shows it.
    private func copyProviders(marks: [ImageMark], selection: ImageMark.ID?) -> [NSItemProvider] {
        guard let mark = marks.first(where: { $0.id == selection }) else { return [] }
        return [NSItemProvider(object: MarkFormat.value(mark, x: image.x, y: image.y) as NSString)]
    }

    /// ↑ and ↓ select the previous and the next mark; with none selected, the last and the first.
    private func move(_ direction: MoveCommandDirection, marks: [ImageMark], selection: ImageMark.ID?) {
        guard !marks.isEmpty else { return }
        let current = marks.firstIndex { $0.id == selection }
        switch direction {
        case .up: measurements.selection = marks[current.map { max($0 - 1, 0) } ?? marks.count - 1].id
        case .down: measurements.selection = marks[current.map { min($0 + 1, marks.count - 1) } ?? 0].id
        default: break
        }
    }
}

/// One mark: its kind's symbol, its value, and Remove. Takes values and the owner (a reference, compared by identity),
/// no closures, so a row whose mark, axes and selection did not change is not evaluated again.
private struct MeasureMarkRow: View {
    let mark: ImageMark
    let x: AxisCalibration?
    let y: AxisCalibration?
    let isSelected: Bool
    let measurements: ImageMeasurements
    /// The owner whose image Edit > Undo puts the mark back on (a reference, never the pixels).
    let session: ImageSession
    @Environment(\.undoManager) private var undoManager

    /// The symbols differ in width; a fixed one keeps the values in a column.
    private static let symbolWidth: CGFloat = 18

    var body: some View {
        let spoken = MarkFormat.spoken(mark, x: x, y: y)
        HStack(spacing: 6) {
            Button { measurements.selection = mark.id } label: {
                HStack(spacing: 8) {
                    Image(systemName: symbol)
                        .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                        .frame(width: Self.symbolWidth)
                        .accessibilityHidden(true)
                    Text(MarkFormat.value(mark, x: x, y: y))
                        .monospacedDigit()
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(spoken)
            .accessibilityValue(MarkFormat.value(mark, x: x, y: y))
            .accessibilityIdentifier("image.mark")
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            Button("Remove", systemImage: "xmark") { MarkUndo.remove([mark.id], in: measurements, session: session, undoManager: undoManager) }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Remove")
                .accessibilityLabel("Remove \(spoken)")
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background { RoundedRectangle(cornerRadius: 6).fill(.quaternary).opacity(isSelected ? 1 : 0) }
    }

    /// The tool that draws this kind of mark has the symbol for it.
    private var symbol: String {
        ImageRoomTools.Tool.allCases.first { $0.markKind == mark.kind }?.systemImage ?? "questionmark"
    }
}

// MARK: - The selected profile

/// The selected mark's profile, when it is one: the width it averages over. Its chart is the Profile tab under the image and its CSV
/// in the toolbar's Export (#1349).
private struct MeasureProfileDetail: View {
    @Environment(AppState.self) private var appState
    let session: ImageSession
    private var image: CalibratedImage { session.imageOrBlank }
    let measurements: ImageMeasurements

    var body: some View {
        if let mark = measurements.mark(measurements.selection), mark.kind == .profile, measurements.profiles[mark.id] != nil {
            InspectorRow("Width") {
                HStack(spacing: 8) {
                    Text(verbatim: "\(mark.width) px")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    Stepper("Width", value: width(of: mark), in: 1...ImageMeasurements.maximumWidth)
                        .labelsHidden()
                        .accessibilityValue(RoomAccessibilityText.pixels(Double(mark.width)))
                }
            }
        }
    }

    /// The width, written through the owner, which clamps it and measures the profile again on the file's own pixels.
    private func width(of mark: ImageMark) -> Binding<Int> {
        Binding(get: { mark.width },
                set: {
                    if MarkEdits.setWidth(mark.id, $0, on: image, in: measurements) {
                        SessionPanels.markRefused(nil, .widthChanged, appState: appState)
                    }
                })
    }
}

/// Intensity along the line: position in the shown unit against the raw value (never the display window: no contrast setting reaches a
/// number), in the look every plot has (`plotAxes`). It fills the Profile tab under the image (`ImageTablePane`, #864), the width and height
/// the bottom area's.
struct MeasureProfileChart: View {
    let profile: LineProfile
    let x: AxisCalibration?
    let y: AxisCalibration?

    private struct Sample: Identifiable {
        let id: Int
        /// The unbroken stretch it lies in: a pixel without a value leaves a gap, never a line across it.
        let run: Int
        let position: Double
        let value: Double
    }

    /// The columns a long line is drawn in, the lowest and the highest of each: a line across a picture of 19,000 px looks the same and is
    /// drawn as fast as a short one.
    private static let columns = 1200

    var body: some View {
        if profile.samples.isEmpty {
            Text("This line has no samples.").font(.callout).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            let shown = MarkFormat.chartPositions(profile, x: x, y: y)
            let samples = Self.samples(profile.samples, at: shown.positions)
            // Not from zero: 16-bit counts around 30000 would flatten into a line at the top.
            let values = PlotAxis.fitting("Value", samples.map(\.value), includesZero: false, locale: UnitDisplay.reader)
            Chart {
                ground(samples, base: values.base)
                curve(samples)
            }
            .plotAxes(x: .spanning("Position (\(shown.unit))", shown.positions, locale: UnitDisplay.reader), y: values)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .spokenChart("Line profile", MarkFormat.profileSummary(profile, positions: shown.positions, unit: shown.unit))
        }
    }

    private static func samples(_ values: [Double], at positions: [Double]) -> [Sample] {
        var run = 0, out: [Sample] = []
        for i in MarkFormat.chartedSamples(values, columns: columns) {
            if values[i].isFinite { out.append(Sample(id: i, run: run, position: positions[i], value: values[i])) } else { run += 1 }
        }
        return out
    }

    @ChartContentBuilder private func ground(_ samples: [Sample], base: Double) -> some ChartContent {
        ForEach(samples) { s in
            AreaMark(x: .value("Position", s.position), yStart: .value("Base", base), yEnd: .value("Value", s.value), series: .value("Run", s.run))
                .plotFill()
        }
    }

    @ChartContentBuilder private func curve(_ samples: [Sample]) -> some ChartContent {
        ForEach(samples) { s in
            LineMark(x: .value("Position", s.position), y: .value("Value", s.value), series: .value("Run", s.run)).plotInk(.measured)
        }
    }
}
