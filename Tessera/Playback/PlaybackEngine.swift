import AVFoundation
import Observation

/// Drives live preview: one AVPlayer per video cell plus one for music, all started on the
/// same host-clock instant so cells stay in sync.
@MainActor
@Observable
final class PlaybackEngine {
    private(set) var isPlaying = false
    private(set) var currentTime: Double = 0
    private(set) var duration: Double = 0
    private(set) var players: [UUID: AVPlayer] = [:]

    @ObservationIgnored private var musicPlayer: AVPlayer?
    @ObservationIgnored private var keys: [UUID: CollageDocument.CellKey] = [:]
    @ObservationIgnored private var musicKey: MusicTrack?
    @ObservationIgnored private var musicPitchKey = true
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var clockHost: Double = 0
    @ObservationIgnored private var clockMedia: Double = 0
    @ObservationIgnored private var rebuildTask: Task<Void, Never>?

    func player(for cellID: UUID) -> AVPlayer? { players[cellID] }

    func sync(with doc: CollageDocument) {
        duration = doc.duration
        if currentTime > duration { currentTime = duration }
        rebuildTask?.cancel()
        rebuildTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            await self?.rebuild(doc)
        }
    }

    private func rebuild(_ doc: CollageDocument) async {
        let resume = isPlaying
        if resume { pause() }

        var next: [UUID: AVPlayer] = [:]
        for cell in doc.activeCells where cell.isVideo && !cell.clips.isEmpty {
            let key = CollageDocument.CellKey(id: cell.id, media: cell.media?.id, clips: cell.clips)
            if let p = players[cell.id], keys[cell.id] == key {
                next[cell.id] = p
                continue
            }
            guard let item = try? await CompositionBuilder.previewItem(for: cell, keepPitch: doc.keepPitch) else { continue }
            if Task.isCancelled { return }
            let p = players[cell.id] ?? Self.makePlayer()
            p.replaceCurrentItem(with: item)
            next[cell.id] = p
            keys[cell.id] = key
        }
        for (id, p) in players where next[id] == nil {
            p.replaceCurrentItem(with: nil)
            keys[id] = nil
        }
        players = next

        if doc.music != musicKey || doc.keepPitch != musicPitchKey {
            musicKey = doc.music
            musicPitchKey = doc.keepPitch
            if let music = doc.music, let item = try? await CompositionBuilder.musicPreviewItem(music, keepPitch: doc.keepPitch) {
                let p = musicPlayer ?? Self.makePlayer()
                p.replaceCurrentItem(with: item)
                musicPlayer = p
            } else {
                musicPlayer?.replaceCurrentItem(with: nil)
            }
        }

        let algorithm = CompositionBuilder.pitchAlgorithm(keepPitch: doc.keepPitch)
        for p in players.values { p.currentItem?.audioTimePitchAlgorithm = algorithm }
        applyVolumes(doc)
        seek(to: currentTime)
        if resume { play() }
    }

    func applyVolumes(_ doc: CollageDocument) {
        for cell in doc.activeCells {
            guard let p = players[cell.id] else { continue }
            p.volume = cell.volume
            p.isMuted = cell.muted
        }
    }

    private static func makePlayer() -> AVPlayer {
        let p = AVPlayer()
        p.automaticallyWaitsToMinimizeStalling = false
        p.actionAtItemEnd = .pause
        return p
    }

    private var allPlayers: [AVPlayer] {
        Array(players.values) + (musicPlayer.map { [$0] } ?? [])
    }

    private func itemDuration(_ p: AVPlayer) -> Double {
        let d = (p.currentItem?.asset as? AVComposition)?.duration.seconds ?? 0
        return d.isFinite ? d : 0
    }

    // MARK: Transport

    func togglePlay() { isPlaying ? pause() : play() }

    func play() {
        guard duration > 0.01 else { return }
        if currentTime >= duration - 0.03 { currentTime = 0 }
        let start = currentTime
        let host = CMTimeAdd(CMClockGetTime(CMClockGetHostTimeClock()), CMTime(seconds: 0.12, preferredTimescale: 1_000_000))
        for p in allPlayers where p.currentItem != nil {
            let d = itemDuration(p)
            if start < d - 0.02 {
                p.setRate(1, time: CompositionBuilder.cm(start), atHostTime: host)
            } else {
                p.pause()
                p.seek(to: CompositionBuilder.cm(max(0, d - 0.01)))
            }
        }
        clockHost = host.seconds
        clockMedia = start
        isPlaying = true

        timer?.invalidate()
        let t = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        let now = CMClockGetTime(CMClockGetHostTimeClock()).seconds
        let t = clockMedia + max(0, now - clockHost)
        if t >= duration {
            pause()
            currentTime = duration
        } else {
            currentTime = t
        }
    }

    func pause() {
        timer?.invalidate()
        timer = nil
        allPlayers.forEach { $0.pause() }
        isPlaying = false
    }

    /// Frame-accurate seek.
    func seek(to t: Double) { move(to: t, precise: true) }

    /// Fast, approximate seek for scrubbing.
    func scrub(to t: Double) { move(to: t, precise: false) }

    private func move(to t: Double, precise: Bool) {
        if isPlaying { pause() }
        currentTime = min(max(t, 0), duration)
        let tolerance = precise ? CMTime.zero : CMTime(seconds: 0.05, preferredTimescale: 600)
        for p in allPlayers where p.currentItem != nil {
            let local = min(currentTime, max(0, itemDuration(p) - 0.01))
            p.seek(to: CompositionBuilder.cm(local), toleranceBefore: tolerance, toleranceAfter: tolerance)
        }
    }

    func teardown() {
        pause()
        rebuildTask?.cancel()
        allPlayers.forEach { $0.replaceCurrentItem(with: nil) }
        players = [:]
        musicPlayer = nil
        keys = [:]
        musicKey = nil
    }
}
