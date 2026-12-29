//
//  ColumnAnalysis.swift
//  Role: the Atom Columns step's owner for one open image: the settings, the points a search starts from, the columns of the last Find
//        Columns with the changes made by hand, and the distances and the strain shown. Both systems' views and the agent door work on it.
//
//  Nothing here makes a number: that is `TEMCore/Columns/ColumnCompute`. This owner decides WHEN to ask. Each kind of request runs off the main actor and
//  lands only if no newer one of its kind was made meanwhile. A report is stale when the settings moved on since (`isCurrent`); it stays on
//  screen until Find Columns runs again. The results are reference types: a view that holds one copies no table.
//

import Foundation
import ImagoColumns
import ImagoCore
import Observation
import ShellUndo
import TEMBase
import TEMCore

@Observable
package final class ColumnAnalysis {
    /// What is drawn on the image and told in the line below it.
    package enum Show: String, Sendable, CaseIterable, Identifiable {
        case columns, distances, strain
        package nonisolated var id: String { rawValue }
        package nonisolated var title: String {
            switch self {
            case .columns: "Columns"
            case .distances: "Distances"
            case .strain: "Strain"
            }
        }
    }

    /// What a press on the picture does.
    package enum Tool: String, Sendable, CaseIterable, Identifiable {
        /// Selects a column; a drag moves the picture.
        case select
        /// Fits a column where the press is.
        case add
        /// A drag draws the part of the image that counts as unstrained.
        case reference
        package nonisolated var id: String { rawValue }
    }

    package private(set) var settings = ColumnSettings()
    package private(set) var preview: ColumnPreview?
    package private(set) var report: ColumnReport?
    package private(set) var distances: ColumnDistances?
    package private(set) var strain: ColumnStrainMap?
    /// A search is under way, or a change by hand is being made.
    package var isComputing: Bool { isRunning || pendingAdds > 0 }
    /// Why the last search gave no columns.
    package private(set) var failure: String?
    /// Why the last change by hand could not be made.
    package private(set) var changeFailure: String?
    /// Why Distances or Strain has nothing to show.
    package private(set) var viewFailure: String?

    package private(set) var show = Show.columns
    package private(set) var distanceKind = ColumnDistances.Kind.rowToRow
    /// The direction whose rows are measured, an index into the report's directions.
    package private(set) var direction = 0
    package private(set) var component = ColumnStrainMap.Component.eyy
    /// The reference of the strain; nil: the whole image.
    package private(set) var reference: PixelCrop?
    /// The number of the column selected.
    package private(set) var selected: Int?
    private var toolInHand = Tool.select
    /// The changes made by hand, in their order. Undo brings an earlier list back. The columns shown follow a moment later (`report.edits`).
    package private(set) var edits: [ColumnEdit] = []

    /// The image in front, for a change or an undo that needs its pixels again. Set by the file's owner; it must not hold the image itself.
    @ObservationIgnored package var image: () -> CalibratedImage? = { nil }
    @ObservationIgnored package private(set) lazy var undo = UndoRecorder<ColumnAnalysis, ValueChange<[ColumnEdit]>>(
        self, read: \.edits, write: { target, edits, _ in
            // A column still being added goes too: landing after the undo, it would take the way back.
            target.dropAdds()
            target.set(edits)
        }
    )

    private var isRunning = false
    private var pendingAdds = 0
    @ObservationIgnored private var runGeneration = 0
    @ObservationIgnored private var previewGeneration = 0
    @ObservationIgnored private var viewGeneration = 0
    @ObservationIgnored private var addGeneration = 0
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var previewTask: Task<Void, Never>?
    @ObservationIgnored private var viewTask: Task<Void, Never>?
    /// The columns being added, one after the other: each is fitted among the columns the one before it left.
    @ObservationIgnored private var adding: Task<Void, Never>?
    /// The settings of the search under way; nil while only the changes by hand are made again, or nothing runs.
    @ObservationIgnored private var searching: ColumnSettings?
    /// What was last drawn, so that a view's body makes it once and not at each zoom.
    @ObservationIgnored private let drawn = Drawn()
    /// The settings of columns that are to be found again once the pixels are there: found in an earlier session, or under a search the pixels'
    /// going stopped.
    @ObservationIgnored private var awaited: ColumnSettings?
    /// Grows when the start points, the reading of them under way or its failure are no longer of the image: whoever shows them asks anew.
    package private(set) var previewDrops = 0

    package init() {}

    /// The columns are those of the settings now.
    package var isCurrent: Bool { report?.settings == settings }

    // MARK: What is of the settings now

    /// The distances of the kind and direction asked for; nil while they are being measured, or where they can't be.
    package var currentDistances: ColumnDistances? {
        distances.flatMap { $0.kind == distanceKind && $0.direction == direction ? $0 : nil }
    }

    /// The strain against the reference and along the direction asked for; nil while it is being made, or where it can't be.
    package var currentStrain: ColumnStrainMap? {
        guard let report, let strain, !ColumnCompute.isBeside(reference, report) else { return nil }
        let wanted = ParticleRegion.clamped(reference, width: report.width, height: report.height)
        return strain.reference == wanted && strain.direction == direction ? strain : nil
    }

    /// The start points of the settings now; nil while they are being read from the image.
    package var currentPreview: ColumnPreview? { preview.flatMap { $0.settings == settings ? $0 : nil } }

    /// The distances or the strain shown are still to come. The ones before may stand on the picture until then.
    package var isMeasuring: Bool {
        guard report != nil, viewFailure == nil else { return false }
        return switch show {
        case .columns: false
        case .distances: currentDistances == nil
        case .strain: currentStrain == nil
        }
    }

    /// The start points are being read from the image. For whoever asks; no view is told when it ends.
    package var isPreparing: Bool { previewTask != nil }

    // MARK: Settings

    /// The smallest distance in use, in pixels: the one set, else the image's own reading. Nil where the image gives none.
    package var separation: Int? { settings.separation ?? preview?.search?.separation ?? (isCurrent ? report?.search.separation : nil) }
    /// Where a control for it ends: as far as the image was read, or the distance set.
    package var largestSeparation: Int { max(preview?.reading.separations.last ?? 0, separation ?? 0, 10) }
    /// The weakest column in use, as a part of the brightest pixel.
    package var weakest: Double {
        settings.weakest ?? preview?.search?.relativeThreshold ?? (isCurrent ? report?.search.relativeThreshold : nil) ?? 0.02
    }

    package func setSettings(_ edit: (inout ColumnSettings) -> Void) {
        var s = settings
        edit(&s)
        s.separation = s.separation.map { min(max($0, ColumnSettings.separations.lowerBound), ColumnSettings.separations.upperBound) }
        s.weakest = s.weakest.flatMap { $0.isFinite ? min(max($0, 0), 1) : nil }
        s.fitRadius = s.fitRadius.isFinite ? min(max(s.fitRadius, ColumnSettings.fitRadii.lowerBound), ColumnSettings.fitRadii.upperBound) : ColumnSettings().fitRadius
        guard s != settings else { return }
        settings = s
        // It was of the settings before.
        failure = nil
    }

    /// The points a search with the settings now would start from.
    @discardableResult
    package func updatePreview() -> Task<Void, Never>? {
        guard let image = image() else { return nil }
        // Also when the preview is there already: one for settings that were tried in between may still be on its way.
        previewTask?.cancel()
        previewTask = nil
        previewGeneration += 1
        guard preview?.settings != settings else { return nil }
        let generation = previewGeneration, settings = settings, earlier = preview
        let task = Task.detached(priority: .userInitiated) { [weak self] in
            let result = Result { try ColumnCompute.preview(image, settings: settings, earlier: earlier) }
            if Task.isCancelled { return }
            await self?.land(result, generation: generation)
        }
        previewTask = task
        return task
    }

    private func land(_ result: Result<ColumnPreview, any Error>, generation: Int) {
        guard generation == previewGeneration else { return }
        previewTask = nil
        switch result {
        case .success(let new): preview = new
        case .failure(let error):
            preview = nil
            if report == nil { failure = ColumnFormat.words(error) }
        }
    }

    // MARK: Find Columns

    /// Finds and fits the columns with the settings now, and makes the changes made by hand again.
    @discardableResult
    package func find() -> Task<Void, Never>? {
        find(settings)
    }

    @discardableResult
    private func find(_ settings: ColumnSettings) -> Task<Void, Never>? {
        guard let image = image() else { return nil }
        let edits = edits, earlier = preview
        failure = nil
        changeFailure = nil
        awaited = nil
        searching = settings
        return run { try ColumnCompute.find(image, settings: settings, edits: edits, earlier: earlier) }
    }

    /// Stops a search and the columns being added. The columns shown stay, with the changes made by hand.
    package func stop() {
        dropAdds()
        guard searching != nil else { return }
        cancelRun()
        refresh()
    }

    private func dropAdds() {
        addGeneration += 1
        pendingAdds = 0
    }

    private func cancelRun() {
        task?.cancel()
        runGeneration += 1
        isRunning = false
        searching = nil
    }

    /// Brings the columns shown up to the changes made by hand, and finds the ones of an earlier session. The file's owner calls it when the pixels
    /// are there again.
    package func refresh() {
        if searching != nil { return }
        if let awaited { find(awaited); return }
        guard let report, report.edits != edits else {
            if isRunning { cancelRun() }
            return
        }
        let image = image(), edits = edits
        if image == nil, ColumnCompute.needPixels(edits) { return }
        _ = run { try ColumnCompute.edited(report, edits: edits, image: image) }
    }

    private func run(_ body: @escaping @Sendable () throws -> ColumnReport) -> Task<Void, Never> {
        task?.cancel()
        runGeneration += 1
        let generation = runGeneration
        isRunning = true
        let new = Task.detached(priority: .userInitiated) { [weak self] in
            let result = Result { try body() }
            if Task.isCancelled { return }
            await self?.land(result, generation: generation)
        }
        task = new
        return new
    }

    private func land(_ result: Result<ColumnReport, any Error>, generation: Int) {
        guard generation == runGeneration else { return }
        let searched = searching, wasSearch = searched != nil
        isRunning = false
        searching = nil
        switch result {
        case .success(let new):
            // Another search numbers its columns anew: the one selected is the one at the same place.
            let place = wasSearch ? selected.flatMap { report?.column($0)?.column } : nil
            show(new)
            if let place { selected = column(near: place.x, place.y, within: max(2, Double(new.search.separation) / 4)) }
        case .failure(let error):
            if wasSearch {
                // Of settings that moved on meanwhile it would stand beside the points of the new ones.
                if searched == settings { failure = ColumnFormat.words(error) }
                // A change made during the search is still to be made in the columns that stay.
                refresh()
            } else {
                // Not made again: it would only fail again.
                changeFailure = ColumnFormat.words(error)
            }
        }
    }

    private func show(_ new: ColumnReport) {
        direction = Self.same(direction, of: report, in: new)
        report = new
        if let selected, new.column(selected) == nil { self.selected = nil }
        distances = nil
        strain = nil
        updateView()
    }

    /// The direction measured, in the new columns: two of nearly the same length may have changed places.
    private static func same(_ index: Int, of old: ColumnReport?, in new: ColumnReport) -> Int {
        guard let old, old.directions.indices.contains(index) else { return new.directions.indices.contains(index) ? index : 0 }
        let was = old.directions[index]
        return new.directions.firstIndex { d in
            let along = hypot(d.vector.x - was.vector.x, d.vector.y - was.vector.y), against = hypot(d.vector.x + was.vector.x, d.vector.y + was.vector.y)
            return min(along, against) < 0.1 * was.length
        } ?? 0
    }

    // MARK: Changes by hand

    /// The tool in hand, where the view shown has a use for it: Add among the columns, the reference in Strain.
    package var tool: Tool { refusal(of: toolInHand) == nil ? toolInHand : .select }

    /// Why a tool has no use now; nil when it has.
    package func refusal(of tool: Tool) -> String? {
        switch tool {
        case .select: nil
        case .add: report == nil ? "Find Columns first." : show != .columns ? "Choose Columns under Show." : showsPreview ? "Find Columns again first." : nil
        case .reference: report == nil ? "Find Columns first." : show != .strain ? "Choose Strain under Show." : nil
        }
    }

    package func setTool(_ new: Tool) { toolInHand = new }

    package func select(_ id: Int?) {
        selected = id.flatMap { report?.column($0) == nil ? nil : $0 }
        if selected != nil { changeFailure = nil }
    }

    /// The column selected, while the view shown marks it: what the inspector tells of, and what Delete and Copy mean.
    package var selectedColumn: FoundColumn? {
        show == .columns && !showsPreview ? selected.flatMap { report?.column($0) } : nil
    }

    /// The column nearest to a place in pixels, within `reach` pixels: what a tap selects.
    package func column(near x: Double, _ y: Double, within reach: Double) -> Int? {
        var best: (id: Int, distance: Double)?
        for c in report?.columns ?? [] {
            let distance = hypot(c.column.x - x, c.column.y - y)
            if distance <= reach, distance < best?.distance ?? .infinity { best = (c.id, distance) }
        }
        return best?.id
    }

    /// Deletes a column. One that is being deleted already is left alone: the place may be next to another column.
    package func delete(_ id: Int, undoIn manager: UndoManager? = nil) {
        guard let report, let column = report.column(id)?.column else { return }
        let edit = ColumnEdit.remove(x: column.x, y: column.y)
        let waiting = edits.starts(with: report.edits) ? edits.dropFirst(report.edits.count) : edits[...]
        guard !waiting.contains(edit) else { return }
        undo.perform(UndoName("Delete Column"), in: manager) { $0.set($0.edits + [edit]) }
    }

    /// Fits a column at a place in pixels and adds it, after what is being computed. `changeFailure` says why when it cannot.
    @discardableResult
    package func add(x: Double, y: Double, undoIn manager: UndoManager? = nil) -> Task<Void, Never>? {
        guard report != nil, x.isFinite, y.isFinite else { return nil }
        changeFailure = nil
        pendingAdds += 1
        let previous = adding, generation = addGeneration
        let new = Task { [weak self] in
            await previous?.value
            await self?.add(.add(x: x, y: y), generation: generation, undoIn: manager)
        }
        adding = new
        return new
    }

    /// The step is registered when the column is there: one that could not be added leaves nothing to undo.
    private func add(_ edit: ColumnEdit, generation: Int, undoIn manager: UndoManager?) async {
        defer { if generation == addGeneration { pendingAdds -= 1 } }
        var triedAgain = false
        while generation == addGeneration {
            await task?.value
            if generation != addGeneration { return }
            // Something newer began meanwhile.
            if isRunning { continue }
            guard let report, let image = image() else {
                changeFailure = ColumnFormat.words(ColumnFailure.noPixels)
                return
            }
            guard report.edits == edits else {
                // An earlier change could not be made. It comes first, and says why if it fails once more.
                if triedAgain { return }
                triedAgain = true
                refresh()
                continue
            }
            let result = await Task.detached(priority: .userInitiated) {
                Result { try ColumnCompute.edited(report, edits: report.edits, adding: edit, image: image) }
            }.value
            if generation != addGeneration { return }
            if isRunning || self.report !== report || edits != report.edits { continue }
            switch result {
            case .success(let new):
                let before = undo.snapshot()
                edits = new.edits
                show(new)
                if let before { undo.register(UndoName("Add Column"), since: before, in: manager) }
            case .failure(let error): changeFailure = ColumnFormat.words(error)
            }
            return
        }
    }

    /// Another list of changes. A search under way starts again with it.
    private func set(_ new: [ColumnEdit]) {
        edits = new
        changeFailure = nil
        if let searching { find(searching) } else { refresh() }
    }

    // MARK: What is shown

    package func setShow(_ new: Show) {
        // A column that could not be added is a word about the columns: it does not stand where a distance is read.
        if new != show { toolInHand = .select; changeFailure = nil }
        show = new
        updateView()
    }

    package func setDistances(kind: ColumnDistances.Kind? = nil, direction new: Int? = nil) {
        if let kind { distanceKind = kind }
        if let new, report?.directions.indices.contains(new) ?? false { direction = new }
        updateView()
    }

    package func setStrain(_ new: ColumnStrainMap.Component) { component = new; updateView() }

    /// The part of the image taken as unstrained; nil: all of it.
    package func setReference(_ region: PixelCrop?) {
        reference = region
        updateView()
    }

    /// Makes the distances or the strain that is to be shown, if it is not there already.
    @discardableResult
    private func updateView() -> Task<Void, Never>? {
        viewTask?.cancel()
        viewGeneration += 1
        viewFailure = nil
        guard let report else { return nil }
        let generation = viewGeneration, kind = distanceKind, direction = direction, reference = reference
        let make: @Sendable () throws -> (ColumnDistances?, ColumnStrainMap?)
        switch show {
        case .columns: return nil
        case .distances:
            if currentDistances != nil { return nil }
            make = { (try ColumnCompute.distances(report, kind: kind, direction: direction), nil) }
        case .strain:
            if currentStrain != nil { return nil }
            make = { (nil, try ColumnCompute.strain(report, reference: reference, rows: direction)) }
        }
        let task = Task.detached(priority: .userInitiated) { [weak self] in
            let result = Result { try make() }
            if Task.isCancelled { return }
            await self?.landView(result, generation: generation)
        }
        viewTask = task
        return task
    }

    private func landView(_ result: Result<(ColumnDistances?, ColumnStrainMap?), any Error>, generation: Int) {
        guard generation == viewGeneration else { return }
        switch result {
        case .success(let (distances, strain)):
            if let distances { self.distances = distances }
            if let strain { self.strain = strain }
        case .failure(let error):
            if show == .distances { distances = nil } else { strain = nil }
            viewFailure = ColumnFormat.words(error)
        }
    }

    // MARK: What is drawn

    /// Whether the picture shows the points a search would start from: before the first one, and while a setting is moved after it.
    package var showsPreview: Bool { report == nil || (show == .columns && !isCurrent && preview?.settings == settings) }

    /// The marks on the image; nil while there is nothing to mark or it is still being made.
    package var picture: ColumnPicture? {
        if showsPreview { return preview.map { one in drawn.picture(of: one) { ColumnPicture(one) } } }
        guard let report else { return nil }
        switch show {
        case .columns: return drawn.picture(of: report) { ColumnPicture(report) }
        case .distances: return distances.map { one in drawn.picture(of: one) { ColumnPicture(one, in: report) } }
        case .strain: return strain.map { one in drawn.picture(of: one, component) { ColumnPicture(one, component, in: report) } }
        }
    }

    /// The step's chart: the reading of the smallest distance until there are distances or a strain to show.
    package var chart: ColumnChart? {
        if let report, show == .distances { return distances.map { one in drawn.chart(of: one) { ColumnChart(one, in: report) } } }
        if let report, show == .strain { return strain.map { one in drawn.chart(of: one, component) { ColumnChart(one, component, in: report) } } }
        guard let preview, let image = image() else { return nil }
        return drawn.chart(of: preview) { ColumnChart(preview, scale: ColumnCompute.scale(of: image)) }
    }

    /// What the line at the picture says: the column selected, or the result of the view shown. Nil before there is anything to say.
    package func words(locale: Locale = UnitDisplay.reader) -> (title: String, detail: String)? {
        if showsPreview {
            guard let preview, preview.search != nil else { return nil }
            let count = preview.points.count
            return (count == 1 ? "1 place to start from" : "\(count) places to start from", "Find Columns fits each. The curve is flat where a smallest distance suits the image.")
        }
        guard let report else { return nil }
        switch show {
        case .columns:
            if let column = selected.flatMap(report.column) { return ColumnFormat.column(column, in: report, locale: locale) }
            return (ColumnFormat.headline(report, locale: locale), "")
        case .distances: return distances.map { ColumnFormat.distances($0, in: report, locale: locale) }
        case .strain: return strain.map { ColumnFormat.strain($0, component, locale: locale) }
        }
    }

    /// The table's rows, in the columns' own order.
    package var rows: [ColumnRow] { report.map { one in drawn.rows(of: one) { ColumnRow.rows(one) } } ?? [] }

    // MARK: The file

    /// Nothing here belongs to the picture shown: no columns, no change by hand, no run.
    package var isUntouched: Bool {
        report == nil && work == nil && preview == nil && previewTask == nil && failure == nil && !isComputing
    }

    /// The image changed (another frame, another reading of the file, another scale): everything found belongs to the old one. The settings stay.
    package func reset() {
        clear()
        undo.forget()
    }

    private func clear() {
        releasePixels()
        viewTask?.cancel(); viewGeneration += 1
        report = nil; distances = nil; strain = nil; awaited = nil
        failure = nil; changeFailure = nil; viewFailure = nil; selected = nil; edits = []; reference = nil; direction = 0; toolInHand = .select
        drawn.forget()
    }

    /// Another scale on the same pixels: every length is in the old one, so what was found is found again, with the changes made by hand.
    package func scaleChanged() {
        guard let work else { return reset() }
        // The work has the settings of the columns shown; one moved since stays moved.
        let moved = settings
        // The changes made by hand are places in pixels, which stay: so do their steps in the undo.
        clear()
        take(work)
        setSettings { $0 = moved }
    }

    /// The image's pixels go (the file is closed or put aside): what is being computed stops and lands nothing. What was found stays, and `refresh` goes on.
    package func releasePixels() {
        // Also where a reading had failed: with another scale it may not.
        previewDrops += 1
        previewTask?.cancel(); previewTask = nil; previewGeneration += 1
        dropAdds()
        if let searching, report == nil { awaited = searching }
        if isRunning { cancelRun() }
        preview = nil
    }

    /// Returns when nothing is being computed.
    package func settled() async {
        await previewTask?.value
        repeat {
            await adding?.value
            await task?.value
        } while isComputing
        await viewTask?.value
    }
}

