import XCTest
import UIKit
import ImageIO
@testable import PocketCompanion

@MainActor final class PortraitPhotoImportTests: XCTestCase {
    private func folder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("portrait-import-test-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }
    private func photo(_ root: URL, size: CGSize = CGSize(width: 3000, height: 1500)) throws -> URL {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = false
        let data = UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            UIColor.cyan.setFill()
            context.fill(CGRect(x: 20, y: 20, width: size.width / 2, height: size.height / 2))
        }
        let url = root.appendingPathComponent(UUID().uuidString + ".png")
        try data.write(to: url)
        return url
    }
    private func image(_ root: URL, _ art: EBArt, _ file: String) throws -> CGImage {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(root.appendingPathComponent(try XCTUnwrap(art.importedFolder)).appendingPathComponent(file) as CFURL, nil))
        return try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
    }
    func testMainPhotoIsBoundedStaticAndKeepsTransparency() throws {
        let root = try folder(), input = try photo(root)
        let original = try Data(contentsOf: input)
        let art = try EBPortraitPhotoImport.copy(input, role: .linchuang, slot: .closed, preserving: EBArt(), root: root)
        let decoded = try image(root, art, art.closed)
        XCTAssertEqual(decoded.width, 2048); XCTAssertEqual(decoded.height, 1024)
        XCTAssertFalse(art.useEmotions); XCTAssertTrue(art.open.isEmpty)
        XCTAssertNotEqual(decoded.alphaInfo, .none)
        XCTAssertEqual(try Data(contentsOf: input), original)
    }
    func testOptionalOpenPhotoKeepsMainAndOriginalDirectory() throws {
        let root = try folder(), first = try photo(root, size: CGSize(width: 300, height: 600))
        let main = try EBPortraitPhotoImport.copy(first, role: .zuojian, slot: .closed, preserving: EBArt(), root: root)
        let oldFile = root.appendingPathComponent(try XCTUnwrap(main.importedFolder)).appendingPathComponent(main.closed)
        let saved = try Data(contentsOf: oldFile)
        let opened = try photo(root, size: CGSize(width: 300, height: 600))
        let pair = try EBPortraitPhotoImport.copy(opened, role: .zuojian, slot: .open, preserving: main, root: root)
        XCTAssertNotEqual(pair.importedFolder, main.importedFolder)
        XCTAssertEqual(try image(root, pair, pair.closed).height, 600)
        XCTAssertEqual(try image(root, pair, pair.open).height, 600)
        XCTAssertEqual(try Data(contentsOf: oldFile), saved)
        let replacement = try EBPortraitPhotoImport.copy(first, role: .zuojian, slot: .closed, preserving: pair, root: root)
        XCTAssertTrue(replacement.open.isEmpty)
    }
    func testBadImageAndInvalidOldPathLeavePreviousFilesUntouched() throws {
        let root = try folder()
        let invalid = root.appendingPathComponent("bad.png"); try Data("not an image".utf8).write(to: invalid)
        let before = Set(try FileManager.default.contentsOfDirectory(atPath: root.path))
        XCTAssertThrowsError(try EBPortraitPhotoImport.copy(invalid, role: .load, slot: .closed, preserving: EBArt(), root: root))
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: root.path)), before)
        var old = EBArt(); old.importedFolder = "../another-folder"
        XCTAssertThrowsError(try EBPortraitPhotoImport.copy(invalid, role: .load, slot: .open, preserving: old, root: root))
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: root.path)), before)
    }
}
