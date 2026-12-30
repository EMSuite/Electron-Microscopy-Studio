//
//  OpenItems.swift
//  Role: the one owner of the files open in the window — the ordered list, which one is selected,
//        and for each item its own ImageSession, ImagePresentation and viewport, so switching restores what the
//        reader left. Opening a batch, closing, selecting, stepping with wrap, and the memory rule (a byte budget
//        that sends the least recently selected items cold) are decided here as plain operations on values.
//
//        No file is touched here and no pixel is read: the read arrives as an injected `ImageReader` (the app
//        passes `AppState.read`; a test passes a fake) and the file identity as an injected closure
//        (`FileIdentity.of`, which asks the file system for the file's name only, never its bytes). Reads run one at
//        a time, in the order asked, so the transient peak of a batch is one read, not twenty; a read the selection
//        has left (a re-read of an evicted item) or the user has closed is cancelled — the reader ends at its next
//        cancellation check, which is what frees the queue — and whatever it answers anyway is dropped, never
//        published; and no read ever moves the selection. The file read may be where its bookmark resolved to, not
//        where it was opened: the answer names it, and the item (its URL, its identity) follows.
//
//        A cold item keeps its row: the summary (size, calibration) and the thumbnail the reader made, a few tens of
//        kilobytes; the pixels are the part that goes. The selected item is stored, not looked up in the list, so
//        a view that reads it is told when the selection changes and not when an unrelated file is opened or closed.
//
//        Neither a thumbnail nor a pixel is made here. The `Thumbnail` value and its pure maker (`Thumbnail.make`: a
//        box average of the finite pixels, 96 px at most) are ImagoKit's (ImagoCore, 0.4.0); the reader the app injects
//        builds it off the main actor, from the display-normalised pixels it has just made.
//
//        Isolation: this module is MainActor by default, so the owners and the items are MainActor; the values that
//        cross to the reader (and the pure rules) are `nonisolated`, Sendable and carry no state of their own.
//

import CoreGraphics
import Foundation
import Observation
import FormatoCore
import ImagoCore
import ShellUndo
import TEMCore

// MARK: - Values

/// The committed zoom and pan of an item's pane, in the types `ZoomPan` uses so a round trip changes no bit. The live
/// gesture values stay in the pane's `@State`; the pane writes here when a gesture ends and starts from here.
package nonisolated struct ImageViewport: Sendable, Equatable {
    package var zoom: CGFloat
    package var offset: CGSize

    package static let initial = ImageViewport(zoom: 1, offset: .zero)

    package init(zoom: CGFloat, offset: CGSize) {
        self.zoom = zoom
        self.offset = offset
    }
}

/// The file system's opaque identifier of a file (`fileResourceIdentifier`), compared with `isEqual` as its documentation
/// says. The object is an immutable value (NSCopying, NSSecureCoding), which is why it may cross actors.
package nonisolated struct ResourceIdentifier: @unchecked Sendable, Equatable {
    private let object: NSObject

    package init(_ object: NSObject) { self.object = object }

    package static func == (lhs: ResourceIdentifier, rhs: ResourceIdentifier) -> Bool { lhs.object.isEqual(rhs.object) }
}

/// Which file an item is, independent of how its URL was spelled. The file system's own answer (`fileResourceIdentifier`:
/// equal for one path, a symlink's target and a hard link, not stable across restarts — which an in-memory list does not
/// need) decides when both sides have one; otherwise the resolved path does.
package nonisolated struct FileIdentity: Sendable {
    /// The path with symlinks and `..` resolved.
    package let path: String
    /// The identifier of the resolved file; nil when the file system did not answer.
    package let resourceID: ResourceIdentifier?

    package init(path: String, resourceID: ResourceIdentifier? = nil) {
        self.path = path
        self.resourceID = resourceID
    }

    /// Whether the two name one file. Two files of the same name in two folders are two; two spellings of one path
    /// (`dir/sub/../a.dm4`, a symlink to it) and a hard link to it are one.
    package func isSameFile(as other: FileIdentity) -> Bool {
        if let mine = resourceID, let theirs = other.resourceID { return mine == theirs }
        return path == other.path
    }

    /// The identity of `url`. Asks the file system for the resolved path and the file's identifier; reads no bytes.
    /// The identifier is read from the resolved file (a symlink's own identifier is the link's, not its target's).
    package static func of(_ url: URL) -> FileIdentity {
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL
        let identifier = (try? resolved.resourceValues(forKeys: [.fileResourceIdentifierKey]))?.fileResourceIdentifier
        return FileIdentity(path: resolved.path, resourceID: (identifier as? NSObject).map(ResourceIdentifier.init))
    }
}

/// What a cold item keeps of its image: the size and calibration its row shows, and the thumbnail the reader made
/// (the pixels are gone).
package nonisolated struct ImageSummary: Sendable, Equatable {
    package let width: Int
    package let height: Int
    package let fileName: String
    package let x: AxisCalibration?
    package let y: AxisCalibration?
    /// Nil when the reader made none.
    package let thumbnail: Thumbnail?

    package init(_ image: CalibratedImage, thumbnail: Thumbnail?) {
        width = image.width
        height = image.height
        fileName = image.fileName
        x = image.x
        y = image.y
        self.thumbnail = thumbnail
    }
}

/// Where an open stands, as the reader reports it: the pane under "Opening image" says which step runs, so a file that takes
/// minutes (a 375 MB SEM TIFF, macEM#562) does not look stuck. In the order a read takes them.
package nonisolated enum OpenStage: Int, Sendable, Comparable {
    /// The file is read and decoded.
    case reading
    /// The display copy, the row's thumbnail and the pixels' identity are made.
    case preparing
    /// The sidecar beside the file is read for saved marks.
    case checkingMarks

    package static func < (a: OpenStage, b: OpenStage) -> Bool { a.rawValue < b.rawValue }

    /// The line the opening pane shows.
    package var sentence: String {
        switch self {
        case .reading: "Reading the file"
        case .preparing: "Preparing the display"
        case .checkingMarks: "Checking for saved marks"
        }
    }
}

/// One read the reader is asked for.
package nonisolated struct ReadRequest: Sendable {
    package let url: URL
    /// The item's security-scoped bookmark, for the re-read of an evicted item (the reader resolves it, re-making a
    /// stale one, and scopes the read); nil for a file's first read, whose URL the sandbox granted just now.
    package let bookmark: Data?
    /// The image to read of a Velox file that holds several; nil for any other file.
    package let part: VeloxImagePart?
    /// The Databar switch of the item is off (#1315): the picture is read with its databar in it.
    package let keepsDatabar: Bool
    /// Told, from the reader's own context, each time the read moves to a later stage (`OpenItem.openStage`).
    package let stage: @Sendable (OpenStage) -> Void
    /// Where the marks the app kept for the image are; nil for a file opened without them, and for a re-read.
    package let keptMarks: KeptMarksPlace?

    package init(url: URL, bookmark: Data?, part: VeloxImagePart? = nil, keepsDatabar: Bool = false, keptMarks: KeptMarksPlace? = nil,
                 stage: @escaping @Sendable (OpenStage) -> Void = { _ in }) {
        self.url = url
        self.bookmark = bookmark
        self.part = part
        self.keepsDatabar = keepsDatabar
        self.keptMarks = keptMarks
        self.stage = stage
    }
}

