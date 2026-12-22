//
//  ImageSession.swift
//  Role: the one owner of the open image — what was read, from where, and whether a read is running.
//        The read itself happens off the main actor (`AppState.read`, which calls TEMCore's
//        `ImageOpening.openNow` and `AcquisitionMetadata.read(path:)`); this owner only publishes its result, and
//        only the result of the latest open: an earlier, slower read that finishes second is dropped, never shown
//        over the newer image, and its failure is not reported over it either. The image and what its file records
//        about the acquisition (and, for an SEM TIFF, its vendor record) are published together under the one token, so the
//        metadata held is always the held image's own.
//

import Foundation
import Observation
import FormatoCore
import ImagoCore
import TEMCore

@Observable
package final class ImageSession {
    package private(set) var image: CalibratedImage?
    /// The axes the file of `image` states, whatever scale was set by hand since (#1317): the Info panel's, and what Use the File's
    /// Calibration goes back to.
    package private(set) var fileX: AxisCalibration?
    package private(set) var fileY: AxisCalibration?
    /// The file's own notes, without the hand scale's sentence.
    @ObservationIgnored private var fileNotes: [String] = []
    /// The pixel size set by hand that `image` is measured with; nil while it has the file's calibration.
    package private(set) var handScale: HandScale?
    /// What the file of `image` records about how it was acquired; empty ("not recorded" in every
    /// field) when there is no image or the file records nothing. Set with `image`, by the same open, never apart.
    package private(set) var metadata = AcquisitionMetadata()
    /// What the file records as an SEM image (vendor tag, pixel size, working distance, databar); nil for a TEM file. Set with
    /// `image`, by the same open, never apart.
    package private(set) var sem: SEMImageMetadata?
    /// The file the image came from (the sandbox granted it by the open panel or Finder).
    package private(set) var url: URL?
    package private(set) var isLoading = false
    /// Counts every change of `image`: a published open (a file, a frame of a stack, a computed image such as a CBED pattern at another
    /// thickness) and a release. A view that draws the pixels keys its work on it, since a new image of the same size is still new
    /// pixels (#1003: the Diffraction room and the door's picture kept a CBED pattern's first thickness).
    package private(set) var generation = 0
    @ObservationIgnored private var latestOpen = 0

    package init() {}

    /// Starts an open and returns its token; any open still running is superseded.
    package func beginOpen() -> Int {
        latestOpen &+= 1
        isLoading = true
        return latestOpen
    }

    /// Publishes the open `token` started: the image, its file and the file's acquisition metadata, together. Returns
    /// false, changing nothing, when a later open superseded it. `metadata` has no default: an open that forgets it
    /// would leave the previous file's values under the new image.
    @discardableResult
    package func finishOpen(_ token: Int, image: CalibratedImage, url: URL, metadata: AcquisitionMetadata, sem: SEMImageMetadata?,
                            handScale: HandScale? = nil) -> Bool {
        guard token == latestOpen else { return false }
        fileX = image.x
        fileY = image.y
        fileNotes = image.notes
        self.handScale = handScale
        self.image = handScale.map(image.withHandScale) ?? image
        self.url = url
        self.metadata = metadata
        self.sem = sem
        generation &+= 1
        isLoading = false
        return true
    }

    /// The held image as its file states it: without the scale set by hand and its sentence.
    package var fileImage: CalibratedImage? {
        image.map {
            CalibratedImage(width: $0.width, height: $0.height, stored: $0.stored, x: fileX, y: fileY,
                            fileName: $0.fileName, source: $0.source, voltage: $0.voltage, notes: fileNotes)
        }
    }

    /// Measures the held image with `scale` on both axes, or, given nil, with the file's own calibration again. The pixels are
    /// the same; `generation` counts it, since every length drawn from the image changes.
    package func setHandScale(_ scale: HandScale?) {
        guard let file = fileImage, scale != handScale else { return }
        handScale = scale
        self.image = scale.map(file.withHandScale) ?? file
        generation &+= 1
    }

    /// Lets go of the image and its records, and drops any open still running: the file was closed or went cold. The object may outlive
    /// this (a SwiftUI binding held by a control can keep it), so the pixels must not live as long as it does (#562: a closed 375 MB SEM
    /// TIFF's image stayed reachable that way).
    package func release() {
        latestOpen &+= 1
        image = nil
        generation &+= 1
        fileX = nil
        fileY = nil
        fileNotes = []
        handScale = nil
        metadata = AcquisitionMetadata()
        sem = nil
        url = nil
        isLoading = false
    }

    /// Ends the open `token` started without an image; the image already shown stays. Returns false, changing
    /// nothing, when a later open superseded it — its failure is then no longer the user's news.
    @discardableResult
    package func failOpen(_ token: Int) -> Bool {
        guard token == latestOpen else { return false }
        isLoading = false
        return true
    }
}
