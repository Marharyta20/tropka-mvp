import Foundation
import Supabase

/// One recorded narration, ready to play.
struct Narration: Equatable {
    let placeID: Int
    let audioURL: URL
    /// Credit line for the text that was voiced. Wikipedia text is CC BY-SA, and
    /// a recording of it is an adaptation — so the credit has to travel with the
    /// audio, not just with the paragraph printed on the place screen.
    let attribution: String?
    /// The article itself, so the credit can be a link rather than a printed URL.
    let sourceURL: URL?
    /// True when the text is ours rather than Wikipedia's.
    let isEditorial: Bool
}

enum NarrationError: Error {
    /// No narration exists for this place in this language.
    case unavailable
    /// Somebody else's request was still recording it when we gave up waiting.
    case timedOut
    case badResponse
}

/// Spoken stories about places.
///
/// A narration is recorded once per place and language by the `place-narration`
/// Edge Function and then served to everyone as the same MP3, so the app never
/// talks to ElevenLabs itself and holds no key for it. All this service does is
/// ask "which places have a story" and "give me the audio for this one".
final class NarrationService {
    static let shared = NarrationService()
    private init() {}

    /// The only language recorded so far. Adding one is a matter of inserting
    /// `place_narrations` rows for it; this is where the app would then choose.
    static let language = "en"

    // MARK: - Availability

    private struct AvailabilityRow: Decodable {
        let placeId: Int
        enum CodingKeys: String, CodingKey { case placeId = "place_id" }
    }

    /// Which of these places have a narration. One query for the whole list,
    /// so a route with ten stops costs the same as a single place.
    ///
    /// Never throws: the Listen button is an extra, and a failed lookup should
    /// hide it rather than put an error on a screen that otherwise works.
    func placesWithNarration(among placeIDs: [Int]) async -> Set<Int> {
        guard !placeIDs.isEmpty else { return [] }
        do {
            let rows: [AvailabilityRow] = try await supabase
                .from("place_narrations")
                .select("place_id")
                .eq("lang", value: Self.language)
                .in("place_id", values: placeIDs)
                .execute()
                .value
            return Set(rows.map(\.placeId))
        } catch {
            return []
        }
    }

    // MARK: - Audio

    private struct Request: Encodable {
        let placeId: Int
        let lang: String
        enum CodingKeys: String, CodingKey {
            case placeId = "place_id"
            case lang
        }
    }

    private struct Response: Decodable {
        let status: String
        let audioUrl: String?
        let scriptSource: String?
        let attribution: String?
        let sourceUrl: String?

        enum CodingKeys: String, CodingKey {
            case status, attribution
            case audioUrl     = "audio_url"
            case scriptSource = "script_source"
            case sourceUrl    = "source_url"
        }
    }

    /// The audio for one place.
    ///
    /// Usually instant. The very first listener of a place waits a few seconds
    /// while it is recorded; if two people ask at once, the second is told
    /// "generating" and polls until the first one's recording lands.
    func narration(placeID: Int) async throws -> Narration {
        for _ in 0..<20 {
            let response: Response = try await supabase.functions.invoke(
                "place-narration",
                options: FunctionInvokeOptions(
                    body: Request(placeId: placeID, lang: Self.language)
                )
            )

            switch response.status {
            case "ready":
                guard let raw = response.audioUrl, let url = URL(string: raw) else {
                    throw NarrationError.badResponse
                }
                return Narration(
                    placeID: placeID,
                    audioURL: url,
                    attribution: response.attribution,
                    sourceURL: response.sourceUrl.flatMap(URL.init(string:)),
                    isEditorial: response.scriptSource == "editorial"
                )
            case "generating":
                try await Task.sleep(nanoseconds: 3_000_000_000)
            default:
                throw NarrationError.unavailable
            }
        }
        throw NarrationError.timedOut
    }
}
