import AVFoundation
import MediaPlayer
import SwiftUI
import UIKit

struct QueueItem: Identifiable, Hashable {
    let id = UUID()
    let track: Track
}

enum RepeatMode {
    case off, all, one

    var next: RepeatMode {
        switch self {
        case .off: return .all
        case .all: return .one
        case .one: return .off
        }
    }
}

/// Plays YouTube's AAC streams with AVPlayer and owns the queue, shuffle/repeat,
/// the audio session, lock-screen info and remote commands.
@MainActor
final class PlayerService: ObservableObject {
    @Published private(set) var queue: [QueueItem] = []
    @Published private(set) var index: Int?
    @Published private(set) var isPlaying = false
    @Published private(set) var isBuffering = false
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var shuffle = false
    @Published private(set) var repeatMode: RepeatMode = .off
    @Published private(set) var artwork: UIImage?
    @Published private(set) var backdrop: Color = Color(white: 0.16)
    /// Where the queue came from ("Random Access Memories", "Radio · …").
    @Published private(set) var context = ""
    @Published var errorMessage: String?

    var current: Track? {
        guard let index, queue.indices.contains(index) else { return nil }
        return queue[index].track
    }

    var upNext: [QueueItem] {
        guard let index, index + 1 < queue.count else { return [] }
        return Array(queue[(index + 1)...])
    }

    private let player = AVPlayer()
    private let api: APIClient
    private let recents: RecentsStore
    private let stats: ListeningStats
    /// Player clock at the last tick, to count only time really listened.
    private var lastTick: (item: UUID, time: Double)?
    /// The queue in its original order while shuffle is on.
    private var unshuffled: [QueueItem]?
    private var timeObserver: Any?
    private var controlObservation: NSKeyValueObservation?
    private var statusObservation: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?
    private var artworkTask: Task<Void, Never>?
    private var loadTask: Task<Void, Never>?
    /// Queue item whose stream was already re-resolved once after a failure.
    private var retriedItem: UUID?
    /// Real length of the current stream, from its URL. AVPlayer reports twice
    /// that for YouTube's fragmented MP4s (header + fragments) and would play
    /// the second half as silence.
    private var streamLength: Double?

    init(api: APIClient, recents: RecentsStore, stats: ListeningStats) {
        self.api = api
        self.recents = recents
        self.stats = stats
        configureAudioSession()
        observePlayer()
        setupRemoteCommands()
    }

    // MARK: starting playback

    /// Replace the queue with `tracks` and start at `startAt`. `shuffled`
    /// starts shuffle mode with a random first song.
    func play(_ tracks: [Track], startAt: Int = 0, shuffled: Bool = false, context: String = "") {
        guard !tracks.isEmpty else { return }
        var items = tracks.map { QueueItem(track: $0) }
        self.context = context
        let start = min(max(startAt, 0), items.count - 1)
        if shuffled || shuffle {
            unshuffled = items
            let first = shuffled ? items.randomElement()! : items[start]
            var rest = items.filter { $0.id != first.id }
            rest.shuffle()
            items = [first] + rest
            shuffle = true
            queue = items
            load(at: 0)
        } else {
            unshuffled = nil
            queue = items
            load(at: start)
        }
    }

    func playNext(_ track: Track) {
        guard let index else { return play([track]) }
        let item = QueueItem(track: track)
        queue.insert(item, at: index + 1)
        unshuffled?.append(item)
        prefetchNext()
    }

    func addToQueue(_ track: Track) {
        guard index != nil else { return play([track]) }
        let item = QueueItem(track: track)
        queue.append(item)
        unshuffled?.append(item)
        if queue.count == (index ?? 0) + 2 { prefetchNext() }
    }

    /// Similar songs after `track`. If it is already playing, it keeps
    /// playing and only what comes after it is replaced.
    func startRadio(from track: Track) {
        Task {
            do {
                let similar = try await api.radio(track.id).filter { $0.id != track.id }
                let label = "Rádio · \(track.title)"
                if let index, current?.id == track.id {
                    let now = queue[index]
                    queue = [now] + similar.map { QueueItem(track: $0) }
                    unshuffled = nil
                    shuffle = false
                    self.index = 0
                    context = label
                    prefetchNext()
                } else {
                    play([track] + similar, context: label)
                }
            } catch {
                if !error.isCancellation { errorMessage = error.localizedDescription }
            }
        }
    }

    // MARK: transport

    func togglePlayPause() {
        isPlaying ? pause() : resume()
    }

    func resume() {
        if player.currentItem == nil {
            if let index { load(at: index) }
            return
        }
        activateSession()
        player.play()
    }

