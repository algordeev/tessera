import SwiftUI
import AVFoundation

enum AppAppearance {
    static let storageKey = "appearance"

    /// nil follows the iPhone's setting.
    static func scheme(for stored: String) -> ColorScheme? {
        switch stored {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }
}

@main
struct TesseraApp: App {
    @AppStorage(AppAppearance.storageKey) private var appearance = ""

    init() {
        // Play collage audio even when the ringer switch is on silent.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    var body: some Scene {
        WindowGroup {
            HomeView()
                .preferredColorScheme(AppAppearance.scheme(for: appearance))
                .tint(Theme.accent)
        }
    }
}