/// Tells the second press of a double click from a press that is meant: it comes at once and at the same place.
package nonisolated struct RepeatedPress: Sendable {
    private var last: (x: Double, y: Double, time: Date)?

    package init() {}

    /// `x` and `y` in points on screen.
    package mutating func isRepeat(x: Double, y: Double, at time: Date = .now) -> Bool {
        defer { last = (x, y, time) }
        guard let last else { return false }
        return time.timeIntervalSince(last.time) < 0.5 && hypot(x - last.x, y - last.y) < 6
    }
}

/// The last picture, chart and rows with what they were made of, which is held so that its identity is its own.
private final class Drawn {
    private var picture: (source: AnyObject, component: ColumnStrainMap.Component?, made: ColumnPicture)?
    private var chart: (source: AnyObject, component: ColumnStrainMap.Component?, made: ColumnChart)?
    private var rows: (source: AnyObject, made: [ColumnRow])?

    func picture(of source: AnyObject, _ component: ColumnStrainMap.Component? = nil, make: () -> ColumnPicture) -> ColumnPicture {
        if let picture, picture.source === source, picture.component == component { return picture.made }
        let made = make()
        picture = (source, component, made)
        return made
    }

    func chart(of source: AnyObject, _ component: ColumnStrainMap.Component? = nil, make: () -> ColumnChart) -> ColumnChart {
        if let chart, chart.source === source, chart.component == component { return chart.made }
        let made = make()
        chart = (source, component, made)
        return made
    }

