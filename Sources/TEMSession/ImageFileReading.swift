//
//  ImageFileReading.swift
//  Role: the read of one image file for `OpenItems`, on the Mac and on iPad: the file, its metadata, the databar left out, the display
//        copy, the row's thumbnail, the pixels' identity, what the session file beside it holds and a bookmark, all off the main actor.
//

import FormatoCore
import Foundation
import ImagoCore
import TEMBase
import TEMCore
import TEMImages

package nonisolated enum ImageFileReading {
    /// The read `OpenItems` asks for, off the main actor: a re-read resolves the item's bookmark (a stale one is made
    /// again) and holds its scope for the read; a first read uses the URL the sandbox just granted. The read itself is
    /// `read(_ url:)`; then the row's thumbnail from the display copy, and the bookmark, made inside the live scope.
    /// It ends early, at each boundary, when the item was closed or the selection left it.
    @concurrent
    package static func read(_ request: ReadRequest) async throws -> OpenedImage {
        // The generated demo image is answered from memory (`--demo-fixture`), through the same item, row and canvas as a file.
        if DemoDocuments.isDemo(request.url) {
            let name = request.url.lastPathComponent
            let image = DemoDocuments.isSimulation(request.url) ? DemoDocuments.simulationCanvas(name: name)
                : DemoDocuments.isHRTEM(request.url) ? DemoDocuments.hrtemPlaceholder(name: name)
                : DemoDocuments.isSTEM(request.url) ? DemoDocuments.stemPlaceholder(name: name, computing: false)
                : DemoDocuments.isCBED(request.url) ? DemoDocuments.cbedPlaceholder(name: name)
                : request.url == DemoDocuments.patternURL ? DemoDocuments.diffractionPattern() : DemoDocuments.lattice()
            let canvas = canvas(for: image)
            return OpenedImage(image: image, canvas: canvas, metadata: AcquisitionMetadata(), url: request.url,
                               thumbnail: canvas.thumbnail(maxSide: Thumbnail.defaultMaxSide),
                               bookmark: nil)
        }
        var url = request.url
        if let bookmark = request.bookmark {
            url = try SecurityScopedBookmark.resolve(bookmark, mayAsk: true).url
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        try Task.checkCancellation()
        request.stage(.reading)
        // The session file's name and grant: the file's, or this image's own in a file of several.
        let sessionSource = request.part?.sessionSource(of: url) ?? url
        // A multi-page TIFF, a DigitalMicrograph image stack, a NumPy array of images, a Velox frame series or a HyperSpy image series opens as a stack read on demand: its
        // first frame now, the others one at a time later, with the sandbox scope held for the source's life (it is read long after this open).
        if request.bookmark == nil, let stack = try stack(at: url, part: request.part) {
            // An SEM vendor record calibrates a stack's frames (a Zeiss series); the databar is not cut from a stack.
            let sem = SEMImageMetadata.read(path: url.path)
            let frame0 = try stack.frame(0)
            let first = sem?.calibrated(frame0) ?? frame0
            request.stage(.preparing)
            let canvas = canvas(for: first)
            // The stack's identity (its first frame's pixels, the stack as the object, so a mark drawn on any frame is the stack's
            // and restores with it) and what the sidecar beside it makes of it, as for a single image. Inside the live scope.
            let size = byteCount(of: url)
            let identity = stack.identity(firstFrame: first, fileByteSize: size)
            let kept = request.keptMarks?.marks(ofFileAt: url)
            let sidecar = SessionGrants.outcome(source: sessionSource, opened: identity, image: first).with(kept, opened: identity, image: first) {
                SessionGrants.contents(source: sessionSource)
            }
            return OpenedImage(image: first, canvas: canvas,
                               metadata: AcquisitionMetadata.read(path: url.path, veloxImage: request.part?.id), url: url,
                               thumbnail: canvas.thumbnail(maxSide: Thumbnail.defaultMaxSide),
                               bookmark: nil, identity: identity, sidecar: sidecar, stack: stack,
                               hasGrant: SessionGrants.bookmark(forSource: sessionSource) != nil, sem: sem,
                               leavesKeptMarks: kept.map { $0.restored(on: identity, x: first.x, y: first.y) == nil } ?? false)
        }
        let (picture, metadata, sem, cut) = try decode(url, part: request.part, keepsDatabar: request.keepsDatabar)
        try Task.checkCancellation()
        request.stage(.preparing)
        // The display copy and its thumbnail, and the identity of the pixels just read (what saved marks describe), side by side:
        // each passes over every pixel, and on a 19433 × 19320 SEM TIFF each is seconds (macEM#562).
        let size = byteCount(of: url)
        let kept = request.bookmark == nil ? request.keptMarks?.marks(ofFileAt: url) : nil
        // Marks saved on the picture with its databar in it (by a version that did not find the databar, or with the switch off) belong
        // to that picture: the file opens on it, its Databar switch off.
        let marked = request.bookmark == nil && !request.keepsDatabar ? wholePicture(markedAt: sessionSource, kept: kept, scan: picture, cut: cut, size: size) : nil
        let image = marked ?? picture
        let keepsDatabar = request.keepsDatabar || marked != nil
        async let display = Self.display(of: image)
        async let identified = SessionSourceIdentity.of(image, fileByteSize: size)
        let (canvas, thumbnail) = await display
        let identity = await identified
        try Task.checkCancellation()
        // For a file's first read only (a cold item's re-read never restores): what the sidecar beside it makes of it. Inside the
        // live scope.
        if request.bookmark == nil { request.stage(.checkingMarks) }
        let sidecar = request.bookmark == nil
            ? SessionGrants.outcome(source: sessionSource, opened: identity, image: image).with(kept, opened: identity, image: image, turned: {
                // The marks kept decide the picture; the session file may be of the other one, with the databar or without.
                guard let cut else { return .none }
                let other = keepsDatabar ? cut.scan(of: image) : cut.whole(with: image)
                return SessionGrants.outcome(source: sessionSource, opened: SessionSourceIdentity.of(other, fileByteSize: size), image: other)
            }, file: { SessionGrants.contents(source: sessionSource) }) : SidecarOutcome.none
        try Task.checkCancellation()
        // Another maker's record in the file: its scale is in no text file.
        let hasRecord = sem != nil || !metadata.isEmpty
        let closedScaleFile = image.x?.isCalibrated == true || hasRecord ? nil : SEMTextFile.closed(beside: url)
        // Nil when none can be made: the item then keeps its pixels for its life (`OpenItems`' memory rule).
        let bookmark = try? SecurityScopedBookmark.make(for: url)
        return OpenedImage(image: image, canvas: canvas, metadata: metadata, url: url,
                           thumbnail: thumbnail, bookmark: bookmark, identity: identity, sidecar: sidecar,
                           hasGrant: SessionGrants.bookmark(forSource: sessionSource) != nil, sem: sem,
                           databar: keepsDatabar ? nil : cut.map { Self.canvas(for: $0.strip) }, databarCut: cut, keepsDatabar: keepsDatabar,
                           leavesKeptMarks: kept.map { $0.restored(on: identity, x: image.x, y: image.y) == nil } ?? false,
                           closedScaleFile: closedScaleFile)
    }

    /// The size of the file at `url`; of a `.zspy` folder, which states none, the size of its files.
    private static func byteCount(of url: URL) -> Int64 {
        Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? LinkedFile.byteCount(ofFileAt: url) ?? 0)
    }

    /// The frames of the file at `url` when it is a stack read on demand (a multi-page TIFF, a DigitalMicrograph image stack, a NumPy array of images,
    /// a HyperSpy image series; the image `part` names of a Velox file, a frame series), with its sandbox scope held; nil for a single image.
    private static func stack(at url: URL, part: VeloxImagePart?) throws -> ImageStackSource? {
        switch url.pathExtension.lowercased() {
        case "tif", "tiff", "dm3", "dm4", "npy": try ImageStackSource.open(path: url.path, hold: ScopeHold(url: url))
        case "emd": ImageStackSource.openVelox(path: url.path, image: part?.id, hold: ScopeHold(url: url))
        case "hspy", "zspy", "h5", "hdf5": ImageStackSource.openHyperSpy(path: url.path, hold: ScopeHold(url: url))
        default: nil
        }
    }

    /// `scan` with its databar back, when the marks the app kept, or else those in the session file of `source`, were drawn on that picture;
    /// nil otherwise. The whole picture is made only for a file with a databar and marks.
    private static func wholePicture(markedAt source: URL, kept: KeptMarks?, scan: CalibratedImage, cut: ImageDatabar?, size: Int64) -> CalibratedImage? {
        guard let cut else { return nil }
        if let kept {
            // The marks kept are the ones shown: their picture decides.
            if kept.restored(on: SessionSourceIdentity.of(scan, fileByteSize: size), x: scan.x, y: scan.y) != nil { return nil }
            let whole = cut.whole(with: scan)
            if kept.restored(on: SessionSourceIdentity.of(whole, fileByteSize: size), x: whole.x, y: whole.y) != nil { return whole }
        }
        guard let sidecar = try? SessionSidecarFile.sidecarURL(forSource: source),
              FileManager.default.fileExists(atPath: sidecar.path) else { return nil }
        let whole = cut.whole(with: scan)
        guard case .restored = SessionGrants.outcome(source: source, opened: SessionSourceIdentity.of(whole, fileByteSize: size), image: whole)
        else { return nil }
        return whole
    }

    /// One frame of an open stack: the page's pixels and the canvas, off the main actor. The stack holds its own scope.
    @concurrent
    package static func readFrame(_ stack: ImageStackSource, _ frame: Int) async throws -> OpenedImage {
        let interval = Signposts.begin("stack.frame"); defer { Signposts.end(interval) }
        try Task.checkCancellation()
        let sem = SEMImageMetadata.read(path: stack.url.path)
        let page = try stack.frame(frame)
        let image = sem?.calibrated(page) ?? page
        try Task.checkCancellation()
        let canvas = canvas(for: image)
        // The sidebar's thumbnail follows the frame shown (it was the first frame's before).
        let thumbnail = canvas.thumbnail(maxSide: Thumbnail.defaultMaxSide)
        return OpenedImage(image: image, canvas: canvas, metadata: stack.acquisition, url: stack.url, thumbnail: thumbnail, bookmark: nil, sem: sem)
    }

    /// The whole read: the file (the sandbox scope is held only while it is read; a 2D image is read whole), what the
    /// same file records about the acquisition (inside the same scope; it never throws, an unreadable record is
    /// empty), the SEM vendor record applied to the image (a Zeiss or Tescan pixel size the TIFF reader left out), the
    /// databar cut off (`ImageDatabar`: the record's rows, or found from the pixels), so every number of the room is of the scan,
    /// then the pixels the canvas uploads, and the cut rows' own canvas, which the pane draws under the picture when the databar is shown (design §3).
    @concurrent
    package static func read(_ url: URL) async throws
        -> (CalibratedImage, CanvasPixels, AcquisitionMetadata, SEMImageMetadata?, CanvasPixels?) {
        let (opened, metadata, sem, cut) = try decode(url)
        return (opened, canvas(for: opened), metadata, sem, cut.map { canvas(for: $0.strip) })
    }

    /// `read(_ url:)` up to the image: the file, its acquisition record, the SEM record applied and the databar, cut off the image
    /// unless `keepsDatabar`; the canvases are the caller's, so the open can make the image's beside the identity.
    package static func decode(_ url: URL, part: VeloxImagePart? = nil, keepsDatabar: Bool = false) throws
        -> (CalibratedImage, AcquisitionMetadata, SEMImageMetadata?, ImageDatabar?) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        // A TIA file is read with the other files of its acquisition: the folder granted for it is held for the read (`FolderGrants`).
        let folder = FolderGrants.hold(forFolderOf: url)
        defer { folder?.release() }
        let interval = Signposts.begin("open.image"); defer { Signposts.end(interval) }
        let opened = try ImageOpening.openNow(path: url.path, veloxImage: part?.id)
        let metadata = AcquisitionMetadata.read(path: url.path, veloxImage: part?.id)
        let sem = SEMImageMetadata.read(path: url.path)
        let whole = sem?.calibrated(opened) ?? opened
        guard let cut = ImageDatabar.cut(from: whole, sem: sem) else { return (whole, metadata, sem, nil) }
        return (keepsDatabar ? whole : cut.scan, metadata, sem, cut.databar)
    }

    /// The canvas of `image` and the row's thumbnail made from it, off the caller's context.
    @concurrent
    package static func display(of image: CalibratedImage) async -> (CanvasPixels, Thumbnail?) {
        let canvas = canvas(for: image)
        return (canvas, canvas.thumbnail(maxSide: Thumbnail.defaultMaxSide))
    }

    /// The pixels the canvas uploads (an 8- or 16-bit image's at their own bit depth, #566), their range and the histogram of the
    /// raw pixels.
    package static func canvas(for image: CalibratedImage) -> CanvasPixels {
        CanvasPixels.make(image: image)
    }

    /// "Opened Au_rings.dm4 — 2048 × 2048 px, 0.0123 nm/px" (a metre axis in nm, µm or mm: `DisplaySampling`).
    package static func openedLine(_ image: CalibratedImage) -> String {
        let size = "\(image.width) × \(image.height) px"
        if let q = UnitDisplay.reciprocalAngstromsPerPixel(image.x) {
            return "Opened \(image.fileName) — \(size), \(UnitDisplay.number(q)) Å⁻¹/px"
        }
        guard let x = image.x, x.isCalibrated else {
            return "Opened \(image.fileName) — \(size), not calibrated"
        }
        let pixel = UnitDisplay.pixelSize(x.scale, unit: x.unit)
        return "Opened \(image.fileName) — \(size), \(pixel.number) \(pixel.unit)/px"
    }
}
