//
//  ImageWork.swift
//  Role: the work done on one open image as it is kept (#1378): the frame shown, the Databar switch, and the FFT, Diffraction and
//        Particles work, taken from the item's owners and given back to them when the file opens again. The marks and the scale set by hand
//        are not here: they are the session file's, saved by the person.
//

import DiffractoCore
import DiffractoScattering
import Foundation
import ImagoCore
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
}

extension OpenItem {
    /// The section of the file's record this image's work is in: one of its own for each image of a file that holds several.
    package var workSection: String {
        guard let part, !part.isMain else { return "image" }
        return "image-" + part.id
    }

    /// Whether the app keeps this image's work: a file's, not a demo's or a simulation's (which has its own file).
    package var keepsWork: Bool { !DemoDocuments.isDemo(url) }

    /// What the person did on this image; nil when nothing.
    package var work: ImageWork? {
        if let workToRestore { return workToRestore }
        var work = ImageWork()
        if requestedFrame > 0 { work.frame = requestedFrame }
        if keepsDatabar { work.keepsDatabar = true }
        work.fft = fft.work
        work.diffraction = diffraction.work
        work.particles = particles.work
        work.holder = diffractionHolder.work
        work.powder = diffractionPowder.work
        work.precipitate = diffractionVariants.work
        return work == ImageWork() ? nil : work
    }

    /// Gives the image back its work, once its first read has answered: the frame and the databar first, as everything else is about the
    /// picture they give, then each room. Returns when the diffraction pattern's fits have landed; the FFT room makes its products when it
    /// shows the file.
    package func restore(_ work: ImageWork, in items: OpenItems) async {
        workToRestore = work
        if let frame = work.frame, frame != self.frame {
            items.showFrame(self, to: frame)
            await frameShown()
        }
        if work.keepsDatabar == true { await setKeepsDatabar(true)?.value }
        // The file was closed, or its pixels sent cold, meanwhile.
        guard let image = session.image else { return }
        if let kept = work.fft { fft.restore(kept) }
        if let kept = work.particles { particles.restore(kept, on: image, databarRows: databarRowsLeftOut) }
        if let kept = work.holder { diffractionHolder.restore(kept) }
        if let kept = work.powder { diffractionPowder.restore(kept) }
        if let kept = work.precipitate { diffractionVariants.restore(kept) }
        let pattern = work.diffraction.map { diffraction.restore($0, on: image) }
        workToRestore = nil
        await pattern?.value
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
