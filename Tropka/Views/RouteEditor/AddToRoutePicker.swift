import SDWebImageSwiftUI
import SwiftUI

/// Asks where a place should go: into the draft for a brand-new route, or straight
/// into one of the routes the user already wrote.
///
/// Appending to an existing route writes to the database immediately — there is no
/// "save" step here, which is why each row reports its own result inline.
struct AddToRoutePicker: View {

    let placeID: Int
    let placeName: String
    let placePhotoURL: URL?

    @Environment(\.dismiss) private var dismiss
    @StateObject private var draft = DraftRouteStore.shared

    @State private var routes: [TourRoute] = []
    /// Which of them already contain this place. Read up front so a route that
    /// has it says so on the row, instead of only admitting it after a tap.
    @State private var routesWithPlace: Set<String> = []
    @State private var isLoading = true
    @State private var busyRouteID: String?
    @State private var isAddingToDraft = false
    @State private var isStartingDraft = false
    @State private var message: String?
    @State private var errorMessage: String?
    /// Which route the toast's button opens. Carried with the message rather
    /// than assumed to be the draft: this sheet can also append to an existing
    /// route, and "Open in editor" has to mean the one just changed.
    private struct EditorTarget: Identifiable, Hashable { let id: String }
    @State private var editorTarget: EditorTarget?
    @State private var toastTarget: EditorTarget?

