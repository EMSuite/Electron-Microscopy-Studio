//
//  ScanOnly.swift
//  Role: a picture as the Image room measures it: the microscope's own record applied (a Zeiss or Tescan pixel size the TIFF reader left out)
//        and the databar cut off, so that every number is of the scan. The iPad app's open; the Mac app's `AppState.decode` does the same steps
//        and keeps the cut rows for its databar switch. LengthReadingTests holds the two together.
//

import TEMBase

package nonisolated enum ScanOnly {
    package static func of(_ opened: CalibratedImage, path: String) -> CalibratedImage {
        let record = SEMImageMetadata.read(path: path)
        let whole = record?.calibrated(opened) ?? opened
        return ImageDatabar.cut(from: whole, sem: record)?.scan ?? whole
    }
}
