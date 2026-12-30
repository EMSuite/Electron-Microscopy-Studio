//
//  ExportSnapshot.swift
//  Role: what an export of an image or a line profile takes from its file when it is asked for, on the Mac and on iPad. Pure functions
//        from the file's own owners (its image, `ImagePresentation`, `ImageMeasurements`) to TEMCore's inputs (`ExportSource`,
//        `ImageExport.Display`, `ImageExport.Mark`, a profile and its ends) and to the words shown: the default names, the message lines,
//        the status lines and the defaults of the options. The app presents, TEMCore renders and writes, and a test pins every rule in
//        this file without a window.
//
//        A snapshot is Sendable values (arrays are copy-on-write, so the canvas is shared, not copied): it is taken
//        when the export is asked for, and the render that follows runs off the main actor on it, whatever the window does
//        meanwhile. The FILE's calibration goes into the source (`ExportSource` states it as the file does); the
//        display-converted one (`MarkFormat.shown`) only names the unit a profile's positions are shown in.
//
//        THE HAND-OVER to TEMCore's writers is one function on each snapshot (`write(to:)`), and the apps only call it:
//        the one place the snapshot's values meet the writer is then a place a unit test can reach (a review: two
//        mutations there, the ends swapped and the shown unit dropped, had passed every gate while it lived in the panel).
//

import Foundation
import ImagoCore
import ShellExport
import ShellMetal
import TEMBase
import TEMCore
import TEMSEM

// MARK: - Values

/// What the Export Image panel's options start as, and whether it offers them all.
package nonisolated struct ExportImageDefaults: Sendable, Equatable {
    /// The Display section's Show Scale Bar of this file.
    package var scaleBar: Bool
    /// On; whether the panel offers it at all is `offersMarks`.
    package var marks: Bool
    /// Marks are offered only when the file has some: an option with nothing behind it is omitted, never dimmed.
    package var offersMarks: Bool

    package init(scaleBar: Bool, marks: Bool, offersMarks: Bool) {
        self.scaleBar = scaleBar
        self.marks = marks
        self.offersMarks = offersMarks
    }
}

/// Everything Export Image… needs, taken when the panel opens.
package nonisolated struct ExportImageSnapshot: Sendable {
    package let source: ExportSource
    package let display: ImageExport.Display
    package let marks: [ImageExport.Mark]
    /// The bare stem the name field starts as (never an extension: the panel's content type supplies it).
    package let defaultName: String
    /// The image's folder, where the panel opens.
    package let directory: URL?
    package let message: String
    package var defaults: ExportImageDefaults
    /// The methods record the PNG carries (#817), its `drawn` set at the write from the options; nil for an image read from no file.
    package var methods: MethodsRecord?
    /// The Atom Columns step's marks, when the export is asked for in that step.
    package var columns: ColumnFigure?

    package init(source: ExportSource, display: ImageExport.Display, marks: [ImageExport.Mark], defaultName: String, directory: URL?, message: String,
                 defaults: ExportImageDefaults, methods: MethodsRecord? = nil) {
        self.source = source
        self.display = display
        self.marks = marks
        self.defaultName = defaultName
        self.directory = directory
        self.message = message
        self.defaults = defaults
        self.methods = methods
    }
}

extension ExportImageSnapshot {
    /// What the panel's OK does: this snapshot's own source, display and marks, drawn as `options` say, with its methods record,
    /// to the chosen file and nothing else. `leaveOutFileNames` names the source "source 1" in the PNG and in its record. The
    /// panel only calls it, so a test that calls it pins the one hand-over from the snapshot to the renderer.
    package nonisolated func write(to url: URL, options: ImageExport.Options, leaveOutFileNames: Bool = false) async throws -> ImageExport.Rendered {
        let named = ExportSnapshot.named(source: source, methods: methods, leaveOutFileNames: leaveOutFileNames)
        var record = named.methods
        record?.drawn = ExportSnapshot.drawn(options: options, hasMarks: !marks.isEmpty, columns: columns)
        return try await ImageExport.export(source: named.source, display: display, marks: marks, columns: columns, options: options, methods: record,
                                            to: url)
    }

