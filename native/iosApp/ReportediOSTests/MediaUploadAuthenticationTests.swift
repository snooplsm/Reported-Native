import XCTest
@testable import ReportediOS

final class MediaUploadAuthenticationTests: XCTestCase {
    func testUploadRequestIncludesSessionAndCorrectVideoContentType() throws {
        let url = URL(string: "https://testparse.rprtd.app/parse/files/synthetic.mov")!
        let request = try ParseMediaUploader.makeUploadRequest(url: url, mimeType: "video/quicktime", sessionToken: "synthetic-unit-test-token")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url, url)
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Parse-Session-Token"), "synthetic-unit-test-token")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "video/quicktime")
        XCTAssertNotNil(request.value(forHTTPHeaderField: "X-Parse-Application-Id"))
        XCTAssertNotNil(request.value(forHTTPHeaderField: "X-Parse-JavaScript-Key"))
        XCTAssertNil(request.value(forHTTPHeaderField: "X-Parse-Master-Key"))
    }

    func testMissingOrBlankSessionCannotCreateUploadRequest() {
        let url = URL(string: "https://testparse.rprtd.app/parse/files/synthetic.mp4")!
        for token: String? in [nil, "", "   "] {
            XCTAssertThrowsError(try ParseMediaUploader.makeUploadRequest(url: url, mimeType: "video/mp4", sessionToken: token))
        }
    }
}
