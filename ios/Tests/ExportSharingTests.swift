// SPDX-License-Identifier: GPL-3.0-or-later
import CoreTransferable
import UniformTypeIdentifiers
import XCTest
@testable import Cutkind

final class ExportSharingTests: XCTestCase {
    func testExportDestinations() throws {
        struct Destination: Decodable { let name: String, url: URL }
        let file = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "export-sharing", withExtension: "json"))
        let expected = try JSONDecoder().decode([Destination].self, from: Data(contentsOf: file))
        XCTAssertEqual(ShareDestination.allCases.map(\.rawValue), expected.map(\.name))
        XCTAssertEqual(ShareDestination.allCases.map(\.url), expected.map(\.url))
        if #available(iOS 18.2, *) {
            XCTAssertTrue(ExportedMovie.exportedContentTypes().contains(.mpeg4Movie))
        }
    }
}
