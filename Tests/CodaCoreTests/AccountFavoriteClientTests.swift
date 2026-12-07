import Foundation
import Testing
@testable import CodaCore

@Suite("Account-bound favorite client")
@MainActor
struct AccountFavoriteClientTests {
    private let account = FavoriteSyncAccount(provider: .qq, userID: "fixture-user", sessionID: "fixture-session")
    private struct Offline: Error {}
    private final class State {
        var current = true
        var allowed = true
        var reads = 0
        var writes = 0
        var searches = 0
        var dispatches = 0
    }
    private final class Gate {
        var started = false
        var startWaiter: CheckedContinuation<Void, Never>?
        var readWaiter: CheckedContinuation<Bool, Never>?
        func read() async -> Bool {
            await withCheckedContinuation { continuation in
                readWaiter = continuation
                started = true
                startWaiter?.resume()
                startWaiter = nil
            }
        }
        func waitUntilRead() async {
            if started { return }
            await withCheckedContinuation { startWaiter = $0 }
        }
        func finish() { readWaiter?.resume(returning: false); readWaiter = nil }
    }

    private func source() throws -> Track {
        try JSONDecoder().decode(Track.self, from: JSONSerialization.data(withJSONObject: [
            "id": 1, "name": "晴天", "ar": [["id": 1, "name": "周杰伦"]],
            "al": ["id": 1, "name": "叶惠美"], "dt": 269000,
        ]))
    }
    private func target(_ mid: String = "mid-a", title: String = "晴天", artist: String = "周杰倫",
                        album: String = "葉惠美", duration: Double = 269, id: Int = 101) -> Track {
        AccountFavoriteClient.track(ProviderSong(id: id, name: title, artists: artist, album: album,
            coverURL: nil, duration: duration, source: .qq, qqMid: mid))
    }
    private func client(_ state: State, candidates: [Track] = [],
                        read: AccountFavoriteClient.Read? = nil,
                        write: AccountFavoriteClient.Write? = nil) -> AccountFavoriteClient {
        AccountFavoriteClient(account: account, validate: {
            guard state.allowed else { throw CancellationError() }
            guard state.current else { throw FavoriteSyncFailure.accountChanged }
        }, search: { _ in state.searches += 1; return candidates }, read: read ?? { _ in state.reads += 1; return false },
        write: write ?? { _ in state.writes += 1 })
    }
    private func isResult(_ result: FavoriteSyncWriteResult, _ expected: String) -> Bool {
        switch result {
        case .alreadyLiked: return expected == "alreadyLiked"
        case .confirmed: return expected == "confirmed"
        case .acceptedUnconfirmed: return expected == "acceptedUnconfirmed"
        }
    }

    @Test func exactRecordingMatchesAfterIgnoringAnEarlierCover() async throws {
        let state = State()
        let expected = target()
        let value = try await client(state, candidates: [target("cover", artist: "翻唱歌手"), expected]).match(source())
        #expect(value.nativeID == "mid-a")
        #expect(state.searches == 1 && state.writes == 0)
    }

    @Test func duplicatedNativeRowsAreNotAmbiguous() async throws {
        let song = target()
        let value = try await client(State(), candidates: [song, song]).match(source())
        #expect(value.nativeID == "mid-a")
    }

    @Test func twoNativeMatchesAreAmbiguous() async throws {
        do {
            _ = try await client(State(), candidates: [target("a"), target("b", id: 102)]).match(source())
            Issue.record("Two native recordings must not select the first result")
        } catch FavoriteSyncFailure.ambiguous {} catch { Issue.record("Unexpected error: \(error)") }
    }

    @Test func rejectsLiveInstrumentalCoverWrongAlbumAndUnknownDuration() async throws {
        let candidates = [target("live", title: "晴天 (Live)"), target("inst", title: "晴天 (伴奏)"),
                          target("cover", artist: "翻唱歌手"), target("album", album: "其它专辑"), target("duration", duration: 0)]
        do {
            _ = try await client(State(), candidates: candidates).match(source())
            Issue.record("Different or incomplete recordings must be skipped")
        } catch FavoriteSyncFailure.noMatch {} catch { Issue.record("Unexpected error: \(error)") }
    }

    @Test func providerMismatchNeverReadsOrWrites() async throws {
        let state = State()
        do {
            _ = try await client(state).isLiked(source())
            Issue.record("The source provider must agree with its bound account")
        } catch FavoriteSyncFailure.noMatch {} catch { Issue.record("Unexpected error: \(error)") }
        #expect(state.reads == 0 && state.writes == 0)
    }

    @Test func alreadyLikedDoesNotWrite() async throws {
        let state = State()
        let value = try await client(state, read: { _ in state.reads += 1; return true })
            .ensureLiked(FavoriteSyncMatch(track: target(), nativeID: "mid-a"))
        #expect(isResult(value, "alreadyLiked"))
        #expect(state.reads == 1 && state.writes == 0)
    }

