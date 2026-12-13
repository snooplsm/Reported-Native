import XCTest
@testable import ReportediOS

final class CompressionStorageTests: XCTestCase {
    func testExactInputSizeIsEnough() throws {
        try CompressionStorage.requireSpace(inputBytes: 24_574_026, availableBytes: 24_574_026)
    }
    func testExtraSpaceIsEnough() throws {
        try CompressionStorage.requireSpace(inputBytes: 24_574_026, availableBytes: 50_000_000)
    }
    func testOneByteShortIsRejected() {
        XCTAssertThrowsError(try CompressionStorage.requireSpace(inputBytes: 24_574_026, availableBytes: 24_574_025)) {
            XCTAssertTrue($0.localizedDescription.contains("1 MB"))
        }
    }
    func testShortageRoundsUpInMegabytes() {
        XCTAssertThrowsError(try CompressionStorage.requireSpace(inputBytes: 31_000_001, availableBytes: 10_000_000)) {
            XCTAssertTrue($0.localizedDescription.contains("22 MB"))
        }
    }
    func testUnknownSizeOrCapacityRejected() {
        XCTAssertThrowsError(try CompressionStorage.requireSpace(inputBytes: 100, availableBytes: -1))
        XCTAssertThrowsError(try CompressionStorage.requireSpace(inputBytes: -1, availableBytes: 100))
        XCTAssertThrowsError(try CompressionStorage.requireSpace(inputBytes: 0, availableBytes: 100))
    }
    func testLargeFilesDoNotOverflow() {
        XCTAssertThrowsError(try CompressionStorage.requireSpace(inputBytes: Int64.max, availableBytes: 0))
    }
}
