import CoreLocation
import UserNotifications
@testable import Despiertame

/// Audio simulado: no toca la sesión del sistema y puede fallar a voluntad.
final class FakeAudio {
    final class Player: LoopingPlayer {
        private(set) var isPlaying = false
        func play() -> Bool {
            isPlaying = true
            return true
        }
        func stop() { isPlaying = false }
    }

    private struct Busy: Error {}

    /// Como durante una llamada: iOS no deja activar la sesión.
    var isBusy = false
    private(set) var players: [String: Player] = [:]

    var alarmIsPlaying: Bool { players["alarm"]?.isPlaying == true }
    var silenceIsPlaying: Bool { players["silence"]?.isPlaying == true }

    var output: AudioOutput {
        AudioOutput(
            activate: { [self] _ in if isBusy { throw Busy() } },
            deactivate: {},
            makeLoop: { [self] resource in
                let player = Player()
                players[resource] = player
                return player
            }
        )
    }
}

/// Motor con almacén temporal, audio simulado y notificaciones capturadas.
@MainActor
final class EngineHarness {
    static let destination = CLLocationCoordinate2D(latitude: 4.6097, longitude: -74.0817)

    let audio = FakeAudio()
    let engine: AlarmEngine
    private let fileURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("despiertame-tests-\(UUID().uuidString).json")
    private let outbox = Outbox()

    private final class Outbox {
        var requests: [UNNotificationRequest] = []
    }

    init(alarms: [Alarm]) {
        let outbox = outbox
        let store = AlarmStore(fileURL: fileURL)
        alarms.forEach(store.add)
        engine = AlarmEngine(
            store: store,
            sound: AlarmSoundPlayer(output: audio.output),
            notifications: NotificationService(deliver: { outbox.requests.append($0) })
        )
    }

    func notifications(_ prefix: String) -> [UNNotificationRequest] {
        outbox.requests.filter { $0.identifier.hasPrefix(prefix) }
    }

    /// Apaga todo para no dejar temporizadores ni la ubicación en marcha entre pruebas.
    func tearDown() {
        for alarm in engine.store.alarms { engine.delete(alarm) }
        engine.sound.stopAll()
        try? FileManager.default.removeItem(at: fileURL)
    }

    static func location(northMeters: Double, age: TimeInterval = 0) -> CLLocation {
        CLLocation(
            coordinate: CLLocationCoordinate2D(
                latitude: destination.latitude + northMeters / 110_574.0,
                longitude: destination.longitude
            ),
            altitude: 2_600,
            horizontalAccuracy: 5,
            verticalAccuracy: 10,
            course: 180,
            speed: 0,
            timestamp: Date().addingTimeInterval(-age)
        )
    }
}
