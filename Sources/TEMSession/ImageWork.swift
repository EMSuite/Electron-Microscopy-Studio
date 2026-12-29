//
//  ImageWork.swift
//  Role: the work done on one open image as it is kept (#1378): the frame shown, the Databar switch, and the FFT, Diffraction and
//        Particles work, taken from the item's owners and given back to them when the file opens again. The marks and the scale set by hand
//        are not here: they are the session file's, and until they are saved the app keeps them in a section of their own (`MarkKeeping`).
//

import DiffractoCore
import DiffractoScattering
import Foundation
import ImagoCore
import ShellUndo
import TEMCore

package nonisolated struct ImageWork: FileWork {
    package static let schema = 1

    /// The Particles view: its settings, and whether Show Objects had an answer on the image.
    package struct Particles: Codable, Equatable, Sendable {
        package var polarity, method: String
        package var thresholdFraction, sigma: Double
        package var connectivity, minimumArea: Int
        package var splitsTouching: Bool
        package var minimumCentreDistance: Int
        package var leavesOutEdge: Bool
        package var region: FFTSavedWork.Region?
        package var showsObjects: Bool
        /// Nil in a record made before particles were told from the noise: that work reopens with the split by distance it was counted with.
        package var split: String?
        package var unevenBackground, leavesOutWeaker: Bool?

        package init(_ s: ParticleSettings = ParticleSettings(), showsObjects: Bool = false) {
            polarity = s.polarity.rawValue
            method = s.method.rawValue
            thresholdFraction = s.thresholdFraction
            sigma = s.sigma
            connectivity = s.connectivity.rawValue
            minimumArea = s.minimumArea
            splitsTouching = s.splitsTouching
            minimumCentreDistance = s.minimumCentreDistance
            leavesOutEdge = s.leavesOutEdge
            region = s.region.map(FFTSavedWork.Region.init)
            self.showsObjects = showsObjects
            split = s.split.rawValue
            unevenBackground = s.unevenBackground
            leavesOutWeaker = s.leavesOutWeaker
        }

        package var settings: ParticleSettings {
            var s = ParticleSettings()
            s.polarity = .init(rawValue: polarity) ?? s.polarity
            s.method = .init(rawValue: method) ?? s.method
            s.thresholdFraction = thresholdFraction
            s.sigma = sigma
            s.connectivity = .init(rawValue: connectivity) ?? s.connectivity
            s.minimumArea = minimumArea
            s.splitsTouching = splitsTouching
            s.minimumCentreDistance = minimumCentreDistance
            s.leavesOutEdge = leavesOutEdge
            s.region = region?.crop
            s.split = split.map { .init(rawValue: $0) ?? s.split } ?? .centres
            s.unevenBackground = unevenBackground ?? s.unevenBackground
            s.leavesOutWeaker = leavesOutWeaker ?? s.leavesOutWeaker
            return s
        }
    }

    /// The powder pattern's settings a person sets (`PowderSettings` holds more, which the room decides).
    package struct Powder: Codable, Equatable, Sendable {
        package var kind: PowderKind
        package var radiation: XRayRadiation
        package var from, to, reach: Double
        package var marksOverlaps: Bool
        package var compareWith: String?

        package init(_ s: PowderSettings = PowderSettings(), compareWith: String? = nil) {
            kind = s.kind; radiation = s.radiation; from = s.twoThetaFrom; to = s.twoThetaTo; reach = s.ringReach
            marksOverlaps = s.markOverlaps
            self.compareWith = compareWith
        }
    }

    /// The precipitate as its frozen copy, its typed relationship to the matrix, and what of it is drawn.
    package struct Precipitate: Codable, Equatable, Sendable {
        package var name: String?
        package var structure: CrystalStructure.Snapshot?
        package var relationship: PrecipitateRelationship?
        package var hidden: [Int] = []
        package var isShown = false
        package var doubleDiffraction = false
        package init() {}
    }

    /// The frame shown of an image stack, from 0; nil for the first, and for a single image.
    package var frame: Int?
    /// True: the picture is measured with its databar in it.
    package var keepsDatabar: Bool?
    package var fft: FFTSavedWork?
    package var diffraction: DiffractionSavedWork?
    package var particles: Particles?
    /// The double-tilt holder: the tilts typed, the limits and the calibrated axis.
    package var holder: HolderSettings?
    package var powder: Powder?
    package var precipitate: Precipitate?

    package init() {}

    /// The frame and the Databar switch say what is looked at.
    package var isOnlyView: Bool {
        var rest = self
        rest.frame = nil; rest.keepsDatabar = nil
        return rest == ImageWork()
    }
    package var replacesSaved: Bool { !isOnlyView }

    /// Whether the picture shown is what the work is about: another frame, or the picture without its databar, is another picture.
    fileprivate var isAboutPicture: Bool { fft != nil || diffraction != nil || particles != nil }
    fileprivate func isOnAnotherPicture(than other: ImageWork) -> Bool {
        (frame ?? 0, keepsDatabar ?? false) != (other.frame ?? 0, other.keepsDatabar ?? false)
    }
}