/// What a read answers. No default on `url` or `thumbnail`: a reader that forgets either would leave the item with the
/// previous read's.
package nonisolated struct OpenedImage: Sendable {
    package let image: CalibratedImage
    /// The display-normalised pixels the canvas uploads.
    package let canvas: CanvasPixels
    package let metadata: AcquisitionMetadata
    /// The SEM vendor record of a Thermo, Zeiss or Tescan TIFF, its axes already on `image`; nil otherwise.
    package let sem: SEMImageMetadata?
    /// The canvas of the databar rows cut off `image` (`ImageDatabar.strip`), which the pane draws under the picture when
    /// the databar is shown; nil when nothing was cut.
    package let databar: CanvasPixels?
    /// The databar found in the file, from its record or its pixels (#1315), cut off `image` or not; nil when there is none.
    package let databarCut: ImageDatabar?
    /// `image` holds the databar: the Databar switch is off, or the marks saved beside the file were drawn on the whole picture.
    package let keepsDatabar: Bool
    /// The file that was read: the request's URL, or where its bookmark resolved to when the file has moved since
    /// (the item then follows it, so opening the file at its new path selects the item instead of making another).
    package let url: URL
    /// The row's picture, made by the reader off the main actor from `canvas`; nil when it made none.
    package let thumbnail: Thumbnail?
    /// The bookmark made (or re-made) inside the live scope; nil when none could be made, and then the item is never
    /// evicted — its pixels are the only copy.
    package let bookmark: Data?
    /// The identity of the pixels just read, made off the main actor by the reader;
    /// nil for a reader that makes none (a test's).
    package let identity: SessionSourceIdentity?
    /// What the sidecar beside the file made of this read, decided off the main actor. Only a file's first read acts on it.
    package let sidecar: SidecarOutcome
    /// Marks the app kept for the file that are not shown on this picture: they stay as they are.
    package let keptMarksLeft: KeptMarksLeft?
    /// Set when the file is an image stack read on demand: `image` is its first frame and the item keeps the source, which reads the
    /// others one at a time (`OpenItems.showFrame`). Such an item has no bookmark, so it is never evicted: only one frame is resident.
    package let stack: ImageStackSource?
    /// Whether a grant for the session file is stored after this read (its first read may drop one that no longer
    /// resolves); nil leaves the item's `hasGrant` as it was.
    package let hasGrant: Bool?
    /// The text file that may hold the scale of a picture without one, when the system does not let the app read it (`SEMTextFile.closed`).
    package let closedScaleFile: String?
    /// The measured image that stands beside a computed one in `image` (Place Beside); nil for any other image.
    package let beside: Beside?

    /// What the pair's contrast takes from its measured image: the file's notes (which rule it opens on), and which image it is.
    package nonisolated struct Beside: Sendable, Equatable {
        package let notes: [String]
        /// Of the pixels, so the same image read again is the same one.
        package let key: String?

        package init(notes: [String], key: String?) {
            self.notes = notes
            self.key = key
        }
    }

    package init(image: CalibratedImage, canvas: CanvasPixels, metadata: AcquisitionMetadata,
                 url: URL, thumbnail: Thumbnail?, bookmark: Data?,
                 identity: SessionSourceIdentity? = nil, sidecar: SidecarOutcome = .none, stack: ImageStackSource? = nil,
                 hasGrant: Bool? = nil, sem: SEMImageMetadata? = nil, databar: CanvasPixels? = nil,
                 databarCut: ImageDatabar? = nil, keepsDatabar: Bool = false, beside: Beside? = nil, keptMarksLeft: KeptMarksLeft? = nil,
                 closedScaleFile: String? = nil) {
        self.beside = beside
        self.keptMarksLeft = keptMarksLeft
        self.closedScaleFile = closedScaleFile
        self.sem = sem
        self.databar = databar
        self.databarCut = databarCut
        self.keepsDatabar = keepsDatabar
        self.stack = stack
        self.hasGrant = hasGrant
        self.identity = identity
        self.sidecar = sidecar
        self.image = image
        self.canvas = canvas
        self.metadata = metadata
        self.url = url
        self.thumbnail = thumbnail
        self.bookmark = bookmark
    }
}

/// The read, off the main actor. It ends early when its task is cancelled — an item closed, or a re-read the selection
/// left — by checking `Task.checkCancellation()` at its boundaries: after the file is read, before the display copy
/// and the thumbnail are made, before the bookmark. The queue waits for a read to end (reads run one at a time, so a
/// batch's peak is one), and a read that never checks holds the queue until it is done; its answer is dropped all the
/// same.
package typealias ImageReader = @concurrent @Sendable (ReadRequest) async throws -> OpenedImage

/// The read of one frame of an open image stack, off the main actor; its `OpenedImage` carries the frame's image, canvas and
/// metadata (no bookmark, identity or sidecar).
package typealias FrameReader = @concurrent @Sendable (ImageStackSource, Int) async throws -> OpenedImage

// MARK: - Memory rule

/// What an item holds in memory, from its size alone.
package nonisolated enum ResidentBytes {
    /// The pixels (4 bytes each) and the display copy (4 bytes each).
    package static let warmBytesPerPixel = 8
    /// Warm plus the `r32Float` texture of the pane (4 bytes each).
    package static let selectedBytesPerPixel = 12

    /// 8·W·H for a warm item, 12·W·H for the selected one: 128 and 192 MiB for a 4096² image.
    package static func estimate(width: Int, height: Int, isSelected: Bool) -> Int {
        (isSelected ? selectedBytesPerPixel : warmBytesPerPixel) * width * height
    }
}

/// What the eviction decision knows of one item.
package nonisolated struct EvictionCandidate: Sendable, Equatable {
    package let id: UUID
    /// What it holds in memory now; 0 for a cold item or one still being read.
    package let bytes: Int
    /// When it was last selected (a rising count); the smallest is the least recently used.
    package let lastSelected: Int
    package let isSelected: Bool
    /// An item without a bookmark cannot be read again, so its pixels are the only copy.
    package let hasBookmark: Bool

    package init(id: UUID, bytes: Int, lastSelected: Int, isSelected: Bool, hasBookmark: Bool) {
        self.id = id
        self.bytes = bytes
        self.lastSelected = lastSelected
        self.isSelected = isSelected
        self.hasBookmark = hasBookmark
    }
}

package nonisolated enum EvictionPolicy {
    /// The items to send cold, in the order to do it: the least recently selected first, until what the candidates hold
    /// is within `budget`. Never the selected item, never one without a bookmark, never one that holds nothing; when
    /// those alone keep the total over the budget, the total stays over it.
    package static func evictions(_ candidates: [EvictionCandidate], budget: Int) -> [UUID] {
        var total = candidates.reduce(0) { $0 + $1.bytes }
        guard total > budget else { return [] }
        let order = candidates.indices
            .filter { !candidates[$0].isSelected && candidates[$0].hasBookmark && candidates[$0].bytes > 0 }
            .sorted { (candidates[$0].lastSelected, $0) < (candidates[$1].lastSelected, $1) }
        var evicted: [UUID] = []
        for index in order where total > budget {
            total -= candidates[index].bytes
            evicted.append(candidates[index].id)
        }
        return evicted
    }
}

// MARK: - One item

