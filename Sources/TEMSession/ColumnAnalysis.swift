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
import TEMCore

@Observable
package final class ColumnAnalysis {
    /// What is drawn on the image and told in the line below it.
    package enum Show: String, Codable, Sendable, CaseIterable, Identifiable {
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

    package private(set) var settings = ColumnSettings()
    package private(set) var preview: ColumnPreview?
    package private(set) var report: ColumnReport?
    package private(set) var distances: ColumnDistances?
    package private(set) var strain: ColumnStrainMap?
    package private(set) var isComputing = false
    /// Why there are no columns, or why the last change by hand could not be made.
    package private(set) var failure: String?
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
    /// The changes made by hand, in their order. Undo brings an earlier list back.
    package private(set) var edits: [ColumnEdit] = []

    /// The image in front, for a change or an undo that needs its pixels again. Set by the file's owner; it must not hold the image itself.
    @ObservationIgnored package var image: () -> CalibratedImage? = { nil }
    @ObservationIgnored package private(set) lazy var undo = UndoRecorder<ColumnAnalysis, ValueChange<[ColumnEdit]>>(
        self, read: \.edits, write: { target, edits, _ in target.apply(edits) }
    )

    @ObservationIgnored private var runGeneration = 0
    @ObservationIgnored private var previewGeneration = 0
    @ObservationIgnored private var viewGeneration = 0
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var previewTask: Task<Void, Never>?
    @ObservationIgnored private var viewTask: Task<Void, Never>?
    /// The settings of the search under way; nil while a change by hand is being made, or nothing.
    @ObservationIgnored private var searching: ColumnSettings?
    /// The changes by hand, one after the other: each needs the columns the one before it made.
    @ObservationIgnored private var changes: Task<Void, Never>?
    @ObservationIgnored private var changesGeneration = 0

    package init() {}

    /// The columns are those of the settings now.
    package var isCurrent: Bool { report?.settings == settings }

    // MARK: Settings

    package func setSettings(_ edit: (inout ColumnSettings) -> Void) {
        var s = settings
        edit(&s)
        s.separation = s.separation.map { min(max($0, ColumnSettings.separations.lowerBound), ColumnSettings.separations.upperBound) }
        s.weakest = s.weakest.flatMap { $0.isFinite ? min(max($0, 0), 1) : nil }
        s.fitRadius = s.fitRadius.isFinite ? min(max(s.fitRadius, ColumnSettings.fitRadii.lowerBound), ColumnSettings.fitRadii.upperBound) : ColumnSettings().fitRadius
        guard s != settings else { return }
        settings = s
    }

    /// The points a search with the settings now would start from.
    @discardableResult
    package func updatePreview() -> Task<Void, Never>? {
        guard let image = image(), preview?.settings != settings else { return nil }
        previewTask?.cancel()
        previewGeneration += 1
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
        switch result {
        case .success(let new): preview = new
        case .failure(let error):
            preview = nil
            if report == nil { failure = Self.words(error) }
        }
    }

    // MARK: Find Columns

    /// Finds and fits the columns with the settings now, and makes the changes made by hand again.
    @discardableResult
    package func find() -> Task<Void, Never>? {
        find(settings)
    }

    private func find(_ settings: ColumnSettings) -> Task<Void, Never>? {
        guard let image = image() else { return nil }
        let edits = edits, earlier = preview
        searching = settings
        return run { try ColumnCompute.find(image, settings: settings, edits: edits, earlier: earlier) }
    }

    package func stop() {
        changesGeneration += 1
        guard isComputing else { return }
        task?.cancel()
        runGeneration += 1
        isComputing = false
        searching = nil
        // A stopped change by hand is not in the columns shown.
        if let report { edits = report.edits }
    }

    private func run(_ body: @escaping @Sendable () throws -> ColumnReport) -> Task<Void, Never> {
        task?.cancel()
        runGeneration += 1
        let generation = runGeneration
        isComputing = true
        failure = nil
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
        isComputing = false
        searching = nil
        switch result {
        case .success(let new):
            direction = Self.same(direction, of: report, in: new)
            report = new
            if let selected, new.column(selected) == nil { self.selected = nil }
            distances = nil
            strain = nil
            updateView()
        case .failure(let error):
            failure = Self.words(error)
            // The change that could not be made is taken off the list, so the next one does not try it again.
            if let report { edits = report.edits }
        }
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

    package func select(_ id: Int?) { selected = id.flatMap { report?.column($0) == nil ? nil : $0 } }

    /// The column nearest to a place in pixels, within `reach` pixels: what a tap selects.
    package func column(near x: Double, _ y: Double, within reach: Double) -> Int? {
        var best: (id: Int, distance: Double)?
        for c in report?.columns ?? [] {
            let distance = hypot(c.column.x - x, c.column.y - y)
            if distance <= reach, distance < best?.distance ?? .infinity { best = (c.id, distance) }
        }
        return best?.id
    }

    /// Deletes a column.
    @discardableResult
    package func delete(_ id: Int, undoIn manager: UndoManager? = nil) -> Task<Void, Never>? {
        guard let column = report?.column(id)?.column else { return nil }
        return change(.remove(x: column.x, y: column.y), UndoName("Delete Column"), manager)
    }

    /// Fits a column at a place in pixels and adds it. `failure` says why when it cannot.
    @discardableResult
    package func add(x: Double, y: Double, undoIn manager: UndoManager? = nil) -> Task<Void, Never>? {
        guard report != nil, x.isFinite, y.isFinite else { return nil }
        return change(.add(x: x, y: y), UndoName("Add Column"), manager)
    }

    private func change(_ edit: ColumnEdit, _ name: UndoName, _ manager: UndoManager?) -> Task<Void, Never> {
        let previous = changes, generation = changesGeneration
        let new = Task { [weak self] in
            await previous?.value
            await self?.task?.value
            guard let self, generation == changesGeneration, let before = undo.snapshot(), let work = apply(edits + [edit]) else { return }
            await work.value
            // Registered once it is made: a column that could not be added leaves nothing to undo.
            guard generation == changesGeneration, edits.last == edit, failure == nil else { return }
            undo.register(name, since: before, in: manager)
        }
        changes = new
        return new
    }

    /// Makes the columns with this list of changes; a search under way starts again with it.
    @discardableResult
    private func apply(_ new: [ColumnEdit]) -> Task<Void, Never>? {
        guard let image = image() else { return nil }
        if let searching {
            edits = new
            return find(searching)
        }
        guard let report else { return nil }
        edits = new
        return run { try ColumnCompute.edited(report, edits: new, image: image) }
    }

    // MARK: What is shown

    package func setShow(_ new: Show) { show = new; updateView() }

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
            if let distances, distances.kind == kind, distances.direction == direction { return nil }
            make = { (try ColumnCompute.distances(report, kind: kind, direction: direction), nil) }
        case .strain:
            let wanted = ParticleRegion.clamped(reference, width: report.width, height: report.height)
            if let strain, strain.reference == wanted, strain.direction == direction { return nil }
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
            viewFailure = Self.words(error)
        }
    }

    private nonisolated static func words(_ error: any Error) -> String { (error as? LocalizedError)?.errorDescription ?? "\(error)" }

    // MARK: The file

    /// The image changed (another frame, another reading of the file): everything found belongs to the old pixels. The settings stay.
    package func reset() {
        releasePixels()
        undo.forget()
        viewTask?.cancel(); viewGeneration += 1
        report = nil; distances = nil; strain = nil
        failure = nil; viewFailure = nil; selected = nil; edits = []; reference = nil; direction = 0
    }

    /// The image's pixels go (the file is closed or put aside): what is being computed stops and lands nothing. What was found stays.
    package func releasePixels() {
        previewTask?.cancel(); previewTask = nil; previewGeneration += 1
        stop()
        preview = nil
    }

    /// Returns when nothing is being computed.
    package func settled() async {
        await previewTask?.value
        await changes?.value
        await task?.value
        await viewTask?.value
    }
}