    var body: some View {
        NavigationStack {
            List {
                draftSection
                existingSection
            }
            .overlay(alignment: .bottom) { toast }
            .navigationTitle("Add to route")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(item: $editorTarget) { target in
                RouteEditorView(mode: .edit(routeID: target.id)) {
                    draft.reload()
                }
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.bold()
                }
            }
            .overlay {
                if isLoading && routes.isEmpty {
                    ProgressView()
                }
            }
            .alert("Couldn't add the stop",
                   isPresented: Binding(get: { errorMessage != nil },
                                        set: { _ in errorMessage = nil })) {
                Button("OK", role: .cancel) { }
            } message: {
                Text(errorMessage ?? "")
            }
            .task { await loadRoutes() }
        }
    }

    // MARK: - Sections

    /// The draft is a route like any other now, so it says what it is called and
    /// how big it has got. It used to say "New route" every time, which is why
    /// nobody realised the second place was going into the same place as the
    /// first.
    private var draftSection: some View {
        Section {
            if let draftID = draft.routeID {
                row(title: draft.title,
                    subtitle: draftSubtitle,
                    icon: isInDraft ? "checkmark.circle.fill" : "plus.circle.fill",
                    tint: isInDraft ? .green : .blue,
                    isBusy: isAddingToDraft,
                    isDisabled: isInDraft || isBusy,
                    // Stays live even when adding is not possible — and adding is
                    // impossible exactly when the place is already in the draft,
                    // which is when somebody most wants to go and arrange it.
                    editing: draftID,
                    action: { Task { await addToDraft() } })
            }

            // Two collections at once — a food walk and a museum walk — without
            // one swallowing the other.
            row(title: draft.routeID == nil ? "Start a draft with this place" : "New draft",
                subtitle: newDraftSubtitle,
                icon: "plus.circle.fill",
                tint: .blue,
                isBusy: isStartingDraft,
                isDisabled: isBusy || wouldDuplicateDraft,
                editing: nil,
                action: { Task { await startNewDraft() } })
        } header: {
            Text(draft.routeID == nil ? "Start something new" : "Your draft")
        } footer: {
            Text("A draft lives in your profile. Open it whenever you want to put the places in order.")
        }
    }

    private var isBusy: Bool { isAddingToDraft || isStartingDraft || busyRouteID != nil }

    /// The open draft holds this one place and nothing else, so a new draft
    /// would be a copy of it. Two identical untitled drafts are not two
    /// collections, they are a mess — and pressing this twice in a row made
    /// exactly that.
    private var wouldDuplicateDraft: Bool {
        isInDraft && draft.count == 1
    }

    /// Says out loud that the place ends up in both. A place can belong to
    /// several routes and often should, but finding that out afterwards, from a
    /// list, is how it reads as a bug.
    private var newDraftSubtitle: String {
        if draft.routeID == nil { return "Kept in your profile until you are ready" }
        if wouldDuplicateDraft { return "Your draft is already just this place" }
        if isInDraft { return "Keeps it in \(draft.title) as well" }
        return "Leaves \(draft.title) untouched"
    }

    /// One draft row. Two tap targets, so both carry `.borderless`: a plain
    /// button inside a list row hands its tap to the whole row, and two of them
    /// would fire together.
    private func row(title: String,
                     subtitle: String,
                     icon: String,
                     tint: Color,
                     isBusy: Bool,
                     isDisabled: Bool,
                     editing routeID: String?,
                     action: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            if let routeID {
                editorButton(routeID: routeID)
            } else {
                // Keeps the titles lined up with the rows that have one.
                Color.clear.frame(width: 22, height: 1)
            }

            Button(action: action) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).foregroundColor(.primary)
                        Text(subtitle)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }

                    Spacer(minLength: 8)

                    if isBusy {
                        ProgressView()
                    } else {
                        Image(systemName: icon).foregroundColor(tint)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .disabled(isDisabled)
        }
    }

    /// Straight into the editor for one particular route.
    private func editorButton(routeID: String) -> some View {
        Button {
            editorTarget = EditorTarget(id: routeID)
        } label: {
            Image(systemName: "square.and.pencil")
                .foregroundColor(.blue)
                .frame(width: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("Open in editor")
    }

    @ViewBuilder
    private var existingSection: some View {
        Section("Your routes") {
            if otherRoutes.isEmpty && !isLoading {
                Text(draft.routeID == nil
                     ? "You haven't created any routes yet"
                     : "Nothing else yet — only the draft above.")
                    .foregroundColor(.secondary)
            }

            ForEach(otherRoutes) { route in
                HStack(spacing: 12) {
                    // Same place as on the draft above, so the way into a
                    // route's editor is in one spot on this screen rather than
                    // two. The cover moves along to make room.
                    editorButton(routeID: route.id)

                    Button {
                        Task { await append(to: route) }
                    } label: {
                        HStack(spacing: 12) {
                            thumbnail(for: route)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(route.title)
                                    .foregroundColor(.primary)
                                    .lineLimit(1)
                                Text("\(route.stopsCount) stops · \(route.duration.formattedDuration)")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }

                            Spacer(minLength: 8)

                            if busyRouteID == route.id {
                                ProgressView()
                            } else {
                                // Same green tick the draft row uses, for the
                                // same reason: whether this place is already in
                                // there is the one thing you came to find out.
                                let has = routesWithPlace.contains(route.id)
                                Image(systemName: has ? "checkmark.circle.fill" : "plus.circle")
                                    .foregroundColor(has ? .green : .blue)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .disabled(isBusy || routesWithPlace.contains(route.id))
                }
            }
        }
    }

    /// Confirmation that the tap did something. Appending writes straight to the
    /// database with no save step, so without this the only feedback was a stop
    /// count quietly changing by one.
    @ViewBuilder
    private var toast: some View {
        if let message {
            HStack(spacing: 12) {
                Text(message)
                    .font(.subheadline)
                    .foregroundColor(.primary)

                // The way through to the thing that was just changed. Offered
                // rather than forced: somebody collecting five places in a row
                // should not have to dismiss a dialog five times, so this waits
                // in the corner instead of stopping them.
                if let target = toastTarget {
                    Button("Open in editor") { editorTarget = target }
                        .font(.subheadline.bold())
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.regularMaterial, in: Capsule())
            .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
            .transition(.opacity.combined(with: .move(edge: .bottom)))
        }
    }

    private func thumbnail(for route: TourRoute) -> some View {
        Group {
            if let url = route.thumbnailURL {
                WebImage(url: url) { $0.resizable().scaledToFill() }
                    placeholder: { Color(.systemGray5) }
            } else {
                Color(.systemGray5)
                    .overlay(Image(systemName: "map").foregroundColor(.secondary))
            }
        }
        .frame(width: 44, height: 44)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - State

    /// Everything except the draft shown above it. It was appearing in both
    /// sections — the same route offered twice, in two different wordings.
    private var otherRoutes: [TourRoute] {
        routes.filter { $0.id != draft.routeID }
    }

    private var isInDraft: Bool { draft.contains(placeID: placeID) }

    private var draftSubtitle: String {
        if isInDraft {
            return "Already here · \(draft.count) \(draft.count == 1 ? "place" : "places")"
        }
        if draft.isEmpty {
            return "Begin one with this place"
        }
        return "\(draft.count) \(draft.count == 1 ? "place" : "places") so far"
    }

    // MARK: - Actions

    /// Writes to the database, so unlike the old in-memory pile it can fail —
    /// and when it does the person is told, rather than being shown a
    /// confirmation for something that did not happen.
    private func startNewDraft() async {
        isStartingDraft = true
        defer { isStartingDraft = false }

        do {
            try await draft.startNewDraft(placeID: placeID, photoURL: placePhotoURL)
            Analytics.track(.placeAddedToDraft, [
                "place_id": placeID,
                "place_name": placeName,
                "draft_size": draft.count,
                "new_draft": true
            ])
            show("Started \(draft.title)", opening: draft.routeID)
            await loadRoutes()
        } catch {
            errorMessage = ErrorText.friendly(error.localizedDescription)
        }
    }

    private func addToDraft() async {
        guard !isInDraft else { return }
        isAddingToDraft = true
        defer { isAddingToDraft = false }

        do {
            let added = try await draft.add(placeID: placeID, photoURL: placePhotoURL)
            guard added else {
                show("Already in \(draft.title)")
                return
            }
            Analytics.track(.placeAddedToDraft, [
                "place_id": placeID,
                "place_name": placeName,
                "draft_size": draft.count
            ])
            show("Added to \(draft.title) · \(draft.count) \(draft.count == 1 ? "place" : "places")",
                 opening: draft.routeID)
        } catch {
            errorMessage = ErrorText.friendly(error.localizedDescription)
        }
    }

    private func loadRoutes() async {
        defer { isLoading = false }
        guard let uid = supabase.auth.currentUser?.id.uuidString else { return }
        do {
            let mine = try await SupabaseService.shared.fetchRoutes(authoredBy: uid)
            routes = mine
            routesWithPlace = try await routeIDsHolding(placeID: placeID, among: mine.map(\.id))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// One query for the whole list rather than one per route.
    private func routeIDsHolding(placeID: Int, among ids: [String]) async throws -> Set<String> {
        guard !ids.isEmpty else { return [] }
        struct StopRow: Decodable {
            let routeId: String
            enum CodingKeys: String, CodingKey { case routeId = "route_id" }
        }
        let rows: [StopRow] = try await supabase
            .from("route_stops")
            .select("route_id")
            .eq("place_id", value: placeID)
            .in("route_id", values: ids)
            .execute()
            .value
        return Set(rows.map(\.routeId))
    }

    private func append(to route: TourRoute) async {
        busyRouteID = route.id
        defer { busyRouteID = nil }
        do {
            let added = try await RouteEditorService().appendStop(
                to: route.id,
                placeID: placeID,
                photoURL: placePhotoURL
            )
            if added {
                Analytics.track(.routeStopAppended, [
                    "route_id": route.id,
                    "place_id": placeID,
                    "source": "map"
                ])
                routesWithPlace.insert(route.id)
                show("Added to \(route.title)", opening: route.id)
                await loadRoutes()   // refresh the stop count shown in the row
            } else {
                // The row should already have said so; if we got here the list
                // was out of date, so bring it in line.
                routesWithPlace.insert(route.id)
                show("Already in \(route.title)")
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func show(_ text: String, opening routeID: String? = nil) {
        toastTarget = routeID.map(EditorTarget.init)
        withAnimation(.easeOut(duration: 0.2)) { message = text }
        Task {
            // Longer than a plain confirmation needs, because this one carries a
            // button: 1.8 seconds is enough to read "Added", not enough to
            // notice an action and reach it.
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            // Guarded: a second tap during the wait owns the toast now, and the
            // first timer must not take it down early.
            if message == text {
                withAnimation(.easeIn(duration: 0.2)) { message = nil }
                toastTarget = nil
            }
        }
    }
}
