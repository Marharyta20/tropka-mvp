import Foundation

/// Tags offered while building a route, so authors pick from a shared
/// vocabulary instead of each typing their own spelling of "cafe".
///
/// Tags stay free text — anything typed can still be added — but a suggestion
/// is one tap, and that is what keeps "coffee", "Coffee" and "cafes" from
/// becoming three filters for the same thing.
enum RouteTags {
    /// Lower case on purpose; cards show them capitalised.
    static let suggested: [String] = [
        "coffee", "food", "breakfast", "nightlife", "bars",
        "history", "architecture", "old town", "museums", "art",
        "street art", "science", "parks", "nature", "riverside",
        "viewpoints", "photo spots", "hidden gems", "local favourites",
        "shopping", "markets", "family", "kids", "romantic", "relax",
        "rainy day", "evening", "short walk", "half day", "budget",
        "dog friendly", "cycling"
    ]

    /// The suggestions plus every tag already on a public route, so the list
    /// grows with what authors actually use. Falls back to the built-in list.
    static func loadKnown() async -> [String] {
        struct Row: Decodable { let tags: [String]? }
        let rows: [Row] = (try? await supabase
            .from("routes")
            .select("tags")
            .eq("status", value: RouteStatus.public.rawValue)
            .execute()
            .value) ?? []

        var counts: [String: Int] = [:]
        for tag in rows.flatMap({ $0.tags ?? [] }) {
            let clean = normalized(tag)
            if !clean.isEmpty { counts[clean, default: 0] += 1 }
        }
        let used = counts.sorted { $0.value > $1.value }.map(\.key)

        var seen = Set<String>()
        return (suggested + used).filter { seen.insert($0).inserted }
    }

    static func normalized(_ tag: String) -> String {
        tag.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
