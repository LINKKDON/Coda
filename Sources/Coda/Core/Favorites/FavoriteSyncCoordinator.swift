import Combine
import Foundation

/// A durable, opt-in outbox. Network suspension never blocks the playback callback.
@MainActor
final class FavoriteSyncCoordinator: ObservableObject {
    static let shared = FavoriteSyncCoordinator(environment: LiveFavoriteSyncEnvironment(),
        preferences: .shared, journalURL: defaultJournalURL)

    let preferences: FavoriteSyncPreferences
    @Published private(set) var entries: [FavoriteSyncEntry] = []
    @Published private(set) var journalError: String?

    private let environment: any FavoriteSyncEnvironment
    private let journal: FavoriteSyncJournal
    private let retryDelays: [TimeInterval]
    private let now: () -> Date
    private let sleep: (TimeInterval) async throws -> Void
    private var subscriptions: Set<AnyCancellable> = []
    private var currentTrack: Track?
    private var sourceEpoch = UUID()
    private var sourceTask: Task<Void, Never>?
    private var tasks: [UUID: Task<Void, Never>] = [:]
    private var taskTokens: [UUID: UUID] = [:]
    private var inFlightWrites: Set<UUID> = []
    private var nativeOwners: [NativeKey: UUID] = [:]
    private var suppressedSources: Set<SourceKey> = []

    private struct SourceKey: Hashable {
        let account: FavoriteSyncAccount
        let trackID: Int
    }
    private func sourceKey(_ source: FavoriteSyncSource) -> SourceKey {
        SourceKey(account: source.account, trackID: source.track.id)
    }
    private var loadTask: Task<[FavoriteSyncEntry]?, Never>?
    private var hydrationTask: Task<Void, Never>?
    private var loaded = false
    private var journalRevision = 0
    private var persistenceTasks: [UUID: Task<Void, Never>] = [:]

    private struct NativeKey: Hashable {
        let provider: MusicProvider
        let userID: String
        let nativeID: String
        // Every operation has the same desired state: true. Unlikes are never propagated.
    }

