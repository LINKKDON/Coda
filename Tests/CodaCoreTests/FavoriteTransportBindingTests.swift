import Foundation
import Testing
@testable import CodaCore

/// Every URL is intercepted. These tests never contact a provider or load a persisted login.
private final class FavoriteBindingFixture: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    private static var requests: [String: [URLRequest]] = [:]
    private static var operations: [String: [String]] = [:]
    static func captured(_ id: String) -> [URLRequest] {
        lock.lock(); defer { lock.unlock() }; return requests[id] ?? []
    }
    static func methods(_ id: String) -> [String] {
        lock.lock(); defer { lock.unlock() }; return operations[id] ?? []
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let id = request.value(forHTTPHeaderField: "X-Favorite-Fixture") ?? ""
        let mode = request.value(forHTTPHeaderField: "X-Favorite-Mode") ?? ""
        let body = (try? JSONSerialization.jsonObject(with: Self.body(request))) as? [String: Any] ?? [:]
        let operation = body["req_0"] as? [String: Any] ?? [:]
        let method = operation["method"] as? String ?? ""
        Self.lock.lock()
        Self.requests[id, default: []].append(request)
        if !method.isEmpty { Self.operations[id, default: []].append(method) }
        Self.lock.unlock()
        let object: [String: Any]
        if request.url?.host == "api.tencentmusic.com" {
            object = ["code": 0, "data": ["code": 0, "data": ["q16": "fixture-q16", "q36": "fixture-q36"]]]
        } else if request.url?.host == "u.y.qq.com" {
            let data: [String: Any]
            switch method {
            case "GetSession": data = ["session": ["uid": 123, "sid": "fixture-sid"]]
            case "IsSongFanByMid": data = ["m_fan": ["fixture-mid": mode == "liked"]]
            case "get_song_detail_yqq": data = ["track_info": ["id": 42, "mid": "fixture-mid", "type": 1]]
            case "AddSonglist": data = ["retCode": 0] // Accepted with deliberately incomplete acknowledgment.
            default: data = [:]; Issue.record("Unexpected favorite fixture operation: \(method)")
            }
            object = ["code": 0, "req_0": ["code": mode == "expired" && method != "GetSession" ? 1000 : 0, "data": data]]
        } else {
            object = ["code": 200, "ids": [42]]
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil,
            headerFields: ["Set-Cookie": "MUSIC_U=changed-response-token; Path=/"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: object))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
    private static func body(_ request: URLRequest) -> Data {
        if let data = request.httpBody { return data }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open(); defer { stream.close() }
        var bytes = [UInt8](repeating: 0, count: 4096), result = Data()
        while stream.hasBytesAvailable {
            let count = stream.read(&bytes, maxLength: bytes.count)
            if count <= 0 { break }
            result.append(contentsOf: bytes.prefix(count))
        }
        return result
    }
}

@Suite("Favorite immutable transport binding")
@MainActor
struct FavoriteTransportBindingTests {
    private final class State { var current = true; var dispatches = 0 }
    private func configuration(_ id: String, mode: String = "") -> URLSessionConfiguration {
        let result = URLSessionConfiguration.ephemeral
        result.protocolClasses = [FavoriteBindingFixture.self]
        result.httpAdditionalHeaders = ["X-Favorite-Fixture": id, "X-Favorite-Mode": mode]
        return result
    }
    private func auth() -> QQMusicAuth {
        let auth = QQMusicAuth(persistsSession: false)
        auth.importCookies(["uin": "12345", "qqmusic_uin": "12345", "qqmusic_key": "fixture-key", "tmeLoginType": "2"], nickname: nil)
        return auth
    }
    private var song: ProviderSong {
        ProviderSong(id: 42, name: "Fixture", artists: "Singer", album: "Album", coverURL: nil,
                     duration: 120, source: .qq, qqMid: "fixture-mid")
    }
    private func guardCurrent(_ state: State) async throws {
        try await MainActor.run { if !state.current { throw FavoriteSyncFailure.accountChanged } }
    }

    @Test func neteaseGuardRejectsBeforeFirstRequest() async throws {
        let id = UUID().uuidString
        let client = NeteaseClient(configuration: configuration(id), persistsCookies: false,
            favoriteRequestGuard: { throw FavoriteSyncFailure.accountChanged })
        client.setCookies(["MUSIC_U": "fixture-a"])
        do {
            _ = try await client.eapi("/song/like/get", ["uid": "42"], absorbResponseCookies: false)
            Issue.record("A stale snapshot must not dispatch")
        } catch FavoriteSyncFailure.accountChanged {} catch { Issue.record("Unexpected error: \(error)") }
        #expect(FavoriteBindingFixture.captured(id).isEmpty)
    }

