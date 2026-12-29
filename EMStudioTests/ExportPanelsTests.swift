//
//  ExportPanelsTests.swift
//  Where Export Session Report's panel opens (`ExportPanels.defaultFolder(for:)`): in the folder of a file the session read, never inside
//  the app's own bundle, where the shipped demos live (an App Store install cannot be written to there, and a write would change the
//  signed bundle), nor on a generated demo's path, which does not exist; then the system chooses.
//  Red before the change: the panel took the first row file's folder as it was, so after Help > Open Demo Data > Ni EBSD Patterns it
//  opened in Contents/Resources/DemoData/nickel_ebsd_large.
//

import XCTest
import TEMSession
@testable import EMStudio

nonisolated final class ExportPanelsTests: XCTestCase {

    /// A file on disk gives its folder; the shipped Ni EBSD demo (in the bundle), a generated demo and no file give nil; the report's
    /// panel takes the first folder its rows give. Mutation: the row file's folder taken as it is - red on the shipped demo.
    func testTheSessionReportPanelNeverOpensInsideTheAppBundle() throws {
        XCTAssertEqual(ExportPanels.defaultFolder(for: URL(fileURLWithPath: "/tmp/a/x.h5"))?.path, "/tmp/a")
        let shipped = try XCTUnwrap(DemoDocuments.Shipped.nickelEBSD.url, "the test host carries the shipped demo data")
        XCTAssertTrue(shipped.path.hasPrefix(Bundle.main.bundleURL.path), "the shipped demo lives in the app's bundle")
        XCTAssertNil(ExportPanels.defaultFolder(for: shipped))
        XCTAssertNil(ExportPanels.defaultFolder(for: DemoDocuments.ebsdURL))
        XCTAssertNil(ExportPanels.defaultFolder(for: nil))

        let root = URL(fileURLWithPath: #filePath).resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("EMStudio/App/ExportPanels.swift"), encoding: .utf8)
        XCTAssertTrue(source.contains("rows.filter { $0.kind != .export }.compactMap { defaultFolder(for: $0.file) }.first"),
                      "the session report's panel takes its folder from defaultFolder(for:)")
    }

    /// #507: the demos Help > Open Demo Data writes to the temporary folder (the stack, the SEM image, the spectrum) give nil, as the
    /// generated and shipped ones do, so no export panel suggests that scratch folder; a file of the same name elsewhere keeps its folder.
    /// Every export snapshot takes its folder from `defaultFolder(for:)`. Red before: each gave its `macEM-demo-*` folder, and the image,
    /// profile, FFT and results snapshots took the file's folder as it was.
    func testTheOnDiskDemosGiveNoExportFolder() throws {
        for file in [try DemoDocuments.stackFile(), try DemoDocuments.semImageFile(), try DemoDocuments.spectrumFile()] {
            XCTAssertTrue(DemoDocuments.isWrittenDemo(file), file.path)
            XCTAssertNil(ExportPanels.defaultFolder(for: file), file.path)
        }
        let elsewhere = URL(fileURLWithPath: "/data/macEM-demo-sem/Demo SEM image.tif")
        XCTAssertFalse(DemoDocuments.isWrittenDemo(elsewhere))
        XCTAssertEqual(ExportPanels.defaultFolder(for: elsewhere)?.path, "/data/macEM-demo-sem")
        // #764: the demos are written under the new name, and the folders 2.1.0 wrote are still scratch.
        XCTAssertEqual(try DemoDocuments.semImageFile().deletingLastPathComponent().lastPathComponent,
                       "Electron-Microscopy-Studio-demo-sem")
        let older = FileManager.default.temporaryDirectory.appendingPathComponent("macEM-demo-sem/Demo SEM image.tif")
        XCTAssertTrue(DemoDocuments.isWrittenDemo(older), older.path)
        XCTAssertNil(ExportPanels.defaultFolder(for: older))

        let root = URL(fileURLWithPath: #filePath).resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent()
        for file in ["Sources/TEMSession/ExportSnapshot", "Sources/TEMSession/FFTExportSnapshot", "Sources/TEMSession/ExportSnapshot+Results"] {
            let source = try String(contentsOf: root.appendingPathComponent(file + ".swift"), encoding: .utf8)
            XCTAssertFalse(source.contains("directory: url?.deletingLastPathComponent()"), file)
            XCTAssertFalse(source.contains("directory: item.url.deletingLastPathComponent()"), file)
            XCTAssertTrue(source.contains("defaultFolder(for: "), file)
        }
    }
}