    init(environment: any FavoriteSyncEnvironment, preferences: FavoriteSyncPreferences,
         journalURL: URL, retryDelays: [TimeInterval] = [2, 10],
         now: @escaping () -> Date = Date.init,
         sleep: @escaping (TimeInterval) async throws -> Void = { seconds in
             try await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
         }) {
        self.environment = environment
        self.preferences = preferences
        self.journal = FavoriteSyncJournal(url: journalURL)
        self.retryDelays = retryDelays.map { max(0, $0) }
        self.now = now
        self.sleep = sleep
        // Published values emit before assignment. Defer to observe the complete new preferences.
        preferences.$enabled.combineLatest(preferences.$disabledProviders).dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in self?.preferencesChanged() }
            }.store(in: &subscriptions)
        // History can be displayed after relaunch even while the feature is disabled.
        // Hydration only reads the injected JSON path: no account lookup or auto-resume.
        hydrationTask = Task { @MainActor [weak self] in
            guard let self else { return }
            _ = await self.prepareJournal()
            self.hydrationTask = nil
        }
    }

    /// Call only after the original user-selected track actually starts advancing.
    func playbackStarted(_ track: Track) {
        currentTrack = track
        guard preferences.enabled else { return }
        reevaluateCurrentTrack()
    }

    func likeChanged(trackID: Int, liked: Bool, origin: FavoriteSyncOrigin = .user) {
        guard origin != .sync, preferences.enabled else { return }
        if !liked {
            // A stale server/list refresh while the user's unlike is in flight must not
            // recreate an intent that has just been cancelled. Only a successful user
            // like event for this exact source session clears this local suppression.
            for value in entries where value.source.track.id == trackID {
                suppressedSources.insert(sourceKey(value.source))
            }
            if let track = currentTrack, track.id == trackID {
                invalidateSourceCheck()
                if let account = environment.account(for: track.provider) {
                    suppressedSources.insert(SourceKey(account: account, trackID: trackID))
                }
            }
            cancelEntries { $0.source.track.id == trackID }
        } else if let track = currentTrack, track.id == trackID {
            if origin == .user, let account = environment.account(for: track.provider) {
                suppressedSources.remove(SourceKey(account: account, trackID: trackID))
            }
            reevaluateCurrentTrack()
        }
    }

    /// Also used after account/session changes. A journal entry never adopts a replacement login.
    func reevaluateCurrentTrack() {
        guard preferences.enabled else { return }
        invalidateUnavailableEntries()
        invalidateSourceCheck()
        guard let track = currentTrack else { return }
        let epoch = sourceEpoch
        sourceTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { if self.sourceEpoch == epoch { self.sourceTask = nil } }
            guard await self.prepareJournal(), self.sourceIsActive(epoch) else { return }
            self.invalidateUnavailableEntries()
            guard let account = self.environment.account(for: track.provider),
                  account.provider == track.provider, !account.userID.isEmpty,
                  self.environment.isCurrent(account) else { return }
            let source = FavoriteSyncSource(track: track, account: account)
            guard !self.suppressedSources.contains(self.sourceKey(source)) else { return }
            do {
                let liked = try await self.environment.isLiked(track, account: account)
                try Task.checkCancellation()
                guard self.sourceIsActive(epoch), self.environment.isCurrent(account) else { return }
                guard liked else { self.cancelEntries { self.sameSource($0.source, source) }; return }
                self.enqueue(source)
            } catch {
                // An unconfirmed source never authorizes any target mutation.
            }
        }
    }

    func playbackStopped() {
        currentTrack = nil
        invalidateSourceCheck()
        // Already authorized songs may finish independently of the player's next song.
    }

    func retry(_ id: UUID) {
        guard preferences.enabled else { return }
        invalidateUnavailableEntries()
        guard let entry = entry(id), entry.canRetry, tasks[id] == nil else { return }
        schedule(id)
    }

    func cancelPending() {
        invalidateSourceCheck()
        cancelEntries { !$0.status.isSuccess && $0.status != .cancelled }
    }

    private func preferencesChanged() {
        guard preferences.enabled else { cancelPending(); return }
        reevaluateCurrentTrack()
    }

    private func invalidateSourceCheck() {
        sourceEpoch = UUID()
        sourceTask?.cancel()
        sourceTask = nil
    }

    private func sourceIsActive(_ epoch: UUID) -> Bool {
        preferences.enabled && sourceEpoch == epoch && !Task.isCancelled
    }

    private func enqueue(_ source: FavoriteSyncSource) {
        guard !suppressedSources.contains(sourceKey(source)) else { return }
        var seen: Set<String> = []
        for target in environment.accounts() {
            guard target.provider != source.account.provider,
                  !target.userID.isEmpty, seen.insert(target.id).inserted,
                  preferences.isEnabled(target.provider), environment.isCurrent(target) else { continue }
            // Provisional identity until matching supplies the target's real native ID.
            if let existing = entries.first(where: {
                sameSource($0.source, source) && $0.target == target && $0.status != .cancelled
            }) {
                if existing.status == .pending || existing.canRetry { schedule(existing.id) }
                continue
            }
            var value = FavoriteSyncEntry(source: source, target: target)
            value.createdAt = now(); value.updatedAt = value.createdAt
            value.maxAttempts = retryDelays.count + 1
            entries.append(value)
            schedule(value.id)
        }
    }

    private func schedule(_ id: UUID) {
        guard tasks[id] == nil else { return }
        let token = UUID()
        taskTokens[id] = token
        tasks[id] = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.run(id, token: token)
        }
    }

    private func run(_ id: UUID, token: UUID) async {
        defer {
            inFlightWrites.remove(id)
            if taskTokens[id] == token {
                taskTokens[id] = nil; tasks[id] = nil
                nativeOwners = nativeOwners.filter { $0.value != id }
            }
        }
        while isActive(id, token: token) {
            guard let value = entry(id), value.attempts < value.maxAttempts else { return }
            update(id) {
                $0.attempts += 1
                $0.nextAttemptAt = nil
                if !$0.confirmationOnly { $0.status = .matching }
                $0.message = nil
            }
            // Disk IO is isolated on an actor, not performed on the playback/UI executor.
            guard await saveJournal(), isActive(id, token: token) else { return }
            var shouldRetry = false
            do {
                guard let current = entry(id) else { return }
                let sourceLiked = try await environment.isLiked(current.source.track, account: current.source.account)
                try requireActive(id, token: token)
                guard sourceLiked else {
                    cancelEntries { sameSource($0.source, current.source) }
                    return
                }
                var match = current.match
                if match == nil {
                    match = try await environment.match(current.source.track, account: current.target)
                    try requireActive(id, token: token)
                }
                guard let match, match.track.provider == current.target.provider, !match.nativeID.isEmpty else {
                    throw FavoriteSyncFailure.noMatch
                }
                update(id) { $0.match = match }
                let key = nativeKey(target: current.target, match: match)
                // Re-check after every suspension: several waiters can resume from the
                // same completed owner, and only one of them may reserve the next turn.
                while let owner = nativeOwners[key], owner != id {
                    guard let other = tasks[owner] else { nativeOwners[key] = nil; continue }
                    await other.value
                    try requireActive(id, token: token)
                }
                nativeOwners[key] = id
                if entries.contains(where: {
                    $0.id != id && $0.status.isSuccess && self.nativeKey($0) == key
                }) {
                    update(id) { $0.status = .alreadyLiked; $0.retryAllowed = false }
                    _ = await saveJournal()
                    return
                }
                // A previously acknowledged write for this UID/native ID is read-only, even
                // if it originated from a different source song or an older session.
                if entries.contains(where: {
                    $0.id != id && $0.confirmationOnly && self.nativeKey($0) == key
                }) { update(id) { $0.confirmationOnly = true } }

                let targetLiked = try await environment.isLiked(match.track, account: current.target)
                try requireActive(id, token: token)
                if targetLiked {
                    update(id) { $0.status = $0.confirmationOnly ? .confirmed : .alreadyLiked; $0.retryAllowed = false }
                    _ = await saveJournal()
                    return
                }
                if entry(id)?.confirmationOnly == true {
                    update(id) { $0.status = .acceptedUnconfirmed; $0.message = "已受理，等待平台回读确认" }
                    shouldRetry = true
                } else {
                    // A different source resolving to this same native operation must not
                    // reset an exhausted retry budget for the same target login session.
                    if let failed = entries.first(where: {
                        $0.id != id && $0.target == current.target && $0.status == .failed &&
                        !$0.canRetry && self.nativeKey($0) == key
                    }) {
                        update(id) {
                            $0.status = .failed; $0.retryAllowed = false
                            $0.attempts = max($0.attempts, failed.attempts)
                            $0.message = "同一目标歌曲的同步已停止，请稍后检查平台状态"
                        }
                        _ = await saveJournal()
                        return
                    }
                    // Re-read the source immediately before the write, including every retry.
                    let stillLiked = try await environment.isLiked(current.source.track, account: current.source.account)
                    try requireActive(id, token: token)
                    guard stillLiked else {
                        cancelEntries { sameSource($0.source, current.source) }
                        return
                    }
                    update(id) { $0.status = .writing }
                    // A crash after dispatch must not cause a blind write on restart.
                    guard await saveJournal(), isActive(id, token: token) else { return }
                    let result = try await environment.ensureLiked(match, account: current.target) {
                        try self.requireActive(id, token: token)
                        self.inFlightWrites.insert(id)
                    }
                    try requireActive(id, token: token)
                    switch result {
                    case .alreadyLiked: update(id) { $0.status = .alreadyLiked; $0.retryAllowed = false }
                    case .confirmed: update(id) { $0.status = .confirmed; $0.retryAllowed = false }
                    case .acceptedUnconfirmed:
                        update(id) {
                            $0.status = .acceptedUnconfirmed; $0.confirmationOnly = true
                            $0.message = "已受理，等待平台回读确认"
                        }
                        shouldRetry = true
                    }
                }
            } catch is CancellationError {
                if taskTokens[id] == token, entry(id)?.status != .cancelled {
                    cancelEntry(id)
                }
                _ = await saveJournal()
                return
            } catch {
                guard isActive(id, token: token) else { return }
                shouldRetry = handle(error, id: id)
            }
            inFlightWrites.remove(id)
            guard await saveJournal(), isActive(id, token: token) else { return }
            guard shouldRetry, let value = entry(id), value.attempts < value.maxAttempts,
                  retryDelays.indices.contains(value.attempts - 1) else { return }
            let delay = retryDelays[value.attempts - 1]
            update(id) { $0.nextAttemptAt = now().addingTimeInterval(delay) }
            guard await saveJournal(), isActive(id, token: token) else { return }
            do { try await sleep(delay); try requireActive(id, token: token) }
            catch { return }
        }
    }

    private func handle(_ error: Error, id: UUID) -> Bool {
        // Never persist raw error descriptions: transports may include signed URLs or headers.
        let failure = error as? FavoriteSyncFailure ?? .transient("")
        let wasDispatched = inFlightWrites.contains(id)
        var automaticRetry = false
        update(id) {
            switch failure {
            case .needsLogin:
                if wasDispatched { $0.confirmationOnly = true }
                $0.status = $0.confirmationOnly ? .acceptedUnconfirmed : .needsLogin
                $0.message = $0.confirmationOnly ? "已发送请求；请重新登录后回读确认" : "请重新登录相关平台"
            case .accountChanged:
                if wasDispatched { $0.confirmationOnly = true }
                $0.status = $0.confirmationOnly ? .acceptedUnconfirmed : .cancelled
                $0.retryAllowed = false
                $0.message = $0.confirmationOnly ? "账号已变更；已发送请求结果尚待确认" : "账号已变更，已停止待发送同步"
            case .noMatch: $0.status = .noMatch; $0.message = "未找到可靠的对应歌曲"
            case .ambiguous: $0.status = .ambiguous; $0.message = "存在多个版本，未自动选择"
            case .unsupported: $0.status = .failed; $0.retryAllowed = false; $0.message = "目标平台暂不支持喜欢同步"
            case .transient:
                $0.status = $0.confirmationOnly ? .acceptedUnconfirmed : .failed
                $0.message = $0.confirmationOnly ? "已受理，回读确认暂未完成" : "请求暂未完成，可稍后重试"
                automaticRetry = true
            }
        }
        return automaticRetry
    }

    private func entry(_ id: UUID) -> FavoriteSyncEntry? { entries.first { $0.id == id } }
    private func update(_ id: UUID, _ change: (inout FavoriteSyncEntry) -> Void) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        change(&entries[index]); entries[index].updatedAt = now()
    }
    private func sameSource(_ lhs: FavoriteSyncSource, _ rhs: FavoriteSyncSource) -> Bool {
        lhs.account == rhs.account && lhs.track.provider == rhs.track.provider && lhs.track.id == rhs.track.id
    }
    private func nativeKey(target: FavoriteSyncAccount, match: FavoriteSyncMatch) -> NativeKey {
        NativeKey(provider: target.provider, userID: target.userID, nativeID: match.nativeID)
    }
    private func nativeKey(_ value: FavoriteSyncEntry) -> NativeKey? {
        value.match.map { nativeKey(target: value.target, match: $0) }
    }
    private func requireActive(_ id: UUID, token: UUID) throws {
        try Task.checkCancellation()
        guard isActive(id, token: token) else { throw CancellationError() }
    }
    private func isActive(_ id: UUID, token: UUID) -> Bool {
        guard !Task.isCancelled, taskTokens[id] == token, let value = entry(id),
              value.status != .cancelled else { return false }
        guard preferences.enabled, preferences.isEnabled(value.target.provider),
              !suppressedSources.contains(sourceKey(value.source)),
              environment.isCurrent(value.source.account), environment.isCurrent(value.target) else {
            cancelEntry(id); persistSoon(); return false
        }
        return true
    }
    private func invalidateUnavailableEntries() {
        cancelEntries {
            !$0.status.isSuccess && $0.status != .cancelled &&
            (!preferences.isEnabled($0.target.provider) || !environment.isCurrent($0.source.account) || !environment.isCurrent($0.target))
        }
    }
    private func cancelEntries(where predicate: (FavoriteSyncEntry) -> Bool) {
        let ids = entries.filter { !$0.status.isSuccess && $0.status != .cancelled && predicate($0) }.map(\.id)
        for id in ids { cancelEntry(id) }
        if !ids.isEmpty { persistSoon() }
    }
    private func cancelEntry(_ id: UUID) {
        tasks[id]?.cancel()
        let wasDispatched = inFlightWrites.contains(id)
        update(id) {
            // An already-dispatched request may complete remotely. Do not label it confirmed
            // or pretend cancellation rolled it back; retain a read-only uncertainty marker.
            if wasDispatched || $0.confirmationOnly {
                $0.status = .acceptedUnconfirmed; $0.confirmationOnly = true
                $0.message = "后续同步已停止；已发送请求的结果尚待确认"
            } else {
                $0.status = .cancelled; $0.message = "待发送同步已取消"
            }
            $0.retryAllowed = false; $0.nextAttemptAt = nil
        }
    }

    private func prepareJournal() async -> Bool {
        if loaded { return journalError == nil }
        if loadTask == nil {
            let journal = journal
            loadTask = Task { try? await journal.load() }
        }
        guard let loading = loadTask, let saved = await loading.value else {
            journalError = "同步记录读取失败；已暂停发送以保护去重记录"; return false
        }
        if !loaded {
            entries = saved.map { value in
                var value = value
                if value.status == .writing {
                    value.status = .acceptedUnconfirmed; value.confirmationOnly = true
                    value.message = "上次发送已中断，等待平台回读确认"
                } else if value.status == .matching {
                    value.status = .failed
                    value.message = "上次匹配已中断，可在确认来源后重试"
                }
                value.nextAttemptAt = nil
                return value
            }
            loaded = true
        }
        return true
    }
    private func saveJournal() async -> Bool {
        guard loaded, journalError == nil else { return false }
        journalRevision += 1
        do { try await journal.save(entries, revision: journalRevision); return true }
        catch {
            journalError = "同步记录保存失败；已暂停后续发送"
            return false
        }
    }
    private func persistSoon() {
        guard loaded else { return }
        let id = UUID()
        persistenceTasks[id] = Task { @MainActor [weak self] in
            guard let self else { return }
            _ = await self.saveJournal()
            self.persistenceTasks[id] = nil
        }
    }

    /// Deterministic offline tests can await all work without polling a live singleton.
    func waitForIdle() async {
        while hydrationTask != nil || sourceTask != nil || !tasks.isEmpty || !persistenceTasks.isEmpty {
            if let hydrationTask { await hydrationTask.value }
            if let sourceTask { await sourceTask.value }
            for task in Array(tasks.values) { await task.value }
            for task in Array(persistenceTasks.values) { await task.value }
        }
    }

    private static var defaultJournalURL: URL {
        CodaPaths.applicationSupport.appendingPathComponent("favorite-sync-journal.json")
    }
}

/// Serializes atomic, metadata-only JSON snapshots off MainActor. A damaged ledger fails closed.
private actor FavoriteSyncJournal {
    private struct Envelope: Codable { let version: Int; let entries: [FavoriteSyncEntry] }
    let url: URL
    private var lastRevision = 0
    init(url: URL) { self.url = url }
    func load() throws -> [FavoriteSyncEntry] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let decoded = try JSONDecoder().decode(Envelope.self, from: Data(contentsOf: url))
        guard decoded.version == 1 else { throw CocoaError(.fileReadCorruptFile) }
        return decoded.entries
    }
    func save(_ entries: [FavoriteSyncEntry], revision: Int) throws {
        guard revision > lastRevision else { return }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(Envelope(version: 1, entries: entries))
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        lastRevision = revision
    }
}
