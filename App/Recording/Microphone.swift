import AVFoundation

struct Microphone: Identifiable {
    let id: String
    let name: String

    enum Access {
        case allowed, denied
    }

    /// Connected ones, which doesn't need any permission.
    static var connected: [Microphone] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified)
            .devices.map { Microphone(id: $0.uniqueID, name: $0.localizedName) }
    }

    /// Asks the user the first time.
    static func access() async -> Access { await AVCaptureDevice.requestAccess(for: .audio) ? .allowed : .denied }
}
