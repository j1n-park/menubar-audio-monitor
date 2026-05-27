import Foundation
import CoreAudio
import OSLog
import Combine
import AVFoundation

@MainActor
final class AppState: ObservableObject {
    enum Status: String {
        case ready = "Ready"
        case monitoring = "Monitoring"
        case inputMissing = "Input device missing"
        case outputMissing = "Output device missing"
        case engineError = "Audio engine error"
    }

    @Published var isMonitoring = false
    @Published var selectedInputDeviceID: AudioObjectID?
    @Published var selectedOutputDeviceID: AudioObjectID?
    @Published var monitorGain: Float
    @Published var status: Status = .ready
    @Published var availableInputs: [AudioDeviceInfo] = []
    @Published var availableOutputs: [AudioDeviceInfo] = []
    @Published var statusDetail: String = ""
    @Published var latencyValueText: String = "--"

    private let logger = Logger(subsystem: "MenuBarAudioMonitor", category: "AppState")
    private let settingsStore: SettingsStore
    private let deviceManager: DeviceManager

    private var audioBridgeEngine: AudioBridgeEngine?
    private var latencyTimerCancellable: AnyCancellable?

    init() {
        self.settingsStore = SettingsStore()
        self.deviceManager = DeviceManager()

        let persisted = settingsStore.load()
        self.selectedInputDeviceID = persisted.selectedInputDeviceID
        self.selectedOutputDeviceID = persisted.selectedOutputDeviceID
        self.monitorGain = persisted.monitorGain

        deviceManager.onDevicesChanged = { [weak self] in
            self?.handleDeviceTopologyChange()
        }

        deviceManager.startObserving()
        refreshDevices(keepStatus: false)
    }

    func toggleMonitoring() {
        if isMonitoring {
            stopMonitoring()
        } else {
            startMonitoring()
        }
    }

    func startMonitoring() {
        let permission = AVCaptureDevice.authorizationStatus(for: .audio)
        if permission == .denied || permission == .restricted {
            status = .engineError
            statusDetail = "Microphone permission is denied. Enable it in System Settings > Privacy & Security > Microphone."
            return
        }

        if permission == .notDetermined {
            status = .ready
            statusDetail = "Requesting microphone permission..."
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                DispatchQueue.main.async {
                    guard let self else { return }
                    if granted {
                        self.startMonitoringAfterPermission()
                    } else {
                        self.status = .engineError
                        self.statusDetail = "Microphone permission was not granted."
                    }
                }
            }
            return
        }

