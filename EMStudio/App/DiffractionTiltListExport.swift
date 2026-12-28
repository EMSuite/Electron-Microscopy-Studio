#if os(macOS)
//
//  DiffractionTiltListExport.swift
//  Role: the holder's Tilt List CSV (#815): the plan's CSV with its methods record inside (#817's rule), written into the
//        launch's `--export-dir` when there is one (a UI journey cannot drive the panel), else through the save panel (`ExportPanels.exportText`).
//

import Foundation
import ImagoCore
import TEMCore
import TEMSession

nonisolated enum DiffractionTiltListExport {
    static func baseName(of imageFileName: String) -> String { (imageFileName as NSString).deletingPathExtension + " tilt list" }
}

extension ExportSnapshot {
    /// The tilt list CSV with its methods record inside.
    static func tiltListCSV(_ plan: TiltPlan, image: CalibratedImage, openItems: OpenItems) -> String {
        embeddingMethods(in: plan.csv(), of: image, openItems: openItems) {
            ExportMethods.tiltListRecord(app: $0, source: $1, plan: plan)
        }
    }
}
#endif // os(macOS) whole file
