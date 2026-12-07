import SwiftUI

/// A Form section; preferences and the worker are injectable independently of account UI.
@MainActor
struct FavoriteSyncSettingsSection: View {
    @ObservedObject var preferences: FavoriteSyncPreferences
    @ObservedObject var coordinator: FavoriteSyncCoordinator
    @ObservedObject private var accounts = MusicAccountManager.shared
    @ObservedObject private var account = AccountStore.shared

    init(preferences: FavoriteSyncPreferences, coordinator: FavoriteSyncCoordinator) {
        self.preferences = preferences
        self.coordinator = coordinator
    }

    var body: some View {
        Section("收藏跨平台同步") {
            Toggle(isOn: $preferences.enabled) {
                VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                    Text("播放已喜欢歌曲时同步")
                    Text("确认原平台已喜欢后，将匹配的歌曲添加到所选平台的喜欢列表")
                        .font(Theme.Typography.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityIdentifier("favoriteSyncEnabled")

            ForEach(MusicProvider.allCases) { provider in
                Toggle(isOn: Binding(
                    get: { preferences.isEnabled(provider) },
                    set: { preferences.setEnabled($0, for: provider) }
                )) {
                    VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                        Text(provider.name)
                        Text(currentNickname(on: provider) ?? "未登录")
                            .font(Theme.Typography.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .disabled(!preferences.enabled || currentNickname(on: provider) == nil)
                .accessibilityIdentifier("favoriteSyncTarget_\(provider.rawValue)")
            }

            Text("目标平台独立于聚合内容的显示开关。每个平台使用上方显示的当前账号；不会同步取消喜欢。")
                .font(Theme.Typography.caption)
                .foregroundStyle(.secondary)

            if let error = coordinator.journalError {
                Text(error)
                    .font(Theme.Typography.caption)
                    .foregroundStyle(.secondary)
            }

            if coordinator.entries.isEmpty {
                Text("暂无同步记录")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(coordinator.entries.sorted { $0.updatedAt > $1.updatedAt }.prefix(5))) { entry in
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                            Text(entry.source.track.name)
                                .lineLimit(1)
                            Text("\(entry.target.provider.name) · \(statusText(entry.status))")
                                .font(Theme.Typography.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: Theme.Spacing.tight)
                        if entry.canRetry {
                            Button("重试") { coordinator.retry(entry.id) }
                                .disabled(!preferences.enabled)
                                .accessibilityLabel("重试同步\(entry.source.track.name)到\(entry.target.provider.name)")
                        }
                    }
                }
            }
        }
    }

    private func currentNickname(on provider: MusicProvider) -> String? {
        if provider == account.provider, account.isLoggedIn {
            return account.profile?.nickname ?? provider.name
        }
        guard let userID = accounts.liveUserID(of: provider),
              let current = accounts.accounts.first(where: { $0.provider == provider && $0.userID == userID }) else { return nil }
        return current.nickname.isEmpty ? provider.name : current.nickname
    }

    private func statusText(_ status: FavoriteSyncStatus) -> String {
        switch status {
        case .pending: return "等待同步"
        case .matching: return "匹配歌曲中"
        case .writing: return "添加喜欢中"
        case .alreadyLiked: return "已在喜欢列表"
        case .confirmed: return "已确认同步"
        case .acceptedUnconfirmed: return "已提交，待确认"
        case .noMatch: return "未找到可靠匹配"
        case .ambiguous: return "存在多个版本，已跳过"
        case .needsLogin: return "请重新登录"
        case .failed: return "同步失败"
        case .cancelled: return "已取消"
        }
    }
}
