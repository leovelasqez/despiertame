import Foundation
import CoreLocation
import Observation

/// Envoltorio de CLLocationManager con:
/// - actualizaciones continuas en segundo plano (modo `location` en UIBackgroundModes),
/// - precisión adaptativa según la distancia al destino (ahorro de batería),
/// - regiones circulares (geofence) como respaldo, capaces de relanzar la app si iOS la cierra.
@MainActor
@Observable
final class LocationService: NSObject, CLLocationManagerDelegate {
    private(set) var authorizationStatus: CLAuthorizationStatus
    private(set) var accuracyAuthorization: CLAccuracyAuthorization
    private(set) var lastLocation: CLLocation?
    /// Hora de la posición más reciente (la del GPS, no la de entrega).
    private(set) var lastFixDate: Date?
    /// Desde cuándo se está pidiendo una posición suelta sin que llegue ninguna.
    private(set) var fixRequestedAt: Date?
    private(set) var lastErrorMessage: String?
    private(set) var isUpdating = false
    private(set) var isBackgroundEnabled = false
    private(set) var currentProfile: AccuracyProfile = .near

    /// Nueva ubicación utilizable (ya filtrada por edad y precisión básica).
    var onLocation: ((CLLocation) -> Void)?
    /// Entrada en una región de geovallado; entrega el identificador de la región.
    var onRegionEntered: ((String) -> Void)?
    var onAuthorizationChange: ((CLAuthorizationStatus) -> Void)?

    private let manager: CLLocationManager
    private let singleFix: SingleFixRequester

    init(
        manager: CLLocationManager = CLLocationManager(),
        singleFixManager: CLLocationManager = CLLocationManager()
    ) {
        self.manager = manager
        singleFix = SingleFixRequester(manager: singleFixManager)
        authorizationStatus = manager.authorizationStatus
        accuracyAuthorization = manager.accuracyAuthorization
        super.init()
        manager.delegate = self
        manager.activityType = .otherNavigation
        manager.pausesLocationUpdatesAutomatically = false
        manager.showsBackgroundLocationIndicator = true
        manager.desiredAccuracy = currentProfile.desiredAccuracy
        manager.distanceFilter = currentProfile.distanceFilter
        singleFix.onLocation = { [weak self] location in
            Task { @MainActor [weak self] in
                self?.receive(location)
            }
        }
    }

    // MARK: - Permisos

    var hasWhenInUse: Bool {
        authorizationStatus == .authorizedWhenInUse || authorizationStatus == .authorizedAlways
    }

    var hasAlways: Bool { authorizationStatus == .authorizedAlways }

    var isDenied: Bool {
        authorizationStatus == .denied || authorizationStatus == .restricted
    }

    var isNotDetermined: Bool { authorizationStatus == .notDetermined }

    var hasPreciseLocation: Bool { accuracyAuthorization == .fullAccuracy }

    func requestWhenInUseAuthorization() {
        manager.requestWhenInUseAuthorization()
    }

    func requestAlwaysAuthorization() {
        manager.requestAlwaysAuthorization()
    }

    func requestTemporaryFullAccuracy() {
        guard !hasPreciseLocation else { return }
        manager.requestTemporaryFullAccuracyAuthorization(withPurposeKey: "PrecisionRequired")
    }

    // MARK: - Actualizaciones

    /// Empieza a recibir ubicaciones. Con `background: true` la app sigue recibiéndolas
    /// con la pantalla bloqueada o en segundo plano (requiere permiso "Mientras se usa" o "Siempre").
    func startUpdating(profile: AccuracyProfile, background: Bool) {
        apply(profile: profile)
        if background != isBackgroundEnabled {
            manager.allowsBackgroundLocationUpdates = background
            singleFix.manager.allowsBackgroundLocationUpdates = background
            isBackgroundEnabled = background
        }
        if !isUpdating {
            manager.startUpdatingLocation()
            isUpdating = true
        }
    }

    func stopUpdating() {
        guard isUpdating else { return }
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
        singleFix.manager.allowsBackgroundLocationUpdates = false
        isBackgroundEnabled = false
        isUpdating = false
        fixRequestedAt = nil
    }

    func apply(profile: AccuracyProfile) {
        guard profile != currentProfile else { return }
        currentProfile = profile
        manager.desiredAccuracy = profile.desiredAccuracy
        manager.distanceFilter = profile.distanceFilter
    }

    /// Pide una posición aunque el usuario esté quieto. El servicio continuo no entrega nada
    /// mientras la posición no cambia, ni siquiera sin filtro de distancia.
    func requestFix(now: Date = Date()) {
        guard isUpdating else { return }
        if fixRequestedAt == nil { fixRequestedAt = now }
        singleFix.manager.requestLocation()
    }