    func pause() {
        player.pause()
    }

    func next() {
        advance(automatic: false)
    }

    func previous() {
        guard let index else { return }
        if currentTime > 3 || index == 0 {
            seek(to: 0)
        } else {
            load(at: index - 1)
        }
    }

    func seek(to seconds: Double) {
        let target = max(0, min(seconds, duration > 0 ? duration : seconds))
        currentTime = target
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in self?.updateNowPlaying() }
        }
    }

    func jump(to queueIndex: Int) {
        load(at: queueIndex)
    }

    func toggleShuffle() {
        guard let index, queue.indices.contains(index) else {
            shuffle.toggle()
            return
        }
        let now = queue[index]
        if shuffle {
            if let original = unshuffled {
                queue = original
                self.index = original.firstIndex(of: now) ?? 0
            }
            unshuffled = nil
            shuffle = false
        } else {
            unshuffled = queue
            var rest = queue
            rest.remove(at: index)
            rest.shuffle()
            queue = [now] + rest
            self.index = 0
            shuffle = true
        }
        prefetchNext()
    }

    func cycleRepeat() {
        repeatMode = repeatMode.next
    }

    func moveUpcoming(from source: IndexSet, to destination: Int) {
        guard let index else { return }
        var upcoming = upNext
        upcoming.move(fromOffsets: source, toOffset: destination)
        queue = Array(queue[...index]) + upcoming
        prefetchNext()
    }

    func removeUpcoming(at offsets: IndexSet) {
        guard let index else { return }
        var upcoming = upNext
        let removed = Set(offsets.map { upcoming[$0].id })
        upcoming.remove(atOffsets: offsets)
        queue = Array(queue[...index]) + upcoming
        unshuffled?.removeAll { removed.contains($0.id) }
        prefetchNext()
    }

    // MARK: loading

    private func load(at i: Int, retry: Bool = false) {
        guard queue.indices.contains(i) else { return }
        let entry = queue[i]
        let track = entry.track
        index = i
        errorMessage = nil
        if !retry {
            currentTime = 0
            duration = Double(track.duration ?? 0)
            retriedItem = nil
            recents.add(track)
            loadArtwork(for: track)
        }
        let resumeAt = retry ? currentTime : 0
        player.pause()
        player.replaceCurrentItem(with: nil)
        isBuffering = true
        updateNowPlaying()

        loadTask?.cancel()
        loadTask = Task { [weak self] in
            do {
                if retry { await StreamResolver.shared.invalidate(track.id) }
                let url = try await StreamResolver.shared.url(for: track.id)
                guard !Task.isCancelled, let self, self.index == i, self.queue.indices.contains(i),
                      self.queue[i].id == entry.id else { return }
                self.start(url, resumeAt: resumeAt)
            } catch {
                guard !Task.isCancelled, let self, self.queue.indices.contains(i),
                      self.queue[i].id == entry.id else { return }
                self.isBuffering = false
                if !error.isCancellation {
                    self.errorMessage = "Skladbu nejde přehrát: \(error.localizedDescription)"
                }
            }
        }
    }

    private func start(_ url: URL, resumeAt: Double) {
        // AVURLAsset has no public API for headers; this key is the
        // long-standing way to send them with every (range) request.
        let headers = ["User-Agent": StreamResolver.userAgent]
        let asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 30
        streamLength = StreamResolver.length(url)
        if let streamLength {
            // ends the song (and posts didPlayToEndTime) where the music ends
            item.forwardPlaybackEndTime = CMTime(seconds: streamLength, preferredTimescale: 44_100)
            duration = streamLength
        }
        observe(item)
        player.replaceCurrentItem(with: item)
        if resumeAt > 1 {
            player.seek(to: CMTime(seconds: resumeAt, preferredTimescale: 600))
        }
        activateSession()
        player.play()
        updateNowPlaying()
        prefetchNext()
    }

    /// The stream failed (e.g. its URL expired): look it up again once.
    private func streamFailed(_ reason: String) {
        guard let index, queue.indices.contains(index) else { return }
        let id = queue[index].id
        if retriedItem != id {
            retriedItem = id
            load(at: index, retry: true)
        } else {
            isBuffering = false
            errorMessage = "Skladbu nejde přehrát: \(reason)"
        }
    }

    private func advance(automatic: Bool) {
        guard let index else { return }
        if index + 1 < queue.count {
            load(at: index + 1)
        } else if repeatMode == .all, !queue.isEmpty {
            load(at: 0)
        } else if automatic {
            // end of the queue: stop on the last song, ready to replay
            player.pause()
            seek(to: 0)
        }
    }

    private func itemEnded() {
        if repeatMode == .one {
            seek(to: 0)
            player.play()
        } else {
            advance(automatic: true)
        }
    }

    /// Look up the next song's stream now so it starts without a wait.
    private func prefetchNext() {
        guard let index, index + 1 < queue.count else { return }
        let id = queue[index + 1].track.id
        Task.detached(priority: .utility) { _ = try? await StreamResolver.shared.url(for: id) }
    }

    private func loadArtwork(for track: Track) {
        artworkTask?.cancel()
        artwork = nil
        guard let url = Covers.url(track.id) else { return }
        artworkTask = Task { [weak self] in
            let image = await ImagePipeline.shared.image(for: url)
            guard !Task.isCancelled, let self, self.current?.id == track.id else { return }
            self.artwork = image
            if let color = image?.backdropColor() {
                withAnimation(.easeInOut(duration: 0.6)) { self.backdrop = Color(uiColor: color) }
            }
            self.updateNowPlaying()
        }
    }

    // MARK: observation

    private func observePlayer() {
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main
        ) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time) }
        }
        controlObservation = player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] _, _ in
            Task { @MainActor in
                guard let self else { return }
                let status = self.player.timeControlStatus
                let playing = status != .paused
                self.isBuffering = status == .waitingToPlayAtSpecifiedRate
                if playing != self.isPlaying {
                    self.isPlaying = playing
                    self.updateNowPlaying()
                }
            }
        }
    }

    private func tick(_ time: CMTime) {
        let seconds = time.seconds
        if seconds.isFinite { currentTime = seconds }
        countListening(seconds)
        if streamLength == nil, let d = player.currentItem?.duration, d.isNumeric, d.seconds.isFinite,
           d.seconds > 0, abs(d.seconds - duration) > 0.5 {
            duration = d.seconds
            updateNowPlaying()
        }
    }

    /// Hands the time since the last tick to the stats, if the song really
    /// played through it (a seek or a pause in between counts nothing).
    private func countListening(_ seconds: Double) {
        guard seconds.isFinite, let index, queue.indices.contains(index) else { lastTick = nil; return }
        let entry = queue[index]
        defer { lastTick = (entry.id, seconds) }
        guard player.timeControlStatus == .playing, let last = lastTick, last.item == entry.id else { return }
        let delta = seconds - last.time
        // back at the start (repeat one, or scrubbed back): a new play
        if seconds < 3, last.time > 20 { stats.restart() }
        if delta > 0, delta < 2 {
            stats.listened(entry.track, item: entry.id, seconds: delta, duration: duration)
        }
    }

    private func observe(_ item: AVPlayerItem) {
        statusObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            guard item.status == .failed else { return }
            let reason = item.error?.localizedDescription ?? "neznámá chyba"
            Task { @MainActor in self?.streamFailed(reason) }
        }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.itemEnded() }
        }
    }

    // MARK: audio session

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, policy: .longFormAudio)
        let center = NotificationCenter.default
        center.addObserver(forName: AVAudioSession.interruptionNotification, object: session, queue: .main) { [weak self] note in
            let info = note.userInfo ?? [:]
            MainActor.assumeIsolated { self?.handleInterruption(info) }
        }
        center.addObserver(forName: AVAudioSession.routeChangeNotification, object: session, queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            MainActor.assumeIsolated {
                // headphones unplugged / Bluetooth gone: pause like every player does
                if raw.flatMap({ AVAudioSession.RouteChangeReason(rawValue: $0) }) == .oldDeviceUnavailable {
                    self?.pause()
                }
            }
        }
    }

    private func activateSession() {
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    private func handleInterruption(_ info: [AnyHashable: Any]) {
        guard let raw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        if type == .ended,
           let opts = info[AVAudioSessionInterruptionOptionKey] as? UInt,
           AVAudioSession.InterruptionOptions(rawValue: opts).contains(.shouldResume) {
            resume()
        }
    }

    // MARK: lock screen / Control Center

    private func setupRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.resume() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayPause() }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.next() }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previous() }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let position = event.positionTime
            Task { @MainActor in self?.seek(to: position) }
            return .success
        }
        center.skipForwardCommand.isEnabled = false
        center.skipBackwardCommand.isEnabled = false
    }

    private func updateNowPlaying() {
        guard let track = current else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        if let album = track.album { info[MPMediaItemPropertyAlbumTitle] = album }
        if let artwork { info[MPMediaItemPropertyArtwork] = Self.makeArtwork(artwork) }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    /// Built outside the main actor: the system calls the handler on a
    /// background queue.
    nonisolated private static func makeArtwork(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }
}
