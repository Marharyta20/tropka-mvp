import Foundation

// MARK: - Drafts

/// A tip as it is being edited. Images picked on the phone are kept as data
/// until Save, so cancelling never leaves orphan uploads behind.
struct TipDraft {
    var id: String?
    var title = ""
    var bannerURL: String?
    var bannerData: Data?
    var isPublished = false
    var pages: [TipPageDraft] = []

    init() {}

    init(tip: Tip) {
        id = tip.id
        title = tip.title
        bannerURL = tip.bannerURL.isEmpty ? nil : tip.bannerURL
        isPublished = tip.isPublished
        pages = tip.pages.map(TipPageDraft.init(page:))
    }
}

struct TipPageDraft: Identifiable {
    let id = UUID()
    var header = ""
    var body = ""
    var footer = ""
    var imageURL: String?
    var imageData: Data?
    var places: [PlacePick] = []

    init() {}

    init(page: TipPage) {
        header = page.header
        body = page.body
        footer = page.footer ?? ""
        imageURL = page.imageURL.isEmpty ? nil : page.imageURL
        places = page.places
    }

    var isEmpty: Bool {
        header.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && imageURL == nil && imageData == nil && places.isEmpty
    }
}

// MARK: - Service

/// Saves and deletes tips. Only editors can — the database functions check
/// `place_editors` themselves, whatever the app shows.
struct TipEditorService {

    /// Uploads any new images, then writes the whole tip in one call.
    /// Returns the tip's id (new or existing).
    @discardableResult
    func save(_ draft: TipDraft) async throws -> String {
        var bannerURL = draft.bannerURL
        if let data = draft.bannerData {
            bannerURL = try await upload(data).absoluteString
        }

        struct PagePayload: Encodable {
            let header: String
            let body: String
            let footer: String
            let imageURL: String?
            let placeIDs: [Int]
            enum CodingKeys: String, CodingKey {
                case header, body, footer
                case imageURL = "image_url"
                case placeIDs = "place_ids"
            }
        }

        var pages: [PagePayload] = []
        for page in draft.pages where !page.isEmpty {
            var imageURL = page.imageURL
            if let data = page.imageData {
                imageURL = try await upload(data).absoluteString
            }
            pages.append(PagePayload(header: page.header, body: page.body, footer: page.footer,
                                     imageURL: imageURL, placeIDs: page.places.map(\.id)))
        }

        struct Params: Encodable {
            let id: String?
            let title: String
            let bannerURL: String?
            let isPublished: Bool
            let pages: [PagePayload]
            enum CodingKeys: String, CodingKey {
                case id = "p_id"
                case title = "p_title"
                case bannerURL = "p_banner_url"
                case isPublished = "p_is_published"
                case pages = "p_pages"
            }
            // Explicit nulls: the function's parameters have no defaults.
            func encode(to encoder: Encoder) throws {
                var c = encoder.container(keyedBy: CodingKeys.self)
                try c.encode(id, forKey: .id)
                try c.encode(title, forKey: .title)
                try c.encode(bannerURL, forKey: .bannerURL)
                try c.encode(isPublished, forKey: .isPublished)
                try c.encode(pages, forKey: .pages)
            }
        }

        let id: String = try await supabase
            .rpc("editor_save_tip", params: Params(id: draft.id, title: draft.title,
                                                    bannerURL: bannerURL,
                                                    isPublished: draft.isPublished,
                                                    pages: pages))
            .execute()
            .value
        return id
    }

    func delete(tipID: String) async throws {
        struct Params: Encodable {
            let id: String
            enum CodingKeys: String, CodingKey { case id = "p_id" }
        }
        try await supabase.rpc("editor_delete_tip", params: Params(id: tipID)).execute()
    }

    private func upload(_ data: Data) async throws -> URL {
        try await StorageService.shared.uploadImage(data, to: .tips, path: "\(UUID().uuidString).jpg")
    }
}
