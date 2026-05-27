import Foundation
import CoreAudio

final class DeviceManager {
    var onDevicesChanged: (() -> Void)?

    private var listenerQueue = DispatchQueue(label: "DeviceManager.ListenerQueue", qos: .userInitiated)
    private var isListening = false
    private var devicesListenerBlock: AudioObjectPropertyListenerBlock?

    func startObserving() {
        guard !isListening else { return }
        isListening = true

        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        let systemObject = AudioObjectID(kAudioObjectSystemObject)
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            DispatchQueue.main.async {
                self?.onDevicesChanged?()
            }
        }
        devicesListenerBlock = block

        let status = AudioObjectAddPropertyListenerBlock(systemObject, &address, listenerQueue, block)

        if status != noErr {
            isListening = false
        }
    }

    func stopObserving() {
        guard isListening else { return }
        isListening = false

        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        guard let block = devicesListenerBlock else { return }
        let systemObject = AudioObjectID(kAudioObjectSystemObject)
        AudioObjectRemovePropertyListenerBlock(systemObject, &address, listenerQueue, block)
        devicesListenerBlock = nil
    }

    func enumerateDevices() -> (inputs: [AudioDeviceInfo], outputs: [AudioDeviceInfo]) {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        let systemObject = AudioObjectID(kAudioObjectSystemObject)
        guard let size = audioPropertyDataSize(objectID: systemObject, address: &address), size > 0 else {
            return ([], [])
        }

        let count = Int(size) / MemoryLayout<AudioObjectID>.size
        var ids = Array(repeating: AudioObjectID(), count: count)
        var mutableSize = size
        let status = AudioObjectGetPropertyData(systemObject, &address, 0, nil, &mutableSize, &ids)
        guard status == noErr else { return ([], []) }

        var inputs: [AudioDeviceInfo] = []
        var outputs: [AudioDeviceInfo] = []

        for id in ids {
            let name = audioDeviceName(id)
            if deviceHasChannels(id: id, scope: kAudioDevicePropertyScopeInput) {
                inputs.append(AudioDeviceInfo(id: id, name: name))
            }
            if deviceHasChannels(id: id, scope: kAudioDevicePropertyScopeOutput) {
                outputs.append(AudioDeviceInfo(id: id, name: name))
            }
        }

        inputs.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        outputs.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }

        return (inputs, outputs)
    }

    func pickValidDevice(
        preferredID: AudioObjectID?,
        availableDevices: [AudioDeviceInfo],
        scope: AudioObjectPropertyScope
    ) -> AudioObjectID? {
        if let preferredID, availableDevices.contains(where: { $0.id == preferredID }) {
            return preferredID
        }

        if let defaultID = defaultDeviceID(scope: scope),
           availableDevices.contains(where: { $0.id == defaultID }) {
            return defaultID
        }

        return availableDevices.first?.id
    }

    func containsDevice(id: AudioObjectID?, in devices: [AudioDeviceInfo]) -> Bool {
        guard let id else { return false }
        return devices.contains(where: { $0.id == id })
    }
}
