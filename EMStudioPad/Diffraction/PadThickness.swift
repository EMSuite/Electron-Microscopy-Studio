//
//  PadThickness.swift
//  Role: the Thickness step on iPad: what it asks for, its answer, the discs it found on the pattern, the profile across the diffracted disc
//        with the fitted curve, and the file with both. The measurement and every sentence on it are the Mac's (`CBEDThickness`).
//

import Charts
import DiffractoCore
import FormatoCore
import Foundation
import ImagoCore
import ShellCanvas
import ShellControls
import ShellExport
import ShellInspector
import ShellPad
import SwiftUI
import TEMBase
import TEMCore
import TEMSession

extension PadPatternPage {
    /// What Measure Thickness waits for; nil when it can run.
    var thicknessNeed: PadIndexNeed? {
        guard case .failure(let refusal) = item.thicknessInputs else { return nil }
        switch refusal {
        case .noPhase: return .phase
        case .noScale: return analysis.centre == nil ? .centre : .scale
        case .noVoltage: return .voltage
        case .noDisc: return .crystal(refusal.sentence)
        case .kit(let why): return .crystal(why)
        }
    }

    /// The answer for the pattern as it is now: one for another centre, scale, voltage or crystal is none.
    var thicknessOutcome: Result<CBEDThickness.Measurement, CBEDThickness.Refusal>? {
        // Read first: what it was measured for is not observed, so a view that stopped there would never hear of an answer.
        let outcome = item.thickness.outcome
        guard case .success(let inputs) = item.thicknessInputs, item.thickness.isCurrent(inputs) else { return nil }
        return outcome
    }

    var thicknessMeasured: CBEDThickness.Measurement? { try? thicknessOutcome?.get() }

    func measureThickness() {
        goOn()
        DiffractionThicknessSection.measure(item)
    }

    var thicknessSentence: PadSentence {
        if item.thickness.isMeasuring { return PadSentence(.working(nil), "Measuring the thickness\u{2026}") }
        if let refusal { return PadSentence(.check, refusal.title, detail: refusal.reason.asSentence) }
        switch thicknessNeed {
        case .centre: return PadSentence(.empty, "No centre yet", detail: "The discs are found from the direct beam.")
        case .scale: return PadSentence(.empty, "The pattern has no scale", detail: "The discs are found at the crystal\u{2019}s spacings: calibrate the pattern first.")
        case .voltage: return PadSentence(.empty, "The file names no voltage", detail: "The extinction distance depends on it.")
        case .phase: return PadSentence(.empty, "Choose the crystal", detail: "Its atoms give the extinction distance: a phase of My Phases. A standard only calibrates.")
        case .crystal(let why): return PadSentence(.check, "Not measured", detail: why.asSentence)
        case nil: break
        }
        switch thicknessOutcome {
        case .success(let measured): return PadThicknessWords.answer(measured)
        case .failure(let refusal): return PadSentence(.check, "No thickness measured", detail: refusal.sentence.asSentence)
        case nil: return PadSentence(.empty, "Ready to measure the thickness", detail: "Needs a two-beam CBED pattern: one strong reflection, its disc crossed by fringes.")
        }
    }
}

nonisolated enum PadThicknessWords {
    /// The Mac's sentence in two: the thickness in bold, how it was found under it.
    static func answer(_ measured: CBEDThickness.Measurement) -> PadSentence {
        let isDoubtful = measured.verdict != "found" || measured.windowEdgeWarning != nil
        if measured.fit.isAmbiguous {
            let words = PadTiltWords.parts(measured.sentence, at: ": ")
            return PadSentence(.check, words.title, detail: words.detail)
        }
        let words = PadTiltWords.parts(measured.sentence, at: " (")
        var detail = words.detail
        if let closing = detail?.range(of: ")") { detail?.removeSubrange(closing) }
        return PadSentence(isDoubtful ? .check : .result, words.title, detail: detail)
    }

    static func nanometres(_ angstroms: Double) -> String { "\(UnitDisplay.number(angstroms / 10, digits: 3)) nm" }

    /// The numbers beside the profile. A thickness that is not to be trusted is never listed as one.
    static func facts(_ measured: CBEDThickness.Measurement) -> [(name: String, value: String)] {
        let fit = measured.fit
        var facts: [(String, String)] = []
        if let second = fit.secondCandidate {
            facts.append(("Thickness", "\(nanometres(fit.thickness)) or \(nanometres(second.thickness))"))
        } else if !measured.isPoor {
            facts.append(("Thickness", nanometres(fit.thickness)))
        }
        if measured.verdict == "found", let line = fit.fringeLine { facts.append(("From the fringe line", nanometres(line.thickness))) }
        return facts + [("Reflection", "\(measured.phase) \(ZoneAxisText.label(measured.discs.hkl))"),
                        ("Extinction distance", nanometres(fit.extinctionDistance)),
                        ("Its two-beam value", nanometres(fit.twoBeamExtinctionDistance)),
                        ("Residual", "\(UnitDisplay.number(fit.residual * 100, digits: 2)) % of the peak")]
    }
}

