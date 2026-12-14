//
//  Analytics.swift
//  Tropka
//
//  Thin wrapper around PostHog. Nothing else in the app imports PostHog directly,
//  so the vendor stays swappable and every event name lives in one place.
//

import Foundation
import PostHog
import SwiftUI

enum Analytics {

    private(set) static var isEnabled = false

    // MARK: - Setup

    /// Called once from `TropkaApp.init()`.
    /// Reads POSTHOG_API_KEY / POSTHOG_HOST from Info.plist (fed by Secrets.xcconfig).
    /// If no key is configured the whole layer is a silent no-op — nothing breaks locally.
    static func start() {
        guard let key = infoValue("POSTHOG_API_KEY"),
              !key.isEmpty,
              !key.hasPrefix("YOUR_")
        else {
            #if DEBUG
            print("ℹ️ Analytics disabled: POSTHOG_API_KEY is not set in Secrets.xcconfig")
            #endif
            return
        }

        // The host is stored without a scheme because "//" starts a comment in .xcconfig files.
        let rawHost = infoValue("POSTHOG_HOST") ?? "eu.i.posthog.com"
        let host = rawHost.hasPrefix("http") ? rawHost : "https://\(rawHost)"

        let config = PostHogConfig(projectToken: key, host: host)

        config.captureApplicationLifecycleEvents = true  // installs, launches, foreground/background
        config.captureScreenViews = false                // SwiftUI: we send screens explicitly via .trackScreen()
        config.captureElementInteractions = false        // named events read far better than autocapture

        // Session replay — watch how people actually move through the app.
        //
        // Off in debug builds. Screenshot mode reaches into the view hierarchy to
        // capture each frame, and every capture makes SwiftUI log
        //
        //   Adding '_UIReparentingView' as a subview of UIHostingController.view
        //   is not supported and may result in a broken view hierarchy
        //
        // which is how it looked like a bug in our own presentation code. It is
        // PostHog's warning, it is harmless, and replay keeps working — but it
        // repeats on every snapshot and buries anything else in the console.
        // Nobody watches replays of a simulator anyway.
        #if DEBUG
        config.sessionReplay = false
        config.debug = true
        config.flushAt = 1  // see events in PostHog immediately while developing
        #else
        config.sessionReplay = true
        config.sessionReplayConfig.screenshotMode = true      // required for SwiftUI to render correctly
        config.sessionReplayConfig.maskAllTextInputs = true   // never record typing (passwords, emails)
        config.sessionReplayConfig.maskAllImages = false      // route/place photos are public content
        #endif

        PostHogSDK.shared.setup(config)
        isEnabled = true
    }