    // MARK: - Regiones de respaldo

    static var isRegionMonitoringAvailable: Bool {
        CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self)
    }

    /// Sincroniza las regiones vigiladas con las alarmas armadas (máx. 20 en iOS).
    func syncMonitoredRegions(for alarms: [Alarm]) {
        guard LocationService.isRegionMonitoringAvailable else { return }
        let changes = LocationService.regionChanges(
            for: alarms,
            monitored: manager.monitoredRegions,
            maximumRadius: manager.maximumRegionMonitoringDistance
        )
        for region in changes.stop {
            manager.stopMonitoring(for: region)
        }
        for region in changes.start {
            manager.startMonitoring(for: region)
        }
    }

    /// Qué regiones sobran y cuáles hay que registrar. Si una alarma cambió de destino o de
    /// radio, su región se registra otra vez: con el mismo identificador, iOS sustituye la anterior.
    static func regionChanges(
        for alarms: [Alarm],
        monitored: Set<CLRegion>,
        maximumRadius: CLLocationDistance
    ) -> (stop: [CLRegion], start: [CLCircularRegion]) {
        let wanted = alarms
            .filter { $0.isArmed }
            .prefix(AlarmDefaults.maxMonitoredRegions)
            .map { alarm in
                let radius = min(max(alarm.radiusMeters, 100), maximumRadius)
                let region = CLCircularRegion(center: alarm.coordinate, radius: radius, identifier: alarm.regionIdentifier)
                region.notifyOnEntry = true
                region.notifyOnExit = false
                return region
            }
        let wantedIDs = Set(wanted.map { $0.identifier })
        let current = Dictionary(monitored.map { ($0.identifier, $0) }, uniquingKeysWith: { first, _ in first })
        return (
            stop: monitored.filter { !wantedIDs.contains($0.identifier) },
            start: wanted.filter { !covers($0, current[$0.identifier]) }
        )
    }

    /// Si la región ya vigilada es la misma que se quiere (con un metro de tolerancia).
    private static func covers(_ wanted: CLCircularRegion, _ monitored: CLRegion?) -> Bool {
        guard let monitored = monitored as? CLCircularRegion else { return false }
        let wantedCenter = CLLocation(latitude: wanted.center.latitude, longitude: wanted.center.longitude)
        let monitoredCenter = CLLocation(latitude: monitored.center.latitude, longitude: monitored.center.longitude)
        return wantedCenter.distance(from: monitoredCenter) < 1 && abs(wanted.radius - monitored.radius) < 1
    }

    func stopMonitoringAllRegions() {
        for region in manager.monitoredRegions {
            manager.stopMonitoring(for: region)
        }
    }

    // MARK: - CLLocationManagerDelegate (llega en el hilo principal; saltamos al actor)

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        let accuracy = manager.accuracyAuthorization
        Task { @MainActor in
            self.authorizationStatus = status
            self.accuracyAuthorization = accuracy
            self.onAuthorizationChange?(status)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let latest = locations.last else { return }
        Task { @MainActor in
            self.receive(latest)
        }
    }

    private func receive(_ location: CLLocation) {
        lastErrorMessage = nil
        lastLocation = location
        // iOS puede volver a entregar una posición antigua: no cuenta como señal nueva.
        if location.timestamp > lastFixDate ?? .distantPast {
            lastFixDate = location.timestamp
            fixRequestedAt = nil
        }
        onLocation?(location)
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        let nsError = error as NSError
        // kCLErrorLocationUnknown (0) es transitorio: el GPS sigue intentándolo.
        if nsError.domain == kCLErrorDomain, nsError.code == CLError.locationUnknown.rawValue {
            return
        }
        let message = error.localizedDescription
        Task { @MainActor in
            self.lastErrorMessage = message
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didEnterRegion region: CLRegion) {
        let identifier = region.identifier
        Task { @MainActor in
            self.onRegionEntered?(identifier)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, monitoringDidFailFor region: CLRegion?, withError error: Error) {
        let message = "No se pudo vigilar la región de respaldo: \(error.localizedDescription)"
        Task { @MainActor in
            self.lastErrorMessage = message
        }
    }
}

/// Pide posiciones sueltas con un gestor aparte: hacerlo con el que vigila el trayecto
/// interferiría con sus actualizaciones continuas.
private final class SingleFixRequester: NSObject, CLLocationManagerDelegate {
    let manager: CLLocationManager
    var onLocation: ((CLLocation) -> Void)?

    init(manager: CLLocationManager) {
        self.manager = manager
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let latest = locations.last else { return }
        onLocation?(latest)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // Sin respuesta: GPSWatchdog volverá a pedirla y, si sigue sin llegar, avisará.
    }
}
