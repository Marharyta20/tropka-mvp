import AVFoundation
import Combine
import MediaPlayer

/// Plays the spoken story of a place.
///
/// One player for the whole app, because there is one pair of ears: starting a
/// narration anywhere stops whatever was playing, and every Listen button on
/// every screen reflects the same state.
///
/// Playback deliberately survives leaving the screen and locking the phone —
/// the point of a narration is to listen while walking, not while holding the
/// phone up. The `audio` background mode in Info.plist is what allows that, and
/// the lock-screen controls registered here are the way to pause it from a
/// pocket.
@MainActor
final class NarrationPlayer: ObservableObject {
    static let shared = NarrationPlayer()

    enum Phase: Equatable {
        case idle
        /// Fetching the audio — or, for the first listener of a place, waiting
        /// for it to be recorded.
        case loading
        case playing
        case paused
        case failed
    }

    /// The place the player is currently busy with, in any phase but `.idle`.
    @Published private(set) var placeID: Int?
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var narration: Narration?

    private var player: AVPlayer?
    private var observers = Set<AnyCancellable>()
    private var loadTask: Task<Void, Never>?
    private var surface = ""
    private var hasStartedPlaying = false

    private init() {
        registerRemoteCommands()
    }

    // MARK: - Reading state

    /// The phase as one particular place's button should show it: every place
    /// except the active one is idle.
    func displayPhase(for placeID: Int) -> Phase {
        self.placeID == placeID ? phase : .idle
    }

    func loadedNarration(for placeID: Int) -> Narration? {
        narration?.placeID == placeID ? narration : nil
    }

    // MARK: - Control

    /// The single action behind every Listen button.
    /// - Parameter surface: where the button lives, for analytics.
    func toggle(placeID: Int, title: String, surface: String) {
        guard self.placeID == placeID else {
            start(placeID: placeID, title: title, surface: surface)
            return
        }
        switch phase {
        case .playing:        pause()
        case .paused:         resume()
        case .loading:        stop()
        case .idle, .failed:  start(placeID: placeID, title: title, surface: surface)
        }
    }

    func stop() {
        tearDown()
        placeID = nil
        narration = nil
        phase = .idle
    }

    /// Stops the player only if it is busy with this place, so closing one
    /// place's card never cuts off a story started somewhere else.
    func stop(ifPlaying placeID: Int) {
        guard self.placeID == placeID, phase != .idle else { return }
        Analytics.track(.narrationStopped, ["place_id": placeID, "surface": surface])
        stop()
    }

    private func pause() {
        player?.pause()
        phase = .paused
    }

    private func resume() {
        guard phase == .paused else { return }
        player?.play()
    }

    // MARK: - Loading and playing

    private func start(placeID: Int, title: String, surface: String) {
        tearDown()
        self.placeID = placeID
        self.surface = surface
        narration = nil
        phase = .loading
        Analytics.track(.narrationRequested, ["place_id": placeID, "surface": surface])

        loadTask = Task { [weak self] in
            do {
                let narration = try await NarrationService.shared.narration(placeID: placeID)
                // The user may have tapped another place, or stop, while this
                // was in flight; a late answer must not start talking.
                guard let self, !Task.isCancelled, self.placeID == placeID else { return }
                self.play(narration, title: title)
            } catch {
                guard let self, !Task.isCancelled, self.placeID == placeID else { return }
                self.fail(reason: String(describing: error))
            }
        }
    }

    private func play(_ narration: Narration, title: String) {
        self.narration = narration

        // `.playback` so the story is heard with the ring switch on silent —
        // somebody who pressed Listen wants to hear it. `.spokenAudio` makes
        // other apps' music pause rather than talk over the narrator.
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio)
        try? session.setActive(true)

        let item = AVPlayerItem(url: narration.audioURL)
        let player = AVPlayer(playerItem: item)
        self.player = player

        // The player is the source of truth for playing/paused: it also pauses
        // by itself, for a phone call or when headphones are unplugged.
        player.publisher(for: \.timeControlStatus)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in self?.playerChanged(to: status) }
            .store(in: &observers)

        item.publisher(for: \.status)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in
                if status == .failed { self?.fail(reason: "playback") }
            }
            .store(in: &observers)

        NotificationCenter.default
            .publisher(for: .AVPlayerItemDidPlayToEndTime, object: item)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.finished() }
            .store(in: &observers)

        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyArtist: "Tropka"
        ]

        player.play()
    }

    private func playerChanged(to status: AVPlayer.TimeControlStatus) {
        guard placeID != nil, phase != .failed else { return }
        switch status {
        case .playing:
            phase = .playing
            if !hasStartedPlaying {
                hasStartedPlaying = true
                Analytics.track(.narrationStarted, [
                    "place_id": placeID ?? 0,
                    "surface": surface,
                    "text_source": narration?.isEditorial == true ? "editorial" : "wikipedia"
                ])
            }
        case .paused:
            // Before the first frame the player also reports "paused"; that is
            // still loading, not a pause the user asked for.
            if phase == .playing { phase = .paused }
        default:
            break
        }
    }

    private func finished() {
        Analytics.track(.narrationCompleted, ["place_id": placeID ?? 0, "surface": surface])
        stop()
    }

    private func fail(reason: String) {
        Analytics.track(.narrationFailed, [
            "place_id": placeID ?? 0,
            "surface": surface,
            "reason": reason
        ])
        tearDown()
        // placeID stays, so the button that was tapped is the one showing the error.
        phase = .failed
    }

    private func tearDown() {
        loadTask?.cancel()
        loadTask = nil
        observers.removeAll()
        hasStartedPlaying = false

        guard let player else { return }
        player.pause()
        self.player = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        // Hand the audio session back, so music the narration interrupted resumes.
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    // MARK: - Lock screen

    private func registerRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()

        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.resume() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                if self?.phase == .playing { self?.pause() }
            }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                switch self.phase {
                case .playing: self.pause()
                case .paused:  self.resume()
                default:       break
                }
            }
            return .success
        }
    }
}
