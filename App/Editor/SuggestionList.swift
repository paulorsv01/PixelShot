import PixelKit
import SwiftUI

/// What could be covered, in the sidebar of the editor. Each row shows where it is and decides whether it is covered with
/// the rest.
struct SuggestionList: View {
    let model: EditorModel
    let privacy: PrivacyReview

    private var suggestions: [PrivacyReview.Suggestion] { model.suggestions }
    private var chosen: [PrivacyReview.Suggestion] { suggestions.filter(\.isChosen) }

    var body: some View {
        Section("Private Data") {
            if privacy.assistant != .unsupported { modes }
            status
            if !chosen.isEmpty {
                Button { model.cover(chosen) } label: {
                    Text("Cover \(chosen.count)").frame(maxWidth: .infinity)
                }
                .buttonStyle(MainActionStyle())
                .controlSize(.large)
                .help("Cover what is checked (Return)")
            }
            // Under the button, which stays in place while more is found.
            ForEach(suggestions) { suggestion in
                SuggestionRow(suggestion: suggestion) { privacy.toggle(suggestion.id) }
                    .onHover { isInside in
                        if isInside { privacy.hoveredID = suggestion.id } else if privacy.hoveredID == suggestion.id { privacy.hoveredID = nil }
                    }
            }
        }
        .selectionDisabled()
    }

    private var modes: some View {
        Picker("Look for", selection: .init(get: { privacy.mode }, set: privacy.select)) {
            Text("Basic").tag(Preferences.PrivacyMode.basic)
            Text("Smart").tag(Preferences.PrivacyMode.smart)
        }
        .pickerStyle(.segmented)
        .tint(Color.quietSelection)
        .labelsHidden()
        .help("Basic finds what has a shape of its own, such as e-mails and keys. Smart also asks Apple Intelligence, on this Mac.")
    }

    @ViewBuilder private var status: some View {
        switch privacy.progress {
        case .notStarted: EmptyView()
        case .reading: working("Reading the picture…")
        case .thinking: working("Apple Intelligence is looking…")
        case .failed: note("The picture couldn't be read. Look for private data yourself.")
        case .done:
            if privacy.mode == .smart, privacy.assistant != .ready, privacy.assistant != .unsupported { assistantNote }
            if privacy.unreadLines > 0 { note("Apple Intelligence didn't look at \(privacy.unreadLines) lines. Read those yourself.") }
            if suggestions.isEmpty {
                note(privacy.suggestions.isEmpty ? "Nothing found. Look at it yourself before you share it." : "Everything found is covered.")
            }
        }
    }

    /// The basic rules already did their part, so this is an offer and not an error.
    private var assistantNote: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            note(privacy.assistant == .preparing
                ? "macOS is still getting Apple Intelligence ready. Until then, only the basic rules apply."
                : "Turn on Apple Intelligence to also find names, amounts and messages. It runs on this Mac.")
            Button("Open System Settings") { SystemSettings.appleIntelligence.open() }.controlSize(.small)
        }
        .padding(.bottom, Space.xs)
    }

    private func note(_ text: LocalizedStringKey) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary).lineLimit(nil).fixedSize(horizontal: false, vertical: true)
    }

    private func working(_ text: LocalizedStringKey) -> some View {
        HStack(spacing: Space.s) {
            ProgressView().controlSize(.small)
            Text(text).font(.callout).foregroundStyle(.secondary)
        }
    }
}

private struct SuggestionRow: View {
    let suggestion: PrivacyReview.Suggestion
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: Space.s) {
                Image(systemName: suggestion.item.kind.symbol).foregroundStyle(.secondary).frame(width: 18)
                Text(verbatim: suggestion.item.text).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                Image(systemName: suggestion.isChosen ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(suggestion.isChosen ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(Text("\(Text(suggestion.item.kind.title)): \(suggestion.item.text)"))
        .accessibilityLabel(Text("\(Text(suggestion.item.kind.title)): \(suggestion.item.text)"))
        .accessibilityAddTraits(suggestion.isChosen ? .isSelected : [])
    }
}

private extension PrivateData.Kind {
    var symbol: String {
        switch self {
        case .secret: "key"
        case .email: "at"
        case .phone: "phone"
        case .address: "house"
        case .payment: "creditcard"
        case .document: "person.text.rectangle"
        case .network: "network"
        case .code: "qrcode"
        case .person: "person"
        case .other: "eye.slash"
        }
    }

    var title: LocalizedStringResource {
        switch self {
        case .secret: "Password or key"
        case .email: "E-mail"
        case .phone: "Phone number"
        case .address: "Address"
        case .payment: "Card or account"
        case .document: "Document number"
        case .network: "Network address"
        case .code: "Code"
        case .person: "Name"
        case .other: "Private"
        }
    }
}
