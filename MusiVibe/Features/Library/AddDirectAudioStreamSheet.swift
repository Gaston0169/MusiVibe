import SwiftUI

/// Accessible modal sheet allowing the user to save a validated public HTTPS direct audio stream
/// (MP3, M4A, WAV, AAC, FLAC, HLS) into the local library for native background and Lock Screen playback.
struct AddDirectAudioStreamSheet: View {
    @Bindable var viewModel: LibraryViewModel

    @Environment(\.dismiss) private var dismiss
    @State private var titleText: String = ""
    @State private var artistText: String = ""
    @State private var urlText: String = ""
    @State private var inlineErrorKey: String?

    private var canSubmit: Bool {
        !titleText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !urlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                if let inlineErrorKey {
                    Section {
                        LibraryErrorBannerRow(
                            errorKey: inlineErrorKey,
                            onDismiss: { self.inlineErrorKey = nil }
                        )
                    }
                }

                Section {
                    TextField(
                        LocalizedStringKey("library.direct_stream.title_placeholder"),
                        text: $titleText
                    )
                    .font(AppTypography.rowBody)
                    .submitLabel(.next)

                    TextField(
                        LocalizedStringKey("library.direct_stream.artist_placeholder"),
                        text: $artistText
                    )
                    .font(AppTypography.rowBody)
                    .submitLabel(.next)

                    TextField(
                        LocalizedStringKey("library.direct_stream.url_placeholder"),
                        text: $urlText
                    )
                    .font(AppTypography.rowBody)
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit {
                        submit()
                    }
                } footer: {
                    Text(LocalizedStringKey("library.direct_stream.footer"))
                        .font(AppTypography.rowSubtitle)
                        .foregroundStyle(AppColors.labelSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .navigationTitle(LocalizedStringKey("library.direct_stream.sheet_title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(LocalizedStringKey("action.cancel")) {
                        dismiss()
                    }
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button(LocalizedStringKey("action.add")) {
                        submit()
                    }
                    .disabled(!canSubmit)
                }
            }
            .onChange(of: titleText) { _, _ in
                inlineErrorKey = nil
            }
            .onChange(of: urlText) { _, _ in
                inlineErrorKey = nil
            }
        }
    }

    private func submit() {
        let created = viewModel.addDirectAudioStream(
            title: titleText,
            artistName: artistText,
            urlString: urlText
        )
        if created != nil {
            dismiss()
        } else {
            inlineErrorKey = viewModel.errorMessageKey ?? "library.direct_stream.error.invalid_url"
            viewModel.dismissError()
        }
    }
}
