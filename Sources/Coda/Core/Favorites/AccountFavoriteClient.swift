import Foundation

/// One operation pipeline bound to one immutable account snapshot. No global provider routing.
@MainActor
final class AccountFavoriteClient {
    typealias Search = (String) async throws -> [Track]
    typealias Read = (String) async throws -> Bool
    typealias Write = (FavoriteSyncMatch) async throws -> Void

    let account: FavoriteSyncAccount
    private let validate: () throws -> Void
    private let search: Search
    private let read: Read
    private let write: Write

    init(account: FavoriteSyncAccount, validate: @escaping () throws -> Void,
         search: @escaping Search, read: @escaping Read, write: @escaping Write) {
        self.account = account
        self.validate = validate
        self.search = search
        self.read = read
        self.write = write
    }

    func isLiked(_ track: Track) async throws -> Bool {
        try check()
        guard track.provider == account.provider, let id = Self.nativeID(track) else {
            throw FavoriteSyncFailure.noMatch
        }
        return try await state(id)
    }

    func match(_ source: Track) async throws -> FavoriteSyncMatch {
        try check()
        guard let identity = SearchIdentity.song(source) else { throw FavoriteSyncFailure.noMatch }
        let keyword = [source.name, source.artists.first?.name ?? ""].filter { !$0.isEmpty }.joined(separator: " ")
        let candidates: [Track]
        do {
            candidates = try await search(keyword)
            try check()
        } catch {
            try check()
            if error is CancellationError { throw error }
            throw Self.failure(error)
        }
        var matches: [String: Track] = [:]
        for candidate in candidates where candidate.provider == account.provider {
            guard let nativeID = Self.nativeID(candidate), let other = SearchIdentity.song(candidate),
                  identity.matches(other) else { continue }
            // Search pages can repeat a native row; that is not a second recording.
            if matches[nativeID] == nil { matches[nativeID] = candidate }
        }
        guard !matches.isEmpty else { throw FavoriteSyncFailure.noMatch }
        guard matches.count == 1, let only = matches.first else { throw FavoriteSyncFailure.ambiguous }
        return FavoriteSyncMatch(track: only.value, nativeID: only.key)
    }

    func ensureLiked(_ match: FavoriteSyncMatch, onWillWrite: () throws -> Void = {}) async throws -> FavoriteSyncWriteResult {
        try check()
        guard match.track.provider == account.provider, Self.nativeID(match.track) == match.nativeID else {
            throw FavoriteSyncFailure.noMatch
        }
        // Authoritative remote read, never the optimistic Player/AccountStore liked-ID set.
        if try await state(match.nativeID) { return .alreadyLiked }
        try check()
        do {
            // No suspension between the final validation/dispatch notification and the write entry.
            try onWillWrite()
            // Exactly one set-to-true request. Provider primitives never toggle or retry writes.
            try await write(match)
            try check()
        } catch {
            try check()
            if error is CancellationError { throw error }
            throw Self.failure(error)
        }
        do {
            return try await state(match.nativeID) ? .confirmed : .acceptedUnconfirmed
        } catch {
            try check()
            if error is CancellationError { throw error }
            let failure = Self.failure(error)
            switch failure {
            case .needsLogin, .accountChanged: throw failure
            default: return .acceptedUnconfirmed
            }
        }
    }

    private func state(_ id: String) async throws -> Bool {
        try check()
        do {
            let value = try await read(id)
            try check()
            return value
        } catch {
            try check()
            if error is CancellationError { throw error }
            throw Self.failure(error)
        }
    }

    private func check() throws {
        try Task.checkCancellation()
        try validate()
    }

    static func nativeID(_ track: Track) -> String? {
        let raw: String?
        switch track.provider {
        case .netease: raw = track.id > 0 ? String(track.id) : nil
        case .qq: raw = track.platformSong?.qqMid
        case .kugou: raw = track.platformSong?.kugouHash?.lowercased()
        case .qishui: raw = track.platformSong?.qishui?.trackID
        case .bodian: raw = track.platformSong?.bodian?.musicID
        }
        guard let value = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }

    static func track(_ song: ProviderSong) -> Track {
        Track(id: song.id, song: song, artists: [ArtistRef(id: 0, name: song.artists)],
              album: AlbumRef(id: 0, name: song.album, picUrl: nil))
    }

    /// Keep persisted error text free of provider response bodies/credential-bearing URLs.
    static func failure(_ error: Error) -> FavoriteSyncFailure {
        if let value = error as? FavoriteSyncFailure { return value }
        if let value = error as? NeteaseAPIError {
            switch value {
            case .needLogin: return .needsLogin
            case .business(let code, _) where [301, 302].contains(code): return .needsLogin
            default: break
            }
        }
        if error is QQMusicSessionError { return .needsLogin }
        if let value = error as? QishuiError, case .expiredLogin = value { return .needsLogin }
        if let value = error as? BodianError, case .authRequired = value { return .needsLogin }
        if let value = error as? KugouPlaybackError {
            switch value {
            case .needsLogin, .loginExpired: return .needsLogin
            default: break
            }
        }
        return .transient("目标平台请求失败，请稍后重试")
    }
}
