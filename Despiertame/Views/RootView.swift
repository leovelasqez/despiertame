import SwiftUI

struct RootView: View {
    @Environment(AlarmEngine.self) private var engine
    @Environment(AlarmStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase

    @State private var ringingWindow = RingingWindow()

    var body: some View {
        HomeView()
            .onChange(of: store.hasRingingAlarms, initial: true) { _, isRinging in
                ringingWindow.update(isRinging: isRinging, engine: engine)
            }
            .onChange(of: scenePhase) {
                // Si saltó en segundo plano, puede que entonces aún no hubiera dónde mostrarla.
                ringingWindow.update(isRinging: store.hasRingingAlarms, engine: engine)
            }
            .alert("Algunos datos estaban dañados", isPresented: recoveryPresented) {
                Button("Entendido", role: .cancel) {}
            } message: {
                Text(store.recoveryMessage ?? "")
            }
    }

    private var recoveryPresented: Binding<Bool> {
        Binding(
            get: { store.recoveryMessage != nil },
            set: { if !$0 { store.recoveryMessage = nil } }
        )
    }
}

/// Abre la pantalla de la app dentro de Ajustes de iOS.
enum SystemSettings {
    @MainActor
    static func open() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}
