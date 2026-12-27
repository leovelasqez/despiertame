import Foundation
import AVFoundation
import AudioToolbox
import Observation

/// Lo que el reproductor necesita de `AVAudioPlayer`.
protocol LoopingPlayer: AnyObject {
    var isPlaying: Bool { get }
    func play() -> Bool
    func stop()
}

extension AVAudioPlayer: LoopingPlayer {}

/// Acceso al audio del sistema. Se puede sustituir en las pruebas para simular fallos,
/// como una llamada en curso.
struct AudioOutput {
    /// Activa la sesión. En exclusiva pausa las demás apps; si no, se mezcla con ellas.
    var activate: (_ exclusive: Bool) throws -> Void
    var deactivate: () -> Void
    /// Prepara un recurso .wav para sonar en bucle a volumen máximo.
    var makeLoop: (_ resource: String) throws -> LoopingPlayer

    static let system = AudioOutput(
        activate: { exclusive in
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: exclusive ? [] : [.mixWithOthers])
            try session.setActive(true)
        },
        deactivate: {
            try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        },
        makeLoop: { resource in
            guard let url = Bundle.main.url(forResource: resource, withExtension: "wav") else {
                throw AudioOutputError.missingResource(resource)
            }
            let player = try AVAudioPlayer(contentsOf: url)
            player.numberOfLoops = -1
            player.volume = 1.0
            player.prepareToPlay()
            return player
        }
    )
}

enum AudioOutputError: LocalizedError {
    case missingResource(String)
    case notStarted

    var errorDescription: String? {
        switch self {
        case .missingResource(let name):
            return "Falta el recurso de audio \(name).wav en el paquete de la app."
        case .notStarted:
            return "iOS no ha permitido empezar a reproducir."
        }
    }
}

/// Reproduce la alarma de forma que se escuche con el iPhone bloqueado y con el
/// interruptor en silencio.
///
/// Estrategia:
/// 1. Mientras hay alarmas armadas, mantiene la sesión de audio activa reproduciendo
///    un archivo de silencio en bucle, mezclado con otras apps (no interrumpe tu música).
///    iOS solo permite que una app empiece a sonar en segundo plano si ya estaba
///    reproduciendo audio, así que esto garantiza que la alarma pueda arrancar.
/// 2. Al disparar, cambia a la categoría de reproducción exclusiva (pausa otras apps)
///    y reproduce el tono de alarma en bucle a volumen máximo, con vibración periódica.
/// 3. Si el tono no puede empezar o algo lo corta (una llamada, por ejemplo), lo vuelve a
///    intentar cada pocos segundos hasta que suene o se detenga la alarma.
@MainActor
@Observable
final class AlarmSoundPlayer {
    enum Mode: Equatable {
        case idle
        case keepAlive
        case alarm
        /// Prueba del tono desde Ajustes. Si mientras tanto salta una alarma, pasa a `alarm`.
        case test
    }

    /// Cada cuánto se comprueba que la alarma sigue sonando.
    static let retryInterval: TimeInterval = 3

    private(set) var mode: Mode = .idle
    private(set) var lastErrorMessage: String?
    /// Volumen de salida del sistema (0...1). La app no puede cambiarlo; solo avisar.
    private(set) var outputVolume: Float = AVAudioSession.sharedInstance().outputVolume

    private let output: AudioOutput
    private var keepAlivePlayer: LoopingPlayer?
    private var alarmPlayer: LoopingPlayer?
    private var vibrationTimer: Timer?
    private var retryTimer: Timer?
    private var observers: [NSObjectProtocol] = []

