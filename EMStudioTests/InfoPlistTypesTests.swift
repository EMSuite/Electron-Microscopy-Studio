//
//  InfoPlistTypesTests.swift
//  Pins the app's declared document types to what it can read: the host app's Info.plist lists exactly
//  `ImageOpening.readableExtensions` (Finder's "Open With" offers macTEM for those and no others). Mutations
//  each test must go red under: an extension dropped from (or added to) EMStudio/Info.plist; an extension
//  added to `readableExtensions` alone. The companion files read beside a picked file are a related type
//  that claims nothing. Also the launch environment that returns closed files' memory.
//

import UniformTypeIdentifiers
import XCTest
import TEMCore
@testable import EMStudio

nonisolated final class InfoPlistTypesTests: XCTestCase {

    func testDeclaredDocumentExtensionsAreExactlyTheReadableOnes() throws {
        // The unit tests are hosted by the app: the bundle that holds `AppDelegate` is macEM.app.
        let bundle = Bundle(for: AppDelegate.self)
        let types = try XCTUnwrap(bundle.object(forInfoDictionaryKey: "CFBundleDocumentTypes") as? [[String: Any]])
        // The companion type (role None) claims nothing and is read only beside a picked file: the next test holds it.
        let declared = types.filter { $0["CFBundleTypeRole"] as? String != "None" }
            .flatMap { ($0["CFBundleTypeExtensions"] as? [String]) ?? [] }
        // The .zspy is named by its two types instead: the next test holds them.
        XCTAssertEqual(Set(declared), Set(FileRouting.openableExtensions).subtracting(["zspy"]))
        XCTAssertEqual(declared.count, Set(declared).count, "an extension is declared once")
    }

    /// HyperSpy's .zspy is a folder or a file: the app declares a type for each, so that the Finder and the Open panel show the folder as one
    /// item that can be picked. Red under: the extension alone declared, or the panel offering the file's type only.
    func testAZspyIsOfferedAsAFileAndAsAFolder() throws {
        let bundle = Bundle(for: AppDelegate.self)
        let documents = try XCTUnwrap(bundle.object(forInfoDictionaryKey: "CFBundleDocumentTypes") as? [[String: Any]])
        let named = Set(documents.flatMap { $0["LSItemContentTypes"] as? [String] ?? [] })
        XCTAssertEqual(named, ["org.hyperspy.zspy", "org.hyperspy.zspy-folder"])
        let declared = try XCTUnwrap(bundle.object(forInfoDictionaryKey: "UTImportedTypeDeclarations") as? [[String: Any]])
        XCTAssertTrue(named.isSubset(of: declared.compactMap { $0["UTTypeIdentifier"] as? String }))
        let offered = UTType.openable(["dm4", "zspy"])
        XCTAssertEqual(offered.count, 3)
        XCTAssertTrue(offered.contains { $0.conforms(to: .package) }, "\(offered)")
        XCTAssertFalse(UTType.openable(["dm4"]).contains { $0.conforms(to: .package) })
    }

    /// The iPad app takes from Files what the Mac's Image room opens, but for the kinds its Info.plist gives a reason to leave out. Red before: BMP
    /// came to the Mac app alone.
    func testTheIPadTakesFromFilesWhatTheMacsImageRoomOpens() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("EMStudioPad-Info.plist"))
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let types = try XCTUnwrap(plist["CFBundleDocumentTypes"] as? [[String: Any]])
        let taken = Set(types.flatMap { ($0["LSItemContentTypes"] as? [String]) ?? [] })
        var names: [String: String] = [:]
        for type in try XCTUnwrap(plist["UTImportedTypeDeclarations"] as? [[String: Any]]) {
            let tags = try XCTUnwrap(type["UTTypeTagSpecification"] as? [String: Any])
            for name in try XCTUnwrap(tags["public.filename-extension"] as? [String]) { names[name] = type["UTTypeIdentifier"] as? String }
        }
        let leftOut: Set = ["emi", "img", "map", "emd"]
        for name in ImageOpening.readableExtensions where !leftOut.contains(name) {
            let type = try XCTUnwrap(names[name] ?? UTType(filenameExtension: name)?.identifier, name)
            XCTAssertTrue(taken.contains(type), "\(name) is \(type)")
        }
    }

    /// The Open dialog and Finder show the type's name as the file's kind: of an .h5 file it says only that it is HDF5 (#1386). Red before: every
    /// .h5 file was an "EBSD pattern dataset".
    func testAnHDF5FileIsNotNamedAfterOneKindOfContent() throws {
        let bundle = Bundle(for: AppDelegate.self)
        let types = try XCTUnwrap(bundle.object(forInfoDictionaryKey: "CFBundleDocumentTypes") as? [[String: Any]])
        for name in ["h5", "hdf5"] {
            let type = try XCTUnwrap(types.first { ($0["CFBundleTypeExtensions"] as? [String])?.contains(name) == true })
            XCTAssertEqual(type["CFBundleTypeName"] as? String, "HDF5 file")
        }
    }

    /// The files read only beside a picked file, never opened on their own (an EDAX map's .ipr, a line scan's .csv, an SEM picture's .txt, a Ripple map's .raw), are one
    /// related item type that claims nothing: role and rank None, so macTEM stays out of the Open With menu of every CSV and text file,
    /// and no extension a room opens. Mutation: the type removed, NSIsRelatedItemType dropped from it, or its role or rank
    /// made Viewer or Alternate. Red before: no such type.
    func testTheCompanionFilesAreARelatedTypeThatClaimsNothing() throws {
        let bundle = Bundle(for: AppDelegate.self)
        let types = try XCTUnwrap(bundle.object(forInfoDictionaryKey: "CFBundleDocumentTypes") as? [[String: Any]])
        let companions = types.filter { $0["CFBundleTypeRole"] as? String == "None" }
        XCTAssertEqual(companions.count, 1)
        let type = try XCTUnwrap(companions.first)
        let extensions = try XCTUnwrap(type["CFBundleTypeExtensions"] as? [String])
        XCTAssertEqual(extensions, ["ipr", "csv", "txt", "raw"])
        XCTAssertEqual(type["LSHandlerRank"] as? String, "None")
        XCTAssertEqual(type["NSIsRelatedItemType"] as? Bool, true)
        XCTAssertTrue(Set(FileRouting.openableExtensions).isDisjoint(with: Set(extensions)))
    }

    /// Every extension a room reads is one an Open routes: a single `.msa` spectrum opens in the EDS room from Finder,
    /// the Open panel and a drop. Mutation: a room's extensions left out of `openableExtensions`.
    func testEveryRoomsExtensionsAreOpenable() {
        let openable = Set(FileRouting.openableExtensions)
        XCTAssertTrue(openable.isSuperset(of: ImageOpening.readableExtensions))
        XCTAssertTrue(openable.isSuperset(of: EDXOpening.readableExtensions))
        XCTAssertTrue(openable.isSuperset(of: EELSOpening.readableExtensions))
        XCTAssertTrue(openable.contains("msa"))
        XCTAssertEqual(FileRouting.openableExtensions.count, openable.count, "each once")
    }

    /// A closed file's pixels go back to the system: libmalloc keeps freed large blocks resident as a cache
    /// (1.8 GB with every file closed on the 2026-10-13 drive), and `MallocLargeCache=0`, set for every LaunchServices
    /// launch through `LSEnvironment`, turns that cache off. Xcode and xctest launches do not get it. Mutation: the
    /// `LSEnvironment` entry removed from EMStudio/Info.plist, or its value not "0".
    func testLaunchesTurnOffTheLargeAllocationCache() throws {
        let bundle = Bundle(for: AppDelegate.self)
        let environment = try XCTUnwrap(bundle.object(forInfoDictionaryKey: "LSEnvironment") as? [String: String])
        XCTAssertEqual(environment["MallocLargeCache"], "0")
    }
}
