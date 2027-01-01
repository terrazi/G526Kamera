import SwiftUI

@main
struct G526CameraDriveApp: App {
    @StateObject private var environment: AppEnvironment
    @Environment(\.scenePhase) private var scenePhase

    /// Ortam açılışta hemen kurulur: bildirime dokunarak açılışta bildirim delegesi geç kalmasın
    @MainActor init() {
        _environment = StateObject(wrappedValue: AppEnvironment())
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(environment.session)
                .environmentObject(environment.settings)
                .environmentObject(environment.camera)
                .environmentObject(environment.cameraController)
                .environmentObject(environment.cameraTester)
                .environmentObject(environment.explainer)
                .environmentObject(environment.settingsModel)
                .onOpenURL { environment.session.handleURL($0) }
                .onAppear { environment.session.launched() }
                .onChange(of: scenePhase) { phase in
                    if phase == .active {
                        environment.appBecameActive()
                    } else {
                        environment.appBecameInactive()
                    }
                }
        }
    }
}
