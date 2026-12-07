import Foundation
import Testing
@testable import CodaCore

/// All provider traffic, including the signer, terminates in this protocol fixture.
private final class AccountFavoriteProviderFixture: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var handler: (@Sendable (URLRequest) throws -> [String: Any])?
    nonisolated(unsafe) private static var seen: [URLRequest] = []

    static func configuration(_ reply: @escaping @Sendable (URLRequest) throws -> [String: Any]) -> URLSessionConfiguration {
        lock.withLock { handler = reply; seen = [] }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Self.self]
        return configuration
    }
    static var requests: [URLRequest] { lock.withLock { seen } }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        var recorded = request
        if recorded.httpBody == nil, let stream = request.httpBodyStream {
            stream.open(); defer { stream.close() }
            var bytes = Data(), buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                bytes.append(buffer, count: count)
            }
            recorded.httpBody = bytes
        }
        let reply = Self.lock.withLock { Self.seen.append(recorded); return Self.handler }
        do {
            guard let reply else { throw URLError(.unsupportedURL) }
            let data = try JSONSerialization.data(withJSONObject: reply(recorded))
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil,
                                           headerFields: ["Content-Type": "application/json"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
}

private func favoriteQuery(_ request: URLRequest) -> [String: String] {
    Dictionary((URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? [])
        .map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { _, new in new })
}
private func favoriteBody(_ request: URLRequest) throws -> [String: Any] {
    try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any] ?? [:]
}
private func favoriteTrack(_ id: String) -> [String: Any] { ["entity": ["track": ["id": id]]] }
private enum FavoriteProviderGuardFailure: Error { case stopped }

@Suite(.serialized) struct AccountFavoriteProviderTests {
    private let qishuiAccount = ["userid": "501", "sessionid": "favorite-session-a"]
    private let bodianAccount = ["userid": "501", "token": "favorite-token-a"]

    @MainActor @Test func qishuiReadsEveryDiscoveryAndTrackPageWithOneSnapshot() async throws {
        let configuration = AccountFavoriteProviderFixture.configuration { request in
            let query = favoriteQuery(request), cursor = query["cursor"] ?? ""
            switch request.url!.path {
            case "/luna/pc/me/playlist":
                return cursor.isEmpty
                    ? ["playlists": [["id": "801", "title": "Other", "type": 3]], "has_more": true, "next_cursor": "lists-2"]
                    : ["playlists": [["id": "802", "title": "Liked", "type": 1]], "has_more": false]
            case "/luna/pc/playlist/detail":
                return cursor.isEmpty
                    ? ["playlist": ["count_tracks": 2], "media_resources": [favoriteTrack("701")], "has_more": true, "next_cursor": "tracks-2"]
                    : ["media_resources": [favoriteTrack("702")], "has_more": false]
            default: throw URLError(.unsupportedURL)
            }
        }
        var checks = 0
        let api = QishuiMusicAPI(configuration: configuration, favoriteRequestGuard: { checks += 1 })
        try api.restore(qishuiAccount)
        #expect(try await api.favoriteIsLiked(nativeID: "701"))
        let requests = AccountFavoriteProviderFixture.requests
        #expect(requests.count == 4) // Finding the ID early must not skip the last page.
        #expect(checks == 8)
        #expect(requests.allSatisfy { $0.value(forHTTPHeaderField: "Cookie")?.contains("sessionid=favorite-session-a") == true })
        #expect(requests.allSatisfy { $0.httpMethod == "GET" })
    }

