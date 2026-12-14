import PhotosUI
import SDWebImageSwiftUI
import SwiftUI

/// Where an editor writes a tip: title, cover, pages — each page with its own
/// picture, text and the places it sends the reader to.
///
/// Only reachable for accounts in `place_editors`; the database checks again
/// on save.
struct TipEditorView: View {
    /// Called after a save or a delete, so the list behind can reload.
    var onChanged: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var draft: TipDraft
    private let isNew: Bool

    @State private var coverItem: PhotosPickerItem?
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var confirmDelete = false

    init(tip: Tip? = nil, onChanged: @escaping () -> Void) {
        self.onChanged = onChanged
        isNew = tip == nil
        var draft = tip.map(TipDraft.init(tip:)) ?? TipDraft()
        if draft.pages.isEmpty { draft.pages = [TipPageDraft()] }
        _draft = State(initialValue: draft)
    }

    private var canSave: Bool {
        !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isSaving
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Title", text: $draft.title)
                    Toggle("Published", isOn: $draft.isPublished)
                } footer: {
                    Text(draft.isPublished
                         ? "Everyone sees it in the Tips tab."
                         : "Draft: only editors can see it.")
                }

                Section("Cover") {
                    HStack(spacing: 12) {
                        TipImagePreview(url: draft.bannerURL, data: draft.bannerData)
                            .frame(width: 120, height: 72)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        PhotosPicker(selection: $coverItem, matching: .images) {
                            Text(draft.bannerURL == nil && draft.bannerData == nil ? "Choose cover" : "Replace cover")
                        }
                    }
                }

                Section {
                    ForEach($draft.pages) { $page in
                        NavigationLink {
                            TipPageEditor(page: $page)
                        } label: {
                            pageRow(page)
                        }
                    }
                    .onMove { draft.pages.move(fromOffsets: $0, toOffset: $1) }
                    .onDelete { draft.pages.remove(atOffsets: $0) }

                    Button {
                        draft.pages.append(TipPageDraft())
                    } label: {
                        Label("Add page", systemImage: "plus")
                    }
                } header: {
                    HStack {
                        Text("Pages")
                        Spacer()
                        if draft.pages.count > 1 { EditButton().font(.caption) }
                    }
                } footer: {
                    Text("Readers swipe through pages in this order. Empty pages are skipped.")
                }

