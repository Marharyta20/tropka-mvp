import PhotosUI
import SDWebImageSwiftUI
import SwiftUI

// MARK: - Mode

enum RouteEditorMode: Equatable {
    case create
    case edit(routeID: String)

    var isEdit: Bool {
        if case .edit = self { return true }
        return false
    }

    var routeID: String? {
        if case let .edit(id) = self { return id }
        return nil
    }
}

// MARK: - RouteEditorView

/// Build a route out of curated places, with a per-stop time estimate and note.
struct RouteEditorView: View {

    let mode: RouteEditorMode
    /// Filled in when the route is started from somewhere that already knows what
    /// it is about — a tip, for instance. Declared before `onSaved` so existing
    /// trailing-closure call sites keep binding to it.
    var prefillTitle: String?
    var prefillDescription: String?
    /// Stops to start a new route with — today, the places in a tip. Passed in
    /// rather than read from a shared pile: places collected by "Add to route"
    /// now go straight into a real draft route, so there is no pile left to read.
    var prefillStops: [DraftStop] = []
    /// Called after a successful save so the caller can refresh its list.
    var onSaved: (() -> Void)?

    @Environment(\.dismiss) private var dismiss

    @State private var title = ""
    @State private var routeDescription = ""
    @State private var status: RouteStatus = .draft
    @State private var tags: [String] = []
    @State private var newTag = ""
    @State private var knownTags: [String] = RouteTags.suggested
    @State private var stops: [DraftStop] = []

    @State private var thumbnailImage: UIImage?
    @State private var thumbnailURL: URL?
    @State private var photoItem: PhotosPickerItem?
    @State private var showCamera = false
    @State private var showLibrary = false
    @State private var askDraftOrPublish = false

    @State private var showPicker = false
    @State private var editingStop: DraftStop?

    @State private var isLoading = false
    @State private var isUploading = false
    @State private var isSaving = false
    @State private var errorMessage: String?

