import Foundation

/// All persistent state is scoped to an installation's product identity.
/// Unit-test executables do not carry our Info.plist, so they use the release namespace.
enum CodaIdentity {
    static let releaseBundleIdentifier = "io.github.linkkdon.coda"
    static let loginTransferFormat = "coda-link-login"
    static let developmentBundleIdentifier = releaseBundleIdentifier + ".dev"
    static let deviceDevelopmentBundleIdentifier = releaseBundleIdentifier + ".dev2"

    static func namespace(for bundleIdentifier: String?) -> String {
        switch bundleIdentifier {
        case developmentBundleIdentifier: return developmentBundleIdentifier
        case deviceDevelopmentBundleIdentifier: return deviceDevelopmentBundleIdentifier
        default: return releaseBundleIdentifier
        }
    }

    static var namespace: String { namespace(for: Bundle.main.bundleIdentifier) }
    // Storage folders identify the fork independently of the user-facing Coda brand.
    static var syncDirectoryName: String { namespace == releaseBundleIdentifier ? "Coda LINKKDON" : "Coda LINKKDON Dev" }
    static func keychainService(_ purpose: String) -> String { namespace + "." + purpose }
    static var releaseRepository: String {
        Bundle.main.object(forInfoDictionaryKey: "CodaReleaseRepository") as? String ?? "LINKKDON/Coda"
    }
}