    func rows(of source: AnyObject, make: () -> [ColumnRow]) -> [ColumnRow] {
        if let rows, rows.source === source { return rows.made }
        let made = make()
        rows = (source, made)
        return made
    }

    func forget() { picture = nil; chart = nil; rows = nil }
}

/// The step's work as it is kept with the file: the settings, the changes made by hand and what was shown. The columns are found again. Every field may be
/// missing and every word unknown, so a file of another version loses that field and not the rest.
package nonisolated struct ColumnWork: Codable, Equatable, Sendable {
    package struct Edit: Codable, Equatable, Sendable {
        package var change: String
        package var x, y: Double
        package init(change: String, x: Double, y: Double) { self.change = change; self.x = x; self.y = y }
    }

    package var polarity: String?
    package var separation: Int?
    package var weakest: Double?
    package var levelsBackground: Bool?
    package var fitRadius: Double?
    package var edits: [Edit]?
    /// Find Columns had an answer.
    package var isFound: Bool?
    package var show, distances, component: String?
    package var direction: Int?
    package var reference: FFTSavedWork.Region?

    package init() {}
}

extension ColumnAnalysis {
    /// Nil while everything is as the step starts.
    package var work: ColumnWork? {
        var work = ColumnWork()
        // With a setting moved since the search, those of the columns on screen, or of the ones on their way: they are what comes back.
        // Read whatever the answer: whoever follows the work hears of a setting moved and of a search that ends without columns.
        let start = ColumnSettings(), now = settings
        _ = isRunning
        let settings = report?.settings ?? searching ?? awaited ?? now
        /// A value only where it is not the usual one.
        func own<T: Equatable>(_ value: T, _ usual: T) -> T? { value == usual ? nil : value }
        work.polarity = own(settings.polarity, start.polarity)?.rawValue
        work.separation = settings.separation
        work.weakest = settings.weakest
        work.levelsBackground = own(settings.levelsBackground, start.levelsBackground)
        work.fitRadius = own(settings.fitRadius, start.fitRadius)
        work.edits = edits.isEmpty ? nil : edits.map {
            switch $0 {
            case .add(let x, let y): ColumnWork.Edit(change: "add", x: x, y: y)
            case .remove(let x, let y): ColumnWork.Edit(change: "remove", x: x, y: y)
            }
        }
        work.isFound = own(report != nil || searching != nil || awaited != nil, false)
        work.show = own(show, .columns)?.rawValue
        work.distances = own(distanceKind, .rowToRow)?.rawValue
        work.component = own(component, .eyy)?.rawValue
        work.direction = own(direction, 0)
        work.reference = reference.map(FFTSavedWork.Region.init)
        return own(work, ColumnWork())
    }