struct PadThicknessSettings: View {
    let room: PadImages
    let page: PadPatternPage
    let phases: PadPhaseSheets

    var body: some View {
        InspectorSection("Phase") {
            PadIndexPhaseRows(page: page, phases: phases, standardNote: "The thickness needs the crystal\u{2019}s atoms: choose its phase.")
        }
        InspectorSection("Microscope") { PadPatternVoltageRow(page: page) }.id(PadIndexSettings.voltageID)
        PadContrastSection(presentation: page.view.presentation)
        PadPatternFileSection(room: room, page: page)
    }
}

/// The two discs, and the line across the diffracted one with the minima the fit found, numbered as in the chart.
struct PadThicknessMarks: View {
    let page: PadPatternPage
    let geometry: CanvasGeometry

    var body: some View {
        if let measured = page.thicknessMeasured {
            let discs = measured.discs, between = discs.diffracted - discs.transmitted
            let along = between / (between * between).sum().squareRoot(), across = SIMD2(-along.y, along.x)
            Canvas { ctx, _ in
                let radius = discs.radius * geometry.pointsPerPixel
                for centre in [discs.transmitted, discs.diffracted] {
                    let at = point(centre)
                    ctx.strokeOnPicture(Path(ellipseIn: CGRect(x: at.x - radius, y: at.y - radius, width: 2 * radius, height: 2 * radius)), with: .cyan)
                }
                if let first = discs.offsets.first, let last = discs.offsets.last {
                    ctx.strokeOnPicture(Path { path in
                        path.move(to: point(discs.diffracted + first * along))
                        path.addLine(to: point(discs.diffracted + last * along))
                    }, with: .cyan)
                }
                let tick = 6 / max(geometry.pointsPerPixel, .leastNonzeroMagnitude)
                for minimum in measured.minima {
                    let at = discs.diffracted + minimum.offset * along
                    ctx.strokeOnPicture(Path { path in
                        path.move(to: point(at - tick * across))
                        path.addLine(to: point(at + tick * across))
                    }, with: .cyan)
                }
            }
            .pictureMarks()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    /// The kit counts (row, column).
    private func point(_ p: SIMD2<Double>) -> CGPoint { geometry.point(ofPixel: PictureCorner.canvasPoint(ImagePoint(x: p.y, y: p.x))) }
}

struct PadThicknessResults: View {
    let page: PadPatternPage
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.horizontalSizeClass) private var width

    var body: some View {
        if let measured = page.thicknessMeasured {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    let isNarrow = textSize.isAccessibilitySize || width == .compact
                    let layout = isNarrow ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16)) : AnyLayout(HStackLayout(alignment: .top, spacing: 28))
                    layout {
                        PadThicknessChart(measured: measured).frame(minWidth: 240, maxWidth: .infinity)
                        facts(measured).frame(maxWidth: isNarrow ? .infinity : 300, alignment: .leading)
                    }
                    Text(measured.methodLine(locale: UnitDisplay.reader)).foregroundStyle(.padSecondary)
                }
                .padding(.horizontal, 8)
            }
            .font(.subheadline.monospacedDigit())
        }
    }

    private func facts(_ measured: CBEDThickness.Measurement) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(PadThicknessWords.facts(measured), id: \.name) { fact in
                let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 12))
                layout {
                    Text(fact.name).foregroundStyle(.padSecondary)
                    if !textSize.isAccessibilitySize { Spacer(minLength: 0) }
                    Text(fact.value).fontWeight(.semibold)
                }
                .accessibilityElement(children: .combine)
            }
            if let line = measured.unreliableThicknessLine { Text(line).foregroundStyle(.padSecondary) }
        }
    }
}

/// The measured profile as points, the fitted curve as a line, and the minima the fit found with their order.
private struct PadThicknessChart: View {
    let measured: CBEDThickness.Measurement
    @ScaledMetric(relativeTo: .subheadline) private var height = 170.0

    private struct Sample: Identifiable {
        let id: Int
        let offset, measured, fitted: Double
    }

