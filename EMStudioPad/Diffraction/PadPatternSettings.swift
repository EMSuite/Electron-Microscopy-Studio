//
//  PadPatternSettings.swift
//  Role: the Diffraction room's settings on iPad, in inspector rows: the scale and the calibration with a standard, the centre, the contrast
//        and the file. Every value is the shared analysis's; nothing here computes one.
//

import ShellInspector
import ShellUndo
import SwiftUI
import TEMBase
import TEMCore
import TEMSession

struct PadPatternSettings: View {
    let room: PadImages
    let page: PadPatternPage
    static let standardID = "Standard"

    var body: some View {
        // The calibration has the panel's top while it is open.
        if page.isCalibrating {
            InspectorSection("Calibrate with a Standard") { PadStandardRows(page: page) }.id(Self.standardID)
        } else {
            InspectorSection("Scale") { PadPatternScaleRows(page: page) }
        }
        InspectorSection("Ring") { PadRingRows(page: page) }
        InspectorSection("Centre") { PadCentreRows(page: page) }
        PadContrastSection(presentation: page.view.presentation)
        PadPatternFileSection(room: room, page: page)
    }
}

struct PadPatternFileSection: View {
    let room: PadImages
    let page: PadPatternPage

    var body: some View {
        InspectorSection("File") {
            InspectorSwitchRow("Logarithmic", isOn: Bindable(page.view).useLog)
            PadFrameRow(room: room, item: page.item)
            if !page.otherFrames.isEmpty {
                InspectorWarning("Rings or spots in the table were measured on frame \(page.otherFrames.map(String.init).formatted(.list(type: .and))).")
            }
            ForEach(page.image?.notes ?? [], id: \.self) { InspectorNote($0) }
            PadKindRow(room: room, item: page.item)
            InspectorActionRow {
                if page.rows.count > 1 {
                    Button("Delete All Rings and Spots", role: .destructive) { page.removeAll() }
                        .accessibilityIdentifier("pad.pattern.deleteAll")
                }
                PadCloseButton(room: room, item: page.item)
            }
        }
    }
}

/// The scale, where it comes from, and the ways to set it.
private struct PadPatternScaleRows: View {
    let page: PadPatternPage

    var body: some View {
        let analysis = page.analysis
        if let calibration = page.calibration {
            InspectorValueRow("Pixel size", PadPatternFormat.scale(calibration.deltaQ))
            InspectorValueRow("Source", calibration.sourceText.uppercasedFirst)
        } else {
            InspectorNote("The file has no scale. Calibrate with a standard, or type the size of a pixel.")
        }
        if let image = page.image {
            if let percent = analysis.fitVersusFilePercent(for: image) {
                InspectorNote("The fitted scale is \(percent > 0 ? "+" : "")\(UnitDisplay.fixed(percent, places: 2)) % from the file\u{2019}s.")
            }
            if analysis.fileDeltaQ(image) == nil, !analysis.ringCalibrationExists {
                InspectorRow("Pixel size") {
                    OptionalNumericField(title: "Pixel size", value: analysis.typedDeltaQ,
                                         format: FloatingPointFormatStyle<Double>.number.grouping(.never).precision(.fractionLength(0...6)), unit: "Å⁻¹") { page.setPixelSize($0) }
                    .keyboardType(.decimalPad)
                    .accessibilityIdentifier("pad.pattern.scale.typed")
                }
            }
        }
        InspectorActionRow {
            Button("Calibrate with a Standard\u{2026}") { page.beginCalibrating() }
                .accessibilityIdentifier("pad.pattern.calibrate")
            if analysis.typedDeltaQ != nil, !analysis.ringCalibrationExists {
                Button("Remove Pixel Size") { page.set(.changeDeltaQ) { $0.typedDeltaQ = nil } }
                    .accessibilityIdentifier("pad.pattern.scale.remove")
            }
            if analysis.ringCalibrationExists {
                Button("Remove Calibration") { page.set(.clearCalibration) { $0.clearCalibration() } }
                    .accessibilityIdentifier("pad.pattern.calibration.clear")
            }
        }
    }
}

/// The standard and its ring. The button that calibrates is the bottom line's.
private struct PadStandardRows: View {
    let page: PadPatternPage

