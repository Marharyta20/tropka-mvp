import Foundation

// MARK: - Models

/// A public review of a place (table `place_reviews`): one per person per place.
struct PlaceReview: Identifiable, Equatable {
    let id: String
    let placeID: Int
    let userID: String
    var rating: Int
    var comment: String
    let createdAt: Date
    var authorName: String?
    var authorAvatar: String?

    var isMine: Bool {
        guard let uid = supabase.auth.currentUser?.id.uuidString else { return false }
        return userID.caseInsensitiveCompare(uid) == .orderedSame
    }
}

// MARK: - Service

/// Reviews (public) and notes (private) on places.
///
/// Who may do what is enforced by row level security, not here: anyone signed
/// in reads reviews and writes their own; a note is readable and writable only
/// by the person who wrote it — not by place editors, not by anyone.
struct PlaceFeedbackService {

    private func uid() throws -> String {
        guard let id = supabase.auth.currentUser?.id.uuidString else {
            throw URLError(.userAuthenticationRequired)
        }
        return id
    }

    // MARK: Reviews

    private struct ReviewRow: Decodable {
        let id: String
        let placeId: Int
        let userId: String
        let rating: Int
        let comment: String?
        let createdAt: Date
        let users: Author?

        struct Author: Decodable {
            let fullName: String?
            let username: String?
            let photoUrl: String?
            enum CodingKeys: String, CodingKey {
                case fullName = "full_name", username, photoUrl = "photo_url"
            }
        }

        enum CodingKeys: String, CodingKey {
            case id, rating, comment, users
            case placeId = "place_id"
            case userId = "user_id"
            case createdAt = "created_at"
        }

        var review: PlaceReview {
            let name = users?.fullName?.trimmingCharacters(in: .whitespacesAndNewlines)
            return PlaceReview(id: id, placeID: placeId, userID: userId, rating: rating,
                               comment: comment ?? "", createdAt: createdAt,
                               authorName: (name?.isEmpty == false) ? name : users?.username,
                               authorAvatar: users?.photoUrl)
        }
    }

    /// Newest first.
    func reviews(placeID: Int) async throws -> [PlaceReview] {
        let rows: [ReviewRow] = try await supabase
            .from("place_reviews")
            .select("id, place_id, user_id, rating, comment, created_at, users(full_name, username, photo_url)")
            .eq("place_id", value: placeID)
            .order("created_at", ascending: false)
            .execute()
            .value
        return rows.map(\.review)
    }

    /// Creates or replaces the caller's review of this place.
    func saveReview(placeID: Int, rating: Int, comment: String) async throws {
        struct Upsert: Encodable {
            let placeId: Int
            let userId: String
            let rating: Int
            let comment: String?
            enum CodingKeys: String, CodingKey {
                case rating, comment
                case placeId = "place_id"
                case userId = "user_id"
            }
            // Written by hand so an emptied comment is sent as null and clears
            // the old text, instead of being left out and kept.
            func encode(to encoder: Encoder) throws {
                var c = encoder.container(keyedBy: CodingKeys.self)
                try c.encode(placeId, forKey: .placeId)
                try c.encode(userId, forKey: .userId)
                try c.encode(rating, forKey: .rating)
                try c.encode(comment, forKey: .comment)
            }
        }
        let text = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        try await supabase
            .from("place_reviews")
            .upsert(Upsert(placeId: placeID, userId: try uid(), rating: rating,
                           comment: text.isEmpty ? nil : text),
                    onConflict: "place_id,user_id")
            .execute()
    }

    func deleteMyReview(placeID: Int) async throws {
        try await supabase
            .from("place_reviews")
            .delete()
            .eq("place_id", value: placeID)
            .eq("user_id", value: try uid())
            .execute()
    }

    // MARK: Notes

    func myNote(placeID: Int) async throws -> String? {
        struct Row: Decodable { let body: String }
        let rows: [Row] = try await supabase
            .from("place_notes")
            .select("body")
            .eq("place_id", value: placeID)
            .eq("user_id", value: try uid())
            .limit(1)
            .execute()
            .value
        return rows.first?.body
    }

    /// Saves the note; empty text deletes it.
    func saveNote(placeID: Int, body: String) async throws {
        let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
        let me = try uid()
        if text.isEmpty {
            try await supabase
                .from("place_notes")
                .delete()
                .eq("place_id", value: placeID)
                .eq("user_id", value: me)
                .execute()
            return
        }
        struct Upsert: Encodable {
            let userId: String
            let placeId: Int
            let body: String
            enum CodingKeys: String, CodingKey {
                case body
                case userId = "user_id"
                case placeId = "place_id"
            }
        }
        try await supabase
            .from("place_notes")
            .upsert(Upsert(userId: me, placeId: placeID, body: text), onConflict: "user_id,place_id")
            .execute()
    }
}