    /// Export Figure… as PDF or SVG (#822): the same source, display, marks and record as the PNG, drawn as a vector figure
    /// `width` wide.
    package nonisolated func writeFigure(to url: URL, options: ImageExport.Options, width: FigureStyle.Width, format: FigureExport.Format,
                                 leaveOutFileNames: Bool = false) async throws -> (scene: FigureScene, barLeftOut: Bool) {
        let named = ExportSnapshot.named(source: source, methods: methods, leaveOutFileNames: leaveOutFileNames)
        var record = named.methods
        record?.drawn = ExportSnapshot.drawn(options: options, hasMarks: !marks.isEmpty, columns: columns)
        record?.exportKind = "image-figure-\(format.rawValue)"
        return try await FigureExport.export(source: named.source, display: display, marks: marks, columns: columns, options: options, width: width,
                                             format: format, methods: record, to: url)
    }
}

/// Everything Export Profile… needs, taken when the panel opens.
package nonisolated struct ExportProfileSnapshot: Sendable {
    package let source: ExportSource
    package let profile: LineProfile
    package let start: ImagePoint
    package let end: ImagePoint
    /// The unit and factor the app shows the positions in when that is not the file's own (`ProfileCSV.text`).
    package let shown: (unit: String, factor: Double)?
    package let defaultName: String
    package let directory: URL?
    package let message: String
    /// The methods record the CSV carries (#817); nil for an image read from no file.
    package var methods: MethodsRecord?
}

extension ExportProfileSnapshot {
    /// What the panel's OK does: this snapshot's own profile, ends, source, shown unit and methods record to the chosen file and
    /// nothing else. The panel only calls it, so a test that calls it pins the one hand-over from the snapshot to the writer.
    package nonisolated func write(to url: URL, leaveOutFileNames: Bool = false) async throws {
        let named = ExportSnapshot.named(source: source, methods: methods, leaveOutFileNames: leaveOutFileNames)
        try await ProfileCSV.export(profile, start: start, end: end, source: named.source, shown: shown, methods: named.methods, to: url)
    }
}

/// The selected mark when it is a profile with samples: the one the CSV exports.
package nonisolated struct SelectedProfile: Sendable {
    package let mark: ImageMark
    package let profile: LineProfile
    /// Its place among the file's profile marks (from 1, in the list's order), and how many there are: the default
    /// name tells two profiles of one file apart.
    package let number: Int
    package let count: Int
}

// MARK: - The rules