        startMonitoringAfterPermission()
    }

    private func startMonitoringAfterPermission() {
        guard let inputID = resolvedInputDeviceID() else {
            status = .inputMissing
            statusDetail = "No usable input device found."
            return
        }

        guard let outputID = resolvedOutputDeviceID() else {
            status = .outputMissing
            statusDetail = "No usable output device found."
            return
        }

        stopMonitoring(clearStatus: false)

        let engine = AudioBridgeEngine(
            inputDeviceID: inputID,
            outputDeviceID: outputID,
            monitorGain: monitorGain
        )
        engine.onRuntimeError = { [weak self] message in
            guard let self else { return }
            self.status = .engineError
            self.statusDetail = message
        }

        do {
            try engine.start()
            audioBridgeEngine = engine
            isMonitoring = true
            status = .monitoring
            statusDetail = "Input is monitored to output."
            startLatencyPolling()
        } catch {
            audioBridgeEngine = nil
            isMonitoring = false
            status = .engineError
            statusDetail = error.localizedDescription
            stopLatencyPolling()
            logger.error("Start monitoring failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func stopMonitoring(clearStatus: Bool = true) {
        audioBridgeEngine?.stop()
        audioBridgeEngine = nil
        isMonitoring = false
        stopLatencyPolling()

        if clearStatus {
            status = .ready
            statusDetail = ""
        }
    }

    func setInputDevice(_ id: AudioObjectID?) {
        let shouldRestart = isMonitoring
        selectedInputDeviceID = id
        settingsStore.saveInputDeviceID(id)

        if shouldRestart {
            restartMonitoringForCurrentSelection()
        }
    }

    func setOutputDevice(_ id: AudioObjectID?) {
        let shouldRestart = isMonitoring
        selectedOutputDeviceID = id
        settingsStore.saveOutputDeviceID(id)

        if shouldRestart {
            restartMonitoringForCurrentSelection()
        }
    }

    func setMonitorGain(_ gain: Float) {
        let clamped = max(0.0, min(gain, 50.0))
        monitorGain = clamped
        settingsStore.saveMonitorGain(clamped)

        audioBridgeEngine?.setGain(clamped)
    }

    func refreshDevices(keepStatus: Bool = true) {
        let devices = deviceManager.enumerateDevices()
        availableInputs = devices.inputs
        availableOutputs = devices.outputs

        if let selectedInputDeviceID,
           !deviceManager.containsDevice(id: selectedInputDeviceID, in: devices.inputs) {
            self.selectedInputDeviceID = nil
        }

        if let selectedOutputDeviceID,
           !deviceManager.containsDevice(id: selectedOutputDeviceID, in: devices.outputs) {
            self.selectedOutputDeviceID = nil
        }

        settingsStore.saveInputDeviceID(selectedInputDeviceID)
        settingsStore.saveOutputDeviceID(selectedOutputDeviceID)

        let resolvedInput = resolvedInputDeviceID()
        let resolvedOutput = resolvedOutputDeviceID()

        guard keepStatus else {
            if resolvedInput == nil {
                status = .inputMissing
                statusDetail = "No usable input device found."
            } else if resolvedOutput == nil {
                status = .outputMissing
                statusDetail = "No usable output device found."
            } else {
                status = .ready
                statusDetail = ""
            }
            return
        }

        if !isMonitoring {
            if resolvedInput == nil {
                status = .inputMissing
                statusDetail = "No usable input device found."
            } else if resolvedOutput == nil {
                status = .outputMissing
                statusDetail = "No usable output device found."
            } else if status != .engineError {
                status = .ready
                statusDetail = ""
            }
        }
    }

    private func handleDeviceTopologyChange() {
        let wasMonitoring = isMonitoring
        refreshDevices(keepStatus: true)

        if wasMonitoring {
            restartMonitoringForCurrentSelection()
        }
    }

    private func restartMonitoringForCurrentSelection() {
        stopMonitoring(clearStatus: false)
        startMonitoring()
    }

    private func startLatencyPolling() {
        stopLatencyPolling()
        updateLatencyStat()

        latencyTimerCancellable = Timer.publish(
            every: 0.2,
            on: .main,
            in: .common
        )
        .autoconnect()
        .sink { [weak self] _ in
            self?.updateLatencyStat()
        }
    }

    private func stopLatencyPolling() {
        latencyTimerCancellable?.cancel()
        latencyTimerCancellable = nil
        latencyValueText = "--"
    }

    private func updateLatencyStat() {
        guard isMonitoring, let stats = audioBridgeEngine?.latencyStats() else {
            latencyValueText = "--"
            return
        }

        latencyValueText = String(format: "%.1f ms", stats.milliseconds)
    }

    private func resolvedInputDeviceID() -> AudioObjectID? {
        resolveDeviceID(
            selectedID: selectedInputDeviceID,
            availableDevices: availableInputs,
            scope: kAudioDevicePropertyScopeInput
        )
    }

    private func resolvedOutputDeviceID() -> AudioObjectID? {
        resolveDeviceID(
            selectedID: selectedOutputDeviceID,
            availableDevices: availableOutputs,
            scope: kAudioDevicePropertyScopeOutput
        )
    }

    private func resolveDeviceID(
        selectedID: AudioObjectID?,
        availableDevices: [AudioDeviceInfo],
        scope: AudioObjectPropertyScope
    ) -> AudioObjectID? {
        if let selectedID {
            return deviceManager.containsDevice(id: selectedID, in: availableDevices) ? selectedID : nil
        }

        if let defaultID = defaultDeviceID(scope: scope),
           deviceManager.containsDevice(id: defaultID, in: availableDevices) {
            return defaultID
        }

        return availableDevices.first?.id
    }
}
