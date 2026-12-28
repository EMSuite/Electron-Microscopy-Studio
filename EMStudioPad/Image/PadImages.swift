//
//  PadImages.swift
//  Role: the Image room's state on iPad: the open images (the shared `OpenItems` with the Mac app's reader), the tool in hand, Set Scale
//        while it is open, and why a file did not open.
//

import Foundation
import ImagoCore
import Observation
import ShellCanvas
import ShellControls
import SwiftUI
import TEMBase
import TEMCore
import TEMImages
import TEMSession
import UniformTypeIdentifiers

@Observable
final class PadImages {
    let items = OpenItems(frameReader: ImageFileReading.readFrame(_:_:), reader: ImageFileReading.read(_:))
    var tool = PadImageTool.pan { didSet { page?.hold(tool) } }
    /// Set Scale while it is open: the known length as typed.
    var scaleEntry: ScaleEntry?
    /// Why the last file did not open; nil after one that did.
    var failure: Failure?

    struct Failure: Equatable {
        let title: String
        var reason: String?

        /// A reader's sentence that starts with the file's name says it once: the title has it.
        init(file: String, _ error: any Error) {
            let words = ErrorDetail.text(error), named = "\(file) is not read: "
            title = "\(file) did not open"
            reason = words.hasPrefix(named) ? String(words.dropFirst(named.count)) : words
        }

        init(_ title: String) { self.title = title }
    }

    @ObservationIgnored private var pages: [OpenItem.ID: PadImagePage] = [:]

    init() {
        items.onReadFailure = { [weak self] url, error in self?.failure = Failure(file: url.lastPathComponent, error) }
        items.onFrameFailure = { [weak self] in self?.failure = Failure($0) }
    }

    /// The image on screen; nil before one is open or while the first is read.
    var page: PadImagePage? {
        guard let item = items.selected, item.presentation.canvas != nil else { return nil }
        if let page = pages[item.id] { return page }
        let page = PadImagePage(item: item)
        page.hold(tool)
        pages[item.id] = page
        return page
    }

    func open(_ result: Result<[URL], any Error>) {
        switch result {
        case .success(let urls):
            failure = nil
            scaleEntry = nil
            items.open(urls: urls)
        case .failure(let error):
            failure = Failure(ErrorDetail.text(error))
        }
    }

    func close(_ item: OpenItem) {
        pages[item.id] = nil
        items.close(item.id)
    }

    // MARK: Set Scale

    func beginSettingScale() {
        guard let page else { return }
        scaleEntry = ScaleEntry(imageUnit: page.image?.x?.unit)
        // A line that is there already is the one to use.
        if SetScaleFormat.linePixels(page.measurements) == nil { tool = .distance }
    }

    /// The scale the line and the typed length give; nil while one of them is missing.
    var typedScale: HandScale? {
        guard let scaleEntry, let page else { return nil }
        return SetScaleFormat.scale(pixels: SetScaleFormat.linePixels(page.measurements), entry: scaleEntry)
    }

    func applyScale() {
        guard let page, let scale = typedScale, page.set(scale) else { return }
        UserDefaults.standard.set(scale.unit, forKey: ScaleEntry.unitKey)
        scaleEntry = nil
    }
}

extension PadImageTool {
    var pictureTool: PictureTool<PadImageTool> {
        let (title, image, key, instruction): (String, String, KeyEquivalent, String) = switch self {
        case .pan: ("Pan", "hand.raised", "1", "Drag to move the picture. Two fingers always zoom.")
        case .distance: ("Distance", "ruler", "2", "Drag from one end to the other.")
        case .angle: ("Angle", "angle", "3", "Drag the first arm, then drag the second from its end.")
        case .profile: ("Profile", "chart.xyaxis.line", "4", "Drag a line to see the values along it.")
        case .value: ("Value", "scope", "5", "Touch the picture to read a pixel.")
        }
        return PictureTool(id: self, title: title, systemImage: image, instruction: instruction, shortcut: KeyboardShortcut(key, modifiers: [.command, .control]))
    }
}
