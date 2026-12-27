import XCTest
import CoreLocation
@testable import Despiertame

@MainActor
final class AlarmEngineTests: XCTestCase {
    private var harness: EngineHarness!

    override func tearDown() async throws {
        harness?.tearDown()
        harness = nil
    }

    private func makeEngine(status: AlarmStatus = .armed, triggeredAt: Date? = nil) -> AlarmEngine {
        harness = EngineHarness(alarms: [Alarm(
            name: "Terminal",
            coordinate: EngineHarness.destination,
            status: status,
            triggeredAt: triggeredAt
        )])
        return harness.engine
    }

    private func status(_ engine: AlarmEngine) -> AlarmStatus? { engine.store.alarms.first?.status }

    // MARK: - Prueba de sonido

    func testSoundTestDoesNotSilenceRealAlarm() async throws {
        let engine = makeEngine()
        engine.start(relaunchedByLocationEvent: false)

        engine.testSound(for: .milliseconds(100))
        XCTAssertEqual(engine.sound.mode, .test)
        engine.handleLocation(EngineHarness.location(northMeters: 100))
        XCTAssertEqual(status(engine), .ringing)

        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(engine.sound.mode, .alarm)
        XCTAssertTrue(harness.audio.alarmIsPlaying)
    }

    func testSoundTestEndsAndResumesKeepAlive() async throws {
        let engine = makeEngine()
        engine.start(relaunchedByLocationEvent: false)

        engine.testSound(for: .milliseconds(50))
        XCTAssertTrue(harness.audio.alarmIsPlaying)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(engine.sound.mode, .keepAlive)
        XCTAssertFalse(harness.audio.alarmIsPlaying)
        XCTAssertTrue(harness.audio.silenceIsPlaying)
    }

    // MARK: - Alarmas que se quedaron sonando

    func testOldRingingAlarmDoesNotSoundAtLaunch() throws {
        let engine = makeEngine(status: .ringing, triggeredAt: Date().addingTimeInterval(-5 * 3_600))
        engine.start(relaunchedByLocationEvent: false)

        XCTAssertEqual(status(engine), .inactive)
        XCTAssertNotNil(engine.store.alarms.first?.missedAt)
        XCTAssertEqual(engine.sound.mode, .idle)
        XCTAssertFalse(harness.audio.alarmIsPlaying)
        let notice = try XCTUnwrap(harness.notifications("missed-").first)
        XCTAssertTrue(notice.content.title.contains("Terminal"))
    }

    func testRecentRingingAlarmKeepsSoundingAtLaunch() {
        let engine = makeEngine(status: .ringing, triggeredAt: Date().addingTimeInterval(-60))
        engine.start(relaunchedByLocationEvent: false)

        XCTAssertEqual(status(engine), .ringing)
        XCTAssertTrue(harness.audio.alarmIsPlaying)
        XCTAssertTrue(harness.notifications("missed-").isEmpty)
    }

    func testAutomaticStopLeavesNotice() {
        let engine = makeEngine()
        engine.start(relaunchedByLocationEvent: false)
        engine.handleLocation(EngineHarness.location(northMeters: 100))

        engine.ringingTick(now: Date().addingTimeInterval(AlarmDefaults.maxRingingDuration - 10))
        XCTAssertEqual(status(engine), .ringing)
        engine.ringingTick(now: Date().addingTimeInterval(AlarmDefaults.maxRingingDuration + 1))
        XCTAssertEqual(status(engine), .inactive)
        XCTAssertFalse(harness.audio.alarmIsPlaying)
        XCTAssertEqual(harness.notifications("missed-").count, 1)
    }

    func testStoppingByHandLeavesNoNotice() {
        let engine = makeEngine()
        engine.start(relaunchedByLocationEvent: false)
        engine.handleLocation(EngineHarness.location(northMeters: 100))
        engine.stopAllRinging()

        XCTAssertEqual(status(engine), .inactive)
        XCTAssertNil(engine.store.alarms.first?.missedAt)
        XCTAssertTrue(harness.notifications("missed-").isEmpty)
    }

    // MARK: - GPS

    func testStandingStillAsksForFixInsteadOfWarning() async throws {
        let engine = makeEngine()
        engine.start(relaunchedByLocationEvent: false)

        engine.watchdogTick(now: Date().addingTimeInterval(60))
        XCTAssertNotNil(engine.location.fixRequestedAt)
        // Llega la posición pedida, aunque el usuario no se haya movido.
        engine.location.locationManager(
            CLLocationManager(),
            didUpdateLocations: [EngineHarness.location(northMeters: 5_000, age: -60)]
        )
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertNil(engine.location.fixRequestedAt)

        engine.watchdogTick(now: Date().addingTimeInterval(121))
        XCTAssertFalse(engine.gpsSignalLost)
        XCTAssertTrue(harness.notifications("gps-lost").isEmpty)
    }

    func testRealSignalLossStillWarnsOnce() {
        let engine = makeEngine()
        engine.start(relaunchedByLocationEvent: false)

        for seconds in stride(from: 30.0, through: 240, by: 30) {
            engine.watchdogTick(now: Date().addingTimeInterval(seconds))
        }
        XCTAssertTrue(engine.gpsSignalLost)
        XCTAssertEqual(harness.notifications("gps-lost").count, 1)

        // Una posición antigua no cuenta como señal recuperada; una reciente, sí.
        engine.handleLocation(EngineHarness.location(northMeters: 5_000, age: 300))
        XCTAssertTrue(engine.gpsSignalLost)
        engine.handleLocation(EngineHarness.location(northMeters: 5_000))
        XCTAssertFalse(engine.gpsSignalLost)
    }

    // MARK: - Notificación

    func testAlarmNotificationSaysItOpensTheAlarm() throws {
        let engine = makeEngine()
        engine.start(relaunchedByLocationEvent: false)
        engine.handleLocation(EngineHarness.location(northMeters: 100))

        let body = try XCTUnwrap(harness.notifications("alarm-").first).content.body
        XCTAssertTrue(body.contains("Toca para abrir la alarma"), body)
    }
}
