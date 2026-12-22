import ServiceManagement
import SwiftUI

struct LoginToggle: View {
    @State private var isOn = SMAppService.mainApp.status == .enabled

    var body: some View {
        Toggle("Open at login", isOn: $isOn)
            .onChange(of: isOn) { _, isOn in
                do {
                    try isOn ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
                } catch {
                    self.isOn = SMAppService.mainApp.status == .enabled
                    NSApp.presentError(error)
                }
            }
    }
}
