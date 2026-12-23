import AppKit
import AVFoundation
import SwiftUI

/// What macOS only gives to an app after people agree. It is asked for when its option is turned on, because once the recording
/// is about to start the answer comes too late.
enum RecordingAccess {
    case microphone, camera, keys

    enum Answer {
        case granted, refused
        /// On the way to the System Settings, where it can be turned on.
        case openedSettings
        case goesOnWithout
    }

    var isGranted: Bool { status == .authorized }

    private var status: AVAuthorizationStatus {
        switch self {
        case .microphone: AVCaptureDevice.authorizationStatus(for: .audio)
        case .camera: AVCaptureDevice.authorizationStatus(for: .video)
        // Nothing answers this one on the spot. The app has to be turned on in a list.
        case .keys: KeyMonitor.isAllowed ? .authorized : .denied
        }
    }

    /// Whether its option can be on. Also when it still has to be allowed in the System Settings, since that is why they were opened.
    static func allows(_ access: RecordingAccess) async -> Bool { await access.ask() != .refused }

    /// Lets macOS ask the first time. After that only the System Settings can change the answer, so it says where.
    func ask(offeringToGoOn: Bool = false) async -> Answer {
        if status == .notDetermined {
            let isGranted = await AVCaptureDevice.requestAccess(for: self == .microphone ? .audio : .video)
            if isGranted || !offeringToGoOn { return isGranted ? .granted : .refused }
        }
        return isGranted ? .granted : explain(offeringToGoOn: offeringToGoOn)
    }

    private func explain(offeringToGoOn: Bool) -> Answer {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = String(localized: title)
        alert.informativeText = String(localized: way)
        alert.addButton(withTitle: String(localized: "Open System Settings"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        if offeringToGoOn { alert.addButton(withTitle: String(localized: goingOn)) }
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            openSettings()
            return .openedSettings
        case .alertThirdButtonReturn: return .goesOnWithout
        default: return .refused
        }
    }

    private var title: LocalizedStringResource {
        switch self {
        case .microphone: "PixelShot can't use the microphone"
        case .camera: "PixelShot can't use the camera"
        case .keys: "PixelShot can't see which keys you press"
        }
    }

    private var way: LocalizedStringResource {
        switch self {
        case .microphone: "Allow it in System Settings, Privacy & Security, Microphone, or record without it."
        case .camera: "Allow it in System Settings, Privacy & Security, Camera, or record without it."
        case .keys:
            "Allow it in System Settings, Privacy & Security, Input Monitoring. It only looks while it records, and nothing leaves this Mac."
        }
    }

    private var goingOn: LocalizedStringResource {
        switch self {
        case .microphone: "Record Without It"
        case .camera: "Record Without the Camera"
        case .keys: "Record Without Them"
        }
    }

    private func openSettings() {
        switch self {
        case .microphone: SystemSettings.microphone.open()
        case .camera: SystemSettings.camera.open()
        case .keys:
            // Puts the app in the list, where it only has to be turned on.
            CGRequestListenEventAccess()
            SystemSettings.inputMonitoring.open()
        }
    }
}

extension RecordingOptions {
    /// What these options need from macOS.
    var accesses: [RecordingAccess] {
        [microphoneID == nil ? nil : .microphone, cameraID == nil ? nil : .camera, shownKeys == nil ? nil : .keys].compactMap(\.self)
    }

    mutating func turnOff(_ access: RecordingAccess) {
        switch access {
        case .microphone: microphoneID = nil
        case .camera: cameraID = nil
        case .keys: shownKeys = nil
        }
    }
}

extension Binding {
    /// Only turns on once macOS agreed to what it takes. Turning it off needs nobody.
    func asking<Wrapped: Sendable>(
        for access: RecordingAccess, with ask: @escaping @MainActor (RecordingAccess) async -> Bool = RecordingAccess.allows
    ) -> Binding where Value == Wrapped? {
        Binding(get: { wrappedValue }, set: { value in
            guard value != nil, wrappedValue == nil else { return wrappedValue = value }
            Task { if await ask(access) { wrappedValue = value } }
        })
    }
}