                if !isNew {
                    Section {
                        Button("Delete tip", role: .destructive) { confirmDelete = true }
                    }
                }
            }
            .navigationTitle(isNew ? "New tip" : "Edit tip")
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
                            .disabled(!canSave)
                    }
                }
            }
            .onChange(of: coverItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self) {
                        draft.bannerData = UIImage(data: data)?.jpegForUpload() ?? data
                    }
                    coverItem = nil
                }
            }
            .confirmationDialog("Delete this tip?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) { Task { await delete() } }
                Button("Cancel", role: .cancel) { }
            } message: {
                Text("It disappears from the Tips tab for everyone. This cannot be undone.")
            }
            .alert("Couldn't save",
                   isPresented: Binding(get: { errorMessage != nil }, set: { _ in errorMessage = nil })) {
                Button("OK", role: .cancel) { }
            } message: { Text(errorMessage ?? "") }
            .interactiveDismissDisabled(isSaving)
        }
    }

    private func pageRow(_ page: TipPageDraft) -> some View {
        let number = (draft.pages.firstIndex { $0.id == page.id } ?? 0) + 1
        let title = page.header.trimmingCharacters(in: .whitespacesAndNewlines)
        return HStack(spacing: 12) {
            TipImagePreview(url: page.imageURL, data: page.imageData)
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 2) {
                Text("\(number). \(title.isEmpty ? "Untitled page" : title)")
                    .lineLimit(1)
                Text(page.places.isEmpty ? "No places" : "\(page.places.count) place\(page.places.count == 1 ? "" : "s")")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
    }

    private func save() async {
        let filled = draft.pages.filter { !$0.isEmpty }
        if draft.isPublished && filled.isEmpty {
            errorMessage = "A published tip needs at least one page with something on it."
            return
        }
        isSaving = true
        defer { isSaving = false }
        do {
            let id = try await TipEditorService().save(draft)
            Analytics.track(.tipSaved, [
                "tip_id": id,
                "is_new": isNew,
                "is_published": draft.isPublished,
                "page_count": filled.count,
                "place_count": Set(filled.flatMap { $0.places.map(\.id) }).count
            ])
            onChanged()
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func delete() async {
        guard let id = draft.id else { return }
        isSaving = true
        defer { isSaving = false }
        do {
            try await TipEditorService().delete(tipID: id)
            Analytics.track(.tipDeleted, ["tip_id": id])
            onChanged()
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Page editor

private struct TipPageEditor: View {
    @Binding var page: TipPageDraft

    @State private var imageItem: PhotosPickerItem?
    @State private var showPlacePicker = false

    var body: some View {
        Form {
            Section("Picture") {
                HStack(spacing: 12) {
                    TipImagePreview(url: page.imageURL, data: page.imageData)
                        .frame(width: 120, height: 90)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    VStack(alignment: .leading, spacing: 8) {
                        PhotosPicker(selection: $imageItem, matching: .images) {
                            Text(page.imageURL == nil && page.imageData == nil ? "Choose picture" : "Replace picture")
                        }
                        if page.imageURL != nil || page.imageData != nil {
                            Button("Remove", role: .destructive) {
                                page.imageURL = nil
                                page.imageData = nil
                            }
                            .font(.subheadline)
                        }
                    }
                }
            }

            Section("Text") {
                TextField("Header", text: $page.header)
                    .font(.headline)
                TextEditor(text: $page.body)
                    .frame(minHeight: 160)
                TextField("Footer (optional)", text: $page.footer)
                    .font(.footnote)
            }

            Section {
                ForEach(page.places) { place in
                    HStack(spacing: 10) {
                        Image(systemName: place.category.icon)
                            .foregroundColor(.secondary)
                            .frame(width: 22)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(place.name).lineLimit(1)
                            if let address = place.address, !address.isEmpty {
                                Text(address).font(.caption).foregroundColor(.secondary).lineLimit(1)
                            }
                        }
                    }
                }
                .onMove { page.places.move(fromOffsets: $0, toOffset: $1) }
                .onDelete { page.places.remove(atOffsets: $0) }

                Button {
                    showPlacePicker = true
                } label: {
                    Label("Add places", systemImage: "mappin.and.ellipse")
                }
            } header: {
                Text("Places on this page")
            } footer: {
                Text("Shown under the text, so the reader can open each place or build a route from the whole tip.")
            }
        }
        .navigationTitle(page.header.isEmpty ? "Page" : page.header)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if page.places.count > 1 {
                ToolbarItem(placement: .topBarTrailing) { EditButton() }
            }
        }
        .onChange(of: imageItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    page.imageData = UIImage(data: data)?.jpegForUpload() ?? data
                }
                imageItem = nil
            }
        }
        // The same picker as for route stops: categories, search, map.
        .sheet(isPresented: $showPlacePicker) {
            PlacePickerView(alreadyAdded: Set(page.places.map(\.id))) { place in
                if let index = page.places.firstIndex(where: { $0.id == place.id }) {
                    page.places.remove(at: index)
                } else {
                    page.places.append(place)
                }
            }
        }
    }
}

// MARK: - Image preview

/// A picked-but-not-uploaded image wins over the stored URL.
private struct TipImagePreview: View {
    let url: String?
    let data: Data?

    var body: some View {
        Group {
            if let data, let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFill()
            } else if let url, let parsed = URL(string: url) {
                WebImage(url: parsed) { $0.resizable().scaledToFill() }
                    placeholder: { Color(.systemGray5) }
            } else {
                Color(.systemGray5)
                    .overlay(Image(systemName: "photo").foregroundColor(.secondary))
            }
        }
    }
}
