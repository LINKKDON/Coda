import Foundation
import Testing
@testable import CodaCore

@MainActor
private final class FavoriteSyncGate {
    private var continuations: [CheckedContinuation<Void, Never>] = []
    private var opened = false
    var waiting: Bool { !continuations.isEmpty }
    func wait() async {
        if opened { return }
        await withCheckedContinuation { continuations.append($0) }
    }
    func open() {
        opened = true
        let pending = continuations; continuations = []
        pending.forEach { $0.resume() }
    }
}

private func favoriteAccount(_ provider: MusicProvider, uid: String = "fixture-user", session: String = "local-generation") -> FavoriteSyncAccount {
    FavoriteSyncAccount(provider: provider, userID: uid, sessionID: session)
}

private func favoriteTrack(_ id: Int = 41, provider: MusicProvider = .netease, signedArtwork: Bool = false) -> Track {
    let song = ProviderSong(id: id, name: "Fixture Song", artists: "Fixture Artist", album: "Fixture Album",
        coverURL: signedArtwork ? URL(string: "https://fixture.invalid/image?token=NEVER_PERSIST_ARTWORK") : nil,
        duration: 180, source: ProviderSongSource(rawValue: provider.rawValue)!,
        qqMid: provider == .qq ? "fixture-mid" : nil,
        bodian: provider == .bodian ? BodianTrackReference(musicID: "fixture-music", freeSign: "NEVER_PERSIST_FREE_SIGN") : nil)
    return Track(id: id, song: song, artists: [ArtistRef(id: 1, name: "Fixture Artist")],
        album: AlbumRef(id: 2, name: "Fixture Album", picUrl: signedArtwork ? "https://fixture.invalid/cover?auth=NEVER_PERSIST_ALBUM" : nil))
}

@MainActor
private final class MockFavoriteSyncEnvironment: FavoriteSyncEnvironment {
    var liveAccounts: [FavoriteSyncAccount] = [favoriteAccount(.netease), favoriteAccount(.qq)]
    var sourceLiked = true
    var targetLiked: Set<String> = []
    var writes: [FavoriteSyncAccount] = []
    var events: [String] = []
    var accesses = 0
    var matchCalls = 0
    var matchHook: ((Track, FavoriteSyncAccount) async throws -> FavoriteSyncMatch)?
    var readHook: ((Track, FavoriteSyncAccount) async throws -> Bool)?
    var beforeDispatchHook: (() async throws -> Void)?
    var writeHook: ((FavoriteSyncMatch, FavoriteSyncAccount) async throws -> FavoriteSyncWriteResult)?

    func accounts() -> [FavoriteSyncAccount] { accesses += 1; return liveAccounts }
    func account(for provider: MusicProvider) -> FavoriteSyncAccount? {
        accesses += 1; return liveAccounts.first { $0.provider == provider }
    }
    func isCurrent(_ account: FavoriteSyncAccount) -> Bool {
        accesses += 1; return liveAccounts.contains(account)
    }
    func isLiked(_ track: Track, account: FavoriteSyncAccount) async throws -> Bool {
        accesses += 1; events.append("read:\(account.provider.rawValue)")
        if let readHook { return try await readHook(track, account) }
        return account.provider == .netease ? sourceLiked : targetLiked.contains(account.id)
    }
    func match(_ source: Track, account: FavoriteSyncAccount) async throws -> FavoriteSyncMatch {
        accesses += 1; matchCalls += 1; events.append("match:\(account.provider.rawValue)")
        if let matchHook { return try await matchHook(source, account) }
        return FavoriteSyncMatch(track: favoriteTrack(900, provider: account.provider), nativeID: "native-song")
    }
    func ensureLiked(_ match: FavoriteSyncMatch, account: FavoriteSyncAccount,
                     onWillWrite: @escaping @MainActor () throws -> Void) async throws -> FavoriteSyncWriteResult {
        accesses += 1
        if let beforeDispatchHook { try await beforeDispatchHook() }
        try onWillWrite()
        writes.append(account); events.append("write:\(account.provider.rawValue)")
        if let writeHook { return try await writeHook(match, account) }
        targetLiked.insert(account.id)
        return .confirmed
    }
}

