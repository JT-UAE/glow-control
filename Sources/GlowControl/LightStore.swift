import AppKit
import GlowCore
import Observation

/// One connected light.
@Observable @MainActor
final class Light: Identifiable {
    let path: String
    nonisolated var id: String { path }
    let serial: String
    let firmware: String?
    var name: String
    var levels: Levels
    var isOn: Bool
    /// Levels last saved to each on-board preset (5...8), as far as this app knows.
    var presets: [Int: Levels]

    @ObservationIgnored var port: SerialPort?
    @ObservationIgnored var lastSent = Date.distantPast
    @ObservationIgnored var pendingSend: DispatchWorkItem?

    init(path: String, serial: String, firmware: String?, saved: SavedLight?, port: SerialPort) {
        self.path = path
        self.serial = serial
        self.firmware = firmware
        self.port = port
        self.name = saved?.name ?? "Light \(serial.suffix(4))"
        self.levels = saved?.levels ?? .defaultOn
        self.isOn = saved?.isOn ?? true
        self.presets = Dictionary(uniqueKeysWithValues: (saved?.presets ?? [:]).compactMap { key, value in
            Int(key).map { ($0, value) }
        })
    }

    var firmwareIsCurrent: Bool { firmware == StreamerProtocol.currentFirmware }
    var outputLevels: Levels { isOn ? levels : .off }
}

struct SavedLight: Codable {
    var name: String
    var levels: Levels
    var isOn: Bool
    /// Keyed by preset slot ("5"..."8"). Optional so older saved data still loads.
    var presets: [String: Levels]?
}

struct LightScene: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    /// Levels per light serial number.
    var levels: [String: Levels]
}

@Observable @MainActor
final class LightStore {
    private(set) var lights: [Light] = []
    private(set) var scenes: [LightScene] = []
    /// When on, moving any light's slider moves every light.
    var linked = false {
        didSet { UserDefaults.standard.set(linked, forKey: Keys.linked) }
    }
    private(set) var lastError: String?
    /// Short confirmation shown at the bottom of the window.
    private(set) var notice: String?
    /// Names for presets 5...8, shared by all lights.
    private(set) var presetNames: [Int: String] = [:]
    @ObservationIgnored private var noticeTask: Task<Void, Never>?

    @ObservationIgnored private var connecting: Set<String> = []
    /// Ports we've let go of on purpose (e.g. during a firmware flash).
    @ObservationIgnored private var paused: Set<String> = []
    @ObservationIgnored private var scanTimer: Timer?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    private enum Keys {
        static let lights = "lights.v1"
        static let scenes = "scenes.v1"
        static let linked = "linked"
        static let presetNames = "presetNames.v1"
    }

    private static let minSendInterval: TimeInterval = 0.03

