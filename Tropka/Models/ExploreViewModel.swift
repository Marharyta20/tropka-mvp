import SwiftUI
import Combine

@MainActor
class ExploreViewModel: ObservableObject {
    @Published var routes: [TourRoute] = []
    @Published var isLoading = false
    @Published var errorMessage: String?
    @Published var searchText = ""

    private var allRoutes: [TourRoute] = []
    private var ratingObserver: AnyCancellable?

    init() {
        loadRoutes()
        // Re-read just the one route whose rating changed, quietly: reloading
        // the whole list would flash the spinner on the way back to Explore.
        ratingObserver = NotificationCenter.default
            .publisher(for: .routeRatingChanged)
            .compactMap { $0.object as? String }
            .sink { [weak self] routeID in
                Task { await self?.refreshRoute(id: routeID) }
            }
    }

    private func refreshRoute(id: String) async {
        guard let fresh = try? await SupabaseService.shared.fetchRoute(id: id) else { return }
        if let i = allRoutes.firstIndex(where: { $0.id == id }) { allRoutes[i] = fresh }
        if let i = routes.firstIndex(where: { $0.id == id }) { routes[i] = fresh }
    }

    func loadRoutes() {
        isLoading = true
        errorMessage = nil
        Task {
            do {
                let fetched = try await SupabaseService.shared.fetchRoutes()
                allRoutes = fetched
                routes    = fetched
            } catch {
                errorMessage = error.localizedDescription
            }
            isLoading = false
        }
    }

    func filterRoutes() {
        if searchText.isEmpty {
            routes = allRoutes
        } else {
            routes = allRoutes.filter { route in
                route.title.localizedCaseInsensitiveContains(searchText) ||
                route.tags.contains { $0.localizedCaseInsensitiveContains(searchText) }
            }
        }
    }
}