    init(output: AudioOutput = .system) {
        self.output = output
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let typeValue = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            guard typeValue == AVAudioSession.InterruptionType.ended.rawValue else { return }
            Task { @MainActor [weak self] in
                self?.ensurePlaying()
            }
        })
        observers.append(center.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.ensurePlaying()
            }
        })
    }

    var isAlarmSounding: Bool { mode == .alarm }
    var isVolumeLow: Bool { outputVolume < 0.5 }

    func refreshVolume() {
        outputVolume = AVAudioSession.sharedInstance().outputVolume
    }

    // MARK: - Sesión viva

    /// Mantiene la sesión de audio activa con silencio en bucle (mezclado con otras apps).
    func startKeepAlive() {
        guard mode == .idle else { return }
        do {
            try output.activate(false)
            let player = try output.makeLoop("silence")
            guard player.play() else { throw AudioOutputError.notStarted }
            keepAlivePlayer = player
            mode = .keepAlive
            lastErrorMessage = nil
            refreshVolume()
        } catch {
            lastErrorMessage = "No se pudo preparar el audio: \(error.localizedDescription)"
        }
    }

    // MARK: - Alarma

    func startAlarm() {
        guard mode != .alarm else { return }
        startTone(as: .alarm)
        startRetryTimer()
    }

    /// Detiene la alarma. Si quedan alarmas armadas, vuelve al modo de sesión viva.
    func stopAlarm(resumeKeepAlive: Bool) {
        guard mode == .alarm else { return }
        stopTone(resumeKeepAlive: resumeKeepAlive)
    }

    // MARK: - Prueba del tono

    /// Hace sonar el tono para comprobar el volumen. No hace nada si ya suena una alarma.
    func startTest() {
        guard mode == .idle || mode == .keepAlive else { return }
        startTone(as: .test)
    }

    /// Termina la prueba. Si entretanto ha saltado una alarma de verdad, la deja sonando.
    func stopTest(resumeKeepAlive: Bool) {
        guard mode == .test else { return }
        stopTone(resumeKeepAlive: resumeKeepAlive)
    }

    /// Detiene todo y libera la sesión de audio.
    func stopAll() {
        alarmPlayer?.stop()
        alarmPlayer = nil
        keepAlivePlayer?.stop()
        keepAlivePlayer = nil
        stopVibration()
        stopRetryTimer()
        lastErrorMessage = nil
        mode = .idle
        output.deactivate()
    }

    // MARK: - Continuidad

    /// Comprueba que suena lo que toca y, si no, lo vuelve a arrancar. Se llama tras una
    /// llamada, al cambiar de salida (auriculares) y periódicamente.
    func ensurePlaying() {
        switch mode {
        case .idle:
            return
        case .keepAlive:
            guard keepAlivePlayer?.isPlaying != true else { return }
            keepAlivePlayer = nil
            mode = .idle
            startKeepAlive()
        case .alarm, .test:
            playTone()
        }
    }

    // MARK: - Internos

    private func startTone(as newMode: Mode) {
        keepAlivePlayer?.stop()
        keepAlivePlayer = nil
        mode = newMode
        playTone()
        startVibration()
        refreshVolume()
    }

    private func stopTone(resumeKeepAlive: Bool) {
        alarmPlayer?.stop()
        alarmPlayer = nil
        stopVibration()
        stopRetryTimer()
        lastErrorMessage = nil
        mode = .idle
        if resumeKeepAlive {
            startKeepAlive()
        } else {
            output.deactivate()
        }
    }

    private func playTone() {
        guard alarmPlayer?.isPlaying != true else { return }
        do {
            // En exclusiva: pausa música/podcasts para que la alarma se oiga con claridad.
            try output.activate(true)
            let player = try alarmPlayer ?? output.makeLoop("alarm")
            guard player.play() else { throw AudioOutputError.notStarted }
            alarmPlayer = player
            lastErrorMessage = nil
        } catch {
            alarmPlayer = nil
            lastErrorMessage = mode == .alarm
                ? "Ahora mismo no se puede reproducir el tono (¿hay una llamada en curso?). Se sigue intentando."
                : "No se pudo reproducir el tono: \(error.localizedDescription)"
        }
    }

    private func startRetryTimer() {
        stopRetryTimer()
        retryTimer = Timer.scheduledTimer(
            withTimeInterval: AlarmSoundPlayer.retryInterval,
            repeats: true
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.ensurePlaying()
            }
        }
    }

    private func stopRetryTimer() {
        retryTimer?.invalidate()
        retryTimer = nil
    }

    private func startVibration() {
        stopVibration()
        AudioServicesPlaySystemSound(SystemSoundID(kSystemSoundID_Vibrate))
        vibrationTimer = Timer.scheduledTimer(withTimeInterval: 1.2, repeats: true) { _ in
            AudioServicesPlaySystemSound(SystemSoundID(kSystemSoundID_Vibrate))
        }
    }

    private func stopVibration() {
        vibrationTimer?.invalidate()
        vibrationTimer = nil
    }
}
