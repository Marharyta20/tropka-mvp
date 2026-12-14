import Foundation

// MARK: - OnboardingViewModel

/// Backs the short setup step a new account goes through.
///
/// Scope was chosen by one rule: ask nothing whose answer changes nothing.
/// An avatar and a name are what the profile shows, and the avatar was being
/// left blank. Interests order Explore and the map chips.
///
/// What is deliberately absent:
///
/// - **A username.** It appeared in three places — the profile subtitle, the
///   share text, and as a stand-in for an empty name on a route card — and
///   nothing in the app looked anybody up by one. A second identity to invent,
///   keep unique and explain, in exchange for decoration. The column is still
///   there for the day profiles become public and `tropka.app/@rita` means
///   something.
/// - **A city.** There is no city on the profile any more (`users.city_id`
///   was dropped). It will matter with a second
///   city; asking now only spends the user's time. It used to be filled in
///   anyway — every account was created as Warsaw — which is worse than not
///   asking.
///
/// What was added later: **the country they are based in**, optional. It is
/// for us rather than for them — which cities to add next — so it is the one
/// question that may be left unanswered without anything changing on screen.
/// Nothing is preselected; the phone's region is only offered as a suggestion.
/// - **Travel style, pace, budget.** Same rule, never added.
@MainActor
final class OnboardingViewModel: ObservableObject {
    @Published var displayName = ""
    @Published var avatar: Avatar?
    @Published var interests: Set<PlaceCategory> = []
    /// ISO 3166-1 alpha-2, or nil for "not answered".
    @Published var country: String?

    /// The name as it was when setup opened, so Skip can tell a name the person
    /// typed from the one prefilled from sign-up.
    private var loadedName = ""

    @Published private(set) var categories: [CategoryCount] = []
    @Published var isSaving = false
    @Published var errorMessage: String?

    var canFinish: Bool {
        !displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: - Load

    func load() async {
        async let countsTask = try? PlacesService.shared.categoryCounts()
        async let profileTask = try? fetchCurrentName()

        let (counts, existing) = await (countsTask, profileTask)
        self.categories = counts ?? []
        // Prefilled from what they typed at sign-up rather than blank: somebody
        // who is happy with it can move on without typing it twice.
        if displayName.isEmpty, let existing { displayName = existing }
        loadedName = existing ?? ""
    }

    private func fetchCurrentName() async throws -> String? {
        guard let uid = supabase.auth.currentUser?.id.uuidString else { return nil }
        struct Row: Decodable {
            let fullName: String?
            enum CodingKeys: String, CodingKey { case fullName = "full_name" }
        }
        let row: Row = try await supabase
            .from("users")
            .select("full_name")
            .eq("id", value: uid)
            .single()
            .execute()
            .value
        return row.fullName
    }

    // MARK: - Save

    @discardableResult
    func finish() async -> Bool {
        guard let uid = supabase.auth.currentUser?.id.uuidString else { return false }
        let name = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            errorMessage = "Tell us what to call you."
            return false
        }

        isSaving = true
        defer { isSaving = false }

        // Optionals are left out of the JSON when nil, so an avatar or country
        // that was not picked never blanks one that is already there.
        struct Update: Encodable {
            let fullName: String
            let photoUrl: String?
            let homeCountry: String?
            let interests: [Int]
            let onboardedAt: String
            enum CodingKeys: String, CodingKey {
                case fullName = "full_name"
                case photoUrl = "photo_url"
                case homeCountry = "home_country"
                case interests
                case onboardedAt = "onboarded_at"
            }
        }

        let picked = interests.sorted { $0.rawValue < $1.rawValue }

        do {
            try await supabase
                .from("users")
                .update(Update(fullName: name,
                               photoUrl: avatar?.storedValue,
                               homeCountry: country,
                               interests: picked.map(\.rawValue),
                               onboardedAt: Self.now))
                .eq("id", value: uid)
                .execute()

            publishAvatar()
            UserPreferences.shared.markOnboarded(interests: picked)
            Analytics.track(.onboardingFinished, analyticsProperties([
                "has_avatar": avatar != nil,
                "interests_count": picked.count
            ]))
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    // MARK: - Skip

    /// Skip used to call the view's `onFinish` and nothing else — which read the
    /// flag back out of the database, found `onboarded_at` still null, and put
    /// the cover straight back up. The button did nothing at all.
    ///
    /// So it writes the field that means "do not ask again", plus whatever the
    /// person did pick before pressing Skip — an avatar, a country, a name they
    /// typed. Skip used to throw those away, which is how an avatar chosen in
    /// setup never reached the profile. Nothing unpicked is written: skipping
    /// is a decision to keep the profile as it is, not to blank it.
    ///
    /// A failure is reported rather than swallowed. The screen cannot close
    /// without that write landing, so a silent failure would look exactly like
    /// the bug this replaces.
    @discardableResult
    func skip() async -> Bool {
        guard let uid = supabase.auth.currentUser?.id.uuidString else { return false }

        struct Skipped: Encodable {
            let fullName: String?
            let photoUrl: String?
            let homeCountry: String?
            let onboardedAt: String
            enum CodingKeys: String, CodingKey {
                case fullName = "full_name"
                case photoUrl = "photo_url"
                case homeCountry = "home_country"
                case onboardedAt = "onboarded_at"
            }
        }

        let name = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let typedName = (name.isEmpty || name == loadedName) ? nil : name

        isSaving = true
        defer { isSaving = false }

        do {
            try await supabase
                .from("users")
                .update(Skipped(fullName: typedName,
                                photoUrl: avatar?.storedValue,
                                homeCountry: country,
                                onboardedAt: Self.now))
                .eq("id", value: uid)
                .execute()
            publishAvatar()
            UserPreferences.shared.markOnboarded(interests: [])
            Analytics.track(.onboardingSkipped, analyticsProperties([
                "has_avatar": avatar != nil
            ]))
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    /// Every card drawing this user reads the avatar from `UserPreferences`.
    /// It was only ever updated from the profile screen, so an avatar saved here
    /// sat in the database while the app kept showing the blank one.
    private func publishAvatar() {
        guard let avatar else { return }
        UserPreferences.shared.setAvatar(avatar.storedValue)
    }

    /// `$set` makes the country a person property in PostHog, so it can split
    /// any chart, not only these two events.
    private func analyticsProperties(_ base: [String: Any]) -> [String: Any] {
        var props = base
        props["home_country"] = country ?? "none"
        if let country { props["$set"] = ["home_country": country] }
        return props
    }

    private static var now: String {
        ISO8601DateFormatter().string(from: Date())
    }
}