    @Test func neteaseSnapshotDoesNotAbsorbResponseCookie() async throws {
        let id = UUID().uuidString
        let state = State()
        let client = NeteaseClient(configuration: configuration(id), persistsCookies: false,
            favoriteRequestGuard: { try await self.guardCurrent(state) })
        client.setCookies(["MUSIC_U": "fixture-a", "__csrf": "fixture-csrf"])
        _ = try await client.eapi("/song/like/get", ["uid": "42"], absorbResponseCookies: false)
        _ = try await client.eapi("/radio/like", ["trackId": "42", "like": "true"], absorbResponseCookies: false,
                onWillWrite: { await MainActor.run { state.dispatches += 1 } })
        let sent = FavoriteBindingFixture.captured(id)
        #expect(sent.count == 2 && state.dispatches == 1)
        #expect(sent.allSatisfy { $0.value(forHTTPHeaderField: "Cookie")?.contains("MUSIC_U=fixture-a") == true })
        #expect(client.authenticationCookies()["MUSIC_U"] == "fixture-a")
    }

    @Test func neteaseGuardStopsLaterStageAfterSnapshotChange() async throws {
        let id = UUID().uuidString
        let state = State()
        let client = NeteaseClient(configuration: configuration(id), persistsCookies: false,
            favoriteRequestGuard: { try await self.guardCurrent(state) })
        client.setCookies(["MUSIC_U": "fixture-a"])
        _ = try await client.eapi("/song/like/get", ["uid": "42"], absorbResponseCookies: false)
        state.current = false
        do {
            _ = try await client.eapi("/radio/like", ["trackId": "42", "like": "true"], absorbResponseCookies: false,
                onWillWrite: { await MainActor.run { state.dispatches += 1 } })
            Issue.record("A changed session must stop before the next mutation")
        } catch FavoriteSyncFailure.accountChanged {} catch { Issue.record("Unexpected error: \(error)") }
        #expect(FavoriteBindingFixture.captured(id).count == 1 && state.dispatches == 0)
    }

    @Test func qqBindsAllRpcCookiesAndAcceptsIncompleteReceiptForReadback() async throws {
        let id = UUID().uuidString
        let state = State()
        let api = QQMusicAPI(configuration: configuration(id), authentication: auth(), favoriteRequestGuard: {})
        #expect(try await api.favoriteIsLiked(nativeID: "fixture-mid") == false)
        try await api.favoriteEnsureLiked(song: song, onWillWrite: { await MainActor.run { state.dispatches += 1 } })
        #expect(state.dispatches == 1)
        #expect(try await api.favoriteIsLiked(nativeID: "fixture-mid") == false)
        let methods = FavoriteBindingFixture.methods(id)
        #expect(methods.filter { $0 == "AddSonglist" }.count == 1)
        #expect(methods.filter { $0 == "IsSongFanByMid" }.count == 2)
        let bound = FavoriteBindingFixture.captured(id).filter { $0.value(forHTTPHeaderField: "Cookie") != nil }
        #expect(bound.count == 4)
        #expect(bound.allSatisfy { $0.value(forHTTPHeaderField: "Cookie")?.contains("qqmusic_key=fixture-key") == true })
    }

    @Test func qqSessionChangeAfterDetailPreventsAddSonglist() async throws {
        let id = UUID().uuidString
        let state = State()
        let api = QQMusicAPI(configuration: configuration(id), authentication: auth(), favoriteRequestGuard: {
            if FavoriteBindingFixture.methods(id).contains("get_song_detail_yqq") { throw FavoriteSyncFailure.accountChanged }
        })
        do {
            try await api.favoriteEnsureLiked(song: song, onWillWrite: { await MainActor.run { state.dispatches += 1 } })
            Issue.record("A stale snapshot must stop between detail and write")
        } catch FavoriteSyncFailure.accountChanged {} catch { Issue.record("Unexpected error: \(error)") }
        #expect(!FavoriteBindingFixture.methods(id).contains("AddSonglist"))
        #expect(state.dispatches == 0)
    }

    @Test func qqBoundExpiryNeverRenewsCredentialsOrWrites() async throws {
        let id = UUID().uuidString
        let snapshot = auth()
        let api = QQMusicAPI(configuration: configuration(id, mode: "expired"), authentication: snapshot,
                             favoriteRequestGuard: {})
        do {
            _ = try await api.favoriteIsLiked(nativeID: "fixture-mid")
            Issue.record("An expired bound snapshot must surface login state")
        } catch is QQMusicSessionError {} catch { Issue.record("Unexpected error: \(error)") }
        #expect(!FavoriteBindingFixture.methods(id).contains("Login"))
        #expect(!FavoriteBindingFixture.methods(id).contains("AddSonglist"))
        #expect(snapshot.collectionCredential?.key == "fixture-key")
    }
}