@Observable
package final class OpenItem: Identifiable {

    /// Whether the item holds its pixels.
    package nonisolated enum Residency: Sendable, Equatable {
        /// A read is waiting or running and nothing is held yet (a file's first read, or the re-read of an evicted item).
        case reading
        /// The image and its display copy are held (the selected item's texture is the pane's).
        case resident
        /// The pixels are gone; the summary, the viewport, the presentation settings and the bookmark are kept.
        case cold
    }

    package nonisolated let id = UUID()
    /// The file as the sandbox granted it (a name for the row before the read has answered, and what is read again);
    /// after a read that found the file moved, where its bookmark resolved to.
    package fileprivate(set) var url: URL
    /// Which file this is; follows `url` when a read finds the file moved.
    @ObservationIgnored package fileprivate(set) var fileIdentity: FileIdentity
    /// Which image of the file this item is, when the file holds several (a Velox file's detectors, one item each); nil otherwise.
    package nonisolated let part: VeloxImagePart?
    /// The images of the file that did not open and why, as a sentence (`VeloxImages.notRead`); nil when there are none.
    package nonisolated let notRead: String?

    /// This item's own session and presentation, touched only through the item and the list. Swapped for fresh ones when
    /// the item goes cold (neither owner can release its pixels), carrying the display settings over; whoever shows an item
    /// reads them through the item each time.
    package fileprivate(set) var session = ImageSession() { didSet { measurements.session = session } }
    package fileprivate(set) var presentation = ImagePresentation()
    /// The marks on this file. Never swapped: they hold no pixels, so they stay while the item is cold; its
    /// profiles are computed again when the file is read again (`publish`).
    package let measurements = ImageMeasurements()
    /// The FFT room's state for this file: its region, spots and settings. Never swapped, as the marks; its
    /// products are held only while the room shows this file.
    package let fft = FFTAnalysis()
    /// The Particles view's settings, mask preview and report for this file. Never swapped: its one full-size array, the mask preview (a
    /// byte a pixel), goes with the item's pixels (`releasePixels`).
    package let particles = ParticleAnalysis()
    /// The Atom Columns step's settings, columns, distances and strain for this file. Never swapped: numbers, no pixels; it reads the image
    /// through the item each time it needs it.
    package let columns = ColumnAnalysis()
    /// The Diffraction room's centre, scale, crystal, rings and spots for this file. Never swapped: numbers and labels, no pixels.
    package let diffraction = DiffractionAnalysis()
    /// The Diffraction room's tool, annulus, selection and zoom for this file: view state, apart from the results above. Its canvas (the
    /// pattern as drawn, full size) goes with the item's pixels (`releasePixels`); the room builds it again when it shows the file.
    package let diffractionView = DiffractionViewState()
    /// A Simulation document's specimen and multislice settings (2.5); unused by a measured file. Never swapped: numbers, no pixels.
    package let multislice = SimulationModel()
    /// The microscope of a Simulation document's HRTEM image, with its steps of Edit > Undo.
    @ObservationIgnored package private(set) lazy var lens = SimulationLens(model: multislice, analysis: diffraction)
    /// The Diffraction room's double-tilt holder for this file (#815): the stage tilts, limits and tilt axis. Numbers, no pixels.
    package let diffractionHolder = DiffractionHolder()
    /// The Diffraction room's powder pattern for this file (#810): rings or X-rays, the range, and a phase to compare with.
    package let diffractionPowder = DiffractionPowder()
    /// The Diffraction room's Find Phases for this file (#812): Fit scale and the last ranking.
    package let diffractionPhases = DiffractionPhaseFinder()
    /// The Diffraction room's precipitate for this file (#808): which, its relationship, the hidden variants.
    package let diffractionVariants = DiffractionVariants()
    /// A Simulation document's convergent-beam pattern (#912, MA9); unused by a measured file.
    package let cbed = CBEDModel()
    /// A Simulation document's STEM image (#913, MA10); unused by a measured file.
    package let stem = STEMModel()
    /// The two-beam CBED thickness measured on this pattern (#916, MA15); any pattern, measured or simulated.
    package let thickness = CBEDThicknessModel()
    /// The committed zoom and pan; kept per item, through eviction and re-read. Not observed: the pane reads it once,
    /// when it is made, and writes it at the end of every gesture — observing it would re-evaluate the pane's parent
    /// on each write for nothing.
    @ObservationIgnored package var viewport = ImageViewport.initial

    package fileprivate(set) var residency = Residency.reading
    /// Nil until the first read has answered.
    package fileprivate(set) var summary: ImageSummary?
    /// The databar rows cut off the picture, drawn under it when shown; nil otherwise.
    package fileprivate(set) var databar: CanvasPixels?
    /// The databar found in the file, left out of the picture or not (#1315); nil without one, and while the item is cold.
    package private(set) var databarCut: ImageDatabar?
    /// The Databar switch is off: the databar is measured as part of the picture. Kept while the item is cold.
    package private(set) var keepsDatabar = false
    /// The picture shown holds the databar; it follows `keepsDatabar` once the other picture is made.
    package private(set) var pictureHoldsDatabar = false
    @ObservationIgnored private var databarGeneration = 0
    @ObservationIgnored private var databarTask: Task<Void, Never>?
    /// The measured image beside the computed one shown (`publishComputed`).
    @ObservationIgnored private var beside: OpenedImage.Beside?
    /// The image stack this item reads on demand (a multi-page TIFF, a Velox frame series), and the frame shown now (from 0); nil for a single image.
    package fileprivate(set) var stack: ImageStackSource?
    package fileprivate(set) var frame = 0
    /// The newest frame asked for, which may still be reading: the slider shows this one.
    package fileprivate(set) var requestedFrame = 0
    /// Why the last frame asked for could not be read ("Frame 3 of 20 could not be read: …"); nil once a frame lands.
    package fileprivate(set) var frameFailure: String?
    /// The frame whose read failed last (from 0): a step carries on from it, so a page that cannot be read in the middle of a stack can
    /// be stepped past. Nil once a frame lands or another is asked for.
    package fileprivate(set) var failedFrame: Int?
    @ObservationIgnored fileprivate var frameGeneration = 0
    @ObservationIgnored fileprivate var frameTask: Task<Void, Never>?
    /// The sum of this stack's frames with their drift taken out: its settings, run and result; nil for a single image.
    package fileprivate(set) var series: DriftSumModel?
    /// What this item is made of, when the app made its image from another one; nil for a file's.
    package fileprivate(set) var made: MadeImage?
    /// Opaque to every view, and re-made by every read: a renewed one is no news, so it is not observed.
    @ObservationIgnored package fileprivate(set) var bookmark: Data?
    /// The work of an earlier opening on its way back (`restore(_:in:)`, #1378): the item's `work` until the image has it.
    package var workToRestore: ImageWork?
    /// Its frame and its databar are being shown for it.
    @ObservationIgnored var isBringingBack = false
    /// Whether the file opened with its databar in the picture, as marks its session file holds on the whole picture ask.
    @ObservationIgnored package fileprivate(set) var keptDatabarAtOpen = false
    /// Marks the app kept for this file that are not shown (`OpenedImage.keptMarksLeft`), until the person deletes them.
    package internal(set) var keptMarksLeft: KeptMarksLeft?
    /// Why the last read failed, for a row that cannot show its image; nil after a read that succeeded.
    package fileprivate(set) var readFailure: String?

    // MARK: The session record's per-file state (the marks and the lineage are `measurements`')

    /// The identity of the pixels of the latest read: what a save describes. Kept while cold. An image stack's is its first
    /// frame's with the stack as the object (`SessionSourceIdentity.ofStack`), whichever frame is shown.
    @ObservationIgnored package fileprivate(set) var openedIdentity: SessionSourceIdentity?
    /// A session file is beside the image and macOS has not given the app access to read it: saving is off until the
    /// user chooses it.
    package var sidecarNeedsAccess = false
    /// The text file that may hold this picture's scale and that the app may not read; nil for a picture that opened with a scale.
    package fileprivate(set) var closedScaleFile: String?
    /// A grant for the session file is stored, so a save writes without asking where ("Save to Session" without the
    /// ellipsis). Observed, unlike the defaults it mirrors: set by a read and wherever the app stores or drops a grant.
    package var hasGrant = false
    /// A save is writing (the HDF5 lock can make it wait).
    package private(set) var isSaving = false
    /// Saves that asked while one was writing, in the order they asked.
    @ObservationIgnored private var saveWaiters: [CheckedContinuation<Void, Never>] = []
    /// What the last save of this window wrote, for a save that waited and found its marks already written.
    @ObservationIgnored package var lastSaved: SessionSaving.Saved?
    /// Saves holding the place now, and the most that ever did: one, by `beginSaving`'s own rule. Kept so a test can see
    /// that two saves never overlapped.
    @ObservationIgnored package private(set) var savesHolding = 0
    @ObservationIgnored package private(set) var mostSavesHolding = 0
    /// When this window last wrote the sidecar.
    package var lastSavedAt: Date?

    /// When the item was last selected (a rising count): the least recently selected goes cold first.
    @ObservationIgnored fileprivate var lastSelected: Int
    /// Which item was selected before the open that made this one selected; where the selection returns if its first
    /// read fails.
    @ObservationIgnored fileprivate var selectionBeforeOpen: OpenItem.ID?
    /// Raised by every read start and every read dropped: only the answer of the current one is published.
    @ObservationIgnored fileprivate var readGeneration = 0
    @ObservationIgnored fileprivate var sessionToken = 0
    @ObservationIgnored fileprivate var readTask: Task<OpenedImage, any Error>?
    /// The stage the running read last reported; nil while no read runs or before the reader reports one.
    package private(set) var openStage: OpenStage?
    /// When the running read started; nil while none runs. The opening pane counts the time from it.
    package private(set) var openingSince: Date?

    fileprivate init(url: URL, fileIdentity: FileIdentity, part: VeloxImagePart?, notRead: String?, lastSelected: Int) {
        self.url = url
        self.fileIdentity = fileIdentity
        self.part = part
        self.notRead = notRead
        self.lastSelected = lastSelected
        measurements.session = session
        columns.image = { [weak self] in self?.session.image }
        diffraction.isSimulationDocument = DemoDocuments.isSimulation(url)
        if DemoDocuments.isSimulated(url) { diffractionView.opensOnFullRange() }
    }

    /// The URL the session file is named and granted by: the file's, or for another image of a file of several one of its own
    /// (`VeloxImagePart.sessionSource`), so two detectors' marks never share a session file.
    package var sessionSource: URL { part?.sessionSource(of: url) ?? url }

    /// Whether this item is the image `part` names of its file; the image a file opens on is the same with and without a name.
    fileprivate func shows(_ part: VeloxImagePart?) -> Bool {
        if self.part?.isMain ?? true { return part?.isMain ?? true }
        return self.part?.id == part?.id
    }

    /// The sidecar's file name for this image, or nil when none can be named (a name over the limit, a sidecar itself).
    package var sessionFileName: String? {
        (try? SessionSidecarFile.sidecarURL(forSource: sessionSource))?.lastPathComponent
    }

    /// Whether a save could be taken: the pixels are held and no read runs, the sidecar is not hidden, refused or newer, and the file is no demo.
    /// Whether one is writing or something changed is `canSave`'s and `SessionSaving.save`'s own question.
    package var canTakeASave: Bool {
        residency == .resident && session.image != nil && !session.isLoading && openedIdentity != nil
            && !sidecarNeedsAccess && measurements.savingRefusal == nil && !DemoDocuments.isAnyDemo(url)
    }

    /// Whether File > Save to Session would save now: a save could be taken, none is writing, and something changed since
    /// the last save or restore.
    package var canSave: Bool { canTakeASave && !isSaving && measurements.isDirty }

    /// Takes the one place to write: returns at once when no save is writing, else when every save that asked before this
    /// one has finished (first come, first served). Two saves never overlap, so neither's request is taken against the
    /// state the other has not yet recorded (`ImageMeasurements.didSave`). Pair with `endSaving`.
    package func beginSaving() async {
        if isSaving {
            await withCheckedContinuation { saveWaiters.append($0) }   // the one that finishes hands over `isSaving`
        } else {
            isSaving = true
        }
        savesHolding += 1
        mostSavesHolding = max(mostSavesHolding, savesHolding)
    }

    /// Gives the place to the next save that asked, or frees it.
    package func endSaving() {
        savesHolding -= 1
        if saveWaiters.isEmpty { isSaving = false } else { saveWaiters.removeFirst().resume() }
    }

    /// After an adopted session file: a scale set by hand that it carries is the image's before anything reads a length from it. A
    /// particle report made before is dropped, as Set Scale does: its density is per the old scale's area.
    package func takeRestoredScale() {
        guard measurements.handScale != nil else { return }
        session.setHandScale(measurements.handScale)
        // Also without pixels: the item can go cold while a chosen file is read.
        particles.reset()
        columns.scaleChanged()
        guard let scaled = session.image else { return }
        fft.scaleChanged(to: scaled)
        measurements.refresh(on: scaled)
        summary = ImageSummary(scaled, thumbnail: summary?.thumbnail)
    }

    /// Acts on what the sidecar made of a read: restores the marks it holds, or records why it was not used. Only into an
    /// owner that holds nothing (`ImageMeasurements.restore`); a late answer into marks drawn meanwhile is dropped.
    /// Returns whether the marks were adopted.
    @discardableResult
    package func adopt(_ outcome: SidecarOutcome, identity: SessionSourceIdentity, on image: CalibratedImage) -> Bool {
        switch outcome {
        case .none:
            sidecarNeedsAccess = false   // the file just read (or chosen) is not there: nothing is hidden any more
            return false
        case .needsAccess:
            sidecarNeedsAccess = true
            return false
        case .refused(let reason):
            sidecarNeedsAccess = false
            measurements.sidecarRefused(reason)
            return false
        case .restored(let restored):
            sidecarNeedsAccess = false   // it was read, so it is no longer hidden, whether or not it is adopted now
            do throws(ImageMeasurements.RestoreRefusal) {
                try measurements.restore(restored, opened: identity, on: image)
            } catch {
                return false
            }
            return true
        case .kept(let kept):
            sidecarNeedsAccess = kept.beside == .needsAccess
            do throws(ImageMeasurements.RestoreRefusal) {
                try measurements.restore(kept, opened: identity, on: image)
            } catch {
                return false
            }
            return true
        }
    }

    /// The marks and the scale of the session file in place of those shown, which are let go. False, changing nothing, when the
    /// session file does not hold any for this picture. `outcome` is of `session.fileImage`: the picture as the file calibrates it.
    package func goBack(to outcome: SidecarOutcome) -> Bool {
        guard case .restored(let file) = outcome, !file.lineage.isReadOnly, let identity = openedIdentity, session.image != nil else { return false }
        let hadScale = measurements.handScale != nil
        measurements.clear()
        session.setHandScale(nil)
        guard let image = session.image else { return false }
        measurements.noteOpened(identity)
        guard adopt(outcome, identity: identity, on: image) else { return false }
        if hadScale {
            particles.reset()
            fft.scaleChanged(to: image)
            if measurements.handScale == nil { columns.scaleChanged() }   // else `takeRestoredScale` does it
            summary = ImageSummary(image, thumbnail: summary?.thumbnail)
        }
        takeRestoredScale()
        return true
    }

    /// Whether a read has ever answered; false for a file's first read (which, failing, removes the item).
    fileprivate var hasBeenRead: Bool { summary != nil }

    /// What the item holds in memory now, by `ResidentBytes`; 0 when it holds nothing.
    package func residentBytes(isSelected: Bool) -> Int {
        guard residency == .resident, let summary else { return 0 }
        return ResidentBytes.estimate(width: summary.width, height: summary.height, isSelected: isSelected)
    }

    fileprivate func beginReading() {
        readGeneration &+= 1
        readFailure = nil
        residency = .reading
        openStage = nil
        openingSince = Date()
        sessionToken = session.beginOpen()
    }

    /// Takes a stage the reader reported for the read of `generation`: a later one only, and none after that read ended.
    fileprivate func reached(_ stage: OpenStage, generation: Int) {
        guard generation == readGeneration, residency == .reading, openStage.map({ stage > $0 }) ?? true else { return }
        openStage = stage
    }

    private func endOpening() {
        openStage = nil
        openingSince = nil
    }

    /// Publishes a read's answer. `movedTo` is the identity of `opened.url` when the read found the file somewhere other
    /// than `url`; the item then follows it.
    fileprivate func publish(_ opened: OpenedImage, movedTo: FileIdentity?) {
        endOpening()
        guard session.finishOpen(sessionToken, image: opened.image, url: opened.url, metadata: opened.metadata, sem: opened.sem,
                                 handScale: measurements.handScale) else { return }
        // The image as the session holds it: the file's, or measured with the scale set by hand (#1317).
        let image = session.image ?? opened.image
        diffractionHolder.bindStage(opened.metadata)
        // Whether this is the file's first read, asked before `summary` is set below; a re-read of a cold item is not.
        let first = !hasBeenRead
        if let movedTo {
            url = opened.url
            fileIdentity = movedTo
        }
        // The scale bar starts as the file's kind says (`ImagePresentation.startsWithScaleBar`: hidden on a render, whose own bar
        // may be in its pixels), in the Image room and over the pattern alike, on the first read only: a re-read keeps the person's
        // choice, which `goCold` carried over.
        if first {
            let showsBar = ImagePresentation.startsWithScaleBar(notes: opened.image.notes)
            presentation.showsScaleBar = showsBar
            diffractionView.presentation.showsScaleBar = showsBar
        }
        // An image opens without its half percent of outliers, a render or a simulated image on its full range, and so does a copy of one.
        presentation.defaultQuantiles = ImagePresentation.openingQuantiles(url: fileURL, notes: opened.image.notes)
        closedScaleFile = opened.closedScaleFile
        presentation.show(opened.canvas)
        databar = opened.databar
        databarCut = opened.databarCut
        keepsDatabar = opened.keepsDatabar
        if first {
            keptDatabarAtOpen = opened.keepsDatabar
            keptMarksLeft = opened.keptMarksLeft
        }
        pictureHoldsDatabar = opened.keepsDatabar
        measurements.refresh(on: image)
        // The session record: only a file's first read restores — a re-read of a cold item never swaps the marks —
        // and only the read that is still the current one reaches here (`finishOpen`'s token above).
        if let identity = opened.identity {
            // The particle report belongs to the pixels it was measured on: a re-read with other pixels drops it.
            if !first, let old = openedIdentity, old.pixelSHA256 != identity.pixelSHA256 {
                particles.reset()
                columns.reset()
            }
            measurements.noteOpened(identity)
            openedIdentity = identity
            if first, adopt(opened.sidecar, identity: identity, on: image) { takeRestoredScale() }
        }
        if let source = opened.stack {
            stack?.release()
            stack = source
            series?.close()
            series = DriftSumModel(series: FrameSeries(source))
            frame = 0
            requestedFrame = 0
            frameFailure = nil
            failedFrame = nil
        }
        // Wholesale, the thumbnail too: a file changed on disk since the last read must not keep the old picture.
        summary = ImageSummary(session.image ?? opened.image, thumbnail: opened.thumbnail)
        if let renewed = opened.bookmark { bookmark = renewed }
        if let granted = opened.hasGrant { hasGrant = granted }
        readFailure = nil
        residency = .resident
        // An undo that came while the image was out of memory, and columns whose search the pixels' going stopped.
        measurements.runWaiting()
        columns.refresh()
    }

    /// A re-read ended without pixels (failed, or dropped by the selection leaving): back to cold, saying why if it failed.
    fileprivate func endRead(failure: String?) {
        endOpening()
        session.failOpen(sessionToken)
        readFailure = failure
        residency = .cold
    }

    /// Shows frame `n` of the stack: the image and its canvas are replaced, the marks stay and are refreshed on the new pixels. The
    /// answer of an older request is dropped.
    fileprivate func publishFrame(_ opened: OpenedImage, frame n: Int, generation: Int) {
        guard generation == frameGeneration, replaceImage(with: opened) else { return }
        databar = opened.databar
        frame = n
        frameFailure = nil
        failedFrame = nil
        frameTask = nil
        bringBackPictureWork()
    }

    /// Shows an image the app computed (a simulation's HRTEM image as its settings move): the image and its canvas are replaced, the
    /// marks stay and are refreshed on the new pixels, as a frame of a stack. Only while the item holds its pixels.
    fileprivate func publishComputed(_ opened: OpenedImage) {
        guard residency == .resident else { return }
        // A simulated image that gets a measured one beside it, loses it or gets another starts over: a window set by hand is in the
        // counts of the picture it was set on. A move of the simulation's own settings keeps it.
        let quantiles = ImagePresentation.openingQuantiles(url: fileURL, notes: opened.image.notes, beside: opened.beside?.notes)
        if opened.beside != beside || quantiles != presentation.defaultQuantiles {
            presentation.resetWindow()
            presentation.defaultQuantiles = quantiles
        }
        beside = opened.beside
        replaceImage(with: opened)
    }

    /// Replaces the image and its canvas with `opened`'s (a frame or a computed image): the session, the canvas, the marks and the
    /// summary. False when the session refused it.
    @discardableResult
    private func replaceImage(with opened: OpenedImage) -> Bool {
        let before = session.image
        sessionToken = session.beginOpen()
        guard session.finishOpen(sessionToken, image: opened.image, url: opened.url, metadata: opened.metadata, sem: opened.sem,
                                 handScale: measurements.handScale) else { return false }
        let image = session.image ?? opened.image
        presentation.show(opened.canvas)
        measurements.refresh(on: image)
        // The particle report and the mask preview belong to the pixels they were measured on: another frame or a recomputed
        // image drops them, as a re-read with other pixels does (#1203), and the atom columns with them. A simulation draws its images again
        // after every undo in it, and mostly they are the same.
        if !(particles.isUntouched && columns.isUntouched), before?.measuresLike(image) != true {
            if !particles.isUntouched { particles.reset() }
            columns.reset()
        }
        // The FFT room drops its spots when it next shows this picture: a step on the one before has nothing to go back to.
        fft.forgetSteps(unlessOn: opened.canvas.contentVersion)
        summary = ImageSummary(image, thumbnail: opened.thumbnail ?? summary?.thumbnail)
        return true
    }

    // MARK: The databar (#1315)

    /// The rows of the databar left out of the picture shown; 0 without one, or with the switch off.
    package var databarRowsLeftOut: Int { pictureHoldsDatabar ? 0 : databarCut?.rows ?? 0 }

    /// The switch was turned and the picture for it is still being made.
    package var isChangingDatabar: Bool { databarCut != nil && keepsDatabar != pictureHoldsDatabar }

    /// Why the databar cannot be left out now, as a sentence; nil when it can. A mark drawn on it has no place without it.
    package var databarRefusal: String? {
        marksOnDatabar.isEmpty ? nil : "A mark is drawn on the databar: remove it first, then leave the databar out."
    }

    /// The marks with a point on the databar shown.
    package var marksOnDatabar: [ImageMark.ID] {
        guard pictureHoldsDatabar, let cut = databarCut, let height = session.image?.height else { return [] }
        return measurements.marks.filter { mark in mark.points.contains { cut.holds(y: $0.y, height: height) } }.map(\.id)
    }

    /// The Databar switch: the picture with its databar (`keeps`), or without it. The other picture, its canvas and its identity are
    /// made off the main actor from the pixels held, and shown when they are ready; a newer turn of the switch drops an older one.
    /// Nil, making nothing, without a databar or when the picture shown is the one asked for.
    /// `when`, asked as the other picture is ready, can still leave everything as it is; `then` runs in the same step as the picture changes.
    @discardableResult
    package func setKeepsDatabar(_ keeps: Bool, when isWanted: (@MainActor () -> Bool)? = nil, then: (@MainActor () -> Void)? = nil) -> Task<Void, Never>? {
        guard residency == .resident, let cut = databarCut, keeps != keepsDatabar, let shown = session.fileImage else { return nil }
        keepsDatabar = keeps
        databarTask?.cancel()
        databarTask = nil
        databarGeneration &+= 1
        guard keeps != pictureHoldsDatabar else { return nil }
        let generation = databarGeneration
        let metadata = session.metadata, sem = session.sem, file = url, byteSize = openedIdentity?.byteSize
        let task = Task.detached(priority: .userInitiated) { [weak self] in
            let image = keeps ? cut.whole(with: shown) : cut.scan(of: shown)
            let canvas = CanvasPixels.make(image: image)
            if Task.isCancelled { return }
            let identity = byteSize.map { SessionSourceIdentity.of(image, fileByteSize: $0) }
            let opened = OpenedImage(image: image, canvas: canvas, metadata: metadata, url: file,
                                     thumbnail: canvas.thumbnail(maxSide: Thumbnail.defaultMaxSide), bookmark: nil, identity: identity,
                                     sem: sem, databar: keeps ? nil : CanvasPixels.make(image: cut.strip), databarCut: cut, keepsDatabar: keeps)
            if Task.isCancelled { return }
            await self?.publishDatabar(opened, generation: generation, when: isWanted, then: then)
        }
        databarTask = task
        return task
    }

    /// Returns once a turn of the switch under way is shown.
    func databarSettled() async { await databarTask?.value }

    /// Shows the picture the Databar switch asked for. The marks and the regions stay on their pixels: a databar at the top moves them.
    private func publishDatabar(_ opened: OpenedImage, generation: Int, when isWanted: (@MainActor () -> Bool)?, then: (@MainActor () -> Void)?) {
        guard generation == databarGeneration, residency == .resident, let cut = opened.databarCut else { return }
        guard isWanted?() ?? true else {
            databarTask = nil
            keepsDatabar = pictureHoldsDatabar
            return
        }
        guard replaceImage(with: opened) else { return }
        defer {
            then?()
            bringBackPictureWork()
        }
        databarTask = nil
        databar = opened.databar
        pictureHoldsDatabar = opened.keepsDatabar
        let before = openedIdentity
        if let identity = opened.identity { openedIdentity = identity }
        let shift = cut.edge == .bottom ? 0 : (opened.keepsDatabar ? cut.rows : -cut.rows)
        if let image = session.image {
            measurements.pictureChanged(from: before, to: opened.identity, shiftedBy: shift, on: image)
            diffraction.pictureChanged(to: image, shiftedBy: shift)
        }
        guard shift != 0 else { return }
        func moved(_ region: PixelCrop) -> PixelCrop {
            PixelCrop(row: region.row + shift, col: region.col, height: region.height, width: region.width)
        }
        // The regions its steps go back to are where the picture was before.
        particles.steps.forget()
        if let region = particles.settings.region { particles.setRegion(moved(region)) }
        // One that no longer fits is cleared when the FFT room shows the picture (`FFTAnalysis.show`).
        if let region = fft.region { fft.setRegion(moved(region), committed: true) }
    }

    /// What the session file beside the image, or the one granted for it, makes of `image`, off the main actor.
    package func sessionFileOutcome(opened identity: SessionSourceIdentity, image: CalibratedImage) async -> SidecarOutcome {
        let source = sessionSource
        return await Self.grantedOutcome(source: source, opened: identity, image: image)
    }

    @concurrent
    private static func grantedOutcome(source: URL, opened: SessionSourceIdentity, image: CalibratedImage) async -> SidecarOutcome {
        SessionGrants.outcome(source: source, opened: opened, image: image)
    }

    // MARK: A session file the person chose

    /// What the session file at `sidecar`, which the person chose for this file, makes of the picture shown, with that picture and its
    /// identity to adopt it on. Marks saved on the picture with its databar in it are refused by the picture without: the databar is
    /// then put back, its switch off, as an open does (#1375). Never under marks already drawn, which keep their picture. Nil while no
    /// picture is shown.
    package func chosenOutcome(_ sidecar: URL) async -> (outcome: SidecarOutcome, identity: SessionSourceIdentity, image: CalibratedImage)? {
        guard let image = session.image, let identity = openedIdentity else { return nil }
        let source = sessionSource
        let outcome = await Self.outcome(of: sidecar, source: source, opened: identity, image: image)
        guard case .refused = outcome, databarCut != nil, measurements.marks.isEmpty, measurements.lineage.nodes.isEmpty else {
            return (outcome, identity, image)
        }
        let turned = await turnedOutcome(at: sidecar)
        // Looked at again: a mark drawn while the file was read keeps its picture.
        guard case .restored = turned, openedIdentity == identity, measurements.marks.isEmpty, measurements.lineage.nodes.isEmpty,
              let turning = setKeepsDatabar(!keepsDatabar) else { return (outcome, identity, image) }
        await turning.value
        guard let shown = session.image, let its = openedIdentity, its != identity else { return nil }
        return (turned, its, shown)
    }

    @concurrent
    private static func outcome(of sidecar: URL, source: URL, opened: SessionSourceIdentity, image: CalibratedImage) async -> SidecarOutcome {
        SessionOpening.outcome(source: source, sidecar: sidecar, opened: opened, image: image)
    }

    /// What the session file at `sidecar` (nil: the one beside the image, or granted for it) makes of the other picture of the image: with
    /// its databar back, or without it. `.none` for an image without one.
    func turnedOutcome(at sidecar: URL? = nil) async -> SidecarOutcome {
        guard let cut = databarCut, let shown = session.fileImage, let identity = openedIdentity else { return .none }
        return await Self.turnedOutcome(of: sidecar, source: sessionSource, shown: shown, cut: cut, whole: !pictureHoldsDatabar,
                                        byteSize: identity.byteSize)
    }

    @concurrent
    private static func turnedOutcome(of sidecar: URL?, source: URL, shown: CalibratedImage, cut: ImageDatabar, whole: Bool,
                                      byteSize: Int64) async -> SidecarOutcome {
        let image = whole ? cut.whole(with: shown) : cut.scan(of: shown)
        let opened = SessionSourceIdentity.of(image, fileByteSize: byteSize)
        guard let sidecar else { return SessionGrants.outcome(source: source, opened: opened, image: image) }
        return SessionOpening.outcome(source: source, sidecar: sidecar, opened: opened, image: image)
    }

    // MARK: The scale set by hand (#1317)

    /// Gives the image the pixel size `scale` on both axes (Set Scale: a line of known length): recorded in the file's session,
    /// the image measured with it at once, every mark restated and the particle report, measured with the old scale, dropped.
    /// The lineage's refusal is returned and nothing changes. Nil, changing nothing, while the item holds no image.
    @discardableResult
    package func setScale(_ scale: HandScale) -> SessionLineage.Refusal? {
        guard residency == .resident, let image = session.image else { return nil }
        if let refusal = measurements.setScale(scale, object: image.source) { return refusal }
        scaleChanged()
        return nil
    }

    /// Use the File's Calibration: the hand scale goes, and the image is measured as its file states (in pixels when it states none).
    package func useFileCalibration() {
        guard measurements.handScale != nil else { return }
        measurements.clearScale()
        scaleChanged()
    }

    private func scaleChanged() {
        session.setHandScale(measurements.handScale)
        guard let image = session.image else { return }
        measurements.restate(on: image)
        particles.reset()
        fft.scaleChanged(to: image)
        columns.scaleChanged()
        summary = ImageSummary(image, thumbnail: summary?.thumbnail)
    }

    /// A frame that could not be read (a page cut short, a file changed on disk): the slider goes back to the frame shown, so the
    /// same frame can be asked for again (from any frame but its neighbour on the slider, whose one-frame move onto it steps past it:
    /// `OpenItems.slideFrame`), `failedFrame` keeps which one it was, so a step goes on from it, and `frameFailure` keeps the
    /// sentence, which is returned. Nil, and nothing changed, for the failure of a request a newer one replaced.
    fileprivate func failFrame(_ n: Int, of count: Int, generation: Int, error: any Error) -> String? {
        guard generation == frameGeneration else { return nil }
        let sentence = "Frame \(n + 1) of \(count) could not be read: \(ErrorDetail.text(error))"
        requestedFrame = frame
        failedFrame = n
        frameFailure = sentence
        frameTask = nil
        bringBackPictureWork()
        return sentence
    }

    /// Asks for frame `n`, off the main actor; a newer request cancels this one, whose answer or failure is then dropped. A read
    /// that fails is said (`failFrame`, then the list's `onFrameFailure`), not swallowed. Any frame of the stack asked for, the one
    /// shown too, ends the step past a failed frame (`failedFrame`).
    fileprivate func requestFrame(_ n: Int, reader: @escaping FrameReader, owner: OpenItems) {
        guard let source = stack, n >= 0, n < source.frameCount else { return }
        failedFrame = nil
        guard n != requestedFrame else { return }
        requestedFrame = n
        frameGeneration &+= 1
        let generation = frameGeneration
        frameTask?.cancel()
        frameTask = Task { [weak self, weak owner] in
            do {
                let opened = try await reader(source, n)
                guard !Task.isCancelled else { return }
                self?.publishFrame(opened, frame: n, generation: generation)
            } catch {
                guard !Task.isCancelled, !(error is CancellationError),
                      let sentence = self?.failFrame(n, of: source.frameCount, generation: generation, error: error) else { return }
                owner?.onFrameFailure?(sentence)
            }
        }
    }

    /// Returns when the last frame asked for is shown, or failed.
    package func frameShown() async { await frameTask?.value }

    fileprivate func closeStack() {
        frameTask?.cancel()
        frameTask = nil
        series?.close()
        series = nil
        stack?.release()
    }

    fileprivate func cancelRead() {
        readGeneration &+= 1
        readTask?.cancel()
        readTask = nil
        endOpening()
    }

    fileprivate func goCold() {
        let kept = presentation
        releasePixels()
        session = ImageSession()
        presentation = ImagePresentation()
        presentation.keepSettings(of: kept)
        databar = nil
        residency = .cold
    }

    /// Lets go of every full-size array this item holds (the image, its canvas, the databar, the FFT room's copy, the Diffraction room's
    /// canvas, the particle mask preview), on the objects themselves: a view or a control may still hold the session, a presentation or
    /// the particle analysis after the item is closed or goes cold (#562, #617).
    fileprivate func releasePixels() {
        session.release()
        made?.edits.close()
        made = nil
        presentation.releaseCanvas()
        fft.release()
        diffractionView.presentation.releaseCanvas()
        particles.releasePixels()
        columns.releasePixels()
        databarTask?.cancel()
        databarTask = nil
        databarGeneration &+= 1
        // A switch still being answered is dropped: the item is read again as it was shown, the picture its marks are drawn on.
        keepsDatabar = pictureHoldsDatabar
        databar = nil
        databarCut = nil
    }
}

