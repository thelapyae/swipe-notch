import XCTest
@testable import SwipeNotch

final class AgentUsageTests: XCTestCase {
    func testSeparateCodexAccountSnapshotsDecode() throws {
        let json = """
        {"codex":{"meters":[{"label":"5h","remaining":60}],"balance":null},
         "codexAccounts":{"Account 1":{"meters":[{"label":"Weekly","remaining":25}],"balance":null}},
         "claude":{"meters":[],"balance":null},"opencode":{"meters":[],"balance":null}}
        """
        let report = try JSONDecoder().decode(UsageReport.self, from: Data(json.utf8))
        XCTAssertEqual(report.codex.meters.first?.remaining, 60)
        XCTAssertEqual(report.codexAccounts?["Account 1"]?.meters.first?.remaining, 25)
    }
}