    private static func infoValue(_ key: String) -> String? {
        (Bundle.main.object(forInfoDictionaryKey: key) as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Identity

    /// Ties everything the anonymous session did to a real user id.
    static func identify(userID: String, properties: [String: Any] = [:]) {
        guard isEnabled else { return }
        PostHogSDK.shared.identify(userID, userProperties: properties)
    }

    /// Call on sign-out so the next person on this device is a separate user.
    static func reset() {
        guard isEnabled else { return }
        PostHogSDK.shared.reset()
    }

    // MARK: - Events

    static func screen(_ name: String, _ properties: [String: Any] = [:]) {
        guard isEnabled else { return }
        PostHogSDK.shared.screen(name, properties: properties)
    }

    static func track(_ event: Event, _ properties: [String: Any] = [:]) {
        guard isEnabled else { return }
        PostHogSDK.shared.capture(event.rawValue, properties: properties)
    }
}

// MARK: - Event catalogue

/// Every event the app can send, in one list. Names are snake_case and past-tense.
extension Analytics {
    enum Event: String {
        // Auth
        case signedUp           = "signed_up"
        case loggedIn           = "logged_in"
        case authFailed         = "auth_failed"
        case authModeToggled    = "auth_mode_toggled"
        case signedOut          = "signed_out"
        case passwordResetRequested = "password_reset_requested"
        case passwordResetCompleted = "password_reset_completed"
        case accountDeleted     = "account_deleted"

        // Navigation
        case tabSwitched        = "tab_switched"
        // How often people use the way back to the top of a tab — and so whether
        // anybody knows it is there.
        case tabReselected     = "tab_reselected"

        // Explore
        case exploreSearched    = "explore_searched"
        case exploreTagFiltered = "explore_tag_filtered"
        case exploreRefreshed   = "explore_refreshed"

        // Routes
        case routeOpened        = "route_opened"
        case routeSaved         = "route_saved"
        case routeUnsaved       = "route_unsaved"
        case routeWalked        = "route_walked"
        case routeUnwalked      = "route_unwalked"
        case onboardingFinished = "onboarding_finished"
        // Worth its own event: a skip rate that climbs says the setup
        // step is asking for something people do not want to give.
        case onboardingSkipped  = "onboarding_skipped"
        case reviewsJumped      = "reviews_jumped"
        case placeEdited        = "place_edited"
        case placeReviewSaved   = "place_review_saved"
        case placeReviewDeleted = "place_review_deleted"
        case placeNoteSaved     = "place_note_saved"
        case stopPickerModeChanged = "stop_picker_mode_changed"
        case tipSaved           = "tip_saved"
        case tipDeleted         = "tip_deleted"
        case pushPermissionAnswered = "push_permission_answered"
        case pushOpened         = "push_opened"
        case routeMapOpened     = "route_map_opened"
        case routeStopStepped   = "route_stop_stepped"
        case routeStopOpened    = "route_stop_opened"
        case navigationStarted  = "navigation_started"

        // Route editor
        case routeEditorOpened  = "route_editor_opened"
        case routeCreated       = "route_created"
        case routeUpdated       = "route_updated"
        case routeDeleted       = "route_deleted"
        case routeStatusChanged = "route_status_changed"
        case routeDescriptionOpened = "route_description_opened"
        case routeStopAdded     = "route_stop_added"
        case routeStopAppended  = "route_stop_appended"
        case placeAddedToDraft  = "place_added_to_draft"

        // Reviews
        case reviewFormOpened   = "review_form_opened"
        case reviewSubmitted    = "review_submitted"
        case reviewDeleted      = "review_deleted"

        // Places catalogue
        case placeOpened            = "place_opened"
        case placesSearched         = "places_searched"
        case categoryOpened         = "category_opened"
        case placeLinkOpened        = "place_link_opened"

        // Narration
        // "Requested" is the tap on Listen, "started" is audio actually coming
        // out. The gap between the two shows how many people the wait loses —
        // the first listener of a place sits through the recording.
        case narrationRequested     = "narration_requested"
        case narrationStarted       = "narration_started"
        case narrationCompleted     = "narration_completed"
        case narrationFailed        = "narration_failed"
        /// Cut off by closing the place card, not by the user pressing pause.
        case narrationStopped       = "narration_stopped"

        // Map
        case mapSearched        = "map_searched"
        case mapPinTapped       = "map_pin_tapped"
        case mapPlaceExpanded   = "map_place_expanded"
        case mapFiltersOpened   = "map_filters_opened"
        case mapFiltersApplied  = "map_filters_applied"
        case mapZoomed          = "map_zoomed"
        case mapGroupOpened     = "map_group_opened"
        case placeRouteTapped   = "place_related_route_tapped"

        // Tips
        case tipOpened          = "tip_opened"
        case tipPageViewed      = "tip_page_viewed"
        case tipPlaceOpened     = "tip_place_opened"
        case tipRouteStarted    = "tip_route_started"

        // Profile & settings
        case profileTabSwitched = "profile_tab_switched"
        case profileShared      = "profile_shared"
        case settingsSaved      = "settings_saved"
        case avatarChanged      = "avatar_changed"
    }

    /// Where a route was opened from — lets us compare Explore vs Map vs Profile as entry points.
    enum Source: String {
        case explore
        case map
        case profile
        case placeSheet = "place_sheet"
    }
}

// MARK: - SwiftUI helpers

extension View {
    /// Sends a screen view when this view appears.
    func trackScreen(_ name: String, _ properties: [String: Any] = [:]) -> some View {
        onAppear { Analytics.screen(name, properties) }
    }
}
