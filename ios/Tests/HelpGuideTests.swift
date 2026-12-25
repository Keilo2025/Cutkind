// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest
@testable import Cutkind

final class HelpGuideTests: XCTestCase {
    func testOfflineGuide() throws {
        struct Fixture: Decodable { let first, search, match, last: String }
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "help", withExtension: "json"))
        let check = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
        let topics = HelpTopic.topics
        XCTAssertEqual(topics.first?.id, check.first)
        XCTAssertEqual(topics.last?.id, check.last)
        XCTAssertEqual(topics.filter { $0.matches(check.search.uppercased()) }.map(\.id), [check.match])
        XCTAssertFalse(topics.contains { $0.matches("Finder") })
        for topic in topics {
            XCTAssertGreaterThanOrEqual(topic.instructions.count, 3)
            XCTAssertNotNil(topic.screenshot, topic.id)
        }
    }
}
