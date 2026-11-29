import XCTest
@testable import PocketCompanion

@MainActor
final class CompanionSelectionTests: XCTestCase {
    func testBuiltinSelectionUpdatesAppearancePersistsAndKeepsThreads() {
        let defaults = UserDefaults.standard
        let previous = defaults.object(forKey: "companion")
        defer {
            if let previous { defaults.set(previous, forKey: "companion") }
            else { defaults.removeObject(forKey: "companion") }
        }
        let chat = ChatStore()
        let voice = Voice()
        let originalThreads = chat.conversations.mapValues { $0.messages.map(\.id) }
        XCTAssertEqual(Companion.allCases.count, 4)
        for role in [Companion.zuojian, .linchuang, .load, .deepseekChan] {
            chat.choose(role, voice: voice)
            XCTAssertEqual(chat.companion, role)
            XCTAssertEqual(defaults.string(forKey: "companion"), role.id)
            XCTAssertEqual(chat.appearance(for: role), role)
            XCTAssertEqual(chat.conversations.mapValues { $0.messages.map(\.id) }, originalThreads)
            XCTAssertEqual(ChatStore().companion, role)
        }
    }
}
