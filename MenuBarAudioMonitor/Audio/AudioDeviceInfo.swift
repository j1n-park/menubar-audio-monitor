import CoreAudio

struct AudioDeviceInfo: Identifiable, Hashable {
    let id: AudioObjectID
    let name: String
}
