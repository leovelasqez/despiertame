import Foundation
import CoreLocation

/// Modo demostración para el simulador y las capturas automáticas de CI.
///
/// Se activa con el argumento de lanzamiento `--demo` y rellena la app con alarmas,
/// favoritos e historial de ejemplo, sin pedir permisos ni arrancar el GPS.
/// Con `--demo-ringing` además deja una alarma sonando para mostrar esa pantalla, y con
/// `--demo-ringing-in=6` la hace saltar a los 6 segundos, como si llegaras al destino.
///
/// Los datos de ejemplo viven en un archivo temporal propio: tus alarmas no se tocan.
enum DemoMode {
    static let isEnabled = CommandLine.arguments.contains("--demo")
    static let startsRinging = CommandLine.arguments.contains("--demo-ringing")
    static let ringingDelay: TimeInterval? = CommandLine.arguments
        .first { $0.hasPrefix("--demo-ringing-in=") }
        .flatMap { TimeInterval($0.dropFirst("--demo-ringing-in=".count)) }

    /// Almacén vacío y desechable, separado del real.
    @MainActor
    static func makeStore() -> AlarmStore {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("despiertame-demo.json")
        try? FileManager.default.removeItem(at: url)
        return AlarmStore(fileURL: url)
    }

    /// Posición simulada: en la Autopista Norte de Bogotá, camino a la terminal.
    static let demoLocation = CLLocation(
        coordinate: CLLocationCoordinate2D(latitude: 4.7300, longitude: -74.0500),
        altitude: 2_600,
        horizontalAccuracy: 12,
        verticalAccuracy: 10,
        course: 200,
        speed: 17,
        timestamp: Date()
    )

    /// Dentro del radio de la terminal, a unos 350 m.
    static var arrivalLocation: CLLocation {
        CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: 4.6590, longitude: -74.1100),
            altitude: 2_600,
            horizontalAccuracy: 8,
            verticalAccuracy: 10,
            course: 200,
            speed: 6,
            timestamp: Date()
        )
    }

    /// Rellena el almacén de demostración. Espera uno vacío, el de `makeStore()`.
    @MainActor
    static func seed(into engine: AlarmEngine) {
        let store = engine.store

        let terminal = Alarm(
            name: "Terminal Salitre",
            coordinate: CLLocationCoordinate2D(latitude: 4.6560, longitude: -74.1108),
            radiusMeters: 500,
            preAlertEnabled: true,
            preAlertDistanceMeters: 2_000,
            status: startsRinging ? .ringing : .armed,
            triggeredAt: startsRinging ? Date() : nil
        )
        let portal = Alarm(
            name: "Portal Norte",
            coordinate: CLLocationCoordinate2D(latitude: 4.7546, longitude: -74.0459),
            radiusMeters: 300,
            preAlertEnabled: false,
            status: .armed
        )
        let casa = Alarm(
            name: "Casa",
            coordinate: CLLocationCoordinate2D(latitude: 4.6486, longitude: -74.0629),
            radiusMeters: 1_000,
            preAlertEnabled: true,
            preAlertDistanceMeters: 3_000,
            status: .inactive
        )
        store.add(casa)
        store.add(portal)
        store.add(terminal)

        store.addFavorite(SavedPlace(
            name: "Casa",
            subtitle: "Chapinero, Bogotá",
            coordinate: casa.coordinate,
            radiusMeters: 1_000
        ))
        store.addFavorite(SavedPlace(
            name: "Trabajo",
            subtitle: "Calle 26 · Bogotá",
            coordinate: CLLocationCoordinate2D(latitude: 4.6280, longitude: -74.0820),
            radiusMeters: 500
        ))
        store.recordHistory(SavedPlace(
            name: "Terminal Salitre",
            subtitle: "Diagonal 23 · Bogotá",
            coordinate: terminal.coordinate,
            radiusMeters: 500
        ))
        store.recordHistory(SavedPlace(
            name: "Aeropuerto El Dorado",
            subtitle: "Fontibón, Bogotá",
            coordinate: CLLocationCoordinate2D(latitude: 4.7016, longitude: -74.1469),
            radiusMeters: 1_000
        ))

        engine.seedDemoLocation(startsRinging ? arrivalLocation : demoLocation)
        if let ringingDelay {
            Task {
                try? await Task.sleep(for: .seconds(ringingDelay))
                engine.handleLocation(arrivalLocation)
            }
        }
    }
}
