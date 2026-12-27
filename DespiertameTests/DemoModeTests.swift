import XCTest
@testable import Despiertame

@MainActor
final class DemoModeTests: XCTestCase {
    func testDemoDataNeverTouchesRealStore() throws {
        let realURL = AlarmStore.defaultFileURL()
        let before = try? Data(contentsOf: realURL)

        let engine = AlarmEngine(
            store: DemoMode.makeStore(),
            sound: AlarmSoundPlayer(output: FakeAudio().output),
            notifications: NotificationService(deliver: { _ in })
        )
        DemoMode.seed(into: engine)
        engine.store.saveNow()

        XCTAssertEqual(engine.store.alarms.count, 3)
        XCTAssertEqual(try? Data(contentsOf: realURL), before)
        // Cada arranque de la demo empieza de cero.
        XCTAssertTrue(DemoMode.makeStore().alarms.isEmpty)
    }
}
