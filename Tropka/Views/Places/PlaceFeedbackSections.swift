import SwiftUI

// MARK: - Private note

/// "My note" on a place — something to remember for later. Only its author can
/// ever read it (row level security), and the section says so, because a text
/// box under a public place otherwise reads as something others will see.
struct PlaceNoteSection: View {
    let placeID: Int

    @State private var note: String?
    @State private var hasLoaded = false
    @State private var showEditor = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("My note").font(.headline)
                Label("Only you", systemImage: "lock.fill")
                    .font(.caption2)
                    .foregroundColor(.secondary)
                Spacer()
                if hasLoaded {
                    Button(note == nil ? "Add" : "Edit") { showEditor = true }
                        .font(.subheadline.bold())
                }
            }

            if let note {
                Text(note)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(Color.yellow.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                    .onTapGesture { showEditor = true }
            } else if hasLoaded {
                Button { showEditor = true } label: {
                    Label("Write something to remember — what to order, who to bring, when to go",
                          systemImage: "note.text.badge.plus")
                        .font(.subheadline)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(Color(.systemGray6), in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .foregroundColor(.secondary)
            }
        }
        .padding(.horizontal, 20)
        .task(id: placeID) {
            note = try? await PlaceFeedbackService().myNote(placeID: placeID)
            hasLoaded = true
        }
        .sheet(isPresented: $showEditor) {
            PlaceNoteSheet(placeID: placeID, initial: note ?? "") { saved in
                note = saved
            }
        }
    }
}

private struct PlaceNoteSheet: View {
    let placeID: Int
    let initial: String
    let onSaved: (String?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var isSaving = false
    @State private var errorMessage: String?

    init(placeID: Int, initial: String, onSaved: @escaping (String?) -> Void) {
        self.placeID = placeID
        self.initial = initial
        self.onSaved = onSaved
        _text = State(initialValue: initial)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextEditor(text: $text).frame(minHeight: 180)
                } footer: {
                    Text("Only you can see this note.")
                }
                if !initial.isEmpty {
                    Section {
                        Button("Delete note", role: .destructive) {
                            text = ""
                            Task { await save() }
                        }
                    }
                }
            }
            .navigationTitle("My note")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if isSaving { ProgressView() } else {
                        Button("Save") { Task { await save() } }
                            .bold()
                            .disabled(text == initial)
                    }
                }
            }
            .alert("Couldn't save",
                   isPresented: Binding(get: { errorMessage != nil }, set: { _ in errorMessage = nil })) {
                Button("OK", role: .cancel) { }
            } message: { Text(errorMessage ?? "") }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        do {
            try await PlaceFeedbackService().saveNote(placeID: placeID, body: text)
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            // Length only — a note's text is private and stays out of analytics.
            Analytics.track(.placeNoteSaved, ["place_id": placeID,
                                              "deleted": trimmed.isEmpty,
                                              "length": trimmed.count])
            onSaved(trimmed.isEmpty ? nil : trimmed)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Reviews

/// Public reviews of a place by Tropka users. One per person; writing again
/// edits the existing one.
struct PlaceReviewsSection: View {
    let placeID: Int

    @State private var reviews: [PlaceReview] = []
    @State private var hasLoaded = false
    @State private var showForm = false

    private var mine: PlaceReview? { reviews.first(where: \.isMine) }

    private var average: Double? {
        guard !reviews.isEmpty else { return nil }
        return Double(reviews.map(\.rating).reduce(0, +)) / Double(reviews.count)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text("Reviews").font(.headline)
                if let average {
                    Image(systemName: "star.fill").font(.caption2).foregroundColor(.yellow)
                    Text(String(format: "%.1f", average)).font(.subheadline)
                    Text("(\(reviews.count))").font(.subheadline).foregroundColor(.secondary)
                }
                Spacer()
                if hasLoaded {
                    Button(mine == nil ? "Write" : "Edit") { showForm = true }
                        .font(.subheadline.bold())
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 8)

            if hasLoaded && reviews.isEmpty {
                Text("No reviews yet. Been here? Tell others what it's like.")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 20)
            } else {
                ForEach(reviews) { review in
                    PlaceReviewRow(review: review)
                    if review.id != reviews.last?.id {
                        Divider().padding(.leading, 20)
                    }
                }
            }
        }
        .task(id: placeID) { await load() }
        .sheet(isPresented: $showForm) {
            PlaceReviewSheet(placeID: placeID, existing: mine) {
                Task { await load() }
            }
        }
    }

    private func load() async {
        reviews = (try? await PlaceFeedbackService().reviews(placeID: placeID)) ?? []
        hasLoaded = true
    }
}

private struct PlaceReviewRow: View {
    let review: PlaceReview

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            AvatarView(stored: review.authorAvatar, size: 36, userID: review.userID)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(review.isMine ? "You" : (review.authorName ?? "Someone"))
                        .font(.subheadline.bold())
                    Stars(rating: review.rating)
                    Spacer(minLength: 0)
                    Text(review.createdAt.formatted(date: .abbreviated, time: .omitted))
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
                if !review.comment.isEmpty {
                    Text(review.comment)
                        .font(.callout)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }
}

private struct PlaceReviewSheet: View {
    let placeID: Int
    let existing: PlaceReview?
    let onSaved: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var rating: Int
    @State private var comment: String
    @State private var isSaving = false
    @State private var errorMessage: String?

    init(placeID: Int, existing: PlaceReview?, onSaved: @escaping () -> Void) {
        self.placeID = placeID
        self.existing = existing
        self.onSaved = onSaved
        _rating = State(initialValue: existing?.rating ?? 5)
        _comment = State(initialValue: existing?.comment ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Rating") {
                    HStack(spacing: 10) {
                        ForEach(1...5, id: \.self) { star in
                            Button { rating = star } label: {
                                Image(systemName: star <= rating ? "star.fill" : "star")
                                    .font(.title2)
                                    .foregroundColor(.yellow)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(star) star\(star == 1 ? "" : "s")")
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                Section {
                    TextEditor(text: $comment).frame(minHeight: 120)
                } header: {
                    Text("Your review")
                } footer: {
                    Text("Everyone can see reviews, with your name and avatar.")
                }
                if existing != nil {
                    Section {
                        Button("Delete review", role: .destructive) { Task { await delete() } }
                    }
                }
            }
            .navigationTitle(existing == nil ? "Review this place" : "Edit review")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if isSaving { ProgressView() } else {
                        Button("Save") { Task { await save() } }.bold()
                    }
                }
            }
            .alert("Couldn't save",
                   isPresented: Binding(get: { errorMessage != nil }, set: { _ in errorMessage = nil })) {
                Button("OK", role: .cancel) { }
            } message: { Text(errorMessage ?? "") }
        }
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        do {
            try await PlaceFeedbackService().saveReview(placeID: placeID, rating: rating, comment: comment)
            Analytics.track(.placeReviewSaved, ["place_id": placeID,
                                                "rating": rating,
                                                "text_length": comment.trimmingCharacters(in: .whitespacesAndNewlines).count,
                                                "is_edit": existing != nil])
            onSaved()
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func delete() async {
        isSaving = true
        defer { isSaving = false }
        do {
            try await PlaceFeedbackService().deleteMyReview(placeID: placeID)
            Analytics.track(.placeReviewDeleted, ["place_id": placeID])
            onSaved()
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