// MARK: - The list

@Observable
package final class OpenItems {
    package private(set) var items: [OpenItem] = []
    /// The selected item, stored — not looked up in `items` — so that a view reading it depends on the selection alone:
    /// opening or closing another file changes `items` and does not tell it.
    package private(set) var selected: OpenItem?

    /// The selected item's id, derived from `selected`.
    package var selectedID: OpenItem.ID? { selected?.id }

    /// The binding for `List(selection:)`: reads the selected id, and a write selects that item. A write of nil (the
    /// list asking for no selection) and a write of an id that is not open change nothing — one item stays selected
    /// while any is open.
    package var selection: OpenItem.ID? {
        get { selectedID }
        set { if let newValue { select(newValue) } }
    }

    /// What the items may hold in memory together: a soft cap, not a ceiling. It is enforced when the selection moves,
    /// the selected item closes, a read has published, and the budget itself changes — never while a read runs — so
    /// while one runs, the items held (up to the budget) and the image being read (its raw, Float32 and display copies
    /// counted nowhere) together exceed it by about one image; once the read publishes, the least recently selected
    /// go cold at once. It stays exceeded while the items that may not go cold — the selected one, those without a
    /// bookmark — alone exceed it. Provisional until a measurement replaces it.
    package var budgetBytes: Int {
        didSet { if budgetBytes != oldValue { evictToBudget() } }
    }

    /// Told of every read that failed — a file that could not be opened (its item is removed) and an evicted file that
    /// could not be read again (its item stays, cold) — except a read that was dropped. The app says why in its window.
    @ObservationIgnored package var onReadFailure: (@MainActor (URL, any Error) -> Void)?
    /// Told of every frame of an image stack that could not be read, with the sentence the item keeps in `frameFailure`, except
    /// the failure of a request a newer one replaced. The app puts it in the status line.
    @ObservationIgnored package var onFrameFailure: (@MainActor (String) -> Void)?
    /// Told of each Diffraction room result that lands on an item (#1113): a calibration on a ring, an Index answer
    /// (`DiffractionAnalysis.onEvent`). The app writes it as an Output line.
    @ObservationIgnored package var onDiffractionEvent: (@MainActor (OpenItem, DiffractionEvent) -> Void)?
    /// Told when an image the app made shows another picture, and whether its places moved (a turn, a crop, a new sum; not a smoothing): what
    /// Edit > Undo would put back on it was measured on the picture before.
    @ObservationIgnored package var onPictureChanged: (@MainActor (OpenItem, _ moved: Bool) -> Void)?
    /// Told of each step of Edit > Undo in a room of an image, on whichever item it was made (#1408). The app brings that item in front.
    @ObservationIgnored package var onStep: (@MainActor (OpenItem, OpenItem.StepModel, UndoOutcome) -> Void)?

    /// Where the marks kept for an item are read from with its first read; nil gives it none.
    @ObservationIgnored package var marksStore: ((OpenItem) -> WorkStore?)?

    private func marksPlace(_ item: OpenItem) -> KeptMarksPlace? {
        guard item.keepsWork, let store = marksStore?(item) else { return nil }
        return KeptMarksPlace(store: store, section: item.marksSection)
    }

    /// Told when an item's first read has answered: the app then gives the image the work kept from its last opening (#1378).
    @ObservationIgnored package var onFirstRead: ((OpenItem) -> Void)?
    /// Told when the file of an item that went cold was read again: it may have been written anew since.
    @ObservationIgnored package var onReread: ((OpenItem) -> Void)?
    /// Told before an item is closed, while it still holds everything.
    @ObservationIgnored package var onClose: ((OpenItem) -> Void)?

    @ObservationIgnored private let identify: (URL) -> FileIdentity
    @ObservationIgnored private let reader: ImageReader
    @ObservationIgnored private let frameReader: FrameReader?
    @ObservationIgnored private var clock = 0
    @ObservationIgnored private var queue: [OpenItem] = []
    @ObservationIgnored private var worker: Task<Void, Never>?

    /// A quarter of the physical memory, until the measurement.
    package static var provisionalBudgetBytes: Int { Int(ProcessInfo.processInfo.physicalMemory / 4) }

    package init(budgetBytes: Int = OpenItems.provisionalBudgetBytes,
                 identify: @escaping (URL) -> FileIdentity = FileIdentity.of,
                 frameReader: FrameReader? = nil,
                 reader: @escaping ImageReader) {
        self.budgetBytes = budgetBytes
        self.identify = identify
        self.frameReader = frameReader
        self.reader = reader
    }

    /// Shows frame `frame` (from 0) of `item`'s image stack: one frame is read, off the main actor, and replaces the one shown; a newer
    /// request drops the answer of an older one. Nothing for an item that is not a stack, a frame out of range, or no frame reader.
    /// A frame that cannot be read leaves the one shown, says why (`OpenItem.frameFailure`, `onFrameFailure`) and can be asked again.
    package func showFrame(_ item: OpenItem, to frame: Int) {
        guard let frameReader else { return }
        item.requestFrame(frame, reader: frameReader, owner: self)
    }

    /// Replaces the pixels of an item the app computes (an HRTEM image, `DemoDocuments.isHRTEM`; one made from another image,
    /// `OpenItem.made`) with `opened`; nothing for a file's item, whose pixels are only ever the file's.
    package func showComputed(_ item: OpenItem, _ opened: OpenedImage) {
        guard item.made != nil || DemoDocuments.isHRTEM(item.url) || DemoDocuments.isCBED(item.url) || DemoDocuments.isSTEM(item.url) else { return }
        item.publishComputed(opened)
    }

    /// The frame `delta` away from the one asked for last, kept inside the stack (the ends do nothing); the step of the arrow keys
    /// and of the inspector's Previous and Next. After a frame that could not be read the step goes on from that frame
    /// (`OpenItem.failedFrame`), not from the frame shown, so a second step lands past it instead of asking for it again; when that
    /// frame is the first or the last, there is nothing past it, and the step asks for nothing and keeps `failedFrame`.
    package func stepFrame(_ item: OpenItem, by delta: Int) {
        guard let stack = item.stack else { return }
        let from = item.failedFrame ?? item.requestedFrame
        let to = min(max(from + delta, 0), stack.frameCount - 1)
        guard to != from else { return }
        showFrame(item, to: to)
    }

    /// The inspector slider's move to `frame`: a move of one frame onto the frame that could not be read (`OpenItem.failedFrame`)
    /// is the step (`stepFrame`), so it carries on past that frame as the arrow keys and Previous and Next do; any other move, a
    /// longer drag, Home and End, asks for the frame named (`showFrame`). The slider cannot tell the pointer from the keyboard, so a
    /// one-tick drag onto that frame steps past it too; it can still be asked for again from any other frame.
    package func slideFrame(_ item: OpenItem, to frame: Int) {
        let move = frame - item.requestedFrame
        if frame == item.failedFrame, abs(move) == 1 {
            stepFrame(item, by: move)
        } else {
            showFrame(item, to: frame)
        }
    }

    package func item(_ id: OpenItem.ID) -> OpenItem? { items.first { $0.id == id } }

    /// The open images of `item`'s file, in the list's order: every detector of a Velox file, or `item` alone.
    package func images(ofFileOf item: OpenItem) -> [OpenItem] {
        guard item.part != nil else { return [item] }
        return items.filter { $0.part != nil && $0.fileIdentity.isSameFile(as: item.fileIdentity) }
    }

    /// What the items hold in memory now, the selected one at its 12·W·H.
    package var residentBytes: Int {
        items.reduce(0) { $0 + $1.residentBytes(isSelected: $1 === selected) }
    }

    // MARK: Opening

    package nonisolated struct OpenOutcome: Equatable, Sendable {
        /// The items made, in the order of the URLs.
        package let opened: [OpenItem.ID]
        /// The items an URL named that were open already (a file open twice is selected, not read twice).
        package let alreadyOpen: [OpenItem.ID]
    }

    /// Opens a batch: one new item per file not open yet (a file named twice in the batch counts once), read in the
    /// order given; the first URL's item — new, or open already — is selected at once. A file open already is not
    /// read again, except that when it is the selected one and cold, its re-read is asked for (the gesture is the
    /// user's, there is nothing to wait for). The selected item's read goes ahead of any still waiting, whichever
    /// batch they came from (`restoreSelected`). A file that holds several images (`images`, by its URL) gets an item each, in
    /// their order, the one the file opens on first.
    @discardableResult
    package func open(urls: [URL], images: [URL: VeloxImages] = [:]) -> OpenOutcome {
        let before = selectedID
        var opened: [OpenItem] = []
        var alreadyOpen: [OpenItem.ID] = []
        var first: OpenItem?
        for url in urls {
            let identity = identify(url)
            let held = images[url]
            for part in held?.rows ?? [nil] {
                if let existing = items.first(where: { identity.isSameFile(as: $0.fileIdentity) && $0.shows(part) }) {
                    if !alreadyOpen.contains(existing.id), !opened.contains(where: { $0 === existing }) {
                        alreadyOpen.append(existing.id)
                    }
                    first = first ?? existing
                    continue
                }
                let item = OpenItem(url: url, fileIdentity: identity, part: part, notRead: held?.notRead, lastSelected: tick())
                add(item)
                opened.append(item)
                first = first ?? item
            }
        }
        guard let first else { return OpenOutcome(opened: [], alreadyOpen: []) }
        if opened.contains(where: { $0 === first }) { first.selectionBeforeOpen = before }
        select(first.id)
        for item in opened { enqueue(item, atFront: false) }
        restoreSelected()
        return OpenOutcome(opened: opened.map(\.id), alreadyOpen: alreadyOpen)
    }

    /// Adds an image the app made (`MadeImage`) as an item of its own and selects it. Nothing is read: `opened` is the image.
    @discardableResult
    package func open(_ made: MadeImage, _ opened: OpenedImage) -> OpenItem {
        let item = OpenItem(url: opened.url, fileIdentity: FileIdentity(path: opened.url.path), part: nil, notRead: nil, lastSelected: tick())
        item.made = made
        if DemoDocuments.isSimulated(item.fileURL) { item.diffractionView.opensOnFullRange() }
        made.opens()
        add(item)
        item.beginReading()
        item.publish(opened, movedTo: nil)
        select(item.id)
        return item
    }

    private func add(_ item: OpenItem) {
        item.diffraction.onEvent = { [weak self, weak item] event in
            guard let item else { return }
            self?.onDiffractionEvent?(item, event)
        }
        item.tellSteps { [weak self] item, model, outcome in self?.onStep?(item, model, outcome) }
        items.append(item)
    }

    // MARK: Closing and selecting

    /// Closes an item. When it was the selected one, the next takes its place, else the previous.
    package func close(_ id: OpenItem.ID) {
        guard let item = item(id) else { return }
        remove(item, selectionPreferred: nil)
    }

    /// Closes the selected item (⌘W); nothing when none is open.
    package func closeSelected() {
        guard let selected else { return }
        remove(selected, selectionPreferred: nil)
    }

    /// Keeps `id` and closes every other item ("Close Others"); the selection moves to it first, so no other item is
    /// selected on the way. Nothing when `id` is not open.
    package func closeOthers(keeping id: OpenItem.ID) {
        guard item(id) != nil else { return }
        select(id)
        for other in items where other.id != id { remove(other, selectionPreferred: nil) }
    }

    /// Told after every selection change (the sidebar's click, the next/previous commands, a close that moves the selection to another
    /// file): the spectrum rooms follow the selected file through it.
    /// A callback, not an observation: the rooms must follow whether or not a view is watching the selection.
    @ObservationIgnored package var onSelect: ((OpenItem) -> Void)?

    package func select(_ id: OpenItem.ID) {
        guard id != selectedID, let item = item(id) else { return }
        dropRereadOfSelected()
        selected = item
        item.lastSelected = tick()
        evictToBudget()
        onSelect?(item)
    }

    /// The next item in the list, the first after the last.
    package func selectNext() { step(1) }

    /// The previous item in the list, the last before the first.
    package func selectPrevious() { step(-1) }

    private func step(_ delta: Int) {
        guard !items.isEmpty else { return }
        let target: Int
        if let current = items.firstIndex(where: { $0 === selected }) {
            target = (current + delta + items.count) % items.count
        } else {
            target = delta > 0 ? 0 : items.count - 1
        }
        select(items[target].id)
    }

    /// Puts the selected item's read ahead of any still waiting: a cold item is asked to be read again, and an item still
    /// queued for its read (a file of a batch not yet reached) moves to the front of the queue, as it is, without a
    /// second start. An item whose read is already running, or that is resident, is left alone. The caller waits for
    /// the selection to rest first; a re-read is dropped if the selection leaves before it ends.
    package func restoreSelected() {
        guard let item = selected else { return }
        switch item.residency {
        case .cold:
            enqueue(item, atFront: true)
        case .reading:
            guard let index = queue.firstIndex(where: { $0 === item }), index > 0 else { return }
            queue.remove(at: index)
            queue.insert(item, at: 0)
        case .resident:
            break
        }
    }

    // MARK: Memory

    private func evictToBudget() {
        let candidates = items.map { item in
            EvictionCandidate(id: item.id, bytes: item.residentBytes(isSelected: item === selected),
                              lastSelected: item.lastSelected, isSelected: item === selected,
                              hasBookmark: item.bookmark != nil)
        }
        for id in EvictionPolicy.evictions(candidates, budget: budgetBytes) { self.item(id)?.goCold() }
    }

    // MARK: Reads

    /// Waits until no read is waiting or running.
    package func settled() async {
        while let running = worker { await running.value }
    }

    private func enqueue(_ item: OpenItem, atFront: Bool) {
        queue.removeAll { $0 === item }
        item.beginReading()
        if atFront { queue.insert(item, at: 0) } else { queue.append(item) }
        if worker == nil { worker = Task { [weak self] in await self?.drain() } }
    }

    private func drain() async {
        while let item = nextQueued() {
            let generation = item.readGeneration
            let request = ReadRequest(url: item.url, bookmark: item.hasBeenRead ? item.bookmark : nil, part: item.part,
                                      keepsDatabar: item.keepsDatabar, keptMarks: item.hasBeenRead ? nil : marksPlace(item)) { stage in
                // Held only for the read's life; a stage that lands after the read ended is dropped (`reached`).
                Task { @MainActor in item.reached(stage, generation: generation) }
            }
            let reader = self.reader
            let read = Task { try await reader(request) }
            item.readTask = read
            let result = await read.result
            if item.readTask == read { item.readTask = nil }
            guard item.readGeneration == generation else { continue }
            finishRead(of: item, result)
        }
        worker = nil
    }

    private func nextQueued() -> OpenItem? {
        while !queue.isEmpty {
            let item = queue.removeFirst()
            if item.residency == .reading { return item }
        }
        return nil
    }

    private func finishRead(of item: OpenItem, _ result: Result<OpenedImage, any Error>) {
        switch result {
        case .success(let opened):
            // The file may be where its bookmark resolved to, not where it was opened: the item follows it.
            // (Outside a live scope the file system may not answer for the identifier; the path then decides.)
            let movedTo = opened.url == item.url ? nil : identify(opened.url)
            let first = !item.hasBeenRead
            item.publish(opened, movedTo: movedTo)
            if first {
                // Closed or cold meanwhile: nothing was published, and there is no work to follow yet.
                if item.hasBeenRead { onFirstRead?(item) }
            } else {
                onReread?(item)
                // It went cold before its work was back.
                if let work = item.workToRestore { item.restore(work, in: self) }
            }
            evictToBudget()
        case .failure(let error):
            if item.hasBeenRead {
                item.endRead(failure: Self.message(error))
            } else {
                remove(item, selectionPreferred: item.selectionBeforeOpen)
            }
            onReadFailure?(item.url, error)
        }
    }

    /// The selection left an item whose re-read is still running: nobody is waiting for it any more.
    private func dropRereadOfSelected() {
        guard let leaving = selected, leaving.residency == .reading, leaving.hasBeenRead else { return }
        leaving.cancelRead()
        queue.removeAll { $0 === leaving }
        leaving.endRead(failure: nil)
    }

    private func remove(_ item: OpenItem, selectionPreferred: OpenItem.ID?) {
        onClose?(item)
        item.forgetSteps()
        item.cancelRead()
        item.closeStack()
        item.multislice.close()  // a frozen-phonon run ends with its document (#896), freeing the one-run gate
        item.cbed.close()        // and a CBED run (#912)
        item.stem.close()        // and a STEM scan (#913)
        item.diffraction.close() // and the search for the beam (#1477)
        item.measurements.close()
        item.releasePixels()
        queue.removeAll { $0 === item }
        guard let index = items.firstIndex(where: { $0 === item }) else { return }
        items.remove(at: index)
        guard selected === item else { return }
        // The one the selection was promised to, else the next (which takes this index), else the previous.
        let successor = selectionPreferred.flatMap(self.item(_:))
            ?? (items.indices.contains(index) ? items[index] : items.last)
        selected = successor
        successor?.lastSelected = tick()
        evictToBudget()
        // The selection moved: the spectrum rooms follow it as they follow a click (#622).
        if let successor { onSelect?(successor) }
    }

    private func tick() -> Int {
        clock &+= 1
        return clock
    }

    private static func message(_ error: any Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}
