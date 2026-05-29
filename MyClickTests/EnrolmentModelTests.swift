import XCTest
@testable import MyClick

final class EnrolmentModelTests: XCTestCase {
    func test_acceptsOnlyExactlyOneFace() {
        XCTAssertFalse(EnrolmentModel.acceptsFrame(faceCount: 0))
        XCTAssertTrue(EnrolmentModel.acceptsFrame(faceCount: 1))
        XCTAssertFalse(EnrolmentModel.acceptsFrame(faceCount: 2))
    }

    func test_isCompleteAtTargetTemplateCount() {
        XCTAssertFalse(EnrolmentModel.isComplete(templateCount: 5, target: 6))
        XCTAssertTrue(EnrolmentModel.isComplete(templateCount: 6, target: 6))
    }
}