@MainActor
private final class FavoriteSyncFixture {
    let suite: String
    let root: URL
    let defaults: UserDefaults
    let preferences: FavoriteSyncPreferences
    let environment: MockFavoriteSyncEnvironment
    let coordinator: FavoriteSyncCoordinator
    var journalURL: URL { root.appendingPathComponent("journal.json") }

    init(enabled: Bool = true, delays: [TimeInterval] = [0, 0],
         sleep: @escaping (TimeInterval) async throws -> Void = { _ in }) {
        let suite = "coda-favorite-sync-test-\(UUID())"
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("coda-favorite-sync-test-\(UUID())")
        let defaults = UserDefaults(suiteName: suite)!
        let preferences = FavoriteSyncPreferences(defaults: defaults)
        let environment = MockFavoriteSyncEnvironment()
        self.suite = suite; self.root = root; self.defaults = defaults
        self.preferences = preferences; self.environment = environment
        preferences.enabled = enabled
        coordinator = FavoriteSyncCoordinator(environment: environment, preferences: preferences,
            journalURL: root.appendingPathComponent("journal.json"), retryDelays: delays, sleep: sleep)
    }
    func clean() {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }
}

@Suite("Favorite sync offline outbox", .serialized)
@MainActor
struct FavoriteSyncTests {
    private func settle(until predicate: () -> Bool) async {
        for _ in 0..<2_000 {
            if predicate() { return }
            await Task.yield()
        }
        #expect(predicate(), "Expected the injected asynchronous operation to start")
    }

    @Test func featureDisabledMakesNoRequestsAndNoWrites() async {
        let f = FavoriteSyncFixture(enabled: false); defer { f.clean() }
        f.coordinator.playbackStarted(favoriteTrack())
        f.coordinator.reevaluateCurrentTrack()
        f.coordinator.likeChanged(trackID: 41, liked: true)
        f.coordinator.likeChanged(trackID: 41, liked: false)
        f.coordinator.retry(UUID())
        f.coordinator.cancelPending()
        await f.coordinator.waitForIdle()
        #expect(f.environment.accesses == 0)
        #expect(f.coordinator.entries.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: f.journalURL.path))
    }

    @Test func preferencesDefaultToOptInAndHaveIndependentTargetDefaults() {
        let suite = "coda-favorite-preferences-\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = FavoriteSyncPreferences(defaults: defaults)
        #expect(!preferences.enabled)
        #expect(MusicProvider.allCases.allSatisfy(preferences.isEnabled))
        preferences.enabled = true
        preferences.setEnabled(false, for: .qq)
        let reopened = FavoriteSyncPreferences(defaults: defaults)
        #expect(reopened.enabled && !reopened.isEnabled(.qq) && reopened.isEnabled(.kugou))
        #expect(defaults.object(forKey: "music.aggregate.disabledProviders") == nil)
    }

    @Test func unconfirmedSourceAndSyncOriginNeverAuthorizeFanout() async {
        let f = FavoriteSyncFixture(); defer { f.clean() }
        f.environment.sourceLiked = false
        f.coordinator.playbackStarted(favoriteTrack())
        await f.coordinator.waitForIdle()
        #expect(f.coordinator.entries.isEmpty && f.environment.writes.isEmpty)
        let before = f.environment.accesses
        f.environment.sourceLiked = true
        f.coordinator.likeChanged(trackID: 41, liked: true, origin: .sync)
        await f.coordinator.waitForIdle()
        #expect(f.environment.accesses == before)
        f.coordinator.likeChanged(trackID: 41, liked: true)
        await f.coordinator.waitForIdle()
        #expect(f.environment.writes.count == 1)
        #expect(f.coordinator.entries.first?.status == .confirmed)
    }

    @Test func enablingAfterRealPlaybackUsesTheRecordedOriginalContext() async {
        let f = FavoriteSyncFixture(enabled: false); defer { f.clean() }
        f.coordinator.playbackStarted(favoriteTrack())
        #expect(f.environment.accesses == 0)
        f.preferences.enabled = true
        await settle { f.environment.accesses > 0 }
        await f.coordinator.waitForIdle()
        #expect(f.environment.writes.count == 1)
    }

