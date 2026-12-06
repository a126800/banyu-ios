import XCTest
@testable import PocketCompanion

@MainActor final class TriadSessionTests: XCTestCase {
    func testStableRosterAndDisplayOrder() {
        XCTAssertEqual(TriadStore.roster.map(\.rawValue), ["zuojian", "linchuang", "load"])
        XCTAssertEqual(EBRole.resolve("L"), .load)
        XCTAssertEqual(EBRole.resolve("Load"), .load)
    }

    func testTriadArchiveIsolatedPublicConversationRoundTrips() throws {
        var session = TriadSession()
        session.scene = "四个人一起待在休息室"
        session.intensity = .mildJealousy
        session.messages = [
            TriadMessage(sessionID: session.id, speakerID: nil, chinese: "我想听你们聊聊。"),
            TriadMessage(sessionID: session.id, speakerID: .zuojian, chinese: "那我先说。", emotion: "shy")
        ]
        let archive = TriadArchive(sessions: [session], activeID: session.id)
        let decoded = try JSONDecoder().decode(TriadArchive.self, from: JSONEncoder().encode(archive))
        XCTAssertEqual(decoded.activeID, session.id)
        XCTAssertEqual(decoded.sessions.first?.messages.map(\.speakerID), [nil, .zuojian])
        XCTAssertEqual(decoded.sessions.first?.messages.map(\.sessionID), [session.id, session.id])
        XCTAssertEqual(decoded.sessions.first?.intensity, .mildJealousy)
    }
}