extension OpenItem {
    /// The section of the file's record this image's work is in: one of its own for each image of a file that holds several.
    package var workSection: String {
        guard let part, !part.isMain else { return "image" }
        return "image-" + part.id
    }

    /// Whether the app keeps this image's work: a file's, not a pattern or lattice made in memory for a demo, nor a simulation's (which has its own file).
    package var keepsWork: Bool { !DemoDocuments.isDemo(url) }

    /// What the person did on this image; nil when nothing. While the work of an earlier opening is on its way back it is that, with what was
    /// done meanwhile in its place.
    package var work: ImageWork? {
        guard var coming = workToRestore else { return ownWork }
        guard let own = ownWork else { return coming }
        if own.isAboutPicture, own.isOnAnotherPicture(than: coming) {
            coming.frame = own.frame
            coming.keepsDatabar = own.keepsDatabar
            coming.fft = nil
            coming.diffraction = nil
            coming.particles = nil
        }
        coming.fft = own.fft ?? coming.fft
        coming.diffraction = own.diffraction ?? coming.diffraction
        coming.particles = own.particles ?? coming.particles
        coming.holder = own.holder ?? coming.holder
        coming.powder = own.powder ?? coming.powder
        coming.precipitate = own.precipitate ?? coming.precipitate
        return coming
    }

    private var ownWork: ImageWork? {
        var work = ImageWork()
        if requestedFrame > 0 { work.frame = requestedFrame }
        if keepsDatabar { work.keepsDatabar = true }
        work.fft = fft.work(on: presentation.canvas?.contentVersion)
        work.diffraction = diffraction.work
        work.particles = particles.work
        work.holder = diffractionHolder.work
        work.powder = diffractionPowder.work
        work.precipitate = diffractionVariants.work
        // A picture opened with its databar in it, as its session file's marks ask, is as the file opened.
        if work.isOnlyView, work.frame == nil, keepsDatabar == keptDatabarAtOpen { return nil }
        return work == ImageWork() ? nil : work
    }

    /// Whether Start Over has anything to clear: the frame and the Databar switch stay as they are.
    package var hasWorkToClear: Bool { work.map { !$0.isOnlyView } ?? false }

    /// Gives the image back its work, once its first read has answered: the frame and the databar first, as the FFT, diffraction and particle
    /// work is about the picture they give, then each room. From this call on `work` answers with it. The returned task ends when the
    /// diffraction pattern's fits have landed; the FFT room makes its products when it shows the file.
    @discardableResult
    package func restore(_ work: ImageWork, in items: OpenItems) -> Task<Void, Never> {
        workToRestore = work
        isBringingBack = true
        return Task { [weak self, weak items] in
            guard let self, let items else { return }
            await bringBack(in: items)
        }
    }

    private func bringBack(in items: OpenItems) async {
        // What the person did meanwhile on the picture shown stays with it (`work`).
        guard workToRestore != nil, let work else {
            isBringingBack = false
            return
        }
        let own = ownWork
        if let kept = work.holder, own?.holder == nil { diffractionHolder.restore(kept) }
        if let kept = work.powder, own?.powder == nil { diffractionPowder.restore(kept) }
        if let kept = work.precipitate, own?.precipitate == nil { diffractionVariants.restore(kept) }
        // They are the rooms' from here on: one cleared while the rest waits stays cleared.
        workToRestore?.holder = nil
        workToRestore?.powder = nil
        workToRestore?.precipitate = nil
        if work.frame ?? 0 != requestedFrame {
            items.showFrame(self, to: work.frame ?? 0)
            await frameShown()
        }
        let holdsDatabar = work.keepsDatabar ?? false
        // A mark on the databar holds it in the picture.
        if workToRestore != nil, holdsDatabar != keepsDatabar, holdsDatabar || databarRefusal == nil { await setKeepsDatabar(holdsDatabar)?.value }
        isBringingBack = false
        await bringBackPictureWork()?.value
    }

