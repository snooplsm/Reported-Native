import XCTest
import Combine
import SharedCore
@testable import ReportediOS

@MainActor
final class SubmissionRegressionTests: XCTestCase {
    private func fixture() -> ComposerState {
        var state = ComposerState()
        state.plate = "TEST123"
        state.keptPlateCorrectionRaw = state.plate
        state.plateRegion = "NY"
        state.address = "1 Broadway, Manhattan, NY"
        state.occurredAtIso = "2026-12-08T17:00:00Z"
        state.selectedComplaintId = "test-complaint"
        state.selectedComplaintIds = ["test-complaint"]
        state.primaryMedia = .init(fileURL: URL(fileURLWithPath: "/tmp/synthetic.mov"), displayName: "synthetic.mov", isVideo: true)
        state.description = "Regression fixture"
        state.notes = "Do not submit"
        state.stage = .verify
        return state
    }

    private func mocks() -> ComposerSubmissionDependencies {
        var dependencies = ComposerSubmissionDependencies()
        dependencies.loadSession = { nil }
        dependencies.uploadMedia = { _, _, _, _, _, progress in
            await progress(0.5, "Mock upload")
            return []
        }
        dependencies.submitReport = { _ in "mock-report" }
        dependencies.clearDraft = {}
        dependencies.saveDraft = { _ in }
        dependencies.cleanupMedia = { _, _ in }
        dependencies.recordAnalytics = false
        return dependencies
    }

    private func waitForSubmission(_ viewModel: ComposerViewModel) async {
        let finished = expectation(description: "Submission stops loading")
        let subscription = viewModel.$state.drop(while: { !$0.loading }).filter { !$0.loading }.prefix(1).sink { _ in finished.fulfill() }
        viewModel.submit()
        await fulfillment(of: [finished], timeout: 5)
        subscription.cancel()
    }

    func testMockedVideoSubmissionClearsFormAndSpinner() async {
        var cleared = false
        var cleaned = false
        var dependencies = mocks()
        dependencies.clearDraft = { cleared = true }
        dependencies.cleanupMedia = { _, _ in cleaned = true }
        let viewModel = ComposerViewModel(initialState: fixture(), submissionDependencies: dependencies)
        await waitForSubmission(viewModel)
        XCTAssertEqual(viewModel.submittedReportObjectId, "mock-report")
        XCTAssertFalse(viewModel.state.loading)
        XCTAssertNil(viewModel.state.submitProgress)
        XCTAssertNil(viewModel.state.submitMessage)
        XCTAssertNil(viewModel.state.primaryMedia)
        XCTAssertTrue(viewModel.state.extraMedia.isEmpty)
        XCTAssertTrue(viewModel.state.plate.isEmpty)
        XCTAssertTrue(viewModel.state.address.isEmpty)
        XCTAssertTrue(viewModel.state.notes.isEmpty)
        XCTAssertTrue(viewModel.state.selectedComplaintIds.isEmpty)
        XCTAssertTrue(cleared)
        XCTAssertTrue(cleaned)
    }

    func testFailedSubmissionPreservesVideoAndCanRetry() async {
        var attempts = 0
        var dependencies = mocks()
        dependencies.submitReport = { _ in
            attempts += 1
            if attempts == 1 { throw URLError(.timedOut) }
            return "retry-report"
        }
        let viewModel = ComposerViewModel(initialState: fixture(), submissionDependencies: dependencies)
        await waitForSubmission(viewModel)
        XCTAssertFalse(viewModel.state.loading)
        XCTAssertNotNil(viewModel.state.error)
        XCTAssertNil(viewModel.state.submitProgress)
        XCTAssertNil(viewModel.state.submitMessage)
        XCTAssertEqual(viewModel.state.plate, "TEST123")
        XCTAssertTrue(viewModel.state.primaryMedia?.isVideo == true)
        await waitForSubmission(viewModel)
        XCTAssertEqual(attempts, 2)
        XCTAssertEqual(viewModel.submittedReportObjectId, "retry-report")
        XCTAssertNil(viewModel.state.primaryMedia)
    }

    func testTwoConsecutiveSuccessfulSubmissionsResetSameComposer() async {
        var submitted = 0
        var cleared = 0
        var dependencies = mocks()
        dependencies.submitReport = { _ in
            submitted += 1
            return "mock-report-\(submitted)"
        }
        dependencies.clearDraft = { cleared += 1 }
        let viewModel = ComposerViewModel(initialState: fixture(), submissionDependencies: dependencies)
        await waitForSubmission(viewModel)
        XCTAssertEqual(submitted, 1)
        XCTAssertNil(viewModel.state.primaryMedia)
        XCTAssertFalse(viewModel.state.loading)

        // Populate a second report through the same public actions used by the UI.
        viewModel.onPrimaryMediaChosen(fixture().primaryMedia!, complaintId: "test-complaint")
        viewModel.update(plate: "ABC1234", plateRegion: "NY", address: "1 Broadway, Manhattan, NY", occurredAtIso: "2026-12-08T17:00:00Z")
        if !viewModel.prepareSubmit() { viewModel.keepPlateCorrection() }
        await waitForSubmission(viewModel)
        XCTAssertEqual(submitted, 2)
        XCTAssertEqual(cleared, 2)
        XCTAssertEqual(viewModel.submittedReportObjectId, "mock-report-2")
        XCTAssertNil(viewModel.state.primaryMedia)
        XCTAssertTrue(viewModel.state.plate.isEmpty)
        XCTAssertTrue(viewModel.state.address.isEmpty)
        XCTAssertNil(viewModel.state.submitProgress)
        XCTAssertNil(viewModel.state.submitMessage)
        XCTAssertFalse(viewModel.state.loading)
    }

    func testUploadFailureDoesNotCreateComplaintOrDeleteMedia() async {
        var dependencies = mocks()
        dependencies.uploadMedia = { _, _, _, _, _, _ in throw URLError(.networkConnectionLost) }
        dependencies.submitReport = { _ in XCTFail("Must not submit after failed upload"); return "unexpected" }
        dependencies.clearDraft = { XCTFail("Must preserve draft") }
        dependencies.cleanupMedia = { _, _ in XCTFail("Must preserve media") }
        let viewModel = ComposerViewModel(initialState: fixture(), submissionDependencies: dependencies)
        await waitForSubmission(viewModel)
        XCTAssertNotNil(viewModel.state.error)
        XCTAssertNotNil(viewModel.state.primaryMedia)
        XCTAssertFalse(viewModel.state.loading)
    }

    func testPhiladelphiaRejectsVideoBeforeUpload() {
        var state = fixture()
        state.address = "1400 John F Kennedy Blvd, Philadelphia, PA"
        state.latitude = 39.9526
        state.longitude = -75.1652
        let viewModel = ComposerViewModel(initialState: state, submissionDependencies: mocks())
        XCTAssertFalse(viewModel.prepareSubmit())
        XCTAssertNotNil(viewModel.state.validationErrors.media)
        XCTAssertFalse(viewModel.state.loading)
    }
}