    @Test func lateAuthoritativeLikeRefreshReevaluatesPlayingTrackOnlyOnce() async {
        let f = FavoriteSyncFixture(); defer { f.clean() }
        f.environment.sourceLiked = false
        f.coordinator.playbackStarted(favoriteTrack())
        await f.coordinator.waitForIdle()
        f.environment.sourceLiked = true
        f.coordinator.reevaluateCurrentTrack()
        await f.coordinator.waitForIdle()
        f.coordinator.reevaluateCurrentTrack()
        await f.coordinator.waitForIdle()
        #expect(f.environment.writes.count == 1)
    }

    @Test func likeWithoutAPlaybackContextNeverStartsWork() async {
        let f = FavoriteSyncFixture(); defer { f.clean() }
        f.coordinator.likeChanged(trackID: 41, liked: true)
        f.coordinator.reevaluateCurrentTrack()
        await f.coordinator.waitForIdle()
        #expect(f.environment.accesses == 0)
        #expect(!FileManager.default.fileExists(atPath: f.journalURL.path))
    }

    @Test func repeatedPlaybackAndSourceEventsDeduplicateWrites() async {
        let f = FavoriteSyncFixture(); defer { f.clean() }
        f.coordinator.playbackStarted(favoriteTrack())
        f.coordinator.likeChanged(trackID: 41, liked: true)
        f.coordinator.reevaluateCurrentTrack()
        await f.coordinator.waitForIdle()
        f.coordinator.playbackStarted(favoriteTrack())
        await f.coordinator.waitForIdle()
        #expect(f.environment.writes.count == 1)
        #expect(f.coordinator.entries.count == 1)
    }

    @Test func journalSurvivesRestartAndDeduplicatesByTargetUIDAndNativeID() async {
        let f = FavoriteSyncFixture(); defer { f.clean() }
        f.coordinator.playbackStarted(favoriteTrack())
        await f.coordinator.waitForIdle()
        let nextEnvironment = MockFavoriteSyncEnvironment()
        let reopened = FavoriteSyncCoordinator(environment: nextEnvironment, preferences: f.preferences,
            journalURL: f.journalURL, retryDelays: [])
        // A different source song can resolve to the same target native song.
        reopened.playbackStarted(favoriteTrack(42))
        await reopened.waitForIdle()
        #expect(nextEnvironment.writes.isEmpty)
        #expect(reopened.entries.filter { $0.status.isSuccess }.count == 2)
        nextEnvironment.liveAccounts = [favoriteAccount(.netease), favoriteAccount(.qq, uid: "another-user")]
        reopened.playbackStarted(favoriteTrack(43))
        await reopened.waitForIdle()
        #expect(nextEnvironment.writes.map(\.userID) == ["another-user"])
    }

    @Test func differentSourcesMatchingConcurrentlyReserveOneNativeTarget() async {
        let gate = FavoriteSyncGate()
        let f = FavoriteSyncFixture(); defer { gate.open(); f.clean() }
        f.environment.matchHook = { _, target in
            await gate.wait()
            return FavoriteSyncMatch(track: favoriteTrack(900, provider: target.provider), nativeID: "native-song")
        }
        f.coordinator.playbackStarted(favoriteTrack())
        await settle { f.environment.matchCalls == 1 }
        f.coordinator.playbackStarted(favoriteTrack(42))
        await settle { f.environment.matchCalls == 2 }
        gate.open()
        await f.coordinator.waitForIdle()
        #expect(f.environment.writes.count == 1)
        #expect(f.coordinator.entries.count == 2)
        #expect(f.coordinator.entries.allSatisfy { $0.status.isSuccess })
    }

    @Test func threeSourcesDoNotResetAnExhaustedNativeOperationBudget() async {
        let gate = FavoriteSyncGate()
        let f = FavoriteSyncFixture(delays: []); defer { gate.open(); f.clean() }
        f.environment.matchHook = { _, target in
            await gate.wait()
            return FavoriteSyncMatch(track: favoriteTrack(900, provider: target.provider), nativeID: "native-song")
        }
        f.environment.writeHook = { _, _ in throw FavoriteSyncFailure.transient("synthetic") }
        for index in 1...3 {
            f.coordinator.playbackStarted(favoriteTrack(40 + index))
            await settle { f.environment.matchCalls == index }
        }
        gate.open()
        await f.coordinator.waitForIdle()
        #expect(f.environment.writes.count == 1)
        #expect(f.coordinator.entries.count == 3)
        #expect(f.coordinator.entries.allSatisfy { $0.status == .failed && !$0.canRetry })
    }

