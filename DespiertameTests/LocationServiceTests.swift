import XCTest
import CoreLocation
@testable import Despiertame

@MainActor
final class LocationServiceTests: XCTestCase {
    private let bogota = CLLocationCoordinate2D(latitude: 4.6560, longitude: -74.1108)
    private let maximumRadius: CLLocationDistance = 100_000

    private func region(for alarm: Alarm) -> CLCircularRegion {
        CLCircularRegion(center: alarm.coordinate, radius: alarm.radiusMeters, identifier: alarm.regionIdentifier)
    }

    // MARK: - Regiones de respaldo

    func testEditingDestinationReplacesRegion() {
        var alarm = Alarm(name: "Terminal", coordinate: bogota, status: .armed)
        let old = region(for: alarm)
        alarm.coordinate = CLLocationCoordinate2D(latitude: 4.7546, longitude: -74.0459)

        let changes = LocationService.regionChanges(for: [alarm], monitored: [old], maximumRadius: maximumRadius)
        XCTAssertEqual(changes.start.count, 1)
        // Mismo identificador: iOS sustituye la región antigua por la nueva.
        XCTAssertEqual(changes.start.first?.identifier, old.identifier)
        XCTAssertEqual(changes.start.first?.center.latitude ?? 0, 4.7546, accuracy: 1e-9)
    }

    func testEditingRadiusReplacesRegion() {
        var alarm = Alarm(name: "Terminal", coordinate: bogota, radiusMeters: 500, status: .armed)
        let old = region(for: alarm)
        alarm.radiusMeters = 1_000

        let changes = LocationService.regionChanges(for: [alarm], monitored: [old], maximumRadius: maximumRadius)
        XCTAssertEqual(changes.start.map { $0.radius }, [1_000])
    }

    func testUnchangedAlarmKeepsItsRegion() {
        let alarm = Alarm(name: "Terminal", coordinate: bogota, status: .armed)
        let changes = LocationService.regionChanges(
            for: [alarm],
            monitored: [region(for: alarm)],
            maximumRadius: maximumRadius
        )
        XCTAssertTrue(changes.start.isEmpty)
        XCTAssertTrue(changes.stop.isEmpty)
    }

    func testTurnedOffAlarmLosesItsRegion() {
        let alarm = Alarm(name: "Terminal", coordinate: bogota, status: .inactive)
        let changes = LocationService.regionChanges(
            for: [alarm],
            monitored: [region(for: alarm)],
            maximumRadius: maximumRadius
        )
        XCTAssertEqual(changes.stop.map { $0.identifier }, [alarm.regionIdentifier])
        XCTAssertTrue(changes.start.isEmpty)
    }

    // MARK: - Petición de posición

    private final class SpyManager: CLLocationManager {
        private(set) var requests = 0
        override func requestLocation() { requests += 1 }
    }

    func testRequestedFixArrivesWithoutTouchingContinuousUpdates() async throws {
        let manager = CLLocationManager()
        let single = SpyManager()
        let service = LocationService(manager: manager, singleFixManager: single)
        defer { service.stopUpdating() }
        var received: [CLLocation] = []
        service.onLocation = { received.append($0) }
        service.startUpdating(profile: .far, background: false)

        service.requestFix()
        XCTAssertEqual(single.requests, 1)
        XCTAssertNotNil(service.fixRequestedAt)
        XCTAssertEqual(manager.distanceFilter, 500)

        single.delegate?.locationManager?(single, didUpdateLocations: [EngineHarness.location(northMeters: 0)])
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertNil(service.fixRequestedAt)
        // La posición pedida también sirve para evaluar las alarmas.
        XCTAssertEqual(received.count, 1)
    }

    func testRepeatedRequestsKeepTheFirstDate() {
        let single = SpyManager()
        let service = LocationService(singleFixManager: single)
        defer { service.stopUpdating() }
        service.startUpdating(profile: .far, background: false)
        let first = Date()
        service.requestFix(now: first)
        service.requestFix(now: first.addingTimeInterval(30))
        XCTAssertEqual(single.requests, 2)
        XCTAssertEqual(service.fixRequestedAt, first)
    }

    func testRepeatedOldFixDoesNotCountAsSignal() async throws {
        let single = SpyManager()
        let service = LocationService(singleFixManager: single)
        defer { service.stopUpdating() }
        let fix = EngineHarness.location(northMeters: 0, age: 90)
        service.startUpdating(profile: .far, background: false)
        single.delegate?.locationManager?(single, didUpdateLocations: [fix])
        try await Task.sleep(for: .milliseconds(100))

        service.requestFix()
        single.delegate?.locationManager?(single, didUpdateLocations: [fix])
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertNotNil(service.fixRequestedAt)
        XCTAssertEqual(service.lastFixDate, fix.timestamp)
    }
}
