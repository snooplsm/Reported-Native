import Foundation
import SharedCore

// Keep submission side effects replaceable so regression tests never create
// real complaints, clear a user's draft, or upload their media.
struct ComposerSubmissionDependencies {
    typealias Progress = (Double, String) async -> Void
    var loadSession: () async throws -> UserSession? = {
        try await SharedBridge.shared.container.loadSessionUseCase.execute()
    }
    var uploadMedia: ([ComposerState.SubmissionMedia], Bool, Int, String, String, @escaping Progress) async throws -> [SubmitReportMediaFile] = {
        try await uploadComposerMediaForSubmission(
            $0, isPhiladelphiaSubmission: $1, philadelphiaMediaCount: $2,
            videoMessage: $3, mediaMessage: $4, onProgress: $5
        )
    }
    var submitReport: (SubmitReportCommand) async throws -> String = {
        try await SharedBridge.shared.container.submitReportUseCase.execute(command: $0)
    }
    var clearDraft: () async throws -> Void = {
        try await SharedBridge.shared.container.clearDraftUseCase.execute()
    }
    var saveDraft: (ReportDraft) async throws -> Void = {
        try await SharedBridge.shared.container.saveDraftUseCase.execute(draft: $0)
    }
    var cleanupMedia: ([ComposerState.SubmissionMedia], [URL]) -> Void = {
        IOSMediaScannerSettings.markSubmittedAutoReportMediaURLs($0.map(\.fileURL))
        PersistentMediaStore.deleteStoredMedia($1)
    }
    var recordAnalytics = true
}
