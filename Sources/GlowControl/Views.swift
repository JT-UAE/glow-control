import GlowCore
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Environment(LightStore.self) private var store
    @State private var newSceneName = ""
    @State private var askingForSceneName = false

    var body: some View {
        @Bindable var store = store
        Group {
            if store.lights.isEmpty {
                ContentUnavailableView {
                    Label("No lights connected", systemImage: "lightbulb.slash")
                } description: {
                    Text("Plug a Streamer light into a USB port. It appears here automatically.")
                }
            } else {
                ScrollView {
                    VStack(spacing: 14) {
                        ForEach(store.lights) { light in
                            LightCard(light: light)
                        }
                    }
                    .padding()
                }
            }
        }
        .toolbar {
            ToolbarItemGroup {
                Toggle(isOn: $store.linked) {
                    Label("Link lights", systemImage: store.linked ? "link" : "link.badge.plus")
                }
                .help("Move all lights together")
                .disabled(store.lights.count < 2)

                Menu {
                    if store.scenes.isEmpty {
                        Text("No saved scenes")
                    }
                    ForEach(store.scenes) { scene in
                        Button(scene.name) { store.apply(scene) }
                    }
                    Divider()
                    Button("Save Current as Scene…") {
                        newSceneName = ""
                        askingForSceneName = true
                    }
                    .disabled(store.lights.isEmpty)
                    if !store.scenes.isEmpty {
                        Menu("Delete Scene") {
                            ForEach(store.scenes) { scene in
                                Button(scene.name, role: .destructive) { store.deleteScene(scene) }
                            }
                        }
                    }
                } label: {
                    Label("Scenes", systemImage: "square.stack")
                }
                .help("Saved scenes")

                let anyOn = store.lights.contains { $0.isOn }
                Button {
                    if anyOn { store.allOff() } else { store.allOn() }
                } label: {
                    Label(anyOn ? "All Off" : "All On", systemImage: anyOn ? "power" : "power.circle.fill")
                }
                .help(anyOn ? "Turn every light off" : "Turn every light back on")
                .disabled(store.lights.isEmpty)
            }
        }
        .overlay(alignment: .bottom) {
            if let notice = store.notice {
                Label(notice, systemImage: "checkmark.circle.fill")
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.bottom, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.2), value: store.notice)
        .alert("Save Scene", isPresented: $askingForSceneName) {
            TextField("Scene name", text: $newSceneName)
            Button("Save") {
                let name = newSceneName.trimmingCharacters(in: .whitespaces)
                if !name.isEmpty { store.saveScene(named: name) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Saves the current levels of every connected light.")
        }
    }
}

struct LightCard: View {
    @Environment(LightStore.self) private var store
    let light: Light

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    TextField("Name", text: Binding(
                        get: { light.name },
                        set: { store.rename(light, to: $0) }
                    ))
                    .textFieldStyle(.plain)
                    .font(.headline)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("On", isOn: Binding(
                    get: { light.isOn },
                    set: { store.setOn(light, $0) }
                ))
                .toggleStyle(.switch)
                .labelsHidden()
            }

            LevelSlider(title: "Warm", tint: .orange, value: level(\.warm))
            LevelSlider(title: "Cool", tint: .cyan, value: level(\.cool))
            LevelSlider(title: "Amber", tint: .yellow, value: level(\.amber))
            Divider()
            LevelSlider(title: "Master", tint: .gray, value: level(\.master))
            Divider()
            PresetRow(light: light)
        }
        .padding(14)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
        .opacity(light.isOn ? 1 : 0.6)
    }

    private var subtitle: String {
        var parts = ["Serial \(light.serial)"]
        if let fw = light.firmware {
            parts.append("Firmware \(fw)" + (light.firmwareIsCurrent ? "" : " (update available in Settings)"))
        } else {
            parts.append("Firmware unknown")
        }
        return parts.joined(separator: " · ")
    }

    private func level(_ key: WritableKeyPath<Levels, Int>) -> Binding<Double> {
        Binding(
            get: { Double(light.levels[keyPath: key]) },
            set: { newValue in store.setLevels(light) { $0[keyPath: key] = Int(newValue.rounded()) } }
        )
    }
}

/// Recall buttons for the light's on-board presets 5...8, plus a menu to save to them.
struct PresetRow: View {
    @Environment(LightStore.self) private var store
    let light: Light
    @State private var renamingSlot: Int?
    @State private var newName = ""

    private var slots: [Int] { Array(StreamerProtocol.presetSlots) }

