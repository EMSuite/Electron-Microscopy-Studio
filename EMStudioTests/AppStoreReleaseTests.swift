//
//  AppStoreReleaseTests.swift
//  One tag, two builds (macTEM#103): tools/release.sh builds the Developer ID DMG, tools/release-store.sh the App Store
//  package. The export options and the script's guards are files a later edit can quietly break; these read them. Both
//  scripts check the built app through tools/lib/release-checks.sh: the three HDF5 frameworks and the demo files by name,
//  the store app's sandbox entitlements exactly, and the download's Developer ID signature before it is uploaded.
//

import XCTest
import TEMCore
import TEMSession

nonisolated final class AppStoreReleaseTests: XCTestCase {
    private let root = URL(fileURLWithPath: #filePath).resolvingSymlinksInPath().deletingLastPathComponent()
        .deletingLastPathComponent()

    /// Mutation: method back to "developer-id", destination "upload", or another team - red.
    func testTheStoreExportOptionsExportAnAppStorePackageForTheTeam() throws {
        let url = root.appendingPathComponent("tools/lib/ExportOptions-AppStore.plist")
        let options = try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
            as? [String: Any])
        XCTAssertEqual(options["method"] as? String, "app-store-connect")
        XCTAssertEqual(options["destination"] as? String, "export", "the export never uploads; --upload is its own step")
        XCTAssertEqual(options["teamID"] as? String, "3B8SMSSAX4")
        XCTAssertEqual(options["signingStyle"] as? String, "automatic")
    }

    /// Mutation: drop a product check, or let the script upload without --upload - red.
    func testTheStoreScriptChecksItsProductAndUploadsOnlyWhenAsked() throws {
        let script = try String(contentsOf: root.appendingPathComponent("tools/release-store.sh"), encoding: .utf8)
        for check in ["MACEM_STORE_BUILD=YES", "ARCHS=arm64", "pkgutil --check-signature", "com.apple.security.app-sandbox",
                      "get-task-allow", "PrivacyInfo.xcprivacy", "ITSAppUsesNonExemptEncryption", "Sparkle.framework",
                      "ExportOptions-AppStore.plist", "describe --exact-match --tags HEAD"] {
            XCTAssertTrue(script.contains(check), "release-store.sh no longer checks \(check)")
        }
        XCTAssertEqual(script.components(separatedBy: "--upload-app").count - 1, 1)
        let guardLine = try XCTUnwrap(script.range(of: "if (( UPLOAD == 1 )); then"))
        let uploadLine = try XCTUnwrap(script.range(of: "--upload-app"))
        XCTAssertLessThan(guardLine.lowerBound, uploadLine.lowerBound, "the upload sits behind --upload")
    }

    /// Both scripts run the shared checks on the app they built, and no framework comes from a (N) glob, which drops a path that
    /// does not exist (the old loops did, so an app that had lost a framework passed). The download's script keeps its tag,
    /// notarization and stapling. Mutation: a script stops sourcing the checks or calling one, or globs a framework again - red.
    func testBothReleaseScriptsRunTheSharedProductChecks() throws {
        for name in ["release.sh", "release-store.sh"] {
            let code = try Self.codeLines(of: root.appendingPathComponent("tools/\(name)"))
            for call in [". \"$ROOT/tools/lib/release-checks.sh\"", "assert_mactem_bundle_arm64_only \"$APP\"",
                         "assert_mactem_demo_data \"$APP\""] {
                XCTAssertTrue(code.contains { $0.hasPrefix(call) }, "\(name) does not run \(call)")
            }
            XCTAssertFalse(code.contains { $0.contains("/Frameworks/") && $0.contains("(N)") },
                           "\(name) takes a framework from a (N) glob")
        }
        let store = try Self.codeLines(of: root.appendingPathComponent("tools/release-store.sh"))
        XCTAssertTrue(store.contains { $0.hasPrefix("assert_mactem_store_entitlements \"$OUT/store-entitlements.plist\"") },
                      "release-store.sh does not check the store app's entitlements exactly")
        let download = try String(contentsOf: root.appendingPathComponent("tools/release.sh"), encoding: .utf8)
        for check in ["describe --exact-match --tags HEAD", "notarytool submit", "stapler staple", "get-task-allow"] {
            XCTAssertTrue(download.contains(check), "release.sh no longer runs \(check)")
        }
    }

    /// The checks name what they check: each HDF5 framework, each shipped demo file (`DemoDocuments.Shipped`), and the store app's
    /// sandbox entitlements as exactly those of EMStudio.entitlements, which the store build signs with. Mutation: a framework or a demo
    /// file left out, a (N) glob, an entitlement added to one list and not the other - red.
    func testTheReleaseChecksNameEachFrameworkDemoFileAndEntitlement() throws {
        let checks = try Self.codeLines(of: root.appendingPathComponent("tools/lib/release-checks.sh"))
        let code = checks.joined(separator: "\n")
        XCTAssertTrue(code.contains("for library in FormatoLibHDF5 FormatoLibSZ FormatoLibAEC; do"), "the three frameworks by name")
        XCTAssertFalse(code.contains("(N)"), "a (N) glob drops a path that does not exist")

        let demoLoop = try XCTUnwrap(checks.first { $0.hasPrefix("for file in ") && $0.hasSuffix("; do") }, "no loop over the demo files")
        let listed = demoLoop.dropFirst("for file in ".count).dropLast("; do".count).split(separator: " ").map(String.init)
        let shipped = DemoDocuments.Shipped.all.map(\.relativePath)
        XCTAssertEqual(listed.count, shipped.count)
        XCTAssertEqual(Set(listed), Set(shipped))

        let url = root.appendingPathComponent("EMStudio/EMStudio.entitlements")
        let entitlements = try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
            as? [String: Any])
        let sandbox = entitlements.keys.filter { $0.hasPrefix("com.apple.security.") }.sorted()
        XCTAssertEqual(sandbox, ["com.apple.security.app-sandbox", "com.apple.security.files.bookmarks.app-scope",
                                 "com.apple.security.files.user-selected.read-write", "com.apple.security.network.client",
                                 "com.apple.security.network.server"],
                       "the store listing declares these: the files, the Materials Project (#778), and the agent door's loopback listener")
        XCTAssertTrue(code.contains("local -a expected=(" + sandbox.joined(separator: " ") + ")"),
                      "the store check's list is not EMStudio.entitlements's")
    }

    /// The download's script checks, before the upload, what notarization refuses: the app and each HDF5 framework signed by the
    /// Developer ID certificate with the hardened runtime and a secure timestamp (the shared check reads the three marks from
    /// `codesign -dvv` and names the three frameworks), and it validates each ticket right after stapling it, the app's and the
    /// DMG's. Mutation: the signature check dropped or moved after the first submit, a `stapler validate` dropped or moved away
    /// from its staple, a mark no longer read, the frameworks no longer checked - red.
    func testTheDownloadScriptChecksTheSignatureBeforeTheUploadAndValidatesEachStapledTicket() throws {
        let download = try Self.codeLines(of: root.appendingPathComponent("tools/release.sh"))
        let signed = try XCTUnwrap(download.firstIndex { $0.hasPrefix("assert_mactem_bundle_developer_id_signed \"$APP\" \"$IDENTITY\"") },
                                   "release.sh does not check the Developer ID signature")
        let upload = try XCTUnwrap(download.firstIndex { $0.contains("notarytool submit") }, "release.sh no longer notarizes")
        XCTAssertLessThan(signed, upload, "the signature is checked before the upload, not after it")
        for target in ["$APP", "$DMG"] {
            let staple = try XCTUnwrap(download.firstIndex { $0.hasPrefix("xcrun stapler staple \"\(target)\"") },
                                       "release.sh does not staple \(target)")
            XCTAssertTrue(download.indices.contains(staple + 1) && download[staple + 1].hasPrefix("xcrun stapler validate \"\(target)\""),
                          "release.sh does not validate the ticket it stapled to \(target)")
        }
        let checks = try Self.codeLines(of: root.appendingPathComponent("tools/lib/release-checks.sh"))
        for mark in ["codesign -dvv", "*\"Authority=$2\"*", "*\"(runtime)\"*", "*\"Timestamp=\"*"] {
            XCTAssertTrue(checks.contains { $0.contains(mark) }, "the signature check no longer reads \(mark)")
        }
        let perFramework = "assert_mactem_developer_id_signed \"$app/Contents/Frameworks/$library.framework\" \"$identity\""
        XCTAssertTrue(checks.contains { $0.hasPrefix(perFramework) }, "the signature check no longer reads each framework")
    }

    /// The code lines of a shell script, each without its leading blanks: no blank line, no comment.
    private static func codeLines(of url: URL) throws -> [String] {
        try String(contentsOf: url, encoding: .utf8).components(separatedBy: "\n")
            .map { line in String(line.drop { $0 == " " || $0 == "\t" }) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
    }

    /// App Review refuses "Mac" in an App Store app's name (guideline 5.2.5; mac4DSTEM 5.2.0 rejected 16 Nov 2026). Both builds are
    /// "Electron Microscopy Studio" (menu bar "Microscopy Studio") since 2.1.1 (#759); up to 2.1.0 the website download was macEM.
    /// Mutation: "mac" back in either build's name, the builds named apart, PRODUCT_NAME a literal again, CFBundleName dropped from a
    /// plist, or release-store.sh not checking the names - red.
    func testBothBuildsCarryNamesWithoutMac() throws {
        let config = try String(contentsOf: root.appendingPathComponent("Config/Version.xcconfig"), encoding: .utf8)
        func setting(_ key: String) -> String? {
            config.split(separator: "\n").first { $0.hasPrefix("\(key) = ") }.map { String($0.dropFirst(key.count + 3)) }
        }
        XCTAssertEqual(setting("MACEM_APP_NAME_YES"), "Electron Microscopy Studio")
        XCTAssertEqual(setting("MACEM_MENU_NAME_YES"), "Microscopy Studio")
        XCTAssertEqual(setting("MACEM_APP_NAME_NO"), "Electron Microscopy Studio", "the website download has the same name (#759)")
        XCTAssertEqual(setting("MACEM_MENU_NAME_NO"), "Microscopy Studio")
        for key in ["MACEM_APP_NAME_YES", "MACEM_MENU_NAME_YES", "MACEM_APP_NAME_NO", "MACEM_MENU_NAME_NO"] {
            XCTAssertFalse(try XCTUnwrap(setting(key)).lowercased().contains("mac"), key)
        }
        XCTAssertLessThanOrEqual(try XCTUnwrap(setting("MACEM_APP_NAME_YES")).count, 30, "App Store Connect's name limit")

        let project = try String(contentsOf: root.appendingPathComponent("EMStudio.xcodeproj/project.pbxproj"), encoding: .utf8)
        XCTAssertEqual(project.components(separatedBy: "PRODUCT_NAME = \"$(MACEM_APP_NAME_$(MACEM_STORE_BUILD))\";").count - 1, 3)
        XCTAssertEqual(project.components(separatedBy: "INFOPLIST_KEY_CFBundleDisplayName = \"$(PRODUCT_NAME)\";").count - 1, 3)
        XCTAssertEqual(project.components(separatedBy: "PRODUCT_MODULE_NAME = EMStudio;").count - 1, 6,
                       "the module never changes: three configurations of the Mac app, three of the iPad app")
        for plist in ["EMStudio/Info.plist", "EMStudio/Info-Direct.plist"] {
            let info = try XCTUnwrap(PropertyListSerialization.propertyList(
                from: Data(contentsOf: root.appendingPathComponent(plist)), format: nil) as? [String: Any])
            XCTAssertEqual(info["CFBundleName"] as? String, "$(MACEM_MENU_NAME)", plist)
        }

        let store = try Self.codeLines(of: root.appendingPathComponent("tools/release-store.sh"))
        XCTAssertTrue(store.contains { $0.hasPrefix("assert_mactem_store_names \"$APP\" \"$ROOT\"") },
                      "release-store.sh does not check the store app's names")
    }

    /// The name a sentence on screen uses comes from the bundle; anything else falls back to the app's name.
    func testTheAppNameComesFromTheBundle() {
        XCTAssertEqual(AppName.display(from: ["CFBundleDisplayName": "Electron Microscopy Studio", "CFBundleName": "Microscopy Studio"]),
                       "Electron Microscopy Studio")
        XCTAssertEqual(AppName.display(from: ["CFBundleName": "Microscopy Studio"]), "Microscopy Studio")
        XCTAssertEqual(AppName.display(from: nil), "Electron Microscopy Studio")
        XCTAssertEqual(AppName.display, "Electron Microscopy Studio", "the test host, the website flavour, has the same name (#759)")
    }
}