package enum ExportSnapshot {
    /// The labels in the PNG are not the reader's: a de_DE user still gets "12.43 nm" in a figure.
    package nonisolated static let labelLocale = Locale(identifier: "en_US_POSIX")

    // MARK: Software

    /// "macEM 0.1.0 (1)": the version and build the bundle states. What the export files name as their writer.
    package nonisolated static func softwareName(info: [String: Any]? = Bundle.main.infoDictionary) -> String {
        guard let version = info?["CFBundleShortVersionString"] as? String, !version.isEmpty else { return AppName.writer }
        guard let build = info?["CFBundleVersion"] as? String, !build.isEmpty else { return "\(AppName.writer) \(version)" }
        return "\(AppName.writer) \(version) (\(build))"
    }

    /// The app as a methods record names it: its name and the version and build the bundle states ("2.2.0 (42)").
    package nonisolated static func methodsApp(info: [String: Any]? = Bundle.main.infoDictionary) -> MethodsRecord.Software {
        let version = info?["CFBundleShortVersionString"] as? String ?? ""
        let build = info?["CFBundleVersion"] as? String ?? ""
        let text = build.isEmpty || version.isEmpty ? version : "\(version) (\(build))"
        return MethodsRecord.Software(name: AppName.writer, version: text.isEmpty ? "unknown" : text)
    }

    /// The source and record as written: unchanged, or with the file's name left out of both ("source 1", the save panel's
    /// "Leave out file names").
    package nonisolated static func named(source: ExportSource, methods: MethodsRecord?, leaveOutFileNames: Bool)
        -> (source: ExportSource, methods: MethodsRecord?) {
        guard leaveOutFileNames else { return (source, methods) }
        var source = source
        source.fileName = ExportMethods.anonymousName(0)
        return (source, methods?.withoutFileNames())
    }

    /// What an Image room PNG draws, as its methods record says it: the image as displayed, the scale bar and the marks when drawn.
    package nonisolated static func drawn(options: ImageExport.Options, hasMarks: Bool, columns: ColumnFigure? = nil) -> [String] {
        var drawn = ["the image as displayed (window, gamma and colormap)"]
        if options.scaleBar { drawn.append("a scale bar") }
        if options.marks, let columns { drawn.append(columns.what) }
        if options.marks, hasMarks { drawn.append("the measurement marks") }
        return drawn
    }

    /// The Image room's record of a file's export: nil for an item read from no file (a demo made in memory has no fingerprint).
    package static func imageMethods(of item: OpenItem, image: CalibratedImage, exportKind: String, drawn: [String],
                             software: String) -> MethodsRecord? {
        guard let source = imageSource(of: item, image: image, software: software) else { return nil }
        return withMadeSteps(ExportMethods.imageRecord(app: methodsApp(), exportKind: exportKind, source: source,
                                                       lineage: item.measurements.lineage, drawn: drawn), of: item)
    }

    /// `record` with how the image was made before anything was measured on it: a series' sum, the edits. As it is for a file's.
    package static func withMadeSteps(_ record: MethodsRecord, of item: OpenItem) -> MethodsRecord {
        guard let made = item.made else { return record }
        var record = record
        record.steps.insert(contentsOf: made.steps, at: 0)
        return record
    }

    /// A file's image as a record's source: its name, size, pixel fingerprint and calibrations; nil for a file read from nothing
    /// (a demo in memory).
    package static func imageSource(of item: OpenItem, image: CalibratedImage, software: String) -> MethodsRecord.Source? {
        // An image the app made is of the file it was made from; its steps say how (`withMadeSteps`).
        if let made = item.made { return made.source }
        guard let identity = item.openedIdentity else { return nil }
        return ExportMethods.source(ExportSource(image: image, software: software), byteCount: Int(identity.byteSize),
                                    fingerprint: identity.pixelSHA256, kind: "image")
    }

    // MARK: Tables

    /// `text` (a CSV of the selected file's image) with its methods record inside (#817), the record made from the file's source by
    /// `record`; the text as it was when the image is not the selected file's or the file was read from nothing (a demo in memory).
    package static func embeddingMethods(in text: String, of image: CalibratedImage, openItems: OpenItems, software: String = softwareName(),
                                         record: (MethodsRecord.Software, MethodsRecord.Source) -> MethodsRecord) -> String {
        guard let item = openItems.selected, item.session.image?.fileName == image.fileName,
              let source = imageSource(of: item, image: image, software: software) else {
            return text
        }
        return (try? ExportMethods.embedding(withMadeSteps(record(methodsApp(), source), of: item), inText: text)) ?? text
    }

    /// The Particles section's CSV with its methods record inside (#817).
    package static func particlesCSV(_ report: ParticleReport, image: CalibratedImage, openItems: OpenItems) -> String {
        let text = ParticleFormat.csv(report, scale: ParticleCompute.scale(of: image), fileName: image.fileName)
        return embeddingMethods(in: text, of: image, openItems: openItems) {
            ExportMethods.particleRecord(app: $0, source: $1, settings: report.settings, thresholdValue: report.thresholdValue,
                                         summary: report.summary, databarRows: report.databarRows)
        }
    }

    /// The name Particles CSV offers: "<image name> particles".
    package nonisolated static func particlesName(fileName: String) -> String { (fileName as NSString).deletingPathExtension + " particles" }

    // MARK: Names

    /// The file's name without its extension ("scan" for "scan.dm4", "scan.v2" for "scan.v2.dm4"); "image" for a name
    /// with no stem. Never an extension: the save panel's content type supplies it (mac4DSTEM shipped "scan.png.png" twice).
    package nonisolated static func stem(of fileName: String) -> String {
        let stem = (fileName as NSString).deletingPathExtension
        return stem.isEmpty ? "image" : stem
    }

    package nonisolated static func imageName(fileName: String) -> String { stem(of: fileName) }

    /// "scan-profile" for a file with one profile mark, "scan-profile-2" for the second of several.
    package nonisolated static func profileName(fileName: String, number: Int, count: Int) -> String {
        count > 1 ? "\(stem(of: fileName))-profile-\(number)" : "\(stem(of: fileName))-profile"
    }

    // MARK: Words

    /// The PNG panel's message: the export ignores zoom and pan, so it says what it is (not "as shown", which read as
    /// the zoomed view).
    package nonisolated static func imageMessage(width: Int, height: Int) -> String {
        "Whole image, \(width) × \(height) px, with the contrast and colormap shown."
    }

    /// The CSV panel's message: "51 samples · positions in m, as the file states it · width 3 px". A profile in
    /// pixels states no file unit.
    package nonisolated static func profileMessage(samples: Int, unit: String, isPhysical: Bool, width: Int) -> String {
        let count = samples == 1 ? "1 sample" : "\(samples) samples"
        let positions = isPhysical ? "positions in \(unit), as the file states it" : "positions in \(unit)"
        return "\(count) · \(positions) · width \(width) px"
    }

    /// The infobar while the render and the write run.
    package nonisolated static func exportingLine(name: String) -> String { "Exporting \(name)…" }

    /// The infobar, and the VoiceOver announcement, when the PNG is written. What was left out comes right after the name:
    /// the infobar is one line cut at its tail, and the notice is the part the user needs.
    package nonisolated static func imageDoneLine(name: String, width: Int, height: Int, barLeftOut: Bool) -> String {
        let size = "\(width) × \(height) px"
        return barLeftOut ? "Exported \(name) without the scale bar (the image is too small) — \(size)"
                          : "Exported \(name) — \(size)"
    }

    /// The infobar, and the VoiceOver announcement, when a vector figure is written (#822).
    package nonisolated static func figureDoneLine(name: String, widthMM: Double, barLeftOut: Bool) -> String {
        let width = "\(Int(widthMM.rounded())) mm wide"
        return barLeftOut ? "Exported \(name) without the scale bar (the picture is too small for it) — \(width)" : "Exported \(name) — \(width)"
    }

    /// The infobar, and the VoiceOver announcement, when the CSV is written.
    package nonisolated static func profileDoneLine(name: String, samples: Int) -> String {
        "Exported \(name) — \(samples == 1 ? "1 sample" : "\(samples) samples")"
    }

    // MARK: Options

    /// The options TEMCore draws: marks only when the panel offered them and they were left on.
    package nonisolated static func options(scaleBar: Bool, marks: Bool, offersMarks: Bool) -> ImageExport.Options {
        ImageExport.Options(scaleBar: scaleBar, marks: offersMarks && marks)
    }

    /// A side the PNG cannot have, refused by name before the panel asks for a place (TEMCore refuses it again).
    package nonisolated static func refusal(width: Int, height: Int) -> ExportFile.Failure? {
        width > ImageExport.maximumSide || height > ImageExport.maximumSide
            ? .tooLarge(width: width, height: height) : nil
    }

    /// Export Image…'s and the agent door's refusal of the selected file's image, from its size alone: asked BEFORE the snapshot,
    /// because the snapshot's display values are a full-size Float32 copy for a raw canvas (`CanvasPixels.normalized`), 1.5 GB on
    /// the main actor for the 19433 × 19320 alite TIFF, which TEMCore then refused anyway (#639). nil when it fits or nothing is shown.
    package static func imageRefusal(in openItems: OpenItems) -> ExportFile.Failure? {
        guard let image = openItems.selected?.session.image else { return nil }
        return refusal(width: image.width, height: image.height)
    }

    /// The folder a panel opens in for a file the session read: the file's own, or nil (the system's choice) for a shipped demo,
    /// whose folder is inside the app's bundle (an App Store install cannot be written to, and a write would change the signed
    /// bundle), for a generated demo, whose `/macTEM-demo/` path does not exist, and for an on-disk demo in the temporary folder
    /// (`DemoDocuments.isWrittenDemo`), where an export would be lost. Every export snapshot takes its folder from here (#507).
    package nonisolated static func defaultFolder(for file: URL?) -> URL? {
        guard let file, !DemoDocuments.isDemo(file), !DemoDocuments.isWrittenDemo(file) else { return nil }
        let folder = file.deletingLastPathComponent()
        let bundle = Bundle.main.bundleURL.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        return folder.resolvingSymlinksInPath().standardizedFileURL.pathComponents.starts(with: bundle) ? nil : folder
    }

    // MARK: From the owners

    /// The selected mark when it is a profile whose line has samples (a profile with none is not exported).
    package static func selectedProfile(in measurements: ImageMeasurements) -> SelectedProfile? {
        guard let mark = measurements.mark(measurements.selection), mark.kind == .profile,
              let profile = measurements.profiles[mark.id], !profile.samples.isEmpty else { return nil }
        let profiles = measurements.marks.filter { $0.kind == .profile }
        guard let index = profiles.firstIndex(where: { $0.id == mark.id }) else { return nil }
        return SelectedProfile(mark: mark, profile: profile, number: index + 1, count: profiles.count)
    }

    /// The file's marks as TEMCore draws them, each labelled in `labelLocale` from the FILE's axes (`MarkFormat` does
    /// the display conversion itself). Only a profile has a width.
    package nonisolated static func exportMarks(_ marks: [ImageMark], x: AxisCalibration?, y: AxisCalibration?) -> [ImageExport.Mark] {
        marks.map { mark in
            let kind: ImageExport.MarkKind
            switch mark.kind {
            case .distance: kind = .distance
            case .angle: kind = .angle
            case .profile: kind = .profile
            }
            return ImageExport.Mark(kind: kind, points: mark.points, width: mark.kind == .profile ? mark.width : 1,
                                    label: MarkFormat.value(mark, x: x, y: y, locale: labelLocale))
        }
    }

    /// The canvas through the settings as the shader gets them: the window as fractions, the gamma, the colormap's
    /// LUT; and the raw values (window and range) the metadata records.
    package static func display(canvas: CanvasPixels, presentation: ImagePresentation) -> ImageExport.Display {
        let window = presentation.displayFractions
        return ImageExport.Display(
            normalized: canvas.normalized, width: canvas.width, height: canvas.height,
            low: window.low, high: window.high, gamma: presentation.gamma,
            lut: Colormaps.lutRGBA(presentation.colormap), colormap: presentation.colormap.rawValue,
            windowLow: presentation.windowLow, windowHigh: presentation.windowHigh, rawRange: canvas.rawRange)
    }

    /// Export Image… for a file's owners; nil when the file holds no pixels (cold, or still being read), its canvas
    /// is not its image's size (never both in a real item: one read publishes both), or a side is above `ImageExport.maximumSide`
    /// (`imageRefusal(in:)` names that one first).
    package static func imageSnapshot(image: CalibratedImage, url: URL?, presentation: ImagePresentation,
                              measurements: ImageMeasurements, drawsMarks: Bool = true, software: String) -> ExportImageSnapshot? {
        guard let canvas = presentation.canvas, canvas.width == image.width, canvas.height == image.height,
              // A size the PNG cannot have gets no snapshot: its display values would be built only to be refused (#639).
              refusal(width: image.width, height: image.height) == nil else {
            return nil
        }
        let marks = drawsMarks ? measurements.marks : []
        return ExportImageSnapshot(
            source: ExportSource(image: image, software: software),
            display: display(canvas: canvas, presentation: presentation),
            marks: exportMarks(marks, x: image.x, y: image.y),
            defaultName: imageName(fileName: image.fileName),
            directory: defaultFolder(for: url),
            message: imageMessage(width: image.width, height: image.height),
            defaults: ExportImageDefaults(scaleBar: presentation.showsScaleBar, marks: true, offersMarks: !marks.isEmpty))
    }

    /// The unit and factor a profile's positions are written in when that differs from the file's (`MarkFormat.shown`): a metre axis in nm, µm or
    /// mm, one unit for every line of an image, also a long one the chart shows in the next (`MarkFormat.long`); nil when it is the same, or the
    /// profile is in pixels.
    package nonisolated static func shownPositions(of profile: LineProfile, x: AxisCalibration?, y: AxisCalibration?)
        -> (unit: String, factor: Double)? {
        let axes = MarkFormat.shown(x: x, y: y)
        guard profile.isPhysical, let unit = axes.unit, unit != profile.unit || axes.factor != 1 else { return nil }
        return (unit, axes.factor)
    }

    /// Export Profile… for a file's owners; nil unless a profile with samples is selected.
    package static func profileSnapshot(image: CalibratedImage, url: URL?, measurements: ImageMeasurements,
                                software: String) -> ExportProfileSnapshot? {
        guard let selected = selectedProfile(in: measurements), selected.mark.points.count == 2 else { return nil }
        let profile = selected.profile
        return ExportProfileSnapshot(
            source: ExportSource(image: image, software: software),
            profile: profile,
            start: selected.mark.points[0], end: selected.mark.points[1],
            shown: shownPositions(of: profile, x: image.x, y: image.y),
            defaultName: profileName(fileName: image.fileName, number: selected.number, count: selected.count),
            directory: defaultFolder(for: url),
            message: profileMessage(samples: profile.samples.count, unit: profile.unit,
                                    isPhysical: profile.isPhysical, width: profile.width))
    }

    /// One item's snapshots: its own owners and nothing else.
    /// `showingColumns`: the Atom Columns step is in front, so its marks are part of the picture and its search part of the record.
    /// `drawsMarks`: false where the screen does not show the measuring marks in that step (iPad).
    package static func imageSnapshot(of item: OpenItem, showingColumns: Bool = false, drawsMarks: Bool = true,
                                      software: String = softwareName()) -> ExportImageSnapshot? {
        guard let image = item.session.image,
              var snapshot = imageSnapshot(image: image, url: item.fileURL, presentation: item.presentation,
                                           measurements: item.measurements, drawsMarks: drawsMarks, software: software) else { return nil }
        snapshot.methods = imageMethods(of: item, image: image, exportKind: "image-png", drawn: [], software: software)
        if showingColumns, let figure = item.columns.figure {
            snapshot.columns = figure
            snapshot.defaults.offersMarks = true
            if let source = snapshot.methods?.sources.first,
               let record = columnsRecord(of: item.columns, source: source, exportKind: "image-png") {
                snapshot.methods?.references += record.references
                snapshot.methods?.steps += record.steps
                snapshot.methods?.results += record.results
            }
        }
        return snapshot
    }

    package static func profileSnapshot(of item: OpenItem, software: String = softwareName()) -> ExportProfileSnapshot? {
        guard let image = item.session.image,
              var snapshot = profileSnapshot(image: image, url: item.fileURL, measurements: item.measurements, software: software)
        else { return nil }
        snapshot.methods = imageMethods(of: item, image: image, exportKind: "profile-csv",
                                        drawn: ["the selected line profile's samples"], software: software)
        return snapshot
    }

    /// The window's selected item's: an export is of the file on screen, never of another open one.
    package static func imageSnapshot(in openItems: OpenItems, showingColumns: Bool = false, software: String = softwareName()) -> ExportImageSnapshot? {
        openItems.selected.flatMap { imageSnapshot(of: $0, showingColumns: showingColumns, software: software) }
    }

    package static func profileSnapshot(in openItems: OpenItems, software: String = softwareName()) -> ExportProfileSnapshot? {
        openItems.selected.flatMap { profileSnapshot(of: $0, software: software) }
    }
}
