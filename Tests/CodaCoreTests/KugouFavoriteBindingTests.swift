import Foundation
import Testing
@testable import CodaCore

private enum KugouFavoriteFixtureError: Error {
    case sessionChanged
    case unexpectedRequest
}

private struct KugouFavoriteCapturedRequest {
    let request: URLRequest
    let query: [String: String]
    let body: [String: Any]

    init(_ request: URLRequest) throws {
        self.request = request
        query = Dictionary(uniqueKeysWithValues: (URLComponents(url: try #require(request.url), resolvingAgainstBaseURL: false)?.queryItems ?? [])
            .map { ($0.name, $0.value ?? "") })
        var bytes = request.httpBody ?? Data()
        if bytes.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                bytes.append(contentsOf: buffer.prefix(count))
            }
        }
        body = (try? JSONSerialization.jsonObject(with: bytes) as? [String: Any]) ?? [:]
    }

    var path: String { request.url?.path ?? "" }
}

private final class KugouFavoriteFixtureState: @unchecked Sendable {
    let token = "favorite-fixture-\(UUID().uuidString)"
    private let lock = NSLock()
    private var captured: [KugouFavoriteCapturedRequest] = []
    private var checks = 0
    private var writeDispatches = 0
    private var sessionMatches = true
    var reply: ((KugouFavoriteCapturedRequest, Int) throws -> [String: Any])?

    var credentials: [String: String] {
        ["userid": "123", "token": token, "KUGOU_API_MID": "fixture-mid", "dfid": "fixture-dfid"]
    }

    var requests: [KugouFavoriteCapturedRequest] {
        lock.lock(); defer { lock.unlock() }
        return captured
    }

    var guardCount: Int {
        lock.lock(); defer { lock.unlock() }
        return checks
    }

    var writeDispatchCount: Int {
        lock.lock(); defer { lock.unlock() }
        return writeDispatches
    }

    func markWillWrite() {
        lock.lock(); defer { lock.unlock() }
        writeDispatches += 1
    }

    func replaceLiveSession() {
        lock.lock(); defer { lock.unlock() }
        sessionMatches = false
    }

    func checkSession() throws {
        lock.lock(); defer { lock.unlock() }
        checks += 1
        guard sessionMatches else { throw KugouFavoriteFixtureError.sessionChanged }
    }

    func response(to request: KugouFavoriteCapturedRequest) throws -> [String: Any] {
        lock.lock()
        captured.append(request)
        let index = captured.count
        lock.unlock()
        guard let reply else { throw KugouFavoriteFixtureError.unexpectedRequest }
        return try reply(request, index)
    }
}

private final class KugouFavoriteFixtureRegistry: @unchecked Sendable {
    static let shared = KugouFavoriteFixtureRegistry()
    private let lock = NSLock()
    private var states: [String: KugouFavoriteFixtureState] = [:]

    func insert(_ state: KugouFavoriteFixtureState) {
        lock.lock(); defer { lock.unlock() }
        states[state.token] = state
    }

    func remove(_ state: KugouFavoriteFixtureState) {
        lock.lock(); defer { lock.unlock() }
        states[state.token] = nil
    }

    func state(for token: String) -> KugouFavoriteFixtureState? {
        lock.lock(); defer { lock.unlock() }
        return states[token]
    }
}

/// Always intercepts requests; a missing fixture fails locally rather than using
/// the network. Each test has a unique fake token and independent capture state.
private final class KugouFavoriteFixture: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        do {
            let captured = try KugouFavoriteCapturedRequest(request)
            guard let state = KugouFavoriteFixtureRegistry.shared.state(for: captured.query["token"] ?? "") else {
                throw KugouFavoriteFixtureError.unexpectedRequest
            }
            let response = try state.response(to: captured)
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: try #require(request.url), statusCode: 200,
                httpVersion: nil, headerFields: ["Content-Type": "application/json"])!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: try JSONSerialization.data(withJSONObject: response))
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