    var body: some View {
        let discs = measured.discs, fitted = measured.fittedCurve
        let samples = discs.offsets.indices.map { Sample(id: $0, offset: discs.offsets[$0], measured: discs.intensities[$0], fitted: fitted[$0]) }
        let minima = measured.minima.enumerated().map { (id: $0.offset, order: $0.element.order, offset: $0.element.offset) }
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 16) {
                Text("Intensity").foregroundStyle(.padSecondary)
                Spacer(minLength: 0)
                Label { Text("Measured") } icon: { Image(systemName: "circle.fill").font(.system(size: 6)).foregroundStyle(.blue) }
                Label { Text("Fit") } icon: { LegendLine(colour: .primary) }
            }
            .accessibilityHidden(true)
            Chart {
                ForEach(minima, id: \.id) { minimum in
                    RuleMark(x: .value("Offset", minimum.offset))
                        .foregroundStyle(.secondary)
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        .annotation(position: .top, spacing: 2) { Text("\(minimum.order)").font(.caption).foregroundStyle(.padSecondary) }
                }
                ForEach(samples) { PointMark(x: .value("Offset", $0.offset), y: .value("Intensity", $0.measured)).symbolSize(14).foregroundStyle(.blue) }
                ForEach(samples) { LineMark(x: .value("Offset", $0.offset), y: .value("Intensity", $0.fitted)).foregroundStyle(Color.primary) }
            }
            .chartYScale(domain: .automatic(includesZero: false))
            .chartXAxis {
                AxisMarks { value in
                    AxisTick()
                    AxisValueLabel { if let number = value.as(Double.self) { Text(UnitDisplay.number(number)).foregroundStyle(.padSecondary) } }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine()
                    AxisValueLabel { if let number = value.as(Double.self) { Text(UnitDisplay.number(number)).foregroundStyle(.padSecondary) } }
                }
            }
            .frame(height: height)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Profile across the diffracted disc")
            .accessibilityValue("\(samples.count) samples, \(minima.count) fitted minima; \(measured.verdict)")
            .accessibilityIdentifier("pad.pattern.thickness.chart")
            Text("Along g from the disc\u{2019}s centre (px)").foregroundStyle(.padSecondary).frame(maxWidth: .infinity).accessibilityHidden(true)
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }
}

/// The measurement as a file: the Mac app has none for it. The numbers are written exactly, as in the room's other tables.
nonisolated enum PadThicknessExport {
    static func baseName(of imageFileName: String) -> String { (imageFileName as NSString).deletingPathExtension + " thickness" }

    static func csv(_ measured: CBEDThickness.Measurement) -> String {
        func g(_ v: Double) -> String { CSVText.number(v) }
        let fit = measured.fit, discs = measured.discs, fitted = measured.fittedCurve
        var lines = ["# \(AppName.writer) two-beam CBED thickness",
                     "# phase: \(CSVText.headerValue(measured.phase)); reflection \(discs.hkl.h) \(discs.hkl.k) \(discs.hkl.l); \(g(measured.volts)) V",
                     "# verdict: \(measured.verdict)",
                     "# thickness: \(g(fit.thickness / 10)) nm" + (fit.secondCandidate.map { " or \(g($0.thickness / 10)) nm" } ?? ""),
                     "# extinction distance: \(g(fit.extinctionDistance / 10)) nm (two-beam value \(g(fit.twoBeamExtinctionDistance / 10)) nm)"
                        + (fit.extinctionDistanceAtWindowEdge ? ", at the edge of its window" : ""),
                     "# residual: \(g(fit.residual)) of the peak"]
        if let line = fit.fringeLine { lines.append("# fringe line: \(g(line.thickness / 10)) nm") }
        lines.append("# discs (row, column) px: transmitted \(g(discs.transmitted.x)) \(g(discs.transmitted.y)); diffracted \(g(discs.diffracted.x)) \(g(discs.diffracted.y)); radius \(g(discs.radius))")
        lines.append("offset_px,intensity,fitted")
        for index in discs.offsets.indices { lines.append([discs.offsets[index], discs.intensities[index], fitted[index]].map(g).joined(separator: ",")) }
        return lines.joined(separator: "\n") + "\n"
    }

    static func record(app: MethodsRecord.Software, source: MethodsRecord.Source, measured: CBEDThickness.Measurement) -> MethodsRecord {
        typealias Quantity = MethodsRecord.Quantity
        let step = MethodsRecord.Step(name: "Two-beam CBED thickness", method: measured.methodLine(),
                                      settings: [Quantity(name: "beam (V)", value: .number(measured.volts)), Quantity(name: "phase", value: .text(measured.phase))])
        // Two that fit alike are both named: neither is the thickness.
        let fit = measured.fit
        let thickness = fit.secondCandidate.map {
            [Quantity(name: "thickness, first candidate (nm)", value: .number(fit.thickness / 10)), Quantity(name: "thickness, second candidate (nm)", value: .number($0.thickness / 10))]
        } ?? [Quantity(name: "thickness (nm)", value: .number(fit.thickness / 10))]
        return MethodsRecord(app: app, room: "diffraction", exportKind: "thickness-csv", kits: ExportMethods.kits, references: [], sources: [source], steps: [step],
                             results: thickness + [Quantity(name: "verdict", value: .text(measured.verdict))],
                             drawn: [])
    }
}
