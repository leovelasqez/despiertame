import Foundation

/// Decide cuándo la falta de ubicaciones es una pérdida de señal.
///
/// iOS solo entrega posiciones cuando el usuario se mueve, así que en un atasco o una parada
/// es normal no recibir ninguna. Por eso, antes de avisar, se pide una
/// posición expresamente: solo si tampoco llega se da la señal por perdida.
enum GPSWatchdog {
    enum Action: Equatable {
        case none
        /// Pedir una posición aunque el usuario no se haya movido.
        case requestFix
        /// Avisar, y seguir pidiendo posiciones para saber cuándo vuelve la señal.
        case signalLost
    }

    /// Cada cuánto se comprueba.
    static let interval: TimeInterval = 30
    /// Sin posiciones durante este tiempo → pedir una.
    static let requestAfter: TimeInterval = 45
    /// Sin posiciones durante este tiempo → señal perdida, si ya se pidió una y no llegó.
    static let lostAfter: TimeInterval = 120
    /// Margen para que llegue la posición pedida.
    static let requestGrace: TimeInterval = 45

    /// - Parameters:
    ///   - lastFix: última posición recibida o, si aún no hay, el inicio de la vigilancia.
    ///   - requestedAt: desde cuándo se piden posiciones sin respuesta, si se han pedido.
    static func action(lastFix: Date, requestedAt: Date?, now: Date) -> Action {
        let elapsed = now.timeIntervalSince(lastFix)
        guard elapsed >= requestAfter else { return .none }
        guard let requestedAt else { return .requestFix }
        let waiting = now.timeIntervalSince(requestedAt)
        return elapsed >= lostAfter && waiting >= requestGrace ? .signalLost : .requestFix
    }
}
