import PhotosUI
import SwiftUI

/// Where a place editor writes a place's description and sets its photo.
///
/// Only shown to accounts in `place_editors`; the database checks again on
/// every write, so the button being visible is not what grants the right.
struct PlaceEditorSheet: View {
    let place: PlaceDetails
    /// Called after something was saved, so the screen behind can reload.
    var onSaved: () -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var text: String
    private let originalText: String

    @State private var newPhoto: UIImage?
    @State private var newPhotoData: Data?
    @State private var photoItem: PhotosPickerItem?
    @State private var showLibrary = false
    @State private var showCamera = false

    @State private var isSaving = false
    @State private var errorMessage: String?

    init(place: PlaceDetails, onSaved: @escaping () -> Void) {
        self.place = place
        self.onSaved = onSaved
        // Prefilled only with our own text. Wikipedia's is licensed CC BY-SA:
        // editing it and dropping the credit would not be ours to do.
        let ours = place.isEditorialSummary ? (place.summary ?? "") : ""
        _text = State(initialValue: ours)
        originalText = ours
    }

    private var textChanged: Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            != originalText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var hasChanges: Bool { textChanged || newPhotoData != nil }

    var body: some View {
        NavigationStack {
            Form {
                photoSection
                descriptionSection
                if !place.isEditorialSummary, let wiki = place.summary {
                    Section("Current text (Wikipedia)") {
                        Text(wiki)
                            .font(.footnote)
                            .foregroundColor(.secondary)
                    }
                }
            }
            .navigationTitle(place.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSaving {
                        ProgressView()
                    } else {
                        Button("Save") { Task { await save() } }
                            .bold()
                            .disabled(!hasChanges)
                    }
                }
            }
            .photosPicker(isPresented: $showLibrary, selection: $photoItem, matching: .images)
            .fullScreenCover(isPresented: $showCamera) {
                CameraPicker { data in use(data) }
                    .ignoresSafeArea()
            }
            .onChange(of: photoItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self) { use(data) }
                    photoItem = nil
                }
            }
            .alert("Couldn't save",
                   isPresented: Binding(get: { errorMessage != nil },
                                        set: { _ in errorMessage = nil })) {
                Button("OK", role: .cancel) { }
            } message: {
                Text(errorMessage ?? "")
            }
            .interactiveDismissDisabled(hasChanges || isSaving)
        }
    }

    // MARK: - Sections

    private var photoSection: some View {
        Section {
            HStack(spacing: 12) {
                Group {
                    if let newPhoto {
                        Image(uiImage: newPhoto).resizable().scaledToFill()
                    } else {
                        PlaceThumbnail(url: place.photoURL, category: place.category)
                    }
                }
                .frame(width: 84, height: 84)
                .clipShape(RoundedRectangle(cornerRadius: 12))

                VStack(alignment: .leading, spacing: 6) {
                    if Camera.isAvailable {
                        Menu(place.photoURL == nil && newPhoto == nil ? "Add photo" : "Replace photo") {
                            Button {
                                presentAfterMenu { showCamera = true }
                            } label: {
                                Label("Take a photo", systemImage: "camera")
                            }
                            Button {
                                presentAfterMenu { showLibrary = true }
                            } label: {
                                Label("Choose from library", systemImage: "photo.on.rectangle")
                            }
                        }
                    } else {
                        Button(place.photoURL == nil && newPhoto == nil ? "Add photo" : "Replace photo") {
                            showLibrary = true
                        }
                    }
                    if newPhoto != nil {
                        Text("New photo — saved when you tap Save")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
        } header: {
            Text("Photo")
        } footer: {
            Text("Use only photos you took yourself or have the right to publish.")
        }
    }

    private var descriptionSection: some View {
        Section {
            TextEditor(text: $text)
                .frame(minHeight: 180)
        } header: {
            Text("Description")
        } footer: {
            Text(place.isEditorialSummary
                 ? "Shown on the place and read by the audio guide. Clear it to show the Wikipedia text again."
                 : "Write what this place is and why to go. It replaces the Wikipedia text and becomes what the audio guide reads.")
        }
    }

    // MARK: - Actions

    private func use(_ data: Data) {
        let image = UIImage(data: data)
        newPhoto = image
        // Same downscale as route covers: a 12-megapixel photo helps nobody.
        newPhotoData = image?.jpegForUpload() ?? data
    }

    /// Opens the picker once the menu has closed — presenting while it is still
    /// animating away gets dropped (see RouteEditorView).
    private func presentAfterMenu(_ show: @escaping () -> Void) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            show()
        }
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        do {
            if let newPhotoData {
                try await PlacesService.shared.setPhoto(placeID: place.id, jpeg: newPhotoData)
            }
            if textChanged {
                try await PlacesService.shared.setEditorialSummary(placeID: place.id, text: text)
            }
            Analytics.track(.placeEdited, [
                "place_id": place.id,
                "photo_changed": newPhotoData != nil,
                "text_changed": textChanged,
                "text_length": text.trimmingCharacters(in: .whitespacesAndNewlines).count
            ])
            onSaved()
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
