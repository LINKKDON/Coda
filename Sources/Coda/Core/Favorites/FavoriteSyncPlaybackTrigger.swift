import Foundation

/// Observes the existing playback clock without changing transport or reporting.
/// A requested play / resolved URL alone is not evidence that audio has started.
struct FavoriteSyncPlaybackTrigger {
    private(set) var originalTrack: Track?
    private var lastPosition: TimeInterval?
    private(set) var hasStarted = false

    mutating func prepare(_ track: Track, preservingOrigin: Bool = false) {
        if !preservingOrigin || originalTrack == nil { originalTrack = track }
        suspend()
    }

    /// Keep the logical identity across pauses, but require fresh progress on resume.
    mutating func suspend() {
        lastPosition = nil
        hasStarted = false
    }

    mutating func clear() {
        originalTrack = nil
        suspend()
    }

    /// A successful user like of the actual audio version is a distinct source event.
    /// It must still be the song that has audibly progressed, not an arbitrary list row.
    func likeSource(track: Track?, trackID: Int, advancing: Bool) -> Track? {
        guard hasStarted, advancing, let track, track.id == trackID else { return nil }
        return track
    }

    /// An unlike of the actual version also revokes the logical song's pending fan-out.
    /// This never sends unlike requests to any other platform.
    func unlikeTrackIDs(requestedID: Int, currentTrack: Track?) -> Set<Int> {
        guard currentTrack?.id == requestedID, let originalTrack else { return [requestedID] }
        return [requestedID, originalTrack.id]
    }

    mutating func sample(position: TimeInterval, advancing: Bool) -> Track? {
        guard position.isFinite, advancing else {
            lastPosition = nil
            return nil
        }
        let previous = lastPosition
        lastPosition = position
        guard !hasStarted, let previous, position > previous,
              position - previous <= 2, let originalTrack else { return nil }
        hasStarted = true
        return originalTrack
    }
}
