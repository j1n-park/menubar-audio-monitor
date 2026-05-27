import SwiftUI

@main
struct MenuBarAudioMonitorApp: App {
    @StateObject private var appState = AppState()

    var body: some Scene {
        MenuBarExtra {
            StatusMenuView(appState: appState)
        }
        label: {
            Image(systemName: appState.isMonitoring ? "waveform.circle.fill" : "waveform.circle")
        }
        .menuBarExtraStyle(.window)
    }
}
