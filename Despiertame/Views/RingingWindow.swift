import SwiftUI
import UIKit

/// Muestra la pantalla de alarma en una ventana propia, por encima de todo lo demás.
///
/// Con `fullScreenCover` se quedaba en espera si había una hoja abierta (Ajustes, el editor o
/// la búsqueda) y no había forma de detener la alarma. En su propia ventana aparece siempre, y
/// al detenerla la hoja sigue como estaba, con lo que el usuario llevara a medias.
@MainActor
final class RingingWindow {
    private(set) var window: UIWindow?
    private weak var previousKeyWindow: UIWindow?

    func update(isRinging: Bool, engine: AlarmEngine) {
        if isRinging {
            show(engine: engine)
        } else {
            hide()
        }
    }

    private func show(engine: AlarmEngine) {
        guard window == nil, let scene = activeScene else { return }
        previousKeyWindow = scene.keyWindow
        // El teclado va en una ventana del sistema que quedaría por encima.
        scene.windows.forEach { $0.endEditing(true) }

        let host = UIHostingController(
            rootView: RingingView()
                .environment(engine)
                .environment(engine.store)
        )
        host.view.accessibilityViewIsModal = true
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.rootViewController = host
        window.alpha = 0
        window.makeKeyAndVisible()
        self.window = window
        UIView.animate(withDuration: 0.25) { window.alpha = 1 }
        UIAccessibility.post(notification: .screenChanged, argument: nil)
    }

    private func hide() {
        guard let window else { return }
        self.window = nil
        previousKeyWindow?.makeKey()
        UIView.animate(withDuration: 0.25) {
            window.alpha = 0
        } completion: { _ in
            window.isHidden = true
            window.rootViewController = nil
        }
        UIAccessibility.post(notification: .screenChanged, argument: nil)
    }

    private var activeScene: UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
    }
}
