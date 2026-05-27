import Foundation
import CoreAudio
import AudioToolbox

func audioPropertyDataSize(
    objectID: AudioObjectID,
    address: inout AudioObjectPropertyAddress
) -> UInt32? {
    var size: UInt32 = 0
    let status = AudioObjectGetPropertyDataSize(objectID, &address, 0, nil, &size)
    guard status == noErr else { return nil }
    return size
}

func audioGetScalarProperty<T>(
    objectID: AudioObjectID,
    address: inout AudioObjectPropertyAddress,
    as: T.Type = T.self
) -> T? {
    let raw = UnsafeMutableRawPointer.allocate(byteCount: MemoryLayout<T>.size, alignment: MemoryLayout<T>.alignment)
    defer { raw.deallocate() }

    var size = UInt32(MemoryLayout<T>.size)
    let status = AudioObjectGetPropertyData(objectID, &address, 0, nil, &size, raw)
    guard status == noErr else { return nil }
    return raw.load(as: T.self)
}

func audioDeviceName(_ id: AudioObjectID) -> String {
    var address = AudioObjectPropertyAddress(
        mSelector: kAudioObjectPropertyName,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )

    guard let size = audioPropertyDataSize(objectID: id, address: &address),
          size >= UInt32(MemoryLayout<CFString?>.size) else {
        return "Unknown Device \(id)"
    }

    let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<Int>.alignment)
    defer { raw.deallocate() }

    var mutableSize = size
    let status = AudioObjectGetPropertyData(id, &address, 0, nil, &mutableSize, raw)
    guard status == noErr else { return "Unknown Device \(id)" }

    let cfString = raw.bindMemory(to: CFString?.self, capacity: 1).pointee
    return (cfString as String?) ?? "Unknown Device \(id)"
}

func deviceHasChannels(id: AudioObjectID, scope: AudioObjectPropertyScope) -> Bool {
    var address = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyStreamConfiguration,
        mScope: scope,
        mElement: kAudioObjectPropertyElementMain
    )

    guard let size = audioPropertyDataSize(objectID: id, address: &address), size > 0 else {
        return false
    }

    let buffer = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
    defer { buffer.deallocate() }

    var mutableSize = size
    let status = AudioObjectGetPropertyData(id, &address, 0, nil, &mutableSize, buffer)
    guard status == noErr else { return false }

    let listPointer = buffer.bindMemory(to: AudioBufferList.self, capacity: 1)
    let audioBuffers = UnsafeMutableAudioBufferListPointer(listPointer)
    let channelCount = audioBuffers.reduce(0) { $0 + Int($1.mNumberChannels) }
    return channelCount > 0
}

func defaultDeviceID(scope: AudioObjectPropertyScope) -> AudioObjectID? {
    let selector: AudioObjectPropertySelector
    switch scope {
    case kAudioDevicePropertyScopeInput:
        selector = kAudioHardwarePropertyDefaultInputDevice
    case kAudioDevicePropertyScopeOutput:
        selector = kAudioHardwarePropertyDefaultOutputDevice
    default:
        return nil
    }

    var address = AudioObjectPropertyAddress(
        mSelector: selector,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )

    let systemObject = AudioObjectID(kAudioObjectSystemObject)
    return audioGetScalarProperty(objectID: systemObject, address: &address, as: AudioObjectID.self)
}

func nominalSampleRate(for deviceID: AudioObjectID) -> Double? {
    var address = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyNominalSampleRate,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )

    return audioGetScalarProperty(objectID: deviceID, address: &address, as: Double.self)
}

func osStatusMessage(_ status: OSStatus) -> String {
    "OSStatus \(status)"
}
