import SwiftUI
import SDWebImageSwiftUI

/// Picks stops for a route: a list or a map, narrowed by kind of place.
///
/// The first version was one long alphabetical list with a search field, and
/// the only way to find a place you could picture but not name was to scroll.
/// Now: chips for the kind of place, the most notable places first, and a map
/// for "it's that café by the river". Multi-select on purpose — building a
/// route means adding several stops in a row.
struct PlacePickerView: View {

    /// Places already in the route — shown as added, and tapping them removes.
    let alreadyAdded: Set<Int>
    let onToggle: (PlacePick) -> Void

    private enum Mode: String, CaseIterable, Identifiable {
        case list = "List", map = "Map"
        var id: String { rawValue }
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    @State private var mode: Mode = .list
    @State private var query = ""
    @State private var category: PlaceCategory?
    @State private var results: [PlacePick] = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var searchTask: Task<Void, Never>?
    @FocusState private var isSearchFocused: Bool

    /// Loaded the first time the map is shown, not before.
    @StateObject private var mapVM = MapViewModel()
    @State private var mapSelection: Place?

    private var categories: [PlaceCategory] {
        UserPreferences.shared.ranked(PlaceCategory.allCases.filter { $0 != .other })
    }

    var body: some View {
        NavigationStack {
            Group {
                switch mode {
                case .list: listContent
                case .map:  mapContent
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) { filterBar }
            .navigationTitle("Add stops")
            .navigationBarTitleDisplayMode(.inline)
            // At the top, under the title. Left to its default, iOS 26 puts the
            // field at the bottom of a sheet, right on top of the keyboard.
            .searchable(text: $query,
                        placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "Search places")
            .searchFocused($isSearchFocused)
            .onSubmit(of: .search) { isSearchFocused = false }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(alreadyAdded.isEmpty ? "Done" : "Done (\(alreadyAdded.count))") {
                        dismiss()
                    }
                    .bold()
                }
            }
            .onChange(of: query) { _, newValue in
                scheduleSearch()
                mapVM.searchQuery = newValue
            }
            .onChange(of: category) { _, newValue in
                scheduleSearch(immediately: true)
                mapVM.selectedCategories = newValue.map { Set([$0]) } ?? Set(PlaceCategory.allCases)
                mapSelection = nil
            }
            .onChange(of: mode) { _, newValue in
                isSearchFocused = false
                if newValue == .map, mapVM.places.isEmpty { mapVM.loadPlaces() }
                Analytics.track(.stopPickerModeChanged, ["mode": newValue.rawValue.lowercased()])
            }
            .task { await runSearch() }
        }
    }

    // MARK: - Filters