    @MainActor @Test func qishuiBoundSearchGuardsTheNextPageBeforeItsSigner() async throws {
        let configuration = AccountFavoriteProviderFixture.configuration { request in
            if request.url!.path == "/sign" { return ["x-helios": "fixture-helios", "x-medusa": "fixture-medusa"] }
            #expect(request.url!.path == "/luna/pc/search/track")
            #expect(favoriteQuery(request)["q"] == "Fixture")
            #expect(request.value(forHTTPHeaderField: "Cookie")?.contains("sessionid=favorite-session-a") == true)
            return ["result_groups": [["data": [favoriteTrack("701")], "has_more": true, "next_cursor": "search-2"]]]
        }
        var checks = 0
        let api = QishuiMusicAPI(configuration: configuration, favoriteRequestGuard: {
            checks += 1
            if checks == 5 { throw FavoriteProviderGuardFailure.stopped }
        })
        try api.restore(qishuiAccount)
        await #expect(throws: FavoriteProviderGuardFailure.self) { try await api.favoriteSearchSongs(keyword: "Fixture") }
        #expect(checks == 5)
        #expect(AccountFavoriteProviderFixture.requests.count == 2)
    }

    @MainActor @Test func bodianBoundSearchUsesOnlyTheRestoredSnapshot() async throws {
        let configuration = AccountFavoriteProviderFixture.configuration { request in
            #expect(request.url!.path == "/api/search/music/list")
            let query = favoriteQuery(request)
            #expect(query["pn"] == "0" && query["rn"] == "100")
            #expect(query["keyword"] == "Fixture" && query["uid"] == "501" && query["token"] == "favorite-token-a")
            return ["code": 200, "data": ["resultList": [["id": "701", "name": "Fixture"]], "total": 1]]
        }
        var checks = 0
        let api = BodianMusicAPI(configuration: configuration, deviceID: String(repeating: "a", count: 32),
                                 favoriteRequestGuard: { checks += 1 })
        try api.restore(bodianAccount)
        let songs = try await api.favoriteSearchSongs(keyword: "Fixture")
        #expect(songs.compactMap { $0.bodian?.musicID } == ["701"])
        #expect(checks == 2)
        #expect(AccountFavoriteProviderFixture.requests.count == 1)
    }

