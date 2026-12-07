import Foundation

/// Resolves only each platform's current live login, independently of browsing/aggregate selection.
/// Construction is intentionally inert: credentials are read only when the opted-in coordinator asks.
@MainActor
final class LiveFavoriteSyncEnvironment: FavoriteSyncEnvironment {
    private struct Session {
        let userID: String
        let authentication: [String: String]
        let generation: String
    }
    private struct Snapshot {
        let account: FavoriteSyncAccount
        let credentials: [String: String]
    }
    private var sessions: [MusicProvider: Session] = [:]

    init() {}

    func accounts() -> [FavoriteSyncAccount] {
        MusicProvider.allCases.compactMap { account(for: $0) }
    }

    func account(for provider: MusicProvider) -> FavoriteSyncAccount? {
        guard let userID = MusicAccountManager.shared.liveUserID(of: provider),
              let credentials = credentials(for: provider) else {
            sessions[provider] = nil
            return nil
        }
        let authentication = authentication(in: credentials, provider: provider)
        guard !authentication.isEmpty else { sessions[provider] = nil; return nil }
        let session: Session
        if let old = sessions[provider], old.userID == userID, old.authentication == authentication {
            session = old
        } else {
            session = Session(userID: userID, authentication: authentication, generation: UUID().uuidString)
            sessions[provider] = session
        }
        return FavoriteSyncAccount(provider: provider, userID: userID, sessionID: session.generation)
    }

    func isCurrent(_ account: FavoriteSyncAccount) -> Bool { self.account(for: account.provider) == account }

    func isLiked(_ track: Track, account: FavoriteSyncAccount) async throws -> Bool {
        guard track.provider == account.provider else { throw FavoriteSyncFailure.noMatch }
        return try await client(for: account, requiresTargetPermission: false).isLiked(track)
    }

    func match(_ source: Track, account: FavoriteSyncAccount) async throws -> FavoriteSyncMatch {
        try await client(for: account).match(source)
    }

    func ensureLiked(_ match: FavoriteSyncMatch, account: FavoriteSyncAccount,
                     onWillWrite: @escaping @MainActor () throws -> Void) async throws -> FavoriteSyncWriteResult {
        // Live providers notify at their mutation transport leaf, after all awaited preparation.
        try await client(for: account, onWillWrite: onWillWrite).ensureLiked(match)
    }

    private func validate(_ account: FavoriteSyncAccount) throws {
        try Task.checkCancellation()
        guard let current = self.account(for: account.provider) else { throw FavoriteSyncFailure.needsLogin }
        guard current == account else { throw FavoriteSyncFailure.accountChanged }
    }

    private func snapshot(for account: FavoriteSyncAccount) throws -> Snapshot {
        try validate(account)
        guard let value = credentials(for: account.provider) else { throw FavoriteSyncFailure.needsLogin }
        // Everything above is synchronous on MainActor; no await can change the login between checks/capture.
        return Snapshot(account: account, credentials: value)
    }

