//
//  FFTSavedWork.swift
//  Role: the FFT room's work on one file as it is kept (#1378): the region, what is done before the transform, the spots' bins and
//        whether each is in the mask, the settings, and which products were made. No spectrum, picture or measured number is kept: the
//        room makes them again from the same pixels, so they come back the same, or as a later version of the app measures them.
//        `FFTAnalysis.work` takes it and `FFTAnalysis.restore(_:)` sets it.
//

import ImagoCore
import ImagoFFT
import ImagoFilters
import TEMCore

/// The defaults are the room as a file opens: a value equal to `FFTSavedWork()` is no work.
package nonisolated struct FFTSavedWork: Codable, Equatable, Sendable {
    /// A filter run that took longer than this is not made again by itself.
    package static let quickSeconds = 10.0

    package struct Region: Codable, Equatable, Sendable {
        package var row, column, height, width: Int
        package init(_ crop: PixelCrop) { row = crop.row; column = crop.col; height = crop.height; width = crop.width }
        package var crop: PixelCrop { PixelCrop(row: row, col: column, height: height, width: width) }
    }

    package struct Preprocess: Codable, Equatable, Sendable {
        package var window = FFTPreprocess.Window.none.rawValue
        /// The Gaussian σ, px; nil without smoothing.
        package var gaussianSigma: Double?
        /// The low σ of the difference of Gaussians; nil when that is not the band-pass.
        package var differenceSigma: Double?
        /// The Butterworth cutoff; nil when that is not the band-pass.
        package var butterworthCutoff: Double?
        package var isHighPass = false

        package init(_ settings: FFTPreprocess = FFTPreprocess()) {
            window = settings.window.rawValue
            if case .gaussian(let sigma) = settings.smoothing { gaussianSigma = sigma }
            switch settings.bandpass {
            case .none: break
            case .differenceOfGaussians(let sigma): differenceSigma = sigma
            case .butterworth(let cutoff, let highPass): butterworthCutoff = cutoff; isHighPass = highPass
            }
        }

        package var settings: FFTPreprocess {
            let bandpass: FFTPreprocess.Bandpass = if let differenceSigma {
                .differenceOfGaussians(lowSigma: differenceSigma)
            } else if let butterworthCutoff {
                .butterworth(cutoff: butterworthCutoff, highPass: isHighPass)
            } else {
                .none
            }
            return FFTPreprocess(window: .init(rawValue: window) ?? .none, smoothing: gaussianSigma.map { .gaussian(sigma: $0) } ?? .none,
                                 bandpass: bandpass)
        }
    }

    package struct Finder: Codable, Equatable, Sendable {
        package var minDistance, count, centreExclusion: Int
        package var thresholdFraction: Double
        /// Nil in a record made before spots were told from the noise: that work reopens with the strongest ones, as it was found.
        package var method: String?

        package init(_ settings: FFTSpotFinder.Settings = .init()) {
            minDistance = settings.minDistance; count = settings.count; centreExclusion = settings.centreExclusion
            thresholdFraction = settings.thresholdFraction
            method = settings.method.rawValue
        }

        package var settings: FFTSpotFinder.Settings {
            var settings = FFTSpotFinder.Settings()
            settings.minDistance = minDistance; settings.count = count; settings.centreExclusion = centreExclusion
            settings.thresholdFraction = thresholdFraction
            settings.method = method.map { .init(rawValue: $0) ?? settings.method } ?? .strongest
            return settings
        }
    }

    package struct Spot: Codable, Equatable, Sendable {
        package var number, row, column: Int
        package var inMask: Bool
        package var contrast: Float?
        package var falseAlarms: Double?
        package init(_ spot: FFTSpot) {
            number = spot.number; row = spot.row; column = spot.col; inMask = spot.inMask; contrast = spot.contrast; falseAlarms = spot.falseAlarms
        }
    }

    package struct Filter: Codable, Equatable, Sendable {
        package var delta, step, ro, lowFrequencyPercent: Double
        package var cycles, order: Int
        package var smoothing: Bool

        package init(_ p: HRTEMFilter.Parameters = .defaults) {
            delta = p.delta; step = p.step; ro = p.ro; lowFrequencyPercent = p.lowFrequencyPercent
            cycles = p.cycles; order = p.order; smoothing = p.smoothing
        }

        package var parameters: HRTEMFilter.Parameters {
            var p = HRTEMFilter.Parameters.defaults
            p.delta = delta; p.step = step; p.ro = ro; p.lowFrequencyPercent = lowFrequencyPercent
            p.cycles = cycles; p.order = order; p.smoothing = smoothing
            return p
        }
    }

    package var region: Region?
    package var preprocess = Preprocess()
    package var finder = Finder()
    /// Nil: the spots are the ones the room finds itself, or there are none; empty: the person removed them all.
    package var spots: [Spot]?
    package var maskRadius = FFTMask.defaultRadius
    package var maskEdge = FFTMask.defaultEdge
    package var filter = Filter()
    package var strainReference = FFTStrainReference.whole.rawValue
    package var windowLow: Float?
    package var windowHigh: Float?
    /// The source pane's view (`FFTAnalysis.SourceView`).
    package var view = FFTAnalysis.SourceView.original.rawValue
    package var isFiltered = false
    /// How long the filter run took, or had gone on for when the file closed; nil without one.
    package var filterSeconds: Double?
    package var isStrained = false

    package init() {}
}

extension FFTSavedWork {
    /// The seconds to keep for a filter run. One made again keeps those it had, so the record stays as it was, unless it proves long: a run the
    /// person left early was kept with too few.
    package nonisolated static func filterSeconds(took: Double, isMadeAgain: Bool, before: Double?) -> Double? {
        isMadeAgain && took <= quickSeconds ? before : took
    }

    /// What stands on another picture of the same file (a frame of a stack, or one with its databar): the settings and the region, without
    /// the spots marked and what was made from them.
    nonisolated var forAnotherPicture: FFTSavedWork {
        let fresh = FFTSavedWork()
        var work = self
        work.spots = fresh.spots; work.isFiltered = fresh.isFiltered; work.filterSeconds = nil; work.isStrained = fresh.isStrained; work.view = fresh.view
        return work
    }
}