    @Test func writesOnceBetweenAuthoritativeReads() async throws {
        let state = State()
        let value = try await client(state, read: { _ in state.reads += 1; return state.reads > 1 })
            .ensureLiked(FavoriteSyncMatch(track: target(), nativeID: "mid-a"))
        #expect(isResult(value, "confirmed"))
        #expect(state.reads == 2 && state.writes == 1)
    }

    @Test func falseConfirmationRemainsAcceptedUnconfirmed() async throws {
        let state = State()
        let value = try await client(state).ensureLiked(FavoriteSyncMatch(track: target(), nativeID: "mid-a"))
        #expect(isResult(value, "acceptedUnconfirmed"))
        #expect(state.reads == 2 && state.writes == 1)
    }

    @Test func unavailableConfirmationDoesNotClaimSuccessOrReplayWrite() async throws {
        let state = State()
        let value = try await client(state, read: { _ in
            state.reads += 1
            if state.reads > 1 { throw Offline() }
            return false
        }).ensureLiked(FavoriteSyncMatch(track: target(), nativeID: "mid-a"))
        #expect(isResult(value, "acceptedUnconfirmed"))
        #expect(state.reads == 2 && state.writes == 1)
    }

    @Test func failedInitialReadNeverDispatchesWrite() async throws {
        let state = State()
        do {
            _ = try await client(state, read: { _ in throw Offline() })
                .ensureLiked(FavoriteSyncMatch(track: target(), nativeID: "mid-a"))
            Issue.record("An unknown initial state must not be treated as unliked")
        } catch FavoriteSyncFailure.transient {} catch { Issue.record("Unexpected error: \(error)") }
        #expect(state.writes == 0)
    }

    @Test func accountChangedDuringReadStopsBeforeWrite() async throws {
        let state = State()
        do {
            _ = try await client(state, read: { _ in state.current = false; return false })
                .ensureLiked(FavoriteSyncMatch(track: target(), nativeID: "mid-a"))
            Issue.record("A stale session must stop before the mutation")
        } catch FavoriteSyncFailure.accountChanged {} catch { Issue.record("Unexpected error: \(error)") }
        #expect(state.writes == 0)
    }

    @Test func synchronousPermissionRevocationStopsBeforeWrite() async throws {
        let state = State()
        do {
            _ = try await client(state, read: { _ in state.allowed = false; return false })
                .ensureLiked(FavoriteSyncMatch(track: target(), nativeID: "mid-a"))
            Issue.record("An excluded target must stop even before asynchronous task cancellation")
        } catch is CancellationError {} catch { Issue.record("Unexpected error: \(error)") }
        #expect(state.writes == 0)
    }

    @Test func cancellationDuringReadStopsBeforeWrite() async throws {
        let state = State()
        let gate = Gate()
        let api = client(state, read: { _ in await gate.read() })
        let match = FavoriteSyncMatch(track: target(), nativeID: "mid-a")
        let task = Task { try await api.ensureLiked(match, onWillWrite: { state.dispatches += 1 }) }
        await gate.waitUntilRead()
        task.cancel()
        gate.finish()
        do { _ = try await task.value; Issue.record("Cancelled work must not mutate") }
        catch is CancellationError {} catch { Issue.record("Unexpected error: \(error)") }
        #expect(state.writes == 0 && state.dispatches == 0)
        // A later real playback is free to retry: the cancelled pre-read did not mark dispatch.
        let retry = try await client(state).ensureLiked(match, onWillWrite: { state.dispatches += 1 })
        #expect(isResult(retry, "acceptedUnconfirmed"))
        #expect(state.writes == 1 && state.dispatches == 1)
    }

    @Test func loginFailureRemainsDistinctAfterWrite() async throws {
        let state = State()
        do {
            _ = try await client(state, read: { _ in
                state.reads += 1
                if state.reads > 1 { throw QQMusicSessionError.expired }
                return false
            }).ensureLiked(FavoriteSyncMatch(track: target(), nativeID: "mid-a"))
            Issue.record("Login expiry is not a successful confirmation")
        } catch FavoriteSyncFailure.needsLogin {} catch { Issue.record("Unexpected error: \(error)") }
        #expect(state.writes == 1)
    }

    @Test func mismatchedNativeIDNeverDispatches() async throws {
        let state = State()
        do {
            _ = try await client(state).ensureLiked(FavoriteSyncMatch(track: target(), nativeID: "different"))
            Issue.record("A forged/stale journal native ID must not be sent")
        } catch FavoriteSyncFailure.noMatch {} catch { Issue.record("Unexpected error: \(error)") }
        #expect(state.reads == 0 && state.writes == 0)
    }

    @Test func failedWriteIsNotRetriedByClient() async throws {
        let state = State()
        do {
            _ = try await client(state, write: { _ in state.writes += 1; throw Offline() })
                .ensureLiked(FavoriteSyncMatch(track: target(), nativeID: "mid-a"))
            Issue.record("Transport failure must stay pending for later read-before-retry")
        } catch FavoriteSyncFailure.transient {} catch { Issue.record("Unexpected error: \(error)") }
        #expect(state.writes == 1 && state.reads == 1)
    }
}