    private func client(for account: FavoriteSyncAccount, requiresTargetPermission: Bool = true,
                        onWillWrite: @escaping @MainActor () throws -> Void = {}) throws -> AccountFavoriteClient {
        let snapshot = try snapshot(for: account)
        let check: () throws -> Void = { [weak self] in
            guard let self else { throw FavoriteSyncFailure.accountChanged }
            // Read actual values synchronously; Combine-driven task cancellation can arrive later.
            let preferences = FavoriteSyncPreferences.shared
            guard preferences.enabled,
                  !requiresTargetPermission || preferences.isEnabled(account.provider) else { throw CancellationError() }
            try self.validate(account)
        }
        let requestGuard: () async throws -> Void = { try await MainActor.run { try check() } }
        let willWrite: () async throws -> Void = {
            try await MainActor.run { try check(); try onWillWrite() }
        }
        switch account.provider {
        case .netease:
            let api = NeteaseClient(configuration: .ephemeral, persistsCookies: false, favoriteRequestGuard: requestGuard)
            api.setCookies(snapshot.credentials)
            guard let uid = Int(account.userID), uid > 0 else { throw FavoriteSyncFailure.needsLogin }
            return AccountFavoriteClient(account: account, validate: check, search: { keyword in
                let data = try await api.eapi("/cloudsearch/pc",
                    ["s": keyword, "type": 1, "limit": 100, "offset": 0, "total": true], absorbResponseCookies: false)
                return try api.decoded(NeteaseAPI.SearchResponse.self, from: data).result?.songs ?? []
            }, read: { nativeID in
                let data = try await api.eapi("/song/like/get", ["uid": uid], absorbResponseCookies: false)
                let ids = try api.decoded(NeteaseAPI.LikelistResponse.self, from: data).ids
                return ids.contains { String($0) == nativeID }
            }, write: { match in
                let data = try await api.eapi("/radio/like",
                    ["alg": "itembased", "trackId": match.nativeID, "like": "true", "time": "3"], absorbResponseCookies: false, onWillWrite: willWrite)
                _ = try api.decoded(NeteaseAPI.CodeOnly.self, from: data)
            })
        case .qq:
            let auth = QQMusicAuth(persistsSession: false)
            auth.importCookies(snapshot.credentials, nickname: nil)
            guard auth.collectionCredential != nil else { throw FavoriteSyncFailure.needsLogin }
            let api = QQMusicAPI(configuration: .ephemeral, authentication: auth, favoriteRequestGuard: requestGuard)
            return AccountFavoriteClient(account: account, validate: check, search: { keyword in
                try await api.catalogSearch(keyword: keyword, type: .songs, limit: 100, offset: 0).songs.map(AccountFavoriteClient.track)
            }, read: { try await api.favoriteIsLiked(nativeID: $0) }, write: { match in
                guard let song = match.track.platformSong else { throw FavoriteSyncFailure.noMatch }
                try await api.favoriteEnsureLiked(song: song, onWillWrite: willWrite)
            })
        case .qishui:
            let api = QishuiMusicAPI(persistsSession: false, favoriteRequestGuard: requestGuard)
            try api.restore(snapshot.credentials)
            return AccountFavoriteClient(account: account, validate: check, search: { keyword in
                try await api.favoriteSearchSongs(keyword: keyword, limit: 100).map(AccountFavoriteClient.track)
            }, read: { try await api.favoriteIsLiked(nativeID: $0) }, write: { match in
                try await api.favoriteEnsureLiked(nativeID: match.nativeID, onWillWrite: willWrite)
            })
        case .kugou:
            let api = KugouMusicAPI(favoriteCredentials: snapshot.credentials, favoriteRequestGuard: requestGuard)
            return AccountFavoriteClient(account: account, validate: check, search: { keyword in
                try await api.favoriteSearchSongs(keyword: keyword, limit: 100).map(AccountFavoriteClient.track)
            }, read: { try await api.favoriteIsLiked(nativeID: $0) }, write: { match in
                guard let song = match.track.platformSong else { throw FavoriteSyncFailure.noMatch }
                try await api.favoriteEnsureLiked(song: song, onWillWrite: willWrite)
            })
        case .bodian:
            let api = BodianMusicAPI(persistsSession: false, deviceID: BodianMusicAPI.shared.deviceID,
                                     favoriteRequestGuard: requestGuard)
            try api.restore(snapshot.credentials)
            return AccountFavoriteClient(account: account, validate: check, search: { keyword in
                try await api.favoriteSearchSongs(keyword: keyword, limit: 100).map(AccountFavoriteClient.track)
            }, read: { try await api.favoriteIsLiked(nativeID: $0) }, write: { match in
                try await api.favoriteEnsureLiked(nativeID: match.nativeID, onWillWrite: willWrite)
            })
        }
    }

    private func credentials(for provider: MusicProvider) -> [String: String]? {
        switch provider {
        case .netease: return NeteaseClient.shared.isLoggedIn ? NeteaseClient.shared.authenticationCookies() : nil
        case .qq: return QQMusicAuth.shared.isLoggedIn ? QQMusicAuth.shared.exportedCredentials : nil
        case .qishui: return QishuiMusicAPI.shared.isLoggedIn ? QishuiMusicAPI.shared.exportedCredentials : nil
        case .kugou: return KugouMusicAuth.shared.isLoggedIn ? KugouMusicAuth.shared.exportedCredentials : nil
        case .bodian: return BodianMusicAPI.shared.isLoggedIn ? BodianMusicAPI.shared.exportedCredentials : nil
        }
    }

    /// Local equality only; the opaque generation, not this dictionary, leaves the environment.
    /// Cosmetic nickname/avatar/membership refreshes do not retire an otherwise identical login.
    private func authentication(in value: [String: String], provider: MusicProvider) -> [String: String] {
        let keys: Set<String>
        switch provider {
        case .netease: keys = ["MUSIC_U", "__csrf"]
        case .qq:
            keys = ["str_musicid", "qqmusic_uin", "uin", "wxuin", "pt2gguin", "p_uin", "wxopenid",
                    "musickey", "qqmusic_key", "qm_keyst", "music_key", "wxskey", "wx_skey", "p_skey", "skey",
                    "music_login_type", "tmeLoginType", "login_type"]
        case .qishui: keys = ["userid", "sessionid", "cookie"]
        case .kugou: keys = ["userid", "userId", "token"]
        case .bodian: keys = ["userid", "token"]
        }
        return value.filter { keys.contains($0.key) && !$0.value.isEmpty }
    }
}
