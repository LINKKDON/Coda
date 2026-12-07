import Foundation

/// A non-secret account identity. sessionID is an opaque local generation, never a cookie/token.
struct FavoriteSyncAccount: Codable, Equatable, Hashable, Identifiable {
    let provider: MusicProvider
    let userID: String
    let sessionID: String
    var id: String { "\(provider.rawValue):\(userID)" }
}

struct FavoriteSyncSource: Codable, Equatable {
    let track: Track
    let account: FavoriteSyncAccount

    private enum CodingKeys: String, CodingKey { case track, account }
    init(track: Track, account: FavoriteSyncAccount) { self.track = track; self.account = account }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        track = try c.decode(Track.self, forKey: .track)
        account = try c.decode(FavoriteSyncAccount.self, forKey: .account)
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(FavoriteSyncJournalTrack(track: track), forKey: .track)
        try c.encode(account, forKey: .account)
    }
}

struct FavoriteSyncMatch: Codable, Equatable {
    let track: Track
    let nativeID: String

    private enum CodingKeys: String, CodingKey { case track, nativeID }
    init(track: Track, nativeID: String) { self.track = track; self.nativeID = nativeID }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        track = try c.decode(Track.self, forKey: .track)
        nativeID = try c.decode(String.self, forKey: .nativeID)
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(FavoriteSyncJournalTrack(track: track), forKey: .track)
        try c.encode(nativeID, forKey: .nativeID)
    }
}

enum FavoriteSyncWriteResult { case alreadyLiked, confirmed, acceptedUnconfirmed }
enum FavoriteSyncFailure: Error { case needsLogin, accountChanged, noMatch, ambiguous, unsupported, transient(String) }
enum FavoriteSyncOrigin: Equatable { case user, playback, sync }
enum FavoriteSyncStatus: String, Codable {
    case pending, matching, writing, alreadyLiked, confirmed, acceptedUnconfirmed
    case noMatch, ambiguous, needsLogin, failed, cancelled

    var isSuccess: Bool { self == .alreadyLiked || self == .confirmed }
}

struct FavoriteSyncEntry: Codable, Identifiable, Equatable {
    var id = UUID()
    let source: FavoriteSyncSource
    let target: FavoriteSyncAccount
    var match: FavoriteSyncMatch?
    var status: FavoriteSyncStatus = .pending
    var attempts = 0
    var createdAt = Date()
    var updatedAt = Date()
    var nextAttemptAt: Date?
    var message: String?
    var maxAttempts = 3
    /// An acknowledged/possibly interrupted write is verified by reads, not blindly replayed.
    var confirmationOnly = false
    var retryAllowed = true

    var canRetry: Bool {
        guard retryAllowed, attempts < maxAttempts else { return false }
        switch status {
        case .failed, .needsLogin, .noMatch, .ambiguous, .acceptedUnconfirmed: return true
        default: return false
        }
    }
}

@MainActor
protocol FavoriteSyncEnvironment {
    func accounts() -> [FavoriteSyncAccount]
    func account(for provider: MusicProvider) -> FavoriteSyncAccount?
    func isCurrent(_ account: FavoriteSyncAccount) -> Bool
    /// Must read authoritative remote state, never the optimistic UI liked-ID cache.
    func isLiked(_ track: Track, account: FavoriteSyncAccount) async throws -> Bool
    func match(_ source: Track, account: FavoriteSyncAccount) async throws -> FavoriteSyncMatch
    /// Invoke synchronously immediately before the actual set-to-true write, after any reads.
    /// A throwing callback cancels dispatch; there must be no suspension before the write call.
    func ensureLiked(_ match: FavoriteSyncMatch, account: FavoriteSyncAccount,
                     onWillWrite: @escaping @MainActor () throws -> Void) async throws -> FavoriteSyncWriteResult
}

/// Only the metadata/native identifiers needed to re-match and verify are persisted.
/// In particular, artwork URLs, signed URLs, freeSign and provider payloads stay out of the journal.
private struct FavoriteSyncJournalTrack: Encodable {
    let track: Track
    private enum CodingKeys: String, CodingKey { case id, name, ar, al, dt, platformSong }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(track.id, forKey: .id)
        try c.encode(track.name, forKey: .name)
        try c.encode(track.artists, forKey: .ar)
        try c.encode(AlbumRef(id: track.album.id, name: track.album.name, picUrl: nil), forKey: .al)
        try c.encode(track.durationMS, forKey: .dt)
        if let song = track.platformSong {
            let clean = ProviderSong(id: song.id, name: song.name, artists: song.artists,
                album: song.album, coverURL: nil, duration: song.duration, source: song.source,
                qqMid: song.qqMid, kugouHash: song.kugouHash,
                kugouAlbumAudioId: song.kugouAlbumAudioId, kugouMixSongID: song.kugouMixSongID,
                kugouAlbumId: song.kugouAlbumId,
                qishui: song.qishui.map { QishuiTrackReference(trackID: $0.trackID) },
                bodian: song.bodian.map { BodianTrackReference(musicID: $0.musicID) })
            try c.encode(clean, forKey: .platformSong)
        }
    }
}