    private var filterBar: some View {
        VStack(spacing: 8) {
            Picker("View", selection: $mode) {
                ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    chip("All", icon: nil, selected: category == nil) { category = nil }
                    ForEach(categories, id: \.self) { item in
                        chip(item.displayName, icon: item.icon, selected: category == item) {
                            category = (category == item) ? nil : item
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
        }
        .padding(.vertical, 8)
        .background(.bar)
    }

    private func chip(_ title: String, icon: String?, selected: Bool,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let icon { Image(systemName: icon).font(.caption) }
                Text(title).font(.subheadline)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Capsule().fill(selected ? Color.tropkaBlue : Color(.systemGray6)))
            .foregroundColor(selected ? .white : .primary)
        }
        .buttonStyle(.plain)
    }

    // MARK: - List

    @ViewBuilder
    private var listContent: some View {
        if isLoading && results.isEmpty {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let errorMessage {
            ContentUnavailableView("Couldn't load places",
                                   systemImage: "exclamationmark.triangle",
                                   description: Text(errorMessage))
        } else if results.isEmpty {
            ContentUnavailableView("Nothing found",
                                   systemImage: "magnifyingglass",
                                   description: Text("Try a different name, another kind of place, or the map."))
        } else {
            List(results) { place in
                Button {
                    onToggle(place)
                    // Picking a place is the end of that search, so the
                    // keyboard goes away.
                    isSearchFocused = false
                } label: {
                    PlaceRow(place: place, isAdded: alreadyAdded.contains(place.id))
                }
                .buttonStyle(.plain)
            }
            .listStyle(.plain)
            .scrollDismissesKeyboard(.immediately)
        }
    }

    // MARK: - Map

    private var mapContent: some View {
        ZStack(alignment: .bottom) {
            MapboxMapView(
                places: mapVM.filteredPlaces,
                onPinTapped: { place in
                    isSearchFocused = false
                    mapSelection = place
                },
                recenterTrigger: 0,
                colorScheme: colorScheme
            )
            .ignoresSafeArea(edges: .bottom)

            if let selected = mapSelection, let pick = pick(from: selected) {
                selectionCard(pick)
                    .padding(16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if mapVM.places.isEmpty {
                ProgressView()
                    .padding(12)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.bottom, 24)
            } else {
                Text("Tap a place on the map to add it")
                    .font(.footnote)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.bottom, 24)
            }
        }
        .animation(.snappy(duration: 0.2), value: mapSelection?.id)
    }

    private func selectionCard(_ place: PlacePick) -> some View {
        let added = alreadyAdded.contains(place.id)
        return HStack(spacing: 12) {
            PlaceRow(place: place, isAdded: added, showsToggleIcon: false)
            Button {
                onToggle(place)
            } label: {
                Label(added ? "Added" : "Add", systemImage: added ? "checkmark" : "plus")
                    .font(.subheadline.bold())
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(Capsule().fill(added ? Color.green.opacity(0.15) : Color.tropkaBlue))
                    .foregroundColor(added ? .green : .white)
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .overlay(alignment: .topTrailing) {
            Button { mapSelection = nil } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .offset(x: 6, y: -6)
            .accessibilityLabel("Close")
        }
    }

    private func pick(from place: Place) -> PlacePick? {
        guard let id = Int(place.id) else { return nil }
        return PlacePick(id: id, name: place.name, address: nil,
                         category: place.category, photoURL: place.photoURL)
    }

    // MARK: - Search

    /// Debounced: one request per pause in typing, not one per character.
    private func scheduleSearch(immediately: Bool = false) {
        searchTask?.cancel()
        searchTask = Task {
            if !immediately { try? await Task.sleep(nanoseconds: 300_000_000) }
            guard !Task.isCancelled else { return }
            await runSearch()
        }
    }

    private func runSearch() async {
        isLoading = true
        defer { isLoading = false }
        do {
            results = try await PlacesService.shared.search(query: query, category: category)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Row

private struct PlaceRow: View {
    let place: PlacePick
    let isAdded: Bool
    /// Off on the map card, which has its own Add button.
    var showsToggleIcon = true

    var body: some View {
        HStack(spacing: 12) {
            PlaceThumbnail(url: place.photoURL,
                           category: place.category,
                           thumbnailPixelSize: CGSize(width: 200, height: 200))
            .frame(width: 52, height: 52)
            .clipShape(RoundedRectangle(cornerRadius: 10))

            VStack(alignment: .leading, spacing: 3) {
                Text(place.name)
                    .font(.body)
                    .foregroundColor(.primary)
                    .lineLimit(1)

                HStack(spacing: 4) {
                    Image(systemName: place.category.icon).font(.caption2)
                    Text(place.category.displayName)
                    if let address = place.address, !address.isEmpty {
                        Text("· \(address)").lineLimit(1)
                    }
                }
                .font(.caption)
                .foregroundColor(.secondary)
            }

            Spacer(minLength: 8)

            if showsToggleIcon {
                Image(systemName: isAdded ? "checkmark.circle.fill" : "plus.circle")
                    .font(.title3)
                    .foregroundColor(isAdded ? .green : .blue)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}
