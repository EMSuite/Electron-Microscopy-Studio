//
//  CropDraft.swift
//  Role: the rectangle being chosen for Crop, before it is an edit: drawn on the picture, looked at, then cropped or dropped. It belongs
//        to one image; another image shown has none.
//

import Foundation
import ImagoCore
import Observation

@Observable
package final class CropDraft {
    /// The image it is drawn on; nil while nothing is being cropped.
    package private(set) var itemID: OpenItem.ID?
    package private(set) var region: PixelCrop?

    package init() {}

    package func isOn(_ item: OpenItem) -> Bool { itemID == item.id }

    package func begin(on item: OpenItem) { (itemID, region) = (item.id, nil) }

    package func setRegion(_ region: PixelCrop?) { if itemID != nil { self.region = region } }

    /// One of the four numbers the rectangle can be typed as, in pixels; left and top from 0.
    package enum Side: String, CaseIterable { case left, top, width, height }

    package func value(_ side: Side) -> Int? {
        region.map { region in
            switch side {
            case .left: region.col
            case .top: region.row
            case .width: region.width
            case .height: region.height
            }
        }
    }

    /// Takes a typed number, on an image of `width` by `height`: held inside the image, and cut there when the rectangle would reach out.
    /// Without a rectangle the others are the whole image's.
    package func set(_ side: Side, to value: Int, width: Int, height: Int) {
        guard itemID != nil, width > 0, height > 0 else { return }
        var left = region?.col ?? 0, top = region?.row ?? 0, wide = region?.width ?? width, high = region?.height ?? height
        switch side {
        case .left: left = min(max(value, 0), width - 1)
        case .top: top = min(max(value, 0), height - 1)
        case .width: wide = max(value, 1)
        case .height: high = max(value, 1)
        }
        wide = min(wide, width - left)
        high = min(high, height - top)
        // The whole image is no crop.
        region = wide == width && high == height ? nil : PixelCrop(row: top, col: left, height: high, width: wide)
    }

    package func end() { (itemID, region) = (nil, nil) }
}
