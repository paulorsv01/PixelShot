import AVFoundation

/// A microphone or a camera that can go into a recording.
struct InputDevice: Identifiable, Hashable {
    enum Kind {
        case microphone, camera

        fileprivate var mediaType: AVMediaType { self == .microphone ? .audio : .video }
        fileprivate var deviceTypes: [AVCaptureDevice.DeviceType] {
            self == .microphone ? [.microphone, .external] : [.builtInWideAngleCamera, .external]
        }
    }

    let id: String
    let name: String

    /// Connected ones, which doesn't need any permission.
    static func connected(_ kind: Kind) -> [InputDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: kind.deviceTypes, mediaType: kind.mediaType, position: .unspecified)
            .devices.map { InputDevice(id: $0.uniqueID, name: $0.localizedName) }
    }

    /// The one macOS prefers, which for microphones is the one chosen in System Settings.
    static func standard(_ kind: Kind) -> InputDevice? {
        let devices = connected(kind)
        let preferred = AVCaptureDevice.default(for: kind.mediaType)
        return devices.first { $0.id == preferred?.uniqueID } ?? devices.first
    }

    /// Asks the user the first time.
    static func isAllowed(_ kind: Kind) async -> Bool { await AVCaptureDevice.requestAccess(for: kind.mediaType) }
}
