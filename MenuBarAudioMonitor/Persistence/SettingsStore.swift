import Foundation
import CoreAudio

struct PersistedSettings {
    var selectedInputDeviceID: AudioObjectID?
    var selectedOutputDeviceID: AudioObjectID?
    var monitorGain: Float
}

final class SettingsStore {
    private enum Keys {
        static let inputID = "settings.selectedInputDeviceID"
        static let outputID = "settings.selectedOutputDeviceID"
        static let monitorGain = "settings.monitorGain"
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> PersistedSettings {
        let hasInput = defaults.object(forKey: Keys.inputID) != nil
        let hasOutput = defaults.object(forKey: Keys.outputID) != nil
        let hasGain = defaults.object(forKey: Keys.monitorGain) != nil

        let input = hasInput ? AudioObjectID(defaults.integer(forKey: Keys.inputID)) : nil
        let output = hasOutput ? AudioObjectID(defaults.integer(forKey: Keys.outputID)) : nil
        let gain = hasGain ? defaults.float(forKey: Keys.monitorGain) : 10.0

        return PersistedSettings(
            selectedInputDeviceID: input,
            selectedOutputDeviceID: output,
            monitorGain: max(0.0, min(gain, 50.0))
        )
    }

    func saveInputDeviceID(_ id: AudioObjectID?) {
        if let id {
            defaults.set(Int(id), forKey: Keys.inputID)
        } else {
            defaults.removeObject(forKey: Keys.inputID)
        }
    }

    func saveOutputDeviceID(_ id: AudioObjectID?) {
        if let id {
            defaults.set(Int(id), forKey: Keys.outputID)
        } else {
            defaults.removeObject(forKey: Keys.outputID)
        }
    }

    func saveMonitorGain(_ gain: Float) {
        defaults.set(max(0.0, min(gain, 50.0)), forKey: Keys.monitorGain)
    }
}
