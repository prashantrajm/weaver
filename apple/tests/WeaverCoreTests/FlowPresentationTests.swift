import XCTest
@testable import InspectorKit

final class FlowPresentationTests: XCTestCase {
    func testPathAndQuerySplitsAtFirstQuestionMark() {
        let parts = FlowPresentation.pathAndQuery("/api/v3/profile/links?t=1797406203066&next=a?b")
        XCTAssertEqual(parts.path, "/api/v3/profile/links")
        XCTAssertEqual(parts.query, "?t=1797406203066&next=a?b")
    }

    func testPathAndQueryWithoutQuery() {
        XCTAssertEqual(FlowPresentation.pathAndQuery("/api/v4/chatpreview").path, "/api/v4/chatpreview")
        XCTAssertNil(FlowPresentation.pathAndQuery("/api/v4/chatpreview").query)
        XCTAssertEqual(FlowPresentation.pathAndQuery("").path, "/")
    }
}
