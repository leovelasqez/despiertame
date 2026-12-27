import Foundation
import CoreLocation

/// Rescata lo que se pueda de un `store.json` que ya no se puede leer entero
/// (un valor desconocido, un campo que falta, un archivo a medias).
///
/// Cada elemento se lee por separado: uno dañado no arrastra a los demás. De una alarma
/// solo son imprescindibles las coordenadas; el resto de campos vuelve a su valor por defecto.
enum StoreRecovery {
    struct Result {
        var alarms: [Alarm] = []
        var favorites: [SavedPlace] = []
        var history: [SavedPlace] = []
        /// Elementos que no se han podido rescatar.
        var lostItems = 0
    }

    static func recover(from data: Data) -> Result {
        var result = Result()
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return result
        }
        result.alarms = items(root["alarms"], lost: &result.lostItems, transform: alarm(from:))
        result.favorites = items(root["favorites"], lost: &result.lostItems, transform: place(from:))
        result.history = items(root["history"], lost: &result.lostItems, transform: place(from:))
        return result
    }

    private static func items<T>(_ raw: Any?, lost: inout Int, transform: ([String: Any]) -> T?) -> [T] {
        guard let list = raw as? [Any] else { return [] }
        let recovered = list.compactMap { ($0 as? [String: Any]).flatMap(transform) }
        lost += list.count - recovered.count
        return recovered
    }

    private static func alarm(from raw: [String: Any]) -> Alarm? {
        guard let coordinate = coordinate(from: raw) else { return nil }
        return Alarm(
            id: id(from: raw),
            name: name(from: raw),
            coordinate: coordinate,
            radiusMeters: meters(raw["radiusMeters"]) ?? AlarmDefaults.radiusMeters,
            preAlertEnabled: raw["preAlertEnabled"] as? Bool ?? AlarmDefaults.preAlertEnabled,
            preAlertDistanceMeters: meters(raw["preAlertDistanceMeters"]) ?? AlarmDefaults.preAlertDistanceMeters,
            status: (raw["status"] as? String).flatMap(AlarmStatus.init(rawValue:)) ?? .inactive,
            preAlertFired: raw["preAlertFired"] as? Bool ?? false,
            createdAt: date(raw["createdAt"]) ?? Date(),
            triggeredAt: date(raw["triggeredAt"]),
            missedAt: date(raw["missedAt"])
        )
    }

    private static func place(from raw: [String: Any]) -> SavedPlace? {
        guard let coordinate = coordinate(from: raw) else { return nil }
        return SavedPlace(
            id: id(from: raw),
            name: name(from: raw),
            subtitle: raw["subtitle"] as? String ?? "",
            coordinate: coordinate,
            radiusMeters: meters(raw["radiusMeters"]) ?? AlarmDefaults.radiusMeters,
            lastUsedAt: date(raw["lastUsedAt"]) ?? Date()
        )
    }

    // MARK: - Campos

    private static func coordinate(from raw: [String: Any]) -> CLLocationCoordinate2D? {
        guard let latitude = raw["latitude"] as? Double, let longitude = raw["longitude"] as? Double else { return nil }
        let coordinate = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        return CLLocationCoordinate2DIsValid(coordinate) ? coordinate : nil
    }

    private static func id(from raw: [String: Any]) -> UUID {
        (raw["id"] as? String).flatMap(UUID.init(uuidString:)) ?? UUID()
    }

    private static func name(from raw: [String: Any]) -> String {
        guard let name = raw["name"] as? String, !name.isEmpty else { return "Destino" }
        return name
    }

    private static func meters(_ raw: Any?) -> Double? {
        guard let value = raw as? Double, value > 0 else { return nil }
        return value
    }

    private static func date(_ raw: Any?) -> Date? {
        (raw as? String).flatMap { try? Date($0, strategy: .iso8601) }
    }
}
