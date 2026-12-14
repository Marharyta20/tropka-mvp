import SDWebImageSwiftUI
import SwiftUI

/// A tip read as a short story: a few swipeable pages, each ending in the places
/// it talks about — and a way to turn the whole thing into a route in one tap.
struct TipDetailView: View {
    let tip: Tip
    /// Called after an editor saved or deleted this tip.
    var onChanged: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @StateObject private var draft = DraftRouteStore.shared

    @State private var page = 0
    @State private var showEditor = false
    @State private var askAboutDraft = false
    @State private var showTipEditor = false
    @ObservedObject private var prefs = UserPreferences.shared

    /// Every place the tip mentions, in reading order, without repeats.
    private var allPlaces: [PlacePick] {
        var seen = Set<Int>()
        return tip.pages.flatMap(\.places).filter { seen.insert($0.id).inserted }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                progressBar
                TabView(selection: $page) {
                    ForEach(Array(tip.pages.enumerated()), id: \.offset) { index, content in
                        TipPageView(page: content, tip: tip)
                            .tag(index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
            }
            .safeAreaInset(edge: .bottom) {
                if !allPlaces.isEmpty { buildRouteBar }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(tip.title).font(.subheadline.bold())
                }
                if prefs.isPlaceEditor {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { showTipEditor = true } label: {
                            Image(systemName: "square.and.pencil")
                        }
                        .accessibilityLabel("Edit tip")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.subheadline.bold())
                    }
                }
            }
            .sheet(isPresented: $showTipEditor) {
                TipEditorView(tip: tip) {
                    onChanged?()
                    // What is on screen is the old version; close and let the
                    // list reopen the new one.
                    dismiss()
                }
            }
            .navigationDestination(isPresented: $showEditor) {
                RouteEditorView(
                    mode: .create,
                    prefillTitle: tip.title,
                    prefillDescription: "Built from the Tropka tip “\(tip.title)”.",
                    prefillStops: allPlaces.map {
                        DraftStop(placeID: $0.id, name: $0.name, photoURL: $0.photoURL)
                    }
                )
            }
        }
        // Page views tell us where readers drop off inside a tip.
        .onChange(of: page) { _, newValue in
            Analytics.track(.tipPageViewed, [
                "tip_id": tip.id,
                "tip_title": tip.title,
                "page_index": newValue + 1,
                "page_count": tip.pages.count
            ])
        }
    }

    // MARK: - Pieces

    /// Segmented bar rather than dots: it reads as "there is more, swipe".
    private var progressBar: some View {
        HStack(spacing: 4) {
            ForEach(tip.pages.indices, id: \.self) { index in
                Capsule()
                    .fill(index <= page ? Color.primary : Color(.systemGray4))
                    .frame(height: 3)
            }
        }
        .animation(.easeOut(duration: 0.2), value: page)
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    /// The whole point of linking a tip to the catalogue: reading it can end in
    /// a route instead of in nothing.
    private var buildRouteBar: some View {
        Button {
            if draft.isEmpty {
                startNewRoute()
            } else {
                askAboutDraft = true
            }
        } label: {
            Label("Build a route from this tip", systemImage: "map")
                .font(.subheadline.bold())
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(Color.blue, in: RoundedRectangle(cornerRadius: 14))
                .foregroundColor(.white)
        }
        .buttonStyle(.plain)
        // A real choice between three actions, so a confirmation dialog rather
        // than an alert — and attached to the button that raises it, not to the
        // screen. On iOS 26 the dialog anchors to the view carrying the
        // modifier; hung on a container it comes out across the middle of the
        // screen pointing at nothing.
        //
        // There is already a draft on the go, and this tip's places have to go
        // somewhere. Neither answer is obviously right, so it is asked rather
        // than guessed — and nothing is thrown away either way: a new route
        // leaves the existing draft exactly where it is.
        .confirmationDialog("You already have a draft with \(draft.count) place\(draft.count == 1 ? "" : "s")",
                            isPresented: $askAboutDraft,
                            titleVisibility: .visible) {
            Button("Add these to my draft") { Task { await addToDraft() } }
            Button("Start a separate route") { startNewRoute() }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("Your draft stays either way.")
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .background(.ultraThinMaterial)
    }

    // MARK: - Actions

    /// Opens the editor on a brand-new route carrying this tip's places. They
    /// are handed to the editor rather than written anywhere: nothing exists
    /// until the author saves, which is what "start a route" should mean.
    private func startNewRoute() {
        track(keptDraft: false)
        showEditor = true
    }

    /// Appends the tip's places to the draft that is already open, which is a
    /// real route — so this writes, and can fail.
    private func addToDraft() async {
        for place in allPlaces {
            do {
                try await draft.add(placeID: place.id, photoURL: place.photoURL)
            } catch {
                // One place failing should not abandon the rest; the count on
                // screen tells the author what actually landed.
                print("TipDetailView: could not add place \(place.id) to the draft:", error)
            }
        }
        track(keptDraft: true)
    }

    private func track(keptDraft: Bool) {
        Analytics.track(.tipRouteStarted, [
            "tip_id": tip.id,
            "tip_title": tip.title,
            "place_count": allPlaces.count,
            "kept_draft": keptDraft
        ])
    }
}

// MARK: - Single page

private struct TipPageView: View {
    let page: TipPage
    let tip: Tip

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                cover

                Text(page.header)
                    .font(.title2.bold())
                    .fixedSize(horizontal: false, vertical: true)

                Text(page.body)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)

                if !page.places.isEmpty { placesSection }

                if let footer = page.footer, !footer.isEmpty {
                    Text(footer)
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
        }
    }

    private var cover: some View {
        Group {
            if let url = URL(string: page.imageURL), !page.imageURL.isEmpty {
                WebImage(url: url) { $0.resizable().scaledToFill() }
                    placeholder: { Color(.systemGray5) }
            } else {
                Color(.systemGray5)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 220)
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    /// The payoff: everything the page names is one tap from the catalogue.
    private var placesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(page.places.count == 1 ? "The place" : "The places")
                .font(.caption.bold())
                .foregroundColor(.secondary)

            ForEach(page.places) { place in
                NavigationLink {
                    PlaceDetailView(placeID: place.id)
                } label: {
                    TipPlaceRow(place: place)
                }
                .buttonStyle(.plain)
                .simultaneousGesture(TapGesture().onEnded {
                    Analytics.track(.tipPlaceOpened, [
                        "tip_id": tip.id,
                        "tip_title": tip.title,
                        "place_id": place.id,
                        "place_name": place.name
                    ])
                })
            }
        }
    }
}

// MARK: - Linked place row

private struct TipPlaceRow: View {
    let place: PlacePick

    var body: some View {
        HStack(spacing: 12) {
            PlaceThumbnail(url: place.photoURL,
                           category: place.category,
                           thumbnailPixelSize: CGSize(width: 200, height: 200))
            .frame(width: 52, height: 52)
            .clipShape(RoundedRectangle(cornerRadius: 10))

            VStack(alignment: .leading, spacing: 3) {
                Text(place.name)
                    .font(.subheadline.bold())
                    .foregroundColor(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                Label(place.category.displayName, systemImage: place.category.icon)
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)

            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .background(Color(.systemGray6), in: RoundedRectangle(cornerRadius: 12))
    }
}
