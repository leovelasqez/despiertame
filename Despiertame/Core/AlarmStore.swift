import Foundation
import CoreLocation
import Observation

/// Almacén persistente de alarmas, favoritos e historial.
/// Guarda todo en un único JSON en Application Support, con escritura diferida.
@MainActor
@Observable
final class AlarmStore {
    private(set) var alarms: [Alarm] = []
    private(set) var favorites: [SavedPlace] = []
    private(set) var history: [SavedPlace] = []
    /// Aviso para el usuario si el archivo guardado estaba dañado y hubo que rescatarlo.
    var recoveryMessage: String?

    static let maxHistoryItems = 20

    private let fileURL: URL
    private var saveTask: Task<Void, Never>?
    /// El archivo existe pero aún no se puede leer (iPhone recién reiniciado y sin desbloquear).
    /// Mientras tanto no se guarda nada, para no sustituirlo por un almacén vacío.
    private(set) var isLoadPending = false

    private struct Snapshot: Codable {
        var alarms: [Alarm]
        var favorites: [SavedPlace]
        var history: [SavedPlace]
    }

    init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? AlarmStore.defaultFileURL()
        load()
    }

    // MARK: - Consultas

    var armedAlarms: [Alarm] { alarms.filter { $0.isArmed } }
    var ringingAlarms: [Alarm] { alarms.filter { $0.isRinging } }
    var onAlarms: [Alarm] { alarms.filter { $0.isOn } }
    var hasOnAlarms: Bool { alarms.contains { $0.isOn } }
    var hasRingingAlarms: Bool { alarms.contains { $0.isRinging } }

    func alarm(id: UUID) -> Alarm? {
        alarms.first { $0.id == id }
    }

    // MARK: - Alarmas

    func add(_ alarm: Alarm) {
        alarms.insert(alarm, at: 0)
        scheduleSave()
    }

    func update(_ alarm: Alarm) {
        guard let index = alarms.firstIndex(where: { $0.id == alarm.id }) else { return }
        alarms[index] = alarm
        scheduleSave()
    }

    func remove(id: UUID) {
        alarms.removeAll { $0.id == id }
        scheduleSave()
    }

    func setStatus(_ status: AlarmStatus, for id: UUID) {
        guard let index = alarms.firstIndex(where: { $0.id == id }) else { return }
        alarms[index].status = status
        switch status {
        case .armed:
            alarms[index].preAlertFired = false
            alarms[index].triggeredAt = nil
            alarms[index].missedAt = nil
        case .ringing:
            alarms[index].triggeredAt = Date()
        case .inactive:
            alarms[index].triggeredAt = nil
        }
        scheduleSave()
    }

    /// Apaga una alarma que nadie detuvo y deja anotado cuándo sonó.
    func markMissed(id: UUID) {
        guard let index = alarms.firstIndex(where: { $0.id == id }) else { return }
        alarms[index].missedAt = alarms[index].triggeredAt
        setStatus(.inactive, for: id)
    }

    func markPreAlertFired(id: UUID) {
        guard let index = alarms.firstIndex(where: { $0.id == id }) else { return }
        alarms[index].preAlertFired = true
        scheduleSave()
    }

    // MARK: - Favoritos

    func addFavorite(_ place: SavedPlace) {
        if let index = favorites.firstIndex(where: { $0.isSameSpot(as: place) }) {
            favorites[index] = place
        } else {
            favorites.insert(place, at: 0)
        }
        scheduleSave()
    }

    func removeFavorite(id: UUID) {
        favorites.removeAll { $0.id == id }
        scheduleSave()
    }

    func renameFavorite(id: UUID, name: String) {
        guard let index = favorites.firstIndex(where: { $0.id == id }) else { return }
        favorites[index].name = name
        scheduleSave()
    }

    func favorite(near coordinate: CLLocationCoordinate2D) -> SavedPlace? {
        let probe = SavedPlace(name: "", coordinate: coordinate)
        return favorites.first { $0.isSameSpot(as: probe) }
    }

    // MARK: - Historial

    func recordHistory(_ place: SavedPlace) {
        history.removeAll { $0.isSameSpot(as: place) }
        history.insert(place, at: 0)
        if history.count > AlarmStore.maxHistoryItems {
            history = Array(history.prefix(AlarmStore.maxHistoryItems))
        }
        scheduleSave()
    }

    func removeHistory(id: UUID) {
        history.removeAll { $0.id == id }
        scheduleSave()
    }

    func clearHistory() {
        history.removeAll()
        scheduleSave()
    }

    // MARK: - Persistencia

    static func defaultFileURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("Despiertame", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("store.json")
    }

    private func load() {
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            isLoadPending = FileManager.default.fileExists(atPath: fileURL.path)
            return
        }
        isLoadPending = false
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let snapshot = try? decoder.decode(Snapshot.self, from: data) {
            alarms = snapshot.alarms
            favorites = snapshot.favorites
            history = snapshot.history
        } else {
            recover(from: data)
        }
    }

    /// Vuelve a intentar la lectura si al arrancar no fue posible. Con la app ya en pantalla
    /// (`isUnlocked`) no hay nada más que esperar: si sigue sin poder leerse, se aparta el
    /// archivo para poder volver a guardar.
    func reloadIfPending(isUnlocked: Bool = false) {
        guard isLoadPending else { return }
        load()
        if isLoadPending, isUnlocked {
            try? FileManager.default.moveItem(at: fileURL, to: damagedCopyURL())
            isLoadPending = false
            recoveryMessage = "No se han podido leer tus alarmas y favoritos. El archivo original se conserva aparte."
        }
    }

    /// Archivo dañado: guarda una copia intacta y se queda con todo lo que se pueda rescatar.
    private func recover(from data: Data) {
        try? data.write(to: damagedCopyURL(), options: [.atomic])
        let result = StoreRecovery.recover(from: data)
        alarms = result.alarms
        favorites = result.favorites
        history = result.history
        var message = result.alarms.count == 1
            ? "Se ha recuperado 1 alarma. "
            : "Se han recuperado \(result.alarms.count) alarmas. "
        if result.lostItems > 0 {
            message += result.lostItems == 1
                ? "Un elemento no se ha podido leer. "
                : "\(result.lostItems) elementos no se han podido leer. "
        }
        recoveryMessage = message + "Comprueba que las alarmas que necesitas estén encendidas."
        saveNow()
    }

    private func damagedCopyURL() -> URL {
        let stamp = Date().formatted(.verbatim(
            "\(year: .defaultDigits)\(month: .twoDigits)\(day: .twoDigits)-\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased))\(minute: .twoDigits)\(second: .twoDigits)",
            timeZone: .current,
            calendar: Calendar(identifier: .gregorian)
        ))
        let name = fileURL.deletingPathExtension().lastPathComponent
        return fileURL.deletingLastPathComponent().appendingPathComponent("\(name)-danado-\(stamp).json")
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    /// Escribe inmediatamente en disco. Úsalo antes de que la app pase a segundo plano.
    func saveNow() {
        saveTask?.cancel()
        saveTask = nil
        guard !isLoadPending else { return }
        let snapshot = Snapshot(alarms: alarms, favorites: favorites, history: history)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(snapshot) else { return }
        try? data.write(to: fileURL, options: [.atomic])
    }
}
