//
//  WrittenFile.swift
//  A file an export has just written, read back from disk the way another program reads it: a CSV by its lines, a picture through
//  ImageIO, a PDF through PDFKit, an SVG as XML, and the methods record each of them carries. Shared by the read-back tests
//  (`FigureAndTableReadBackTests`, `RoomExportReadBackTests`).
//

import CoreGraphics
import FormatoCore
import Foundation
import ImageIO
import PDFKit
import ShellExport
import TEMCore
import XCTest

nonisolated enum WrittenFile {
    /// A CSV: the column names, the data lines under them, the text without its methods line, and the record that line holds.
    struct Table {
        let columns: [String]
        let rows: [String]
        let textWithoutRecord: String
        let record: MethodsRecord?
    }

    /// A PDF's one page: its text, its width in millimetres, and the record in the document's Subject.
    struct Page {
        let text: String
        let widthMM: Double
        let record: MethodsRecord?
    }

    /// An SVG: its `width` attribute, all its text, how many pictures it embeds, and the record in its `<metadata>`.
    struct Vector {
        let width: String?
        let text: String
        let pictures: Int
        let record: MethodsRecord?
    }

    static func table(_ url: URL) throws -> Table {
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(text.hasSuffix("\n"), "\(url.lastPathComponent) ends in the middle of a line")
        let kept = text.split(separator: "\n", omittingEmptySubsequences: false).filter { !$0.hasPrefix(ExportMethods.textPrefix) }
        let lines = kept.filter { !$0.hasPrefix("#") && !$0.isEmpty }.map(String.init)
        let header = try XCTUnwrap(lines.first, "\(url.lastPathComponent) has no header line")
        return Table(columns: header.components(separatedBy: ","), rows: Array(lines.dropFirst()), textWithoutRecord: kept.joined(separator: "\n"),
                     record: ExportMethods.record(inText: text))
    }

    /// A picture's size once ImageIO has decoded it; a file that is no picture fails the test.
    static func picture(_ url: URL) throws -> (width: Int, height: Int) {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil), "\(url.lastPathComponent) cannot be read")
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil), "\(url.lastPathComponent) is no picture")
        return (image.width, image.height)
    }

    static func page(_ url: URL) throws -> Page {
        let document = try XCTUnwrap(PDFDocument(url: url), "\(url.lastPathComponent) is no PDF")
        XCTAssertEqual(document.pageCount, 1, url.lastPathComponent)
        let page = try XCTUnwrap(document.page(at: 0), "\(url.lastPathComponent) has no page")
        let subject = document.documentAttributes?[PDFDocumentAttribute.subjectAttribute] as? String
        return Page(text: page.string ?? "", widthMM: Double(page.bounds(for: .mediaBox).width) / 72 * 25.4,
                    record: try subject.map { try MethodsRecord.decode($0) })
    }

    static func vector(_ url: URL) throws -> Vector {
        let root = try XCTUnwrap(try XMLDocument(contentsOf: url, options: []).rootElement(), "\(url.lastPathComponent) has no element")
        XCTAssertEqual(root.name, "svg", url.lastPathComponent)
        let children = root.children ?? []
        let metadata = children.first { $0.name == "metadata" }?.stringValue
        return Vector(width: (root.attributes ?? []).first { $0.name == "width" }?.stringValue,
                      text: children.filter { $0.name == "text" }.compactMap(\.stringValue).joined(separator: "\n"),
                      pictures: children.filter { $0.name == "image" }.count,
                      record: try metadata.map { try MethodsRecord.decode($0) })
    }

    static func object(_ url: URL) throws -> [String: Any] {
        try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any], "\(url.lastPathComponent) is no JSON object")
    }
}
