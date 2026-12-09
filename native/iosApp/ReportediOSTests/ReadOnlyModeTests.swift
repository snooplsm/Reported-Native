import XCTest
import SharedCore
@testable import ReportediOS

@MainActor
final class ReadOnlyModeTests: XCTestCase {
    private func setReadOnly(_ value: Bool) {
        RemoteConfigOverrides.shared.apply(
            apiBaseUrl: nil, parseServerUrl: ParseSettings.value("REPORTED_PARSE_SERVER_URL"),
            complaintCategoriesJson: nil, reportStatusesJson: nil,
            showComplaintImages: nil, enableLive: nil, enableMediaScanner: nil,
            enableOfflinePhotoProcessing: nil, systemNotice: nil, readOnly: String(value)
        )
    }

    func testReadOnlyBlocksPhotoUploadBeforeReadingFile() async {
        let original = RemoteConfigOverrides.shared.readOnly
        setReadOnly(true)
        defer { setReadOnly(original) }
        let media = ComposerState.SubmissionMedia(fileURL: URL(fileURLWithPath: "/nonexistent/read-only.jpg"), displayName: "read-only.jpg", isVideo: false)
        do {
            _ = try await ParseMediaUploader.uploadAll([media])
            XCTFail("Read-only mode must not upload")
        } catch {
            XCTAssertEqual(error.localizedDescription, RemoteConfigOverrides.shared.readOnlyMessage)
        }
    }

    func testReadOnlyBlocksComposerBeforeAnySideEffect() {
        let original = RemoteConfigOverrides.shared.readOnly
        setReadOnly(true)
        defer { setReadOnly(original) }
        var dependencies = ComposerSubmissionDependencies()
        dependencies.loadSession = { XCTFail("No side effects expected"); return nil }
        dependencies.uploadMedia = { _, _, _, _, _, _ in XCTFail("Must not upload"); return [] }
        dependencies.submitReport = { _ in XCTFail("Must not submit"); return "unexpected" }
        let model = ComposerViewModel(submissionDependencies: dependencies)
        model.submit()
        XCTAssertEqual(model.state.error, RemoteConfigOverrides.shared.readOnlyMessage)
        XCTAssertFalse(model.state.loading)
        XCTAssertNil(model.state.submitProgress)
    }

    func testBrowsingStillWorksWhileReadOnly() async throws {
        let original = RemoteConfigOverrides.shared.readOnly
        setReadOnly(true)
        defer { setReadOnly(original) }
        let url = URL(string: "https://testparse.rprtd.app/parse/health")!
        let (_, response) = try await URLSession.shared.data(from: url)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
    }
}