    @Test func transientWriteFailureReadsBeforeRetryAndNeverBlindlyRepeats() async {
        let f = FavoriteSyncFixture(); defer { f.clean() }
        f.environment.writeHook = { [weak environment = f.environment] _, target in
            environment?.targetLiked.insert(target.id)
            throw FavoriteSyncFailure.transient("signedURL=NEVER_PERSIST_ERROR")
        }
        f.coordinator.playbackStarted(favoriteTrack())
        await f.coordinator.waitForIdle()
        #expect(f.environment.writes.count == 1)
        #expect(f.coordinator.entries.first?.attempts == 2)
        #expect(f.coordinator.entries.first?.status == .alreadyLiked)
        let events = f.environment.events
        let write = events.firstIndex(of: "write:qq")!
        #expect(events.dropFirst(write + 1).contains("read:qq"))
        let json = (try? String(contentsOf: f.journalURL, encoding: .utf8)) ?? ""
        #expect(!json.contains("NEVER_PERSIST_ERROR"))
    }

    @Test func retriesAreBoundedAndExhaustionIsNotRetryable() async {
        let f = FavoriteSyncFixture(); defer { f.clean() }
        f.environment.writeHook = { _, _ in throw FavoriteSyncFailure.transient("synthetic") }
        f.coordinator.playbackStarted(favoriteTrack())
        await f.coordinator.waitForIdle()
        #expect(f.environment.writes.count == 3)
        #expect(f.coordinator.entries.first?.attempts == 3)
        #expect(f.coordinator.entries.first?.status == .failed)
        #expect(f.coordinator.entries.first?.canRetry == false)
        if let id = f.coordinator.entries.first?.id { f.coordinator.retry(id) }
        await f.coordinator.waitForIdle()
        #expect(f.environment.writes.count == 3)
    }

    @Test func acceptedUnconfirmedIsReadOnlyAndNeverReportedAsSuccess() async {
        let f = FavoriteSyncFixture(); defer { f.clean() }
        f.environment.writeHook = { _, _ in .acceptedUnconfirmed }
        f.coordinator.playbackStarted(favoriteTrack())
        await f.coordinator.waitForIdle()
        #expect(f.environment.writes.count == 1)
        #expect(f.coordinator.entries.first?.attempts == 3)
        #expect(f.coordinator.entries.first?.status == .acceptedUnconfirmed)
        #expect(f.coordinator.entries.first?.status.isSuccess == false)
        #expect(f.coordinator.entries.first?.canRetry == false)
    }

    @Test func acceptedWriteBecomesConfirmedOnlyAfterAuthoritativeRead() async {
        let f = FavoriteSyncFixture(); defer { f.clean() }
        f.environment.writeHook = { [weak environment = f.environment] _, target in
            environment?.targetLiked.insert(target.id)
            return .acceptedUnconfirmed
        }
        f.coordinator.playbackStarted(favoriteTrack())
        await f.coordinator.waitForIdle()
        #expect(f.environment.writes.count == 1)
        #expect(f.coordinator.entries.first?.attempts == 2)
        #expect(f.coordinator.entries.first?.status == .confirmed)
    }

    @Test func unlikeCancelsSuspendedMatchingBeforeAnyWrite() async {
        let gate = FavoriteSyncGate()
        let f = FavoriteSyncFixture(); defer { gate.open(); f.clean() }
        f.environment.matchHook = { _, target in
            await gate.wait()
            return FavoriteSyncMatch(track: favoriteTrack(900, provider: target.provider), nativeID: "native-song")
        }
        f.coordinator.playbackStarted(favoriteTrack())
        await settle { gate.waiting }
        f.coordinator.likeChanged(trackID: 41, liked: false)
        gate.open()
        await f.coordinator.waitForIdle()
        #expect(f.environment.writes.isEmpty)
        #expect(f.coordinator.entries.first?.status == .cancelled)
    }

