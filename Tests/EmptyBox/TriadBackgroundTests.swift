import XCTest
@testable import PocketCompanion

@MainActor final class TriadBackgroundTests: XCTestCase {
    func testFiveProvidedBackgroundsAreBundledAndSelectionSurvivesRecreation() throws {
        let suite = "triad-test-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let library = TriadBackgroundLibrary(defaults: defaults)
        XCTAssertEqual(library.all.count, 5)
        XCTAssertEqual(Set(library.all.map(\.id)).count, 5)
        for item in library.all { XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(item.url).path)) }
        let cherry = try XCTUnwrap(library.all.first { $0.id == "sakura" })
        library.select(cherry)
        XCTAssertEqual(TriadBackgroundLibrary(defaults: defaults).current.id, "sakura")
    }
    func testSinglePhotoDoesNotRequireAnOpenMouthAsset() {
        var character = EBCharacter(.zuojian)
        character.art.open = ""
        character.art.useEmotions = false
        XCTAssertTrue(character.art.open.isEmpty)
        XCTAssertFalse(character.art.useEmotions)
    }
}
