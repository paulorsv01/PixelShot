import PixelKit
import SwiftUI

/// What can be done with a picture that was put on the capture.
struct PictureSection: View {
    let model: EditorModel
    @State private var isWorking = false
    @State private var foundNothing = false

    var body: some View {
        Section("Picture") {
            Button { removeBackground() } label: {
                HStack {
                    Text("Remove Background")
                    Spacer()
                    if isWorking { ProgressView().controlSize(.small) }
                }
            }
            .disabled(isWorking)
            if foundNothing {
                Text("Nothing stands out from its background.")
                    .font(.itemDetail).foregroundStyle(.secondary)
                    .lineLimit(3).fixedSize(horizontal: false, vertical: true)
            }
        }
        .selectionDisabled()
        .onChange(of: model.selected?.id) { foundNothing = false }
    }

    private func removeBackground() {
        isWorking = true
        Task {
            defer { isWorking = false }
            do { foundNothing = try await !model.removeBackground() } catch { NSApp.presentError(error) }
        }
    }
}