    private var totalMinutes: Int { stops.reduce(0) { $0 + max(0, $1.timeSpent) } }
    private var canSave: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !stops.isEmpty
            && !isSaving
            && !isUploading
    }

    var body: some View {
        Form {
            detailsSection
            visibilitySection
            coverSection
            stopsSection
        }
        .navigationTitle(mode.isEdit ? "Edit route" : "New route")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if isSaving {
                    ProgressView()
                } else {
                    Button("Save") {
                        if status == .draft {
                            askDraftOrPublish = true
                        } else {
                            Task { await save() }
                        }
                    }
                    .bold()
                    .disabled(!canSave)
                    // Draft is the default, so a finished route used to be saved
                    // as a draft without anyone deciding that — and then nobody
                    // could find it. Saving a draft now asks.
                    .confirmationDialog("Save as a draft?",
                                        isPresented: $askDraftOrPublish,
                                        titleVisibility: .visible) {
                        Button("Publish") {
                            status = .public
                            Task { await save() }
                        }
                        Button("Save as private") {
                            status = .private
                            Task { await save() }
                        }
                        Button("Keep as draft") {
                            Task { await save() }
                        }
                        Button("Cancel", role: .cancel) { }
                    } message: {
                        Text("Only you can see a draft. Publish it to show it in Explore, or keep it private when it's finished but just for you.")
                    }
                }
            }
            ToolbarItem(placement: .topBarLeading) {
                if !stops.isEmpty { EditButton() }
            }
        }
        .overlay {
            if isLoading {
                ProgressView().controlSize(.large)
            }
        }
        // On the Form, not on the Cover section: a Form row is a list cell that
        // SwiftUI rebuilds freely, and a presentation hung on it can be torn
        // down mid-flight.
        .photosPicker(isPresented: $showLibrary, selection: $photoItem, matching: .images)
        .fullScreenCover(isPresented: $showCamera) {
            CameraPicker { data in
                Task { await upload(data) }
            }
            .ignoresSafeArea()
        }
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task { await upload(item) }
        }
        .sheet(isPresented: $showPicker) {
            PlacePickerView(alreadyAdded: Set(stops.map(\.placeID))) { place in
                toggle(place)
            }
        }
        .sheet(item: $editingStop) { stop in
            StopDetailEditor(stop: stop) { updated in
                if let idx = stops.firstIndex(where: { $0.id == updated.id }) {
                    stops[idx] = updated
                }
            }
        }
        .alert("Something went wrong",
               isPresented: Binding(get: { errorMessage != nil },
                                    set: { _ in errorMessage = nil })) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(errorMessage ?? "")
        }
        .task { await load() }
        .task { knownTags = await RouteTags.loadKnown() }
        .trackScreen("RouteEditor", ["mode": mode.isEdit ? "edit" : "create"])
    }

    // MARK: - Sections

    private var detailsSection: some View {
        Section {
            TextField("Title", text: $title)

            VStack(alignment: .leading, spacing: 4) {
                Text("Description")
                    .font(.caption)
                    .foregroundColor(.secondary)
                TextEditor(text: $routeDescription)
                    .frame(minHeight: 110)
            }

            HStack {
                TextField("Add tag", text: $newTag)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit { addTag(newTag) }
                Button("Add") { addTag(newTag) }
                    .disabled(newTag.trimmingCharacters(in: .whitespaces).isEmpty)
            }

            if !tagSuggestions.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(tagSuggestions, id: \.self) { tag in
                            Button { addTag(tag) } label: {
                                Label(tag, systemImage: "plus")
                                    .font(.caption)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .overlay(Capsule().strokeBorder(Color(.systemGray4), lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }

            if !tags.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(tags, id: \.self) { tag in
                            HStack(spacing: 6) {
                                Text(tag).font(.caption)
                                Button {
                                    tags.removeAll { $0 == tag }
                                } label: {
                                    Image(systemName: "xmark.circle.fill").font(.caption)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color(.systemGray6))
                            .clipShape(Capsule())
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        } header: {
            Text("Route")
        } footer: {
            Text("The description sits behind the About button on the route screen, "
                 + "so it can be as long as it needs to be.")
        }
    }

    private var visibilitySection: some View {
        Section {
            Picker("Visibility", selection: $status) {
                ForEach(RouteStatus.allCases) { option in
                    Label(option.title, systemImage: option.icon).tag(option)
                }
            }
            .pickerStyle(.segmented)
        } header: {
            Text("Visibility")
        } footer: {
            Text(status.explanation)
        }
    }

    private var coverSection: some View {
        Section("Cover") {
            HStack(spacing: 12) {
                Group {
                    if let thumbnailImage {
                        Image(uiImage: thumbnailImage).resizable().scaledToFill()
                    } else if let thumbnailURL {
                        WebImage(url: thumbnailURL) { $0.resizable().scaledToFill() }
                            placeholder: { Color(.systemGray5) }
                    } else {
                        Color(.systemGray5)
                            .overlay(Image(systemName: "photo").foregroundColor(.secondary))
                    }
                }
                .frame(width: 72, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 10))

                VStack(alignment: .leading, spacing: 4) {
                    // A menu rather than two buttons: on the Simulator, and on the
                    // odd device without a camera, the capture option is simply
                    // absent instead of opening a black screen.
                    if Camera.isAvailable {
                        Menu(thumbnailURL == nil ? "Choose image" : "Replace image") {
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
                        Button(thumbnailURL == nil ? "Choose image" : "Replace image") {
                            showLibrary = true
                        }
                    }

                    if isUploading {
                        ProgressView("Uploading…").font(.caption)
                    }
                }
                Spacer()
            }
        }
    }

    /// Opens the library or camera once the menu has finished closing.
    ///
    /// Asked for from inside a `Menu` action, the picker was presented while the
    /// menu was still animating away, and UIKit dropped it: the first tap on
    /// "Choose from library" closed everything, the second worked. (The console
    /// says as much: "updateVisibleMenuWithBlock … while no context menu is
    /// visible".) Waiting for the dismissal fixes that.
    private func presentAfterMenu(_ show: @escaping () -> Void) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            show()
        }
    }

    private var stopsSection: some View {
        Section {
            if stops.isEmpty {
                Text("No stops yet. Add places to build the route.")
                    .foregroundColor(.secondary)
            } else {
                ForEach(Array(stops.enumerated()), id: \.element.id) { index, stop in
                    Button { editingStop = stop } label: {
                        StopRowContent(stop: stop, index: index + 1)
                    }
                    .buttonStyle(.plain)
                }
                .onMove { stops.move(fromOffsets: $0, toOffset: $1) }
                .onDelete { stops.remove(atOffsets: $0) }
            }

            Button {
                showPicker = true
            } label: {
                Label("Add stops", systemImage: "plus.circle.fill")
            }
        } header: {
            HStack {
                Text("Stops")
                Spacer()
                if !stops.isEmpty {
                    Text("\(stops.count) · \(totalMinutes.formattedDuration)")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
        } footer: {
            if !stops.isEmpty {
                Text("Tap a stop to set how long to spend there and add a note. Drag to reorder.")
            }
        }
    }

    // MARK: - Actions

    /// Suggestions not yet on the route. With nothing typed, all of them; while
    /// typing, the ones that start with it first, then the ones containing it.
    private var tagSuggestions: [String] {
        let available = knownTags.filter { known in
            !tags.contains { $0.caseInsensitiveCompare(known) == .orderedSame }
        }
        let q = RouteTags.normalized(newTag)
        guard !q.isEmpty else { return available }
        let starts = available.filter { $0.hasPrefix(q) }
        let contains = available.filter { !$0.hasPrefix(q) && $0.contains(q) }
        return Array((starts + contains).prefix(12))
    }

    private func addTag(_ value: String) {
        let t = RouteTags.normalized(value)
        guard !t.isEmpty,
              !tags.contains(where: { $0.caseInsensitiveCompare(t) == .orderedSame })
        else { return }
        tags.append(t)
        newTag = ""
    }

    private func toggle(_ place: PlacePick) {
        if let idx = stops.firstIndex(where: { $0.placeID == place.id }) {
            stops.remove(at: idx)
        } else {
            stops.append(DraftStop(placeID: place.id,
                                   name: place.name,
                                   photoURL: place.photoURL))
            Analytics.track(.routeStopAdded, ["place_id": place.id, "source": "picker"])
        }
    }

    private func load() async {
        switch mode {
        case .create:
            // Whatever the caller wants this route to start with — today, the
            // places in a tip. Places tapped on the map no longer arrive here:
            // they go into a real draft route, which opens in `.edit` mode.
            guard stops.isEmpty else { return }
            stops = prefillStops
            if title.isEmpty, let prefillTitle { title = prefillTitle }
            if routeDescription.isEmpty, let prefillDescription { routeDescription = prefillDescription }

        case let .edit(routeID):
            guard stops.isEmpty, title.isEmpty else { return }
            isLoading = true
            defer { isLoading = false }
            do {
                let loaded = try await RouteEditorService().fetchForEditing(routeID: routeID)
                title = loaded.title
                routeDescription = loaded.description ?? ""
                status = loaded.status
                tags = loaded.tags
                thumbnailURL = loaded.thumbnailURL
                stops = loaded.stops
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func upload(_ item: PhotosPickerItem) async {
        guard let data = try? await item.loadTransferable(type: Data.self) else { return }
        // Library images arrive at full resolution too, so they go through the
        // same downscale as a capture — a 12-megapixel cover helps nobody and
        // costs the author their data allowance.
        await upload(UIImage(data: data)?.jpegForUpload() ?? data)
        // Cleared so picking the same photo again still counts as a change.
        photoItem = nil
    }

    private func upload(_ data: Data) async {
        isUploading = true
        defer { isUploading = false }
        do {
            thumbnailImage = UIImage(data: data)
            thumbnailURL = try await StorageService.shared.uploadRouteThumbnail(data)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }

        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanDescription = routeDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        let service = RouteEditorService()

        do {
            var properties: [String: Any] = [
                "stops_count": stops.count,
                "total_minutes": totalMinutes,
                "tags_count": tags.count,
                "has_cover": thumbnailURL != nil,
                "has_description": !cleanDescription.isEmpty,
                "status": status.rawValue
            ]

            switch mode {
            case .create:
                let id = try await service.createRoute(title: cleanTitle,
                                                       description: cleanDescription.isEmpty ? nil : cleanDescription,
                                                       status: status,
                                                       tags: tags,
                                                       thumbnailURL: thumbnailURL,
                                                       stops: stops)
                properties["route_id"] = id
                Analytics.track(.routeCreated, properties)
                // Asked here and nowhere else. The author has just published
                // something other people can review, so "tell me when they do"
                // is an offer rather than an interruption — and iOS shows this
                // sheet exactly once in the app's lifetime, so it is worth
                // spending on the one moment it lands.
                if case .create = mode, PushService.shared.systemStatus == .notDetermined {
                    await PushService.shared.requestPermission()
                }

            case let .edit(routeID):
                try await service.updateRoute(routeID: routeID,
                                              title: cleanTitle,
                                              description: cleanDescription.isEmpty ? nil : cleanDescription,
                                              status: status,
                                              tags: tags,
                                              thumbnailURL: thumbnailURL,
                                              stops: stops)
                properties["route_id"] = routeID
                Analytics.track(.routeUpdated, properties)
            }

            // Saving may have ended the open draft — renaming it is exactly
            // what graduates it from basket to route — so the store re-checks
            // rather than assuming it is still there.
            DraftRouteStore.shared.reload()
            onSaved?()
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Stop row

private struct StopRowContent: View {
    let stop: DraftStop
    let index: Int

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(Color.blue)
                Text("\(index)").font(.caption.bold()).foregroundColor(.white)
            }
            .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 2) {
                Text(stop.name).lineLimit(1)
                Text(stop.notes.isEmpty
                     ? "≈ \(stop.timeSpent) min"
                     : "≈ \(stop.timeSpent) min · \(stop.notes)")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)

            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .contentShape(Rectangle())
    }
}

// MARK: - Per-stop editor

private struct StopDetailEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: DraftStop
    let onSave: (DraftStop) -> Void

    init(stop: DraftStop, onSave: @escaping (DraftStop) -> Void) {
        _draft = State(initialValue: stop)
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Time here") {
                    Stepper(value: $draft.timeSpent, in: 0...480, step: 5) {
                        Text("\(draft.timeSpent) min")
                    }
                }
                Section("Your note") {
                    TextEditor(text: $draft.notes)
                        .frame(height: 120)
                }
            }
            .navigationTitle(draft.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { onSave(draft); dismiss() }.bold()
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}
