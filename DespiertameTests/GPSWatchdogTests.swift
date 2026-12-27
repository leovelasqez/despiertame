import XCTest
@testable import Despiertame

final class GPSWatchdogTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func action(elapsed: TimeInterval, requestedAfter: TimeInterval? = nil) -> GPSWatchdog.Action {
        GPSWatchdog.action(
            lastFix: start,
            requestedAt: requestedAfter.map { start.addingTimeInterval($0) },
            now: start.addingTimeInterval(elapsed)
        )
    }

    func testRecentFixNeedsNothing() {
        XCTAssertEqual(action(elapsed: 30), .none)
    }

    func testSilenceAsksForFixFirst() {
        XCTAssertEqual(action(elapsed: 60), .requestFix)
    }

    /// Por ejemplo, si la app estuvo suspendida: han pasado horas, pero aún no se ha preguntado.
    func testNeverReportsLossWithoutAskingFirst() {
        XCTAssertEqual(action(elapsed: 7_200), .requestFix)
        XCTAssertEqual(action(elapsed: 7_210, requestedAfter: 7_200), .requestFix)
    }

    func testReportsLossWhenRequestGoesUnanswered() {
        XCTAssertEqual(action(elapsed: 90, requestedAfter: 60), .requestFix)
        XCTAssertEqual(action(elapsed: 120, requestedAfter: 60), .signalLost)
    }
}
