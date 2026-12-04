import XCTest
@testable import IOSPassport

final class ChipFailureTests: XCTestCase {
    private let policy = ChipRetryPolicy()

    func testALostChipIsTriedAgain() {
        XCTAssertTrue(policy.shouldRetry(after: .lostConnection, attempt: 1, elapsed: 5))
        XCTAssertTrue(policy.shouldRetry(after: .failed("Class not supported"), attempt: 2, elapsed: 20))
        XCTAssertTrue(policy.shouldRetry(after: .notAPassport, attempt: 1, elapsed: 5))
    }

    func testARefusedCodeOrAClosedSheetIsNot() {
        for failure in [ChipFailure.wrongKey, .cancelled, .unavailable, .timedOut] {
            XCTAssertFalse(policy.shouldRetry(after: failure, attempt: 1, elapsed: 1), "\(failure)")
        }
    }

    func testItStopsAfterTheLastAttemptAndLateInTheSheet() {
        XCTAssertFalse(policy.shouldRetry(after: .lostConnection, attempt: 3, elapsed: 5))
        XCTAssertFalse(policy.shouldRetry(after: .lostConnection, attempt: 1, elapsed: 40))
        XCTAssertFalse(ChipRetryPolicy(maxAttempts: 1).shouldRetry(after: .lostConnection, attempt: 1, elapsed: 1))
    }

    func testAQuietChipIsALostConnection() {
        XCTAssertEqual(ChipFailure.response("Tag connection lost"), .lostConnection)
        XCTAssertEqual(ChipFailure.response("Tag response error / no response"), .lostConnection)
        XCTAssertEqual(ChipFailure.response("File not found"), .failed("File not found"))
    }

    func testGuidanceMovesToTheNextPlaceEachAttempt() {
        let all = (1...3).map(ChipGuidance.present(attempt:))
        XCTAssertEqual(Set(all).count, 3)
        XCTAssertTrue(all[0].contains("front cover"))
        XCTAssertTrue(all[1].contains("back cover"))
        XCTAssertTrue(all[2].contains("photo page"))
        XCTAssertEqual(ChipGuidance.present(attempt: 7), all[2])
    }

    func testThePersonNeverSeesTheReadersOwnWords() {
        XCTAssertFalse(ChipFailure.failed("SM data objects incorrect").message.contains("SM"))
    }
}