    @Test func unlikeSuppressionSurvivesStaleRemoteTrueAndListRefresh() async {
        let gate = FavoriteSyncGate()
        let f = FavoriteSyncFixture(); defer { gate.open(); f.clean() }
        f.environment.matchHook = { _, target in
            await gate.wait()
            return FavoriteSyncMatch(track: favoriteTrack(900, provider: target.provider), nativeID: "native-song")
        }
        f.coordinator.playbackStarted(favoriteTrack())
        await settle { gate.waiting }
        f.coordinator.likeChanged(trackID: 41, liked: false)
        // The remote unlike has not landed yet: a fresh GET still reports true.
        f.environment.sourceLiked = true
        f.coordinator.reevaluateCurrentTrack()
        f.coordinator.likeChanged(trackID: 41, liked: true, origin: .playback)
        gate.open()
        await f.coordinator.waitForIdle()
        #expect(f.environment.writes.isEmpty)
        #expect(f.coordinator.entries.count == 1)
        #expect(f.coordinator.entries.first?.status == .cancelled)
        f.coordinator.likeChanged(trackID: 41, liked: true, origin: .user)
        await f.coordinator.waitForIdle()
        #expect(f.environment.writes.count == 1)
    }

    @Test func disablingSyncCancelsAllOutstandingTargets() async {
        let gate = FavoriteSyncGate()
        let f = FavoriteSyncFixture(); defer { gate.open(); f.clean() }
        f.environment.liveAccounts.append(favoriteAccount(.kugou))
        f.environment.matchHook = { _, target in
            await gate.wait()
            return FavoriteSyncMatch(track: favoriteTrack(900, provider: target.provider), nativeID: "native-song")
        }
        f.coordinator.playbackStarted(favoriteTrack())
        await settle { f.environment.matchCalls == 2 }
        f.preferences.enabled = false
        await Task.yield()
        gate.open()
        await f.coordinator.waitForIdle()
        #expect(f.environment.writes.isEmpty)
        #expect(f.coordinator.entries.allSatisfy { $0.status == .cancelled })
    }

    @Test(arguments: [false, true])
    func replacingSourceOrTargetSessionCancelsOldUnsentIntent(replaceSource: Bool) async {
        let gate = FavoriteSyncGate()
        let f = FavoriteSyncFixture(); defer { gate.open(); f.clean() }
        f.environment.matchHook = { _, target in
            await gate.wait()
            return FavoriteSyncMatch(track: favoriteTrack(900, provider: target.provider), nativeID: "native-song")
        }
        f.coordinator.playbackStarted(favoriteTrack())
        await settle { gate.waiting }
        f.coordinator.playbackStopped()
        f.environment.liveAccounts = [
            favoriteAccount(.netease, session: replaceSource ? "replacement-generation" : "local-generation"),
            favoriteAccount(.qq, session: replaceSource ? "local-generation" : "replacement-generation"),
        ]
        f.coordinator.reevaluateCurrentTrack()
        gate.open()
        await f.coordinator.waitForIdle()
        #expect(f.environment.writes.isEmpty)
        #expect(f.coordinator.entries.first?.status == .cancelled)
    }

    @Test func retryRechecksSourceAndStopsAfterRemoteUnlike() async {
        let gate = FavoriteSyncGate()
        let f = FavoriteSyncFixture(sleep: { _ in await gate.wait() }); defer { gate.open(); f.clean() }
        f.environment.writeHook = { _, _ in throw FavoriteSyncFailure.transient("synthetic") }
        f.coordinator.playbackStarted(favoriteTrack())
        await settle { gate.waiting }
        #expect(f.environment.writes.count == 1)
        f.environment.sourceLiked = false
        gate.open()
        await f.coordinator.waitForIdle()
        #expect(f.environment.writes.count == 1)
        #expect(f.coordinator.entries.first?.status == .cancelled)
    }

