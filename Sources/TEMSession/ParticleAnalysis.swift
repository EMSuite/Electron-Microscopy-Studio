//
//  ParticleAnalysis.swift
//  Role: the Particles view's owner for one open file (design section 4): the settings, the live mask preview, and the report of
//        the last Show Objects. Never swapped when the item goes cold; its mask preview (a byte a pixel) goes with the item's pixels (`releasePixels`, #617).
//
//  Nothing here makes a number. `TEMCore/Particles/ParticleCompute` is ImagoKit's smoothing, labelling and moments with the
//  settings; this owner decides WHEN to ask: the preview and the report each run in a detached task and land only if no newer
//  request of their own kind was made meanwhile (a generation counter each, as the EDX room does: a preview never drops a run).
//  A report is stale when the settings or the image moved on since: `isCurrent`. The report before it is kept, so settings that go back
//  to it (Edit > Undo, `ParticleSteps`) have their objects again without a run.
//

import Foundation
import ImagoCore
import Observation
import ShellUndo
import TEMCore

/// The mask the preview tints: the object side of the threshold, one flag per pixel.
package nonisolated struct ParticleMask: Equatable, Sendable {
    package let width: Int
    package let height: Int
    package let mask: [Bool]
    package let version: Int
}

@Observable
package final class ParticleAnalysis {
    package private(set) var settings = ParticleSettings()
    package private(set) var maskPreview: ParticleMask?
    package private(set) var report: ParticleReport?
    package private(set) var isComputing = false
    package private(set) var failure: String?
    /// Whether the objects are outlined on the image (Show Objects).
    package private(set) var showsObjects = false
    /// The row selected in the table; outlined heavier on the image.
    package var selectedLabel: Int32?
    /// Whether the mask is tinted on the image while the settings are edited.
    package private(set) var previewsMask = false
    /// Whether a drag on the image draws the region to analyse (the section's Draw Region; #110). Off again once a region is drawn.
    package private(set) var isDrawingRegion = false

    /// Show Objects and the mask preview count apart: a preview asked while a run is in flight leaves the run to land.
    @ObservationIgnored private var runGeneration = 0
    @ObservationIgnored private var previewGeneration = 0
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var previewTask: Task<Void, Never>?
    @ObservationIgnored private var version = 0
    /// The report that last gave way to another one. One, for its labels are as large as the image.
    @ObservationIgnored private var keptReport: ParticleReport?

    /// The room's Edit > Undo: every control changes the settings through it (`ParticleSteps.swift`).
    @ObservationIgnored package private(set) lazy var steps =
        UndoRecorder<ParticleAnalysis, ValueChange<ParticleSettings>>(self, read: { $0.settings }, write: { analysis, settings, _ in
            analysis.take(settings)
        })

    package init() {}

    /// The largest "Smallest distance between centres" the section's stepper and the door take, in pixels.
    package nonisolated static let largestCentreDistance = 1000

    /// The report is for these settings (an edit since makes it stale; it stays on screen, dimmed, until Show Objects runs again).
    package var isCurrent: Bool { report?.settings == settings }

    package func setSettings(_ edit: (inout ParticleSettings) -> Void) {
        var s = settings
        edit(&s)
        s.thresholdFraction = min(max(s.thresholdFraction, 0), 1)
        s.sigma = max(s.sigma, 0)
        s.minimumArea = max(s.minimumArea, 1)
        s.minimumCentreDistance = min(max(s.minimumCentreDistance, 1), Self.largestCentreDistance)
        take(s)
    }

    /// The settings with the objects that belong to them: the report kept comes back when it is theirs.
    private func take(_ new: ParticleSettings) {
        guard new != settings else { return }
        settings = new
        // Why a run found nothing with other settings says nothing about these.
        failure = nil
        if !isCurrent, let kept = keptReport, kept.settings == new {
            keptReport = report
            report = kept
            // A number of the other report names another object.
            selectedLabel = nil
        }
    }

    package func setPreviewsMask(_ on: Bool) {
        previewsMask = on
        if !on { previewTask?.cancel(); maskPreview = nil }
    }

    /// The region to analyse (nil: the whole image); a change makes the report stale, as any setting does.
    package func setRegion(_ region: PixelCrop?) { setSettings { $0.region = region } }

    /// Off also ends a drag still going (another step or an agent's call while the button is down): it is one step, and the next is its own.
    package func setDrawingRegion(_ on: Bool) {
        if !on { steps.endDrag() }
        isDrawingRegion = on
    }

    package func hideObjects() { showsObjects = false; selectedLabel = nil }

    /// The mask for the current settings, off the main actor; a newer call drops an older one.
    @discardableResult
    package func updatePreview(image: CalibratedImage) -> Task<Void, Never>? {
        guard previewsMask else { return nil }
        previewTask?.cancel()
        previewGeneration += 1
        let gen = previewGeneration
        let settings = settings, w = image.width, h = image.height
        let t = Task.detached(priority: .userInitiated) { [weak self] in
            // Float32 for this computation only, made off the main actor (#566).
            let pixels = image.pixels
            guard let range = ParticleCompute.range(pixels), let cut = try? ParticleCompute.mask(pixels: pixels, width: w, height: h, range: range, settings: settings) else { return }
            if Task.isCancelled { return }
            await self?.landPreview(cut.mask, width: w, height: h, generation: gen)
        }
        previewTask = t
        return t
    }

    private func landPreview(_ mask: [Bool], width: Int, height: Int, generation gen: Int) {
        guard gen == previewGeneration, previewsMask else { return }
        version += 1
        maskPreview = ParticleMask(width: width, height: height, mask: mask, version: version)
    }

    /// Show Objects: smooth, threshold, label, split, measure; the report lands if no newer run was asked. `databarRows` are the
    /// rows of the databar left out of `image` (`OpenItem.databarRowsLeftOut`), which the report names.
    @discardableResult
    package func analyse(image: CalibratedImage, databarRows: Int = 0) -> Task<Void, Never> {
        task?.cancel()
        runGeneration += 1
        let gen = runGeneration
        isComputing = true
        failure = nil
        let settings = settings, w = image.width, h = image.height
        // The density is per the scale's unit squared, and only for a calibrated image with square pixels.
        let scale = ParticleCompute.scale(of: image)
        let pixelSize = scale.isCalibrated ? scale.perPixel : nil
        let t = Task.detached(priority: .userInitiated) { [weak self] in
            do {
                let interval = Signposts.begin("particles.analyse"); defer { Signposts.end(interval) }
                let report = try ParticleCompute.analyse(pixels: image.pixels, width: w, height: h, settings: settings, pixelSize: pixelSize,
                                                         databarRows: databarRows)
                if Task.isCancelled { return }
                await self?.land(report, generation: gen)
            } catch {
                if Task.isCancelled { return }
                await self?.fail((error as? LocalizedError)?.errorDescription ?? "\(error)", with: settings, generation: gen)
            }
        }
        task = t
        return t
    }

    private func land(_ new: ParticleReport, generation gen: Int) {
        guard gen == runGeneration else { return }
        isComputing = false
        showsObjects = true
        // The settings went back to the objects shown while it ran: those stay, and these wait for a redo.
        if isCurrent, new.settings != settings { return keptReport = new }
        if let report, report.settings != new.settings {
            keptReport = report
            selectedLabel = nil                             // its number names another object here
        }
        report = new
    }

    private func fail(_ why: String, with asked: ParticleSettings, generation gen: Int) {
        guard gen == runGeneration else { return }
        isComputing = false
        if asked == settings { failure = why }
    }

    /// Nothing here belongs to the picture shown: no objects, no mask, no run.
    package var isUntouched: Bool { report == nil && keptReport == nil && previewTask == nil && failure == nil && !isComputing }

    /// The image changed under the item (a re-read with other pixels): the report and the preview belong to the old pixels.
    package func reset() {
        task?.cancel(); previewTask?.cancel(); runGeneration += 1; previewGeneration += 1
        report = nil; keptReport = nil; maskPreview = nil; failure = nil; isComputing = false; showsObjects = false; selectedLabel = nil
    }

    /// The item's pixels go (closed, or gone cold): the mask preview with them, and a preview or a Show Objects run being computed
    /// stops at its next stage and lands nothing, so neither keeps the image it took (#618). The report stays (numbers and outlines
    /// for the same file); the switch stays, so the preview is made again when the image is back.
    package func releasePixels() {
        previewTask?.cancel(); previewTask = nil; previewGeneration += 1
        task?.cancel(); task = nil; runGeneration += 1
        isComputing = false
        maskPreview = nil
        keptReport = nil
    }

    /// Returns when no run is in flight.
    package func settled() async {
        await task?.value
        await previewTask?.value
    }
}
