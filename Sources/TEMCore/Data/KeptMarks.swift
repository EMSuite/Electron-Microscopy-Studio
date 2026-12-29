//
//  KeptMarks.swift
//  Role: an image's marks and the scale set by hand as the app itself keeps them (#1378) while they are not in the session file beside the
//        image: the two texts a session file holds, so its checks and its format are theirs, and what the session file held when they
//        were last the same.
//

import Foundation
import ImagoCore

package nonisolated struct KeptMarks: FileWork {
    package static let schema = 1

    /// The picture the marks are drawn on.
    package var identity: SessionSourceIdentity
    package var lineage: SessionLineage
    /// The lineage of the session file these marks go on from, as text; nil when they go on from none.
    package var base: String?

    package init(identity: SessionSourceIdentity, lineage: SessionLineage, base: String?) {
        self.identity = identity
        self.lineage = lineage
        self.base = base
    }

    /// The same marks on the same picture. The name does not count: the record is found by the file's contents, and a copy opened under
    /// another name writes its own.
    package static func == (a: KeptMarks, b: KeptMarks) -> Bool {
        a.lineage == b.lineage && a.base == b.base && a.identity.pixelSHA256 == b.identity.pixelSHA256 && a.identity.object == b.identity.object
            && a.identity.width == b.identity.width && a.identity.height == b.identity.height && a.identity.byteSize == b.identity.byteSize
    }

    private enum CodingKeys: String, CodingKey { case source, lineage, base }

    package init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        identity = try SessionSourceIdentity.decode(values.decode(String.self, forKey: .source))
        lineage = try SessionLineage.decode(values.decode(String.self, forKey: .lineage))
        base = try values.decodeIfPresent(String.self, forKey: .base)
    }

    package func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(identity.jsonString(), forKey: .source)
        try values.encode(lineage.jsonString(), forKey: .lineage)
        try values.encodeIfPresent(base, forKey: .base)
    }

    /// What these marks make of the image `opened`, by the session file's own rules; nil when they are not this picture's.
    package func restored(on opened: SessionSourceIdentity, x: AxisCalibration?, y: AxisCalibration?) -> SessionRestore.Restored? {
        guard let source = try? identity.jsonString(), let text = try? lineage.jsonString() else { return nil }
        let contents = SessionSidecarFile.Contents(schema: SessionSidecarFile.schema, minReader: SessionSidecarFile.schema,
                                                   source: source, lineage: text)
        return try? SessionRestore.restore(contents, opened: opened, x: x, y: y)
    }
}
