import PixelKit
import SwiftUI

/// Writes down what is said in a recording, and lets people correct it.
struct CaptionSection: View {
    @Bindable var session: MovieSession
    @State private var languages: [Locale] = []
    @FocusState private var isWriting: Bool

    var body: some View {
        Section("Captions") {
            if session.edit.look.captions.isEmpty { start } else { captions }
        }
        .selectionDisabled()
        .task { await loadLanguages() }
    }

    @ViewBuilder private var start: some View {
        if session.hasSound, !languages.isEmpty {
            Picker("Language", selection: $session.captionLanguage) {
                ForEach(languages, id: \.identifier) { Text(verbatim: Self.name($0)).tag($0.identifier(.bcp47)) }
            }
            Button { session.writeCaptions() } label: {
                HStack {
                    Text("Write What Is Said")
                    Spacer()
                    if session.isListening { ProgressView().controlSize(.small) }
                }
            }
            .disabled(session.isListening)
            .help("All of it happens on this Mac. The first time, macOS may have to download the language")
            if session.heardNothing { caption("Nobody could be understood in this language.") }
        }
        Button("Add a Caption Here") { session.addCaption() }
    }

    @ViewBuilder private var captions: some View {
        if let caption = session.caption {
            TextField("Caption", text: .init(get: { caption.text }, set: session.previewCaption), axis: .vertical)
                .labelsHidden()
                .lineLimit(2 ... 5)
                .textFieldStyle(.roundedBorder)
                .focused($isWriting)
                .onSubmit { isWriting = false }
                .onChange(of: isWriting) { _, isWriting in if !isWriting { session.endDrag() } }
                .id(caption.id)
        } else {
            Button("Add a Caption Here") { session.addCaption() }.disabled(!session.canAddCaption)
        }
        Toggle("Show in the Movie", isOn: .init(get: { session.edit.look.showsCaptions }, set: session.setShowsCaptions))
        if session.edit.look.showsCaptions {
            Picker("Position", selection: .init(get: { session.edit.look.hasCaptionsOnTop }, set: session.setCaptionsOnTop)) {
                Text("Bottom").tag(false)
                Text("Top").tag(true)
            }
        }
        HStack {
            Button("Cut the Pauses") { session.cutPauses() }
                .disabled(!session.edit.hasPauses)
                .help("Takes out the silence between two captions")
            Spacer()
            Menu("More", systemImage: "ellipsis") {
                Button("Save as Subtitles…", systemImage: "square.and.arrow.down") { session.saveSubtitles() }
                Divider()
                Button("Delete Caption", systemImage: "trash") { session.removeCaption() }.disabled(session.caption == nil)
                Button("Delete All Captions", role: .destructive) { session.removeCaptions() }
            }
            .labelStyle(.iconOnly)
            .menuIndicator(.hidden)
            .fixedSize()
        }
    }

    private func caption(_ text: LocalizedStringKey) -> some View {
        Text(text).font(.itemDetail).foregroundStyle(.secondary).lineLimit(3).fixedSize(horizontal: false, vertical: true)
    }

    private static func name(_ language: Locale) -> String {
        (Locale.current.localizedString(forIdentifier: language.identifier) ?? language.identifier).localizedCapitalized
    }

    private func loadLanguages() async {
        guard SpeechReader.isAvailable else { return }
        languages = await SpeechReader.languages().sorted { Self.name($0).localizedStandardCompare(Self.name($1)) == .orderedAscending }
        guard !languages.contains(where: { $0.identifier(.bcp47) == session.captionLanguage }) else { return }
        // A Mac can speak the language of one country and count the money of another. Then it is the one most people speak.
        let code = Locale(identifier: session.captionLanguage).language.languageCode
        let region = code.flatMap { Locale(identifier: Locale.Language(identifier: $0.identifier).maximalIdentifier).region }
        let spoken = languages.filter { $0.language.languageCode == code }
        (spoken.first { $0.region == region } ?? spoken.first ?? languages.first).map { session.captionLanguage = $0.identifier(.bcp47) }
    }
}
