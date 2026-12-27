import XCTest
import CoreLocation
@testable import Despiertame

final class AlarmStoreTests: XCTestCase {
    private let coordinate = CLLocationCoordinate2D(latitude: 4.6097, longitude: -74.0817)

    /// Archivo temporal único por prueba, borrado al terminar.
    private func makeFileURL() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("despiertame-tests-\(UUID().uuidString).json")
        addTeardownBlock {
            try? FileManager.default.removeItem(at: url)
        }
        return url
    }

    @MainActor
    func testAddUpdateRemove() {
        let store = AlarmStore(fileURL: makeFileURL())
        var alarm = Alarm(name: "Casa", coordinate: coordinate)
        store.add(alarm)
        XCTAssertEqual(store.alarms.count, 1)

        alarm.radiusMeters = 750
        store.update(alarm)
        XCTAssertEqual(store.alarm(id: alarm.id)?.radiusMeters, 750)

        store.remove(id: alarm.id)
        XCTAssertTrue(store.alarms.isEmpty)
    }

    @MainActor
    func testSetStatusResetsPreAlertWhenArming() {
        let store = AlarmStore(fileURL: makeFileURL())
        var alarm = Alarm(name: "Casa", coordinate: coordinate)
        alarm.preAlertFired = true
        store.add(alarm)

        store.setStatus(.armed, for: alarm.id)
        XCTAssertEqual(store.alarm(id: alarm.id)?.status, .armed)
        XCTAssertEqual(store.alarm(id: alarm.id)?.preAlertFired, false)

        store.setStatus(.ringing, for: alarm.id)
        XCTAssertNotNil(store.alarm(id: alarm.id)?.triggeredAt)
        XCTAssertTrue(store.hasRingingAlarms)

        store.setStatus(.inactive, for: alarm.id)
        XCTAssertNil(store.alarm(id: alarm.id)?.triggeredAt)
        XCTAssertFalse(store.hasOnAlarms)
    }

    @MainActor
    func testPersistenceRoundTrip() {
        let fileURL = makeFileURL()
        let store = AlarmStore(fileURL: fileURL)
        let alarm = Alarm(name: "Terminal", coordinate: coordinate, radiusMeters: 300, status: .armed)
        store.add(alarm)
        store.addFavorite(SavedPlace(name: "Trabajo", coordinate: coordinate))
        store.recordHistory(SavedPlace(name: "Terminal", coordinate: coordinate))
        store.saveNow()

        let reloaded = AlarmStore(fileURL: fileURL)
        XCTAssertEqual(reloaded.alarms.count, 1)
        let restored = reloaded.alarms[0]
        // Las fechas se guardan en ISO 8601 sin fracción de segundo; se comparan con tolerancia.
        XCTAssertEqual(restored.id, alarm.id)
        XCTAssertEqual(restored.name, alarm.name)
        XCTAssertEqual(restored.latitude, alarm.latitude, accuracy: 1e-9)
        XCTAssertEqual(restored.longitude, alarm.longitude, accuracy: 1e-9)
        XCTAssertEqual(restored.radiusMeters, 300)
        XCTAssertEqual(restored.status, .armed)
        XCTAssertEqual(restored.preAlertEnabled, alarm.preAlertEnabled)
        XCTAssertEqual(restored.preAlertDistanceMeters, alarm.preAlertDistanceMeters)
        XCTAssertEqual(restored.createdAt.timeIntervalSince1970, alarm.createdAt.timeIntervalSince1970, accuracy: 1.0)
        XCTAssertEqual(reloaded.favorites.map { $0.name }, ["Trabajo"])
        XCTAssertEqual(reloaded.history.map { $0.name }, ["Terminal"])
    }

    // MARK: - Archivo dañado

    /// Archivo en su propia carpeta, para poder buscar la copia de seguridad.
    private func makeFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("despiertame-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    private func damagedCopies(in folder: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.contains("-danado-") }
    }

    @MainActor
    func testUnknownStatusKeepsEveryAlarm() throws {
        let folder = try makeFolder()
        let fileURL = folder.appendingPathComponent("store.json")
        let original = Data("""
        {
          "alarms": [
            {"id": "11111111-1111-1111-1111-111111111111", "name": "Terminal", "latitude": 4.65, "longitude": -74.11,
             "radiusMeters": 800, "preAlertEnabled": false, "preAlertDistanceMeters": 3000, "status": "snoozed",
             "preAlertFired": false, "createdAt": "2026-12-20T10:00:00Z"},
            {"id": "22222222-2222-2222-2222-222222222222", "name": "Casa", "latitude": 4.60, "longitude": -74.08,
             "radiusMeters": 300, "preAlertEnabled": true, "preAlertDistanceMeters": 2000, "status": "armed",
             "preAlertFired": true, "createdAt": "2026-12-20T10:00:00Z"}
          ],
          "favorites": [
            {"id": "33333333-3333-3333-3333-333333333333", "name": "Trabajo", "subtitle": "Calle 26",
             "latitude": 4.62, "longitude": -74.08, "radiusMeters": 500, "lastUsedAt": "2026-12-20T10:00:00Z"}
          ],
          "history": []
        }
        """.utf8)
        try original.write(to: fileURL)

        let store = AlarmStore(fileURL: fileURL)
        XCTAssertEqual(store.alarms.map { $0.name }, ["Terminal", "Casa"])
        XCTAssertEqual(store.alarms[0].status, .inactive)
        XCTAssertEqual(store.alarms[0].radiusMeters, 800)
        XCTAssertFalse(store.alarms[0].preAlertEnabled)
        XCTAssertEqual(store.alarms[1].status, .armed)
        XCTAssertTrue(store.alarms[1].preAlertFired)
        XCTAssertEqual(store.favorites.map { $0.subtitle }, ["Calle 26"])
        XCTAssertNotNil(store.recoveryMessage)

        // El original queda intacto y el nuevo archivo ya se lee sin incidencias.
        let copies = try damagedCopies(in: folder)
        XCTAssertEqual(copies.count, 1)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(copies.first)), original)
        let reloaded = AlarmStore(fileURL: fileURL)
        XCTAssertEqual(reloaded.alarms.count, 2)
        XCTAssertNil(reloaded.recoveryMessage)
    }

    @MainActor
    func testMissingFieldsUseDefaultsAndOnlyHopelessItemsAreLost() throws {
        let fileURL = try makeFolder().appendingPathComponent("store.json")
        try Data("""
        {"alarms": [{"latitude": 4.65, "longitude": -74.11, "status": "armed"}, {"name": "Sin coordenadas"}, "basura"]}
        """.utf8).write(to: fileURL)

        let store = AlarmStore(fileURL: fileURL)
        XCTAssertEqual(store.alarms.count, 1)
        XCTAssertEqual(store.alarms.first?.status, .armed)
        XCTAssertEqual(store.alarms.first?.radiusMeters, AlarmDefaults.radiusMeters)
        XCTAssertTrue(try XCTUnwrap(store.recoveryMessage).contains("2 elementos"))
    }

    @MainActor
    func testTruncatedFileIsCopiedBeforeStartingEmpty() throws {
        let folder = try makeFolder()
        let fileURL = folder.appendingPathComponent("store.json")
        let original = Data("{\"alarms\": [{\"name\": \"Term".utf8)
        try original.write(to: fileURL)

        let store = AlarmStore(fileURL: fileURL)
        store.add(Alarm(name: "Nueva", coordinate: coordinate))
        store.saveNow()

        let copies = try damagedCopies(in: folder)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(copies.first)), original)
    }

    @MainActor
    func testUnreadableFileIsNeverOverwritten() throws {
        let fileURL = try makeFolder().appendingPathComponent("store.json")
        let previous = AlarmStore(fileURL: fileURL)
        previous.add(Alarm(name: "Terminal", coordinate: coordinate))
        previous.saveNow()

        // Como tras reiniciar el iPhone y antes de desbloquearlo: existe pero no se puede leer.
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: fileURL.path)
        let store = AlarmStore(fileURL: fileURL)
        XCTAssertTrue(store.isLoadPending)
        store.saveNow()
        store.reloadIfPending()
        XCTAssertTrue(store.isLoadPending)

        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        store.reloadIfPending()
        XCTAssertFalse(store.isLoadPending)
        XCTAssertEqual(store.alarms.map { $0.name }, ["Terminal"])
        XCTAssertNil(store.recoveryMessage)
    }

    /// Los archivos de la versión anterior no tienen `missedAt` y deben leerse sin incidencias.
    @MainActor
    func testReadsFilesFromPreviousVersion() throws {
        let folder = try makeFolder()
        let fileURL = folder.appendingPathComponent("store.json")
        try Data("""
        {"alarms": [{"id": "11111111-1111-1111-1111-111111111111", "name": "Terminal", "latitude": 4.65,
          "longitude": -74.11, "radiusMeters": 800, "preAlertEnabled": true, "preAlertDistanceMeters": 2000,
          "status": "armed", "preAlertFired": false, "createdAt": "2026-12-20T10:00:00Z"}],
         "favorites": [], "history": []}
        """.utf8).write(to: fileURL)

        let store = AlarmStore(fileURL: fileURL)
        XCTAssertEqual(store.alarms.first?.status, .armed)
        XCTAssertNil(store.recoveryMessage)
        XCTAssertTrue(try damagedCopies(in: folder).isEmpty)
    }

    @MainActor
    func testMissedAlarmKeepsWhenItRangUntilArmedAgain() throws {
        let fileURL = try makeFolder().appendingPathComponent("store.json")
        let store = AlarmStore(fileURL: fileURL)
        let rangAt = Date(timeIntervalSince1970: 1_800_000_000)
        let alarm = Alarm(name: "Terminal", coordinate: coordinate, status: .ringing, triggeredAt: rangAt)
        store.add(alarm)
        store.markMissed(id: alarm.id)
        store.saveNow()

        let reloaded = AlarmStore(fileURL: fileURL)
        XCTAssertEqual(reloaded.alarms.first?.status, .inactive)
        XCTAssertEqual(reloaded.alarms.first?.missedAt, rangAt)
        reloaded.setStatus(.armed, for: alarm.id)
        XCTAssertNil(reloaded.alarms.first?.missedAt)
    }

    @MainActor
    func testHistoryDeduplicatesSameSpotAndCapsSize() {
        let store = AlarmStore(fileURL: makeFileURL())
        store.recordHistory(SavedPlace(name: "A", coordinate: coordinate))
        // Mismo sitio (a ~10 m): sustituye, no duplica.
        store.recordHistory(SavedPlace(
            name: "A bis",
            coordinate: CLLocationCoordinate2D(latitude: coordinate.latitude + 0.0001, longitude: coordinate.longitude)
        ))
        XCTAssertEqual(store.history.count, 1)
        XCTAssertEqual(store.history.first?.name, "A bis")

        for i in 0..<30 {
            store.recordHistory(SavedPlace(
                name: "P\(i)",
                coordinate: CLLocationCoordinate2D(latitude: coordinate.latitude + Double(i + 1) * 0.01, longitude: coordinate.longitude)
            ))
        }
        XCTAssertEqual(store.history.count, AlarmStore.maxHistoryItems)
        XCTAssertEqual(store.history.first?.name, "P29")
    }

    @MainActor
    func testFavoriteReplacesSameSpot() {
        let store = AlarmStore(fileURL: makeFileURL())
        store.addFavorite(SavedPlace(name: "Casa", coordinate: coordinate, radiusMeters: 500))
        store.addFavorite(SavedPlace(name: "Casa nueva", coordinate: coordinate, radiusMeters: 800))
        XCTAssertEqual(store.favorites.count, 1)
        XCTAssertEqual(store.favorites.first?.name, "Casa nueva")
        XCTAssertEqual(store.favorites.first?.radiusMeters, 800)
        XCTAssertNotNil(store.favorite(near: coordinate))
    }

    @MainActor
    func testRenameFavorite() {
        let store = AlarmStore(fileURL: makeFileURL())
        let place = SavedPlace(name: "Casa", coordinate: coordinate)
        store.addFavorite(place)
        store.renameFavorite(id: place.id, name: "Hogar")
        XCTAssertEqual(store.favorites.first?.name, "Hogar")
    }
}