    @MainActor @Test func qishuiMissingTrackListIsNotAnUnlikedResult() async throws {
        let configuration = AccountFavoriteProviderFixture.configuration { request in
            request.url!.path == "/luna/pc/me/playlist"
                ? ["playlists": [["id": "802", "title": "Liked", "type": 1]]]
                : ["status_info": ["now": 1], "playlist": ["count_tracks": 1]]
        }
        let api = QishuiMusicAPI(configuration: configuration)
        try api.restore(qishuiAccount)
        await #expect(throws: QishuiError.invalidResponse) { try await api.favoriteIsLiked(nativeID: "701") }
        #expect(AccountFavoriteProviderFixture.requests.map { $0.url!.path } == [
            "/luna/pc/me/playlist", "/luna/pc/playlist/detail", "/luna/playlist/detail"
        ])
    }

    @MainActor @Test func qishuiAProvenEmptyListCanReturnFalse() async throws {
        let configuration = AccountFavoriteProviderFixture.configuration { request in
            request.url!.path == "/luna/pc/me/playlist"
                ? ["playlists": [["id": "802", "title": "Liked", "type": 1]]]
                : ["playlist": ["count_tracks": 0], "status_info": ["now": 1]]
        }
        let api = QishuiMusicAPI(configuration: configuration)
        try api.restore(qishuiAccount)
        #expect(try await api.favoriteIsLiked(nativeID: "701") == false)
        #expect(AccountFavoriteProviderFixture.requests.count == 2)
    }

    @MainActor @Test func qishuiEnsureSendsOnlyOneSignedAddAndGuardsBothStages() async throws {
        let configuration = AccountFavoriteProviderFixture.configuration { request in
            if request.url!.path == "/sign" { return ["x-helios": "fixture-helios", "x-medusa": "fixture-medusa"] }
            #expect(request.url!.path == "/luna/pc/me/collection/media")
            let body = try favoriteBody(request)
            #expect(body["media"] as? [[String: String]] == [["type": "track", "id": "701"]])
            #expect(body["scene"] as? String == "")
            #expect(request.httpMethod == "POST")
            #expect(request.value(forHTTPHeaderField: "Cookie")?.contains("sessionid=favorite-session-a") == true)
            return ["status_code": 0]
        }
        var checks = 0, willWrites = 0
        let api = QishuiMusicAPI(configuration: configuration, favoriteRequestGuard: { checks += 1 })
        try api.restore(qishuiAccount)
        try await api.favoriteEnsureLiked(nativeID: "701", onWillWrite: {
            #expect(checks == 3)
            #expect(AccountFavoriteProviderFixture.requests.count == 1) // Signer completed; mutation has not sent.
            willWrites += 1
        })
        #expect(willWrites == 1)
        #expect(checks == 4)
        #expect(AccountFavoriteProviderFixture.requests.count == 2)
        let signer = try favoriteBody(AccountFavoriteProviderFixture.requests[0])
        #expect((signer["headers"] as? [String: String])?["Cookie"]?.contains("sessionid=favorite-session-a") == true)
    }

    @MainActor @Test func qishuiGuardAfterSignerPreventsTheWrite() async throws {
        let configuration = AccountFavoriteProviderFixture.configuration { request in
            #expect(request.url!.path == "/sign")
            return ["x-helios": "fixture-helios", "x-medusa": "fixture-medusa"]
        }
        var checks = 0, willWrites = 0
        let api = QishuiMusicAPI(configuration: configuration, favoriteRequestGuard: {
            checks += 1
            if checks == 2 { throw FavoriteProviderGuardFailure.stopped }
        })
        try api.restore(qishuiAccount)
        await #expect(throws: FavoriteProviderGuardFailure.self) {
            try await api.favoriteEnsureLiked(nativeID: "701", onWillWrite: { willWrites += 1 })
        }
        #expect(willWrites == 0)
        #expect(AccountFavoriteProviderFixture.requests.count == 1)
    }

    @MainActor @Test func qishuiAccountChangeDuringSignerPreventsTheWrite() async throws {
        let configuration = AccountFavoriteProviderFixture.configuration { _ in
            ["x-helios": "fixture-helios", "x-medusa": "fixture-medusa"]
        }
        var checks = 0
        var api: QishuiMusicAPI!
        api = QishuiMusicAPI(configuration: configuration, favoriteRequestGuard: {
            checks += 1
            if checks == 2 { try api.restore(["userid": "502", "sessionid": "favorite-session-b"]) }
        })
        try api.restore(qishuiAccount)
        await #expect(throws: CancellationError.self) { try await api.favoriteEnsureLiked(nativeID: "701") }
        #expect(AccountFavoriteProviderFixture.requests.count == 1)
        #expect(api.userID == "502")
    }

    @MainActor @Test func bodianReadsAllPagesThenUsesTheCapturedPlaylistForOneAdd() async throws {
        let configuration = AccountFavoriteProviderFixture.configuration { request in
            switch request.url!.path {
            case "/api/service/playlist/fond": return ["code": 200, "data": ["id": "802", "name": "Liked"]]
            case "/api/service/playlist/802/musicList":
                let rows: [[String: Any]] = favoriteQuery(request)["pn"] == "1"
                    ? (1...100).map { ["id": String($0)] } : [["id": "701"]]
                return ["code": 200, "data": ["resultList": rows, "total": 101]]
            case "/api/service/playlist/music":
                let body = try favoriteBody(request)
                #expect((body["playListId"] as? NSNumber)?.int64Value == 802)
                #expect((body["musicIdList"] as? [NSNumber])?.map(\.int64Value) == [701])
                #expect(request.httpMethod == "POST")
                #expect(favoriteQuery(request)["sign"]?.isEmpty == false)
                return ["code": 200]
            default: throw URLError(.unsupportedURL)
            }
        }
        var checks = 0, willWrites = 0
        let api = BodianMusicAPI(configuration: configuration, deviceID: String(repeating: "a", count: 32),
                                 favoriteRequestGuard: { checks += 1 })
        try api.restore(bodianAccount)
        #expect(try await api.favoriteIsLiked(nativeID: "701"))
        #expect(willWrites == 0)
        try await api.favoriteEnsureLiked(nativeID: "701", onWillWrite: {
            #expect(checks == 7)
            #expect(AccountFavoriteProviderFixture.requests.count == 3) // Discovery/pages completed before mutation.
            willWrites += 1
        })
        #expect(willWrites == 1)
        let requests = AccountFavoriteProviderFixture.requests
        #expect(requests.count == 4)
        #expect(checks == 8)
        #expect(requests.allSatisfy { favoriteQuery($0)["uid"] == "501" && favoriteQuery($0)["token"] == "favorite-token-a" })
        #expect(requests.allSatisfy { $0.value(forHTTPHeaderField: "token") == "favorite-token-a" })
    }

    @MainActor @Test func bodianMalformedOrIncompleteStateNeverMeansFalse() async throws {
        let cases: [[String: Any]] = [["total": 0], ["resultList": []], ["resultList": [], "total": 1]]
        for payload in cases {
            let bytes = try JSONSerialization.data(withJSONObject: payload)
            let configuration = AccountFavoriteProviderFixture.configuration { request in
                if request.url!.path == "/api/service/playlist/fond" { return ["code": 200, "data": ["id": "802"]] }
                return ["code": 200, "data": try JSONSerialization.jsonObject(with: bytes)]
            }
            let api = BodianMusicAPI(configuration: configuration, deviceID: String(repeating: "a", count: 32))
            try api.restore(bodianAccount)
            await #expect(throws: BodianError.invalidResponse) { try await api.favoriteIsLiked(nativeID: "701") }
        }
    }

    @MainActor @Test func bodianKnownEmptyStateReturnsFalse() async throws {
        let configuration = AccountFavoriteProviderFixture.configuration { request in
            request.url!.path == "/api/service/playlist/fond"
                ? ["code": 200, "data": ["id": "802"]] : ["code": 200, "data": ["resultList": [], "total": 0]]
        }
        let api = BodianMusicAPI(configuration: configuration, deviceID: String(repeating: "a", count: 32))
        try api.restore(bodianAccount)
        #expect(try await api.favoriteIsLiked(nativeID: "701") == false)
    }

    @MainActor @Test func bodianUncertainWriteIsNotRetried() async throws {
        let configuration = AccountFavoriteProviderFixture.configuration { request in
            if request.url!.path == "/api/service/playlist/fond" { return ["code": 200, "data": ["id": "802"]] }
            #expect(request.url!.path == "/api/service/playlist/music")
            throw URLError(.networkConnectionLost)
        }
        let api = BodianMusicAPI(configuration: configuration, deviceID: String(repeating: "a", count: 32))
        try api.restore(bodianAccount)
        var willWrites = 0
        await #expect(throws: URLError.self) {
            try await api.favoriteEnsureLiked(nativeID: "701", onWillWrite: { willWrites += 1 })
        }
        #expect(willWrites == 1)
        #expect(AccountFavoriteProviderFixture.requests.filter { $0.httpMethod == "POST" }.count == 1)
    }

    @MainActor @Test func bodianChangingAccountAfterDiscoveryStopsFurtherStages() async throws {
        let configuration = AccountFavoriteProviderFixture.configuration { request in
            #expect(request.url!.path == "/api/service/playlist/fond")
            return ["code": 200, "data": ["id": "802"]]
        }
        var checks = 0, willWrites = 0
        var api: BodianMusicAPI!
        api = BodianMusicAPI(configuration: configuration, deviceID: String(repeating: "a", count: 32), favoriteRequestGuard: {
            checks += 1
            if checks == 2 { try api.restore(["userid": "502", "token": "favorite-token-b"]) }
        })
        try api.restore(bodianAccount)
        await #expect(throws: CancellationError.self) {
            try await api.favoriteEnsureLiked(nativeID: "701", onWillWrite: { willWrites += 1 })
        }
        #expect(willWrites == 0)
        let requests = AccountFavoriteProviderFixture.requests
        #expect(requests.count == 1)
        #expect(favoriteQuery(requests[0])["uid"] == "501")
        #expect(api.userID == "502")
    }

    @MainActor @Test func bodianGuardAfterDiscoveryPreventsTheWriteMarker() async throws {
        let configuration = AccountFavoriteProviderFixture.configuration { request in
            #expect(request.url!.path == "/api/service/playlist/fond")
            return ["code": 200, "data": ["id": "802"]]
        }
        var checks = 0, willWrites = 0
        let api = BodianMusicAPI(configuration: configuration, deviceID: String(repeating: "a", count: 32), favoriteRequestGuard: {
            checks += 1
            if checks == 2 { throw FavoriteProviderGuardFailure.stopped }
        })
        try api.restore(bodianAccount)
        await #expect(throws: FavoriteProviderGuardFailure.self) {
            try await api.favoriteEnsureLiked(nativeID: "701", onWillWrite: { willWrites += 1 })
        }
        #expect(willWrites == 0)
        #expect(AccountFavoriteProviderFixture.requests.count == 1)
    }

    @MainActor @Test func bodianGuardCanStopBeforeAnyTransport() async throws {
        let configuration = AccountFavoriteProviderFixture.configuration { _ in throw URLError(.unsupportedURL) }
        let api = BodianMusicAPI(configuration: configuration, deviceID: String(repeating: "a", count: 32),
                                 favoriteRequestGuard: { throw FavoriteProviderGuardFailure.stopped })
        try api.restore(bodianAccount)
        await #expect(throws: FavoriteProviderGuardFailure.self) { try await api.favoriteEnsureLiked(nativeID: "701") }
        #expect(AccountFavoriteProviderFixture.requests.isEmpty)
    }

    @MainActor @Test func legacySearchTransportDoesNotInvokeFavoriteOnlyGuards() async throws {
        let qConfiguration = AccountFavoriteProviderFixture.configuration { request in
            request.url!.path == "/sign" ? ["x-helios": "fixture-helios", "x-medusa": "fixture-medusa"] : ["result_groups": []]
        }
        let qishui = QishuiMusicAPI(configuration: qConfiguration,
                                    favoriteRequestGuard: { throw FavoriteProviderGuardFailure.stopped })
        try qishui.restore(qishuiAccount)
        _ = try await qishui.signedPCRequest(path: "/luna/pc/search/track")
        #expect(AccountFavoriteProviderFixture.requests.count == 2)

        let bConfiguration = AccountFavoriteProviderFixture.configuration { _ in
            ["code": 200, "data": ["resultList": [], "total": 0]]
        }
        let bodian = BodianMusicAPI(configuration: bConfiguration, deviceID: String(repeating: "a", count: 32),
                                    favoriteRequestGuard: { throw FavoriteProviderGuardFailure.stopped })
        try bodian.restore(bodianAccount)
        _ = try await bodian.searchSongs(keyword: "Fixture", limit: 100, offset: 0)
        #expect(AccountFavoriteProviderFixture.requests.count == 1)
    }

    @MainActor @Test func rejectedPrivateInstancesKeepTheirLocalSnapshot() async throws {
        let qConfiguration = AccountFavoriteProviderFixture.configuration { _ in ["status_code": 1000016] }
        let qishui = QishuiMusicAPI(configuration: qConfiguration)
        try qishui.restore(qishuiAccount)
        await #expect(throws: QishuiError.expiredLogin) { try await qishui.favoriteIsLiked(nativeID: "701") }
        #expect(qishui.credentials == qishuiAccount)

        let bConfiguration = AccountFavoriteProviderFixture.configuration { _ in ["code": 11012] }
        let bodian = BodianMusicAPI(configuration: bConfiguration, deviceID: String(repeating: "a", count: 32))
        try bodian.restore(bodianAccount)
        await #expect(throws: BodianError.authRequired) { try await bodian.favoriteIsLiked(nativeID: "701") }
        #expect(bodian.credentials == bodianAccount)
    }
}
