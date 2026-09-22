import Combine
import Foundation

/// The route you are currently filling up, and the way to start another.
///
/// "Add to route" used to drop places into a pile that lived only in memory on
/// the phone. The pile called itself a draft, so people went looking for it in
/// their profile among the drafts — and it was not there, because nothing had
/// been written anywhere. Places went in and nothing came out.
///
/// So the pile is a route now: a real row, created the first time somebody adds
/// a place, left as a draft. It shows up in the profile next to every other
/// route the moment it exists, survives a reinstall, and can be opened, edited
/// and deleted like anything else.
///
/// **Which draft is the open one:** the draft last added to on this device,
/// and failing that the author's most recently updated draft. Deliberately not
/// "the one still called Untitled": that rule made naming a draft the thing
/// that quietly retired it, which is fine while there can only be one basket
/// and nonsense once you can start a second. A draft stays the open one until
/// it is published, made private, deleted, or another is started.
@MainActor
final class DraftRouteStore: ObservableObject {
    static let shared = DraftRouteStore()

    /// What a draft is called before anybody names it. Numbered when the author
    /// already has one, so two baskets are told apart in a list.
    static let untitledTitle = "Untitled route"

    @Published private(set) var routeID: String?
    @Published private(set) var title: String = untitledTitle
    /// Which places are already in it, so a second tap on the same place can say
    /// "already there" instead of adding it twice.
    @Published private(set) var placeIDs: Set<Int> = []

    var isEmpty: Bool { placeIDs.isEmpty }
    var count: Int { placeIDs.count }
    func contains(placeID: Int) -> Bool { placeIDs.contains(placeID) }

    private init() {
        Task { await refresh() }

        Task {
            for await (_, session) in supabase.auth.authStateChanges {
                if session != nil {
                    await refresh()
                } else {
                    clearLocally()
                }
            }
        }
    }

    // MARK: - Remembering which one

    /// Per account: one device holding somebody else's choice would be worse
    /// than having none.
    private var rememberedKey: String? {
        guard let uid = supabase.auth.currentUser?.id.uuidString else { return nil }
        return "draft_route_id_\(uid)"
    }

    private var rememberedID: String? {
        get {
            guard let key = rememberedKey else { return nil }
            return UserDefaults.standard.string(forKey: key)
        }
        set {
            guard let key = rememberedKey else { return }
            if let newValue {
                UserDefaults.standard.set(newValue, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
    }

    private func clearLocally() {
        routeID = nil
        title = Self.untitledTitle
        placeIDs = []
    }

    // MARK: - Reading

    private struct DraftRow: Decodable {
        let id: String
        let title: String
    }

    func refresh() async {
        guard let uid = supabase.auth.currentUser?.id.uuidString else {
            clearLocally()
            return
        }

        do {
            let drafts: [DraftRow] = try await supabase
                .from("routes")
                .select("id, title")
                .eq("author_uid", value: uid)
                .eq("status", value: RouteStatus.draft.rawValue)
                .order("updated_at", ascending: false)
                .execute()
                .value

            // The remembered one if it is still a draft; otherwise the most
            // recently touched. A draft published from another device simply
            // stops being the open one, without an error.
            let chosen = drafts.first { $0.id == rememberedID } ?? drafts.first

            guard let chosen else {
                rememberedID = nil
                clearLocally()
                return
            }

            rememberedID = chosen.id
            routeID = chosen.id
            title = chosen.title
            placeIDs = try await stopPlaceIDs(routeID: chosen.id)
        } catch {
            // Leave whatever we had. A failed read is not evidence that the
            // draft is gone, and blanking it here would make the picker offer to
            // start one that already exists.
            print("DraftRouteStore: refresh failed:", error)
        }
    }

    private func stopPlaceIDs(routeID: String) async throws -> Set<Int> {
        struct StopRow: Decodable {
            let placeId: Int
            enum CodingKeys: String, CodingKey { case placeId = "place_id" }
        }
        let stops: [StopRow] = try await supabase
            .from("route_stops")
            .select("place_id")
            .eq("route_id", value: routeID)
            .execute()
            .value
        return Set(stops.map(\.placeId))
    }

    // MARK: - Writing

    /// Adds a place to the open draft, creating one if there is none.
    ///
    /// Returns false when the place is already in it, so the caller can tell
    /// "added" from "already there". Throws on a real failure: this writes to the
    /// database now, and a tap that quietly did nothing is what we are here to
    /// stop.
    @discardableResult
    func add(placeID: Int, photoURL: URL?) async throws -> Bool {
        guard let routeID else {
            try await startNewDraft(placeID: placeID, photoURL: photoURL)
            return true
        }
        guard !contains(placeID: placeID) else { return false }

        let added = try await RouteEditorService()
            .appendStop(to: routeID, placeID: placeID, photoURL: photoURL)
        if added { placeIDs.insert(placeID) }
        return added
    }

    /// Starts a second collection alongside the first — a food walk and a museum
    /// walk at once. The new one becomes the open draft; the old one keeps its
    /// places and waits in the profile.
    func startNewDraft(placeID: Int, photoURL: URL?) async throws {
        let name = try await nextUntitledName()
        let id = try await RouteEditorService().createRoute(
            title: name,
            description: nil,
            status: .draft,
            tags: [],
            thumbnailURL: nil,
            stops: [DraftStop(placeID: placeID, name: "", photoURL: photoURL)]
        )
        rememberedID = id
        routeID = id
        title = name
        placeIDs = [placeID]
    }

    /// `Untitled route`, then `Untitled route 2`, and so on. Two rows reading
    /// `Untitled route` in the same list cannot be told apart, and this list is
    /// exactly where somebody picks which one to add to.
    private func nextUntitledName() async throws -> String {
        guard let uid = supabase.auth.currentUser?.id.uuidString else {
            return Self.untitledTitle
        }
        let existing: [DraftRow] = try await supabase
            .from("routes")
            .select("id, title")
            .eq("author_uid", value: uid)
            .like("title", pattern: "\(Self.untitledTitle)%")
            .execute()
            .value

        let taken = Set(existing.map(\.title))
        guard taken.contains(Self.untitledTitle) else { return Self.untitledTitle }

        var n = 2
        while taken.contains("\(Self.untitledTitle) \(n)") { n += 1 }
        return "\(Self.untitledTitle) \(n)"
    }

    /// Called after the editor saves or a route is deleted: the open draft may
    /// have been published, renamed or removed.
    func reload() {
        Task { await refresh() }
    }
}
