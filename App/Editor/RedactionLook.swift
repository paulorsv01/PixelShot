import PixelKit
import SwiftUI

/// How a redaction hides what is under it.
struct RedactionLookPicker: View {
    @Binding var look: Layer.RedactionLook
    var looks = Layer.RedactionLook.allCases

    var body: some View {
        Picker("Look", selection: $look) {
            ForEach(looks, id: \.self) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
        .tint(Color.quietSelection)
        .labelsHidden()
        .help("None of them leaves anything of what is covered. The blocks are made up, and erasing only looks at what is around.")
    }
}

private extension Layer.RedactionLook {
    var title: LocalizedStringResource {
        switch self {
        case .pixelated: "Pixels"
        case .solid: "Solid"
        case .erased: "Erased"
        }
    }
}