    init() {
        linked = UserDefaults.standard.bool(forKey: Keys.linked)
        scenes = Self.decode([LightScene].self, key: Keys.scenes) ?? []
        let names = Self.decode([String: String].self, key: Keys.presetNames) ?? [:]
        presetNames = Dictionary(uniqueKeysWithValues: names.compactMap { k, v in Int(k).map { ($0, v) } })
        rescan()
        scanTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.rescan() }
        }
        observeSleepAndWake()
    }

    // MARK: Discovery

    func rescan() {
        let present = Set(DeviceScanner.streamerPaths())

        for light in lights where !present.contains(light.path) {
            light.pendingSend?.cancel()
            light.port?.close()
        }
        lights.removeAll { !present.contains($0.path) }

        let known = Set(lights.map(\.path)).union(connecting).union(paused)
        for path in present.subtracting(known).sorted() {
            connect(path)
        }
    }

    private func connect(_ path: String) {
        connecting.insert(path)
        Task.detached(priority: .userInitiated) {
            let result = Self.probe(path)
            await MainActor.run { self.finishConnecting(path, result) }
        }
    }

    private nonisolated static func probe(_ path: String) -> Result<(SerialPort, String?, String?), Error> {
        do {
            let port = try SerialPort(path: path)
            // Give the board a moment after the port opens before talking to it.
            Thread.sleep(forTimeInterval: 0.4)
            let serial = port.query(StreamerProtocol.serialNumberQuery, timeout: 1.5)
            let firmware = port.query(StreamerProtocol.firmwareQuery, timeout: 1.0)
            return .success((port, serial, firmware))
        } catch {
            return .failure(error)
        }
    }

    private func finishConnecting(_ path: String, _ result: Result<(SerialPort, String?, String?), Error>) {
        connecting.remove(path)
        switch result {
        case let .failure(error):
            lastError = "\(error)"
        case let .success((port, serial, firmware)):
            guard !paused.contains(path), DeviceScanner.streamerPaths().contains(path) else {
                port.close()
                return
            }
            lastError = nil
            let id = serial ?? path
            let light = Light(path: path, serial: id, firmware: firmware, saved: savedLights[id], port: port)
            lights.append(light)
            lights.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            sendNow(light)
        }
    }

    // MARK: Control

    func setLevels(_ light: Light, _ change: (inout Levels) -> Void) {
        var new = light.levels
        change(&new)
        let targets = linked ? lights : [light]
        for target in targets {
            if linked && target !== light {
                // Apply the same change to the other lights.
                change(&target.levels)
            } else {
                target.levels = new
            }
            target.isOn = true
            scheduleSend(target)
        }
        save()
    }

    func setOn(_ light: Light, _ on: Bool) {
        for target in linked ? lights : [light] {
            target.isOn = on
            scheduleSend(target)
        }
        save()
    }

    func rename(_ light: Light, to name: String) {
        light.name = name
        save()
    }

    func allOff() {
        for light in lights { light.isOn = false; scheduleSend(light) }
        save()
    }

    func allOn() {
        for light in lights { light.isOn = true; scheduleSend(light) }
        save()
    }

    /// Store the light's current levels in one of its on-board presets (5...8).
    /// With linked lights, every light saves its own current levels to that slot.
    func saveToLightPreset(_ light: Light, slot: Int) {
        let targets = linked ? lights : [light]
        for target in targets {
            target.pendingSend?.cancel()
            target.pendingSend = nil
            target.isOn = true
            target.port?.send(StreamerProtocol.levelsCommand(target.levels, saveToPreset: slot))
            target.lastSent = Date()
            target.presets[slot] = target.levels
        }
        save()
        let who = targets.count == 1 ? light.name : "all lights"
        showNotice("Saved \(presetLabel(slot)) on \(who)")
    }

    /// Apply levels previously saved to an on-board preset.
    func recallPreset(_ light: Light, slot: Int) {
        let targets = (linked ? lights : [light]).filter { $0.presets[slot] != nil }
        for target in targets {
            target.levels = target.presets[slot]!
            target.isOn = true
            scheduleSend(target)
        }
        save()
    }

    func presetLabel(_ slot: Int) -> String {
        if let name = presetNames[slot], !name.isEmpty { return "\(name) (\(slot))" }
        return "Preset \(slot)"
    }

    func renamePreset(_ slot: Int, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        presetNames[slot] = trimmed.isEmpty ? nil : trimmed
        Self.encode(Dictionary(uniqueKeysWithValues: presetNames.map { (String($0.key), $0.value) }), key: Keys.presetNames)
    }

    private func showNotice(_ text: String) {
        notice = text
        noticeTask?.cancel()
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled else { return }
            self?.notice = nil
        }
    }

    /// Coalesce rapid slider moves into at most one write per `minSendInterval`.
    private func scheduleSend(_ light: Light) {
        let elapsed = Date().timeIntervalSince(light.lastSent)
        if elapsed >= Self.minSendInterval {
            light.pendingSend?.cancel()
            light.pendingSend = nil
            sendNow(light)
        } else if light.pendingSend == nil {
            let work = DispatchWorkItem { [weak self, weak light] in
                guard let self, let light else { return }
                light.pendingSend = nil
                self.sendNow(light)
            }
            light.pendingSend = work
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.minSendInterval - elapsed, execute: work)
        }
    }

    private func sendNow(_ light: Light) {
        light.port?.send(StreamerProtocol.levelsCommand(light.outputLevels))
        light.lastSent = Date()
    }

    // MARK: Scenes

    func saveScene(named name: String) {
        let levels = Dictionary(uniqueKeysWithValues: lights.map { ($0.serial, $0.levels) })
        if let i = scenes.firstIndex(where: { $0.name == name }) {
            scenes[i].levels.merge(levels) { _, new in new }
        } else {
            scenes.append(LightScene(name: name, levels: levels))
        }
        Self.encode(scenes, key: Keys.scenes)
    }

    func apply(_ scene: LightScene) {
        for light in lights {
            guard let levels = scene.levels[light.serial] else { continue }
            light.levels = levels
            light.isOn = true
            scheduleSend(light)
        }
        save()
    }

    func deleteScene(_ scene: LightScene) {
        scenes.removeAll { $0.id == scene.id }
        Self.encode(scenes, key: Keys.scenes)
    }

    // MARK: Firmware support

    /// Close a light's port and stop the scanner reconnecting to it.
    func release(_ light: Light) {
        paused.insert(light.path)
        light.pendingSend?.cancel()
        light.port?.close()
        light.port = nil
        lights.removeAll { $0 === light }
    }

    func resume(path: String) {
        paused.remove(path)
        rescan()
    }

    // MARK: Sleep / wake

    private func observeSleepAndWake() {
        let center = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.blackoutForSleep() }
        })
        observers.append(center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            // USB devices can take a moment to come back after wake.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                MainActor.assumeIsolated { self?.restoreAfterWake() }
            }
        })
    }

    private func blackoutForSleep() {
        for light in lights {
            light.pendingSend?.cancel()
            light.port?.sendAndWait(StreamerProtocol.levelsCommand(.off))
        }
    }

    private func restoreAfterWake() {
        rescan()
        for light in lights { sendNow(light) }
    }

    // MARK: Persistence

    private var savedLights: [String: SavedLight] {
        Self.decode([String: SavedLight].self, key: Keys.lights) ?? [:]
    }

    private func save() {
        var all = savedLights
        for light in lights {
            all[light.serial] = SavedLight(
                name: light.name, levels: light.levels, isOn: light.isOn,
                presets: Dictionary(uniqueKeysWithValues: light.presets.map { (String($0.key), $0.value) })
            )
        }
        Self.encode(all, key: Keys.lights)
    }

    private static func decode<T: Decodable>(_ type: T.Type, key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private static func encode<T: Encodable>(_ value: T, key: String) {
        if let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}