    /// Gives the FFT, diffraction and particle work back when its picture is shown. While it is not (its frame could not be read, the person
    /// went on to another, a mark holds the databar) it waits, still in the record, and is asked for again with each picture shown.
    @discardableResult
    func bringBackPictureWork() -> Task<Void, Never>? {
        // Started over, closed, or its pixels sent cold, meanwhile.
        guard !isBringingBack, workToRestore != nil, let work, let image = session.image, frame == work.frame ?? 0, requestedFrame == frame,
              databarCut == nil || keepsDatabar == work.keepsDatabar ?? false, !isChangingDatabar else { return nil }
        // Each room the person has begun in meanwhile keeps theirs.
        let own = ownWork
        workToRestore = nil
        if let kept = work.fft, own?.fft == nil { fft.restore(kept, on: presentation.canvas?.contentVersion) }
        if let kept = work.particles, own?.particles == nil { particles.restore(kept, on: image, databarRows: databarRowsLeftOut) }
        guard let kept = work.diffraction, own?.diffraction == nil else { return nil }
        return diffraction.restore(kept, on: image)
    }

    /// Start Over: every room of this image as it was when the file opened, without the work. The marks stay (they are the session
    /// file's), and so do the frame and the Databar switch, which say what is looked at.
    package func startOver() {
        workToRestore = nil
        fft.restore(FFTSavedWork())
        particles.restore(ImageWork.Particles(), on: nil, databarRows: 0)
        particles.reset()
        diffraction.startOver(on: session.image)
        diffractionHolder.restore(nil)
        diffractionPowder.restore(ImageWork.Powder())
        diffractionVariants.restore(ImageWork.Precipitate())
        diffractionPhases.stop()
    }
}

extension ParticleAnalysis {
    /// The settings when they are not the ones the view starts with, or objects are shown; nil otherwise.
    package var work: ImageWork.Particles? {
        let work = ImageWork.Particles(settings, showsObjects: showsObjects || isComputing)
        return work == ImageWork.Particles() ? nil : work
    }

    /// Sets the settings and, when the objects were shown, measures them again.
    @discardableResult
    package func restore(_ work: ImageWork.Particles, on image: CalibratedImage?, databarRows: Int) -> Task<Void, Never>? {
        steps.forget()
        setSettings { $0 = work.settings }
        guard let image, work.showsObjects else { return nil }
        return analyse(image: image, databarRows: databarRows)
    }
}

extension DiffractionPowder {
    package var work: ImageWork.Powder? {
        let work = ImageWork.Powder(settings, compareWith: compareWith)
        return work == ImageWork.Powder() ? nil : work
    }

    package func restore(_ work: ImageWork.Powder) {
        steps.forget()
        setKind(work.kind)
        setRadiation(work.radiation)
        setTwoTheta(from: work.from, to: work.to)
        setReach(work.reach)
        setMarkOverlaps(work.marksOverlaps)
        setCompareWith(work.compareWith)
    }
}

extension DiffractionVariants {
    package var work: ImageWork.Precipitate? {
        var work = ImageWork.Precipitate()
        work.name = precipitate?.name
        work.structure = precipitate.map { CrystalStructure.Snapshot($0.structure) }
        work.relationship = relationship
        work.hidden = hidden.sorted()
        work.isShown = isShown
        work.doubleDiffraction = doubleDiffraction
        return work == ImageWork.Precipitate() ? nil : work
    }

    /// The hidden variants last: a new precipitate or relationship shows every variant again. A precipitate whose structure does not rebuild
    /// to the same in this version is left out, with everything about it.
    package func restore(_ work: ImageWork.Precipitate) {
        steps.forget()
        let structure = work.structure?.structure()
        let isWhole = structure?.fingerprint == work.structure?.fingerprint
        setPrecipitate(isWhole ? structure.map { Precipitate(name: work.name ?? "", structure: $0) } : nil)
        setRelationship(isWhole ? work.relationship : nil)
        for variant in hidden where !work.hidden.contains(variant) { setHidden(variant, false) }
        for variant in work.hidden where isWhole { setHidden(variant, true) }
        isShown = isWhole && work.isShown
        doubleDiffraction = work.doubleDiffraction
    }
}