/// The step's work as it is kept with the file: the settings, the changes made by hand and what was shown. The columns are found again.
package nonisolated struct ColumnWork: Codable, Equatable, Sendable {
    package var settings = ColumnSettings()
    package var edits: [ColumnEdit] = []
    /// Find Columns had an answer.
    package var isFound = false
    package var show = ColumnAnalysis.Show.columns
    package var distanceKind = ColumnDistances.Kind.rowToRow
    package var direction = 0
    package var component = ColumnStrainMap.Component.eyy
    package var reference: PixelRegion?

    package struct PixelRegion: Codable, Equatable, Sendable {
        package var row, column, height, width: Int
    }

    package init() {}
}

extension ColumnAnalysis {
    /// Nil while everything is as the step starts.
    package var work: ColumnWork? {
        var work = ColumnWork()
        work.settings = settings
        work.edits = edits
        work.isFound = report != nil || isComputing
        work.show = show
        work.distanceKind = distanceKind
        work.direction = direction
        work.component = component
        work.reference = reference.map { ColumnWork.PixelRegion(row: $0.row, column: $0.col, height: $0.height, width: $0.width) }
        return work == ColumnWork() ? nil : work
    }

    /// Gives the step its work back and finds the columns again when they were found.
    @discardableResult
    package func restore(_ work: ColumnWork) -> Task<Void, Never>? {
        reset()
        setSettings { $0 = work.settings }
        edits = work.edits
        show = work.show
        distanceKind = work.distanceKind
        direction = max(0, work.direction)
        component = work.component
        reference = work.reference.map { PixelCrop(row: $0.row, col: $0.column, height: $0.height, width: $0.width) }
        return work.isFound ? find() : nil
    }
}
