import XCTest
import UIKit
@testable import Despiertame

@MainActor
final class RingingWindowTests: XCTestCase {
    func testAppearsAboveEverythingAndGoesAway() throws {
        let harness = EngineHarness(alarms: [Alarm(
            name: "Terminal",
            coordinate: EngineHarness.destination,
            status: .ringing,
            triggeredAt: Date()
        )])
        defer { harness.tearDown() }
        let ringing = RingingWindow()

        ringing.update(isRinging: true, engine: harness.engine)
        let window = try XCTUnwrap(ringing.window)
        XCTAssertFalse(window.isHidden)
        XCTAssertGreaterThan(window.windowLevel, .alert)
        // Una segunda llamada no crea otra ventana.
        ringing.update(isRinging: true, engine: harness.engine)
        XCTAssertTrue(ringing.window === window)

        ringing.update(isRinging: false, engine: harness.engine)
        XCTAssertNil(ringing.window)
    }
}
