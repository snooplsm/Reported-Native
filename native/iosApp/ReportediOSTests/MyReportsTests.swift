import XCTest
@testable import ReportediOS

@MainActor
final class MyReportsTests: XCTestCase {
    func testListActionChoosesListImmediately() {
        let viewModel = ReportsViewModel()
        viewModel.onAction(.listChosen)
        XCTAssertEqual(viewModel.mode, .list)
        XCTAssertTrue(viewModel.reports.isEmpty)
    }
}
