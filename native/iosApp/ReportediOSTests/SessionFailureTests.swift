import XCTest
import Combine
import SharedCore
@testable import ReportediOS

@MainActor
final class SessionFailureTests: XCTestCase {
    func testExpiredSessionRejectedByTestServerWithoutUploading() async throws {
        let server = RemoteConfigOverrides.shared.parseServerUrl(fallback: ParseSettings.value("REPORTED_PARSE_SERVER_URL"))
        XCTAssertEqual(server, "https://testparse.rprtd.app/parse")
        guard server == "https://testparse.rprtd.app/parse" else { return }
        let url = URL(string: server + "/files/expired-session-no-upload.jpg")!
        let request = try ParseMediaUploader.makeUploadRequest(url: url, mimeType: "image/jpeg", sessionToken: "invalid-expired-regression-token")
        let (data, response) = try await URLSession.shared.upload(for: request, from: Data("synthetic".utf8))
        XCTAssertGreaterThanOrEqual(try XCTUnwrap((response as? HTTPURLResponse)?.statusCode), 400)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(body["code"] as? Int, 209, "Parse must reject the invalid session before file storage")
    }

    func testMissingSessionCannotBuildUploadRequest() {
        XCTAssertThrowsError(try ParseMediaUploader.makeUploadRequest(
            url: URL(string: "https://testparse.rprtd.app/parse/files/no-session.jpg")!,
            mimeType: "image/jpeg", sessionToken: nil
        )) { error in
            XCTAssertTrue(error.localizedDescription.contains("Sign in again"))
        }
    }

    func testAuthenticationFailureKeepsDraftAndStopsSpinner() async {
        var initial = ComposerState()
        initial.plate = "TEST123"
        initial.keptPlateCorrectionRaw = initial.plate
        initial.plateRegion = "NY"
        initial.address = "1 Broadway, Manhattan, NY"
        initial.occurredAtIso = "2026-12-08T17:00:00Z"
        initial.selectedComplaintId = "test"
        initial.selectedComplaintIds = ["test"]
        initial.primaryMedia = .init(fileURL: URL(fileURLWithPath: "/tmp/auth-fixture.jpg"), displayName: "auth-fixture.jpg", isVideo: false)
        var dependencies = ComposerSubmissionDependencies()
        dependencies.loadSession = { throw URLError(.userAuthenticationRequired) }
        dependencies.uploadMedia = { _, _, _, _, _, _ in XCTFail("Must not upload"); return [] }
        dependencies.submitReport = { _ in XCTFail("Must not submit"); return "unexpected" }
        dependencies.clearDraft = { XCTFail("Must preserve draft") }
        dependencies.cleanupMedia = { _, _ in XCTFail("Must preserve photo") }
        dependencies.recordAnalytics = false
        let model = ComposerViewModel(initialState: initial, submissionDependencies: dependencies)
        let done = expectation(description: "Authentication failure handled")
        let subscription = model.$state.drop(while: { !$0.loading }).filter { !$0.loading }.prefix(1).sink { _ in done.fulfill() }
        model.submit()
        await fulfillment(of: [done], timeout: 5)
        subscription.cancel()
        XCTAssertFalse(model.state.loading)
        XCTAssertNil(model.state.submitProgress)
        XCTAssertNil(model.state.submitMessage)
        XCTAssertNotNil(model.state.error)
        XCTAssertEqual(model.state.plate, initial.plate)
        XCTAssertEqual(model.state.primaryMedia?.fileURL, initial.primaryMedia?.fileURL)
    }
}
