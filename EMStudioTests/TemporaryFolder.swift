//
//  TemporaryFolder.swift
//  One way for a test to write files: a folder of its own that goes when the test ends. The stack tests left theirs behind,
//  2.4 GB in two days on one Mac.
//

import XCTest

nonisolated extension XCTestCase {
    /// A new, empty folder in the temporary folder, for this test alone. It is deleted when the test ends, also when it fails.
    func folderOfThisTest() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(type(of: self))-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }
}
