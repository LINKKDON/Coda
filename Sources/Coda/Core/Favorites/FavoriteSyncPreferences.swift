import Combine
import Foundation

/// Deliberately independent from both SettingsManager and aggregate browsing visibility.
@MainActor
final class FavoriteSyncPreferences: ObservableObject {
    static let shared = FavoriteSyncPreferences()
    private static let enabledKey = "music.favoriteSync.enabled"
    private static let disabledKey = "music.favoriteSync.disabledProviders"
    private let defaults: UserDefaults

    /// Opt-in only. Merely constructing the feature never starts requests.
    @Published var enabled: Bool {
        didSet { if enabled != oldValue { defaults.set(enabled, forKey: Self.enabledKey) } }
    }
    @Published private(set) var disabledProviders: Set<MusicProvider> {
        didSet {
            if disabledProviders != oldValue {
                defaults.set(disabledProviders.map(\.rawValue).sorted(), forKey: Self.disabledKey)
            }
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        enabled = defaults.bool(forKey: Self.enabledKey)
        disabledProviders = Set((defaults.stringArray(forKey: Self.disabledKey) ?? [])
            .compactMap(MusicProvider.init(rawValue:)))
    }

    func setEnabled(_ value: Bool, for provider: MusicProvider) {
        if value { disabledProviders.remove(provider) } else { disabledProviders.insert(provider) }
    }

    func isEnabled(_ provider: MusicProvider) -> Bool { !disabledProviders.contains(provider) }
}