    /// Gives the step its work back and finds the columns again when they were found, now or, without the pixels, at the next `refresh`.
    @discardableResult
    package func restore(_ work: ColumnWork) -> Task<Void, Never>? {
        reset()
        return take(work)
    }

    /// The step as it was before anything was done in it; no undo brings the rest back.
    package func startOver() { restore(ColumnWork()) }

    @discardableResult
    private func take(_ work: ColumnWork) -> Task<Void, Never>? {
        setSettings {
            $0 = ColumnSettings()
            $0.polarity = work.polarity.flatMap(ColumnSettings.Polarity.init) ?? $0.polarity
            $0.separation = work.separation
            $0.weakest = work.weakest
            $0.levelsBackground = work.levelsBackground ?? $0.levelsBackground
            $0.fitRadius = work.fitRadius ?? $0.fitRadius
        }
        edits = (work.edits ?? []).compactMap { edit in
            switch edit.change {
            case "add": .add(x: edit.x, y: edit.y)
            case "remove": .remove(x: edit.x, y: edit.y)
            default: nil
            }
        }
        show = work.show.flatMap(Show.init) ?? .columns
        distanceKind = work.distances.flatMap(ColumnDistances.Kind.init) ?? .rowToRow
        component = work.component.flatMap(ColumnStrainMap.Component.init) ?? .eyy
        direction = max(0, work.direction ?? 0)
        reference = work.reference?.crop
        guard work.isFound == true else { return nil }
        awaited = settings
        return find()
    }
}