    @Test func oneTargetFailureDoesNotBlockAnotherTarget() async {
        let f = FavoriteSyncFixture(); defer { f.clean() }
        f.environment.liveAccounts.append(favoriteAccount(.kugou))
        f.environment.matchHook = { _, target in
            if target.provider == .qq { throw FavoriteSyncFailure.ambiguous }
            return FavoriteSyncMatch(track: favoriteTrack(900, provider: target.provider), nativeID: "native-song")
        }
        f.coordinator.playbackStarted(favoriteTrack())
        await f.coordinator.waitForIdle()
        #expect(f.coordinator.entries.first { $0.target.provider == .qq }?.status == .ambiguous)
        #expect(f.coordinator.entries.first { $0.target.provider == .kugou }?.status == .confirmed)
        #expect(f.environment.writes.map(\.provider) == [.kugou])
    }

    @Test func disabledTargetDoesNotReceiveWorkAndOtherTargetsStillSync() async {
        let f = FavoriteSyncFixture(); defer { f.clean() }
        f.environment.liveAccounts.append(favoriteAccount(.kugou))
        f.preferences.setEnabled(false, for: .qq)
        f.coordinator.playbackStarted(favoriteTrack())
        await f.coordinator.waitForIdle()
        #expect(f.environment.writes.map(\.provider) == [.kugou])
        #expect(!f.coordinator.entries.contains { $0.target.provider == .qq })
    }

    @Test func journalContainsMetadataButNoCredentialsOrSignedArtwork() throws {
        let source = FavoriteSyncSource(track: favoriteTrack(signedArtwork: true), account: favoriteAccount(.netease))
        var entry = FavoriteSyncEntry(source: source, target: favoriteAccount(.bodian))
        entry.match = FavoriteSyncMatch(track: favoriteTrack(900, provider: .bodian, signedArtwork: true), nativeID: "fixture-music")
        let encoded = try JSONEncoder().encode(entry)
        let text = String(decoding: encoded, as: UTF8.self)
        #expect(!text.contains("NEVER_PERSIST"))
        #expect(!text.contains("https://"))
        #expect(!text.contains("freeSign"))
        let decoded = try JSONDecoder().decode(FavoriteSyncEntry.self, from: encoded)
        #expect(decoded.source.track.id == 41 && decoded.source.track.provider == .netease)
        #expect(decoded.match?.track.provider == .bodian && decoded.match?.nativeID == "fixture-music")
    }

    @Test func hydrationShowsHistoryWithoutResumingOrAccessingAccounts() async throws {
        let f = FavoriteSyncFixture(enabled: false); defer { f.clean() }
        var interrupted = FavoriteSyncEntry(source: FavoriteSyncSource(track: favoriteTrack(), account: favoriteAccount(.netease)),
            target: favoriteAccount(.qq))
        interrupted.status = .matching; interrupted.attempts = 1
        struct Journal: Encodable { let version = 1; let entries: [FavoriteSyncEntry] }
        try FileManager.default.createDirectory(at: f.root, withIntermediateDirectories: true)
        let original = try JSONEncoder().encode(Journal(entries: [interrupted]))
        try original.write(to: f.journalURL)
        await f.coordinator.waitForIdle()
        #expect(f.environment.accesses == 0)
        #expect(f.coordinator.entries.first?.status == .failed)
        #expect(f.coordinator.entries.first?.canRetry == true)
        #expect(try Data(contentsOf: f.journalURL) == original)
    }

    @Test func interruptedWritingJournalIsRecoveredAsReadOnlyUnconfirmed() async throws {
        let f = FavoriteSyncFixture(); defer { f.clean() }
        var pending = FavoriteSyncEntry(source: FavoriteSyncSource(track: favoriteTrack(), account: favoriteAccount(.netease)),
            target: favoriteAccount(.qq))
        pending.match = FavoriteSyncMatch(track: favoriteTrack(900, provider: .qq), nativeID: "native-song")
        pending.status = .writing; pending.attempts = 1
        struct Journal: Encodable { let version = 1; let entries: [FavoriteSyncEntry] }
        try FileManager.default.createDirectory(at: f.root, withIntermediateDirectories: true)
        try JSONEncoder().encode(Journal(entries: [pending])).write(to: f.journalURL)
        f.coordinator.playbackStarted(favoriteTrack())
        await f.coordinator.waitForIdle()
        #expect(f.environment.writes.isEmpty)
        #expect(f.coordinator.entries.first?.status == .acceptedUnconfirmed)
        #expect(f.coordinator.entries.first?.confirmationOnly == true)
    }