    var body: some View {
        HStack(spacing: 6) {
            Text("Presets")
                .frame(width: 56, alignment: .leading)
            ForEach(slots, id: \.self) { slot in
                Button {
                    store.recallPreset(light, slot: slot)
                } label: {
                    Text(store.presetNames[slot] ?? "\(slot)")
                        .lineLimit(1)
                        .frame(minWidth: 22)
                }
                .buttonStyle(.bordered)
                .disabled(light.presets[slot] == nil)
                .help(light.presets[slot] == nil
                      ? "Nothing saved to \(store.presetLabel(slot)) from this app yet. Use Save to store the current levels."
                      : "Recall \(store.presetLabel(slot))")
            }
            Spacer(minLength: 4)
            Menu {
                Section("Save current levels to") {
                    ForEach(slots, id: \.self) { slot in
                        Button(store.presetLabel(slot)) { store.saveToLightPreset(light, slot: slot) }
                    }
                }
                Section {
                    Menu("Rename Preset") {
                        ForEach(slots, id: \.self) { slot in
                            Button(store.presetLabel(slot)) {
                                newName = store.presetNames[slot] ?? ""
                                renamingSlot = slot
                            }
                        }
                    }
                }
            } label: {
                Label("Save", systemImage: "square.and.arrow.down")
            }
            .menuStyle(.button)
            .buttonStyle(.bordered)
            .fixedSize()
            .help("Save these levels to one of the light's own preset buttons (5–8)")
        }
        .alert(
            "Rename Preset \(renamingSlot ?? 0)",
            isPresented: Binding(get: { renamingSlot != nil }, set: { if !$0 { renamingSlot = nil } })
        ) {
            TextField("Name", text: $newName)
            Button("Save") {
                if let slot = renamingSlot { store.renamePreset(slot, to: newName) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Leave empty to go back to the number.")
        }
    }
}

struct LevelSlider: View {
    let title: String
    let tint: Color
    @Binding var value: Double

    var body: some View {
        HStack {
            Text(title)
                .frame(width: 56, alignment: .leading)
            Slider(value: $value, in: 0...255)
                .tint(tint)
            Text("\(Int((value / 255 * 100).rounded()))%")
                .monospacedDigit()
                .frame(width: 44, alignment: .trailing)
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Settings

struct FirmwareSettingsView: View {
    @Environment(LightStore.self) private var store
    @Environment(FirmwareFlasher.self) private var flasher
    @State private var choosingHex = false
    @State private var confirming: Light?

    var body: some View {
        Form {
            Section {
                Text("Lights only need this if they report firmware older than \(StreamerProtocol.currentFirmware). Lights already on \(StreamerProtocol.currentFirmware) don't need flashing.")
                    .foregroundStyle(.secondary)
            }

            Section("Tools") {
                LabeledContent("avrdude") {
                    if let path = flasher.avrdudePath {
                        Text(path).textSelection(.enabled)
                    } else {
                        VStack(alignment: .trailing) {
                            Text("Not installed").foregroundStyle(.red)
                            Text("Run: brew install avrdude").font(.caption).textSelection(.enabled)
                        }
                    }
                }
                LabeledContent("Firmware file") {
                    HStack {
                        Text(flasher.hexPath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "None chosen")
                            .foregroundStyle(flasher.hexPath == nil ? .secondary : .primary)
                        Button("Choose…") { choosingHex = true }
                    }
                }
                Button("Check Again") { flasher.refreshAvrdude() }
            }

            Section("Lights") {
                if store.lights.isEmpty {
                    Text("No lights connected.").foregroundStyle(.secondary)
                }
                ForEach(store.lights) { light in
                    LabeledContent("\(light.name) — firmware \(light.firmware ?? "?")") {
                        Button("Flash…") { confirming = light }
                            .disabled(flasher.isRunning || flasher.avrdudePath == nil || flasher.hexPath == nil)
                    }
                }
            }

            if !flasher.log.isEmpty {
                Section("Log") {
                    ScrollView {
                        Text(flasher.log)
                            .font(.system(.caption, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    .frame(height: 160)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .fileImporter(isPresented: $choosingHex, allowedContentTypes: [UTType(filenameExtension: "hex") ?? .data]) { result in
            if case let .success(url) = result { flasher.setHexPath(url.path) }
        }
        .confirmationDialog(
            "Flash firmware to \(confirming?.name ?? "this light")?",
            isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }),
            presenting: confirming
        ) { light in
            Button("Flash") { flasher.flash(light, store: store) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Keep the light plugged in until it finishes, which takes about 15 seconds.")
        }
    }
}
