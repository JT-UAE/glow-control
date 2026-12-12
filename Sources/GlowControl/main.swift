import SwiftUI

struct GlowControlApp: App {
    @State private var store = LightStore()
    @State private var flasher = FirmwareFlasher()

    var body: some Scene {
        WindowGroup("Glow Control") {
            ContentView()
                .frame(minWidth: 440, minHeight: 360)
                .environment(store)
                .environment(flasher)
        }
        .defaultSize(width: 520, height: 680)
        .commands {
            CommandGroup(after: .newItem) {
                Button("All Lights On") { store.allOn() }
                    .keyboardShortcut("o", modifiers: [.command, .shift])
                Button("All Lights Off") { store.allOff() }
                    .keyboardShortcut("k", modifiers: [.command, .shift])
            }
        }

        Settings {
            FirmwareSettingsView()
                .environment(store)
                .environment(flasher)
        }
    }
}

GlowControlApp.main()
