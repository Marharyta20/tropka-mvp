import Foundation

// MARK: - TipPage

/// One screen of a tip. `places` are the catalogue entries the page talks about —
/// without them a tip names a cafe and leaves the reader with nowhere to go.
struct TipPage: Identifiable {
    let id: String
    let imageURL: String
    let header: String
    let body: String
    let footer: String?
    var places: [PlacePick] = []
}

// MARK: - Tip

struct Tip: Identifiable, Equatable {
    let id: String
    let title: String
    let bannerURL: String
    var pages: [TipPage] = []
    /// Drafts are only ever loaded for editors.
    var isPublished: Bool = true

    /// How many distinct places this tip sends the reader to. Shown on the list
    /// card so the tip reads as a shortcut into the catalogue, not as a blog post.
    var placeCount: Int {
        Set(pages.flatMap { $0.places.map(\.id) }).count
    }

    /// Same tip *and* same content. Comparing ids alone told SwiftUI that a
    /// tip reloaded after an edit was unchanged, so the list kept drawing the
    /// old card — "Draft" stayed on a tip that had just been published, until
    /// a pull-to-refresh rebuilt the list. Page ids are new on every save (the
    /// pages are rewritten), so they stand in for "the pages changed".
    static func == (lhs: Tip, rhs: Tip) -> Bool {
        lhs.id == rhs.id
            && lhs.title == rhs.title
            && lhs.bannerURL == rhs.bannerURL
            && lhs.isPublished == rhs.isPublished
            && lhs.pages.map(\.id) == rhs.pages.map(\.id)
    }
}