    @Test(arguments: [false, true])
    func cancellationDuringPreparationDoesNotPoisonFutureSync(disableMaster: Bool) async {
        let gate = FavoriteSyncGate()
        let f = FavoriteSyncFixture(); defer { gate.open(); f.clean() }
        f.environment.beforeDispatchHook = { await gate.wait() }
        f.coordinator.playbackStarted(favoriteTrack())
        await settle { gate.waiting }
        if disableMaster { f.preferences.enabled = false }
        else { f.preferences.setEnabled(false, for: .qq) }
        await settle { f.coordinator.entries.first?.status == .cancelled }
        gate.open()
        await f.coordinator.waitForIdle()
        #expect(f.environment.writes.isEmpty)
        #expect(f.coordinator.entries.allSatisfy { $0.status == .cancelled && !$0.confirmationOnly })

        f.environment.beforeDispatchHook = nil
        if disableMaster { f.preferences.enabled = true }
        else { f.preferences.setEnabled(true, for: .qq) }
        f.coordinator.playbackStarted(favoriteTrack())
        await f.coordinator.waitForIdle()
        #expect(f.environment.writes.count == 1)
        #expect(f.coordinator.entries.contains { $0.status == .confirmed })
    }

    @Test func cancellingAnAlreadyDispatchedRequestRetainsUncertaintyNotFalseSuccess() async {
        let gate = FavoriteSyncGate()
        let f = FavoriteSyncFixture(); defer { gate.open(); f.clean() }
        f.environment.writeHook = { _, _ in await gate.wait(); return .confirmed }
        f.coordinator.playbackStarted(favoriteTrack())
        await settle { gate.waiting }
        f.coordinator.likeChanged(trackID: 41, liked: false)
        gate.open()
        await f.coordinator.waitForIdle()
        #expect(f.environment.writes.count == 1)
        #expect(f.coordinator.entries.first?.status == .acceptedUnconfirmed)
        #expect(f.coordinator.entries.first?.canRetry == false)
    }

    @Test func dispatchCancellationErrorRetainsUncertaintyWithoutAPriorCancelEvent() async {
        let f = FavoriteSyncFixture(delays: []); defer { f.clean() }
        f.environment.writeHook = { _, _ in throw CancellationError() }
        f.coordinator.playbackStarted(favoriteTrack())
        await f.coordinator.waitForIdle()
        #expect(f.environment.writes.count == 1)
        #expect(f.coordinator.entries.first?.status == .acceptedUnconfirmed)
        #expect(f.coordinator.entries.first?.confirmationOnly == true)
        #expect(f.coordinator.entries.first?.canRetry == false)
    }

    @Test func journalSaveFailurePausesBeforeSendingAMutation() async throws {
        let f = FavoriteSyncFixture(); defer { f.clean() }
        try FileManager.default.createDirectory(at: f.root, withIntermediateDirectories: true)
        let blocker = f.root.appendingPathComponent("not-a-directory")
        try Data("fixture".utf8).write(to: blocker)
        let coordinator = FavoriteSyncCoordinator(environment: f.environment, preferences: f.preferences,
            journalURL: blocker.appendingPathComponent("journal.json"), retryDelays: [])
        coordinator.playbackStarted(favoriteTrack())
        await coordinator.waitForIdle()
        #expect(coordinator.journalError != nil)
        #expect(f.environment.writes.isEmpty)
    }

    @Test func damagedJournalFailsClosedWithoutMutatingItsContents() async throws {
        let f = FavoriteSyncFixture(); defer { f.clean() }
        try FileManager.default.createDirectory(at: f.root, withIntermediateDirectories: true)
        let original = Data("not-a-journal".utf8)
        try original.write(to: f.journalURL)
        f.coordinator.playbackStarted(favoriteTrack())
        await f.coordinator.waitForIdle()
        #expect(f.coordinator.journalError != nil)
        #expect(f.environment.accesses == 0)
        #expect(try Data(contentsOf: f.journalURL) == original)
    }
}