@Suite("Kugou favorite account binding")
struct KugouFavoriteBindingTests {
    private func configuration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [KugouFavoriteFixture.self]
        return config
    }

    private func api(_ state: KugouFavoriteFixtureState, credentials: [String: String]? = nil) -> KugouMusicAPI {
        KugouMusicAPI(configuration: configuration(), favoriteCredentials: credentials ?? state.credentials,
            favoriteRequestGuard: {
                await Task.yield() // The caller may hop to its MainActor environment.
                try state.checkSession()
            })
    }

    private func likedList() -> [String: Any] {
        ["listid": 17, "name": "我喜欢", "type": 0]
    }

    private func page(_ key: String, _ rows: [[String: Any]], total: Int? = nil) -> [String: Any] {
        var data: [String: Any] = [key: rows]
        if let total { data["total"] = total }
        return ["status": 1, "error_code": 0, "data": data]
    }

    private func song() -> ProviderSong {
        ProviderSong(id: -99, name: "Fixture Title", artists: "Fixture Artist", album: "Fixture Album", coverURL: nil,
            duration: 123, source: .kugou, kugouHash: "HASH-TARGET", kugouAlbumAudioId: "477417208",
            kugouMixSongID: "955566677", kugouAlbumId: "67026620")
    }

    @Test func everyPlaylistAndSongPageUsesTheCapturedAccountAndBothGuards() async throws {
        let state = KugouFavoriteFixtureState()
        KugouFavoriteFixtureRegistry.shared.insert(state)
        defer { KugouFavoriteFixtureRegistry.shared.remove(state) }
        state.reply = { request, _ in
            let pageNumber = Int(request.query["page"] ?? "")
            if request.path == "/v7/get_all_list" {
                return page("lists", pageNumber == 1 ? [["listid": 16, "name": "Other", "type": 0]] : [likedList()], total: 2)
            }
            #expect(request.path == "/v4/get_list_all_file")
            return page("songs", [["hash": pageNumber == 1 ? "HASH-FIRST" : "HASH-TARGET", "name": "Artist - Track"]], total: 2)
        }
        var credentials = state.credentials
        let bound = api(state, credentials: credentials)
        credentials["userid"] = "999"
        credentials["token"] = "replacement-token"
        #expect(try await bound.favoriteIsLiked(nativeID: "hash-target"))
        #expect(state.requests.map(\.path) == ["/v7/get_all_list", "/v7/get_all_list", "/v4/get_list_all_file", "/v4/get_list_all_file"])
        #expect(state.guardCount == state.requests.count * 2)
        for request in state.requests {
            #expect(request.query["userid"] == "123")
            #expect(request.query["token"] == state.token)
            #expect(request.query["mid"] == "fixture-mid")
            #expect(request.query["dfid"] == "fixture-dfid")
            #expect(request.request.value(forHTTPHeaderField: "Cookie") == "userid=123; token=\(state.token); KUGOU_API_MID=fixture-mid; dfid=fixture-dfid")
            #expect(request.body["userid"] as? Int == 123)
            #expect(request.body["token"] as? String == state.token)
        }
    }

    @Test func explicitEmptyPageEndsPaginationWhenTheServiceOmitsTotals() async throws {
        let state = KugouFavoriteFixtureState()
        KugouFavoriteFixtureRegistry.shared.insert(state)
        defer { KugouFavoriteFixtureRegistry.shared.remove(state) }
        state.reply = { request, _ in
            let first = request.query["page"] == "1"
            if request.path == "/v7/get_all_list" { return page("lists", first ? [likedList()] : []) }
            return page("songs", first ? [["hash": "first", "name": "Track"]] : [])
        }
        #expect(try await api(state).favoriteIsLiked(nativeID: "absent") == false)
        #expect(state.requests.count == 4)
        #expect(state.guardCount == 8)
    }

    @Test func ensureLikedSendsExactlyOnePositiveWriteWithOriginalRecordingMetadata() async throws {
        let state = KugouFavoriteFixtureState()
        KugouFavoriteFixtureRegistry.shared.insert(state)
        defer { KugouFavoriteFixtureRegistry.shared.remove(state) }
        state.reply = { request, _ in
            if request.path == "/v7/get_all_list" { return page("lists", [likedList()], total: 1) }
            #expect(request.path == "/v6/add_song")
            #expect(request.body["listid"] as? Int == 17)
            let resource = try #require((request.body["data"] as? [[String: Any]])?.first)
            #expect(resource["hash"] as? String == "HASH-TARGET")
            #expect(resource["name"] as? String == "Fixture Artist - Fixture Title")
            #expect(resource["album_id"] as? Int == 67026620)
            #expect(resource["mixsongid"] as? Int == 955566677) // Not the distinct album-audio ID.
            return ["status": 1, "error_code": 0]
        }
        // The old shared/default resource mapping remains unchanged; only the
        // new bound-favorite path gives the explicit mix-song ID precedence.
        #expect(try KugouMusicAPI.playlistSongResource(song())["mixsongid"] as? Int == 477417208)
        try await api(state).favoriteEnsureLiked(song: song(), onWillWrite: {
            #expect(state.requests.map(\.path) == ["/v7/get_all_list"])
            #expect(state.guardCount == 3) // The mutation's pre-request guard has passed.
            state.markWillWrite()
        })
        #expect(state.requests.map(\.path) == ["/v7/get_all_list", "/v6/add_song"])
        #expect(state.guardCount == 4)
        #expect(state.writeDispatchCount == 1)
    }

    @Test func replacingTheLiveSessionDuringAResponseStopsLaterPagesAndTheWrite() async throws {
        let state = KugouFavoriteFixtureState()
        KugouFavoriteFixtureRegistry.shared.insert(state)
        defer { KugouFavoriteFixtureRegistry.shared.remove(state) }
        state.reply = { _, _ in
            state.replaceLiveSession()
            return page("lists", [likedList()], total: 2)
        }
        await #expect(throws: KugouFavoriteFixtureError.self) { try await api(state).favoriteEnsureLiked(song: song()) }
        #expect(state.requests.count == 1)
        #expect(state.guardCount == 2)
    }

    @Test func localDeviceRegistrationKeepsTheSnapshotAndItsReturnedDFID() async throws {
        let state = KugouFavoriteFixtureState()
        KugouFavoriteFixtureRegistry.shared.insert(state)
        defer { KugouFavoriteFixtureRegistry.shared.remove(state) }
        var credentials = state.credentials
        credentials["dfid"] = nil
        state.reply = { request, _ in
            #expect(request.query["userid"] == "123")
            #expect(request.query["token"] == state.token)
            #expect(request.query["mid"] == "fixture-mid")
            if request.path == "/v7/get_all_list" { return page("lists", [likedList()], total: 1) }
            if request.path == "/risk/v2/r_register_dev" {
                #expect(request.query["dfid"] == "-")
                return ["status": 1, "data": ["dfid": "registered-snapshot-dfid"]]
            }
            #expect(request.path == "/v6/add_song")
            #expect(request.query["dfid"] == "registered-snapshot-dfid")
            #expect(request.request.value(forHTTPHeaderField: "Cookie")?.contains("dfid=registered-snapshot-dfid") == true)
            return ["status": 1, "error_code": 0]
        }
        try await api(state, credentials: credentials).favoriteEnsureLiked(song: song(), onWillWrite: {
            #expect(state.requests.map(\.path) == ["/v7/get_all_list", "/risk/v2/r_register_dev"])
            #expect(state.guardCount == 5)
            state.markWillWrite()
        })
        #expect(state.requests.map(\.path) == ["/v7/get_all_list", "/risk/v2/r_register_dev", "/v6/add_song"])
        #expect(state.guardCount == 6)
        #expect(state.writeDispatchCount == 1)
        #expect(credentials["dfid"] == nil)
    }

    @Test func sessionReplacementDuringRegistrationPreventsTheFavoriteWrite() async throws {
        let state = KugouFavoriteFixtureState()
        KugouFavoriteFixtureRegistry.shared.insert(state)
        defer { KugouFavoriteFixtureRegistry.shared.remove(state) }
        var credentials = state.credentials
        credentials["dfid"] = nil
        state.reply = { request, _ in
            if request.path == "/v7/get_all_list" { return page("lists", [likedList()], total: 1) }
            #expect(request.path == "/risk/v2/r_register_dev")
            state.replaceLiveSession()
            return ["status": 1, "data": ["dfid": "discarded-dfid"]]
        }
        await #expect(throws: KugouFavoriteFixtureError.self) {
            try await api(state, credentials: credentials).favoriteEnsureLiked(song: song(), onWillWrite: { state.markWillWrite() })
        }
        #expect(state.requests.map(\.path) == ["/v7/get_all_list", "/risk/v2/r_register_dev"])
        #expect(state.guardCount == 4)
        #expect(state.writeDispatchCount == 0)
    }

    @Test func cancellationAfterAnAwaitPreventsSubsequentPagesAndWrites() async throws {
        let state = KugouFavoriteFixtureState()
        KugouFavoriteFixtureRegistry.shared.insert(state)
        defer { KugouFavoriteFixtureRegistry.shared.remove(state) }
        state.reply = { _, _ in page("lists", [likedList()], total: 2) }
        let bound = KugouMusicAPI(configuration: configuration(), favoriteCredentials: state.credentials,
            favoriteRequestGuard: {
                try state.checkSession()
                if state.guardCount == 2 { withUnsafeCurrentTask { $0?.cancel() } }
            })
        let operation = Task {
            try await bound.favoriteEnsureLiked(song: song(), onWillWrite: { state.markWillWrite() })
        }
        await #expect(throws: CancellationError.self) { try await operation.value }
        #expect(state.requests.count == 1)
        #expect(state.guardCount == 2)
        #expect(state.writeDispatchCount == 0)
    }

    @Test func mutationPreRequestGuardCanStopDispatchBeforeTheCallback() async throws {
        let state = KugouFavoriteFixtureState()
        KugouFavoriteFixtureRegistry.shared.insert(state)
        defer { KugouFavoriteFixtureRegistry.shared.remove(state) }
        state.reply = { request, _ in
            #expect(request.path == "/v7/get_all_list")
            return page("lists", [likedList()], total: 1)
        }
        let bound = KugouMusicAPI(configuration: configuration(), favoriteCredentials: state.credentials,
            favoriteRequestGuard: {
                try state.checkSession()
                if state.guardCount == 3 { throw CancellationError() }
            })
        await #expect(throws: CancellationError.self) {
            try await bound.favoriteEnsureLiked(song: song(), onWillWrite: { state.markWillWrite() })
        }
        #expect(state.requests.count == 1)
        #expect(state.guardCount == 3)
        #expect(state.writeDispatchCount == 0)
    }

    @Test func aThrowingDispatchCallbackPreventsTheActualMutationPost() async throws {
        let state = KugouFavoriteFixtureState()
        KugouFavoriteFixtureRegistry.shared.insert(state)
        defer { KugouFavoriteFixtureRegistry.shared.remove(state) }
        state.reply = { request, _ in
            #expect(request.path == "/v7/get_all_list")
            return page("lists", [likedList()], total: 1)
        }
        await #expect(throws: CancellationError.self) {
            try await api(state).favoriteEnsureLiked(song: song(), onWillWrite: {
                state.markWillWrite()
                throw CancellationError()
            })
        }
        #expect(state.requests.count == 1)
        #expect(state.guardCount == 3)
        #expect(state.writeDispatchCount == 1)
    }

    @Test func theDispatchCallbackCanRejectAChangedSessionBeforeMarkingDispatch() async throws {
        let state = KugouFavoriteFixtureState()
        KugouFavoriteFixtureRegistry.shared.insert(state)
        defer { KugouFavoriteFixtureRegistry.shared.remove(state) }
        state.reply = { request, _ in
            #expect(request.path == "/v7/get_all_list")
            return page("lists", [likedList()], total: 1)
        }
        await #expect(throws: KugouFavoriteFixtureError.self) {
            try await api(state).favoriteEnsureLiked(song: song(), onWillWrite: {
                await Task.yield()
                state.replaceLiveSession()
                try state.checkSession() // Mirrors Live's final atomic check before marking.
                state.markWillWrite()
            })
        }
        #expect(state.requests.count == 1)
        #expect(state.guardCount == 4)
        #expect(state.writeDispatchCount == 0)
    }

    @Test func legacyAddSongsKeepsItsTransportAndIgnoresTheFavoriteDispatchHook() async throws {
        let state = KugouFavoriteFixtureState()
        KugouFavoriteFixtureRegistry.shared.insert(state)
        defer { KugouFavoriteFixtureRegistry.shared.remove(state) }
        state.reply = { request, _ in
            #expect(request.path == "/v6/add_song")
            return ["status": 1, "error_code": 0]
        }
        let legacy = KugouMusicAPI(configuration: configuration(), playlistCredentials: state.credentials)
        try await legacy.addSongs(listID: 17, songs: [song()], onWillWrite: { state.markWillWrite() })
        #expect(state.requests.count == 1)
        #expect(state.guardCount == 0)
        #expect(state.writeDispatchCount == 0)
    }

    @Test func boundSearchPaginatesUsingOnlySnapshotHeadersAndDoesNotSwallowGuardErrors() async throws {
        let state = KugouFavoriteFixtureState()
        KugouFavoriteFixtureRegistry.shared.insert(state)
        defer { KugouFavoriteFixtureRegistry.shared.remove(state) }
        state.reply = { request, _ in
            #expect(request.path == "/v2/search/song")
            #expect(request.query["appid"] == "1005")
            #expect(request.query["userid"] == "123")
            #expect(request.query["token"] == state.token)
            #expect(request.query["dfid"] == "fixture-dfid")
            #expect(request.request.value(forHTTPHeaderField: "Cookie")?.contains("token=\(state.token)") == true)
            return page("lists", [["FileHash": "HASH-\(request.query["page"] ?? "")", "SongName": "Title", "SingerName": "Artist"]], total: 2)
        }
        let bound = api(state)
        #expect(try await bound.favoriteSearchSongs(keyword: "Fixture", limit: 2).count == 2)
        #expect(state.requests.count == 2)
        #expect(state.guardCount == 4)
        state.replaceLiveSession()
        await #expect(throws: KugouFavoriteFixtureError.self) { try await bound.favoriteSearchSongs(keyword: "Again") }
        #expect(state.requests.count == 2)
    }

    @Test func malformedIncompleteOrRepeatedPagesNeverBecomeANegativeMembership() async throws {
        for scenario in 0..<6 {
            let state = KugouFavoriteFixtureState()
            KugouFavoriteFixtureRegistry.shared.insert(state)
            defer { KugouFavoriteFixtureRegistry.shared.remove(state) }
            state.reply = { request, _ in
                if request.path == "/v7/get_all_list" {
                    if scenario == 0 { return ["status": 1, "data": ["unrelated": [["listid": 17]]]] }
                    if scenario == 1 { return ["status": 0, "error_code": 20001, "data": ["lists": []]] }
                    return page("lists", [likedList()], total: 1)
                }
                switch scenario {
                case 2: return page("songs", [["name": "Missing hash"]], total: 1)
                case 3: return page("songs", request.query["page"] == "1" ? [["hash": "first"]] : [], total: 2)
                case 4: return page("songs", [["hash": "same"]])
                default: return ["status": 1, "data": ["songs": "not an array"]]
                }
            }
            await #expect(throws: Error.self) { try await api(state).favoriteIsLiked(nativeID: "absent") }
            #expect(state.requests.allSatisfy { $0.path != "/v6/add_song" })
        }
    }

    @Test func transportFailuresStillRunThePostRequestSessionGuard() async throws {
        let state = KugouFavoriteFixtureState()
        KugouFavoriteFixtureRegistry.shared.insert(state)
        defer { KugouFavoriteFixtureRegistry.shared.remove(state) }
        state.reply = { _, _ in
            state.replaceLiveSession()
            throw URLError(.networkConnectionLost)
        }
        await #expect(throws: KugouFavoriteFixtureError.self) { try await api(state).favoriteIsLiked(nativeID: "absent") }
        #expect(state.requests.count == 1)
        #expect(state.guardCount == 2)
    }

    @Test func anUnownedOrAmbiguousFavoriteListNeverReceivesAWrite() async throws {
        for ambiguous in [false, true] {
            let state = KugouFavoriteFixtureState()
            KugouFavoriteFixtureRegistry.shared.insert(state)
            defer { KugouFavoriteFixtureRegistry.shared.remove(state) }
            state.reply = { request, _ in
                #expect(request.path == "/v7/get_all_list")
                let rows: [[String: Any]] = ambiguous
                    ? [likedList(), ["listid": 18, "name": "我喜欢", "type": 0]]
                    : [["listid": 18, "name": "我喜欢", "type": 1]]
                return page("lists", rows, total: rows.count)
            }
            await #expect(throws: Error.self) { try await api(state).favoriteEnsureLiked(song: song()) }
            #expect(state.requests.count == 1)
        }
    }

    @Test func anExplicitEmptyFavoriteCollectionIsAValidNegativeMembership() async throws {
        let state = KugouFavoriteFixtureState()
        KugouFavoriteFixtureRegistry.shared.insert(state)
        defer { KugouFavoriteFixtureRegistry.shared.remove(state) }
        state.reply = { request, _ in
            request.path == "/v7/get_all_list" ? page("lists", [likedList()], total: 1) : page("songs", [], total: 0)
        }
        #expect(try await api(state).favoriteIsLiked(nativeID: "absent") == false)
        #expect(state.requests.count == 2)
    }

    @Test func aSnapshotWithoutASessionGuardDoesNotSendRequests() async throws {
        let state = KugouFavoriteFixtureState()
        KugouFavoriteFixtureRegistry.shared.insert(state)
        defer { KugouFavoriteFixtureRegistry.shared.remove(state) }
        let unguarded = KugouMusicAPI(configuration: configuration(), favoriteCredentials: state.credentials)
        await #expect(throws: Error.self) { try await unguarded.favoriteIsLiked(nativeID: "absent") }
        await #expect(throws: Error.self) { try await unguarded.favoriteEnsureLiked(song: song()) }
        await #expect(throws: Error.self) { try await unguarded.favoriteSearchSongs(keyword: "Fixture") }
        #expect(state.requests.isEmpty)
    }

    @Test func absentFavoriteSnapshotLeavesTheLegacyRequestGuardInactive() async throws {
        let state = KugouFavoriteFixtureState()
        KugouFavoriteFixtureRegistry.shared.insert(state)
        defer { KugouFavoriteFixtureRegistry.shared.remove(state) }
        state.reply = { request, _ in
            #expect(request.path == "/v1/user_verify")
            return ["status": 1, "data": ["valid": 1]]
        }
        // Uses the existing explicit-credentials operation; no shared auth is read.
        let legacy = KugouMusicAPI(configuration: configuration(), favoriteRequestGuard: {
            throw KugouFavoriteFixtureError.sessionChanged
        })
        #expect(try await legacy.loginValidity(credentials: state.credentials) == .valid)
        #expect(state.requests.count == 1)
        await #expect(throws: Error.self) { try await legacy.favoriteIsLiked(nativeID: "hash") }
        #expect(state.requests.count == 1)
    }
}
