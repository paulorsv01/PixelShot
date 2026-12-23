import SwiftUI

/// How a redaction hides what is under it.
struct RedactionLook: View {
    @Binding var isSolid: Bool

    var body: some View {
        Picker("Look", selection: $isSolid) {
            Text("Pixelated").tag(false)
            Text("Solid").tag(true)
        }
        .pickerStyle(.segmented)
        .tint(Color.quietSelection)
        .labelsHidden()
        .help("Both leave nothing of what they cover. The blocks are made up.")
    }
}