    var body: some View {
        let analysis = page.analysis, families = analysis.standardFamilies()
        InspectorRow("Standard") {
            Picker("Standard", selection: Binding(get: { analysis.standard.name }, set: { name in
                guard let standard = StandardCrystals.named(name) else { return }
                page.set(.changeStandard) { $0.setStandard(standard) }
            })) {
                ForEach(StandardCrystals.all, id: \.name) { Text($0.name).tag($0.name) }
            }
            .labelsHidden()
            .fixedSize()
            .disabled(analysis.isFitting)
            .accessibilityIdentifier("pad.pattern.standard")
        }
        InspectorRow("Ring") {
            Picker("Ring", selection: Binding(get: { analysis.familyIndex }, set: { index in page.set(.changeStandardRing) { $0.familyIndex = index } })) {
                ForEach(families.indices, id: \.self) { Text("\(families[$0].name)   \(PadPatternFormat.spacing(families[$0].d))").tag($0) }
            }
            .labelsHidden()
            .fixedSize()
            .disabled(analysis.isFitting)
            .accessibilityIdentifier("pad.pattern.standardRing")
        }
        InspectorActionRow {
            Button("Cancel") { page.cancelCalibrating() }
                .accessibilityIdentifier("pad.pattern.calibrate.cancel")
        }
    }
}

/// The ring in hand without a finger on the picture, and how far a fit looks for the real one.
private struct PadRingRows: View {
    let page: PadPatternPage

    var body: some View {
        let annulus = page.ring.annulus
        AdjustmentSlider("Radius", value: Binding(get: { page.ring.radius }, set: { page.setRadius($0) }),
                         in: 2...max(page.ring.radius, hypot(page.size.width, page.size.height) / 2), step: 0.5,
                         format: .number.precision(.fractionLength(1)), unit: "px")
        AdjustmentSlider("Search",
                         value: Binding(get: { (annulus.outer - annulus.inner) / 2 }, set: { page.setReach($0) }),
                         in: 2...max(20, (page.ring.radius / 2).rounded()), step: 0.5, format: .number.precision(.fractionLength(1)), unit: "px")
        InspectorNote("A fit looks for the real ring this far to each side of the yellow one.")
    }
}

private struct PadCentreRows: View {
    let page: PadPatternPage

    var body: some View {
        let analysis = page.analysis
        if let centre = analysis.centre {
            InspectorRow("Row") {
                OptionalNumericField(title: "Centre row", value: centre.row, format: Self.format, unit: "px") { page.setCentre(row: $0, column: centre.column) }
                    .keyboardType(.decimalPad)
                    .accessibilityIdentifier("pad.pattern.centre.row")
            }
            InspectorRow("Column") {
                OptionalNumericField(title: "Centre column", value: centre.column, format: Self.format, unit: "px") { page.setCentre(row: centre.row, column: $0) }
                    .keyboardType(.decimalPad)
                    .accessibilityIdentifier("pad.pattern.centre.column")
            }
            InspectorNote(Self.source(centre.source))
            let ring = analysis.rings.first { $0.id == page.view.selection && $0.fit?.fit != nil }
            // Without a button the row would be an empty box.
            if ring != nil || centre.source != .fileCentre {
                InspectorActionRow {
                    if let ring {
                        Button("Use Ring\u{2019}s Centre") { page.set(.useRingsCentre) { $0.useCentre(ofRing: ring.id) } }
                            .accessibilityIdentifier("pad.pattern.centre.useRing")
                    }
                    if centre.source != .fileCentre {
                        Button("Use Image Centre") { page.set(.resetCentre) { $0.useImageCentre() } }
                            .accessibilityIdentifier("pad.pattern.centre.reset")
                    }
                }
            }
        }
    }

    private static let format = FloatingPointFormatStyle<Double>.number.grouping(.never).precision(.fractionLength(1))

    private static func source(_ source: DiffractionCentre.Source) -> String {
        switch source {
        case .fileCentre: "The middle of the image. Drag the ring\u{2019}s centre onto the beam."
        case .typed: "Set by hand."
        case .ring: "Taken from a fitted ring."
        case .beam: "The direct beam, found when the pattern opened."
        case .spots: "Refined on opposite spots."
        }
    }
}
